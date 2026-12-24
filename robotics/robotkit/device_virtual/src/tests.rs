use super::*;
use robotkit_device_protocol::config_digest::config_digest6;
use robotkit_device_protocol::device_wire6::*;
use robotkit_device_protocol::frame6::{decode_frame6, encode_frame6, MAX_FRAME_SIZE};

fn send<T: Sized>(device: &mut VirtualDevice, kind: u8, payload: &[u8]) -> bool {
    let _ = std::mem::size_of::<T>();
    let mut frame = vec![0; MAX_FRAME_SIZE];
    let size = encode_frame6(kind, payload, &mut frame).unwrap();
    device.feed(&frame[..size])
}

#[test]
fn session_queue_and_step_position() {
    let controller = [7; 16];
    let mut scale = [1.0; ACTUATORS];
    scale[0] = 1_000.0;
    let mut device = VirtualDevice::new(1_000_000, 40_000, 50_000, 0, 3, scale, controller, 1).unwrap();
    device.board.step_pulse(1, true); // An unused output need not already be at zero.
    let begin = SessionBegin6 {
        session: 9,
        protocol_version: PROTOCOL_VERSION,
        expected_controller: controller,
        actuator_count: 1,
        max_degree: 5,
        step_tick_hz: 40_000,
        max_acceleration: 10.0,
        actuator_max_acceleration: [10.0; 64],
        actuator_max_velocity: [10.0; 64],
        actuator_lower_limit: [-10.0; 64],
        actuator_upper_limit: [10.0; 64],
        actuator_overtravel: [0.0; 64],
        steps_per_unit: [1_000.0; 64],
        min_step_ticks: [1; 64],
        direction_setup_ticks: [0; 64],
        actuator_joint: [0; 64],
        actuator_ratio: [1.0; 64],
        dual_drive_skew_bound: [0.0; 64],
        link_loss_timeout_ns: 2_000_000_000,
        input_count: 0,
        input_actuator: [0; 64],
        input_active_high: 0,
        channel_count: 0,
        channel_id: [0; 1536],
        channel_kind: [0; 32],
        safe_digital: [0; 32],
        safe_analog: [0.0; 32],
        safe_argument: [0.0; 32],
        safe_command: [0; 1536],
        channel_stop_policy: [0; 32],
    };
    let mut session = vec![0; SessionBegin6::SIZE];
    begin.encode(&mut session).unwrap();
    assert!(send::<SessionBegin6>(&mut device, 1, &session));
    let (_, payload) = decode_frame6(device.outbox.front().unwrap()).unwrap();
    let ack = SessionAck6::decode(payload).unwrap();
    assert_eq!(ack.status, 1);
    assert_eq!(ack.actuator_count, 1);
    assert_eq!(device.active_count, 1);
    let queue = QueueBegin6 {
        queue_revision: 1,
        replace_after_ticks: 50_000,
        expected_position: [0.0; 64],
        expected_velocity: [0.0; 64],
        actuator_count: 1,
        clock_required: 0,
    };
    let mut body = vec![0; QueueBegin6::SIZE];
    queue.encode(&mut body).unwrap();
    assert!(send::<QueueBegin6>(&mut device, 5, &body));
    let header = Segment6Header {
        queue_revision: 1,
        plan_id: 8,
        t0_ticks: 50_000,
        duration_ticks: 1_000_000,
        degree: 1,
        actuator_count: 1,
        ends_at_rest: 1,
        purpose: 0,
    };
    let row = Segment6Coefficients { actuator: 0, base_steps: 0, c0: 0.0, c1: 0.5, c2: 0.0, c3: 0.0, c4: 0.0, c5: 0.0 };
    let mut segment = vec![0; Segment6Header::SIZE + Segment6Coefficients::SIZE];
    header.encode(&mut segment[..Segment6Header::SIZE]).unwrap();
    row.encode(&mut segment[Segment6Header::SIZE..]).unwrap();
    assert!(send::<Segment6Header>(&mut device, 6, &segment));
    let mut commit = [0; Commit6::SIZE];
    Commit6 { through_ticks: 1_050_000 }.encode(&mut commit).unwrap();
    assert!(send::<Commit6>(&mut device, 7, &commit));
    assert!(device.advance(500_000_000));
    assert!(
        (device.board.step_counts()[0] - 250).abs() <= 1,
        "steps={} path={}",
        device.board.step_counts()[0],
        device.core.as_ref().unwrap().path_clock()
    );
    assert!(!device.core.as_ref().unwrap().underflow());
    assert_eq!(device.board.step_counts()[1..3], [1, 0]);
}

fn begin_for(expected: [u8; 16]) -> SessionBegin6 {
    SessionBegin6 {
        session: 9,
        protocol_version: PROTOCOL_VERSION,
        expected_controller: expected,
        actuator_count: 1,
        max_degree: 5,
        step_tick_hz: 40_000,
        max_acceleration: 10.0,
        actuator_max_acceleration: [10.0; 64],
        actuator_max_velocity: [10.0; 64],
        actuator_lower_limit: [-10.0; 64],
        actuator_upper_limit: [10.0; 64],
        actuator_overtravel: [0.0; 64],
        steps_per_unit: [1_000.0; 64],
        min_step_ticks: [1; 64],
        direction_setup_ticks: [0; 64],
        actuator_joint: [0; 64],
        actuator_ratio: [1.0; 64],
        dual_drive_skew_bound: [0.0; 64],
        link_loss_timeout_ns: 2_000_000_000,
        input_count: 0,
        input_actuator: [0; 64],
        input_active_high: 0,
        channel_count: 0,
        channel_id: [0; 1536],
        channel_kind: [0; 32],
        safe_digital: [0; 32],
        safe_analog: [0.0; 32],
        safe_argument: [0.0; 32],
        safe_command: [0; 1536],
        channel_stop_policy: [0; 32],
    }
}

fn ack_to(device: &mut VirtualDevice, begin: &SessionBegin6) -> (SessionAck6, Vec<u8>) {
    let mut payload = vec![0; SessionBegin6::SIZE];
    begin.encode(&mut payload).unwrap();
    device.outbox.clear();
    assert!(send::<SessionBegin6>(device, 1, &payload));
    let frame = device.outbox.pop_front().unwrap();
    let (kind, body) = decode_frame6(&frame).unwrap();
    assert_eq!(kind, 2);
    (SessionAck6::decode(body).unwrap(), payload)
}

