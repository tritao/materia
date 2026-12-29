//! The C ABI, declared in `include/`.
use robotkit_device_protocol::{Output, VirtualSwitch};

use crate::{nutrunner, welder, VirtualDevice, ACTUATORS, CHANNELS};

/// # Safety
/// `steps_per_unit` must be valid for reads of `actuator_count` elements and `controller` for 16 bytes.
#[no_mangle]
pub unsafe extern "C" fn rkd_virtual_create(
    tick_hz: u64,
    step_tick_hz: u32,
    offset_ticks: u64,
    drift_ppm: i32,
    actuator_count: u32,
    steps_per_unit: *const f64,
    controller: *const u8,
    profile: u8,
) -> *mut VirtualDevice {
    if steps_per_unit.is_null() || controller.is_null() || actuator_count as usize > ACTUATORS {
        return std::ptr::null_mut();
    }
    let mut scale = [1.0; ACTUATORS];
    scale[..actuator_count as usize]
        .copy_from_slice(std::slice::from_raw_parts(steps_per_unit, actuator_count as usize));
    let mut id = [0; 16];
    id.copy_from_slice(std::slice::from_raw_parts(controller, 16));
    VirtualDevice::new(tick_hz, step_tick_hz, offset_ticks, drift_ppm, actuator_count as usize, scale, id, profile)
        .map_or(std::ptr::null_mut(), |v| Box::into_raw(Box::new(v)))
}

// Profile 1 is the board's welding simulator, 2 its heaters, 3 its nutrunner, 4 heaters with explicit outputs. Host transport treats its parameters as opaque data.
/// # Safety
/// `device` must be null or a live pointer from `rkd_virtual_create`; `parameters` must be valid for reads of `count` elements.
#[no_mangle]
pub unsafe extern "C" fn rkd_virtual_configure_peripheral(
    device: *mut VirtualDevice,
    kind: u32,
    parameters: *const f64,
    count: usize,
) -> i32 {
    if parameters.is_null() {
        return 0;
    }
    if kind == 3 && count == 6 {
        if device.is_null() {
            return 0;
        }
        let p = std::slice::from_raw_parts(parameters, count);
        if p.iter().any(|v| !v.is_finite())
            || p[..5].iter().any(|v| *v < 0.0 || v.fract() != 0.0)
            || p[0] >= 8.0
            || p[1..5].iter().any(|v| *v >= 32.0)
            || p[5] * 1_000_000_000.0 < 1.0
            || p[5] * 1_000_000_000.0 >= u64::MAX as f64
        {
            return 0;
        }
        return (&mut *device).configure_nutrunner(nutrunner::NutrunnerConfig {
            sensor_slot: p[0] as u8,
            start_channel: p[1] as usize,
            direction_channel: p[2] as usize,
            program_channel: p[3] as usize,
            vacuum_channel: p[4] as usize,
            maximum_age_ns: (p[5] * 1_000_000_000.0) as u64,
        }) as i32;
    }
    if kind == 2 || kind == 4 {
        let Some(device) = device.as_mut() else {
            return 0;
        };
        let p = std::slice::from_raw_parts(parameters, count);
        return if kind == 2 { device.configure_heaters(p) } else { device.configure_heater_outputs(p) } as i32;
    }
    if kind != 1 || count != 7 {
        return 0;
    }
    let p = std::slice::from_raw_parts(parameters, count);
    if p.iter().any(|v| !v.is_finite())
        || p[..4].iter().any(|v| *v < 0.0 || v.fract() != 0.0)
        || p[0] >= 8.0
        || p[1..4].iter().any(|v| *v >= 32.0)
    {
        return 0;
    }
    {
        let Some(device) = device.as_mut() else {
            return 0;
        };
        device.configure_welder(welder::WelderConfig {
            sensor_slot: p[0] as u8,
            arc_channel: p[1] as usize,
            wire_channel: p[2] as usize,
            voltage_channel: p[3] as usize,
            ignition_seconds: p[4],
            no_arc_seconds: p[5],
            efficiency: p[6] as f32,
        }) as i32
    }
}
/// # Safety
/// `device` must be null or a live pointer from `rkd_virtual_create`.
#[no_mangle]
pub unsafe extern "C" fn rkd_virtual_set_peripheral_input(
    device: *mut VirtualDevice,
    kind: u32,
    input: u32,
    value: f64,
) -> i32 {
    let Some(device) = device.as_mut() else {
        return 0;
    };
    device.set_peripheral_input(kind, input, value) as i32
}

/// Install the simulated physical pose before opening the deployment session.
///
/// # Safety
/// `device` must be null or a live pointer from `rkd_virtual_create`; `positions` must be valid for reads of `count` elements.
#[no_mangle]
pub unsafe extern "C" fn rkd_virtual_initialize_positions(
    device: *mut VirtualDevice,
    positions: *const f64,
    count: usize,
) -> i32 {
    let Some(device) = device.as_mut() else {
        return 0;
    };
    if positions.is_null()
        || count != device.count
        || device.core.is_some()
        || device.session != 0
        || device.host_ns != 0
    {
        return 0;
    }
    device.board.initialize_positions(std::slice::from_raw_parts(positions, count)) as i32
}

