use super::*;
use robotkit_device_protocol::device_wire6::*;
use robotkit_device_protocol::frame6::{decode_frame6, encode_frame6, MAX_FRAME_SIZE};
use robotkit_device_protocol::Output;

fn send(device: &mut VirtualDevice, kind: u8, body: &[u8]) -> bool {
    let mut frame = vec![0; MAX_FRAME_SIZE];
    let size = encode_frame6(kind, body, &mut frame).unwrap();
    device.feed(&frame[..size])
}
fn ready_curve() -> Box<VirtualDevice> {
    ready_curve_with_process(false)
}
fn ready_curve_with_process(process: bool) -> Box<VirtualDevice> {
    // Synthetic source/drive envelope; this is transport behavior, not a
    // router modal-error or physical drive-rating fixture.
    let mut device =
        Box::new(VirtualDevice::new(1_000_000, 40_000, 0, 0, 2, [100_000.0; ACTUATORS], [7; 16], 1).unwrap());
    let mut begin = SessionBegin6::decode(&[0; SessionBegin6::SIZE]).unwrap();
    begin.session = 9;
    begin.protocol_version = PROTOCOL_VERSION;
    begin.expected_controller = [7; 16];
    begin.actuator_count = 2;
    begin.max_degree = 5;
    begin.step_tick_hz = 40_000;
    begin.max_acceleration = 100.0;
    begin.actuator_max_acceleration.fill(100.0);
    begin.actuator_max_velocity.fill(100.0);
    begin.actuator_lower_limit.fill(-100.0);
    begin.actuator_upper_limit.fill(100.0);
    begin.actuator_overtravel.fill(0.0);
    begin.steps_per_unit.fill(100_000.0);
    begin.min_step_ticks.fill(1);
    begin.actuator_ratio.fill(1.0);
    begin.actuator_joint[1] = 1;
    begin.link_loss_timeout_ns = 2_000_000_000;
    if process {
        begin.channel_count = 1;
        begin.channel_kind[0] = 1;
        begin.channel_id[..6].copy_from_slice(b"spray\0");
    }
    let mut body = vec![0; SessionBegin6::SIZE];
    begin.encode(&mut body).unwrap();
    assert!(send(&mut device, 1, &body));
    let (_, body) = decode_frame6(device.outbox.front().unwrap()).unwrap();
    let ack = SessionAck6::decode(body).unwrap();
    assert_eq!(ack.status, 1);
    assert_eq!(ack.max_path_clock_width_periods, MAX_PATH_CLOCK_WIDTH_PERIODS);
    let begin = QueueBegin6 {
        queue_revision: 1,
        replace_after_ticks: 0,
        expected_position: [0.0; 64],
        expected_velocity: [0.0; 64],
        actuator_count: 2,
        clock_required: 1,
    };
    let mut body = vec![0; QueueBegin6::SIZE];
    begin.encode(&mut body).unwrap();
    assert!(send(&mut device, 5, &body));
    let header = Segment6Header {
        queue_revision: 1,
        plan_id: 8,
        t0_ticks: 0,
        duration_ticks: 1_000_000,
        degree: 4,
        actuator_count: 2,
        ends_at_rest: 0,
        purpose: 0,
    };
    let mut body = vec![0; Segment6Header::SIZE + 2 * Segment6Coefficients::SIZE];
    header.encode(&mut body[..Segment6Header::SIZE]).unwrap();
    for a in 0..2 {
        let row = Segment6Coefficients {
            actuator: a as u8,
            base_steps: 0,
            c0: 0.0,
            c1: 0.0,
            c2: 0.0,
            c3: if a == 0 { 0.125 } else { 0.0 },
            c4: if a == 1 { 0.0625 } else { 0.0 },
            c5: 0.0,
        };
        let offset = Segment6Header::SIZE + a * Segment6Coefficients::SIZE;
        row.encode(&mut body[offset..offset + Segment6Coefficients::SIZE]).unwrap();
    }
    assert!(send(&mut device, 6, &body));
    if process {
        let event = Event6 {
            queue_revision: 1,
            plan_id: 8,
            path_ticks: 0,
            channel: 0,
            kind: 1,
            hold_policy: 2,
            digital: 1,
            analog: 0.0,
            argument: 0.0,
            command: [0; 48],
        };
        let mut body = [0; Event6::SIZE];
        event.encode(&mut body).unwrap();
        assert!(send(&mut device, 16, &body));
    }
    let window = ClockWindow6 {
        queue_revision: 1,
        width_periods: 60,
        owner_period_ticks: 1000,
        primary_until_ticks: 800_000,
        support_until_ticks: 1_000_000,
    };
    let mut body = [0; ClockWindow6::SIZE];
    window.encode(&mut body).unwrap();
    assert!(send(&mut device, 25, &body));
    let mut body = [0; Commit6::SIZE];
    Commit6 { through_ticks: 1_000_000 }.encode(&mut body).unwrap();
    assert!(send(&mut device, 7, &body));
    device
}
fn assert_source(device: &VirtualDevice) {
    let core = device.core.as_ref().unwrap();
    let s = (core.path_clock() as f64 + core.path_fraction()) / 1_000_000.0;
    let q = core.positions();
    assert!((q[0] - s * s * s / 8.0).abs() < 1e-12);
    assert!((q[1] - s * s * s * s / 16.0).abs() < 1e-12);
}

