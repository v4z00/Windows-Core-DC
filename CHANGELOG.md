# Changelog

## 0.1.19 – Release tag metadata guard

- Reject release tags whose signed metadata does not bind the exact module,
  origin, channel and tag required by the controller and Windows verifier.

## 0.1.18 – Controller MSI routing

- Route the controller's `core-dc` command through the serial CoreDC MSI site
  playbook. Requires Allgm's `core_dc_msi` role and a locally provisioned
  `.local/core-dc-msi/manage-dcs.yml`. Explicit inventory targets must match
  exactly; the command stops if the MSI playbook is unavailable.

## 0.1.17 – First-install MSI bootstrap

- The Stable bootstrap verifies the release and MSI before installation, then
  configures CoreDC and initializes its release trust from explicitly approved
  fingerprints. All three fingerprints can be supplied for unattended setup.
- A controller-provisioned trust policy takes precedence. Bootstrap-created
  trust is published atomically with a protected Windows ACL.
- README and installation guides lead with the MSI one-liner and link the
  source-package installer in the special cases appendix.

## 0.1.16 – Standalone MSI and verified updates

- Added the initial standalone CLI and MSI build checks. `setup` initializes
  local configuration and tasks, and `migrate` imports a legacy settings file.
  The CLI records standalone health runs locally and can check or queue MSI
  updates verified against the provisioned release policy. This is a
   file-only MSI retains local settings and jobs when upgraded or removed.
- Rebuild the unsigned CLI and MSI independently and compare both outputs in
  CI. Signed tag builds require the channel's CI signer policy and produce
  an unsigned candidate for the external signing step.
- Fix adoption of existing Task Scheduler entries on Windows PowerShell 5.1
  by selecting the task by folder and name while replacing only its action.
- Preserve exact SSH verification input on Windows PowerShell 5.1 even
  when the console's UTF-8 encoding emits a byte-order mark.
- Build the release MSI twice from the same externally signed PowerShell
  payload, after checking the signed input receipt against the release tag,
  source hashes and expected Authenticode publisher.
- Allow the CLI to replace private runtime settings atomically after
  checking the existing configuration's SHA-256.
- Windows Installer compares the three fields `major.minor.(patch × 256 +
  sequence)`. Staging uses 1–254; Stable uses 255. After Stable, use a higher
  semantic version for the next Staging build. Tag CI rejects a candidate
  that would not advance beyond all previously published MSI versions.

The native installer accepts a `DELETE` permission on a drive root used as an
ancestor. It still rejects permissions that let an untrusted account remove
or replace a child directory.

Der native Installer akzeptiert das Recht `DELETE` am Laufwerksstamm als
Elternpfad. Rechte, mit denen ein nicht vertrauenswürdiges Konto einen
Unterordner löschen oder ersetzen könnte, werden weiterhin abgelehnt.

## 0.1.15 – Verify SSH-signed releases in the Windows bootstrap

The Windows installer checks Stable and explicitly selected Staging tags
against independently provisioned OpenSSH release trust. Direct installation
from a branch or commit requires an independently approved manifest SHA-256;
without a pin, `-PrepareOnly` warns and stages the package for review.
Direct GitHub installation supports CoreDC 0.1.14 and newer.
**Upgrade:** verify the new bootstrap separately and provision release trust
before using signed tags. See [installation and migration](INSTALL.md).

Der Windows-Installer prüft Stable-Tags und ausdrücklich gewählte Staging-Tags
gegen separat bereitgestellte OpenSSH-Vertrauensregeln. Für die direkte
Installation aus Branch oder Commit ist ein unabhängig freigegebener
Manifest-SHA-256 Pflicht; ohne Pin warnt `-PrepareOnly` und legt das Paket zur
Prüfung ab. Die direkte GitHub-Installation unterstützt CoreDC ab 0.1.14.
**Upgrade:** Neuen Bootstrap separat prüfen und Release-Vertrauen vor dem
Einsatz signierter Tags bereitstellen. Siehe [Installation und Umstieg](INSTALL.de.md).

## 0.1.14 – Verify and install CoreDC directly from GitHub

The Windows bootstrap resolves the chosen branch, tag, version or commit and
verifies suite files against the CoreDC SHA-256 manifest. Public downloads
need no token; private downloads can use a read-only token entered at the
prompt. The bootstrap never enables server features or restarts the server.
**Upgrade:** existing settings are preserved. Follow [INSTALL.md](INSTALL.md)
for preflight, signed deployments and rollback; refresh signed code for
AllSigned. Identical installations no longer create redundant backups.

