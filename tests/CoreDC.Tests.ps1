BeforeAll {
    $Suite = Join-Path $PSScriptRoot '../src/CoreDCSuite'
    $Fixture = Join-Path $PSScriptRoot 'health_fixture.ps1'
    $PowerShell = (Get-Process -Id $PID).Path
}

Describe 'Core DC suite' {
    It 'parses all PowerShell sources' {
        $scripts = @(Get-ChildItem -LiteralPath $Suite -Recurse -File |
            Where-Object { $_.Extension -in '.ps1', '.psm1', '.psd1' })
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
        @{ Mode = 'job-healthy' }
        @{ Mode = 'job-dns-failure' }
        @{ Mode = 'job-open-failure' }
        @{ Mode = 'job-start-failure' }
        @{ Mode = 'job-item-failure' }
        @{ Mode = 'job-completion-failure' }
        @{ Mode = 'job-history-failure' }
        @{ Mode = 'job-pause-failure' }
        @{ Mode = 'job-store-failure' }
        @{ Mode = 'directory-failure-job' }
        @{ Mode = 'snapshot-failure-job' }
    ) {
        $directory = New-Item -ItemType Directory -Path (Join-Path $TestDrive $Mode)
        $output = & $PowerShell -NoProfile -NonInteractive -File $Fixture -Suite $Suite -Directory $directory.FullName -Mode $Mode 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join [Environment]::NewLine)
    }

    It 'finishes the health run for <Mode> when warnings are terminating' -ForEach @(
        @{ Mode = 'job-open-failure' }
        @{ Mode = 'job-start-failure' }
        @{ Mode = 'job-item-failure' }
        @{ Mode = 'job-completion-failure' }
        @{ Mode = 'job-history-failure' }
        @{ Mode = 'job-pause-failure' }
        @{ Mode = 'job-store-failure' }
        @{ Mode = 'directory-failure-job' }
        @{ Mode = 'snapshot-failure-job' }
    ) {
        $directory = New-Item -ItemType Directory -Path (Join-Path $TestDrive ('stop-' + $Mode))
        $output = & $PowerShell -NoProfile -NonInteractive -File $Fixture -Suite $Suite -Directory $directory.FullName -Mode $Mode -StopOnWarning 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join [Environment]::NewLine)
    }

    It 'handles cleanup for <Mode>' -ForEach @(
        @{ Mode = 'success' }
        @{ Mode = 'restart-required' }
        @{ Mode = 'restart-required-warning-stop' }
        @{ Mode = 'restart-required-audit-failure' }
        @{ Mode = 'dism-failure' }
        @{ Mode = 'dism-start-failure' }
        @{ Mode = 'resetbase-confirmed' }
        @{ Mode = 'resetbase-declined' }
        @{ Mode = 'whatif' }
        @{ Mode = 'whatif-resetbase' }
        @{ Mode = 'disabled' }
        @{ Mode = 'files-regular' }
        @{ Mode = 'files-linked-parent' }
        @{ Mode = 'files-linked-grandparent' }
    ) {
        $directory = New-Item -ItemType Directory -Path (Join-Path $TestDrive ('clean-' + $Mode))
        $fixture = Join-Path $PSScriptRoot 'cleanup_fixture.ps1'
        $answer = if ($Mode -eq 'resetbase-confirmed') { 'Y' } else { 'N' }
        $output = $answer | & $PowerShell -NoProfile -File $fixture -Suite $Suite -Directory $directory.FullName -Mode $Mode 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join [Environment]::NewLine)
    }
}
