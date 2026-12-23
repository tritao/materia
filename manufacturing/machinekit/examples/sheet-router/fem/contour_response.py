"""Modal error on authored lines/arcs from production-compiler XY samples.

Computed/unmeasured structural modes and assumed drives only. This module is
an offline screen; it does not shape commands or provide an execution route.
"""
import math
import numpy as np
from modal_response import modal_displacement


def authored_distance_mm(points_mm, geometry):
    """Exact closest distance to a union of finite lines and circular arcs."""
    points = np.asarray(points_mm, dtype=float) / 1000
    if points.ndim != 2 or points.shape[1] != 2 or not np.isfinite(points).all():
        raise ValueError('Finite XY points required')
    result = np.full(len(points), np.inf)
    for primitive in geometry:
        if primitive['kind'] == 'line':
            start, end = np.asarray(primitive['start']), np.asarray(primitive['end'])
            delta = end - start
            length2 = float(delta @ delta)
            if length2 <= 0:
                raise ValueError('Nonzero authored line required')
            fraction = np.clip((points - start) @ delta / length2, 0, 1)
            distance = np.linalg.norm(points - start - fraction[:, None] * delta, axis=1)
        elif primitive['kind'] == 'arc':
            center = np.asarray(primitive['center'])
            radius, start, sweep = (primitive[k] for k in ['radius', 'startAngle', 'sweepAngle'])
            if radius <= 0 or sweep == 0 or not all(map(math.isfinite, (radius, start, sweep))):
                raise ValueError('Finite nonzero authored arc required')
            relative = points - center
            angle = np.arctan2(relative[:, 1], relative[:, 0])
            progress = np.mod((angle - start) * (1 if sweep > 0 else -1), 2 * math.pi)
            radial = np.abs(np.linalg.norm(relative, axis=1) - radius)
            a = center + radius * np.array([math.cos(start), math.sin(start)])
            b = center + radius * np.array([math.cos(start + sweep), math.sin(start + sweep)])
            endpoints = np.minimum(np.linalg.norm(points - a, axis=1), np.linalg.norm(points - b, axis=1))
            distance = np.where(progress <= min(abs(sweep), 2 * math.pi), radial, endpoints)
        else:
            raise ValueError('Authored contour must contain lines and arcs')
        result = np.minimum(result, distance)
    if not len(geometry) or not np.isfinite(result).all():
        raise ValueError('Finite nonempty authored geometry required')
    return result * 1000


def response(basis, equilibrium, samples, geometry, frequency_scale, damping, dt, *, jerk_bounded=True,
             process_start=0., handover_window=0.):
    """Samples: t,x,y,vx,vy,ax,ay,jx,jy in seconds/metres; rest at both ends.

    All modal history starts at the first sample, including any rapid lead-in;
    process_start only selects the cutting-error measurement interval. A nonzero
    handover_window reports elastic displacement after the moving feed handover.
    The source curve is retained for distance queries, including its sharp
    corners: total error therefore includes J2's geometric blend allocation.
    The 0.5 s tail is measured separately from contour error during motion.
    An informational unbounded-jerk reference may step acceleration at the
    endpoint; outside the sampled motion its acceleration is zero.
    """
    if not math.isfinite(dt) or dt <= 0:
        raise ValueError("Positive finite response timestep required")
    rows = np.asarray(samples, dtype=float)
    if (rows.ndim != 2 or rows.shape[1] != 9 or len(rows) < 2 or
            not np.isfinite(rows).all() or rows[0, 0] != 0 or
            np.any(np.diff(rows[:, 0]) <= 0)):
        raise ValueError('Finite monotonic XY trajectory samples required')
    if np.max(np.abs(rows[[0, -1], 3:5])) > 1e-6:
        raise ValueError('Contour response requires stopped endpoint velocities')
    if jerk_bounded and np.max(np.abs(rows[[0, -1], 5:7])) > 1e-6:
        raise ValueError('Jerk-bounded rest requires zero endpoint acceleration')
    end = rows[-1, 0]
    if (not all(map(math.isfinite,(process_start,handover_window))) or
            process_start<0 or process_start>=end or handover_window<0 or
            process_start+handover_window>end):
        raise ValueError('Process and handover windows must lie inside the motion')
    now = np.arange(1, math.ceil((end + .5) / dt) + 1) * dt
    def accelerations(time):
        values = np.column_stack([np.interp(time, rows[:, 0], rows[:, i]) for i in (5, 6)])
        values[(time < 0) | (time >= end)] = 0
        return values
    acceleration = accelerations(now)
    midpoint = accelerations(now - dt / 2)
    positions = np.column_stack([np.interp(now, rows[:, 0], rows[:, i]) for i in (1, 2)]) * 1000
    error = modal_displacement(basis, equilibrium, midpoint, acceleration, frequency_scale, damping, dt)
    during, after = (now >= process_start) & (now <= end), now >= end
    handover = (now >= process_start) & (now <= process_start+handover_window)
    actual_distance = authored_distance_mm(positions + error, geometry)
    command_distance = authored_distance_mm(positions, geometry)
    return dict(frequencyScale=frequency_scale, dampingRatio=damping, dt=dt,
                contourDurationS=float(end-process_start), motionDurationS=float(end),
                processStartTimeS=float(process_start), handoverWindowS=handover_window,
                movingHandoverPeakMm=float(np.linalg.norm(error[handover],axis=1).max()) if handover_window else None,
                peakContourErrorMm=float(actual_distance[during].max()),
                peakCommandDeviationMm=float(command_distance[during].max()),
                peakElasticFollowingMm=float(np.linalg.norm(error, axis=1).max()),
                residualAfterStopMm=float(np.linalg.norm(error[after], axis=1).max()))
