[🇬🇧 English](README.md) | [🇩🇪 Deutsch](README.de.md)

# Windows Core DC

[![CI](https://github.com/v4z00/Windows-Core-DC/actions/workflows/ci.yml/badge.svg)](https://github.com/v4z00/Windows-Core-DC/actions/workflows/ci.yml)

Use the signed releases for deployments. Select `staging` explicitly when testing development changes.

An interactive administration console for Windows Server Core domain controllers.
AD administration, service state and system diagnostics share one local menu.
Environment values come from an external JSON configuration. No domain, host,
credential or certificate from the original environment is distributed.
It is also an independently updated Allgm add-on. Functions are separated into
files; integrated SQL, mail, Telegram and signing logic comes from Allgm.

Released controller code is available on `main`. Validate the signed
deployment and selected tasks on a Windows domain-controller pilot before
wider rollout. [Changelog](CHANGELOG.md).

**Install Windows Core DC:** [GitHub download, verification and rollback](INSTALL.md).

**WIP pilot task** · [Verify DFS Replication events and reporting through Checkmk](integration/core-dc.md#dfsr-pilot).

## Contents

- [Architecture and prerequisites](#architecture-and-prerequisites)
- [Standalone use](#standalone-use) · [Path checks](#installer-path-checks)
- [Unlocks, recovery secrets and cleanup](#unlocks-recovery-secrets-and-cleanup)
- [Password resets and account state](#password-resets-and-account-state)
- [Allgm add-on and updates](#allgm-add-on-and-updates)
- [Installation, verification and troubleshooting](INSTALL.md)
- [Ecosystem](#ecosystem)

## Architecture and prerequisites

| Path | Purpose |
|---|---|
| [src](src/) | Suite, native installer and example configuration |
| [examples](examples/) | Private deployment variable template |
| [roles](roles/) and [deploy.yml](deploy.yml) | Ansible deployment |
| [tests](tests/) | Domain-free and structural tests |

Standalone installation requires elevated Windows PowerShell 5.1, a trusted
source, and a protected local fixed-drive target. AD actions require appropriate
domain permissions and dependencies; they are not performed by installation.
For Ansible use Kerberos and WinRM HTTPS with certificate validation, a correctly
configured inventory and an authorized single pilot target. Check mode previews
deployment, not the effects of interactive AD actions. See the
[installation guide](INSTALL.md) for bootstrap trust, network access, configuration,
verification, rollback and error handling. The GitHub default branch may be
`staging`; the bootstrap defaults to `main`.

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

The native installer manages HKCU autostart for the current user. Ansible can
enable autostart for interactive members of the administrators group and an
independent periodic health task. SQLite feeds the job summary and Checkmk.
Existing unrelated tasks and old starters are retained. Code, private
configuration and runtime data are separate; do not put production credentials,
domains, certificates or host-specific programs in this repository.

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
Controller rollback does not automatically undo code already deployed to Windows:
redeploy the selected previous version and check the private configuration backup.
Private hosting scripts remain in the local scripts project.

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

## Ecosystem

| Project | Purpose |
|---|---|
| [Ansible-Allgm](https://github.com/v4z00/Ansible-Allgm/blob/main/README.md) | Controller, inventory and signed updates |
| [Ansible-Homelab](https://github.com/v4z00/Ansible-Homelab/blob/main/README.md) | Additional infrastructure roles for the controller |
| [Ansible-TUI](https://github.com/v4z00/Ansible-TUI/blob/main/README.md) | Terminal interface, catalog and jobs |
| [Ansible-SSS](https://github.com/v4z00/Ansible-SSS/blob/main/README.md) | Secret sharing as a separate project or add-on |
| [Windows-Core-DC](README.md) | PowerShell tools for domain controllers |
| [V4Z00-Mail-Relay](https://github.com/v4z00/V4Z00-Mail-Relay/blob/main/README.md) | SMTP relay with Postfix and Compose (WIP) |
