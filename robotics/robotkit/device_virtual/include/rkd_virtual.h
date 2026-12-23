#ifndef RKD_VIRTUAL_H
#define RKD_VIRTUAL_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct rkd_virtual_device rkd_virtual_device;
typedef struct rkd_virtual_step_record {
    uint64_t ticks;
    uint32_t actuator;
    uint8_t forward;
    uint8_t reserved[3];
} rkd_virtual_step_record;
typedef struct rkd_virtual_event_record {
    uint64_t plan_id;
    uint64_t scheduled_path_ticks;
    uint64_t applied_path_ticks;
    uint64_t device_ticks;
    uint32_t channel;
    uint8_t kind;
    uint8_t digital;
    uint8_t reserved[2];
} rkd_virtual_event_record;

/* host_ns is the deterministic owner clock; the board applies offset and drift. */
rkd_virtual_device *rkd_virtual_create(uint64_t tick_hz, uint32_t step_tick_hz,
    uint64_t offset_ticks, int32_t drift_ppm, uint32_t actuator_count,
    const double *steps_per_unit, const uint8_t *controller, uint8_t profile);
/* Physical simulation setup only, before the deployment session or clock starts.
   Quantizes positions to step counters without motion or synthetic switch edges. */
int32_t rkd_virtual_initialize_positions(rkd_virtual_device *device,
    const double *positions, size_t count);
/* Board-owned profiles supplied before opening the session: 1 welding,
   2 temperature heaters, 3 nutrunner, 4 heaters with explicit output kinds/full scales. */
int32_t rkd_virtual_configure_peripheral(rkd_virtual_device *device, uint32_t kind,
    const double *parameters, size_t count);
/* Explicit peripheral kind uses the same IDs as configure_peripheral: 1 welder, 2/4 heaters, 3 nutrunner.
 * Input indices belong to that kind; unknown/unconfigured kinds and invalid values fail. */
int32_t rkd_virtual_set_peripheral_input(rkd_virtual_device *device, uint32_t kind, uint32_t input, double value);
/** Configure a physical switch before session setup; returns zero for invalid/minimal devices. */
int32_t rkd_virtual_configure_switch(rkd_virtual_device *device, uint32_t channel,
    uint32_t actuator, int64_t threshold_steps, uint8_t active_above, uint8_t active_high);

/** The motors' step counts at power-on (where the machine stands), before the session opens; zero by default. */
int32_t rkd_virtual_power_on_at(rkd_virtual_device *device, uint32_t actuator, int64_t steps);

void rkd_virtual_destroy(rkd_virtual_device *device);
int32_t rkd_virtual_step(rkd_virtual_device *device, uint64_t host_ns);
int32_t rkd_virtual_link_host_to_device(rkd_virtual_device *device,
    const uint8_t *bytes, size_t length);
size_t rkd_virtual_link_device_to_host(rkd_virtual_device *device,
    uint8_t *bytes, size_t capacity);
size_t rkd_virtual_actuator_positions(const rkd_virtual_device *device,
    double *positions, size_t capacity);
/* Simulation instrumentation, like actuator_positions: read the actual board
 * filter jet [rate, first, second, third], without UART/status delay. This does
 * not advance the board or substitute for production source-clock feedback.
 * Returns one iff a published clock exists and capacity is at least four. */
int32_t rkd_virtual_clock_rate(const rkd_virtual_device *device,
    double *jet, size_t capacity);
/* Read the core's command revision even before its first clock publication.
 * Returns one for an initialized session; never steps or changes the core. */
int32_t rkd_virtual_control_revision(const rkd_virtual_device *device,
    uint64_t *revision);
size_t rkd_virtual_channel_values(const rkd_virtual_device *device,
    float *values, size_t capacity);
size_t rkd_virtual_step_log(const rkd_virtual_device *device,
    rkd_virtual_step_record *records, size_t capacity);
size_t rkd_virtual_event_log(const rkd_virtual_device *device,
    rkd_virtual_event_record *records, size_t capacity);
int32_t rkd_virtual_miss_next_steps(rkd_virtual_device *device,
    uint32_t actuator, uint32_t count);
/** Local simulated operator reset; no wire command and no position/queue replay. */
int32_t rkd_virtual_acknowledge_emergency_stop(rkd_virtual_device *device);

#ifdef __cplusplus
}
#endif
#endif
