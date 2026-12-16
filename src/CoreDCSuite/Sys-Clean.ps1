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
$actions = @()
foreach ($target in $targets) {
    if ([string]::IsNullOrWhiteSpace([string]$target.Path)) { continue }
    if ($target.Days -lt 1) { throw 'Cleanup-Altersgrenzen muessen mindestens einen Tag betragen.' }
    foreach ($root in @(Get-Item -Path $target.Path -ErrorAction SilentlyContinue)) {
        if (-not $root.PSIsContainer -or ($root.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
        try {
            Assert-CoreNoReparseAncestor -Path $root.FullName
            $cutoff = (Get-Date).AddDays(-$target.Days)
            $files = @(Get-CleanupFiles $root.FullName $cutoff)
            if (-not $files.Count) { continue }
            $size = ($files | Measure-Object -Property Length -Sum).Sum / 1MB
            $label = '{0}: {1} Dateien aelter als {2} Tage, {3:N1} MB' -f $root.FullName, $files.Count, $target.Days, $size
            $actions += [pscustomobject]@{ Kind='CleanFiles'; Target=$root.FullName; Label=$label; Files=$files; Cutoff=$cutoff }
        } catch { $failed++; Write-Warning $_.Exception.Message }
    }
}
if ($Config.Cleanup.ComponentCleanupEnabled) {
    $argsDism = '/online /Cleanup-Image /StartComponentCleanup /NoRestart'
    $label = 'Windows-Komponentenspeicher bereinigen'
    if ($ResetBase) {
        if (-not $WhatIfPreference -and -not $PSCmdlet.ShouldContinue('Bereits installierte Updates koennen danach nicht mehr deinstalliert werden.', 'DISM /ResetBase')) { return }
        $argsDism += ' /ResetBase'
        $label += ' mit /ResetBase (Updates danach nicht mehr deinstallierbar)'
    }
    $actions += [pscustomobject]@{ Kind='CleanComponents'; Target='Windows-Komponentenspeicher'; Label=$label; Arguments=$argsDism }
}
if ($Config.Cleanup.EnableReTrim) {
    $actions += [pscustomobject]@{ Kind='ReTrim'; Target=$drive; Label="ReTrim fuer Laufwerk $drive" }
}
$failed += Invoke-CoreCleanup -Actions $actions
$after = (Get-Volume -DriveLetter $drive).SizeRemaining
Write-Host ('Speicher vorher: {0:N2} GB | nachher: {1:N2} GB | Differenz: {2:N2} MB | Fehler: {3}' -f ($before/1GB), ($after/1GB), (($after-$before)/1MB), $failed)
if (-not $NoPause) { Read-Host 'Enter zum Schliessen' | Out-Null }
if ($failed -gt 0) { exit 1 }
