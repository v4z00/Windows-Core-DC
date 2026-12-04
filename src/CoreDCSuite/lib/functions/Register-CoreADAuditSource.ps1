function Register-CoreADAuditSource {
    param([switch]$CheckOnly)

    $logName = [Diagnostics.EventLog]::LogNameFromSourceName('CoreDCSuite', '.')
    if ($logName -eq 'Application') { return $false }
    if ($logName) { throw "CoreDCSuite is already registered for event log '$logName'." }
    if (-not $CheckOnly) {
        New-EventLog -LogName Application -Source CoreDCSuite -ErrorAction Stop
    }
    return $true
}
