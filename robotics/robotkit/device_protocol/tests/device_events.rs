#![cfg(feature = "std")]
use robotkit_device_protocol::device_wire6::{ControllerOutput6, Event6, SessionBegin6};
use robotkit_device_protocol::{DeviceEvents, Output, ProcessLinkLease, StopReason, VirtualBoard};

fn session() -> SessionBegin6 {
    let mut session = SessionBegin6::decode(&[0; SessionBegin6::SIZE]).unwrap();
    session.channel_count = 1;
    session.channel_kind[0] = 1;
    session.channel_id[..6].copy_from_slice(b"spray\0");
    session
}

fn digital_event(revision: u64, path_ticks: u64, value: bool) -> Event6 {
    let mut event = Event6::decode(&[0; Event6::SIZE]).unwrap();
    event.queue_revision = revision;
    event.plan_id = 7;
    event.path_ticks = path_ticks;
    event.channel = 0;
    event.kind = 1;
    event.hold_policy = 2;
    event.digital = value as u8;
    event
}

#[test]
fn braking_hold_consumes_crossed_policy_without_a_live_output_transient() {
    for policy in 0..=2 {
        let mut board = VirtualBoard::<1, 32>::new(1_000_000, 0, 0, [1.0]);
        let mut events = DeviceEvents::<4>::new(&session());
        events.queue_begin(1, 0, 0).unwrap();
        events.push(digital_event(1, 100, true)).unwrap();
        let mut crossed = digital_event(1, 200, true);
        crossed.hold_policy = policy;
        events.push(crossed).unwrap();
        let mut terminal = digital_event(1, 300, false);
        terminal.hold_policy = 1;
        events.push(terminal).unwrap();
        events.commit(400);
        events.tick(100, &mut board);
        events.hold(&mut board);
        let before = board.records().len();
        events.tick(200, &mut board);
        assert_eq!(board.digital(0), Some(policy == 0));
        if policy != 0 {
            assert!(board.records()[before..].iter().all(|r| !matches!(r.output, Output::Digital(0, true))));
        }
        events.tick(300, &mut board);
        assert_eq!(events.records().len(), 3);
        assert_eq!(board.digital(0), Some(false));
        let before = board.records().len();
        events.resume(&mut board);
        assert_eq!(board.digital(0), Some(false));
        assert!(!events.requires_link());
        assert!(board.records()[before..].iter().all(|r| !matches!(r.output, Output::Digital(0, true))));
    }
}

#[test]
fn event_pair_follows_path_clock_across_hold_and_stop() {
    let mut board = VirtualBoard::<1, 32>::new(1_000_000, 0, 0, [1.0]);
    let mut events = DeviceEvents::<4>::new(&session());
    events.queue_begin(1, 0, 0).unwrap();
    events.push(digital_event(1, 100, true)).unwrap();
    events.push(digital_event(1, 300, false)).unwrap();
    events.commit(400);
    board.advance_host_ns(99_000);
    events.tick(99, &mut board);
    assert_eq!(board.digital(0), Some(false));
    assert!(!events.requires_link());
    board.advance_host_ns(100_000);
    events.tick(100, &mut board);
    assert_eq!(board.digital(0), Some(true));
    assert!(events.requires_link());
    events.hold(&mut board);
    assert_eq!(board.digital(0), Some(false));
    assert!(!events.requires_link());
    board.advance_host_ns(200_000);
    events.tick(100, &mut board);
    assert_eq!(board.digital(0), Some(false));
    events.resume(&mut board);
    assert_eq!(board.digital(0), Some(true));
    assert!(events.requires_link());
    board.advance_host_ns(299_000);
    events.tick(299, &mut board);
    assert_eq!(board.digital(0), Some(true));
    board.advance_host_ns(300_000);
    events.tick(300, &mut board);
    assert!(!events.requires_link());
    assert_eq!(board.digital(0), Some(false));
    let fired: Vec<_> = board.records().iter().filter(|r| matches!(r.output, Output::Digital(_, _))).collect();
    assert_eq!(fired[0].ticks, 100);
    assert_eq!(fired[3].ticks, 300);
    events.stop(&mut board, StopReason::Stop);
    assert_eq!(board.digital(0), Some(false));
}

