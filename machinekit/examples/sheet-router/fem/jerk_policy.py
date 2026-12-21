"""Optimise conditional router jerk on the existing straight-edge error screen.

Computed/unmeasured FEM modes and assumed drives only; re-tune after SR6-C.
This is a finite grid search with local refinement, not a global optimality
claim or J6 curved-path acceptance. Shaping tails are charged at every stop.
"""
import argparse
import hashlib
import itertools
import json
import math
from pathlib import Path
import subprocess
import tarfile
import time
import numpy as np
from dynamic_error import profile
from modal_response import response


def planner_identity(sampler):
    """Hash the actual Linux runtime dependencies, not just the sampler launcher.

    ldd resolves with the same environment inherited by profile(). In particular,
    replacing libmotionkit_core beside an unchanged sampler invalidates reuse.
    """
    sampler = sampler.resolve(strict=True)
    resolved = subprocess.run(['ldd', str(sampler)], check=True, capture_output=True, text=True)
    libraries = {}
    for line in resolved.stdout.splitlines():
        if '=> not found' in line:
            raise ValueError(f'Unresolved sampler library: {line.strip()}')
        candidate = line.split('=>', 1)[-1].strip().split(' (', 1)[0]
        if candidate.startswith('/'):
            path = Path(candidate).resolve(strict=True)
            libraries[str(path)] = hashlib.sha256(path.read_bytes()).hexdigest()
    if not libraries:
        raise ValueError('Sampler runtime dependency manifest is empty')
    sources = {name: hashlib.sha256(Path(__file__).with_name(name).read_bytes()).hexdigest()
               for name in ['jerk_policy.py', 'dynamic_error.py', 'modal_response.py']}
    return dict(samplerSha256=hashlib.sha256(sampler.read_bytes()).hexdigest(),
                plannerLibrariesSha256=libraries, studySourcesSha256=sources)


