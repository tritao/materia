//! C ABI over `pendant-core`, for the simulator. The header is include/pendant_virtual.h.

mod controller;

use controller::Controller;
use pendant_core::screen::{HEIGHT, WIDTH};
use pendant_core::{DisplayPower, Inputs, PendantCore};
use std::slice;
use std::sync::Mutex;

pub const PIXELS: usize = WIDTH * HEIGHT;

pub struct PendantVirtual {
    core: PendantCore,
    frame: [u8; 8],
    controller: Option<Controller>,
    /// The controls and the time of the last tick: what the pendant held while the simulator was not looking.
    last: Option<(u32, Inputs)>,
}

/// A simulator that ticks once per rendered frame stops the pendant's heartbeat whenever nothing is redrawn, and the controller
/// would end the lease (and want the keys released). So the time between ticks is simulated at the heartbeat's period with the
/// controls as they were, up to this much.
const CATCH_UP_MS: u32 = 5_000;

impl PendantVirtual {
    /// Runs one tick, first replaying the heartbeats the pendant would have sent since the last one with the controls it held.
    fn tick(&mut self, now_ms: u32, inputs: &Inputs) -> Option<[u8; 8]> {
        if let Some((from, held)) = self.last {
            let gap = now_ms.wrapping_sub(from);
            if gap as i32 > PendantCore::STATE_PERIOD_MS as i32 {
                let mut at = from.wrapping_add(PendantCore::STATE_PERIOD_MS);
                if gap > CATCH_UP_MS {
                    at = now_ms.wrapping_sub(CATCH_UP_MS);
                }
                while now_ms.wrapping_sub(at) as i32 > 0 && now_ms.wrapping_sub(at) >= PendantCore::STATE_PERIOD_MS {
                    let heartbeat = self.core.tick(at, &held);
                    if let Some(controller) = self.controller.as_mut() {
                        controller.step(at, heartbeat, &mut self.core);
                    }
                    at = at.wrapping_add(PendantCore::STATE_PERIOD_MS);
                }
            }
        }
        self.last = Some((now_ms, *inputs));
        let heartbeat = self.core.tick(now_ms, inputs);
        if let Some(payload) = heartbeat {
            self.frame = payload;
        }
        if let Some(controller) = self.controller.as_mut() {
            controller.step(now_ms, heartbeat, &mut self.core);
        }
        heartbeat
    }

    fn pixels(&self, now_ms: u32, out: &mut [u8]) {
        if self.core.display_power(now_ms) == DisplayPower::Off {
            out.fill(0);
            return;
        }
        let frame = self.core.screen(now_ms).render();
        for y in 0..HEIGHT {
            for x in 0..WIDTH {
                out[y * WIDTH + x] = if frame.pixel(x, y) { 255 } else { 0 };
            }
        }
    }
}

const OK: i32 = 0;
const ERROR_HANDLE: i32 = -1;
const ERROR_ARGUMENT: i32 = -2;
const ERROR_FRAME: i32 = -3;

#[repr(C)]
#[derive(Clone, Copy)]
pub struct Handle {
    id: u32,
}

/// Live pendants by handle id minus one; a destroyed slot stays empty so a stale handle is refused, not reused.
static PENDANTS: Mutex<Vec<Option<PendantVirtual>>> = Mutex::new(Vec::new());

fn with<R>(handle: Handle, f: impl FnOnce(&mut PendantVirtual) -> R) -> Result<R, i32> {
    let mut pendants = PENDANTS.lock().map_err(|_| ERROR_HANDLE)?;
    let slot = (handle.id as usize).checked_sub(1).and_then(|i| pendants.get_mut(i)).and_then(|p| p.as_mut());
    slot.map(f).ok_or(ERROR_HANDLE)
}

fn code(result: Result<i32, i32>) -> i32 {
    result.unwrap_or_else(|e| e)
}

/// # Safety
/// `out_pendant` is writable.
#[no_mangle]
pub unsafe extern "C" fn pendant_virtual_create(now_ms: u32, out_pendant: *mut Handle) -> i32 {
    if out_pendant.is_null() {
        return ERROR_ARGUMENT;
    }
    let Ok(mut pendants) = PENDANTS.lock() else { return ERROR_HANDLE };
    pendants.push(Some(PendantVirtual {
        core: PendantCore::new(now_ms).without_debounce(),
        frame: [0; 8],
        controller: None,
        last: None,
    }));
    *out_pendant = Handle { id: pendants.len() as u32 };
    OK
}

