#![no_std]
#![no_main]

mod heater_profile;
#[allow(dead_code)]
mod router_hal;
#[allow(dead_code)]
mod router_profile;
mod welder_profile;

use cortex_m::peripheral::DWT;
use cortex_m_rt::entry;
use embedded_hal_old::serial::{Read, Write};
use nb::Error::WouldBlock;
use panic_halt as _;
use robotkit_device_protocol::config_digest::{config_digest6, controller_matches};
use robotkit_device_protocol::device_wire6::*;
use robotkit_device_protocol::frame6::{decode_frame6, encode_frame6, slide_to_frame_marker, MAX_FRAME_SIZE};
use robotkit_device_protocol::{
    ActuatorLimits, Board, HeldPathToken, InputBinding, InputCapture, PublishedClockPolicy, ScheduledCore,
    ScheduledSegment, StopReason,
};
use stm32g4xx_hal::{
    gpio::{AnyPin, Input},
    prelude::*,
    pwr::PwrExt,
    rcc,
    serial::FullConfig,
    stm32,
};

/// Base of the STM32G4's factory-programmed 96-bit unique device ID (RM0440, "Unique device ID").
const UID_BASE: *const u32 = 0x1FFF_7590 as *const u32;

/// The board's controller id: its 12 unique-ID bytes, zero-padded to the 16 the protocol carries.
fn controller_id() -> [u8; 16] {
    let mut id = [0u8; 16];
    for word in 0..3 {
        // SAFETY: the unique-ID words are read-only memory present on every STM32G4.
        let value = unsafe { core::ptr::read_volatile(UID_BASE.add(word)) };
        id[word * 4..word * 4 + 4].copy_from_slice(&value.to_le_bytes());
    }
    id
}

const JOINTS: usize = 2;
const INPUTS: usize = 2;
const ACTUATORS: usize = 64;
const CAPACITY: usize = 8;
const TICK_HZ: u64 = 1_000_000;
const STATE_PERIOD_TICKS: u64 = 25_000;
const HSI_CYCLES_PER_MICROSECOND: u64 = 16;

struct StubBoard {
    ticks: u64,
    position: [f64; ACTUATORS],
    velocity: [f32; ACTUATORS],
    input_pins: [AnyPin<Input>; INPUTS],
    inputs: InputCapture,
    input_count: usize,
}
impl StubBoard {
    fn new(input_pins: [AnyPin<Input>; INPUTS]) -> Self {
        Self {
            ticks: 0,
            position: [0.0; ACTUATORS],
            velocity: [0.0; ACTUATORS],
            input_pins,
            inputs: InputCapture::new(),
            input_count: 0,
        }
    }
    fn sample_inputs(&mut self) -> bool {
        let mut inputs = core::mem::take(&mut self.inputs);
        let valid = inputs.sample(self, None);
        self.inputs = inputs;
        valid
    }
}
impl Board for StubBoard {
    fn read_input(&self, channel: usize) -> bool {
        self.input_pins.get(channel).map(|pin| pin.is_high()).unwrap_or(false)
    }
    fn now_ticks(&self) -> u64 {
        self.ticks
    }
    fn tick_hz(&self) -> u64 {
        TICK_HZ
    }
    fn position_target(&mut self, i: usize, value: f64) {
        self.position[i] = value;
    }
    fn velocity_target(&mut self, i: usize, value: f32) {
        self.velocity[i] = value;
    }
    fn step_pulse(&mut self, _i: usize, _forward: bool) {}
    fn step_count(&self, _i: usize) -> i64 {
        0
    }
    fn set_digital(&mut self, _i: usize, _value: bool) {}
    fn set_analog(&mut self, _i: usize, _value: f32) {}
    fn stop_all(&mut self) {
        self.velocity.fill(0.0);
    }
}

fn send<T: Write<u8>>(tx: &mut T, kind: u8, payload: &[u8], frame: &mut [u8; MAX_FRAME_SIZE]) {
    if let Ok(size) = encode_frame6(kind, payload, frame) {
        for &byte in &frame[..size] {
            nb::block!(tx.write(byte)).ok();
        }
    }
}

