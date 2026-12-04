BeforeAll {
    $Suite = Join-Path $PSScriptRoot '../src/CoreDCSuite'
    $Fixture = Join-Path $PSScriptRoot 'health_fixture.ps1'
    $PowerShell = (Get-Process -Id $PID).Path
}

Describe 'Core DC suite' {
    It 'parses all PowerShell sources' {
        $scripts = @(Get-ChildItem -LiteralPath $Suite -Recurse -File -Include *.ps1,*.psm1,*.psd1)
        $scripts.Count | Should -BeGreaterThan 0
        foreach ($script in $scripts) {
            $tokens = $null
            $parseErrors = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile(
                $script.FullName, [ref]$tokens, [ref]$parseErrors
            )
            $parseErrors.Count | Should -Be 0 -Because ($script.Name + ': ' + ($parseErrors -join ', '))
        }
    }

    It 'reports the expected health outcome for <Mode>' -ForEach @(
        @{ Mode = 'healthy' }
        @{ Mode = 'replication-failure' }
        @{ Mode = 'replication-recovered' }
        @{ Mode = 'replication-partner-failure' }
        @{ Mode = 'empty-replication' }
        @{ Mode = 'stale-replication' }
        @{ Mode = 'dns-failure' }
        @{ Mode = 'dfsr-healthy' }
        @{ Mode = 'dfsr-error' }
        @{ Mode = 'dfsr-disabled' }
        @{ Mode = 'dfsr-unavailable' }
    ) {
        $directory = New-Item -ItemType Directory -Path (Join-Path $TestDrive $Mode)
        $output = & $PowerShell -NoProfile -NonInteractive -File $Fixture -Suite $Suite -Directory $directory.FullName -Mode $Mode 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join [Environment]::NewLine)
    }
}