#[test]
fn ready_guard_holds_process_and_source_without_a_fault_or_discard() {
    let mut device = ready_curve_with_process(true);
    assert!(device.advance(100_000_000));
    assert_eq!(device.board.digital(0), Some(true));
    assert!(device.advance(1_000_000_000));
    assert_source(&device);
    let core = device.core.as_ref().unwrap();
    let token = core.held_token().expect("automatic ready stop retains its source token");
    assert!(!core.underflow());
    assert!(!core.is_stopped());
    assert_eq!(core.stop_reason(), None);
    assert!(token.path_ticks < 1_000_000);
    assert_eq!(device.board.digital(0), Some(false));
    assert!(device.advance(1_100_000_000));
    assert_eq!(device.core.as_ref().unwrap().held_token(), Some(token));
    assert_eq!(device.board.digital(0), Some(false));
    assert!(!send(&mut device, 9, &[]), "moving Held source still requires typed restart");
}

#[test]
fn wire_hold_reaches_the_ready_curve_stop_at_every_step_phase() {
    let mut worst_onset_ns = 0;
    let mut worst_output_ns = 0;
    for phase in 0..40u64 {
        let mut device = ready_curve();
        let request_ns = 100_000_000 + phase * 25_000;
        assert!(device.advance(request_ns));
        assert!(send(&mut device, 8, &[]));
        let mut onset = 0;
        let mut output_onset = 0;
        for tick in 1..=7240 {
            assert!(device.advance(request_ns + tick * 25_000));
            assert_source(&device);
            let nominal_seconds = device.board.now_ticks() as f64 / 1_000_000.0;
            let nominal_x = ((0.125 * nominal_seconds) * nominal_seconds) * nominal_seconds;
            if output_onset == 0 && device.core.as_ref().unwrap().positions()[0] < nominal_x {
                output_onset = tick * 25_000;
            }
            if onset == 0 && device.core.as_ref().unwrap().clock_rate_jet().unwrap().first < 0.0 {
                onset = tick * 25_000;
            }
        }
        worst_onset_ns = worst_onset_ns.max(onset);
        worst_output_ns = worst_output_ns.max(output_onset);
        assert!(output_onset > 0 && output_onset <= 1_100_000);
        assert!(onset > 0 && onset <= 1_025_000);
        let core = device.core.as_ref().unwrap();
        assert_eq!(core.rate(), 0.0);
        let held = core.positions();
        assert!(!send(&mut device, 9, &[]), "moving source cannot bypass typed restart");
        let mut body = [0; FeedOverride6::SIZE];
        FeedOverride6 { scale: 0.75 }.encode(&mut body).unwrap();
        assert!(send(&mut device, 19, &body));
        assert!(device.advance(request_ns + 190_000_000));
        assert_eq!(device.core.as_ref().unwrap().positions(), held);
        assert_eq!(device.core.as_ref().unwrap().rate(), 0.0);
        assert_eq!(device.core.as_ref().unwrap().stop_reason(), None);
    }
    assert!(worst_onset_ns <= 1_025_000);
    eprintln!("DEVICE_CLOCK_DIRECT_FRAME phases=40 owner_ns=1000000 step_ns=25000 filter_onset_ns={worst_onset_ns} output_onset_ns={worst_output_ns} serial_dispatch_included=false streaming_window_sweep=false");
}

