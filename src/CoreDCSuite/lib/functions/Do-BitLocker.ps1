function Do-BitLocker {
    Show-Header "BITLOCKER KEYS / RECOVERY-ID"
    $InputName = Read-Host "  Computername (z.B. LAPTOP*)"
    if ([string]::IsNullOrWhiteSpace($InputName)) { Write-Host "  Kein Computer angegeben."; return }; if (-not $InputName.Contains("*")) { $SearchStr = "$InputName*" } else { $SearchStr = $InputName }
    try {
        Write-Host "  Suche Computer '$SearchStr'..." -Fore DarkGray
        $Comps = Get-ADComputer -Filter { Name -like $SearchStr } -ErrorAction Stop
        if ($Comps) {
            foreach ($C in $Comps) {
                Write-Host "`n  > COMPUTER: " -NoNewline; Write-Host $C.Name.ToUpper() -Fore Yellow
                $Keys = Get-ADObject -Filter "objectClass -eq 'msFVE-RecoveryInformation'" -SearchBase $C.DistinguishedName -Properties msFVE-RecoveryPassword, msFVE-RecoveryGuid, whenCreated | Sort-Object whenCreated -Descending
                if ($Keys) {
                    foreach ($K in $Keys) {
                        Write-Host "    Erstellt: $($K.whenCreated)" -Fore Cyan
                        $recoveryId = $K.'msFVE-RecoveryGuid'
                        if ($recoveryId -is [byte[]]) { $recoveryId = New-Object Guid (,$recoveryId) }
                        Write-Host "    Recovery-ID: $recoveryId" -Fore Yellow
                        Write-Host "    KEY: $($K.'msFVE-RecoveryPassword')" -Fore White -Back DarkBlue
                    }
                    Write-Host "    Recovery-ID mit der Anzeige am betroffenen Geraet abgleichen." -Fore Gray
                } else { Write-Host "    [INFO] Keine BitLocker-Keys im AD." -Fore Red }
            }
        } else { Write-Host "  [!] Computer nicht gefunden." -Fore Red }
    } catch { Write-Host "  [ERR] Fehler: $($_.Exception.Message)" -Fore Red }
}
