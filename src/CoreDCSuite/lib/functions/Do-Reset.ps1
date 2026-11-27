function Do-Reset {
    Show-Header "PASSWORT RESET"
    $u = Read-Host "  Username"
    try {
        $user = Get-ADUser $u -ErrorAction Stop
        $p = Read-Host "  Neues Passwort" -AsSecureString
        Set-ADAccountPassword -Identity $u -NewPassword $p -Reset -ErrorAction Stop
        Write-Host "  [OK] Gesetzt." -Fore Green
    } catch { Write-Host "  [ERR] $($_.Exception.Message)" -Fore Red }
}
