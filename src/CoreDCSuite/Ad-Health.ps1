#requires -Version 5.1
[CmdletBinding()]
param([switch]$PauseAtEnd, [string]$ConfigPath)
if ($ConfigPath) { $env:CORE_DC_CONFIG = $ConfigPath }
. (Join-Path $PSScriptRoot 'lib/Common.ps1')
$ErrorActionPreference = 'Stop'
$results = New-Object 'System.Collections.Generic.List[object]'
$job = $null
$store = $null
$exitCode = 1
try {
    if ($Config.Integration.Enabled) {
        $store = New-JobStore -Database $Config.Integration.DatabasePath -Sqlite (Join-Path $Config.Integration.LibraryRoot 'runtime/sqlite3.exe')
        $job = Start-ScriptJob -Store $store -Name 'core-dc-health'
    }
    Import-Module ActiveDirectory -ErrorAction Stop
    $domain = if ($Config.Environment.DomainName) { Get-ADDomain -Identity $Config.Environment.DomainName } else { Get-ADDomain }
    $controllers = @($Config.Environment.DCs)
    if (-not $controllers.Count) { $controllers = @(Get-ADDomainController -Filter * -Server $domain.DNSRoot | Select-Object -ExpandProperty HostName) }
    if (-not $controllers.Count) { throw 'No domain controller evidence.' }
    $requirePartners = $controllers.Count -gt 1 -or [bool]$Config.Health.RequireReplicationPartners
    $maxReplicationAge = [int]$Config.Health.MaxReplicationAgeMinutes
    if ($maxReplicationAge -lt 0) { throw 'Replication age cannot be negative.' }
    $replicationCutoff = [DateTime]::UtcNow.AddMinutes(-$maxReplicationAge)
    Add-CoreHealthResult -Results $results -Job $job -Name domain -Status success -Message 'Domain information available'
    foreach ($controller in $controllers) {
        try {
            $failures = @(Get-ADReplicationFailure -Target $controller -Scope Server -ErrorAction Stop |
                Where-Object { $_.FailureCount -gt 0 })
            $partners = @(Get-ADReplicationPartnerMetadata -Target $controller -Scope Server -ErrorAction Stop)
            $badPartners = @($partners | Where-Object { $_.ConsecutiveReplicationFailures -gt 0 -or $_.LastReplicationResult -ne 0 })
            $stalePartners = @($partners | Where-Object {
                $maxReplicationAge -gt 0 -and (-not $_.LastReplicationSuccess -or
                    ([DateTime]$_.LastReplicationSuccess).ToUniversalTime() -lt $replicationCutoff)
            })
            $message = 'Structured AD replication status'
            $state = 'success'
            if ($failures.Count -or $badPartners.Count) {
                $state = 'failed'; $message = 'Active Directory reports replication failures'
            }
            elseif ($requirePartners -and -not $partners.Count) {
                $state = 'failed'; $message = 'No inbound replication partner reported'
            }
            elseif ($stalePartners.Count) {
                $state = 'failed'; $message = 'Latest successful inbound replication is overdue'
            }
            Add-CoreHealthResult -Results $results -Job $job -Name ('replication:' + $controller) -Status $state -Message $message
        }
        catch { Add-CoreHealthResult -Results $results -Job $job -Name ('replication:' + $controller) -Status failed -Message 'Replication data unavailable' }
    }
    # Local service names, share names and result fields are locale-independent.
    foreach ($name in $Config.Services) {
        try {
            $service = Get-Service -Name $name -ErrorAction Stop
            $state = if ($service.Status -eq 'Running') { 'success' } else { 'failed' }
            Add-CoreHealthResult -Results $results -Job $job -Name ('service:' + $name) -Status $state -Message 'Local service state'
        }
        catch { Add-CoreHealthResult -Results $results -Job $job -Name ('service:' + $name) -Status failed -Message 'Required service unavailable' }
    }
    foreach ($name in @('SYSVOL','NETLOGON')) {
        try {
            $share = Get-SmbShare -Name $name -ErrorAction Stop
            $state = if (Test-Path -LiteralPath $share.Path -PathType Container) { 'success' } else { 'failed' }
            Add-CoreHealthResult -Results $results -Job $job -Name ('share:' + $name) -Status $state -Message 'Local domain share state'
        }
        catch { Add-CoreHealthResult -Results $results -Job $job -Name ('share:' + $name) -Status failed -Message 'Domain share unavailable' }
    }
    $dfsrLookback = [int]$Config.Health.DfsrEventLookbackMinutes
    if ($dfsrLookback -lt 0 -or $dfsrLookback -gt 10080) {
        throw 'The DFS Replication lookback must be between 0 and 10080 minutes.'
    }
    if ($dfsrLookback -gt 0) {
        $dfsr = Get-CoreDfsrHealth -LookbackMinutes $dfsrLookback
        Add-CoreHealthResult -Results $results -Job $job -Name 'dfsr:local-event-log' -Status $dfsr.status -Message $dfsr.message
    }
    try {
        $records = @(Resolve-DnsName -Type SRV -Name ('_ldap._tcp.dc._msdcs.' + $domain.DNSRoot) -ErrorAction Stop | Where-Object Type -eq 'SRV')
        $state = if ($records.Count) { 'success' } else { 'failed' }
        Add-CoreHealthResult -Results $results -Job $job -Name dns -Status $state -Message 'Domain controller SRV records'
    }
    catch { Add-CoreHealthResult -Results $results -Job $job -Name dns -Status failed -Message 'Domain DNS evidence unavailable' }
    $exitCode = if (@($results | Where-Object status -eq 'failed').Count) { 1 } else { 0 }
}
catch { Add-CoreHealthResult -Results $results -Job $job -Name collection -Status failed -Message 'Health collection incomplete' }
finally {
    $status = if ($exitCode -eq 0) { 'success' } else { 'failed' }
    $snapshot = @{schema=1;status=$status;updated_utc=[DateTime]::UtcNow.ToString('o',[Globalization.CultureInfo]::InvariantCulture);checks=@($results.ToArray())}
    if (-not (Test-Path -LiteralPath $Config.Environment.StateRoot)) {
        Initialize-CoreProtectedDirectory -Path ([string]$Config.Environment.StateRoot).TrimEnd('\')
    }
    Write-AtomicText -Path (Join-Path $Config.Environment.StateRoot $Config.Health.HealthLogName) -Text ($snapshot | ConvertTo-Json -Depth 10)
    if ($job) { Complete-ScriptJob -Job $job -Status $status -ExitCode $exitCode -Summary 'Core DC health checks completed' }
    if ($store) { $null = Remove-JobHistory -Store $store -Days 90 }
    if ($PauseAtEnd) { $null = Read-Host 'Enter' }
}
exit $exitCode
