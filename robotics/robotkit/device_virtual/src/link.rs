//! The RKD6 link: what each host frame does to the device, and the frames it publishes.
use robotkit_device_protocol::config_digest::{config_digest6, controller_matches};
use robotkit_device_protocol::device_wire6::*;
use robotkit_device_protocol::frame6::{decode_frame6, encode_frame6, MAX_FRAME_SIZE};
use robotkit_device_protocol::{
    ActuatorLimits, Board, DeviceEvents, HeldPathToken, InputBinding, PublishedClockPolicy, ScheduledCore,
    ScheduledSegment, SkewGroup, StepGenerator, StopReason,
};

use crate::{VirtualDevice, ACTUATORS, CAPACITY, EVENT_CAPACITY, MINIMAL_CAPACITY};

impl VirtualDevice {
    fn emit(&mut self, kind: u8, payload: &[u8]) {
        let mut frame = vec![0; MAX_FRAME_SIZE];
        if let Ok(size) = encode_frame6(kind, payload, &mut frame) {
            frame.truncate(size);
            self.outbox.push_back(frame);
        }
    }

    pub fn feed(&mut self, frame: &[u8]) -> bool {
        // Every byte off the line counts, valid or not: the host measures what is in flight by it.
        self.received_bytes += frame.len() as u64;
        let Ok((kind, payload)) = decode_frame6(frame) else {
            return false;
        };
        let now = self.board.now_ticks();
        if kind != 1 {
            let Some(core) = self.core.as_mut() else {
                return false;
            };
            core.note_host_frame(now);
        }
        match kind {
            1 => {
                let Ok(begin) = SessionBegin6::decode(&payload[..SessionBegin6::SIZE]) else {
                    return false;
                };
                let mut ack = SessionAck6 {
                    session: begin.session,
                    protocol_version: PROTOCOL_VERSION,
                    controller: self.controller,
                    config_digest: config_digest6(&payload[..SessionBegin6::SIZE]),
                    status: 0,
                    device_tick_hz: self.board.tick_hz(),
                    segment_capacity: if self.profile == 2 { MINIMAL_CAPACITY as u16 } else { CAPACITY as u16 },
                    event_capacity: EVENT_CAPACITY as u16,
                    step_tick_hz: self.step_tick_hz,
                    max_degree: if self.profile == 2 { 1 } else { 5 },
                    actuator_count: self.count as u8,
                    profile: self.profile,
                    max_path_clock_width_periods: MAX_PATH_CLOCK_WIDTH_PERIODS,
                };
                if self.valid_weld_channels(&begin)
                    && self.valid_heater_channels(&begin)
                    && self.valid_nutrunner_channels(&begin)
                    && controller_matches(&begin.expected_controller, &self.controller)
                    && begin.actuator_count > 0
                    && begin.actuator_count as usize <= self.count
                    && begin.step_tick_hz == self.step_tick_hz
                    && begin.session != 0
                    && (0..begin.actuator_count as usize).all(|i| {
                        let physical = self.board.steps_per_unit()[i];
                        ((begin.steps_per_unit[i] - physical) / physical).abs() < 1e-6
                    })
                {
                    let mut max_acceleration = [1.0f32; ACTUATORS];
                    let mut max_velocity = [1.0f32; ACTUATORS];
                    let mut lower = [-1.0f64; ACTUATORS];
                    let mut upper = [1.0f64; ACTUATORS];
                    let mut overtravel = [0.0f64; ACTUATORS];
                    let mut steps_per_unit = [1.0; ACTUATORS];
                    let mut min_step_ticks = [1; ACTUATORS];
                    let mut setup = [0; ACTUATORS];
                    for i in 0..begin.actuator_count as usize {
                        max_acceleration[i] = begin.actuator_max_acceleration[i];
                        max_velocity[i] = begin.actuator_max_velocity[i];
                        lower[i] = begin.actuator_lower_limit[i];
                        upper[i] = begin.actuator_upper_limit[i];
                        overtravel[i] = begin.actuator_overtravel[i];
                        steps_per_unit[i] = begin.steps_per_unit[i];
                        min_step_ticks[i] = begin.min_step_ticks[i] as u64;
                        setup[i] = begin.direction_setup_ticks[i] as u64;
                    }
                    let Some(mut generator) = StepGenerator::new(steps_per_unit, setup, min_step_ticks) else {
                        return false;
                    };
                    for i in 0..begin.actuator_count as usize {
                        for j in i + 1..begin.actuator_count as usize {
                            if begin.actuator_joint[i] == begin.actuator_joint[j] {
                                let bound = begin.dual_drive_skew_bound[i].max(begin.dual_drive_skew_bound[j]) as f64;
                                if bound > 0.0
                                    && !generator.set_skew_group(SkewGroup {
                                        first: i,
                                        second: j,
                                        first_ratio: begin.actuator_ratio[i],
                                        second_ratio: begin.actuator_ratio[j],
                                        bound,
                                    })
                                {
                                    return false;
                                }
                            }
                        }
                    }
                    for channel in 0..begin.input_count as usize {
                        if !generator.bind_input(
                            &self.board,
                            channel,
                            InputBinding {
                                actuator: begin.input_actuator[channel] as usize,
                                active_high: begin.input_active_high & (1u64 << channel) != 0,
                            },
                            self.count,
                        ) {
                            return false;
                        }
                    }
                    let link_loss_ticks =
                        ((begin.link_loss_timeout_ns as u128 * self.board.tick_hz() as u128) / 1_000_000_000) as u64;
                    let mut core = ScheduledCore::new(
                        self.board.tick_hz(),
                        ActuatorLimits { max_velocity, max_acceleration, lower, upper, overtravel, steps_per_unit },
                        link_loss_ticks.max(1),
                    );
                    if self.profile == 1 {
                        // The session starts where the motors stand: the core and the step generator take the counters'
                        // positions (zero on a board that has never moved), so opening it steps nothing.
                        let Some(start) = generator.stopped_targets(
                            &self.board,
                            &begin.actuator_joint,
                            &begin.actuator_ratio,
                            begin.actuator_count as usize,
                        ) else {
                            return false;
                        };
                        if core.start_at(start).is_err() || !generator.anchor_stopped_targets(&self.board, start) {
                            return false;
                        }
                    } else {
                        let mut initial = [0.0; ACTUATORS];
                        let count = begin.actuator_count as usize;
                        initial[..count].copy_from_slice(&self.board.position_targets()[..count]);
                        if core.initialize_positions(initial).is_err()
                            || !generator.anchor_stopped_targets(&self.board, initial)
                        {
                            return false;
                        }
                    }
                    core.initialize_clock(self.board.now_ticks());
                    if let Some(welder) = self.welder.as_mut() {
                        welder.reset();
                    }
                    if let Some(nutrunner) = self.nutrunner.as_mut() {
                        nutrunner.reset();
                    }
                    self.weld_sequence = 0;
                    for heater in self.heaters.heaters.iter_mut() {
                        heater.reset();
                    }
                    self.heater_sequence = [0; 8];
                    self.steps = generator;
                    self.actuator_joint = begin.actuator_joint;
                    self.actuator_ratio = begin.actuator_ratio;
                    self.homing_scope = None;
                    self.control_sequence = 0;
                    self.output_sequence = 0;
                    self.homing_stop = false;
                    self.core = Some(Box::new(core));
                    self.events = Some(DeviceEvents::new(&begin));
                    self.final_safe_applied = false;
                    self.active_count = begin.actuator_count as usize;
                    self.session = begin.session;
                    // The count starts after the frame that begins the session, as the host's does.
                    self.received_bytes = 0;
                    self.channel_kind = begin.channel_kind;
                    self.input_count = begin.input_count as usize;
                    ack.status = 1;
                    ack.actuator_count = begin.actuator_count;
                }
                let mut bytes = [0; SessionAck6::SIZE];
                ack.encode(&mut bytes).unwrap();
                self.emit(2, &bytes);
                self.publish_state();
                true
            }
            24 => {
                let command = HomingCounterBatch6::decode(payload).unwrap();
                let mut accepted = false;
                if command.session == self.session && command.sequence > self.control_sequence && self.profile == 1 {
                    self.control_sequence = command.sequence;
                    let core = self.core.as_ref().unwrap();
                    if self.homing_scope == Some(command.scope)
                        && self.homing_stop
                        && core.is_stopped()
                        && core.remaining_capacity() == CAPACITY
                        && core.velocities().iter().all(|value| value.abs() <= 1e-6)
                    {
                        accepted = self.steps.rebase_homing_counters(&[
                            (command.first as usize, command.first_delta),
                            (command.second as usize, command.second_delta),
                        ]);
                    }
                }
                let ack = HomingControlAck6 {
                    session: self.session,
                    sequence: command.sequence,
                    scope: command.scope,
                    accepted: accepted as u8,
                };
                let mut bytes = [0; HomingControlAck6::SIZE];
                ack.encode(&mut bytes).unwrap();
                self.emit(23, &bytes);
                if accepted {
                    self.publish_state();
                }
                true
            }
            21 | 22 => {
                let (session, sequence, scope) = if kind == 21 {
                    let command = HomingScope6::decode(payload).unwrap();
                    (command.session, command.sequence, command.scope)
                } else {
                    let command = HomingSide6::decode(payload).unwrap();
                    (command.session, command.sequence, command.scope)
                };
                let mut accepted = false;
                if session == self.session && sequence > self.control_sequence && self.profile == 1 {
                    self.control_sequence = sequence;
                    if kind == 21 {
                        let command = HomingScope6::decode(payload).unwrap();
                        if command.action == 0
                            && self.homing_scope.is_none()
                            && self.core.as_ref().unwrap().remaining_capacity() == CAPACITY
                            && self.core.as_ref().unwrap().velocities().iter().all(|v| v.abs() <= 1e-6)
                        {
                            accepted = self.steps.begin_homing_pair(
                                command.first as usize,
                                command.second as usize,
                                command.skew_bound as f64,
                            );
                            if accepted {
                                self.homing_scope = Some(scope);
                            }
                        } else if command.action == 2 && self.homing_scope == Some(scope) {
                            self.core.as_mut().unwrap().stop(StopReason::Stop);
                            self.events.as_mut().unwrap().stop(&mut self.board, StopReason::Stop);
                            self.homing_stop = true;
                            accepted = true;
                        } else if command.action == 1 && self.homing_scope == Some(scope) {
                            self.steps.end_homing_pair();
                            self.homing_scope = None;
                            self.homing_stop = false;
                            accepted = true;
                        }
                    } else if self.homing_scope == Some(scope) {
                        let command = HomingSide6::decode(payload).unwrap();
                        accepted = if command.hold != 0 {
                            self.steps.hold_homing_side(&self.board, command.actuator as usize)
                        } else {
                            self.steps.release_homing_side(command.actuator as usize)
                        };
                    }
                }
                let ack = HomingControlAck6 { session: self.session, sequence, scope, accepted: accepted as u8 };
                let mut bytes = [0; HomingControlAck6::SIZE];
                ack.encode(&mut bytes).unwrap();
                self.emit(23, &bytes);
                if accepted {
                    self.publish_state();
                }
                true
            }
            3 => {
                let Ok(request) = TimeSyncRequest::decode(payload) else {
                    return false;
                };
                let reply =
                    TimeSyncReply { host_send_ns: request.host_send_ns, device_rx_ticks: now, device_tx_ticks: now };
                let mut bytes = [0; TimeSyncReply::SIZE];
                reply.encode(&mut bytes).unwrap();
                self.emit(4, &bytes);
                true
            }
            5 => {
                let Ok(begin) = QueueBegin6::decode(payload) else {
                    return false;
                };
                if begin.actuator_count as usize != self.active_count {
                    return false;
                }
                let stopped = self.core.as_ref().unwrap().is_stopped()
                    && self.core.as_ref().unwrap().stop_reason() == Some(StopReason::Stop);
                if stopped {
                    let mut positions = self.core.as_ref().unwrap().positions();
                    if self.profile == 1 {
                        let Some(projected) = self.steps.stopped_targets(
                            &self.board,
                            &self.actuator_joint,
                            &self.actuator_ratio,
                            self.active_count,
                        ) else {
                            return false;
                        };
                        positions = projected;
                    }
                    if self.core.as_mut().unwrap().prepare_stopped_queue(now, positions).is_err() {
                        return false;
                    }
                }
                let result = self.core.as_mut().unwrap().queue_begin_declared(
                    begin.queue_revision,
                    begin.replace_after_ticks,
                    begin.expected_position,
                    begin.expected_velocity,
                    begin.clock_required != 0,
                );
                if let Err(error) = result {
                    eprintln!(
                        "Virtual RKD6 rejected QueueBegin: {:?}, revision={}, boundary={}",
                        error, begin.queue_revision, begin.replace_after_ticks
                    );
                    let core = self.core.as_ref().unwrap();
                    eprintln!(
                        "  expected positions={:?} velocities={:?}; actual positions={:?} velocities={:?}",
                        &begin.expected_position[..self.count],
                        &begin.expected_velocity[..self.count],
                        &core.positions()[..self.count],
                        &core.velocities()[..self.count]
                    );
                    return false;
                }
                if stopped
                    && self.profile == 1
                    && !self.steps.anchor_stopped_targets(&self.board, self.core.as_ref().unwrap().positions())
                {
                    return false;
                }
                self.events
                    .as_mut()
                    .unwrap()
                    .queue_begin(
                        begin.queue_revision,
                        begin.replace_after_ticks,
                        self.core.as_ref().unwrap().committed_until(),
                    )
                    .is_ok()
            }
            6 => {
                let Ok(header) = Segment6Header::decode(&payload[..Segment6Header::SIZE]) else {
                    return false;
                };
                if header.actuator_count as usize != self.active_count
                    || (self.profile == 2
                        && (header.degree > 1
                            || self.core.as_ref().unwrap().remaining_capacity() <= CAPACITY - MINIMAL_CAPACITY))
                {
                    return false;
                }
                let mut coefficients = [[0.0f32; 6]; ACTUATORS];
                let mut base_steps = [0i64; ACTUATORS];
                for (i, slot) in coefficients.iter_mut().enumerate().take(self.active_count) {
                    let start = Segment6Header::SIZE + i * Segment6Coefficients::SIZE;
                    let Ok(row) = Segment6Coefficients::decode(&payload[start..start + Segment6Coefficients::SIZE])
                    else {
                        return false;
                    };
                    if row.actuator as usize != i {
                        return false;
                    }
                    *slot = [row.c0, row.c1, row.c2, row.c3, row.c4, row.c5];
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
                    return false;
                };
                let segment = segment.with_base_steps(base_steps);
                self.core.as_mut().unwrap().push_segment_for_revision(header.queue_revision, segment).is_ok()
            }
            7 => {
                let Ok(commit) = Commit6::decode(payload) else {
                    return false;
                };
                let core = self.core.as_mut().unwrap();
                let restart = core.staged_held_restart();
                let result = core.commit_received(commit.through_ticks);
                if result.is_ok() {
                    self.events.as_mut().unwrap().commit(commit.through_ticks);
                }
                if let Some((revision, control, plan)) = restart {
                    let ack = HeldRestartAck6 {
                        session: self.session,
                        queue_revision: revision,
                        control_revision: control,
                        plan_id: plan,
                        phase: 1,
                        accepted: result.is_ok() as u8,
                    };
                    let mut body = [0; HeldRestartAck6::SIZE];
                    ack.encode(&mut body).unwrap();
                    self.emit(26, &body);
                    self.publish_state();
                    true // A typed commit refusal is acknowledged without executing it.
                } else {
                    result.is_ok()
                }
            }
            20 => {
                let Ok(request) = HeldRestart6::decode(payload) else {
                    return false;
                };
                let token = HeldPathToken {
                    queue_revision: request.held_source_revision,
                    control_revision: request.control_revision,
                    plan_id: request.plan_id,
                    path_ticks: request.path_ticks,
                    fraction_bits: request.fraction_bits,
                };
                let accepted = if request.session != self.session
                    || request.actuator_count as usize != self.active_count
                {
                    false
                } else {
                    let core = self.core.as_mut().unwrap();
                    let events = self.events.as_mut().unwrap();
                    if core.held_restart_matches(request.queue_revision, token, request.maximum_position_step) {
                        true
                    } else if events.can_begin_held_restart(request.queue_revision)
                        && core.begin_held_restart(request.queue_revision, token, request.maximum_position_step).is_ok()
                    {
                        // Both are owned here; the precheck remains valid through adoption.
                        events.begin_held_restart(request.queue_revision).unwrap();
                        true
                    } else {
                        false
                    }
                };
                let ack = HeldRestartAck6 {
                    session: self.session,
                    queue_revision: request.queue_revision,
                    control_revision: request.control_revision,
                    plan_id: request.plan_id,
                    phase: 0,
                    accepted: accepted as u8,
                };
                let mut body = [0; HeldRestartAck6::SIZE];
                ack.encode(&mut body).unwrap();
                self.emit(26, &body);
                self.publish_state();
                // A stale resume intent is a benign refusal, never a queue fault.
                true
            }
            25 => {
                let Ok(window) = ClockWindow6::decode(payload) else {
                    return false;
                };
                self.core
                    .as_mut()
                    .unwrap()
                    .declare_clock_window(
                        window.queue_revision,
                        PublishedClockPolicy {
                            width_periods: window.width_periods,
                            owner_period_ticks: window.owner_period_ticks,
                            primary_until_ticks: window.primary_until_ticks,
                        },
                        window.support_until_ticks,
                    )
                    .is_ok()
            }
            8 => {
                self.core.as_mut().unwrap().hold();
                self.events.as_mut().unwrap().hold(&mut self.board);
                true
            }
            9 => {
                let core = self.core.as_mut().unwrap();
                if !core.resume() {
                    return false;
                }
                if core.stop_reason().is_none() {
                    self.events.as_mut().unwrap().resume(&mut self.board);
                }
                true
            }
            10 => {
                self.steps.end_homing_pair();
                self.homing_scope = None;
                self.homing_stop = false;
                self.core.as_mut().unwrap().abort();
                if let Some(reason) = self.core.as_ref().unwrap().stop_reason() {
                    self.events.as_mut().unwrap().command_stop(&mut self.board, reason);
                }
                self.update_peripherals(0.0);
                true
            }
            11 => {
                self.steps.end_homing_pair();
                self.homing_scope = None;
                self.homing_stop = false;
                self.core.as_mut().unwrap().stop(StopReason::Stop);
                let reason = self.core.as_ref().unwrap().stop_reason().unwrap();
                self.events.as_mut().unwrap().command_stop(&mut self.board, reason);
                self.update_peripherals(0.0);
                true
            }
            12 => {
                self.steps.end_homing_pair();
                self.homing_scope = None;
                self.homing_stop = false;
                self.core.as_mut().unwrap().emergency_stop(&mut self.board);
                self.events.as_mut().unwrap().stop(&mut self.board, StopReason::EmergencyStop);
                self.final_safe_applied = true;
                self.update_peripherals(0.0);
                true
            }
            13 => false,
            19 => {
                let Ok(request) = FeedOverride6::decode(payload) else {
                    return false;
                };
                self.core.as_mut().unwrap().feed_override(request.scale).is_ok()
            }
            18 => {
                let Ok(output) = ControllerOutput6::decode(payload) else {
                    return false;
                };
                if output.session != self.session || output.sequence <= self.output_sequence {
                    return false;
                }
                let active_allowed = matches!(
                    self.core.as_ref().unwrap().stop_reason(),
                    None | Some(StopReason::Stop | StopReason::Abort)
                );
                if self.events.as_mut().unwrap().controller_output(output, &mut self.board, active_allowed).is_err() {
                    return false;
                }
                self.output_sequence = output.sequence;
                self.update_nutrunner();
                true
            }
            16 => {
                let Ok(event) = Event6::decode(payload) else {
                    return false;
                };
                self.events.as_mut().unwrap().push(event).is_ok()
            }
            _ => false,
        }
    }

