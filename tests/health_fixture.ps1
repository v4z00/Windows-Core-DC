param([string]$Suite,[string]$Directory,[string]$Mode,[switch]$StopOnWarning)
$ErrorActionPreference='Stop'
$config=[IO.File]::ReadAllText((Join-Path $Suite 'config/settings.example.json'))|ConvertFrom-Json
$config.Environment.DriveLetter='C'
$config.Environment.StateRoot=$Directory
$config.FolderScan.Path=$Directory
$configPath=Join-Path $Directory 'settings.json'
if ($Mode -eq 'empty-replication') {
    $config.Environment.DCs=@('dc-a.example.invalid')
    $config.Health.RequireReplicationPartners=$true
}
if ($Mode -eq 'stale-replication') { $config.Health.MaxReplicationAgeMinutes=180 }
if ($Mode -like 'dfsr-*') { $config.Health.DfsrEventLookbackMinutes=60 }
$jobMode = $Mode -like 'job-*' -or $Mode -like '*-job'
if ($jobMode) {
    $config.Integration.Enabled = $true
    $config.Integration.LibraryRoot = $Directory
    $config.Integration.DatabasePath = Join-Path $Directory 'jobs.sqlite'
}
$snapshotPath = Join-Path $Directory 'health.json'
$oldSnapshot = '{"schema":1,"status":"success","updated_utc":"2020-01-01T00:00:00Z","checks":[]}'
if ($Mode -eq 'directory-failure-job') {
    # A file in place of the parent directory makes the state directory impossible to create.
    $blocker = Join-Path $Directory 'blocker'
    [IO.File]::WriteAllText($blocker, 'fixture')
    $config.Environment.StateRoot = Join-Path $blocker 'state'
}
$config|ConvertTo-Json -Depth 20|Set-Content -LiteralPath $configPath -Encoding UTF8
function Import-Module {param($Name,$ErrorAction)}
function Get-ADDomain { [pscustomobject]@{DNSRoot='example.invalid'} }
function Get-ADDomainController {param($Filter,$Server);@([pscustomobject]@{HostName='dc-a.example.invalid'},[pscustomobject]@{HostName='dc-b.example.invalid'})}
function Get-ADReplicationFailure {
    param($Target,$Scope,$ErrorAction)
    switch ($Mode) {
        'replication-failure' { [pscustomobject]@{FailureCount=1; LastError=1256} }
        'replication-recovered' { [pscustomobject]@{FailureCount=0; LastError=1256} }
        'replication-partner-failure' { [pscustomobject]@{FailureCount=0; LastError=1256} }
    }
}
function Get-ADReplicationPartnerMetadata {
    param($Target,$Scope,$ErrorAction)
    if ($Mode -ne 'empty-replication') {
        $result = if ($Mode -eq 'replication-partner-failure') { 1722 } else { 0 }
        [pscustomobject]@{
            ConsecutiveReplicationFailures = 0
            LastReplicationResult = $result
            LastReplicationSuccess = [DateTime]::UtcNow.AddHours(-4)
        }
    }
}
function Get-Service {param($Name,$ErrorAction);[pscustomobject]@{Status='Running'}}
function Get-SmbShare {param($Name,$ErrorAction);[pscustomobject]@{Path=$Directory}}
function Resolve-DnsName {param($Type,$Name,$ErrorAction);if ($Mode -in 'dns-failure','job-dns-failure') {throw 'Nicht verfuegbar'};[pscustomobject]@{Type='SRV'}}
function Get-WinEvent {
    [CmdletBinding()]
    param([string]$ListLog, [hashtable]$FilterHashtable, [int]$MaxEvents)
    if ($ListLog) {
        if ($ListLog -ne 'DFS Replication') { throw 'Unexpected event channel' }
        if ($Mode -eq 'dfsr-unavailable') { throw 'Fixture cannot read the event channel' }
        return [pscustomobject]@{IsEnabled = ($Mode -ne 'dfsr-disabled')}
    }
    if ($FilterHashtable.LogName -ne 'DFS Replication' -or $MaxEvents -ne 1 -or
        ($FilterHashtable.Level -join ',') -ne '1,2' -or
        $FilterHashtable.StartTime -lt [DateTime]::Now.AddMinutes(-61) -or
        $FilterHashtable.StartTime -gt [DateTime]::Now.AddMinutes(-59)) {
        throw 'Unexpected event filter'
    }
    if ($Mode -eq 'dfsr-healthy') {
        Write-Error -Message 'Fixture has no matching events' -ErrorId NoMatchingEventsFound -ErrorAction Stop
    }
    [pscustomobject]@{Id = 2213; Message = 'private-event-body'}
}
$calls = New-Object 'System.Collections.Generic.List[object]'
function New-JobStore {
    param($Database, $Sqlite)
    if ($Mode -eq 'job-open-failure') { throw 'private-open-error' }
    @{ Source = 'fixture' }
}
function Start-ScriptJob {
    param($Store, $Name)
    $calls.Add(@{ Name = 'start' })
    if ($Mode -eq 'job-start-failure') { throw 'private-start-error' }
    @{ Store = $Store; RunId = 'fixture-run' }
}
function Set-JobItem {
    param($Job, $Item, $Status, $Message)
    $calls.Add(@{ Name = 'item'; Status = $Status })
    if ($Mode -in 'job-item-failure', 'job-store-failure') { throw 'private-item-error' }
}
function Complete-ScriptJob {
    param($Job, $Status, $ExitCode, $Summary)
    $calls.Add(@{ Name = 'complete'; Status = $Status; ExitCode = $ExitCode; Summary = $Summary })
    if (($Status -eq 'failed') -eq ($ExitCode -eq 0)) { throw 'Job status and exit code disagree.' }
    if ($Mode -in 'job-completion-failure', 'job-store-failure', 'job-pause-failure') { throw 'private-completion-error' }
}
function Remove-JobHistory {
    param($Store, $Days)
    $calls.Add(@{ Name = 'history' })
    if ($Mode -in 'job-history-failure', 'job-store-failure') { throw 'private-history-error' }
}
function Read-Host { param($Prompt) $calls.Add(@{ Name = 'pause' }); throw 'private-pause-error' }

