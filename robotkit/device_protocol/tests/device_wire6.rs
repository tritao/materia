use robotkit_device_protocol::device_wire6::{ControllerOutput6, Event6, SessionBegin6, Segment6Header, TimeSyncRequest, Sensor6Header, Sensor6Value, PROTOCOL_VERSION};
use robotkit_device_protocol::frame6::{decode_frame6, encode_frame6,
    slide_to_frame_marker, Frame6Error, MAX_FRAME_SIZE};

#[test]
fn frame_sync_slides_across_a_bad_marker() {
    let mut input = [0u8; MAX_FRAME_SIZE];
    input[..5].copy_from_slice(b"RRKD6");
    let mut len = 5;
    slide_to_frame_marker(&mut input, &mut len);
    assert_eq!(len, 4);
    assert_eq!(&input[..4], b"RKD6");
}

#[test]
fn rkd6_records_round_trip() {
    let begin = SessionBegin6 { session: 7, protocol_version: PROTOCOL_VERSION, expected_controller: [3; 16],
        actuator_count: 2, max_degree: 5, step_tick_hz: 40_000,
        max_acceleration: 4.0, actuator_max_acceleration: [4.0; 64],
        actuator_max_velocity: [5.0; 64], actuator_lower_limit: [-10.0; 64],
        actuator_upper_limit: [10.0; 64], actuator_overtravel: [0.0; 64],
        steps_per_unit: [400.0; 64], min_step_ticks: [1; 64], direction_setup_ticks: [0; 64], actuator_joint: [0; 64], actuator_ratio: [1.0; 64], dual_drive_skew_bound: [0.0; 64], link_loss_timeout_ns: 500_000_000,
        channel_count: 0, channel_id: [0; 1536], channel_kind: [0; 32],
        safe_digital: [0; 32], safe_analog: [0.0; 32],
        safe_argument: [0.0; 32], safe_command: [0; 1536], channel_stop_policy: [0; 32], input_count: 0, input_actuator: [0; 64], input_active_high: 0 };
    let mut bytes = [0; SessionBegin6::SIZE];
    begin.encode(&mut bytes).unwrap();
    assert_eq!(SessionBegin6::decode(&bytes).unwrap(), begin);
    let sync = TimeSyncRequest { host_send_ns: 123456789 };
    let mut bytes = [0; TimeSyncRequest::SIZE];
    sync.encode(&mut bytes).unwrap();
    assert_eq!(TimeSyncRequest::decode(&bytes).unwrap(), sync);
    let segment = Segment6Header { queue_revision: 3, plan_id: 2,
        t0_ticks: 12_000, duration_ticks: 8_000, degree: 5,
        actuator_count: 2, ends_at_rest: 1, purpose: 0 };
    let mut bytes = [0; Segment6Header::SIZE];
    segment.encode(&mut bytes).unwrap();
    assert_eq!(Segment6Header::decode(&bytes).unwrap(), segment);
}

#[test]
fn frame_rejects_corruption_and_wrong_lengths() {
    let mut frame = [0; MAX_FRAME_SIZE];
    let size = encode_frame6(3, &[0; TimeSyncRequest::SIZE], &mut frame).unwrap();
    assert_eq!(decode_frame6(&frame[..size]), Ok((3, &[0; TimeSyncRequest::SIZE][..])));
    frame[8] ^= 1;
    assert_eq!(decode_frame6(&frame[..size]), Err(Frame6Error::BadCrc));
    assert_eq!(encode_frame6(3, &[0; 7], &mut frame), Err(Frame6Error::BadLength));
    assert_eq!(encode_frame6(16, &[], &mut frame), Err(Frame6Error::BadLength));
    assert_eq!(encode_frame6(99, &[], &mut frame), Err(Frame6Error::BadType));
    for kind in 8..=13 {
        assert_eq!(encode_frame6(kind, &[1], &mut frame), Err(Frame6Error::BadLength));
    }
    for (kind, size) in [(2, 53), (3, 8), (4, 24), (5, 529),
                         (7, 8), (14, 44)] {
        assert_eq!(encode_frame6(kind, &vec![0; size - 1], &mut frame),
                   Err(Frame6Error::BadLength));
    }
    for kind in [6, 15] {
        assert_eq!(encode_frame6(kind, &[], &mut frame), Err(Frame6Error::BadLength));
    }
}

