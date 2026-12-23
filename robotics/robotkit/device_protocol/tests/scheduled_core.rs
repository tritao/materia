use robotkit_device_protocol::{
    ActuatorLimits, Board, ProcessLinkLease, QueueError, ScheduledCore, ScheduledSegment, StopReason,
};

fn core_limits(max_acceleration: f32, lower: f64, upper: f64) -> ActuatorLimits<1> {
    ActuatorLimits {
        max_velocity: [10.0],
        max_acceleration: [max_acceleration],
        lower: [lower],
        upper: [upper],
        overtravel: [0.0],
        steps_per_unit: [1.0],
    }
}

#[derive(Default)]
struct TestBoard {
    tick: u64,
    position: f64,
    velocity: f32,
    stopped: bool,
}
impl Board for TestBoard {
    fn read_input(&self, _channel: usize) -> bool {
        false
    }
    fn now_ticks(&self) -> u64 {
        self.tick
    }
    fn tick_hz(&self) -> u64 {
        1_000
    }
    fn position_target(&mut self, _: usize, value: f64) {
        self.position = value;
    }
    fn velocity_target(&mut self, _: usize, value: f32) {
        self.velocity = value;
    }
    fn step_pulse(&mut self, _: usize, _: bool) {}
    fn step_count(&self, _: usize) -> i64 {
        0
    }
    fn set_digital(&mut self, _: usize, _: bool) {}
    fn set_analog(&mut self, _: usize, _: f32) {}
    fn stop_all(&mut self) {
        self.stopped = true;
    }
}
fn line(t0: u64, duration: u64, at_rest: bool) -> ScheduledSegment<1> {
    ScheduledSegment::new(1, t0, duration, 1, [[t0 as f32 / 1_000.0, 1.0, 0.0, 0.0, 0.0, 0.0]], at_rest).unwrap()
}

#[test]
fn initial_pose_is_held_and_cannot_rewrite_a_live_clock() {
    let mut core = ScheduledCore::<1, 4>::new(1_000, core_limits(10.0, -10.0, 10.0), 5_000);
    assert_eq!(core.initialize_positions([f64::NAN]), Err(QueueError::BadExpectedState));
    core.initialize_positions([1.25]).unwrap();
    core.initialize_clock(50);
    let mut board = TestBoard { position: 1.25, tick: 60, ..TestBoard::default() };
    core.tick(&mut board);
    assert_eq!(core.positions(), [1.25]);
    assert_eq!(board.position, 1.25);
    assert_eq!(core.initialize_positions([0.0]), Err(QueueError::BadExpectedState));
    core.queue_begin_with_state(1, 100, [1.25], [0.0]).unwrap();
}

#[test]
fn normal_stop_restarts_from_counter_anchor_and_current_clock() {
    let mut core = ScheduledCore::<1, 4>::new(1_000, core_limits(10.0, -10.0, 10.0), 5_000);
    let mut board = TestBoard::default();
    core.queue_begin(1, 0).unwrap();
    core.push_segment(line(0, 3_000, true)).unwrap();
    core.commit(3_000).unwrap();
    board.tick = 250;
    core.tick(&mut board);
    core.stop(StopReason::Stop);
    assert_eq!(core.prepare_stopped_queue(250, [0.3]), Err(QueueError::Stopped));
    for tick in 251..=400 {
        board.tick = tick;
        core.tick(&mut board);
    }
    assert!(core.is_stopped());
    assert_eq!(core.committed_until(), 0);
    // A long stopped interval and a quantized held counter must not carry
    // the old path horizon or continuous target into the next revision.
    board.tick = 2_000;
    core.prepare_stopped_queue(board.tick, [0.3]).unwrap();
    core.queue_begin_with_state(2, 2_100, [0.3], [0.0]).unwrap();
    let next = ScheduledSegment::new(2, 2_100, 1_000, 1, [[0.3, 0.1, 0.0, 0.0, 0.0, 0.0]], true).unwrap();
    core.push_segment(next).unwrap();
    core.commit(3_100).unwrap();
    board.tick = 2_100;
    core.tick(&mut board);
    board.tick = 2_200;
    core.tick(&mut board);
    assert!((core.positions()[0] - 0.31).abs() < 1e-6);
    assert_eq!(core.stop_reason(), None);
    core.emergency_stop(&mut board);
    assert_eq!(core.queue_begin(3, 4_000), Err(QueueError::Stopped));
}
#[test]
fn replace_respects_committed_horizon() {
    let mut core = ScheduledCore::<1, 4>::new(1_000, core_limits(10.0, -10.0, 10.0), 500);
    core.queue_begin(1, 0).unwrap();
    core.push_segment(line(0, 1_000, false)).unwrap();
    core.push_segment(line(1_000, 1_000, true)).unwrap();
    core.commit(1_000).unwrap();
    assert_eq!(core.queue_begin(2, 999), Err(QueueError::Committed));
    core.queue_begin(2, 1_000).unwrap();
    core.push_segment(line(1_000, 1_000, true)).unwrap();
    let jump = ScheduledSegment::new(1, 2_000, 1_000, 1, [[0.0, 1.0, 0.0, 0.0, 0.0, 0.0]], true).unwrap();
    assert_eq!(core.push_segment(jump), Err(QueueError::BadBoundary));
}

