[English](INSTALL.md) | [Deutsch](INSTALL.de.md)

# CoreDC installieren

## Stable-MSI installieren

Diesen Einzeiler in **Windows PowerShell 5.1 als Administrator** ausführen. Windows OpenSSH Client mit `ssh-keygen -Y verify` muss verfügbar sein.

```powershell
$b=(New-Object Net.WebClient).DownloadData('https://raw.githubusercontent.com/v4z00/Windows-Core-DC/v0.1.17/install.ps1'); if ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($b)).Replace('-','') -ine '67d28fdb6c8ba96ecc34e6b05574eb405ae998772491d2353a9894418e4de470') { throw 'CoreDC bootstrap SHA-256 mismatch' }; & ([ScriptBlock]::Create([Text.Encoding]::UTF8.GetString($b))) -BootstrapMsi
```

Die angezeigten SSH-Fingerabdrücke für Stable und Staging und den SHA-256 des MSI-Herausgeberzertifikats mit unabhängig erhaltenen Werten vergleichen, dann `YES` eingeben. Für unbeaufsichtigte Installation die drei unabhängig bestätigten Werte am Ende des Einzeilers übergeben:

```powershell
-StableFingerprint 'SHA256:<geprüfter Stable-Schlüssel>' -StagingFingerprint 'SHA256:<geprüfter Staging-Schlüssel>' -PublisherFingerprint '<geprüfter Zertifikats-SHA-256 mit 64 Hexzeichen>'
```

Der Einzeiler pinnt den Bootstrap-Hash. Der Bootstrap prüft Git-Tag, signierten MSI-Beleg, Paket-Hash und Herausgeberzertifikat, installiert ohne Neustart und führt `CoreDC.exe setup` aus. Bei der Ersteinrichtung legt er `policy.json`, `allowed_signers`, `allowed_signers-staging` und `revoked` unter `%ProgramData%\CoreDCSuite\release-trust` an. Nur SYSTEM und Administratoren dürfen schreiben. Eine vorhandene Vertrauensbasis hat Vorrang und bleibt unverändert. Unvollständige oder ungültige Vertrauensdaten stoppen die Einrichtung. Vor dem Aktivieren optionaler Verwaltungsjobs die Beispielkonfiguration prüfen. Zu `AllSigned` siehe Anhang.

## Update-Modi und Ansible

- `auto stable` (Standard): CoreDC prüft und installiert Stable-Updates.
- `pinned stable vX.Y.Z`: CoreDC bleibt bei der geprüften Version; kein Downgrade.
- `controller stable`: Ansible bestimmt das Paket; CoreDC installiert keine Updates selbst.

