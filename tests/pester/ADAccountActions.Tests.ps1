#Requires -Version 5.1

BeforeAll {
    $functions = Join-Path $PSScriptRoot '../../src/CoreDCSuite/lib/functions'
    foreach ($file in Get-ChildItem -LiteralPath $functions -Filter '*.ps1') {
        . $file.FullName
    }

    # Local stubs let Pester mock the Windows-only commands on any platform.
    function Get-ADDomainController {
        [CmdletBinding()] param([switch]$Discover, [switch]$Writable, [string[]]$Service)
        throw 'Unmocked Get-ADDomainController'
    }
    function Get-ADUser {
        [CmdletBinding()] param([string]$Identity, [string]$Server, [string[]]$Properties)
        throw 'Unmocked Get-ADUser'
    }
    function Get-ADAccountAuthorizationGroup {
        [CmdletBinding()] param([string]$Identity, [string]$Server)
        throw 'Unmocked Get-ADAccountAuthorizationGroup'
    }
    function Search-ADAccount {
        [CmdletBinding()] param([switch]$UsersOnly, [switch]$AccountDisabled, [switch]$LockedOut, [string]$Server)
        throw 'Unmocked Search-ADAccount'
    }
    function Set-ADAccountPassword {
        [CmdletBinding(SupportsShouldProcess)]
        param([string]$Identity, [string]$Server, [Security.SecureString]$NewPassword, [switch]$Reset)
        throw 'Unmocked Set-ADAccountPassword'
    }
    function Set-ADUser {
        [CmdletBinding(SupportsShouldProcess)]
        param([string]$Identity, [string]$Server, [bool]$ChangePasswordAtLogon)
        throw 'Unmocked Set-ADUser'
    }
    function Unlock-ADAccount {
        [CmdletBinding(SupportsShouldProcess)] param([string]$Identity, [string]$Server)
        throw 'Unmocked Unlock-ADAccount'
    }
    function Disable-ADAccount {
        [CmdletBinding(SupportsShouldProcess)] param([string]$Identity, [string]$Server)
        throw 'Unmocked Disable-ADAccount'
    }
    function Enable-ADAccount {
        [CmdletBinding(SupportsShouldProcess)] param([string]$Identity, [string]$Server)
        throw 'Unmocked Enable-ADAccount'
    }
    function Write-EventLog {
        [CmdletBinding()]
        param([string]$LogName, [string]$Source, [int]$EventId, [string]$EntryType, [string]$Message)
        throw 'Unmocked Write-EventLog'
    }
}

