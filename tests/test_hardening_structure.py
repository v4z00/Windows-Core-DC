"""Check guard ordering in sources without running PowerShell or Ansible."""

from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
SUITE = ROOT / 'src/CoreDCSuite'
FUNCTIONS = SUITE / 'lib/functions'
TASKS = ROOT / 'roles/core_dc_suite/tasks'


def read(path):
    return path.read_text(encoding='utf-8-sig')


class HardeningStructure(unittest.TestCase):
    def test_owner_check_directly_precedes_every_task_mutation(self):
        mutations = 0
        for path in TASKS.glob('*.yml'):
            tasks = re.split(r'(?m)^- name: ', read(path))[1:]
            for index, task in enumerate(tasks):
                if 'win_scheduled_task:' not in task:
                    continue
                mutations += 1
                self.assertGreater(index, 0, path.name)
                guard = tasks[index - 1]
                self.assertIn('include_tasks: verify_task_ownership.yml', guard)
                self.assertNotRegex(guard, r'(?m)^  (when|ignore_errors|failed_when):')
                name = re.search(r'(?m)^    name: (.+)$', task).group(1)
                self.assertIn('core_dc_guard_task_name: ' + name, guard)
        self.assertEqual(mutations, 2)

    def test_owner_check_runs_in_check_mode_and_cannot_be_ignored(self):
        source = read(TASKS / 'verify_task_ownership.yml')
        self.assertIn('SupportsShouldProcess', source)
        self.assertIn('Assert-CoreTaskOwnership -Name $Name', source)
        self.assertNotRegex(source, r'(?m)^  (when|ignore_errors|failed_when):')

    def test_adoption_never_permits_deletion(self):
        self.assertIn(
            'core_dc_guard_adopt: "{{ core_dc_adopt_existing_task and core_dc_health_schedule_enabled }}"',
            read(TASKS / 'health_schedule.yml'),
        )

    def test_installer_checks_paths_before_any_write(self):
        source = read(SUITE / 'manuel/Install.ps1')
        writes = [
            'Install-WindowsFeature',
            'Register-CoreADAuditSource',
            'Initialize-CoreProtectedDirectory',
            'Set-Content',
            'Copy-Item',
        ]
        first_write = min(source.index(value) for value in writes)
        for guard in (
            'Assert-CoreNoReparsePoint -Path $source',
            'Assert-CoreSafeTree -Path $target',
            'Assert-CoreSafeTree -Path $stateRoot',
        ):
            self.assertLess(source.index(guard), first_write)
        self.assertLess(source.index('Assert-CoreSafeTree -Path $target'), source.index('Get-Content'))
        self.assertNotIn('New-Item -ItemType Directory', source)

    def test_sensitive_actions_audit_before_acting(self):
        for name, action in (
            ('Invoke-CoreADAccountAction.ps1', 'Unlock-ADAccount @account'),
            ('Invoke-CoreADSecretRead.ps1', 'Get-LapsADPassword'),
            ('Invoke-CoreADSecretRead.ps1', "-Properties 'msFVE-RecoveryPassword'"),
            ('Invoke-CoreCleanup.ps1', 'Remove-Item'),
            ('Invoke-CoreCleanup.ps1', 'Start-Process'),
            ('Invoke-CoreCleanup.ps1', 'Optimize-Volume'),
        ):
            with self.subTest(name=name, action=action):
                source = read(FUNCTIONS / name)
                self.assertLess(source.index("-Result 'Confirmed'"), source.index(action))
        self.assertNotIn('msFVE-RecoveryPassword', read(FUNCTIONS / 'Select-CoreBitLockerRecovery.ps1'))
        self.assertNotIn('Remove-Item', read(SUITE / 'Sys-Clean.ps1'))

    def test_non_ascii_sources_have_a_bom_for_windows_powershell(self):
        for path in SUITE.rglob('*.ps1'):
            data = path.read_bytes()
            self.assertTrue(data.isascii() or data.startswith(b'\xef\xbb\xbf'), path.name)


if __name__ == '__main__':
    unittest.main()
