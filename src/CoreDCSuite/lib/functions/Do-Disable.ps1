function Do-Disable {
    Show-Header "USER DEAKTIVIEREN"
    $u = Read-Host "  Username"
    try { Disable-ADAccount -Identity $u -Confirm -ErrorAction Stop; Write-Host "  [OK] Deaktiviert." -Fore DarkRed }
    catch { Write-Host "  [ERR] $($_.Exception.Message)" -Fore Red }
}
