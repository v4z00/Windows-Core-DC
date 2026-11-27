#Requires -Version 5.1
#Requires -RunAsAdministrator
[CmdletBinding(SupportsShouldProcess, ConfirmImpact='Medium')]
param([switch]$ResetBase, [switch]$NoPause)
. (Join-Path $PSScriptRoot 'lib\Common.ps1')
$ErrorActionPreference = 'Stop'
$drive = $Config.Environment.DriveLetter
$before = (Get-Volume -DriveLetter $drive).SizeRemaining
$failed = 0

$targets = @()
foreach ($path in $Config.Cleanup.TempPaths) { $targets += [pscustomobject]@{ Path=[Environment]::ExpandEnvironmentVariables($path); Days=$Config.Cleanup.TempAgeDays } }
$targets += [pscustomobject]@{ Path=$Config.Cleanup.IisLogPath; Days=$Config.Cleanup.LogAgeDays }
$targets += [pscustomobject]@{ Path=$Config.Cleanup.CheckmkTempPath; Days=$Config.Cleanup.CheckmkCacheAgeDays }
foreach ($target in $targets) {
    if ([string]::IsNullOrWhiteSpace([string]$target.Path)) { continue }
    if ($target.Days -lt 1) { throw 'Cleanup-Altersgrenzen muessen mindestens einen Tag betragen.' }
    foreach ($root in @(Get-Item -Path $target.Path -ErrorAction SilentlyContinue)) {
        if (-not $root.PSIsContainer -or ($root.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
        try {
            $files = @(Get-CleanupFiles $root.FullName (Get-Date).AddDays(-$target.Days))
            foreach ($file in $files) {
                if ($PSCmdlet.ShouldProcess($file.FullName, 'Alte Datei loeschen')) {
                    try { Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop }
                    catch { $failed++; Write-Warning $_.Exception.Message }
                }
            }
        } catch { $failed++; Write-Warning $_.Exception.Message }
    }
}
$argsDism = '/online /Cleanup-Image /StartComponentCleanup'
if ($ResetBase) {
    if (-not $WhatIfPreference -and -not $PSCmdlet.ShouldContinue('Bereits installierte Updates koennen danach nicht mehr deinstalliert werden.', 'DISM /ResetBase')) { return }
    $argsDism += ' /ResetBase'
}
if ($Config.Cleanup.ComponentCleanupEnabled -and $PSCmdlet.ShouldProcess('Windows-Komponentenspeicher', $argsDism)) {
    $process = Start-Process dism.exe -ArgumentList $argsDism -Wait -NoNewWindow -PassThru -ErrorAction Stop
    if ($process.ExitCode -notin @(0,3010)) { throw "DISM fehlgeschlagen: $($process.ExitCode)" }
    if ($process.ExitCode -eq 3010) { Write-Warning 'DISM abgeschlossen; Neustart erforderlich.' }
}
if ($Config.Cleanup.EnableReTrim -and $PSCmdlet.ShouldProcess("Laufwerk $drive", 'ReTrim')) {
    Optimize-Volume -DriveLetter $drive -ReTrim -ErrorAction Stop
}
$after = (Get-Volume -DriveLetter $drive).SizeRemaining
Write-Host ('Speicher vorher: {0:N2} GB | nachher: {1:N2} GB | Differenz: {2:N2} MB | Fehler: {3}' -f ($before/1GB), ($after/1GB), (($after-$before)/1MB), $failed)
if (-not $NoPause) { Read-Host 'Enter zum Schliessen' | Out-Null }
if ($failed -gt 0) { exit 1 }
