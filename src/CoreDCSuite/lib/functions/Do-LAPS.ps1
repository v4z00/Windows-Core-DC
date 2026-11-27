function Do-LAPS {
    Show-Header "WINDOWS LAPS (DECRYPTED)"
    $InputName = Read-Host "  Computername (z.B. CLI*)"
    if ([string]::IsNullOrWhiteSpace($InputName)) { Write-Host "  Kein Computer angegeben."; return }; if (-not $InputName.Contains("*")) { $SearchStr = "$InputName*" } else { $SearchStr = $InputName }
    try {
        Write-Host "  Suche nach '$SearchStr'..." -Fore DarkGray
        $Comps = Get-ADComputer -Filter { Name -like $SearchStr } -ErrorAction Stop
        if ($Comps) {
            foreach ($C in $Comps) {
                Write-Host "`n  > COMPUTER: " -NoNewline; Write-Host $C.Name.ToUpper() -Fore Yellow
                try {
                    $LapsObj = Get-LapsADPassword -Identity $C.DistinguishedName -AsPlainText -ErrorAction Stop
                    if ($LapsObj.Password) {
                        Write-Host "    PASSWORD: " -NoNewline; Write-Host " $($LapsObj.Password) " -ForegroundColor White -BackgroundColor DarkMagenta
                        Write-Host "    STATUS:   " -NoNewline; Write-Host "Entschluesselt" -Fore Green
                    } else { Write-Host "    PASSWORD: " -NoNewline; Write-Host "[LEER / NICHT AKTIV]" -Fore DarkGray }
                } catch { Write-Host "    ERROR:    " -NoNewline; Write-Host "Decryption fehlgeschlagen" -Fore Red }
            }
        } else { Write-Host "  [!] Kein Computer gefunden." -Fore Red }
    } catch { Write-Host "  [ERR] $($_.Exception.Message)" -Fore Red }
}
