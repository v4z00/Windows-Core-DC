function Invoke-CoreADSecretRead {
    param([Parameter(Mandatory)][ValidateSet('ReadLaps', 'ReadBitLocker')][string]$Action)

    $target = $null
    $result = 'Failed'
    $failureMessage = 'Der Computer konnte nicht eindeutig ermittelt werden. Bitte den exakten Namen angeben.'
    try {
        $entered = ([string](Read-Host '  Computername (exakt; mit * nur Trefferliste)')).Trim()
        if (-not $entered) { $result = 'Cancelled'; return }

        $server = [string](Get-ADDomainController -Discover -Writable -Service ADWS -ErrorAction Stop).HostName
        if (-not $server) { throw 'Kein beschreibbarer Domänencontroller gefunden.' }
        if ($entered.Contains('*')) {
            # A pattern only lists names. It can never select a secret.
            $names = @(Get-ADComputer -Filter { Name -like $entered } -Server $server -ErrorAction Stop |
                Sort-Object Name | Select-Object -ExpandProperty Name)
            if (-not $names.Count) {
                $result = 'NotFound'
                Write-Host '  [!] Kein Computer gefunden.' -ForegroundColor Yellow
                return
            }
            Write-Host "  Treffer: $($names -join ', ')"
            $entered = ([string](Read-Host '  Exakter Computername')).Trim()
            if (-not $entered) { $result = 'Cancelled'; return }
        }
        if ($entered -match '[*?]') { throw 'Platzhalter sind bei der Auswahl nicht erlaubt.' }

        $computers = @(Get-ADComputer -Identity $entered -Server $server -ErrorAction Stop)
        if ($computers.Count -ne 1 -or -not $computers[0].DistinguishedName -or
            $entered -notin @($computers[0].Name, $computers[0].SamAccountName, $computers[0].DistinguishedName)) {
            throw 'AD lieferte keinen eindeutigen Computer.'
        }
        $computer = $target = $computers[0]
        Write-Host "  Computer:          $($computer.Name)"
        Write-Host "  DistinguishedName: $($computer.DistinguishedName)"

        $label = 'LAPS-Passwort'
        if ($Action -eq 'ReadBitLocker') {
            $failureMessage = 'Der BitLocker-Eintrag konnte nicht eindeutig ermittelt werden.'
            $recovery = Select-CoreBitLockerRecovery -Computer $computer -Server $server
            if (-not $recovery) { $result = 'NotFound'; return }
            $label = "BitLocker-Key $($recovery.Id)"
            # The recovery object's DN identifies the exact key in the audit log.
            $target = [pscustomobject]@{
                SamAccountName = $computer.SamAccountName
                DistinguishedName = $recovery.DistinguishedName
            }
        }

        $failureMessage = 'Eingabe konnte nicht verarbeitet werden.'
        if ((Read-Host "$label für $($computer.Name) wirklich anzeigen? (j/N)") -ne 'j') {
            $result = 'Cancelled'
            Write-Host '  [!] Abgebrochen.' -ForegroundColor Yellow
            return
        }

        $failureMessage = 'Der Audit-Eintrag konnte nicht geschrieben werden. Es wurde kein Geheimnis gelesen.'
        Write-CoreADAudit -Action $Action -User $target -Result 'Confirmed'

        $failureMessage = 'Das Geheimnis konnte nicht gelesen oder entschlüsselt werden.'
        if ($Action -eq 'ReadLaps') {
            $records = @(Get-LapsADPassword -Identity $computer.DistinguishedName -DomainController $server -AsPlainText -ErrorAction Stop)
            if ($records.Count -ne 1 -or $records[0].DistinguishedName -ne $computer.DistinguishedName) {
                throw 'LAPS lieferte nicht genau den ausgewählten Computer.'
            }
            $value = $records[0].Password
        } else {
            $value = (Get-ADObject -Identity $recovery.ObjectGUID -Server $server -Properties 'msFVE-RecoveryPassword' -ErrorAction Stop).'msFVE-RecoveryPassword'
        }
        if (-not $value) {
            $result = 'NotFound'
            Write-Host '  [LEER / NICHT AKTIV / NICHT LESBAR]' -ForegroundColor Yellow
            return
        }
        Write-Host "  ${label}: " -NoNewline
        Write-Host " $value " -ForegroundColor White -BackgroundColor DarkBlue
        $result = 'Succeeded'
    } catch {
        Write-Host "  [ERR] $failureMessage" -ForegroundColor Red
    } finally {
        try {
            Write-CoreADAudit -Action $Action -User $target -Result $result
        } catch {
            Write-Warning "CoreDCSuite konnte das Ergebnis '$result' nicht im Anwendungsprotokoll speichern."
        }
    }
}
