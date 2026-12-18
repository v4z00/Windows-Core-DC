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

## GitHub-Installer

`install.ps1` vor der Ausführung in einer erhöhten Windows PowerShell 5.1
unabhängig prüfen. Für das Paket ist zusätzlich eine SSH-Release-Signatur oder
ein freigegebener Manifesthash erforderlich. Die direkte Installation setzt
CoreDC 0.1.14 oder neuer voraus.

Für SSH-Release-Signaturen den Windows OpenSSH Client mit `ssh-keygen.exe -Y`
verwenden und `C:\ProgramData\CoreDCSuite\release-trust` einrichten:

1. Physische Verzeichnisse und Dateien verwenden. Als Besitzer für CoreDC- und
   Vertrauensordner sowie die Vertrauensdateien `SYSTEM` oder `Administrators`
   setzen. ACLs so schützen, dass andere Konten diese Pfade weder ändern noch
   ersetzen können, auch nicht über Rechte auf Elternordnern.
2. In `policy.json` Schema `1`, eine positive `generation` und `modules.CoreDC`
   für `https://github.com/v4z00/Windows-Core-DC.git` eintragen. Jeder
   eingerichtete Kanal (`stable` oder `staging`) braucht `minimum`,
   `allowed_signers` und `revoked`. Lokale Dateinamen verwenden, beispielsweise
   `allowed_signers` für Stable, `allowed_signers-staging` für Staging und
   `revoked` für die Sperrliste (leer, wenn keine Schlüssel widerrufen sind).
3. Vor Aufnahme eines öffentlichen Schlüssels den Fingerabdruck mit
   `ssh-keygen.exe -lf .\release-key.pub -E sha256` anzeigen und über einen
   unabhängigen vertrauenswürdigen Weg abgleichen. Eine Stable-Zeile lautet
   `coredc-stable namespaces="git" ssh-ed25519 <öffentlicher-Schlüssel-base64>`.
   Für Staging `coredc-staging` und den separat freigegebenen Staging-Schlüssel
   verwenden. Der Stable-Schlüssel berechtigt nicht zu signierten Staging-Tags.

```powershell
# Stable/Standard: neuester zulässiger signierter Tag vX.Y.Z.
.\install.ps1 -NoAutostart -WhatIf

# Staging: Beispiel durch einen freigegebenen, veröffentlichten Tag ersetzen.
.\install.ps1 -Tag 'staging/v0.1.15-test.1' -NoAutostart -WhatIf

# Hash-Prüfung: freigegebenen Commit und unabhängig freigegebenen Hash verwenden.
$commit = Read-Host 'Freigegebene vollständige Commit-ID (40 Hexzeichen)'
$manifestHash = Read-Host 'Freigegebener SHA-256 von SHA256SUMS.json (64 Hexzeichen)'
.\install.ps1 -Commit $commit -ManifestSha256 $manifestHash -NoAutostart -WhatIf
```

Die direkte Installation mit `-Tag staging/...` erfordert immer eine gültige
Staging-Signatur. Mit `-ManifestSha256` müssen beide Prüfungen bestehen. Nur
`-PrepareOnly` kann ein Staging-Paket ohne verifizierte Staging-Signatur zur
Prüfung vorbereiten; es installiert nicht. Branch oder Commit ohne Pin
erfordern ebenfalls `-PrepareOnly` und lösen eine Warnung aus. Siehe
[Installationsanleitung](INSTALL.de.md) für Policy-Beispiele, AllSigned und Rückweg.

**WIP-Pilotaufgabe** · [DFSR-Ereignisse und Meldung bis Checkmk abnehmen](integration/core-dc.md#dfsr-pilot).

Der native Installer verwaltet HKCU-Autostart für den aktuellen Benutzer. Das
Ansible-Deployment richtet den schaltbaren Autostart für jede interaktive Anmeldung
in der Administratorgruppe ein. Für regelmäßige Healthchecks kann eine eigene
Hintergrundaufgabe aktiviert werden. SQLite speist die Job-Zusammenfassung und
Checkmk. Bestehende fremde Aufgaben und Altstarter bleiben erhalten.
Code, private Konfiguration und Laufzeitdaten sind getrennt. Keine produktiven
Zugangsdaten, Domains, Zertifikate oder Hostprogramme gehören in dieses Repo.

### Pfadprüfung des Installers

Vor dem ersten Schreiben prüft der Installer das Ziel samt Inhalt, `Environment.StateRoot`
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
`versions.txt` registriert. Danach prüft der normale Update-Checker das Modul mit,
inklusive Konflikterkennung und Sicherung/Rollback des Controllercodes. Das ist
keine automatische Rücknahme bereits auf Windows verteilten Codes; dafür den
gewählten alten Stand erneut verteilen und die private Konfigurationssicherung
prüfen. Private Hosting-Skripte bleiben im lokalen Skriptprojekt.
