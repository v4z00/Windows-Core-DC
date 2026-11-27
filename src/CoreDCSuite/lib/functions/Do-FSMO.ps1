function Do-FSMO {
    Show-Header "FSMO ROLLEN VERTEILUNG"
    try {
        $Forest = Get-ADForest; $Domain = Get-ADDomain
        Write-Host "`n [FOREST ROLES]" -Fore Magenta
        Write-Host " Schema Master:      " -NoNewline; Write-Host $Forest.SchemaMaster -Fore White
        Write-Host " Naming Master:      " -NoNewline; Write-Host $Forest.DomainNamingMaster -Fore White
        Write-Host "`n [DOMAIN ROLES]" -Fore Magenta
        Write-Host " PDC Emulator:       " -NoNewline; Write-Host $Domain.PDCEmulator -Fore Cyan
        Write-Host " RID Master:         " -NoNewline; Write-Host $Domain.RIDMaster -Fore White
        Write-Host " Infrastructure:     " -NoNewline; Write-Host $Domain.InfrastructureMaster -Fore White
    } catch { Write-Host "[ERROR] Rollen Fehler." -Fore Red }
}
