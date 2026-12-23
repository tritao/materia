"""Audit a proposed clock admission budget against frozen, unmeasured FEM modes.

This is evidence generation, not a validator or a new execution path. It does
not change a drive limit or admit a trajectory. Full contour/history simulation
and production certification remain required after the admission policy lands.
"""
import argparse
from decimal import Decimal, localcontext
import hashlib
import json
import math
from pathlib import Path
import re
import struct
import tarfile


def binary32_acceleration_spacing(acceleration, actuator_ratio=1.0):
    """One c2 ULP, mapped back through the actual linear actuator ratio.

    RKD6 stores c2 as binary32, with a(0)=2*c2. This is coefficient
    resolution, not a claim that full polynomial evaluation is exact.
    """
    if not math.isfinite(acceleration) or not math.isfinite(actuator_ratio) or actuator_ratio == 0:
        raise ValueError('Finite acceleration and nonzero actuator ratio required')
    return 2 * binary32_coefficient_spacing(acceleration * actuator_ratio / 2) / abs(actuator_ratio)


def binary32_coefficient_spacing(coefficient):
    bits, = struct.unpack('<I', struct.pack('<f', abs(coefficient)))
    if bits >= 0x7f7fffff:
        raise ValueError('Coefficient has no finite binary32 successor')
    current, = struct.unpack('<f', struct.pack('<I', bits))
    following, = struct.unpack('<f', struct.pack('<I', bits + 1))
    return following - current


def binary32_velocity_spacing(velocity, actuator_ratio=1.0):
    """One RKD6 c1 ULP, mapped back through the actual actuator ratio."""
    if not math.isfinite(velocity) or not math.isfinite(actuator_ratio) or actuator_ratio == 0:
        raise ValueError('Finite velocity and nonzero actuator ratio required')
    return binary32_coefficient_spacing(velocity * actuator_ratio) / abs(actuator_ratio)


def modal_budget(dynamic, displacement_m):
    basis = dynamic['modalBasis']
    if not basis or displacement_m <= 0 or not math.isfinite(displacement_m):
        raise ValueError('Positive displacement budget and a modal basis required')
    frequency_scale = .85
    frequencies = [row['frequencyHz'] * frequency_scale for row in basis]
    if min(frequencies) <= 0:
        raise ValueError('Positive computed modal frequencies required')
    # Underdamped step response <= 2 * static response at every damping
    # in 0.5--3%. Sum vector norms across all modes and both XY inputs;
    # this permits simultaneous steps of this magnitude on both axes.
    gains = [sum(math.hypot(*(row['accelerationResidueXY'][output][axis]
                             for output in range(2))) /
                 (2 * math.pi * row['frequencyHz'] * frequency_scale)**2
                 for row in basis) for axis in range(2)]
    # A velocity step is an acceleration impulse. For every damping in the
    # 0.5--3% sweep, its modal response is bounded by |residue|/(w*sqrt(1-zeta²)).
    impulse_gains = [sum(math.hypot(*(row['accelerationResidueXY'][output][axis]
                                     for output in range(2))) /
                         (2 * math.pi * row['frequencyHz'] * frequency_scale * math.sqrt(1-.03**2))
                         for row in basis) for axis in range(2)]
    modal = displacement_m / (2 * sum(gains))
    unit = displacement_m * (2 * math.pi * min(frequencies))**2 / 2
    return dict(modeCount=len(basis), minimumSweptFrequencyHz=min(frequencies),
                impulseVectorGainsMPerMPerS=impulse_gains,
                proposedVelocityStepLimitMPerS=displacement_m/sum(impulse_gains),
                staticVectorGainsMPerMPerS2=gains,
                simultaneousXyStepLimitMPerS2=modal,
                unitParticipationStepLimitMPerS2=unit,
                proposedStepLimitMPerS2=min(modal, unit))