#[test]
fn session_begin_carries_per_actuator_acceleration_limits() {
    let mut limits = [0.0; 64];
    limits[0] = 2.0;
    limits[1] = 4.0;
    let begin = SessionBegin6 { session: 7, protocol_version: PROTOCOL_VERSION,
        expected_controller: [3; 16], actuator_count: 2, max_degree: 5,
        step_tick_hz: 40_000, max_acceleration: 4.0,
        actuator_max_acceleration: limits, actuator_max_velocity: [5.0; 64],
        actuator_lower_limit: [-10.0; 64], actuator_upper_limit: [10.0; 64],
        actuator_overtravel: [0.05; 64], steps_per_unit: [400.0; 64], min_step_ticks: [1; 64], direction_setup_ticks: [0; 64], actuator_joint: [0; 64], actuator_ratio: [1.0; 64], dual_drive_skew_bound: [0.0; 64], link_loss_timeout_ns: 500_000_000,
        channel_count: 0, channel_id: [0; 1536], channel_kind: [0; 32],
        safe_digital: [0; 32], safe_analog: [0.0; 32],
        safe_argument: [0.0; 32], safe_command: [0; 1536], channel_stop_policy: [0; 32], input_count: 0, input_actuator: [0; 64], input_active_high: 0 };
    let mut body = [0; SessionBegin6::SIZE];
    begin.encode(&mut body).unwrap();
    let mut frame = [0; MAX_FRAME_SIZE];
    let size = encode_frame6(1, &body, &mut frame).unwrap();
    assert_eq!(decode_frame6(&frame[..size]), Ok((1, &body[..])));
    assert_eq!(encode_frame6(1, &body[..body.len() - 1], &mut frame),
               Err(Frame6Error::BadLength));
    // Obsolete protocol revisions are rejected rather than migrated.
    for revision in [14, 15, 16] {
        let mut obsolete = begin;
        obsolete.protocol_version = revision;
        obsolete.encode(&mut body).unwrap();
        assert_eq!(encode_frame6(1, &body, &mut frame), Err(Frame6Error::BadPayload));
    }
    // Invalid position, overtravel, or velocity limits are rejected at the frame boundary.
    let mut bad = begin;
    bad.actuator_lower_limit[0] = 10.0;
    bad.actuator_upper_limit[0] = 10.0;
    bad.encode(&mut body).unwrap();
    assert_eq!(encode_frame6(1, &body, &mut frame), Err(Frame6Error::BadPayload));
    let mut bad = begin;
    bad.actuator_max_velocity[0] = 0.0;
    bad.encode(&mut body).unwrap();
    assert_eq!(encode_frame6(1, &body, &mut frame), Err(Frame6Error::BadPayload));
    let mut bad = begin;
    bad.actuator_overtravel[0] = -0.01;
    bad.encode(&mut body).unwrap();
    assert_eq!(encode_frame6(1, &body, &mut frame), Err(Frame6Error::BadPayload));
}

#[test]
fn event_frame_validates_type_and_value() {
    let mut event = Event6::decode(&[0; Event6::SIZE]).unwrap();
    event.queue_revision = 1;
    event.plan_id = 2;
    event.path_ticks = 123;
    event.kind = 1;
    event.digital = 1;
    let mut body = [0; Event6::SIZE];
    event.encode(&mut body).unwrap();
    let mut frame = [0; MAX_FRAME_SIZE];
    let size = encode_frame6(16, &body, &mut frame).unwrap();
    assert_eq!(decode_frame6(&frame[..size]), Ok((16, &body[..])));
    event.digital = 2;
    event.encode(&mut body).unwrap();
    assert_eq!(encode_frame6(16, &body, &mut frame), Err(Frame6Error::BadPayload));
}

#[test]
fn shared_frame_vectors() {
    let vectors = include_str!("../../schema/device_frame6_vectors.tsv");
    for line in vectors.lines() {
        let (name, hex) = line.split_once('\t').unwrap();
        let bytes: Vec<u8> = hex.as_bytes().chunks_exact(2)
            .map(|pair| u8::from_str_radix(core::str::from_utf8(pair).unwrap(), 16).unwrap())
            .collect();
        let (kind, payload) = decode_frame6(&bytes).unwrap();
        let expected = match name { "time_sync_request" => 3, "hold" => 8, "stop" => 11,
            "session_begin6_v17" => 1, "digital_event" => 16, "sensor6" => 17, "controller_output" => 18,
            _ => panic!("unknown vector") };
        assert_eq!(kind, expected);
        let mut encoded = [0; MAX_FRAME_SIZE];
        let size = encode_frame6(kind, payload, &mut encoded).unwrap();
        assert_eq!(&encoded[..size], bytes);
    }
}

