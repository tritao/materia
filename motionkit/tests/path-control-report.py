"""Verify complete phase coverage and aggregate runner path-control evidence.

Consumes only the current fixture format. A partial/interrupted run cannot
produce acceptance. The runtime suite owns motion checks; this checks coverage,
latency measurements and the recorded immutable native-provider identities.
"""
import argparse
import hashlib
import itertools
import json
import math
from pathlib import Path


def require(condition, message):
    if not condition:
        raise ValueError(message)


def records(text, prefix):
    return [json.loads(line[len(prefix):]) for line in text.splitlines()
            if line.startswith(prefix)]


def finite(row, name):
    value = row[name]
    require(isinstance(value, (int, float)) and not isinstance(value, bool)
            and math.isfinite(value) and value >= 0, 'Invalid measurement: ' + name)
    return value


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--stdout', type=Path, required=True)
    parser.add_argument('--run-report', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--phase', type=int, help='One phase; omitted means every tick 0..1000')
    parser.add_argument('--shaping-owners', nargs='+', default=['none', 'joint-zv'])
    parser.add_argument('--curve-config', type=Path)
    parser.add_argument('--request-offset-ms', type=int, default=0)
    parser.add_argument('--post-override-ms', type=int, default=20)
    parser.add_argument('--host-ms', type=int, default=20)
    parser.add_argument('--require-completion', action='store_true')
    args = parser.parse_args()
    require(args.phase is None or 0 <= args.phase <= 1000, 'Phase outside the owner window')
    require(len(set(args.shaping_owners)) == len(args.shaping_owners), 'Repeated shaping owner')
    require(set(args.shaping_owners) <= {'none', 'joint-zv', 'scalar-zv', 'scalar-zvd'},
            'Unknown shaping owner')
    raw = args.stdout.read_bytes()
    report = json.loads(args.run_report.read_text())
    require(report['exit'] == 0 and not report['exceptions'], 'Runtime run did not pass')
    require(report['identityUnchanged'] is True, 'Runtime artifact changed during the run')
    require(report['stdoutSha256'] == hashlib.sha256(raw).hexdigest(), 'Output hash mismatch')
    loaded = report['loadedLibraries']
    require(len(loaded) == 3 and {Path(p).name.split('.so')[0] for p in loaded} ==
            {'libmotionkit_core', 'libtrajectory_core', 'librobotkit_runtime'},
            'Actual three-provider manifest required')
    require(all(report['artifactIdentity'].get(p) == sha for p, sha in loaded.items()),
            'Actual provider does not match frozen artifact identity')
    require(any('Program path-control tests passed (' in result for result in report['results']),
            'Missing terminal assertion result')
    rows = records(raw.decode(), 'PROGRAM_PATH_CONTROL ')
    attempts = records(raw.decode(), 'PROGRAM_PATH_CONTROL_ATTEMPT ')
    phases = [args.phase] if args.phase is not None else list(range(1001))
    expected = set(itertools.product(args.shaping_owners, [False, True], phases))
    keys = [(r['shapingOwner'], r['movingOverride'], r['requestPhase']) for r in rows]
    require(len(keys) == len(set(keys)) and set(keys) == expected,
            f'Incomplete or duplicate coverage: {len(keys)} records for {len(expected)} cases')
    require(len(attempts) == len(rows), 'Missing failed-attempt diagnostic coverage')
    curve_sha = hashlib.sha256(args.curve_config.read_bytes()).hexdigest() if args.curve_config else None
    for row, attempt in zip(rows, attempts):
        require(row['independentOwner'] is True and row['ownerPeriodSeconds'] == .001,
                'Real independent 1 ms owner required')
        require(row['publicationSeconds'] == 1 and row['hostUpdateSeconds'] == args.host_ms * .001,
                'Unexpected production publication or host cadence')
        require(row['requestOffsetMs'] == args.request_offset_ms and
                row['postOverrideMs'] == args.post_override_ms, 'Request location mismatch')
        require(row['curved'] == (curve_sha is not None) and row['curveConfigSha256'] == curve_sha,
                'Curve input identity mismatch')
        require(not row['rapidRequests'] and not row['starvation'], 'Unexpected control scenario')
        require(not args.require_completion or row['completionChecked'], 'Resume completion not checked')
        for name in ['shaped', 'movingOverride', 'requestPhase', 'curved', 'requestOffsetMs',
                     'postOverrideMs', 'prefixDuringOverride', 'holdLatencySeconds',
                     'overrideLatencySeconds', 'holdPreparationSeconds',
                     'overridePreparationSeconds', 'timeToHeldSeconds']:
            require(row[name] == attempt[name], 'Attempt/result mismatch: ' + name)
        require(finite(row, 'holdLatencySeconds') <= .010 + 1e-12, 'Hold exceeds 10 ms')
        if row['movingOverride']:
            require(finite(row, 'overrideLatencySeconds') <= .050 + 1e-12, 'Override exceeds 50 ms')
        else:
            require(row['overrideLatencySeconds'] is None, 'Unexpected override measurement')
        for name in ['holdPreparationSeconds', 'overridePreparationSeconds',
                     'timeToHeldSeconds', 'brakingToHeldSeconds']:
            finite(row, name)
        require(abs(row['timeToHeldSeconds'] - row['holdLatencySeconds'] -
                    row['brakingToHeldSeconds']) < 1e-12, 'Stopping-time decomposition mismatch')
    groups = []
    for owner, override in itertools.product(args.shaping_owners, [False, True]):
        group = [r for r in rows if r['shapingOwner'] == owner and r['movingOverride'] == override]
        worst = max(group, key=lambda r: r['holdLatencySeconds'])
        groups.append(dict(shapingOwner=owner, movingOverride=override, cases=len(group),
                           worstHoldSeconds=worst['holdLatencySeconds'],
                           worstHoldPhase=worst['requestPhase'],
                           worstOverrideSeconds=max(r['overrideLatencySeconds'] for r in group) if override else None,
                           worstTimeToHeldSeconds=max(r['timeToHeldSeconds'] for r in group),
                           worstBrakingToHeldSeconds=max(r['brakingToHeldSeconds'] for r in group),
                           worstHoldPreparationSeconds=max(r['holdPreparationSeconds'] for r in group),
                           worstOverridePreparationSeconds=max(r['overridePreparationSeconds'] for r in group)))
    result = dict(accepted=True, cases=len(rows), phaseCount=len(phases),
                  curveConfigSha256=curve_sha, requestOffsetMs=args.request_offset_ms,
                  postOverrideMs=args.post_override_ms, hostUpdateMs=args.host_ms,
                  completionChecked=all(r['completionChecked'] for r in rows), groups=groups,
                  sourceStdoutSha256=report['stdoutSha256'], loadedLibraries=loaded,
                  runtimeAssertions=report['results'])
    require(not args.output.exists(), 'Refusing to overwrite existing evidence')
    args.output.write_text(json.dumps(result, indent=2) + '\n')
    print(json.dumps(result))


if __name__ == '__main__':
    main()