#[test]
fn wire_override_is_filtered_and_cannot_lose_the_clock_policy() {
    let mut device = ready_curve();
    assert!(device.advance(100_025_000));
    let mut body = [0; FeedOverride6::SIZE];
    FeedOverride6 { scale: 0.5 }.encode(&mut body).unwrap();
    assert!(send(&mut device, 19, &body));
    assert!(device.advance(290_025_000));
    assert_source(&device);
    assert_eq!(device.core.as_ref().unwrap().rate(), 0.5);
    let mut body = [0; Commit6::SIZE];
    Commit6 { through_ticks: 1_000_000 }.encode(&mut body).unwrap();
    // A repeated compact prefix commit retains the declared policy.
    assert!(send(&mut device, 7, &body));
    let mut body = [0; FeedOverride6::SIZE];
    FeedOverride6 { scale: 2.0 }.encode(&mut body).unwrap();
    assert!(send(&mut device, 19, &body));
    assert!(device.advance(480_025_000));
    assert_source(&device);
    assert_eq!(device.core.as_ref().unwrap().rate(), 1.0);
}

fn held_request(device: &mut VirtualDevice) -> HeldRestart6 {
    assert!(device.advance(100_025_000));
    assert!(send(device, 8, &[]));
    assert!(device.advance(300_025_000));
    device.publish_state();
    let status = device
        .outbox
        .iter()
        .rev()
        .find_map(|frame| {
            let (kind, body) = decode_frame6(frame).unwrap();
            if kind == 27 {
                Some(HeldState6::decode(body).unwrap())
            } else {
                None
            }
        })
        .unwrap();
    let token = device.core.as_ref().unwrap().held_token().unwrap();
    assert_eq!(status.fraction_bits, token.fraction_bits);
    assert_eq!(status.path_ticks, token.path_ticks);
    assert_eq!(status.control_revision, token.control_revision);
    HeldRestart6 {
        session: device.session,
        queue_revision: status.queue_revision + 1,
        held_source_revision: status.held_source_revision,
        control_revision: status.control_revision,
        plan_id: status.plan_id,
        path_ticks: status.path_ticks,
        fraction_bits: status.fraction_bits,
        actuator_count: 2,
        maximum_position_step: [1e-9; 64],
    }
}
fn restart_ack(device: &mut VirtualDevice, request: HeldRestart6) -> HeldRestartAck6 {
    let mut body = [0; HeldRestart6::SIZE];
    request.encode(&mut body).unwrap();
    assert!(send(device, 20, &body));
    let ack = device
        .outbox
        .iter()
        .rev()
        .find_map(|frame| {
            let (kind, body) = decode_frame6(frame).unwrap();
            if kind == 26 {
                Some(HeldRestartAck6::decode(body).unwrap())
            } else {
                None
            }
        })
        .unwrap();
    assert_eq!(ack.phase, 0);
    assert_eq!(ack.plan_id, request.plan_id);
    ack
}
fn commit_restart_source(device: &mut VirtualDevice, request: HeldRestart6) {
    // Ownership-only synthetic replacement. Production curved/shaped resume
    // still must retime the executed trace through the common certificate.
    let frozen = device.core.as_ref().unwrap().positions();
    let header = Segment6Header {
        queue_revision: request.queue_revision,
        plan_id: 9,
        t0_ticks: 0,
        duration_ticks: 1_000_000,
        degree: 3,
        actuator_count: 2,
        ends_at_rest: 0,
        purpose: 0,
    };
    let mut body = vec![0; Segment6Header::SIZE + 2 * Segment6Coefficients::SIZE];
    header.encode(&mut body[..Segment6Header::SIZE]).unwrap();
    for (a, &pos) in frozen.iter().enumerate().take(2) {
        let row = Segment6Coefficients {
            actuator: a as u8,
            base_steps: 0,
            c0: pos as f32,
            c1: 0.0,
            c2: 0.0,
            c3: 0.01,
            c4: 0.0,
            c5: 0.0,
        };
        let start = Segment6Header::SIZE + a * Segment6Coefficients::SIZE;
        row.encode(&mut body[start..start + Segment6Coefficients::SIZE]).unwrap();
    }
    assert!(send(device, 6, &body));
    let window = ClockWindow6 {
        queue_revision: request.queue_revision,
        width_periods: 60,
        owner_period_ticks: 1000,
        primary_until_ticks: 800_000,
        support_until_ticks: 1_000_000,
    };
    let mut body = [0; ClockWindow6::SIZE];
    window.encode(&mut body).unwrap();
    assert!(send(device, 25, &body));
    let mut body = [0; Commit6::SIZE];
    Commit6 { through_ticks: 1_000_000 }.encode(&mut body).unwrap();
    assert!(send(device, 7, &body));
    let ack = device
        .outbox
        .iter()
        .rev()
        .find_map(|frame| {
            let (kind, body) = decode_frame6(frame).unwrap();
            if kind == 26 {
                Some(HeldRestartAck6::decode(body).unwrap())
            } else {
                None
            }
        })
        .unwrap();
    assert_eq!(ack.phase, 1);
    assert_eq!(ack.plan_id, 9);
    assert_eq!(ack.accepted, 1);
    assert_eq!(ack.queue_revision, request.queue_revision);
    assert_eq!(ack.control_revision, request.control_revision);
}
#[test]
fn held_wire_restart_is_acknowledged_idempotent_and_releases_only_on_activation() {
    let mut device = ready_curve();
    let request = held_request(&mut device);
    let frozen = device.core.as_ref().unwrap().positions();
    assert_eq!(restart_ack(&mut device, request).accepted, 1);
    assert_eq!(restart_ack(&mut device, request).accepted, 1); // Lost-ack retry.
    assert_eq!(device.core.as_ref().unwrap().executing_plan_id(), 8);
    assert_eq!(device.core.as_ref().unwrap().positions(), frozen);
    assert!(device.advance(310_025_000));
    assert_eq!(device.core.as_ref().unwrap().positions(), frozen);
    commit_restart_source(&mut device, request);
    assert_eq!(device.core.as_ref().unwrap().positions(), frozen);
    assert!(device.advance(310_050_000));
    assert_eq!(device.core.as_ref().unwrap().executing_plan_id(), 9);
    assert!(!device.core.as_mut().unwrap().take_restart_release()); // Consumed by event owner.
    assert!(device.advance(320_025_000));
    assert!(device.core.as_ref().unwrap().velocities()[0] > 0.0);
}
#[test]
fn stale_wire_restart_is_benign_and_later_hold_wins_before_commit() {
    let mut device = ready_curve();
    let request = held_request(&mut device);
    let frozen = device.core.as_ref().unwrap().positions();
    let mut wrong = request;
    wrong.session += 1;
    assert_eq!(restart_ack(&mut device, wrong).accepted, 0);
    assert_eq!(device.core.as_ref().unwrap().revision(), 1);
    assert_eq!(restart_ack(&mut device, request).accepted, 1);
    assert!(send(&mut device, 8, &[]));
    // A repeated request cannot defeat the newer HOLD or restage the suffix.
    assert_eq!(restart_ack(&mut device, request).accepted, 0);
    assert_eq!(device.core.as_ref().unwrap().stop_reason(), None);
    commit_restart_source(&mut device, request);
    assert!(device.advance(320_025_000));
    assert_eq!(device.core.as_ref().unwrap().positions(), frozen);
    assert_eq!(device.core.as_ref().unwrap().rate(), 0.0);
    assert!(!device.core.as_mut().unwrap().take_restart_release());
}