def printer_cell_budget(modal_log, diagnostics):
    """Audit preserved one-tick Y quintics against the existing printer model.

    Modal evidence is rounded to 0.1 Hz; use its lower rounding edge and -15%.
    The single-mode model is computed, not a measured higher-mode certificate.
    """
    match = re.search(r'shaping: y .*the model gives ([\d.]+) Hz', modal_log.read_text())
    if not match:
        raise ValueError('Printed Y modal evidence required')
    minimum_hz = (float(match[1]) - .05) * .85
    if not math.isfinite(minimum_hz) or minimum_hz <= 0:
        raise ValueError('Positive swept printer modal frequency required')
    budget = 1e-9 * (2 * math.pi * minimum_hz)**2 / 2
    rows = []
    for stderr, stdout in diagnostics:
        lines = [line for line in stderr.read_text().splitlines()
                 if 'PROCESS_AFFINE_LOWER_FAILURE check=3' in line]
        if len(lines) != 1:
            raise ValueError('Exactly one first polynomial jerk refusal required')
        fields = dict(re.findall(r'(\w+)=([^ ]+)', lines[0]))
        joint = int(fields['joint'])
        names = re.search(r'  joints: (.*)', stdout.read_text()).group(1).split(', ')
        if names[joint] != 'y':
            raise ValueError('Actual planner coordinate must be Cartesian Y')
        duration_ns = int(fields['t1']) - int(fields['t0'])
        coefficients = [float(value) for value in fields['coefficients'].split(',') if value]
        if duration_ns != 1 or len(coefficients) != 6:
            raise ValueError('Expected a one-nanosecond quintic diagnostic')
        wire = [struct.unpack('<f', struct.pack('<f', value))[0] for value in coefficients]
        with localcontext() as context:
            context.prec = 65
            duration = Decimal(duration_ns) / Decimal(10**9)
            def peak_jerk(values):
                q = [Decimal(value) for value in values]
                points = [Decimal(0), duration]
                if q[5]:
                    critical = -q[4] / (5 * q[5])
                    if 0 < critical < duration:
                        points.append(critical)
                return float(max(abs(6*q[3] + 24*q[4]*t + 60*q[5]*t*t) for t in points))
            host_peak, wire_peak = peak_jerk(coefficients), peak_jerk(wire)
        change = max(host_peak, wire_peak) * duration_ns * 1e-9
        rows.append(dict(source=str(stderr), stderrSha256=hashlib.sha256(stderr.read_bytes()).hexdigest(),
            stdoutSha256=hashlib.sha256(stdout.read_bytes()).hexdigest(), joint=joint,
            coordinate='Cartesian Y metres; actual printed planner joint order', durationNs=duration_ns,
            physicalJerkLimitMPerS3=float(fields['limit']), peakJerkMPerS3=host_peak,
            wireBinary32PeakJerkMPerS3=wire_peak, absoluteAccelerationVariationBoundMPerS2=change,
            modeStepResponseBoundM=2*change/(2*math.pi*minimum_hz)**2,
            belowOneNmBudget=change <= budget, productionAdmission=False,
            scope='First diagnostic refusal only; rejected lowerer prototype, not production'))
    return dict(modalSource=str(modal_log), modalSourceSha256=hashlib.sha256(modal_log.read_bytes()).hexdigest(),
        modalStatus='Existing computed printer belt model; unmeasured, one mode per axis; no higher-mode certificate',
        minimumSweptFrequencyHz=minimum_hz, proposedStepLimitMPerS2=budget,
        allocationM=1e-9, peakStepFactor=2, rows=rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--freeze-archive', type=Path, required=True)
    parser.add_argument('--refusals', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--printer-modal-log', type=Path)
    parser.add_argument('--printer-diagnostic', type=Path, nargs=2, action='append', default=[],
                        metavar=('STDERR', 'STDOUT'))
    args = parser.parse_args()
    if bool(args.printer_modal_log) != bool(args.printer_diagnostic):
        parser.error('Printer modal log and diagnostic stderr/stdout pairs must be supplied together')
    refusals_raw = args.refusals.read_bytes()
    refusals = json.loads(refusals_raw)
    output = dict(status='Proposed admission only; no production tolerance changed',
                  modalStatus='Computed, unmeasured; replaced by SR6-C tap-test values',
                  structureCommit='33637d0f1', displacementAllocationM=1e-9,
                  interpretation='Per clock event; repeated events still require full modal history',
                  proposedShortCellTicks=4,
                  shortCellRule='For a short-cell exception, bound the entire integral of absolute jerk plus acceleration seam; not signed net change',
                  longCellRule='Strict existing pointwise velocity, acceleration and jerk',
                  refusalFileSha256=hashlib.sha256(refusals_raw).hexdigest(), beds=[])
    with tarfile.open(args.freeze_archive) as archive:
        for bed in [2600, 3150]:
            name = f'sheet-router-freeze/dynamic/y{bed}/dynamic-error.json'
            raw = archive.extractfile(name).read()
            row = modal_budget(json.loads(raw), output['displacementAllocationM'])
            row.update(bedMm=bed, frozenMemberSha256=hashlib.sha256(raw).hexdigest())
            # The sampler is explicitly Cartesian metres, A=3 m/s^2, ratio 1.
            spacing = binary32_acceleration_spacing(3)
            row['rkd6AccelerationSpacingAtSamplerLimitMPerS2'] = spacing
            row['coefficientResolutionFitsBudget'] = spacing <= row['proposedStepLimitMPerS2']
            velocity_spacing = binary32_velocity_spacing(40/60)
            velocity_admission = max(3e-9, velocity_spacing)
            row['rkd6VelocitySpacingAtSamplerLimitMPerS'] = velocity_spacing
            row['executorVelocityStepAdmissionMPerS'] = velocity_admission
            row['velocityCoefficientResolutionFitsBudget'] = velocity_admission <= row['proposedVelocityStepLimitMPerS']
            row['velocityStepSimultaneousXyResponseBoundM'] = velocity_admission * sum(row['impulseVectorGainsMPerMPerS'])
            observed = []
            for refusal in refusals:
                if refusal['bed'] != bed:
                    continue
                match = re.search(r'continuity on joint (\d+).*: ([\deE.+-]+) against', refusal['refusal'])
                if not match:
                    raise ValueError('Refusal is not the expected acceleration continuity screen')
                observed.append(dict(name=refusal['name'], joint=int(match[1]), stepMPerS2=float(match[2]),
                                     belowProposedBudget=float(match[2]) <= row['proposedStepLimitMPerS2']))
            row['recordedFirstRefusals'] = observed
            row['firstRefusalsBelowBudget'] = sum(item['belowProposedBudget'] for item in observed)
            row['largestRecordedStepMPerS2'] = max(item['stepMPerS2'] for item in observed)
            row['largestStepSimultaneousXyResponseBoundM'] = 2 * sum(row['staticVectorGainsMPerMPerS2']) * row['largestRecordedStepMPerS2']
            output['beds'].append(row)
    if args.printer_diagnostic:
        output['printer'] = printer_cell_budget(args.printer_modal_log, args.printer_diagnostic)
    args.output.write_text(json.dumps(output, indent=2) + '\n')
    for row in output['beds']:
        print(f"{row['bedMm']} mm: proposed step {row['proposedStepLimitMPerS2']:.12g} m/s^2; "
              f"binary32 spacing {row['rkd6AccelerationSpacingAtSamplerLimitMPerS2']:.12g}; "
              f"first refusals below budget {row['firstRefusalsBelowBudget']}/{len(row['recordedFirstRefusals'])}; "
              f"largest response bound {row['largestStepSimultaneousXyResponseBoundM']*1e9:.9g} nm")
    if args.printer_diagnostic:
        print('Printer diagnostic first refusals below 1 nm:',
              sum(row['belowOneNmBudget'] for row in output['printer']['rows']),
              '/', len(output['printer']['rows']))


if __name__ == '__main__':
    main()