#[test]
fn config_digest_is_fnv1a_after_the_session_field() {
    use robotkit_device_protocol::config_digest::{config_digest6, fnv1a64};
    assert_eq!(fnv1a64(b""), 0xcbf2_9ce4_8422_2325);
    assert_eq!(fnv1a64(b"a"), 0xaf63_dc4c_8601_ec8c);
    assert_eq!(fnv1a64(b"foobar"), 0x8594_4171_f739_67e8);
    let mut payload = [0u8; 8 + 6];
    payload[8..].copy_from_slice(b"foobar");
    let other_session = {
        let mut copy = payload;
        copy[..8].copy_from_slice(&99u64.to_le_bytes());
        copy
    };
    assert_eq!(config_digest6(&payload), 0x8594_4171_f739_67e8);
    assert_eq!(config_digest6(&other_session), config_digest6(&payload));
}

#[test]
fn config_digest_covers_the_channel_stop_policy() {
    use robotkit_device_protocol::config_digest::config_digest6;
    let mut begin = SessionBegin6 { session: 7, protocol_version: PROTOCOL_VERSION, expected_controller: [3; 16],
        actuator_count: 0, max_degree: 5, step_tick_hz: 40_000,
        max_acceleration: 4.0, actuator_max_acceleration: [4.0; 64],
        actuator_max_velocity: [5.0; 64], actuator_lower_limit: [-10.0; 64],
        actuator_upper_limit: [10.0; 64], actuator_overtravel: [0.0; 64],
        steps_per_unit: [400.0; 64], min_step_ticks: [1; 64], direction_setup_ticks: [0; 64], actuator_joint: [0; 64], actuator_ratio: [1.0; 64], dual_drive_skew_bound: [0.0; 64], link_loss_timeout_ns: 500_000_000,
        channel_count: 0, channel_id: [0; 1536], channel_kind: [0; 32],
        safe_digital: [0; 32], safe_analog: [0.0; 32],
        safe_argument: [0.0; 32], safe_command: [0; 1536], channel_stop_policy: [0; 32], input_count: 0, input_actuator: [0; 64], input_active_high: 0 };
    let mut safe = [0; SessionBegin6::SIZE];
    begin.encode(&mut safe).unwrap();
    begin.channel_stop_policy[3] = 1;
    let mut keep = [0; SessionBegin6::SIZE];
    begin.encode(&mut keep).unwrap();
    assert_ne!(config_digest6(&safe), config_digest6(&keep));
}


#[test]
fn sensor_frame_rejects_invalid_samples() {
    let header = Sensor6Header { session: 9, timestamp_ticks: 100, sequence: 1, slot: 0, value_count: 1 };
    let mut body = vec![0; Sensor6Header::SIZE + Sensor6Value::SIZE];
    header.encode(&mut body[..Sensor6Header::SIZE]).unwrap();
    Sensor6Value { value: 240.0 }.encode(&mut body[Sensor6Header::SIZE..]).unwrap();
    let mut frame = [0; MAX_FRAME_SIZE];
    let n = encode_frame6(17, &body, &mut frame).unwrap();
    assert_eq!(decode_frame6(&frame[..n]).unwrap().0, 17);
    Sensor6Value { value: f32::NAN }.encode(&mut body[Sensor6Header::SIZE..]).unwrap();
    assert_eq!(encode_frame6(17, &body, &mut frame), Err(Frame6Error::BadPayload));
    assert!(encode_frame6(17, &body[..Sensor6Header::SIZE], &mut frame).is_err());
}

#[test]
fn controller_output_requires_a_session_sequence_and_canonical_value() {
    let mut output = ControllerOutput6 {session:7,sequence:1,channel:3,kind:1,digital:1,analog:0.0};
    let mut body = [0;ControllerOutput6::SIZE]; let mut frame = [0;MAX_FRAME_SIZE];
    output.encode(&mut body).unwrap();
    let size = encode_frame6(18,&body,&mut frame).unwrap();
    assert_eq!(decode_frame6(&frame[..size]).unwrap().0,18);
    output.session = 0; output.encode(&mut body).unwrap();
    assert_eq!(encode_frame6(18,&body,&mut frame),Err(Frame6Error::BadPayload));
    output.session = 7; output.sequence = 0; output.encode(&mut body).unwrap();
    assert_eq!(encode_frame6(18,&body,&mut frame),Err(Frame6Error::BadPayload));
    output.sequence = 1; output.analog = 1.0; output.encode(&mut body).unwrap();
    assert_eq!(encode_frame6(18,&body,&mut frame),Err(Frame6Error::BadPayload));
    output.kind = 2; output.digital = 0; output.encode(&mut body).unwrap();
    assert!(encode_frame6(18,&body,&mut frame).is_ok());
    output.analog = f32::NAN; output.encode(&mut body).unwrap();
    assert_eq!(encode_frame6(18,&body,&mut frame),Err(Frame6Error::BadPayload));
}
