//! Real-time scheduled execution, feed override, hold/resume, and stop stepping.
use super::{QueueError, ScheduledCore, StopReason};
use crate::{Board, ProcessLinkLease};

impl<const A: usize, const CAP: usize> ScheduledCore<A, CAP> {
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
            if let Some(final_segment) = self.segments[committed_len - 1].as_ref() {
                let remaining = final_segment.end_ticks().saturating_sub(self.path_clock) as f32 / self.tick_hz as f32;
                let braking = self
                    .velocity
                    .iter()
                    .enumerate()
                    .fold(0.0f32, |t, (a, v)| t.max(v.abs() / self.max_acceleration[a]));
                if final_segment.ends_at_rest && remaining <= braking {
                    self.abort_at_end = true;
                    return;
                }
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
        let Some(published) = self.published_clock.as_ref() else {
            return;
        };
        if self.held_restart.is_some() || published.rest_hold {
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
        if self.path_clock >= published.primary_until && !published.end_is_rest && !published.hold_latched {
            // The published guard is a ready HOLD, not an exhausted source.
            // Keep its coefficients, process history and token for restart.
            self.hold();
        }
        let Some(published) = self.published_clock.as_mut() else {
            return;
        };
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
            && self.segments[0].as_ref().is_some_and(|seg| {
                seg.end_ticks() < self.path_clock || seg.end_ticks() == self.path_clock && cursor.fraction_ticks > 0.0
            })
        {
            self.segments.copy_within(1..self.len, 0);
            self.len -= 1;
            self.segments[self.len] = None;
            count -= 1;
        }
        let Some(segment) = self.segments[0].as_ref() else {
            self.clock_fault(board);
            return;
        };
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
        let active_motion = committed_len > 0
            && self.segments[committed_len - 1]
                .as_ref()
                .is_some_and(|last| self.path_clock < last.end_ticks() || !last.ends_at_rest);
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
            && self.segments[0]
                .as_ref()
                .is_some_and(|seg| seg.end_ticks() < self.path_clock && seg.end_ticks() <= self.committed_until)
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
            if self.abort_at_end
                && self.segments[committed_len - 1].as_ref().is_some_and(|last| self.path_clock >= last.end_ticks())
            {
                self.stop(StopReason::Abort);
                board.stop_all();
                self.stopped = true;
            }
        } else if committed_len != 0 {
            let Some(final_segment) = self.segments[committed_len - 1] else {
                self.underflow = true;
                self.stop(StopReason::Underflow);
                return;
            };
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
