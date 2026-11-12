#!/usr/bin/env python3
"""Alternate prebuilt modules and extract per-action frame-time medians."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import statistics
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]


def measure(module, actions, env):
    with tempfile.TemporaryDirectory(prefix='haxeon-component-timing-', dir=os.environ.get('TMPDIR')) as tmp:
        capture = Path(tmp)
        with (capture / 'launch.log').open('w') as log:
            result = subprocess.run([str(ROOT / 'haxeon/scripts/hl'), str(module), str(capture), '3',
                                     'component-panels'], cwd=ROOT / 'app', env=env,
                                    stdout=log, stderr=subprocess.STDOUT)
        if result.returncode:
            raise RuntimeError(f'{module}: exit {result.returncode}\n' + (capture / 'launch.log').read_text()[-4000:])
        frames = [json.loads(line) for line in (capture / 'frame-timeline.jsonl').read_text().splitlines() if line]
        values = {}
        for action in actions:
            series = [frame['frameSeconds'] * 1000 for frame in frames if frame['action'] == action]
            if not series:
                raise RuntimeError(f'{module}: no frames for {action}')
            values[action] = {'samples': len(series), 'medianMs': statistics.median(series)}
        return values


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('control', type=Path)
    parser.add_argument('candidate', type=Path)
    parser.add_argument('actions', nargs='+')
    parser.add_argument('--lock-dir', type=Path, required=True, help='directory containing haxeon-heavy.lock and haxeon-measure.lock')
    parser.add_argument('--pairs', type=int, default=7)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    if args.pairs < 1:
        parser.error('--pairs must be positive')
    modules = {name: path.resolve(strict=True) for name, path in
               [('control', args.control), ('candidate', args.candidate)]}
    native = sorted({str(p.parent) for p in (ROOT / 'app/build/host/native').rglob('*.so')})
    env = os.environ.copy()
    env.update(MATERIA_INSTALL_ROOT=str(ROOT), LD_LIBRARY_PATH=os.pathsep.join(
        [str(ROOT / 'haxeon/out'), *native, env.get('LD_LIBRARY_PATH', '')]))
    for key in ('DISPLAY', 'WAYLAND_DISPLAY', 'MATERIA_ALLOC_CENSUS', 'MATERIA_ACTION_CENSUS',
                'MATERIA_ACTION_CENSUS_OUT'):
        env.pop(key, None)
    data = {'modules': {name: {'path': str(path), 'sha256': hashlib.sha256(path.read_bytes()).hexdigest()}
                        for name, path in modules.items()},
            'verifyRetention': env.get('HAXEON_UI_VERIFY_RETENTION'), 'pairs': []}
    with (args.lock_dir / 'haxeon-heavy.lock').open('w') as heavy, (args.lock_dir / 'haxeon-measure.lock').open('w') as measurement:
        fcntl.flock(heavy, fcntl.LOCK_EX)
        fcntl.flock(measurement, fcntl.LOCK_EX)
        for index in range(args.pairs):
            order = ['control', 'candidate'] if index % 2 == 0 else ['candidate', 'control']
            row = {'order': order}
            for name in order:
                row[name] = measure(modules[name], args.actions, env)
            data['pairs'].append(row)
            print(f'pair {index + 1}/{args.pairs}: {order}', flush=True)
    args.output.write_text(json.dumps(data, indent=2) + '\n')


if __name__ == '__main__':
    main()
