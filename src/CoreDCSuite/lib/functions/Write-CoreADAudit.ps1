function Write-CoreADAudit {
    param([string]$Action, $User, [string]$Result)

    $actor = if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        try { $identity.Name } finally { $identity.Dispose() }
    } else {
        [Environment]::UserName
    }

    $message = [ordered]@{
        Actor = $actor
        Target = if ($null -ne $User) { $User.SamAccountName }
        DistinguishedName = if ($null -ne $User) { $User.DistinguishedName }
        TimestampUtc = [DateTime]::UtcNow.ToString('o')
        Action = $Action
        Result = $Result
    } | ConvertTo-Json -Compress

    $type = if ($Result -in @('Confirmed', 'Succeeded')) { 'Information' } else { 'Warning' }
    Write-EventLog -LogName Application -Source CoreDCSuite -EventId 4100 -EntryType $type -Message $message -ErrorAction Stop
}
