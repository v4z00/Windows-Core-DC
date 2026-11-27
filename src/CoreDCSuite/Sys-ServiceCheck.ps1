#Requires -Version 5.1
#Requires -RunAsAdministrator
[CmdletBinding()]
param([switch]$NoPause)
. (Join-Path $PSScriptRoot 'lib\Common.ps1')
$ErrorActionPreference = 'Stop'
$stopped = @()
foreach ($name in $Config.Services) {
    try {
        $service = Get-Service -Name $name -ErrorAction Stop
        Write-Host ('{0,-22} {1}' -f $name, $service.Status)
        if ($service.Status -ne 'Running') { $stopped += $name }
    } catch { Write-Warning "$name konnte nicht abgefragt werden: $($_.Exception.Message)" }
}
if ($stopped.Count -gt 0 -and (Read-Host 'Gestoppte Dienste starten? (j/n)') -eq 'j') {
    foreach ($name in $stopped) {
        try {
            Start-Service -Name $name -ErrorAction Stop
            $service = Get-Service -Name $name -ErrorAction Stop
            $service.WaitForStatus('Running', [TimeSpan]::FromSeconds(30))
            Write-Host "[OK] $name laeuft." -ForegroundColor Green
        } catch { Write-Warning "Start fehlgeschlagen: $name / $($_.Exception.Message)" }
    }
}
if (-not $NoPause) { Read-Host 'Enter zum Schliessen' | Out-Null }