fn publish<T: Write<u8>>(
    tx: &mut T,
    core: &ScheduledCore<ACTUATORS, CAPACITY>,
    board: &StubBoard,
    session: u64,
    active_count: usize,
    received_bytes: u64,
    frame: &mut [u8; MAX_FRAME_SIZE],
) {
    let fault = match core.stop_reason() {
        None | Some(StopReason::Stop) => 0,
        Some(StopReason::Underflow) => 2,
        Some(StopReason::LinkLost) => 3,
        Some(StopReason::DualDriveSkew) => 4,
        Some(_) => 1,
    };
    let held = core.held_token();
    let status = QueueStatus6 {
        queue_revision: core.revision(),
        committed_until_ticks: core.committed_until(),
        executing_plan_id: core.executing_plan_id(),
        executing_segment: core.executing_segment(),
        path_clock_ticks: core.path_clock(),
        rate: core.rate(),
        remaining_segments: core.remaining_capacity() as u16,
        remaining_events: 0,
        underflow: core.underflow() as u8,
        fault,
        received_until_ticks: core.received_until(),
        received_bytes,
    };
    let mut body = [0u8; State6Header::SIZE + JOINTS * ActuatorState6::SIZE + INPUTS * InputState6::SIZE];
    status.encode(&mut body).ok();
    send(tx, 14, &body[..QueueStatus6::SIZE], frame);
    if let (Some(source_revision), Some(jet)) = (core.clock_source_revision(), core.clock_rate_jet()) {
        let context = ClockState6 {
            session,
            timestamp_ticks: board.ticks,
            queue_revision: core.revision(),
            source_revision,
            control_revision: core.control_revision(),
            path_ticks: core.path_clock(),
            fraction_bits: core.path_fraction().to_bits(),
            rate: jet.rate,
            first: jet.first,
            second: jet.second,
            third: jet.third,
        };
        let mut clock_body = [0; ClockState6::SIZE];
        context.encode(&mut clock_body).ok();
        send(tx, 28, &clock_body, frame);
    }
    if let Some(token) = held {
        let observation = HeldState6 {
            session,
            timestamp_ticks: board.ticks,
            queue_revision: core.revision(),
            held_source_revision: token.queue_revision,
            control_revision: token.control_revision,
            plan_id: token.plan_id,
            path_ticks: token.path_ticks,
            fraction_bits: token.fraction_bits,
        };
        let mut held_body = [0; HeldState6::SIZE];
        observation.encode(&mut held_body).ok();
        send(tx, 27, &held_body, frame);
    }
    let header = State6Header {
        session,
        timestamp_ticks: board.ticks,
        accepted_sequence: 0,
        safety: if fault == 0 { 0 } else { 3 },
        fault,
        actuator_count: active_count as u8,
        reserved: 0,
        path_clock_ticks: core.path_clock(),
        input_count: board.input_count as u8,
        input_bits: (0..board.input_count).fold(0u64, |bits, i| bits | ((board.read_input(i) as u64) << i)),
    };
    header.encode(&mut body[..State6Header::SIZE]).ok();
    for i in 0..active_count {
        let row =
            ActuatorState6 { position: board.position[i], velocity: board.velocity[i], effort: 0.0, step_count: 0 };
        let start = State6Header::SIZE + i * ActuatorState6::SIZE;
        row.encode(&mut body[start..start + ActuatorState6::SIZE]).ok();
    }
    let input_start = State6Header::SIZE + active_count * ActuatorState6::SIZE;
    for i in 0..board.input_count {
        let Some(observation) = board.inputs.observation(i) else {
            return;
        };
        let row = InputState6 {
            closing_count: observation.closing_count,
            opening_count: observation.opening_count,
            captured_steps: observation.captured_steps,
            captured_ticks: observation.captured_ticks,
        };
        let start = input_start + i * InputState6::SIZE;
        row.encode(&mut body[start..start + InputState6::SIZE]).ok();
    }
    send(tx, 15, &body[..input_start + board.input_count * InputState6::SIZE], frame);
}

/// The host's session: the core it configured, its id and actuator count, and the bytes received since it began.
struct Session {
    core: Option<ScheduledCore<ACTUATORS, CAPACITY>>,
    id: u64,
    active_count: usize,
    received_bytes: u64,
}

