use robotkit_device_protocol::welder_retrofit::*;
#[derive(Default)]
struct Io {
    trigger: bool,
    wire: f32,
    voltage: f32,
    current_input: f32,
    voltage_input: f32,
    touch: bool,
}
impl RetrofitIo for Io {
    fn trigger(&mut self, v: bool) {
        self.trigger = v;
    }
    fn wire_output_v(&mut self, v: f32) {
        self.wire = v;
    }
    fn voltage_output_v(&mut self, v: f32) {
        self.voltage = v;
    }
    fn current_input_v(&self) -> f32 {
        self.current_input
    }
    fn arc_voltage_input_v(&self) -> f32 {
        self.voltage_input
    }
    fn touch_input(&self) -> bool {
        self.touch
    }
}
fn idle_io() -> Io {
    Io { current_input: 0.5, voltage_input: 0.0, ..Io::default() }
}
fn profile() -> RetrofitWelder {
    RetrofitWelder::new(RetrofitConfig {
        wire_at_10v: 20.0,
        voltage_at_10v: 40.0,
        current_a_per_v: 100.0,
        current_zero_v: 0.5,
        current_min_v: 0.2,
        current_max_v: 4.8,
        arc_v_per_v: 20.0,
        voltage_min_v: 0.0,
        voltage_max_v: 4.8,
        arc_threshold_a: 5.0,
        no_arc_seconds: 0.2,
        short_voltage_v: 8.0,
        short_seconds: 0.1,
        stuck_arc_seconds: 0.05,
        efficiency: 0.9,
    })
    .unwrap()
}
#[test]
fn retrofit_scales_outputs_and_reads_independent_touch() {
    let mut w = profile();
    let mut io = Io { current_input: 2.9, voltage_input: 1.2, touch: true, ..Io::default() };
    let r = w.tick(&mut io, 0.01, true, 8.0, 24.0);
    assert!(io.trigger);
    assert_eq!(io.wire, 4.0);
    assert_eq!(io.voltage, 6.0);
    assert_eq!(r[0], 1.0);
    assert!((r[1] - 240.0).abs() < 0.001);
    assert_eq!(r[2], 24.0);
    assert_eq!(r[3], 1.0);
    w.safe(&mut io);
    assert!(!io.trigger);
    assert_eq!(io.wire, 0.0);
    assert_eq!(io.voltage, 0.0);
}
#[test]
fn retrofit_no_arc_and_persistent_short_latch_safe_outputs() {
    let mut w = profile();
    let mut io = idle_io();
    assert_eq!(w.tick(&mut io, 0.2, true, 8.0, 24.0)[4], 1.0);
    assert!(!io.trigger);
    io.current_input = 2.9;
    io.voltage_input = 1.2;
    assert_eq!(w.tick(&mut io, 0.01, true, 8.0, 24.0)[4], 1.0);
    assert!(!io.trigger);
    // Reset requires observing !arc and no established arc before re-ignition is allowed.
    w.reset(&mut io);
    assert_eq!(w.tick(&mut io, 0.01, true, 8.0, 24.0)[4], 0.0);
    assert!(!io.trigger, "reset must not auto-reignite while arc command remains asserted");
    io.current_input = 0.5;
    assert_eq!(w.tick(&mut io, 0.01, false, 0.0, 0.0)[4], 0.0);
    assert!(!io.trigger);
    // Re-armed cleanly: brief short clears, sustained short faults.
    io.current_input = 2.9;
    io.voltage_input = 0.1;
    assert_eq!(w.tick(&mut io, 0.02, true, 8.0, 24.0)[4], 0.0);
    assert!(io.trigger);
    io.voltage_input = 1.2;
    assert_eq!(w.tick(&mut io, 0.01, true, 8.0, 24.0)[4], 0.0);
    io.voltage_input = 0.1;
    assert_eq!(w.tick(&mut io, 0.1, true, 8.0, 24.0)[4], 3.0);
    assert!(!io.trigger);
    assert_eq!(io.wire, 0.0);
}
#[test]
fn retrofit_rejects_invalid_scaling_and_safes_invalid_commands() {
    let mut c = profile().config;
    c.wire_at_10v = 0.0;
    assert!(RetrofitWelder::new(c).is_none());
    let mut c = profile().config;
    c.current_min_v = 0.6;
    assert!(RetrofitWelder::new(c).is_none());
    let mut c = profile().config;
    c.stuck_arc_seconds = 0.0;
    assert!(RetrofitWelder::new(c).is_none());
    let mut w = profile();
    let mut io = idle_io();
    assert_eq!(w.tick(&mut io, 0.01, true, f32::NAN, 24.0)[4], 3.0);
    assert!(!io.trigger);
}
#[test]
fn retrofit_detects_open_or_shorted_adc_sensors() {
    // Open-circuit current sensor (0.0 V < current_min_v = 0.2 V) faults immediately.
    let mut w = profile();
    let mut io = Io { current_input: 0.0, voltage_input: 1.2, ..Io::default() };
    assert_eq!(w.tick(&mut io, 0.01, true, 8.0, 24.0)[4], 3.0);
    assert!(!io.trigger);
    // Over-range voltage rail (5.0 V > voltage_max_v = 4.8 V) faults immediately.
    let mut w = profile();
    let mut io = Io { current_input: 2.9, voltage_input: 5.0, ..Io::default() };
    assert_eq!(w.tick(&mut io, 0.01, true, 8.0, 24.0)[4], 3.0);
    assert!(!io.trigger);
}
#[test]
fn retrofit_detects_stuck_uncommanded_arc() {
    let mut w = profile();
    let mut io = Io { current_input: 2.9, voltage_input: 1.2, ..Io::default() };
    // Uncommanded arc persists for stuck_arc_seconds (0.05 s) -> faults 3 and stays safe.
    assert_eq!(w.tick(&mut io, 0.02, false, 0.0, 0.0)[4], 0.0);
    assert!(!io.trigger);
    assert_eq!(w.tick(&mut io, 0.03, false, 0.0, 0.0)[4], 3.0);
    assert!(!io.trigger);
}
#[test]
fn retrofit_rejects_zero_dt() {
    let mut w = profile();
    let mut io = Io { current_input: 2.9, voltage_input: 1.2, ..Io::default() };
    assert_eq!(w.tick(&mut io, 0.0, true, 8.0, 24.0)[4], 3.0);
    assert!(!io.trigger);
}
