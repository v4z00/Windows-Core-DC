[🇬🇧 English](INSTALL.md) | [🇩🇪 Deutsch](INSTALL.de.md)

# Install Windows Core DC from GitHub

[Back to README](README.md)

## Contents

- [Get and verify the bootstrap](#get-and-verify-the-bootstrap)
- [Select package and target](#select-package-and-target)
- [Private repository access](#private-repository-access)
- [Update, verify and roll back](#update-verify-and-roll-back)
- [Ansible and troubleshooting](#ansible-and-troubleshooting)

Run [install.ps1](install.ps1) from an elevated **Windows PowerShell 5.1**
session on the intended Windows Server Core host. It installs the standalone
suite only. For Ansible-managed hosts use the [Allgm deployment](integration/core-dc.md).
The bootstrap never starts the suite, installs Windows features, modifies AD
or restarts the server.

## Get and verify the bootstrap

Use an approved copy of `install.ps1`. For the public repository, the following
downloads it to your private temporary directory and compares it with a SHA-256
obtained from an independently reviewed checkout or approved release record.
Use the approved commit containing the bootstrap, rather than a mutable URL.
Under AllSigned, use the approved signed-copy workflow described below before
executing any script; a hash alone does not establish a trusted publisher.

```powershell
$bootstrapCommit = Read-Host 'Approved full commit ID'
$bootstrapHash = Read-Host 'Approved SHA-256 of install.ps1'
if ($bootstrapCommit -notmatch '\A[0-9a-f]{40}\z' -or
    $bootstrapHash -notmatch '\A[0-9a-f]{64}\z') { throw 'Invalid commit or SHA-256' }
$file = Join-Path ([IO.Path]::GetTempPath()) ("CoreDC-install-" + [guid]::NewGuid().ToString('N') + '.ps1')
try {
    Invoke-WebRequest -UseBasicParsing -MaximumRedirection 0 -ErrorAction Stop `
        -Uri "https://raw.githubusercontent.com/v4z00/Windows-Core-DC/$bootstrapCommit/install.ps1" -OutFile $file
    if ((Get-FileHash -LiteralPath $file -Algorithm SHA256 -ErrorAction Stop).Hash -ne $bootstrapHash) {
        throw 'Bootstrap SHA-256 mismatch'
    }
    & $file -Commit $bootstrapCommit -TargetPath 'C:\CoreDCSuite' -NoAutostart -WhatIf
} finally {
    if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file -Force }
}
```

This quick start previews only; it does not install. In an **AllSigned**
environment, obtain the bootstrap through your approved
central signing workflow and check its publisher on the target. An unsigned
hash-verified download cannot substitute for a trusted signature. Use the
signed bootstrap with `-PrepareOnly` to stage the verified suite for central
signing, then run the signed `manuel\Install.ps1` from that protected package.
The same preparation route applies when existing settings require a specific
publisher or when you use `CORE_DC_CONFIG`. If Windows blocks script execution,
use the approved signed-copy workflow; do not change the execution policy.

## Select package and target

With the approved bootstrap available locally, first preview:

```powershell
.\install.ps1 -TargetPath 'C:\CoreDCSuite' -NoAutostart -WhatIf
```

Only after reviewing the preview and explicitly deciding to install, run:

```powershell
.\install.ps1 -TargetPath 'C:\CoreDCSuite' -NoAutostart
```

- Omit the ref to use `main`, even if GitHub's default branch is `staging`.
  Supply one of `-Branch staging`, `-Tag <tag>`,
  `-Version <X.Y.Z>` (the existing tag `vX.Y.Z`), or `-Commit <40-digit-SHA>`.
  Branches and tags resolve to one commit before any package file is fetched.
  Record the printed commit and manifest hash; use `-Commit` to reproduce a run.
  A version selector requires an existing tag. Pre-bootstrap releases can be
  prepared and reviewed with `-PrepareOnly`.
- `-ManifestSha256 <SHA-256>` pins `SHA256SUMS.json` to a digest independently
  obtained from the approved commit. Each suite file is compared with the
  manifest before the native installer is called. Without the optional manifest
  pin, the manifest is trusted as retrieved over HTTPS from the resolved commit.
- `-TargetPath` defaults to `C:\CoreDCSuite`. Use a local fixed-drive directory
  under trusted ownership (see [path checks](README.md#installer-path-checks)).
  On first installation the example becomes your initial `config\settings.json`;
  review it before launching any suite action. Existing `settings.json`,
  unlisted files and the contents of the state directory are preserved.
- `-NoAutostart` leaves HKCU Run unchanged. Otherwise the native installer
  configures the interactive Run entry for the current administrator. For the
  first run, leave autostart off until you have reviewed the settings.
- `-WhatIf` fetches and verifies the package in temporary storage and skips
  installation. `-PrepareOnly` instead retains the verified package in a
  protected directory under ProgramData and prints the suite path. The manifest,
  VERSION and resolved commit metadata are in the package root. To proceed
  offline, copy `config\settings.example.json` to `config\settings.json` if needed,
  review it and use the native installer. Remove the prepared package after use.

## Private repository access

Public downloads are anonymous. If the repository is private, obtain an
approved bootstrap copy first, then use `.\install.ps1 -Private`. Create a
short-lived **fine-grained personal access token** for resource owner `v4z00`,
select **Only select repositories → Windows-Core-DC** and grant only
**Repository permissions → Contents: Read-only** (GitHub includes mandatory
metadata read access). Enter it at the concealed `Read-Host -AsSecureString`
prompt. No Git credential
configuration is required. The installer uses a request-local bearer header on
the GitHub API and refuses redirects. Do not put the token in command arguments
or environment variables, URLs, files, Git configuration, history or logs.
Revoke it when it is no longer needed.

## Update, verify and roll back

1. Record the current approved commit and keep a protected backup of the current
   code, private settings and relevant HKCU Run values. Close active suite
   sessions and coordinate with any separate deployment before making changes.
2. Preview the new pinned commit with `-WhatIf`, then rerun the same command
   without it. Identical installations do not create another backup. Changes
   produce a timestamped backup of replaced files and the captured autostart
   state under `install-backups` in the target.
3. Check `config\settings.json` is present and review
   `Get-FileHash -LiteralPath 'C:\CoreDCSuite\Ad-Shell.ps1' -Algorithm SHA256`
   against the manifest for unsigned bytes (or the approved signed inventory).
   For signed files, also check
   `Get-AuthenticodeSignature -LiteralPath 'C:\CoreDCSuite\Ad-Shell.ps1'` for
   `Valid` and the expected publisher. Check event source registration with
   `[Diagnostics.EventLog]::LogNameFromSourceName('CoreDCSuite', '.')`
   (expected `Application`), and review any configured HKCU Run entry before
   signing in again.
4. To roll back, close the suite and restore the prior approved code snapshot
   (including removal of files introduced by the update after checking the
   inventory). Alternatively, reinstall a compatible pinned commit and compare
   both inventories for added paths. Preserve local settings and runtime state;
   use the retained `autostart-before.json` or your prior snapshot to restore
    only the managed HKCU values if needed. Verify hashes and signatures again.
    Controller rollback does not automatically restore code already deployed to Windows.

## Ansible and troubleshooting

For managed deployment configure Kerberos and WinRM HTTPS with certificate
validation and a single authorized pilot target. Review
[example variables](examples/core_dc.yml.example), then preview with
`bin/control core-dc --limit HOST --check`; deployment without `--check` is a
separate decision. See [deployment and rollback](integration/core-dc.md).
The role defaults to `C:\CoreDCSuite` and `C:\ProgramData\CoreDCSuite`,
enables administrative-logon autostart and leaves the periodic health schedule
disabled. `core_dc_config` supplies configuration; inspect
[role defaults](roles/core_dc_suite/defaults/main.yml) before changing them.

If HTTPS fails, check DNS, proxy, certificate trust and GitHub API access; redirects
are refused. A manifest mismatch means stop and investigate the independently
approved digest, not bypass the check. For path errors inspect owner, ACL and
reparse points as described in the [README](README.md#installer-path-checks).
If execution is blocked, use the approved signing workflow. `CORE_DC_CONFIG`
requires `-PrepareOnly` and the native installer; it points to external settings.
The package version, selected Git commit and signed release are distinct records:
record all applicable identities rather than inferring one from another.
