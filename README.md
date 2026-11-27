[English](README.md) | [Deutsch](README.de.md)

# Windows Core DC

An interactive administration console for Windows Server Core domain controllers.
The suite brings AD administration, service status and system diagnostics into one
local console. Environment values come from an external configuration.

This repository is being prepared from an existing private suite. The initial scaffold
is a development checkpoint, not an installed or validated release. Work happens on
`staging`; no production rollout is implied by a source commit.

Deployment will include a configurable administrative-logon autostart. Interactive
menus run in the signed-in administrator's session. Background jobs and system tasks
remain separate. Signatures, SQLite reporting and notification transports use the
shared Ansible-Allgm library rather than a second implementation.

Private configuration, credentials and signing certificates/keys do not belong here.
The original source export remains in its private archive. GPO links remain manual;
this repository does not distribute policies to OUs.
