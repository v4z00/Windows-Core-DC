#Requires -Version 5.1

BeforeAll {
    $functions = Join-Path $PSScriptRoot '../../src/CoreDCSuite/lib/functions'
    foreach ($file in Get-ChildItem -LiteralPath $functions -Filter '*.ps1') { . $file.FullName }

    function Get-ADDomainController {
        [CmdletBinding()] param([switch]$Discover, [switch]$Writable, [string[]]$Service)
        throw 'Unmocked Get-ADDomainController'
    }
    function Get-ADComputer {
        [CmdletBinding()] param($Filter, [string]$Identity, [string]$Server)
        throw 'Unmocked Get-ADComputer'
    }
    function Get-ADObject {
        [CmdletBinding()] param($Filter, $Identity, [string]$SearchBase, [string]$Server, [string[]]$Properties)
        throw 'Unmocked Get-ADObject'
    }
    function Get-LapsADPassword {
        [CmdletBinding()] param([string]$Identity, [string]$DomainController, [switch]$AsPlainText)
        throw 'Unmocked Get-LapsADPassword'
    }
    function Optimize-Volume {
        [CmdletBinding(SupportsShouldProcess)] param([string]$DriveLetter, [switch]$ReTrim)
        throw 'Unmocked Optimize-Volume'
    }
    function Write-EventLog {
        [CmdletBinding()]
        param([string]$LogName, [string]$Source, [int]$EventId, [string]$EntryType, [string]$Message)
        throw 'Unmocked Write-EventLog'
    }
}

Describe 'Secret lookups' {
    BeforeEach {
        $script:computer = [pscustomobject]@{
            Name = 'CLIENT-01'; SamAccountName = 'CLIENT-01$'
            DistinguishedName = 'CN=CLIENT-01,OU=Test,DC=example,DC=test'
        }
        $script:secret = 'synthetic-fixture-value'
        $script:recoveries = @(
            [pscustomobject]@{
                'msFVE-RecoveryGuid' = [guid]'11111111-2222-3333-4444-555555555555'; whenCreated = [datetime]'2026-01-01'
                ObjectGUID = [guid]'aaaaaaaa-0000-0000-0000-000000000001'; DistinguishedName = 'CN=recovery-1,CN=CLIENT-01,DC=example,DC=test'
                'msFVE-RecoveryPassword' = $script:secret
            }
            [pscustomobject]@{
                'msFVE-RecoveryGuid' = [guid]'99999999-2222-3333-4444-555555555555'; whenCreated = [datetime]'2026-02-01'
                ObjectGUID = [guid]'aaaaaaaa-0000-0000-0000-000000000002'; DistinguishedName = 'CN=recovery-2,CN=CLIENT-01,DC=example,DC=test'
                'msFVE-RecoveryPassword' = 'other-fixture-value'
            }
        )
        $script:firstName = 'CLIENT-01'
        $script:exactName = 'CLIENT-01'
        $script:recoveryId = '11111111'
        $script:confirmation = 'j'
        $script:events = [Collections.Generic.List[string]]::new()
        $script:screen = [Collections.Generic.List[string]]::new()
        Mock Show-Header {}
        Mock Write-Host { $script:screen.Add([string]$Object) }
        Mock Write-Warning {}
        Mock Get-ADDomainController { [pscustomobject]@{ HostName = 'dc.example.test' } }
        Mock Get-ADComputer { $script:computer }
        Mock Get-ADObject {
            if ($null -ne $Identity) { $script:recoveries | Where-Object ObjectGUID -eq $Identity }
            else { $script:recoveries }
        }
        Mock Get-LapsADPassword {
            [pscustomobject]@{ DistinguishedName = $script:computer.DistinguishedName; Password = $script:secret }
        }
        Mock Write-EventLog { $script:events.Add($Message) }
        Mock Read-Host {
            switch -Wildcard ($Prompt) {
                '*wirklich*' { $script:confirmation; break }
                '*Recovery-ID*' { $script:recoveryId; break }
                '*Exakter*' { $script:exactName; break }
                '*Computername*' { $script:firstName; break }
                default { throw "Unexpected prompt: $Prompt" }
            }
        }
    }

    It 'shows one secret for <Name> after an audited confirmation' -ForEach @(
        @{ Name = 'Do-LAPS'; Action = 'ReadLaps' }
        @{ Name = 'Do-BitLocker'; Action = 'ReadBitLocker' }
    ) {
        & $Name
        ($script:screen -join "`n") | Should -Match $script:secret
        ($script:screen -join "`n") | Should -Not -Match 'other-fixture-value'
        $script:events.Count | Should -Be 2
        ($script:events[0] | ConvertFrom-Json).Result | Should -Be 'Confirmed'
        ($script:events[1] | ConvertFrom-Json).Result | Should -Be 'Succeeded'
        foreach ($message in $script:events) {
            ($message | ConvertFrom-Json).Action | Should -Be $Action
            $message | Should -Not -Match $script:secret
        }
    }

    It 'does not read a secret with <Name> when <Case>' -ForEach @(
        foreach ($name in 'Do-LAPS', 'Do-BitLocker') {
            foreach ($case in 'declined', 'audit failure', 'prefix only', 'wildcard only') { @{ Name = $name; Case = $case } }
        }
    ) {
        switch ($Case) {
            'declined' { $script:confirmation = 'N' }
            'audit failure' { Mock Write-EventLog { throw 'Application log unavailable' } }
            'prefix only' { $script:firstName = 'CLIENT' }
            'wildcard only' { $script:firstName = 'CLI*'; $script:exactName = 'CLI*' }
        }
        & $Name
        Should -Invoke Get-LapsADPassword -Times 0 -Exactly
        Should -Invoke Get-ADObject -ParameterFilter { $Properties -contains 'msFVE-RecoveryPassword' } -Times 0 -Exactly
        ($script:screen -join "`n") | Should -Not -Match $script:secret
    }

    It 'rejects the recovery ID <Id>' -ForEach @(@{ Id = '1111' }, @{ Id = '*' }, @{ Id = '22222222' }, @{ Id = '' }) {
        $script:recoveryId = $Id
        Do-BitLocker
        Should -Invoke Get-ADObject -ParameterFilter { $Properties -contains 'msFVE-RecoveryPassword' } -Times 0 -Exactly
        ($script:events[0] | ConvertFrom-Json).Result | Should -Be 'Failed'
    }

    It 'rejects an ambiguous short recovery ID' {
        $script:recoveries[1].'msFVE-RecoveryGuid' = [guid]'11111111-0000-3333-4444-555555555555'
        Do-BitLocker
        Should -Invoke Get-ADObject -ParameterFilter { $Properties -contains 'msFVE-RecoveryPassword' } -Times 0 -Exactly
    }
}

