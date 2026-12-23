"""Optimise unshaped router jerk using curved motion and moving handover.

Finite search over engineering assumptions, not a global optimum or measured
rating. ZV/ZVD on path distance remain separate production-planner work.
"""
import argparse
import hashlib
import itertools
import json
import math
import os
from pathlib import Path
import subprocess
import sys
import tarfile
import time
import numpy as np
from contour_response import response as curve_response
from curved_error import load_export
from clock_admission import modal_budget
from dynamic_error import profile
from jerk_policy import planner_identity
from modal_response import response as handover_response


class PlanningRefusal(RuntimeError):
    """A candidate rejected by the unchanged production planner certificate."""


class CurveStudy:
    def __init__(self, args):
        self.args = args
        self.directory = args.output_dir
        self.directory.mkdir(parents=True, exist_ok=True)
        assumptions = json.loads(args.assumptions.read_text())
        member = f'sheet-router-freeze/dynamic/y{args.bed}/dynamic-error.json'
        with tarfile.open(args.freeze_archive) as archive:
            raw = archive.extractfile(member).read()
        self.frozen_hash = hashlib.sha256(raw).hexdigest()
        if assumptions['structureCommit'] != '33637d0f1' or assumptions['frozenMembersSha256'][member] != self.frozen_hash:
            raise ValueError('Assumptions do not match frozen bed')
        self.dynamic = json.loads(raw)
        self.clock_admission = dict(accelerationStepMPerS2=modal_budget(self.dynamic, 1e-9)['proposedStepLimitMPerS2'],
            source=f'1nm simultaneous XY step allocation; 40 frozen computed modes, frequency -15%, peak step factor 2; frozen member SHA256 {self.frozen_hash}; re-tune SR6-C')
        self.lower = tuple(min(row['axes'][axis]['finiteMoveJerkMPerS3'] for row in assumptions['sweep']) for axis in ['x', 'y'])
        self.upper = (args.drive_jerk_x, args.drive_jerk_y)
        if any(not math.isfinite(value) or value < self.lower[i] for i, value in enumerate(self.upper)):
            raise ValueError('Drive ceilings must be finite and at least the initial jerk')
        self.coarse = set(itertools.product([.85, 1., 1.15], [.005, .01, .03]))
        for path in args.seed_report:
            report = json.loads(path.read_text())
            if report['bedMm'] != args.bed or report['frozenMemberSha256'] != self.frozen_hash:
                raise ValueError('Seed scenario belongs to a different frozen bed')
            for name in ['worstContour', 'worstResidual']:
                row = report[name]
                self.coarse.add((row['frequencyScale'], row['dampingRatio']))
        self.dense = tuple(itertools.product(np.linspace(.85, 1.15, 129), [.005, .0075, .01, .015, .02, .025, .03]))
        self.native = {}; self.metrics = {}; self.handovers = {}; self.handover_metrics = {}; self.refusals = {}
        self.source = args.drive_source + '; finite-search modal reserve; computed/unmeasured; re-tune after SR6-C'
        self.baseline, _, self.baseline_manifest = load_export(args.baseline_prefix, args.baseline_manifest)
        files = ['clock_admission.py', 'curved_jerk.py', 'curved_error.py', 'contour_response.py', 'modal_response.py', 'dynamic_error.py', 'sample_contour.py']
        self.identity = dict(frozenMemberSha256=self.frozen_hash,
            assumptionsSha256=hashlib.sha256(args.assumptions.read_bytes()).hexdigest(),
            handoverPlanner=planner_identity(args.sampler),
            bytecodeSha256=hashlib.sha256(args.bytecode.read_bytes()).hexdigest(),
            studySourcesSha256={name: hashlib.sha256(Path(__file__).with_name(name).read_bytes()).hexdigest() for name in files})

        if self.baseline_manifest['identity'].get(str(args.bytecode.resolve())) != self.identity['bytecodeSha256']:
            raise ValueError('Baseline and candidates require identical sampler bytecode')

    def export(self, jerks, dt):
        key = tuple(jerks), dt
        if key in self.refusals:
            raise PlanningRefusal(self.refusals[key]['reason'])
        if key not in self.native:
            config = dict(backend='affine', entry='none', clockAdmission=self.clock_admission, shaping=dict(kind='none',frequencyHz=0,dampingRatio=0), jerkX=jerks[0], jerkY=jerks[1], jerkZ=self.args.jerk_z,
                          jerkSource=self.source, dt=dt)
            tag = hashlib.sha256(json.dumps(config, sort_keys=True).encode()).hexdigest()[:20]
            prefix = self.directory / ('candidate-' + tag)
            config_path = prefix.with_suffix('.config.json')
            config_path.write_text(json.dumps(config, indent=2))
            command = [sys.executable, str(Path(__file__).with_name('sample_contour.py')),
                       '--config', str(config_path), '--output-prefix', str(prefix),
                       '--bytecode', str(self.args.bytecode), '--native-root', str(self.args.native_root)]
            for path in self.args.library_dir:
                command += ['--library-dir', str(path)]
            result = subprocess.run(command, capture_output=True, text=True)
            if result.returncode:
                manifest_path=prefix.with_suffix('.manifest.json')
                manifest=json.loads(manifest_path.read_text()) if manifest_path.exists() else {}
                diagnostic=prefix.with_suffix('.stderr.txt').read_text()
                reasons=[line for line in diagnostic.splitlines() if line.startswith('Uncaught exception: Motion program op 0:')]
                known=any('Execution plan exceeds claimed limits: continuity' in line or
                          'path.timing.stream.step failed with MotionKit error -6' in line for line in reasons)
                if (known and manifest.get('identityUnchanged') and
                        manifest.get('actualLoadedPlannerLibraries')==self.baseline_manifest['actualLoadedPlannerLibraries'] and
                        manifest.get('identity',{}).get(str(self.args.bytecode.resolve()))==self.identity['bytecodeSha256']):
                    row=dict(jerkX=jerks[0],jerkY=jerks[1],dt=dt,reason=reasons[0],manifest=str(manifest_path))
                    self.refusals[key]=row
                    print('production-refusal',json.dumps(row),flush=True)
                    raise PlanningRefusal(reasons[0])
                raise RuntimeError(result.stdout[-2000:]+'\n'+result.stderr[-2000:])
            metadata, _, manifest = load_export(prefix, prefix.with_suffix('.manifest.json'))
            if (metadata['geometry'] != self.baseline['geometry'] or
                    metadata['blendToleranceM'] != self.baseline['blendToleranceM'] or
                    manifest['actualLoadedPlannerLibraries'] != self.baseline_manifest['actualLoadedPlannerLibraries']):
                raise ValueError('Candidate and baseline do not use the same geometry/planner')
            if hashlib.sha256(self.args.bytecode.read_bytes()).hexdigest() != self.identity['bytecodeSha256']:
                raise ValueError('Sampler bytecode changed during optimisation')
            self.native[key] = (prefix, metadata)
        prefix, metadata = self.native[key]
        rows = np.loadtxt(prefix.with_suffix('.csv'), delimiter=',', skiprows=1)
        return prefix, metadata, rows

    def rapid(self, jerk, dt):
        key = jerk, dt
        if key not in self.handovers:
            value = profile(self.args.sampler, 'affine', .3, 40/60, .6533333268, .332667991912, jerk, dt)
            if abs(value['v0']-.6533333268) > 1e-7 or abs(value['v1']-.332667991912) > 1e-7:
                raise ValueError('Moving handover changed its common boundary speeds')
            self.handovers[key] = value
        return self.handovers[key]

    def evaluate(self, jerks, sweep, dt=None):
        dt = self.args.dt if dt is None else dt
        jerks = tuple(map(float, jerks)); key = jerks, dt
        metrics = self.metrics.setdefault(key, {})
        missing = [pair for pair in sweep if pair not in metrics]
        if missing:
            prefix, metadata, rows = self.export(jerks, dt)
            rapid = self.rapid(jerks[1], dt)
            basis = self.dynamic['modalBasis']; equilibrium = self.dynamic['staticAccelerationResponseMmPerMPerS2']
            for scale, damping in missing:
                contour = curve_response(basis, equilibrium, rows, metadata['geometry'], float(scale), damping, dt)
                hkey = jerks[1], dt, scale, damping
                if hkey not in self.handover_metrics:
                    self.handover_metrics[hkey] = handover_response(basis, equilibrium, [rapid], 'none',
                        float(scale), damping, dt, self.dynamic['shaperTuningHz'])
                handover = self.handover_metrics[hkey]
                metrics[scale, damping] = dict(frequencyScale=float(scale), dampingRatio=damping,
                    contourMm=contour['peakContourErrorMm'], afterStopMm=contour['residualAfterStopMm'],
                    rapidToCutMm=handover['residualPeakAfterTransitionMm'])
        selected = [metrics[pair] for pair in sweep]
        prefix, metadata = self.native[key]
        rapid = self.rapid(jerks[1], dt)
        worst = {name: max(selected, key=lambda row: row[field]) for name, field in
                 [('worstContour', 'contourMm'), ('worstAfterStop', 'afterStopMm'), ('worstHandover', 'rapidToCutMm')]}
        return dict(jerkX=jerks[0], jerkY=jerks[1], dt=dt, cases=len(selected),
                    contourS=metadata['durationS'], handoverS=rapid['duration'],
                    screeningSumS=metadata['durationS']+rapid['duration'],
                    worstErrorMm=max(max(row[field] for field in ['contourMm', 'afterStopMm', 'rapidToCutMm']) for row in selected),
                    exportPrefix=str(prefix), **worst)

    def optimise(self):
        candidates = set()
        def visit(x, y):
            pair = float(x), float(y)
            if pair not in candidates:
                try:
                    self.evaluate(pair, self.coarse)
                except PlanningRefusal:
                    return
                candidates.add(pair)
        grids = [np.geomspace(self.lower[i], self.upper[i], self.args.points) for i in range(2)]
        for index, pair in enumerate(itertools.product(*grids)):
            visit(*pair)
            if index % 10 == 0: print('grid', index, 'candidates', len(candidates), flush=True)
        for iteration in range(4):
            passing = [self.evaluate(pair, self.coarse) for pair in candidates]
            passing = [row for row in passing if row['worstErrorMm'] <= self.args.target_mm]
            if not passing: raise ValueError('No initial sampled policy meets the design reserve')
            best = min(passing, key=lambda row: row['screeningSumS'])
            local = []
            for axis, name in enumerate(['jerkX', 'jerkY']):
                width = (self.upper[axis]/self.lower[axis])**(1/((self.args.points-1)*2**iteration))
                local.append(np.geomspace(max(self.lower[axis], best[name]/width),
                                         min(self.upper[axis], best[name]*width), 5))
            for pair in itertools.product(*local): visit(*pair)
            print('refine', iteration, best, flush=True)
        rejected = []
        while True:
            passing = [self.evaluate(pair, self.coarse) for pair in candidates if pair not in rejected]
            passing = [row for row in passing if row['worstErrorMm'] <= self.args.target_mm]
            if not passing: raise ValueError('Dense scenarios reject all sampled candidates')
            best = min(passing, key=lambda row: row['screeningSumS'])
            pair = best['jerkX'], best['jerkY']
            dense = self.evaluate(pair, self.dense)
            corners = {(dense[name]['frequencyScale'], dense[name]['dampingRatio'])
                       for name in ['worstContour', 'worstAfterStop', 'worstHandover']}
            self.coarse.update(corners)
            print('dense', dense, flush=True)
            if dense['worstErrorMm'] > self.args.target_mm:
                rejected.append(pair); continue
            try:
                half = self.evaluate(pair, sorted(corners), self.args.dt/2)
            except PlanningRefusal:
                rejected.append(pair); continue
            if half['worstErrorMm'] > self.args.target_mm:
                rejected.append(pair); continue
            return dict(dense, halfStep=half, candidates=len(candidates), denseRejected=len(rejected))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ['freeze-archive', 'assumptions', 'sampler', 'bytecode', 'native-root', 'output-dir', 'baseline-prefix', 'baseline-manifest']:
        parser.add_argument('--'+name, type=Path, required=True)
    parser.add_argument('--bed', type=int, choices=[2600,3150], required=True)
    parser.add_argument('--drive-jerk-x', type=float, required=True); parser.add_argument('--drive-jerk-y', type=float, required=True)
    parser.add_argument('--jerk-z', type=float, required=True); parser.add_argument('--drive-source', required=True)
    parser.add_argument('--library-dir', type=Path, action='append', default=[])
    parser.add_argument('--seed-report', type=Path, action='append', default=[])
    parser.add_argument('--dt', type=float, default=.00025); parser.add_argument('--target-mm', type=float, default=.04)
    parser.add_argument('--points', type=int, default=7)
    args = parser.parse_args()
    if (args.points < 3 or not 0 < args.target_mm < .05 or not math.isfinite(args.dt)
            or not 0 < args.dt <= .001 or not math.isfinite(args.jerk_z) or args.jerk_z <= 0
            or not args.drive_source.strip()):
        parser.error('Need >=3 grid points, finite positive timestep, and a reserve below 0.05 mm')
    study = CurveStudy(args); began = time.monotonic()
    current = study.evaluate(study.lower, study.dense)
    print('initial', json.dumps(current), flush=True)
    selected = study.optimise()
    if planner_identity(args.sampler) != study.identity['handoverPlanner']:
        raise ValueError('Handover planner changed during optimisation')
    result = dict(bedMm=args.bed, status='computed, unmeasured; replace after SR6-C',
        method='unshaped finite grid and local refinement; not a global optimum', targetMm=args.target_mm,
        driveCeilings=list(study.upper), driveSource=args.drive_source, identity=study.identity,
        current=current, selected=selected, productionRefusals=list(study.refusals.values()), wallS=time.monotonic()-began,
        handoverAssumption='separate 300 mm Y probe, common moving endpoint speeds; initially steady with zero elastic state',
        policiesRemaining='ZV/ZVD on path distance, combined modal-state handover and production integration')
    (args.output_dir/'report.json').write_text(json.dumps(result, indent=2))
    print('selected', json.dumps(result), flush=True)


if __name__ == '__main__':
    main()
