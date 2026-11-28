# --- AD-ADMIN-SHELL v16.5 (External Service Script) ---
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = 'Stop'
# The Local namespace is per Windows session, so other administrators can use their own console.
$mutex = New-Object Threading.Mutex($false, 'Local\CoreDCSuiteConsole')
$held = $false
try {
    try { $held = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $held = $true }
    if (-not $held) { return }
    . (Join-Path $PSScriptRoot 'lib\Common.ps1')

    while ($true) {
        try {
            Show-MOTD
            Write-Host "     [ AD NOTFALL / MGMT ]               [ SYSTEM & HEALTH ]" -ForegroundColor DarkGray
            Write-Host "  (A1) 1) User ENTSPERREN               (S1) 6) IP-Konfiguration"
            Write-Host "  (A2) 2) LAPS PASSWORT                 (S2) 8) Task-Manager"
            Write-Host "  (A3) 3) User DEAKTIVIEREN             (S3) s) SCONFIG (Updates & Config)" -ForegroundColor Yellow
            Write-Host "  (A4) 4) Gesperrte & Deakt. User       (S4) h) AD-HEALTH DETAILS"
            Write-Host "  (A5) 5) DOMAIN ADMINS                 (S5) c) CLEANER (Disk Free)"
            Write-Host "  (A0) a) >> AD-VOLLMENUE <<            (S6) v) AD-SERVICE CHECK" -ForegroundColor Cyan

            Write-Host "`n     [ SHELL POWER ]" -ForegroundColor DarkGray
            Write-Host "  (P1) ps) PowerShell (System)          (P2) cmd) Neue CMD"
            Write-Host "  (P3) r) MOTD Refresh                  (P4) x) SERVER NEUSTART"
            Write-Host "  (P5) l) ABMELDEN (Logoff)             (P6) m) MANUELLE SCRIPTE"
            Write-Host "  ----------------------------------------------------------------------"
            Write-Host "  HINWEIS: Windows Updates werden manuell ueber 's' (SCONFIG) -> 6 verwaltet." -ForegroundColor DarkGray

            $choice = Read-Host "`n  EINGABE"

            switch($choice) {
                "1" { Start-SuiteScript -Name 'AD-Mgmt.ps1' -Arguments @('-Mode','Unlock') }
                "2" { Start-SuiteScript -Name 'AD-Mgmt.ps1' -Arguments @('-Mode','Laps') }
                "3" { Start-SuiteScript -Name 'AD-Mgmt.ps1' -Arguments @('-Mode','Disable') }
                "4" { Start-SuiteScript -Name 'AD-Mgmt.ps1' -Arguments @('-Mode','ListProblems') }
                "5" { Start-SuiteScript -Name 'AD-Mgmt.ps1' -Arguments @('-Mode','ListAdmins') }
                "a" { Start-SuiteScript -Name 'AD-Mgmt.ps1' -Arguments @() }

                "6" { Start-SuiteScript -Name 'Sys-IP.ps1' -Arguments @() }
                "8" { Start-Process taskmgr.exe }
                "s" { Start-Process cmd.exe -ArgumentList "/c sconfig.cmd" }
                "h" { Show-CoreHealthDetails; $null = Read-Host 'Enter zum Hauptmenue' }
                "c" { Start-SuiteScript -Name 'Sys-Clean.ps1' -Arguments @() }
                "v" { Start-SuiteScript -Name 'Sys-ServiceCheck.ps1' -Arguments @() }

                "ps" { Start-Process powershell.exe }
                "cmd" { Start-Process cmd.exe }
                "r" { continue }
                "x" { if ((Read-Host "  Server NEUSTARTEN? (j/n)") -eq "j") { Restart-Computer -Force } }
                "l" { if ((Read-Host "  Admin ABMELDEN? (j/n)") -eq "j") { logoff } }
                "m" {

                    Start-Process powershell.exe -WorkingDirectory $Config.Environment.ManualScriptsPath -ArgumentList "-NoExit"
                }

                default { if($choice -ne "") { Start-Sleep 1 } }
            }
        }
        catch { Write-Warning $_.Exception.Message; Read-Host "Enter..." }
    }
}
finally {
    if ($held) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
