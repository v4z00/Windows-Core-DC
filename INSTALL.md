[English](INSTALL.md) | [Deutsch](INSTALL.de.md)

# Install CoreDC

## Install the Stable MSI

Run this single command in **Windows PowerShell 5.1 as Administrator**. Windows OpenSSH Client with `ssh-keygen -Y verify` is required.

```powershell
$b=(New-Object Net.WebClient).DownloadData('https://raw.githubusercontent.com/v4z00/Windows-Core-DC/v0.1.17/install.ps1'); if ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($b)).Replace('-','') -ine '67d28fdb6c8ba96ecc34e6b05574eb405ae998772491d2353a9894418e4de470') { throw 'CoreDC bootstrap SHA-256 mismatch' }; & ([ScriptBlock]::Create([Text.Encoding]::UTF8.GetString($b))) -BootstrapMsi
```

Compare the displayed Stable and Staging SSH fingerprints and MSI publisher certificate SHA-256 with independently supplied values before typing `YES`. For unattended setup, append these three parameters to the command; use values confirmed through your own trusted channel:

```powershell
-StableFingerprint 'SHA256:<verified Stable key>' -StagingFingerprint 'SHA256:<verified Staging key>' -PublisherFingerprint '<verified 64-digit certificate SHA-256>'
```

The bootstrap hash is pinned in the command. The bootstrap verifies the Git tag, signed MSI receipt, MSI digest and publisher certificate before it installs without a restart and runs `CoreDC.exe setup`. On first use it creates `policy.json`, `allowed_signers`, `allowed_signers-staging` and `revoked` under `%ProgramData%\CoreDCSuite\release-trust`, with write access only for SYSTEM and Administrators. An existing policy takes precedence and is left unchanged. If trust is incomplete or invalid, setup stops. Review the example settings before enabling optional administrative jobs. For `AllSigned` environments see the appendix.

## Update modes and Ansible

- `auto stable` (default): CoreDC verifies and installs Stable updates.
- `pinned stable vX.Y.Z`: CoreDC verifies and stays on the specified release; it never downgrades.
- `controller stable`: Ansible selects the package; CoreDC does not self-install.

Use `CoreDC.exe config set MODE CHANNEL [TAG]` in the installed directory (`%ProgramFiles%\CoreDC`), or let the [Allgm `core_dc_msi` role](https://github.com/v4z00/Ansible-Allgm/tree/staging/roles/core_dc_msi) manage an existing MSI installation. The controller does not reinstall a matching product.

## Appendix: special cases

### Source bootstrap (`install.ps1` without `-BootstrapMsi`)

[Back to README](README.md)

Run [install.ps1](install.ps1) from an elevated **Windows PowerShell 5.1**
session on the intended Windows Server Core host. It installs the standalone
suite only. For Ansible-managed hosts use the [Allgm deployment](integration/core-dc.md).
The bootstrap never starts the suite, installs Windows features, modifies AD
or restarts the server.

### Establish both trust anchors

1. **Trust the bootstrap before running it.** Use an approved copy of
   `install.ps1`. For a public download, use the full approved commit and
   compare `install.ps1` against an independently authenticated SHA-256.
   The command below only downloads and checks the file; it does not run it.
2. **Trust the package before installing it.** Verify a signed release tag
   against independently provisioned release trust, or pin the package manifest
   to an independently approved SHA-256. The bootstrap hash and manifest hash
   are for different files. The manifest then binds the downloaded suite files.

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
    Write-Output $file
} catch {
    if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file -Force }
    throw
}
```

In an **AllSigned** environment, obtain the bootstrap through your approved
central signing workflow and check its publisher on the target. An unsigned
hash-verified download cannot substitute for a trusted signature. Use the
signed bootstrap with `-PrepareOnly` to stage the verified suite for central
signing, then run the signed `manuel\Install.ps1` from that protected package.
The same preparation route applies when existing settings require a specific
publisher or when you use `CORE_DC_CONFIG`. If Windows blocks script execution,
use the approved signed-copy workflow; do not change the execution policy.

### Provision Windows release trust

On the signed-tag path, use Windows OpenSSH Client with `ssh-keygen.exe`
support for `-Y` (SSH signatures). An SSH server is unnecessary. Use a
trusted Windows OpenSSH installation; if `-Y` is unavailable, update the client
before using signed tags.

Obtain the release policy, public signing keys and revocation file through an
independently authenticated channel. Check each public key with
`ssh-keygen.exe -lf .\release-key.pub -E sha256` and compare the fingerprint
against the separately confirmed value for its channel before trusting it.
GitHub's verification badge and a key downloaded alongside the package do
not establish local trust.

Provision `C:\ProgramData\CoreDCSuite\release-trust` before running the
installer. Use physical paths without symlinks, junctions or other reparse
points. Set `C:\ProgramData\CoreDCSuite`, the trust directory and its files to
an owner of `SYSTEM` or `Administrators`, with protected ACLs granting those
identities control.
On the files, directory and its ancestors, prevent other accounts from
writing, changing the ACL or replacing the trust path. Inspect existing
contents and ACLs before reusing the location.

- `policy.json` (UTF-8 without BOM) maps `CoreDC` and each channel to its minimum tag, allowed
  signers and revocation file, using file names relative to the trust directory.
- `allowed_signers` (and a separate file for Staging if enabled) contains one
  approved key per line, in the form
  `coredc-stable namespaces="git" ssh-ed25519 <public-key-base64>`.
  The installer uses the exact principal `coredc-stable` for Stable and
  `coredc-staging` for Staging, without wildcards. Use distinct approved keys.
- `revoked` must be provisioned; it may be empty when no keys are revoked.

Example policy for both channels. Choose the minimum tags and generation for
your approved environment; increment `generation` when replacing the policy:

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

The installer checks the annotated tag with OpenSSH `ssh-keygen.exe -Y verify`
in the `git` namespace against the channel rule,
including the exact tag name, CoreDC repository and target commit. A missing
or invalid signature, a revoked key or a policy mismatch prevents that tag from
authorizing installation. For Stable, select the tag without `-ManifestSha256`
to require SSH verification; a manifest pin can serve as the independent trust
anchor for Stable.

For publishers, the signed tag message is JSON with exactly these five fields.
Use the lowercase `origin` spelling shown here. Set `channel` to `staging` and
use the exact `staging/vX.Y.Z-test.N` tag in that channel:

```json
{"schema":"ansible-controller-release-v1","module":"CoreDC","origin":"https://github.com/v4z00/windows-core-dc.git","channel":"stable","tag":"v0.1.15"}
```

### Select package and target

Run the independently verified local copy (named `install.ps1` in the
examples). `main` is the Stable branch. For direct installation without a
selector or manifest pin, the bootstrap selects the newest eligible Stable tag
`vX.Y.Z` that passes verification. For a repeatable installation, select the
approved signed tag explicitly. A branch name alone does not select a signed
release. `-Version X.Y.Z` selects the same Stable tag as `-Tag vX.Y.Z`.
Direct installation with `-Tag staging/vX.Y.Z-test.N` always requires a valid
Staging signature, including during a `-WhatIf` preview of that installation.
Provision the `staging` policy rule and the approved Staging key under
`coredc-staging`; a Stable key does not satisfy this check. If you also supply
`-ManifestSha256`, the manifest hash must match in addition to the signature.
Only `-PrepareOnly` can stage a Staging package for review without verified
Staging trust. It does not install the package, and any supplied manifest pin
still has to match. Replace example tags with approved, published tags.

```powershell
# Stable: repeat without -WhatIf only after reviewing the verified preview.
.\install.ps1 -Version 0.1.15 -TargetPath 'C:\CoreDCSuite' -NoAutostart -WhatIf

