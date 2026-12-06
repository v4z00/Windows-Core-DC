[English](README.md) | [Deutsch](README.de.md)

# Windows Core DC

[![CI](https://github.com/v4z00/Windows-Core-DC/actions/workflows/ci.yml/badge.svg)](https://github.com/v4z00/Windows-Core-DC/actions/workflows/ci.yml)

Für Deployments die signierten Releases verwenden. Für Entwicklungstests `staging` ausdrücklich auswählen.

Eigenständige lokale Administrationskonsole für Windows Server Core und zusätzlich
ein unabhängig aktualisierbares Allgm-Add-on. AD-Menüs, Dienste und Health-Abfragen
nutzen externe JSON-Konfiguration. Eine Funktion pro Datei; gemeinsame SQL-, Mail-,
Telegram- und Signierlogik kommt bei Integration aus Allgm.

Der freigegebene Controllercode liegt auf `main`. Signierte Bereitstellung
und ausgewählte Aufgaben vor dem breiteren Einsatz auf einem
Domänencontroller im Pilot prüfen.
[Änderungen](CHANGELOG.md) · [Bedienung und Installation](README.md) ·
[Ansible-Deployment und Rückweg](integration/core-dc.md).

**WIP-Pilotaufgabe** · [DFSR-Ereignisse und Meldung bis Checkmk abnehmen](integration/core-dc.md#dfsr-pilot).

Der native Installer verwaltet HKCU-Autostart für den aktuellen Benutzer. Das
Ansible-Deployment richtet den schaltbaren Autostart für jede interaktive Anmeldung
in der Administratorgruppe ein. Für regelmäßige Healthchecks kann eine eigene
Hintergrundaufgabe aktiviert werden. SQLite speist die Job-Zusammenfassung und
Checkmk. Bestehende fremde Aufgaben und Altstarter bleiben erhalten.
Code, private Konfiguration und Laufzeitdaten sind getrennt. Keine produktiven
Zugangsdaten, Domains, Zertifikate oder Hostprogramme gehören in dieses Repo.

## Passwort-Reset und Kontostatus

Die Menüaktionen zum Zurücksetzen, Deaktivieren und Aktivieren zeigen das
aufgelöste AD-Konto an und verlangen ein ausdrückliches **j**. Standardmäßig
blockieren sie Konten mit `adminCount=1` sowie direkte und geschachtelte
Mitglieder von Domain Admins, Enterprise Admins, Schema Admins, Administrators und
Account Operators. Die Prüfung wertet AD-Sicherheitsgruppen aus und benötigt einen
erreichbaren globalen Katalog. Sie erkennt die Standardgruppen unabhängig von
Sprache oder Umbenennung anhand ihrer SID.

`Reset.ProtectedGroups` in der privaten `settings.json` oder in
`core_dc_config` bei Ansible ersetzt die Standardliste. Zum Erweitern die
Standardgruppen beibehalten und sAMAccountName, Distinguished Name oder SID
weiterer Sicherheitsgruppen hinzufügen. `Reset.BlockAdminCount` ist
standardmäßig `true`. Fehlen die Schlüssel in bestehenden Dateien,
greifen dieselben Standardwerte. Beim Reset wird das neue Passwort zweimal
abgefragt. Die Option zur Änderung bei der nächsten Anmeldung steht standardmäßig
auf Ja (`Reset.ChangePasswordAtLogon`). Bei gesperrten Konten lässt sich
nach dem Reset zusätzlich das Konto entsperren.

Der native Installer und das Ansible-Deployment registrieren die Quelle
`CoreDCSuite` im lokalen Windows-Protokoll **Anwendung**. Beim Upgrade
den passenden Installationsweg erneut ausführen. Ereignis 4100 protokolliert
ausführende Identität, aufgelöstes Ziel, UTC-Zeit, Aktion und Ergebnis.
Passwörter bleiben außerhalb des Protokolls. Vor jeder Kontoänderung muss ein
Audit-Eintrag gelingen. Scheitert nach einem erfolgreichen Reset ein optionaler
Folgeschritt, meldet und protokolliert das Menü den Teilerfolg.

Die Tests laufen mit PowerShell und Pester 5 ohne Domäne.

```sh
pwsh -NoProfile -Command 'Import-Module Pester -MinimumVersion 5.0; if ((Invoke-Pester ./tests/pester -PassThru).Result -ne "Passed") { exit 1 }'
```

## Allgm-Add-on und Updates

CoreDC wird mit eigener HTTPS-Quelle und SHA-Liste als `# addon=CoreDC` in der lokalen
`versions.txt` registriert. Danach prüft der normale Update-Checker das Modul mit,
inklusive Konflikterkennung und Sicherung/Rollback des Controllercodes. Das ist
keine automatische Rücknahme bereits auf Windows verteilten Codes; dafür den
gewählten alten Stand erneut verteilen und die private Konfigurationssicherung
prüfen. Private Hosting-Skripte bleiben im lokalen Skriptprojekt.
