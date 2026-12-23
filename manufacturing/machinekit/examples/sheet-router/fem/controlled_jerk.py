"""Search router jerk against complete nominal and operator-control histories.

All motion comes from the ordinary compiler sampler. This finite parameter
search is conditional on computed, unmeasured modes; it is not a global optimum.
Run through the shared heavy-job guard. No compiler or native build is started.
"""
import argparse
import copy
import hashlib
import json
import math
import os
from pathlib import Path
import subprocess
import sys
import tarfile

from clock_admission import modal_budget
from curved_error import load_export, producer_identity


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def slug(value):
    return format(value, '.12g').replace('.', 'p').replace('-', 'm')


class Study:
    def __init__(self, args):
        self.args = args
        self.root = Path(__file__).resolve().parents[5]
        self.output = args.output_dir.resolve()
        self.output.mkdir(parents=True, exist_ok=False)
        self.base = json.loads(args.base_config.read_text())
        if self.base['backend'] != 'affine' or self.base['entry'] != 'rapid-x' or self.base.get('control') is not None:
            raise ValueError('A nominal affine configuration with carried rapid entry is required')
        self.assumptions = json.loads(args.assumptions.read_text())
        member = f'sheet-router-freeze/dynamic/y{args.bed}/dynamic-error.json'
        with tarfile.open(args.freeze_archive) as archive:
            raw = archive.extractfile(member).read()
        self.frozen_hash = hashlib.sha256(raw).hexdigest()
        if (self.assumptions['structureCommit'] != '33637d0f1' or
                self.assumptions['frozenMembersSha256'][member] != self.frozen_hash):
            raise ValueError('Assumptions do not match the frozen bed')
        budget = modal_budget(json.loads(raw), 1e-9)
        if self.base['clockAdmission']['accelerationStepMPerS2'] > budget['proposedStepLimitMPerS2']:
            raise ValueError('Configuration exceeds its frozen modal clock-step allocation')
        self.ceilings = [min(row['axes'][axis]['motor']['jerkMPerS3']
                             for row in self.assumptions['sweep']) for axis in ['x', 'y']]
        if any(not math.isfinite(x) or x <= 0 for x in self.ceilings):
            raise ValueError('Positive finite assumed drive ceilings required')
        sources = ['controlled_jerk.py', 'clock_admission.py', 'sample_contour.py',
                   'curved_error.py', 'contour_response.py', 'modal_response.py']
        self.identity = dict(frozenMemberSha256=self.frozen_hash,
                             assumptionsSha256=digest(args.assumptions),
                             baseConfigSha256=digest(args.base_config),
                             bytecodeSha256=digest(args.bytecode),
                             sourceSha256={name: digest(Path(__file__).with_name(name)) for name in sources},
                             bedMm=args.bed, targetMm=args.target_mm,
                             scales=args.scales, priorityControl=args.priority_control,
                             requestSeconds=args.request_seconds, feedRatio=args.feed_ratio,
                             dwellSeconds=args.dwell_seconds, dt=self.base['dt'])
        libraries = {path.resolve() for name in ['libmotionkit_core.so', 'libtrajectory_core.so']
                     for pattern in [name+'*', '*/'+name+'*']
                     for path in args.native_root.glob(pattern) if path.is_file()}
        if len(libraries) != 2:
            raise ValueError('One immutable MotionKit and Trajectory provider required')
        self.identity['nativeLibraries'] = {str(path): digest(path) for path in sorted(libraries)}
        identity_path = self.output / 'inputs.json'
        identity_path.write_text(json.dumps(self.identity, indent=2))
        self.producer = None
        self.results = []
        reference = copy.deepcopy(self.base)
        reference['backend'] = 'toppra'
        reference['shaping'] = dict(kind='none', frequencyHz=0, dampingRatio=0)
        self.reference = self.export(reference, 'informational-toppra')

    def command(self, values, label):
        if digest(self.args.bytecode) != self.identity['bytecodeSha256']:
            raise ValueError('Sampler bytecode changed during the study')
        for name, sha in self.identity['sourceSha256'].items():
            if digest(Path(__file__).with_name(name)) != sha:
                raise ValueError('Study/physics source changed during the study')
        for path, sha in self.identity['nativeLibraries'].items():
            if digest(Path(path)) != sha:
                raise ValueError('Native provider changed during the study')
        env = dict(os.environ, OPENBLAS_NUM_THREADS='1', OMP_NUM_THREADS='1')
        result = subprocess.run([sys.executable, *map(str, values)], cwd=self.root,
                                env=env, capture_output=True, text=True)
        (self.output / (label + '.stdout.txt')).write_text(result.stdout)
        (self.output / (label + '.stderr.txt')).write_text(result.stderr)
        if result.returncode:
            # A generation refusal needs diagnosis; do not silently remove a
            # requested control from the acceptance set by trying a lower J.
            raise RuntimeError(f'{label} refused; inspect saved diagnostics:\n{result.stderr[-2500:]}')

    def export(self, config, label):
        disk = os.statvfs('/')
        if disk.f_bavail * disk.f_frsize < 4 * 1024**3:
            raise RuntimeError('Root disk below 4 GiB; stop exports')
        prefix = self.output / label
        config_path = prefix.with_suffix('.config.json')
        config_path.write_text(json.dumps(config, indent=2))
        command = [Path(__file__).with_name('sample_contour.py'), '--config', config_path,
                   '--output-prefix', prefix, '--bytecode', self.args.bytecode,
                   '--native-root', self.args.native_root]
        for path in self.args.library_dir:
            command += ['--library-dir', path]
        self.command(command, label + '-export')
        metadata, _, manifest = load_export(prefix, prefix.with_suffix('.manifest.json'))
        identity = producer_identity(manifest)
        if self.producer is None:
            self.producer = identity
        elif identity != self.producer:
            raise ValueError('Sampler/native producer changed during the study')
        if self.results and metadata['geometry'] != self.results[0]['geometry']:
            raise ValueError('Candidate changed authored geometry')
        return prefix, metadata

    def analyse(self, prefix, label, baseline=None, corners=None):
        output = self.output / (label + '-response.json')
        command = [Path(__file__).with_name('curved_error.py'), '--freeze-archive', self.args.freeze_archive,
                   '--assumptions', self.args.assumptions, '--bed', self.args.bed,
                   '--trajectory-prefix', prefix, '--planner-manifest', prefix.with_suffix('.manifest.json'),
                   '--dt', self.base['dt'] / (2 if corners is not None else 1), '--output', output]
        if baseline is not None:
            command += ['--baseline-prefix', baseline, '--baseline-manifest', baseline.with_suffix('.manifest.json')]
        if corners is not None:
            command += ['--corners-from', corners]
        self.command(command, label + '-analysis')
        report = json.loads(output.read_text())
        if report['frozenMemberSha256'] != self.frozen_hash or (corners is None and report['caseCount'] != 903):
            raise ValueError('Incomplete or mismatched modal screen')
        values = dict(contourMm=report['worstContour']['peakContourErrorMm'],
                      handoverMm=report['worstHandover']['movingHandoverPeakMm'],
                      residualMm=report['worstResidual']['residualAfterStopMm'])
        return dict(report=str(output), worstMm=max(values.values()), **values)

    def candidate(self, scale):
        config = copy.deepcopy(self.base)
        for axis in ['X', 'Y']:
            config['jerk' + axis] *= scale
        if any(config['jerk' + axis] > self.ceilings[i] for i, axis in enumerate(['X', 'Y'])):
            raise ValueError('Candidate exceeds the assumed per-drive jerk ceiling')
        config['jerkSource'] += f'; combined-history finite search scale={scale}; computed/unmeasured; re-tune SR6-C'
        label = 'scale-' + slug(scale)
        nominal, meta = self.export(config, label + '-nominal')
        if meta['geometry'] != self.reference[1]['geometry'] or not meta['jerkCertified']:
            raise ValueError('Candidate needs the same geometry and a jerk certificate')
        row = dict(scale=scale, jerkX=config['jerkX'], jerkY=config['jerkY'],
                   geometry=meta['geometry'], nominalCycleS=meta['durationS'],
                   addedS=meta['durationS']-self.reference[1]['durationS'],
                   planningCpuS=meta['planningCpuS'], planningWallS=meta['planningWallS'],
                   planningPeakRssKiB=meta['planningPeakRssKiB'], cpuClock=meta['cpuClock'],
                   cases=[], accepted=False)
        controls = [(action, seconds) for seconds in self.args.request_seconds
                    for action in ['override', 'hold-resume']]
        if self.args.priority_control is not None:
            action, seconds = self.args.priority_control.split(':')
            priority = (action, float(seconds))
            if priority not in controls:
                raise ValueError('Priority control must belong to the requested control set')
            controls.remove(priority)
            controls.insert(0, priority)
        # One counterexample rejects a candidate. Every accepted candidate
        # still needs nominal motion and every control, then all half-step audits.
        cases = controls + [('nominal', 0)]
        for action, seconds in cases:
            trial = copy.deepcopy(config)
            case_label = label + '-' + action + '-' + slug(seconds)
            row['activeCase'] = case_label
            (self.output / 'active-candidate.json').write_text(json.dumps(row, indent=2))
            if action == 'nominal':
                prefix, metadata = nominal, meta
            else:
                trial['control'] = dict(action=action, atSeconds=seconds, feedRatio=self.args.feed_ratio,
                                        dwellSeconds=self.args.dwell_seconds if action == 'hold-resume' else 0)
                prefix, metadata = self.export(trial, case_label)
            dense = self.analyse(prefix, case_label, self.reference[0] if action == 'nominal' else nominal)
            case = dict(action=action, atSeconds=seconds, cycleS=metadata['durationS'], dense=dense,
                        preparationWallS=metadata['controlPreparationWallS'],
                        preparationStages=metadata['controlStages'])
            row['cases'].append(case)
            (self.output / 'active-candidate.json').write_text(json.dumps(row, indent=2))
            if dense['worstMm'] > self.args.target_mm:
                break
            trial['dt'] /= 2
            half_prefix, _ = self.export(trial, case_label + '-half')
            case['half'] = self.analyse(half_prefix, case_label + '-half', corners=Path(dense['report']))
            (self.output / 'active-candidate.json').write_text(json.dumps(row, indent=2))
            if case['half']['worstMm'] > self.args.target_mm:
                break
        else:
            row['accepted'] = True
        row['activeCase'] = None
        row['worstMm'] = max(part['worstMm'] for case in row['cases']
                             for part in [case['dense'], *([case['half']] if 'half' in case else [])])
        row['addedMsPerMove'] = row['addedS'] * 1000 / (len(meta['geometry']) + (meta['entryDistanceM'] > 0))
        self.results.append(row)
        selected = min((r for r in self.results if r['accepted']),
                       key=lambda r: r['nominalCycleS'], default=None)
        report = dict(status='Finite search; computed/unmeasured; re-tune SR6-C',
                      targetMm=self.args.target_mm, acceptanceBudgetMm=.05,
                      driveCeilingsMPerS3=dict(zip(['x', 'y'], self.ceilings)), identity=self.identity,
                      producer=self.producer, informationalToppraS=self.reference[1]['durationS'],
                      referenceIgnoresJerk=True, candidates=self.results, selected=selected)
        (self.output / 'comparison.json').write_text(json.dumps(report, indent=2))
        print(json.dumps({key: row[key] for key in ['scale', 'nominalCycleS', 'worstMm',
                                                  'accepted', 'addedMsPerMove']}), flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ['freeze-archive', 'assumptions', 'base-config', 'bytecode', 'native-root', 'output-dir']:
        parser.add_argument('--' + name, type=Path, required=True)
    parser.add_argument('--bed', type=int, choices=[2600, 3150], required=True)
    parser.add_argument('--library-dir', type=Path, action='append', default=[])
    parser.add_argument('--scales', type=float, nargs='+', required=True)
    parser.add_argument('--target-mm', type=float, default=.04)
    parser.add_argument('--request-seconds', type=float, nargs='+', default=[1.5, 3.])
    parser.add_argument('--feed-ratio', type=float, default=.75)
    parser.add_argument('--dwell-seconds', type=float, default=.05)
    parser.add_argument('--priority-control', help='Evaluate this existing action:seconds first')
    args = parser.parse_args()
    if (not 0 < args.target_mm <= .05 or not math.isfinite(args.feed_ratio) or args.feed_ratio <= 0 or
            not math.isfinite(args.dwell_seconds) or args.dwell_seconds < 0 or
            any(not math.isfinite(x) or x <= 0 for x in args.scales + args.request_seconds)):
        parser.error('Finite positive scales/times/feed, target <=0.05 mm and nonnegative dwell required')
    for name in ['freeze_archive', 'assumptions', 'base_config', 'bytecode', 'native_root']:
        setattr(args, name, getattr(args, name).resolve(strict=True))
    args.library_dir = [path.resolve(strict=True) for path in args.library_dir]
    study = Study(args)
    for scale in args.scales:
        study.candidate(scale)


if __name__ == '__main__':
    main()