#[test]
fn segment_revision_is_checked_by_the_shared_core() {
    let mut core = ScheduledCore::<1, 4>::new(1_000, core_limits(10.0, -10.0, 10.0), 500);
    core.queue_begin(2, 0).unwrap();
    assert_eq!(core.push_segment_for_revision(1, line(0, 1_000, true)), Err(QueueError::StaleRevision));
    assert_eq!(core.push_segment_for_revision(2, line(0, 1_000, true)), Ok(()));
}
#[test]
fn evaluates_and_stops_on_link_loss() {
    let mut core = ScheduledCore::<1, 4>::new(1_000, core_limits(2.0, -10.0, 10.0), 500);
    let mut board = TestBoard::default();
    core.queue_begin(1, 0).unwrap();
    core.push_segment(line(0, 2_000, true)).unwrap();
    core.commit(2_000).unwrap();
    board.tick = 500;
    core.tick(&mut board);
    assert!((board.position - 0.5).abs() < 1e-5);
    board.tick = 1_100;
    core.tick(&mut board);
    assert_eq!(core.stop_reason(), Some(StopReason::LinkLost));
    assert!(board.velocity >= 0.0 && board.velocity < 1.0);
    for tick in 1_101..2_000 {
        board.tick = tick;
        core.tick(&mut board);
    }
    assert_eq!(board.velocity, 0.0);
    assert!(board.stopped);
}

#[test]
fn hold_after_rest_queue_drains_reports_held_and_resumes_next_path() {
    let mut core = ScheduledCore::<1, 4>::new(1_000, core_limits(2.0, -10.0, 10.0), 5_000);
    let mut board = TestBoard::default();
    core.queue_begin(1, 0).unwrap();
    core.push_segment(ScheduledSegment::new(1, 0, 100, 3, [[0.0; 6]], true).unwrap()).unwrap();
    core.commit(100).unwrap();
    board.tick = 101;
    core.tick(&mut board);
    assert_eq!(core.remaining_capacity(), 4);
    let rest_clock = core.path_clock();
    core.hold();
    board.tick = 102;
    core.tick(&mut board);
    assert_eq!(core.rate(), 0.0);
    assert_eq!(core.path_clock(), rest_clock);
    board.tick = 200;
    core.tick(&mut board);
    assert_eq!(core.path_clock(), rest_clock);
    assert_eq!(board.velocity, 0.0);
    core.resume();
    board.tick = 201;
    core.tick(&mut board);
    assert_eq!(core.rate(), 1.0);
    let start = core.path_clock();
    assert_eq!(start, rest_clock + 1);
    core.queue_begin(2, start).unwrap();
    core.push_segment(ScheduledSegment::new(2, start, 1_000, 5, [[0.0, 0.0, 0.0, 0.1, -0.15, 0.06]], true).unwrap())
        .unwrap();
    core.commit(start + 1_000).unwrap();
    for tick in 202..=1_202 {
        board.tick = tick;
        core.tick(&mut board);
    }
    assert_eq!(core.stop_reason(), None);
    assert_eq!(core.remaining_capacity(), 4);
    assert!((board.position - 0.01).abs() < 1e-6);
    assert_eq!(board.velocity, 0.0);
}

