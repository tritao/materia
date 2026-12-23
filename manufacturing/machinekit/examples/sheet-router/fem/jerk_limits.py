"""Reproducible OM-D2 engineering assumptions, not selected or measured drive ratings.

Reads the archived 33637d0f1 frozen structure, without building or changing CAD.
The finite-ramp bound applies to one scalar S-curve move (jerk total variation
at most 8 J); the L1 bound covers arbitrary bounded jerk and repeated moves.
Both bound residual/oscillatory displacement, not the quasistatic acceleration
deflection of a curved contour. J6 must check actual geometry and move sequences.
"""
import argparse
import hashlib
import itertools
import json
import math
from pathlib import Path
import subprocess
import tarfile


def modal_gains(basis, frequency_scale, damping):
    """Vector triangle bounds, including all computed modes and XY cross terms."""
    finite = [0., 0.]
    persistent = [0., 0.]
    for row in basis:
        w = 2 * math.pi * row['frequencyHz'] * frequency_scale
        alpha = damping * w
        wd = w * math.sqrt(1 - damping * damping)
        first_zero = (math.pi / 2 + math.atan(alpha / wd)) / wd
        # Integral_0^infinity |exp(-alpha*t)*(cos(wd*t)+alpha/wd*sin(wd*t))| dt.
        l1 = 2 * alpha / (w * w) + 2 * math.exp(-alpha * first_zero) / (w * -math.expm1(-alpha * math.pi / wd))
        for axis in range(2):
            residue = math.hypot(*(row['accelerationResidueXY'][output][axis] for output in range(2)))
            finite[axis] += 1000 * residue / (w * w * wd)
            persistent[axis] += 1000 * residue / (w * w) * l1
    return finite, persistent


def motor_limit(axis, rotor, bandwidth, lag_fraction):
    data = axis['input']
    q, efficiency = data['metresPerRadian'], data['efficiency']
    reflected = data['massKg'] / data['motors'] * q * q
    # Match SR4's conservative efficiency convention for external inertia.
    total = rotor + (reflected + data['rotaryInertiaKgM2']) / efficiency
    sustained = (data['cuttingForceN'] + data['dragForceN'] + data['gravityForceN']) / data['motors'] * q / efficiency + data['rotaryDragNm']
    acceleration_torque = total * data['acceleration'] / q
    headroom = 7.2 - sustained - acceleration_torque
    if headroom <= 0:
        raise ValueError('Assumed peak torque has no SR4 acceleration headroom')
    # First-order current loop: torque lag for a ramp is torque_rate/(2*pi*bandwidth).
    # The allowed lag is an explicit study allocation, not a supplier capability.
    torque_rate = 2 * math.pi * bandwidth * min(lag_fraction * 2.4, headroom)
    return dict(reflectedLinearInertiaKgM2=reflected, effectiveInertiaKgM2=total,
                peakTorqueHeadroomNm=headroom, allowedTorqueRampNmPerS=torque_rate,
                jerkMPerS3=q * torque_rate / total)


