"""Author and build the CoreDC machine-wide MSI using wixl."""

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
import uuid
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
UPGRADE_CODE = uuid.UUID('c82957f7-8182-4e16-acc6-7a8ef4ec25b3')
WIX = 'http://schemas.microsoft.com/wix/2006/wi'
TAG = re.compile(r'(?:staging/)?v(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-test\.([1-9]\d*))?\Z')
PACKAGE_TIMESTAMP = 946684800  # 2000-01-01 UTC, representable in CAB's DOS timestamp
SUMMARY_TIMESTAMP = b'2000/01/01 00:00:00'


def element(parent, name, **attributes):
    return ET.SubElement(parent, f'{{{WIX}}}{name}', attributes)


def release_version(tag):
    """Return the semantic version and the three numerically ordered MSI fields."""
    match = TAG.fullmatch(tag)
    if not match or tag.startswith('staging/') != (match[4] is not None):
        raise ValueError('Expected vX.Y.Z or staging/vX.Y.Z-test.N')
    major, minor, patch = (int(match[i]) for i in range(1, 4))
    stage = int(match[4]) if match[4] else 255
    if max(major, minor, patch) > 255 or (match[4] and stage > 254):
        raise ValueError('Version does not fit the MSI version scheme')
    return f'{major}.{minor}.{patch}', (major, minor, patch * 256 + stage)


def versions(tag):
    semantic, product_version = release_version(tag)
    if (ROOT / 'VERSION.txt').read_text(encoding='utf-8').strip() != semantic:
        raise ValueError('Tag version does not match VERSION.txt')
    return semantic, '.'.join(map(str, product_version))


def identity(name):
    return str(uuid.uuid5(UPGRADE_CODE, name)).upper()


def product_code(tag):
    return '{' + identity(f'product/{tag}') + '}'


def payload_sources():
    yield Path('Verify-CoreDCPackage.ps1'), ROOT / 'install.ps1'
    yield Path('Setup-CoreDCTasks.ps1'), ROOT / 'cli/Setup-CoreDCTasks.ps1'
    suite = ROOT / 'src/CoreDCSuite'
    for source in sorted(suite.rglob('*')):
        relative = source.relative_to(suite)
        if source.is_symlink():
            raise ValueError(f'Symlink in suite: {relative}')
        if not source.is_file():
            continue
        is_script = source.suffix.lower() in {'.ps1', '.psm1', '.psd1'}
        if not is_script and relative.as_posix() != 'config/settings.example.json':
            raise ValueError(f'Review the MSI payload inclusion for {relative}')
        yield Path('suite') / relative, source


def add_payload(payload, executable):
    shutil.copyfile(executable, payload / 'CoreDC.exe')
    for relative, source in payload_sources():
        target = payload / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, target)


def add_signed_scripts(payload, archive, receipt, tag, commit, publisher_pin):
    with receipt.open(encoding='utf-8') as receipt_file:
        manifest = json.load(receipt_file)
    if (
        manifest.get('schema') != 'coredc-signed-scripts-v1'
        or manifest.get('tag') != tag
        or manifest.get('commit') != commit
        or manifest.get('publisher_certificate_sha256') != publisher_pin
        or not re.fullmatch(r'[0-9a-f]{40}', commit)
        or not re.fullmatch(r'[0-9a-f]{64}', publisher_pin)
    ):
        raise ValueError('The signed-script receipt does not match the release identity and expected publisher')
    with archive.open('rb') as signed_archive:
        if hashlib.file_digest(signed_archive, 'sha256').hexdigest() != manifest.get('archive_sha256'):
            raise ValueError('Signed script archive SHA-256 mismatch')
    expected = {
        path.as_posix(): source
        for path, source in payload_sources()
        if path.suffix.lower() in {'.ps1', '.psm1', '.psd1'}
    }
    files = manifest.get('files')
    if not isinstance(files, dict) or set(files) != set(expected):
        raise ValueError('The receipt must cover every PowerShell payload file exactly once')
    with zipfile.ZipFile(archive) as signed:
        members = [member for member in signed.infolist() if not member.is_dir()]
        if sorted(member.filename for member in members) != sorted(expected):
            raise ValueError('Unexpected, duplicate or missing signed script')
        for member in members:
            relative = member.filename
            if member.file_size > 1024 * 1024:
                raise ValueError(f'Signed script exceeds the size limit: {relative}')
            record = files[relative]
            if hashlib.sha256(expected[relative].read_bytes()).hexdigest() != record['source_sha256']:
                raise ValueError(f'Signed script source does not match the release checkout: {relative}')
            data = signed.read(member)
            if hashlib.sha256(data).hexdigest() != record['signed_sha256']:
                raise ValueError(f'Signed script SHA-256 mismatch: {relative}')
            (payload / relative).write_bytes(data)