/// The motors' step counts at power-on (where the machine stands), before the deployment session opens.
///
/// # Safety
/// `device` must be null or a live pointer from `rkd_virtual_create`.
#[no_mangle]
pub unsafe extern "C" fn rkd_virtual_power_on_at(device: *mut VirtualDevice, actuator: u32, steps: i64) -> i32 {
    let Some(device) = device.as_mut() else {
        return 0;
    };
    if device.core.is_some() || actuator as usize >= device.count {
        return 0;
    }
    device.board.power_on_at(actuator as usize, steps) as i32
}

/// Install physical switch geometry before opening the deployment session.
///
/// # Safety
/// `device` must be null or a live pointer from `rkd_virtual_create`.
#[no_mangle]
pub unsafe extern "C" fn rkd_virtual_configure_switch(
    device: *mut VirtualDevice,
    channel: u32,
    actuator: u32,
    threshold_steps: i64,
    active_above: u8,
    active_high: u8,
) -> i32 {
    let Some(device) = device.as_mut() else {
        return 0;
    };
    if device.core.is_some() || device.profile != 1 || active_above > 1 || active_high > 1 {
        return 0;
    }
    device.board.configure_switch(
        channel as usize,
        VirtualSwitch {
            actuator: actuator as usize,
            threshold_steps,
            active_above: active_above != 0,
            active_high: active_high != 0,
        },
    ) as i32
}

/// # Safety
/// `device` must be null or a live pointer from `rkd_virtual_create`.
#[no_mangle]
pub unsafe extern "C" fn rkd_virtual_acknowledge_emergency_stop(device: *mut VirtualDevice) -> i32 {
    device.as_mut().map_or(0, |d| d.acknowledge_emergency_stop() as i32)
}

/// # Safety
/// `device` must be null or a live pointer from `rkd_virtual_create`, called at most once per instance.
#[no_mangle]
pub unsafe extern "C" fn rkd_virtual_destroy(device: *mut VirtualDevice) {
    if !device.is_null() {
        drop(Box::from_raw(device));
    }
}

/// # Safety
/// `device` must be null or a live pointer from `rkd_virtual_create`.
#[no_mangle]
pub unsafe extern "C" fn rkd_virtual_step(device: *mut VirtualDevice, host_ns: u64) -> i32 {
    if let Some(device) = device.as_mut() {
        device.advance(host_ns) as i32
    } else {
        0
    }
}

/// # Safety
/// `device` must be null or a live pointer from `rkd_virtual_create`.
#[no_mangle]
pub unsafe extern "C" fn rkd_virtual_miss_next_steps(device: *mut VirtualDevice, actuator: u32, count: u32) -> i32 {
    device.as_mut().is_some_and(|v| v.board.miss_next_steps(actuator as usize, count)) as i32
}

/// # Safety
/// `device` must be null or a live pointer from `rkd_virtual_create`; `bytes` must be valid for reads of `length` bytes.
#[no_mangle]
pub unsafe extern "C" fn rkd_virtual_link_host_to_device(
    device: *mut VirtualDevice,
    bytes: *const u8,
    length: usize,
) -> i32 {
    if let (Some(device), false) = (device.as_mut(), bytes.is_null()) {
        device.feed(std::slice::from_raw_parts(bytes, length)) as i32
    } else {
        0
    }
}

/// # Safety
/// `device` must be null or a live pointer from `rkd_virtual_create`; `bytes` must be valid for writes of `capacity` bytes.
#[no_mangle]
pub unsafe extern "C" fn rkd_virtual_link_device_to_host(
    device: *mut VirtualDevice,
    bytes: *mut u8,
    capacity: usize,
) -> usize {
    if let (Some(device), false) = (device.as_mut(), bytes.is_null()) {
        let Some(frame) = device.outbox.front() else {
            return 0;
        };
        if capacity < frame.len() {
            return 0;
        }
        std::ptr::copy_nonoverlapping(frame.as_ptr(), bytes, frame.len());
        let len = frame.len();
        device.outbox.pop_front();
        len
    } else {
        0
    }
}

/// # Safety
/// `device` must be null or a live pointer from `rkd_virtual_create`; `positions` must be valid for writes of `capacity` elements.
#[no_mangle]
pub unsafe extern "C" fn rkd_virtual_actuator_positions(
    device: *const VirtualDevice,
    positions: *mut f64,
    capacity: usize,
) -> usize {
    if let (Some(device), false) = (device.as_ref(), positions.is_null()) {
        if capacity < device.count {
            return 0;
        }
        let values = device.board.actuator_positions();
        let targets = device.board.position_targets();
        if device.profile == 2 {
            for (i, value) in targets.iter().enumerate().take(device.count) {
                *positions.add(i) = *value;
            }
            return device.count;
        }
        std::ptr::copy_nonoverlapping(values.as_ptr(), positions, device.count);
        device.count
    } else {
        0
    }
}

