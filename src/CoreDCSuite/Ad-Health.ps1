#requires -Version 5.1
[CmdletBinding()]
param([switch]$PauseAtEnd, [string]$ConfigPath)
if ($ConfigPath) { $env:CORE_DC_CONFIG = $ConfigPath }
. (Join-Path $PSScriptRoot 'lib/Common.ps1')
$ErrorActionPreference = 'Stop'
$results = New-Object 'System.Collections.Generic.List[object]'
$jobErrors = New-Object 'System.Collections.Generic.List[string]'
$recording = @{Results=$results;Job=$null;JobErrors=$jobErrors}
$job = $null
$store = $null
$jobStartFailed = $false
$exitCode = 1
try {
    if ($Config.Integration.Enabled) {
        # A store failure must not prevent the AD checks or replace their result.
        try {
            $store = New-JobStore -Database $Config.Integration.DatabasePath -Sqlite (Join-Path $Config.Integration.LibraryRoot 'runtime/sqlite3.exe')
            $job = Start-ScriptJob -Store $store -Name 'core-dc-health'
            $recording.Job = $job
        }
        catch {
            $jobStartFailed = $true
            Write-Warning -WarningAction Continue ('Health job could not be started ({0}).' -f $_.Exception.GetBaseException().GetType().Name)
        }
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
    Add-CoreHealthResult @recording -Name domain -Status success -Message 'Domain information available'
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
            Add-CoreHealthResult @recording -Name ('replication:' + $controller) -Status $state -Message $message
        }
        catch { Add-CoreHealthResult @recording -Name ('replication:' + $controller) -Status failed -Message 'Replication data unavailable' }
    }
    # Local service names, share names and result fields are locale-independent.
    foreach ($name in $Config.Services) {
        try {
            $service = Get-Service -Name $name -ErrorAction Stop
            $state = if ($service.Status -eq 'Running') { 'success' } else { 'failed' }
            Add-CoreHealthResult @recording -Name ('service:' + $name) -Status $state -Message 'Local service state'
        }
        catch { Add-CoreHealthResult @recording -Name ('service:' + $name) -Status failed -Message 'Required service unavailable' }
    }
    foreach ($name in @('SYSVOL','NETLOGON')) {
        try {
            $share = Get-SmbShare -Name $name -ErrorAction Stop
            $state = if (Test-Path -LiteralPath $share.Path -PathType Container) { 'success' } else { 'failed' }
            Add-CoreHealthResult @recording -Name ('share:' + $name) -Status $state -Message 'Local domain share state'
        }
        catch { Add-CoreHealthResult @recording -Name ('share:' + $name) -Status failed -Message 'Domain share unavailable' }
    }
    $dfsrLookback = [int]$Config.Health.DfsrEventLookbackMinutes
    if ($dfsrLookback -lt 0 -or $dfsrLookback -gt 10080) {
        throw 'The DFS Replication lookback must be between 0 and 10080 minutes.'
    }
    if ($dfsrLookback -gt 0) {
        $dfsr = Get-CoreDfsrHealth -LookbackMinutes $dfsrLookback
        Add-CoreHealthResult @recording -Name 'dfsr:local-event-log' -Status $dfsr.status -Message $dfsr.message
    }
    try {
        $records = @(Resolve-DnsName -Type SRV -Name ('_ldap._tcp.dc._msdcs.' + $domain.DNSRoot) -ErrorAction Stop | Where-Object Type -eq 'SRV')
        $state = if ($records.Count) { 'success' } else { 'failed' }
        Add-CoreHealthResult @recording -Name dns -Status $state -Message 'Domain controller SRV records'
    }
    catch { Add-CoreHealthResult @recording -Name dns -Status failed -Message 'Domain DNS evidence unavailable' }
    $exitCode = if (@($results | Where-Object status -eq 'failed').Count) { 1 } else { 0 }
}
catch { Add-CoreHealthResult @recording -Name collection -Status failed -Message 'Health collection incomplete' }
finally {
    # The snapshot records the checks. The job and exit code also cover failed writes.
    $summary = 'Core DC health checks completed'
    try {
        $status = if ($exitCode -eq 0) { 'success' } else { 'failed' }
        $snapshot = @{schema=1;status=$status;updated_utc=[DateTime]::UtcNow.ToString('o',[Globalization.CultureInfo]::InvariantCulture);checks=@($results.ToArray())}
        if (-not (Test-Path -LiteralPath $Config.Environment.StateRoot)) {
            Initialize-CoreProtectedDirectory -Path ([string]$Config.Environment.StateRoot).TrimEnd('\')
        }
        Write-AtomicText -Path (Join-Path $Config.Environment.StateRoot $Config.Health.HealthLogName) -Text ($snapshot | ConvertTo-Json -Depth 10)
    }
    catch {
        $exitCode = 1
        $summary = 'Core DC health snapshot could not be written'
        Write-Warning -WarningAction Continue ('{0} ({1}).' -f $summary, $_.Exception.GetBaseException().GetType().Name)
    }
    finally {
        if ($jobStartFailed) { $exitCode = 1 }
        if ($jobErrors.Count) {
            $exitCode = 1
            $summary += '; job items are incomplete'
        }
        if ($job) {
            $jobStatus = if ($exitCode -eq 0) { 'success' } else { 'failed' }
            try { $null = Complete-ScriptJob -Job $job -Status $jobStatus -ExitCode $exitCode -Summary $summary }
            catch {
                $exitCode = 1
                Write-Warning -WarningAction Continue ('Health job could not be completed and may remain open ({0}).' -f $_.Exception.GetBaseException().GetType().Name)
            }
        }
    }
    # The job is final. Optional cleanup and the pause never change its outcome.
    if ($job) {
        try { $null = Remove-JobHistory -Store $store -Days 90 }
        catch { Write-Warning -WarningAction Continue ('Health job history cleanup failed ({0}).' -f $_.Exception.GetBaseException().GetType().Name) }
    }
    if ($PauseAtEnd) {
        try { $null = Read-Host 'Enter' }
        catch { Write-Warning -WarningAction Continue 'Pause unavailable in this session.' }
    }
}
exit $exitCode