Im Installationsordner (`%ProgramFiles%\CoreDC`) mit `CoreDC.exe config set MODUS KANAL [TAG]` umstellen. Die [Allgm-Rolle `core_dc_msi`](https://github.com/v4z00/Ansible-Allgm/tree/staging/roles/core_dc_msi) kann eine vorhandene MSI-Installation übernehmen, ohne ein passendes Paket erneut zu installieren.

## Anhang: Sonderfälle

### Quellpaket-Bootstrap (`install.ps1` ohne `-BootstrapMsi`)

[Zurück zur README](README.de.md)

Auf dem vorgesehenen Windows Server Core eine erhöhte **Windows PowerShell 5.1**
verwenden. Der Bootstrap installiert die eigenständige Suite. Er startet weder
die Suite noch installiert er Windows-Features, verändert AD oder startet den
Server neu. Für verwaltete Hosts gilt das [Ansible-Deployment](integration/core-dc.md).

### Beide Vertrauensanker prüfen

1. **Bootstrap vor der Ausführung prüfen.** Eine freigegebene Kopie von
   `install.ps1` verwenden. Beim öffentlichen Download einen freigegebenen
   vollständigen Commit angeben und die Datei mit einem unabhängig
   authentifizierten SHA-256 vergleichen. Das folgende Beispiel lädt und prüft
   die Datei, führt sie aber nicht aus.
2. **Paket vor der Installation prüfen.** Einen signierten Release-Tag gegen
   unabhängig bereitgestellte Vertrauensregeln prüfen oder das Paketmanifest
   mit einem separat freigegebenen SHA-256 festlegen. Bootstrap-Hash und
   Manifesthash beziehen sich auf verschiedene Dateien. Das Manifest bindet
   anschließend die heruntergeladenen Suite-Dateien.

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
    Write-Output $file
} catch {
    if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file -Force }
    throw
}
```

Bei **AllSigned** den Bootstrap über den freigegebenen zentralen Signierweg
beziehen und den Authenticode-Herausgeber auf dem Ziel prüfen. Ein Hash ersetzt
keine vertrauenswürdige Herausgebersignatur. Den signierten Bootstrap mit
`-PrepareOnly` ausführen, die vertrauenswürdig geprüfte Suite zentral signieren
und den signierten `manuel\Install.ps1` aus dem geschützten Paket starten.
Dieser Weg gilt auch bei vorgegebenem Herausgeber oder gesetztem `CORE_DC_CONFIG`.
Die Windows-Ausführungsrichtlinie bleibt unverändert.

### Release-Vertrauen unter Windows bereitstellen

Für MSI-Updates muss die jeweilige Kanalregel zusätzlich
`publisher_certificate_sha256` enthalten: SHA-256 über die DER-Kodierung des
freigegebenen Authenticode-Herausgeberzertifikats (64 Hexzeichen). Die
SSH-Signatur des Release-Tags und des Paketbelegs bleibt Pflicht. Bei der
MSI-Prüfung prüft CoreDC den eingebetteten Authenticode-Signierer und den
signierten Dateiinhalt gegen diesen Pin; der Windows-Stammzertifikatspeicher
ist dafür kein zusätzlicher Vertrauensanker. Die PowerShell-Ausführungsrichtlinie
für die enthaltenen Skripte gilt unverändert. Ein Herausgeberwechsel benötigt
einen separat signierten Vertrauenswechsel.

Für den CI-Build eines signierten Tags werden die unabhängig gepflegten
Kanal-Signierer als Repository-Variablen
`COREDC_STAGING_ALLOWED_SIGNERS` und `COREDC_STABLE_ALLOWED_SIGNERS`
bereitgestellt. Die jeweilige Widerrufsdatei wird in
`COREDC_STAGING_REVOKED_BASE64` bzw. `COREDC_STABLE_REVOKED_BASE64` als
Base64 abgelegt; ein leerer Wert entspricht einer leeren Sperrliste. Der
Workflow verlangt einen SSH-signierten Tag mit exaktem Namen, dem
passenden Kanal-Principal und einem Commit auf dem zugehörigen Branch.
Er baut CLI und MSI zweimal und legt das bytegleich geprüfte unsignierte
MSI als GitHub-Actions-Artefakt für die externe Signierung ab.

Für signierte Tags ist der Windows OpenSSH Client mit `ssh-keygen.exe` und
`-Y`-Unterstützung für SSH-Signaturen erforderlich. Ein SSH-Server ist nicht
nötig. Eine vertrauenswürdige Windows-OpenSSH-Installation verwenden und den
Client aktualisieren, falls `-Y` fehlt.

Policy, öffentliche Signaturschlüssel und Sperrliste über einen unabhängig
authentifizierten Weg beziehen. Den Fingerabdruck jedes öffentlichen Schlüssels
mit `ssh-keygen.exe -lf .\release-key.pub -E sha256` anzeigen und vor der
Freigabe mit dem separat bestätigten Fingerabdruck für den Kanal abgleichen.
Die Verifizierungsanzeige auf GitHub und ein zusammen mit dem Paket
heruntergeladener Schlüssel begründen kein lokales Vertrauen.

`C:\ProgramData\CoreDCSuite\release-trust` vor dem Installer-Aufruf
bereitstellen. Physische Pfade ohne Symlinks, Junctions oder andere Reparse
Points verwenden. Als Besitzer für `C:\ProgramData\CoreDCSuite`, den
Vertrauensordner und seine Dateien `SYSTEM` oder `Administrators` setzen und
diesen beiden Identitäten über geschützte ACLs
Vollzugriff geben. Andere Konten dürfen die Dateien und Ordner weder ändern
noch ACLs ändern oder den Pfad über ein Elternverzeichnis ersetzen. Vor einer
Wiederverwendung vorhandene Inhalte und ACLs prüfen.

- `policy.json` (UTF-8 ohne BOM) ordnet `CoreDC` und jedem Kanal den Mindesttag, die Signerliste
  und die Sperrliste zu. Die Dateinamen sind relativ zum Vertrauensordner.
- `allowed_signers` (bei Staging zusätzlich eine eigene Liste) enthält je
  freigegebenem Schlüssel eine Zeile wie
  `coredc-stable namespaces="git" ssh-ed25519 <öffentlicher-Schlüssel-base64>`.
  Der Installer verlangt exakt `coredc-stable` für Stable und `coredc-staging`
  für Staging, ohne Platzhalter. Unterschiedliche freigegebene Schlüssel nutzen.
- `revoked` muss bereitgestellt werden. Ohne widerrufene Schlüssel darf die
  Datei leer sein.

Beispiel für beide Kanäle. Mindesttags und Generation passend zur freigegebenen
Umgebung wählen; beim Ersetzen der Richtlinie `generation` erhöhen:

```json
{
  "schema": 1,
  "generation": 1,
  "modules": {
    "CoreDC": {
      "url": "https://github.com/v4z00/Windows-Core-DC.git",
      "stable": {
        "minimum": "v0.1.14",
        "allowed_signers": "allowed_signers",
        "revoked": "revoked"
      },
      "staging": {
        "minimum": "staging/v0.1.14-test.1",
        "allowed_signers": "allowed_signers-staging",
        "revoked": "revoked"
      }
    }
  }
}
```

Der Installer prüft den annotierten Tag mit `ssh-keygen.exe -Y verify` im
Namespace `git` gegen die Kanalregel,
einschließlich des exakten Tagnamens, der CoreDC-Quelle und des Zielcommits.
Fehlende oder ungültige Signaturen, widerrufene Schlüssel und Abweichungen
von der Policy verhindern die Installation über diesen Tag. Für Stable
den Tag ohne `-ManifestSha256` auswählen, wenn die SSH-Prüfung Pflicht sein
soll. Bei Stable kann alternativ ein Manifest-Pin als unabhängiger
Vertrauensanker dienen.

Beim Veröffentlichen besteht der signierte Tag-Text aus genau diesen fünf
JSON-Feldern. `origin` wie gezeigt kleinschreiben. Für Staging `channel` auf
`staging` setzen und den exakten Tag `staging/vX.Y.Z-test.N` eintragen:

```json
{"schema":"ansible-controller-release-v1","module":"CoreDC","origin":"https://github.com/v4z00/windows-core-dc.git","channel":"stable","tag":"v0.1.15"}
```

### Paket und Ziel auswählen

Die unabhängig geprüfte lokale Kopie ausführen (in den Beispielen `install.ps1`).
`main` ist der Stable-Branch. Bei direkter Installation ohne Auswahl und
ohne Manifest-Pin wählt der Bootstrap den neuesten zulässigen Stable-Tag
`vX.Y.Z`, der die Prüfung besteht. Für eine reproduzierbare Installation den
freigegebenen signierten Tag ausdrücklich angeben. Ein Branchname allein
wählt kein signiertes Release. `-Version X.Y.Z` wählt denselben Stable-Tag wie
`-Tag vX.Y.Z`.
Die direkte Installation mit `-Tag staging/vX.Y.Z-test.N` erfordert immer
eine gültige Staging-Signatur, auch in der Vorschau mit `-WhatIf`. Dafür
die `staging`-Policy-Regel und den freigegebenen Staging-Schlüssel unter
`coredc-staging` bereitstellen; ein Stable-Schlüssel reicht nicht. Mit
`-ManifestSha256` muss zusätzlich der Manifesthash übereinstimmen. Nur
`-PrepareOnly` kann ein Staging-Paket ohne verifizierte Staging-Signatur zur
Prüfung vorbereiten. Es installiert das Paket nicht; ein angegebener
Manifest-Pin muss auch dann übereinstimmen. Beispieltags durch veröffentlichte
und freigegebene Tags ersetzen.

```powershell
# Stable: erst nach geprüfter Vorschau ohne -WhatIf wiederholen.
.\install.ps1 -Version 0.1.15 -TargetPath 'C:\CoreDCSuite' -NoAutostart -WhatIf

