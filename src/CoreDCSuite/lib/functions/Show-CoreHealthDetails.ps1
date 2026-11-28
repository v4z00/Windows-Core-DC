function Show-CoreHealthDetails {
    $path = Join-Path $Config.Environment.StateRoot $Config.Health.HealthLogName
    try {
        $snapshot = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($snapshot.schema -ne 1 -or -not $snapshot.updated_utc -or -not $snapshot.checks) {
            throw 'Invalid health snapshot.'
        }
    }
    catch {
        Write-Warning 'Kein lesbares Health-Ergebnis vorhanden.'
        return
    }
    Write-Host ("Letzter Health-Lauf (UTC) {0}" -f $snapshot.updated_utc)
    $rank = @{ failed = 0; warning = 1; success = 2 }
    $colors = @{ failed = 'Red'; warning = 'Yellow'; success = 'Green' }
    foreach ($check in @($snapshot.checks | Sort-Object { $rank[[string]$_.status] })) {
        $color = $colors[[string]$check.status]
        if (-not $color) { $color = 'Yellow' }
        Write-Host ('{0} [{1}] {2}' -f $check.name, $check.status, $check.message) -ForegroundColor $color
    }
}