#[test]
fn replacement_discards_uncommitted_events() {
    let mut board = VirtualBoard::<1, 32>::new(1_000_000, 0, 0, [1.0]);
    let mut events = DeviceEvents::<4>::new(&session());
    events.queue_begin(1, 0, 0).unwrap();
    events.push(digital_event(1, 100, true)).unwrap();
    events.push(digital_event(1, 300, false)).unwrap();
    events.commit(200);
    events.tick(100, &mut board);
    assert_eq!(board.digital(0), Some(true));
    events.queue_begin(2, 200, 200).unwrap();
    events.commit(400);
    events.tick(400, &mut board);
    assert_eq!(board.digital(0), Some(true));
    events.stop(&mut board, StopReason::Stop);
    assert_eq!(board.digital(0), Some(false));
}

#[test]
fn a_kept_channel_holds_through_a_commanded_stop_but_not_an_emergency_stop() {
    let mut kept = session();
    kept.channel_stop_policy[0] = 1;
    for (reason, held) in [
        (StopReason::Stop, true),
        (StopReason::Abort, true),
        (StopReason::EmergencyStop, false),
        (StopReason::LinkLost, false),
    ] {
        let mut board = VirtualBoard::<1, 32>::new(1_000_000, 0, 0, [1.0]);
        let mut events = DeviceEvents::<4>::new(&kept);
        events.queue_begin(1, 0, 0).unwrap();
        events.push(digital_event(1, 100, true)).unwrap();
        events.commit(200);
        events.tick(100, &mut board);
        assert_eq!(board.digital(0), Some(true));
        assert_eq!(events.link_lease(), ProcessLinkLease::Extended);
        assert!(events.requires_link());
        events.stop(&mut board, reason);
        assert_eq!(board.digital(0), Some(held), "{reason:?}");
        assert_eq!(events.link_lease(), if held { ProcessLinkLease::Extended } else { ProcessLinkLease::None });
    }
}

#[test]
fn a_channel_not_restored_after_hold_no_longer_requires_the_link() {
    let mut board = VirtualBoard::<1, 32>::new(1_000_000, 0, 0, [1.0]);
    let mut events = DeviceEvents::<4>::new(&session());
    events.queue_begin(1, 0, 0).unwrap();
    let mut event = digital_event(1, 100, true);
    event.hold_policy = 1;
    events.push(event).unwrap();
    events.commit(200);
    events.tick(100, &mut board);
    assert!(events.requires_link());
    events.hold(&mut board);
    events.resume(&mut board);
    assert_eq!(board.digital(0), Some(false));
    assert!(!events.requires_link());
}

#[test]
fn controller_ownership_supersedes_a_scheduled_hold_and_restore_latch() {
    for value in [0, 1] {
        let mut board = VirtualBoard::<1, 32>::new(1_000_000, 0, 0, [1.0]);
        let mut events = DeviceEvents::<4>::new(&session());
        events.queue_begin(1, 0, 0).unwrap();
        events.push(digital_event(1, 100, true)).unwrap();
        events.commit(200);
        events.tick(100, &mut board);
        let output = ControllerOutput6 { session: 7, sequence: 1, channel: 0, kind: 1, digital: value, analog: 0.0 };
        events.controller_output(output, &mut board, true).unwrap();
        events.hold(&mut board);
        assert_eq!(board.digital(0), Some(value != 0));
        events.resume(&mut board);
        assert_eq!(board.digital(0), Some(value != 0));
        events.stop(&mut board, StopReason::Stop);
        assert_eq!(board.digital(0), Some(false));
    }
}

