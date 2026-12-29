// Regression test: exiting with live TrajectoryKit trajectory and plan handles
// must not crash during static-destruction teardown.
#include "trajectory_core.h"

#include <cassert>

int main() {
    mk_trajectory_handle trajectory{};
    assert(mk_trajectory_create(1, &trajectory) == MK_OK && trajectory.id != 0);

    mk_segment segment{};
    segment.struct_size = sizeof(segment);
    segment.duration_ns = 1'000'000'000;
    segment.degree = 5;
    segment.joint_count = 1;
    segment.coefficients[0].value[3] = 5.0;
    segment.coefficients[0].value[4] = -7.5;
    segment.coefficients[0].value[5] = 3.0;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);

    mk_limits limits{};
    limits.struct_size = sizeof(limits);
    limits.joint_count = 1;
    limits.model_revision = 1;
    limits.calibration_revision = 1;
    limits.position_claimed[0] = 1;
    limits.position_lower[0] = -2.0;
    limits.position_upper[0] = 2.0;
    limits.max_velocity[0] = (limits.derivative_claimed[0] |= 1, 2.0);
    limits.max_acceleration[0] = (limits.derivative_claimed[0] |= 2, 10.0);
    limits.max_jerk[0] = (limits.derivative_claimed[0] |= 4, 60.0);

    mk_plan_spec spec{};
    spec.struct_size = sizeof(spec);
    spec.plan_id = 1;
    spec.model_revision = 1;
    spec.calibration_revision = 1;
    spec.required_capabilities = MK_CAP_TIMED_TRAJECTORY;
    spec.planning_authority = MK_AUTHORITY_MATERIA;
    spec.start_state.struct_size = sizeof(spec.start_state);
    spec.start_state.joint_count = 1;
    spec.start_state.position_tolerance[0] = 0.01;
    spec.start_state.velocity_tolerance[0] = 0.01;
    spec.start_state.acceleration_tolerance[0] = 0.01;

    mk_plan_handle plan{};
    mk_validation_report report{};
    report.struct_size = sizeof(report);
    assert(mk_plan_create(trajectory, &spec, &limits, &plan, &report) == MK_OK && plan.id != 0);

    // Intentionally leave `trajectory` and `plan` alive at process exit.
    return 0;
}
