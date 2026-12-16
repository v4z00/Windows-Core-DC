param([string]$Suite, [string]$Directory, [string]$Mode)
$ErrorActionPreference = 'Stop'
$config = [IO.File]::ReadAllText((Join-Path $Suite 'config/settings.example.json')) | ConvertFrom-Json
$config.Environment.DriveLetter = 'C'
$config.FolderScan.Path = $Directory
$config.Cleanup.ComponentCleanupEnabled = $Mode -ne 'disabled' -and $Mode -notlike 'files-*'
$link = $marker = $null
if ($Mode -like 'files-*') {
    $real = Join-Path $Directory 'real'
    $null = New-Item -ItemType Directory -Path (Join-Path $real 'middle/logs')
    $marker = Join-Path $real 'middle/logs/old.log'
    [IO.File]::WriteAllText($marker, 'fixture')
    [IO.File]::SetLastWriteTime($marker, [DateTime]::Now.AddDays(-60))
    $base = $real
    if ($Mode -ne 'files-regular') {
        # The configured directory is ordinary; only an ancestor is a link.
        $link = Join-Path $Directory 'link'
        $type = if ($env:OS -eq 'Windows_NT') { 'Junction' } else { 'SymbolicLink' }
        $target = if ($Mode -eq 'files-linked-parent') { Join-Path $real 'middle' } else { $real }
        $null = New-Item -ItemType $type -Path $link -Target $target
        $base = $link
    }
    $config.Cleanup.IisLogPath = if ($Mode -eq 'files-linked-parent') { Join-Path $base 'logs' } else { Join-Path $base 'middle/logs' }
}
$env:CORE_DC_CONFIG = Join-Path $Directory 'settings.json'
$config | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $env:CORE_DC_CONFIG -Encoding UTF8

$started = New-Object 'System.Collections.Generic.List[string]'
$restarts = New-Object 'System.Collections.Generic.List[string]'
$events = New-Object 'System.Collections.Generic.List[string]'
$dismCode = if ($Mode -like 'restart-required*') { 3010 } elseif ($Mode -eq 'dism-failure') { 87 } else { 0 }
function Get-Volume { param($DriveLetter) [pscustomobject]@{ SizeRemaining = 1GB } }
function Read-Host { param($Prompt) if ($Prompt -like '*wirklich*') { 'j' } else { '1' } }
function Write-EventLog {
    [CmdletBinding()] param($LogName, $Source, $EventId, $EntryType, $Message)
    $events.Add(($Message | ConvertFrom-Json).Result)
    if ($Mode -eq 'restart-required-audit-failure' -and $events.Count -eq 2) { throw 'Application log unavailable' }
}
function Start-Process {
    [CmdletBinding(SupportsShouldProcess)]
    param($FilePath, $ArgumentList, [switch]$Wait, [switch]$NoNewWindow, [switch]$PassThru)
    $started.Add("$FilePath $ArgumentList")
    if ($Mode -eq 'dism-start-failure') { throw 'DISM could not be started' }
    [pscustomobject]@{ ExitCode = $dismCode }
}
function Restart-Computer { $restarts.Add('Restart-Computer') }
function Stop-Computer { $restarts.Add('Stop-Computer') }
function shutdown.exe { $restarts.Add('shutdown.exe') }

$options = @{ NoPause = $true }
if ($Mode -like '*resetbase*') { $options.ResetBase = $true }
if ($Mode -like 'whatif*') { $options.WhatIf = $true }
if ($Mode -like '*-warning-stop') { $options.WarningAction = 'Stop' }
$global:LASTEXITCODE = 0
try { $output = @(& (Join-Path $Suite 'Sys-Clean.ps1') @options *>&1) }
finally { if ($link) { [IO.Directory]::Delete($link) } }
$code = $LASTEXITCODE
$text = $output -join "`n"
Write-Host $text

if ($restarts.Count) { throw "Restart requested: $restarts" }
if ($marker) {
    $linked = $Mode -ne 'files-regular'
    if ([IO.File]::Exists($marker) -ne $linked) { throw "Unexpected file state for $Mode" }
    if (($code -ne 0) -ne $linked) { throw "Unexpected exit code $code" }
    if ($linked -and $events.Count) { throw 'A redirected directory was offered for cleanup' }
    exit 0
}
$restart = $Mode -like 'restart-required*'
$expectedCalls = if ($restart -or $Mode -in 'success', 'dism-failure', 'dism-start-failure', 'resetbase-confirmed') { 1 } else { 0 }
if ($started.Count -ne $expectedCalls) { throw "Expected $expectedCalls DISM calls, got $($started.Count)" }
if ($expectedCalls) {
    $command = 'dism.exe /online /Cleanup-Image /StartComponentCleanup /NoRestart'
    if ($Mode -eq 'resetbase-confirmed') { $command += ' /ResetBase' }
    if ($started[0] -cne $command) { throw "Unexpected command: $($started[0])" }
    $result = if ($restart) { 'SucceededRestartRequired' } elseif ($Mode -like 'dism-*') { 'Failed' } else { 'Succeeded' }
    if (($events -join ',') -cne "Confirmed,$result") { throw "Unexpected audit: $events" }
}
if (($code -ne 0) -ne ($Mode -like 'dism-*')) { throw "Unexpected exit code $code" }
if (($text -match 'Neustart erforderlich, aber nicht ausgeloest') -ne $restart) { throw 'Unexpected restart notice' }
exit 0
