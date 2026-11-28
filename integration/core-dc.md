# Core DC suite / Core-DC-Suite

Deploy the independent [Windows-Core-DC](https://github.com/v4z00/Windows-Core-DC)
add-on with `bin/control core-dc --limit INVENTORY_HOST --check`, then the same
command without `--check` after reviewing the plan. Explicit target selection is
required. Windows access and the shared runtime/signing setup belong to Allgm.
The play targets the inventory group `windows_domain_controllers` by default.
Set `core_dc_inventory_group` if your inventory uses a different group name.
The preview still needs a real Windows pilot; check mode does not prove ACLs,
interactive logon, Active Directory cmdlets or native Authenticode.

The default autostart is a task for an interactive administrative logon, using the
Administrators SID rather than a localized group name. No password is stored by
that task and it does not run an interactive menu as SYSTEM. `core_dc_autostart`
disables this suite's task. Existing unrelated tasks/HKCU entries are preserved.
An existing manual HKCU installation must be reviewed before enabling a second
starter. The suite is not launched by deployment itself.

Set `core_dc_config` in local group/host variables. The neutral schema is at
`playbooks/windows/core_dc/src/CoreDCSuite/config/settings.example.json`.
Configuration and state are separate from immutable code releases. Old releases
remain on the host; the controller update checker rolls back controller source,
not automatically the host's task or local configuration. Redeploy the selected
previous source and restore the private configuration backup for a host rollback.
No AD passwords, LAPS values or BitLocker keys enter the result database.

The `CoreDC` module is independently registered with `# addon=CoreDC` in local
`versions.txt`. Its source, version, SHA-256 ownership and update backup stay
separate from Allgm and from a site profile. Use the normal add-on installation
and update workflow described in Allgm's EXTENDING guide. Until a stable main
release exists, use explicitly selected staging checkouts for development.

Deutsch: Eigene Updatequelle und SHA-Liste; keine privaten Hostprogramme oder
Zertifikate im Paket. Autostart ist schaltbar. Verknuepfungen von GPOs bleiben
manuell. Die Installation ist noch kein auf Windows bestaetigter Betrieb.
