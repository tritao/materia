use crate::Board;
use std::vec::Vec;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Output {
    Position(usize, f64),
    Velocity(usize, f32),
    Direction(usize, bool),
    Step(usize, bool),
    Digital(usize, bool),
    Analog(usize, f32),
    Process(usize, [u8; 48], f32),
    Stop,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct OutputRecord {
    pub ticks: u64,
    pub output: Output,
}

pub const MAX_INPUTS: usize = 64;

/// A physical switch responds to actual emitted steps, including missed-step effects.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct VirtualSwitch {
    pub actuator: usize,
    pub threshold_steps: i64,
    pub active_above: bool,
    pub active_high: bool,
}

pub const MAX_OUTPUT_RECORDS: usize = 65_536;

/// Deterministic board model; `advance_host_ns` is driven by the owner clock.
pub struct VirtualBoard<const ACTUATORS: usize, const CHANNELS: usize> {
    tick_hz: u64,
    offset_ticks: u64,
    drift_ppm: i32,
    host_ns: u64,
    ticks: u64,
    steps_per_unit: [f64; ACTUATORS],
    steps: [i64; ACTUATORS],
    missed_steps: [u32; ACTUATORS],
    targets: [f64; ACTUATORS],
    velocities: [f32; ACTUATORS],
    digital: [bool; CHANNELS],
    analog: [f32; CHANNELS],
    process_argument: [f32; CHANNELS],
    records: Vec<OutputRecord>,
    step_records: Vec<OutputRecord>,
    actuator_count: usize,
    inputs: [bool; MAX_INPUTS],
    switches: [Option<VirtualSwitch>; MAX_INPUTS],
}

impl<const A: usize, const C: usize> VirtualBoard<A, C> {
    pub fn new(tick_hz: u64, offset_ticks: u64, drift_ppm: i32, steps_per_unit: [f64; A]) -> Self {
        Self::new_with_actuator_count(tick_hz, offset_ticks, drift_ppm, steps_per_unit, A)
    }
    pub fn new_with_actuator_count(
        tick_hz: u64,
        offset_ticks: u64,
        drift_ppm: i32,
        steps_per_unit: [f64; A],
        actuator_count: usize,
    ) -> Self {
        assert!(tick_hz > 0 && drift_ppm > -1_000_000);
        assert!(actuator_count > 0 && actuator_count <= A);
        assert!(steps_per_unit.iter().all(|v| v.is_finite() && *v > 0.0));
        Self {
            tick_hz,
            offset_ticks,
            drift_ppm,
            host_ns: 0,
            ticks: offset_ticks,
            steps_per_unit,
            steps: [0; A],
            missed_steps: [0; A],
            targets: [0.0; A],
            velocities: [0.0; A],
            digital: [false; C],
            analog: [0.0; C],
            process_argument: [0.0; C],
            records: Vec::new(),
            step_records: Vec::new(),
            actuator_count,
            inputs: [false; MAX_INPUTS],
            switches: [None; MAX_INPUTS],
        }
    }
    pub fn advance_host_ns(&mut self, host_ns: u64) {
        assert!(host_ns >= self.host_ns);
        self.host_ns = host_ns;
        let scaled =
            u128::from(host_ns) * u128::from(self.tick_hz) * (1_000_000i64 + i64::from(self.drift_ppm)) as u128;
        self.ticks = self.offset_ticks.saturating_add((scaled / 1_000_000_000_000_000) as u64);
    }
    /// Configure deployment input wiring independently of process outputs.
    pub fn configure_switch(&mut self, channel: usize, switch: VirtualSwitch) -> bool {
        if channel >= MAX_INPUTS || switch.actuator >= self.actuator_count {
            return false;
        }
        self.switches[channel] = Some(switch);
        true
    }
    pub fn set_input(&mut self, channel: usize, level: bool) -> bool {
        if channel >= MAX_INPUTS {
            return false;
        }
        self.switches[channel] = None;
        self.inputs[channel] = level;
        true
    }
    pub fn step_counts(&self) -> [i64; A] {
        self.steps
    }
    /// The motors' counts at power-on: where the machine stands, in steps of each actuator's coordinate.
    pub fn power_on_at(&mut self, actuator: usize, steps: i64) -> bool {
        if actuator >= self.actuator_count {
            return false;
        }
        self.steps[actuator] = steps;
        // The position output holds where the motor stands until the core drives it.
        self.targets[actuator] = steps as f64 / self.steps_per_unit[actuator];
        true
    }
    /// Set the simulated physical power-up pose before time or outputs advance.
    /// Positions are rounded to real step counters; this emits no motion or edge.
    pub fn initialize_positions(&mut self, positions: &[f64]) -> bool {
        if self.host_ns != 0 || !self.records.is_empty() || positions.len() != self.actuator_count {
            return false;
        }
        let mut steps = self.steps;
        let mut targets = self.targets;
        for (i, &position) in positions.iter().enumerate() {
            let count = position * self.steps_per_unit[i];
            if !position.is_finite()
                || position.abs() > 1.0e12
                || !count.is_finite()
                || count.abs() > 9_007_199_254_740_991.0
            {
                return false;
            }
            steps[i] = count.round() as i64;
            targets[i] = steps[i] as f64 / self.steps_per_unit[i];
        }
        self.steps = steps;
        self.targets = targets;
        true
    }
    pub fn miss_next_steps(&mut self, actuator: usize, count: u32) -> bool {
        if actuator >= self.actuator_count {
            return false;
        }
        self.missed_steps[actuator] = count;
        true
    }
    pub fn actuator_positions(&self) -> [f64; A] {
        std::array::from_fn(|i| self.steps[i] as f64 / self.steps_per_unit[i])
    }
    pub fn position_targets(&self) -> [f64; A] {
        self.targets
    }
    pub fn velocity_targets(&self) -> [f32; A] {
        self.velocities
    }
    pub fn steps_per_unit(&self) -> [f64; A] {
        self.steps_per_unit
    }
    pub fn records(&self) -> &[OutputRecord] {
        &self.records
    }
    pub fn step_records(&self) -> &[OutputRecord] {
        &self.step_records
    }
    pub fn digital(&self, i: usize) -> Option<bool> {
        self.digital.get(i).copied()
    }
    pub fn analog(&self, i: usize) -> Option<f32> {
        self.analog.get(i).copied()
    }
    pub fn process_argument(&self, i: usize) -> Option<f32> {
        self.process_argument.get(i).copied()
    }
    fn record(&mut self, output: Output) {
        if matches!(output, Output::Step(..)) {
            if self.step_records.len() == MAX_OUTPUT_RECORDS {
                self.step_records.drain(..MAX_OUTPUT_RECORDS / 4);
            }
            self.step_records.push(OutputRecord { ticks: self.ticks, output });
        }
        if self.records.len() == MAX_OUTPUT_RECORDS {
            self.records.drain(..MAX_OUTPUT_RECORDS / 4);
        }
        self.records.push(OutputRecord { ticks: self.ticks, output });
    }
}