#[test]
fn hold_resume_respects_acceleration() {
    let mut core = ScheduledCore::<1, 4>::new(1_000, core_limits(2.0, -10.0, 10.0), 5_000);
    let mut board = TestBoard::default();
    core.queue_begin(1, 0).unwrap();
    core.push_segment(line(0, 4_000, true)).unwrap();
    core.commit(4_000).unwrap();
    core.tick(&mut board);
    core.hold();
    for t in 1..=600 {
        board.tick = t;
        let previous = board.velocity;
        core.tick(&mut board);
        assert!((board.velocity - previous).abs() <= 0.00201, "t={t} previous={previous} current={}", board.velocity);
    }
    assert_eq!(core.rate(), 0.0);
    let held_at = core.path_clock();
    for t in 601..=650 {
        board.tick = t;
        core.tick(&mut board);
    }
    assert_eq!(core.path_clock(), held_at);
    core.resume();
    board.tick = 651;
    core.tick(&mut board);
    assert!(core.rate() > 0.0);
}

#[test]
fn active_process_link_lease_expires_without_motion() {
    let mut core = ScheduledCore::<1, 4>::new(1_000, core_limits(2.0, -10.0, 10.0), 500);
    let mut board = TestBoard::default();
    core.note_host_frame(0);
    board.tick = 500;
    core.tick_with_process(&mut board, ProcessLinkLease::Standard);
    assert_eq!(core.stop_reason(), None);
    board.tick = 501;
    core.tick_with_process(&mut board, ProcessLinkLease::Standard);
    assert_eq!(core.stop_reason(), Some(StopReason::LinkLost));
    assert!(board.stopped);
}

#[test]
fn keep_on_stop_extended_lease_expires_after_bounded_silence() {
    let mut core = ScheduledCore::<1, 4>::new(1_000, core_limits(2.0, -10.0, 10.0), 500);
    let mut board = TestBoard::default();
    core.note_host_frame(0);
    core.stop(StopReason::Stop);
    board.tick = 1;
    core.tick_with_process(&mut board, ProcessLinkLease::Extended);
    assert!(core.is_stopped());
    assert_eq!(core.stop_reason(), Some(StopReason::Stop));
    // Survives past the standard 500-tick timeout up to the bounded extended lease (5,000 ticks).
    board.tick = 500 * ScheduledCore::<1, 4>::KEEP_ON_STOP_LEASE_MULTIPLIER;
    core.tick_with_process(&mut board, ProcessLinkLease::Extended);
    assert_eq!(core.stop_reason(), Some(StopReason::Stop));
    board.tick += 1;
    core.tick_with_process(&mut board, ProcessLinkLease::Extended);
    assert_eq!(core.stop_reason(), Some(StopReason::LinkLost));
}

#[test]
fn completed_rest_segment_does_not_disable_link_lease() {
    let mut core = ScheduledCore::<1, 4>::new(1_000, core_limits(2.0, -10.0, 10.0), 500);
    let mut board = TestBoard::default();
    core.queue_begin(1, 0).unwrap();
    let dwell = ScheduledSegment::new(1, 0, 100, 0, [[0.0; 6]], true).unwrap();
    core.push_segment(dwell).unwrap();
    core.commit(100).unwrap();
    board.tick = 100;
    core.tick_with_process(&mut board, ProcessLinkLease::Standard);
    assert_eq!(core.stop_reason(), None);
    board.tick = 501;
    core.tick_with_process(&mut board, ProcessLinkLease::Standard);
    assert_eq!(core.stop_reason(), Some(StopReason::LinkLost));
}

#[test]
fn continuation_underflows_but_declared_rest_does_not() {
    let mut board = TestBoard::default();
    let mut continuation = ScheduledCore::<1, 4>::new(1_000, core_limits(2.0, -10.0, 10.0), 5_000);
    continuation.queue_begin(1, 0).unwrap();
    continuation.push_segment(line(0, 1_000, false)).unwrap();
    continuation.commit(1_000).unwrap();
    board.tick = 1_001;
    continuation.tick(&mut board);
    assert!(continuation.underflow());
    assert_eq!(continuation.stop_reason(), Some(StopReason::Underflow));
    let mut final_plan = ScheduledCore::<1, 4>::new(1_000, core_limits(2.0, -10.0, 10.0), 5_000);
    final_plan.queue_begin(1, 0).unwrap();
    final_plan.push_segment(line(0, 1_000, true)).unwrap();
    final_plan.commit(1_000).unwrap();
    final_plan.tick(&mut board);
    assert!(!final_plan.underflow());
    assert_eq!(board.velocity, 0.0);
}

