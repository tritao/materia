#include "trajectory_core.h"
#include "trajectory_core.hpp"

#include <cassert>
#include <cmath>
#include <cstddef>
#include <cstring>
#include <cstdlib>
#include <atomic>
#include <thread>
#include <initializer_list>
#include <string>

namespace {

void near(double actual, double expected) {
    assert(std::abs(actual - expected) < 1e-12);
}

void jerk_includes_joins_and_unclaimed_measurements() {
    // Two individually zero-jerk pieces, with a position, velocity or
    // acceleration step. Even a generous continuity claim cannot bound jerk.
    for (unsigned order = 0; order < 3; ++order) {
        mk_trajectory_handle trajectory{};
        assert(mk_trajectory_create(1, &trajectory) == MK_OK);
        mk_segment segment{}; segment.struct_size = sizeof(segment);
        segment.joint_count = 1; segment.degree = 2; segment.duration_ns = 1'000'000'000;
        assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
        segment.t0_ns = segment.duration_ns;
        segment.coefficients[0].value[order] = 0.5;
        assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
        mk_limits limits{}; limits.struct_size = sizeof(limits); limits.joint_count = 1;
        limits.max_jerk[0] = 20;
        for (auto &jump : limits.max_continuity_jump) jump = 10;
        mk_validation_report report{}; report.struct_size = sizeof(report);
        assert(mk_validate(trajectory, &limits, &report) == MK_OK);
        assert(report.checks[MK_CHECK_JERK].status == MK_CHECK_UNCHECKED);
        assert(std::isinf(report.checks[MK_CHECK_JERK].value));
        near(report.checks[MK_CHECK_JERK].time_seconds, 1);
        assert(report.checks[MK_CHECK_JERK].derivative_order == order);
        limits.derivative_claimed[0] = 4;
        assert(mk_validate(trajectory, &limits, &report) == MK_OK);
        assert(report.checks[MK_CHECK_JERK].status == MK_CHECK_FAILED);
        assert(report.checks[MK_CHECK_CONTINUITY].status == MK_CHECK_PASSED);
        mk_trajectory_destroy(trajectory);
    }

    // Continuous acceleration, including a nonzero jerk extremum strictly
    // inside a quintic. The unclaimed report measures it without claiming it.
    mk_trajectory_handle trajectory{};
    assert(mk_trajectory_create(1, &trajectory) == MK_OK);
    mk_segment segment{}; segment.struct_size = sizeof(segment);
    segment.joint_count = 1; segment.degree = 5; segment.duration_ns = 1'000'000'000;
    // q'''(t) = 6t(1-t), maximum 1.5 at t=0.5.
    segment.coefficients[0].value[4] = 0.25;
    segment.coefficients[0].value[5] = -0.1;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
    mk_limits limits{}; limits.struct_size = sizeof(limits); limits.joint_count = 1;
    mk_validation_report report{}; report.struct_size = sizeof(report);
    assert(mk_validate(trajectory, &limits, &report) == MK_OK);
    assert(report.checks[MK_CHECK_JERK].status == MK_CHECK_UNCHECKED);
    near(report.checks[MK_CHECK_JERK].value, 1.5);
    near(report.checks[MK_CHECK_JERK].time_seconds, 0.5);
    limits.derivative_claimed[0] = MK_DERIVATIVE_JERK_SUMMARY_ONLY;
    limits.max_jerk[0] = 0.1;
    assert(mk_validate(trajectory, &limits, &report) == MK_OK);
    assert(report.checks[MK_CHECK_JERK].status == MK_CHECK_UNCHECKED);
    assert(report.checks[MK_CHECK_JERK].method == MK_CHECK_METHOD_BOUND);
    assert(report.checks[MK_CHECK_JERK].value >= 1.5);
    assert(report.checks[MK_CHECK_JERK].time_seconds == 0);
    limits.derivative_claimed[0] |= 4;
    assert(mk_validate(trajectory, &limits, &report) == MK_ERROR_INVALID_ARGUMENT);
    limits.derivative_claimed[0] = 0;
    assert(mk_validate(trajectory, &limits, &report) == MK_OK);
    assert(report.checks[MK_CHECK_VELOCITY].status == MK_CHECK_UNCHECKED);
    assert(report.checks[MK_CHECK_ACCELERATION].status == MK_CHECK_UNCHECKED);
    near(report.checks[MK_CHECK_VELOCITY].value, 0.5);
    near(report.checks[MK_CHECK_ACCELERATION].value, 1.0);
    limits.derivative_claimed[0] = 4; limits.max_jerk[0] = 1.4;
    assert(mk_validate(trajectory, &limits, &report) == MK_OK);
    assert(report.checks[MK_CHECK_JERK].status == MK_CHECK_FAILED);
    limits.max_jerk[0] = 1.5;
    assert(mk_validate(trajectory, &limits, &report) == MK_OK);
    assert(report.checks[MK_CHECK_JERK].status == MK_CHECK_PASSED);
    mk_trajectory_destroy(trajectory);

    // A zero-jerk affine continuation tolerates one tick of rounded travel,
    // but a larger jump fails. No caller-supplied continuity allowance needed.
    assert(mk_trajectory_create(1, &trajectory) == MK_OK);
    segment = {}; segment.struct_size = sizeof(segment); segment.joint_count = 1;
    segment.degree = 1; segment.duration_ns = 1'000'000'000;
    segment.coefficients[0].value[1] = 1;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
    segment.t0_ns = segment.duration_ns; segment.coefficients[0].value[0] = 1 + 0.5e-9;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
    limits.max_jerk[0] = 0;
    assert(mk_validate(trajectory, &limits, &report) == MK_OK);
    assert(report.checks[MK_CHECK_JERK].status == MK_CHECK_PASSED);
    mk_trajectory_destroy(trajectory);

    assert(mk_trajectory_create(2, &trajectory) == MK_OK);
    segment = {}; segment.struct_size = sizeof(segment); segment.joint_count = 2;
    segment.degree = 3; segment.duration_ns = 1'000'000'000;
    segment.coefficients[1].value[3] = 5; // jerk 30, over the claimed 20
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
    segment.t0_ns = segment.duration_ns;
    segment.coefficients[0].value[2] = 0.5; // unclaimed impulse on joint zero
    segment.coefficients[1].value[0] = 5;
    segment.coefficients[1].value[1] = 15;
    segment.coefficients[1].value[2] = 15;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
    limits = {}; limits.struct_size = sizeof(limits); limits.joint_count = 2;
    limits.derivative_claimed[1] = 4; limits.max_jerk[1] = 20;
    assert(mk_validate(trajectory, &limits, &report) == MK_OK);
    assert(report.checks[MK_CHECK_JERK].status == MK_CHECK_FAILED);
    assert(report.checks[MK_CHECK_JERK].joint == 1);
    near(report.checks[MK_CHECK_JERK].value, 30);
    mk_trajectory_destroy(trajectory);

    // A large finite unclaimed magnitude must not dominate a smaller
    // normalized limit violation before its extrema are evaluated.
    assert(mk_trajectory_create(2, &trajectory) == MK_OK);
    segment.t0_ns = 0;
    segment.coefficients[0].value[3] = 100.0 / 6.0;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
    assert(mk_validate(trajectory, &limits, &report) == MK_OK);
    assert(report.checks[MK_CHECK_JERK].status == MK_CHECK_FAILED);
    assert(report.checks[MK_CHECK_JERK].joint == 1);
    near(report.checks[MK_CHECK_JERK].value, 30);
    limits.derivative_claimed[0]=4;limits.max_jerk[0]=90;
    limits.derivative_claimed[1]=MK_DERIVATIVE_JERK_SUMMARY_ONLY;
    assert(mk_validate(trajectory,&limits,&report)==MK_OK);
    assert(report.checks[MK_CHECK_JERK].status==MK_CHECK_FAILED);
    assert(report.checks[MK_CHECK_JERK].joint==0);
    assert(report.checks[MK_CHECK_JERK].method==MK_CHECK_METHOD_EXACT);
    limits.derivative_claimed[0]=MK_DERIVATIVE_JERK_SUMMARY_ONLY;
    limits.derivative_claimed[1]=4;
    assert(mk_validate(trajectory,&limits,&report)==MK_OK);
    assert(report.checks[MK_CHECK_JERK].status==MK_CHECK_FAILED);
    assert(report.checks[MK_CHECK_JERK].joint==1);
    assert(report.checks[MK_CHECK_JERK].method==MK_CHECK_METHOD_EXACT);
    mk_trajectory_destroy(trajectory);
}

mk_trajectory_handle cubic() {
    mk_trajectory_handle trajectory{};
    assert(mk_trajectory_create(1, &trajectory) == MK_OK);
    mk_segment segment{};
    segment.struct_size = sizeof(segment);
    segment.t0_ns = 0;
    segment.duration_ns = 1'000'000'000;
    segment.degree = 3;
    segment.joint_count = 1;
    segment.coefficients[0].value[2] = 1.5;
    segment.coefficients[0].value[3] = -1.0;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
    return trajectory;
}

// Padding a polynomial to the ABI's maximum degree must preserve its extrema,
// including non-monotone lower-degree position polynomials.
void padded_polynomial_extrema() {
    for (unsigned degree=0;degree<5;++degree) {
        mk_validation_report reports[2]{};
        for (unsigned padded=0;padded<2;++padded) {
            mk_trajectory_handle trajectory{};
            assert(mk_trajectory_create(1,&trajectory)==MK_OK);
            mk_segment segment{};segment.struct_size=sizeof(segment);segment.joint_count=1;
            segment.duration_ns=2'000'000'000;segment.degree=padded ? 5 : degree;
            const double coefficients[]={0.1,-0.3,0.9,-0.6,0.1};
            for (unsigned k=0;k<=degree;++k) segment.coefficients[0].value[k]=coefficients[k];
            assert(mk_trajectory_append_segment(trajectory,&segment)==MK_OK);
            mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=1;
            limits.position_claimed[0]=1;limits.position_lower[0]=-0.5;limits.position_upper[0]=0.5;
            limits.derivative_claimed[0]=7;limits.max_velocity[0]=0.4;
            limits.max_acceleration[0]=1.0;limits.max_jerk[0]=2.0;
            reports[padded].struct_size=sizeof(mk_validation_report);
            assert(mk_validate(trajectory,&limits,&reports[padded])==MK_OK);
            mk_trajectory_destroy(trajectory);
        }
        for (unsigned kind=MK_CHECK_POSITION;kind<=MK_CHECK_JERK;++kind) {
            const auto &a=reports[0].checks[kind], &b=reports[1].checks[kind];
            assert(a.status==b.status);near(a.value,b.value);near(a.time_seconds,b.time_seconds);
            near(a.tolerance,b.tolerance);
        }
    }
}

void velocity_extremum_and_plan_rejection() {
    const auto trajectory = cubic();
    mk_limits limits{};
    limits.struct_size = sizeof(limits);
    limits.joint_count = 1;
    limits.max_velocity[0] = (limits.derivative_claimed[0] |= 1, 0.7);
    limits.max_acceleration[0] = (limits.derivative_claimed[0] |= 2, 4.0);
    limits.model_revision = 12;
    limits.calibration_revision = 3;
    mk_validation_report report{};
    report.struct_size = sizeof(report);
    assert(mk_validate(trajectory, &limits, &report) == MK_OK);
    assert(report.checks[MK_CHECK_VELOCITY].status == MK_CHECK_FAILED);
    near(report.checks[MK_CHECK_VELOCITY].value, 0.75);
    near(report.checks[MK_CHECK_VELOCITY].time_seconds, 0.5);
    near(report.checks[MK_CHECK_VELOCITY].limit, 0.7);
    assert(report.checks[MK_CHECK_JERK].status == MK_CHECK_UNCHECKED);
    assert(report.checks[MK_CHECK_TASK_SPACE].status == MK_CHECK_UNCHECKED);
    assert(report.executor_time_resolution_ns == 1);
    assert(report.model_revision == 12 && report.calibration_revision == 3);
    assert(report.trajectory_revision == 1);
    assert(report.assumption_count > 0);

    mk_plan_spec spec{};
    spec.struct_size = sizeof(spec);
    spec.plan_id = 44;
    spec.model_revision = 12;
    spec.calibration_revision = 3;
    spec.required_capabilities = MK_CAP_TIMED_TRAJECTORY;
    spec.planning_authority = MK_AUTHORITY_MATERIA;
    spec.start_state.struct_size = sizeof(spec.start_state);
    spec.start_state.joint_count = 1;
    spec.start_state.position_tolerance[0] = 0.01;
    spec.start_state.velocity_tolerance[0] = 0.01;
    spec.start_state.acceleration_tolerance[0] = 0.01;
    mk_plan_handle plan{};
    assert(mk_plan_create(trajectory, &spec, &limits, &plan, &report) == MK_ERROR_LIMIT);
    assert(plan.id == 0);
    assert(report.checks[MK_CHECK_VELOCITY].status == MK_CHECK_FAILED);

    limits.max_velocity[0] = (limits.derivative_claimed[0] |= 1, 0.8);
    assert(mk_validate(trajectory, &limits, &report) == MK_OK);
    assert(report.checks[MK_CHECK_VELOCITY].status == MK_CHECK_PASSED);
    assert(mk_plan_create(trajectory, &spec, &limits, &plan, &report) == MK_OK);
    mk_plan_info info{};
    info.struct_size = sizeof(info);
    assert(mk_plan_get_info(plan, &info) == MK_OK);
    assert(info.plan_id == 44 && info.model_revision == 12 &&
        info.calibration_revision == 3 && info.trajectory_revision == 1);
    assert(info.required_capabilities == MK_CAP_TIMED_TRAJECTORY);
    assert(info.planning_authority == MK_AUTHORITY_MATERIA);
    mk_start_state stored_start{};
    stored_start.struct_size = sizeof(stored_start);
    assert(mk_plan_get_start_state(plan, &stored_start) == MK_OK);
    near(stored_start.position_tolerance[0], 0.01);
    mk_validation_report stored_report{};
    stored_report.struct_size = sizeof(stored_report);
    assert(mk_plan_get_report(plan, &stored_report) == MK_OK);
    assert(stored_report.checks[MK_CHECK_VELOCITY].status == MK_CHECK_PASSED);
    // The plan's segments read in place, until it is destroyed.
    assert(mk_plan_segment_array_count(plan) == 1);
    assert(mk_plan_segment_starts(plan)[0] == 0);
    assert(mk_plan_segment_durations(plan)[0] == 1'000'000'000);
    assert(mk_plan_segment_degrees(plan)[0] == 3);
    assert(mk_plan_coefficient_array_count(plan) == MK_MAX_DEGREE + 1);
    const double *coefficients = mk_plan_segment_coefficients(plan);
    near(coefficients[2], 1.5);
    near(coefficients[3], -1.0);
    near(coefficients[0], 0.0);
    near(coefficients[MK_MAX_DEGREE], 0.0);
    mk_trajectory_handle snapshot{};
    assert(mk_plan_copy_trajectory(plan,nullptr)==MK_ERROR_INVALID_ARGUMENT);
    assert(mk_plan_copy_trajectory(plan,&snapshot)==MK_OK);
    // Mutating an independent snapshot cannot mutate the certified source.
    assert(mk_trajectory_append_copy(snapshot,trajectory)==MK_OK);
    int64_t snapshot_duration=0;
    assert(mk_trajectory_duration_ns(snapshot,&snapshot_duration)==MK_OK);
    assert(snapshot_duration==2'000'000'000);
    assert(mk_plan_get_info(plan,&info)==MK_OK && info.duration_ns==1'000'000'000);
    assert(mk_plan_segment_array_count(plan)==1);
    near(mk_plan_segment_coefficients(plan)[2],1.5);
    mk_plan_destroy(plan);
    // The copy also outlives the immutable plan handle it came from.
    mk_trajectory_state snapshot_state{};snapshot_state.struct_size=sizeof(snapshot_state);
    assert(mk_trajectory_evaluate(snapshot,500'000'000,&snapshot_state)==MK_OK);
    near(snapshot_state.position[0],.25);
    assert(mk_trajectory_evaluate(snapshot,1'500'000'000,&snapshot_state)==MK_OK);
    near(snapshot_state.position[0],.25);
    mk_trajectory_destroy(snapshot);
    snapshot.id=99;
    assert(mk_plan_copy_trajectory(plan,&snapshot)==MK_ERROR_INVALID_HANDLE && snapshot.id==0);
    assert(mk_plan_segment_array_count(plan) == 0 && mk_plan_segment_starts(plan) == nullptr);
    assert(mk_plan_coefficient_array_count(plan) == 0 && mk_plan_segment_coefficients(plan) == nullptr);
    spec.required_capabilities |= MK_CAP_EVENTS;
    spec.event_count = 1;
    spec.events[0].time_ns = 0;
    std::strcpy(spec.events[0].channel, "sprayer.flow");
    spec.events[0].value.kind = MK_EVENT_DIGITAL;
    spec.events[0].value.digital = 1;
    spec.events[0].hold_policy = MK_EVENT_RESTORE_ON_RESUME;
    assert(mk_plan_create(trajectory, &spec, &limits, &plan, &report) == MK_OK);
    assert(mk_plan_get_info(plan, &info) == MK_OK && info.event_count == 1);
    mk_timed_event stored_event{};
    assert(mk_plan_get_event(plan, 0, &stored_event) == MK_OK);
    assert(stored_event.value.digital == 1 && stored_event.time_ns == 0);
    assert(mk_plan_get_event(plan, 1, &stored_event) == MK_ERROR_INVALID_ARGUMENT);
    mk_plan_destroy(plan);
    mk_trajectory_destroy(trajectory);
}

void position_extremum_between_samples() {
    mk_trajectory_handle trajectory{};
    assert(mk_trajectory_create(1, &trajectory) == MK_OK);
    mk_segment segment{};
    segment.struct_size = sizeof(segment);
    segment.duration_ns = 1'000'000'000;
    segment.degree = 2;
    segment.joint_count = 1;
    segment.coefficients[0].value[1] = 1.0;
    segment.coefficients[0].value[2] = -1.0;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
    mk_limits limits{};
    limits.struct_size = sizeof(limits);
    limits.joint_count = 1;
    limits.position_claimed[0] = 1;
    limits.position_lower[0] = 0.0;
    limits.position_upper[0] = 0.2;
    mk_validation_report report{};
    report.struct_size = sizeof(report);
    assert(mk_validate(trajectory, &limits, &report) == MK_OK);
    assert(report.checks[MK_CHECK_POSITION].status == MK_CHECK_FAILED);
    near(report.checks[MK_CHECK_POSITION].value, 0.25);
    near(report.checks[MK_CHECK_POSITION].time_seconds, 0.5);
    mk_trajectory_destroy(trajectory);
}

void quintic_quartic_critical_point() {
    mk_trajectory_handle trajectory{};
    assert(mk_trajectory_create(1, &trajectory) == MK_OK);
    mk_segment segment{};
    segment.struct_size = sizeof(segment);
    segment.duration_ns = 1'000'000'000;
    segment.degree = 5;
    segment.joint_count = 1;
    segment.coefficients[0].value[1] = 0.5;
    segment.coefficients[0].value[2] = 0.25;
    segment.coefficients[0].value[3] = -0.5;
    segment.coefficients[0].value[4] = -0.625;
    segment.coefficients[0].value[5] = -0.2;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
    mk_limits limits{};
    limits.struct_size = sizeof(limits);
    limits.joint_count = 1;
    limits.position_claimed[0] = 1;
    limits.position_lower[0] = -1.0;
    limits.position_upper[0] = 0.2;
    mk_validation_report report{};
    report.struct_size = sizeof(report);
    assert(mk_validate(trajectory, &limits, &report) == MK_OK);
    assert(report.checks[MK_CHECK_POSITION].status == MK_CHECK_FAILED);
    near(report.checks[MK_CHECK_POSITION].time_seconds, 0.5);
    near(report.checks[MK_CHECK_POSITION].value, 0.2046875);
    mk_trajectory_destroy(trajectory);
}

void explicit_quantization_tolerance() {
    mk_trajectory_handle trajectory{};
    assert(mk_trajectory_create(1, &trajectory) == MK_OK);
    mk_segment segment{};
    segment.struct_size = sizeof(segment);
    segment.duration_ns = 1;
    segment.degree = 3;
    segment.joint_count = 1;
    segment.coefficients[0].value[2] = (2.0 + 1.8e-9) / 2.0;
    segment.coefficients[0].value[3] = -5.0 / 6.0;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
    mk_limits limits{};
    limits.struct_size = sizeof(limits);
    limits.joint_count = 1;
    limits.max_acceleration[0] = (limits.derivative_claimed[0] |= 2, 2.0);
    limits.max_jerk[0] = (limits.derivative_claimed[0] |= 4, 5.0);
    mk_validation_report report{};
    report.struct_size = sizeof(report);
    assert(mk_validate(trajectory, &limits, &report) == MK_OK);
    const auto &check = report.checks[MK_CHECK_ACCELERATION];
    assert(check.status == MK_CHECK_PASSED);
    near(check.value, 2.0 + 1.8e-9);
    near(check.margin, -1.8e-9);
    near(check.tolerance, 2.5e-9);
    mk_plan_spec spec{};
    spec.struct_size = sizeof(spec);
    spec.plan_id = 71;
    spec.planning_authority = MK_AUTHORITY_MATERIA;
    spec.start_state.struct_size = sizeof(spec.start_state);
    spec.start_state.joint_count = 1;
    mk_plan_handle plan{};
    assert(mk_plan_create(trajectory, &spec, &limits, &plan, &report) == MK_OK);
    assert(plan.id != 0);
    mk_plan_destroy(plan);
    limits.max_acceleration[0] = (limits.derivative_claimed[0] |= 2, 2.0 - 1e-7);
    assert(mk_validate(trajectory, &limits, &report) == MK_OK);
    assert(report.checks[MK_CHECK_ACCELERATION].status == MK_CHECK_FAILED);
    mk_trajectory_destroy(trajectory);
}

void nonfinite_extrema_rejected() {
    mk_trajectory_handle trajectory{};
    assert(mk_trajectory_create(1, &trajectory) == MK_OK);
    mk_segment segment{};
    segment.struct_size = sizeof(segment);
    segment.duration_ns = 1'000'000'000;
    segment.degree = 2;
    segment.joint_count = 1;
    segment.coefficients[0].value[2] = 1e308;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
    mk_limits limits{};
    limits.struct_size = sizeof(limits);
    limits.joint_count = 1;
    limits.max_acceleration[0] = (limits.derivative_claimed[0] |= 2, 1.0);
    mk_validation_report report{};
    report.struct_size = sizeof(report);
    assert(mk_validate(trajectory, &limits, &report) == MK_ERROR_INVALID_ARGUMENT);
    mk_trajectory_destroy(trajectory);
}

void executor_resolution_and_tolerance_cap() {
    mk_trajectory_handle trajectory{};
    assert(mk_trajectory_create(1, &trajectory) == MK_OK);
    mk_segment segment{};
    segment.struct_size = sizeof(segment);
    segment.duration_ns = 1'000'000'000;
    segment.degree = 3;
    segment.joint_count = 1;
    segment.coefficients[0].value[2] = (2.0 + 1.8e-9) / 2.0;
    segment.coefficients[0].value[3] = -5.0 / 6.0;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
    mk_limits limits{};
    limits.struct_size = sizeof(limits);
    limits.joint_count = 1;
    limits.max_acceleration[0] = (limits.derivative_claimed[0] |= 2, 2.0);
    limits.executor_time_resolution_ns = 2;
    mk_validation_report report{};
    report.struct_size = sizeof(report);
    assert(mk_validate(trajectory, &limits, &report) == MK_OK);
    assert(report.executor_time_resolution_ns == 2);
    near(report.checks[MK_CHECK_ACCELERATION].tolerance, 5e-9);
    limits.executor_time_resolution_ns = 1;
    assert(mk_validate(trajectory, &limits, &report) == MK_OK);
    near(report.checks[MK_CHECK_ACCELERATION].tolerance, 2.5e-9);
    limits.struct_size = offsetof(mk_limits, executor_time_resolution_ns);
    assert(mk_validate(trajectory, &limits, &report) == MK_ERROR_INVALID_ARGUMENT);
    mk_trajectory_destroy(trajectory);

    assert(mk_trajectory_create(1, &trajectory) == MK_OK);
    segment = {};
    segment.struct_size = sizeof(segment);
    segment.duration_ns = 1;
    segment.degree = 3;
    segment.joint_count = 1;
    // Acceleration rises from 1.1 to 2.1 in one tick. The uncapped
    // jerk-derived 0.5 tolerance would incorrectly accept the 0.1 excess.
    segment.coefficients[0].value[2] = 1.1 / 2.0;
    segment.coefficients[0].value[3] = 1e9 / 6.0;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
    limits.struct_size = sizeof(limits);
    assert(mk_validate(trajectory, &limits, &report) == MK_OK);
    assert(report.checks[MK_CHECK_ACCELERATION].status == MK_CHECK_FAILED);
    near(report.checks[MK_CHECK_ACCELERATION].tolerance, 2e-6);
    mk_trajectory_destroy(trajectory);
}

void zero_origin_real_overshoot_fails() {
    mk_trajectory_handle trajectory{};
    assert(mk_trajectory_create(1, &trajectory) == MK_OK);
    mk_segment segment{};
    segment.struct_size = sizeof(segment);
    segment.duration_ns = 1'000'000'000;
    segment.degree = 0;
    segment.joint_count = 1;
    segment.coefficients[0].value[0] = -1e-4;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
    mk_limits limits{};
    limits.struct_size = sizeof(limits);
    limits.joint_count = 1;
    limits.position_claimed[0] = 1;
    limits.position_lower[0] = 0.0;
    limits.position_upper[0] = 2.0;
    mk_validation_report report{};
    report.struct_size = sizeof(report);
    assert(mk_validate(trajectory, &limits, &report) == MK_OK);
    assert(report.checks[MK_CHECK_POSITION].status == MK_CHECK_FAILED);
    near(report.checks[MK_CHECK_POSITION].tolerance, 2e-9);
    limits.position_upper[0] = 0.0;
    assert(mk_validate(trajectory, &limits, &report) == MK_OK);
    assert(report.checks[MK_CHECK_POSITION].status == MK_CHECK_FAILED);
    near(report.checks[MK_CHECK_POSITION].tolerance, 1e-12);
    mk_trajectory_destroy(trajectory);
}

void task_space_slot_writer() {
    mk_validation_report report{};
    report.struct_size = sizeof(report);
    assert(report.checks[MK_CHECK_TASK_SPACE].status == MK_CHECK_UNCHECKED);
    assert(mk_report_set_task_space(&report, MK_CHECK_FAILED, 0.006, 0.75,
        0.005, 1'000'000) == MK_OK);
    const auto &check = report.checks[MK_CHECK_TASK_SPACE];
    assert(check.status == MK_CHECK_FAILED);
    assert(check.joint == UINT32_MAX);
    assert(check.derivative_order == 0);
    assert(check.method == MK_CHECK_METHOD_SAMPLED);
    near(check.value, 0.006);
    near(check.time_seconds, 0.75);
    near(check.limit, 0.005);
    near(check.margin, -0.001);
    assert(check.resolution_ns == 1'000'000);
    assert(mk_report_set_task_space(&report, MK_CHECK_PASSED, 0.004, 0.5,
        0.005, 500'000) == MK_OK);
    assert(check.status == MK_CHECK_PASSED);
    near(check.value, 0.004);
    near(check.limit, 0.005);
    assert(check.resolution_ns == 500'000);
    assert(mk_report_set_task_space(&report, MK_CHECK_PASSED, 0.0, 0.0,
        0.005, 0) == MK_ERROR_INVALID_ARGUMENT);
    assert(mk_report_set_task_space_bound(&report,0.0001,0.005)==MK_OK);
    assert(check.status==MK_CHECK_PASSED && check.method==MK_CHECK_METHOD_BOUND);
    near(check.value,0.0001);near(check.margin,0.0049);
    assert(check.time_seconds==0 && check.resolution_ns==0);
    assert(mk_report_set_task_space_bound(&report,0.006,0.005)==MK_ERROR_INVALID_ARGUMENT);
    assert(mk_report_set_task_space_bound(&report,-1,0.005)==MK_ERROR_INVALID_ARGUMENT);
    assert(mk_report_set_task_space_bound(&report,NAN,0.005)==MK_ERROR_INVALID_ARGUMENT);
}

void execution_certificate_parity() {
    auto mode=[](bool audit){
#ifdef _WIN32
        _putenv_s("PROCESS_PATH_VERIFY_EXECUTION",audit?"1":"0");
#else
        setenv("PROCESS_PATH_VERIFY_EXECUTION",audit?"1":"0",1);
#endif
    };
    const char *previous=std::getenv("PROCESS_PATH_VERIFY_EXECUTION");
    const bool had_previous=previous!=nullptr;const std::string saved=previous?previous:"";
    for(unsigned fixture=0;fixture<260;++fixture){
        mk_trajectory_handle trajectory{};assert(mk_trajectory_create(2,&trajectory)==MK_OK);
        mk_segment segment{};segment.struct_size=sizeof(segment);segment.joint_count=2;
        segment.duration_ns=100'000'000+fixture*10'000'000;segment.degree=5;
        const unsigned polynomial_degree=fixture<200 ? 5 : fixture%6;
        for(unsigned j=0;j<2;++j)for(unsigned k=0;k<=polynomial_degree;++k)
            segment.coefficients[j].value[k]=fixture<100 ? (k?(j==0?1.0:-0.1)*(fixture%7+1)/(k+1):0.0) : std::sin((fixture+1)*(j+2)*(k+3))*5;
        assert(mk_trajectory_append_segment(trajectory,&segment)==MK_OK);
        mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=2;
        for(unsigned j=0;j<2;++j){limits.position_claimed[j]=1;limits.position_lower[j]=-4;limits.position_upper[j]=4;
            limits.derivative_claimed[j]=7;limits.max_velocity[j]=5;limits.max_acceleration[j]=10;limits.max_jerk[j]=30;}
        mk_validation_report certified{},reference{};certified.struct_size=sizeof(certified);reference.struct_size=sizeof(reference);
        mode(false);assert(mk_validate(trajectory,&limits,&certified)==MK_OK);
        mode(true);assert(mk_validate(trajectory,&limits,&reference)==MK_OK);
        for(unsigned i=0;i<MK_CHECK_COUNT;++i){auto &a=certified.checks[i],&b=reference.checks[i];
            assert(a.status==b.status && a.method==b.method && a.joint==b.joint && a.derivative_order==b.derivative_order);
            assert(std::abs(a.value-b.value)<=1e-9 && std::abs(a.time_seconds-b.time_seconds)<=1e-9);
            assert(std::abs(a.tolerance-b.tolerance)<=1e-9 && std::abs(a.margin-b.margin)<=1e-9);
            // Low-degree shortcuts must retain the exhaustive report exactly,
            // including the winning endpoint and its quantization reserve.
            if (fixture>=200) assert(a.value==b.value && a.time_seconds==b.time_seconds &&
                a.tolerance==b.tolerance && a.margin==b.margin);
        }
        mk_trajectory_destroy(trajectory);
    }
#ifdef _WIN32
    _putenv_s("PROCESS_PATH_VERIFY_EXECUTION",had_previous?saved.c_str():"");
#else
    if(had_previous)setenv("PROCESS_PATH_VERIFY_EXECUTION",saved.c_str(),1);else unsetenv("PROCESS_PATH_VERIFY_EXECUTION");
#endif
}

} // namespace

/*
 * Plans are shared across threads: one thread evaluates a plan while another creates and destroys
 * plans, and destroying a plan another thread holds waits for no lock held during validation.
 */
void plans_across_threads() {
    const auto trajectory = cubic();
    mk_limits limits{};
    limits.struct_size = sizeof(limits);
    limits.joint_count = 1;
    limits.max_velocity[0] = (limits.derivative_claimed[0] |= 1, 0.8);
    limits.max_acceleration[0] = (limits.derivative_claimed[0] |= 2, 4.0);
    mk_plan_spec spec{};
    spec.struct_size = sizeof(spec);
    spec.plan_id = 1;
    spec.required_capabilities = MK_CAP_TIMED_TRAJECTORY;
    spec.planning_authority = MK_AUTHORITY_MATERIA;
    spec.start_state.struct_size = sizeof(spec.start_state);
    spec.start_state.joint_count = 1;
    mk_validation_report report{};
    report.struct_size = sizeof(report);
    mk_plan_handle evaluated{};
    assert(mk_plan_create(trajectory, &spec, &limits, &evaluated, &report) == MK_OK);
    std::atomic<bool> done{false};
    std::atomic<int> failures{0};
    std::thread planner([&] {
        for (int index = 0; index < 200; ++index) {
            mk_validation_report own{};
            own.struct_size = sizeof(own);
            mk_plan_handle plan{};
            if (mk_plan_create(trajectory, &spec, &limits, &plan, &own) != MK_OK ||
                mk_plan_segment_array_count(plan) != 1) ++failures;
            mk_plan_destroy(plan);
        }
        done = true;
    });
    int evaluations = 0;
    while (!done || evaluations == 0) {
        mk_trajectory_state state{};
        state.struct_size = sizeof(state);
        if (mk_plan_evaluate(evaluated, 500'000'000, &state) != MK_OK) ++failures;
        else near(state.position[0], 1.5 * 0.25 - 0.125);
        ++evaluations;
    }
    planner.join();
    assert(failures == 0);
    mk_plan_destroy(evaluated);
    mk_trajectory_destroy(trajectory);
}

void continuity_position_units_and_origin() {
    for (const double extent : {251.0, 2e9})
    for (const double scale : {1.0, 1.0 / 3141.592653589793})
        for (const double origin : {0.0, 100.0})
            for (const double gap : {1.37e-7, 1e-4}) {
                mk_trajectory_handle trajectory{};
                assert(mk_trajectory_create(1, &trajectory) == MK_OK);
                mk_segment segment{};
                segment.struct_size = sizeof(segment);
                segment.joint_count = 1;
                segment.degree = 1;
                segment.duration_ns = 1'000'000'000;
                segment.coefficients[0].value[0] = origin;
                segment.coefficients[0].value[1] = 137.0 * scale;
                assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
                segment.t0_ns = segment.duration_ns;
                segment.coefficients[0].value[0] = origin + (137.0 + gap) * scale;
                segment.coefficients[0].value[1] = 0;
                assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
                mk_limits limits{};
                limits.struct_size = sizeof(limits);
                limits.joint_count = 1;
                limits.position_claimed[0] = 1;
                limits.position_lower[0] = origin;
                limits.position_upper[0] = origin + extent * scale;
                limits.max_continuity_jump[0] = 1e-9 * scale;
                limits.executor_time_resolution_ns = 1;
                mk_validation_report report{};
                report.struct_size = sizeof(report);
                assert(mk_validate(trajectory, &limits, &report) == MK_OK);
                assert(report.checks[MK_CHECK_CONTINUITY].status ==
                    (gap < 1e-6 ? MK_CHECK_UNCHECKED : MK_CHECK_FAILED));
                assert(report.checks[MK_CHECK_CONTINUITY].tolerance < 1e-6 * scale);
                mk_trajectory_destroy(trajectory);
            }
}


// A stepper homed onto its limit rests a step or two past it: the first state may start there within its
// start tolerance, the bound reaching the start position and no further.
void start_at_limit_admitted_once() {
    const auto check = [](double start, double end, double tolerance) {
        mk_trajectory_handle trajectory{};
        assert(mk_trajectory_create(1, &trajectory) == MK_OK);
        mk_segment segment{};
        segment.struct_size = sizeof(segment);
        segment.duration_ns = 1'000'000'000;
        segment.degree = 1;
        segment.joint_count = 1;
        segment.coefficients[0].value[0] = start;
        segment.coefficients[0].value[1] = end - start;
        assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
        mk_limits limits{};
        limits.struct_size = sizeof(limits);
        limits.joint_count = 1;
        limits.position_claimed[0] = 1;
        limits.position_lower[0] = 0.0;
        limits.position_upper[0] = 1.0;
        limits.position_start_tolerance[0] = tolerance;
        mk_validation_report report{};
        report.struct_size = sizeof(report);
        assert(mk_validate(trajectory, &limits, &report) == MK_OK);
        const bool passed = report.checks[MK_CHECK_POSITION].status == MK_CHECK_PASSED;
        mk_trajectory_destroy(trajectory);
        return passed;
    };
    assert(!check(-0.0000125, 0.5, 0.0));       // no tolerance: refused, as before
    assert(check(-0.0000125, 0.5, 0.00005));    // rests just outside, moves inward
    assert(!check(-0.0001, 0.5, 0.00005));      // farther out than the tolerance
    assert(!check(-0.0000125, -0.00005, 0.00005)); // the bound reaches the start, not past it
    assert(check(-0.0000125, -0.0000125, 0.00005)); // holding still is fine
    // The same rule through the C call the path planners use.
    mk_limits limits{};
    limits.struct_size = sizeof(limits);
    limits.joint_count = 1;
    limits.position_claimed[0] = 1;
    limits.position_lower[0] = 0.0;
    limits.position_upper[0] = 1.0;
    double lower = 0.0, upper = 0.0;
    assert(mk_limits_admit_start(&limits, 0, -0.0000125, 0.00005, &lower, &upper) == MK_OK);
    near(lower, -0.0000125);
    near(upper, 1.0);
    assert(mk_limits_admit_start(&limits, 0, 1.0001, 0.00005, &lower, &upper) == MK_OK);
    near(lower, 0.0);
    near(upper, 1.0);
}

// Explicit physics/executor allocation; strict defaults and sustained jerk stay strict.
void bounded_clock_step_jerk() {
    auto make=[](int cells,int64_t duration,double jerk) {
        mk_trajectory_handle trajectory{};assert(mk_trajectory_create(1,&trajectory)==MK_OK);
        for(int i=0;i<cells;++i) {
            const double t=i*duration*1e-9;
            mk_segment part{};part.struct_size=sizeof(part);part.joint_count=1;part.degree=3;
            part.t0_ns=i*duration;part.duration_ns=duration;
            part.coefficients[0].value[0]=jerk*t*t*t/6;
            part.coefficients[0].value[1]=jerk*t*t/2;
            part.coefficients[0].value[2]=jerk*t/2;
            part.coefficients[0].value[3]=jerk/6;
            assert(mk_trajectory_append_segment(trajectory,&part)==MK_OK);
        }
        return trajectory;
    };
    mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=1;
    limits.derivative_claimed[0]=7;limits.max_velocity[0]=1;limits.max_acceleration[0]=3;
    limits.max_jerk[0]=79;limits.max_continuity_jump[2]=1e-5;
    auto cell=make(1,1,79.5);
    mk_validation_report report{};report.struct_size=sizeof(report);
    assert(mk_validate(cell,&limits,&report)==MK_OK);
    assert(report.checks[MK_CHECK_JERK].status==MK_CHECK_FAILED);
    limits.jerk_clock_step_window_ns=4;limits.acceleration_step_allocation[0]=1e-5;
    assert(mk_validate(cell,&limits,&report)==MK_OK);
    assert(report.checks[MK_CHECK_JERK].status==MK_CHECK_PASSED);
    assert(report.checks[MK_CHECK_JERK].value>limits.max_jerk[0]); // measured rate is never clipped
    bool recorded=false;for(uint32_t i=0;i<report.assumption_count;++i)
        recorded|=std::strstr(report.assumptions[i].text,"Clock-step jerk")!=nullptr;
    assert(recorded);mk_trajectory_destroy(cell);
    for(auto duration:{5LL,1000000LL}) {
        auto longer=make(1,duration,79.5);
        assert(mk_validate(longer,&limits,&report)==MK_OK);
        assert(report.checks[MK_CHECK_JERK].status==MK_CHECK_FAILED);
        mk_trajectory_destroy(longer);
    }
    auto sustained=make(20,1,79.5);
    assert(mk_validate(sustained,&limits,&report)==MK_OK);
    assert(report.checks[MK_CHECK_JERK].status==MK_CHECK_FAILED);
    mk_trajectory_destroy(sustained);
    auto group=make(4,1,79.5);
    assert(mk_validate(group,&limits,&report)==MK_OK);
    assert(report.checks[MK_CHECK_JERK].status==MK_CHECK_PASSED);
    limits.max_continuity_jump[2]=limits.acceleration_step_allocation[0]=2e-7; // every cell fits, the combined group does not
    assert(mk_validate(group,&limits,&report)==MK_OK);
    assert(report.checks[MK_CHECK_JERK].status==MK_CHECK_FAILED);
    mk_trajectory_destroy(group);
    auto over_budget=make(1,1,2000);
    limits.max_continuity_jump[2]=limits.acceleration_step_allocation[0]=1e-6;
    assert(mk_validate(over_budget,&limits,&report)==MK_OK);
    assert(report.checks[MK_CHECK_JERK].status==MK_CHECK_FAILED);
    mk_trajectory_destroy(over_budget);
    // Zero net acceleration change must not hide a large cancelling excursion.
    mk_trajectory_handle cancelling{};assert(mk_trajectory_create(1,&cancelling)==MK_OK);
    mk_segment oscillation{};oscillation.struct_size=sizeof(oscillation);oscillation.joint_count=1;
    oscillation.degree=4;oscillation.duration_ns=1;
    constexpr double dt=1e-9,amplitude=8e-6;
    oscillation.coefficients[0].value[3]=amplitude/(6*dt);
    oscillation.coefficients[0].value[4]=-amplitude/(12*dt*dt);
    assert(mk_trajectory_append_segment(cancelling,&oscillation)==MK_OK);
    assert(mk_validate(cancelling,&limits,&report)==MK_OK);
    assert(report.checks[MK_CHECK_JERK].status==MK_CHECK_FAILED);
    mk_trajectory_destroy(cancelling);
    cell=make(1,1,79.5);limits.max_acceleration[0]=1e-8;
    assert(mk_validate(cell,&limits,&report)==MK_OK);
    assert(report.checks[MK_CHECK_ACCELERATION].status==MK_CHECK_FAILED);
    limits.max_acceleration[0]=3;limits.max_velocity[0]=1e-18;
    assert(mk_validate(cell,&limits,&report)==MK_OK);
    assert(report.checks[MK_CHECK_VELOCITY].status==MK_CHECK_FAILED);
    mk_trajectory_destroy(cell);limits.max_velocity[0]=1;
    limits.jerk_clock_step_window_ns=5;cell=make(1,1,79.5);
    assert(mk_validate(cell,&limits,&report)==MK_ERROR_INVALID_ARGUMENT);
    limits.jerk_clock_step_window_ns=4;limits.acceleration_step_allocation[0]=0;
    assert(mk_validate(cell,&limits,&report)==MK_ERROR_INVALID_ARGUMENT);
    mk_trajectory_destroy(cell);
}

static void allocated_acceleration_seams_between_long_pieces() {
    constexpr double allocation=6.493482876893869e-6;
    for(double step:{2.9924401767286724e-9,allocation,allocation*1.01}) {
        mk_trajectory_handle trajectory{};assert(mk_trajectory_create(1,&trajectory)==MK_OK);
        mk_segment segment{};segment.struct_size=sizeof(segment);segment.joint_count=1;
        segment.degree=2;segment.duration_ns=10'550'785;
        assert(mk_trajectory_append_segment(trajectory,&segment)==MK_OK);
        segment.t0_ns=segment.duration_ns;segment.coefficients[0].value[2]=step/2;
        assert(mk_trajectory_append_segment(trajectory,&segment)==MK_OK);
        mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=1;
        limits.derivative_claimed[0]=7;limits.max_velocity[0]=1;
        limits.max_acceleration[0]=3;limits.max_jerk[0]=1;
        limits.max_continuity_jump[2]=allocation;
        mk_validation_report report{};report.struct_size=sizeof(report);
        assert(mk_validate(trajectory,&limits,&report)==MK_OK);
        assert(report.checks[MK_CHECK_JERK].status==MK_CHECK_FAILED);
        limits.jerk_clock_step_window_ns=4;limits.acceleration_step_allocation[0]=allocation;
        assert(mk_validate(trajectory,&limits,&report)==MK_OK);
        assert(report.checks[MK_CHECK_JERK].status==
            (step<=allocation?MK_CHECK_PASSED:MK_CHECK_FAILED));
        if(step<=allocation) {
            bool recorded=false;
            for(uint32_t i=0;i<report.assumption_count;++i)
                recorded|=std::strstr(report.assumptions[i].text,"acceleration seams")!=nullptr;
            assert(recorded);
        }
        // A coarse executor's generic J*tick uncertainty must never override
        // a smaller explicit physical allocation. The same endpoint step has
        // the same modal response regardless of the executor tick duration.
        limits.executor_time_resolution_ns=1'000'000;
        limits.jerk_clock_step_window_ns=4'000'000;
        assert(mk_validate(trajectory,&limits,&report)==MK_OK);
        assert(report.checks[MK_CHECK_JERK].status==
            (step<=allocation?MK_CHECK_PASSED:MK_CHECK_FAILED));
        assert(report.checks[MK_CHECK_CONTINUITY].status==
            (step<=allocation?MK_CHECK_UNCHECKED:MK_CHECK_FAILED));
        // The physical C2 allocation remains binding even without a jerk claim.
        limits.derivative_claimed[0]=3;
        assert(mk_validate(trajectory,&limits,&report)==MK_OK);
        assert(report.checks[MK_CHECK_CONTINUITY].status==
            (step<=allocation?MK_CHECK_UNCHECKED:MK_CHECK_FAILED));
        mk_trajectory_destroy(trajectory);
    }
}

static void independent_clock_coordinate_allocations() {
    mk_trajectory_handle trajectory{};assert(mk_trajectory_create(2,&trajectory)==MK_OK);
    mk_segment part{};part.struct_size=sizeof(part);part.joint_count=2;
    part.degree=2;part.duration_ns=10'000'000;
    assert(mk_trajectory_append_segment(trajectory,&part)==MK_OK);
    part.t0_ns=part.duration_ns;
    for(unsigned joint=0;joint<2;++joint)part.coefficients[joint].value[2]=2.5e-7;
    assert(mk_trajectory_append_segment(trajectory,&part)==MK_OK);
    mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=2;
    for(unsigned joint=0;joint<2;++joint) {
        limits.derivative_claimed[joint]=7;limits.max_velocity[joint]=1;
        limits.max_acceleration[joint]=3;limits.max_jerk[joint]=79;
    }
    limits.executor_time_resolution_ns=1'000'000;limits.jerk_clock_step_window_ns=4'000'000;
    // Synthetic independent SI-coordinate allocations: a Cartesian allowance
    // must not become a shaft-radian allowance merely by sharing a trajectory.
    limits.acceleration_step_allocation[0]=1e-6;
    limits.acceleration_step_allocation[1]=1e-8;
    mk_validation_report report{};report.struct_size=sizeof(report);
    for(double numerical:{1e-12,1.0}) {
        limits.max_continuity_jump[2]=numerical;
        assert(mk_validate(trajectory,&limits,&report)==MK_OK);
        assert(report.checks[MK_CHECK_JERK].status==MK_CHECK_FAILED);
        assert(report.checks[MK_CHECK_JERK].joint==1);
        assert(report.checks[MK_CHECK_CONTINUITY].status==MK_CHECK_FAILED);
        assert(report.checks[MK_CHECK_CONTINUITY].joint==1);
    }
    std::swap(limits.acceleration_step_allocation[0],limits.acceleration_step_allocation[1]);
    assert(mk_validate(trajectory,&limits,&report)==MK_OK);
    assert(report.checks[MK_CHECK_JERK].status==MK_CHECK_FAILED);
    assert(report.checks[MK_CHECK_JERK].joint==0);
    limits.acceleration_step_allocation[0]=1e-6;
    limits.max_continuity_jump[2]=1e-12;
    assert(mk_validate(trajectory,&limits,&report)==MK_OK);
    assert(report.checks[MK_CHECK_JERK].status==MK_CHECK_PASSED);
    for(double invalid:{-1.0,std::numeric_limits<double>::infinity(),
            std::numeric_limits<double>::quiet_NaN()}) {
        limits.acceleration_step_allocation[0]=invalid;
        assert(mk_validate(trajectory,&limits,&report)==MK_ERROR_INVALID_ARGUMENT);
    }
    mk_trajectory_destroy(trajectory);

    // An unallocated row receives no short-cell jerk exception, even when
    // another row is allocated and the numerical C2 tolerance is very loose.
    assert(mk_trajectory_create(2,&trajectory)==MK_OK);
    part={};part.struct_size=sizeof(part);part.joint_count=2;part.degree=3;part.duration_ns=1;
    for(unsigned joint=0;joint<2;++joint)part.coefficients[joint].value[3]=80.0/6;
    assert(mk_trajectory_append_segment(trajectory,&part)==MK_OK);
    limits.executor_time_resolution_ns=1;limits.jerk_clock_step_window_ns=4;
    limits.acceleration_step_allocation[0]=1e-6;limits.acceleration_step_allocation[1]=0;
    limits.max_continuity_jump[2]=1;
    assert(mk_validate(trajectory,&limits,&report)==MK_OK);
    assert(report.checks[MK_CHECK_JERK].status==MK_CHECK_FAILED);
    assert(report.checks[MK_CHECK_JERK].joint==1);
    limits.jerk_clock_step_window_ns=0;
    assert(mk_validate(trajectory,&limits,&report)==MK_ERROR_INVALID_ARGUMENT);
    mk_trajectory_destroy(trajectory);
}

static void chunk_independent_clock_rounding() {
    // Exact arc-to-line seam from the published curved ZV router restart.
    // Its 2.99244e-9 acceleration difference is clock-sized even when the
    // chunk excludes the source's earlier, higher-jerk phases.
    mk_trajectory_handle trajectory{};assert(mk_trajectory_create(1,&trajectory)==MK_OK);
    mk_segment segment{};segment.struct_size=sizeof(segment);segment.joint_count=1;
    segment.degree=5;segment.duration_ns=10'550'785;
    const double coefficients[]={.5900002319502277,-4.38390636724616e-5,
        .00037689184110283004,.2808429470937456,-7.680221106056178,-352.1916964664954};
    std::copy(std::begin(coefficients),std::end(coefficients),segment.coefficients[0].value);
    assert(mk_trajectory_append_segment(trajectory,&segment)==MK_OK);
    segment.t0_ns=segment.duration_ns;segment.duration_ns=2'653'193;
    std::fill(std::begin(segment.coefficients[0].value),std::end(segment.coefficients[0].value),0.);
    segment.coefficients[0].value[0]=.59;
    assert(mk_trajectory_append_segment(trajectory,&segment)==MK_OK);
    mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=1;
    limits.derivative_claimed[0]=7;limits.max_velocity[0]=40./60;
    limits.max_acceleration[0]=3;limits.max_jerk[0]=6230.492165;
    mk_validation_report report{};report.struct_size=sizeof(report);
    assert(mk_validate(trajectory,&limits,&report)==MK_OK);
    assert(report.checks[MK_CHECK_JERK].status==MK_CHECK_PASSED);
    limits.max_jerk[0]=2.99; // Span jerk fits; its one-tick seam allowance does not.
    assert(mk_validate(trajectory,&limits,&report)==MK_OK);
    assert(report.checks[MK_CHECK_JERK].status==MK_CHECK_FAILED);
    assert(std::isinf(report.checks[MK_CHECK_JERK].value));
    mk_trajectory_destroy(trajectory);
}

static void source_segment_derivative_enclosures() {
    mk_segment segment{};segment.struct_size=sizeof(segment);
    segment.joint_count=2;segment.degree=3;segment.duration_ns=1'000'000'000;
    segment.coefficients[0].value[0]=1e15;
    segment.coefficients[0].value[2]=.5;
    segment.coefficients[0].value[3]=-1.0/3;
    segment.coefficients[1].value[0]=-1e15;
    motionkit::SegmentDerivativeBounds bound{};
    assert(motionkit::bound_segment_derivatives(segment,bound));
    assert(bound[0][0]>=.25L && bound[0][0]<.25000000001L);
    assert(bound[0][1]>=1 && bound[0][1]<1.00000000001L);
    assert(bound[0][2]>1.99999999999L && bound[0][2]<2.00000000001L);
    for(auto value:bound[1])assert(value==0);
    for(unsigned sample=0;sample<=1000;++sample) {
        const long double t=sample/1000.L;
        assert(std::abs(t-t*t)<=bound[0][0]);
        assert(std::abs(1-2*t)<=bound[0][1]);
    }
    // A tiny, translated source cell must not differentiate its large origin.
    segment.duration_ns=1;
    segment.coefficients[0].value[1]=.1;
    segment.coefficients[0].value[2]=0;
    segment.coefficients[0].value[3]=79.5/6;
    assert(motionkit::bound_segment_derivatives(segment,bound));
    assert(bound[0][0]>=.1L && bound[0][0]<.100000001L);
    assert(bound[0][1]>=79.5e-9L && bound[0][1]<79.500001e-9L);
    assert(bound[0][2]>=79.5L && bound[0][2]<79.500000001L);
    const auto saved=bound;
    segment.coefficients[0].value[0]=std::nan("");
    assert(!motionkit::bound_segment_derivatives(segment,bound) && bound==saved);
    segment.coefficients[0].value[0]=0;segment.duration_ns=-1;
    assert(!motionkit::bound_segment_derivatives(segment,bound) && bound==saved);
    segment.t0_ns=INT64_MAX;segment.duration_ns=1;
    assert(!motionkit::bound_segment_derivatives(segment,bound) && bound==saved);
    segment.t0_ns=0;
    segment.duration_ns=INT64_MAX;segment.coefficients[0].value[3]=1e308;
    // Long-double hosts may still enclose this finite polynomial; double-only
    // hosts refuse overflow instead of returning an unbounded certificate.
    if(motionkit::bound_segment_derivatives(segment,bound))
        for(auto value:bound[0])assert(std::isfinite(value));
    else assert(bound==saved);
}

static void quadratic_source_clock_reserve() {
    // Captured from the published CAM pocket. Padding a cubic to degree five
    // must not replace its interior velocity maximum by a looser control hull.
    mk_segment segment{};segment.struct_size=sizeof(segment);segment.joint_count=1;
    segment.degree=5;segment.duration_ns=8'081'016;
    const double coefficients[]={.011446035688771722,.013307071512998363,
        .018098666305605221,-1.4931015527094793,0,0};
    std::copy(std::begin(coefficients),std::end(coefficients),segment.coefficients[0].value);
    motionkit::SegmentDerivativeBounds bound{};
    assert(motionkit::bound_segment_derivatives(segment,bound));
    assert(bound[0][0]>.01338019931899L && bound[0][0]<.01338019931901L);
    const auto combined=bound[0][2]+3*3.2500000002003819L*bound[0][1]+
        17.055555636907108L*bound[0][0];
    const auto physical=9.5492965855137211L;
    assert(combined<physical*(1-.001L-512*std::numeric_limits<double>::epsilon()));
    for(unsigned sample=0;sample<=1000;++sample) {
        const long double t=segment.duration_ns*1e-9L*sample/1000;
        const auto velocity=coefficients[1]+t*(2*coefficients[2]+t*3*coefficients[3]);
        assert(std::abs(velocity)<=bound[0][0]);
    }
}

int main() {
    quadratic_source_clock_reserve();
    source_segment_derivative_enclosures();
    bounded_clock_step_jerk();
    allocated_acceleration_seams_between_long_pieces();
    independent_clock_coordinate_allocations();
    chunk_independent_clock_rounding();
    jerk_includes_joins_and_unclaimed_measurements();
    start_at_limit_admitted_once();
    continuity_position_units_and_origin();
    velocity_extremum_and_plan_rejection();
    position_extremum_between_samples();
    padded_polynomial_extrema();
    quintic_quartic_critical_point();
    explicit_quantization_tolerance();
    executor_resolution_and_tolerance_cap();
    zero_origin_real_overshoot_fails();
    nonfinite_extrema_rejected();
    task_space_slot_writer();
    execution_certificate_parity();
#ifndef __EMSCRIPTEN__
    // This single-threaded Node target has no pthread worker pool.
    plans_across_threads();
#endif
}
