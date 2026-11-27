function Do-Unlock {
    Show-Header "USER ENTSPERREN"
    $locked = Search-ADAccount -UsersOnly -LockedOut | Select-Object -ExpandProperty SamAccountName
    if (-not $locked) { Write-Host "  [OK] Keine gesperrten User." -Fore Green }
    else {
        Write-Host "  [!] Gesperrt: " -NoNewline; Write-Host "$($locked -join ', ')" -Fore Red -Back Yellow
        $u = Read-Host "`n  Username"
        try { Unlock-ADAccount -Identity $u -ErrorAction Stop; Write-Host "  [OK] Entsperrt." -Fore Green }
        catch { Write-Host "  [ERR] $($_.Exception.Message)" -Fore Red }
    }
}