fn handle<T: Write<u8>>(
    input: &[u8],
    board: &mut StubBoard,
    session: &mut Session,
    tx: &mut T,
    frame: &mut [u8; MAX_FRAME_SIZE],
) {
    let Session { core, id: session, active_count, received_bytes } = session;
    let Ok((kind, payload)) = decode_frame6(input) else {
        return;
    };
    if kind != 1 {
        if let Some(core) = core.as_mut() {
            core.note_host_frame(board.ticks);
        }
    }
    match kind {
        1 => {
            let Ok(begin) = SessionBegin6::decode(payload) else {
                return;
            };
            // The board reports its own id even when it refuses, so `robotd identify` can read it.
            let own = controller_id();
            let n = begin.actuator_count as usize;
            let accepted = controller_matches(&begin.expected_controller, &own)
                && begin.actuator_count > 0
                && n <= JOINTS
                && begin.session != 0
                && begin.step_tick_hz == 40_000
                && begin.channel_count == 0
                && begin.input_count as usize <= INPUTS
                && begin.input_actuator[..begin.input_count as usize].iter().all(|i| (*i as usize) < n)
                && begin.actuator_max_acceleration[..n].iter().all(|v| v.is_finite() && *v > 0.0)
                && begin.actuator_max_velocity[..n].iter().all(|v| v.is_finite() && *v > 0.0)
                && begin.actuator_lower_limit[..n]
                    .iter()
                    .zip(&begin.actuator_upper_limit[..n])
                    .all(|(lo, hi)| lo.is_finite() && hi.is_finite() && lo < hi)
                && begin.actuator_overtravel[..n].iter().all(|o| o.is_finite() && *o >= 0.0);
            let mut ack = SessionAck6 {
                session: begin.session,
                protocol_version: PROTOCOL_VERSION,
                controller: own,
                config_digest: config_digest6(payload),
                status: accepted as u8,
                device_tick_hz: TICK_HZ,
                segment_capacity: CAPACITY as u16,
                event_capacity: 0,
                step_tick_hz: 40_000,
                max_degree: 1,
                actuator_count: if accepted { begin.actuator_count } else { JOINTS as u8 },
                profile: 2,
                max_path_clock_width_periods: MAX_PATH_CLOCK_WIDTH_PERIODS,
            };
            if accepted {
                let mut max_acceleration = [1.0f32; ACTUATORS];
                let mut max_velocity = [1.0f32; ACTUATORS];
                let mut lower = [-1.0f64; ACTUATORS];
                let mut upper = [1.0f64; ACTUATORS];
                let mut overtravel = [0.0f64; ACTUATORS];
                let mut steps_per_unit = [1.0f64; ACTUATORS];
                max_acceleration[..n].copy_from_slice(&begin.actuator_max_acceleration[..n]);
                max_velocity[..n].copy_from_slice(&begin.actuator_max_velocity[..n]);
                lower[..n].copy_from_slice(&begin.actuator_lower_limit[..n]);
                upper[..n].copy_from_slice(&begin.actuator_upper_limit[..n]);
                overtravel[..n].copy_from_slice(&begin.actuator_overtravel[..n]);
                steps_per_unit[..n].copy_from_slice(&begin.steps_per_unit[..n]);
                let link_ticks = begin.link_loss_timeout_ns / 1_000;
                let mut next = ScheduledCore::new(
                    TICK_HZ,
                    ActuatorLimits { max_velocity, max_acceleration, lower, upper, overtravel, steps_per_unit },
                    link_ticks.max(1),
                );
                next.initialize_clock(board.ticks);
                let mut inputs = InputCapture::new();
                for i in 0..begin.input_count as usize {
                    if !inputs.bind(
                        board,
                        i,
                        InputBinding {
                            actuator: begin.input_actuator[i] as usize,
                            active_high: (begin.input_active_high & (1u64 << i)) != 0,
                        },
                        begin.actuator_count as usize,
                    ) {
                        return;
                    }
                }
                board.inputs = inputs;
                board.input_count = begin.input_count as usize;
                *core = Some(next);
                *session = begin.session;
                *active_count = begin.actuator_count as usize;
                // The count starts after the frame that begins the session, as the host's does.
                *received_bytes = 0;
            } else {
                ack.status = 0;
            }
            let mut bytes = [0u8; SessionAck6::SIZE];
            ack.encode(&mut bytes).ok();
            send(tx, 2, &bytes, frame);
            if let Some(core) = core.as_ref() {
                publish(tx, core, board, *session, *active_count, *received_bytes, frame);
            }
        }
        3 => {
            let Ok(request) = TimeSyncRequest::decode(payload) else {
                return;
            };
            let reply = TimeSyncReply {
                host_send_ns: request.host_send_ns,
                device_rx_ticks: board.ticks,
                device_tx_ticks: board.ticks,
            };
            let mut bytes = [0u8; TimeSyncReply::SIZE];
            reply.encode(&mut bytes).ok();
            send(tx, 4, &bytes, frame);
        }
        5 => {
            let Ok(begin) = QueueBegin6::decode(payload) else {
                return;
            };
            if begin.actuator_count as usize != *active_count {
                return;
            }
            if let Some(core) = core.as_mut() {
                if core.is_stopped() && core.stop_reason() == Some(StopReason::Stop) {
                    let positions = core.positions();
                    core.prepare_stopped_queue(board.now_ticks(), positions).ok();
                }
                core.queue_begin_declared(
                    begin.queue_revision,
                    begin.replace_after_ticks,
                    begin.expected_position,
                    begin.expected_velocity,
                    begin.clock_required != 0,
                )
                .ok();
            }
        }
        6 => {
            let Ok(header) = Segment6Header::decode(&payload[..Segment6Header::SIZE]) else {
                return;
            };
            if header.degree > 1 || header.actuator_count as usize != *active_count {
                return;
            }
            let mut coefficients = [[0.0; 6]; ACTUATORS];
            let mut base_steps = [0i64; ACTUATORS];
            for (i, slot) in coefficients.iter_mut().enumerate().take(*active_count) {
                let offset = Segment6Header::SIZE + i * Segment6Coefficients::SIZE;
                let Ok(row) = Segment6Coefficients::decode(&payload[offset..offset + Segment6Coefficients::SIZE])
                else {
                    return;
                };
                if row.actuator as usize != i {
                    return;
                }
                *slot = [row.c0, row.c1, 0.0, 0.0, 0.0, 0.0];
                base_steps[i] = row.base_steps;
            }
            let Ok(segment) = ScheduledSegment::new_with_purpose(
                header.plan_id,
                header.t0_ticks,
                header.duration_ticks,
                header.degree,
                coefficients,
                header.ends_at_rest != 0,
                header.purpose,
            ) else {
                return;
            };
            let segment = segment.with_base_steps(base_steps);
            if let Some(core) = core.as_mut() {
                core.push_segment_for_revision(header.queue_revision, segment).ok();
            }
        }
        7 => {
            let Ok(commit) = Commit6::decode(payload) else {
                return;
            };
            if let Some(core) = core.as_mut() {
                let restart = core.staged_held_restart();
                let result = core.commit_received(commit.through_ticks);
                if let Some((revision, control, plan)) = restart {
                    let ack = HeldRestartAck6 {
                        session: *session,
                        queue_revision: revision,
                        control_revision: control,
                        plan_id: plan,
                        phase: 1,
                        accepted: result.is_ok() as u8,
                    };
                    let mut body = [0; HeldRestartAck6::SIZE];
                    ack.encode(&mut body).ok();
                    send(tx, 26, &body, frame);
                }
            }
        }
        20 => {
            let Ok(request) = HeldRestart6::decode(payload) else {
                return;
            };
            let token = HeldPathToken {
                queue_revision: request.held_source_revision,
                control_revision: request.control_revision,
                plan_id: request.plan_id,
                path_ticks: request.path_ticks,
                fraction_bits: request.fraction_bits,
            };
            let accepted = if request.session != *session || request.actuator_count as usize != *active_count {
                false
            } else if let Some(core) = core.as_mut() {
                core.held_restart_matches(request.queue_revision, token, request.maximum_position_step)
                    || core.begin_held_restart(request.queue_revision, token, request.maximum_position_step).is_ok()
            } else {
                false
            };
            let ack = HeldRestartAck6 {
                session: *session,
                queue_revision: request.queue_revision,
                control_revision: request.control_revision,
                plan_id: request.plan_id,
                phase: 0,
                accepted: accepted as u8,
            };
            let mut body = [0; HeldRestartAck6::SIZE];
            ack.encode(&mut body).ok();
            send(tx, 26, &body, frame);
        }
        25 => {
            let Ok(window) = ClockWindow6::decode(payload) else {
                return;
            };
            if let Some(core) = core.as_mut() {
                core.declare_clock_window(
                    window.queue_revision,
                    PublishedClockPolicy {
                        width_periods: window.width_periods,
                        owner_period_ticks: window.owner_period_ticks,
                        primary_until_ticks: window.primary_until_ticks,
                    },
                    window.support_until_ticks,
                )
                .ok();
            }
        }
        8 => {
            if let Some(core) = core.as_mut() {
                core.hold();
            }
        }
        9 => {
            if let Some(core) = core.as_mut() {
                core.resume();
            }
        }
        19 => {
            let Ok(request) = FeedOverride6::decode(payload) else {
                return;
            };
            if let Some(core) = core.as_mut() {
                core.feed_override(request.scale).ok();
            }
        }
        10 => {
            if let Some(core) = core.as_mut() {
                core.abort();
            }
        }
        11 => {
            if let Some(core) = core.as_mut() {
                core.stop(StopReason::Stop);
            }
        }
        12 => {
            if let Some(core) = core.as_mut() {
                core.emergency_stop(board);
            }
        }
        _ => {}
    }
}

