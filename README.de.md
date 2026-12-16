[🇬🇧 English](README.md) | [🇩🇪 Deutsch](README.de.md)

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
[Installation von GitHub, Verifikation und Rückweg](INSTALL.de.md) ·
[Änderungen](CHANGELOG.md) · [Bedienung](#entsperren-wiederherstellungsgeheimnisse-und-bereinigung) ·
[Ansible-Deployment und Rückweg](integration/core-dc.md).

**WIP-Pilotaufgabe** · [DFSR-Ereignisse und Meldung bis Checkmk abnehmen](integration/core-dc.md#dfsr-pilot).

## Inhaltsverzeichnis

- [Architektur und Voraussetzungen](#architektur-und-voraussetzungen)
- [Eigenständige Installation](#eigenständige-installation)
- [Pfadprüfung](#pfadprüfung-des-installers)
- [Entsperren, Wiederherstellungsgeheimnisse und Bereinigung](#entsperren-wiederherstellungsgeheimnisse-und-bereinigung)
- [Passwort-Reset und Kontostatus](#passwort-reset-und-kontostatus)
- [Allgm-Add-on und Updates](#allgm-add-on-und-updates)
- [Installationsanleitung](INSTALL.de.md) · [Ökosystem](#ökosystem)

## Architektur und Voraussetzungen

| Pfad | Zweck |
|---|---|
| [src](src/) | Suite, nativer Installer und Konfigurationsvorlage |
| [examples](examples/) | Vorlage für private Deploymentvariablen |
| [roles](roles/) und [deploy.yml](deploy.yml) | Ansible-Deployment |
| [tests](tests/) | Domänenfreie und strukturelle Tests |

Eigenständig sind eine erhöhte Windows PowerShell 5.1, eine vertrauenswürdige
Quelle und ein geschütztes lokales Ziel auf festem Laufwerk nötig. AD-Aktionen
benötigen passende Domänenrechte und Abhängigkeiten; die Installation führt sie
nicht aus. Für Ansible Kerberos und WinRM HTTPS mit Zertifikatsprüfung, ein
passendes Inventar und ein freigegebenes einzelnes Pilotziel verwenden.
Check-Mode prüft das Deployment, nicht die Wirkung interaktiver AD-Aktionen.
Der GitHub-Standardbranch kann `staging` sein; der Installer verwendet `main`.

## Eigenständige Installation

Das geprüfte `src/CoreDCSuite` in einen geschützten Vorbereitungsordner kopieren,
`config/settings.example.json` dort als `settings.json` kopieren und Pfade,
Bereinigung und Umgebung prüfen. In einer erhöhten Windows PowerShell 5.1
`manuel/Install.ps1 -WhatIf` ausführen. Der native Installer erhält bestehende
Konfiguration standardmäßig und registriert ohne `-NoAutostart` HKCU Run für
den installierenden Benutzer. Er ändert bei der Installation weder AD noch startet
er Sicherung oder Bereinigung. Menüaktionen brauchen bewusste Bestätigung und
passende Rechte. LAPS-Passwörter und BitLocker-Schlüssel bleiben auf der lokalen
Konsole und gehen nicht an SQLite oder Benachrichtigungen.

Bei AllSigned den zentral freigegebenen Signierweg nutzen; `Signing.Required`
kann zusätzlich den Herausgeber festlegen. Keine Execution-Policy umgehen und
keine privaten Schlüssel ins Repository legen. [Installationsanleitung](INSTALL.de.md).
Die eigenständige Suite stellt keinen zweiten Signier- oder Benachrichtigungsdienst bereit.

Der native Installer verwaltet HKCU-Autostart für den aktuellen Benutzer. Das
Ansible-Deployment richtet den schaltbaren Autostart für jede interaktive Anmeldung
in der Administratorgruppe ein. Für regelmäßige Healthchecks kann eine eigene
Hintergrundaufgabe aktiviert werden. SQLite speist die Job-Zusammenfassung und
Checkmk. Bestehende fremde Aufgaben und Altstarter bleiben erhalten.
Code, private Konfiguration und Laufzeitdaten sind getrennt. Keine produktiven
Zugangsdaten, Domains, Zertifikate oder Hostprogramme gehören in dieses Repo.

### Pfadprüfung des Installers

Vor dem ersten Schreiben prüft der Installer `Install.TargetPath` beziehungsweise
`-TargetPath` samt Inhalt, `Environment.StateRoot`
und alle übergeordneten Verzeichnisse. Er bricht ab, wenn:

- ein Pfad einen Symlink, eine Junction oder einen anderen Reparse Point enthält
- der Besitzer nicht SYSTEM, Administratoren oder TrustedInstaller ist
- ein anderes Konto in das Verzeichnis schreiben oder ein übergeordnetes ersetzen kann

Auch das Quellpaket darf keine Links enthalten. Fehlende Verzeichnisse entstehen mit
Zugriff nur für SYSTEM und Administratoren. Bestehende Rechte werden nie automatisch
geändert, weil Inhalte bereits manipuliert sein können. Von früheren Versionen
angelegte Verzeichnisse unter `C:\` oder `C:\ProgramData` können geerbte Schreibrechte
für Benutzer haben. Inhalt prüfen und sichern, danach Besitzer und ACL korrigieren oder
in ein neues Verzeichnis installieren.

## Entsperren, Wiederherstellungsgeheimnisse und Bereinigung

Diese Aktionen benötigen die Ereignisquelle `CoreDCSuite`. Sie schreiben Ereignis 4100
vor der Aktion und danach mit dem Ergebnis. Scheitert der erste Eintrag, wird nichts
geändert oder gelesen.

- **Entsperren** akzeptiert genau ein aktuell gesperrtes Konto und verlangt **j**.
  Auch geschützte Administratorkonten lassen sich entsperren.
- **LAPS und BitLocker** verlangen den exakten Computernamen. Ein Muster wie `CLI*`
  listet nur Namen. Bei BitLocker genau eine Recovery-ID vollständig oder mit den ersten
  acht Zeichen wählen. Das Geheimnis wird erst nach der Bestätigung gelesen und nie
  protokolliert.
- **Cleaner** nummeriert alle Verzeichnisse und Systemaktionen. Nur die eingegebenen
  Nummern laufen, nach Bestätigung mit **j**. Dateien werden direkt vor dem Löschen erneut
  geprüft. `-WhatIf` zeigt alle Aktionen ohne Rückfragen. Unbeaufsichtigte Läufe werden
  nicht unterstützt. Junctions, Symlinks und eingehängten
  Laufwerken folgt der Cleaner nie. Ein Verzeichnis, das selbst ein Link ist, wird
  übersprungen. Liegt es unter einem verlinkten Elternordner, wird es abgelehnt und als
  Fehler gezählt; dann den physischen Pfad konfigurieren. Der gesamte Pfad wird vor der
  Auflistung und vor jeder Löschung geprüft. DISM läuft mit `/NoRestart`. Bei Exitcode 3010 meldet der Cleaner
  den nötigen Neustart und löst ihn nicht aus. Der Exitcode bleibt 0, das
  Audit-Ergebnis lautet `SucceededRestartRequired`. Von anderer Software geplante
  Neustarts bleiben davon unberührt.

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
`versions.txt` mit einer eigenen CoreDC-Zeile registriert. Das Add-on ist vom
Standortprofil unabhängig und hat eigene Version und Updatezuständigkeit.
Danach prüft der normale Update-Checker das Modul mit,
inklusive Konflikterkennung und Sicherung/Rollback des Controllercodes. Das ist
keine automatische Rücknahme bereits auf Windows verteilten Codes; dafür den
gewählten alten Stand erneut verteilen und die private Konfigurationssicherung
prüfen. Private Hosting-Skripte bleiben im lokalen Skriptprojekt.

Passende freigegebene Checkouts von Allgm und CoreDC verwenden:

```sh
Ansible-Allgm/bin/install-controller --skip-runtime --target /path/to/controller \
  --addon /path/to/Windows-Core-DC \
  --addon-url CoreDC=https://github.com/v4z00/Windows-Core-DC.git
```

Auf bestehenden Controllern zuerst `--update` als Vorschau und anschließend
`--update --apply PLAN_SHA256` mit allen bereits installierten Add-ons verwenden.
`bin/control update-check --remote --staging` prüft die Staging-Quelle;
`--remote` ohne `--staging` verwendet `main`. Nach Konfiguration von WinRM,
gemeinsamer Bibliothek und optionaler zentraler Signierung private Variablen aus
dem [Beispiel](examples/core_dc.yml.example) ableiten. Dann
`bin/control core-dc --limit HOST --check` für genau ein freigegebenes Ziel
ausführen; das tatsächliche Deployment ist ein separater Aufruf ohne `--check`.
Die Installation des Controllercodes kontaktiert keinen Host.
[Deployment und Rückweg](integration/core-dc.md) ·
[Allgm-Add-on-Lebenszyklus](https://github.com/v4z00/Ansible-Allgm/blob/main/EXTENDING.de.md).

Die schaltbare Ansible-Anmeldeaufgabe öffnet das Menü in der Sitzung des
angemeldeten Administrators, nicht als SYSTEM. Vor Aktivierung eines zusätzlichen
Starters vorhandene manuelle Starter prüfen. Automatische GPO-Verknüpfungen
liegen außerhalb dieses Repositories.

## Ökosystem

| Projekt | Aufgabe |
|---|---|
| [Ansible-Allgm](https://github.com/v4z00/Ansible-Allgm/blob/main/README.de.md) | Controller-Basis, Inventar und signierte Updates |
| [Ansible-Homelab](https://github.com/v4z00/Ansible-Homelab/blob/main/README.de.md) | Ergänzende Infrastrukturrollen für den Controller |
| [Ansible-TUI](https://github.com/v4z00/Ansible-TUI/blob/main/README.de.md) | Terminaloberfläche, Katalog und Aufträge |
| [Ansible-SSS](https://github.com/v4z00/Ansible-SSS/blob/main/README.de.md) | Geheimnisteilung als eigenes Projekt oder Add-on |
| [Windows-Core-DC](README.de.md) | PowerShell-Werkzeuge für Domänencontroller |
| [V4Z00-Mail-Relay](https://github.com/v4z00/V4Z00-Mail-Relay/blob/main/README.de.md) | SMTP-Relay mit Postfix und Compose (WIP) |
