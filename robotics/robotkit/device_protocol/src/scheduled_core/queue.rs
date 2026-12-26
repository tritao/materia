//! Queue admission, held-restart staging, clock-window declarations, and commits.
use super::{
    HeldPathToken, HeldRestart, PublishedClock, PublishedClockPolicy, QueueError, ScheduledCore, ScheduledSegment,
    StopReason,
};
use crate::path_clock::OwnerClock;

impl<const A: usize, const CAP: usize> ScheduledCore<A, CAP> {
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
        while keep < self.len && self.segments[keep].as_ref().is_some_and(|s| s.end_ticks() <= replace_after) {
            keep += 1;
        }
        if keep < self.len && self.segments[keep].as_ref().is_none_or(|s| s.t0_ticks != replace_after) {
            return Err(QueueError::BadBoundary);
        }
        self.expected_start_position = if keep == 0 {
            self.position
        } else {
            let Some(previous) = self.segments[keep - 1].as_ref() else {
                return Err(QueueError::BadBoundary);
            };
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
            let Some(previous) = self.segments[self.len - 1].as_ref() else {
                return Err(QueueError::BadBoundary);
            };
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
            || self.segments[self.len - 1].as_ref().is_none_or(|last| through_ticks > last.end_ticks())
            || !self.segments[..self.len].iter().any(|s| s.as_ref().is_some_and(|seg| seg.end_ticks() == through_ticks))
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
        let clock = prepared
            .as_ref()
            .or_else(|| self.published_clock.as_ref().map(|p| &p.clock))
            .ok_or(QueueError::InvalidClock)?;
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
}
