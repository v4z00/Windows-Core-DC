"""Write the post-signing release manifest for CoreDC.msi."""

import argparse
import hashlib
import json
import re
from pathlib import Path

from build_msi import product_code, versions

SCHEMA = 'coredc-msi-release-v1'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--tag', required=True)
    parser.add_argument('--commit', required=True)
    parser.add_argument('--publisher-thumbprint', required=True)
    parser.add_argument('--msi', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    _, windows_version = versions(args.tag)
    if not re.fullmatch(r'[0-9a-f]{40}', args.commit):
        parser.error('expected the exact lowercase Git commit ID')
    if not re.fullmatch(r'[0-9a-fA-F]{40}', args.publisher_thumbprint):
        parser.error('expected the exact Windows publisher thumbprint')
    if args.msi.name != 'CoreDC.msi' or not args.msi.is_file() or args.msi.is_symlink():
        parser.error('expected a physical file named CoreDC.msi')
    with args.msi.open('rb') as signed:
        digest = hashlib.file_digest(signed, 'sha256').hexdigest()

    receipt = {
        'schema': SCHEMA,
        'tag': args.tag,
        'commit': args.commit,
        'windows_installer_version': windows_version,
        'product_code': product_code(args.tag),
        'publisher_thumbprint': args.publisher_thumbprint.upper(),
        'files': {'CoreDC.msi': digest},
    }
    with args.output.open('x', encoding='utf-8', newline='\n') as output:
        output.write(json.dumps(receipt, sort_keys=True, indent=2) + '\n')


if __name__ == '__main__':
    main()
