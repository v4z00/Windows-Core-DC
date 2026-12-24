"""Portable structure and mocked AD checks; native Windows pilot remains required."""

import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
PWSH = os.environ.get('PWSH') or shutil.which('pwsh')


class Core(unittest.TestCase):
    def test_controller_command_has_safe_bilingual_catalog_metadata(self):
        addon = json.loads((ROOT / 'controller-addon.json').read_text(encoding='utf-8'))
        registry_path = 'integration/core-dc.json'
        command = json.loads((ROOT / registry_path).read_text(encoding='utf-8'))['commands'][0]
        document_path = 'integration/core-dc.md'
        document = (ROOT / document_path).read_text(encoding='utf-8')
        _, start, block = document.partition('```json\n')
        block, end, rest = block.partition('\n```')
        self.assertTrue(start and end, 'A command needs a JSON catalog contract')
        self.assertNotIn('```json', rest)
        metadata = json.loads(block)
        self.assertEqual(addon['exports'][document_path], f'descriptions/commands/{command["name"]}.md')
        self.assertEqual(
            (metadata['schema_version'], metadata['kind'], metadata['ref']), (1, 'command', command['name'])
        )
        self.assertIs(metadata['documented'], True)

        limit, check = metadata['fields']
        self.assertEqual(
            (limit['id'], limit['type'], limit['binding']),
            ('limit', 'string', {'kind': 'option', 'name': '--limit'}),
        )
        self.assertIs(limit['required'], True)
        self.assertNotIn('default', limit)
        self.assertEqual(
            (check['id'], check['type'], check['binding']),
            ('check', 'boolean', {'kind': 'flag', 'name': '--check'}),
        )
        self.assertIs(check['required'], True)
        self.assertIs(check['default'], True)
        for field in (limit, check):
            self.assertIs(field['sensitive'], False)
        self.assertEqual(metadata['title'], metadata['i18n']['de']['title'])
        for lang in ('de', 'en'):
            translation = metadata['i18n'][lang]
            self.assertTrue(translation['title'])
            self.assertTrue(translation['description'])
            for field in ('limit', 'check'):
                self.assertTrue(translation['fields'][field]['label'])
                self.assertTrue(translation['fields'][field]['description'])

        exports = {target: source for source, target in addon['exports'].items()}
        self.assertIn('roles/core_dc_msi/tasks/main.yml', command['requires'])
        self.assertNotIn(f'{addon["mount_prefix"]}/deploy.yml', command['requires'])
        self.assertCountEqual(metadata['sources'], [addon['exports'][registry_path], command['handler']])
        self.assertCountEqual(metadata['sources'], metadata['source_hashes'])
        for installed_path, expected in metadata['source_hashes'].items():
            with self.subTest(source=installed_path):
                repo_path = exports.get(installed_path, installed_path.removeprefix(addon['mount_prefix'] + '/'))
                self.assertEqual(hashlib.sha256((ROOT / repo_path).read_bytes()).hexdigest(), expected)

    def test_controller_command_routes_only_exact_targets_to_msi(self):
        cases = (
            (('--limit', 'dc-a,dc-b', '--check'), 'dc-a\ndc-b', True, 0),
            (('--limit', 'dc-a'), 'dc-a', True, 0),
            (('--limit', 'dc-a,dc-b'), 'dc-a', True, 2),
            (('--limit', 'dc-a'), 'dc-a\ndc-b', True, 2),
            (('--limit', 'dc-a', '--limit', 'dc-b'), 'dc-b', True, 2),
            (('--limit', 'dc-*'), 'dc-a', True, 2),
            (('--limit', 'dc-a', '-e', 'change_settings=true'), 'dc-a', True, 2),
            (('--limit',), '', True, 2),
            (('--check',), '', True, 2),
            (('--limit', 'dc-a'), 'dc-a', False, 1),
        )
        for args, hosts, site_exists, expected in cases:
            with self.subTest(args=args, hosts=hosts, site_exists=site_exists), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                site = root / '.local/core-dc-msi'
                playbook = site / 'manage-dcs.yml'
                if site_exists:
                    site.mkdir(parents=True)
                    playbook.touch()
                helpers = root / 'lib/control/helpers.sh'
                helpers.parent.mkdir(parents=True)
                helpers.write_text(
                    'selected_playbook_hosts() { LC_ALL=C sort -u; }\n'
                    'ansible-playbook() {\n'
                    '    printf "%s\\n" "$@" > "$CONTROL_PROJECT_ROOT/preflight"\n'
                    '    printf "%s\\n" "$TEST_HOSTS"\n'
                    '}\n'
                    'run_playbook_logged() {\n'
                    '    printf "%s\\n" "$ANSIBLE_ROLES_PATH" "$@" > "$CONTROL_PROJECT_ROOT/call"\n'
                    '}\n',
                    encoding='utf-8',
                )
                result = subprocess.run(
                    ['bash', str(ROOT / 'integration/core-dc.sh'), *args],
                    env=dict(os.environ, CONTROL_PROJECT_ROOT=tmp, TEST_HOSTS=hosts),
                    capture_output=True,
                    text=True,
                )
                self.assertEqual(result.returncode, expected, result.stderr)
                call = root / 'call'
                if expected:
                    self.assertFalse(call.exists())
                else:
                    play_args = [str(playbook), '--limit', args[1], '--forks', '1', *args[2:]]
                    self.assertEqual((root / 'preflight').read_text().splitlines(), play_args + ['--list-hosts'])
                    self.assertEqual(
                        call.read_text().splitlines(),
                        [f'{site / "roles"}:{root / "roles"}', 'core-dc', *play_args],
                    )

    def test_addon_is_independent_and_contains_no_private_configuration(self):
        meta = json.loads((ROOT / 'controller-addon.json').read_text())
        self.assertEqual(meta['name'], 'CoreDC')
        self.assertEqual(meta['replaces'], [])
        self.assertEqual(meta['mount_prefix'], 'playbooks/windows/core_dc')
        self.assertFalse((ROOT / 'src/CoreDCSuite/config/settings.json').exists())
        for path in (ROOT / 'src').rglob('*.ps1'):
            source = path.read_text(encoding='utf-8-sig')
            self.assertNotIn('ExecutionPolicy Bypass', source)
            self.assertNotIn('BEGIN SIGNATURE BLOCK', source)

    @unittest.skipUnless(PWSH, 'Portable PowerShell runtime required')
    def test_all_powershell_sources_parse(self):
        script = r'''param([string]$Root)
$bad=@();Get-ChildItem -LiteralPath $Root -Recurse -Filter *.ps1|ForEach-Object {
    $t=$null;$e=$null
    $null=[Management.Automation.Language.Parser]::ParseFile($_.FullName,[ref]$t,[ref]$e);$bad+=@($e)}
if ($bad.Count) {$bad|Out-String|Write-Error;exit 1}
'''
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'parse.ps1'
            path.write_text(script)
            result = subprocess.run(
                [PWSH, '-NoProfile', '-NonInteractive', '-File', str(path), '-Root', str(ROOT / 'src')],
                capture_output=True,
                text=True,
            )
            self.assertEqual(result.returncode, 0, result.stderr)

    @unittest.skipUnless(PWSH, 'Portable PowerShell runtime required')
    def test_structured_health_failure_and_incomplete_evidence(self):
        for mode in (
            'healthy',
            'replication-failure',
            'replication-recovered',
            'replication-partner-failure',
            'empty-replication',
            'stale-replication',
            'dns-failure',
            'dfsr-healthy',
            'dfsr-error',
            'dfsr-disabled',
            'dfsr-unavailable',
            'job-healthy',
            'job-dns-failure',
            'job-open-failure',
            'job-start-failure',
            'job-item-failure',
            'job-completion-failure',
            'job-history-failure',
            'job-pause-failure',
            'job-store-failure',
            'directory-failure-job',
            'snapshot-failure-job',
        ):
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as tmp:
                result = subprocess.run(
                    [
                        PWSH,
                        '-NoProfile',
                        '-NonInteractive',
                        '-File',
                        str(ROOT / 'tests/health_fixture.ps1'),
                        '-Suite',
                        str(ROOT / 'src/CoreDCSuite'),
                        '-Directory',
                        tmp,
                        '-Mode',
                        mode,
                    ],
                    capture_output=True,
                    text=True,
                    timeout=30,
                )
                self.assertEqual(result.returncode, 0, result.stderr + result.stdout)


if __name__ == '__main__':
    unittest.main()
