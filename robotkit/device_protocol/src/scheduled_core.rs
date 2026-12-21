//! Fixed-capacity RKD6 scheduled segment execution.
use crate::{Board, ProcessLinkLease};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum QueueError { StaleRevision, Committed, BadBoundary, BadExpectedState, Full, InvalidSegment, LimitViolation, InvalidCommit, Stopped }
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StopReason { Underflow, LinkLost, Abort, Stop, EmergencyStop, DualDriveSkew, ProcessFault }

#[derive(Clone, Copy, Debug)]
pub struct ScheduledSegment<const A: usize> {
    pub plan_id: u64,
    pub t0_ticks: u64,
    pub duration_ticks: u64,
    pub degree: u8,
    /// Each actuator's whole steps: the coefficients are relative to this base. The device adds it in 64-bit floating
    /// point (`base / steps_per_unit + poly`, see `evaluate`), which resolves a position to `|base| * 2^-52` of a step:
    /// a millionth of a step up to 4.5e9 steps (an extruder's lifetime of filament), a thousandth up to 4.5e12.
    /// Zero means the coefficients are absolute.
    pub base_steps: [i64; A],
    pub coefficients: [[f32; 6]; A],
    pub ends_at_rest: bool,
    pub purpose: u8,
}

impl<const A: usize> ScheduledSegment<A> {
    pub fn new(plan_id: u64, t0_ticks: u64, duration_ticks: u64, degree: u8,
               coefficients: [[f32; 6]; A], ends_at_rest: bool) -> Result<Self, QueueError> {
        if A == 0 || A > 64 || plan_id == 0 || duration_ticks == 0 || degree > 5 ||
           !coefficients.iter().flat_map(|v| v.iter()).all(|v| v.is_finite()) {
            return Err(QueueError::InvalidSegment);
        }
        t0_ticks.checked_add(duration_ticks).ok_or(QueueError::InvalidSegment)?;
        Ok(Self { plan_id, t0_ticks, duration_ticks, degree, base_steps: [0; A], coefficients, ends_at_rest, purpose: 0 })
    }
    pub fn new_with_purpose(plan_id: u64, t0_ticks: u64, duration_ticks: u64, degree: u8,
        coefficients: [[f32; 6]; A], ends_at_rest: bool, purpose: u8) -> Result<Self, QueueError> {
        if purpose > 2 { return Err(QueueError::InvalidSegment); }
        let mut segment = Self::new(plan_id, t0_ticks, duration_ticks, degree, coefficients, ends_at_rest)?;
        segment.purpose = purpose;
        Ok(segment)
    }
    /// The segment's polynomials are relative to `base_steps`, whole steps of each actuator.
    pub fn with_base_steps(mut self, base_steps: [i64; A]) -> Self {
        self.base_steps = base_steps;
        self
    }
    pub fn end_ticks(&self) -> u64 { self.t0_ticks + self.duration_ticks }
    /// Position (absolute, in actuator units: the integer base over `steps_per_unit` plus the polynomial's value,
    /// in 64 bits so a position of millions of steps keeps its fraction) and velocity.
    pub fn evaluate(&self, path_ticks: u64, tick_hz: u64, steps_per_unit: &[f64; A]) -> ([f64; A], [f32; A]) {
        let elapsed = path_ticks.saturating_sub(self.t0_ticks).min(self.duration_ticks);
        let tau = elapsed as f32 / tick_hz as f32;
        let mut position = [0.0f64; A];
        let mut velocity = [0.0; A];
        for a in 0..A {
            let c = &self.coefficients[a];
            let mut q = c[self.degree as usize];
            for k in (0..self.degree as usize).rev() { q = q * tau + c[k]; }
            position[a] = self.base_steps[a] as f64 / steps_per_unit[a] + q as f64;
            if self.degree != 0 {
                let mut v = self.degree as f32 * c[self.degree as usize];
                for k in (1..self.degree as usize).rev() { v = v * tau + k as f32 * c[k]; }
                velocity[a] = v;
            }
        }
        (position, velocity)
    }
    pub fn acceleration(&self, path_ticks: u64, tick_hz: u64) -> [f32; A] {
        let elapsed = path_ticks.saturating_sub(self.t0_ticks).min(self.duration_ticks);
        let tau = elapsed as f32 / tick_hz as f32;
        let mut acceleration = [0.0; A];
        if self.degree >= 2 {
            for a in 0..A {
                let c = &self.coefficients[a];
                let d = self.degree as usize;
                let mut value = (d * (d - 1)) as f32 * c[d];
                for k in (2..d).rev() { value = value * tau + (k * (k - 1)) as f32 * c[k]; }
                acceleration[a] = value;
            }
        }
        acceleration
    }
}