impl<const A: usize, const C: usize> Board for VirtualBoard<A, C> {
    fn read_input(&self, channel: usize) -> bool {
        if channel >= MAX_INPUTS {
            return false;
        }
        match self.switches[channel] {
            None => self.inputs[channel],
            Some(switch) => {
                let steps = self.steps[switch.actuator];
                let active =
                    if switch.active_above { steps >= switch.threshold_steps } else { steps <= switch.threshold_steps };
                active == switch.active_high
            }
        }
    }
    fn now_ticks(&self) -> u64 {
        self.ticks
    }
    fn tick_hz(&self) -> u64 {
        self.tick_hz
    }
    fn position_target(&mut self, i: usize, value: f64) {
        if i >= self.actuator_count {
            return;
        }
        self.targets[i] = value;
        self.record(Output::Position(i, value));
    }
    fn velocity_target(&mut self, i: usize, value: f32) {
        if i >= self.actuator_count {
            return;
        }
        self.velocities[i] = value;
        self.record(Output::Velocity(i, value));
    }
    fn step_pulse(&mut self, i: usize, forward: bool) {
        if i >= self.actuator_count {
            return;
        }
        self.record(Output::Step(i, forward));
        if self.missed_steps[i] > 0 {
            self.missed_steps[i] -= 1;
        } else {
            self.steps[i] += if forward { 1 } else { -1 };
        }
    }
    fn step_count(&self, i: usize) -> i64 {
        if i >= self.actuator_count {
            0
        } else {
            self.steps[i]
        }
    }
    fn set_direction(&mut self, i: usize, forward: bool) {
        if i >= self.actuator_count {
            return;
        }
        self.record(Output::Direction(i, forward));
    }
    fn set_digital(&mut self, i: usize, value: bool) {
        self.digital[i] = value;
        self.record(Output::Digital(i, value));
    }
    fn set_analog(&mut self, i: usize, value: f32) {
        self.analog[i] = value;
        self.record(Output::Analog(i, value));
    }
    fn set_process(&mut self, i: usize, command: &[u8; 48], argument: f32) {
        self.process_argument[i] = argument;
        self.record(Output::Process(i, *command, argument));
    }
    fn stop_all(&mut self) {
        self.velocities.fill(0.0);
        self.record(Output::Stop);
    }
}