$lock = $null
if ($Mode -eq 'snapshot-failure-job') {
    [IO.File]::WriteAllText($snapshotPath, $oldSnapshot)
    if ($env:OS -eq 'Windows_NT') { $lock = [IO.File]::Open($snapshotPath, 'Open', 'Read', 'Read') }
    else {
        # POSIX permits replacing an open file. An alias takes precedence over the suite function.
        function Stop-FixtureWrite { param($Path, $Text) throw 'private-snapshot-error' }
        Set-Alias -Name Write-AtomicText -Value Stop-FixtureWrite
    }
}
$options = @{ ConfigPath = $configPath; PauseAtEnd = $Mode -eq 'job-pause-failure' }
if ($StopOnWarning) { $options.WarningAction = 'Stop' }
try { $output = @(& (Join-Path $Suite 'Ad-Health.ps1') @options *>&1) }
finally { if ($lock) { $lock.Dispose() } }
$code=$LASTEXITCODE
$text = $output -join "`n"
$output | ForEach-Object { Write-Host $_ }
if ($text -match 'private-') { throw 'Unsanitized error detail' }
if (-not $jobMode -and $calls.Count) { throw 'Job store used without integration' }
if ($Mode -in 'job-open-failure', 'job-start-failure') {
    if (@($calls | Where-Object Name -ne 'start').Count) { throw 'Store used without a started job' }
    if ($code -ne 1) { throw "Unexpected exit code $code" }
    if ($text -notmatch 'job could not be started') { throw 'Missing store warning' }
} elseif ($jobMode) {
    $completed = @($calls | Where-Object Name -eq 'complete')
    if ($completed.Count -ne 1) { throw "Expected one completion attempt, got $($completed.Count)" }
    $green = $Mode -in 'job-healthy', 'job-history-failure', 'job-completion-failure', 'job-pause-failure'
    $expected = if ($green) { 'success' } else { 'failed' }
    if ($completed[0].Status -ne $expected) { throw "Unexpected job status $($completed[0].Status)" }
    if (($code -eq 0) -ne ($Mode -in 'job-healthy', 'job-history-failure')) { throw "Unexpected exit code $code" }
    if (@($calls | Where-Object Name -eq 'history').Count -ne 1) { throw 'Expected one history cleanup' }
    $warning = @{
        'job-item-failure' = 'job items could not be recorded'
        'job-store-failure' = 'may remain open'
        'job-completion-failure' = 'may remain open'
        'job-pause-failure' = 'may remain open'
        'job-history-failure' = 'history cleanup failed'
        'directory-failure-job' = 'snapshot could not be written'
        'snapshot-failure-job' = 'snapshot could not be written'
    }[$Mode]
    if ($warning -and $text -notmatch $warning) { throw "Missing warning: $warning" }
    $items = @($calls | Where-Object Name -eq 'item')
    if ($Mode -in 'job-item-failure', 'job-store-failure') {
        if ($items.Count -ne 1) { throw 'Item writes must stop after the first store error' }
        if ($completed[0].Summary -notmatch 'job items are incomplete') { throw 'Item failure missing from summary' }
    }
    if ($Mode -like '*-failure-job') {
        if ($completed[0].Summary -notmatch 'snapshot could not be written') { throw 'Snapshot failure missing from summary' }
        if ($Mode -eq 'snapshot-failure-job' -and [IO.File]::ReadAllText($snapshotPath) -cne $oldSnapshot) {
            throw 'The previous snapshot changed'
        }
        if (@(Get-ChildItem -LiteralPath $Directory -Filter '*.tmp').Count) { throw 'Temporary snapshot left behind' }
        exit 0
    }
}
$snapshot=[IO.File]::ReadAllText((Join-Path $Directory 'health.json'))|ConvertFrom-Json
# Snapshots describe the AD checks, so a store failure alone keeps them green.
if ($jobMode -and $Mode -ne 'job-dns-failure') {
    if ($snapshot.status -ne 'success' -or @($snapshot.checks | Where-Object status -eq 'failed').Count) { throw 'Store failure reported as a check result' }
} elseif ($Mode -in 'healthy','replication-recovered','dfsr-healthy') {
 if ($code -ne 0 -or $snapshot.status -ne 'success') {throw 'Healthy fixture did not succeed'}
} else {if ($code -eq 0 -or $snapshot.status -ne 'failed') {throw 'Incomplete evidence was reported green'}}
if ($snapshot.schema -ne 1 -or $snapshot.checks.Count -lt 5 -or -not $snapshot.updated_utc) {throw 'Invalid health snapshot'}
if ($jobMode -and $snapshot.checks.Count -ne 11) { throw "Expected all 11 checks, got $($snapshot.checks.Count)" }
$dfsr = @($snapshot.checks | Where-Object name -eq 'dfsr:local-event-log')
if ($Mode -like 'dfsr-*' -and $dfsr.Count -ne 1) { throw 'Expected DFS Replication result' }
if ($Mode -eq 'healthy' -and $dfsr.Count) { throw 'DFS Replication check must be opt-in' }
if ($Mode -eq 'dfsr-error' -and $dfsr[0].message -ne 'Recent DFS Replication event ID 2213') {
    throw 'Expected a sanitized event ID in the health snapshot'
}
exit 0
