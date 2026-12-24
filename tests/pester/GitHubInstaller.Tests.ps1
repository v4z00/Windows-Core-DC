BeforeAll {
    Add-Type -AssemblyName System.Net.Http
    $script:repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
    $tokens = $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $script:repoRoot 'install.ps1'), [ref]$tokens, [ref]$errors)
    if ($errors.Count) { throw $errors[0] }
    # Load the actual helpers separately so Pester can replace external operations.
    # The entry point then runs with its original parameter binding and control flow.
    $entry = @($ast.ParamBlock.Attributes | ForEach-Object { $_.Extent.Text })
    $entry += $ast.ParamBlock.Extent.Text
    foreach ($definition in $ast.EndBlock.Statements) {
        if ($definition -is [Management.Automation.Language.FunctionDefinitionAst]) {
            . ([scriptblock]::Create($definition.Extent.Text))
        } else {
            $entry += $definition.Extent.Text
        }
    }
    $script:install = [scriptblock]::Create($entry -join "`n")

    function Add-CoreReleaseFixture {
        param(
            [string]$Tag,
            [string]$Channel = 'stable',
            [hashtable]$Override = @{},
            [switch]$Unsigned,
            [switch]$ForeignKey,
            [switch]$SignatureInMessage
        )

        $metadata = [ordered]@{
            schema = 'ansible-controller-release-v1'
            module = 'CoreDC'
            origin = 'https://github.com/v4z00/windows-core-dc.git'
            channel = $Channel
            tag = $Tag
        }
        foreach ($field in $Override.Keys) { $metadata[$field] = $Override[$field] }
        $message = ($metadata | ConvertTo-Json -Compress) + "`n"
        $header = "object $script:sha`ntype commit`ntag $Tag`ntagger Fixture <fixture@example.invalid> 1704067200 +0000`n`n"
        $payload = $header + $message
        $signature = if ($Unsigned) { $null } else {
            # The actual OpenSSH process is mocked; tag framing and Git identity are real.
            $armor = if ($ForeignKey) { 'Zm9yZWlnbg==' } else { 'dHJ1c3RlZA==' }
            "-----BEGIN SSH SIGNATURE-----`n$armor`n-----END SSH SIGNATURE-----`n"
        }
        $content = $payload + $signature
        $encoding = [Text.UTF8Encoding]::new($false)
        $size = $encoding.GetByteCount($content)
        $hash = [Security.Cryptography.SHA1]::Create()
        try {
            $objectId = [BitConverter]::ToString($hash.ComputeHash($encoding.GetBytes("tag $size`0$content")))
            $objectId = $objectId.Replace('-', '').ToLowerInvariant()
        } finally {
            $hash.Dispose()
        }
        $reference = @{
            ref = "refs/tags/$Tag"
            object = @{ sha = $objectId; type = 'tag' }
        }
        $script:tagRefs[$Tag] = $reference
        $apiMessage = if ($SignatureInMessage) { $message + $signature } else { $message }
        $verification = if ($SignatureInMessage) {
            @{ payload = $null; signature = $null }
        } else {
            # GitHub's verification verdict is not a trusted signature decision.
            @{ payload = $payload; signature = $signature; verified = $true }
        }
        $script:tagObjects[$objectId] = @{
            sha = $objectId
            tag = $Tag
            object = @{ sha = $script:sha; type = 'commit' }
            tagger = @{ name = 'Fixture'; email = 'fixture@example.invalid'; date = '2024-01-01T00:00:00Z' }
            message = $apiMessage
            verification = $verification
        }
    }
}