/// Read-only simulation instrumentation; does not step or alter the core.
///
/// # Safety
/// `device` must be null or a live pointer from `rkd_virtual_create`; `revision` must be null or valid for writes.
#[no_mangle]
pub unsafe extern "C" fn rkd_virtual_control_revision(device: *const VirtualDevice, revision: *mut u64) -> i32 {
    let Some(core) = device.as_ref().and_then(|d| d.core.as_ref()) else {
        return 0;
    };
    let Some(revision) = revision.as_mut() else {
        return 0;
    };
    *revision = core.control_revision();
    1
}

/// Read-only simulation instrumentation; does not step or alter the core.
///
/// # Safety
/// `device` must be null or a live pointer from `rkd_virtual_create`; `values` must be valid for writes of `capacity` elements.
#[no_mangle]
pub unsafe extern "C" fn rkd_virtual_clock_rate(
    device: *const VirtualDevice,
    values: *mut f64,
    capacity: usize,
) -> i32 {
    let Some(device) = device.as_ref() else {
        return 0;
    };
    if values.is_null() || capacity < 4 {
        return 0;
    }
    let Some(jet) = device.core.as_ref().and_then(|core| core.clock_rate_jet()) else {
        return 0;
    };
    for (index, value) in [jet.rate, jet.first, jet.second, jet.third].into_iter().enumerate() {
        *values.add(index) = value;
    }
    1
}

/// # Safety
/// `device` must be null or a live pointer from `rkd_virtual_create`; `values` must be valid for writes of `capacity` elements.
#[no_mangle]
pub unsafe extern "C" fn rkd_virtual_channel_values(
    device: *const VirtualDevice,
    values: *mut f32,
    capacity: usize,
) -> usize {
    if let (Some(device), false) = (device.as_ref(), values.is_null()) {
        if capacity < CHANNELS {
            return 0;
        }
        for i in 0..CHANNELS {
            *values.add(i) = match device.channel_kind[i] {
                1 => device.board.digital(i).unwrap_or(false) as u8 as f32,
                2 => device.board.analog(i).unwrap_or(0.0),
                3 => device.board.process_argument(i).unwrap_or(0.0),
                _ => 0.0,
            };
        }
        CHANNELS
    } else {
        0
    }
}

#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct StepRecord {
    pub ticks: u64,
    pub actuator: u32,
    pub forward: u8,
    pub reserved: [u8; 3],
}

#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct EventRecord {
    pub plan_id: u64,
    pub scheduled_path_ticks: u64,
    pub applied_path_ticks: u64,
    pub device_ticks: u64,
    pub channel: u32,
    pub kind: u8,
    pub digital: u8,
    pub reserved: [u8; 2],
}

/// # Safety
/// `device` must be null or a live pointer from `rkd_virtual_create`; `records` must be valid for writes of `capacity` elements.
#[no_mangle]
pub unsafe extern "C" fn rkd_virtual_event_log(
    device: *const VirtualDevice,
    records: *mut EventRecord,
    capacity: usize,
) -> usize {
    let Some(events) = device.as_ref().and_then(|v| v.events.as_ref()) else {
        return 0;
    };
    let rows = events.records();
    if records.is_null() || capacity < rows.len() {
        return rows.len();
    }
    for (i, row) in rows.iter().flatten().enumerate() {
        *records.add(i) = EventRecord {
            plan_id: row.plan_id,
            scheduled_path_ticks: row.scheduled_path_ticks,
            applied_path_ticks: row.applied_path_ticks,
            device_ticks: row.device_ticks,
            channel: row.channel as u32,
            kind: row.kind,
            digital: row.digital,
            reserved: [0; 2],
        };
    }
    rows.len()
}

/// # Safety
/// `device` must be null or a live pointer from `rkd_virtual_create`; `records` must be valid for writes of `capacity` elements.
#[no_mangle]
pub unsafe extern "C" fn rkd_virtual_step_log(
    device: *const VirtualDevice,
    records: *mut StepRecord,
    capacity: usize,
) -> usize {
    let Some(device) = device.as_ref() else {
        return 0;
    };
    let count = device.board.step_records().iter().filter(|row| matches!(row.output, Output::Step(_, _))).count();
    if records.is_null() || capacity < count {
        return count;
    }
    let mut index = 0;
    for row in device.board.step_records() {
        if let Output::Step(actuator, forward) = row.output {
            *records.add(index) =
                StepRecord { ticks: row.ticks, actuator: actuator as u32, forward: forward as u8, reserved: [0; 3] };
            index += 1;
        }
    }
    count
}