#[test]
fn controlled_stop_clamps_at_travel_limit() {
    let mut core = ScheduledCore::<1, 4>::new(1_000, core_limits(1.0, 0.0, 0.6), 500);
    let mut board = TestBoard::default();
    core.queue_begin(1, 0).unwrap();
    core.push_segment(line(0, 600, false)).unwrap();
    core.commit(600).unwrap();
    board.tick = 400;
    core.tick(&mut board);
    core.stop(StopReason::Stop);
    for t in 401..=1_000 {
        board.tick = t;
        core.tick(&mut board);
    }
    assert!(board.position <= 0.6);
    assert_eq!(board.velocity, 0.0);
}

#[test]
fn abort_uses_nearby_declared_rest_end() {
    let mut core = ScheduledCore::<1, 4>::new(1_000, core_limits(0.1, -10.0, 10.0), 5_000);
    let mut board = TestBoard::default();
    core.queue_begin(1, 0).unwrap();
    core.push_segment(line(0, 1_000, true)).unwrap();
    core.commit(1_000).unwrap();
    board.tick = 500;
    core.tick(&mut board);
    core.abort();
    assert_eq!(core.stop_reason(), None);
    board.tick = 1_000;
    core.tick(&mut board);
    assert_eq!(core.stop_reason(), Some(StopReason::Abort));
    assert!(board.stopped);
    assert!((board.position - 1.0).abs() < 1e-5);
}

#[test]
fn uncommitted_segment_never_executes() {
    let mut core = ScheduledCore::<1, 4>::new(1_000, core_limits(2.0, -10.0, 10.0), 5_000);
    let mut board = TestBoard::default();
    core.queue_begin(1, 0).unwrap();
    core.push_segment(line(0, 1_000, false)).unwrap();
    core.push_segment(line(1_000, 1_000, true)).unwrap();
    core.commit(1_000).unwrap();
    board.tick = 1_500;
    core.tick(&mut board);
    assert!(core.underflow());
    assert_eq!(core.stop_reason(), Some(StopReason::Underflow));
}

#[test]
fn future_device_tick_start_waits_for_its_boundary() {
    let mut core = ScheduledCore::<1, 4>::new(1_000, core_limits(2.0, -10.0, 10.0), 5_000);
    let mut board = TestBoard::default();
    core.queue_begin(1, 1_000).unwrap();
    let segment = ScheduledSegment::new(1, 1_000, 1_000, 1, [[0.0, 1.0, 0.0, 0.0, 0.0, 0.0]], true).unwrap();
    core.push_segment(segment).unwrap();
    core.commit(2_000).unwrap();
    board.tick = 500;
    core.tick(&mut board);
    assert_eq!(board.velocity, 0.0);
    board.tick = 1_000;
    core.tick(&mut board);
    assert_eq!(board.velocity, 1.0);
}

#[test]
fn queue_begin_checks_expected_start_state() {
    let mut core = ScheduledCore::<1, 4>::new(1_000, core_limits(2.0, -10.0, 10.0), 5_000);
    assert_eq!(core.queue_begin_with_state(1, 0, [1.0], [0.0]), Err(QueueError::BadExpectedState));
    core.queue_begin_with_state(1, 0, [0.0], [0.0]).unwrap();
}

#[test]
fn emergency_stop_latches_and_stops_outputs_immediately() {
    let mut core = ScheduledCore::<1, 4>::new(1_000, core_limits(2.0, -10.0, 10.0), 5_000);
    let mut board = TestBoard::default();
    core.queue_begin(1, 0).unwrap();
    core.push_segment(line(0, 1_000, false)).unwrap();
    core.commit(1_000).unwrap();
    board.tick = 200;
    core.tick(&mut board);
    core.emergency_stop(&mut board);
    assert!(board.stopped);
    assert_eq!(core.stop_reason(), Some(StopReason::EmergencyStop));
    board.tick = 300;
    core.tick(&mut board);
    assert_eq!(core.path_clock(), 200);
}

