"""Use real Ansible templating to check included-role path boundaries."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

try:
    import yaml
except ImportError:
    yaml = None
ROOT = Path(__file__).resolve().parents[1]


class RoleContext(unittest.TestCase):
    @unittest.skipUnless(yaml, 'Controller PyYAML dependency required')
    def test_signer_receives_the_suite_source_not_its_own_role_path(self):
        binary = Path(sys.executable).with_name('ansible-playbook')
        if not binary.exists():
            self.skipTest('Ansible controller runtime required')
        with tempfile.TemporaryDirectory() as temporary:
            lab = Path(temporary).resolve()
            for name in ['core_dc_suite', 'windows_code_signing']:
                (lab / 'roles' / name / 'tasks').mkdir(parents=True)
            core = lab / 'roles/core_dc_suite'
            (core / 'defaults').mkdir()
            (core / 'defaults/main.yml').write_text((ROOT / 'roles/core_dc_suite/defaults/main.yml').read_text())
            tasks = yaml.safe_load((ROOT / 'roles/core_dc_suite/tasks/main.yml').read_text())
            selected = []
            for task in tasks:
                if task['name'] in (
                    'Resolve the suite source before entering another role',
                    'Sign the suite with the shared Allgm signing workflow',
                ):
                    selected.append({k: v for k, v in task.items() if k != 'when'})
            self.assertEqual(len(selected), 2)
            (core / 'tasks/main.yml').write_text(yaml.safe_dump(selected))
            checks = [{'ansible.builtin.assert': {'that': 'windows_signing_source_path == expected_source'}}]
            (lab / 'roles/windows_code_signing/tasks/bundle.yml').write_text(yaml.safe_dump(checks))
            for override in (None, str(lab / 'private-reviewed-source')):
                variables = {'expected_source': override or str(core / '../../src/CoreDCSuite')}
                if override:
                    variables['core_dc_source_root'] = override
                play = [
                    {
                        'hosts': 'localhost',
                        'connection': 'local',
                        'gather_facts': False,
                        'vars': variables,
                        'roles': ['core_dc_suite'],
                    }
                ]
                path = lab / 'test.yml'
                path.write_text(yaml.safe_dump(play))
                result = subprocess.run(
                    [str(binary), '-i', 'localhost,', str(path)],
                    capture_output=True,
                    text=True,
                    env={**os.environ, 'ANSIBLE_LOCAL_TEMP': str(lab / 'tmp')},
                    timeout=30,
                )
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == '__main__':
    unittest.main()
