#Requires -Version 5.1
#Requires -RunAsAdministrator
[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Branch')]
param(
    [Parameter(ParameterSetName = 'Branch')]
    [ValidatePattern('\A[A-Za-z0-9][A-Za-z0-9._/-]*\z')]
    [string]$Branch = 'main',
    [Parameter(Mandatory, ParameterSetName = 'Tag')]
    [ValidatePattern('\A[A-Za-z0-9][A-Za-z0-9._/-]*\z')]
    [string]$Tag,
    [Parameter(Mandatory, ParameterSetName = 'Version')]
    [ValidatePattern('\A\d+\.\d+\.\d+\z')]
    [string]$Version,
    [Parameter(Mandatory, ParameterSetName = 'Commit')]
    [ValidatePattern('\A[0-9a-f]{40}\z')]
    [string]$Commit,
    [ValidatePattern('\A[0-9a-f]{64}\z')]
    [string]$ManifestSha256,
    [ValidatePattern('\A[A-Za-z]:\\[^:*?"<>|\x00-\x1f]+\z')]
    [string]$TargetPath = 'C:\CoreDCSuite',
    [switch]$Private,
    [switch]$PrepareOnly,
    [switch]$NoAutostart
)

$ErrorActionPreference = 'Stop'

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
    param($Client, [uri]$Uri, [string]$Accept, [string]$Path, [securestring]$Token)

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
            } finally {
                [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($secret)
            }
        }
        try {
            $response = $Client.SendAsync($request).GetAwaiter().GetResult()
        } catch {
            throw 'GitHub download failed. Check HTTPS connectivity and response size.'
        }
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

function Save-CoreSuite {
    param($Client, [string]$RepoApi, [string]$Ref, [string]$Stage, [securestring]$Token, [string]$ExpectedHash)

    $resolvedPath = Join-Path $Stage 'commit.json'
    $encodedRef = [uri]::EscapeDataString($Ref)
    Save-CoreGitHubFile $Client "$RepoApi/commits/$encodedRef" 'application/vnd.github+json' $resolvedPath $Token
    $sha = (Get-Content -LiteralPath $resolvedPath -Raw -Encoding UTF8 | ConvertFrom-Json).sha
    if ($sha -cnotmatch '\A[0-9a-f]{40}\z' -or ($Ref -match '\A[0-9a-f]{40}\z' -and $sha -ne $Ref)) {
        throw 'GitHub did not resolve the requested commit.'
    }
    $accept = if ($Token) { 'application/vnd.github.raw' } else { 'application/octet-stream' }
    $source = if ($Token) { "$RepoApi/contents" } else { "https://raw.githubusercontent.com/v4z00/Windows-Core-DC/$sha" }
    $suffix = if ($Token) { "?ref=$sha" } else { '' }
    $manifestPath = Join-Path $Stage 'SHA256SUMS.json'
    Save-CoreGitHubFile $Client "$source/SHA256SUMS.json$suffix" $accept $manifestPath $Token
    $manifestHash = (Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash
    if ($ExpectedHash -and $ExpectedHash -ne $manifestHash) {
        throw 'CoreDC manifest SHA-256 does not match the trusted digest.'
    }
    $files = Get-CoreSuiteFileMap (Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json)
    foreach ($name in ($files.Keys | Sort-Object)) {
        $relative = if ($name -eq 'VERSION.txt') { $name } else { "src/CoreDCSuite/$name" }
        $destination = Join-Path $Stage $relative
        $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $destination))
        Save-CoreGitHubFile $Client "$source/$relative$suffix" $accept $destination $Token
        if ((Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash -ne $files[$name]) {
            throw "CoreDC file SHA-256 mismatch: $relative"
        }
    }
    return [pscustomobject]@{ Commit = $sha; ManifestSha256 = $manifestHash }
}

if ($env:OS -ne 'Windows_NT') { throw 'Windows is required.' }
if ($env:CORE_DC_CONFIG -and -not $PrepareOnly) {
    throw 'Use -PrepareOnly and the native installer when CORE_DC_CONFIG is configured.'
}
$ref = switch ($PSCmdlet.ParameterSetName) {
    Tag { "refs/tags/$Tag" }
    Version { "refs/tags/v$Version" }
    Commit { $Commit.ToLowerInvariant() }
    default { "refs/heads/$Branch" }
}

$stage = Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) ('CoreDC-package-' + [guid]::NewGuid().ToString('N'))
$keepStage = $false
$stageCreated = $false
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
    try {
        if ($Private) {
            $token = Read-Host 'GitHub fine-grained token (Contents: Read-only)' -AsSecureString
            if (-not $token -or $token.Length -eq 0) { throw 'A token is required with -Private.' }
        }
        $package = Save-CoreSuite $client 'https://api.github.com/repos/v4z00/Windows-Core-DC' $ref $stage $token $ManifestSha256
    } finally {
        if ($token) { $token.Dispose(); $token = $null }
        $client.Dispose()
    }
    $suite = Join-Path $stage 'src/CoreDCSuite'
    $resolvedVersion = (Get-Content -LiteralPath (Join-Path $stage 'VERSION.txt') -Raw -Encoding UTF8).Trim()
    if ($resolvedVersion -notmatch '\A\d+\.\d+\.\d+\z' -or ($Version -and $resolvedVersion -ne $Version)) {
        throw 'The selected package does not match the requested version.'
    }
    Write-Information "CoreDC $resolvedVersion, commit $($package.Commit), manifest SHA-256 $($package.ManifestSha256)" -InformationAction Continue
    if ($PrepareOnly) {
        if ($PSCmdlet.ShouldProcess($suite, 'Keep verified CoreDC source for offline signing or review')) {
            $keepStage = $true
            Write-Output $suite
        }
        return
    }
    if ([version]$resolvedVersion -lt [version]'0.1.14') {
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
} finally {
    if ($stageCreated -and -not $keepStage) {
        Remove-Item -LiteralPath $stage -Recurse -Force -WhatIf:$false -Confirm:$false
    }
}
