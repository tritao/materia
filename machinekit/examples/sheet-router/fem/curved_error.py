"""Screen a compiler-exported router contour against the frozen modal model.

Computed, unmeasured modes and engineering drive assumptions; replace after
SR6-C. A sampled uncertainty sweep is not a continuous robustness certificate.
"""
import argparse
import hashlib
import itertools
import json
from pathlib import Path
import tarfile
import time
import numpy as np
from contour_response import response


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def producer_identity(manifest):
    """Content identities stay comparable across immutable local snapshot paths."""
    code = sorted(sha for path, sha in manifest['identity'].items() if path.endswith('.hl'))
    libraries = {Path(path).name.split('.so')[0]: sha
                 for path, sha in manifest['actualLoadedPlannerLibraries'].items()}
    if len(code) != 1 or len(libraries) != 2 or set(libraries) != {'libmotionkit_core', 'libtrajectory_core'}:
        raise ValueError('One sampler and both distinct native planner producers required')
    return dict(bytecode=code[0], libraries=libraries)


def load_export(prefix, manifest_path):
    metadata_path, samples_path = prefix.with_suffix('.json'), prefix.with_suffix('.csv')
    metadata = json.loads(metadata_path.read_text())
    manifest = json.loads(manifest_path.read_text())
    if manifest['exit'] != 0 or not manifest['identityUnchanged'] or len(manifest['actualLoadedPlannerLibraries']) != 2:
        raise ValueError('Successful immutable planner manifest required')
    producer_identity(manifest)
    for path in [metadata_path, samples_path]:
        if manifest['outputSha256'][path.name] != digest(path):
            raise ValueError('Export does not match its planner manifest')
    if metadata['units'] != 'metres-seconds' or metadata['arcs'] < 1 or metadata['blends'] < 1:
        raise ValueError('SI contour with arcs and accepted blends required')
    if type(metadata['planningPeakRssKiB']) is not int or metadata['planningPeakRssKiB']<=0:
        raise ValueError('Compilation process peak RSS is required')
    admission = metadata['config']['clockAdmission']
    if (not np.isfinite(admission['accelerationStepMPerS2']) or admission['accelerationStepMPerS2'] <= 0 or
            not isinstance(admission['source'], str) or not admission['source'].strip()):
        raise ValueError('Explicit positive clock acceleration allocation and provenance required')
    shaping=metadata['config']['shaping']
    if (set(shaping)!={'kind','frequencyHz','dampingRatio'} or shaping['kind'] not in ('none','zv','zvd') or
            not np.isfinite(shaping['frequencyHz']) or not np.isfinite(shaping['dampingRatio']) or
            (shaping['kind']=='none' and (shaping['frequencyHz']!=0 or shaping['dampingRatio']!=0)) or
            (shaping['kind']!='none' and (metadata['config']['backend']!='affine' or shaping['frequencyHz']<=0 or
                                        not 0<=shaping['dampingRatio']<1))):
        raise ValueError('Explicit valid distance shaping policy required')
    bounded = metadata['config']['backend'] == 'affine'
    if metadata['jerkCertified'] != bounded:
        raise ValueError('Inconsistent jerk claim')
    for certificate in metadata['certificates']:
        checks = {check['kind']: check for check in certificate['checks']}
        required = [1, 2, 3, 4] if bounded else [1, 2]
        if any(checks[k]['status'] != 1 for k in required) or any(check['status'] == 2 for check in checks.values()):
            raise ValueError('Export has missing or failed continuous claims')
    if not metadata['certificates'] or metadata['plans'] != len(metadata['certificates']):
        raise ValueError('Certificate required for every plan')
    if metadata.get('control') is not None:
        joined = metadata.get('controlCertificate')
        if (not isinstance(joined, list) or not joined or
                type(metadata.get('controlPlans')) is not int or metadata['controlPlans'] <= 0):
            raise ValueError('Controlled export requires its joined continuous certificate')
        checks = {check['kind']: check for check in joined}
        if (any(k not in checks or checks[k]['status'] != 1 for k in [1, 2, 3, 4]) or
                any(check['status'] == 2 for check in joined)):
            raise ValueError('Controlled export has missing or failed continuous claims')
    with samples_path.open() as stream:
        if stream.readline().strip() != 't,x,y,vx,vy,ax,ay,jx,jy':
            raise ValueError('Unexpected contour sample columns')
    rows = np.loadtxt(samples_path, delimiter=',', skiprows=1)
    if abs(rows[-1, 0] - metadata['durationS']) > 1e-9:
        raise ValueError('Sample duration differs from certified plans')
    return metadata, rows, manifest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--trajectory-prefix', type=Path, required=True)
    parser.add_argument('--planner-manifest', type=Path, required=True)
    parser.add_argument('--freeze-archive', type=Path, required=True)
    parser.add_argument('--assumptions', type=Path, required=True)
    parser.add_argument('--bed', type=int, choices=[2600, 3150], required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--dt', type=float, default=.00025)
    parser.add_argument('--frequency-points', type=int, default=129)
    parser.add_argument('--corners-from', type=Path, help='Audit the governing cases of this report at a finer timestep')
    parser.add_argument('--baseline-prefix', type=Path)
    parser.add_argument('--baseline-manifest', type=Path)
    args = parser.parse_args()
    if not np.isfinite(args.dt) or args.dt <= 0 or args.frequency_points < 3:
        parser.error('Positive timestep and at least three frequency samples required')
    metadata, rows, manifest = load_export(args.trajectory_prefix, args.planner_manifest)
    if metadata['config']['dt'] > args.dt * (1 + 1e-12):
        parser.error('Native samples are too coarse for this timestep audit')
    member = f'sheet-router-freeze/dynamic/y{args.bed}/dynamic-error.json'
    with tarfile.open(args.freeze_archive) as archive:
        raw = archive.extractfile(member).read()
    assumptions = json.loads(args.assumptions.read_text())
    frozen_hash = hashlib.sha256(raw).hexdigest()
    if assumptions['structureCommit'] != '33637d0f1' or assumptions['frozenMembersSha256'][member] != frozen_hash:
        parser.error('Assumptions and frozen bed do not match')
    dynamic = json.loads(raw)
    entry=metadata['config']['entry']
    process_start=metadata['processStartTimeS']
    handover_window=0.
    if entry not in ('none','rapid-x') or entry=='none' and process_start!=0:
        parser.error('Explicit valid entry and process start required')
    if entry=='rapid-x':
        steady=(np.abs(rows[:,3]-20/60)<=1e-6) & (np.max(np.abs(rows[:,4:7]),axis=1)<=1e-6)
        next_excitation=np.flatnonzero((rows[:,0]>=process_start+metadata['config']['dt']) & ~steady)
        if metadata['entryDistanceM']!=.3 or not len(next_excitation):
            parser.error('Moving handover needs a 300 mm entry and a bounded steady cutting interval')
        steady_end=rows[next_excitation[0]-1,0]
        handover_window=float(steady_end-process_start)
        if handover_window<.1:
            parser.error('Moving handover needs at least 0.1 s steady cutting before the next excitation')
    sweep = list(itertools.product(np.linspace(.85, 1.15, args.frequency_points), [.005, .0075, .01, .015, .02, .025, .03]))
    if args.corners_from:
        previous = json.loads(args.corners_from.read_text())
        keys = ['backend', 'entry', 'shaping', 'clockAdmission', 'jerkX', 'jerkY', 'jerkZ', 'jerkSource']
        if (producer_identity(previous['plannerIdentity']) != producer_identity(manifest) or
                previous['frozenMemberSha256'] != frozen_hash or previous['metadata']['geometry'] != metadata['geometry'] or
                previous['metadata'].get('control') != metadata.get('control') or
                any(previous['metadata']['config'][k] != metadata['config'][k] for k in keys)):
            parser.error('Timestep audit must retain the same physical inputs')
        sweep = sorted({(previous[key]['frequencyScale'], previous[key]['dampingRatio'])
                        for key in (['worstContour','worstResidual','worstHandover'] if entry=='rapid-x' else ['worstContour','worstResidual'])})
    baseline = None
    baseline_identity = None
    if bool(args.baseline_prefix) != bool(args.baseline_manifest):
        parser.error('Baseline prefix and manifest must be supplied together')
    if args.baseline_prefix:
        baseline, _, baseline_identity = load_export(args.baseline_prefix, args.baseline_manifest)
        if producer_identity(manifest) != producer_identity(baseline_identity):
            parser.error('Cycle comparison must retain the same sampler and planner libraries')
        if baseline['geometry'] != metadata['geometry'] or baseline['blendToleranceM'] != metadata['blendToleranceM'] or baseline['config']['entry']!=entry:
            parser.error('Cycle comparison must use identical authored geometry and blend allowance')
    results = []
    began = time.monotonic()
    for index, (scale, damping) in enumerate(sweep):
        results.append(response(dynamic['modalBasis'], dynamic['staticAccelerationResponseMmPerMPerS2'],
                                rows, metadata['geometry'], float(scale), damping, args.dt,
                                jerk_bounded=metadata['jerkCertified'],process_start=process_start,handover_window=handover_window))
        if index % 100 == 0:
            print(f'case {index}/{len(sweep)}: {time.monotonic()-began:.2f} s', flush=True)
    inputs = [args.trajectory_prefix.with_suffix('.csv'), args.trajectory_prefix.with_suffix('.json'),
              args.planner_manifest, args.assumptions, Path(__file__), Path(__file__).with_name('contour_response.py'),
              Path(__file__).with_name('modal_response.py')]
    if baseline:
        inputs.extend([args.baseline_prefix.with_suffix('.json'), args.baseline_prefix.with_suffix('.csv'), args.baseline_manifest])
    report = dict(bedMm=args.bed, structureCommit='33637d0f1',
                  status='computed, unmeasured; replace after SR6-C', frozenMemberSha256=frozen_hash,
                  inputsSha256={str(path): digest(path) for path in inputs}, plannerIdentity=manifest,
                  metadata=metadata, caseCount=len(results),
                  worstContour=max(results, key=lambda r: r['peakContourErrorMm']),
                  worstResidual=max(results, key=lambda r: r['residualAfterStopMm']), cases=results,
                  rapidToCutResidual='carried modal history through 300 mm rapid entry; peak over entire first steady cut interval before next acceleration' if entry=='rapid-x' else 'not evaluated without rapid entry',
                  wallS=time.monotonic()-began)
    if entry=='rapid-x':
        report['worstHandover']=max(results,key=lambda r:r['movingHandoverPeakMm'])
    if baseline:
        report['baselineDurationS'] = baseline['durationS']
        report['baselineBackend'] = baseline['config']['backend']
        report['baselinePlannerIdentity'] = baseline_identity
        report['addedMotionTimeS'] = metadata['durationS'] - baseline['durationS']
        report['addedContourTimeS'] = (metadata['durationS']-process_start)-(baseline['durationS']-baseline['processStartTimeS'])
        report['authoredPrimitiveCount'] = len(metadata['geometry']) + (1 if entry=='rapid-x' else 0)
        report['addedTimePerAuthoredPrimitiveMs'] = report['addedMotionTimeS'] * 1000 / report['authoredPrimitiveCount']
    args.output.write_text(json.dumps(report, indent=2))
    print(json.dumps({k: report[k] for k in ['bedMm', 'caseCount', 'worstContour', 'worstResidual', 'wallS']}))


if __name__ == '__main__':
    main()