Describe 'GitHub package integrity' {
    BeforeEach {
        $script:sha = 'a' * 40
        $script:fixture = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null = [IO.Directory]::CreateDirectory($script:fixture)
        $script:fixtureFiles = [ordered]@{}
        $script:fixtureBodies = @{}
        foreach ($name in @('VERSION.txt', 'src/CoreDCSuite/config/settings.example.json',
                'src/CoreDCSuite/manuel/Install.ps1', 'src/CoreDCSuite/lib/Common.ps1',
                'src/CoreDCSuite/Ad-Shell.ps1', 'src/CoreDCSuite/Autostart.ps1')) {
            $script:fixtureBodies[$name] = switch ($name) {
                'VERSION.txt' { '0.1.15' }
                'src/CoreDCSuite/manuel/Install.ps1' { "throw 'The mocked package must not invoke the native installer.'" }
                default { 'fixture ' + $name }
            }
            $content = [Text.Encoding]::UTF8.GetBytes($script:fixtureBodies[$name])
            $digest = [Security.Cryptography.SHA256]::Create()
            try {
                $hash = [BitConverter]::ToString($digest.ComputeHash($content)).Replace('-', '').ToLowerInvariant()
            } finally { $digest.Dispose() }
            $script:fixtureFiles[$name] = @{ sha256 = $hash; mode = '0644' }
        }
        $script:corrupt = $false
        $script:resolvedCommit = $script:sha
        $script:tagRefs = @{}
        $script:tagObjects = @{}
        $script:trustDirectory = Join-Path $script:fixture 'trust'
        $null = [IO.Directory]::CreateDirectory($script:trustDirectory)
        $script:stableSigner = Join-Path $script:trustDirectory 'stable-signers'
        $script:stagingSigner = Join-Path $script:trustDirectory 'staging-signers'
        $script:revokedFile = Join-Path $script:trustDirectory 'revoked'
        $script:policyFile = Join-Path $script:trustDirectory 'policy.json'
        $policy = @{
            schema = 1
            generation = 1
            modules = @{
                CoreDC = @{
                    url = 'https://github.com/v4z00/windows-core-dc.git'
                    stable = @{ minimum = 'v0.1.15'; allowed_signers = 'stable-signers'; revoked = 'revoked' }
                    staging = @{
                        minimum = 'staging/v0.1.15-test.2'
                        allowed_signers = 'staging-signers'
                        revoked = 'revoked'
                    }
                }
            }
        }
        [IO.File]::WriteAllText($script:policyFile, ($policy | ConvertTo-Json -Depth 6))
        [IO.File]::WriteAllText($script:stableSigner, "coredc-stable ssh-ed25519 fixture`n")
        [IO.File]::WriteAllText($script:stagingSigner, "coredc-staging ssh-ed25519 fixture`n")
        [IO.File]::WriteAllText($script:revokedFile, "ssh-ed25519 revoked-fixture`n")
        $script:manifestPath = Join-Path $script:fixture 'expected-manifest.json'
        [IO.File]::WriteAllText($script:manifestPath, (
            @{ schema = 1; profile = 'CoreDC'; files = $script:fixtureFiles } | ConvertTo-Json -Depth 4
        ))
        $script:manifestHash = (Get-FileHash -LiteralPath $script:manifestPath).Hash.ToLowerInvariant()
        Mock Join-Path { [IO.Path]::Combine($script:fixture, $ChildPath) } -ParameterFilter {
            $ChildPath -like 'CoreDC-package-*'
        }
        Mock Join-Path { $script:trustDirectory } -ParameterFilter { $ChildPath -eq 'CoreDCSuite/release-trust' }
        Mock Get-CoreSshKeygen { [IO.Path]::Combine($script:fixture, 'ssh-keygen.exe') }
        Mock Initialize-CoreStageDirectory { $null = [IO.Directory]::CreateDirectory($Path) }
        Mock Get-ExecutionPolicy { 'RemoteSigned' }
        Mock Assert-CoreTrustAcl {
            if (-not $Directory) { Get-Item -LiteralPath $Path }
        }
        Mock Invoke-CoreSshKeygen {
            $signaturePath = [regex]::Match($Arguments, ' -s "([^"]+)"').Groups[1].Value
            $signature = [IO.File]::ReadAllText($signaturePath)
            if ($signature -match 'Zm9yZWlnbg==') {
                return [pscustomobject]@{ ExitCode = 1; Text = 'Signature verification failed' }
            }
            if ($signature -notmatch 'dHJ1c3RlZA==') { throw 'Unexpected signature fixture' }
            [pscustomobject]@{ ExitCode = 0; Text = "Good signature with ED25519 key SHA256:Zml4dHVyZQ`n" }
        }
        Mock Save-CoreGitHubFile {
            if ($Uri.AbsolutePath -like '*/git/matching-refs/tags/v') {
                $body = ConvertTo-Json -InputObject @($script:tagRefs.Values) -Depth 5
            } elseif ($Uri.AbsolutePath -match '/git/refs/tags/(.+)$') {
                $tag = [uri]::UnescapeDataString($Matches[1])
                if (-not $script:tagRefs.ContainsKey($tag) -and $AllowNotFound) { return }
                $body = $script:tagRefs[$tag] | ConvertTo-Json -Depth 5
            } elseif ($Uri.AbsolutePath -match '/git/tags/([0-9a-f]{40})$') {
                $body = $script:tagObjects[$Matches[1]] | ConvertTo-Json -Depth 5
            } elseif ($Uri.AbsolutePath -like '*/commits/*') {
                $body = @{ sha = $script:resolvedCommit } | ConvertTo-Json
            } else {
                $name = $Uri.AbsolutePath -replace "^/(?:repos/)?v4z00/Windows-Core-DC/(?:$($script:sha)/|contents/)", ''
                if ($name -eq 'SHA256SUMS.json') {
                    $body = @{ schema = 1; profile = 'CoreDC'; files = $script:fixtureFiles } | ConvertTo-Json -Depth 4
                } elseif ($script:fixtureBodies.ContainsKey($name)) {
                    $body = $script:fixtureBodies[$name]
                    if ($script:corrupt -and $name -like '*/Install.ps1') { $body = 'unexpected bytes' }
                } else {
                    throw "Unexpected fixture request: $Uri"
                }
            }
            [IO.File]::WriteAllText($Path, $body)
        }
        $script:originalOs = $env:OS
        $script:originalConfig = $env:CORE_DC_CONFIG
        $env:OS = 'Windows_NT'
        $env:CORE_DC_CONFIG = $null
    }

    AfterEach {
        $env:OS = $script:originalOs
        $env:CORE_DC_CONFIG = $script:originalConfig
    }

    It 'resolves a pinned branch once, downloads immutable raw URLs and cleans up after WhatIf' {
        & $script:install -Branch main -ManifestSha256 $script:manifestHash -WhatIf
        Should -Invoke Save-CoreGitHubFile -Times 1 -Exactly -ParameterFilter {
            ([uri]$Uri).AbsoluteUri -like '*/commits/refs%2Fheads%2Fmain' -and -not $Token
        }
        Should -Invoke Save-CoreGitHubFile -Times 7 -Exactly -ParameterFilter {
            ([uri]$Uri).Host -eq 'raw.githubusercontent.com' -and
                ([uri]$Uri).AbsolutePath.StartsWith("/v4z00/Windows-Core-DC/$($script:sha)/") -and -not $Token
        }
        @(Get-ChildItem -LiteralPath $script:fixture -Directory -Filter 'CoreDC-package-*') |
            Should -BeNullOrEmpty
    }

    It 'refuses a branch without an independently supplied manifest hash' {
        { & $script:install -Branch main -WhatIf } | Should -Throw '*ManifestSha256*'
        Should -Invoke Save-CoreGitHubFile -Times 0 -Exactly
    }

    It 'warns and retains a branch package for review when using PrepareOnly without a hash' {
        $result = @(& $script:install -Branch main -PrepareOnly -Confirm:$false 3>&1)
        $warning = @($result | Where-Object { $_ -is [Management.Automation.WarningRecord] })
        $warning.Count | Should -BeGreaterThan 0
        ($warning.Message -join ' ') | Should -Match 'without an independent trust anchor'
        $suite = $result | Where-Object { $_ -is [string] }
        Test-Path -LiteralPath (Join-Path $suite 'manuel/Install.ps1') -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $suite 'config/settings.json') | Should -BeFalse
    }

    It 'rejects a wrong manifest hash at the entry point before downloading the payload' {
        { & $script:install -Branch main -ManifestSha256 ('b' * 64) -WhatIf } | Should -Throw '*trusted digest*'
        Should -Invoke Save-CoreGitHubFile -Times 2 -Exactly
    }

    It 'rejects a release with a missing local anchor before requesting any tag' {
        [IO.File]::Delete($script:policyFile)
        Add-CoreReleaseFixture 'v0.1.15'
        { & $script:install -Tag 'v0.1.15' -WhatIf } | Should -Throw '*trust*'
        Should -Invoke Save-CoreGitHubFile -Times 0 -Exactly
        Should -Invoke Invoke-CoreSshKeygen -Times 0 -Exactly -ParameterFilter { $Arguments -like '-Y verify *' }
    }

    It 'fails closed when the provisioned policy is writable, even for PrepareOnly' {
        Mock Assert-CoreTrustAcl { throw 'Release trust ACL permits changes by an untrusted account.' } -ParameterFilter {
            $Path -eq $script:policyFile
        }
        { & $script:install -Tag 'v0.1.15' -PrepareOnly -WhatIf } | Should -Throw '*untrusted account*'
        Should -Invoke Save-CoreGitHubFile -Times 0 -Exactly
    }

    It 'rejects an unsigned annotated tag' {
        Add-CoreReleaseFixture 'v0.1.15' -Unsigned
        { & $script:install -Tag 'v0.1.15' -WhatIf } | Should -Throw '*no SSH signature*'
        Should -Invoke Invoke-CoreSshKeygen -Times 0 -Exactly -ParameterFilter { $Arguments -like '-Y verify *' }
        Should -Invoke Save-CoreGitHubFile -Times 0 -Exactly -ParameterFilter { $Uri.AbsolutePath -like '*/commits/*' }
    }

    It 'requires a Staging signature for installation even with a matching manifest hash' {
        $tag = 'staging/v0.1.15-test.2'
        Add-CoreReleaseFixture $tag -Channel staging -Unsigned
        { & $script:install -Tag $tag -ManifestSha256 $script:manifestHash -WhatIf } |
            Should -Throw '*no SSH signature*'
        Should -Invoke Save-CoreGitHubFile -Times 1 -Exactly -ParameterFilter {
            $Uri.AbsolutePath -like '*/git/refs/tags/staging/v0.1.15-test.2'
        }
        Should -Invoke Save-CoreGitHubFile -Times 0 -Exactly -ParameterFilter {
            $Uri.AbsolutePath -like '*/commits/*' -or $Uri.AbsolutePath -like '*/SHA256SUMS.json'
        }
    }

    It 'rejects a foreign signing key even when GitHub reports the tag as verified' {
        Add-CoreReleaseFixture 'v0.1.15' -ForeignKey
        { & $script:install -Tag 'v0.1.15' -WhatIf } | Should -Throw '*invalid, revoked or untrusted*'
        Should -Invoke Invoke-CoreSshKeygen -Times 1 -Exactly -ParameterFilter { $Arguments -like '* -I coredc-stable *' }
        Should -Invoke Save-CoreGitHubFile -Times 0 -Exactly -ParameterFilter { $Uri.AbsolutePath -like '*/commits/*' }
    }

    It 'rejects a signed tag with a wrong <Field>' -TestCases @(
        @{ Field = 'module'; Value = 'UnrelatedModule' }
        @{ Field = 'origin'; Value = 'https://github.com/example/windows-core-dc.git' }
        @{ Field = 'channel'; Value = 'staging' }
        @{ Field = 'tag'; Value = 'v0.1.16' }
    ) {
        param($Field, $Value)
        $override = @{}
        $override[$Field] = $Value
        Add-CoreReleaseFixture 'v0.1.15' -Override $override
        { & $script:install -Tag 'v0.1.15' -WhatIf } | Should -Throw '*signed release metadata*'
        Should -Invoke Invoke-CoreSshKeygen -Times 0 -Exactly -ParameterFilter { $Arguments -like '-Y verify *' }
        Should -Invoke Save-CoreGitHubFile -Times 0 -Exactly -ParameterFilter { $Uri.AbsolutePath -like '*/commits/*' }
    }

    It 'refuses a tag object reporting a different commit than its signed Git header' {
        Add-CoreReleaseFixture 'v0.1.15'
        $objectId = $script:tagRefs['v0.1.15'].object.sha
        $script:tagObjects[$objectId].object.sha = 'b' * 40
        { & $script:install -Tag 'v0.1.15' -WhatIf } | Should -Throw '*bind the exact commit and tag*'
        Should -Invoke Invoke-CoreSshKeygen -Times 0 -Exactly -ParameterFilter { $Arguments -like '-Y verify *' }
        Should -Invoke Save-CoreGitHubFile -Times 0 -Exactly -ParameterFilter { $Uri.AbsolutePath -like '*/SHA256SUMS.json' }
    }

    It 'refuses a commit lookup that disagrees with the verified tag before getting the manifest' {
        Add-CoreReleaseFixture 'v0.1.15'
        $script:resolvedCommit = 'b' * 40
        { & $script:install -Tag 'v0.1.15' -WhatIf } | Should -Throw '*requested commit*'
        Should -Invoke Invoke-CoreSshKeygen -Times 1 -Exactly
        Should -Invoke Save-CoreGitHubFile -Times 1 -Exactly -ParameterFilter {
            $Uri.AbsolutePath -like "*/commits/$script:sha"
        }
        Should -Invoke Save-CoreGitHubFile -Times 0 -Exactly -ParameterFilter { $Uri.AbsolutePath -like '*/SHA256SUMS.json' }
    }

    It 'refuses a signed <Channel> tag below the locally trusted version floor before requesting it' -TestCases @(
        @{ Tag = 'v0.1.14'; Channel = 'stable' }
        @{ Tag = 'staging/v0.1.15-test.1'; Channel = 'staging' }
    ) {
        param($Tag, $Channel)
        Add-CoreReleaseFixture $Tag -Channel $Channel
        { & $script:install -Tag $Tag -WhatIf } | Should -Throw '*local policy minimum*'
        Should -Invoke Save-CoreGitHubFile -Times 0 -Exactly
        Should -Invoke Invoke-CoreSshKeygen -Times 0 -Exactly -ParameterFilter { $Arguments -like '-Y verify *' }
    }

    It 'accepts a valid Stable tag and uses its exact payload, principal, revocations and commit' {
        Add-CoreReleaseFixture 'v0.1.15' -SignatureInMessage
        & $script:install -Version '0.1.15' -WhatIf
        Should -Invoke Invoke-CoreSshKeygen -Times 1 -Exactly -ParameterFilter {
            $Arguments.StartsWith('-Y verify -n git -I coredc-stable ') -and
                $Arguments.Contains((' -f "{0}"' -f $script:stableSigner)) -and
                $Arguments.Contains((' -r "{0}"' -f $script:revokedFile)) -and
                $Payload.StartsWith("object $script:sha`ntype commit`ntag v0.1.15`n") -and
                $Payload.EndsWith("`n") -and $Payload -notmatch 'BEGIN SSH SIGNATURE'
        }
        Should -Invoke Save-CoreGitHubFile -Times 7 -Exactly -ParameterFilter {
            $Uri.Host -eq 'raw.githubusercontent.com' -and $Uri.AbsolutePath.StartsWith("/v4z00/Windows-Core-DC/$script:sha/")
        }
        Should -Invoke Save-CoreGitHubFile -Times 1 -Exactly -ParameterFilter {
            $Uri.AbsolutePath -like "*/commits/$script:sha"
        }
    }

    It 'selects the highest numeric signed Stable tag by default and ignores Staging and prereleases' {
        Add-CoreReleaseFixture 'v0.1.14'
        Add-CoreReleaseFixture 'v0.1.15'
        Add-CoreReleaseFixture 'v0.1.100' -Unsigned
        Add-CoreReleaseFixture 'staging/v0.1.999-test.9' -Channel staging
        Add-CoreReleaseFixture 'v0.1.101-rc.1'
        $WhatIfPreference = $true
        & $script:install
        Should -Invoke Save-CoreGitHubFile -Times 1 -Exactly -ParameterFilter {
            $Uri.AbsolutePath -like '*/git/matching-refs/tags/v'
        }
        Should -Invoke Save-CoreGitHubFile -Times 1 -Exactly -ParameterFilter { $Uri.AbsolutePath -like '*/git/refs/tags/v0.1.100' }
        Should -Invoke Save-CoreGitHubFile -Times 0 -Exactly -ParameterFilter {
            $Uri.AbsolutePath -like '*/git/refs/tags/*' -and
                $Uri.AbsolutePath -notlike '*/git/refs/tags/v0.1.100' -and $Uri.AbsolutePath -notlike '*/git/refs/tags/v0.1.15'
        }
        Should -Invoke Invoke-CoreSshKeygen -Times 1 -Exactly -ParameterFilter {
            $Arguments -like '* -I coredc-stable *' -and $Payload.Contains("`ntag v0.1.15`n")
        }
    }

    It 'uses the Staging policy for a Staging tag and keeps a private token on API calls only' {
        Add-CoreReleaseFixture 'staging/v0.1.15-test.2' -Channel staging
        Mock Read-Host { ConvertTo-SecureString 'synthetic-test-token' -AsPlainText -Force }
        $output = @(& $script:install -Tag 'staging/v0.1.15-test.2' -Private -WhatIf 3>&1 6>&1)
        ($output -join "`n") | Should -Not -Match 'synthetic-test-token'
        Should -Invoke Read-Host -Times 1 -Exactly -ParameterFilter { $AsSecureString }
        Should -Invoke Invoke-CoreSshKeygen -Times 1 -Exactly -ParameterFilter {
            $Arguments -like '* -I coredc-staging *' -and $Arguments.Contains((' -f "{0}"' -f $script:stagingSigner))
        }
        Should -Invoke Save-CoreGitHubFile -Times 3 -Exactly -ParameterFilter {
            $Uri.Host -eq 'api.github.com' -and $Uri.AbsolutePath -notlike '*/contents/*' -and $null -ne $Token
        }
        Should -Invoke Save-CoreGitHubFile -Times 7 -Exactly -ParameterFilter {
            $Uri.Host -eq 'api.github.com' -and $Uri.Query -eq "?ref=$script:sha" -and
                $Accept -eq 'application/vnd.github.raw' -and $null -ne $Token
        }
        Should -Invoke Save-CoreGitHubFile -Times 0 -Exactly -ParameterFilter {
            $Uri.Host -ne 'api.github.com' -or $null -eq $Token
        }
    }

    It 'uses the raw Contents API and a SHA query for every private file' {
        Mock Read-Host { ConvertTo-SecureString 'x' -AsPlainText -Force }
        & $script:install -Tag 'v0.1.15' -Private -ManifestSha256 $script:manifestHash -WhatIf
        Should -Invoke Save-CoreGitHubFile -Times 7 -Exactly -ParameterFilter {
            $Uri.Host -eq 'api.github.com' -and $Uri.Query -eq "?ref=$script:sha" -and
                $Accept -eq 'application/vnd.github.raw' -and $null -ne $Token
        }
    }

    It 'rejects resolution to a different commit' {
        { & $script:install -Commit ('b' * 40) -ManifestSha256 $script:manifestHash -WhatIf } |
            Should -Throw '*requested commit*'
        Should -Invoke Save-CoreGitHubFile -Times 1 -Exactly
    }

    It 'rejects manifest paths such as <Path>' -TestCases @(
        @{ Path = 'src/CoreDCSuite/lib/../../evil.ps1' }
        @{ Path = 'src/CoreDCSuite/lib/CON.ps1' }
        @{ Path = 'src/CoreDCSuite/lib/extra.ps1:hidden' }
        @{ Path = 'src/CoreDCSuite/config/settings.json' }
    ) {
        param($Path)
        $script:fixtureFiles[$Path] = @{ sha256 = 'a' * 64; mode = '0644' }
        { & $script:install -Branch main -PrepareOnly -WhatIf } | Should -Throw '*Unexpected path*'
        Should -Invoke Save-CoreGitHubFile -Times 2 -Exactly
    }

    It 'rejects a tampered payload' {
        $script:corrupt = $true
        { & $script:install -Branch main -ManifestSha256 $script:manifestHash -WhatIf } | Should -Throw '*file SHA-256 mismatch*'
    }
}