def response_screen(dynamic, sweep, sampler, dt):
    from dynamic_error import profile, run_response
    jerks = {axis: min(row['axes'][axis]['finiteMoveJerkMPerS3'] for row in sweep)
             for axis in ['x', 'y']}
    lengths = [.3, .18, .12, .08, .18, .10]
    contours = {}
    for backend in ['toppra', 'affine']:
        contours[backend] = [profile(sampler, backend, length, 20/60, 0, 0,
                                    jerks['x' if index % 2 == 0 else 'y'], dt)
                             for index, length in enumerate(lengths)]
    v0 = min(max(r[2] for r in profile(sampler, backend, .5, 40/60, 0, 0, jerks['y'], dt)['rows'])
             for backend in contours)
    v1 = min(max(r[2] for r in contour[0]['rows']) for contour in contours.values())
    # TOPP-RA's stopped-rapid peak is not its feasible moving-entry ceiling.
    # Probe the actual handover requests, then use their common admitted entry.
    v0 = min(profile(sampler, backend, .3, 40/60, v0, v1, jerks['y'], dt)['v0']
             for backend in contours)
    rows = []
    for backend, contour in contours.items():
        rapid = [profile(sampler, backend, .3, 40/60, v0, v1, jerks['y'], dt)]
        if abs(rapid[0]['v0']-v0)>1e-7 or abs(rapid[0]['v1']-v1)>1e-7:
            raise ValueError('Response comparison changed its common boundary speeds')
        for frequency, damping in itertools.product([.85, 1., 1.15], [.005, .01, .03]):
            c = run_response(dynamic['modalBasis'], dynamic['staticAccelerationResponseMmPerMPerS2'],
                             contour, 'none', frequency, damping, dt)
            r = run_response(dynamic['modalBasis'], dynamic['staticAccelerationResponseMmPerMPerS2'],
                             rapid, 'none', frequency, damping, dt)
            rows.append(dict(backend=backend, frequencyScale=frequency, dampingRatio=damping,
                             contour=c, rapidToCut=r, actualInitialV=rapid[0]['v0'], actualFinalV=rapid[0]['v1']))
            print('response', backend, frequency, damping, c['peakContourErrorMm'],
                  r['residualPeakAfterTransitionMm'], flush=True)
    return dict(status='Six exact-stop straight edges; not real curved J6 acceptance',
                robustFiniteMoveAxisJerkMPerS3=jerks, dt=dt,
                samplerSha256=hashlib.sha256(sampler.read_bytes()).hexdigest(), rows=rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--freeze-archive', type=Path, required=True)
    parser.add_argument('--bed',type=int,choices=[2600,3150],default=3150)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--benchmark', type=Path)
    parser.add_argument('--response-sampler', type=Path)
    parser.add_argument('--response-dt', type=float, default=.00025)
    args = parser.parse_args()
    members = [f'sheet-router-freeze/packets/y{args.bed}/manifest.json',
               f'sheet-router-freeze/dynamic/y{args.bed}/dynamic-error.json']
    inputs, identity = [], {}
    with tarfile.open(args.freeze_archive) as archive:
        for member in members:
            raw = archive.extractfile(member).read()
            identity[member] = hashlib.sha256(raw).hexdigest()
            inputs.append(json.loads(raw))
    packet, dynamic = inputs
    axes = {axis['axis']: axis for axis in packet['axes']}
    rows = []
    # Split the vector error allocation equally between X and Y; both may act together.
    per_axis_budget = .05 / 2
    for frequency, damping, bandwidth, rotor in itertools.product(
            [.85, 1., 1.15], [.005, .01, .03], [1000., 2000., 3000.], [1e-4, 1.25e-4, 1.5e-4]):
        finite, persistent = modal_gains(dynamic['modalBasis'], frequency, damping)
        drives = {}
        for index, axis in enumerate(['x', 'y']):
            motor = motor_limit(axes[axis], rotor, bandwidth, .1)
            ramp = per_axis_budget / (8 * finite[index])
            general = per_axis_budget / persistent[index]
            drives[axis] = dict(motor=motor, finiteSCurveResidualJerkMPerS3=ramp,
                                arbitrarySequenceResidualJerkMPerS3=general,
                                finiteMoveJerkMPerS3=min(motor['jerkMPerS3'], ramp),
                                binding='modal residual budget' if ramp < motor['jerkMPerS3'] else 'motor torque ramp')
        rows.append(dict(frequencyScale=frequency, dampingRatio=damping,
                         currentLoopBandwidthHz=bandwidth, rotorInertiaKgM2=rotor, axes=drives))
    # Physical timing depends on the binding axis bounds, not on nonbinding motor parameters.
    timing = []
    if args.benchmark:
        for row in rows:
            if row['currentLoopBandwidthHz'] != 1000 or row['rotorInertiaKgM2'] != 1.5e-4:
                continue
            jerks = ','.join(str(row['axes'][axis]['finiteMoveJerkMPerS3']) for axis in ['x', 'y'])
            for fixture, method in itertools.product(['arc', 'printer-corner'], ['affine', 'reference', 'toppra']):
                command = [str(args.benchmark.resolve()), method, fixture, jerks]
                result = subprocess.check_output(command, text=True).strip()
                timing.append(dict(frequencyScale=row['frequencyScale'], dampingRatio=row['dampingRatio'],
                                   method=method, fixture=fixture, output=result))
    equilibrium = dynamic['staticAccelerationResponseMmPerMPerS2']
    static_norms = [math.hypot(*(equilibrium[o][i] for o in range(2))) for i in range(2)]
    output = dict(status='Engineering assumptions, computed and unmeasured; replaced by SR6-C tap-test values',
                  structureCommit='33637d0f1', bedMm=args.bed, frozenMembersSha256=identity,
                  assumptions=dict(motorClass='400 V-class, 750 W, 80 frame, low inertia; no supplier selected',
                      ratedTorqueNm=2.4, peakTorqueNm=7.2, torqueLagFractionOfRated=.1,
                      torqueLagSource='OM-R1 engineering tracking allocation; first-order current-loop model',
                      transmission='100 mm/rev rack; X 7.5:1, dual Y 5:1; frozen SR4 inertia and efficiency',
                      modalSource='Frozen FEM residues; frequency ±15%, damping 0.5–3%; not measured',
                      errorAllocationMm=.05, perAxisVectorShareMm=per_axis_budget,
                      finiteMoveScope='One move with total variation of physical axis jerk <=8J; no repeated-move or curved-path guarantee',
                      arbitrarySequenceScope='L1 oscillatory/residual bound; static acceleration deflection excluded'),
                  staticResponseColumnNormMmPerMPerS2=static_norms,
                  staticVectorBoundAtAcceleration3Mm=3 * sum(static_norms),
                  warning='Jerk alone cannot guarantee full contour error: include quasistatic acceleration deflection and curvature jerk variation in J6',
                  axes=[{k: axis[k] for k in ['axis', 'movingMassKg', 'input']} for axis in packet['axes']],
                  sweep=rows, timing=timing)
    if args.response_sampler:
        output['straightResponseScreen'] = response_screen(dynamic, rows, args.response_sampler, args.response_dt)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(output, indent=2) + '\n')
    for axis in ['x', 'y']:
        print(axis, 'motor jerk range', min(r['axes'][axis]['motor']['jerkMPerS3'] for r in rows),
              max(r['axes'][axis]['motor']['jerkMPerS3'] for r in rows),
              'finite move modal jerk range', min(r['axes'][axis]['finiteMoveJerkMPerS3'] for r in rows),
              max(r['axes'][axis]['finiteMoveJerkMPerS3'] for r in rows))
    print('static vector bound at A=3:', output['staticVectorBoundAtAcceleration3Mm'], 'mm')


if __name__ == '__main__':
    main()