/// Per-actuator kinematic and position limits enforced on the device.
#[derive(Clone, Copy, Debug)]
pub struct ActuatorLimits<const A: usize> {
    pub max_velocity: [f32; A],
    pub max_acceleration: [f32; A],
    pub lower: [f64; A],
    pub upper: [f64; A],
    pub overtravel: [f64; A],
    pub steps_per_unit: [f64; A],
}

/// Checks whether a power-basis polynomial `sum_{k=0..=degree} a[k] * u^k` stays within `[lo, hi]`
/// for all `u` in `[0, 1]`, using Bernstein convex hulls and de Casteljau subdivision.
fn polynomial_within_bounds(a: &[f64; 6], degree: usize, lo: f64, hi: f64) -> bool {
    const BINOM: [[f64; 6]; 6] = [
        [1.0, 0.0, 0.0, 0.0, 0.0, 0.0],
        [1.0, 1.0, 0.0, 0.0, 0.0, 0.0],
        [1.0, 2.0, 1.0, 0.0, 0.0, 0.0],
        [1.0, 3.0, 3.0, 1.0, 0.0, 0.0],
        [1.0, 4.0, 6.0, 4.0, 1.0, 0.0],
        [1.0, 5.0, 10.0, 10.0, 5.0, 1.0],
    ];
    let mut b = [0.0f64; 6];
    for i in 0..=degree {
        let mut sum = 0.0;
        for k in 0..=i {
            sum += a[k] * (BINOM[i][k] / BINOM[degree][k]);
        }
        if !sum.is_finite() { return false; }
        b[i] = sum;
    }
    if degree <= 1 {
        return b[0] >= lo && b[0] <= hi && b[degree] >= lo && b[degree] <= hi;
    }
    const MAX_DEPTH: u8 = 12;
    const MAX_ITERS: usize = 64;
    let mut stack = [([0.0f64; 6], 0u8); 16];
    let mut top = 1usize;
    stack[0] = (b, 0);
    let mut iters = 0usize;
    while top > 0 {
        top -= 1;
        let (cur, depth) = stack[top];
        if cur[0] < lo || cur[0] > hi || cur[degree] < lo || cur[degree] > hi {
            return false;
        }
        let mut min_v = cur[0];
        let mut max_v = cur[0];
        for &v in &cur[1..=degree] {
            if v < min_v { min_v = v; }
            if v > max_v { max_v = v; }
        }
        if min_v >= lo && max_v <= hi {
            continue;
        }
        if depth >= MAX_DEPTH || iters >= MAX_ITERS || top + 2 > stack.len() {
            return false;
        }
        iters += 1;
        let mut work = cur;
        let mut left = [0.0f64; 6];
        let mut right = [0.0f64; 6];
        left[0] = work[0];
        right[degree] = work[degree];
        for r in 1..=degree {
            for i in 0..=(degree - r) {
                work[i] = 0.5 * (work[i] + work[i + 1]);
            }
            left[r] = work[0];
            right[degree - r] = work[degree - r];
        }
        stack[top] = (right, depth + 1);
        stack[top + 1] = (left, depth + 1);
        top += 2;
    }
    true
}

pub struct ScheduledCore<const A: usize, const CAP: usize> {
    tick_hz: u64,
    max_velocity: [f32; A],
    max_acceleration: [f32; A],
    lower: [f64; A],
    upper: [f64; A],
    overtravel: [f64; A],
    /// Steps per actuator unit: what turns a segment's integer base into a position.
    steps_per_unit: [f64; A],
    link_loss_ticks: u64,
    segments: [Option<ScheduledSegment<A>>; CAP],
    len: usize,
    revision: u64,
    replace_after: u64,
    expected_start_position: [f64; A],
    committed_until: u64,
    path_clock: u64,
    path_fraction: f32,
    rate: f32,
    target_rate: f32,
    last_device_tick: u64,
    last_frame_tick: u64,
    position: [f64; A],
    velocity: [f32; A],
    last_purpose: u8,
    stopping: Option<StopReason>,
    stopped: bool,
    underflow: bool,
    abort_at_end: bool,
}

