#include "motionkit.h"

#include <cassert>
#include <cmath>
#include <limits>

namespace {

void conservative_position_intervals() {
    mk_trajectory_handle trajectory{};
    assert(mk_trajectory_create(2, &trajectory) == MK_OK);
    mk_segment segment{};
    segment.struct_size = sizeof(segment);
    segment.duration_ns = 1'000'000'000;
    segment.degree = 5;
    segment.joint_count = 2;
    // An interior peak invisible at the two endpoints, and a quintic with
    // substantial cancellation. Check actual executor evaluations too.
    segment.coefficients[0].value[1] = 4;
    segment.coefficients[0].value[2] = -4;
    const double power[] = {2, -60, 200, -300, 200, -40};
    for (int i=0;i<6;++i) segment.coefficients[1].value[i]=power[i];
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
    mk_position_bounds bounds{}; bounds.struct_size=sizeof(bounds);
    assert(mk_trajectory_position_bounds(trajectory,0,1'000'000'000,&bounds)==MK_OK);
    assert(bounds.joint_count==2 && bounds.lower[0]<=0 && bounds.upper[0]>=1);
    for (int window=0;window<20;++window) {
        const int64_t start=window*50'000'000LL, end=start+50'000'000;
        assert(mk_trajectory_position_bounds(trajectory,start,end,&bounds)==MK_OK);
        for (int sample=0;sample<=100;++sample) {
            mk_trajectory_state state{};state.struct_size=sizeof(state);
            assert(mk_trajectory_evaluate(trajectory,start+(end-start)*sample/100,&state)==MK_OK);
            for (int joint=0;joint<2;++joint)
                assert(state.position[joint]>=bounds.lower[joint] && state.position[joint]<=bounds.upper[joint]);
        }
    }
    assert(mk_trajectory_position_bounds(trajectory,500'000'000,500'000'000,&bounds)==MK_OK);
    assert(bounds.lower[0]<=1 && bounds.upper[0]>=1 && bounds.upper[0]-bounds.lower[0]<1e-10);
    // Both sides of a discontinuous boundary belong to its closed interval.
    segment.t0_ns=1'000'000'000;segment.degree=0;
    segment.coefficients[0].value[0]=-3;segment.coefficients[1].value[0]=100;
    assert(mk_trajectory_append_segment(trajectory,&segment)==MK_OK);
    assert(mk_trajectory_position_bounds(trajectory,1'000'000'000,1'000'000'000,&bounds)==MK_OK);
    assert(bounds.lower[0]<=-3 && bounds.upper[0]>=0 && bounds.upper[1]>=100);
    assert(mk_trajectory_position_bounds(trajectory,-1,0,&bounds)==MK_ERROR_INVALID_ARGUMENT);
    assert(mk_trajectory_position_bounds(trajectory,1,0,&bounds)==MK_ERROR_INVALID_ARGUMENT);
    assert(mk_trajectory_position_bounds(trajectory,0,2'000'000'001,&bounds)==MK_ERROR_INVALID_ARGUMENT);
    bounds.struct_size=0;
    assert(mk_trajectory_position_bounds(trajectory,0,1,&bounds)==MK_ERROR_INVALID_ARGUMENT);
    mk_trajectory_destroy(trajectory);
    bounds.struct_size=sizeof(bounds);
    assert(mk_trajectory_position_bounds(trajectory,0,1,&bounds)==MK_ERROR_INVALID_HANDLE);
}

void near(double actual, double expected) {
    assert(std::abs(actual - expected) <= 1e-12);
}

void cubic_and_boundaries() {
    mk_trajectory_handle trajectory{};
    assert(mk_trajectory_create(1, &trajectory) == MK_OK);
    mk_segment segment{};
    segment.struct_size = sizeof(segment);
    segment.t0_ns = 0;
    segment.duration_ns = 1'000'000'000;
    segment.degree = 3;
    segment.joint_count = 1;
    segment.coefficients[0].value[0] = 1.0;
    segment.coefficients[0].value[1] = 2.0;
    segment.coefficients[0].value[2] = 3.0;
    segment.coefficients[0].value[3] = 4.0;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
    mk_trajectory_state state{};
    state.struct_size = sizeof(state);
    assert(mk_trajectory_evaluate(trajectory, 500'000'000, &state) == MK_OK);
    near(state.position[0], 3.25);
    near(state.velocity[0], 8.0);
    near(state.acceleration[0], 18.0);
    near(state.jerk[0], 24.0);

    segment.t0_ns = 1'000'000'000;
    segment.degree = 1;
    segment.coefficients[0].value[0] = 10.0;
    segment.coefficients[0].value[1] = -2.0;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
    assert(mk_trajectory_evaluate(trajectory, 1'000'000'000, &state) == MK_OK);
    near(state.position[0], 10.0);
    near(state.velocity[0], -2.0);
    mk_continuity continuity{};
    continuity.struct_size = sizeof(continuity);
    assert(mk_trajectory_boundary_continuity(trajectory, 0, &continuity) == MK_OK);
    near(continuity.c0_jump, 0.0); // First cubic ends at 10.
    near(continuity.c1_jump, 22.0); // Its end velocity is 20.
    near(continuity.c2_jump, 30.0);
    int64_t duration = 0;
    uint32_t segment_count = 0;
    assert(mk_trajectory_duration_ns(trajectory, &duration) == MK_OK);
    assert(duration == 2'000'000'000);
    assert(mk_trajectory_segment_count(trajectory, &segment_count) == MK_OK);
    assert(segment_count == 2);
    mk_trajectory_destroy(trajectory);
}

void samples_and_rejections() {
    mk_sample samples[3]{};
    for (auto &sample : samples) {
        sample.struct_size = sizeof(sample);
        sample.joint_count = 1;
    }
    samples[0].position[0] = 0.0;
    samples[1].time_ns = 1'000'000'000;
    samples[1].position[0] = 2.0;
    samples[2].time_ns = 2'000'000'000;
    samples[2].position[0] = 5.0;
    mk_trajectory_handle trajectory{};
    assert(mk_trajectory_from_samples(1, samples, 3, &trajectory) == MK_OK);
    mk_trajectory_state state{};
    state.struct_size = sizeof(state);
    assert(mk_trajectory_evaluate(trajectory, 500'000'000, &state) == MK_OK);
    near(state.position[0], 1.0);
    near(state.velocity[0], 2.0);
    near(state.acceleration[0], 0.0);
    assert(mk_trajectory_evaluate(trajectory, 1'000'000'000, &state) == MK_OK);
    near(state.velocity[0], 3.0); // Right-continuous at the knot.
    mk_trajectory_destroy(trajectory);

    assert(mk_trajectory_create(1, &trajectory) == MK_OK);
    mk_segment segment{};
    segment.struct_size = sizeof(segment);
    segment.joint_count = 1;
    segment.duration_ns = 1;
    segment.degree = 1;
    segment.coefficients[0].value[0] = std::numeric_limits<double>::quiet_NaN();
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_ERROR_INVALID_ARGUMENT);
    segment.coefficients[0].value[0] = 0.0;
    segment.duration_ns = 0;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_ERROR_INVALID_ARGUMENT);
    segment.duration_ns = -1;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_ERROR_INVALID_ARGUMENT);
    segment.duration_ns = 1;
    segment.degree = 6;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_ERROR_INVALID_ARGUMENT);
    segment.degree = 1;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
    segment.t0_ns = 2;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_ERROR_INVALID_ARGUMENT);
    mk_trajectory_destroy(trajectory);
}

void path_derivative_estimate_selects_segment_degree() {
    mk_trajectory_handle trajectory{};
    assert(mk_trajectory_create(1, &trajectory) == MK_OK);
    mk_segment segment{};
    segment.struct_size = sizeof(segment);
    segment.duration_ns = 100'000'000;
    segment.degree = 1;
    segment.joint_count = 1;
    segment.coefficients[0].value[1] = 1.0;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
    segment.t0_ns = 100'000'000;
    segment.coefficients[0].value[0] = 0.1;
    segment.coefficients[0].value[1] = 0.0;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
    mk_path_derivative_estimate estimate{};
    estimate.struct_size = sizeof(estimate);
    assert(mk_trajectory_estimate_path_derivatives(trajectory, 50'000'000,
        100'000'000, &estimate) == MK_OK);
    near(estimate.velocity[0], 1.0);
    near(estimate.acceleration[0], -10.0);
    mk_trajectory_destroy(trajectory);

    assert(mk_trajectory_create(1, &trajectory) == MK_OK);
    segment = {};
    segment.struct_size = sizeof(segment);
    segment.duration_ns = 1'000'000'000;
    segment.degree = 2;
    segment.joint_count = 1;
    segment.coefficients[0].value[2] = 0.5;
    assert(mk_trajectory_append_segment(trajectory, &segment) == MK_OK);
    assert(mk_trajectory_estimate_path_derivatives(trajectory, 200'000'000,
        100'000'000, &estimate) == MK_OK);
    near(estimate.velocity[0], 0.2);
    near(estimate.acceleration[0], 1.0);
    mk_trajectory_destroy(trajectory);
}

} // namespace

int main() {
    conservative_position_intervals();
    cubic_and_boundaries();
    samples_and_rejections();
    path_derivative_estimate_selects_segment_degree();
}
