. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\Common.ps1')
$RegKey = "HKCU:\Console\%SystemRoot%_System32_WindowsPowerShell_v1.0_powershell.exe"
if (-not (Test-Path $RegKey)) { New-Item $RegKey -Force | Out-Null }

# 0 = Schwarz (Hintergrund), 7 = Hellgrau (Text)
Set-ItemProperty -Path $RegKey -Name "ScreenColors" -Value $Config.Console.ScreenColors
Set-ItemProperty -Path $RegKey -Name "FaceName" -Value $Config.Console.FaceName
Set-ItemProperty -Path $RegKey -Name "FontSize" -Value $Config.Console.FontSize # 16px Groesse
Write-Host "Design auf BLACK OPS umgestellt! Bitte Shell schliessen und neu oeffnen." -ForegroundColor Green
