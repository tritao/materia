//! In-process RKD6 device. The C ABI only moves complete validated frames.
use robotkit_device_protocol::{
    jog_must_stop, Board, DeviceEvents, JogGate, ScheduledCore, StepGenerator, StopReason, VirtualBoard,
};
use std::collections::VecDeque;
mod ffi;
pub mod heaters;
mod link;
pub mod nutrunner;
mod peripherals;
#[cfg(test)]
mod publication_clock_tests;
#[cfg(test)]
mod retrofit_tests;
#[cfg(test)]
mod tests;
pub mod welder;

pub use ffi::*;

const ACTUATORS: usize = 64;
const CHANNELS: usize = 32;
const CAPACITY: usize = 128;
const EVENT_CAPACITY: usize = 256;
const MINIMAL_CAPACITY: usize = 8;

pub struct VirtualDevice {
    board: VirtualBoard<ACTUATORS, CHANNELS>,
    core: Option<Box<ScheduledCore<ACTUATORS, CAPACITY>>>,
    events: Option<DeviceEvents<EVENT_CAPACITY>>,
    final_safe_applied: bool,
    steps: StepGenerator<ACTUATORS>,
    controller: [u8; 16],
    count: usize,
    active_count: usize,
    session: u64,
    channel_kind: [u8; CHANNELS],
    input_count: usize,
    actuator_joint: [u8; ACTUATORS],
    actuator_ratio: [f64; ACTUATORS],
    homing_scope: Option<u64>,
    control_sequence: u64,
    output_sequence: u64,
    homing_stop: bool,
    step_tick_hz: u32,
    profile: u8,
    host_ns: u64,
    last_publish_ns: u64,
    outbox: VecDeque<Vec<u8>>,
    /// Bytes received since the session began, as the status reports them.
    received_bytes: u64,
    welder: Option<welder::VirtualWelder>,
    weld_sequence: u64,
    heaters: heaters::VirtualHeaters,
    heater_sequence: [u64; 8],
    nutrunner: Option<nutrunner::VirtualNutrunner>,
    jog_gate: Option<Box<dyn JogGate>>,
}

impl VirtualDevice {
    #[allow(clippy::too_many_arguments)]
    pub fn new(
        tick_hz: u64,
        step_tick_hz: u32,
        offset_ticks: u64,
        drift_ppm: i32,
        count: usize,
        steps_per_unit: [f64; ACTUATORS],
        controller: [u8; 16],
        profile: u8,
    ) -> Option<Self> {
        if tick_hz == 0
            || step_tick_hz == 0
            || count == 0
            || count > ACTUATORS
            || drift_ppm <= -1_000_000
            || steps_per_unit.iter().any(|v| !v.is_finite() || *v <= 0.0)
            || (profile != 1 && profile != 2)
        {
            return None;
        }
        Some(Self {
            steps: StepGenerator::new(steps_per_unit, [0; ACTUATORS], [1; ACTUATORS])?,
            board: VirtualBoard::new_with_actuator_count(tick_hz, offset_ticks, drift_ppm, steps_per_unit, count),
            core: None,
            events: None,
            final_safe_applied: false,
            controller,
            count,
            active_count: 0,
            session: 0,
            channel_kind: [0; CHANNELS],
            input_count: 0,
            actuator_joint: [0; ACTUATORS],
            actuator_ratio: [1.0; ACTUATORS],
            homing_scope: None,
            control_sequence: 0,
            output_sequence: 0,
            homing_stop: false,
            step_tick_hz,
            profile,
            host_ns: 0,
            last_publish_ns: 0,
            outbox: VecDeque::new(),
            received_bytes: 0,
            welder: None,
            weld_sequence: 0,
            heaters: heaters::VirtualHeaters::default(),
            heater_sequence: [0; 8],
            nutrunner: None,
            jog_gate: None,
        })
    }

    /// Places an external authority over jogging (a pendant). It is asked every control tick.
    pub fn set_jog_gate(&mut self, gate: Box<dyn JogGate>) {
        self.jog_gate = Some(gate);
    }

    /// Simulates the physical reset button; the wire ResetSafety stays rejected.
    pub fn acknowledge_emergency_stop(&mut self) -> bool {
        let Some(core) = self.core.as_mut() else {
            return false;
        };
        if !core.acknowledge_emergency_stop() {
            return false;
        }
        self.publish_state();
        true
    }

    pub fn advance(&mut self, host_ns: u64) -> bool {
        if host_ns < self.host_ns {
            return false;
        }
        if host_ns == self.host_ns {
            return true;
        }
        let step_ns = (1_000_000_000u64 / self.step_tick_hz as u64).max(1);
        while self.host_ns + step_ns <= host_ns {
            self.host_ns += step_ns;
            self.board.advance_host_ns(self.host_ns);
            if let (Some(gate), Some(core)) = (self.jog_gate.as_mut(), self.core.as_mut()) {
                let now_us = self.board.now_ticks() * 1_000_000 / self.board.tick_hz();
                if jog_must_stop(core, &gate.verdict(now_us)) {
                    // A commanded stop, as a STOP frame would make.
                    core.stop(StopReason::Stop);
                    let reason = core.stop_reason().unwrap();
                    self.events.as_mut().unwrap().command_stop(&mut self.board, reason);
                }
            }
            if let Some(core) = self.core.as_mut() {
                core.tick_with_process(&mut self.board, self.events.as_ref().unwrap().link_lease());
                if let Some(reason) = core.stop_reason() {
                    self.events.as_mut().unwrap().stop(&mut self.board, reason);
                    if core.is_stopped() && !self.final_safe_applied {
                        self.events.as_mut().unwrap().apply_safe(&mut self.board, reason);
                        self.final_safe_applied = true;
                    }
                }
                if core.stop_reason().is_some() && !(self.homing_stop && core.stop_reason() == Some(StopReason::Stop)) {
                    self.steps.end_homing_pair();
                    self.homing_scope = None;
                    self.homing_stop = false;
                }
                let targets = self.board.position_targets();
                let purpose = core.executing_purpose().unwrap_or(if self.homing_scope.is_some() { 2 } else { 0 });
                if self.profile == 1
                    && self
                        .steps
                        .tick_active_with_purpose(&mut self.board, targets, self.active_count, purpose)
                        .is_err()
                {
                    self.steps.end_homing_pair();
                    self.homing_scope = None;
                    self.homing_stop = false;
                    core.stop(StopReason::DualDriveSkew);
                }
                if core.stop_reason().is_none() {
                    if core.clock_hold_requested() && !self.events.as_ref().unwrap().is_held() {
                        self.events.as_mut().unwrap().hold(&mut self.board);
                    }
                    // Restore process values only after both source evaluation
                    // and the physical target/step owner accepted this tick.
                    if core.take_restart_release() {
                        self.events.as_mut().unwrap().resume_at(core.path_clock(), &mut self.board);
                    }
                    self.events.as_mut().unwrap().tick(core.path_clock(), &mut self.board);
                }
            }
            self.update_peripherals(step_ns as f64 / 1_000_000_000.0);
        }
        self.update_peripherals(0.0);
        if host_ns.saturating_sub(self.last_publish_ns) >= 10_000_000 {
            self.publish_state();
            self.last_publish_ns = host_ns;
        }
        true
    }
}