    pub(crate) fn publish_state(&mut self) {
        let Some(core) = self.core.as_ref() else {
            return;
        };
        let fault = match core.stop_reason() {
            None => 0,
            Some(StopReason::Stop) => 0,
            Some(StopReason::Underflow) => 2,
            Some(StopReason::LinkLost) => 3,
            Some(StopReason::DualDriveSkew) => 4,
            Some(_) => 1,
        };
        let clock_context = core.clock_source_revision().map(|source_revision| {
            let jet = core.clock_rate_jet().unwrap();
            ClockState6 {
                session: self.session,
                timestamp_ticks: self.board.now_ticks(),
                queue_revision: core.revision(),
                source_revision,
                control_revision: core.control_revision(),
                path_ticks: core.path_clock(),
                fraction_bits: core.path_fraction().to_bits(),
                rate: jet.rate,
                first: jet.first,
                second: jet.second,
                third: jet.third,
            }
        });
        let held = core.held_token();
        let status = QueueStatus6 {
            queue_revision: core.revision(),
            committed_until_ticks: core.committed_until(),
            executing_plan_id: core.executing_plan_id(),
            executing_segment: core.executing_segment(),
            path_clock_ticks: core.path_clock(),
            rate: core.rate(),
            remaining_segments: if self.profile == 2 {
                core.remaining_capacity().saturating_sub(CAPACITY - MINIMAL_CAPACITY) as u16
            } else {
                core.remaining_capacity() as u16
            },
            remaining_events: self.events.as_ref().map_or(0, |events| events.remaining_capacity() as u16),
            underflow: core.underflow() as u8,
            fault,
            received_until_ticks: core.received_until(),
            received_bytes: self.received_bytes,
        };
        let mut bytes = [0; QueueStatus6::SIZE];
        status.encode(&mut bytes).unwrap();
        self.emit(14, &bytes);
        if let Some(context) = clock_context {
            let mut body = [0; ClockState6::SIZE];
            context.encode(&mut body).unwrap();
            self.emit(28, &body);
        }
        if let Some(token) = held {
            let observation = HeldState6 {
                session: self.session,
                timestamp_ticks: self.board.now_ticks(),
                queue_revision: status.queue_revision,
                held_source_revision: token.queue_revision,
                control_revision: token.control_revision,
                plan_id: token.plan_id,
                path_ticks: token.path_ticks,
                fraction_bits: token.fraction_bits,
            };
            let mut body = [0; HeldState6::SIZE];
            observation.encode(&mut body).unwrap();
            self.emit(27, &body);
        }
        let core = self.core.as_ref().unwrap();
        let header = State6Header {
            session: self.session,
            timestamp_ticks: self.board.now_ticks(),
            accepted_sequence: self.control_sequence,
            safety: if fault != 0 { 3 } else { 0 },
            fault,
            actuator_count: self.active_count as u8,
            reserved: 0,
            path_clock_ticks: core.path_clock(),
            input_count: self.input_count as u8,
            input_bits: (0..self.input_count)
                .fold(0u64, |bits, channel| bits | (u64::from(self.board.read_input(channel)) << channel)),
        };
        let targets = self.board.position_targets();
        let velocity = core.velocities();
        let counts = self.board.step_counts();
        let mut body =
            vec![
                0;
                State6Header::SIZE + self.active_count * ActuatorState6::SIZE + self.input_count * InputState6::SIZE
            ];
        header.encode(&mut body[..State6Header::SIZE]).unwrap();
        for i in 0..self.active_count {
            let row = ActuatorState6 {
                position: if self.profile == 2 {
                    targets[i]
                } else {
                    self.steps.counter_position(&self.board, i).unwrap()
                },
                velocity: velocity[i],
                effort: 0.0,
                step_count: counts[i],
            };
            let start = State6Header::SIZE + i * ActuatorState6::SIZE;
            row.encode(&mut body[start..start + ActuatorState6::SIZE]).unwrap();
        }
        for channel in 0..self.input_count {
            let observed = self.steps.input_observation(channel).unwrap();
            let row = InputState6 {
                closing_count: observed.closing_count,
                opening_count: observed.opening_count,
                captured_steps: observed.captured_steps,
                captured_ticks: observed.captured_ticks,
            };
            let start = State6Header::SIZE + self.active_count * ActuatorState6::SIZE + channel * InputState6::SIZE;
            row.encode(&mut body[start..start + InputState6::SIZE]).unwrap();
        }
        self.emit(15, &body);
        if let Some(welder) = self.welder.as_ref() {
            self.weld_sequence += 1;
            let header = Sensor6Header {
                session: self.session,
                timestamp_ticks: self.board.now_ticks(),
                sequence: self.weld_sequence,
                slot: welder.config.sensor_slot,
                value_count: 6,
            };
            let values = welder.values();
            let mut body = [0; Sensor6Header::SIZE + 6 * Sensor6Value::SIZE];
            header.encode(&mut body[..Sensor6Header::SIZE]).unwrap();
            for (i, value) in values.iter().enumerate() {
                let start = Sensor6Header::SIZE + i * Sensor6Value::SIZE;
                Sensor6Value { value: *value }.encode(&mut body[start..start + Sensor6Value::SIZE]).unwrap();
            }
            self.emit(17, &body);
        }
        for index in 0..self.heaters.heaters.len() {
            let heater = &self.heaters.heaters[index];
            self.heater_sequence[index] += 1;
            let header = Sensor6Header {
                session: self.session,
                timestamp_ticks: self.board.now_ticks(),
                sequence: self.heater_sequence[index],
                slot: heater.wiring.sensor_slot,
                value_count: 5,
            };
            let values = heater.values();
            let mut body = [0; Sensor6Header::SIZE + 5 * Sensor6Value::SIZE];
            header.encode(&mut body[..Sensor6Header::SIZE]).unwrap();
            for (i, value) in values.iter().enumerate() {
                let start = Sensor6Header::SIZE + i * Sensor6Value::SIZE;
                Sensor6Value { value: *value }.encode(&mut body[start..start + Sensor6Value::SIZE]).unwrap();
            }
            self.emit(17, &body);
        }
        if let Some(nutrunner) = self.nutrunner.as_mut() {
            if nutrunner.sequence > nutrunner.sent_sequence {
                let header = Sensor6Header {
                    session: self.session,
                    timestamp_ticks: nutrunner.source_ticks,
                    sequence: nutrunner.sequence,
                    slot: nutrunner.config.sensor_slot,
                    value_count: 7,
                };
                let values = nutrunner.values();
                nutrunner.sent_sequence = nutrunner.sequence;
                let mut body = [0; Sensor6Header::SIZE + 7 * Sensor6Value::SIZE];
                header.encode(&mut body[..Sensor6Header::SIZE]).unwrap();
                for (i, value) in values.iter().enumerate() {
                    let start = Sensor6Header::SIZE + i * Sensor6Value::SIZE;
                    Sensor6Value { value: *value }.encode(&mut body[start..start + Sensor6Value::SIZE]).unwrap();
                }
                self.emit(17, &body);
            }
        }
    }

    pub fn take_frame(&mut self) -> Option<Vec<u8>> {
        self.outbox.pop_front()
    }
}
