import hashlib
import importlib.util
import json
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location('build_msi', ROOT / 'packaging/build_msi.py')
assert SPEC is not None and SPEC.loader is not None
MSI = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MSI)
VERSION = (ROOT / 'VERSION.txt').read_text(encoding='utf-8').strip()


def test_stable_and_staging_versions_have_strict_msi_order():
    tags = (f'staging/v{VERSION}-test.1', f'staging/v{VERSION}-test.254', f'v{VERSION}')
    numbers = [tuple(map(int, MSI.versions(tag)[1].split('.'))) for tag in tags]
    assert numbers[0] < numbers[1] < numbers[2]
    with pytest.raises(ValueError):
        MSI.versions(f'staging/v{VERSION}-test.255')
    with pytest.raises(ValueError):
        MSI.versions(f'v{VERSION}-test.1')
    with pytest.raises(ValueError):
        MSI.versions(f'staging/v{VERSION}')


def test_msi_version_increases_at_each_release_boundary():
    tags = (
        'staging/v0.1.15-test.5',
        'v0.1.15',
        'staging/v0.1.16-test.1',
        'v0.1.16',
        'staging/v0.2.0-test.1',
        'v0.255.255',
        'staging/v1.0.0-test.1',
    )
    versions = [MSI.release_version(tag)[1] for tag in tags]
    assert versions == sorted(set(versions))
    assert versions[0] == (0, 1, 3845)
    assert versions[3] == (0, 1, 4351)


def test_wix_authoring_preserves_the_upgrade_family_and_does_not_own_user_state(tmp_path):
    executable = tmp_path / 'CoreDC.exe'
    executable.write_bytes(b'fixture')
    payload = tmp_path / 'payload'
    payload.mkdir()
    MSI.add_payload(payload, executable)
    expected_ids = []
    namespace = {'w': MSI.WIX}
    for tag in (f'staging/v{VERSION}-test.1', f'v{VERSION}'):
        MSI.author(tmp_path, tag, MSI.versions(tag)[1])
        tree = ET.parse(tmp_path / 'CoreDC.wxs')
        product = tree.find('w:Product', namespace)
        assert product is not None
        assert product.attrib['UpgradeCode'] == str(MSI.UPGRADE_CODE).upper()
        assert product.find("w:Property[@Id='REBOOT']", namespace).attrib['Value'] == 'ReallySuppress'
        remove = product.find('w:InstallExecuteSequence/w:RemoveExistingProducts', namespace)
        assert remove is not None and remove.attrib['After'] == 'InstallInitialize' and remove.text == 'COREDC_OLDER'
        newer = product.find("w:Upgrade/w:UpgradeVersion[@Property='COREDC_NEWER']", namespace)
        assert newer is not None and newer.attrib['OnlyDetect'] == 'yes'
        assert product.find(".//w:Directory[@Id='ProgramFiles64Folder']", namespace) is not None
        assert product.find(".//w:Directory[@Id='CommonAppDataFolder']", namespace) is None
        assert product.find('w:CustomAction', namespace) is None
        files = {file.attrib['Name'] for file in product.findall('.//w:File', namespace)}
        assert {'CoreDC.exe', 'settings.example.json'} <= files
        assert 'settings.json' not in files
        expected_ids.append(product.attrib['Id'])
    assert len(set(expected_ids)) == 2


def test_externally_signed_scripts_are_complete_and_bound_to_the_source(tmp_path):
    executable = tmp_path / 'CoreDC.exe'
    executable.write_bytes(b'fixture')
    payload = tmp_path / 'payload'
    payload.mkdir()
    MSI.add_payload(payload, executable)
    archive = tmp_path / 'signed.zip'
    files = {}
    with zipfile.ZipFile(archive, 'w') as bundle:
        for relative, source in MSI.payload_sources():
            if relative.suffix.lower() not in {'.ps1', '.psm1', '.psd1'}:
                continue
            unsigned = source.read_bytes()
            signed = unsigned + b'\n# signed-byte fixture\n'
            bundle.writestr(relative.as_posix(), signed)
            files[relative.as_posix()] = {
                'source_sha256': hashlib.sha256(unsigned).hexdigest(),
                'signed_sha256': hashlib.sha256(signed).hexdigest(),
            }
    tag = f'staging/v{VERSION}-test.1'
    commit, pin = 'a' * 40, 'b' * 64
    data = {
        'schema': 'coredc-signed-scripts-v1',
        'tag': tag,
        'commit': commit,
        'publisher_certificate_sha256': pin,
        'archive_sha256': hashlib.sha256(archive.read_bytes()).hexdigest(),
        'files': files,
    }
    receipt = tmp_path / 'signed.json'
    receipt.write_text(json.dumps(data), encoding='utf-8')
    MSI.add_signed_scripts(payload, archive, receipt, tag, commit, pin)
    assert (payload / 'Verify-CoreDCPackage.ps1').read_bytes().endswith(b'# signed-byte fixture\n')
    files.pop('Setup-CoreDCTasks.ps1')
    receipt.write_text(json.dumps(data), encoding='utf-8')
    with pytest.raises(ValueError, match='every PowerShell payload file'):
        MSI.add_signed_scripts(payload, archive, receipt, tag, commit, pin)