#[test]
fn hold_accounts_for_path_acceleration() {
    let mut core = ScheduledCore::<1, 4>::new(1_000, core_limits(2.0, -10.0, 10.0), 5_000);
    let mut board = TestBoard::default();
    core.queue_begin(1, 0).unwrap();
    let curve = ScheduledSegment::new(1, 0, 1_000, 2, [[0.0, 1.0, -0.5, 0.0, 0.0, 0.0]], true).unwrap();
    core.push_segment(curve).unwrap();
    core.commit(1_000).unwrap();
    core.tick(&mut board);
    core.hold();
    for t in 1..=100 {
        board.tick = t;
        let previous = board.velocity;
        core.tick(&mut board);
        assert!((board.velocity - previous).abs() <= 0.00201, "t={t} previous={previous} current={}", board.velocity);
    }
}

#[test]
fn hold_brakes_when_toppra_path_uses_full_acceleration() {
    let mut core = ScheduledCore::<1, 4>::new(1_000, core_limits(2.0, -10.0, 10.0), 5_000);
    let mut board = TestBoard::default();
    core.queue_begin(1, 0).unwrap();
    // q=t² is at the full 2 units/s² acceleration limit.
    core.push_segment(ScheduledSegment::new(1, 0, 1_000, 2, [[0.0, 0.0, 1.0, 0.0, 0.0, 0.0]], true).unwrap()).unwrap();
    core.commit(1_000).unwrap();
    board.tick = 250;
    core.tick(&mut board);
    let rate_before = core.rate();
    assert!(rate_before > 0.0);
    core.hold();
    board.tick = 251;
    core.tick(&mut board);
    assert!(core.rate() < rate_before, "HOLD must brake in its first cycle");
}

#[test]
fn completed_rest_plan_does_not_fault_when_link_goes_idle() {
    let mut core = ScheduledCore::<1, 4>::new(1_000, core_limits(2.0, -10.0, 10.0), 1_500);
    let mut board = TestBoard::default();
    core.queue_begin(1, 0).unwrap();
    core.push_segment(line(0, 1_000, true)).unwrap();
    core.commit(1_000).unwrap();
    board.tick = 1_000;
    core.tick(&mut board);
    board.tick = 2_000;
    core.tick(&mut board);
    assert_eq!(core.stop_reason(), None);
}

#[test]
fn segment_purpose_is_retained_and_invalid_purpose_is_rejected() {
    let mut core = ScheduledCore::<1, 4>::new(1000, core_limits(10.0, -10.0, 10.0), 500);
    core.queue_begin(1, 0).unwrap();
    let home = ScheduledSegment::new_with_purpose(9, 0, 100, 1, [[0.0, 0.0, 0.0, 0.0, 0.0, 0.0]], true, 2).unwrap();
    core.push_segment(home).unwrap();
    core.commit(100).unwrap();
    assert_eq!(core.executing_purpose(), Some(2));
    let mut invalid = home;
    invalid.purpose = 3;
    assert_eq!(core.push_segment(invalid), Err(QueueError::InvalidSegment));
    assert!(ScheduledSegment::<1>::new_with_purpose(9, 0, 100, 1, [[0.0; 6]], true, 3).is_err());
    let program = ScheduledSegment::<1>::new(10, 100, 100, 1, [[0.0; 6]], true).unwrap();
    assert_eq!(program.purpose, 0);
}

/// An extruder that has fed 60 m of filament sits millions of steps from zero, where an f32 position cannot name a
/// step. A segment relative to an integer step base keeps every step, and a queue that begins there is checked
/// against an expected position that is not rounded either.
#[test]
fn a_position_millions_of_steps_from_zero_keeps_every_step() {
    let steps_per_unit = [1_000.0];
    let base: i64 = 60_000_000_007;
    let mut core = ScheduledCore::<1, 4>::new(
        1_000,
        ActuatorLimits {
            max_velocity: [10.0],
            max_acceleration: [10.0],
            lower: [-1.0e12],
            upper: [1.0e12],
            overtravel: [0.0],
            steps_per_unit,
        },
        5_000,
    );
    let mut board = TestBoard::default();
    let start = base as f64 / 1_000.0;
    core.stop(StopReason::Stop);
    core.tick(&mut board);
    assert!(core.is_stopped());
    board.tick = 0;
    core.prepare_stopped_queue(0, [start]).unwrap();
    core.queue_begin_with_state(1, 0, [start], [0.0]).unwrap();
    // 0.001 units a tick: one step a tick, from the base.
    let segment =
        ScheduledSegment::new(1, 0, 1_000, 1, [[0.0, 1.0, 0.0, 0.0, 0.0, 0.0]], true).unwrap().with_base_steps([base]);
    core.push_segment(segment).unwrap();
    core.commit(1_000).unwrap();
    let mut last = start;
    for tick in 1..=1_000u64 {
        board.tick = tick;
        core.tick(&mut board);
        let steps = board.position * 1_000.0 - base as f64;
        assert!((steps - tick as f64).abs() < 1e-3, "tick {tick}: {steps} steps from the base");
        assert!(board.position >= last);
        last = board.position;
    }
    // Without the base an f32 position holds the start to a step of 8 or more (ulp of 6e7 steps), not a thousandth.
    assert!((start as f32 as f64 - start).abs() > 0.0);
    // A queue replacing the path states its position exactly: the f64 the wire carries, not an f32.
    assert!(core.queue_begin_with_state(2, 1_000, [start + 1.0], [0.0]).is_ok());
}

