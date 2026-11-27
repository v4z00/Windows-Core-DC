function Do-ListAdmins {
    Show-Header "DOMAIN ADMINS & STATUS"
    Write-Host "Suche Mitglieder..." -Fore Gray
    try {
        $members = Get-ADGroupMember -Identity "$((Get-ADDomain).DomainSID.Value)-512" -Recursive | Where-Object { $_.objectClass -eq "user" }
        $results = @()
        foreach ($m in $members) {
            $u = Get-ADUser -Identity $m.distinguishedName -Properties Enabled, LockedOut, LastLogonDate, PasswordLastSet
            $StatusStr = "AKTIV"
            if ($u.Enabled -eq $false) { $StatusStr = "DEAKTIVIERT" }
            if ($u.LockedOut -eq $true) { $StatusStr = "! GESPERRT !" }
            $results += [PSCustomObject]@{ User = $u.SamAccountName; Status = $StatusStr; LastLogin = $u.LastLogonDate; PW_Set = $u.PasswordLastSet }
        }
        if ($results.Count -gt 0) {
            Write-Host (("`nUSER".PadRight(20)) + ("STATUS".PadRight(15)) + "LAST LOGIN") -Fore Cyan
            Write-Host (("----".PadRight(20)) + ("------".PadRight(15)) + "----------") -Fore DarkGray
            foreach ($r in $results) {
                $Col = "Green"
                if ($r.Status -like "*DEAKTIVIERT*") { $Col = "DarkGray" }
                if ($r.Status -like "*GESPERRT*") { $Col = "Red" }
                Write-Host $r.User.PadRight(20) -NoNewline -Fore White
                Write-Host $r.Status.PadRight(15) -NoNewline -Fore $Col
                Write-Host $r.LastLogin -Fore Gray
            }
        }
    } catch { Write-Host "[ERROR] $($_.Exception.Message)" -Fore Red }
}
