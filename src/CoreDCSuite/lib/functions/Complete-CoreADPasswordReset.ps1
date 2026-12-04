function Complete-CoreADPasswordReset {
    param([string]$Identity, [string]$Server, [bool]$ChangeAtLogon, [bool]$Unlock)

    $failures = @()
    if ($ChangeAtLogon) {
        try {
            Set-ADUser -Identity $Identity -Server $Server -ChangePasswordAtLogon $true -Confirm:$false -ErrorAction Stop
        } catch {
            Write-Host '  [ERR] Passwort wurde gesetzt. Die Änderung bei der nächsten Anmeldung konnte nicht erzwungen werden.' -ForegroundColor Red
            $failures += 'ChangePasswordAtLogonFailed'
        }
    }
    if ($Unlock) {
        try {
            Unlock-ADAccount -Identity $Identity -Server $Server -Confirm:$false -ErrorAction Stop
        } catch {
            Write-Host '  [ERR] Passwort wurde gesetzt. Das Konto konnte nicht entsperrt werden.' -ForegroundColor Red
            $failures += 'UnlockFailed'
        }
    }
    if ($failures.Count) { return 'PartiallySucceeded: ' + ($failures -join ', ') }
    return 'Succeeded'
}