# Staging: signierten Testtag ausdrücklich auswählen.
$stagingTag = Read-Host 'Freigegebener Tag (staging/vX.Y.Z-test.N)'
.\install.ps1 -Tag $stagingTag -TargetPath 'C:\CoreDCSuite' -NoAutostart -WhatIf

# Fester Commit: Manifesthash aus einer unabhängigen Freigabe verwenden.
$commit = Read-Host 'Freigegebene vollständige Commit-ID (40 Hexzeichen)'
$manifestHash = Read-Host 'Freigegebener SHA-256 von SHA256SUMS.json (64 Hexzeichen)'
.\install.ps1 -Commit $commit -ManifestSha256 $manifestHash -TargetPath 'C:\CoreDCSuite' -NoAutostart -WhatIf
```

- `-Branch main`, ein ausdrücklich gewähltes `-Branch staging` und `-Commit`
  erfordern `-ManifestSha256` für die direkte Installation. Ohne einen
  vertrauenswürdigen Pin dient `-PrepareOnly` nur der Prüfung: Der Installer
  warnt vor fehlendem Paketvertrauen. `-WhatIf` ersetzt den Pin nicht. Ein
  beim ungepinnten Lauf ausgegebener Hash ist keine unabhängige Freigabe.
- Die Ausgabe nennt Paketversion, Tag, Commit, Kanal und je nach Prüfung den
  Fingerabdruck des SSH-Signierers, den gepinnten Manifest-SHA-256 oder beides.
  Bei reiner Vorbereitung ohne unabhängiges Vertrauen kennzeichnet die
  Ausgabe den Manifesthash als ungeprüft gegen einen Vertrauensanker.
  Branch- und Commit-Aufrufe haben keinen Release-Tag oder Kanal. CoreDC
  vor `0.1.14` lässt sich zur Prüfung vorbereiten, aber nicht direkt über
  den GitHub-Bootstrap installieren.
- `-TargetPath` ist standardmäßig `C:\CoreDCSuite`. Ein geschütztes Verzeichnis
  auf einem lokalen festen Laufwerk verwenden
  ([Pfadprüfung](README.de.md#pfadprüfung-des-installers)).
  Die Erstinstallation übernimmt die Vorlage als `config\settings.json`;
  vor der ersten Nutzung prüfen. Bestehende Einstellungen, nicht gelistete
  Dateien und Zustandsdaten bleiben erhalten. `-NoAutostart` lässt HKCU Run
  unverändert. Ohne den Schalter richtet der native Installer den interaktiven
  Autostart für den aktuellen Administrator ein.
- `-WhatIf` prüft das Paket im temporären Speicher und installiert nicht.
  `-PrepareOnly` legt es zur Prüfung oder Signierung in einem geschützten
  ProgramData-Ordner ab und gibt den Suite-Pfad aus. Manifest, `VERSION.txt` und
  Commitmetadaten stehen im Paketwurzelordner. Vor der Offline-Fortsetzung
  Paketvertrauen unabhängig prüfen; danach bei Bedarf
  `config\settings.example.json` nach `config\settings.json` kopieren, prüfen
  und den nativen Installer verwenden. Das vorbereitete Paket anschließend
  entfernen.

### Privater Repositoryzugriff

Öffentliche Downloads sind anonym. Bei privater Quelle zuerst eine freigegebene
Bootstrapkopie beschaffen und `-Private` zum gewählten Aufruf hinzufügen.
Einen kurz gültigen Fine-grained-PAT für Resource Owner `v4z00` anlegen,
unter **Only select repositories** ausschließlich **Windows-Core-DC** wählen
und nur **Contents: Read-only** vergeben. GitHub ergänzt den erforderlichen
Metadaten-Lesezugriff. Das Token verdeckt über `Read-Host -AsSecureString`
eingeben. Der Bootstrap sendet es nur mit der jeweiligen GitHub-API-Anfrage
und lehnt Weiterleitungen ab. Das Token nicht in Argumente, URLs, Dateien,
Umgebung, Git-Konfiguration, Verlauf oder Logs schreiben und nach Gebrauch
widerrufen.

### Update, Prüfung und Rückweg

1. Bisherigen freigegebenen Commit notieren, Code, private Einstellungen und
   relevante HKCU-Run-Werte geschützt sichern, Suite-Sitzungen schließen und
   getrennte Deployments koordinieren.
2. Neuen signierten Tag oder Commit mit Manifest-Pin mit `-WhatIf` prüfen und
   erst nach Freigabe denselben Aufruf ohne `-WhatIf` ausführen. Änderungen
   sichern ersetzte Dateien und den Autostartzustand unter `install-backups`
   mit Zeitstempel. Identische Installationen erzeugen keine weitere Sicherung.
3. `config\settings.json` prüfen. Für unsignierte Dateien
   `Get-FileHash -LiteralPath 'C:\CoreDCSuite\Ad-Shell.ps1' -Algorithm SHA256`
   mit dem Manifest abgleichen, für signierte Dateien mit dem freigegebenen
   signierten Inventar. Bei signierten Dateien zusätzlich mit
   `Get-AuthenticodeSignature -LiteralPath 'C:\CoreDCSuite\Ad-Shell.ps1'`
   den Status `Valid` und den erwarteten Herausgeber prüfen.
   `[Diagnostics.EventLog]::LogNameFromSourceName('CoreDCSuite', '.')` sollte
   `Application` liefern. HKCU Run vor erneuter Anmeldung prüfen.
4. Für den Rückweg die Suite schließen und den früheren freigegebenen
   Codesnapshot wiederherstellen. Nach Inventarprüfung auch neu hinzugekommene
   Dateien entfernen. Alternativ einen kompatiblen signierten Tag oder Commit
   mit Manifest-Pin installieren und die Inventare vergleichen. Einstellungen
   und Laufzeitdaten erhalten; nur verwaltete HKCU-Werte anhand
   `autostart-before.json` oder eigener Sicherung zurücksetzen. Hashes und
   Signaturen erneut prüfen. Ein Controller-Rollback setzt verteilten
   Windows-Code nicht automatisch zurück.

### Fehlerdiagnose und Ansible

Bei HTTPS-Fehlern DNS, Proxy, Zertifikatsvertrauen und GitHub-API-Zugriff prüfen.
Bei Signaturfehlern OpenSSH-`-Y`-Unterstützung, Kanal, Policy, ACLs, Sperrliste
und den unabhängig bestätigten Signierer-Fingerabdruck prüfen. Bei abweichendem
Manifesthash anhalten und den freigegebenen Hash prüfen. Bei Pfadfehlern siehe
[Pfadprüfung des Installers](README.de.md#pfadprüfung-des-installers).

Für das [Ansible-Deployment](integration/core-dc.md) Kerberos und WinRM HTTPS
mit Zertifikatsprüfung sowie ein freigegebenes Pilotziel konfigurieren.
[Beispielvariablen](examples/core_dc.yml.example) prüfen und
`bin/control core-dc --limit HOST --check` als Vorschau nutzen. Das Deployment
ohne `--check` ist ein separater Schritt.