#[test]
fn rejects_segments_violating_position_or_velocity_limits() {
    let mut core = ScheduledCore::<1, 4>::new(
        1_000,
        ActuatorLimits {
            max_velocity: [2.0],
            max_acceleration: [10.0],
            lower: [-1.0],
            upper: [1.0],
            overtravel: [0.2],
            steps_per_unit: [1_000.0],
        },
        5_000,
    );
    core.queue_begin(1, 0).unwrap();

    // Linear segment leaving upper position limit is rejected.
    let over_pos = ScheduledSegment::new(1, 0, 1_000, 1, [[0.0, 1.5, 0.0, 0.0, 0.0, 0.0]], true).unwrap();
    assert_eq!(core.push_segment(over_pos), Err(QueueError::LimitViolation));

    // Quadratic segment whose endpoints are both 0.0 but whose interior peak reaches 1.25 is rejected.
    // q(t) = 5*t - 5*t^2 on [0, 1]: q(0)=0, q(1)=0, q(0.5)=1.25 > 1.0.
    // Use v_max = 10 to isolate position check.
    let mut pos_core = ScheduledCore::<1, 4>::new(
        1_000,
        ActuatorLimits {
            max_velocity: [10.0],
            max_acceleration: [20.0],
            lower: [-1.0],
            upper: [1.0],
            overtravel: [0.0],
            steps_per_unit: [1_000.0],
        },
        5_000,
    );
    pos_core.queue_begin(1, 0).unwrap();
    let interior_overshoot = ScheduledSegment::new(1, 0, 1_000, 2, [[0.0, 5.0, -5.0, 0.0, 0.0, 0.0]], true).unwrap();
    assert_eq!(pos_core.push_segment(interior_overshoot), Err(QueueError::LimitViolation));

    // Segment within position limits [-1, 1] but exceeding max_velocity = 2.0 is rejected.
    // q(t) = 2.5*t over 0.2 s reaches 0.5 <= 1.0, but velocity is 2.5 > 2.0.
    let over_vel = ScheduledSegment::new(1, 0, 200, 1, [[0.0, 2.5, 0.0, 0.0, 0.0, 0.0]], true).unwrap();
    assert_eq!(core.push_segment(over_vel), Err(QueueError::LimitViolation));

    // Cubic segment with v(0)=0, v(1)=0, q(0)=0, q(1)=1.5? Wait: q(t) = 3*t^2 - 2*t^3 on [0, 0.5]:
    // q(t) = 1.0 * (3*(2t)^2 - 2*(2t)^3) = 12*t^2 - 16*t^3, q(0)=0, q(0.5)=1.0, v(0)=0, v(0.5)=0,
    // peak velocity v(0.25) = 24*0.25 - 48*0.0625 = 6 - 3 = 3.0 > 2.0!
    let interior_vel = ScheduledSegment::new(1, 0, 500, 3, [[0.0, 0.0, 12.0, -16.0, 0.0, 0.0]], true).unwrap();
    assert_eq!(core.push_segment(interior_vel), Err(QueueError::LimitViolation));

    // Overtravel is rejected for program (purpose=0) and jog (purpose=1) segments.
    for purpose in [0u8, 1] {
        let into_overtravel =
            ScheduledSegment::new_with_purpose(1, 0, 1_000, 1, [[0.0, 1.1, 0.0, 0.0, 0.0, 0.0]], true, purpose)
                .unwrap();
        assert_eq!(core.push_segment(into_overtravel), Err(QueueError::LimitViolation));
    }

    // Homing (purpose=2) may enter declared overtravel up to upper + overtravel = 1.2,
    // but not beyond it.
    let beyond_overtravel =
        ScheduledSegment::new_with_purpose(1, 0, 1_000, 1, [[0.0, 1.25, 0.0, 0.0, 0.0, 0.0]], true, 2).unwrap();
    assert_eq!(core.push_segment(beyond_overtravel), Err(QueueError::LimitViolation));
    let within_overtravel =
        ScheduledSegment::new_with_purpose(1, 0, 1_000, 1, [[0.0, 1.15, 0.0, 0.0, 0.0, 0.0]], true, 2).unwrap();
    assert_eq!(core.push_segment(within_overtravel), Ok(()));
}