#[test]
fn repeated_explicit_stop_safes_independently_reactivated_outputs() {
    let mut board = VirtualBoard::<1, 32>::new(1_000_000, 0, 0, [1.0]);
    let mut events = DeviceEvents::<4>::new(&session());
    events.command_stop(&mut board, StopReason::Stop);
    let output = ControllerOutput6 { session: 7, sequence: 1, channel: 0, kind: 1, digital: 1, analog: 0.0 };
    events.controller_output(output, &mut board, true).unwrap();
    events.stop(&mut board, StopReason::Stop); // Ordinary stopped clock tick.
    assert_eq!(board.digital(0), Some(true));
    events.command_stop(&mut board, StopReason::Stop);
    assert_eq!(board.digital(0), Some(false));
}

#[test]
fn resume_cannot_reenergize_after_stop_fault_or_estop() {
    for reason in
        [StopReason::Stop, StopReason::Abort, StopReason::LinkLost, StopReason::ProcessFault, StopReason::EmergencyStop]
    {
        for held_first in [false, true] {
            let mut board = VirtualBoard::<1, 32>::new(1_000_000, 0, 0, [1.0]);
            let mut events = DeviceEvents::<4>::new(&session());
            events.queue_begin(1, 0, 0).unwrap();
            events.push(digital_event(1, 100, true)).unwrap();
            events.commit(200);
            events.tick(100, &mut board);
            assert_eq!(board.digital(0), Some(true));
            if held_first {
                events.hold(&mut board);
                assert_eq!(board.digital(0), Some(false));
            }
            events.stop(&mut board, reason);
            assert_eq!(board.digital(0), Some(false));
            // Neither a stray Resume nor a Hold+Resume while stopped may re-energize the output.
            events.resume(&mut board);
            assert_eq!(board.digital(0), Some(false), "{reason:?} held_first={held_first}");
            assert!(!events.requires_link());
            events.hold(&mut board);
            events.resume(&mut board);
            assert_eq!(board.digital(0), Some(false), "{reason:?} after hold+resume");
        }
    }
}

#[test]
fn a_held_restart_preserves_history_without_a_transient_restore() {
    let mut board = VirtualBoard::<1, 32>::new(1_000_000, 0, 0, [1.0]);
    let mut events = DeviceEvents::<8>::new(&session());
    events.queue_begin(1, 0, 0).unwrap();
    events.push(digital_event(1, 0, true)).unwrap();
    events.commit(100);
    events.tick(0, &mut board);
    events.hold(&mut board);
    assert_eq!(board.digital(0), Some(false));
    assert!(events.can_begin_held_restart(2));
    events.begin_held_restart(2).unwrap();
    let before = board.records().len();
    events.push(digital_event(2, 0, false)).unwrap();
    events.commit(100);
    events.tick(1, &mut board);
    assert_eq!(board.records().len(), before, "candidate cannot fire while held");
    events.resume_at(1, &mut board);
    for record in &board.records()[before..] {
        assert!(!matches!(record.output, Output::Digital(0, true)), "new safe event must precede old restoration");
    }
    assert_eq!(board.digital(0), Some(false));
}

#[test]
fn a_held_restart_can_restore_a_retained_value_once_at_activation() {
    let mut board = VirtualBoard::<1, 32>::new(1_000_000, 0, 0, [1.0]);
    let mut events = DeviceEvents::<8>::new(&session());
    assert!(!events.can_begin_held_restart(1));
    events.queue_begin(1, 0, 0).unwrap();
    events.push(digital_event(1, 0, true)).unwrap();
    events.commit(100);
    events.tick(0, &mut board);
    events.hold(&mut board);
    events.begin_held_restart(2).unwrap();
    events.commit(100);
    assert_eq!(board.digital(0), Some(false));
    events.resume_at(1, &mut board);
    assert_eq!(board.digital(0), Some(true));
    events.hold(&mut board);
    events.begin_held_restart(3).unwrap();
    events.stop(&mut board, StopReason::Stop);
    assert!(!events.can_begin_held_restart(4));
    assert_eq!(board.digital(0), Some(false));
}