#[no_mangle]
pub extern "C" fn pendant_virtual_destroy(pendant: Handle) {
    if let Ok(mut pendants) = PENDANTS.lock() {
        if let Some(slot) = (pendant.id as usize).checked_sub(1).and_then(|i| pendants.get_mut(i)) {
            *slot = None;
        }
    }
}

#[no_mangle]
pub extern "C" fn pendant_virtual_tick(
    pendant: Handle,
    now_ms: u32,
    wheel_counts: u16,
    position: u8,
    step: u8,
    keys: u8,
    wheel_enable: u8,
    chain_closed: u8,
) -> i32 {
    let inputs =
        Inputs { wheel_counts, position, step, keys, wheel_enable: wheel_enable != 0, chain_closed: chain_closed != 0 };
    code(with(pendant, |p| p.tick(now_ms, &inputs).is_some() as i32))
}

/// Splits length-prefixed records (one length byte, then that many bytes), as the Haxe side packs them.
fn records(blob: &[u8]) -> Option<Vec<Vec<u8>>> {
    let mut out = Vec::new();
    let mut at = 0;
    while at < blob.len() {
        let len = blob[at] as usize;
        let record = blob.get(at + 1..at + 1 + len)?;
        out.push(record.to_vec());
        at += 1 + len;
    }
    Some(out)
}

/// # Safety
/// Each pointer is null with its length zero, or points at that many readable bytes.
#[no_mangle]
pub unsafe extern "C" fn pendant_virtual_attach_controller(
    pendant: Handle,
    now_ms: u32,
    profile: *const u8,
    profile_length: u32,
    reasons: *const u8,
    reasons_length: u32,
    labels: *const u8,
    labels_length: u32,
) -> i32 {
    fn bytes<'a>(p: *const u8, n: u32) -> Option<&'a [u8]> {
        if n == 0 {
            Some(&[])
        } else if p.is_null() {
            None
        } else {
            Some(unsafe { slice::from_raw_parts(p, n as usize) })
        }
    }
    let (Some(profile), Some(reasons), Some(labels)) =
        (bytes(profile, profile_length), bytes(reasons, reasons_length), bytes(labels, labels_length))
    else {
        return ERROR_ARGUMENT;
    };
    let (Some(reasons), Some(labels)) = (records(reasons), records(labels)) else { return ERROR_ARGUMENT };
    code(with(pendant, |p| match Controller::new(now_ms, profile, &reasons, &labels) {
        Ok(controller) => {
            p.controller = Some(controller);
            OK
        }
        Err(()) => ERROR_ARGUMENT,
    }))
}

/// Sets the condition mask the controller judges jogs with (bit meanings are the profile's conditions).
#[no_mangle]
pub extern "C" fn pendant_virtual_set_conditions(pendant: Handle, conditions: u32) -> i32 {
    code(with(pendant, |p| match p.controller.as_mut() {
        Some(controller) => {
            controller.active = conditions;
            OK
        }
        None => ERROR_ARGUMENT,
    }))
}

/// The oldest jog the controller forwarded and the host has not taken: the profile's axis index and the distance in thousandths of
/// a unit. With none pending `*out_axis` is 255 and `*out_distance` 0.
///
/// # Safety
/// `out_axis` and `out_distance` are writable.
#[no_mangle]
pub unsafe extern "C" fn pendant_virtual_take_jog(pendant: Handle, out_axis: *mut u8, out_distance: *mut i32) -> i32 {
    if out_axis.is_null() || out_distance.is_null() {
        return ERROR_ARGUMENT;
    }
    code(with(pendant, |p| match p.controller.as_mut() {
        Some(controller) => {
            let (axis, distance) = controller.take_jog().unwrap_or((255, 0));
            *out_axis = axis;
            *out_distance = distance;
            OK
        }
        None => ERROR_ARGUMENT,
    }))
}

/// Copies `bytes` out when `*inout_size` has room; otherwise reports the size needed.
///
/// # Safety
/// `out` has `*inout_size` writable bytes, or is null with `*inout_size` zero.
unsafe fn write_out(bytes: &[u8], out: *mut u8, inout_size: *mut u32) -> i32 {
    if inout_size.is_null() {
        return ERROR_ARGUMENT;
    }
    if out.is_null() || (*inout_size as usize) < bytes.len() {
        *inout_size = bytes.len() as u32;
        return OK;
    }
    slice::from_raw_parts_mut(out, bytes.len()).copy_from_slice(bytes);
    *inout_size = bytes.len() as u32;
    OK
}

