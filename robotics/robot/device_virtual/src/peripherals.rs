//! The process peripherals wired to the board: welder, nutrunner and heaters.
use robotkit_device_protocol::device_wire6::SessionBegin6;
use robotkit_device_protocol::{Board, StopReason};

use crate::{heaters, nutrunner, welder, VirtualDevice};

impl VirtualDevice {
    /// The process profile is configured before opening its deployment session.
    pub fn configure_welder(&mut self, config: welder::WelderConfig) -> bool {
        if self.core.is_some() || self.nutrunner.is_some() {
            return false;
        }
        self.welder = welder::VirtualWelder::new(config);
        self.welder.is_some()
    }

    pub fn configure_nutrunner(&mut self, config: nutrunner::NutrunnerConfig) -> bool {
        if self.core.is_some() || self.welder.is_some() {
            return false;
        }
        self.nutrunner = nutrunner::VirtualNutrunner::new(config);
        self.nutrunner.is_some()
    }

    pub fn set_nutrunner_input(&mut self, input: u32, value: f64) -> bool {
        let Some(nutrunner) = self.nutrunner.as_mut() else {
            return false;
        };
        if input < 7 {
            return nutrunner.input(input as usize, value);
        }
        // Input 7 commits one physical acquisition at its completed simulation time.
        // Integers through 2^53 are exact in the generic double-valued input ABI.
        if input != 7
            || !value.is_finite()
            || value < 0.0
            || value >= 9_007_199_254_740_992.0
            || value.fract() != 0.0
            || value < self.host_ns as f64
            || !nutrunner.can_capture(value as u64)
        {
            return false;
        }
        if !self.advance(value as u64) {
            return false;
        }
        self.nutrunner.as_mut().unwrap().capture(value as u64, self.board.now_ticks())
    }

    pub(crate) fn valid_nutrunner_channels(&self, begin: &SessionBegin6) -> bool {
        let Some(nutrunner) = self.nutrunner.as_ref() else {
            return true;
        };
        let c = nutrunner.config;
        [c.start_channel, c.direction_channel, c.program_channel, c.vacuum_channel]
            .iter()
            .all(|&i| i < begin.channel_count as usize)
            && begin.channel_kind[c.start_channel] == 1
            && begin.channel_kind[c.direction_channel] == 1
            && begin.channel_kind[c.program_channel] == 2
            && begin.channel_kind[c.vacuum_channel] == 1
            && begin.safe_digital[c.start_channel] == 0
            && begin.safe_digital[c.direction_channel] == 0
            && begin.safe_analog[c.program_channel] == 0.0
            && begin.safe_digital[c.vacuum_channel] == 0
            && begin.channel_stop_policy[c.start_channel] == 0
            && begin.channel_stop_policy[c.direction_channel] == 0
            && begin.channel_stop_policy[c.program_channel] == 0
            && begin.channel_stop_policy[c.vacuum_channel] == 1
    }

    pub(crate) fn update_nutrunner(&mut self) {
        let Some(nutrunner) = self.nutrunner.as_mut() else {
            return;
        };
        let active = self.board.digital(nutrunner.config.start_channel).unwrap_or(false)
            || self.board.digital(nutrunner.config.direction_channel).unwrap_or(false);
        if nutrunner.tick(self.host_ns, active) {
            if let Some(core) = self.core.as_mut() {
                if matches!(core.stop_reason(), None | Some(StopReason::Stop | StopReason::Abort)) {
                    core.stop(StopReason::ProcessFault);
                }
                self.events.as_mut().unwrap().stop(&mut self.board, StopReason::ProcessFault);
                self.events.as_mut().unwrap().apply_safe(&mut self.board, StopReason::ProcessFault);
                self.final_safe_applied = true;
            }
        }
    }

    pub fn set_welder_grounded(&mut self, grounded: bool) -> bool {
        let Some(welder) = self.welder.as_mut() else {
            return false;
        };
        welder.grounded = grounded;
        true
    }

    pub fn weld_values(&self) -> Option<[f32; 6]> {
        self.welder.as_ref().map(|w| w.values())
    }

    /// The heaters of peripheral profile 2, configured before opening the session.
    pub fn configure_heaters(&mut self, parameters: &[f64]) -> bool {
        if self.core.is_some() {
            return false;
        }
        match heaters::from_parameters(parameters) {
            Some(heaters) => {
                self.heaters = heaters;
                true
            }
            None => false,
        }
    }

    pub fn configure_heater_outputs(&mut self, parameters: &[f64]) -> bool {
        if self.core.is_some() {
            return false;
        }
        match heaters::from_parameters_with_output(parameters, true) {
            Some(heaters) => {
                self.heaters = heaters;
                true
            }
            None => false,
        }
    }