#[test]
fn typed_wire_restart_defers_process_restore_and_new_safe_event_has_precedence() {
    for new_safe_event in [false, true] {
        let mut device = ready_curve_with_process(true);
        let request = held_request(&mut device);
        assert_eq!(device.board.digital(0), Some(false));
        assert_eq!(restart_ack(&mut device, request).accepted, 1);
        if new_safe_event {
            let event = Event6 {
                queue_revision: request.queue_revision,
                plan_id: 9,
                path_ticks: 0,
                channel: 0,
                kind: 1,
                hold_policy: 2,
                digital: 0,
                analog: 0.0,
                argument: 0.0,
                command: [0; 48],
            };
            let mut body = [0; Event6::SIZE];
            event.encode(&mut body).unwrap();
            assert!(send(&mut device, 16, &body));
        }
        let before = device.board.records().len();
        commit_restart_source(&mut device, request);
        assert_eq!(device.board.digital(0), Some(false));
        assert!(device.advance(300_050_000));
        assert_eq!(device.board.digital(0), Some(!new_safe_event));
        if new_safe_event {
            assert!(
                device.board.records()[before..].iter().all(|r| !matches!(r.output, Output::Digital(0, true))),
                "no old-live/new-safe transient"
            );
        }
    }
}

#[test]
fn controlled_clock_context_pairs_with_state_across_a_zero_origin_restart() {
    let mut device = ready_curve();
    let request = held_request(&mut device);
    assert_eq!(restart_ack(&mut device, request).accepted, 1);
    let context = |device: &VirtualDevice| {
        device
            .outbox
            .iter()
            .rev()
            .find_map(|frame| {
                let (kind, body) = decode_frame6(frame).unwrap();
                if kind == 28 {
                    Some(ClockState6::decode(body).unwrap())
                } else {
                    None
                }
            })
            .unwrap()
    };
    let staged = context(&device);
    assert_eq!(staged.queue_revision, 2);
    assert_eq!(staged.source_revision, 1);
    assert_eq!(staged.path_ticks, request.path_ticks);
    assert_eq!(staged.fraction_bits, request.fraction_bits);
    assert_eq!(staged.rate, 0.0);
    commit_restart_source(&mut device, request);
    assert!(device.advance(320_025_000));
    let active = context(&device);
    assert_eq!(active.queue_revision, 2);
    assert_eq!(active.source_revision, 2);
    assert!(active.path_ticks < request.path_ticks);
    assert!(active.rate > 0.0);
    let state = device
        .outbox
        .iter()
        .rev()
        .find_map(|frame| {
            let (kind, body) = decode_frame6(frame).unwrap();
            if kind == 15 {
                Some(State6Header::decode(&body[..State6Header::SIZE]).unwrap())
            } else {
                None
            }
        })
        .unwrap();
    assert_eq!(active.timestamp_ticks, state.timestamp_ticks);
    assert_eq!(active.path_ticks, state.path_clock_ticks);
}

#[test]
fn command_revision_probe_is_read_only_before_and_after_hold() {
    let mut device = ready_curve();
    let core = device.core.take();
    let mut revision = 42;
    unsafe {
        assert_eq!(rkd_virtual_control_revision(&*device, &mut revision), 0);
        assert_eq!(revision, 42);
    }
    device.core = core;
    let tick = device.board.now_ticks();
    let cursor = device.core.as_ref().unwrap().path_clock();
    unsafe {
        assert_eq!(rkd_virtual_control_revision(&*device, std::ptr::null_mut()), 0);
        assert_eq!(rkd_virtual_control_revision(&*device, &mut revision), 1);
    }
    assert_eq!(revision, 0);
    assert!(send(&mut device, 8, &[]));
    unsafe {
        assert_eq!(rkd_virtual_control_revision(&*device, &mut revision), 1);
    }
    assert_eq!(revision, 1);
    assert_eq!(device.board.now_ticks(), tick);
    assert_eq!(device.core.as_ref().unwrap().path_clock(), cursor);
}
