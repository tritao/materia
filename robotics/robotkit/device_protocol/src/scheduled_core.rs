//! Fixed-capacity RKD6 scheduled segment execution.
use crate::path_clock::{Jet, OwnerClock};
use crate::{Board, ProcessLinkLease};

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
            self.segments[self.len - 1].as_ref().unwrap().end_ticks()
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
    /// The commit receiver snapshots this key before adopting clock zero.
    pub fn staged_held_restart(&self) -> Option<(u64, u64, u64)> {
        self.held_restart
            .as_ref()
            .map(|r| (self.revision, r.token.control_revision, self.segments[0].as_ref().map_or(0, |s| s.plan_id)))
    }

    pub fn held_token(&self) -> Option<HeldPathToken> {
        let clock = self.published_clock.as_ref()?;
        if self.stopping.is_some() || self.stopped || !clock.hold_latched || self.velocity.iter().any(|v| *v != 0.0) {
            return None;
        }
        let jet = clock.clock.state();
        if !clock.rest_hold && (!clock.clock.settled() || jet.rate != 0.0 || jet.first != 0.0 || jet.second != 0.0) {
            return None;
        }
        let plan_id = self.executing_plan_id();
        if plan_id == 0 {
            return None;
        }
        Some(HeldPathToken {
            queue_revision: self.held_restart.as_ref().map_or(self.revision, |r| r.token.queue_revision),
            control_revision: self.control_revision,
            plan_id,
            path_ticks: self.path_clock,
            fraction_bits: clock.clock.cursor().fraction_ticks.to_bits(),
        })
    }
    /// An acknowledgment retry may repeat the exact accepted transaction.
    /// A later HOLD changes the observed token and invalidates that retry.
    pub fn held_restart_matches(&self, revision: u64, token: HeldPathToken, maximum_position_step: [f64; A]) -> bool {
        self.held_token() == Some(token)
            && self.revision == revision
            && self
                .held_restart
                .as_ref()
                .is_some_and(|r| r.token == token && r.maximum_position_step == maximum_position_step)
    }
    /// Retire only the Held suffix. Its reference and process state remain at
    /// rest until a complete, checked replacement is committed and activated.
    pub fn begin_held_restart(
        &mut self,
        revision: u64,
        token: HeldPathToken,
        maximum_position_step: [f64; A],
    ) -> Result<(), QueueError> {
        if self.held_token() != Some(token) {
            return Err(QueueError::BadExpectedState);
        }
        if revision <= self.revision {
            return Err(QueueError::StaleRevision);
        }
        if maximum_position_step.iter().any(|v| !v.is_finite() || *v < 0.0) {
            return Err(QueueError::BadExpectedState);
        }
        let purpose = self.executing_purpose();
        let segment = self.executing_segment();
        self.clock_required = true;
        self.declared_window = None;
        self.held_restart = Some(HeldRestart { token, purpose, segment, maximum_position_step, keep_held: false });
        self.expected_start_position = self.position;
        self.segments.fill(None);
        self.len = 0;
        self.committed_until = 0;
        self.replace_after = 0;
        self.revision = revision;
        self.fresh_source = false;
        self.restart_release_pending = false;
        self.restart_release_ready = false;
        Ok(())
    }
    /// The event owner calls this after a successful first tick. A queued HOLD
    /// or cancellation clears the release before any process output is restored.
    pub fn take_restart_release(&mut self) -> bool {
        if !self.restart_release_pending || !self.restart_release_ready {
            return false;
        }
        self.restart_release_pending = false;
        self.restart_release_ready = false;
        self.stopping.is_none() && self.published_clock.as_ref().is_some_and(|p| !p.hold_latched)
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
        if self.rate == 0.0
            && self.published_clock.is_some()
            && self.committed_len() != 0
            && self.path_clock < self.segments[0].as_ref().unwrap().t0_ticks
        {
            return self.segments[0].as_ref().unwrap().plan_id;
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
        self.segments[..self.len].iter().take_while(|s| s.as_ref().unwrap().end_ticks() <= self.committed_until).count()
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
    pub fn queue_begin(&mut self, revision: u64, replace_after: u64) -> Result<(), QueueError> {
        if self.held_restart.is_some() {
            return Err(QueueError::InvalidClock);
        }
        if self.stopping.is_some() && !(self.stopped && self.stopping == Some(StopReason::Stop)) {
            return Err(QueueError::Stopped);
        }
        if revision <= self.revision {
            return Err(QueueError::StaleRevision);
        }
        if replace_after < self.committed_until {
            return Err(QueueError::Committed);
        }
        if replace_after < self.path_clock {
            return Err(QueueError::BadBoundary);
        }
        let mut keep = 0;
        while keep < self.len && self.segments[keep].unwrap().end_ticks() <= replace_after {
            keep += 1;
        }
        if keep < self.len && self.segments[keep].unwrap().t0_ticks != replace_after {
            return Err(QueueError::BadBoundary);
        }
        self.expected_start_position = if keep == 0 {
            self.position
        } else {
            let previous = self.segments[keep - 1].unwrap();
            previous.evaluate(previous.end_ticks(), self.tick_hz, &self.steps_per_unit).0
        };
        for slot in &mut self.segments[keep..] {
            *slot = None;
        }
        self.len = keep;
        self.revision = revision;
        self.declared_window = None;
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
    pub fn prepare_stopped_queue(&mut self, now_ticks: u64, positions: [f64; A]) -> Result<(), QueueError> {
        if !self.stopped
            || self.stopping != Some(StopReason::Stop)
            || self.len != 0
            || self.velocity.iter().any(|v| v.abs() > 1e-6)
        {
            return Err(QueueError::Stopped);
        }
        if !positions.iter().all(|v| v.is_finite()) {
            return Err(QueueError::BadExpectedState);
        }
        self.position = positions;
        self.published_clock = None;
        self.initialize_clock(now_ticks);
        Ok(())
    }
    pub fn queue_begin_with_state(
        &mut self,
        revision: u64,
        replace_after: u64,
        expected_position: [f64; A],
        expected_velocity: [f32; A],
    ) -> Result<(), QueueError> {
        if !expected_position.iter().all(|v| v.is_finite()) || !expected_velocity.iter().all(|v| v.is_finite()) {
            return Err(QueueError::BadExpectedState);
        }
        let mut anchor = (self.position, self.velocity);
        for segment in self.segments[..self.len].iter().flatten() {
            if segment.end_ticks() == replace_after {
                anchor = segment.evaluate(replace_after, self.tick_hz, &self.steps_per_unit);
                if segment.ends_at_rest {
                    anchor.1.fill(0.0);
                }
                break;
            }
        }
        if (0..A).any(|a| {
            (expected_position[a] - anchor.0[a]).abs() > 1e-4 || (expected_velocity[a] - anchor.1[a]).abs() > 1e-4
        }) {
            return Err(QueueError::BadExpectedState);
        }
        self.queue_begin(revision, replace_after)
    }
    /// Wire queue mode is explicit before any prefix can execute. A missing
    /// declaration never downgrades a controlled queue to ordinary timing.
    pub fn queue_begin_declared(
        &mut self,
        revision: u64,
        replace_after: u64,
        expected_position: [f64; A],
        expected_velocity: [f32; A],
        clock_required: bool,
    ) -> Result<(), QueueError> {
        if self.published_clock.is_some() && !clock_required {
            return Err(QueueError::InvalidClock);
        }
        self.queue_begin_with_state(revision, replace_after, expected_position, expected_velocity)?;
        self.clock_required = clock_required;
        Ok(())
    }
    /// Sent once per publication, before its compact received-prefix commits.
    /// The source may still be in flight; commit_received checks actual support.
    pub fn declare_clock_window(
        &mut self,
        revision: u64,
        policy: PublishedClockPolicy,
        support_until: u64,
    ) -> Result<(), QueueError> {
        if revision != self.revision {
            return Err(QueueError::StaleRevision);
        }
        if !self.clock_required || policy.primary_until_ticks == 0 || policy.primary_until_ticks > support_until {
            return Err(QueueError::InvalidClock);
        }
        let clock = OwnerClock::<{ crate::device_wire6::MAX_PATH_CLOCK_WIDTH_PERIODS as usize }>::new(
            policy.width_periods as usize,
            policy.owner_period_ticks as u64,
            self.tick_hz,
            0,
            1.0,
        )
        .ok_or(QueueError::InvalidClock)?;
        clock.stop_support_ticks().checked_add(clock.period_ticks()).ok_or(QueueError::InvalidClock)?;
        if let Some((old, end)) = self.declared_window {
            if policy.width_periods != old.width_periods
                || policy.owner_period_ticks != old.owner_period_ticks
                || policy.primary_until_ticks < old.primary_until_ticks
                || support_until < end
            {
                return Err(QueueError::InvalidClock);
            }
        }
        // A Held transaction is allowed to adopt a different cadence at rest.
        if self.held_restart.is_none() {
            if let Some(old) = self.published_clock.as_ref() {
                if clock.width_periods() != old.clock.width_periods()
                    || clock.period_ticks() != old.clock.period_ticks()
                    || policy.primary_until_ticks < old.primary_until
                {
                    return Err(QueueError::InvalidClock);
                }
            }
        }
        self.declared_window = Some((policy, support_until));
        Ok(())
    }
    pub fn commit_received(&mut self, through_ticks: u64) -> Result<(), QueueError> {
        if !self.clock_required {
            return self.commit(through_ticks);
        }
        let (mut policy, end) = self.declared_window.ok_or(QueueError::InvalidClock)?;
        if through_ticks > end {
            return Err(QueueError::InvalidClock);
        }
        let last = self.segments[..self.len]
            .iter()
            .flatten()
            .find(|s| s.end_ticks() == through_ticks)
            .ok_or(QueueError::InvalidCommit)?;
        if last.ends_at_rest {
            policy.primary_until_ticks = policy.primary_until_ticks.min(through_ticks);
        } else {
            let clock = OwnerClock::<{ crate::device_wire6::MAX_PATH_CLOCK_WIDTH_PERIODS as usize }>::new(
                policy.width_periods as usize,
                policy.owner_period_ticks as u64,
                self.tick_hz,
                0,
                1.0,
            )
            .ok_or(QueueError::InvalidClock)?;
            let support =
                clock.stop_support_ticks().checked_add(clock.period_ticks()).ok_or(QueueError::InvalidClock)?;
            policy.primary_until_ticks =
                policy.primary_until_ticks.min(through_ticks.checked_sub(support).ok_or(QueueError::InvalidClock)?);
        }
        self.commit_clocked(through_ticks, policy)
    }
    pub fn push_segment(&mut self, segment: ScheduledSegment<A>) -> Result<(), QueueError> {
        if segment.purpose > 2 {
            return Err(QueueError::InvalidSegment);
        }
        if self.len == CAP {
            return Err(QueueError::Full);
        }
        if self.len == 0 {
            if segment.t0_ticks != self.replace_after
                || self.held_restart.is_none() && segment.t0_ticks < self.path_clock
            {
                return Err(QueueError::BadBoundary);
            }
            let (start_position, _) =
                segment.evaluate_fractional(segment.t0_ticks, 0.0, self.tick_hz, &self.steps_per_unit);
            if let Some(restart) = self.held_restart.as_ref() {
                if segment.plan_id == restart.token.plan_id {
                    return Err(QueueError::BadExpectedState);
                }
                for (a, &start) in start_position.iter().enumerate() {
                    let c = &segment.coefficients[a];
                    if segment.degree >= 1 && c[1] != 0.0 || segment.degree >= 2 && c[2] != 0.0 {
                        return Err(QueueError::BadExpectedState);
                    }
                    let magnitude = c[0].abs();
                    let next = f32::from_bits(magnitude.to_bits() + 1);
                    let base = segment.base_steps[a] as f64 / self.steps_per_unit[a];
                    let roundoff = 0.5 * (next as f64 - magnitude as f64)
                        + 8.0 * f64::EPSILON * (self.position[a].abs() + base.abs() + magnitude as f64);
                    let allowed = roundoff.min(restart.maximum_position_step[a]);
                    if !roundoff.is_finite() || !start.is_finite() || (start - self.position[a]).abs() > allowed {
                        return Err(QueueError::BadExpectedState);
                    }
                }
            } else if (0..A).any(|a| (start_position[a] - self.expected_start_position[a]).abs() > 1e-4) {
                return Err(QueueError::BadBoundary);
            }
        } else {
            let previous = self.segments[self.len - 1].unwrap();
            if segment.t0_ticks != previous.end_ticks() {
                return Err(QueueError::BadBoundary);
            }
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
    pub fn push_segment_for_revision(&mut self, revision: u64, segment: ScheduledSegment<A>) -> Result<(), QueueError> {
        if revision != self.revision {
            return Err(QueueError::StaleRevision);
        }
        self.push_segment(segment)
    }
    pub fn commit(&mut self, through_ticks: u64) -> Result<(), QueueError> {
        if self.published_clock.is_some() || self.clock_required {
            return Err(QueueError::InvalidClock);
        }
        self.commit_segments(through_ticks)
    }
    fn commit_segments(&mut self, through_ticks: u64) -> Result<(), QueueError> {
        if through_ticks < self.committed_until
            || self.len == 0
            || through_ticks > self.segments[self.len - 1].as_ref().unwrap().end_ticks()
            || !self.segments[..self.len].iter().any(|s| s.unwrap().end_ticks() == through_ticks)
        {
            return Err(QueueError::InvalidCommit);
        }
        self.committed_until = through_ticks;
        Ok(())
    }
    /// Commit a window with its complete ready stop. Width and owner cadence
    /// stay fixed while the source clock is active; appends cannot lose policy.
    pub fn commit_clocked(&mut self, through_ticks: u64, policy: PublishedClockPolicy) -> Result<(), QueueError> {
        let last = self.segments[..self.len]
            .iter()
            .flatten()
            .find(|s| s.end_ticks() == through_ticks)
            .ok_or(QueueError::InvalidCommit)?;
        let end_is_rest = last.ends_at_rest;
        let restarting = self.held_restart.is_some();
        let source_now = if restarting { 0 } else { self.path_clock };
        if policy.primary_until_ticks <= source_now || policy.primary_until_ticks > through_ticks {
            return Err(QueueError::InvalidClock);
        }
        let feed = self.requested_feed;
        let fresh_start = self.velocity.iter().all(|v| *v == 0.0)
            && self.segments[0].as_ref().is_some_and(|s| {
                self.path_clock <= s.t0_ticks
                    && s.coefficients.iter().all(|c| (s.degree < 1 || c[1] == 0.0) && (s.degree < 2 || c[2] == 0.0))
            });
        let keep_held = self.held_restart.as_ref().is_some_and(|r| r.keep_held);
        let prepared = if restarting {
            Some(
                OwnerClock::new(
                    policy.width_periods as usize,
                    policy.owner_period_ticks as u64,
                    self.tick_hz,
                    0,
                    if keep_held { 0.0 } else { feed },
                )
                .ok_or(QueueError::InvalidClock)?,
            )
        } else if let Some(current) = self.published_clock.as_ref() {
            if current.clock.width_periods() != policy.width_periods as usize
                || current.clock.period_ticks() != policy.owner_period_ticks as u64
                || policy.primary_until_ticks < current.primary_until
            {
                return Err(QueueError::InvalidClock);
            }
            None
        } else {
            if self.committed_len() != 0 {
                return Err(QueueError::InvalidClock);
            }
            Some(
                OwnerClock::new(
                    policy.width_periods as usize,
                    policy.owner_period_ticks as u64,
                    self.tick_hz,
                    self.path_clock,
                    if fresh_start {
                        if self.target_rate == 0.0 {
                            0.0
                        } else {
                            feed
                        }
                    } else {
                        self.rate as f64
                    },
                )
                .ok_or(QueueError::InvalidClock)?,
            )
        };
        let clock = prepared.as_ref().unwrap_or_else(|| &self.published_clock.as_ref().unwrap().clock);
        let support = clock.stop_support_ticks().checked_add(clock.period_ticks()).ok_or(QueueError::InvalidClock)?;
        if !end_is_rest && through_ticks - policy.primary_until_ticks < support {
            return Err(QueueError::InvalidClock);
        }
        self.commit_segments(through_ticks)?;
        if !restarting {
            self.fresh_source = fresh_start;
        }
        if restarting {
            self.path_clock = 0;
            self.path_fraction = 0.0;
            self.rate = if keep_held { 0.0 } else { feed as f32 };
            self.target_rate = self.rate;
            self.held_restart = None;
            self.fresh_source = true;
            self.restart_release_pending = !keep_held;
            self.restart_release_ready = false;
        }
        if let Some(clock) = prepared {
            if !restarting {
                self.rate = clock.state().rate as f32;
            }
            self.published_clock = Some(PublishedClock {
                clock,
                primary_until: policy.primary_until_ticks,
                support_until: through_ticks,
                end_is_rest,
                hold_latched: if restarting { keep_held } else { self.target_rate == 0.0 },
                discard_at_rest: false,
                rest_hold: restarting && keep_held,
            });
        } else if let Some(current) = self.published_clock.as_mut() {
            current.primary_until = policy.primary_until_ticks;
            current.support_until = through_ticks;
            current.end_is_rest = end_is_rest;
        }
        Ok(())
    }

    pub fn feed_override(&mut self, scale: f64) -> Result<(), QueueError> {
        if !scale.is_finite() || scale <= 0.0 {
            return Err(QueueError::InvalidClock);
        }
        if self.stopping.is_some() {
            return Err(QueueError::Stopped);
        }
        if self.published_clock.is_none() && !self.clock_required {
            return Err(QueueError::InvalidClock);
        }
        // Operator intent belongs to the executor, including a declared source
        // still being prefetched. It must not disappear before its first commit.
        self.requested_feed = scale.min(1.0);
        if let Some(published) = self.published_clock.as_mut() {
            if !published.hold_latched {
                published.clock.request(self.requested_feed);
            }
        }
        Ok(())
    }
    pub fn hold(&mut self) {
        let Some(revision) = self.control_revision.checked_add(1) else {
            self.stop(StopReason::Underflow);
            return;
        };
        self.control_revision = revision;
        self.restart_release_pending = false;
        self.restart_release_ready = false;
        if let Some(restart) = self.held_restart.as_mut() {
            restart.keep_held = true;
        }
        self.target_rate = 0.0;
        if let Some(published) = self.published_clock.as_mut() {
            published.hold_latched = true;
            if self.fresh_source {
                published.rest_hold = true;
                self.rate = 0.0;
            }
            published.clock.request(0.0);
        }
    }
    /// A clock-controlled Held source resumes with a new certified rest-start
    /// publication. Replaying its moving source through RESUME is refused.
    pub fn resume(&mut self) -> bool {
        if self.stopping.is_some() {
            return false;
        }
        if let Some(published) = self.published_clock.as_mut() {
            let jet = published.clock.state();
            if !published.hold_latched
                || !published.end_is_rest
                || self.len != 0
                || self.path_clock < published.support_until
                || self.velocity.iter().any(|v| *v != 0.0)
                || !published.clock.settled()
                || jet.rate != 0.0
                || jet.first != 0.0
                || jet.second != 0.0
            {
                return false;
            }
            let Some(revision) = self.control_revision.checked_add(1) else {
                return false;
            };
            if !published.clock.reset_at_rest(self.requested_feed) {
                return false;
            }
            published.hold_latched = false;
            published.rest_hold = false;
            self.rate = self.requested_feed as f32;
            self.target_rate = self.rate;
            self.control_revision = revision;
            return true;
        }
        self.target_rate = 1.0;
        true
    }
    pub fn abort(&mut self) {
        if self.published_clock.is_some() {
            self.stop(StopReason::Abort);
            return;
        }
        let committed_len = self.committed_len();
        if committed_len != 0 {
            let final_segment = self.segments[committed_len - 1].as_ref().unwrap();
            let remaining = final_segment.end_ticks().saturating_sub(self.path_clock) as f32 / self.tick_hz as f32;
            let braking =
                self.velocity.iter().enumerate().fold(0.0f32, |t, (a, v)| t.max(v.abs() / self.max_acceleration[a]));
            if final_segment.ends_at_rest && remaining <= braking {
                self.abort_at_end = true;
                return;
            }
        }
        self.stop(StopReason::Abort);
    }
    pub fn stop(&mut self, reason: StopReason) {
        if self.fresh_source {
            if let Some(published) = self.published_clock.as_mut() {
                published.rest_hold = true;
            }
        }
        self.restart_release_pending = false;
        self.restart_release_ready = false;
        self.fresh_source = false;
        if self.held_restart.take().is_some() {
            self.segments.fill(None);
            self.len = 0;
            self.committed_until = 0;
        }
        // A commanded stop cannot clear the fault that prevents re-energizing outputs.
        if matches!(reason, StopReason::Stop | StopReason::Abort)
            && self.stopping.is_some_and(|prior| !matches!(prior, StopReason::Stop | StopReason::Abort))
        {
            return;
        }
        self.stopping = Some(reason);
        self.target_rate = 0.0;
        self.abort_at_end = false;
        if self.len != 0 {
            if let Some(published) = self.published_clock.as_mut() {
                published.hold_latched = true;
                published.discard_at_rest = true;
                published.clock.request(0.0);
                return;
            }
        }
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
    fn clock_fault<B: Board>(&mut self, board: &mut B) {
        self.restart_release_pending = false;
        self.restart_release_ready = false;
        self.underflow = true;
        self.stopping = Some(StopReason::Underflow);
        self.velocity.fill(0.0);
        self.stopped = true;
        board.stop_all();
    }

    fn tick_clocked<B: Board>(&mut self, board: &mut B, dt_ticks: u64) {
        if self.held_restart.is_some() || self.published_clock.as_ref().unwrap().rest_hold {
            self.rate = 0.0;
            self.velocity.fill(0.0);
            for (a, &position) in self.position.iter().enumerate() {
                board.position_target(a, position);
                board.velocity_target(a, 0.0);
            }
            if self.stopping.is_some() {
                self.segments.fill(None);
                self.len = 0;
                self.committed_until = 0;
                self.stopped = true;
                board.stop_all();
            }
            return;
        }
        let published = self.published_clock.as_ref().unwrap();
        if self.path_clock >= published.primary_until && !published.end_is_rest && !published.hold_latched {
            // The published guard is a ready HOLD, not an exhausted source.
            // Keep its coefficients, process history and token for restart.
            self.hold();
        }
        let published = self.published_clock.as_mut().unwrap();
        let Some(jet) = published.clock.advance(dt_ticks) else {
            self.clock_fault(board);
            return;
        };
        let cursor = published.clock.cursor();
        // Prefill ticks are physical rest, not execution of the first source
        // point. A HOLD here must retain that rest instead of advancing into
        // the future motion while filtering a nominal clock rate down to zero.
        if self.fresh_source
            && self.segments[0].as_ref().is_some_and(|s| {
                cursor.whole_ticks > s.t0_ticks || cursor.whole_ticks == s.t0_ticks && cursor.fraction_ticks > 0.0
            })
        {
            self.fresh_source = false;
        }
        if cursor.whole_ticks > published.support_until && !published.end_is_rest {
            self.clock_fault(board);
            return;
        }
        self.path_clock = cursor.whole_ticks;
        self.rate = jet.rate as f32;
        let discard = published.discard_at_rest && published.clock.settled() && jet.rate == 0.0;
        let mut count = self.committed_len();
        if count == 0 {
            self.velocity.fill(0.0);
            for a in 0..A {
                board.velocity_target(a, 0.0);
            }
            if self.stopping.is_some() {
                self.stopped = true;
                board.stop_all();
            }
            return;
        }
        while count > 1
            && (self.segments[0].as_ref().unwrap().end_ticks() < self.path_clock
                || self.segments[0].as_ref().unwrap().end_ticks() == self.path_clock && cursor.fraction_ticks > 0.0)
        {
            self.segments.copy_within(1..self.len, 0);
            self.len -= 1;
            self.segments[self.len] = None;
            count -= 1;
        }
        let segment = self.segments[0].as_ref().unwrap();
        if self.path_clock > segment.end_ticks() && !segment.ends_at_rest {
            self.clock_fault(board);
            return;
        }
        let (position, velocity) =
            segment.evaluate_fractional(self.path_clock, cursor.fraction_ticks, self.tick_hz, &self.steps_per_unit);
        let purpose = segment.purpose;
        if (0..A).any(|a| {
            let (lo, hi) = self.bounds_for_purpose(a, purpose);
            let margin = self.position_limit_margin(a, lo, hi);
            !position[a].is_finite()
                || position[a] < lo - margin
                || position[a] > hi + margin
                || !velocity[a].is_finite()
        }) {
            self.clock_fault(board);
            return;
        }
        let at_rest =
            self.path_clock < segment.t0_ticks || self.path_clock >= segment.end_ticks() && segment.ends_at_rest;
        self.last_purpose = purpose;
        self.position = position;
        for a in 0..A {
            self.velocity[a] = if at_rest { 0.0 } else { (velocity[a] * jet.rate) as f32 };
            board.position_target(a, position[a]);
            board.velocity_target(a, self.velocity[a]);
        }
        if at_rest && self.path_clock >= segment.end_ticks() && count == self.len {
            self.segments.fill(None);
            self.len = 0;
        }
        if self.restart_release_pending {
            self.restart_release_ready = true;
        }
        if discard {
            self.restart_release_pending = false;
            self.restart_release_ready = false;
            self.segments.fill(None);
            self.len = 0;
            self.committed_until = 0;
            self.stopped = true;
            board.stop_all();
        }
    }

    /// Local operator acknowledgement, never a wire command. Retain position
    /// and the empty stopped queue; only a newly submitted program may move.
    pub fn acknowledge_emergency_stop(&mut self) -> bool {
        if self.len != 0 || self.velocity.iter().any(|v| !v.is_finite() || v.abs() > 1e-6) {
            return false;
        }
        match self.stopping {
            Some(StopReason::EmergencyStop) if self.stopped => {
                self.stopping = Some(StopReason::Stop);
                true
            }
            None | Some(StopReason::Stop | StopReason::Abort) => true,
            _ => false,
        }
    }

    pub fn tick<B: Board>(&mut self, board: &mut B) {
        self.tick_with_process(board, ProcessLinkLease::None);
    }

    /// Process event policy may require a host link lease while motion is at rest or stopped.
    pub fn tick_with_process<B: Board>(&mut self, board: &mut B, process_lease: ProcessLinkLease) {
        let now = board.now_ticks();
        let process_limit = match process_lease {
            ProcessLinkLease::None => None,
            ProcessLinkLease::Standard => Some(self.link_loss_ticks),
            ProcessLinkLease::Extended => {
                Some(self.link_loss_ticks.saturating_mul(Self::KEEP_ON_STOP_LEASE_MULTIPLIER))
            }
        };
        // Active process outputs still need a bounded host lease even at rest or after a commanded stop.
        if let Some(limit) = process_limit {
            if matches!(self.stopping, None | Some(StopReason::Stop | StopReason::Abort))
                && now.saturating_sub(self.last_frame_tick) > limit
            {
                self.stop(StopReason::LinkLost);
            }
        }
        if self.stopped {
            return;
        }
        if now < self.last_device_tick {
            self.stop(StopReason::LinkLost);
        }
        let dt_ticks = now.saturating_sub(self.last_device_tick);
        self.last_device_tick = now;
        let dt = dt_ticks as f32 / self.tick_hz as f32;
        let committed_len = self.committed_len();
        let active_motion = committed_len > 0 && {
            let last = self.segments[committed_len - 1].as_ref().unwrap();
            self.path_clock < last.end_ticks() || !last.ends_at_rest
        };
        if self.stopping.is_none() && active_motion && now.saturating_sub(self.last_frame_tick) > self.link_loss_ticks {
            self.stop(StopReason::LinkLost);
        }
        if self.published_clock.is_some() {
            self.tick_clocked(board, dt_ticks);
            return;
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
            if !moving && !self.stopped {
                board.stop_all();
                self.stopped = true;
            }
            return;
        }
        if self.committed_len() == 0 {
            // A certified rest-ending queue can drain before HOLD applies its
            // process policies. There is no motion left to brake, but report
            // Held (rate zero), and restore the idle clock on RESUME.
            self.rate = self.target_rate;
            if self.rate > 0.0 {
                self.path_clock = self.path_clock.saturating_add(dt_ticks);
            }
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
                        (self.max_acceleration[a]
                            + path_acceleration[a] * self.rate * self.rate * path_velocity[a].signum())
                        .clamp(0.05 * self.max_acceleration[a], self.max_acceleration[a])
                    } else {
                        (self.max_acceleration[a] - path_acceleration[a].abs() * self.rate * self.rate).max(0.0)
                    };
                    rate_step = rate_step.min(0.9 * margin / path_velocity[a].abs().max(1e-6) * dt);
                }
                break;
            }
        }
        if self.rate < self.target_rate {
            self.rate = (self.rate + rate_step).min(self.target_rate);
        } else {
            self.rate =
                if self.rate - self.target_rate <= rate_step + 1e-5 { self.target_rate } else { self.rate - rate_step };
        }
        let advance = dt_ticks as f32 * self.rate + self.path_fraction;
        let whole = advance as u64;
        self.path_fraction = advance - whole as f32;
        self.path_clock = self.path_clock.saturating_add(whole);
        // Retire completed committed segments so a small device queue can stream
        // plans longer than its physical capacity. Keep the final segment until
        // its at-rest or underflow decision has been made below.
        while self.committed_len() > 1
            && self.segments[0].as_ref().unwrap().end_ticks() < self.path_clock
            && self.segments[0].as_ref().unwrap().end_ticks() <= self.committed_until
        {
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
                for (a, &target) in position.iter().enumerate() {
                    self.clamp_and_emit(board, a, target, 0.0, purpose);
                }
                return;
            }
            if self.path_clock <= segment.end_ticks() {
                current = Some(*segment);
                break;
            }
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
                let (position, _) =
                    final_segment.evaluate(final_segment.end_ticks(), self.tick_hz, &self.steps_per_unit);
                let purpose = final_segment.purpose;
                self.last_purpose = purpose;
                for (a, &target) in position.iter().enumerate() {
                    self.clamp_and_emit(board, a, target, 0.0, purpose);
                }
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
