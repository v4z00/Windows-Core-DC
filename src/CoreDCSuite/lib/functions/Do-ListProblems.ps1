function Do-ListProblems {
    Show-Header "PROBLEM-KONTEN (GESPERRT & DEAKTIVIERT)"

    # 1. Gesperrte
    Write-Host "`n [!] GESPERRTE USER:" -Fore Red
    $Locked = Search-ADAccount -UsersOnly -LockedOut | Select-Object Name, SamAccountName, LastLogonDate
    if ($Locked) { $Locked | Format-Table -AutoSize } else { Write-Host "  Keine." -Fore DarkGray }

    # 2. Deaktivierte
    Write-Host "`n [-] DEAKTIVIERTE USER:" -Fore Yellow
    $Disabled = Search-ADAccount -UsersOnly -AccountDisabled | Select-Object Name, SamAccountName, LastLogonDate
    if ($Disabled) { $Disabled | Format-Table -AutoSize } else { Write-Host "  Keine." -Fore DarkGray }
}
