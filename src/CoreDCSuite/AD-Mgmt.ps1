# --- AD MANAGEMENT MODULE (v7.0 Final Ops) ---
param([string]$Mode = "")
. (Join-Path $PSScriptRoot 'lib\Common.ps1')
$ErrorActionPreference = "Stop"
Import-Module ActiveDirectory -ErrorAction Stop
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Clear-Host



# --- LOGIK-FUNKTIONEN ---





















# --- STEUERUNG ---
if ($Mode -ne "") {
    switch ($Mode) {
        "Unlock"       { Do-Unlock }
        "Reset"        { Do-Reset }
        "Disable"      { Do-Disable }
        "Enable"       { Do-Enable }
        "Recycle"      { Do-Recycle }
        "ListAdmins"   { Do-ListAdmins }
        "ListProblems" { Do-ListProblems }
        "BitLocker"    { Do-BitLocker }
        "Laps"         { Do-LAPS }
    }
    Write-Host "`n(Druecke Enter...)" -Fore Gray; Read-Host; return
}
else {
    while($true) {
        Clear-Host
        Write-Host "==========================================" -ForegroundColor Cyan
        Write-Host "   AD MANAGER (FULL MODE)" -ForegroundColor White
        Write-Host "==========================================" -ForegroundColor Cyan
        Write-Host " 1) User: ENTSPERREN"
        Write-Host " 2) User: Passwort RESET"
        Write-Host " 3) User: DEAKTIVEREN"
        Write-Host " 4) User: AKTIVIEREN"
        Write-Host " 5) Papierkorb (Anzeigen)"
        Write-Host " 6) Alle PROBLEM-USER (GESPERRT/DEAKTIVERT)"
        Write-Host " 7) DOMAIN ADMINS ANZEIGEN"
        Write-Host " 8) FSMO ROLLEN PRUEFEN"
        Write-Host " 9) LAPS PASSWORT LESEN"
        Write-Host " 10) BITLOCKER KEY LESEN"
        Write-Host " ----------------------------------"
        Write-Host " q) Schliessen"

        $c = Read-Host "`nEingabe"
        switch($c) {
            "1" { Do-Unlock; Read-Host "Enter..." }
            "2" { Do-Reset; Read-Host "Enter..." }
            "3" { Do-Disable; Read-Host "Enter..." }
            "4" { Do-Enable; Read-Host "Enter..." }
            "5" { Do-Recycle; Read-Host "Enter..." }
            "6" { Do-ListProblems; Read-Host "Enter..." }
            "7" { Do-ListAdmins; Read-Host "Enter..." }
            "8" { Do-FSMO; Read-Host "Enter..." }
            "9" { Do-LAPS; Read-Host "Enter..." }
            "10" { Do-BitLocker; Read-Host "Enter..." }
            "q" { return }
        }
    }
}
