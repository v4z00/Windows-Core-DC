#Requires -Version 5.1

BeforeAll {
    $functions = Join-Path $PSScriptRoot '../../src/CoreDCSuite/lib/functions'
    foreach ($file in Get-ChildItem -LiteralPath $functions -Filter '*.ps1') { . $file.FullName }

    function Get-SyntheticSecurity {
        param([string]$Owner = 'S-1-5-32-544', [object[]]$Rules = @(), [bool]$Link, [bool]$Directory = $true)
        [pscustomobject]@{ IsDirectory = $Directory; IsReparsePoint = $Link; OwnerSid = $Owner; Rules = $Rules }
    }
    function Get-SyntheticRule {
        param([string]$Sid, [int]$Rights, [bool]$InheritOnly)
        [pscustomobject]@{ Sid = $Sid; Rights = $Rights; InheritOnly = $InheritOnly }
    }
}

Describe 'Installer path protection' {
    BeforeEach {
        # Mirrors the usual drive root: users may create folders, and broader
        # rights are inherit-only.
        $script:paths = @{
            'C:\' = Get-SyntheticSecurity -Rules @(
                (Get-SyntheticRule 'S-1-5-32-545' 0x4), (Get-SyntheticRule 'S-1-5-11' 0x1301bf $true)
            )
            'C:\Suite' = Get-SyntheticSecurity -Rules @((Get-SyntheticRule 'S-1-5-18' 0x1f01ff))
        }
        Mock Get-CorePathSecurity { $script:paths[$Path] }
        Mock Add-CoreProtectedDirectory { $script:paths[$Path] = Get-SyntheticSecurity }
    }

    It 'accepts a protected directory and reports a missing one' {
        Assert-CoreSafePath 'C:\Suite' | Should -BeTrue
        Assert-CoreSafePath 'C:\Suite\missing' | Should -BeFalse
    }

    It 'accepts the observed drive root ACE with DELETE but without FILE_DELETE_CHILD' {
        $script:paths['C:\'].Rules = @(Get-SyntheticRule 'S-1-5-11' 0x1301bf)
        Assert-CoreSafePath 'C:\Suite' | Should -BeTrue
    }

    It 'still rejects dangerous root rights <Rights>' -ForEach @(
        @{ Rights = 0x40 }, @{ Rights = 0x40000 }, @{ Rights = 0x80000 }
        @{ Rights = 0x10000000 }, @{ Rights = 0x40000000 }
    ) {
        $script:paths['C:\'].Rules = @(Get-SyntheticRule 'S-1-5-11' $Rights)
        { Assert-CoreSafePath 'C:\Suite' } | Should -Throw '*Schreibrechte*'
    }

    It 'rejects an untrusted owner <Owner>' -ForEach @(@{ Owner = 'S-1-5-21-1-2-3-1001' }, @{ Owner = '' }) {
        $script:paths['C:\Suite'].OwnerSid = $Owner
        { Assert-CoreSafePath 'C:\Suite' } | Should -Throw '*Besitzer*'
    }

    It 'rejects rights <Rights> for an ordinary account' -ForEach @(
        @{ Rights = 0x2 }, @{ Rights = 0x4 }, @{ Rights = 0x10 }, @{ Rights = 0x40 }, @{ Rights = 0x100 }
        @{ Rights = 0x10000 }, @{ Rights = 0x40000 }, @{ Rights = 0x80000 }, @{ Rights = 0x10000000 }, @{ Rights = 0x40000000 }
    ) {
        $script:paths['C:\Suite'].Rules = @(Get-SyntheticRule 'S-1-5-32-545' $Rights)
        { Assert-CoreSafePath 'C:\Suite' } | Should -Throw '*Schreibrechte*'
    }

    It 'allows read access and an inherit-only CREATOR OWNER entry' {
        $script:paths['C:\Suite'].Rules = @(
            (Get-SyntheticRule 'S-1-5-32-545' 0x1200a9), (Get-SyntheticRule 'S-1-3-0' 0x10000000 $true)
        )
        Assert-CoreSafePath 'C:\Suite' | Should -BeTrue
    }

    It 'rejects a link at <LinkPath>' -ForEach @(@{ LinkPath = 'C:\Suite' }, @{ LinkPath = 'C:\Suite\state' }) {
        $script:paths['C:\Suite\state'] = Get-SyntheticSecurity
        $script:paths[$LinkPath] = Get-SyntheticSecurity -Link $true
        { Assert-CoreSafePath 'C:\Suite\state' } | Should -Throw '*Symlinks*'
    }

    It 'rejects an ancestor with <Rights> for an ordinary account' -ForEach @(
        @{ Rights = 0x40 }, @{ Rights = 0x10000 }
    ) {
        $script:paths['C:\Suite\state'] = Get-SyntheticSecurity
        $script:paths['C:\Suite'].Rules = @(Get-SyntheticRule 'S-1-5-32-545' $Rights)
        { Assert-CoreSafePath 'C:\Suite\state' } | Should -Throw '*Schreibrechte*'
    }

    It 'rejects the path <Value>' -ForEach @(
        @{ Value = '\\server\share\x' }, @{ Value = 'C:\' }, @{ Value = 'C:relative' }, @{ Value = 'C:\a\..\b' }
        @{ Value = 'C:\a:stream' }, @{ Value = 'C:\a.' }, @{ Value = 'C:\a/b' }, @{ Value = 'C:\a\\b' }
    ) {
        { Assert-CoreSafePath $Value } | Should -Throw
        Should -Invoke Add-CoreProtectedDirectory -Times 0 -Exactly
    }

    It 'rejects unsafe content below a safe directory' {
        $script:paths['C:\Suite\planted.ps1'] = Get-SyntheticSecurity -Owner 'S-1-5-21-1-2-3-1001' -Directory $false
        Mock Get-ChildItem { [pscustomobject]@{ FullName = 'C:\Suite\planted.ps1' } }
        { Assert-CoreSafeTree 'C:\Suite' } | Should -Throw '*Besitzer*'
    }

    It 'creates each missing level protected and leaves existing levels alone' {
        Initialize-CoreProtectedDirectory 'C:\Suite\a\b'
        Should -Invoke Add-CoreProtectedDirectory -Times 2 -Exactly
        Should -Invoke Add-CoreProtectedDirectory -ParameterFilter { $Path -eq 'C:\Suite' } -Times 0 -Exactly
    }

    It 'fails when another account wins the creation race' {
        Mock Add-CoreProtectedDirectory { $script:paths[$Path] = Get-SyntheticSecurity -Owner 'S-1-5-21-1-2-3-1001' }
        { Initialize-CoreProtectedDirectory 'C:\Suite\raced' } | Should -Throw '*Besitzer*'
    }
}

Describe 'Scheduled task ownership' {
    BeforeEach {
        $script:task = [pscustomobject]@{ OwnerSid = 'S-1-5-32-544'; Description = '[CoreDC] fixture' }
        Mock Get-CoreTaskRegistration { $script:task }
    }

    It 'accepts a missing task and a trusted owner' {
        { Assert-CoreTaskOwnership -Name fixture -Path '\Ansible\' } | Should -Not -Throw
        $script:task = $null
        { Assert-CoreTaskOwnership -Name fixture -Path '\Ansible\' } | Should -Not -Throw
    }

    It 'rejects owner "<Owner>" even with the marker and adoption' -ForEach @(
        @{ Owner = 'S-1-5-21-1-2-3-1001' }, @{ Owner = 'S-1-5-32-545' }, @{ Owner = $null }
    ) {
        $script:task.OwnerSid = $Owner
        { Assert-CoreTaskOwnership -Name fixture -Path '\Ansible\' -Adopt } | Should -Throw '*owner SID*'
    }

    It 'requires adoption for an unmarked task' {
        $script:task.Description = 'foreign task'
        { Assert-CoreTaskOwnership -Name fixture -Path '\Ansible\' } | Should -Throw '*adoption*'
        { Assert-CoreTaskOwnership -Name fixture -Path '\Ansible\' -Adopt } | Should -Not -Throw
    }

    It 'fails closed when the registration cannot be read' {
        Mock Get-CoreTaskRegistration { throw 'Access denied' }
        { Assert-CoreTaskOwnership -Name fixture -Path '\Ansible\' -Adopt } | Should -Throw '*Access denied*'
    }

    It 'treats only a not-found result as missing and reads the owner from the descriptor' {
        $script:mode = 'owner'
        Mock New-Object -ParameterFilter { $ComObject -eq 'Schedule.Service' } {
            $task = [pscustomobject]@{
                Definition = [pscustomobject]@{ RegistrationInfo = [pscustomobject]@{ Description = '[CoreDC] fixture' } }
            }
            $task | Add-Member ScriptMethod GetSecurityDescriptor { param($Information) 'O:S-1-5-21-1-2-3-1001' }
            $folder = [pscustomobject]@{ Task = $task }
            $folder | Add-Member ScriptMethod GetTask {
                param($Name)
                if ($script:mode -eq 'missing') { throw ([IO.FileNotFoundException]::new('fixture')) }
                if ($script:mode -eq 'denied') { throw ([UnauthorizedAccessException]::new('fixture')) }
                $this.Task
            }
            $service = [pscustomobject]@{ Folder = $folder }
            $service | Add-Member ScriptMethod Connect {}
            $service | Add-Member ScriptMethod GetFolder { param($Path) $this.Folder }
            $service
        }
        # The task tests replace this function with a mock; load the real one here.
        . (Join-Path $PSScriptRoot '../../src/CoreDCSuite/lib/functions/Get-CoreTaskRegistration.ps1')
        $real = ${function:Get-CoreTaskRegistration}
        (& $real -Name fixture -Path '\Ansible\').OwnerSid | Should -Be 'S-1-5-21-1-2-3-1001'
        $script:mode = 'missing'
        & $real -Name fixture -Path '\Ansible\' | Should -BeNullOrEmpty
        $script:mode = 'denied'
        { & $real -Name fixture -Path '\Ansible\' } | Should -Throw
    }
}
