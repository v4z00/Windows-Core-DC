[English](README.md) | [Deutsch](README.de.md)

# Windows Core DC

[![CI (staging)](https://github.com/v4z00/Windows-Core-DC/actions/workflows/ci.yml/badge.svg?branch=staging)](https://github.com/v4z00/Windows-Core-DC/actions/workflows/ci.yml?query=branch%3Astaging)

An interactive administration console for Windows Server Core domain controllers.
AD administration, service state and system diagnostics share one local menu.
Environment values come from an external JSON configuration. No domain, host,
credential or certificate from the original environment is distributed.

Released controller code is available on `main`. Validate the signed
deployment and selected tasks on a Windows domain-controller pilot before
wider rollout. [Changelog](CHANGELOG.md).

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
