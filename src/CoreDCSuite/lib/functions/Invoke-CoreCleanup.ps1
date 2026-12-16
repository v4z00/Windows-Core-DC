function Invoke-CoreCleanup {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact='Medium')]
    param([object[]]$Actions = @())

    # Returns the number of failures. A failed pre-audit stops before the action.
    if (-not $Actions.Count) {
        Write-Host '  Nichts zu bereinigen.'
        return 0
    }
    for ($index = 0; $index -lt $Actions.Count; $index++) {
        Write-Host ('  {0}) {1}' -f ($index + 1), $Actions[$index].Label)
    }

    $preview = [bool]$WhatIfPreference
    $selected = $Actions
    if (-not $preview) {
        $selected = @(Select-CoreCleanupAction -Actions $Actions)
        if (-not $selected.Count) {
            Write-CoreADAudit -Action Cleanup -User $null -Result 'Cancelled'
            Write-Host '  [!] Abgebrochen.' -ForegroundColor Yellow
            return 0
        }
        Write-Host '  Ausgewaehlt:'
        foreach ($action in $selected) { Write-Host "    $($action.Label)" }
        if ((Read-Host '  Diese Auswahl wirklich ausfuehren? (j/N)') -ne 'j') {
            foreach ($action in $selected) {
                $target = [pscustomobject]@{ SamAccountName = $action.Target; DistinguishedName = $null }
                Write-CoreADAudit -Action $action.Kind -User $target -Result 'Cancelled'
            }
            Write-Host '  [!] Abgebrochen.' -ForegroundColor Yellow
            return 0
        }
    }

    $failed = 0
    foreach ($action in $selected) {
        $target = [pscustomobject]@{ SamAccountName = $action.Target; DistinguishedName = $null }
        if (-not $preview) { Write-CoreADAudit -Action $action.Kind -User $target -Result 'Confirmed' }
        $performed = $failures = 0
        $restartRequired = $false
        $result = 'Failed'
        try {
            switch ($action.Kind) {
                'CleanFiles' {
                    foreach ($file in $action.Files) {
                        if (-not $PSCmdlet.ShouldProcess($file.FullName, 'Alte Datei loeschen')) { continue }
                        try {
                            if (-not (Test-CoreCleanupCandidate -Path $file.FullName -Root $action.Target -Cutoff $action.Cutoff)) {
                                throw "Datei hat sich seit der Auswahl geaendert: $($file.FullName)"
                            }
                            Remove-Item -LiteralPath $file.FullName -Force -Confirm:$false -ErrorAction Stop
                            $performed++
                        } catch { $failures++; Write-Warning $_.Exception.Message }
                    }
                }
                'CleanComponents' {
                    if ($PSCmdlet.ShouldProcess($action.Target, $action.Arguments)) {
                        $process = Start-Process dism.exe -ArgumentList $action.Arguments -Wait -NoNewWindow -PassThru -Confirm:$false -ErrorAction Stop
                        if ($process.ExitCode -notin @(0, 3010)) { throw "DISM fehlgeschlagen: $($process.ExitCode)" }
                        $performed++
                        if ($process.ExitCode -eq 3010) {
                            $restartRequired = $true
                            Write-Warning -WarningAction Continue ("DISM abgeschlossen; Neustart erforderlich, aber nicht ausgeloest. " +
                                "Ziel: $([Environment]::MachineName). Grund: Komponentenbereinigung (DISM 3010). " +
                                'Unterbrechung: Dieser Domaenencontroller ist bis zum abgeschlossenen Start nicht erreichbar. ' +
                                'Verschluesselte Laufwerke danach gegebenenfalls von Hand entsperren. Neustart gesondert freigeben lassen.')
                        }
                    }
                }
                'ReTrim' {
                    if ($PSCmdlet.ShouldProcess("Laufwerk $($action.Target)", 'ReTrim')) {
                        Optimize-Volume -DriveLetter $action.Target -ReTrim -Confirm:$false -ErrorAction Stop
                        $performed++
                    }
                }
                default { throw "Unbekannte Bereinigung: $($action.Kind)" }
            }
            $result = if ($failures -and $performed) { "PartiallySucceeded: $failures" }
                elseif ($failures) { 'Failed' }
                elseif ($restartRequired) { 'SucceededRestartRequired' }
                elseif ($performed) { 'Succeeded' }
                else { 'Cancelled' }
        } catch {
            $failures++
            Write-Warning $_.Exception.Message
        } finally {
            if (-not $preview) {
                try { Write-CoreADAudit -Action $action.Kind -User $target -Result $result }
                catch { Write-Warning "CoreDCSuite konnte das Ergebnis '$result' nicht im Anwendungsprotokoll speichern." }
            }
        }
        $failed += $failures
    }
    return $failed
}