/// # Safety
/// `frame` has `*inout_frame_size` writable bytes, or is null with it zero.
#[no_mangle]
pub unsafe extern "C" fn pendant_virtual_frame(pendant: Handle, frame: *mut u8, inout_frame_size: *mut u32) -> i32 {
    code(with(pendant, |p| write_out(&p.frame, frame, inout_frame_size)))
}

/// # Safety
/// `bytes` points at `length` readable bytes.
#[no_mangle]
pub unsafe extern "C" fn pendant_virtual_on_frame(
    pendant: Handle,
    now_ms: u32,
    id: u32,
    bytes: *const u8,
    length: u32,
) -> i32 {
    if bytes.is_null() && length != 0 {
        return ERROR_ARGUMENT;
    }
    let payload = if length == 0 { &[][..] } else { slice::from_raw_parts(bytes, length as usize) };
    code(with(pendant, |p| match p.core.on_frame(now_ms, id, payload) {
        Ok(()) => OK,
        Err(_) => ERROR_FRAME,
    }))
}

/// # Safety
/// `out_leds` is writable.
#[no_mangle]
pub unsafe extern "C" fn pendant_virtual_leds(pendant: Handle, now_ms: u32, out_leds: *mut u8) -> i32 {
    if out_leds.is_null() {
        return ERROR_ARGUMENT;
    }
    code(with(pendant, |p| {
        *out_leds = p.core.leds(now_ms);
        OK
    }))
}

/// # Safety
/// `out_power` is writable.
#[no_mangle]
pub unsafe extern "C" fn pendant_virtual_display_power(pendant: Handle, now_ms: u32, out_power: *mut u8) -> i32 {
    if out_power.is_null() {
        return ERROR_ARGUMENT;
    }
    code(with(pendant, |p| {
        *out_power = match p.core.display_power(now_ms) {
            DisplayPower::On => 0,
            DisplayPower::Dim => 1,
            DisplayPower::Off => 2,
        };
        OK
    }))
}

/// # Safety
/// `pixels` has `*inout_pixels_size` writable bytes, or is null with it zero.
#[no_mangle]
pub unsafe extern "C" fn pendant_virtual_pixels(
    pendant: Handle,
    now_ms: u32,
    pixels: *mut u8,
    inout_pixels_size: *mut u32,
) -> i32 {
    code(with(pendant, |p| {
        let mut frame = vec![0u8; PIXELS];
        p.pixels(now_ms, &mut frame);
        write_out(&frame, pixels, inout_pixels_size)
    }))
}

/// # Safety
/// `out_checksum` is writable.
#[no_mangle]
pub unsafe extern "C" fn pendant_virtual_checksum(pendant: Handle, now_ms: u32, out_checksum: *mut u32) -> i32 {
    if out_checksum.is_null() {
        return ERROR_ARGUMENT;
    }
    code(with(pendant, |p| {
        *out_checksum = p.core.screen(now_ms).render().checksum();
        OK
    }))
}

#[cfg(test)]
mod tests {
    use super::*;
    use operator_link::{CONFIG_ID, OUTPUT_ID};

    fn create() -> Handle {
        let mut h = Handle { id: 0 };
        assert_eq!(unsafe { pendant_virtual_create(0, &mut h) }, OK);
        h
    }

    fn pixels(h: Handle, now: u32) -> Vec<u8> {
        let mut px = vec![0u8; PIXELS];
        let mut size = PIXELS as u32;
        assert_eq!(unsafe { pendant_virtual_pixels(h, now, px.as_mut_ptr(), &mut size) }, OK);
        assert_eq!(size as usize, PIXELS);
        px
    }

    #[test]
    fn pixels_follow_the_core_and_blank_when_idle() {
        let p = create();
        let mut small = 10u32;
        let mut one = [0u8; 10];
        assert_eq!(unsafe { pendant_virtual_pixels(p, 0, one.as_mut_ptr(), &mut small) }, OK);
        assert_eq!(small as usize, PIXELS, "too little capacity reports the size needed");
        assert!(pixels(p, 0).contains(&255), "NO LINK is drawn");
        let mut power = 9u8;
        unsafe { pendant_virtual_display_power(p, 0, &mut power) };
        assert_eq!(power, 0);
        assert!(pixels(p, 70_000).iter().all(|&b| b == 0), "blanked after a minute idle");
        unsafe { pendant_virtual_display_power(p, 70_000, &mut power) };
        assert_eq!(power, 2);
        pendant_virtual_destroy(p);
    }