#[test]
fn pre_start_hold_and_final_rest_snap_clamp_to_position_limits() {
    // A stepper sitting half a step past its upper limit is admitted by the 1-step start tolerance
    // when moving inward, and both the pre-start hold and final at-rest snap clamp to [lower, upper].
    let mut core = ScheduledCore::<1, 4>::new(
        1_000,
        ActuatorLimits {
            max_velocity: [5.0],
            max_acceleration: [10.0],
            lower: [0.0],
            upper: [1.0],
            overtravel: [0.0],
            steps_per_unit: [1_000.0],
        },
        5_000,
    );
    let mut board = TestBoard::default();
    core.stop(StopReason::Stop);
    core.tick(&mut board);
    core.prepare_stopped_queue(0, [1.0005]).unwrap();
    core.queue_begin_with_state(1, 100, [1.0005], [0.0]).unwrap();
    // Stationary segment at 1.0005 starting in the future (t0 = 100, duration = 100).
    let seg = ScheduledSegment::new(1, 100, 100, 0, [[1.0005, 0.0, 0.0, 0.0, 0.0, 0.0]], true).unwrap();
    core.push_segment(seg).unwrap();
    core.commit(200).unwrap();
    // Pre-start hold (tick 50 < t0 = 100) must clamp to 1.0.
    board.tick = 50;
    core.tick(&mut board);
    assert_eq!(board.position, 1.0);
    // Final at-rest snap (tick 250 > end = 200) must also clamp to 1.0.
    board.tick = 250;
    core.tick(&mut board);
    assert_eq!(board.position, 1.0);
    assert_eq!(board.velocity, 0.0);
}

#[test]
fn long_high_ratio_cruise_keeps_seam_continuity_in_f64_evaluation() {
    // A 13.9 s constant-velocity ball-screw retract at 78.54 rad/s travels ~1092 rad.
    // Binary32 tau/Horner evaluation drifts > 1e-4 rad at the seam and trips BadBoundary;
    // binary64 evaluation of the f32 wire coefficients keeps the seam within 1e-4 rad.
    let spu = 509.295807_f64;
    let mut core = ScheduledCore::<1, 4>::new(
        1_000_000,
        ActuatorLimits {
            max_velocity: [78.54],
            max_acceleration: [6011.0],
            lower: [0.0],
            upper: [1508.0],
            overtravel: [71.0],
            steps_per_unit: [spu],
        },
        5_000_000,
    );
    let mut board = TestBoard::default();
    let base1: i64 = (415.271433892 * spu).round() as i64;
    let c0_1: f32 = -0.00039632982;
    let c1_1: f32 = 78.53982;
    let start1 = base1 as f64 / spu + f64::from(c0_1);
    core.stop(StopReason::Stop);
    core.tick(&mut board);
    core.prepare_stopped_queue(0, [start1]).unwrap();
    core.queue_begin_with_state(1, 0, [start1], [0.0]).unwrap();
    let cruise = ScheduledSegment::new(1, 0, 13_904_866, 2, [[c0_1, c1_1, 0.0, 0.0, 0.0, 0.0]], false)
        .unwrap()
        .with_base_steps([base1]);
    core.push_segment(cruise).unwrap();
    let base2: i64 = (1507.355822731 * spu).round() as i64;
    let decel =
        ScheduledSegment::new(2, 13_904_866, 14_790, 2, [[0.00081279885, 78.53608, -2655.0398, 0.0, 0.0, 0.0]], true)
            .unwrap()
            .with_base_steps([base2]);
    assert_eq!(core.push_segment(decel), Ok(()));
}
