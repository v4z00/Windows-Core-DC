function Do-Recycle {
    Show-Header "PAPIERKORB"
    Get-ADObject -Filter 'isDeleted -eq $true' -IncludeDeletedObjects | Select-Object Name, DistinguishedName | Format-Table -AutoSize
    Write-Host "  (Restore via 'a' Menue)" -Fore Gray
}
