#!/usr/bin/env python3
"""Check the signed tag binding shared by Allgm and the Windows verifier."""

import argparse
import json
import re
import sys

from build_msi import release_version


def validate(raw, tag):
    release_version(tag)
    if len(raw) > 16 * 1024:
        raise ValueError('Release tag exceeds 16 KiB')
    header, separator, body = raw.partition(b'\n\n')
    message, armor, _signature = body.partition(b'-----BEGIN SSH SIGNATURE-----\n')
    pattern = (
        rb'object [a-f0-9]{40}\ntype commit\ntag '
        + re.escape(tag.encode('ascii'))
        + rb'\ntagger [^<>\r\n\x00]+ <[^<>\r\n\x00]*> -?[0-9]+ [+-][0-9]{4}'
    )
    if not separator or not re.fullmatch(pattern, header) or not armor or not message.endswith(b'\n'):
        raise ValueError('Expected an SSH-signed annotated release tag with the exact ref name')
    expected = {
        'schema': 'ansible-controller-release-v1',
        'module': 'CoreDC',
        'origin': 'https://github.com/v4z00/windows-core-dc.git',
        'channel': 'staging' if tag.startswith('staging/') else 'stable',
        'tag': tag,
    }
    # Preserve pairs so duplicate keys cannot disappear during JSON decoding.
    # The Windows verifier requires literal field names and values.
    pairs = json.loads(message.decode('ascii'), object_pairs_hook=list)
    if (
        b'\\' in message
        or not isinstance(pairs, list)
        or len(pairs) != len(expected)
        or not all(isinstance(pair, tuple) for pair in pairs)
        or dict(pairs) != expected
    ):
        raise ValueError('Expected the five exact CoreDC release metadata fields')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('tag')
    args = parser.parse_args()
    try:
        validate(sys.stdin.buffer.read(16 * 1024 + 1), args.tag)
    except ValueError as error:
        parser.exit(1, f'{args.tag}: invalid release tag metadata ({error})\n')


if __name__ == '__main__':
    main()