class PolicyStudy:
    def __init__(self, dynamic, sampler, baseline, ceilings, dt):
        self.dynamic, self.sampler = dynamic, sampler
        self.baseline, self.ceilings, self.dt = baseline, ceilings, dt
        self.profiles = {}; self.cases = {}; self.by_policy = {}; self.evaluated = []
        self.coarse = list(itertools.product([.85, 1., 1.15], [.005, .01, .03]))
        self.dense = list(itertools.product(np.linspace(.85, 1.15, 129), [.005, .0075, .01, .015, .02, .025, .03]))

    def native(self, axis, jerk, dt=None, handover=False, backend='affine'):
        dt = self.dt if dt is None else dt
        key = axis, jerk, dt, handover, backend
        if key not in self.profiles:
            if handover:
                rows = [profile(self.sampler, backend, .3, 40/60,
                                .6533333268, .332667991912, jerk, dt)]
                if abs(rows[0]['v0']-.6533333268)>1e-7 or abs(rows[0]['v1']-.332667991912)>1e-7:
                    raise ValueError('Planner changed the common handover boundary speeds')
            else:
                lengths = [.3, .18, .12, .08, .18, .10]
                rows = {i: profile(self.sampler, backend, length, 20/60, 0, 0, jerk, dt)
                        for i, length in enumerate(lengths) if i % 2 == axis}
            self.profiles[key] = rows
        return self.profiles[key]

    def evaluate(self, kind, jerks, sweep=None, dt=None):
        dt = self.dt if dt is None else dt
        sweep = self.coarse if sweep is None else sweep
        key = kind, tuple(jerks), tuple(sweep), dt
        if key in self.cases:
            return self.cases[key]
        pieces = [self.native(i % 2, jerks[i % 2], dt)[i] for i in range(6)]
        rapid = self.native(1, jerks[1], dt, handover=True)
        family = kind, tuple(jerks), dt
        requested = frozenset(sweep)
        known = [(part, row) for part, row in self.by_policy.get(family, []) if part <= requested]
        part, seed = max(known, key=lambda pair: len(pair[0])) if known else (frozenset(), None)
        worst_c = dict(seed['worstContour']) if seed else dict(errorMm=-1)
        worst_r = dict(seed['worstResidual']) if seed else dict(errorMm=-1)
        duration = (seed['contourSeconds'], seed['handoverSeconds']) if seed else None
        for scale, damping in sweep:
            if (scale, damping) in part:
                continue
            args = (self.dynamic['modalBasis'], self.dynamic['staticAccelerationResponseMmPerMPerS2'])
            contour = response(*args, pieces, kind, float(scale), damping, dt, self.dynamic['shaperTuningHz'])
            residual = response(*args, rapid, kind, float(scale), damping, dt, self.dynamic['shaperTuningHz'])
            c, r = contour['peakContourErrorMm'], residual['residualPeakAfterTransitionMm']
            if c > worst_c['errorMm']:
                worst_c = dict(errorMm=c, frequencyScale=float(scale), dampingRatio=damping)
            if r > worst_r['errorMm']:
                worst_r = dict(errorMm=r, frequencyScale=float(scale), dampingRatio=damping)
            duration = contour['contourDurationS'], residual['contourDurationS']
        result = dict(shaper=kind, jerkX=jerks[0], jerkY=jerks[1], worstContour=worst_c,
                      worstResidual=worst_r, worstErrorMm=max(worst_c['errorMm'], worst_r['errorMm']),
                      contourSeconds=duration[0], handoverSeconds=duration[1],
                      screeningSumSeconds=sum(duration), sweepCases=len(sweep), dt=dt)
        self.cases[key] = result
        self.by_policy.setdefault(family, []).append((requested, result))
        return result

    def seed(self, previous):
        def remember(row, sweep):
            family = row['shaper'], (row['jerkX'], row['jerkY']), row['dt']
            self.cases[(family[0], family[1], tuple(sweep), family[2])] = row
            self.by_policy.setdefault(family, []).append((frozenset(sweep), row))
        self.evaluated = previous['candidates'].copy()
        for row in self.evaluated:
            remember(row, self.coarse)
        remember(previous['current'], self.dense)
        for row in previous['policies']:
            if row['passes']:
                remember(row, self.dense)

    def polish(self, candidate, target, points):
        if not candidate['passes']:
            return candidate
        kind = candidate['shaper']
        best = candidate
        active = set(self.coarse)
        for key in ['worstContour', 'worstResidual']:
            active.add((best[key]['frequencyScale'], best[key]['dampingRatio']))
        attempted = 0
        for refinement in range(4):
            local = []
            for axis, name in enumerate(['jerkX', 'jerkY']):
                width = (self.ceilings[axis]/self.baseline[axis]) ** (1/((points-1)*2**(refinement+1)))
                local.append(np.geomspace(max(self.baseline[axis], best[name]/width),
                                         min(self.ceilings[axis], best[name]*width), 5))
            remaining = {(float(x), float(y)) for x, y in itertools.product(*local)}
            while remaining:
                candidates = [(self.evaluate(kind, jerks, sorted(active)), jerks) for jerks in remaining]
                candidates = [(row, jerks) for row, jerks in candidates
                              if row['worstErrorMm'] <= target and row['screeningSumSeconds'] < best['screeningSumSeconds']]
                if not candidates:
                    break
                _, jerks = min(candidates, key=lambda pair: pair[0]['screeningSumSeconds'])
                remaining.remove(jerks); attempted += 1
                fine = self.evaluate(kind, jerks, self.dense)
                for key in ['worstContour', 'worstResidual']:
                    active.add((fine[key]['frequencyScale'], fine[key]['dampingRatio']))
                if fine['worstErrorMm'] > target:
                    continue
                corners = sorted({(fine[key]['frequencyScale'], fine[key]['dampingRatio'])
                                  for key in ['worstContour', 'worstResidual']})
                half = self.evaluate(kind, jerks, corners, self.dt/2)
                if half['worstErrorMm'] > target:
                    continue
                best = dict(fine, passes=True, halfStep=half)
                break
        best = dict(best, denseRefinementAttempts=attempted,
                    bindingTerms={axis: 'drive ceiling' if abs(best[name]/self.ceilings[i]-1)<1e-8
                                  else 'sampled modal-error design reserve'
                                  for i, (axis, name) in enumerate([('x', 'jerkX'), ('y', 'jerkY')])})
        print('polished', json.dumps(best), flush=True)
        return best

    def optimise(self, kind, target, points):
        grids = [np.geomspace(self.baseline[i], self.ceilings[i], points) for i in range(2)]
        candidates = {}
        def visit(x, y):
            key = float(x), float(y)
            if key not in candidates:
                row = self.evaluate(kind, key)
                candidates[key] = row; self.evaluated.append(row)
        for x, y in itertools.product(*grids):
            visit(x, y)
        for refinement in range(4):
            passing = [row for row in candidates.values() if row['worstErrorMm'] <= target]
            if not passing:
                return dict(shaper=kind, passes=False, reason='No coarse-grid policy meets design reserve')
            best = min(passing, key=lambda row: row['screeningSumSeconds'])
            local = []
            for axis, name in enumerate(['jerkX', 'jerkY']):
                centre = best[name]
                width = (self.ceilings[axis] / self.baseline[axis]) ** (1/((points-1)*2**refinement))
                local.append(np.geomspace(max(self.baseline[axis], centre/width),
                                         min(self.ceilings[axis], centre*width), 5))
            for x, y in itertools.product(*local):
                visit(x, y)
        passing = sorted((row for row in candidates.values() if row['worstErrorMm'] <= target),
                         key=lambda row: row['screeningSumSeconds'])
        active = set(self.coarse)
        for candidate in passing:
            # Reuse newly discovered interior frequency peaks to reject later
            # candidates cheaply, but admit only against the full dense grid.
            screened = self.evaluate(kind, (candidate['jerkX'], candidate['jerkY']), sorted(active))
            if screened['worstErrorMm'] > target:
                continue
            fine = self.evaluate(kind, (candidate['jerkX'], candidate['jerkY']), self.dense)
            for key in ['worstContour', 'worstResidual']:
                active.add((fine[key]['frequencyScale'], fine[key]['dampingRatio']))
            if fine['worstErrorMm'] > target:
                continue
            # Independently halve the timestep at both reported worst corners.
            corners = {(fine[key]['frequencyScale'], fine[key]['dampingRatio'])
                       for key in ['worstContour', 'worstResidual']}
            half = self.evaluate(kind, (fine['jerkX'], fine['jerkY']), sorted(corners), self.dt/2)
            if half['worstErrorMm'] > target:
                continue
            fine = dict(fine, passes=True, halfStep=half, candidates=len(candidates),
                        binding='drive ceiling' if any(abs(fine[name]/self.ceilings[i]-1)<1e-8
                            for i, name in enumerate(['jerkX', 'jerkY'])) else 'sampled modal-error design reserve')
            print('selected', json.dumps(fine), flush=True)
            return fine
        return dict(shaper=kind, passes=False, reason='Dense/half-step checks reject all coarse passing candidates')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--freeze-archive', type=Path, required=True)
    parser.add_argument('--assumptions', type=Path, required=True)
    parser.add_argument('--bed', type=int, choices=[2600, 3150], required=True)
    parser.add_argument('--sampler', type=Path, required=True)
    parser.add_argument('--drive-jerk-x', type=float, required=True)
    parser.add_argument('--drive-jerk-y', type=float, required=True)
    parser.add_argument('--drive-source', required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--refine-from', type=Path, help='Refine a previous result from these identical frozen inputs')
    parser.add_argument('--dt', type=float, default=.00025)
    parser.add_argument('--points', type=int, default=9)
    parser.add_argument('--target-mm', type=float, default=.04)
    args = parser.parse_args()
    if args.points < 3 or not 0 < args.target_mm < .05 or args.dt <= 0:
        parser.error('Need >=3 grid points, a positive timestep and reserve below 0.05 mm')
    assumption_bytes = args.assumptions.read_bytes()
    assumptions = json.loads(assumption_bytes)
    baseline = [min(row['axes'][axis]['finiteMoveJerkMPerS3'] for row in assumptions['sweep']) for axis in ['x', 'y']]
    ceilings = [args.drive_jerk_x, args.drive_jerk_y]
    if any(not math.isfinite(v) or v < baseline[i] for i, v in enumerate(ceilings)):
        parser.error('Drive ceilings must be finite and at least the baseline jerk')
    member = f'sheet-router-freeze/dynamic/y{args.bed}/dynamic-error.json'
    with tarfile.open(args.freeze_archive) as archive:
        raw = archive.extractfile(member).read(); dynamic = json.loads(raw)
    if assumptions['structureCommit'] != '33637d0f1' or \
            assumptions['frozenMembersSha256'].get(member) != hashlib.sha256(raw).hexdigest():
        parser.error('Assumption study and requested frozen bed do not match')
    try:
        identity = planner_identity(args.sampler)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.error(f'Cannot identify the sampler runtime: {error}')
    identity.update(frozenMemberSha256=hashlib.sha256(raw).hexdigest(),
                    assumptionsSha256=hashlib.sha256(assumption_bytes).hexdigest())
    study = PolicyStudy(dynamic, args.sampler, baseline, ceilings, args.dt)
    start = time.process_time()
    previous = json.loads(args.refine_from.read_text()) if args.refine_from else None
    if previous:
        if previous['bedMm'] != args.bed or previous['driveJerkCeilings'] != ceilings or \
                previous['targetMm'] != args.target_mm or previous['current']['dt'] != args.dt or \
                previous['identity'] != identity:
            parser.error('Refinement input does not match this study')
        study.seed(previous)
    current = study.evaluate('none', baseline, study.dense)
    print('current', json.dumps(current), flush=True)
    initial = previous['policies'] if previous else [study.optimise(kind, args.target_mm, args.points) for kind in ['none', 'ZVD', 'ZV']]
    policies = [study.polish(row, args.target_mm, args.points) for row in initial]
    reference_contour = sum(study.native(i%2, baseline[i%2], backend='toppra')[i]['duration'] for i in range(6))
    reference_handover = study.native(1, baseline[1], handover=True, backend='toppra')[0]['duration']
    for row in policies:
        if row['passes']:
            row['addedSecondsPerContourMoveVsToppra'] = (row['contourSeconds']-reference_contour)/6
            row['savedSecondsPerContourMoveVsCurrent'] = (current['contourSeconds']-row['contourSeconds'])/6
    passing = [row for row in policies if row['passes']]
    result = dict(status='Computed, unmeasured; engineering assumptions; re-tune after SR6-C',
                  scope='Six stopped straight edges and separate moving-entry Y handover; not J6 curved contours',
                  search='2-D log grid, four coarse local refinements, four dense local refinements with adaptive scenario reuse; 129 frequency scales by seven damping ratios and half-step checks; no global optimum or continuous uncertainty certificate',
                  objective='Minimum sum of one independent contour screen and one handover screen',
                  bedMm=args.bed, tuningHz=dynamic['shaperTuningHz'], tuningDampingRatio=.01,
                  modes=len(dynamic['modalBasis']), targetMm=args.target_mm, budgetMm=.05,
                  baselineJerk=baseline, driveJerkCeilings=ceilings, driveSource=args.drive_source,
                  current=current, policies=policies,
                  toppraInformation=dict(contourSeconds=reference_contour, handoverSeconds=reference_handover),
                  recommendation=min(passing, key=lambda row: row['screeningSumSeconds'])['shaper'] if passing else None,
                  responseCpuSeconds=time.process_time()-start,
                  identity=identity,
                  candidates=study.evaluated)
    final_identity = planner_identity(args.sampler)
    final_identity.update(frozenMemberSha256=hashlib.sha256(raw).hexdigest(),
                          assumptionsSha256=hashlib.sha256(args.assumptions.read_bytes()).hexdigest())
    if final_identity != identity:
        parser.error('Study inputs or sampler runtime changed during optimisation; result not written')
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(result, indent=2)+'\n')


if __name__ == '__main__':
    main()
