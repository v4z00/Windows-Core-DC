[🇬🇧 English](INSTALL.md) | [🇩🇪 Deutsch](INSTALL.de.md)

# Windows Core DC von GitHub installieren

[Zurück zur README](README.de.md)

## Inhaltsverzeichnis

- [Voraussetzungen und Bootstrap](#voraussetzungen-und-bootstrap)
- [Paket und Ziel auswählen](#paket-und-ziel-auswählen)
- [Privater Repositoryzugriff](#privater-repositoryzugriff)
- [Ansible-Deployment](#ansible-deployment)
- [Update, Prüfung und Rückweg](#update-prüfung-und-rückweg)
- [Fehlerdiagnose](#fehlerdiagnose)

## Voraussetzungen und Bootstrap

Auf dem vorgesehenen Windows Server Core eine erhöhte Windows PowerShell 5.1
verwenden. Der Bootstrap installiert nur die eigenständige Suite; er startet
weder die Suite noch installiert er Windows-Features, verändert AD oder startet
den Server neu. Für Ansible gilt das [Deployment](integration/core-dc.md).

Eine freigegebene Kopie von `install.ps1` verwenden oder den Bootstrap von einem
freigegebenen vollständigen Commit laden und mit einem unabhängig geprüften
SHA-256 aus Checkout oder Releaseprotokoll vergleichen. Bei AllSigned vor
jeder Skriptausführung den unten beschriebenen freigegebenen Signierweg nutzen;
ein Hash allein belegt keinen vertrauenswürdigen Herausgeber:

```powershell
$bootstrapCommit = Read-Host 'Freigegebene vollständige Commit-ID'
$bootstrapHash = Read-Host 'Freigegebener SHA-256 von install.ps1'
if ($bootstrapCommit -notmatch '\A[0-9a-f]{40}\z' -or
    $bootstrapHash -notmatch '\A[0-9a-f]{64}\z') { throw 'Ungültiger Commit oder SHA-256' }
$file = Join-Path ([IO.Path]::GetTempPath()) ("CoreDC-install-" + [guid]::NewGuid().ToString('N') + '.ps1')
try {
    Invoke-WebRequest -UseBasicParsing -MaximumRedirection 0 -ErrorAction Stop `
        -Uri "https://raw.githubusercontent.com/v4z00/Windows-Core-DC/$bootstrapCommit/install.ps1" -OutFile $file
    if ((Get-FileHash -LiteralPath $file -Algorithm SHA256 -ErrorAction Stop).Hash -ne $bootstrapHash) {
        throw 'Bootstrap-SHA-256 stimmt nicht'
    }
    & $file -Commit $bootstrapCommit -TargetPath 'C:\CoreDCSuite' -NoAutostart -WhatIf
} finally {
    if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file -Force }
}
```

Der Schnellstart ist eine Vorschau, keine Installation. Bei AllSigned den
Bootstrap über den freigegebenen zentralen Signierweg beziehen und den
Herausgeber prüfen; ein Hash ersetzt keine vertrauenswürdige Signatur. Den
signierten Bootstrap mit `-PrepareOnly` zur Vorbereitung verwenden, die Suite
zentral signieren und den signierten nativen `manuel\Install.ps1` aus dem
geschützten Paket starten. Dasselbe Verfahren gilt bei vorgegebenem Herausgeber
oder gesetztem `CORE_DC_CONFIG`. Keine Execution-Policy umgehen.

## Paket und Ziel auswählen

Mit lokal bereitgestelltem, freigegebenem Bootstrap zunächst die Vorschau ausführen:

```powershell
.\install.ps1 -TargetPath 'C:\CoreDCSuite' -NoAutostart -WhatIf
```

Erst nach Prüfung der Vorschau und ausdrücklicher Entscheidung zur Installation:

```powershell
.\install.ps1 -TargetPath 'C:\CoreDCSuite' -NoAutostart
```

Der zweite Aufruf installiert tatsächlich und ist eine separate Entscheidung.
Ohne Auswahl gilt Branch `main`, auch wenn GitHub `staging` als Standardbranch
anzeigt. Genau eine Auswahl verwenden: `-Branch staging`, `-Tag <tag>`,
`-Version <X.Y.Z>` für den vorhandenen Tag `vX.Y.Z` oder
`-Commit <40-stellige-SHA>`. Branch und Tag werden vor dem Download auf einen
Commit aufgelöst. Ausgegebenen Commit und Manifesthash dokumentieren; `-Commit`
ermöglicht die Wiederholung. Releases vor dem Bootstrap lassen sich mit
`-PrepareOnly` vorbereiten und prüfen.
`-ManifestSha256 <SHA-256>` bindet `SHA256SUMS.json` an einen unabhängig
freigegebenen Hash. Ohne Pin wird das über HTTPS vom aufgelösten Commit bezogene
Manifest verwendet; jede Suite-Datei wird dagegen geprüft.

`-TargetPath` ist standardmäßig `C:\CoreDCSuite`; ein lokales festes Laufwerk
mit vertrauenswürdigem Besitzer und geschützten Elternordnern ist nötig.
Die [Pfadprüfung](README.de.md#pfadprüfung-des-installers) erklärt ACLs und
Reparse Points. Erstinstallation übernimmt die Beispielkonfiguration als
`config\settings.json`; vor Aktionen prüfen. Bestehende Einstellungen, nicht
aufgelistete Dateien und Zustandsdaten bleiben erhalten. `-NoAutostart` lässt
HKCU Run unverändert; sonst richtet der native Installer den interaktiven
Autostart für den aktuellen Administrator ein. Bei der Erstinstallation den
Autostart bis zur Prüfung der Einstellungen ausgeschaltet lassen.

`-WhatIf` lädt und prüft temporär, installiert aber nicht. `-PrepareOnly`
behält das geprüfte Paket in einem geschützten ProgramData-Ordner und gibt den
Suite-Pfad aus; Manifest, VERSION und Commitmetadaten stehen im Paketwurzelordner.
Für Offline-Fortsetzung bei Bedarf `config\settings.example.json` nach
`config\settings.json` kopieren, prüfen und den nativen Installer verwenden.
Das vorbereitete Paket anschließend entfernen.

## Privater Repositoryzugriff

Öffentliche Downloads sind anonym. Bei privater Quelle zuerst eine freigegebene
Bootstrapkopie beschaffen und `.\install.ps1 -Private` aufrufen. Einen kurz
gültigen Fine-grained-PAT für Resource Owner `v4z00`, ausschließlich für
**Only select repositories → Windows-Core-DC**, mit
**Contents: Read-only** erstellen; GitHub ergänzt erforderlichen Metadata-Lesezugriff.
Die Eingabe erfolgt verdeckt über `Read-Host -AsSecureString`; eine
Git-Credential-Konfiguration ist nicht nötig. Das Token nicht in Argumente, URLs, Dateien,
Umgebung, Git-Konfiguration, Verlauf oder Logs schreiben; danach widerrufen.
Der Installer verwendet einen lokalen Bearer-Header für die GitHub-API und lehnt
Weiterleitungen ab.

## Ansible-Deployment

Kerberos und WinRM HTTPS mit Zertifikatsprüfung sowie Inventar und ein einzelnes
freigegebenes Pilotziel konfigurieren. [Beispielvariablen](examples/core_dc.yml.example)
prüfen und `bin/control core-dc --limit HOST --check` als Vorschau nutzen; ohne
`--check` erfolgt das Deployment separat. Standardziele sind `C:\CoreDCSuite`
und `C:\ProgramData\CoreDCSuite`; administrativer Anmelde-Autostart ist aktiv,
periodische Healthchecks sind standardmäßig aus. `core_dc_config` enthält die
Konfiguration. Weitere Optionen stehen in den [Rollenstandards](roles/core_dc_suite/defaults/main.yml).
[Deployment und Rückweg](integration/core-dc.md).

## Update, Prüfung und Rückweg

1. Freigegebenen bisherigen Commit notieren, Code, private Einstellungen und
   relevante HKCU-Run-Werte geschützt sichern, Suite-Sitzungen schließen und
   getrennte Deployments koordinieren.
2. Neuen gepinnten Commit mit `-WhatIf` prüfen, anschließend bewusst ohne
   `-WhatIf` ausführen. Bei Änderungen entstehen Zeitstempel-Sicherungen ersetzter
   Dateien und des Autostartzustands unter `install-backups`; identische
   Installationen erzeugen keine weitere Sicherung.
3. `config\settings.json` prüfen. `Get-FileHash -LiteralPath
   'C:\CoreDCSuite\Ad-Shell.ps1' -Algorithm SHA256` mit Manifest für unsignierte
   Bytes oder freigegebenem signiertem Inventar vergleichen.
   `Get-AuthenticodeSignature -LiteralPath 'C:\CoreDCSuite\Ad-Shell.ps1'`
   muss bei signierten Dateien `Valid` und den erwarteten Herausgeber zeigen.
   `[Diagnostics.EventLog]::LogNameFromSourceName('CoreDCSuite', '.')` sollte
   `Application` liefern. HKCU Run vor erneuter Anmeldung prüfen.
4. Für den Rückweg Suite schließen und den früheren freigegebenen Codesnapshot
   wiederherstellen, einschließlich nach Inventarprüfung entfernter neuer Dateien.
   Alternativ kompatiblen gepinnten Commit erneut installieren und Inventare
   vergleichen. Einstellungen und Laufzeitdaten erhalten; nur verwaltete
   HKCU-Werte anhand `autostart-before.json` oder eigener Sicherung zurücksetzen.
   Hashes und Signaturen erneut prüfen. Controller-Rollback setzt verteilten
   Windows-Code nicht automatisch zurück.

Paketversion, Commit und signiertes Release sind unterschiedliche Angaben und
müssen getrennt dokumentiert werden.

## Fehlerdiagnose

Bei HTTPS-Fehlern DNS, Proxy, Zertifikatsvertrauen und GitHub-API-Zugriff prüfen;
Weiterleitungen werden abgelehnt. Bei abweichendem Manifesthash anhalten und den
unabhängig freigegebenen Hash prüfen, die Prüfung nicht umgehen. Bei Pfadfehlern
Besitzer, ACL und Reparse Points anhand der README kontrollieren. Bei blockierter
Ausführung den freigegebenen Signierweg nutzen. `CORE_DC_CONFIG` verweist auf
externe Einstellungen und erfordert `-PrepareOnly` und den nativen Installer.