    /// An experiment's hand on the plant: see `heaters::input`.
    pub fn set_peripheral_input(&mut self, kind: u32, input: u32, value: f64) -> bool {
        match kind {
            1 if input == 0 && (value == 0.0 || value == 1.0) => self.set_welder_grounded(value == 1.0),
            2 | 4 => self.heaters.set_input(input, value),
            3 => self.set_nutrunner_input(input, value),
            _ => false,
        }
    }

    /// Heater `index`'s sensor frame: temperature, target, duty, at target, fault.
    pub fn heater_values(&self, index: usize) -> Option<[f32; 5]> {
        self.heaters.heaters.get(index).map(|h| h.values())
    }

    /// The block's true temperature, which a fallen thermistor does not read.
    pub fn heater_block_celsius(&self, index: usize) -> Option<f32> {
        self.heaters.heaters.get(index).map(|h| h.block_celsius())
    }

    pub(crate) fn valid_heater_channels(&self, begin: &SessionBegin6) -> bool {
        self.heaters.heaters.iter().all(|h| {
            let target = h.wiring.target_channel;
            // The target keeps its value through a commanded stop (a pause does not cool the hotend) and is zero
            // when the outputs are made safe: a fault or an emergency stop switches the heater off.
            let fan_ok = h.wiring.fan_channel.is_none_or(|f| {
                f < begin.channel_count as usize && begin.channel_kind[f] == 2 && begin.safe_analog[f] == 0.0
            });
            target < begin.channel_count as usize
                && begin.channel_kind[target] == 2
                && begin.safe_analog[target] == 0.0
                && begin.channel_stop_policy[target] == u8::from(h.keeps_on_stop())
                && fan_ok
                && h.wiring.extruder.is_none_or(|e| e.actuator < begin.actuator_count as usize)
        })
    }

    fn update_heaters(&mut self, dt: f64) {
        if self.heaters.heaters.is_empty() {
            return;
        }
        let mut faulted = false;
        for heater in self.heaters.heaters.iter_mut() {
            let target = self.board.analog(heater.wiring.target_channel).unwrap_or(0.0);
            let fan = heater.wiring.fan_channel.and_then(|c| self.board.analog(c)).unwrap_or(0.0);
            let steps = heater.wiring.extruder.map(|e| self.board.step_count(e.actuator));
            heater.tick(dt, target, fan, steps);
            faulted |= heater.faulted();
        }
        if faulted {
            if let Some(core) = self.core.as_mut() {
                if core.stop_reason().is_none() {
                    core.stop(StopReason::ProcessFault);
                }
                self.events.as_mut().unwrap().stop(&mut self.board, StopReason::ProcessFault);
                self.events.as_mut().unwrap().apply_safe(&mut self.board, StopReason::ProcessFault);
                self.final_safe_applied = true;
            }
        }
    }

    /// Everything a process peripheral does between steps.
    pub(crate) fn update_peripherals(&mut self, dt: f64) {
        self.update_welder(dt);
        self.update_heaters(dt);
        self.update_nutrunner();
    }

    pub(crate) fn valid_weld_channels(&self, begin: &SessionBegin6) -> bool {
        let Some(welder) = self.welder.as_ref() else {
            return true;
        };
        let c = welder.config;
        [c.arc_channel, c.wire_channel, c.voltage_channel].iter().all(|&i| i < begin.channel_count as usize)
            && begin.channel_kind[c.arc_channel] == 1
            && begin.channel_kind[c.wire_channel] == 2
            && begin.channel_kind[c.voltage_channel] == 2
            && begin.safe_digital[c.arc_channel] == 0
            && begin.safe_analog[c.wire_channel] == 0.0
            && begin.channel_stop_policy[c.arc_channel] == 0
            && begin.channel_stop_policy[c.wire_channel] == 0
    }

    fn update_welder(&mut self, dt: f64) {
        let Some(welder) = self.welder.as_mut() else {
            return;
        };
        let c = welder.config;
        welder.tick(
            dt,
            self.board.digital(c.arc_channel).unwrap_or(false),
            self.board.analog(c.wire_channel).unwrap_or(0.0),
            self.board.analog(c.voltage_channel).unwrap_or(0.0),
        );
        if welder.faulted() {
            if let Some(core) = self.core.as_mut() {
                if matches!(core.stop_reason(), None | Some(StopReason::Stop | StopReason::Abort)) {
                    core.stop(StopReason::ProcessFault);
                }
                self.events.as_mut().unwrap().stop(&mut self.board, StopReason::ProcessFault);
                self.events.as_mut().unwrap().apply_safe(&mut self.board, StopReason::ProcessFault);
                welder.tick(0.0, false, 0.0, 0.0);
                self.final_safe_applied = true;
            }
        }
    }
}