Describe 'Confirmed cleanup' {
    BeforeEach {
        $script:root = (New-Item -ItemType Directory -Path (Join-Path $TestDrive ([guid]::NewGuid()))).FullName
        $script:files = @(foreach ($name in 'first.tmp', 'second.tmp') {
            $path = Join-Path $script:root $name
            Set-Content -LiteralPath $path -Value 'fixture'
            (Get-Item -LiteralPath $path).LastWriteTime = (Get-Date).AddDays(-30)
            Get-Item -LiteralPath $path
        })
        $script:actions = @(
            [pscustomobject]@{ Kind = 'CleanFiles'; Target = $script:root; Label = 'files'; Files = $script:files; Cutoff = (Get-Date).AddDays(-7) }
            [pscustomobject]@{ Kind = 'CleanComponents'; Target = 'components'; Label = 'components'; Arguments = '/fixture' }
            [pscustomobject]@{ Kind = 'ReTrim'; Target = 'C'; Label = 'retrim' }
        )
        $script:selection = '1'
        $script:confirmation = 'j'
        $script:events = [Collections.Generic.List[string]]::new()
        Mock Write-Host {}
        Mock Write-Warning {}
        Mock Start-Process { [pscustomobject]@{ ExitCode = 0 } }
        Mock Optimize-Volume {}
        Mock Write-EventLog { $script:events.Add($Message) }
        Mock Read-Host { if ($Prompt -like '*wirklich*') { $script:confirmation } else { $script:selection } }
    }

    It 'runs only the selected action and audits it' {
        Invoke-CoreCleanup -Actions $script:actions | Should -Be 0
        Test-Path -LiteralPath $script:files[0].FullName | Should -BeFalse
        Should -Invoke Start-Process -Times 0 -Exactly
        Should -Invoke Optimize-Volume -Times 0 -Exactly
        $script:events.Count | Should -Be 2
        ($script:events[0] | ConvertFrom-Json).Result | Should -Be 'Confirmed'
        ($script:events[0] | ConvertFrom-Json).Target | Should -Be $script:root
        ($script:events[1] | ConvertFrom-Json).Result | Should -Be 'Succeeded'
    }

    It 'changes nothing for selection "<Selection>" and answer "<Answer>"' -ForEach @(
        @{ Selection = ''; Answer = 'j' }
        @{ Selection = '1,2,3'; Answer = 'N' }
    ) {
        $script:selection = $Selection
        $script:confirmation = $Answer
        Invoke-CoreCleanup -Actions $script:actions | Should -Be 0
        Test-Path -LiteralPath $script:files[0].FullName | Should -BeTrue
        Should -Invoke Start-Process -Times 0 -Exactly
        Should -Invoke Optimize-Volume -Times 0 -Exactly
        ($script:events[0] | ConvertFrom-Json).Result | Should -Be 'Cancelled'
    }

    It 'rejects the invalid selection "<Selection>"' -ForEach @(
        @{ Selection = '0' }, @{ Selection = '4' }, @{ Selection = '1-3' }, @{ Selection = '*' }, @{ Selection = '1,9' }
    ) {
        $script:selection = $Selection
        { Invoke-CoreCleanup -Actions $script:actions } | Should -Throw
        Test-Path -LiteralPath $script:files[0].FullName | Should -BeTrue
    }

    It 'changes nothing when the audit write fails' {
        Mock Write-EventLog { throw 'Application log unavailable' }
        { Invoke-CoreCleanup -Actions $script:actions } | Should -Throw
        Test-Path -LiteralPath $script:files[0].FullName | Should -BeTrue
    }

    It 'previews with WhatIf without prompting, auditing or deleting' {
        Invoke-CoreCleanup -Actions $script:actions -WhatIf | Should -Be 0
        Should -Invoke Read-Host -Times 0 -Exactly
        Should -Invoke Write-EventLog -Times 0 -Exactly
        Should -Invoke Start-Process -Times 0 -Exactly
        Test-Path -LiteralPath $script:files[0].FullName | Should -BeTrue
    }

    It 'keeps a file that changed after selection and reports a partial result' {
        (Get-Item -LiteralPath $script:files[0].FullName).LastWriteTime = Get-Date
        Invoke-CoreCleanup -Actions $script:actions | Should -Be 1
        Test-Path -LiteralPath $script:files[0].FullName | Should -BeTrue
        ($script:events[1] | ConvertFrom-Json).Result | Should -Be 'PartiallySucceeded: 1'
    }

    It 'keeps files when an ancestor becomes a link after selection' {
        $parent = Join-Path $script:root 'parent'
        $moved = Join-Path $script:root 'moved'
        $target = (New-Item -ItemType Directory -Path (Join-Path $parent 'target')).FullName
        $path = Join-Path $target 'old.tmp'
        Set-Content -LiteralPath $path -Value 'fixture'
        (Get-Item -LiteralPath $path).LastWriteTime = (Get-Date).AddDays(-30)
        $action = [pscustomobject]@{
            Kind = 'CleanFiles'; Target = $target; Label = 'files'; Files = @(Get-Item -LiteralPath $path); Cutoff = (Get-Date).AddDays(-7)
        }
        Move-Item -LiteralPath $parent -Destination $moved
        $type = if ($env:OS -eq 'Windows_NT') { 'Junction' } else { 'SymbolicLink' }
        $null = New-Item -ItemType $type -Path $parent -Target $moved
        try {
            Invoke-CoreCleanup -Actions @($action) | Should -Be 1
            Test-Path -LiteralPath (Join-Path $moved 'target/old.tmp') | Should -BeTrue
            ($script:events[1] | ConvertFrom-Json).Result | Should -Be 'Failed'
        } finally { [IO.Directory]::Delete($parent) }
    }
}
