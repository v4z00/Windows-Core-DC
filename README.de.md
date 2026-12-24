[English](README.md) | [Deutsch](README.de.md)

# Windows Core DC

[![CI](https://github.com/v4z00/Windows-Core-DC/actions/workflows/ci.yml/badge.svg)](https://github.com/v4z00/Windows-Core-DC/actions/workflows/ci.yml)

`main` ist der Stable-Branch. Für Deployments einen signierten Stable-Tag
`vX.Y.Z` verwenden, für Pilottests ausdrücklich einen signierten
Tag `staging/vX.Y.Z-test.N` wählen.

Eigenständige lokale Administrationskonsole für Windows Server Core und zusätzlich
ein unabhängig aktualisierbares Allgm-Add-on. AD-Menüs, Dienste und Health-Abfragen
nutzen externe JSON-Konfiguration. Eine Funktion pro Datei; gemeinsame SQL-, Mail-,
Telegram- und Signierlogik kommt bei Integration aus Allgm.

Der freigegebene Controllercode liegt auf `main`. Signierte Bereitstellung
und ausgewählte Aufgaben vor dem breiteren Einsatz auf einem
Domänencontroller im Pilot prüfen.
[Installation von GitHub, Verifikation und Rückweg](INSTALL.de.md) ·
[Änderungen](CHANGELOG.md) · [Bedienung](README.md) ·
[Ansible-Deployment und Rückweg](integration/core-dc.md).

## Stable-MSI installieren

Diesen Einzeiler in **Windows PowerShell 5.1 als Administrator** ausführen. Windows OpenSSH Client mit `ssh-keygen -Y verify` muss verfügbar sein.

```powershell
$b=(New-Object Net.WebClient).DownloadData('https://raw.githubusercontent.com/v4z00/Windows-Core-DC/v0.1.17/install.ps1'); if ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($b)).Replace('-','') -ine '67d28fdb6c8ba96ecc34e6b05574eb405ae998772491d2353a9894418e4de470') { throw 'CoreDC bootstrap SHA-256 mismatch' }; & ([ScriptBlock]::Create([Text.Encoding]::UTF8.GetString($b))) -BootstrapMsi
```

[Installationsanleitung](INSTALL.de.md) · [Sonderfälle](INSTALL.de.md#anhang-sonderfälle)

## Update-Modi und Ansible

- `auto stable` (Standard): CoreDC prüft und installiert Stable-Updates.
- `pinned stable vX.Y.Z`: CoreDC bleibt bei der geprüften Version; kein Downgrade.
- `controller stable`: Ansible bestimmt das Paket; CoreDC installiert keine Updates selbst.

Im Installationsordner (`%ProgramFiles%\CoreDC`) mit `CoreDC.exe config set MODUS KANAL [TAG]` umstellen. Die [Allgm-Rolle `core_dc_msi`](https://github.com/v4z00/Ansible-Allgm/tree/staging/roles/core_dc_msi) kann eine vorhandene MSI-Installation übernehmen, ohne ein passendes Paket erneut zu installieren.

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
`versions.txt` registriert. Danach prüft der normale Update-Checker das Modul mit,
inklusive Konflikterkennung und Sicherung/Rollback des Controllercodes. Das ist
keine automatische Rücknahme bereits auf Windows verteilten Codes; dafür den
gewählten alten Stand erneut verteilen und die private Konfigurationssicherung
prüfen. Private Hosting-Skripte bleiben im lokalen Skriptprojekt.
