use robotkit_device_protocol::{
    ActuatorLimits, Board, HeldPathToken, PublishedClockPolicy, QueueError, ScheduledCore, ScheduledSegment, StopReason,
};

// Synthetic two-axis curve and generous test envelopes, not machine ratings.
// q(s) = (s^3/8, s^4/16), where s is the retained source clock in seconds.
const HZ: u64 = 10_000;
const PERIOD: u32 = 10;
const WIDTH: u16 = 60;
type Core = ScheduledCore<2, 8>;
#[derive(Default)]
struct TestBoard {
    tick: u64,
    position: [f64; 2],
    velocity: [f32; 2],
    stopped: bool,
}
impl Board for TestBoard {
    fn read_input(&self, _: usize) -> bool {
        false
    }
    fn now_ticks(&self) -> u64 {
        self.tick
    }
    fn tick_hz(&self) -> u64 {
        HZ
    }
    fn position_target(&mut self, a: usize, q: f64) {
        self.position[a] = q;
    }
    fn velocity_target(&mut self, a: usize, v: f32) {
        self.velocity[a] = v;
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
fn policy(primary: u64) -> PublishedClockPolicy {
    PublishedClockPolicy { width_periods: WIDTH, owner_period_ticks: PERIOD, primary_until_ticks: primary }
}
fn test_limits(steps_per_unit: [f64; 2]) -> ActuatorLimits<2> {
    ActuatorLimits {
        max_velocity: [100.0; 2],
        max_acceleration: [100.0; 2],
        lower: [-100.0; 2],
        upper: [100.0; 2],
        overtravel: [0.0; 2],
        steps_per_unit,
    }
}
fn setup(origin: u64) -> (Core, TestBoard) {
    let mut core = Core::new(HZ, test_limits([100_000.0; 2]), 100_000);
    core.initialize_clock(origin);
    core.queue_begin(1, origin).unwrap();
    core.push_segment(
        ScheduledSegment::new(
            1,
            origin,
            HZ,
            4,
            [[0.0, 0.0, 0.0, 0.125, 0.0, 0.0], [0.0, 0.0, 0.0, 0.0, 0.0625, 0.0]],
            false,
        )
        .unwrap(),
    )
    .unwrap();
    core.commit_clocked(origin + HZ, policy(origin + 8_000)).unwrap();
    (core, TestBoard { tick: origin, ..Default::default() })
}
fn step(core: &mut Core, board: &mut TestBoard) {
    board.tick += 1;
    core.tick(board);
}
fn check_source(core: &Core, board: &TestBoard, origin: u64) {
    let s = ((core.path_clock() - origin) as f64 + core.path_fraction()) / HZ as f64;
    let k = core.clock_rate_jet().unwrap().rate;
    let q = [s * s * s / 8.0, s * s * s * s / 16.0];
    let v = [3.0 * s * s * k / 8.0, s * s * s * k / 4.0];
    for a in 0..2 {
        assert!((board.position[a] - q[a]).abs() < 1e-12, "q {a}: {} != {}", board.position[a], q[a]);
        assert!((board.velocity[a] as f64 - v[a]).abs() < 1e-7);
    }
}

#[test]
fn hold_and_override_use_the_ready_curved_source_at_every_owner_phase() {
    let mut worst_onset = 0;
    for phase in 0..PERIOD {
        let (mut core, mut board) = setup(0);
        for _ in 0..5_000 + phase {
            step(&mut core, &mut board);
        }
        core.hold();
        let mut onset = 0;
        for elapsed in 1..=3 * WIDTH as u32 * PERIOD + PERIOD {
            step(&mut core, &mut board);
            check_source(&core, &board, 0);
            if onset == 0 && core.clock_rate_jet().unwrap().first < 0.0 {
                onset = elapsed;
            }
        }
        assert!(onset > 0 && onset <= PERIOD + 1);
        worst_onset = worst_onset.max(onset);
        assert_eq!(core.rate(), 0.0);
        assert!(!core.resume(), "a moving retained source needs a new rest-start plan");
        let held = core.positions();
        core.feed_override(0.75).unwrap();
        for _ in 0..200 {
            step(&mut core, &mut board);
        }
        assert_eq!(core.positions(), held, "override cannot release HOLD");
        assert_eq!(core.rate(), 0.0);
        assert_eq!(core.stop_reason(), None);
        assert!(!board.stopped);
    }
    assert!(worst_onset <= 11); // Dispatch is not part of this core-only fixture.
}

#[test]
fn feed_override_caps_at_one_and_follows_the_curved_source() {
    let (mut core, mut board) = setup(0);
    for _ in 0..3_005 {
        step(&mut core, &mut board);
    }
    core.feed_override(0.5).unwrap();
    for _ in 0..2_000 {
        step(&mut core, &mut board);
        check_source(&core, &board, 0);
    }
    assert_eq!(core.rate(), 0.5);
    core.feed_override(2.0).unwrap();
    assert_eq!(core.feed_override(f64::NAN), Err(QueueError::InvalidClock));
    for _ in 0..2_000 {
        step(&mut core, &mut board);
        check_source(&core, &board, 0);
    }
    assert_eq!(core.rate(), 1.0);
}

#[test]
fn stop_and_abort_match_the_published_hold_until_rest() {
    for reason in [StopReason::Stop, StopReason::Abort] {
        let (mut held, mut a) = setup(0);
        let (mut stopped, mut b) = setup(0);
        for _ in 0..5_003 {
            step(&mut held, &mut a);
            step(&mut stopped, &mut b);
        }
        held.hold();
        if reason == StopReason::Abort {
            stopped.abort();
        } else {
            stopped.stop(reason);
        }
        for _ in 0..2_000 {
            step(&mut held, &mut a);
            step(&mut stopped, &mut b);
            assert_eq!(held.positions(), stopped.positions());
            assert_eq!(held.velocities(), stopped.velocities());
        }
        assert!(stopped.is_stopped());
        assert!(b.stopped);
        assert_eq!(stopped.stop_reason(), Some(reason));
        assert_eq!(stopped.committed_until(), 0);
        assert_eq!(held.rate(), 0.0);
    }
}

#[test]
fn a_starved_window_stops_inside_its_certified_support() {
    let (mut core, mut board) = setup(0);
    for _ in 0..10_000 {
        step(&mut core, &mut board);
        check_source(&core, &board, 0);
    }
    assert!(!core.underflow());
    assert!(!core.is_stopped());
    assert_eq!(core.stop_reason(), None);
    let token = core.held_token().expect("ready stop retains a normal Held source");
    assert_eq!(token.plan_id, 1);
    assert!(!core.resume(), "a moving source needs a certified rest-start publication");
    assert!(!board.stopped, "the ready stop does not discard the admitted source");
    assert!(core.path_clock() <= 8_000 + 3 * WIDTH as u64 * PERIOD as u64 / 2 + PERIOD as u64);
    assert!(core.path_clock() < 10_000);
    assert_eq!(core.velocities(), [0.0; 2]);
    for _ in 0..100 {
        step(&mut core, &mut board);
    }
    assert_eq!(core.held_token(), Some(token));
}

#[test]
fn a_real_support_overrun_remains_an_underflow_fault() {
    let (mut core, mut board) = setup(0);
    // Missing more than the complete window in one owner interval cannot be
    // covered by its ready tail. This is not an ordinary guard-boundary HOLD.
    board.tick = 20_000;
    core.tick(&mut board);
    assert!(core.underflow());
    assert!(core.is_stopped());
    assert!(board.stopped);
    assert_eq!(core.stop_reason(), Some(StopReason::Underflow));
    assert!(core.held_token().is_none());
}

fn append(core: &mut Core) {
    core.queue_begin(2, HZ).unwrap();
    core.push_segment(
        ScheduledSegment::new(
            2,
            HZ,
            HZ,
            4,
            [[0.125, 0.375, 0.375, 0.125, 0.0, 0.0], [0.0625, 0.25, 0.375, 0.25, 0.0625, 0.0]],
            false,
        )
        .unwrap(),
    )
    .unwrap();
}
#[test]
fn an_appended_window_extends_the_stop_support_without_resetting_the_clock() {
    let (mut core, mut board) = setup(0);
    for _ in 0..6_000 {
        step(&mut core, &mut board);
    }
    append(&mut core);
    core.commit_clocked(2 * HZ, policy(19_000)).unwrap();
    for _ in 0..5_000 {
        step(&mut core, &mut board);
        check_source(&core, &board, 0);
    }
    assert_eq!(core.rate(), 1.0);
    assert_eq!(core.stop_reason(), None);
    assert_eq!(core.path_clock(), 11_000);
}

#[test]
fn a_commit_cannot_drop_policy_or_shorten_the_ready_guard() {
    let (mut core, _) = setup(0);
    append(&mut core);
    assert_eq!(core.commit(2 * HZ), Err(QueueError::InvalidClock));
    assert_eq!(core.commit_clocked(2 * HZ, policy(19_500)), Err(QueueError::InvalidClock));
    let mut changed = policy(19_000);
    changed.width_periods += 1;
    assert_eq!(core.commit_clocked(2 * HZ, changed), Err(QueueError::InvalidClock));
    changed = policy(19_000);
    changed.owner_period_ticks += 1;
    assert_eq!(core.commit_clocked(2 * HZ, changed), Err(QueueError::InvalidClock));
    assert_eq!(core.committed_until(), HZ);
}

#[test]
fn a_large_source_origin_keeps_the_fractional_curved_geometry() {
    let origin = 1 << 62;
    let (mut core, mut board) = setup(origin);
    for _ in 0..5_003 {
        step(&mut core, &mut board);
    }
    core.hold();
    for _ in 0..2_000 {
        step(&mut core, &mut board);
        check_source(&core, &board, origin);
    }
    assert_eq!(core.rate(), 0.0);
    assert!(core.path_clock() - origin < 6_000);
}

#[test]
fn drained_rest_keeps_feed_and_reuses_the_normal_queue() {
    let mut core = Core::new(HZ, test_limits([1.0; 2]), 100_000);
    let mut board = TestBoard::default();
    core.queue_begin(1, 0).unwrap();
    core.push_segment(ScheduledSegment::new(1, 0, HZ, 5, [[0.0, 0.0, 0.0, 10.0, -15.0, 6.0], [0.0; 6]], true).unwrap())
        .unwrap();
    core.commit_clocked(HZ, policy(HZ)).unwrap();
    for _ in 0..3_000 {
        step(&mut core, &mut board);
    }
    core.feed_override(0.5).unwrap();
    for _ in 0..20_000 {
        step(&mut core, &mut board);
    }
    assert_eq!(core.remaining_capacity(), 8);
    assert_eq!(core.positions(), [1.0, 0.0]);
    assert_eq!(core.rate(), 0.5);
    assert_eq!(core.stop_reason(), None);
    let next = core.path_clock() + 100;
    core.queue_begin(2, next).unwrap();
    core.push_segment(
        ScheduledSegment::new(2, next, HZ, 5, [[1.0, 0.0, 0.0, 10.0, -15.0, 6.0], [0.0; 6]], true).unwrap(),
    )
    .unwrap();
    core.commit_clocked(next + HZ, policy(next + HZ)).unwrap();
    for _ in 0..100 {
        step(&mut core, &mut board);
        assert_eq!(core.positions(), [1.0, 0.0]);
        assert_eq!(core.velocities(), [0.0; 2]);
    }
    for _ in 0..21_000 {
        step(&mut core, &mut board);
    }
    assert_eq!(core.positions(), [2.0, 0.0]);
    assert_eq!(core.rate(), 0.5);
    assert_eq!(core.remaining_capacity(), 8);
    assert_eq!(core.stop_reason(), None);
}

fn held_case() -> (Core, TestBoard, HeldPathToken) {
    let (mut core, mut board) = setup(0);
    assert!(core.held_token().is_none());
    for _ in 0..2_000 {
        step(&mut core, &mut board);
    }
    core.feed_override(0.5).unwrap();
    for _ in 0..3_003 {
        step(&mut core, &mut board);
    }
    core.hold();
    assert!(core.held_token().is_none(), "braking is not Held");
    for _ in 0..2_000 {
        step(&mut core, &mut board);
    }
    let token = core.held_token().unwrap();
    (core, board, token)
}
fn rest_candidate(position: [f64; 2], plan: u64) -> ScheduledSegment<2> {
    // Synthetic rest-start reference for queue-ownership tests. Process path
    // geometry/torque certification belongs to the ordinary upstream planner.
    let base = position.map(|p| (p * 100_000.0).round() as i64);
    let c0 = [(position[0] - base[0] as f64 / 100_000.0) as f32, (position[1] - base[1] as f64 / 100_000.0) as f32];
    ScheduledSegment::new(
        plan,
        0,
        HZ,
        5,
        [[c0[0], 0.0, 0.0, 1.25, -1.875, 0.75], [c0[1], 0.0, 0.0, 0.0, 0.0, 0.0]],
        true,
    )
    .unwrap()
    .with_base_steps(base)
}

#[test]
fn typed_restart_stages_at_rest_and_releases_once_at_activation() {
    let (mut core, mut board, token) = held_case();
    let held = core.positions();
    let held_clock = core.path_clock();
    let fraction = core.path_fraction();
    core.begin_held_restart(2, token, [1e-9; 2]).unwrap();
    assert_eq!(core.executing_plan_id(), token.plan_id);
    assert_eq!(core.held_token(), Some(token));
    assert!(!core.take_restart_release());
    for _ in 0..100 {
        step(&mut core, &mut board);
    }
    assert_eq!(core.positions(), held);
    assert_eq!(core.path_clock(), held_clock);
    assert_eq!(core.path_fraction(), fraction);
    core.push_segment_for_revision(2, rest_candidate(held, 2)).unwrap();
    core.commit_clocked(HZ, policy(HZ)).unwrap();
    assert_eq!(core.path_clock(), 0);
    assert_eq!(core.executing_plan_id(), 2);
    assert!(!core.take_restart_release(), "commit alone cannot restore outputs");
    step(&mut core, &mut board);
    assert!(core.take_restart_release());
    assert!(!core.take_restart_release());
    for _ in 0..19 {
        step(&mut core, &mut board);
    }
    assert_eq!(core.path_clock(), 10, "retained half feed is applied once");
    assert_eq!(core.path_fraction(), 0.0);
    for _ in 0..20_000 {
        step(&mut core, &mut board);
    }
    assert!((core.positions()[0] - held[0] - 0.125).abs() < 1e-9);
    assert!((core.positions()[1] - held[1]).abs() < 1e-9);
    assert_eq!(core.stop_reason(), None);
}

#[test]
fn stale_restart_tokens_and_invalid_source_starts_cannot_move_the_held_reference() {
    let (mut core, mut board, token) = held_case();
    let held = core.positions();
    for field in 0..5 {
        let mut stale = token;
        match field {
            0 => stale.queue_revision += 1,
            1 => stale.control_revision += 1,
            2 => stale.plan_id += 1,
            3 => stale.path_ticks += 1,
            _ => stale.fraction_bits ^= 1,
        }
        assert_eq!(core.begin_held_restart(2, stale, [1e-9; 2]), Err(QueueError::BadExpectedState));
        assert_eq!(core.held_token(), Some(token));
    }
    core.begin_held_restart(2, token, [0.02; 2]).unwrap();
    assert_eq!(core.push_segment(rest_candidate(held, token.plan_id)), Err(QueueError::BadExpectedState));
    let mut invalid = rest_candidate(held, 2);
    invalid.coefficients[0][1] = 0.001;
    assert_eq!(core.push_segment(invalid), Err(QueueError::BadExpectedState));
    invalid = rest_candidate(held, 2);
    invalid.coefficients[0][2] = 0.001;
    assert_eq!(core.push_segment(invalid), Err(QueueError::BadExpectedState));
    invalid = rest_candidate(held, 2);
    invalid.coefficients[0][0] += 0.00005;
    assert_eq!(core.push_segment(invalid), Err(QueueError::BadExpectedState));
    assert_eq!(core.queue_begin(3, 0), Err(QueueError::InvalidClock));
    for _ in 0..100 {
        step(&mut core, &mut board);
    }
    assert_eq!(core.positions(), held);
    assert_eq!(core.held_token(), Some(token));
    core.begin_held_restart(3, token, [1e-9; 2]).unwrap();
    core.push_segment_for_revision(3, rest_candidate(held, 3)).unwrap();
    core.commit_clocked(HZ, policy(HZ)).unwrap();
    step(&mut core, &mut board);
    assert!(core.take_restart_release());
}

#[test]
fn a_later_hold_wins_during_restart_staging_or_before_first_activation() {
    for after_commit in [false, true] {
        let (mut core, mut board, token) = held_case();
        let held = core.positions();
        core.begin_held_restart(2, token, [1e-9; 2]).unwrap();
        core.push_segment_for_revision(2, rest_candidate(held, 2)).unwrap();
        if after_commit {
            core.commit_clocked(HZ, policy(HZ)).unwrap();
        }
        core.hold();
        if !after_commit {
            core.commit_clocked(HZ, policy(HZ)).unwrap();
        }
        for _ in 0..1_000 {
            step(&mut core, &mut board);
            assert!(!core.take_restart_release());
        }
        assert_eq!(core.positions(), held);
        assert_eq!(core.path_clock(), 0);
        assert_eq!(core.rate(), 0.0);
        assert_eq!(core.stop_reason(), None);
        let latest = core.held_token().unwrap();
        assert_eq!(latest.plan_id, 2);
        assert!(latest.control_revision > token.control_revision);
        assert_eq!(core.begin_held_restart(3, token, [1e-9; 2]), Err(QueueError::BadExpectedState));
        core.begin_held_restart(3, latest, [1e-9; 2]).unwrap();
        core.push_segment_for_revision(3, rest_candidate(held, 3)).unwrap();
        core.commit_clocked(HZ, policy(HZ)).unwrap();
        step(&mut core, &mut board);
        assert!(core.take_restart_release());
    }
}

#[test]
fn a_new_hold_invalidates_a_prepared_resume_token_even_when_already_held() {
    let (mut core, _, token) = held_case();
    core.hold();
    assert_eq!(core.begin_held_restart(2, token, [1e-9; 2]), Err(QueueError::BadExpectedState));
    let latest = core.held_token().unwrap();
    assert_eq!(latest.control_revision, token.control_revision + 1);
    core.begin_held_restart(2, latest, [1e-9; 2]).unwrap();
}

#[test]
fn cancellation_discards_a_staged_restart_without_releasing_it() {
    let (mut core, mut board, token) = held_case();
    let held = core.positions();
    core.begin_held_restart(2, token, [1e-9; 2]).unwrap();
    core.push_segment_for_revision(2, rest_candidate(held, 2)).unwrap();
    core.stop(StopReason::Stop);
    step(&mut core, &mut board);
    assert_eq!(core.positions(), held);
    assert!(core.is_stopped());
    assert_eq!(core.remaining_capacity(), 8);
    assert!(!core.take_restart_release());
    assert!(core.held_token().is_none());
}

#[test]
fn an_unactivated_rest_start_can_be_held_or_cancelled_without_motion() {
    for cancel in [false, true] {
        let (mut core, mut board) = setup(0);
        let before = core.positions();
        if cancel {
            core.stop(StopReason::Stop);
        } else {
            core.hold();
        }
        for _ in 0..2_000 {
            step(&mut core, &mut board);
        }
        assert_eq!(core.positions(), before);
        assert_eq!(core.path_clock(), 0);
        assert_eq!(core.rate(), 0.0);
        assert_eq!(core.clock_rate_jet().unwrap().rate, 0.0);
        assert!(!core.take_restart_release());
        if cancel {
            assert!(core.is_stopped());
        } else {
            assert!(core.held_token().is_some());
        }
    }
}

// A declaration describes the whole source window, while compact commits can
// only authorize the primary supported by the prefix actually received.
#[test]
fn declared_windows_fail_closed_and_bound_each_received_prefix() {
    let mut core = Core::new(HZ, test_limits([1.0; 2]), 100_000);
    core.queue_begin_declared(1, 0, [0.0; 2], [0.0; 2], true).unwrap();
    for i in 0..5 {
        core.push_segment(ScheduledSegment::new(1, i * 1000, 1000, 0, [[0.0; 6]; 2], false).unwrap()).unwrap();
    }
    assert_eq!(core.commit_received(1000), Err(QueueError::InvalidClock));
    assert_eq!(core.commit(1000), Err(QueueError::InvalidClock));
    assert_eq!(core.committed_until(), 0);
    assert_eq!(core.declare_clock_window(2, policy(4000), 5000), Err(QueueError::StaleRevision));
    core.declare_clock_window(1, policy(4000), 5000).unwrap();
    core.commit_received(1000).unwrap(); // Only 90 primary ticks, not 4000.
    assert_eq!(core.committed_until(), 1000);
    // A declaration cannot retract coverage or change an active filter.
    assert_eq!(core.declare_clock_window(1, policy(3999), 5000), Err(QueueError::InvalidClock));
    let mut changed = policy(4000);
    changed.owner_period_ticks += 1;
    assert_eq!(core.declare_clock_window(1, changed, 5000), Err(QueueError::InvalidClock));
    assert_eq!(core.queue_begin_declared(2, 5000, [0.0; 2], [0.0; 2], false), Err(QueueError::InvalidClock));
    core.commit_received(2000).unwrap();
    core.commit_received(5000).unwrap();
    core.push_segment(ScheduledSegment::new(1, 5000, 1000, 0, [[0.0; 6]; 2], false).unwrap()).unwrap();
    assert_eq!(core.commit_received(6000), Err(QueueError::InvalidClock));
    assert_eq!(core.committed_until(), 5000);
    // A missing next declaration cannot authorize its new source. Once the
    // monotonic declaration arrives, the same compact commit is valid.
    core.declare_clock_window(1, policy(5000), 6000).unwrap();
    core.commit_received(6000).unwrap();
}

#[test]
fn declared_prefix_needs_guard_unless_it_really_ends_at_rest() {
    for rest in [false, true] {
        let mut core = Core::new(HZ, test_limits([1.0; 2]), 100_000);
        core.queue_begin_declared(1, 0, [0.0; 2], [0.0; 2], true).unwrap();
        core.push_segment(ScheduledSegment::new(1, 0, 100, 0, [[0.0; 6]; 2], rest).unwrap()).unwrap();
        core.declare_clock_window(1, policy(100), 100).unwrap();
        assert_eq!(core.commit_received(100).is_ok(), rest);
        assert_eq!(core.committed_until(), if rest { 100 } else { 0 });
    }
}

#[test]
fn received_prefix_stop_cannot_borrow_unreceived_window_source() {
    let mut core = Core::new(HZ, test_limits([1.0; 2]), 100_000);
    let mut board = TestBoard::default();
    core.queue_begin_declared(1, 0, [0.0; 2], [0.0; 2], true).unwrap();
    // Only the first 1000 ticks have arrived; the declared window is much longer.
    core.push_segment(ScheduledSegment::new(1, 0, 1000, 0, [[0.0; 6]; 2], false).unwrap()).unwrap();
    core.declare_clock_window(1, policy(4000), 5000).unwrap();
    core.commit_received(1000).unwrap();
    for tick in 1..=3000 {
        board.tick = tick;
        core.tick(&mut board);
    }
    assert_eq!(core.stop_reason(), None);
    assert!(!core.is_stopped());
    assert!(!core.underflow());
    assert!(core.held_token().is_some(), "received prefix keeps its rest-feasible Held source");
    assert!(core.path_clock() <= 1000);
    assert_eq!(core.rate(), 0.0);
    // Complete primary 4000 would have starved this actually received prefix.
    assert!(core.path_clock() < 1000);
}

#[test]
fn hold_during_clocked_prefill_never_starts_the_source() {
    for reuse_clock in [false, true] {
        for request_tick in [1, 99, 399, 400, 401] {
            let mut core = Core::new(HZ, test_limits([1.0; 2]), 100_000);
            core.initialize_clock(0);
            let mut board = TestBoard::default();
            if reuse_clock {
                core.queue_begin(1, 0).unwrap();
                core.push_segment(ScheduledSegment::new(1, 0, 100, 0, [[0.0; 6]; 2], true).unwrap()).unwrap();
                core.commit_clocked(100, policy(100)).unwrap();
                for _ in 0..200 {
                    step(&mut core, &mut board);
                }
                assert_eq!(core.remaining_capacity(), 8);
            }
            let start = core.path_clock() + 400;
            let revision = if reuse_clock { 2 } else { 1 };
            core.queue_begin(revision, start).unwrap();
            core.push_segment(
                ScheduledSegment::new(
                    revision,
                    start,
                    HZ,
                    4,
                    [[0.0, 0.0, 0.0, 0.125, 0.0, 0.0], [0.0, 0.0, 0.0, 0.0, 0.0625, 0.0]],
                    false,
                )
                .unwrap(),
            )
            .unwrap();
            core.commit_clocked(start + HZ, policy(start + 8000)).unwrap();
            for _ in 0..request_tick {
                step(&mut core, &mut board);
            }
            let cursor = core.path_clock();
            let position = core.positions();
            core.hold();
            if request_tick <= 400 {
                assert_eq!(
                    core.clock_rate_jet().unwrap().rate,
                    0.0,
                    "the already-resting prefill source must not begin moving to stop"
                );
            } else {
                assert!(
                    core.clock_rate_jet().unwrap().rate > 0.0,
                    "an executing source must retain its filtered braking law"
                );
            }
            for _ in 0..2500 {
                step(&mut core, &mut board);
            }
            assert_eq!(core.stop_reason(), None);
            assert!(!core.is_stopped());
            assert!(core.held_token().is_some());
            assert_eq!(core.velocities(), [0.0; 2]);
            if request_tick <= 400 {
                assert_eq!(position, [0.0; 2]);
                assert_eq!(core.positions(), position);
                assert_eq!(board.position, position);
                assert_eq!(core.path_clock(), cursor);
            } else {
                assert!(core.positions()[0] > position[0]);
            }
            assert!(!core.resume(), "an unconsumed source needs the certified rest-start restart");
        }
    }
}

#[test]
fn prefill_feed_intent_survives_first_commit_and_never_releases_hold() {
    for hold in [false, true] {
        let mut core = Core::new(HZ, test_limits([1.0; 2]), 100_000);
        assert_eq!(core.feed_override(0.5), Err(QueueError::InvalidClock));
        core.queue_begin_declared(1, 0, [0.0; 2], [0.0; 2], true).unwrap();
        core.feed_override(0.5).unwrap();
        if hold {
            core.hold();
            core.feed_override(0.75).unwrap();
        }
        core.push_segment(
            ScheduledSegment::new(1, 0, HZ, 3, [[0.0, 0.0, 0.0, 0.125, 0.0, 0.0], [0.0; 6]], false).unwrap(),
        )
        .unwrap();
        core.declare_clock_window(1, policy(8000), HZ).unwrap();
        core.commit_received(HZ).unwrap();
        let mut board = TestBoard::default();
        for tick in 1..=100 {
            board.tick = tick;
            core.tick(&mut board);
        }
        assert_eq!(core.rate(), if hold { 0.0 } else { 0.5 });
        assert_eq!(core.clock_rate_jet().unwrap().rate, if hold { 0.0 } else { 0.5 });
        if hold {
            assert_eq!(core.positions(), [0.0; 2]);
        } else {
            assert_eq!(core.path_clock(), 50);
        }
    }
}

#[test]
fn empty_certified_suffix_resumes_without_geometry_and_retains_feed() {
    let mut core = Core::new(HZ, test_limits([1.0; 2]), 100_000);
    core.queue_begin_declared(1, 0, [0.0; 2], [0.0; 2], true).unwrap();
    core.feed_override(0.5).unwrap();
    let mut source = ScheduledSegment::new(1, 0, HZ, 5, [[0.0, 0.0, 0.0, 0.1, -0.15, 0.06], [0.0; 6]], true).unwrap();
    source.plan_id = 80;
    core.push_segment(source).unwrap();
    core.declare_clock_window(1, policy(HZ), HZ).unwrap();
    core.commit_received(HZ).unwrap();
    let mut board = TestBoard::default();
    for tick in 1..=22_000 {
        board.tick = tick;
        core.tick(&mut board);
    }
    let completed = core.positions();
    assert!(completed[0] > 0.0099);
    assert_eq!(core.remaining_capacity(), 8);
    core.hold();
    for tick in 22_001..=25_000 {
        board.tick = tick;
        core.tick(&mut board);
    }
    assert_eq!(core.clock_rate_jet().unwrap().rate, 0.0);
    let cursor = (core.path_clock(), core.path_fraction());
    let revision = core.control_revision();
    assert!(core.resume());
    assert_eq!(core.control_revision(), revision + 1);
    assert_eq!((core.path_clock(), core.path_fraction()), cursor);
    assert_eq!(core.clock_rate_jet().unwrap().rate, 0.5);
    assert_eq!(core.positions(), completed);
    assert_eq!(core.remaining_capacity(), 8);
    assert!(!core.resume()); // No repeated release of a source that is not Held.
    for tick in 25_001..=26_000 {
        board.tick = tick;
        core.tick(&mut board);
    }
    assert_eq!(core.positions(), completed);
    assert_eq!(core.velocities(), [0.0; 2]);
    assert_eq!(core.path_clock() - cursor.0, 500);
    assert_eq!(core.stop_reason(), None);
    assert!(!board.stopped);

    let (mut moving, mut board) = setup(0);
    for tick in 1..=2_000 {
        board.tick = tick;
        moving.tick(&mut board);
    }
    moving.hold();
    for tick in 2_001..=5_000 {
        board.tick = tick;
        moving.tick(&mut board);
    }
    let held = moving.positions();
    assert!(!moving.resume());
    assert_eq!(moving.positions(), held); // Nonempty contours still require a new law.
}
