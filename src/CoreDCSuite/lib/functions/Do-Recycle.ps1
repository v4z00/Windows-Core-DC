function Do-Recycle {
    Show-Header "PAPIERKORB"
    Get-ADObject -Filter 'isDeleted -eq $true' -IncludeDeletedObjects | Select Name, DistinguishedName | ft -AutoSize
    Write-Host "  (Restore via 'a' Menue)" -Fore Gray
}
