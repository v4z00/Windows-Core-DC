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

## Install the Stable MSI

Run this single command in **Windows PowerShell 5.1 as Administrator**. Windows OpenSSH Client with `ssh-keygen -Y verify` is required.

```powershell
$b=(New-Object Net.WebClient).DownloadData('https://raw.githubusercontent.com/v4z00/Windows-Core-DC/v0.1.17/install.ps1'); if ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($b)).Replace('-','') -ine '67d28fdb6c8ba96ecc34e6b05574eb405ae998772491d2353a9894418e4de470') { throw 'CoreDC bootstrap SHA-256 mismatch' }; & ([ScriptBlock]::Create([Text.Encoding]::UTF8.GetString($b))) -BootstrapMsi
```

[Installation guide](INSTALL.md) · [Special cases](INSTALL.md#appendix-special-cases)

## Update modes and Ansible

- `auto stable` (default): CoreDC verifies and installs Stable updates.
- `pinned stable vX.Y.Z`: CoreDC verifies and stays on the specified release; it never downgrades.
- `controller stable`: Ansible selects the package; CoreDC does not self-install.

Use `CoreDC.exe config set MODE CHANNEL [TAG]` in the installed directory (`%ProgramFiles%\CoreDC`), or let the [Allgm `core_dc_msi` role](https://github.com/v4z00/Ansible-Allgm/tree/staging/roles/core_dc_msi) manage an existing MSI installation. The controller does not reinstall a matching product.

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