Describe 'GitHub HTTP request' {
    It 'refuses credential forwarding before sending a request' {
        $token = [securestring]::new()
        $token.AppendChar([char]'x')
        try {
            { Save-CoreGitHubFile $null 'https://raw.githubusercontent.com/file' 'application/octet-stream' $null $token } |
                Should -Throw '*Unexpected GitHub download endpoint*'
        } finally { $token.Dispose() }
    }

    It 'rejects a redirect without writing an output file' {
        $redirect = [pscustomobject]@{}
        $redirect | Add-Member -MemberType ScriptMethod -Name SendAsync -Value {
            param($Request)
            $response = [Net.Http.HttpResponseMessage]::new([Net.HttpStatusCode]::Found)
            $response.Headers.Location = [uri]'https://example.invalid/'
            $task = [Threading.Tasks.TaskCompletionSource[Net.Http.HttpResponseMessage]]::new()
            $task.SetResult($response)
            $task.Task
        }
        $path = Join-Path $TestDrive 'redirect.txt'
        { Save-CoreGitHubFile $redirect 'https://api.github.com/' 'application/vnd.github.raw' $path $null } |
            Should -Throw '*HTTP 302*'
        Test-Path -LiteralPath $path | Should -BeFalse
    }

    It 'uses the secure token only for the API request and clears its authorization header' {
        $client = [pscustomobject]@{ Seen = $null; Request = $null }
        $client | Add-Member -MemberType ScriptMethod -Name SendAsync -Value {
            param($Request)
            $this.Seen = [pscustomobject]@{
                Host = $Request.RequestUri.Host
                Scheme = $Request.Headers.Authorization.Scheme
                FixtureTokenMatched = $Request.Headers.Authorization.Parameter -ceq 'synthetic-test-token'
            }
            $this.Request = $Request
            $response = [Net.Http.HttpResponseMessage]::new([Net.HttpStatusCode]::OK)
            $response.Content = [Net.Http.StringContent]::new('fixture response')
            $task = [Threading.Tasks.TaskCompletionSource[Net.Http.HttpResponseMessage]]::new()
            $task.SetResult($response)
            $task.Task
        }
        $path = Join-Path $TestDrive 'authenticated.txt'
        $token = ConvertTo-SecureString 'synthetic-test-token' -AsPlainText -Force
        try {
            Save-CoreGitHubFile $client 'https://api.github.com/repos/v4z00/Windows-Core-DC/contents/VERSION.txt' `
                'application/vnd.github.raw' $path $token
            $client.Seen.Host | Should -BeExactly 'api.github.com'
            $client.Seen.Scheme | Should -BeExactly 'Bearer'
            $client.Seen.FixtureTokenMatched | Should -BeTrue
            $client.Request.Headers.Authorization | Should -BeNullOrEmpty
            [IO.File]::ReadAllText($path) | Should -BeExactly 'fixture response'
        } finally {
            $token.Dispose()
        }
    }
}

Describe 'MSI first-install trust' -Skip:($env:OS -ne 'Windows_NT') {
    BeforeEach {
        $script:utf8 = [Text.UTF8Encoding]::new($false, $true)
        $script:releaseOrigin = 'https://github.com/v4z00/windows-core-dc.git'
        $script:anchors = @(
            'SHA256:QkWqD4undjb5t1x/tvhLJ3P60xP5sni8/oDJS4Z/jFI',
            'SHA256:VFET3/tT9B/c5mpVH02zNvAsltP7Tz8eHMbqPBMeupw',
            '5c394b3d41c968abfa0474c3a70561a2840d4f35ce60fe235efafcc5a50f4468'
        )
        $programData = [Environment]::GetFolderPath('CommonApplicationData')
        $script:tempRoot = Join-Path $programData ("CoreDC-fixture-" + [guid]::NewGuid().ToString('N'))
        Initialize-CoreStageDirectory $script:tempRoot
        $script:stage = Join-Path $script:tempRoot 'stage'
        Initialize-CoreStageDirectory $script:stage
    }

    AfterEach {
        if ($script:tempRoot) { Remove-Item -LiteralPath $script:tempRoot -Recurse -Force }
    }

    It 'creates a protected policy and preserves a controller policy on retry' {
        $new = Get-CoreBootstrapTrust $script:stage $script:anchors
        $state = Join-Path $script:tempRoot 'state'
        $trust = Join-Path $state 'release-trust'
        # The production destination is directly under ProgramData.
        Mock Get-CoreTrustRule {
            $null = Assert-CoreTrustAcl $TrustDirectory -Directory
            foreach ($name in 'policy.json','allowed_signers','allowed_signers-staging','revoked') {
                $null = Assert-CoreTrustAcl (Join-Path $TrustDirectory $name)
            }
        }
        Publish-CoreBootstrapTrust $new.Directory $trust
        $file = Join-Path $trust 'policy.json'
        $policy = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json
        $policy.modules.CoreDC.stable.minimum | Should -BeExactly 'v0.1.17'
        $policy.modules.CoreDC.staging.publisher_certificate_sha256 | Should -BeExactly $script:anchors[2]
        (Get-Item -LiteralPath (Join-Path $trust 'revoked')).Length | Should -Be 0
        $policy.generation = 9
        [IO.File]::WriteAllText($file, ($policy | ConvertTo-Json -Depth 6), $script:utf8)
        $hash = (Get-FileHash -LiteralPath $file).Hash
        $new = Get-CoreBootstrapTrust $script:stage $script:anchors
        Publish-CoreBootstrapTrust $new.Directory $trust
        (Get-FileHash -LiteralPath $file).Hash | Should -BeExactly $hash
        (Test-Path -LiteralPath $new.Directory) | Should -BeTrue
    }

    It 'rejects a wrong unattended fingerprint without prompting' {
        Mock Read-Host { throw 'Unexpected prompt' }
        $script:anchors[1] = 'SHA256:' + ('A' * 43)
        { Get-CoreBootstrapTrust $script:stage $script:anchors } | Should -Throw '*fingerprint does not match*'
        Should -Invoke Read-Host -Times 0
    }
}

Describe 'MSI release verification' {
    BeforeEach {
        $script:stage = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $script:stage
        $script:msiBytes = [Text.Encoding]::ASCII.GetBytes('fixture MSI')
        $script:thumbprint = 'A' * 40
        $script:fingerprint = 'SHA256:' + ('B' * 43)
        $script:tag = @{ Tag = 'v0.1.15'; Version = '0.1.15'; Channel = 'stable' }
        $script:utf8 = [Text.UTF8Encoding]::new($false, $true)
        $script:verified = @{ Commit = ('c' * 40); Fingerprint = $script:fingerprint }
        $script:trust = @{ Principal = 'coredc-stable'; Signers = 'fixture'; Revoked = 'fixture-revoked'
            PublisherCertificateSha256 = ('d' * 64) }
        $fixture = Join-Path $script:stage 'fixture'
        [IO.File]::WriteAllBytes($fixture, $script:msiBytes)
        $script:manifest = @{
            schema = 'coredc-msi-release-v1'; tag = $script:tag.Tag; commit = $script:verified.Commit
            windows_installer_version = '0.1.4095'; publisher_thumbprint = $script:thumbprint
            product_code = '{17165979-23CA-48E1-A050-F463DBB00E06}'
            files = @{ 'CoreDC.msi' = (Get-FileHash -LiteralPath $fixture).Hash.ToLowerInvariant() }
        }
        Mock Get-CoreGitHubJson {
            @{ tag_name = $script:tag.Tag; draft = $false; assets = @(foreach ($name in 'SHA256SUMS.json', 'SHA256SUMS.json.sig', 'CoreDC.msi') {
                    @{ name = $name; state = 'uploaded'; size = 100
                        browser_download_url = "https://github.com/v4z00/Windows-Core-DC/releases/download/v0.1.15/$name" }
                }) }
        }
        Mock Save-CoreMsiAsset {
            switch ([IO.Path]::GetFileName($Path)) {
                'SHA256SUMS.json' { [IO.File]::WriteAllText($Path, ($script:manifest | ConvertTo-Json -Depth 4)) }
                'SHA256SUMS.json.sig' { [IO.File]::WriteAllText($Path, 'fixture signature') }
                'CoreDC.msi' { [IO.File]::WriteAllBytes($Path, $script:msiBytes) }
            }
        }
        Mock Invoke-CoreSshKeygen { @{ ExitCode = 0; Text = "Good signature with fixture $script:fingerprint`n" } }
        Mock Test-CoreMsiAuthenticode {}
        Mock Get-CoreMsiProperties {
            @{ ProductVersion = '0.1.4095'; UpgradeCode = '{C82957F7-8182-4E16-ACC6-7A8EF4EC25B3}'
                ProductCode = '{17165979-23CA-48E1-A050-F463DBB00E06}' }
        }
    }

    It 'accepts an authenticated receipt bound to the exact tag and public installer' {
        $result = Get-CoreVerifiedMsi $null 'https://api.github.com' $script:tag $script:verified $script:trust 'ssh' $script:stage '0.1.3839'
        $result.Commit | Should -Be $script:verified.Commit
        $result.ProductCode | Should -Be '{17165979-23CA-48E1-A050-F463DBB00E06}'
        Should -Invoke Invoke-CoreSshKeygen -ParameterFilter { $Arguments -like '*-r "fixture-revoked"*' } -Times 1
        Should -Invoke Test-CoreMsiAuthenticode -ParameterFilter { $PolicyFingerprint -ceq ('d' * 64) } -Times 1
    }

    It 'rejects a downgrade before downloading the MSI' {
        { Get-CoreVerifiedMsi $null 'https://api.github.com' $script:tag $script:verified $script:trust 'ssh' $script:stage '0.1.4096' } |
            Should -Throw '*downgrade*'
        Should -Invoke Save-CoreMsiAsset -ParameterFilter { $Path -like '*.msi' } -Times 0
    }

    It 'rejects tampered bytes before checking Authenticode' {
        $script:msiBytes = [Text.Encoding]::ASCII.GetBytes('changed fixture')
        { Get-CoreVerifiedMsi $null 'https://api.github.com' $script:tag $script:verified $script:trust 'ssh' $script:stage } |
            Should -Throw '*SHA-256 mismatch*'
        Should -Invoke Test-CoreMsiAuthenticode -Times 0
    }

    It 'rejects an otherwise valid signature with the wrong publisher' {
        Mock Test-CoreMsiAuthenticode { throw 'Unexpected publisher' }
        { Get-CoreVerifiedMsi $null 'https://api.github.com' $script:tag $script:verified $script:trust 'ssh' $script:stage } |
            Should -Throw '*unexpected publisher*'
    }

    It 'refuses a policy without an Authenticode pin before downloading assets' {
        $script:trust.Remove('PublisherCertificateSha256')
        { Get-CoreVerifiedMsi $null 'https://api.github.com' $script:tag $script:verified $script:trust 'ssh' $script:stage } |
            Should -Throw '*must pin*'
        Should -Invoke Save-CoreMsiAsset -Times 0
    }

    It 'rejects a package with a different ProductCode than the signed receipt' {
        Mock Get-CoreMsiProperties {
            @{ ProductVersion = '0.1.4095'; UpgradeCode = '{C82957F7-8182-4E16-ACC6-7A8EF4EC25B3}'
                ProductCode = '{E4385DB9-E602-4F02-9050-E89B1357A8CE}' }
        }
        { Get-CoreVerifiedMsi $null 'https://api.github.com' $script:tag $script:verified $script:trust 'ssh' $script:stage } |
            Should -Throw '*MSI ProductCode*'
    }
}

Describe 'Native SSH stdin' {
    It 'writes only the signed bytes even when the console encoding has a BOM' -Skip:($env:OS -ne 'Windows_NT') {
        $utf8 = [Text.UTF8Encoding]::new($false, $true)
        $payload = "object fixture`n`nCoreDC signed payload`n"
        $script = '$s=[IO.MemoryStream]::new(); [Console]::OpenStandardInput().CopyTo($s); [Convert]::ToBase64String($s.ToArray())'
        $command = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script))
        $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $previousEncoding = [Console]::InputEncoding
        try {
            [Console]::InputEncoding = [Text.UTF8Encoding]::new($true)
            $result = Invoke-CoreSshKeygen $powershell "-NoLogo -NoProfile -NonInteractive -EncodedCommand $command" $payload
        } finally {
            [Console]::InputEncoding = $previousEncoding
        }
        $result.ExitCode | Should -Be 0
        $result.Text.Trim() | Should -BeExactly ([Convert]::ToBase64String($utf8.GetBytes($payload)))
    }
}