# Staging: select the signed test tag explicitly.
$stagingTag = Read-Host 'Approved tag (staging/vX.Y.Z-test.N)'
.\install.ps1 -Tag $stagingTag -TargetPath 'C:\CoreDCSuite' -NoAutostart -WhatIf

# Hash-pinned commit: use a digest from an independent approval record.
$commit = Read-Host 'Approved full Commit ID (40 hex characters)'
$manifestHash = Read-Host 'Approved SHA-256 of SHA256SUMS.json (64 hex characters)'
.\install.ps1 -Commit $commit -ManifestSha256 $manifestHash -TargetPath 'C:\CoreDCSuite' -NoAutostart -WhatIf
```

- `-Branch main`, an explicitly selected `-Branch staging`, and `-Commit`
  require `-ManifestSha256` for direct installation. Without a trusted pin, use
  `-PrepareOnly` for review only: the installer warns that package trust is
  unverified. `-WhatIf` does not replace the required pin. Do not treat the
  digest printed by an unpinned run as independent approval.
- The output reports the package version, tag, commit, channel and trust
  evidence for the checks performed: the SSH signer fingerprint and/or the
  pinned manifest SHA-256. A
  preparation-only run without independent trust labels the manifest hash as
  unanchored. Branch and commit runs have no release tag or channel. CoreDC
  versions below `0.1.14` can be prepared for review but cannot be installed
  directly by the GitHub bootstrap.
- `-TargetPath` defaults to `C:\CoreDCSuite`. Use a local fixed-drive directory
  under trusted ownership (see [path checks](README.md#installer-path-checks)).
  On first installation the example becomes your initial `config\settings.json`;
  review it before launching any suite action. Existing `settings.json`,
  unlisted files and the contents of the state directory are preserved.
- `-NoAutostart` leaves HKCU Run unchanged. Otherwise the native installer
  configures the interactive Run entry for the current administrator. For the
  first run, leave autostart off until you have reviewed the settings.
- `-WhatIf` checks the package in temporary storage and skips installation.
  `-PrepareOnly` retains the package for review or signing in a
  protected directory under ProgramData and prints the suite path. The manifest,
  VERSION and resolved commit metadata are in the package root. To proceed
  offline, independently establish package trust first, then copy
  `config\settings.example.json` to `config\settings.json` if needed, review it and
  use the native installer. Remove the prepared package after use.

### Private repository access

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

### Update, verify and roll back

1. Record the current approved commit and keep a protected backup of the current
   code, private settings and relevant HKCU Run values. Close active suite
   sessions and coordinate with any separate deployment before making changes.
2. Preview the new signed tag or hash-pinned commit with `-WhatIf`, then rerun the same command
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
   inventory). Alternatively, reinstall a compatible signed tag or hash-pinned commit and compare
   both inventories for added paths. Preserve local settings and runtime state;
   use the retained `autostart-before.json` or your prior snapshot to restore
   only the managed HKCU values if needed. Verify hashes and signatures again.
   Controller rollback does not automatically restore code already deployed to Windows.

### Troubleshooting

For HTTPS errors, check DNS, proxy, certificate trust and GitHub API access;
redirects are refused. For signature errors, check OpenSSH `-Y` support, the
selected channel, policy, trust ACLs, revocations and the independently
confirmed signer fingerprint. If the manifest digest differs, stop and check
the approved digest. For path errors see the [README](README.md#installer-path-checks).
