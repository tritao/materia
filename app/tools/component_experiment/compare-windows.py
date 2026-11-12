#!/usr/bin/env python3
"""Compare exact action windows, rejecting missing actions and allocation regressions."""
import argparse
import json
from pathlib import Path


def load(path):
    rows = json.loads(path.read_text())
    result = {row['action']: row for row in rows}
    if len(result) != len(rows):
        raise ValueError(f'{path}: duplicate action')
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('control', type=Path)
    parser.add_argument('candidate', type=Path)
    args = parser.parse_args()
    control, candidate = load(args.control), load(args.candidate)
    if control.keys() != candidate.keys():
        raise ValueError(f'action mismatch: missing={sorted(control.keys() - candidate.keys())}, '
                         f'extra={sorted(candidate.keys() - control.keys())}')
    failures = []
    for action, baseline in control.items():
        trial = candidate[action]
        if baseline['scenario'] != trial['scenario'] or baseline['verifyRetention'] != trial['verifyRetention']:
            raise ValueError(f'{action}: scenario or verification setting differs')
        objects = trial['objects'] - baseline['objects']
        byte_delta = trial['bytes'] - baseline['bytes']
        print(f'{action}: {baseline["objects"]}/{baseline["bytes"]} -> '
              f'{trial["objects"]}/{trial["bytes"]} (objects {objects:+d}, bytes {byte_delta:+d})')
        if objects > 0 or byte_delta > 0:
            failures.append(action)
    if failures:
        raise SystemExit('allocation regression: ' + ', '.join(failures))


if __name__ == '__main__':
    main()
