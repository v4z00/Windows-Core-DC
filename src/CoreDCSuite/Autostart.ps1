#Requires -Version 5.1
# Registry starter for an already administrative Server Core session; no elevation prompt.
param([string]$ConfigPath)
if ($ConfigPath) { $env:CORE_DC_CONFIG = $ConfigPath }
. (Join-Path $PSScriptRoot 'lib\Common.ps1')
$ErrorActionPreference = 'Stop'
try {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Autostart benoetigt eine administrative Sitzung. Es wird keine UAC-Abfrage ausgeloest.'
    }
    if ($Config.Autostart.StartShell) { Start-SuiteScript 'Ad-Shell.ps1' }
    if ($Config.Autostart.StartHealth) {
        $arguments = @('-PauseAtEnd')
        Start-SuiteScript 'Ad-Health.ps1' $arguments
    }
} catch { Write-Warning $_.Exception.Message; Read-Host 'Enter zum Schliessen' | Out-Null; exit 1 }