    #[test]
    fn ticks_emit_a_frame_every_ten_ms_and_bad_frames_are_refused() {
        let p = create();
        let mut frame = [0u8; 8];
        let mut size = 8u32;
        unsafe {
            assert_eq!(pendant_virtual_tick(p, 10, 0, 3, 1, 0, 1, 1), 1);
            assert_eq!(pendant_virtual_frame(p, frame.as_mut_ptr(), &mut size), OK);
            assert_eq!(size, 8);
            assert!(frame.iter().any(|&b| b != 0), "position 3 is in the frame");
            assert_eq!(pendant_virtual_tick(p, 11, 0, 3, 1, 0, 1, 1), 0);
            assert_eq!(pendant_virtual_on_frame(p, 12, OUTPUT_ID, [1u8].as_ptr(), 1), ERROR_FRAME);
            assert_eq!(pendant_virtual_on_frame(p, 12, CONFIG_ID, [].as_ptr(), 0), ERROR_FRAME);
            let mut leds = 7u8;
            assert_eq!(pendant_virtual_leds(p, 12, &mut leds), OK);
            assert_eq!(leds, 0);
        }
        pendant_virtual_destroy(p);
    }

    #[test]
    fn a_destroyed_handle_is_refused() {
        let p = create();
        pendant_virtual_destroy(p);
        let mut leds = 0u8;
        assert_eq!(unsafe { pendant_virtual_leds(p, 0, &mut leds) }, ERROR_HANDLE);
        assert_eq!(unsafe { pendant_virtual_leds(Handle { id: 0 }, 0, &mut leds) }, ERROR_HANDLE);
    }

    const VECTORS: &str = include_str!("../../operator_link/vectors/profiles.txt");

    fn unhex(s: &str) -> Vec<u8> {
        (0..s.len() / 2).map(|i| u8::from_str_radix(&s[i * 2..i * 2 + 2], 16).unwrap()).collect()
    }

    /// The profile record and the length-prefixed reason and label blobs of a named vector.
    fn vector(name: &str) -> (Vec<u8>, Vec<u8>, Vec<u8>) {
        let line = VECTORS.lines().find(|l| l.starts_with(name)).unwrap();
        let f: Vec<&str> = line.split(' ').collect();
        let pack = |field: &str| -> Vec<u8> {
            if field == "-" {
                return vec![];
            }
            field
                .split(';')
                .flat_map(|h| {
                    let r = unhex(h);
                    let mut v = vec![r.len() as u8];
                    v.extend(r);
                    v
                })
                .collect()
        };
        (unhex(f[2]), pack(f[3]), pack(f[4]))
    }

    #[test]
    fn an_attached_controller_gives_the_pendant_its_labels_and_leds() {
        let (profile, reasons, labels) = vector("hobber");
        let p = create();
        let before = {
            let mut sum = 0u32;
            unsafe { pendant_virtual_checksum(p, 0, &mut sum) };
            sum
        };
        unsafe {
            assert_eq!(
                pendant_virtual_attach_controller(
                    p,
                    0,
                    profile.as_ptr(),
                    profile.len() as u32,
                    reasons.as_ptr(),
                    reasons.len() as u32,
                    labels.as_ptr(),
                    labels.len() as u32
                ),
                OK
            );
            assert_eq!(pendant_virtual_set_conditions(p, 0), OK);
        }
        // Two seconds at a 16 ms editor frame: the link comes up and every label has arrived.
        let mut now = 0u32;
        while now < 2_000 {
            pendant_virtual_tick(p, now, 0, 5, 0, 0, 1, 1);
            now += 16;
        }
        let mut after = 0u32;
        unsafe { pendant_virtual_checksum(p, now, &mut after) };
        assert_ne!(before, after, "the screen changed once the controller answered");
        let (mut axis, mut jog) = (0u8, 9i32);
        assert_eq!(unsafe { pendant_virtual_take_jog(p, &mut axis, &mut jog) }, OK);
        assert_eq!((axis, jog), (255, 0));
        pendant_virtual_destroy(p);
    }

