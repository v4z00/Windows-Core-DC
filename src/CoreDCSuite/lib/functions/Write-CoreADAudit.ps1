function Write-CoreADAudit {
    param([string]$Action, $User, [string]$Result)

    $actor = if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        try { $identity.Name } finally { $identity.Dispose() }
    } else {
        [Environment]::UserName
    }

    $target = $null
    $distinguishedName = $null
    if ($null -ne $User) {
        $target = $User.SamAccountName
        $distinguishedName = $User.DistinguishedName
    }
    $message = [ordered]@{
        Actor = $actor
        Target = $target
        DistinguishedName = $distinguishedName
        TimestampUtc = [DateTime]::UtcNow.ToString('o')
        Action = $Action
        Result = $Result
    } | ConvertTo-Json -Compress

    $type = if ($Result -in @('Confirmed', 'Succeeded')) { 'Information' } else { 'Warning' }
    Write-EventLog -LogName Application -Source CoreDCSuite -EventId 4100 -EntryType $type -Message $message -ErrorAction Stop
}