Describe 'Local release trust ACL' {
    It 'ignores DELETE only on the drive root, never DELETE_CHILD' -Skip:($env:OS -ne 'Windows_NT') {
        Mock Get-Item { [pscustomobject]@{ PSIsContainer = $true; Attributes = [IO.FileAttributes]::Directory } }
        $script:fixtureAcl = [Security.AccessControl.DirectorySecurity]::new()
        $script:fixtureAcl.SetSecurityDescriptorSddlForm('O:BAG:SYD:(A;;FA;;;SY)(A;;FA;;;BA)(A;;0x1301BF;;;AU)')
        Mock Get-Acl { $script:fixtureAcl }
        { Assert-CoreTrustAcl 'C:\' -Directory -ParentOnly } | Should -Not -Throw
        { Assert-CoreTrustAcl 'C:\ProgramData' -Directory -ParentOnly } | Should -Throw '*changes by an untrusted account*'
        $script:fixtureAcl.SetSecurityDescriptorSddlForm('O:BAG:SYD:(A;;FA;;;SY)(A;;FA;;;BA)(A;;0x40;;;AU)')
        { Assert-CoreTrustAcl 'C:\' -Directory -ParentOnly } | Should -Throw '*changes by an untrusted account*'
    }

    It 'rejects a reparse point before consulting the ACL' {
        Mock Get-Item {
            [pscustomobject]@{ PSIsContainer = $false; Attributes = [IO.FileAttributes]::ReparsePoint }
        } -ParameterFilter { $LiteralPath -eq 'reparse-policy.json' }
        { Assert-CoreTrustAcl 'reparse-policy.json' } | Should -Throw '*physical directories and regular files*'
    }

    It 'rejects <Reason> on a trust file' -Skip:($env:OS -ne 'Windows_NT') -TestCases @(
        @{ Reason = 'write access for ordinary users'; Sddl = 'O:BAG:SYD:(A;;FA;;;SY)(A;;FA;;;BA)(A;;FW;;;BU)'
            ExpectedMessage = '*changes by an untrusted account*' }
        @{ Reason = 'ownership by an ordinary user'; Sddl = 'O:BUG:SYD:(A;;FA;;;SY)(A;;FA;;;BA)'
            ExpectedMessage = '*owned by SYSTEM or Administrators*' }
    ) {
        param($Reason, $Sddl, $ExpectedMessage)
        $policyPath = Join-Path $TestDrive 'policy.json'
        [IO.File]::WriteAllText($policyPath, '{}')
        $script:fixtureAcl = [Security.AccessControl.FileSecurity]::new()
        $script:fixtureAcl.SetSecurityDescriptorSddlForm($Sddl)
        Mock Get-Acl { $script:fixtureAcl }
        { Assert-CoreTrustAcl $policyPath } | Should -Throw $ExpectedMessage
    }

    It 'permits read-only access for ordinary users on a trust file' -Skip:($env:OS -ne 'Windows_NT') {
        $policyPath = Join-Path $TestDrive 'policy.json'
        [IO.File]::WriteAllText($policyPath, '{}')
        $script:fixtureAcl = [Security.AccessControl.FileSecurity]::new()
        $script:fixtureAcl.SetSecurityDescriptorSddlForm('O:BAG:SYD:(A;;FA;;;SY)(A;;FA;;;BA)(A;;FR;;;BU)')
        Mock Get-Acl { $script:fixtureAcl }
        (Assert-CoreTrustAcl $policyPath).FullName | Should -Be $policyPath
    }
}
