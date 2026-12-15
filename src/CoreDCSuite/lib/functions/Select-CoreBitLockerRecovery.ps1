function Select-CoreBitLockerRecovery {
    param([Parameter(Mandatory)]$Computer, [Parameter(Mandatory)][string]$Server)

    # List metadata only. The recovery password is not requested here.
    $entries = @(Get-ADObject -Filter "objectClass -eq 'msFVE-RecoveryInformation'" -SearchBase $Computer.DistinguishedName `
        -Server $Server -Properties 'msFVE-RecoveryGuid', 'whenCreated' -ErrorAction Stop |
        Sort-Object whenCreated -Descending | ForEach-Object {
            $id = $_.'msFVE-RecoveryGuid'
            if ($id -is [byte[]]) { $id = New-Object Guid (,$id) }
            [pscustomobject]@{ Id = [string]$id; Created = $_.whenCreated; ObjectGUID = $_.ObjectGUID; DistinguishedName = $_.DistinguishedName }
        })
    if (-not $entries.Count) {
        Write-Host '  [INFO] Keine BitLocker-Keys im AD.' -ForegroundColor Yellow
        return
    }
    foreach ($entry in $entries) { Write-Host "    Recovery-ID: $($entry.Id)   Erstellt: $($entry.Created)" }
    Write-Host '    Recovery-ID mit der Anzeige am betroffenen Geraet abgleichen.' -ForegroundColor Gray

    $wanted = ([string](Read-Host '  Recovery-ID (vollstaendig oder die ersten 8 Zeichen)')).Trim().Trim('{', '}')
    if ($wanted -notmatch '^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$|^[0-9A-Fa-f]{8}$') {
        throw 'Ungueltige Recovery-ID.'
    }
    $selected = @($entries | Where-Object { $_.Id.StartsWith($wanted, [StringComparison]::OrdinalIgnoreCase) })
    if ($selected.Count -ne 1) { throw 'Die Recovery-ID ist nicht eindeutig.' }
    return $selected[0]
}
