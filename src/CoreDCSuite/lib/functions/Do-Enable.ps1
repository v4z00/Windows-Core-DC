function Do-Enable {
    Show-Header "USER AKTIVIEREN"
    Write-Host "Suche deaktivierte Konten..." -Fore DarkGray
    try {
        $DisabledUsers = Search-ADAccount -UsersOnly -AccountDisabled | Select-Object Name, SamAccountName, LastLogonDate
        if ($DisabledUsers) {
            Write-Host "`nDEAKTIVIERTE USER:" -Fore Yellow
            $DisabledUsers | Format-Table -AutoSize
            $u = Read-Host "  Username zum Aktivieren"
            try { Enable-ADAccount -Identity $u -ErrorAction Stop; Write-Host "  [OK] Account '$u' ist jetzt AKTIV." -Fore Green }
            catch { Write-Host "  [ERR] Fehler: $($_.Exception.Message)" -Fore Red }
        } else { Write-Host "  [OK] Keine deaktivierten Konten." -Fore Green }
    } catch { Write-Host "  [ERR] Suche fehlgeschlagen." -Fore Red }
}