#[entry]
fn main() -> ! {
    let (Some(dp), Some(mut cp)) = (stm32::Peripherals::take(), cortex_m::Peripherals::take()) else {
        loop {
            cortex_m::asm::wfi();
        }
    };
    let pwr = dp.PWR.constrain().freeze();
    let mut rcc = dp.RCC.freeze(rcc::Config::hsi(), pwr);
    let gpioc = dp.GPIOC.split(&mut rcc);
    let gpiob = dp.GPIOB.split(&mut rcc);
    let input_pins = [gpiob.pb0.into_pull_up_input().erase(), gpiob.pb1.into_pull_up_input().erase()];
    let Ok(serial) = dp.USART1.usart(
        gpioc.pc4.into_alternate(),
        gpioc.pc5.into_alternate(),
        FullConfig::default().baudrate(921_600.bps()),
        &mut rcc,
    ) else {
        loop {
            cortex_m::asm::wfi();
        }
    };
    let (mut tx, mut rx) = serial.split();
    cp.DCB.enable_trace();
    cp.DWT.enable_cycle_counter();
    let mut previous_cycles = DWT::cycle_count();
    let mut elapsed_cycles = 0u64;
    let mut board = StubBoard::new(input_pins);
    let mut session = Session { core: None, id: 0, active_count: 0, received_bytes: 0 };
    let mut last_state = 0u64;
    let mut input = [0u8; MAX_FRAME_SIZE];
    let mut input_len = 0usize;
    let mut output = [0u8; MAX_FRAME_SIZE];
    loop {
        let current = DWT::cycle_count();
        elapsed_cycles += current.wrapping_sub(previous_cycles) as u64;
        previous_cycles = current;
        board.ticks = elapsed_cycles / HSI_CYCLES_PER_MICROSECOND;
        if let Some(core) = session.core.as_mut() {
            if !board.sample_inputs() {
                core.emergency_stop(&mut board);
            }
            core.tick(&mut board);
            core.take_restart_release(); // This board profile has no process-event queue.
        }
        if board.ticks.saturating_sub(last_state) >= STATE_PERIOD_TICKS {
            if let Some(core) = session.core.as_ref() {
                publish(&mut tx, core, &board, session.id, session.active_count, session.received_bytes, &mut output);
            }
            last_state = board.ticks;
        }
        match rx.read() {
            Ok(byte) => {
                // Every byte off the line counts, valid or not: the host measures what is in flight by it.
                session.received_bytes += 1;
                if input_len == input.len() {
                    input.copy_within(1..input_len, 0);
                    input_len -= 1;
                }
                input[input_len] = byte;
                input_len += 1;
                slide_to_frame_marker(&mut input, &mut input_len);
                if input_len >= 8 {
                    let size = 8 + u16::from_le_bytes([input[6], input[7]]) as usize + 4;
                    if size > input.len() {
                        input.copy_within(1..input_len, 0);
                        input_len -= 1;
                        slide_to_frame_marker(&mut input, &mut input_len);
                        continue;
                    }
                    if input_len == size {
                        if decode_frame6(&input[..size]).is_ok() {
                            handle(&input[..size], &mut board, &mut session, &mut tx, &mut output);
                            input_len = 0;
                        } else {
                            input.copy_within(1..input_len, 0);
                            input_len -= 1;
                            slide_to_frame_marker(&mut input, &mut input_len);
                        }
                    }
                }
            }
            Err(WouldBlock) => {}
            Err(nb::Error::Other(_)) => {}
        }
    }
}
