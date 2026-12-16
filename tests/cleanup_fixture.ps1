param([string]$Suite, [string]$Directory, [string]$Mode)
$ErrorActionPreference = 'Stop'
$config = [IO.File]::ReadAllText((Join-Path $Suite 'config/settings.example.json')) | ConvertFrom-Json
$config.Environment.DriveLetter = 'C'
$config.FolderScan.Path = $Directory
$config.Cleanup.ComponentCleanupEnabled = $Mode -ne 'disabled'
$env:CORE_DC_CONFIG = Join-Path $Directory 'settings.json'
$config | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $env:CORE_DC_CONFIG -Encoding UTF8

$started = New-Object 'System.Collections.Generic.List[string]'
$restarts = New-Object 'System.Collections.Generic.List[string]'
$events = New-Object 'System.Collections.Generic.List[string]'
$dismCode = switch ($Mode) { 'restart-required' { 3010 } 'dism-failure' { 87 } default { 0 } }
function Get-Volume { param($DriveLetter) [pscustomobject]@{ SizeRemaining = 1GB } }
function Read-Host { param($Prompt) if ($Prompt -like '*wirklich*') { 'j' } else { '1' } }
function Write-EventLog {
    [CmdletBinding()] param($LogName, $Source, $EventId, $EntryType, $Message)
    $events.Add(($Message | ConvertFrom-Json).Result)
}
function Start-Process {
    [CmdletBinding(SupportsShouldProcess)]
    param($FilePath, $ArgumentList, [switch]$Wait, [switch]$NoNewWindow, [switch]$PassThru)
    $started.Add("$FilePath $ArgumentList")
    [pscustomobject]@{ ExitCode = $dismCode }
}
function Restart-Computer { $restarts.Add('Restart-Computer') }
function Stop-Computer { $restarts.Add('Stop-Computer') }
function shutdown.exe { $restarts.Add('shutdown.exe') }

$options = @{ NoPause = $true }
if ($Mode -like '*resetbase*') { $options.ResetBase = $true }
if ($Mode -like 'whatif*') { $options.WhatIf = $true }
$global:LASTEXITCODE = 0
$output = @(& (Join-Path $Suite 'Sys-Clean.ps1') @options *>&1)
$code = $LASTEXITCODE
$text = $output -join "`n"
Write-Host $text

if ($restarts.Count) { throw "Restart requested: $restarts" }
$expectedCalls = if ($Mode -in 'success', 'restart-required', 'dism-failure', 'resetbase-confirmed') { 1 } else { 0 }
if ($started.Count -ne $expectedCalls) { throw "Expected $expectedCalls DISM calls, got $($started.Count)" }
if ($expectedCalls) {
    $command = 'dism.exe /online /Cleanup-Image /StartComponentCleanup /NoRestart'
    if ($Mode -eq 'resetbase-confirmed') { $command += ' /ResetBase' }
    if ($started[0] -cne $command) { throw "Unexpected command: $($started[0])" }
    $result = switch ($Mode) { 'restart-required' { 'SucceededRestartRequired' } 'dism-failure' { 'Failed' } default { 'Succeeded' } }
    if (($events -join ',') -cne "Confirmed,$result") { throw "Unexpected audit: $events" }
}
if (($code -ne 0) -ne ($Mode -eq 'dism-failure')) { throw "Unexpected exit code $code" }
if (($text -match 'Neustart erforderlich, aber nicht ausgeloest') -ne ($Mode -eq 'restart-required')) { throw 'Unexpected restart notice' }
exit 0
