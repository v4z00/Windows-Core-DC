# Changelog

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
