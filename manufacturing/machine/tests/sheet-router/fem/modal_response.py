"""Vectorised ZOH modal response for the engineering-assumption timing study.

Commands are sampled from the existing native planner; this is an offline error
screen, not an execution planner. Each mode uses the exact same constant-input
state transition as dynamic_error.run_response. The second-order transfer
function permits SciPy's compiled filter to evaluate the recurrence.
"""
import math
import numpy as np
from scipy.signal import lfilter
from dynamic_error import shaper


POINTS = np.array([(0., 0.), (.3, 0.), (.3, .18), (.18, .18),
                   (.18, .10), (0., .10), (0., 0.)])


def command_samples(profiles, pulses, times):
    """The existing exact-stop straight screen, with every shaping tail charged."""
    tail = pulses[-1][0]
    boundaries = np.r_[0., np.cumsum([p['duration'] + tail for p in profiles])]
    positions = np.zeros((len(times), 2))
    acceleration = np.zeros_like(positions)
    edge_indices = np.clip(np.searchsorted(boundaries, times, side='right') - 1,
                           0, len(profiles) - 1)
    for edge, p in enumerate(profiles):
        mask = edge_indices == edge
        local = times[mask] - boundaries[edge]
        q = np.zeros(len(local)); a = np.zeros(len(local))
        rows = np.asarray(p['rows'])
        for delay, weight in pulses:
            tau = local - delay
            before, after = tau < 0, tau >= p['duration']
            value = np.interp(tau, rows[:, 0], rows[:, 1])
            value[before] = p['v0'] * tau[before]
            value[after] = p['distance'] + p['v1'] * (tau[after] - p['duration'])
            force = np.interp(tau, rows[:, 0], rows[:, 3])
            force[before | after] = 0
            q += weight * value; a += weight * force
        if len(profiles) == 1:
            origin = np.zeros(2); direction = np.array([0., 1.])
        else:
            origin = POINTS[edge]
            direction = (POINTS[edge + 1] - origin) / p['distance']
            if edge == len(profiles) - 1:
                q[local >= p['duration'] + tail] = p['distance']
                a[local >= p['duration'] + tail] = 0
        positions[mask] = 1000 * (origin + q[:, None] * direction)
        acceleration[mask] = a[:, None] * direction
    return positions, acceleration, boundaries[-1]


def modal_displacement(basis, equilibrium, midpoint_acceleration, acceleration,
                       frequency_scale, damping, dt):
    """Tool-relative displacement in mm for arbitrary XY acceleration samples.

    Modes use exact constant-input transitions; the unresolved flexibility uses
    the instantaneous acceleration. Inputs are SI m/s², one row per time step.
    """
    if (not all(map(math.isfinite, (damping, frequency_scale, dt))) or
            not 0 <= damping < 1 or frequency_scale <= 0 or dt <= 0):
        raise ValueError('Invalid modal response parameters')
    midpoint_acceleration = np.asarray(midpoint_acceleration, dtype=float)
    acceleration = np.asarray(acceleration, dtype=float)
    if (acceleration.ndim != 2 or acceleration.shape[1] != 2 or
            midpoint_acceleration.shape != acceleration.shape or
            not np.isfinite(acceleration).all() or
            not np.isfinite(midpoint_acceleration).all()):
        raise ValueError('Matching finite XY acceleration arrays required')
    error = np.zeros_like(acceleration); static = np.zeros((2, 2))
    for row in basis:
        w = 2 * math.pi * row['frequencyHz'] * frequency_scale
        wd = w * math.sqrt(1 - damping * damping)
        decay = math.exp(-damping * w * dt)
        sn, cs = math.sin(wd * dt), math.cos(wd * dt)
        A = decay * (cs + damping * w * sn / wd)
        B = decay * sn / wd
        C = -decay * w * w * sn / wd
        D = decay * (cs - damping * w * sn / wd)
        residues = np.asarray(row['accelerationResidueXY'])
        forcing = -1000 * (midpoint_acceleration @ residues.T) / (w * w)
        # x[n] = A*x[n-1]+B*v[n-1]+(1-A)*f[n];
        # v[n] = C*x[n-1]+D*v[n-1]-C*f[n]. Eliminate v.
        numerator = [1 - A, -D * (1 - A) - B * C]
        denominator = [1., -(A + D), A * D - B * C]
        error += lfilter(numerator, denominator, forcing, axis=0)
        static -= 1000 * residues / (w * w)
    residual = np.asarray(equilibrium) / frequency_scale**2 - static
    error += acceleration @ residual.T
    return error


def response(basis, equilibrium, profiles, kind, frequency_scale, damping, dt,
             tuning_hz, tuning_damping=.01):
    if (not all(map(math.isfinite, (damping, frequency_scale, dt))) or
            not 0 <= damping < 1 or frequency_scale <= 0 or dt <= 0):
        raise ValueError('Invalid modal response parameters')
    pulses = shaper(kind, tuning_hz, tuning_damping)
    end = sum(p['duration'] + pulses[-1][0] for p in profiles)
    count = math.ceil((end + .5) / dt)
    now = np.arange(1, count + 1) * dt
    _, midpoint_acceleration, _ = command_samples(profiles, pulses, now - dt / 2)
    positions, acceleration, _ = command_samples(profiles, pulses, now)
    error = modal_displacement(basis, equilibrium, midpoint_acceleration, acceleration,
                               frequency_scale, damping, dt)
    elastic = np.linalg.norm(error, axis=1)
    post = now >= end
    contour = None
    if len(profiles) > 1:
        actual = (positions + error) / 1000
        distance = np.full(len(now), np.inf)
        for start, finish in zip(POINTS[:-1], POINTS[1:]):
            delta = finish - start
            fraction = np.clip((actual - start) @ delta / (delta @ delta), 0, 1)
            distance = np.minimum(distance, np.linalg.norm(actual - start - fraction[:, None] * delta, axis=1))
        contour = float(distance.max() * 1000)
    return dict(shaper=kind, frequencyScale=frequency_scale, dampingRatio=damping,
                contourDurationS=float(end), addedTimePerMoveMs=pulses[-1][0] * 1000,
                peakContourErrorMm=contour, peakElasticFollowingMm=float(elastic.max()),
                residualPeakAfterTransitionMm=float(elastic[post].max()),
                settlingTo005MmAfterTransitionS=float(np.max(np.r_[0., now[post][elastic[post] > .05] - end])))
