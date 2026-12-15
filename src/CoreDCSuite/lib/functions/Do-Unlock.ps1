function Do-Unlock {
    Show-Header 'USER ENTSPERREN'
    try {
        # List, check and change on one DC; lockout state can differ between DCs.
        $server = [string](Get-ADDomainController -Discover -Writable -Service ADWS -ErrorAction Stop).HostName
        if (-not $server) { throw 'Kein beschreibbarer Domänencontroller gefunden.' }
        $locked = @(Search-ADAccount -UsersOnly -LockedOut -Server $server -ErrorAction Stop |
            Select-Object -ExpandProperty SamAccountName)
    } catch {
        Write-Host '  [ERR] Suche fehlgeschlagen.' -ForegroundColor Red
        return
    }
    if (-not $locked.Count) {
        Write-Host '  [OK] Keine gesperrten User.' -ForegroundColor Green
        return
    }
    Write-Host '  [!] Gesperrt: ' -NoNewline
    Write-Host ($locked -join ', ') -ForegroundColor Red -BackgroundColor Yellow
    Invoke-CoreADAccountAction -Action Unlock -Server $server -Prompt '  Username zum Entsperren (exakt)'
}