Describe 'Interactive AD account changes' {
    BeforeEach {
        $script:Config = [pscustomobject]@{}
        $script:target = [pscustomobject]@{
            SamAccountName = 'example-user'
            DisplayName = 'Example User'
            DistinguishedName = 'CN=Example User,OU=Test,DC=example,DC=test'
            ObjectGUID = [guid]::NewGuid()
            Enabled = $true
            LockedOut = $false
            adminCount = $null
        }
        $script:group = [pscustomobject]@{
            SamAccountName = 'Domain Users'
            DistinguishedName = 'CN=Domain Users,CN=Users,DC=example,DC=test'
            SID = 'S-1-5-21-1-2-3-513'
        }
        $script:firstPassword = 'FixtureSecret42!'
        $script:secondPassword = $script:firstPassword
        $script:confirmation = 'j'
        $script:unlockChoice = 'N'
        $script:events = [Collections.Generic.List[string]]::new()

        Mock Show-Header {}
        Mock Write-Host {}
        Mock Out-Host {}
        Mock Write-Warning {}
        Mock Get-ADDomainController { [pscustomobject]@{ HostName = 'dc.example.test' } }
        Mock Get-ADUser { $script:target }
        Mock Get-ADAccountAuthorizationGroup { $script:group }
        Mock Search-ADAccount { $script:target }
        Mock Set-ADAccountPassword {}
        Mock Set-ADUser {}
        Mock Unlock-ADAccount {}
        Mock Disable-ADAccount {}
        Mock Enable-ADAccount {}
        Mock Write-EventLog { $script:events.Add($Message) }
        Mock Read-Host {
            switch -Wildcard ($Prompt) {
                '*Username*' { 'lookup-value'; break }
                '*wirklich*' { $script:confirmation; break }
                '*wiederholen' { ConvertTo-SecureString $script:secondPassword -AsPlainText -Force }
                '*Neues Passwort' { ConvertTo-SecureString $script:firstPassword -AsPlainText -Force }
                '*Anmeldung*' { '' }
                '*entsperren*' { $script:unlockChoice }
                default { throw "Unexpected prompt: $Prompt" }
            }
        }
    }

    It 'blocks effective membership in the protected group with SID <Sid>' -ForEach @(
        @{ Sid = 'S-1-5-21-1-2-3-512' }
        @{ Sid = 'S-1-5-21-4-5-6-519' }
        @{ Sid = 'S-1-5-21-4-5-6-518' }
        @{ Sid = 'S-1-5-32-544' }
        @{ Sid = 'S-1-5-32-548' }
    ) {
        # The authorization-group response already includes nested membership.
        $script:group.SID = $Sid
        $script:group.SamAccountName = 'Renamed group'
        Do-Reset
        Should -Invoke Set-ADAccountPassword -Times 0 -Exactly
        Should -Invoke Read-Host -ParameterFilter { $AsSecureString } -Times 0 -Exactly
        ($script:events[0] | ConvertFrom-Json).Result | Should -Be 'Blocked'
    }

    It 'blocks adminCount 1 before querying security groups' {
        $script:target.adminCount = 1
        Do-Reset
        Should -Invoke Get-ADAccountAuthorizationGroup -Times 0 -Exactly
        Should -Invoke Set-ADAccountPassword -Times 0 -Exactly
        ($script:events[0] | ConvertFrom-Json).Result | Should -Be 'Blocked'
    }

    It 'uses the configured protected group DN and honours a false BlockAdminCount' {
        $script:Config = [pscustomobject]@{
            Reset = [pscustomobject]@{
                ProtectedGroups = @($script:group.DistinguishedName)
                BlockAdminCount = $false
            }
        }
        $script:target.adminCount = 1

        Do-Reset
        Should -Invoke Get-ADAccountAuthorizationGroup -Times 1 -Exactly
        Should -Invoke Set-ADAccountPassword -Times 0 -Exactly
        ($script:events[0] | ConvertFrom-Json).Result | Should -Be 'Blocked'
    }

    It 'fails closed when the security group lookup fails' {
        Mock Get-ADAccountAuthorizationGroup { throw 'Global catalog unavailable' }
        Do-Reset
        Should -Invoke Set-ADAccountPassword -Times 0 -Exactly
        ($script:events[0] | ConvertFrom-Json).Result | Should -Be 'Failed'
    }

    It 'audits lookup failure without recording unresolved input' {
        Mock Get-ADUser { throw 'Account not found' }
        Do-Reset
        Should -Invoke Set-ADAccountPassword -Times 0 -Exactly
        $script:events[0] | Should -Not -Match 'lookup-value'
        $event = $script:events[0] | ConvertFrom-Json
        $event.Target | Should -BeNullOrEmpty
        $event.Result | Should -Be 'Failed'
    }

    It 'cancels the reset on N without asking for a password' {
        $script:confirmation = 'N'
        Do-Reset
        Should -Invoke Read-Host -ParameterFilter {
            $Prompt -eq 'Passwort für example-user wirklich zurücksetzen? (j/N)'
        } -Times 1 -Exactly
        Should -Invoke Read-Host -ParameterFilter { $AsSecureString } -Times 0 -Exactly
        Should -Invoke Set-ADAccountPassword -Times 0 -Exactly
        ($script:events[0] | ConvertFrom-Json).Result | Should -Be 'Cancelled'
    }

    It 'rejects different secure passwords of the same length' {
        $script:secondPassword = 'FixtureSecret43!'
        Do-Reset
        Should -Invoke Read-Host -ParameterFilter { $AsSecureString } -Times 2 -Exactly
        Should -Invoke Set-ADAccountPassword -Times 0 -Exactly
        ($script:events[0] | ConvertFrom-Json).Result | Should -Be 'PasswordMismatchOrEmpty'
    }

    It 'resets by resolved DN, requires a change at logon by default, and audits without secrets' {
        Do-Reset
        Should -Invoke Set-ADAccountPassword -Times 1 -Exactly
        Should -Invoke Set-ADAccountPassword -ParameterFilter {
            $Identity -eq $script:target.DistinguishedName -and $Server -eq 'dc.example.test' -and
            $Reset -and $NewPassword -is [Security.SecureString]
        } -Times 1 -Exactly
        Should -Invoke Set-ADUser -ParameterFilter {
            $Identity -eq $script:target.DistinguishedName -and $ChangePasswordAtLogon
        } -Times 1 -Exactly
        Should -Invoke Unlock-ADAccount -Times 0 -Exactly
        Should -Invoke Write-EventLog -ParameterFilter {
            $LogName -eq 'Application' -and $Source -eq 'CoreDCSuite' -and $EventId -eq 4100
        } -Times 2 -Exactly

        $script:events.Count | Should -Be 2
        foreach ($message in $script:events) {
            $message | Should -Not -Match ([regex]::Escape($script:firstPassword))
            $event = $message | ConvertFrom-Json
            $event.PSObject.Properties.Name | Should -HaveCount 6
            $event.Actor | Should -Not -BeNullOrEmpty
            $event.Target | Should -Be 'example-user'
            $event.DistinguishedName | Should -Be $script:target.DistinguishedName
            $event.TimestampUtc | Should -Not -BeNullOrEmpty
            $event.Action | Should -Be 'Reset'
        }
        ($script:events[0] | ConvertFrom-Json).Result | Should -Be 'Confirmed'
        ($script:events[1] | ConvertFrom-Json).Result | Should -Be 'Succeeded'
    }

    It 'can default to no change at logon and optionally unlock a locked account' {
        $script:Config = [pscustomobject]@{ Reset = [pscustomobject]@{ ChangePasswordAtLogon = $false } }
        $script:target.LockedOut = $true
        $script:unlockChoice = 'j'

        Do-Reset
        Should -Invoke Set-ADUser -Times 0 -Exactly
        Should -Invoke Unlock-ADAccount -ParameterFilter {
            $Identity -eq $script:target.DistinguishedName -and $Server -eq 'dc.example.test'
        } -Times 1 -Exactly
        ($script:events[1] | ConvertFrom-Json).Result | Should -Be 'Succeeded'
    }

    It 'reports a partially successful reset when an optional update fails' {
        Mock Set-ADUser { throw 'PasswordNeverExpires' }
        Do-Reset
        Should -Invoke Set-ADAccountPassword -Times 1 -Exactly
        ($script:events[1] | ConvertFrom-Json).Result | Should -Be 'PartiallySucceeded: ChangePasswordAtLogonFailed'
    }

    It 'blocks a mutation if the audit write fails before the reset' {
        Mock Write-EventLog { throw 'Application log unavailable' }
        Do-Reset
        Should -Invoke Set-ADAccountPassword -Times 0 -Exactly
        Should -Invoke Write-Warning -Times 1 -Exactly
    }

    It 'rechecks group protection after confirmation and password entry' {
        Mock Get-ADAccountAuthorizationGroup {
            if ($script:protectionRead) {
                [pscustomobject]@{ SID = 'S-1-5-32-544' }
            } else {
                $script:protectionRead = $true
                $script:group
            }
        }
        $script:protectionRead = $false
        Do-Reset
        Should -Invoke Set-ADAccountPassword -Times 0 -Exactly
        ($script:events[0] | ConvertFrom-Json).Result | Should -Be 'Blocked'
    }

    It 'rejects a replacement object with the same distinguished name' {
        Mock Get-ADUser -ParameterFilter { $Identity -eq $script:target.DistinguishedName } {
            $replacement = $script:target.PSObject.Copy()
            $replacement.ObjectGUID = [guid]::NewGuid()
            $replacement
        }
        Do-Reset
        Should -Invoke Set-ADAccountPassword -Times 0 -Exactly
        ($script:events[0] | ConvertFrom-Json).Result | Should -Be 'Failed'
    }

    It '<Action> confirms, changes the resolved account and audits the result' -ForEach @(
        @{ Action = 'Disable' }
        @{ Action = 'Enable' }
    ) {
        & "Do-$Action"
        Should -Invoke "$Action-ADAccount" -ParameterFilter {
            $Identity -eq $script:target.DistinguishedName -and $Server -eq 'dc.example.test'
        } -Times 1 -Exactly
        $event = $script:events[1] | ConvertFrom-Json
        $event.Action | Should -Be $Action
        $event.Result | Should -Be 'Succeeded'
    }

    It '<Action> honors cancellation and group protection' -ForEach @(
        @{ Action = 'Disable'; Answer = 'N'; SID = 'S-1-5-21-1-2-3-513'; Result = 'Cancelled' }
        @{ Action = 'Disable'; Answer = 'j'; SID = 'S-1-5-32-548'; Result = 'Blocked' }
        @{ Action = 'Enable'; Answer = 'N'; SID = 'S-1-5-21-1-2-3-513'; Result = 'Cancelled' }
        @{ Action = 'Enable'; Answer = 'j'; SID = 'S-1-5-32-548'; Result = 'Blocked' }
    ) {
        $script:confirmation = $Answer
        $script:group.SID = $SID
        & "Do-$Action"
        Should -Invoke "$Action-ADAccount" -Times 0 -Exactly
        ($script:events[0] | ConvertFrom-Json).Result | Should -Be $Result
    }

    It 'unlocks exactly the confirmed account on the searched DC and audits it' {
        $script:target.LockedOut = $true
        Do-Unlock
        Should -Invoke Search-ADAccount -ParameterFilter { $LockedOut -and $Server -eq 'dc.example.test' } -Times 1 -Exactly
        Should -Invoke Unlock-ADAccount -Times 1 -Exactly
        Should -Invoke Unlock-ADAccount -ParameterFilter {
            $Identity -eq $script:target.DistinguishedName -and $Server -eq 'dc.example.test'
        } -Times 1 -Exactly
        $script:events.Count | Should -Be 2
        ($script:events[0] | ConvertFrom-Json).Result | Should -Be 'Confirmed'
        ($script:events[1] | ConvertFrom-Json).Action | Should -Be 'Unlock'
        ($script:events[1] | ConvertFrom-Json).Result | Should -Be 'Succeeded'
    }

    It 'does not unlock when <Case>' -ForEach @(
        @{ Case = 'the confirmation is declined'; Locked = $true; Answer = 'N'; Result = 'Cancelled' }
        @{ Case = 'the selected account is not locked'; Locked = $false; Answer = 'j'; Result = 'NotLocked' }
    ) {
        $script:target.LockedOut = $Locked
        $script:confirmation = $Answer
        Do-Unlock
        Should -Invoke Unlock-ADAccount -Times 0 -Exactly
        ($script:events[0] | ConvertFrom-Json).Result | Should -Be $Result
    }

    It 'does not unlock when the audit write fails' {
        $script:target.LockedOut = $true
        Mock Write-EventLog { throw 'Application log unavailable' }
        Do-Unlock
        Should -Invoke Unlock-ADAccount -Times 0 -Exactly
    }
}
