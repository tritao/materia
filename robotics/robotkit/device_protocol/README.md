# RobotKit RKD6 device core

This `#![no_std]` crate contains the generated RKD6 records, frame codec,
fixed-capacity scheduled executor, event queue, step generator and board trait.
The `std` feature adds a deterministic virtual board. It has no allocator or
HAL dependency in the MCU build.

Run `cargo test --manifest-path robotkit/device_protocol/Cargo.toml --features std`
and `robotkit/device_protocol/tools/check-mcu-build.sh`. The latter compiles
the core and the Nucleo minimal-profile stub for `thumbv7em-none-eabihf`.
The desktop virtual device and PTY binaries are in `robotkit/device_virtual`.

The heater controller (`boards/heater.rs`) is part of the core: a PWM duty out and a thermistor ADC in
with PID, a runaway watchdog and a latched fault. The virtual device (`device_virtual/src/heaters.rs`) runs it
against a thermal plant; the Nucleo image type-checks it against a gate and ADC pins
(`boards/nucleo-g474re/src/heater_profile.rs`, placeholder pins).

`HeaterOutput::OpenLoop { full_scale }` uses command/full-scale as duty. It
never reads the ADC, runs a PID, fabricates temperature readiness, or detects
a disconnected wire. It still refuses invalid commands and honors safe
outputs. `HeaterChannels` open-loop targets drop on every stop, while printer
temperature targets keep their pause behavior. The virtual profile 2 remains
unchanged; profile 4 appends output kind and full scale to each heater entry.
Its open-loop reports carry zero temperature and no at-temperature flag; the
wire's actual thermal plant and settling input belong to ProcessKit.

Step/direction targets are quantized to the nearest physical integer step after applying homing origins and alignment;
exact half steps round away from zero. The implementation splits the integer and fractional parts, avoiding an addition
of 0.5 that can change already-integral large counters, and requires neither an allocator nor libm. The quantization error
is at most half a step for representable in-range targets. Pulse spacing, direction setup, homing holds and skew limits
still govern when the motor reaches that target. Transient following error includes those timing delays. The host's
one-step start-at-limit tolerance remains unchanged.
