#Requires -Version 5.1
#Requires -RunAsAdministrator
[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Latest')]
param(
    [Parameter(ParameterSetName = 'Branch')]
    [ValidatePattern('\A[A-Za-z0-9][A-Za-z0-9._/-]*\z')]
    [string]$Branch,
    [Parameter(Mandatory, ParameterSetName = 'Tag')]
    [ValidatePattern('\A[A-Za-z0-9][A-Za-z0-9._/-]*\z')]
    [string]$Tag,
    [Parameter(Mandatory, ParameterSetName = 'Version')]
    [ValidatePattern('\A\d+\.\d+\.\d+\z')]
    [string]$Version,
    [Parameter(Mandatory, ParameterSetName = 'Commit')]
    [ValidatePattern('\A[0-9a-f]{40}\z')]
    [string]$Commit,
    [Parameter(ParameterSetName = 'Latest')]
    [ValidateSet('stable', 'staging')]
    [string]$LatestChannel = 'stable',
    [ValidatePattern('\A[0-9a-f]{64}\z')]
    [string]$ManifestSha256,
    [ValidatePattern('\A[A-Za-z]:\\[^:*?"<>|\x00-\x1f]+\z')]
    [string]$TargetPath = 'C:\CoreDCSuite',
    [switch]$Private,
    [switch]$PrepareOnly,
    [switch]$VerifyRelease,
    [switch]$VerifyMsi,
    [switch]$BootstrapMsi,
    [string]$StableFingerprint,
    [string]$StagingFingerprint,
    [string]$PublisherFingerprint,
    [switch]$KeepVerifiedMsi,
    [switch]$ApplyVerifiedMsi,
    [ValidatePattern('\A[0-9a-f]{32}\z')]
    [string]$UpdateRunId,
    [ValidateRange(1, [int]::MaxValue)]
    [int]$UpdateParentId,
    [ValidatePattern('\A[0-9]{1,19}\z')]
    [string]$UpdateParentStart,
    [switch]$Json,
    [ValidatePattern('\A[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,5}\z')]
    [string]$InstalledMsiVersion,
    [switch]$NoAutostart
)

$ErrorActionPreference = 'Stop'
$releaseOrigin = 'https://github.com/v4z00/windows-core-dc.git'
$releaseHelp = 'See https://github.com/v4z00/Windows-Core-DC/blob/main/INSTALL.md for release trust and the independent -ManifestSha256 alternative.'
$bootstrapMinimum = '0.1.14'
$utf8 = [Text.UTF8Encoding]::new($false, $true)
$versionPattern = '(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)'
$sshArmor = '-----BEGIN SSH SIGNATURE-----\n(?:[A-Za-z0-9+/=]+\n)+-----END SSH SIGNATURE-----\n?\z'

function Initialize-CoreStageDirectory {
    param([string]$Path)

    for ($ancestor = [IO.DirectoryInfo]::new($Path).Parent; $ancestor; $ancestor = $ancestor.Parent) {
        if (-not $ancestor.Exists -or ($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'The package staging path must have existing, physical parent directories.'
        }
    }
    # Apply the same ACL as the native installer at directory creation.
    $acl = [Security.AccessControl.DirectorySecurity]::new()
    $acl.SetAccessRuleProtection($true, $false)
    $acl.SetOwner([Security.Principal.SecurityIdentifier]::new('S-1-5-32-544'))
    foreach ($id in @('S-1-5-18', 'S-1-5-32-544')) {
        $sid = [Security.Principal.SecurityIdentifier]::new($id)
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
            $sid, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow'))
    }
    if ($PSVersionTable.PSEdition -eq 'Desktop') {
        $null = [IO.Directory]::CreateDirectory($Path, $acl)
    } else {
        [IO.FileSystemAclExtensions]::Create([IO.DirectoryInfo]::new($Path), $acl)
    }
}

function Save-CoreGitHubFile {
    param($Client, [uri]$Uri, [string]$Accept, [string]$Path, [securestring]$Token, [switch]$AllowNotFound)

    # Never attach the credential to a raw-content host, a redirect or a client-wide header.
    if ($Uri.Scheme -cne 'https' -or
        $Uri.Host -notin @('api.github.com', 'raw.githubusercontent.com') -or
        ($Token -and $Uri.Host -cne 'api.github.com')) {
        throw 'Unexpected GitHub download endpoint.'
    }
    $request = [Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::Get, $Uri)
    $response = $null
    try {
        $request.Headers.Accept.ParseAdd($Accept)
        $request.Headers.UserAgent.ParseAdd('Windows-Core-DC-Installer/1')
        if ($Token) {
            $secret = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Token)
            try {
                $request.Headers.Authorization = [Net.Http.Headers.AuthenticationHeaderValue]::new(
                    'Bearer', [Runtime.InteropServices.Marshal]::PtrToStringBSTR($secret))
            } catch {
                throw 'GitHub authorization could not be initialized.'
            } finally {
                [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($secret)
            }
        }
        try {
            $response = $Client.SendAsync($request).GetAwaiter().GetResult()
        } catch {
            throw 'GitHub download failed. Check HTTPS connectivity and response size.'
        }
        if ($AllowNotFound -and [int]$response.StatusCode -eq 404) { return }
        if (-not $response.IsSuccessStatusCode) {
            throw ('GitHub download refused (HTTP {0}); redirects are disabled.' -f [int]$response.StatusCode)
        }
        [IO.File]::WriteAllBytes($Path, $response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult())
    } finally {
        $request.Headers.Authorization = $null
        $request.Dispose()
        if ($response) { $response.Dispose() }
    }
}

function Get-CoreGitHubJson {
    param($Client, [string]$Uri, [string]$Stage, [securestring]$Token, [switch]$AllowNotFound)

    $path = Join-Path $Stage 'github-response.json'
    try {
        Save-CoreGitHubFile -Client $Client -Uri $Uri -Accept 'application/vnd.github+json' -Path $path `
            -Token $Token -AllowNotFound:$AllowNotFound
        if ([IO.File]::Exists($path)) {
            # Keep GitHub timestamps as strings when this option is available (PowerShell 7.5+).
            $options = @{}
            if ((Get-Command ConvertFrom-Json).Parameters.ContainsKey('DateKind')) { $options.DateKind = 'String' }
            try {
                $json = [Text.UTF8Encoding]::new($false, $true).GetString([IO.File]::ReadAllBytes($path))
                return (ConvertFrom-Json -InputObject $json @options)
            } catch {
                throw 'GitHub returned invalid JSON metadata.'
            }
        }
    } finally {
        [IO.File]::Delete($path)
    }
}

function Get-CoreVersionKey {
    param([string]$Version, [string]$Sequence = '0')

    return ((@($Version.Split('.')) + $Sequence | ForEach-Object { $_.PadLeft(70, '0') }) -join '.')
}

function Get-CoreReleaseTag {
    param([string]$Name)

    if ($Name.Length -ge 70) { return }
    if ($Name -cmatch "\Av(?<version>$versionPattern)\z") {
        $version = $Matches.version
        $channel = 'stable'
        $sequence = '0'
    } elseif ($Name -cmatch "\Astaging/v(?<version>$versionPattern)-test\.(?<sequence>[1-9][0-9]*)\z") {
        $version = $Matches.version
        $channel = 'staging'
        $sequence = $Matches.sequence
    } else {
        return
    }
    return [pscustomobject]@{
        Tag = $Name; Version = $version; Channel = $channel; Sequence = $sequence; Key = Get-CoreVersionKey $version $sequence
    }
}

function Assert-CoreTrustAcl {
    param([string]$Path, [switch]$Directory, [switch]$ParentOnly)

    $item = Get-Item -LiteralPath $Path -Force
    if ($item.PSIsContainer -ne $Directory.IsPresent -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Release trust must use physical directories and regular files.'
    }
    $trusted = @('S-1-5-18', 'S-1-5-32-544')
    if ($ParentOnly) {
        # Windows can grant the TrustedInstaller service control of OS-managed ancestors.
        $trusted += 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464'
    }
    $acl = Get-Acl -LiteralPath $Path
    if ($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trusted) {
        if ($ParentOnly) { throw 'An OS-managed ancestor of release trust has an unexpected owner.' }
        throw 'Release trust must be owned by SYSTEM or Administrators.'
    }
    $descriptor = [Security.AccessControl.RawSecurityDescriptor]::new($acl.GetSecurityDescriptorBinaryForm(), 0)
    if ($null -eq $descriptor.DiscretionaryAcl) { throw 'Release trust has an unrestricted ACL.' }

    # Include delete, write attributes, write ACL/owner and the generic write/all bits.
    $writeMask = 0x500D0156
    if ($ParentOnly) { $writeMask = 0x500D0040 } # Deletion or security changes on OS-managed ancestors
    if ($ParentOnly -and $Path -match '^[A-Za-z]:\\\z') {
        # A drive root cannot be deleted as a directory; DELETE_CHILD still matters.
        $writeMask = $writeMask -band (-bnot 0x10000)
    }
    $inheritOnlyMask = [int][Security.AccessControl.AceFlags]::InheritOnly
    foreach ($ace in $descriptor.DiscretionaryAcl) {
        if ($ace -isnot [Security.AccessControl.QualifiedAce]) {
            throw 'Release trust has an unsupported ACL.'
        }
        if ($ace.AceQualifier -eq [Security.AccessControl.AceQualifier]::AccessAllowed -and
            -not ([int]$ace.AceFlags -band $inheritOnlyMask) -and
            ($ace.AccessMask -band $writeMask) -and $ace.SecurityIdentifier.Value -notin $trusted) {
            throw 'Release trust ACL permits changes by an untrusted account.'
        }
    }
    if (-not $Directory) { return $item }
}

function Get-CoreTrustRule {
    param([string]$TrustDirectory, [string]$Channel)

    $trustParent = Split-Path -Parent $TrustDirectory
    $programData = Split-Path -Parent $trustParent
    for ($ancestor = [IO.DirectoryInfo]::new($programData); $ancestor; $ancestor = $ancestor.Parent) {
        Assert-CoreTrustAcl $ancestor.FullName -Directory -ParentOnly
    }
    Assert-CoreTrustAcl $trustParent -Directory
    Assert-CoreTrustAcl $TrustDirectory -Directory
    $policy = Assert-CoreTrustAcl (Join-Path $TrustDirectory 'policy.json')
    if ($policy.Length -gt 256KB) { throw 'Release trust policy is too large.' }
    $data = ConvertFrom-Json -InputObject ($utf8.GetString([IO.File]::ReadAllBytes($policy.FullName)))
    $module = $data.modules.CoreDC
    $rule = $module.$Channel
    $minimum = Get-CoreReleaseTag $rule.minimum
    if (($data.schema -isnot [int] -and $data.schema -isnot [long]) -or $data.schema -ne 1 -or
        ($data.generation -isnot [int] -and $data.generation -isnot [long]) -or $data.generation -lt 1 -or
        ($module.url -ine $releaseOrigin -and $module.url -ine $releaseOrigin.Substring(0, $releaseOrigin.Length - 4)) -or
        $null -eq $minimum -or $minimum.Channel -cne $Channel) {
        throw 'Invalid CoreDC release trust policy.'
    }
    foreach ($name in @($rule.allowed_signers, $rule.revoked)) {
        if ($name -isnot [string] -or $name -cnotmatch '\A[A-Za-z0-9][A-Za-z0-9._-]{0,100}\z' -or
            $name.EndsWith('.') -or $name -match '\A(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|\z)') {
            throw 'Invalid release trust policy filename.'
        }
    }
    $signers = Assert-CoreTrustAcl (Join-Path $TrustDirectory $rule.allowed_signers)
    $revoked = Assert-CoreTrustAcl (Join-Path $TrustDirectory $rule.revoked)
    if ($signers.Length -eq 0 -or $signers.Length -gt 256KB -or $revoked.Length -gt 1MB) {
        throw 'Invalid CoreDC signer or revocation file size.'
    }
    $principal = "coredc-$Channel"
    # OpenSSH supports principal globs. Require the exact channel identity for each key.
    $lines = [IO.File]::ReadAllLines($signers.FullName, $utf8)
    foreach ($line in $lines) {
        if ($line -notmatch '\A\s*(?:#|\z)' -and $line -cnotmatch "\A[ \t]*$principal[ \t]+") {
            throw 'Release signer entries must use the exact principal for their channel.'
        }
    }
    $revokedPath = if ($revoked.Length) { $revoked.FullName }
    $publisherHash = $rule.publisher_certificate_sha256
    if ($null -ne $publisherHash -and ($publisherHash -isnot [string] -or $publisherHash -notmatch '\A[0-9a-f]{64}\z')) {
        throw 'Invalid policy fingerprint for the MSI signing certificate.'
    }
    return [pscustomobject]@{
        Principal = $principal
        Signers = $signers.FullName
        Revoked = $revokedPath
        Minimum = $minimum.Key
        PublisherCertificateSha256 = $publisherHash
    }
}

function Get-CoreBootstrapTrust {
    param([string]$Stage, [string[]]$Expected)

    $keys = [ordered]@{
        stable = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBWr0necVhWjxtMenuRsVY57lca2kt7yu7g8SBw+ZkTG'
        staging = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDSDqW/x6FAws0WDGG2W8/yjp/8GM07RPusd2Wofj0ax'
    }
    $publisher = '5c394b3d41c968abfa0474c3a70561a2840d4f35ce60fe235efafcc5a50f4468'
    $staged = Join-Path $Stage 'release-trust'
    Initialize-CoreStageDirectory $staged
    $fingerprints = @(foreach ($channel in $keys.Keys) {
            # SSH fingerprints are SHA-256 over the decoded public key blob.
            $blob = [Convert]::FromBase64String($keys[$channel].Split(' ')[1])
            $hash = [Security.Cryptography.SHA256]::Create()
            try { 'SHA256:' + [Convert]::ToBase64String($hash.ComputeHash($blob)).TrimEnd('=') }
            finally { $hash.Dispose() }
        })
    $supplied = @($Expected | Where-Object { -not [string]::IsNullOrEmpty($_) })
    if ($supplied.Count) {
        if ($supplied.Count -ne 3 -or $Expected[0] -cne $fingerprints[0] -or
            $Expected[1] -cne $fingerprints[1] -or $Expected[2] -ine $publisher) {
            throw 'The supplied CoreDC release or publisher fingerprint does not match.'
        }
    } elseif ($WhatIfPreference) {
        throw 'Supply all three approved fingerprints to verify the bootstrap in WhatIf mode.'
    } else {
        Write-Host "Stable SSH:  $($fingerprints[0])"
        Write-Host "Staging SSH: $($fingerprints[1])"
        Write-Host "MSI publisher certificate SHA-256: $publisher"
        if ((Read-Host 'Compare all three against an independent source. Type YES to trust them') -cne 'YES') {
            throw 'The CoreDC trust anchors were not approved.'
        }
    }
    $rules = [ordered]@{}
    foreach ($channel in $keys.Keys) {
        $name = if ($channel -eq 'stable') { 'allowed_signers' } else { 'allowed_signers-staging' }
        $floor = if ($channel -eq 'stable') { 'v0.1.17' } else { 'staging/v0.1.18-test.1' }
        [IO.File]::WriteAllText((Join-Path $staged $name), "coredc-$channel namespaces=`"git`" $($keys[$channel])`n", $utf8)
        $rules[$channel] = @{ minimum = $floor; allowed_signers = $name; revoked = 'revoked'
            publisher_certificate_sha256 = $publisher }
    }
    [IO.File]::WriteAllText((Join-Path $staged 'revoked'), '', $utf8)
    $rules['url'] = $releaseOrigin
    $policy = @{ schema = 1; generation = 1; modules = @{ CoreDC = $rules } }
    [IO.File]::WriteAllText((Join-Path $staged 'policy.json'), ($policy | ConvertTo-Json -Depth 6), $utf8)
    $acl = [Security.AccessControl.FileSecurity]::new()
    $acl.SetAccessRuleProtection($true, $false)
    $acl.SetOwner([Security.Principal.SecurityIdentifier]::new('S-1-5-32-544'))
    foreach ($id in 'S-1-5-18','S-1-5-32-544') {
        $sid = [Security.Principal.SecurityIdentifier]::new($id)
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid, 'FullControl', 'Allow'))
    }
    foreach ($file in Get-ChildItem -LiteralPath $staged -File) {
        Set-Acl -LiteralPath $file.FullName -AclObject $acl -WhatIf:$false -Confirm:$false
        $null = Assert-CoreTrustAcl $file.FullName
    }
    return [pscustomobject]@{
        Principal = 'coredc-stable'; Signers = (Join-Path $staged 'allowed_signers'); Revoked = $null
        Minimum = (Get-CoreVersionKey '0.1.17'); PublisherCertificateSha256 = $publisher
        Directory = $staged
    }
}

function Publish-CoreBootstrapTrust {
    param([string]$Source, [string]$Destination)

    if (-not (Test-Path -LiteralPath $Destination)) {
        $parent = Split-Path -Parent $Destination
        if (-not (Test-Path -LiteralPath $parent)) { Initialize-CoreStageDirectory $parent }
        Assert-CoreTrustAcl $parent -Directory
        try { [IO.Directory]::Move($Source, $Destination) }
        catch [IO.IOException] {
            if (-not (Test-Path -LiteralPath $Destination)) { throw }
        }
    }
    # A controller policy installed concurrently also wins. A partial policy fails closed.
    $null = Get-CoreTrustRule $Destination 'stable'
}

function Test-CoreTagObjectId {
    param($Hasher, [string]$ObjectId, [string]$Payload, [string]$Signature)

    $body = $Payload + $Signature
    $length = $utf8.GetByteCount($body)
    if ($length -gt 16KB) { return $false }
    $bytes = $utf8.GetBytes("tag $length`0$body")
    $actual = [BitConverter]::ToString($Hasher.ComputeHash($bytes)).Replace('-', '')
    return $actual -ieq $ObjectId
}

function Get-CoreSignedTagObject {
    param($Object, $Release, [string]$ObjectId)

    $commit = $Object.object.sha
    if ($Object.sha -cne $ObjectId -or $Object.object.type -cne 'commit' -or
        $commit -cnotmatch '\A[0-9a-f]{40}\z' -or $Object.tag -cne $Release.Tag) {
        throw [IO.InvalidDataException]::new('The annotated tag response does not match the requested release.')
    }
    $payload = $Object.verification.payload
    $message = $Object.message
    $signature = $Object.verification.signature
    if ($null -eq $payload -and $message -is [string] -and $message -cmatch $sshArmor) {
        # GitHub can leave the verification fields null and include SSH armor in message.
        $signature = $Matches[0]
        $message = $message.Substring(0, $message.Length - $signature.Length)
    }
    if ($signature -isnot [string] -or $signature -cnotmatch ("\A" + $sshArmor)) {
        throw [IO.InvalidDataException]::new('The annotated release tag has no SSH signature.')
    }
    $signatures = @($signature)
    if (-not $signature.EndsWith("`n")) { $signatures += "$signature`n" }
    $matched = $false
    $hasher = [Security.Cryptography.SHA1]::Create() # Git object identity; OpenSSH supplies authentication.
    try {
        if ($payload -is [string]) {
            foreach ($armor in $signatures) {
                if (Test-CoreTagObjectId -Hasher $hasher -ObjectId $ObjectId -Payload $payload -Signature $armor) {
                    $matched = $true
                    break
                }
            }
        } elseif ($null -eq $payload -and $message -is [string] -and
            $message.Length + $signature.Length -le 16KB -and
            $Object.tagger.name -cmatch '\A[^<>\r\n\x00]+\z' -and $Object.tagger.email -cmatch '\A[^<>\r\n\x00]*\z') {
            # GitHub returns an ISO timestamp without the original Git timezone.
            # Recover it only by matching exact framed bytes to the ref's object ID.
            $date = [DateTimeOffset]::MinValue
            if ([DateTimeOffset]::TryParse(
                    [string]$Object.tagger.date, [Globalization.CultureInfo]::InvariantCulture,
                    [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$date)) {
                $epoch = $date.ToUnixTimeSeconds()
                $identity = "$($Object.tagger.name) <$($Object.tagger.email)>"
                $header = "object $commit`ntype commit`ntag $($Release.Tag)`ntagger $identity $epoch"
                if (-not $message.EndsWith("`n")) { $message += "`n" }
                :offsets for ($offset = 0; $offset -lt 24 * 60; $offset++) {
                    $digits = '{0:00}{1:00}' -f [Math]::Floor($offset / 60), ($offset % 60)
                    foreach ($zone in @("+$digits", "-$digits")) {
                        $payload = "$header $zone`n`n$message"
                        foreach ($armor in $signatures) {
                            if (Test-CoreTagObjectId -Hasher $hasher -ObjectId $ObjectId -Payload $payload -Signature $armor) {
                                $matched = $true
                                break offsets
                            }
                        }
                    }
                }
            }
        }
    } finally {
        $hasher.Dispose()
    }
    if (-not $matched) { throw [IO.InvalidDataException]::new('The signed tag bytes do not match the Git tag object ID.') }
    $headerPattern = '\Aobject ' + $commit + '\ntype commit\ntag ' + [regex]::Escape($Release.Tag) +
        '\ntagger [^<>\r\n\x00]+ <[^<>\r\n\x00]*> -?[0-9]+ [+-][0-9]{4}\n\n'
    $headerMatch = [regex]::Match($payload, $headerPattern)
    if (-not $headerMatch.Success) { throw [IO.InvalidDataException]::new('The signed Git headers do not bind the exact commit and tag.') }
    $message = $payload.Substring($headerMatch.Length)
    $ws = '[ \t\r\n]*'
    $pair = '"(?:schema|module|origin|channel|tag)"' + $ws + ':' + $ws + '"[^"\\\x00-\x1f]*"'
    if ($message -cnotmatch "\A${ws}\{${ws}${pair}(?:${ws},${ws}${pair}){4}${ws}\}${ws}\z") {
        throw [IO.InvalidDataException]::new('The signed release tag must contain the five CoreDC metadata fields.')
    }
    $metadata = ConvertFrom-Json -InputObject $message
    if ($metadata.schema -cne 'ansible-controller-release-v1' -or $metadata.module -cne 'CoreDC' -or
        $metadata.origin -cne $releaseOrigin -or $metadata.channel -cne $Release.Channel -or $metadata.tag -cne $Release.Tag) {
        throw [IO.InvalidDataException]::new('The signed release metadata does not match CoreDC, its origin, channel and tag.')
    }
    return [pscustomobject]@{ Commit = $commit; Payload = $payload; Signature = $armor }
}

function Invoke-CoreSshKeygen {
    param([string]$Executable, [string]$Arguments, [string]$Payload)

    $start = [Diagnostics.ProcessStartInfo]::new($Executable, $Arguments)
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    if ($start.PSObject.Properties['StandardInputEncoding']) {
        $start.StandardInputEncoding = $utf8
        $process = [Diagnostics.Process]::Start($start)
    } else {
        # .NET Framework creates and flushes a writer using Console.InputEncoding
        # as it opens the pipe. A UTF-8 preamble would precede the signed bytes.
        $previousEncoding = [Console]::InputEncoding
        try {
            [Console]::InputEncoding = $utf8
            $process = [Diagnostics.Process]::Start($start)
        } finally {
            [Console]::InputEncoding = $previousEncoding
        }
    }
    try {
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        # Write the exact bytes, without PowerShell's native pipeline encoding or added newline.
        $inputBytes = $utf8.GetBytes($Payload)
        $stdin = $process.StandardInput.BaseStream
        if ($inputBytes.Length) { $stdin.Write($inputBytes, 0, $inputBytes.Length) }
        $stdin.Close()
        if (-not $process.WaitForExit(15000)) {
            $process.Kill()
            throw 'Windows OpenSSH ssh-keygen timed out.'
        }
        return [pscustomobject]@{
            ExitCode = $process.ExitCode
            Text = $stdout.GetAwaiter().GetResult() + "`n" + $stderr.GetAwaiter().GetResult()
        }
    } finally {
        $process.Dispose()
    }
}

function Get-CoreSshKeygen {
    # Use only the Windows OpenSSH executable from the OS, regardless of PATH.
    $system = [Environment]::GetFolderPath('System')
    if (-not [Environment]::Is64BitProcess -and [Environment]::Is64BitOperatingSystem) {
        $system = Join-Path (Split-Path -Parent $system) 'Sysnative'
    }
    if (-not $system) { return }
    $ssh = Join-Path (Join-Path $system 'OpenSSH') 'ssh-keygen.exe'
    $verifyUsage = '(?m)\bssh-keygen(?:\.exe)?"?[ \t]+-Y[ \t]+verify(?:[ \t]|\r?$)'
    if ((Test-Path -LiteralPath $ssh -PathType Leaf) -and
        (Invoke-CoreSshKeygen -Executable $ssh -Arguments '-Y' -Payload '').Text -match $verifyUsage) {
        return $ssh
    }
}

function Resolve-CoreSignedRelease {
    param($Client, [string]$RepoApi, $Release, [string]$Stage, [securestring]$Token, [string]$Ssh, $Trust)

    $tag = $Release.Tag
    if ([string]::CompareOrdinal($Release.Key, $Trust.Minimum) -lt 0) {
        throw [IO.InvalidDataException]::new('The release tag is below the local policy minimum.')
    }
    $tagPath = (($tag -split '/' | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/')
    $ref = Get-CoreGitHubJson -Client $Client -Uri "$RepoApi/git/refs/tags/$tagPath" -Stage $Stage -Token $Token -AllowNotFound
    $objectId = $ref.object.sha
    if ($ref.ref -cne "refs/tags/$tag" -or $ref.object.type -cne 'tag' -or $objectId -cnotmatch '\A[0-9a-f]{40}\z') {
        throw [IO.InvalidDataException]::new('The release requires an exact annotated Git tag reference.')
    }
    $object = Get-CoreGitHubJson -Client $Client -Uri "$RepoApi/git/tags/$objectId" -Stage $Stage -Token $Token -AllowNotFound
    $signed = Get-CoreSignedTagObject -Object $object -Release $Release -ObjectId $objectId
    $signaturePath = Join-Path $Stage 'release-tag.sig'
    [IO.File]::WriteAllText($signaturePath, $signed.Signature, $utf8)
    $arguments = '-Y verify -n git -I {0} -f "{1}" -s "{2}"' -f $Trust.Principal, $Trust.Signers, $signaturePath
    if ($Trust.Revoked) { $arguments += ' -r "{0}"' -f $Trust.Revoked }
    $result = Invoke-CoreSshKeygen -Executable $Ssh -Arguments $arguments -Payload $signed.Payload
    if ($result.ExitCode -ne 0 -or $result.Text -cnotmatch ' (SHA256:[A-Za-z0-9+/]+)\r?(?:\n|\z)') {
        throw [IO.InvalidDataException]::new('The release SSH signature is invalid, revoked or untrusted for its channel.')
    }
    return [pscustomobject]@{ Commit = $signed.Commit; Fingerprint = $Matches[1]; TagObjectId = $objectId }
}

function Get-CoreSuiteFileMap {
    param($Manifest)

    if ($Manifest.schema -ne 1 -or $Manifest.profile -cne 'CoreDC' -or
        $Manifest.files -isnot [pscustomobject]) {
        throw 'Invalid CoreDC SHA-256 manifest.'
    }
    $files = @{}
    foreach ($entry in $Manifest.files.PSObject.Properties) {
        if ($entry.Name -ceq 'VERSION.txt') {
            $name = $entry.Name
        } elseif ($entry.Name.StartsWith('src/CoreDCSuite/', [StringComparison]::OrdinalIgnoreCase)) {
            $name = $entry.Name.Substring('src/CoreDCSuite/'.Length)
            if ($name -cnotmatch '\A(?:(?:lib/|lib/functions/|manuel/)?[A-Za-z][A-Za-z0-9-]*\.ps1|config/settings\.example\.json)\z' -or
                $name -match '(?:^|/)(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])\.') {
                throw 'Unexpected path in the CoreDC suite manifest.'
            }
        } else {
            continue
        }
        if ($files.ContainsKey($name) -or $entry.Value.sha256 -cnotmatch '\A[0-9a-f]{64}\z' -or
            $entry.Value.mode -cne '0644') {
            throw 'Invalid or duplicate CoreDC manifest entry.'
        }
        $files.Add($name, $entry.Value.sha256)
    }
    foreach ($name in @('VERSION.txt', 'config/settings.example.json', 'manuel/Install.ps1',
            'lib/Common.ps1', 'Ad-Shell.ps1', 'Autostart.ps1')) {
        if (-not $files.ContainsKey($name)) { throw "Required CoreDC file missing from manifest: $name" }
    }
    return $files
}

function Save-CoreMsiAsset {
    param($Client, [uri]$Uri, [string]$Path, [long]$Limit)

    $timeout = [Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds(60))
    try {
        for ($hop = 0; $hop -lt 3; $hop++) {
            $hosts = if ($hop -eq 0) { @('github.com') } else {
                @('release-assets.githubusercontent.com', 'objects.githubusercontent.com')
            }
            if ($Uri.Scheme -cne 'https' -or $Uri.Host -notin $hosts -or -not $Uri.IsDefaultPort -or $Uri.UserInfo) {
                throw 'Unexpected release asset host.'
            }
            $request = [Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::Get, $Uri)
            $request.Headers.UserAgent.ParseAdd('Windows-Core-DC-Installer/1')
            $response = $null
            try {
                $response = $Client.SendAsync($request, [Net.Http.HttpCompletionOption]::ResponseHeadersRead,
                    $timeout.Token).GetAwaiter().GetResult()
                if ([int]$response.StatusCode -in 301, 302, 303, 307, 308) {
                    if (-not $response.Headers.Location -or -not $response.Headers.Location.IsAbsoluteUri) {
                        throw 'Unexpected release asset redirect.'
                    }
                    $Uri = $response.Headers.Location
                    continue
                }
                if (-not $response.IsSuccessStatusCode -or $response.Content.Headers.ContentLength -gt $Limit) {
                    throw 'Release asset unavailable or too large.'
                }
                $inputStream = $response.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
                $outputStream = [IO.File]::Open($Path, [IO.FileMode]::CreateNew)
                try {
                    $buffer = [byte[]]::new(65536)
                    $total = 0L
                    while (($count = $inputStream.ReadAsync($buffer, 0, $buffer.Length, $timeout.Token).GetAwaiter().GetResult()) -gt 0) {
                        $total += $count
                        if ($total -gt $Limit) { throw 'Release asset too large.' }
                        $outputStream.Write($buffer, 0, $count)
                    }
                    if ($total -eq 0) { throw 'Release asset is empty.' }
                } finally {
                    $outputStream.Dispose()
                    $inputStream.Dispose()
                }
                return
            } finally {
                if ($response) { $response.Dispose() }
                $request.Dispose()
            }
        }
        throw 'Too many release asset redirects.'
    } finally { $timeout.Dispose() }
}

function Get-CoreVerifiedMsi {
    param($Client, [string]$RepoApi, $Release, $VerifiedTag, $Trust, [string]$Ssh, [string]$Stage,
        [string]$InstalledVersion, [switch]$FirstInstall)

    if ($Trust.PublisherCertificateSha256 -notmatch '\A[0-9a-f]{64}\z') {
        throw 'The local release policy must pin the MSI signing certificate (publisher_certificate_sha256).'
    }
    $encoded = [uri]::EscapeDataString($Release.Tag)
    $published = Get-CoreGitHubJson -Client $Client -Uri "$RepoApi/releases/tags/$encoded" -Stage $Stage
    if ($published.tag_name -cne $Release.Tag -or $published.draft) {
        throw 'The verified tag has no published MSI release.'
    }

    $limits = @{ 'SHA256SUMS.json' = 64KB; 'SHA256SUMS.json.sig' = 16KB; 'CoreDC.msi' = 64MB }
    $locations = @{}
    foreach ($name in $limits.Keys) {
        $assets = @($published.assets | Where-Object { $_.name -ceq $name -and $_.state -ceq 'uploaded' })
        if ($assets.Count -ne 1 -or $assets[0].size -le 0 -or $assets[0].size -gt $limits[$name]) {
            throw "Missing or invalid release asset: $name"
        }
        $assetUri = [uri]$assets[0].browser_download_url
        $expectedPath = "/v4z00/Windows-Core-DC/releases/download/$($Release.Tag)/$name"
        if (-not $assetUri.IsAbsoluteUri -or $assetUri.Host -cne 'github.com' -or
            [uri]::UnescapeDataString($assetUri.AbsolutePath) -cne $expectedPath -or
            $assetUri.Query -or $assetUri.Fragment) {
            throw "Unexpected URL for release asset: $name"
        }
        $locations[$name] = $assetUri
    }

    $manifestPath = Join-Path $Stage 'SHA256SUMS.json'
    $signaturePath = Join-Path $Stage 'SHA256SUMS.json.sig'
    Save-CoreMsiAsset -Client $Client -Uri $locations['SHA256SUMS.json'] -Path $manifestPath -Limit $limits['SHA256SUMS.json']
    Save-CoreMsiAsset -Client $Client -Uri $locations['SHA256SUMS.json.sig'] -Path $signaturePath -Limit $limits['SHA256SUMS.json.sig']
    $manifestText = $utf8.GetString([IO.File]::ReadAllBytes($manifestPath))
    $arguments = '-Y verify -n git -I {0} -f "{1}" -s "{2}"' -f $Trust.Principal, $Trust.Signers, $signaturePath
    if ($Trust.Revoked) { $arguments += ' -r "{0}"' -f $Trust.Revoked }
    $check = Invoke-CoreSshKeygen -Executable $Ssh -Arguments $arguments -Payload $manifestText
    if ($check.ExitCode -ne 0 -or $check.Text -cnotmatch ' (SHA256:[A-Za-z0-9+/]+)\r?(?:\n|\z)' -or
        $Matches[1] -cne $VerifiedTag.Fingerprint) {
        throw 'The MSI manifest was not signed by the verified release signer.'
    }

    $manifest = ConvertFrom-Json -InputObject $manifestText
    $hash = $manifest.files.'CoreDC.msi'
    if ($manifest.schema -cne 'coredc-msi-release-v1' -or $manifest.tag -cne $Release.Tag -or
        $manifest.commit -cne $VerifiedTag.Commit -or $hash -cnotmatch '\A[0-9a-f]{64}\z' -or
        $manifest.publisher_thumbprint -cnotmatch '\A[0-9A-F]{40}\z' -or
        $manifest.product_code -cnotmatch '\A\{[0-9A-F]{8}(?:-[0-9A-F]{4}){3}-[0-9A-F]{12}\}\z' -or
        $manifest.windows_installer_version -cnotmatch '\A[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,5}\z') {
        throw 'The MSI manifest does not describe the verified release.'
    }
    $parts = @($Release.Version.Split('.') | ForEach-Object { [int]$_ })
    $sequence = if ($Release.Channel -eq 'staging') { [int]$Release.Sequence } else { 255 }
    if (($parts | Where-Object { $_ -gt 255 }) -or
        ($Release.Channel -eq 'staging' -and ($sequence -lt 1 -or $sequence -gt 254))) {
        throw 'Release version is outside the MSI version scheme.'
    }
    $msiVersion = [version]$manifest.windows_installer_version
    $expectedVersion = [version]::new($parts[0], $parts[1], ($parts[2] * 256 + $sequence))
    if ($msiVersion -ne $expectedVersion) { throw 'MSI version does not match the release tag.' }
    if ($InstalledVersion -and $msiVersion -lt [version]$InstalledVersion) { throw 'CoreDC downgrade refused.' }
    $msi = Join-Path $Stage 'CoreDC.msi'
    Save-CoreMsiAsset -Client $Client -Uri $locations['CoreDC.msi'] -Path $msi -Limit $limits['CoreDC.msi']
    if ((Get-FileHash -LiteralPath $msi -Algorithm SHA256).Hash -ine $hash) { throw 'MSI SHA-256 mismatch.' }
    if ($FirstInstall) {
        # The verified SSH receipt authenticates these exact bytes before CoreDC.exe exists.
        # Match the embedded certificate even on a machine that has not installed its issuing CA.
        $signature = Get-AuthenticodeSignature -LiteralPath $msi
        if (-not $signature.SignerCertificate -or $signature.Status -in 'NotSigned','HashMismatch' -or
            $signature.SignerCertificate.Thumbprint -ine $manifest.publisher_thumbprint) {
            throw 'The MSI has no matching publisher signature.'
        }
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $pin = [BitConverter]::ToString($sha.ComputeHash($signature.SignerCertificate.RawData)).Replace('-', '') }
        finally { $sha.Dispose() }
        if ($pin -ine $Trust.PublisherCertificateSha256) { throw 'MSI publisher certificate fingerprint mismatch.' }
    } else {
        Test-CoreMsiAuthenticode -Path $msi -PolicyFingerprint $Trust.PublisherCertificateSha256 `
            -ReceiptThumbprint $manifest.publisher_thumbprint
    }
    $properties = Get-CoreMsiProperties $msi
    if ($properties.ProductVersion -cne $msiVersion.ToString() -or
        $properties.ProductCode -ine $manifest.product_code -or
        $properties.UpgradeCode -ine '{C82957F7-8182-4E16-ACC6-7A8EF4EC25B3}') {
        throw 'MSI ProductCode, ProductVersion or UpgradeCode does not match the CoreDC release.'
    }
    $candidate = [pscustomobject]@{
        Tag = $Release.Tag; Commit = $VerifiedTag.Commit; MsiVersion = $msiVersion.ToString()
        ProductCode = $properties.ProductCode; Sha256 = $hash; Path = $msi
    }
    if ($FirstInstall) {
        $candidate | Add-Member -NotePropertyName PublisherThumbprint -NotePropertyValue $manifest.publisher_thumbprint
    }
    return $candidate
}

function Test-CoreMsiAuthenticode {
    param([string]$Path, [string]$PolicyFingerprint, [string]$ReceiptThumbprint)

    $verifier = Join-Path $PSScriptRoot 'CoreDC.exe'
    if (-not (Test-Path -LiteralPath $verifier -PathType Leaf)) {
        throw 'The installed CoreDC.exe is required to verify the MSI Authenticode signature.'
    }
    & $verifier verify-msi-signature $Path $PolicyFingerprint $ReceiptThumbprint
    if ($LASTEXITCODE -ne 0) { throw 'MSI Authenticode signature invalid or unexpected publisher.' }
}

function Get-CoreMsiProperties {
    param([string]$Path)

    $installer = New-Object -ComObject WindowsInstaller.Installer
    $database = $null
    try {
        $database = $installer.GetType().InvokeMember('OpenDatabase', 'InvokeMethod', $null, $installer, @($Path, 0))
        $values = @{}
        foreach ($name in 'ProductCode', 'ProductVersion', 'UpgradeCode') {
            $query = 'SELECT `Value` FROM `Property` WHERE `Property` = ''{0}''' -f $name
            $view = $database.GetType().InvokeMember('OpenView', 'InvokeMethod', $null, $database, @($query))
            $record = $null
            try {
                $null = $view.GetType().InvokeMember('Execute', 'InvokeMethod', $null, $view, $null)
                $record = $view.GetType().InvokeMember('Fetch', 'InvokeMethod', $null, $view, $null)
                if (-not $record) { throw "Missing MSI property: $name" }
                $values[$name] = $record.GetType().InvokeMember('StringData', 'GetProperty', $null, $record, @(1))
            } finally {
                if ($record) { $null = [Runtime.InteropServices.Marshal]::ReleaseComObject($record) }
                $null = [Runtime.InteropServices.Marshal]::ReleaseComObject($view)
            }
        }
        return $values
    } finally {
        if ($database) { $null = [Runtime.InteropServices.Marshal]::ReleaseComObject($database) }
        $null = [Runtime.InteropServices.Marshal]::ReleaseComObject($installer)
    }
}

function Invoke-CoreMsiUpdate {
    param($Candidate, [string]$Channel, [int]$ParentId, [string]$ParentStart, [string]$InstalledVersion,
        [string]$InstallerLog, $Result)

    $parent = Get-Process -Id $ParentId -ErrorAction SilentlyContinue
    if ($parent -and $parent.StartTime.ToUniversalTime().Ticks.ToString() -ceq $ParentStart) {
        if (-not $parent.WaitForExit(15000)) { throw 'Close the previous CoreDC.exe before updating.' }
    }

    $program = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'CoreDC'
    $mutex = [Threading.Mutex]::new($false, 'Global\CoreDC.UpdateSettings')
    $locked = $false
    try {
        try { $locked = $mutex.WaitOne(0) }
        catch [Threading.AbandonedMutexException] {
            $locked = $true
            throw 'An earlier CoreDC update was interrupted; verify the installed version before retrying.'
        }
        if (-not $locked) { throw 'Another CoreDC update or configuration change is running.' }
        $runner = Join-Path $program 'CoreDC.exe'
        $settings = & $runner config get --json | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0 -or $settings.mode -notin 'auto','pinned' -or $settings.channel -cne $Channel -or
            ($settings.mode -eq 'pinned' -and $settings.tag -cne $Candidate.Tag)) {
            throw 'The local update mode, channel or pin no longer allows this update.'
        }
        $installed = & $runner version --json | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0 -or $installed.msi_version -cne $InstalledVersion) {
            throw 'The installed CoreDC version changed; check again before applying.'
        }
        if ([version]$Candidate.MsiVersion -le [version]$installed.msi_version) {
            $result.status = 'current'
            return
        }

        # Windows Installer serializes the actual transaction, including win_package.
        $msiexec = Join-Path ([Environment]::SystemDirectory) 'msiexec.exe'
        $arguments = '/i "{0}" /qn /norestart REBOOT=ReallySuppress /l*v "{1}"' -f $Candidate.Path, $InstallerLog
        $installer = Start-Process -FilePath $msiexec -ArgumentList $arguments -Wait -PassThru
        $result.installer_exit = $installer.ExitCode
        if ($installer.ExitCode -eq 3010) {
            $result.status = 'restart_required'
            return
        }
        if ($installer.ExitCode -ne 0) { throw "Windows Installer failed with exit code $($installer.ExitCode)." }
        & $runner setup | Out-Null
        $result.setup_exit = $LASTEXITCODE
        if ($LASTEXITCODE -ne 0) { throw 'Files were upgraded, but coredc setup failed.' }
        $result.status = 'success'
    } finally {
        if ($locked) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}

function Install-CoreVerifiedMsi {
    param($Candidate, [string]$TrustDirectory, [string]$StagedTrust, [string]$Publisher)

    $runner = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'CoreDC\CoreDC.exe'
    $mutex = [Threading.Mutex]::new($false, 'Global\CoreDC.UpdateSettings')
    $locked = $false
    try {
        try { $locked = $mutex.WaitOne(0) }
        catch [Threading.AbandonedMutexException] {
            $locked = $true
            throw 'An earlier CoreDC installation was interrupted; verify the installed version before retrying.'
        }
        if (-not $locked) { throw 'Another CoreDC update or configuration change is running.' }
        if (Test-Path -LiteralPath $TrustDirectory) {
            $policy = Get-CoreTrustRule $TrustDirectory 'stable'
            if ($policy.PublisherCertificateSha256 -ine $Publisher -or $StagedTrust) {
                throw 'The local release trust changed; retry with the controller policy.'
            }
        }
        if (Test-Path -LiteralPath $runner) {
            $installed = & $runner version --json | ConvertFrom-Json
            if ($LASTEXITCODE -ne 0 -or $installed.product_code -ine $Candidate.ProductCode -or
                $installed.msi_version -cne $Candidate.MsiVersion) {
                throw 'CoreDC is already installed. Use its configured updater or Ansible.'
            }
        } else {
            $msiexec = Join-Path ([Environment]::SystemDirectory) 'msiexec.exe'
            $arguments = '/i "{0}" /qn /norestart REBOOT=ReallySuppress' -f $Candidate.Path
            $process = Start-Process -FilePath $msiexec -ArgumentList $arguments -Wait -PassThru
            if ($process.ExitCode -ne 0) { throw "Windows Installer returned $($process.ExitCode); setup was not started." }
        }
        & $runner verify-msi-signature $Candidate.Path $Publisher $Candidate.PublisherThumbprint
        if ($LASTEXITCODE -ne 0) { throw 'The packaged CoreDC verifier rejected the MSI publisher signature.' }
        if ($StagedTrust) { Publish-CoreBootstrapTrust $StagedTrust $TrustDirectory }
        else { $null = Get-CoreTrustRule $TrustDirectory 'stable' }
        & $runner setup
        if ($LASTEXITCODE -ne 0) { throw 'The MSI was installed, but CoreDC setup failed.' }
    } finally {
        if ($locked) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}

function Save-CoreSuite {
    param($Client, [string]$RepoApi, [string]$Ref, [string]$Stage, [securestring]$Token,
        [string]$ExpectedHash, [string]$VerifiedCommit)

    if ($VerifiedCommit) { $Ref = $VerifiedCommit }
    $encodedRef = [uri]::EscapeDataString($Ref)
    $sha = (Get-CoreGitHubJson -Client $Client -Uri "$RepoApi/commits/$encodedRef" -Stage $Stage -Token $Token).sha
    if ($sha -cnotmatch '\A[0-9a-f]{40}\z' -or ($Ref -match '\A[0-9a-f]{40}\z' -and $sha -ne $Ref)) {
        throw 'GitHub did not resolve the requested commit.'
    }
    $accept = if ($Token) { 'application/vnd.github.raw' } else { 'application/octet-stream' }
    $source = if ($Token) { "$RepoApi/contents" } else { "https://raw.githubusercontent.com/v4z00/Windows-Core-DC/$sha" }
    $suffix = if ($Token) { "?ref=$sha" } else { '' }
    $manifestPath = Join-Path $Stage 'SHA256SUMS.json'
    Save-CoreGitHubFile -Client $Client -Uri "$source/SHA256SUMS.json$suffix" -Accept $accept -Path $manifestPath -Token $Token
    $manifestHash = (Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash
    if ($ExpectedHash -and $ExpectedHash -ne $manifestHash) {
        throw 'CoreDC manifest SHA-256 does not match the trusted digest.'
    }
    try {
        $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        throw 'Invalid CoreDC SHA-256 manifest JSON.'
    }
    $files = Get-CoreSuiteFileMap $manifest
    foreach ($name in ($files.Keys | Sort-Object)) {
        $relative = if ($name -eq 'VERSION.txt') { $name } else { "src/CoreDCSuite/$name" }
        $destination = Join-Path $Stage $relative
        $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $destination))
        Save-CoreGitHubFile -Client $Client -Uri "$source/$relative$suffix" -Accept $accept -Path $destination -Token $Token
        if ((Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash -ne $files[$name]) {
            throw "CoreDC file SHA-256 mismatch: $relative"
        }
    }
    return [pscustomobject]@{ Commit = $sha; ManifestSha256 = $manifestHash }
}

if ($env:OS -ne 'Windows_NT') { throw 'Windows is required.' }
if ($BootstrapMsi) {
    $user = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $user.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Open Windows PowerShell as an administrator to install CoreDC.'
    }
    if ($VerifyMsi -or $VerifyRelease -or $ApplyVerifiedMsi -or $KeepVerifiedMsi -or $Private -or
        $LatestChannel -ne 'stable' -or $NoAutostart -or $InstalledMsiVersion -or $Json) {
        throw '-BootstrapMsi installs only a public Stable MSI and cannot be combined with update or source options.'
    }
    $VerifyMsi = $true
} elseif ($StableFingerprint -or $StagingFingerprint -or $PublisherFingerprint) {
    throw 'Fingerprint parameters are only supported with -BootstrapMsi.'
}
if (($KeepVerifiedMsi -or $ApplyVerifiedMsi -or $InstalledMsiVersion -or $Json) -and -not $VerifyMsi) {
    throw 'MSI options require -VerifyMsi.'
}
if ($ApplyVerifiedMsi -and (-not $UpdateParentId -or -not $UpdateParentStart -or
    -not $UpdateRunId -or -not $InstalledMsiVersion -or $KeepVerifiedMsi -or $Json)) {
    throw 'MSI apply requires an installed CoreDC invocation.'
}
if ($VerifyMsi) {
    if ($VerifyRelease -or $Private) { throw '-VerifyMsi uses the anonymous public release and verifies its tag.' }
    $VerifyRelease = $true
}
if ($env:CORE_DC_CONFIG -and -not ($PrepareOnly -or $VerifyRelease)) {
    throw 'Use -PrepareOnly and the native installer when CORE_DC_CONFIG is configured.'
}
$selection = $PSCmdlet.ParameterSetName
if ($VerifyRelease -and ($selection -in @('Branch', 'Commit') -or $ManifestSha256 -or $PrepareOnly)) {
    throw '-VerifyRelease requires a release tag, version or channel and local SSH release trust.'
}
if ($LatestChannel -eq 'staging' -and -not $VerifyRelease) {
    throw 'Select an exact staging tag for installation.'
}
if ($selection -in @('Branch', 'Commit') -and -not ($ManifestSha256 -or $PrepareOnly)) {
    throw "Use -ManifestSha256 or -PrepareOnly with -Branch or -Commit. $releaseHelp"
}
$ref = switch ($PSCmdlet.ParameterSetName) {
    Branch { "refs/heads/$Branch" }
    Commit { $Commit.ToLowerInvariant() }
}
$release = switch ($selection) {
    Tag { Get-CoreReleaseTag $Tag }
    Version { Get-CoreReleaseTag "v$Version" }
}
if ($selection -in @('Tag', 'Version') -and -not $release) {
    throw "Use a stable vX.Y.Z tag or a staging/vX.Y.Z-test.N tag. $releaseHelp"
}
$requiresStagingSignature = $release.Channel -ceq 'staging' -and -not $PrepareOnly
if ($BootstrapMsi -and $requiresStagingSignature) { throw '-BootstrapMsi installs only a Stable MSI.' }

$programData = [Environment]::GetFolderPath('CommonApplicationData')
if ($BootstrapMsi) {
    for ($ancestor = [IO.DirectoryInfo]::new($programData); $ancestor; $ancestor = $ancestor.Parent) {
        Assert-CoreTrustAcl $ancestor.FullName -Directory -ParentOnly
    }
}
$stage = Join-Path $programData ('CoreDC-package-' + [guid]::NewGuid().ToString('N'))
$trustDirectory = Join-Path $programData 'CoreDCSuite/release-trust'
$minimumKey = Get-CoreVersionKey $bootstrapMinimum
$keepStage = $false
$stageCreated = $false
$result = $null
if ($ApplyVerifiedMsi) {
    $program = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'CoreDC'
    if (-not $PSScriptRoot.Equals($program, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Apply can only be run using the installed CoreDC updater.'
    }
    $state = Join-Path $programData 'CoreDCSuite'
    Assert-CoreTrustAcl $state -Directory
    $logs = Join-Path $state 'logs'
    if (-not (Test-Path -LiteralPath $logs)) { Initialize-CoreStageDirectory $logs }
    Assert-CoreTrustAcl $logs -Directory
    $resultPath = Join-Path $logs "update-$UpdateRunId.json"
    $installerLog = Join-Path $logs "msi-update-$UpdateRunId.log"
    $result = [ordered]@{ run_id = $UpdateRunId; tag = $null; status = 'verification_failed'; installer_exit = $null; setup_exit = $null }
}
try {
    Initialize-CoreStageDirectory $stage
    $stageCreated = $true
    Add-Type -AssemblyName System.Net.Http
    $handler = [Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect = $false
    $handler.UseCookies = $false
    $client = [Net.Http.HttpClient]::new($handler)
    $client.MaxResponseContentBufferSize = 2MB
    $client.Timeout = [TimeSpan]::FromSeconds(30)
    $token = $null
    $newTrust = $null
    try {
        if ($Private) {
            $token = Read-Host 'GitHub fine-grained token (Contents: Read-only)' -AsSecureString
            if (-not $token -or $token.Length -eq 0) { throw 'A token is required with -Private.' }
        }
        $repoApi = 'https://api.github.com/repos/v4z00/Windows-Core-DC'
        $verified = $null
        $trust = $null
        # A pinned manifest is an additional check for Staging installation.
        if (-not $ref -and (-not $ManifestSha256 -or $requiresStagingSignature)) {
            $ssh = Get-CoreSshKeygen
            $hasPolicy = Test-Path -LiteralPath (Join-Path $trustDirectory 'policy.json')
            if ($BootstrapMsi -and -not $ssh) {
                throw 'CoreDC setup requires Windows OpenSSH Client with ssh-keygen -Y verify.'
            }
            if ($BootstrapMsi -and -not (Test-Path -LiteralPath $trustDirectory)) {
                $newTrust = Get-CoreBootstrapTrust $stage @($StableFingerprint, $StagingFingerprint, $PublisherFingerprint)
                $trust = $newTrust
            } elseif ($ssh -and ($hasPolicy -or $BootstrapMsi)) {
                $channel = if ($release) { $release.Channel } else { $LatestChannel }
                $trust = Get-CoreTrustRule $trustDirectory $channel
            } elseif (-not $PrepareOnly) {
                throw 'Windows OpenSSH with ssh-keygen -Y verify and a provisioned release trust policy are required for signed installation.'
            }
        }
        if ($selection -eq 'Latest') {
            # Resolve the selected exact ref again before verifying.
            $prefix = if ($LatestChannel -eq 'staging') { 'refs/tags/staging/v' } else { 'refs/tags/v' }
            $refs = Get-CoreGitHubJson -Client $client -Uri "$repoApi/git/matching-$prefix" -Stage $stage -Token $token
            $candidates = foreach ($entry in $refs) {
                if ($entry.ref -isnot [string] -or -not $entry.ref.StartsWith($prefix, [StringComparison]::Ordinal)) { continue }
                $candidate = Get-CoreReleaseTag $entry.ref.Substring('refs/tags/'.Length)
                if ($candidate -and $candidate.Channel -ceq $LatestChannel -and
                    ($PrepareOnly -or [string]::CompareOrdinal($candidate.Key, $minimumKey) -ge 0)) { $candidate }
            }
            foreach ($candidate in ($candidates | Sort-Object -Property Key -Descending)) {
                if ($trust) {
                    if ([string]::CompareOrdinal($candidate.Key, $trust.Minimum) -lt 0) { break }
                    try {
                        $verified = Resolve-CoreSignedRelease -Client $client -RepoApi $repoApi -Release $candidate `
                            -Stage $stage -Token $token -Ssh $ssh -Trust $trust
                    } catch [IO.InvalidDataException] {
                        if ($VerifyRelease) { throw }
                        continue
                    }
                }
                $release = $candidate
                break
            }
            if (-not $release) { throw "No eligible $LatestChannel release tag was found." }
        } elseif ($trust) {
            $verified = Resolve-CoreSignedRelease -Client $client -RepoApi $repoApi -Release $release `
                -Stage $stage -Token $token -Ssh $ssh -Trust $trust
        }
        if ($VerifyRelease) {
            if (-not $verified) { throw 'An independently verified SSH release tag is required.' }
            if ($VerifyMsi) {
                $msi = Get-CoreVerifiedMsi -Client $client -RepoApi $repoApi -Release $release `
                    -VerifiedTag $verified -Trust $trust -Ssh $ssh -Stage $stage -InstalledVersion $InstalledMsiVersion `
                    -FirstInstall:$BootstrapMsi
                if ($BootstrapMsi) {
                    if ($PSCmdlet.ShouldProcess($msi.Tag, 'Install the verified CoreDC MSI and initialize CoreDC')) {
                        Install-CoreVerifiedMsi $msi $trustDirectory $newTrust.Directory $trust.PublisherCertificateSha256
                    }
                    return
                }
                if ($ApplyVerifiedMsi) {
                    $result.tag = $msi.Tag
                    $result.status = 'skipped'
                    if ($PSCmdlet.ShouldProcess($msi.Tag, 'Install the verified CoreDC MSI')) {
                        $result.status = 'failed'
                        Invoke-CoreMsiUpdate -Candidate $msi -Channel $release.Channel -ParentId $UpdateParentId `
                            -ParentStart $UpdateParentStart -InstalledVersion $InstalledMsiVersion `
                            -InstallerLog $installerLog -Result $result
                    }
                    return
                }
                if ($KeepVerifiedMsi) { $keepStage = $true }
                else { $msi.Path = $null }
                if ($Json) { return ($msi | ConvertTo-Json -Compress) }
                return $msi
            }
            return [pscustomobject]@{
                Tag = $release.Tag
                Channel = $release.Channel
                Version = $release.Version
                Commit = $verified.Commit
                TagObjectId = $verified.TagObjectId
                Fingerprint = $verified.Fingerprint
            }
        }
        if ($release) { $ref = "refs/tags/$($release.Tag)" }
        if (-not ($verified -or $ManifestSha256)) {
            if (-not $PrepareOnly) { throw 'No independent release trust anchor is available.' }
            Write-Warning "Preparing source without an independent trust anchor. Review or independently authenticate it before use. $releaseHelp"
        }
        $package = Save-CoreSuite -Client $client -RepoApi $repoApi -Ref $ref -Stage $stage -Token $token `
            -ExpectedHash $ManifestSha256 -VerifiedCommit $verified.Commit
    } finally {
        if ($token) { $token.Dispose(); $token = $null }
        $client.Dispose()
    }
    $suite = Join-Path $stage 'src/CoreDCSuite'
    $resolvedVersion = (Get-Content -LiteralPath (Join-Path $stage 'VERSION.txt') -Raw -Encoding UTF8).Trim()
    if ($resolvedVersion.Length -ge 70 -or $resolvedVersion -cnotmatch "\A$versionPattern\z" -or
        ($release -and $resolvedVersion -cne $release.Version)) {
        throw 'The selected package does not match the requested version.'
    }
    $resolvedTag = if ($release) { $release.Tag } else { '(none)' }
    $channel = if ($release) { $release.Channel } else { '(none)' }
    $evidence = if ($verified) { "SSH signer $($verified.Fingerprint)" }
        elseif ($ManifestSha256) { "pinned manifest SHA-256 $($package.ManifestSha256)" }
        else { "unanchored manifest SHA-256 $($package.ManifestSha256)" }
    if ($verified -and $ManifestSha256) { $evidence += ", pinned manifest SHA-256 $($package.ManifestSha256)" }
    Write-Information "CoreDC $resolvedVersion, tag $resolvedTag, commit $($package.Commit), channel $channel, $evidence" -InformationAction Continue
    if ($PrepareOnly) {
        if ($PSCmdlet.ShouldProcess($suite, 'Keep CoreDC source for offline signing or review')) {
            $keepStage = $true
            Write-Output $suite
        }
        return
    }
    if ([string]::CompareOrdinal((Get-CoreVersionKey $resolvedVersion), $minimumKey) -lt 0) {
        throw 'Use -PrepareOnly for pre-bootstrap releases and follow the native installation and backup instructions.'
    }
    if ((Get-ExecutionPolicy) -eq 'AllSigned') {
        foreach ($scriptFile in Get-ChildItem -LiteralPath $suite -Recurse -Filter '*.ps1' -File) {
            if ((Get-AuthenticodeSignature -LiteralPath $scriptFile.FullName).Status -ne 'Valid') {
                throw 'AllSigned requires signed suite code. Use -PrepareOnly and the central signing workflow.'
            }
        }
    }
    if ($PSCmdlet.ShouldProcess($TargetPath, 'Install verified CoreDC suite')) {
        $mutex = [Threading.Mutex]::new($false, 'Global\v4z00.Windows-Core-DC.Install')
        $locked = $false
        try {
            try {
                $locked = $mutex.WaitOne(0)
            } catch [Threading.AbandonedMutexException] {
                $locked = $true
                throw 'An earlier CoreDC install was interrupted. Inspect the target and install-backups before retrying.'
            }
            if (-not $locked) { throw 'Another CoreDC GitHub installation is in progress.' }
            Copy-Item -LiteralPath (Join-Path $suite 'config/settings.example.json') -Destination (Join-Path $suite 'config/settings.json')
            & (Join-Path $suite 'manuel/Install.ps1') -TargetPath $TargetPath -NoAutostart:$NoAutostart -Confirm:$false
        } finally {
            if ($locked) { $mutex.ReleaseMutex() }
            $mutex.Dispose()
        }
    }
} catch {
    if ($result) {
        $result.error_type = $_.Exception.GetBaseException().GetType().Name
        exit 1
    }
    # Keep the error and follow-up visible without dumping remote response bodies or credentials.
    Write-Warning $releaseHelp
    throw
} finally {
    try {
        if ($result) {
            $temporary = "$resultPath.tmp"
            [IO.File]::WriteAllText($temporary, ($result | ConvertTo-Json -Compress), $utf8)
            [IO.File]::Move($temporary, $resultPath)
        }
    } finally {
        if ($stageCreated -and -not $keepStage) {
            Remove-Item -LiteralPath $stage -Recurse -Force -WhatIf:$false -Confirm:$false
        }
    }
}