    #[test]
    fn a_wheel_turn_with_an_axis_selected_is_a_jog_of_that_axis() {
        let (profile, reasons, labels) = vector("hobber");
        let p = create();
        unsafe {
            assert_eq!(
                pendant_virtual_attach_controller(
                    p,
                    0,
                    profile.as_ptr(),
                    profile.len() as u32,
                    reasons.as_ptr(),
                    reasons.len() as u32,
                    labels.as_ptr(),
                    labels.len() as u32
                ),
                OK
            );
        }
        // The hobber's pendant position 1 is X, the third axis of its profile; step 2 is x100 (0.1 per count); 4 counts turn.
        let (mut now, mut counts) = (0u32, 0u16);
        while now < 2_000 {
            pendant_virtual_tick(p, now, counts, 1, 2, 0, 1, 1);
            now += 10;
        }
        for _ in 0..4 {
            counts = counts.wrapping_add(1);
            pendant_virtual_tick(p, now, counts, 1, 2, 0, 1, 1);
            now += 10;
        }
        for _ in 0..30 {
            pendant_virtual_tick(p, now, counts, 1, 2, 0, 1, 1);
            now += 10;
        }
        let (mut axis, mut jog) = (0u8, 0i32);
        assert_eq!(unsafe { pendant_virtual_take_jog(p, &mut axis, &mut jog) }, OK);
        assert_eq!((axis, jog), (2, 400), "X, four counts at 0.1: 0.4 mm in thousandths");
        assert_eq!(unsafe { pendant_virtual_take_jog(p, &mut axis, &mut jog) }, OK);
        assert_eq!((axis, jog), (255, 0), "nothing else is pending");
        pendant_virtual_destroy(p);
    }

    #[test]
    fn a_bad_profile_is_refused() {
        let p = create();
        let junk = [1u8, 2, 3];
        assert_eq!(
            unsafe { pendant_virtual_attach_controller(p, 0, junk.as_ptr(), 3, [].as_ptr(), 0, [].as_ptr(), 0) },
            ERROR_ARGUMENT
        );
        let (mut axis, mut jog) = (0u8, 0i32);
        assert_eq!(unsafe { pendant_virtual_take_jog(p, &mut axis, &mut jog) }, ERROR_ARGUMENT);
        pendant_virtual_destroy(p);
    }

    #[test]
    fn a_control_shows_on_the_screen_in_the_same_tick() {
        let (profile, reasons, labels) = vector("hobber");
        let p = create();
        unsafe {
            pendant_virtual_attach_controller(
                p,
                0,
                profile.as_ptr(),
                profile.len() as u32,
                reasons.as_ptr(),
                reasons.len() as u32,
                labels.as_ptr(),
                labels.len() as u32,
            );
        }
        let mut now = 0u32;
        while now < 2_000 {
            pendant_virtual_tick(p, now, 0, 0, 0, 0, 1, 1);
            now += 16;
        }
        let sum = |now| {
            let mut sum = 0u32;
            unsafe { pendant_virtual_checksum(p, now, &mut sum) };
            sum
        };
        let before = sum(now);
        // The simulated switches do not bounce, so there is no settling time before a change counts.
        pendant_virtual_tick(p, now, 0, 3, 0, 0, 1, 1);
        assert_ne!(sum(now), before);
        pendant_virtual_destroy(p);
    }

    #[test]
    fn a_gap_between_ticks_does_not_lose_the_lease() {
        let (profile, reasons, labels) = vector("hobber");
        let p = create();
        unsafe {
            pendant_virtual_attach_controller(
                p,
                0,
                profile.as_ptr(),
                profile.len() as u32,
                reasons.as_ptr(),
                reasons.len() as u32,
                labels.as_ptr(),
                labels.len() as u32,
            );
        }
        let sum = |now| {
            let mut sum = 0u32;
            unsafe { pendant_virtual_checksum(p, now, &mut sum) };
            sum
        };
        // An axis selected and the wheel enabled, held for four seconds of editor frames.
        let mut now = 0u32;
        while now < 4_000 {
            pendant_virtual_tick(p, now, 0, 5, 0, 0, 1, 1);
            now += 16;
        }
        let steady = sum(now);
        // The editor then draws nothing for three seconds: the pendant kept sending its heartbeat meanwhile.
        now += 3_000;
        pendant_virtual_tick(p, now, 0, 5, 0, 0, 1, 1);
        assert_eq!(sum(now), steady, "no LEASE LOST");
        pendant_virtual_destroy(p);
    }
}
