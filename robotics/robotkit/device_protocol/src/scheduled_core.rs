//! Fixed-capacity RKD6 scheduled segment execution.
use crate::path_clock::{Jet, OwnerClock};

mod execution;
mod queue;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum QueueError {
    StaleRevision,
    Committed,
    BadBoundary,
    BadExpectedState,
    Full,
    InvalidSegment,
    LimitViolation,
    InvalidCommit,
    InvalidClock,
    Stopped,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StopReason {
    Underflow,
    LinkLost,
    Abort,
    Stop,
    EmergencyStop,
    DualDriveSkew,
    ProcessFault,
}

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
    pub fn new(
        plan_id: u64,
        t0_ticks: u64,
        duration_ticks: u64,
        degree: u8,
        coefficients: [[f32; 6]; A],
        ends_at_rest: bool,
    ) -> Result<Self, QueueError> {
        if A == 0
            || A > 64
            || plan_id == 0
            || duration_ticks == 0
            || degree > 5
            || !coefficients.iter().flat_map(|v| v.iter()).all(|v| v.is_finite())
        {
            return Err(QueueError::InvalidSegment);
        }
        t0_ticks.checked_add(duration_ticks).ok_or(QueueError::InvalidSegment)?;
        Ok(Self {
            plan_id,
            t0_ticks,
            duration_ticks,
            degree,
            base_steps: [0; A],
            coefficients,
            ends_at_rest,
            purpose: 0,
        })
    }
    pub fn new_with_purpose(
        plan_id: u64,
        t0_ticks: u64,
        duration_ticks: u64,
        degree: u8,
        coefficients: [[f32; 6]; A],
        ends_at_rest: bool,
        purpose: u8,
    ) -> Result<Self, QueueError> {
        if purpose > 2 {
            return Err(QueueError::InvalidSegment);
        }
        let mut segment = Self::new(plan_id, t0_ticks, duration_ticks, degree, coefficients, ends_at_rest)?;
        segment.purpose = purpose;
        Ok(segment)
    }
    /// The segment's polynomials are relative to `base_steps`, whole steps of each actuator.
    pub fn with_base_steps(mut self, base_steps: [i64; A]) -> Self {
        self.base_steps = base_steps;
        self
    }
    pub fn end_ticks(&self) -> u64 {
        self.t0_ticks + self.duration_ticks
    }
    /// Position (absolute, in actuator units: the integer base over `steps_per_unit` plus the polynomial's value,
    /// in 64 bits so a position of millions of steps keeps its fraction and long high-ratio moves do not lose
    /// seam precision in binary32 Horner evaluation) and velocity.
    pub fn evaluate(&self, path_ticks: u64, tick_hz: u64, steps_per_unit: &[f64; A]) -> ([f64; A], [f32; A]) {
        let elapsed = path_ticks.saturating_sub(self.t0_ticks).min(self.duration_ticks);
        let tau = elapsed as f64 / tick_hz as f64;
        let mut position = [0.0f64; A];
        let mut velocity = [0.0; A];
        for a in 0..A {
            let c = &self.coefficients[a];
            let mut q = c[self.degree as usize] as f64;
            for k in (0..self.degree as usize).rev() {
                q = q * tau + c[k] as f64;
            }
            position[a] = self.base_steps[a] as f64 / steps_per_unit[a] + q;
            if self.degree != 0 {
                let mut v = self.degree as f64 * c[self.degree as usize] as f64;
                for k in (1..self.degree as usize).rev() {
                    v = v * tau + k as f64 * c[k] as f64;
                }
                velocity[a] = v as f32;
            }
        }
        (position, velocity)
    }
    /// Evaluate the existing local polynomial at a fractional source tick.
    /// Absolute clock origins never enter floating-point arithmetic.
    pub fn evaluate_fractional(
        &self,
        path_ticks: u64,
        fraction: f64,
        tick_hz: u64,
        steps_per_unit: &[f64; A],
    ) -> ([f64; A], [f64; A]) {
        let elapsed = if path_ticks < self.t0_ticks {
            0.0
        } else {
            (path_ticks - self.t0_ticks).min(self.duration_ticks) as f64 + fraction
        }
        .min(self.duration_ticks as f64);
        let tau = elapsed / tick_hz as f64;
        let mut position = [0.0; A];
        let mut velocity = [0.0; A];
        for a in 0..A {
            let c = &self.coefficients[a];
            let d = self.degree as usize;
            let mut q = c[d] as f64;
            for k in (0..d).rev() {
                q = q * tau + c[k] as f64;
            }
            position[a] = self.base_steps[a] as f64 / steps_per_unit[a] + q;
            if d != 0 {
                let mut v = d as f64 * c[d] as f64;
                for k in (1..d).rev() {
                    v = v * tau + k as f64 * c[k] as f64;
                }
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
            for (value_out, c) in acceleration.iter_mut().zip(&self.coefficients) {
                let d = self.degree as usize;
                let mut value = (d * (d - 1)) as f32 * c[d];
                for k in (2..d).rev() {
                    value = value * tau + (k * (k - 1)) as f32 * c[k];
                }
                *value_out = value;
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
        if !sum.is_finite() {
            return false;
        }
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
            if v < min_v {
                min_v = v;
            }
            if v > max_v {
                max_v = v;
            }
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

/// The host's continuous certificate must cover the actual submitted source
/// coefficients and all rate-filter derivative terms before this commit.
#[derive(Clone, Copy, Debug)]
pub struct PublishedClockPolicy {
    pub width_periods: u16,
    pub owner_period_ticks: u32,
    pub primary_until_ticks: u64,
}

/// Opaque ownership of a physically Held source, including sub-tick position.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct HeldPathToken {
    pub queue_revision: u64,
    pub control_revision: u64,
    pub plan_id: u64,
    pub path_ticks: u64,
    pub fraction_bits: u64,
}
struct HeldRestart<const A: usize> {
    token: HeldPathToken,
    purpose: Option<u8>,
    segment: u16,
    maximum_position_step: [f64; A],
    keep_held: bool,
}

struct PublishedClock {
    clock: OwnerClock<{ crate::device_wire6::MAX_PATH_CLOCK_WIDTH_PERIODS as usize }>,
    primary_until: u64,
    support_until: u64,
    end_is_rest: bool,
    hold_latched: bool,
    discard_at_rest: bool,
    rest_hold: bool,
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
    published_clock: Option<PublishedClock>,
    control_revision: u64,
    held_restart: Option<HeldRestart<A>>,
    fresh_source: bool,
    restart_release_pending: bool,
    restart_release_ready: bool,
    requested_feed: f64,
    clock_required: bool,
    declared_window: Option<(PublishedClockPolicy, u64)>,
}

impl<const A: usize, const CAP: usize> ScheduledCore<A, CAP> {
    pub fn new(tick_hz: u64, limits: ActuatorLimits<A>, link_loss_ticks: u64) -> Self {
        assert!(
            A > 0
                && A <= 64
                && CAP > 0
                && tick_hz > 0
                && limits.steps_per_unit.iter().all(|v| v.is_finite() && *v > 0.0)
                && limits.max_velocity.iter().all(|v| v.is_finite() && *v > 0.0)
                && limits.max_acceleration.iter().all(|a| a.is_finite() && *a > 0.0)
                && limits
                    .lower
                    .iter()
                    .zip(limits.upper.iter())
                    .all(|(lo, hi)| lo.is_finite() && hi.is_finite() && lo < hi)
                && limits.overtravel.iter().all(|o| o.is_finite() && *o >= 0.0)
        );
        Self {
            tick_hz,
            max_velocity: limits.max_velocity,
            max_acceleration: limits.max_acceleration,
            lower: limits.lower,
            upper: limits.upper,
            overtravel: limits.overtravel,
            steps_per_unit: limits.steps_per_unit,
            link_loss_ticks,
            segments: [None; CAP],
            len: 0,
            revision: 0,
            replace_after: 0,
            expected_start_position: [0.0; A],
            committed_until: 0,
            path_clock: 0,
            path_fraction: 0.0,
            rate: 1.0,
            target_rate: 1.0,
            last_device_tick: 0,
            last_frame_tick: 0,
            position: [0.0; A],
            velocity: [0.0; A],
            last_purpose: 0,
            stopping: None,
            stopped: false,
            underflow: false,
            abort_at_end: false,
            published_clock: None,
            control_revision: 0,
            held_restart: None,
            fresh_source: false,
            restart_release_pending: false,
            restart_release_ready: false,
            requested_feed: 1.0,
            clock_required: false,
            declared_window: None,
        }
    }
    fn bounds_for_purpose(&self, a: usize, purpose: u8) -> (f64, f64) {
        if purpose == 2 {
            (self.lower[a] - self.overtravel[a], self.upper[a] + self.overtravel[a])
        } else {
            (self.lower[a], self.upper[a])
        }
    }
    fn position_limit_margin(&self, a: usize, lo: f64, hi: f64) -> f64 {
        const POS_EPS: f64 = 1e-5;
        let step_tol =
            if self.steps_per_unit[a] > 1.0 { (1.0 / self.steps_per_unit[a]).min((hi - lo) * 0.01) } else { 0.0 };
        step_tol + POS_EPS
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
            if !q0.is_finite() {
                return Err(QueueError::InvalidSegment);
            }
            let margin = self.position_limit_margin(a, lo, hi);
            if q0 < lo - margin || q0 > hi + margin {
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
    pub fn revision(&self) -> u64 {
        self.revision
    }
    pub fn committed_until(&self) -> u64 {
        self.committed_until
    }
    /// End of the last segment held: the boundaries received so far, or 0 when none is held.
    pub fn received_until(&self) -> u64 {
        if self.len == 0 {
            0
        } else {
            self.segments[self.len - 1].as_ref().map_or(0, ScheduledSegment::end_ticks)
        }
    }
    pub fn path_clock(&self) -> u64 {
        self.path_clock
    }
    pub fn rate(&self) -> f32 {
        self.rate
    }
    pub fn clock_hold_requested(&self) -> bool {
        self.published_clock.as_ref().is_some_and(|p| p.hold_latched)
    }
    pub fn clock_rate_jet(&self) -> Option<Jet> {
        self.published_clock.as_ref().map(|p| {
            if p.rest_hold || self.held_restart.is_some() {
                Jet { rate: 0.0, first: 0.0, second: 0.0, third: 0.0 }
            } else {
                p.clock.state()
            }
        })
    }
    pub fn path_fraction(&self) -> f64 {
        self.published_clock.as_ref().map_or(self.path_fraction as f64, |p| p.clock.cursor().fraction_ticks)
    }
    pub fn control_revision(&self) -> u64 {
        self.control_revision
    }
    pub fn clock_source_revision(&self) -> Option<u64> {
        self.published_clock
            .as_ref()
            .map(|_| self.held_restart.as_ref().map_or(self.revision, |r| r.token.queue_revision))
    }
    pub fn underflow(&self) -> bool {
        self.underflow
    }
    pub fn stop_reason(&self) -> Option<StopReason> {
        self.stopping
    }
    pub fn is_stopped(&self) -> bool {
        self.stopped
    }
    pub fn remaining_capacity(&self) -> usize {
        CAP - self.len
    }
    pub fn positions(&self) -> [f64; A] {
        self.position
    }
    pub fn velocities(&self) -> [f32; A] {
        self.velocity
    }
    pub fn executing_purpose(&self) -> Option<u8> {
        if let Some(restart) = self.held_restart.as_ref() {
            return restart.purpose;
        }
        if self.stopped {
            return None;
        }
        for segment in self.segments[..self.committed_len()].iter().flatten() {
            if self.path_clock >= segment.t0_ticks && self.path_clock <= segment.end_ticks() {
                return Some(segment.purpose);
            }
        }
        None
    }
    pub fn executing_plan_id(&self) -> u64 {
        if let Some(restart) = self.held_restart.as_ref() {
            return restart.token.plan_id;
        }
        if self.rate == 0.0 && self.published_clock.is_some() && self.committed_len() != 0 {
            if let Some(first) = self.segments[0].as_ref() {
                if self.path_clock < first.t0_ticks {
                    return first.plan_id;
                }
            }
        }
        for segment in self.segments[..self.committed_len()].iter().flatten() {
            if self.path_clock >= segment.t0_ticks && self.path_clock <= segment.end_ticks() {
                return segment.plan_id;
            }
        }
        0
    }
    pub fn executing_segment(&self) -> u16 {
        if let Some(restart) = self.held_restart.as_ref() {
            return restart.segment;
        }
        for (index, segment) in self.segments[..self.committed_len()].iter().flatten().enumerate() {
            if self.path_clock >= segment.t0_ticks && self.path_clock <= segment.end_ticks() {
                return index as u16;
            }
        }
        0
    }
    fn committed_len(&self) -> usize {
        // By reference: a segment is a kilobyte, and this runs several times a tick over the whole queue.
        self.segments[..self.len]
            .iter()
            .take_while(|s| s.as_ref().is_some_and(|seg| seg.end_ticks() <= self.committed_until))
            .count()
    }
    pub fn note_host_frame(&mut self, now_ticks: u64) {
        self.last_frame_tick = now_ticks;
    }
    /// A new core starts where the motors stand (their counters, in device coordinates), not at zero: a session may open
    /// on a machine that has moved. Only before any queue.
    pub fn start_at(&mut self, positions: [f64; A]) -> Result<(), QueueError> {
        if self.len != 0 || self.revision != 0 || self.stopped || self.stopping.is_some() {
            return Err(QueueError::Stopped);
        }
        if !positions.iter().all(|v| v.is_finite()) {
            return Err(QueueError::BadExpectedState);
        }
        self.position = positions;
        self.expected_start_position = positions;
        Ok(())
    }
    /// Adopt the board's stationary physical pose before starting its clock.
    pub fn initialize_positions(&mut self, positions: [f64; A]) -> Result<(), QueueError> {
        if self.last_device_tick != 0
            || self.last_frame_tick != 0
            || self.revision != 0
            || self.len != 0
            || self.stopping.is_some()
            || positions.iter().enumerate().any(|(i, p)| !p.is_finite() || *p < self.lower[i] || *p > self.upper[i])
        {
            return Err(QueueError::BadExpectedState);
        }
        self.position = positions;
        Ok(())
    }
    pub fn initialize_clock(&mut self, now_ticks: u64) {
        self.last_device_tick = now_ticks;
        self.last_frame_tick = now_ticks;
        self.path_clock = now_ticks;
    }
}