def author(stage, tag, msi_version):
    payload = stage / 'payload'
    files = sorted(path.relative_to(payload) for path in payload.rglob('*') if path.is_file())
    fingerprint = hashlib.sha256()
    for relative in files:
        fingerprint.update(relative.as_posix().encode() + b'\0')
        fingerprint.update(hashlib.sha256((payload / relative).read_bytes()).digest())

    ET.register_namespace('', WIX)
    wix = ET.Element(f'{{{WIX}}}Wix')
    product = element(
        wix,
        'Product',
        Id=product_code(tag).strip('{}'),
        Name='CoreDC',
        Language='1033',
        Version=msi_version,
        Manufacturer='CoreDC',
        UpgradeCode=str(UPGRADE_CODE).upper(),
    )
    package_id = identity(f'package/{tag}/{fingerprint.hexdigest()}')
    element(
        product,
        'Package',
        Id=package_id,
        InstallerVersion='500',
        Compressed='yes',
        InstallScope='perMachine',
    )
    upgrade = element(product, 'Upgrade', Id=str(UPGRADE_CODE).upper())
    element(upgrade, 'UpgradeVersion', Property='COREDC_OLDER', Maximum=msi_version, IncludeMaximum='no')
    element(
        upgrade,
        'UpgradeVersion',
        Property='COREDC_NEWER',
        Minimum=msi_version,
        IncludeMinimum='yes',
        OnlyDetect='yes',
    )
    element(product, 'Condition', Message='A newer CoreDC is already installed.').text = 'Installed OR NOT COREDC_NEWER'
    sequence = element(product, 'InstallExecuteSequence')
    element(sequence, 'RemoveExistingProducts', After='InstallInitialize').text = 'COREDC_OLDER'
    element(product, 'Media', Id='1', Cabinet='CoreDC.cab', EmbedCab='yes')
    element(product, 'Property', Id='REBOOT', Value='ReallySuppress')

    target = element(product, 'Directory', Id='TARGETDIR', Name='SourceDir')
    program = element(target, 'Directory', Id='ProgramFiles64Folder')
    install = element(program, 'Directory', Id='INSTALLFOLDER', Name='CoreDC')
    directories = {Path('.'): install}
    feature = element(product, 'Feature', Id='CoreDC', Title='CoreDC', Level='1')

    def directory(relative):
        if relative not in directories:
            owner = directory(relative.parent)
            identifier = 'dir_' + identity(f'directory/{relative.as_posix().lower()}').replace('-', '')
            directories[relative] = element(owner, 'Directory', Id=identifier, Name=relative.name)
        return directories[relative]

    for relative in files:
        portable = relative.as_posix()
        identifier = identity(f'component/{portable.lower()}')
        component_id = 'cmp_' + identifier.replace('-', '')
        component = element(directory(relative.parent), 'Component', Id=component_id, Guid=identifier, Win64='yes')
        element(
            component,
            'File',
            Id='file_' + identifier.replace('-', ''),
            KeyPath='yes',
            Name=relative.name,
            Source=f'payload/{portable}',
        )
        element(feature, 'ComponentRef', Id=component_id)
    ET.ElementTree(wix).write(stage / 'CoreDC.wxs', encoding='utf-8', xml_declaration=True)
    return package_id


def normalize_summary(stage, msiinfo, msibuild, package_id, environment):
    summary = subprocess.check_output(  # noqa: S603
        [msiinfo, 'export', 'CoreDC.msi', '_SummaryInformation'], cwd=stage, env=environment
    )
    expected = {b'9': ('{' + package_id + '}').encode('ascii'), b'12': SUMMARY_TIMESTAMP, b'13': SUMMARY_TIMESTAMP}
    lines = summary.splitlines()
    seen = set()
    for index in range(3, len(lines)):
        property_id, _, _ = lines[index].partition(b'\t')
        if property_id in expected:
            lines[index] = property_id + b'\t' + expected[property_id]
            seen.add(property_id)
    if seen != set(expected):
        raise ValueError('Missing PackageCode or timestamp in the MSI Summary Information')
    (stage / 'summary.idt').write_bytes(b'\r\n'.join(lines) + b'\r\n')
    subprocess.run(  # noqa: S603
        [msibuild, 'CoreDC.msi', '-i', 'summary.idt'], cwd=stage, env=environment, check=True
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--tag', required=True)
    parser.add_argument('--exe', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--signed-scripts', type=Path)
    parser.add_argument('--signed-scripts-receipt', type=Path, help='Previously SSH-verified script signing receipt')
    parser.add_argument('--commit')
    parser.add_argument('--publisher-pin')
    args = parser.parse_args()
    signed_options = (args.signed_scripts, args.signed_scripts_receipt, args.commit, args.publisher_pin)
    if any(signed_options) and not all(signed_options):
        parser.error('A signed-script build requires the archive, verified receipt, commit and publisher pin')
    _, msi_version = versions(args.tag)
    executable = args.exe.resolve(strict=True)
    if executable.name.lower() != 'coredc.exe' or not executable.is_file():
        parser.error('--exe must name the built CoreDC.exe')
    output = args.output.resolve()
    if output.exists():
        parser.error('--output already exists')
    wixl, msiinfo, msibuild = (shutil.which(name) for name in ('wixl', 'msiinfo', 'msibuild'))
    if not all((wixl, msiinfo, msibuild)):
        parser.error('wixl and msitools must be installed on the build host')
    environment = {**os.environ, 'TZ': 'UTC', 'LC_ALL': 'C.UTF-8'}
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as temp:
        stage = Path(temp)
        payload = stage / 'payload'
        payload.mkdir()
        add_payload(payload, executable)
        if all(signed_options):
            add_signed_scripts(payload, *signed_options[:2], args.tag, args.commit, args.publisher_pin)
        metadata = {'tag': args.tag, 'msi_version': msi_version, 'product_code': product_code(args.tag)}
        (payload / 'package.json').write_text(json.dumps(metadata, sort_keys=True) + '\n', encoding='utf-8')
        package_id = author(stage, args.tag, msi_version)
        for file in payload.rglob('*'):
            if file.is_file():
                os.utime(file, (PACKAGE_TIMESTAMP, PACKAGE_TIMESTAMP))
        # The executable comes from the build environment; all arguments are fixed.
        subprocess.run(  # noqa: S603
            [str(Path(wixl).resolve(strict=True)), '-a', 'x64', '-o', 'CoreDC.msi', 'CoreDC.wxs'],
            cwd=stage,
            env=environment,
            check=True,
        )
        normalize_summary(stage, msiinfo, msibuild, package_id, environment)
        (stage / 'CoreDC.msi').rename(output)
    print(output)


if __name__ == '__main__':
    main()
