function Do-Enable {
    Show-Header 'USER AKTIVIEREN'
    Write-Host 'Suche deaktivierte Konten...' -ForegroundColor DarkGray
    try {
        $disabledUsers = Search-ADAccount -UsersOnly -AccountDisabled -ErrorAction Stop |
            Select-Object Name, SamAccountName, LastLogonDate
    } catch {
        Write-Host '  [ERR] Suche fehlgeschlagen.' -ForegroundColor Red
        return
    }
    if (-not $disabledUsers) {
        Write-Host '  [OK] Keine deaktivierten Konten.' -ForegroundColor Green
        return
    }
    Write-Host "`nDEAKTIVIERTE USER:" -ForegroundColor Yellow
    $disabledUsers | Format-Table -AutoSize | Out-Host
    Invoke-CoreADAccountAction -Action Enable -Prompt '  Username zum Aktivieren'
}
