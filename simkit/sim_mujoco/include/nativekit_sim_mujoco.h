#ifndef NATIVEKIT_SIM_MUJOCO_H
#define NATIVEKIT_SIM_MUJOCO_H

#include "nativekit_sim.h"
#include "nativekit_sim_session.h"

#if defined(_WIN32)
#if defined(NKSIMMUJOCO_STATIC)
#define NKSIMMUJOCO_API
#elif defined(NKSIMMUJOCO_BUILDING_LIBRARY)
#define NKSIMMUJOCO_API __declspec(dllexport)
#else
#define NKSIMMUJOCO_API __declspec(dllimport)
#endif
#define NKSIMMUJOCO_CALL __cdecl
#else
#define NKSIMMUJOCO_API __attribute__((visibility("default")))
#define NKSIMMUJOCO_CALL
#endif

#ifdef __cplusplus
extern "C" {
#endif

/** Creates a Sim world whose internal backend is MuJoCo. */
NKSIMMUJOCO_API nksim_result NKSIMMUJOCO_CALL nksim_mujoco_world_create(
    const nksim_world_desc *desc, nksim_world *out_world NK_OUT NK_OWNED);
/** Diagnostic count of fallback geom-distance calls since process start. */
NKSIMMUJOCO_API uint64_t NKSIMMUJOCO_CALL nksim_mujoco_distance_call_count(void);
/** Velocity-mode response rate in inverse seconds, before force limits and contacts. */
NKSIMMUJOCO_API double NKSIMMUJOCO_CALL nksim_mujoco_velocity_response_rate(void);

/** Read-only diagnostics of the current model and its most recent constraint evaluation.
 * Reading does not evaluate physics or apply pending commands. Counts can change
 * after a step, topology edit or another operation that evaluates constraints.
 */
typedef struct nksim_mujoco_actuator_stats {
    uint32_t struct_size NK_STRUCT_SIZE;
    uint32_t actuator_count;
    uint32_t bounded_servo_rows;
    uint32_t bounded_servo_compiled;
} nksim_mujoco_actuator_stats;

NKSIMMUJOCO_API nksim_result NKSIMMUJOCO_CALL nksim_mujoco_world_get_actuator_stats(
    nksim_world world, nksim_mujoco_actuator_stats *out_stats NK_INOUT);
/** Immutable published diagnostics; safe to read on any thread while the snapshot is alive. */
NKSIMMUJOCO_API nksim_result NKSIMMUJOCO_CALL nksim_mujoco_snapshot_get_actuator_stats(
    nksim_snapshot snapshot, nksim_mujoco_actuator_stats *out_stats NK_INOUT);
/** Diagnostics from a retained session frame, including frames captured while hosted. */
NKSIMMUJOCO_API nksim_result NKSIMMUJOCO_CALL nksim_mujoco_frame_get_actuator_stats(
    nksim_frame frame, nksim_mujoco_actuator_stats *out_stats NK_INOUT);

#ifdef __cplusplus
}
#endif

#endif /* NATIVEKIT_SIM_MUJOCO_H */