impl<const A: usize, const CAP: usize> ScheduledCore<A, CAP> {
    pub fn new(tick_hz: u64, limits: ActuatorLimits<A>, link_loss_ticks: u64) -> Self {
        assert!(A > 0 && A <= 64 && CAP > 0 && tick_hz > 0 &&
                limits.steps_per_unit.iter().all(|v| v.is_finite() && *v > 0.0) &&
                limits.max_velocity.iter().all(|v| v.is_finite() && *v > 0.0) &&
                limits.max_acceleration.iter().all(|a| a.is_finite() && *a > 0.0) &&
                limits.lower.iter().zip(limits.upper.iter()).all(|(lo, hi)| lo.is_finite() && hi.is_finite() && lo < hi) &&
                limits.overtravel.iter().all(|o| o.is_finite() && *o >= 0.0));
        Self { tick_hz, max_velocity: limits.max_velocity, max_acceleration: limits.max_acceleration,
            lower: limits.lower, upper: limits.upper, overtravel: limits.overtravel,
            steps_per_unit: limits.steps_per_unit, link_loss_ticks,
            segments: [None; CAP], len: 0, revision: 0, replace_after: 0,
            expected_start_position: [0.0; A], committed_until: 0,
            path_clock: 0, path_fraction: 0.0, rate: 1.0, target_rate: 1.0,
            last_device_tick: 0, last_frame_tick: 0, position: [0.0; A], velocity: [0.0; A],
            last_purpose: 0, stopping: None, stopped: false, underflow: false, abort_at_end: false }
    }
    fn bounds_for_purpose(&self, a: usize, purpose: u8) -> (f64, f64) {
        if purpose == 2 {
            (self.lower[a] - self.overtravel[a], self.upper[a] + self.overtravel[a])
        } else {
            (self.lower[a], self.upper[a])
        }
    }
    fn clamp_and_emit<B: Board>(&mut self, board: &mut B, a: usize, position: f64, velocity: f32, purpose: u8) {
        let (lo, hi) = self.bounds_for_purpose(a, purpose);
        let clamped = position.clamp(lo, hi);
        let mut vel = velocity.clamp(-self.max_velocity[a], self.max_velocity[a]);
        if (position > hi && vel > 0.0) || (position < lo && vel < 0.0) {
            vel = 0.0;
        }
        self.position[a] = clamped;
        self.velocity[a] = vel;
        board.position_target(a, self.position[a]);
        board.velocity_target(a, self.velocity[a]);
    }
    fn validate_segment_limits(&self, segment: &ScheduledSegment<A>) -> Result<(), QueueError> {
        let duration_s = segment.duration_ticks as f64 / self.tick_hz as f64;
        let d = segment.degree as usize;
        const POS_EPS: f64 = 1e-5;
        for a in 0..A {
            let base = segment.base_steps[a] as f64 / self.steps_per_unit[a];
            let c = &segment.coefficients[a];
            let (lo, hi) = self.bounds_for_purpose(a, segment.purpose);
            let q0 = base + f64::from(c[0]);
            if !q0.is_finite() { return Err(QueueError::InvalidSegment); }
            let step_tol = if self.steps_per_unit[a] > 1.0 {
                (1.0 / self.steps_per_unit[a]).min((hi - lo) * 0.01)
            } else {
                0.0
            };
            if q0 < lo - step_tol - POS_EPS || q0 > hi + step_tol + POS_EPS {
                return Err(QueueError::LimitViolation);
            }
            let eff_lo = lo.min(q0) - POS_EPS;
            let eff_hi = hi.max(q0) + POS_EPS;
            let mut pos_poly = [0.0f64; 6];
            let mut t_pow = 1.0f64;
            for k in 0..=d {
                pos_poly[k] = f64::from(c[k]) * t_pow;
                t_pow *= duration_s;
            }
            if !polynomial_within_bounds(&pos_poly, d, eff_lo - base, eff_hi - base) {
                return Err(QueueError::LimitViolation);
            }
            if d >= 1 {
                let mut vel_poly = [0.0f64; 6];
                let mut t_pow = 1.0f64;
                for k in 1..=d {
                    vel_poly[k - 1] = (k as f64) * f64::from(c[k]) * t_pow;
                    t_pow *= duration_s;
                }
                let max_v = f64::from(self.max_velocity[a]);
                let vel_bound = max_v + max_v.max(1.0) * 1e-4;
                if !polynomial_within_bounds(&vel_poly, d - 1, -vel_bound, vel_bound) {
                    return Err(QueueError::LimitViolation);
                }
            }
        }
        Ok(())
    }
    pub fn revision(&self) -> u64 { self.revision }
    pub fn committed_until(&self) -> u64 { self.committed_until }
    /// End of the last segment held: the boundaries received so far, or 0 when none is held.
    pub fn received_until(&self) -> u64 {
        if self.len == 0 { 0 } else { self.segments[self.len - 1].as_ref().unwrap().end_ticks() }
    }
    pub fn path_clock(&self) -> u64 { self.path_clock }
    pub fn rate(&self) -> f32 { self.rate }
    pub fn underflow(&self) -> bool { self.underflow }
    pub fn stop_reason(&self) -> Option<StopReason> { self.stopping }
    pub fn is_stopped(&self) -> bool { self.stopped }
    pub fn remaining_capacity(&self) -> usize { CAP - self.len }
    pub fn positions(&self) -> [f64; A] { self.position }
    pub fn velocities(&self) -> [f32; A] { self.velocity }
    pub fn executing_purpose(&self) -> Option<u8> {
        if self.stopped { return None; }
        for segment in self.segments[..self.committed_len()].iter().flatten() {
            if self.path_clock >= segment.t0_ticks && self.path_clock <= segment.end_ticks() {
                return Some(segment.purpose);
            }
        }
        None
    }
    pub fn executing_plan_id(&self) -> u64 {
        for segment in self.segments[..self.committed_len()].iter().flatten() {
            if self.path_clock >= segment.t0_ticks && self.path_clock <= segment.end_ticks() {
                return segment.plan_id;
            }
        }
        0
    }
    pub fn executing_segment(&self) -> u16 {
        for (index, segment) in self.segments[..self.committed_len()].iter().flatten().enumerate() {
            if self.path_clock >= segment.t0_ticks && self.path_clock <= segment.end_ticks() {
                return index as u16;
            }
        }
        0
    }
    fn committed_len(&self) -> usize {
        // By reference: a segment is a kilobyte, and this runs several times a tick over the whole queue.
        self.segments[..self.len].iter().take_while(|s|
            s.as_ref().unwrap().end_ticks() <= self.committed_until).count()
    }
    pub fn note_host_frame(&mut self, now_ticks: u64) { self.last_frame_tick = now_ticks; }
    pub fn initialize_clock(&mut self, now_ticks: u64) {
        self.last_device_tick = now_ticks;
        self.last_frame_tick = now_ticks;
        self.path_clock = now_ticks;
    }
    pub fn queue_begin(&mut self, revision: u64, replace_after: u64) -> Result<(), QueueError> {
        if self.stopping.is_some() &&
            !(self.stopped && self.stopping == Some(StopReason::Stop)) {
            return Err(QueueError::Stopped);
        }
        if revision <= self.revision { return Err(QueueError::StaleRevision); }
        if replace_after < self.committed_until { return Err(QueueError::Committed); }
        if replace_after < self.path_clock { return Err(QueueError::BadBoundary); }
        let mut keep = 0;
        while keep < self.len && self.segments[keep].unwrap().end_ticks() <= replace_after { keep += 1; }
        if keep < self.len && self.segments[keep].unwrap().t0_ticks != replace_after {
            return Err(QueueError::BadBoundary);
        }
        self.expected_start_position = if keep == 0 { self.position } else {
            let previous = self.segments[keep - 1].unwrap();
            previous.evaluate(previous.end_ticks(), self.tick_hz, &self.steps_per_unit).0
        };
        for slot in &mut self.segments[keep..] { *slot = None; }
        self.len = keep;
        self.revision = revision;
        self.replace_after = replace_after;
        if self.stopping == Some(StopReason::Stop) {
            self.stopping = None;
            self.stopped = false;
            self.rate = 1.0;
            self.target_rate = 1.0;
            self.last_purpose = 0;
        }
        Ok(())
    }
    /// After a normal Stop, a new queue starts at the held physical counters.
    /// Rebase time so the first tick excludes the interval spent stopped.
    pub fn prepare_stopped_queue(&mut self, now_ticks: u64, positions: [f64; A])
        -> Result<(), QueueError> {
        if !self.stopped || self.stopping != Some(StopReason::Stop) || self.len != 0 ||
            self.velocity.iter().any(|v| v.abs() > 1e-6) {
            return Err(QueueError::Stopped);
        }
        if !positions.iter().all(|v| v.is_finite()) {
            return Err(QueueError::BadExpectedState);
        }
        self.position = positions;
        self.initialize_clock(now_ticks);
        Ok(())
    }
    pub fn queue_begin_with_state(&mut self, revision: u64, replace_after: u64,
                                  expected_position: [f64; A], expected_velocity: [f32; A])
                                  -> Result<(), QueueError> {
        if !expected_position.iter().all(|v| v.is_finite()) ||
           !expected_velocity.iter().all(|v| v.is_finite()) {
            return Err(QueueError::BadExpectedState);
        }
        let mut anchor = (self.position, self.velocity);
        for segment in self.segments[..self.len].iter().flatten() {
            if segment.end_ticks() == replace_after {
                anchor = segment.evaluate(replace_after, self.tick_hz, &self.steps_per_unit);
                if segment.ends_at_rest { anchor.1.fill(0.0); }
                break;
            }
        }
        if (0..A).any(|a| (expected_position[a] - anchor.0[a]).abs() > 1e-4 ||
                           (expected_velocity[a] - anchor.1[a]).abs() > 1e-4) {
            return Err(QueueError::BadExpectedState);
        }
        self.queue_begin(revision, replace_after)
    }
    pub fn push_segment(&mut self, segment: ScheduledSegment<A>) -> Result<(), QueueError> {
        if segment.purpose > 2 { return Err(QueueError::InvalidSegment); }
        if self.len == CAP { return Err(QueueError::Full); }
        if self.len == 0 {
            if segment.t0_ticks != self.replace_after || segment.t0_ticks < self.path_clock {
                return Err(QueueError::BadBoundary);
            }
            let (start_position, _) = segment.evaluate(segment.t0_ticks, self.tick_hz, &self.steps_per_unit);
            if (0..A).any(|a| (start_position[a] - self.expected_start_position[a]).abs() > 1e-4) {
                return Err(QueueError::BadBoundary);
            }
        } else {
            let previous = self.segments[self.len - 1].unwrap();
            if segment.t0_ticks != previous.end_ticks() { return Err(QueueError::BadBoundary); }
            let (end_position, _) = previous.evaluate(previous.end_ticks(), self.tick_hz, &self.steps_per_unit);
            let (start_position, _) = segment.evaluate(segment.t0_ticks, self.tick_hz, &self.steps_per_unit);
            if (0..A).any(|a| (end_position[a] - start_position[a]).abs() > 1e-4) {
                return Err(QueueError::BadBoundary);
            }
        }
        self.validate_segment_limits(&segment)?;
        self.segments[self.len] = Some(segment);
        self.len += 1;
        Ok(())
    }
    pub fn push_segment_for_revision(&mut self, revision: u64,
                                     segment: ScheduledSegment<A>) -> Result<(), QueueError> {
        if revision != self.revision { return Err(QueueError::StaleRevision); }
        self.push_segment(segment)
    }
    pub fn commit(&mut self, through_ticks: u64) -> Result<(), QueueError> {
        if through_ticks < self.committed_until || self.len == 0 ||
           through_ticks > self.segments[self.len - 1].as_ref().unwrap().end_ticks() ||
           !self.segments[..self.len].iter().any(|s| s.unwrap().end_ticks() == through_ticks) {
            return Err(QueueError::InvalidCommit);
        }
        self.committed_until = through_ticks;
        Ok(())
    }
    pub fn hold(&mut self) { self.target_rate = 0.0; }
    pub fn resume(&mut self) { if self.stopping.is_none() { self.target_rate = 1.0; } }
    pub fn abort(&mut self) {
        let committed_len = self.committed_len();
        if committed_len != 0 {
            let final_segment = self.segments[committed_len - 1].as_ref().unwrap();
            let remaining = final_segment.end_ticks().saturating_sub(self.path_clock) as f32 /
                self.tick_hz as f32;
            let braking = self.velocity.iter().enumerate().fold(0.0f32, |t, (a, v)|
                t.max(v.abs() / self.max_acceleration[a]));
            if final_segment.ends_at_rest && remaining <= braking {
                self.abort_at_end = true;
                return;
            }
        }
        self.stop(StopReason::Abort);
    }
    pub fn stop(&mut self, reason: StopReason) {
        // A commanded stop cannot clear the fault that prevents re-energizing outputs.
        if matches!(reason, StopReason::Stop | StopReason::Abort) &&
            self.stopping.is_some_and(|prior| !matches!(prior, StopReason::Stop | StopReason::Abort)) {
            return;
        }
        self.stopping = Some(reason);
        self.target_rate = 0.0;
        self.abort_at_end = false;
        self.len = 0;
        self.committed_until = 0;
        self.segments.fill(None);
    }
    pub fn emergency_stop<B: Board>(&mut self, board: &mut B) {
        self.stop(StopReason::EmergencyStop);
        self.velocity.fill(0.0);
        board.stop_all();
        self.stopped = true;
    }
    /// Bounded lease multiplier for keep-on-stop process channels when the host stops sending frames.
    pub const KEEP_ON_STOP_LEASE_MULTIPLIER: u64 = 10;

