# Core DC suite / Core-DC-Suite

Deploy the independent [Windows-Core-DC](https://github.com/v4z00/Windows-Core-DC)
add-on with `bin/control core-dc --limit INVENTORY_HOST --check`, then the same
command without `--check` after reviewing the plan. Explicit target selection is
required. Windows access and the shared runtime/signing setup belong to Allgm.
The play targets the inventory group `windows_domain_controllers` by default.
Set `core_dc_inventory_group` if your inventory uses a different group name.
Verify ACLs, interactive logon, Active Directory cmdlets and native Authenticode
on the intended pilot before a wider rollout.

The default autostart is a machine-wide logon task. With the built-in Administrators
SID, it runs in every interactive administrator's own session. The trigger has no
user filter and parallel sessions can each start the console. The task stores no
password. `core_dc_autostart` disables it. Existing unrelated tasks/HKCU entries are preserved.
An existing manual HKCU installation must be reviewed before enabling a second
starter. The suite is not launched by deployment itself.

Before every update or deletion of its two tasks, the role reads the owner SID from
the registered task's security descriptor. Only LocalSystem (`S-1-5-18`) and builtin
Administrators (`S-1-5-32-544`) are accepted. An unreadable owner stops the play.
`core_dc_adopt_existing_task` accepts a task without the `[CoreDC]` marker for an
update only. Review and remove a task with an untrusted owner manually. The check and
the change are separate WinRM calls, so it does not lock the task in between.

Set `core_dc_health_schedule_enabled` to run Health every hour in the background
as LocalSystem. Use `core_dc_health_start_boundary` and `core_dc_health_interval_minutes`
to choose the host-local schedule. Each check and the exit code are written to
the host's Allgm SQLite job store as `core-dc-health`. The protected health snapshot
powers the console and its read-only `h` details menu. The background schedule
defaults to hiding the separate logon health window. Each DC can read its own inbound AD replication metadata;
`Health.RequireReplicationPartners` and `Health.MaxReplicationAgeMinutes` control
missing and stale partner evidence. The probe reads AD and never initiates replication.

If the job store cannot be opened, Health still runs all checks and writes the snapshot,
then exits with 1. No job is recorded for that run.

If the snapshot or a job item cannot be written, Health exits with 1 and completes the
job as `failed`. The previous snapshot stays unchanged when its replacement fails. A
snapshot describes the AD checks only, so it can be `success` while the job reports a
store failure. If SQLite rejects the completion itself, the exit code is 1 and the run
stays open until regular cleanup. A failed history cleanup only writes a warning.

## DFSR pilot

> **WIP** — End-to-end acceptance of native DFS Replication events and their
> reporting in CoreDC, SQLite and Checkmk is pending. Die durchgängige Abnahme
> der nativen DFSR-Ereignisse in CoreDC, SQLite und Checkmk steht aus.

Set `Health.DfsrEventLookbackMinutes` to check the local DFS Replication event
log for critical and error events in that window. The valid range is 1 to
10080 minutes. The default of 0 disables the check. Checkmk receives the job
outcome. The CoreDC detail view and SQLite store the latest event ID when
the check finds an error. Event messages stay in Windows.

Add `core-dc-health` to `script_jobs_checkmk_jobs` and deploy the Allgm job check
with `ansible-playbook playbooks/scripts/checkmk_jobs.yml --limit INVENTORY_HOST`.
Give a periodic job enough
time to tolerate one missed run while still alarming on stale data. Include the
DCs in the controller's collector targets. Mail and Telegram use the ordinary
summary; the displayed worst outcome for the reporting window is one line per host
and job. Full run history stays in SQLite.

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
<details>
<summary>Catalog metadata (JSON)</summary>

```json
{
  "schema_version": 1,
  "kind": "command",
  "ref": "core-dc",
  "title": "Core-DC-Suite bereitstellen",
  "documented": true,
  "fields": [
    {
      "id": "limit",
      "label": "Zielhost",
      "description": "Expliziter Inventory-Hostname eines Domänencontrollers. Es gibt kein voreingestelltes Ziel.",
      "type": "string",
      "required": true,
      "sensitive": false,
      "binding": {
        "kind": "option",
        "name": "--limit"
      }
    },
    {
      "id": "check",
      "label": "Nur Vorschau",
      "description": "Für dieses Formular muss Ansible-Check-Mode aktiviert werden. Nach Prüfung separat im Terminal bereitstellen.",
      "type": "boolean",
      "required": true,
      "sensitive": false,
      "default": true,
      "binding": {
        "kind": "flag",
        "name": "--check"
      }
    }
  ],
  "constraints": [],
  "sources": [
    "bin/control.d/core-dc.json",
    "bin/control.d/core-dc.sh",
    "playbooks/windows/core_dc/deploy.yml",
    "playbooks/windows/core_dc/examples/core_dc.yml.example",
    "playbooks/windows/core_dc/roles/core_dc_suite/defaults/main.yml",
    "playbooks/windows/core_dc/roles/core_dc_suite/tasks/health_schedule.yml",
    "playbooks/windows/core_dc/roles/core_dc_suite/tasks/main.yml",
    "playbooks/windows/core_dc/roles/core_dc_suite/tasks/verify_task_ownership.yml"
  ],
  "source_hashes": {
    "bin/control.d/core-dc.json": "dbb8855a15746bd2e0715dc06693c56bd751fd803d2603abad05c12047381434",
    "bin/control.d/core-dc.sh": "42050d4a58c9212da3e2392e9eeffafa4435849954915e863285a6d8e3d70373",
    "playbooks/windows/core_dc/deploy.yml": "46561979f155b256789472e8c1994fbf0601ed53addcc6c20ae63836bdb80b0e",
    "playbooks/windows/core_dc/examples/core_dc.yml.example": "3921481d5f3e4c4e0965125831246ed11ec7514a501b2a3325fe594252b26932",
    "playbooks/windows/core_dc/roles/core_dc_suite/defaults/main.yml": "2cd2289bd670564281cec62cf28eca0fda02dd2a924caf819ac37511ed8cbd99",
    "playbooks/windows/core_dc/roles/core_dc_suite/tasks/health_schedule.yml": "dbfbdd14ce4234a3dc5fff94ba06bb4c7915b9737a41007f32d6f3ff6f0b81c7",
    "playbooks/windows/core_dc/roles/core_dc_suite/tasks/main.yml": "26c988580db82707c65be93af51a1d03e283b7e1a03c8e4a7f118bdb52758844",
    "playbooks/windows/core_dc/roles/core_dc_suite/tasks/verify_task_ownership.yml": "36391c19c2499155515cb621943d95ece45e40084ebf7d0e6bcbfced869c7798"
  },
  "i18n": {
    "en": {
      "title": "Deploy the Core DC suite",
      "description": "Preview deployment to an explicitly selected domain controller. Configure WinRM and any required code signing in the controller inventory first. Use the terminal for the reviewed deployment.",
      "fields": {
        "limit": {
          "label": "Target host",
          "description": "Explicit inventory hostname of a domain controller. No target is selected by default."
        },
        "check": {
          "label": "Preview only",
          "description": "Enable Ansible check mode to submit this form. After reviewing the preview, deploy separately from the terminal."
        }
      }
    },
    "de": {
      "title": "Core-DC-Suite bereitstellen",
      "description": "Bereitstellung auf einem ausdrücklich ausgewählten Domänencontroller prüfen. WinRM und gegebenenfalls die Codesignierung zuvor im Controller-Inventory einrichten. Nach Prüfung separat im Terminal bereitstellen.",
      "fields": {
        "limit": {
          "label": "Zielhost",
          "description": "Expliziter Inventory-Hostname eines Domänencontrollers. Es gibt kein voreingestelltes Ziel."
        },
        "check": {
          "label": "Nur Vorschau",
          "description": "Für dieses Formular muss Ansible-Check-Mode aktiviert werden. Nach Prüfung separat im Terminal bereitstellen."
        }
      }
    }
  }
}
```

</details>