Der Windows-Bootstrap löst Branch, Tag, Version oder Commit auf und prüft
die Dateien mit dem CoreDC-SHA-256-Manifest. Öffentliche Downloads benötigen
kein Token, private ein lesendes Token an der verdeckten Eingabe.
**Upgrade:** Bestehende Einstellungen bleiben erhalten. Siehe
[INSTALL.de.md](INSTALL.de.md) für Vorschau, AllSigned und Rückweg. Unveränderte
Installationen erzeugen keine weiteren Sicherungen.

## 0.1.13 – Reject redirected cleanup paths and report failed health writes

The cleaner rejects a directory below a junction, symlink or mounted folder.
Previously a link above the configured directory could redirect the deletion.
**Upgrade:** replace such paths in `Cleanup` with their physical location.

The cleaner runs DISM with `/NoRestart`. Exit code 3010 is reported as a required
restart that needs separate approval and is audited as `SucceededRestartRequired`.

Health exits with 1 and completes its job as `failed` when the snapshot or a job item
cannot be written. A failed replacement keeps the previous snapshot. If the job store
cannot be opened, all checks still run and reach the snapshot. History cleanup, the
pause and terminating warning preferences no longer prevent the job completion.

CI runs Pester in Windows PowerShell 5.1 and PowerShell 7. Refresh signed code for an
AllSigned deployment.

The controller catalog now offers a bilingual `core-dc` preview form. It requires
an explicit inventory target and check mode. No configuration change
is needed for the catalog update.

Der Cleaner lehnt Verzeichnisse unterhalb einer Junction, eines Symlinks oder eines
eingehängten Laufwerks ab. Bisher konnte ein solcher Link die Löschung umleiten.
**Upgrade:** Solche Pfade unter `Cleanup` durch den physischen Pfad ersetzen.
Der Cleaner startet DISM mit `/NoRestart`. Exitcode 3010 wird als nötiger, gesondert
freizugebender Neustart gemeldet. Health endet mit 1 und schließt den Job als `failed`
ab, wenn Snapshot oder Jobdetails nicht geschrieben werden können. Der vorherige
Snapshot bleibt bei einem fehlgeschlagenen Ersetzen erhalten. Ist der Jobspeicher nicht
erreichbar, laufen alle Prüfungen trotzdem und landen im Snapshot. Die CI führt Pester
in Windows PowerShell 5.1 und PowerShell 7 aus. Bei AllSigned den signierten Code erneuern.

Der Controller-Katalog bietet jetzt ein zweisprachiges Vorschauformular für
`core-dc`. Es erfordert ein explizites Inventory-Ziel und den Check-Mode.
Für die Katalogaktualisierung ist keine Konfigurationsänderung nötig.

## 0.1.12 – Harden installation, tasks and sensitive actions

