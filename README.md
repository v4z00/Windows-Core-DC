[English](README.md) | [Deutsch](README.de.md)

# Windows Core DC

[![CI](https://github.com/v4z00/Windows-Core-DC/actions/workflows/ci.yml/badge.svg)](https://github.com/v4z00/Windows-Core-DC/actions/workflows/ci.yml)

`main` is the Stable branch. Deploy a signed `vX.Y.Z` Stable tag; select a
signed `staging/vX.Y.Z-test.N` tag explicitly for pilot testing.

An interactive administration console for Windows Server Core domain controllers.
AD administration, service state and system diagnostics share one local menu.
Environment values come from an external JSON configuration. No domain, host,
credential or certificate from the original environment is distributed.

Released controller code is available on `main`. Validate the signed
deployment and selected tasks on a Windows domain-controller pilot before
wider rollout. [Changelog](CHANGELOG.md).

## GitHub installer

Verify `install.ps1` independently before running it in elevated Windows
PowerShell 5.1. The installer then needs independent package trust: an SSH
release signature or an approved manifest hash. Direct installation requires
CoreDC 0.1.14 or newer.

For SSH release signatures, use Windows OpenSSH Client with `ssh-keygen.exe -Y`
and provision `C:\ProgramData\CoreDCSuite\release-trust`:

1. Use physical directories and files. Set the owner of the CoreDC and trust
   directories and the trust files to `SYSTEM` or `Administrators`. Protect
   their ACLs so other accounts cannot modify or replace them, including through
   permissions on parent directories.
2. In `policy.json` set schema `1`, a positive `generation`, and `modules.CoreDC`
   for `https://github.com/v4z00/Windows-Core-DC.git`. Each enabled channel
   (`stable` or `staging`) needs `minimum`, `allowed_signers` and `revoked`.
   Use local file names, for example `allowed_signers` for Stable,
   `allowed_signers-staging` for Staging, and `revoked` for the revocation file
   (empty if no keys are revoked).
3. Before adding a public key to a signer file, run
   `ssh-keygen.exe -lf .\release-key.pub -E sha256` and compare the fingerprint
   with one confirmed through an independent trusted channel. Signer lines use
   `coredc-stable namespaces="git" ssh-ed25519 <public-key-base64>` for Stable
   and `coredc-staging` with the separate approved Staging key for Staging.
   The Stable key does not authorize signed Staging tags.

```powershell
# Stable/default: newest eligible signed vX.Y.Z tag.
.\install.ps1 -NoAutostart -WhatIf

# Staging: replace the example with an approved, published Staging tag.
.\install.ps1 -Tag 'staging/v0.1.15-test.1' -NoAutostart -WhatIf

# Hash-based trust: use an approved commit and an independently approved digest.
$commit = Read-Host 'Approved full commit ID (40 hex characters)'
$manifestHash = Read-Host 'Approved SHA-256 of SHA256SUMS.json (64 hex characters)'
.\install.ps1 -Commit $commit -ManifestSha256 $manifestHash -NoAutostart -WhatIf
```

Direct installation with `-Tag staging/...` always requires a valid Staging
signature. If you also supply `-ManifestSha256`, both checks must pass. Only
`-PrepareOnly` can stage a Staging package for review without verified Staging
trust; it does not install. A branch or commit without a pin also requires
`-PrepareOnly` and produces a warning. See the [installation guide](INSTALL.md)
for policy examples, AllSigned and rollback.

**WIP pilot task** · [Verify DFS Replication events and reporting through Checkmk](integration/core-dc.md#dfsr-pilot).

## Standalone use

Copy `src/CoreDCSuite` into a private preparation directory. Copy
`config/settings.example.json` to **settings.json** there and review the paths,
cleanup switches and environment settings. Then run `manuel/Install.ps1 -WhatIf`
in an administrative Windows PowerShell 5.1 session. The native installer copies
only this suite and preserves an existing configuration by default; it registers
HKCU Run for the installing user unless `-NoAutostart` is supplied. It does not
alter AD or start a backup/cleanup simply by installing. The interactive menu does
contain deliberate administrative actions: review their confirmations and use an
appropriately authorized account. LAPS passwords and BitLocker recovery keys stay
on the local interactive console and are not sent to SQLite or notifications.

In an AllSigned environment, prepare signed code through the central Allgm signing
workflow before running it. `Signing.Required` can additionally pin the publisher;
no execution-policy bypass is used. Private keys never belong in this repository.
The standalone suite does not provide a second signing or notification service.

### Installer path checks

Before writing, the installer checks `Install.TargetPath` (or `-TargetPath`), its
contents, `Environment.StateRoot` and every parent directory. It stops if:

- a path contains a symlink, junction or other reparse point
- the owner is not SYSTEM, Administrators or TrustedInstaller
- another account can write to the directory or replace one of its parents

The source package must not contain links either. Missing directories are created
with access for SYSTEM and Administrators only. Existing permissions are never
changed automatically, because content in a writable directory may already have been
altered. Directories created by an earlier version below `C:\` or `C:\ProgramData`
can have inherited write access for users. Review their contents and back them up,
then correct owner and ACL, or install to a new directory.

## Unlocks, recovery secrets and cleanup

These actions need the `CoreDCSuite` event source. Each writes event 4100 before it
acts and again with the result. If the first entry fails, nothing is changed or read.

- **Unlock** accepts one exact account that is currently locked and asks for **j**.
  Protected administrator accounts can be unlocked too.
- **LAPS and BitLocker** require the exact computer name. A pattern such as `CLI*`
  only lists names. For BitLocker, select one recovery ID in full or by its first
  eight characters. The secret is read after confirmation and is never audited.
- **Cleaner** lists each directory and system action with a number. Only the numbers
  you enter run, after **j**. Files are checked again directly before deletion.
  `-WhatIf` previews all actions without prompts. Unattended runs are not supported.
  Junctions, symlinks and mounted folders are never followed. A directory that is
  itself a link is skipped. One below a linked parent is rejected and counts as an
  error, so configure the physical path. The whole path is checked before listing
  and again before each deletion.
  DISM runs with `/NoRestart`. If it returns 3010, the cleaner reports the required
  restart and leaves it to you. The exit code stays 0 and the audit result is
  `SucceededRestartRequired`. Restarts scheduled by other software are unaffected.

## Password resets and account state

The reset, disable and enable menu actions display the resolved AD account and
require an explicit **j**. They block accounts with `adminCount=1` or
direct or nested membership in Domain Admins, Enterprise Admins, Schema Admins,
Administrators or Account Operators by default. The group check uses AD security
group membership and requires a reachable global catalog. The built-in groups
are recognized by SID on localized or renamed installations.

In private `settings.json` (or `core_dc_config` with Ansible),
`Reset.ProtectedGroups` overrides the default list. Keep the listed
groups and append custom security group sAMAccountNames, distinguished names or
SIDs to extend the protection. `Reset.BlockAdminCount` defaults to
`true`. Missing settings in existing configurations use the defaults.
For password resets, enter the new password twice. The prompt to require a password
change at next sign-in defaults to yes (`Reset.ChangePasswordAtLogon`).
For a locked account, the menu offers to unlock it after the reset.

The native installer and Ansible deployment register the `CoreDCSuite`
source in the local Windows **Application** log. Rerun the applicable installer
or deployment on upgrade. Event 4100 records the actor, resolved target, UTC time,
action and result. Passwords are excluded. The menu requires an audit entry before
it changes the account and reports partial success when a reset succeeds but an
optional follow-up fails.

Run the domain-free tests with PowerShell and Pester 5.

```sh
pwsh -NoProfile -Command 'Import-Module Pester -MinimumVersion 5.0; if ((Invoke-Pester ./tests/pester -PassThru).Result -ne "Passed") { exit 1 }'
```

## Allgm add-on and updates

CoreDC is independent of the site profile and has its own source, version, SHA-256
manifest and update ownership. Use matching released checkouts of Allgm and CoreDC:

```sh
Ansible-Allgm/bin/install-controller --skip-runtime --target /path/to/controller \
  --addon /path/to/Windows-Core-DC \
  --addon-url CoreDC=https://github.com/v4z00/Windows-Core-DC.git
```

For an existing controller, use the installer's `--update` preview, then its exact
`--update --apply PLAN_SHA256` acknowledgement. Include every already installed
add-on in that invocation. The controller records `# addon=CoreDC` and a separate
CoreDC row in its private `versions.txt`. Subsequent
`bin/control update-check --remote --staging` previews the module through its own
HTTPS source. Normal `--remote` uses `main`.
The existing checker supplies conflict detection, backup and controller rollback.
[Allgm add-on lifecycle](https://github.com/v4z00/Ansible-Allgm/blob/main/EXTENDING.md).

After configuring WinRM, the shared library and optional central signing, set
private variables as in [the example](examples/core_dc.yml.example), then use
`bin/control core-dc --limit HOST --check`. The actual deployment is a separate
call without `--check`. No host is contacted by installing controller code.
[Deployment and host rollback](integration/core-dc.md).

Ansible deployment enables a configurable administrative-logon task by default.
It runs the menu in the signed-in administrator's session; it does not open a UI
as SYSTEM. Unrelated tasks and old HKCU entries are preserved. Review an existing
manual starter before enabling an additional one. Code releases and private state
are separate. Automatic GPO links are outside this repository.