    pub fn tick<B: Board>(&mut self, board: &mut B) {
        self.tick_with_process(board, ProcessLinkLease::None);
    }

    /// Process event policy may require a host link lease while motion is at rest or stopped.
    pub fn tick_with_process<B: Board>(&mut self, board: &mut B, process_lease: ProcessLinkLease) {
        let now = board.now_ticks();
        let process_limit = match process_lease {
            ProcessLinkLease::None => None,
            ProcessLinkLease::Standard => Some(self.link_loss_ticks),
            ProcessLinkLease::Extended => Some(self.link_loss_ticks.saturating_mul(Self::KEEP_ON_STOP_LEASE_MULTIPLIER)),
        };
        // Active process outputs still need a bounded host lease even at rest or after a commanded stop.
        if let Some(limit) = process_limit {
            if matches!(self.stopping, None | Some(StopReason::Stop | StopReason::Abort)) &&
                now.saturating_sub(self.last_frame_tick) > limit {
                self.stop(StopReason::LinkLost);
            }
        }
        if self.stopped { return; }
        if now < self.last_device_tick { self.stop(StopReason::LinkLost); }
        let dt_ticks = now.saturating_sub(self.last_device_tick);
        self.last_device_tick = now;
        let dt = dt_ticks as f32 / self.tick_hz as f32;
        let committed_len = self.committed_len();
        let active_motion = committed_len > 0 && {
            let last = self.segments[committed_len - 1].as_ref().unwrap();
            self.path_clock < last.end_ticks() || !last.ends_at_rest
        };
        if self.stopping.is_none() && active_motion &&
           now.saturating_sub(self.last_frame_tick) > self.link_loss_ticks {
            self.stop(StopReason::LinkLost);
        }
        if self.stopping.is_some() {
            let mut moving = false;
            let purpose = self.last_purpose;
            for a in 0..A {
                let old = self.velocity[a];
                let decel = self.max_acceleration[a] * dt;
                let new = if old > 0.0 { (old - decel).max(0.0) } else { (old + decel).min(0.0) };
                let proposed = self.position[a] + f64::from((old + new) * 0.5 * dt);
                let (lo, hi) = self.bounds_for_purpose(a, purpose);
                let clamped = proposed.clamp(lo, hi);
                let vel = if clamped != proposed { 0.0 } else { new };
                self.clamp_and_emit(board, a, proposed, vel, purpose);
                moving |= self.velocity[a] != 0.0;
            }
            if !moving && !self.stopped { board.stop_all(); self.stopped = true; }
            return;
        }
        if self.committed_len() == 0 {
            self.path_clock = self.path_clock.saturating_add(dt_ticks);
            return;
        }
        let mut rate_step = 1.0f32;
        for segment in self.segments[..self.committed_len()].iter().flatten() {
            if self.path_clock <= segment.end_ticks() {
                let (_, path_velocity) = segment.evaluate(self.path_clock, self.tick_hz, &self.steps_per_unit);
                let path_acceleration = segment.acceleration(self.path_clock, self.tick_hz);
                for a in 0..A {
                    // On HOLD, spend the actuator's acceleration budget on
                    // braking even when the authored path is accelerating at
                    // its limit. A zero residual margin would leave rate=1.
                    let margin = if self.target_rate < self.rate {
                        (self.max_acceleration[a] + path_acceleration[a] *
                            self.rate * self.rate * path_velocity[a].signum())
                            .clamp(0.05 * self.max_acceleration[a], self.max_acceleration[a])
                    } else {
                        (self.max_acceleration[a] -
                            path_acceleration[a].abs() * self.rate * self.rate).max(0.0)
                    };
                    rate_step = rate_step.min(0.9 * margin / path_velocity[a].abs().max(1e-6) * dt);
                }
                break;
            }
        }
                if self.rate < self.target_rate { self.rate = (self.rate + rate_step).min(self.target_rate); }
        else { self.rate = if self.rate - self.target_rate <= rate_step + 1e-5 {
            self.target_rate
        } else { self.rate - rate_step }; }
        let advance = dt_ticks as f32 * self.rate + self.path_fraction;
        let whole = advance as u64;
        self.path_fraction = advance - whole as f32;
        self.path_clock = self.path_clock.saturating_add(whole);
        // Retire completed committed segments so a small device queue can stream
        // plans longer than its physical capacity. Keep the final segment until
        // its at-rest or underflow decision has been made below.
        while self.committed_len() > 1 && self.segments[0].as_ref().unwrap().end_ticks() < self.path_clock &&
            self.segments[0].as_ref().unwrap().end_ticks() <= self.committed_until {
            self.segments.copy_within(1..self.len, 0);
            self.len -= 1;
            self.segments[self.len] = None;
        }
        let mut current = None;
        let committed_len = self.committed_len();
        for segment in self.segments[..committed_len].iter().flatten() {
            if self.path_clock < segment.t0_ticks {
                let (position, _) = segment.evaluate(segment.t0_ticks, self.tick_hz, &self.steps_per_unit);
                let purpose = segment.purpose;
                self.last_purpose = purpose;
                for a in 0..A { self.clamp_and_emit(board, a, position[a], 0.0, purpose); }
                return;
            }
            if self.path_clock <= segment.end_ticks() { current = Some(*segment); break; }
        }
        if let Some(segment) = current {
            let (position, velocity) = segment.evaluate(self.path_clock, self.tick_hz, &self.steps_per_unit);
            let purpose = segment.purpose;
            self.last_purpose = purpose;
            let end_rest = self.path_clock == segment.end_ticks() && segment.ends_at_rest;
            for a in 0..A {
                let target_vel = if end_rest { 0.0 } else { velocity[a] * self.rate };
                self.clamp_and_emit(board, a, position[a], target_vel, purpose);
            }
            if self.abort_at_end && self.path_clock >= self.segments[committed_len - 1].as_ref().unwrap().end_ticks() {
                self.stop(StopReason::Abort);
                board.stop_all();
                self.stopped = true;
            }
        } else if committed_len != 0 {
            let final_segment = *self.segments[committed_len - 1].as_ref().unwrap();
            if final_segment.ends_at_rest {
                let (position, _) = final_segment.evaluate(final_segment.end_ticks(), self.tick_hz, &self.steps_per_unit);
                let purpose = final_segment.purpose;
                self.last_purpose = purpose;
                for a in 0..A { self.clamp_and_emit(board, a, position[a], 0.0, purpose); }
                if committed_len == self.len {
                    self.segments.fill(None);
                    self.len = 0;
                }
                if self.abort_at_end {
                    self.stop(StopReason::Abort);
                    board.stop_all();
                    self.stopped = true;
                }
            } else {
                self.underflow = true;
                self.stop(StopReason::Underflow);
            }
        }
    }
}
