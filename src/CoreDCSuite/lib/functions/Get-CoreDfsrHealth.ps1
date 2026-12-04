function Get-CoreDfsrHealth {
    param([Parameter(Mandatory)][ValidateRange(1, 10080)][int]$LookbackMinutes)

    $logName = 'DFS Replication'
    try {
        $log = Get-WinEvent -ListLog $logName -ErrorAction Stop
        if (-not $log.IsEnabled) {
            return @{status = 'failed'; message = 'DFS Replication event log is disabled'}
        }
        $filter = @{
            LogName = $logName
            Level = 1, 2
            StartTime = [DateTime]::Now.AddMinutes(-$LookbackMinutes)
        }
        $recentEvent = Get-WinEvent -FilterHashtable $filter -MaxEvents 1 -ErrorAction Stop
        return @{status = 'failed'; message = ('Recent DFS Replication event ID {0}' -f $recentEvent.Id)}
    }
    catch {
        if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound,*') {
            return @{status = 'success'; message = 'No recent DFS Replication errors'}
        }
        return @{status = 'failed'; message = 'DFS Replication event log unavailable'}
    }
}
