function Select-CoreCleanupAction {
    param([Parameter(Mandatory)][object[]]$Actions)

    $entered = ([string](Read-Host '  Auszufuehrende Nummern (z.B. 1,3; leer = Abbruch)')).Trim()
    if (-not $entered) { return }
    if ($entered -notmatch '^[0-9]{1,4}(\s*,\s*[0-9]{1,4})*$') { throw 'Ungueltige Auswahl. Es wurde nichts bereinigt.' }
    $numbers = @($entered.Split(',') | ForEach-Object { [int]$_.Trim() } | Select-Object -Unique)
    foreach ($number in $numbers) {
        if ($number -lt 1 -or $number -gt $Actions.Count) { throw 'Ungueltige Auswahl. Es wurde nichts bereinigt.' }
    }
    foreach ($number in $numbers) { $Actions[$number - 1] }
}
