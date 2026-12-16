BeforeAll {
    Add-Type -AssemblyName System.Net.Http
    $script:repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
    $tokens = $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $script:repoRoot 'install.ps1'), [ref]$tokens, [ref]$errors)
    if ($errors.Count) { throw $errors[0] }
    # Load the actual helpers without invoking the administrator entry point.
    foreach ($definition in $ast.EndBlock.Statements) {
        if ($definition -is [Management.Automation.Language.FunctionDefinitionAst]) {
            . ([scriptblock]::Create($definition.Extent.Text))
        }
    }
}

Describe 'GitHub package integrity' {
    BeforeEach {
        $script:sha = 'a' * 40
        $script:api = 'https://api.github.com/repos/v4z00/Windows-Core-DC'
        $script:fixture = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null = [IO.Directory]::CreateDirectory($script:fixture)
        $script:fixtureFiles = [ordered]@{}
        foreach ($name in @('VERSION.txt', 'src/CoreDCSuite/config/settings.example.json',
                'src/CoreDCSuite/manuel/Install.ps1', 'src/CoreDCSuite/lib/Common.ps1',
                'src/CoreDCSuite/Ad-Shell.ps1', 'src/CoreDCSuite/Autostart.ps1')) {
            $content = [Text.Encoding]::UTF8.GetBytes('fixture ' + $name)
            $digest = [Security.Cryptography.SHA256]::Create()
            try {
                $hash = [BitConverter]::ToString($digest.ComputeHash($content)).Replace('-', '').ToLowerInvariant()
            } finally { $digest.Dispose() }
            $script:fixtureFiles[$name] = @{ sha256 = $hash; mode = '0644' }
        }
        $script:corrupt = $false
        Mock Save-CoreGitHubFile {
            if ($Uri.AbsolutePath -like '*/commits/*') {
                $body = @{ sha = $script:sha } | ConvertTo-Json
            } else {
                $name = $Uri.AbsolutePath -replace "^/(?:repos/)?v4z00/Windows-Core-DC/(?:$($script:sha)/|contents/)", ''
                if ($name -eq 'SHA256SUMS.json') {
                    $body = @{ schema = 1; profile = 'CoreDC'; files = $script:fixtureFiles } | ConvertTo-Json -Depth 4
                } else {
                    $body = 'fixture ' + $name
                    if ($script:corrupt -and $name -like '*/Install.ps1') { $body = 'unexpected bytes' }
                }
            }
            [IO.File]::WriteAllText($Path, $body)
        }
    }

    It 'resolves a branch once and uses immutable anonymous raw URLs' {
        (Save-CoreSuite $null $script:api 'refs/heads/main' $script:fixture $null '').Commit | Should -Be $script:sha
        Should -Invoke Save-CoreGitHubFile -Times 1 -Exactly -ParameterFilter {
            ([uri]$Uri).AbsoluteUri -like '*/commits/refs%2Fheads%2Fmain' -and -not $Token
        }
        Should -Invoke Save-CoreGitHubFile -Times 7 -Exactly -ParameterFilter {
            ([uri]$Uri).Host -eq 'raw.githubusercontent.com' -and
                ([uri]$Uri).AbsolutePath.StartsWith("/v4z00/Windows-Core-DC/$($script:sha)/") -and -not $Token
        }
    }

    It 'uses the raw Contents API and a SHA query for every private file' {
        $token = [securestring]::new()
        $token.AppendChar([char]'x')
        try {
            $null = Save-CoreSuite $null $script:api 'refs/tags/v0.1.14' $script:fixture $token ''
            Should -Invoke Save-CoreGitHubFile -Times 7 -Exactly -ParameterFilter {
                ([uri]$Uri).Host -eq 'api.github.com' -and ([uri]$Uri).Query -eq "?ref=$($script:sha)" -and
                    $Accept -eq 'application/vnd.github.raw' -and $Token.Length -eq 1
            }
        } finally { $token.Dispose() }
    }

    It 'rejects resolution to a different commit' {
        { Save-CoreSuite $null $script:api ('b' * 40) $script:fixture $null '' } | Should -Throw '*requested commit*'
        Should -Invoke Save-CoreGitHubFile -Times 1 -Exactly
    }

    It 'stops before fetching files when the trusted manifest digest differs' {
        { Save-CoreSuite $null $script:api 'refs/heads/main' $script:fixture $null ('b' * 64) } |
            Should -Throw '*trusted digest*'
        Should -Invoke Save-CoreGitHubFile -Times 2 -Exactly
    }

    It 'rejects manifest paths such as <Path>' -TestCases @(
        @{ Path = 'src/CoreDCSuite/lib/../../evil.ps1' }
        @{ Path = 'src/CoreDCSuite/lib/CON.ps1' }
        @{ Path = 'src/CoreDCSuite/lib/extra.ps1:hidden' }
        @{ Path = 'src/CoreDCSuite/config/settings.json' }
    ) {
        param($Path)
        $script:fixtureFiles[$Path] = @{ sha256 = 'a' * 64; mode = '0644' }
        { Save-CoreSuite $null $script:api 'refs/heads/main' $script:fixture $null '' } | Should -Throw '*Unexpected path*'
        Should -Invoke Save-CoreGitHubFile -Times 2 -Exactly
    }

    It 'rejects a tampered payload' {
        $script:corrupt = $true
        { Save-CoreSuite $null $script:api 'refs/heads/main' $script:fixture $null '' } | Should -Throw '*file SHA-256 mismatch*'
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
}
