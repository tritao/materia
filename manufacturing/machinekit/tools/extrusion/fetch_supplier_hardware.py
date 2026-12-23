#!/usr/bin/env python3
"""Fetch and checksum pinned supplier hardware CAD/drawings into ignored build data."""
import argparse
import hashlib
import json
import pathlib
import urllib.request
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[4]


def checked(data, expected, label):
    if hashlib.sha256(data).hexdigest() != expected:
        raise ValueError('Supplier source checksum mismatch: ' + label)
    return data


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--download', action='store_true')
    options = parser.parse_args()
    cache = ROOT / 'build/extrusion-supplier-research'
    cache.mkdir(parents=True, exist_ok=True)
    manifest = json.loads((ROOT / 'manufacturing/machinekit/tools/extrusion/supplier-hardware.json').read_text())
    for row in manifest['hardware']:
        archive = cache / (row['cacheName'] + '.zip')
        drawing = cache / (row['cacheName'] + '.pdf')
        assets = [(archive, row['cadUrl'], row['zipSha256'])]
        if row.get('drawingUrl'):
            assets.append((drawing, row['drawingUrl'], row['drawingSha256']))
        for path, url, digest in assets:
            if options.download and not path.exists():
                data = checked(urllib.request.urlopen(url, timeout=30).read(), digest, url)
                path.write_bytes(data)
            checked(path.read_bytes(), digest, str(path))
        with zipfile.ZipFile(archive) as source:
            step = checked(source.read(row['stepFile']), row['stepSha256'], row['stepFile'])
        (cache / (row['cacheName'] + '.stp')).write_bytes(step)
        # Import validation uses the same pinned digest, but source geometry remains external.
        native = (ROOT / 'manufacturing/machinekit/haxe/src/machinekit/extrusion/SupplierHardware.hx').read_text()
        if row['stepSha256'] not in native or row['cadUrl'] not in native:
            raise ValueError('Native verification constants disagree with the source manifest')
        print(row['id'], 'CAD archive and STEP hashes verified' + ('; drawing verified' if row.get('drawingUrl') else '; no drawing listed'))


if __name__ == '__main__':
    main()
