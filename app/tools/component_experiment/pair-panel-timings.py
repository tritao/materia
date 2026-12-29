#!/usr/bin/env python3
"""Alternate prebuilt modules and report per-action frame and in-frame GC-pause percentiles."""
import argparse
import fcntl
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
launch_spec = importlib.util.spec_from_file_location('haxeon_launch', ROOT / 'tools/checks/haxeon_launch.py')
haxeon_launch = importlib.util.module_from_spec(launch_spec)
launch_spec.loader.exec_module(haxeon_launch)


def percentiles(series):
    ordered = sorted(series)
    if not ordered:
        raise RuntimeError('Cannot report percentiles without samples')
    def at(q):
        position = (len(ordered) - 1) * q
        low = int(position)
        high = min(low + 1, len(ordered) - 1)
        return ordered[low] + (ordered[high] - ordered[low]) * (position - low)
    return {'samples': len(ordered), 'medianMs': at(.5), 'p95Ms': at(.95),
            'p99Ms': at(.99), 'maxMs': ordered[-1]}


def scenario_for(action):
    if action.startswith(('cnc-', 'telemetry-step')):
        return 'component-panels'
    if action == 'selection':
        return 'selection-stress'
    return 'tab-matrix' if '->' in action else 'interaction'


def measure(plan, module, actions, scenario, env):
    with tempfile.TemporaryDirectory(prefix='haxeon-component-timing-', dir=os.environ.get('TMPDIR')) as tmp:
        capture = Path(tmp)
        with (capture / 'launch.log').open('w') as log:
            result = subprocess.run(plan.with_module(module) + [str(capture), '3', scenario],
                                    cwd=ROOT / 'app', env=env,
                                    stdout=log, stderr=subprocess.STDOUT, close_fds=True)
        if result.returncode:
            raise RuntimeError(f'{module}: exit {result.returncode}\n' + (capture / 'launch.log').read_text()[-4000:])
        frames = [json.loads(line) for line in (capture / 'frame-timeline.jsonl').read_text().splitlines() if line]
        values = {}
        for action in actions:
            rows = [frame for frame in frames if frame['action'] == action]
            if not rows:
                raise RuntimeError(f'{module}: no frames for {action}')
            if any('frameGcPauseMicros' not in frame or 'frameGcCollections' not in frame for frame in rows):
                raise RuntimeError(f'{module}: rebuild with the frame GC diagnostic fields')
            times = [frame['frameSeconds'] * 1000 for frame in rows]
            pauses = [frame['frameGcPauseMicros'] / 1000 for frame in rows]
            if any(value < 0 for value in pauses):
                raise RuntimeError(f'{module}: non-monotonic GC pause counter')
            values[action] = {**percentiles(times), 'rawFrameMs': times,
                              'frameGcPauseMs': percentiles(pauses), 'rawFrameGcPauseMs': pauses,
                              'gcCollections': sum(frame['frameGcCollections'] for frame in rows)}
        return values, json.loads((capture / 'frame-gc.json').read_text())


def acquire_measurement_locks(heavy, measurement):
    while True:
        fcntl.flock(heavy, fcntl.LOCK_EX)
        fcntl.flock(measurement, fcntl.LOCK_EX)
        root = os.statvfs('/')
        temporary = os.statvfs(os.environ.get('TMPDIR', tempfile.gettempdir()))
        if root.f_bavail * root.f_frsize >= 5 * 1024**3 and temporary.f_bavail * temporary.f_frsize >= 6 * 1024**3:
            return
        fcntl.flock(measurement, fcntl.LOCK_UN)
        fcntl.flock(heavy, fcntl.LOCK_UN)
        time.sleep(10)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('control', type=Path)
    parser.add_argument('candidate', type=Path)
    parser.add_argument('actions', nargs='+')
    parser.add_argument('--lock-dir', type=Path, required=True, help='directory containing haxeon-heavy.lock and haxeon-measure.lock')
    parser.add_argument('--pairs', type=int, default=7)
    parser.add_argument('--project', type=Path, default=ROOT / 'app/tests/performance',
                        help='the project both modules were built from, whose native libraries they load')
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    if args.pairs < 1:
        parser.error('--pairs must be positive')
    modules = {name: path.resolve(strict=True) for name, path in
               [('control', args.control), ('candidate', args.candidate)]}
    plan = haxeon_launch.launch_plan(args.project)
    env = plan.environment()
    env['MATERIA_ROOT'] = str(ROOT)
    for key in ('DISPLAY', 'WAYLAND_DISPLAY', 'MATERIA_ALLOC_CENSUS', 'MATERIA_ACTION_CENSUS',
                'MATERIA_ACTION_CENSUS_OUT'):
        env.pop(key, None)
    data = {'modules': {name: {'path': str(path), 'sha256': hashlib.sha256(path.read_bytes()).hexdigest()}
                        for name, path in modules.items()},
            'verifyRetention': env.get('HAXEON_UI_VERIFY_RETENTION'), 'pairs': [],
            'gcPauseScope': 'Sum of stop-the-world GC time inside each frame, including zero-GC frames; not a per-collection distribution. Startup/idle GC is excluded here and covered by process maxPauseMicros in gcRuns.',
            'percentiles': 'Linear interpolation; medianMs is p50. Three cycles per capture; all recorded action frames are included.'}
    groups = {}
    for action in args.actions:
        groups.setdefault(scenario_for(action), []).append(action)
    with (args.lock_dir / 'haxeon-heavy.lock').open('w') as heavy, (args.lock_dir / 'haxeon-measure.lock').open('w') as measurement:
        for index in range(args.pairs):
            acquire_measurement_locks(heavy, measurement)
            try:
                order = ['control', 'candidate'] if index % 2 == 0 else ['candidate', 'control']
                row = {'order': order, 'control': {}, 'candidate': {}, 'gcRuns': {}}
                for name in order:
                    row['gcRuns'][name] = {}
                    for scenario, actions in groups.items():
                        values, gc = measure(plan, modules[name], actions, scenario, env)
                        row[name].update(values)
                        row['gcRuns'][name][scenario] = gc
                data['pairs'].append(row)
            finally:
                fcntl.flock(measurement, fcntl.LOCK_UN)
                fcntl.flock(heavy, fcntl.LOCK_UN)
            print(f'pair {index + 1}/{args.pairs}: {order}', flush=True)
    data['summary'] = {}
    for name in modules:
        data['summary'][name] = {}
        for action in args.actions:
            rows = [pair[name][action] for pair in data['pairs']]
            data['summary'][name][action] = {
                'frameMs': percentiles([value for row in rows for value in row['rawFrameMs']]),
                'frameGcPauseMs': percentiles([value for row in rows for value in row['rawFrameGcPauseMs']]),
                'gcCollections': sum(row['gcCollections'] for row in rows),
            }
    args.output.write_text(json.dumps(data, indent=2) + '\n')


if __name__ == '__main__':
    main()
