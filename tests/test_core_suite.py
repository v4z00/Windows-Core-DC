"""Portable structure and mocked AD checks; native Windows pilot remains required."""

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
