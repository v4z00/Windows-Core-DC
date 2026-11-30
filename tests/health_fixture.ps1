param([string]$Suite,[string]$Directory,[string]$Mode)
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
function Resolve-DnsName {param($Type,$Name,$ErrorAction);if ($Mode -eq 'dns-failure') {throw 'Nicht verfuegbar'};[pscustomobject]@{Type='SRV'}}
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
& (Join-Path $Suite 'Ad-Health.ps1') -ConfigPath $configPath
$code=$LASTEXITCODE
$snapshot=[IO.File]::ReadAllText((Join-Path $Directory 'health.json'))|ConvertFrom-Json
if ($Mode -in 'healthy','replication-recovered','dfsr-healthy') {
 if ($code -ne 0 -or $snapshot.status -ne 'success') {throw 'Healthy fixture did not succeed'}
} else {if ($code -eq 0 -or $snapshot.status -ne 'failed') {throw 'Incomplete evidence was reported green'}}
if ($snapshot.schema -ne 1 -or $snapshot.checks.Count -lt 5 -or -not $snapshot.updated_utc) {throw 'Invalid health snapshot'}
$dfsr = @($snapshot.checks | Where-Object name -eq 'dfsr:local-event-log')
if ($Mode -like 'dfsr-*' -and $dfsr.Count -ne 1) { throw 'Expected DFS Replication result' }
if ($Mode -eq 'healthy' -and $dfsr.Count) { throw 'DFS Replication check must be opt-in' }
if ($Mode -eq 'dfsr-error' -and $dfsr[0].message -ne 'Recent DFS Replication event ID 2213') {
    throw 'Expected a sanitized event ID in the health snapshot'
}