#[test]
fn session_names_its_controller_and_acknowledges_the_digest() {
    let controller = [7; 16];
    let mut scale = [1.0; ACTUATORS];
    scale[0] = 1_000.0;
    let mut device = VirtualDevice::new(1_000_000, 40_000, 50_000, 0, 1, scale, controller, 1).unwrap();
    // A configuration for another board, and one that asks the board to identify itself, are
    // refused, and the refusal still says who the board is.
    for expected in [[8; 16], [0; 16]] {
        let (ack, _) = ack_to(&mut device, &begin_for(expected));
        assert_eq!(ack.status, 0);
        assert_eq!(ack.controller, controller);
        assert!(device.core.is_none());
    }
    let (ack, payload) = ack_to(&mut device, &begin_for(controller));
    assert_eq!(ack.status, 1);
    assert_eq!(ack.controller, controller);
    assert_eq!(ack.config_digest, config_digest6(&payload));
    // The session id is not part of the digest; any other field is.
    let mut other = begin_for(controller);
    other.session = 10;
    let (again, _) = ack_to(&mut device, &other);
    assert_eq!(again.config_digest, ack.config_digest);
    other.max_acceleration = 11.0;
    let (changed, _) = ack_to(&mut device, &other);
    assert_ne!(changed.config_digest, ack.config_digest);
}
fn welding_device(grounded: bool) -> VirtualDevice {
    welding_device_with_duration(grounded, 1_000_000)
}

