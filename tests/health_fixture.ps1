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
$config|ConvertTo-Json -Depth 20|Set-Content -LiteralPath $configPath -Encoding UTF8
function Import-Module {param($Name,$ErrorAction)}
function Get-ADDomain { [pscustomobject]@{DNSRoot='example.invalid'} }
function Get-ADDomainController {param($Filter,$Server);@([pscustomobject]@{HostName='dc-a.example.invalid'},[pscustomobject]@{HostName='dc-b.example.invalid'})}
function Get-ADReplicationFailure {param($Target,$Scope,$ErrorAction);if ($Mode -eq 'replication-failure') {[pscustomobject]@{FailureCount=1}}}
function Get-ADReplicationPartnerMetadata {param($Target,$Scope,$ErrorAction);if ($Mode -ne 'empty-replication') {[pscustomobject]@{ConsecutiveReplicationFailures=0;LastReplicationResult=0;LastReplicationSuccess=[DateTime]::UtcNow.AddHours(-4)}}}
function Get-Service {param($Name,$ErrorAction);[pscustomobject]@{Status='Running'}}
function Get-SmbShare {param($Name,$ErrorAction);[pscustomobject]@{Path=$Directory}}
function Resolve-DnsName {param($Type,$Name,$ErrorAction);if ($Mode -eq 'dns-failure') {throw 'Nicht verfuegbar'};[pscustomobject]@{Type='SRV'}}
& (Join-Path $Suite 'Ad-Health.ps1') -ConfigPath $configPath
$code=$LASTEXITCODE
$snapshot=[IO.File]::ReadAllText((Join-Path $Directory 'health.json'))|ConvertFrom-Json
if ($Mode -eq 'healthy') {
 if ($code -ne 0 -or $snapshot.status -ne 'success') {throw 'Healthy fixture did not succeed'}
} else {if ($code -eq 0 -or $snapshot.status -ne 'failed') {throw 'Incomplete evidence was reported green'}}
if ($snapshot.schema -ne 1 -or $snapshot.checks.Count -lt 5 -or -not $snapshot.updated_utc) {throw 'Invalid health snapshot'}