The native installer checks owner SIDs, write access and links on the target and
state directories before it writes. It creates missing directories with access
for SYSTEM and Administrators only. **Upgrade:** an existing directory with
inherited write access for users is rejected. Review and repair it first
([details](README.md#installer-path-checks)).

The Ansible role reads the owner SID of a registered task before every update or
deletion and stops if it is untrusted or unreadable. Adoption accepts a different
description; it never permits a deletion or an untrusted owner.

Account unlocks, LAPS and BitLocker lookups and the cleaner require an exact
selection, a confirmation and an audit entry. The cleaner no longer runs
unattended. `Install.ps1 -WhatIf` now works without an explicit target path.

Der native Installer prüft Besitzer-SIDs, Schreibrechte und Links an Ziel- und
State-Verzeichnis vor dem ersten Schreiben. **Upgrade:** Bestehende Verzeichnisse
mit geerbten Schreibrechten für Benutzer werden abgelehnt und müssen vorher geprüft
und repariert werden ([Details](README.de.md#pfadprüfung-des-installers)).
Die Ansible-Rolle prüft die Besitzer-SID geplanter Aufgaben vor jeder Änderung und
Löschung. Entsperren, LAPS- und BitLocker-Abfragen sowie der Cleaner verlangen eine
exakte Auswahl, eine Bestätigung und einen Audit-Eintrag. Der Cleaner läuft nicht
mehr unbeaufsichtigt.

## 0.1.11 – 2026-12-06

Document signed releases and validate repository lint and formatting in CI.

Dokumentiert signierte Releases und prüft Ruff-Regeln und Formatierung in CI.

## 2026-12-06 – Documentation / Dokumentation

The installation documentation uses signed releases and explicitly selects staging for development.

Die Installationsdokumentation verweist auf signierte Releases. Entwicklungstests wählen staging ausdrücklich aus.

## 2026-12-06 – CI and dependencies / CI und Abhängigkeiten

CI checks repository Ruff settings and formatting. Weekly grouped dependency updates target staging.

CI prüft die Ruff-Regeln des Repositories und die Formatierung. Wöchentlich gruppierte Abhängigkeitsupdates zielen auf staging.

## 0.1.10 – 2026-12-04 – Protect and audit AD account changes

Password resets, account disables and enables require confirmation and block
privileged accounts by default. Resets require matching secure entries, offer
a password change at next sign-in and can unlock a locked account. The actions
record their outcomes in the Windows Application log. Existing settings use
safe defaults. Rerun the native installer or Ansible deployment to register the
audit source. Refresh signed code for an AllSigned deployment.

CI runs the Windows PowerShell checks alongside the Ubuntu and Debian controller checks.

## 0.1.9 – SSH-signed releases

Reissue the current controller add-on with an SSH-signed release tag.

## 0.1.8 – 2026-11-30 – Link the DFS Replication pilot

Make the pending DFSR reporting check visible from both README editions.
This documentation update requires no host configuration changes.

## 0.1.7 – 2026-11-30 – Mark pending DFS Replication acceptance

Mark the pending native DFS Replication and Checkmk reporting pilot in the
deployment description. No host configuration changes are required.

## 0.1.6 — 2026-11-30

First release on `main`. Includes the standalone administration console,
the Allgm add-on, the administrative logon task, and optional AD and DFS
Replication health checks recorded in SQLite. Recovered AD replication
records with a zero failure count are ignored. Generate a fresh signed
bundle for an AllSigned deployment and validate the selected health and
logon tasks on a domain-controller pilot before wider deployment.

## s0.1.6 — 2026-11-30

Treat AD replication failure records with a zero failure count as recovered.
Current partner failures and stale or missing replication evidence still fail
the health check. Refresh the signed release before deploying.

## s0.1.5 — 2026-11-29

Add an opt-in DFS Replication health check for the local domain controller.
Set `Health.DfsrEventLookbackMinutes` in the private configuration and refresh
the signed release before deploying. Event IDs appear in health details and
the existing SQLite job history.

## s0.1.4 — 2026-11-28

Keep one administration console per interactive Windows session. Start the
optional logon health check in the background and keep interactive pauses in
manual use. Refresh the signed release before deploying with Ansible.

## s0.1.3 — 2026-11-28

Add an optional periodic, noninteractive health task with local SQLite history.
Read health details in the administrative console. Validate the machine-wide
group logon task and optionally require recent inbound AD replication evidence.
Use the same Checkmk and summary pipeline as other jobs.

## s0.1.2 — 2026-11-28

Copy the signed release receipt before verifying CoreDC on the target. The Allgm
presigned cache supports a batch signed by the logged-in operator. Read back the
logon task through the native Windows Task Scheduler cmdlets and validate its
administrator SID, trigger and release. Select the domain-controller inventory
group by default and use `core_dc_inventory_group` for a site-specific group.

## s0.1.1 — 2026-11-27

Resolve the suite source before calling the central signer so signed deployment
uses the intended files. Update Allgm to the matching staging preview for the
Windows connection guard. The guard enforces the environment Kerberos setting.
Signed versions use their signing batch as the release path. Deployment reads back
the registered administrator logon task to verify its trigger and release command.

## s0.1.0 — 2026-11-27

Initial standalone Core DC suite and independent Allgm controller add-on. Private
settings are external; one function per file. Read-only health uses structured AD,
DNS, SMB and service APIs. Administrative-logon autostart is configurable. Existing
source/configurations stay preserved; central signing and job reporting use Allgm.

Offline parsing, mocked AD health and controller add-on checks are development
proofs. A real Windows PowerShell 5.1/AD/logon/signing pilot is still required.
The staging preview does not replace an installed production suite automatically.