fn nutrunner_device(vacuum_policy: u8) -> VirtualDevice {
    let mut d = VirtualDevice::new(1_000_000, 40_000, 50_000, 0, 1, [1_000.0; ACTUATORS], [7; 16], 1).unwrap();
    let parameters = [0.0, 0.0, 1.0, 2.0, 3.0, 0.05];
    assert_eq!(unsafe { rkd_virtual_configure_peripheral(&mut d, 3, parameters.as_ptr(), parameters.len()) }, 1);
    let mut begin = begin_for([7; 16]);
    begin.channel_count = 4;
    begin.channel_kind[..4].copy_from_slice(&[1, 1, 2, 1]);
    begin.channel_stop_policy[3] = vacuum_policy;
    for (i, name) in
        [b"start".as_slice(), b"direction".as_slice(), b"program".as_slice(), b"vacuum".as_slice()].iter().enumerate()
    {
        begin.channel_id[i * 48..i * 48 + name.len()].copy_from_slice(name);
    }
    assert_eq!(ack_to(&mut d, &begin).0.status, if vacuum_policy == 1 { 1 } else { 0 });
    d
}
fn capture_nutrunner(d: &mut VirtualDevice, time: f64) -> bool {
    for (i, value) in [16.5, 12.5, 0.0, 5.0, 5.0, 1.0, 1.0].iter().enumerate() {
        assert_eq!(unsafe { rkd_virtual_set_peripheral_input(d, 3, i as u32, *value) }, 1);
    }
    (unsafe { rkd_virtual_set_peripheral_input(d, 3, 7, time) }) == 1
}
#[test]
fn nutrunner_sensor_frames_keep_the_physical_acquisition_ticks() {
    let mut d = nutrunner_device(1);
    assert!(capture_nutrunner(&mut d, 0.0));
    assert!(d.advance(10_000_000));
    let mut sensors = Vec::new();
    while let Some(frame) = d.take_frame() {
        let (kind, body) = decode_frame6(&frame).unwrap();
        if kind == 17 {
            let header = Sensor6Header::decode(&body[..Sensor6Header::SIZE]).unwrap();
            assert_eq!(header.value_count, 7);
            assert_eq!(header.sequence, 1);
            assert_eq!(header.timestamp_ticks, 50_000);
            assert_eq!(Sensor6Value::decode(&body[Sensor6Header::SIZE..Sensor6Header::SIZE + 4]).unwrap().value, 16.5);
            sensors.push(header);
        }
    }
    assert_eq!(sensors.len(), 1);
    assert!(d.advance(20_000_000));
    while let Some(frame) = d.take_frame() {
        assert_ne!(decode_frame6(&frame).unwrap().0, 17);
    }
    assert!(!capture_nutrunner(&mut d, 0.0));
    assert!(capture_nutrunner(&mut d, 30_000_000.0));
    assert_eq!(d.nutrunner.as_ref().unwrap().source_ticks, 80_000);
}
#[test]
fn nutrunner_watchdog_stops_executed_outputs_without_inventing_a_result() {
    let mut d = nutrunner_device(1);
    assert!(capture_nutrunner(&mut d, 0.0));
    d.board.set_digital(0, true);
    d.board.set_digital(1, true);
    d.board.set_digital(3, true);
    assert!(d.advance(50_000_000));
    assert_eq!(d.core.as_ref().unwrap().stop_reason(), Some(StopReason::ProcessFault));
    for i in [0, 1, 3] {
        assert_eq!(d.board.digital(i), Some(false));
    }
    assert_eq!(d.nutrunner.as_ref().unwrap().sequence, 1);
    assert_eq!(d.nutrunner.as_ref().unwrap().source_ticks, 50_000);
    assert_eq!(unsafe { rkd_virtual_set_peripheral_input(&mut d, 3, 0, 1.0) }, 0);
}
fn send_controller_output(
    d: &mut VirtualDevice,
    sequence: u64,
    channel: u8,
    kind: u8,
    digital: u8,
    analog: f32,
) -> bool {
    let output = ControllerOutput6 { session: d.session, sequence, channel, kind, digital, analog };
    let mut body = [0; ControllerOutput6::SIZE];
    output.encode(&mut body).unwrap();
    send::<ControllerOutput6>(d, 18, &body)
}
#[test]
fn nutrunner_controller_outputs_execute_without_an_arm_queue() {
    let mut d = nutrunner_device(1);
    assert!(capture_nutrunner(&mut d, 0.0));
    assert!(send_controller_output(&mut d, 1, 2, 2, 0, 3.0));
    assert_eq!(d.board.analog(2), Some(3.0));
    assert!(send_controller_output(&mut d, 2, 3, 1, 1, 0.0));
    assert!(send_controller_output(&mut d, 3, 0, 1, 1, 0.0));
    assert_eq!(d.board.digital(0), Some(true));
    assert_eq!(d.board.digital(3), Some(true));
    assert!(!send_controller_output(&mut d, 2, 0, 1, 0, 0.0));
    assert!(!send_controller_output(&mut d, 4, 2, 1, 1, 0.0));
    assert!(!send_controller_output(&mut d, 4, 4, 1, 1, 0.0));
    assert_eq!(d.board.digital(0), Some(true));
    assert!(send_controller_output(&mut d, 4, 0, 1, 0, 0.0));
    assert_eq!(d.board.digital(0), Some(false));
    assert!(send::<SessionBegin6>(&mut d, 11, &[]));
    assert_eq!(d.board.digital(3), Some(true));
    assert_eq!(d.board.analog(2), Some(0.0));
    assert!(send_controller_output(&mut d, 5, 3, 1, 0, 0.0));
    assert_eq!(d.board.digital(3), Some(false));
}
#[test]
fn controller_outputs_keep_the_link_lease_after_arm_stop() {
    let mut d = nutrunner_device(1);
    assert!(send::<SessionBegin6>(&mut d, 11, &[]));
    assert!(d.advance(1_000_000));
    assert!(send_controller_output(&mut d, 1, 2, 2, 0, 1.0));
    assert!(d.advance(2_100_000_000));
    assert_eq!(d.core.as_ref().unwrap().stop_reason(), Some(StopReason::LinkLost));
    assert_eq!(d.board.analog(2), Some(0.0));
    assert!(!send_controller_output(&mut d, 2, 0, 1, 1, 0.0));
    assert!(send_controller_output(&mut d, 2, 0, 1, 0, 0.0));
}
#[test]
fn nutrunner_watchdog_can_fault_independent_reverse_after_arm_stop() {
    let mut d = nutrunner_device(1);
    assert!(capture_nutrunner(&mut d, 0.0));
    assert!(send::<SessionBegin6>(&mut d, 11, &[]));
    assert!(d.advance(1_000_000));
    assert!(send_controller_output(&mut d, 1, 3, 1, 1, 0.0));
    assert!(send_controller_output(&mut d, 2, 1, 1, 1, 0.0));
    assert!(d.advance(50_000_000));
    assert_eq!(d.core.as_ref().unwrap().stop_reason(), Some(StopReason::ProcessFault));
    assert_eq!(d.board.digital(1), Some(false));
    assert_eq!(d.board.digital(3), Some(false));
    assert_eq!(d.nutrunner.as_ref().unwrap().sequence, 1);
}
#[test]
fn controller_outputs_cannot_reenergize_an_emergency_stop() {
    let mut d = nutrunner_device(1);
    assert!(send_controller_output(&mut d, 1, 3, 1, 1, 0.0));
    assert!(send::<SessionBegin6>(&mut d, 12, &[]));
    assert_eq!(d.board.digital(3), Some(false));
    assert!(!send_controller_output(&mut d, 2, 3, 1, 1, 0.0));
    assert!(send_controller_output(&mut d, 2, 3, 1, 0, 0.0));
    for kind in [11, 10] {
        assert!(send::<SessionBegin6>(&mut d, kind, &[]));
        assert_eq!(d.core.as_ref().unwrap().stop_reason(), Some(StopReason::EmergencyStop));
        assert!(!send_controller_output(&mut d, 3, 3, 1, 1, 0.0));
    }
}
#[test]
fn local_operator_reset_preserves_counters_and_requires_fresh_outputs() {
    let mut d = nutrunner_device(1);
    assert!(send_controller_output(&mut d, 1, 3, 1, 1, 0.0));
    assert!(send::<SessionBegin6>(&mut d, 12, &[]));
    let position = d.core.as_ref().unwrap().positions();
    // A remote packet cannot acknowledge the physical operator's stop.
    assert!(!send::<SessionBegin6>(&mut d, 13, &[]));
    assert_eq!(d.core.as_ref().unwrap().stop_reason(), Some(StopReason::EmergencyStop));
    assert!(d.acknowledge_emergency_stop());
    let core = d.core.as_ref().unwrap();
    assert_eq!(core.stop_reason(), Some(StopReason::Stop));
    assert_eq!(core.positions(), position);
    assert_eq!(core.remaining_capacity(), CAPACITY);
    assert_eq!(d.board.digital(3), Some(false));
    assert!(d.advance(1_000_000));
    assert_eq!(d.board.digital(3), Some(false));
    assert_eq!(d.core.as_ref().unwrap().positions(), position);
    assert!(send_controller_output(&mut d, 2, 3, 1, 1, 0.0));
    assert_eq!(d.board.digital(3), Some(true));
}
#[test]
fn local_emergency_reset_does_not_clear_a_process_fault() {
    let mut d = nutrunner_device(1);
    d.core.as_mut().unwrap().stop(StopReason::ProcessFault);
    assert!(!d.acknowledge_emergency_stop());
    assert_eq!(d.core.as_ref().unwrap().stop_reason(), Some(StopReason::ProcessFault));
}
#[test]
fn repeated_stop_safes_new_independent_outputs_without_dropping_vacuum() {
    let mut d = nutrunner_device(1);
    assert!(capture_nutrunner(&mut d, 0.0));
    assert!(send_controller_output(&mut d, 1, 3, 1, 1, 0.0));
    assert!(send::<SessionBegin6>(&mut d, 11, &[]));
    assert!(d.advance(1_000_000)); // Wait for the original arm STOP to finish.
    assert!(send_controller_output(&mut d, 2, 2, 2, 0, 3.0));
    assert!(send_controller_output(&mut d, 3, 1, 1, 1, 0.0));
    assert!(d.advance(2_000_000));
    assert_eq!(d.board.digital(1), Some(true));
    assert!(send::<SessionBegin6>(&mut d, 11, &[]));
    assert_eq!(d.board.digital(1), Some(false));
    assert_eq!(d.board.analog(2), Some(0.0));
    assert_eq!(d.board.digital(3), Some(true));
}
#[test]
fn keep_on_stop_channel_safes_when_extended_host_lease_expires() {
    let controller = [7; 16];
    let mut d = VirtualDevice::new(1_000_000, 40_000, 0, 0, 1, [1_000.0; ACTUATORS], controller, 1).unwrap();
    let mut begin = begin_for(controller);
    begin.channel_count = 1;
    begin.channel_kind[0] = 1;
    begin.channel_id[..6].copy_from_slice(b"clamp\0");
    begin.channel_stop_policy[0] = 1;
    begin.link_loss_timeout_ns = 10_000_000; // 10 ms standard, 100 ms extended.
    assert_eq!(ack_to(&mut d, &begin).0.status, 1);
    assert!(send_controller_output(&mut d, 1, 0, 1, 1, 0.0));
    assert!(send::<SessionBegin6>(&mut d, 11, &[])); // Commanded Stop keeps clamp on.
    assert!(d.advance(50_000_000)); // Past standard 10 ms timeout, within 100 ms extended lease.
    assert_eq!(d.board.digital(0), Some(true));
    assert_eq!(d.core.as_ref().unwrap().stop_reason(), Some(StopReason::Stop));
    assert!(d.advance(110_000_000)); // Past 100 ms extended lease -> LinkLost safes clamp.
    assert_eq!(d.core.as_ref().unwrap().stop_reason(), Some(StopReason::LinkLost));
    assert_eq!(d.board.digital(0), Some(false));
}
#[test]
fn resume_frame_cannot_reenergize_outputs_after_emergency_stop() {
    let controller = [7; 16];
    let mut d = VirtualDevice::new(1_000_000, 40_000, 0, 0, 1, [1_000.0; ACTUATORS], controller, 1).unwrap();
    let mut begin = begin_for(controller);
    begin.channel_count = 1;
    begin.channel_kind[0] = 1;
    begin.channel_id[..8].copy_from_slice(b"spindle\0");
    assert_eq!(ack_to(&mut d, &begin).0.status, 1);

    let queue = QueueBegin6 {
        queue_revision: 1,
        replace_after_ticks: 0,
        expected_position: [0.0; 64],
        expected_velocity: [0.0; 64],
        actuator_count: 1,
        clock_required: 0,
    };
    let mut q = [0; QueueBegin6::SIZE];
    queue.encode(&mut q).unwrap();
    assert!(send::<QueueBegin6>(&mut d, 5, &q));
    let header = Segment6Header {
        queue_revision: 1,
        plan_id: 1,
        t0_ticks: 0,
        duration_ticks: 1_000_000,
        degree: 0,
        actuator_count: 1,
        ends_at_rest: 1,
        purpose: 0,
    };
    let row = Segment6Coefficients { actuator: 0, base_steps: 0, c0: 0.0, c1: 0.0, c2: 0.0, c3: 0.0, c4: 0.0, c5: 0.0 };
    let mut segment = vec![0; Segment6Header::SIZE + Segment6Coefficients::SIZE];
    header.encode(&mut segment[..Segment6Header::SIZE]).unwrap();
    row.encode(&mut segment[Segment6Header::SIZE..]).unwrap();
    assert!(send::<Segment6Header>(&mut d, 6, &segment));
    let event = Event6 {
        queue_revision: 1,
        plan_id: 1,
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
    assert!(send::<Event6>(&mut d, 16, &body));
    let mut commit = [0; Commit6::SIZE];
    Commit6 { through_ticks: 1_000_000 }.encode(&mut commit).unwrap();
    assert!(send::<Commit6>(&mut d, 7, &commit));

    assert!(d.advance(10_000_000));
    assert_eq!(d.board.digital(0), Some(true));
    // Emergency stop must turn spindle off, and a subsequent Resume frame is rejected without re-energizing it.
    assert!(send::<SessionBegin6>(&mut d, 12, &[]));
    assert_eq!(d.board.digital(0), Some(false));
    assert!(!send::<SessionBegin6>(&mut d, 9, &[]));
    assert_eq!(d.board.digital(0), Some(false));
    assert!(d.advance(20_000_000));
    assert_eq!(d.board.digital(0), Some(false));
}
#[test]
fn nutrunner_rejects_unsafe_vacuum_policy() {
    assert!(nutrunner_device(0).core.is_none());
}
fn welding_device_with_duration(grounded: bool, duration_ticks: u64) -> VirtualDevice {
    let mut d = VirtualDevice::new(1_000_000, 40_000, 0, 0, 1, [1_000.0; ACTUATORS], [7; 16], 1).unwrap();
    assert!(d.configure_welder(welder::WelderConfig {
        sensor_slot: 0,
        arc_channel: 0,
        wire_channel: 1,
        voltage_channel: 2,
        ignition_seconds: 0.002,
        no_arc_seconds: 0.02,
        efficiency: 0.9
    }));
    assert!(d.set_peripheral_input(1, 0, if grounded { 1.0 } else { 0.0 }));
    let mut begin = begin_for([7; 16]);
    begin.channel_count = 3;
    begin.channel_kind[0] = 1;
    begin.channel_kind[1] = 2;
    begin.channel_kind[2] = 2;
    for (i, name) in [b"arc".as_slice(), b"wire".as_slice(), b"voltage".as_slice()].iter().enumerate() {
        begin.channel_id[i * 48..i * 48 + name.len()].copy_from_slice(name);
    }
    begin.channel_stop_policy[2] = 1;
    begin.link_loss_timeout_ns = 100_000_000;
    assert_eq!(ack_to(&mut d, &begin).0.status, 1);
    let queue = QueueBegin6 {
        queue_revision: 1,
        replace_after_ticks: 0,
        expected_position: [0.0; 64],
        expected_velocity: [0.0; 64],
        actuator_count: 1,
        clock_required: 0,
    };
    let mut q = [0; QueueBegin6::SIZE];
    queue.encode(&mut q).unwrap();
    assert!(send::<QueueBegin6>(&mut d, 5, &q));
    let header = Segment6Header {
        queue_revision: 1,
        plan_id: 1,
        t0_ticks: 0,
        duration_ticks,
        degree: 0,
        actuator_count: 1,
        ends_at_rest: 1,
        purpose: 0,
    };
    let row = Segment6Coefficients { actuator: 0, base_steps: 0, c0: 0.0, c1: 0.0, c2: 0.0, c3: 0.0, c4: 0.0, c5: 0.0 };
    let mut segment = vec![0; Segment6Header::SIZE + Segment6Coefficients::SIZE];
    header.encode(&mut segment[..Segment6Header::SIZE]).unwrap();
    row.encode(&mut segment[Segment6Header::SIZE..]).unwrap();
    assert!(send::<Segment6Header>(&mut d, 6, &segment));
    for (channel, kind, digital, analog) in [(2, 2, 0, 24.0), (1, 2, 0, 8.0), (0, 1, 1, 0.0)] {
        let event = Event6 {
            queue_revision: 1,
            plan_id: 1,
            path_ticks: 0,
            channel,
            kind,
            hold_policy: 1,
            digital,
            analog,
            argument: 0.0,
            command: [0; 48],
        };
        let mut body = [0; Event6::SIZE];
        event.encode(&mut body).unwrap();
        assert!(send::<Event6>(&mut d, 16, &body));
    }
    let mut body = [0; Commit6::SIZE];
    Commit6 { through_ticks: duration_ticks }.encode(&mut body).unwrap();
    assert!(send::<Commit6>(&mut d, 7, &body));
    d
}

fn assert_weld_off(d: &VirtualDevice) {
    assert_eq!(d.board.digital(0), Some(false));
    assert_eq!(d.board.analog(1), Some(0.0));
    assert_eq!(d.weld_values().unwrap()[0], 0.0);
    assert_eq!(d.weld_values().unwrap()[5], 0.0);
}

#[test]
fn welding_stop_paths_safe_device_outputs() {
    for kind in [10, 11, 12] {
        let mut d = welding_device(true);
        assert!(d.advance(10_000_000));
        assert_eq!(d.weld_values().unwrap()[0], 1.0);
        assert_eq!(d.weld_values().unwrap()[1], 240.0);
        assert!(send::<SessionBegin6>(&mut d, kind, &[]));
        assert!(d.advance(11_000_000));
        assert_weld_off(&d);
    }
    let mut d = welding_device(true);
    assert!(d.advance(10_000_000));
    assert_eq!(d.weld_values().unwrap()[0], 1.0);
    assert!(d.advance(150_000_000));
    assert_weld_off(&d);
    assert_eq!(d.core.as_ref().unwrap().stop_reason(), Some(StopReason::LinkLost));
}

#[test]
fn welding_fault_safes_channels_on_device() {
    let mut d = welding_device(false);
    assert!(d.advance(30_000_000));
    assert_weld_off(&d);
    assert_eq!(d.weld_values().unwrap()[4], 1.0);
    assert_eq!(d.core.as_ref().unwrap().stop_reason(), Some(StopReason::ProcessFault));
    let mut d = welding_device(true);
    assert!(d.advance(10_000_000));
    assert!(d.set_peripheral_input(1, 0, 0.0));
    assert!(d.advance(11_000_000));
    assert_weld_off(&d);
    assert_eq!(d.weld_values().unwrap()[4], 2.0);
}

#[test]
fn welding_at_rest_still_requires_the_device_link_lease() {
    let mut d = welding_device_with_duration(true, 50_000);
    assert!(d.advance(60_000_000));
    assert_eq!(d.weld_values().unwrap()[0], 1.0);
    assert_eq!(d.core.as_ref().unwrap().stop_reason(), None);
    assert!(d.advance(150_000_000));
    assert_weld_off(&d);
    assert_eq!(d.core.as_ref().unwrap().stop_reason(), Some(StopReason::LinkLost));
}

#[test]
fn welding_rejects_unsafe_channel_policy() {
    let mut d = welding_device(true);
    let mut begin = begin_for([7; 16]);
    begin.channel_count = 3;
    begin.channel_kind[0] = 1;
    begin.channel_kind[1] = 2;
    begin.channel_kind[2] = 2;
    begin.channel_stop_policy[0] = 1;
    for (i, name) in [b"arc".as_slice(), b"wire".as_slice(), b"voltage".as_slice()].iter().enumerate() {
        begin.channel_id[i * 48..i * 48 + name.len()].copy_from_slice(name);
    }
    assert_eq!(ack_to(&mut d, &begin).0.status, 0);
}

#[test]
fn welding_feedback_travels_in_sensor_frames() {
    let mut d = welding_device(true);
    d.outbox.clear();
    assert!(d.advance(10_000_000));
    let frame = d.outbox.iter().find(|f| decode_frame6(f).unwrap().0 == 17).unwrap();
    let (_, body) = decode_frame6(frame).unwrap();
    let header = Sensor6Header::decode(&body[..Sensor6Header::SIZE]).unwrap();
    assert_eq!(header.session, 9);
    assert_eq!(header.slot, 0);
    assert_eq!(header.value_count, 6);
    assert_eq!(header.timestamp_ticks, 10_000);
    assert!(header.sequence > 1);
    for (i, expected) in d.weld_values().unwrap().iter().enumerate() {
        let start = Sensor6Header::SIZE + i * Sensor6Value::SIZE;
        assert_eq!(Sensor6Value::decode(&body[start..start + Sensor6Value::SIZE]).unwrap().value, *expected);
    }
}

#[test]
fn rejects_more_actuators_than_the_board_has() {
    let controller = [7; 16];
    let mut device = VirtualDevice::new(1_000_000, 40_000, 0, 0, 2, [1_000.0; ACTUATORS], controller, 1).unwrap();
    let mut begin = begin_for(controller);
    begin.actuator_count = 3;
    assert_eq!(ack_to(&mut device, &begin).0.status, 0);
    assert_eq!(device.active_count, 0);
    assert!(device.core.is_none());
}

#[test]
fn virtual_device_enforces_session_position_and_velocity_limits() {
    let controller = [7; 16];
    let mut device = VirtualDevice::new(1_000_000, 40_000, 0, 0, 1, [1_000.0; ACTUATORS], controller, 1).unwrap();
    let mut begin = begin_for(controller);
    begin.actuator_lower_limit[0] = -0.5;
    begin.actuator_upper_limit[0] = 0.5;
    begin.actuator_overtravel[0] = 0.1;
    begin.actuator_max_velocity[0] = 0.4;
    assert_eq!(ack_to(&mut device, &begin).0.status, 1);

    let queue = QueueBegin6 {
        queue_revision: 1,
        replace_after_ticks: 0,
        expected_position: [0.0; 64],
        expected_velocity: [0.0; 64],
        actuator_count: 1,
        clock_required: 0,
    };
    let mut q = [0; QueueBegin6::SIZE];
    queue.encode(&mut q).unwrap();
    assert!(send::<QueueBegin6>(&mut device, 5, &q));

    let send_seg = |device: &mut VirtualDevice, duration_ticks: u64, c1: f32, purpose: u8| -> bool {
        let header = Segment6Header {
            queue_revision: 1,
            plan_id: 1,
            t0_ticks: 0,
            duration_ticks,
            degree: 1,
            actuator_count: 1,
            ends_at_rest: 1,
            purpose,
        };
        let row = Segment6Coefficients { actuator: 0, base_steps: 0, c0: 0.0, c1, c2: 0.0, c3: 0.0, c4: 0.0, c5: 0.0 };
        let mut segment = vec![0; Segment6Header::SIZE + Segment6Coefficients::SIZE];
        header.encode(&mut segment[..Segment6Header::SIZE]).unwrap();
        row.encode(&mut segment[Segment6Header::SIZE..]).unwrap();
        send::<Segment6Header>(device, 6, &segment)
    };

    // Velocity 0.5 > max_velocity 0.4 is rejected even though end position 0.25 <= 0.5.
    assert!(!send_seg(&mut device, 500_000, 0.5, 0));
    // Position 0.6 > upper 0.5 is rejected for program motion (velocity 0.3 <= 0.4).
    assert!(!send_seg(&mut device, 2_000_000, 0.3, 0));
    // Homing (purpose 2) may reach 0.55 <= upper + overtravel (0.6).
    assert!(send_seg(&mut device, 2_000_000, 0.275, 2));
}

#[test]
fn paired_homing_rebase_hands_off_a_stationary_wire_queue() {
    let controller = [7; 16];
    let mut device = VirtualDevice::new(1_000_000, 40_000, 0, 0, 2, [1000.0; ACTUATORS], controller, 1).unwrap();
    let mut begin = begin_for(controller);
    begin.actuator_count = 2;
    begin.dual_drive_skew_bound[0] = 0.01;
    begin.dual_drive_skew_bound[1] = 0.01;
    assert_eq!(ack_to(&mut device, &begin).0.status, 1);
    let scope = |device: &mut VirtualDevice, sequence, action| {
        let record = HomingScope6 { session: 9, sequence, scope: 1, action, first: 0, second: 1, skew_bound: 0.02 };
        let mut body = [0; HomingScope6::SIZE];
        record.encode(&mut body).unwrap();
        assert!(send::<HomingScope6>(device, 21, &body));
    };
    let side = |device: &mut VirtualDevice, sequence, hold| {
        let record = HomingSide6 { session: 9, sequence, scope: 1, actuator: 0, hold };
        let mut body = [0; HomingSide6::SIZE];
        record.encode(&mut body).unwrap();
        assert!(send::<HomingSide6>(device, 22, &body));
    };
    let queue = |device: &mut VirtualDevice, revision, position, speed, duration, purpose| {
        let t0 = device.board.now_ticks();
        let mut expected = [0.0; ACTUATORS];
        expected[..2].fill(position);
        let record = QueueBegin6 {
            queue_revision: revision,
            replace_after_ticks: t0,
            expected_position: expected,
            expected_velocity: [0.0; ACTUATORS],
            actuator_count: 2,
            clock_required: 0,
        };
        let mut body = [0; QueueBegin6::SIZE];
        record.encode(&mut body).unwrap();
        assert!(send::<QueueBegin6>(device, 5, &body));
        let header = Segment6Header {
            queue_revision: revision,
            plan_id: revision,
            t0_ticks: t0,
            duration_ticks: duration,
            degree: 1,
            actuator_count: 2,
            ends_at_rest: 1,
            purpose,
        };
        let mut segment = vec![0; Segment6Header::SIZE + 2 * Segment6Coefficients::SIZE];
        header.encode(&mut segment[..Segment6Header::SIZE]).unwrap();
        for actuator in 0..2 {
            let row = Segment6Coefficients {
                actuator,
                base_steps: 0,
                c0: position as f32,
                c1: speed,
                c2: 0.0,
                c3: 0.0,
                c4: 0.0,
                c5: 0.0,
            };
            let start = Segment6Header::SIZE + actuator as usize * Segment6Coefficients::SIZE;
            row.encode(&mut segment[start..start + Segment6Coefficients::SIZE]).unwrap();
        }
        assert!(send::<Segment6Header>(device, 6, &segment));
        let mut commit = [0; Commit6::SIZE];
        Commit6 { through_ticks: t0 + duration }.encode(&mut commit).unwrap();
        assert!(send::<Commit6>(device, 7, &commit));
    };
    scope(&mut device, 1, 0);
    assert_eq!(device.homing_scope, Some(1));
    side(&mut device, 2, 1);
    queue(&mut device, 1, 0.0, 0.01, 400_000, 2);
    assert!(device.advance(400_000_000));
    assert_eq!((device.board.step_count(0), device.board.step_count(1)), (0, 4));
    scope(&mut device, 3, 2);
    assert!(device.advance(401_000_000));
    side(&mut device, 4, 0);
    // The normalized leader is halfway between the separate physical sides.
    queue(&mut device, 2, 0.002, 0.0, 1_000_000, 2);
    assert!(device.advance(411_000_000));
    assert_eq!((device.board.step_count(0), device.board.step_count(1)), (0, 4));
    scope(&mut device, 5, 2);
    assert!(device.advance(412_000_000));
    let batch = HomingCounterBatch6 {
        session: 9,
        sequence: 6,
        scope: 1,
        first: 0,
        second: 1,
        first_delta: 0.0,
        second_delta: 0.004,
    };
    let mut body = [0; HomingCounterBatch6::SIZE];
    batch.encode(&mut body).unwrap();
    assert!(send::<HomingCounterBatch6>(&mut device, 24, &body));
    assert_eq!(device.steps.counter_position(&device.board, 1), Some(0.0));
    scope(&mut device, 7, 1);
    assert_eq!(device.homing_scope, None);
    queue(&mut device, 3, 0.0, 0.0, 1_000_000, 0);
    assert!(device.advance(425_000_000));
    assert_eq!((device.board.step_count(0), device.board.step_count(1)), (0, 4));
    assert_eq!(device.core.as_ref().unwrap().stop_reason(), None);
    for sequence in 1..=7 {
        let ack = device
            .outbox
            .iter()
            .filter_map(|frame| {
                let (kind, body) = decode_frame6(frame).ok()?;
                if kind == 23 {
                    HomingControlAck6::decode(body).ok()
                } else {
                    None
                }
            })
            .find(|ack| ack.sequence == sequence)
            .unwrap();
        assert_eq!(ack.accepted, 1);
    }
}

// ---- heaters ----------------------------------------------------------------------------------------

fn heater_config() -> robotkit_device_protocol::heater::HeaterConfig {
    robotkit_device_protocol::heater::HeaterConfig {
        r0_ohm: 100_000.0,
        t0_c: 25.0,
        beta: 3950.0,
        pullup_ohm: 4_700.0,
        v_ref: 3.3,
        kp: 0.08,
        ki: 0.004,
        kd: 0.5,
        max_duty: 1.0,
        max_temperature_c: 275.0,
        min_extrude_c: 170.0,
        band_c: 3.0,
        pid_range_c: 10.0,
        gain_window_s: 20.0,
        gain_min_c: 2.0,
        hysteresis_c: 15.0,
        hysteresis_window_s: 10.0,
    }
}
fn heater_parameters() -> Vec<f64> {
    let hotend = heaters::parameters(
        heaters::Wiring { sensor_slot: 0, target_channel: 0, fan_channel: Some(1), extruder: None },
        &heater_config(),
        &heaters::Plant { capacity: 10.0, power: 40.0, loss: 0.06, fan_loss: 0.05, ambient: 22.0 },
    );
    let bed_config = robotkit_device_protocol::heater::HeaterConfig {
        kp: 0.2,
        ki: 0.0008,
        kd: 2.0,
        min_extrude_c: 0.0,
        max_temperature_c: 120.0,
        gain_window_s: 120.0,
        hysteresis_c: 10.0,
        hysteresis_window_s: 20.0,
        ..heater_config()
    };
    let bed = heaters::parameters(
        heaters::Wiring { sensor_slot: 1, target_channel: 2, fan_channel: None, extruder: None },
        &bed_config,
        &heaters::Plant { capacity: 500.0, power: 250.0, loss: 0.7, fan_loss: 0.0, ambient: 22.0 },
    );
    let mut all = vec![2.0];
    all.extend(hotend);
    all.extend(bed);
    all
}
/// A device holding 210 C on the hotend and 60 C on the bed for `seconds`, with the part fan at `fan`.
// Boxed: a device is large, and a test thread's stack (2 MiB) does not hold it beside a stop's frames in a debug build.
fn heating_device(keep_targets: bool, fan: f32, seconds: u64) -> Option<Box<VirtualDevice>> {
    heating_device_output(keep_targets, fan, seconds, false)
}
fn heating_device_output(keep_targets: bool, fan: f32, seconds: u64, open_loop: bool) -> Option<Box<VirtualDevice>> {
    let mut d = Box::new(VirtualDevice::new(1_000_000, 40_000, 0, 0, 1, [1_000.0; ACTUATORS], [7; 16], 1).unwrap());
    if open_loop {
        let legacy = heater_parameters();
        let mut extended = vec![2.0];
        for i in 0..2 {
            extended.extend_from_slice(
                &legacy[1 + i * heaters::PARAMETERS_PER_HEATER..1 + (i + 1) * heaters::PARAMETERS_PER_HEATER],
            );
            extended.extend_from_slice(if i == 0 { &[1.0, 420.0] } else { &[0.0, 0.0] });
        }
        assert_eq!(unsafe { rkd_virtual_configure_peripheral(&mut *d, 4, extended.as_ptr(), extended.len()) }, 1);
    } else {
        assert!(d.configure_heaters(&heater_parameters()));
    }
    let mut begin = begin_for([7; 16]);
    begin.channel_count = 3;
    begin.channel_kind[0] = 2;
    begin.channel_kind[1] = 2;
    begin.channel_kind[2] = 2;
    for (i, name) in
        [b"heater.hotend.target".as_slice(), b"fan.part".as_slice(), b"heater.bed.target".as_slice()].iter().enumerate()
    {
        begin.channel_id[i * 48..i * 48 + name.len()].copy_from_slice(name);
    }
    if keep_targets {
        begin.channel_stop_policy[0] = 1;
        begin.channel_stop_policy[2] = 1;
    }
    if open_loop {
        begin.channel_stop_policy[2] = 1;
    }
    begin.link_loss_timeout_ns = 1_000_000_000_000;
    if ack_to(&mut d, &begin).0.status != 1 {
        return None;
    }
    let duration_ticks = seconds * 1_000_000;
    let queue = QueueBegin6 {
        queue_revision: 1,
        replace_after_ticks: 0,
        expected_position: [0.0; 64],
        expected_velocity: [0.0; 64],
        actuator_count: 1,
        clock_required: 0,
    };
    let mut q = [0; QueueBegin6::SIZE];
    queue.encode(&mut q).unwrap();
    assert!(send::<QueueBegin6>(&mut d, 5, &q));
    let header = Segment6Header {
        queue_revision: 1,
        plan_id: 1,
        t0_ticks: 0,
        duration_ticks,
        degree: 0,
        actuator_count: 1,
        ends_at_rest: 1,
        purpose: 0,
    };
    let row = Segment6Coefficients { actuator: 0, base_steps: 0, c0: 0.0, c1: 0.0, c2: 0.0, c3: 0.0, c4: 0.0, c5: 0.0 };
    let mut segment = vec![0; Segment6Header::SIZE + Segment6Coefficients::SIZE];
    header.encode(&mut segment[..Segment6Header::SIZE]).unwrap();
    row.encode(&mut segment[Segment6Header::SIZE..]).unwrap();
    assert!(send::<Segment6Header>(&mut d, 6, &segment));
    for (channel, analog) in [(0, 210.0), (2, 60.0), (1, fan)] {
        let event = Event6 {
            queue_revision: 1,
            plan_id: 1,
            path_ticks: 0,
            channel,
            kind: 2,
            hold_policy: 1,
            digital: 0,
            analog,
            argument: 0.0,
            command: [0; 48],
        };
        let mut body = [0; Event6::SIZE];
        event.encode(&mut body).unwrap();
        assert!(send::<Event6>(&mut d, 16, &body));
    }
    let mut body = [0; Commit6::SIZE];
    Commit6 { through_ticks: duration_ticks }.encode(&mut body).unwrap();
    assert!(send::<Commit6>(&mut d, 7, &body));
    Some(d)
}

#[test]
fn peripheral_inputs_are_routed_by_explicit_kind() {
    let mut d = VirtualDevice::new(1_000_000, 40_000, 0, 0, 1, [1_000.0; ACTUATORS], [7; 16], 1).unwrap();
    unsafe {
        assert_eq!(rkd_virtual_set_peripheral_input(std::ptr::null_mut(), 1, 0, 1.0), 0);
        for kind in [0, 1, 2, 99] {
            assert_eq!(rkd_virtual_set_peripheral_input(&mut d, kind, 0, 1.0), 0);
        }
    }
    assert!(d.configure_heaters(&heater_parameters()));
    assert!(d.configure_welder(welder::WelderConfig {
        sensor_slot: 2,
        arc_channel: 4,
        wire_channel: 5,
        voltage_channel: 6,
        ignition_seconds: 0.02,
        no_arc_seconds: 0.2,
        efficiency: 0.8
    }));
    unsafe {
        // Both kinds have input zero. Heater presence must not redirect the welding input.
        assert_eq!(rkd_virtual_set_peripheral_input(&mut d, 1, 0, 1.0), 1);
        assert!(d.welder.as_ref().unwrap().grounded);
        assert_eq!(rkd_virtual_set_peripheral_input(&mut d, 2, heaters::input::SENSOR_SHORT, 1.0), 1);
        for (kind, input, value) in
            [(99, 0, 0.0), (1, 1, 0.0), (1, 0, 0.5), (1, 0, f64::NAN), (2, u32::MAX, 1.0), (2, 0, f64::INFINITY)]
        {
            assert_eq!(rkd_virtual_set_peripheral_input(&mut d, kind, input, value), 0);
        }
        assert!(d.welder.as_ref().unwrap().grounded);
        assert_eq!(rkd_virtual_set_peripheral_input(&mut d, 2, 0, 0.0), 1);
        assert!(d.welder.as_ref().unwrap().grounded);
        assert_eq!(rkd_virtual_set_peripheral_input(&mut d, 1, 0, 0.0), 1);
        assert!(!d.welder.as_ref().unwrap().grounded);
    }
    d.heaters.heaters[0].tick(0.1, 210.0, 0.0, None);
    assert_eq!(d.heater_values(0).unwrap()[4], robotkit_device_protocol::heater::fault::SENSOR_SHORT as f32);
    assert!(!d.heaters.heaters[1].faulted());
}

#[test]
fn heaters_need_their_target_channels_to_keep_their_value_through_a_stop() {
    assert!(heating_device(false, 0.0, 10).is_none(), "a target that is dropped by a pause cools the hotend");
    assert!(heating_device(true, 0.0, 10).is_some());
}

#[test]
fn the_device_heats_both_blocks_to_target_and_publishes_them_in_sensor_frames() {
    let mut d = heating_device(true, 0.0, 200).unwrap();
    let (mut hotend_at, mut bed_at) = (None, None);
    let mut frames = 0;
    for second in 1..=150u64 {
        assert!(d.advance(second * 1_000_000_000));
        let hotend = d.heater_values(0).unwrap();
        let bed = d.heater_values(1).unwrap();
        if hotend_at.is_none() && hotend[3] == 1.0 {
            hotend_at = Some(second);
        }
        if bed_at.is_none() && bed[3] == 1.0 {
            bed_at = Some(second);
        }
        while let Some(frame) = d.take_frame() {
            let (kind, body) = decode_frame6(&frame).unwrap();
            if kind == 17 {
                let header = Sensor6Header::decode(&body[..Sensor6Header::SIZE]).unwrap();
                assert!(header.slot < 2 && header.value_count == 5 && header.sequence > 0);
                frames += 1;
            }
        }
    }
    eprintln!("device: hotend at 210 C after {hotend_at:?} s, bed at 60 C after {bed_at:?} s");
    let (hotend_at, bed_at) = (hotend_at.unwrap(), bed_at.unwrap());
    assert!((55..=90).contains(&hotend_at) && (60..=120).contains(&bed_at));
    assert!(frames > 300);
    let hotend = d.heater_values(0).unwrap();
    assert!((hotend[0] - 210.0).abs() < 2.0 && hotend[1] == 210.0 && hotend[4] == 0.0);
    assert_eq!(d.core.as_ref().unwrap().stop_reason(), None);
}

#[test]
fn a_stop_keeps_the_temperature_and_an_emergency_stop_lets_it_go() {
    for (kind, kept) in [(11u8, true), (12, false)] {
        let mut d = heating_device(true, 0.0, 200).unwrap();
        assert!(d.advance(100_000_000_000));
        assert!(send::<SessionBegin6>(&mut d, kind, &[]));
        assert!(d.advance(101_000_000_000));
        assert_eq!(d.board.analog(0) == Some(210.0), kept, "stop {kind}");
        assert_eq!(d.heater_values(0).unwrap()[1] == 210.0, kept);
        assert!(d.advance(130_000_000_000));
        let hotend = d.heater_values(0).unwrap();
        if kept {
            assert!(hotend[0] > 205.0, "{hotend:?}");
        } else {
            assert_eq!(hotend[2], 0.0);
            assert!(hotend[0] < 205.0);
        }
    }
}

#[test]
fn a_heater_fault_stops_the_device_and_switches_every_target_off() {
    let mut d = heating_device(true, 0.0, 200).unwrap();
    assert!(d.advance(70_000_000_000));
    assert!(d.set_peripheral_input(2, heaters::input::SENSOR_OPEN, 1.0));
    assert!(d.advance(70_200_000_000));
    assert_eq!(d.heater_values(0).unwrap()[4], robotkit_device_protocol::heater::fault::SENSOR_OPEN as f32);
    assert_eq!(d.core.as_ref().unwrap().stop_reason(), Some(StopReason::ProcessFault));
    assert_eq!(d.board.analog(0), Some(0.0));
    assert_eq!(d.board.analog(2), Some(0.0));
    assert_eq!(d.heater_values(0).unwrap()[2], 0.0);
    // The bed, with no fault of its own, was told to cool.
    assert!(d.advance(71_000_000_000));
    assert_eq!(d.heater_values(1).unwrap()[2], 0.0);
}

#[test]
fn a_dead_element_is_found_by_the_watchdog_on_the_device() {
    let mut d = heating_device(true, 0.0, 200).unwrap();
    assert!(d.set_peripheral_input(2, heaters::input::ELEMENT, 0.0));
    assert!(d.advance(30_000_000_000));
    assert_eq!(d.heater_values(0).unwrap()[4], robotkit_device_protocol::heater::fault::NOT_HEATING as f32);
    assert_eq!(d.core.as_ref().unwrap().stop_reason(), Some(StopReason::ProcessFault));
}

#[test]
fn open_loop_is_not_held_by_a_pause_and_has_no_wire_faults() {
    assert!(heating_device_output(true, 0.0, 30, true).is_none(), "wire heat must drop on stop");
    for kind in [11u8, 12u8] {
        let mut d = heating_device_output(false, 0.0, 30, true).unwrap();
        assert!(d.advance(1_000_000_000));
        assert_eq!(d.heater_values(0).unwrap()[2], 0.5);
        // Even an absent element and an open sensor cannot fault a
        // sensorless output or stop motion. Wire continuity is plant truth.
        assert!(d.set_peripheral_input(4, heaters::input::ELEMENT, 0.0));
        assert!(d.set_peripheral_input(4, heaters::input::SENSOR_OPEN, 1.0));
        assert!(d.advance(2_000_000_000));
        assert_eq!(d.heater_values(0).unwrap()[4], 0.0);
        assert_eq!(d.core.as_ref().unwrap().stop_reason(), None);
        assert!(send::<SessionBegin6>(&mut d, kind, &[]));
        assert!(d.advance(3_000_000_000));
        assert_eq!(d.board.analog(0), Some(0.0));
        assert_eq!(d.heater_values(0).unwrap()[2], 0.0);
    }
}

#[test]
fn session_starts_where_the_motors_stand() {
    for steps in [0, 7_854, -7_854, 60_000_000_001, -60_000_000_001] {
        session_starts_at_counter(steps);
    }
}

fn session_starts_at_counter(steps: i64) {
    let controller = [7; 16];
    let mut scale = [1.0; ACTUATORS];
    scale[0] = 1_000.0;
    let mut device = VirtualDevice::new(1_000_000, 40_000, 50_000, 0, 1, scale, controller, 1).unwrap();
    assert!(device.board.power_on_at(0, steps));
    let position = steps as f64 / scale[0];
    let mut begin = begin_for(controller);
    begin.steps_per_unit = [1_000.0; 64];
    let mut session = vec![0; SessionBegin6::SIZE];
    begin.encode(&mut session).unwrap();
    assert!(send::<SessionBegin6>(&mut device, 1, &session));
    assert_eq!(device.core.as_ref().unwrap().positions()[0], position);
    assert!(device.advance(100_000_000));
    assert_eq!(device.board.step_counts()[0], steps, "opening the session stepped the motor");
    assert_eq!(device.steps.counter_position(&device.board, 0).unwrap(), position);
    let mut expected_position = [0.0; 64];
    expected_position[0] = position;
    let queue = QueueBegin6 {
        queue_revision: 1,
        replace_after_ticks: 200_000,
        expected_position,
        expected_velocity: [0.0; 64],
        actuator_count: 1,
        clock_required: 0,
    };
    let mut body = vec![0; QueueBegin6::SIZE];
    queue.encode(&mut body).unwrap();
    assert!(send::<QueueBegin6>(&mut device, 5, &body), "a queue that expects where the motors stand is accepted");
}
