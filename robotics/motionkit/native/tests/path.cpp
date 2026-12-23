#include "motionkit.h"

#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <initializer_list>
#include <vector>

int main() {
    {
        // A two-nanosecond piece meets a much longer piece. Per-piece
        // idempotence used to retain the first follower row but reproject the
        // second, introducing a C2 jump that makes finite jerk impossible.
        // A second follower verifies the closure through dependent rows.
        mk_trajectory_handle source{},projected{};
        assert(mk_trajectory_create(3,&source)==MK_OK);
        for(int index=0;index<2;++index) {
            mk_segment piece{};piece.struct_size=sizeof(piece);piece.joint_count=3;piece.degree=2;
            piece.t0_ns=index ? 2 : 0;piece.duration_ns=index ? 20'000'000 : 2;
            const double start=index ? 2e-9 : 0;
            piece.coefficients[0].value[0]=4e-23*start*start;
            piece.coefficients[0].value[1]=8e-23*start;
            piece.coefficients[0].value[2]=4e-23;
            assert(mk_trajectory_append_segment(source,&piece)==MK_OK);
        }
        const uint32_t followers[]={1,2},leaders[]={0,1};
        const double ratios[]={1,1},offsets[]={0,0};
        assert(mk_project_couplings(source,followers,leaders,ratios,offsets,2,&projected)==MK_OK);
        for(unsigned index=0;index<2;++index) {
            mk_segment piece{};piece.struct_size=sizeof(piece);
            assert(mk_trajectory_get_segment(projected,index,&piece)==MK_OK);
            for(unsigned joint=1;joint<3;++joint)for(unsigned degree=0;degree<3;++degree)
                assert(piece.coefficients[joint].value[degree]==piece.coefficients[0].value[degree]);
        }
        mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=3;
        for(unsigned joint=0;joint<3;++joint) {
            limits.derivative_claimed[joint]=7;limits.max_velocity[joint]=1e-20;
            limits.max_acceleration[joint]=1e-20;limits.max_jerk[joint]=1e-20;
        }
        mk_validation_report report{};report.struct_size=sizeof(report);
        assert(mk_validate(projected,&limits,&report)==MK_OK);
        assert(report.checks[MK_CHECK_JERK].status==MK_CHECK_PASSED);
        mk_trajectory_destroy(source);mk_trajectory_destroy(projected);
    }
    {
        // A direct affine composition can represent a stationary CoreXY row
        // exactly while its moving leaders differ by arithmetic roundoff.
        mk_trajectory_handle source{},projected{};
        assert(mk_trajectory_create(3,&source)==MK_OK);
        for(unsigned i=0;i<2;++i) {
            mk_segment segment{};segment.struct_size=sizeof(segment);
            segment.joint_count=3;segment.degree=3;
            segment.t0_ns=i*1000000000LL;segment.duration_ns=1000000000LL;
            segment.coefficients[0].value[0]=i?1.5:0.0;
            segment.coefficients[1].value[0]=i?std::nextafter(std::nextafter(1.5,2.0),2.0):0.0;
            segment.coefficients[0].value[1]=i?2.0:1.0;
            segment.coefficients[1].value[1]=i?std::nextafter(2.0,3.0):std::nextafter(std::nextafter(1.0,2.0),2.0);
            segment.coefficients[0].value[2]=segment.coefficients[1].value[2]=0.5;
            segment.coefficients[1].value[3]=i?2e-16:1e-16;
            assert(mk_trajectory_append_segment(source,&segment)==MK_OK);
        }
        const uint32_t followers[]={2,2},leaders[]={0,1};
        const double ratios[]={1,-1},offsets[]={0,0};
        assert(mk_project_couplings(source,followers,leaders,ratios,offsets,2,&projected)==MK_OK);
        mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=3;
        for(unsigned j=0;j<3;++j) {
            limits.derivative_claimed[j]=7;
            limits.max_velocity[j]=4;limits.max_acceleration[j]=2;limits.max_jerk[j]=1;
        }
        mk_validation_report report{};report.struct_size=sizeof(report);
        assert(mk_validate(projected,&limits,&report)==MK_OK);
        assert(report.checks[MK_CHECK_JERK].status!=MK_CHECK_FAILED);
        mk_segment first{};first.struct_size=sizeof(first);
        assert(mk_trajectory_get_segment(projected,0,&first)==MK_OK);
        assert(first.coefficients[2].value[1]==0);
        mk_trajectory_destroy(projected);mk_trajectory_destroy(source);
    }
    mk_path_sample samples[3]{};
    for (int i = 0; i < 3; ++i) {
        samples[i].struct_size = sizeof(mk_path_sample);
        samples[i].s = static_cast<double>(i);
        samples[i].joint_count = 2;
        // A sampled parabolic path; the second joint stays linear.
        samples[i].position[0] = samples[i].s * samples[i].s;
        samples[i].first[0] = 2.0 * samples[i].s;
        samples[i].second[0] = 2.0;
        samples[i].second_before[0] = 2.0;
        samples[i].position[1] = samples[i].s;
        samples[i].first[1] = 1.0;
    }
    mk_path_handle path{};
    assert(mk_path_create(samples, 3, &path) == MK_OK);

    mk_time_stage stages[2]{};
    for (auto &stage : stages) stage.struct_size = sizeof(mk_time_stage);
    stages[0].start_ns = 0;
    stages[0].duration_ns = 1'000'000'000;
    stages[0].start_s = 0.0;
    stages[0].speed = 0.5;
    stages[0].acceleration = 1.0;
    stages[1].start_ns = 1'000'000'000;
    stages[1].duration_ns = 1'000'000'000;
    stages[1].start_s = 1.0;
    stages[1].speed = 1.5;
    stages[1].acceleration = -1.0;
    mk_time_law_handle law{};
    assert(mk_time_law_create(stages, 2, &law) == MK_OK);
    double time = -1;
    assert(mk_path_distance_to_time(law, 1.0, &time) == MK_OK);
    assert(time == 1.0);
    assert(mk_path_distance_to_time(law, 2.0, &time) == MK_OK);
    assert(time == 2.0);

    // The closed-form inverse: s(0.5) = 0.5*0.5 + 0.5*0.25, s(1.5) = 1 + 1.5*0.5 - 0.5*0.25; times outside clamp.
    const double query[7] = {0.0, 0.5, 1.0, 1.5, 2.0, 5.0, -1.0};
    const double wanted[7] = {0.0, 0.375, 1.0, 1.625, 2.0, 2.0, 0.0};
    double reached[7] = {};
    assert(mk_path_times_to_distances(law, query, 7, reached) == MK_OK);
    for (int i = 0; i < 7; ++i) assert(std::abs(reached[i] - wanted[i]) < 1e-12);
    for (int i = 0; i < 5; ++i) {
        assert(mk_path_distance_to_time(law, reached[i], &time) == MK_OK);
        assert(std::abs(time - query[i]) < 1e-9); // round trip through the forward map
    }
    const double not_finite[1] = {std::nan("")};
    assert(mk_path_times_to_distances(law, not_finite, 1, reached) == MK_ERROR_INVALID_ARGUMENT);
    assert(mk_path_times_to_distances(law, nullptr, 1, reached) == MK_ERROR_INVALID_ARGUMENT);
    assert(mk_path_times_to_distances(law, query, 0, nullptr) == MK_OK);
    mk_time_law_handle missing{};
    missing.id = 0xffffff;
    assert(mk_path_times_to_distances(missing, query, 7, reached) == MK_ERROR_INVALID_HANDLE);

    mk_trajectory_handle tight{}, loose{};
    assert(mk_path_lower(path, law, 1e-6, &tight) == MK_OK);
    assert(mk_path_lower(path, law, 1e-2, &loose) == MK_OK);
    uint32_t tight_count = 0, loose_count = 0;
    assert(mk_trajectory_segment_count(tight, &tight_count) == MK_OK);
    assert(mk_trajectory_segment_count(loose, &loose_count) == MK_OK);
    assert(tight_count >= loose_count);
    mk_trajectory_state state{};
    state.struct_size = sizeof(state);
    for (int i = 0; i <= 200; ++i) {
        const int64_t ns = i * 10'000'000LL;
        const double t = static_cast<double>(ns) * 1e-9;
        const double s = t <= 1.0 ? 0.5 * t + 0.5 * t * t :
            1.0 + 1.5 * (t - 1.0) - 0.5 * (t - 1.0) * (t - 1.0);
        assert(mk_trajectory_evaluate(tight, ns, &state) == MK_OK);
        assert(std::abs(state.position[0] - s * s) <= 1e-6);
        assert(std::abs(state.position[1] - s) <= 1e-6);
    }
    mk_trajectory_destroy(tight);
    mk_trajectory_destroy(loose);
    mk_time_law_destroy(law);
    mk_path_destroy(path);

    // A rounded stopping endpoint may exceed its zero by at most one tick
    // of the actual acceleration. A fixed nm/s allowance admits many ticks
    // of reversal on slow moves and is not clock quantization.
    mk_time_stage rounded_stop{};
    rounded_stop.struct_size = sizeof(rounded_stop);
    rounded_stop.duration_ns = 1'000'000'000;
    rounded_stop.speed = 0.1;
    rounded_stop.acceleration = -0.100000004;
    assert(mk_time_law_create(&rounded_stop, 1, &law) == MK_ERROR_INVALID_ARGUMENT);
    rounded_stop.acceleration=-0.10000000005;
    assert(mk_time_law_create(&rounded_stop, 1, &law) == MK_OK);
    mk_time_law_destroy(law);

    mk_path_sample straight[2]{};
    for (int i = 0; i < 2; ++i) {
        straight[i].struct_size = sizeof(straight[i]);
        straight[i].joint_count = 1;
        straight[i].s = static_cast<double>(i);
        straight[i].position[0] = straight[i].s;
        straight[i].first[0] = 1.0;
    }
    assert(mk_path_create(straight, 2, &path) == MK_OK);
    const double velocity_limit[1] = {0.4};
    const double acceleration_limit[1] = {1.0};
    mk_trajectory_handle timed_trajectory{};
    assert(mk_time_path(path, velocity_limit, acceleration_limit, 1,
        nullptr, 0, 0.0, 0.0, 1e-6, 0, nullptr, &law, &timed_trajectory) == MK_OK);
    assert(timed_trajectory.id != 0);
    mk_trajectory_state timed_state{};
    timed_state.struct_size = sizeof(timed_state);
    assert(mk_trajectory_evaluate(timed_trajectory, 0, &timed_state) == MK_OK);
    assert(std::abs(timed_state.position[0]) < 1e-9);
    assert(mk_path_distance_to_time(law, 1.0, &time) == MK_OK);
    assert(time > 2.8 && time < 3.1); // 0.4 m/s cruise, 1 m/s² ramps.
    uint32_t binding_count = 0;
    assert(mk_time_law_binding_count(law, &binding_count) == MK_OK);
    assert(binding_count > 0);
    bool velocity_bound = false;
    for (uint32_t i = 0; i < binding_count; ++i) {
        mk_timing_binding binding{};
        binding.struct_size = sizeof(binding);
        assert(mk_time_law_get_binding(law, i, &binding) == MK_OK);
        if (binding.kind == MK_TIMING_BINDING_JOINT_VELOCITY && binding.joint == 0)
            velocity_bound = true;
    }
    assert(velocity_bound);
    mk_trajectory_destroy(timed_trajectory);
    mk_time_law_destroy(law);
    const double boundary_velocity_limit[1] = {0.2};
    mk_timing_report strict_report{};
    assert(mk_time_path(path, boundary_velocity_limit, acceleration_limit, 1,
        nullptr, 0, 0.15, 0.15, 1e-8, 1, &strict_report, &law, &tight) == MK_OK);
    assert(strict_report.adjustments==0 && strict_report.derivative==0);
    mk_trajectory_state moving_boundary{};
    moving_boundary.struct_size = sizeof(moving_boundary);
    assert(mk_trajectory_evaluate(tight, 0, &moving_boundary) == MK_OK);
    assert(std::abs(moving_boundary.velocity[0] - 0.15) < 1e-7);
    assert(mk_path_distance_to_time(law, 1.0, &time) == MK_OK);
    assert(mk_trajectory_evaluate(tight,
        static_cast<int64_t>(std::llround(time * 1e9)), &moving_boundary) == MK_OK);
    assert(std::abs(moving_boundary.velocity[0] - 0.15) < 1e-7);
    mk_trajectory_destroy(tight);
    mk_time_law_destroy(law);
    mk_path_destroy(path);

    // A quarter circle is represented by a C2 Hermite span. A quadratic
    // time law raises its degree above five, exercising adaptive lowering.
    mk_path_sample circle[2]{};
    const double half_pi = std::acos(-1.0) * 0.5;
    for (int i = 0; i < 2; ++i) {
        auto &point = circle[i];
        point.struct_size = sizeof(point);
        point.joint_count = 2;
        point.s = static_cast<double>(i);
        const double angle = half_pi * point.s;
        point.position[0] = std::cos(angle);
        point.position[1] = std::sin(angle);
        point.first[0] = -half_pi * std::sin(angle);
        point.first[1] = half_pi * std::cos(angle);
        point.second[0] = -half_pi * half_pi * std::cos(angle);
        point.second[1] = -half_pi * half_pi * std::sin(angle);
        point.second_before[0] = point.second[0];
        point.second_before[1] = point.second[1];
    }
    assert(mk_path_create(circle, 2, &path) == MK_OK);
    mk_time_stage ramp{};
    ramp.struct_size = sizeof(ramp);
    ramp.duration_ns = 1'000'000'000;
    ramp.speed = 0.5;
    ramp.acceleration = 1.0;
    assert(mk_time_law_create(&ramp, 1, &law) == MK_OK);
    assert(mk_path_lower(path, law, 1e-10, &tight) == MK_OK);
    assert(mk_path_lower(path, law, 1e-3, &loose) == MK_OK);
    assert(mk_trajectory_segment_count(tight, &tight_count) == MK_OK);
    assert(mk_trajectory_segment_count(loose, &loose_count) == MK_OK);
    assert(tight_count > loose_count);
    mk_limits limits{};
    limits.struct_size = sizeof(limits);
    limits.joint_count = 2;
    for (int joint = 0; joint < 2; ++joint) {
        limits.max_velocity[joint] = (limits.derivative_claimed[joint] |= 1, 10.0);
        limits.max_acceleration[joint] = (limits.derivative_claimed[joint] |= 2, 20.0);
    }
    mk_validation_report report{};
    report.struct_size = sizeof(report);
    assert(mk_validate(tight, &limits, &report) == MK_OK);
    assert(report.checks[MK_CHECK_VELOCITY].status == MK_CHECK_PASSED);
    assert(report.checks[MK_CHECK_ACCELERATION].status == MK_CHECK_PASSED);
    for (int i = 0; i <= 100; ++i) {
        const int64_t ns = i * 10'000'000LL;
        const double t = static_cast<double>(ns) * 1e-9;
        const double angle = half_pi * (0.5 * t + 0.5 * t * t);
        assert(mk_trajectory_evaluate(tight, ns, &state) == MK_OK);
        // Analytic circle error includes the authored Hermite approximation.
        assert(std::abs(state.position[0] - std::cos(angle)) < 3e-4);
        assert(std::abs(state.position[1] - std::sin(angle)) < 3e-4);
    }
    mk_trajectory_destroy(tight);
    mk_trajectory_destroy(loose);
    mk_time_law_destroy(law);
    ramp.speed = 1.0;
    ramp.acceleration = 0.0;
    assert(mk_time_law_create(&ramp, 1, &law) == MK_OK);
    assert(mk_path_lower(path, law, 1e-10, &tight) == MK_OK);
    assert(mk_trajectory_segment_count(tight, &tight_count) == MK_OK);
    assert(tight_count == 1); // A quintic q(s) under linear s(t) is exact.
    mk_trajectory_destroy(tight);
    mk_time_law_destroy(law);
    mk_path_destroy(path);

    // A line that turns into a parabola at s = 1: the second derivative jumps
    // there, and each span keeps its own, so both stay exact.
    mk_path_sample kinked[3]{};
    const double kink_position[3] = {0.0, 1.0, 3.0}, kink_first[3] = {1.0, 1.0, 3.0};
    const double kink_before[3] = {0.0, 0.0, 2.0}, kink_after[3] = {0.0, 2.0, 2.0};
    for (int i = 0; i < 3; ++i) {
        kinked[i].struct_size = sizeof(mk_path_sample);
        kinked[i].joint_count = 1;
        kinked[i].s = static_cast<double>(i);
        kinked[i].position[0] = kink_position[i];
        kinked[i].first[0] = kink_first[i];
        kinked[i].second[0] = kink_after[i];
        kinked[i].second_before[0] = kink_before[i];
    }
    assert(mk_path_create(kinked, 3, &path) == MK_OK);
    const double kink_velocity[1] = {1.0}, kink_acceleration[1] = {2.0};
    mk_trajectory_handle kink_trajectory{};
    assert(mk_time_path(path,kink_velocity,kink_acceleration,1,nullptr,0,
        0,0,1e-9,1,&strict_report,&law,&kink_trajectory)==MK_ERROR_GENERATION);
    assert(!law.id && !kink_trajectory.id && strict_report.adjustments==0);
    assert(strict_report.joint==0 && strict_report.derivative==1 && strict_report.value>strict_report.limit);
    assert(strict_report.sustainable_scale>0 && strict_report.sustainable_scale<1);
    assert(mk_time_path(path, kink_velocity, kink_acceleration, 1, nullptr, 0,
        0.0, 0.0, 1e-9, 0, nullptr, &law, &kink_trajectory) == MK_OK);
    for (double at : {0.5, 1.5, 1.9}) {
        double seconds = 0.0;
        assert(mk_path_distance_to_time(law, at, &seconds) == MK_OK);
        mk_trajectory_state kink_state{};
        kink_state.struct_size = sizeof(kink_state);
        assert(mk_trajectory_evaluate(kink_trajectory,
            static_cast<int64_t>(std::llround(seconds * 1e9)), &kink_state) == MK_OK);
        const double expected = at <= 1.0 ? at : at + (at - 1.0) * (at - 1.0);
        assert(std::abs(kink_state.position[0] - expected) < 1e-6);
    }
    mk_trajectory_destroy(kink_trajectory);
    mk_time_law_destroy(law);
    mk_path_destroy(path);

    // A long straight rapid sampled every 2 mm, as a CNC Z move is: the knots
    // accumulate rounding, and the timed law must still end where the path does.
    std::vector<mk_path_sample> rapid(101);
    double distance = 0.0;
    for (size_t i = 0; i < rapid.size(); ++i) {
        rapid[i] = mk_path_sample{};
        rapid[i].struct_size = sizeof(mk_path_sample);
        rapid[i].joint_count = 3;
        rapid[i].s = i + 1 == rapid.size() ? 0.2 : distance;
        rapid[i].position[2] = -rapid[i].s;
        rapid[i].first[2] = -1.0;
        distance += 0.002;
    }
    assert(mk_path_create(rapid.data(), static_cast<uint32_t>(rapid.size()), &path) == MK_OK);
    const double axis_velocity[3] = {0.08, 0.08, 0.04};
    const double axis_acceleration[3] = {0.5, 0.4, 0.3};
    std::vector<double> rapid_caps(rapid.size() - 1, 0.08);
    mk_trajectory_handle rapid_trajectory{};
    assert(mk_time_path(path, axis_velocity, axis_acceleration, 3, rapid_caps.data(),
        static_cast<uint32_t>(rapid_caps.size()), 0.0, 0.0, 1e-6, 0, nullptr, &law,
        &rapid_trajectory) == MK_OK);
    mk_trajectory_destroy(rapid_trajectory);
    mk_time_law_destroy(law);
    mk_path_destroy(path);

    // RF10: make direction-turn sampling dominate profile sampling. The weak first axis bounds
    // path acceleration, while the second axis has a low velocity limit and ample acceleration.
    // In velocity-normalized coordinates (1, 20(s-1)) turns 2*atan(20) > 3 radians
    // over this single quadratic span. The profile criterion asks for fewer than two stages;
    // MAX_STAGE_TURN=0.6 must supply six, even with nonzero entry and exit speeds.
    {
        mk_path_sample turning[2]{};
        for (int i = 0; i < 2; ++i) {
            auto &q = turning[i];
            q.struct_size = sizeof(q);
            q.joint_count = 2;
            q.s = 2.0 * i;
            q.position[0] = q.s;
            q.first[0] = 1.0;
            q.position[1] = (q.s - 1.0) * (q.s - 1.0);
            q.first[1] = 2.0 * (q.s - 1.0);
            q.second[1] = q.second_before[1] = 2.0;
        }
        assert(mk_path_create(turning, 2, &path) == MK_OK);
        const double v[2] = {1.0, 0.1}, a[2] = {1e-5, 100.0};
        const double feed[1] = {1.0};
        mk_timing_report report{};
        mk_trajectory_handle trajectory{};
        assert(mk_time_path(path, v, a, 2, feed, 1, 0.045, 0.045, 1e-9, 1,
            &report, &law, &trajectory) == MK_OK);
        assert(report.adjustments == 0);
        uint32_t count = 0;
        assert(mk_time_law_binding_count(law, &count) == MK_OK);
        assert(count == 6);
        mk_limits limits{};
        limits.struct_size = sizeof(limits);
        limits.joint_count = 2;
        for (int j = 0; j < 2; ++j) {
            limits.derivative_claimed[j] = 3u;
            limits.max_velocity[j] = v[j];
            limits.max_acceleration[j] = a[j];
        }
        mk_validation_report validation{};
        validation.struct_size = sizeof(validation);
        assert(mk_validate(trajectory, &limits, &validation) == MK_OK);
        assert(validation.checks[MK_CHECK_ACCELERATION].value < 0.81);
        mk_trajectory_destroy(trajectory);
        mk_time_law_destroy(law);
        mk_path_destroy(path);
    }

    // A printer's tightest corner, a 135 degree arc of 50 um radius sampled a quarter radian apart: ten spans of 12 um
    // that the speed profile and the collocation resolve with a few stages each, where a fixed 32 gave 320 of 0.4 um.
    // The law passes at once, and keeps its stage count to a quarter of that. A coarser grid reaches more of the limit
    // between its points (2.3 % over the planned 0.8 of it with 32 stages a span, 12 % here): it stays under 0.92.
    {
        const double radius = 5e-5, sweep = 0.75 * 3.14159265358979323846;
        const int spans = 10;
        std::vector<mk_path_sample> arc(spans + 1);
        for (int i = 0; i <= spans; ++i) {
            auto &q = arc[static_cast<size_t>(i)];
            q = mk_path_sample{};
            q.struct_size = sizeof(q);
            q.joint_count = 2;
            const double phi = sweep * i / spans;
            q.s = radius * phi;
            q.position[0] = radius * std::sin(phi);
            q.position[1] = radius * (1.0 - std::cos(phi));
            q.first[0] = std::cos(phi);
            q.first[1] = std::sin(phi);
            q.second[0] = q.second_before[0] = -std::sin(phi) / radius;
            q.second[1] = q.second_before[1] = std::cos(phi) / radius;
        }
        assert(mk_path_create(arc.data(), static_cast<uint32_t>(arc.size()), &path) == MK_OK);
        const double corner_velocity[2] = {0.25, 0.25}, corner_acceleration[2] = {12.5, 12.5};
        const std::vector<double> feed(arc.size() - 1, 0.06);
        mk_timing_report corner_report{};
        mk_trajectory_handle corner_trajectory{};
        assert(mk_time_path(path, corner_velocity, corner_acceleration, 2, feed.data(),
            static_cast<uint32_t>(feed.size()), 0.0, 0.0, 1e-9, 1, &corner_report, &law,
            &corner_trajectory) == MK_OK);
        assert(corner_report.adjustments == 0);
        uint32_t stage_count = 0;
        assert(mk_time_law_binding_count(law, &stage_count) == MK_OK);
        mk_limits corner_limits{};
        corner_limits.struct_size = sizeof(corner_limits);
        corner_limits.joint_count = 2;
        for (int j = 0; j < 2; ++j) {
            corner_limits.derivative_claimed[j] = 3u;
            corner_limits.max_velocity[j] = corner_velocity[j];
            corner_limits.max_acceleration[j] = corner_acceleration[j];
        }
        mk_validation_report corner_validation{};
        corner_validation.struct_size = sizeof(corner_validation);
        assert(mk_validate(corner_trajectory, &corner_limits, &corner_validation) == MK_OK);
        assert(corner_validation.checks[MK_CHECK_ACCELERATION].status == MK_CHECK_PASSED);
        assert(corner_validation.checks[MK_CHECK_ACCELERATION].value < 0.92 * corner_acceleration[0]);
        assert(stage_count >= 2 * spans && stage_count <= 8 * spans);
        int64_t corner_duration=0;
        assert(mk_trajectory_duration_ns(corner_trajectory,&corner_duration)==MK_OK);
        std::printf("PRINTER_CORNER_TIMING duration_s=%.12g acceleration=%.12g axis_jerk=%.12g jerk_status=%u\n",
            corner_duration*1e-9,corner_validation.checks[MK_CHECK_ACCELERATION].value,
            corner_validation.checks[MK_CHECK_JERK].value,corner_validation.checks[MK_CHECK_JERK].status);
        mk_trajectory_destroy(corner_trajectory);
        mk_time_law_destroy(law);
        mk_path_destroy(path);
    }

    // A straight move of a Cartesian machine, a hundred millimetres at a 60 mm/s feed and 12.5 m/s^2 along the path,
    // rest to rest: the stages of a straight span follow where the speed changes (the stretch of v^2 / 2a at each end),
    // not its length, so one span of 100 mm and fifty of 2 mm take about as long, the single span with a tenth of the
    // stages, and both about what a trapezoid takes.
    {
        const double length = 0.1, feed = 0.06, acceleration = 12.5;
        double duration[2] = {};
        uint32_t stage_count[2] = {};
        const int span_counts[2] = {1, 50};
        for (int variant = 0; variant < 2; ++variant) {
            const int spans = span_counts[variant];
            std::vector<mk_path_sample> line(static_cast<size_t>(spans) + 1);
            for (int i = 0; i <= spans; ++i) {
                auto &q = line[static_cast<size_t>(i)];
                q = mk_path_sample{};
                q.struct_size = sizeof(q);
                q.joint_count = 2;
                q.s = length * i / spans;
                q.position[0] = 0.8 * q.s; q.first[0] = 0.8;
                q.position[1] = 0.6 * q.s; q.first[1] = 0.6;
            }
            assert(mk_path_create(line.data(), static_cast<uint32_t>(line.size()), &path) == MK_OK);
            const double velocity[2] = {0.25, 0.25}, joint_acceleration[2] = {acceleration * 0.8, acceleration * 0.6};
            const std::vector<double> feeds(static_cast<size_t>(spans), feed);
            mk_trajectory_handle line_trajectory{};
            assert(mk_time_path(path, velocity, joint_acceleration, 2, feeds.data(), static_cast<uint32_t>(feeds.size()),
                0.0, 0.0, 1e-6, 0, nullptr, &law, &line_trajectory) == MK_OK);
            int64_t nanoseconds = 0;
            assert(mk_trajectory_duration_ns(line_trajectory, &nanoseconds) == MK_OK);
            duration[variant] = static_cast<double>(nanoseconds) * 1e-9;
            assert(mk_time_law_binding_count(law, &stage_count[variant]) == MK_OK);
            mk_trajectory_destroy(line_trajectory);
            // The zone grid against the grid it replaces (32 stages a span): within half a percent of it or shorter. On one
            // 100 mm span the 32 stages cannot follow the ramps (3 mm stages for a 0.14 mm ramp) and the reference is the
            // slower; on fifty 2 mm spans it can, and the two agree to half a percent.
            mk_time_law_handle reference_law{};
            mk_trajectory_handle reference_trajectory{};
            assert(mk_time_path_reference(path, velocity, joint_acceleration, 2, feeds.data(), static_cast<uint32_t>(feeds.size()),
                0.0, 0.0, 1e-6, 0, nullptr, &reference_law, &reference_trajectory) == MK_OK);
            int64_t reference_ns = 0;
            assert(mk_trajectory_duration_ns(reference_trajectory, &reference_ns) == MK_OK);
            const double reference_seconds = static_cast<double>(reference_ns) * 1e-9;
            assert(duration[variant] <= 1.005 * reference_seconds);
            if (variant == 1) assert(std::abs(duration[variant] - reference_seconds) <= 0.005 * reference_seconds);
            mk_trajectory_destroy(reference_trajectory);
            mk_time_law_destroy(reference_law);
            mk_time_law_destroy(law);
            mk_path_destroy(path);
        }
        const double ideal = length / feed + feed / acceleration;
        assert(std::abs(duration[0] - ideal) < 0.004 * ideal);
        assert(std::abs(duration[1] - ideal) < 0.004 * ideal);
        assert(stage_count[0] <= 40 && stage_count[0] * 10 < stage_count[1]);
    }

    // Affine travel is still straight in motor radians, with a nonzero
    // coordinate origin. Cancellation in the endpoint/Hermite coefficients
    // must not select a coarse curved-path grid and lengthen the ramps.
    for (const double scale : {1.0, 1e3, 1e6}) {
        mk_path_sample line[2]{};
        const double length = 0.1, feed = 0.01, rate = 1.25 * scale;
        for (int i = 0; i < 2; ++i) {
            line[i].struct_size = sizeof(line[i]); line[i].joint_count = 1;
            line[i].s = length * i;
            line[i].position[0] = 0.123456789 * scale + rate * line[i].s;
            line[i].first[0] = rate;
        }
        assert(mk_path_create(line, 2, &path) == MK_OK);
        const double velocity[1] = {0.2 * scale}, acceleration[1] = {0.5 * scale}, caps[1] = {feed};
        mk_trajectory_handle timed{};
        assert(mk_time_path(path, velocity, acceleration, 1, caps, 1, 0, 0, 1e-6 * scale, 0,
                            nullptr, &law, &timed) == MK_OK);
        int64_t duration_ns = 0;
        assert(mk_trajectory_duration_ns(timed, &duration_ns) == MK_OK);
        const double duration = static_cast<double>(duration_ns) * 1e-9;
        const double ideal = length / feed + feed / (acceleration[0] / rate);
        assert(std::abs(duration - ideal) < 0.005 * ideal);
        mk_trajectory_destroy(timed); mk_time_law_destroy(law); mk_path_destroy(path);
    }

    // A stationary follower can have an endpoint correction from a pinned
    // measured start near zero; retain the curve but do not let roundoff
    // below the requested lowering resolution coarsen the moving axis grid.
    {
        mk_path_sample line[2]{};
        for (int i = 0; i < 2; ++i) {
            line[i].struct_size = sizeof(line[i]); line[i].joint_count = 2;
            line[i].s = 0.1 * i; line[i].position[0] = line[i].s; line[i].first[0] = 1;
            line[i].position[1] = i == 0 ? 0.0 : 1e-13;
        }
        assert(mk_path_create(line, 2, &path) == MK_OK);
        const double velocity[2] = {0.2, 0.2}, acceleration[2] = {0.5, 0.5}, cap[1] = {0.01};
        mk_trajectory_handle timed{};
        assert(mk_time_path(path, velocity, acceleration, 2, cap, 1, 0, 0, 1e-6, 0, nullptr, &law, &timed) == MK_OK);
        int64_t duration_ns = 0;
        assert(mk_trajectory_duration_ns(timed, &duration_ns) == MK_OK);
        const double ideal = 0.1 / cap[0] + cap[0] / acceleration[0];
        assert(std::abs(static_cast<double>(duration_ns) * 1e-9 - ideal) < 0.005 * ideal);
        mk_trajectory_destroy(timed); mk_time_law_destroy(law); mk_path_destroy(path);
    }

    // Affine spans with moving boundaries have an analytic bang/cruise/bang
    // optimum under the same solver margins. Exercise switches throughout the
    // end zones, including triangular profiles that never reach the feed cap.
    {
        for(double length : {0.00001, 0.0001, 0.001, 0.1})
        for(double feed : {0.06, 0.25})
        for(double entry_fraction : {0.0, 0.15, 0.3, 0.6, 0.8})
        for(double exit_fraction : {0.0, 0.15, 0.3, 0.6, 0.8}) {
            const double joint_velocity=0.25, joint_acceleration=12.5;
            const double boundary_scale=std::min(feed,std::sqrt(2*0.98*joint_acceleration*length));
            const double entry=entry_fraction*boundary_scale, exit=exit_fraction*boundary_scale;
            const double effective_acceleration=joint_acceleration*((entry>0 || exit>0) ? 0.98 : 1.0);
            const double effective_velocity=std::min(feed,joint_velocity*((entry>0 || exit>0) ? 0.98 : 1.0));
            if(std::abs(exit*exit-entry*entry)>2*effective_acceleration*length)continue;
            mk_path_sample line[2]{};
            for(unsigned i=0;i<2;++i){
                line[i].struct_size=sizeof(line[i]);line[i].joint_count=1;
                line[i].s=i*length;line[i].position[0]=i*length;line[i].first[0]=1;
            }
            assert(mk_path_create(line,2,&path)==MK_OK);
            mk_trajectory_handle trajectory{};
            assert(mk_time_path(path,&joint_velocity,&joint_acceleration,1,&feed,1,
                entry,exit,1e-6,0,nullptr,&law,&trajectory)==MK_OK);
            int64_t ns=0;assert(mk_trajectory_duration_ns(trajectory,&ns)==MK_OK);
            const double peak=std::min(effective_velocity,std::sqrt(effective_acceleration*length+(entry*entry+exit*exit)/2));
            const double ramp_distance=(2*peak*peak-entry*entry-exit*exit)/(2*effective_acceleration);
            const double ideal=(2*peak-entry-exit)/effective_acceleration+std::max(0.0,length-ramp_distance)/peak;
            const double actual=ns*1e-9;
            assert(actual>=ideal*(1-1e-6));
            assert(actual<=ideal*1.005);
            mk_trajectory_destroy(trajectory);mk_time_law_destroy(law);mk_path_destroy(path);
        }
    }

    // A long smooth path is timed in windows that carry their boundary speeds: six joints over twenty thousand spans
    // (forty thousand grid points, five windows) are timed in one go, never come to rest where a window ends, and take
    // less than the same path in two halves, each from and to rest.
    {
        const int spans = 20000;
        const double step = 0.002;
        const double amp[6] = {0.8, 0.6, 0.5, 0.9, 0.4, 0.7}, freq[6] = {3.1, 2.3, 4.7, 1.9, 5.3, 2.9},
            phase[6] = {0.1, 0.7, 1.3, 2.1, 0.4, 1.7};
        const double velocity[6] = {1.5, 1.5, 1.5, 2.0, 2.0, 2.5}, acceleration[6] = {8, 8, 8, 12, 12, 16};
        auto sample_path = [&](int first, int count) {
            std::vector<mk_path_sample> samples(static_cast<size_t>(count) + 1);
            for (int i = 0; i <= count; ++i) {
                auto &q = samples[static_cast<size_t>(i)];
                q = mk_path_sample{};
                q.struct_size = sizeof(q);
                q.joint_count = 6;
                q.s = step * i;
                const double at = step * (first + i);
                for (int j = 0; j < 6; ++j) {
                    const double w = freq[j] * 0.37;
                    q.position[j] = amp[j] * std::sin(w * at + phase[j]);
                    q.first[j] = amp[j] * w * std::cos(w * at + phase[j]);
                    q.second[j] = q.second_before[j] = -amp[j] * w * w * std::sin(w * at + phase[j]);
                }
            }
            return samples;
        };
        auto duration_of = [&](int first, int count, mk_trajectory_handle &out, bool reference = false,
                               mk_timing_report *report = nullptr) {
            const auto samples = sample_path(first, count);
            mk_path_handle long_path{};
            assert(mk_path_create(samples.data(), static_cast<uint32_t>(samples.size()), &long_path) == MK_OK);
            mk_time_law_handle long_law{};
            assert((reference ? mk_time_path_reference : mk_time_path)(long_path, velocity, acceleration, 6, nullptr, 0,
                0.0, 0.0, 1e-6, 0, report, &long_law, &out) == MK_OK);
            int64_t nanoseconds = 0;
            assert(mk_trajectory_duration_ns(out, &nanoseconds) == MK_OK);
            mk_time_law_destroy(long_law);
            mk_path_destroy(long_path);
            return static_cast<double>(nanoseconds) * 1e-9;
        };
        mk_trajectory_handle whole{}, first_half{}, second_half{}, dense{};
        mk_timing_report windowed_report{}, dense_report{};
        windowed_report.struct_size = dense_report.struct_size = sizeof(mk_timing_report);
        const double together = duration_of(0, spans, whole, false, &windowed_report);
        const double apart = duration_of(0, spans / 2, first_half) + duration_of(spans / 2, spans / 2, second_half);
        assert(together < apart);
        // The adaptive grid in windows against the grid it replaces (32 stages a span, one window): the same path in
        // the same time to half a percent, timed in several windows that never had to lower their boundary speeds.
        const double reference = duration_of(0, spans, dense, true, &dense_report);
        assert(windowed_report.windows > 1 && windowed_report.boundary_lowerings == 0);
        assert(dense_report.windows == 1);
        assert(std::abs(together - reference) <= 0.005 * reference);
        mk_trajectory_destroy(dense);
        // Under way where the halves rest: the joints' speed at the middle of the path.
        mk_trajectory_state middle{};
        middle.struct_size = sizeof(middle);
        mk_trajectory_state at_rest{};
        at_rest.struct_size = sizeof(at_rest);
        int64_t whole_ns = 0;
        assert(mk_trajectory_duration_ns(whole, &whole_ns) == MK_OK);
        double fastest = 0.0;
        for (int64_t ns = whole_ns / 2 - 50'000'000; ns <= whole_ns / 2 + 50'000'000; ns += 1'000'000) {
            assert(mk_trajectory_evaluate(whole, ns, &middle) == MK_OK);
            double speed = 0.0;
            for (int j = 0; j < 6; ++j) speed += middle.velocity[j] * middle.velocity[j];
            fastest = std::max(fastest, speed);
        }
        assert(fastest > 0.01);
        mk_trajectory_destroy(whole);
        mk_trajectory_destroy(first_half);
        mk_trajectory_destroy(second_half);
    }

    // Enough short spans to form windows, but too little distance to reach the
    // first interface's admissible maximum from rest. A parallel candidate must
    // be retimed from the actual entry; accepting the interval cap would shorten
    // this triangle illegally. An unreachable moving end also exercises cleanup
    // when the caller fails while candidate work may still be outstanding.
    {
        constexpr int spans = 9000;
        constexpr double step = 1e-6;
        std::vector<mk_path_sample> samples(spans + 1);
        for (int i = 0; i <= spans; ++i) {
            auto& sample = samples[i];
            sample.struct_size = sizeof(sample); sample.joint_count = 1;
            sample.s = sample.position[0] = i * step;
            sample.first[0] = 1;
        }
        mk_path_handle path{};
        assert(mk_path_create(samples.data(), static_cast<uint32_t>(samples.size()), &path) == MK_OK);
        const double velocity[] = {1}, acceleration[] = {1};
        mk_time_law_handle law{}, reference_law{};
        mk_trajectory_handle trajectory{}, reference{};
        mk_timing_report report{}; report.struct_size = sizeof(report);
        assert(mk_time_path(path, velocity, acceleration, 1, nullptr, 0,
            0, 0, 1e-6, 0, &report, &law, &trajectory) == MK_OK);
        assert(report.windows > 1 && report.boundary_lowerings == 0);
        assert(mk_time_path_reference(path, velocity, acceleration, 1, nullptr, 0,
            0, 0, 1e-6, 0, nullptr, &reference_law, &reference) == MK_OK);
        int64_t duration{}, reference_duration{};
        assert(mk_trajectory_duration_ns(trajectory, &duration) == MK_OK);
        assert(mk_trajectory_duration_ns(reference, &reference_duration) == MK_OK);
        assert(std::abs(static_cast<double>(duration - reference_duration)) <= 0.005 * reference_duration);
        for (int sample = 0; sample <= 20; ++sample) {
            mk_trajectory_state state{}; state.struct_size = sizeof(state);
            assert(mk_trajectory_evaluate(trajectory, duration * sample / 20, &state) == MK_OK);
            assert(state.position[0] >= -1e-9 && state.position[0] <= spans * step + 1e-9);
            assert(std::abs(state.velocity[0]) <= 1 + 1e-9);
            assert(std::abs(state.acceleration[0]) <= 1 + 1e-6);
        }
        mk_trajectory_destroy(reference); mk_time_law_destroy(reference_law);
        mk_trajectory_destroy(trajectory); mk_time_law_destroy(law);
        law = {}; trajectory = {};
        assert(mk_time_path(path, velocity, acceleration, 1, nullptr, 0,
            0, 0.5, 1e-6, 0, nullptr, &law, &trajectory) == MK_ERROR_GENERATION);
        mk_path_destroy(path);
    }

    // A feed-limit change on affine geometry still needs an exact clock anchor.
    {
        mk_path_sample samples[3]{};
        const double distances[] = {0, 0.003, 0.009};
        for (int i = 0; i < 3; ++i) {
            samples[i].struct_size = sizeof(samples[i]); samples[i].joint_count = 1;
            samples[i].s = samples[i].position[0] = distances[i];
            samples[i].first[0] = 1;
        }
        mk_path_handle path{};
        assert(mk_path_create(samples, 3, &path) == MK_OK);
        const double velocity[] = {1}, acceleration[] = {1}, caps[] = {0.02, 0.04};
        mk_time_law_handle law{}; mk_trajectory_handle trajectory{};
        assert(mk_time_path(path, velocity, acceleration, 1, caps, 2,
            0, 0, 1e-6, 0, nullptr, &law, &trajectory) == MK_OK);
        double seconds{};
        assert(mk_path_distance_to_time(law, distances[1], &seconds) == MK_OK);
        const double clock = seconds * 1e9;
        assert(std::abs(clock - std::round(clock)) < 1e-5);
        mk_trajectory_state state{}; state.struct_size = sizeof(state);
        assert(mk_trajectory_evaluate(trajectory, static_cast<int64_t>(std::llround(clock)), &state) == MK_OK);
        assert(std::abs(state.position[0] - distances[1]) < 1e-12);
        assert(std::abs(state.velocity[0]) <= caps[0] * (1 + 1e-7));
        mk_trajectory_destroy(trajectory); mk_time_law_destroy(law); mk_path_destroy(path);
    }

    // A slow 1 mm-radius arc sampled every 1.5 um, as a printer's corner arcs
    // are: TOPP-RA's stages on it last ~2 us. Deriving each stage's
    // acceleration from its nanosecond-rounded duration made errors of several
    // m/s^2 there (AM5B), and no slowdown removes them; each stage must keep
    // TOPP-RA's, and the law must pass at once.
    {
        const double spacing = 1.5e-6, radius = 1e-3;
        std::vector<mk_path_sample> fine(401);
        for (size_t i = 0; i < fine.size(); ++i) {
            auto &q = fine[i];
            q = mk_path_sample{};
            q.struct_size = sizeof(q);
            q.joint_count = 2;
            q.s = spacing * static_cast<double>(i);
            const double phi = q.s / radius;
            q.position[0] = radius * std::sin(phi);
            q.position[1] = radius * (1.0 - std::cos(phi));
            q.first[0] = std::cos(phi);
            q.first[1] = std::sin(phi);
            q.second[0] = q.second_before[0] = -std::sin(phi) / radius;
            q.second[1] = q.second_before[1] = std::cos(phi) / radius;
        }
        assert(mk_path_create(fine.data(), static_cast<uint32_t>(fine.size()), &path) == MK_OK);
        const double xy_velocity[2] = {0.25, 0.25}, xy_acceleration[2] = {1.0, 1.0};
        const std::vector<double> feed(fine.size() - 1, 0.02);
        mk_timing_report fine_report{};
        mk_trajectory_handle fine_trajectory{};
        assert(mk_time_path(path, xy_velocity, xy_acceleration, 2, feed.data(),
            static_cast<uint32_t>(feed.size()), 0.0, 0.0, 1e-9, 1, &fine_report, &law,
            &fine_trajectory) == MK_OK);
        assert(fine_report.adjustments == 0);
        mk_limits xy_limits{};
        xy_limits.struct_size = sizeof(xy_limits);
        xy_limits.joint_count = 2;
        for (int j = 0; j < 2; ++j) {
            xy_limits.derivative_claimed[j] = 3u;
            xy_limits.max_velocity[j] = xy_velocity[j];
            xy_limits.max_acceleration[j] = xy_acceleration[j];
        }
        mk_validation_report fine_validation{};
        fine_validation.struct_size = sizeof(fine_validation);
        assert(mk_validate(fine_trajectory, &xy_limits, &fine_validation) == MK_OK);
        // Collocation plans a curved path to 0.8 of the limit; the law keeps it.
        assert(fine_validation.checks[MK_CHECK_ACCELERATION].value < 0.85);
        // Every sample is passed at a knot of the law.
        for (const auto &q : fine) {
            assert(mk_path_distance_to_time(law, q.s, &time) == MK_OK);
            assert(std::abs(time * 1e9 - std::round(time * 1e9)) < 1e-3);
        }
        mk_trajectory_destroy(fine_trajectory);
        mk_time_law_destroy(law);
        mk_path_destroy(path);
    }

    // A step move timed to cruise at the speed limit, then merged into longer quintics as a compiler does: a
    // merged run may not lift the plateau past the limit between the points it is checked at, or the plan
    // validator refuses the merged form.
    {
        std::vector<mk_path_sample> step(51);
        for (size_t i = 0; i < step.size(); ++i) {
            auto &q = step[i];
            q = mk_path_sample{};
            q.struct_size = sizeof(q);
            q.joint_count = 2;
            q.s = 0.002 * static_cast<double>(i);
            q.position[0] = q.s;
            q.first[0] = 1.0;
        }
        assert(mk_path_create(step.data(), static_cast<uint32_t>(step.size()), &path) == MK_OK);
        const double step_velocity[2] = {0.25, 0.25}, step_acceleration[2] = {12.5627130716, 24.09};
        mk_trajectory_handle step_trajectory{}, step_merged{};
        assert(mk_time_path(path, step_velocity, step_acceleration, 2, nullptr, 0, 0.0, 0.0, 1e-6, 0,
            nullptr, &law, &step_trajectory) == MK_OK);
        double position_tolerance[2], velocity_tolerance[2], acceleration_tolerance[2];
        const double lower[2] = {-1e9, -1e9}, upper[2] = {1e9, 1e9};
        for (int j = 0; j < 2; ++j) {
            position_tolerance[j] = 10e-6 * step_velocity[j];
            velocity_tolerance[j] = 0.01 * step_velocity[j];
            acceleration_tolerance[j] = 0.1 * step_acceleration[j];
        }
        assert(mk_merge_segments(step_trajectory, position_tolerance, velocity_tolerance,
            acceleration_tolerance, step_velocity, step_acceleration, lower, upper, 2, 0.01,
            &step_merged) == MK_OK);
        uint32_t lowered_count = 0, merged_count = 0;
        assert(mk_trajectory_segment_count(step_trajectory, &lowered_count) == MK_OK);
        assert(mk_trajectory_segment_count(step_merged, &merged_count) == MK_OK);
        assert(merged_count * 5 < lowered_count); // 450 stages to 46 on the adaptive grid (1,600 to under 160 on a fixed 32 a span)
        mk_limits step_limits{};
        step_limits.struct_size = sizeof(step_limits);
        step_limits.joint_count = 2;
        for (int j = 0; j < 2; ++j) {
            step_limits.derivative_claimed[j] = 3u;
            step_limits.max_velocity[j] = step_velocity[j];
            step_limits.max_acceleration[j] = step_acceleration[j];
        }
        mk_validation_report step_report{};
        step_report.struct_size = sizeof(step_report);
        assert(mk_validate(step_merged, &step_limits, &step_report) == MK_OK);
        assert(step_report.checks[MK_CHECK_VELOCITY].status != MK_CHECK_FAILED);
        assert(step_report.checks[MK_CHECK_ACCELERATION].status != MK_CHECK_FAILED);
        mk_trajectory_destroy(step_merged);
        // The position-budget entry point shares physical validation and owns a fresh handle.
        const double step_jerk[]={INFINITY,INFINITY};
        step_merged.id = 0;
        assert(mk_merge_segments_position_budget(step_trajectory, position_tolerance,
            step_velocity, step_acceleration, step_jerk, lower, upper, 2, 0.01, &step_merged) == MK_OK);
        assert(step_merged.id != 0);
        assert(mk_validate(step_merged, &step_limits, &step_report) == MK_OK);
        assert(step_report.checks[MK_CHECK_VELOCITY].status != MK_CHECK_FAILED);
        assert(step_report.checks[MK_CHECK_ACCELERATION].status != MK_CHECK_FAILED);
        mk_trajectory_destroy(step_merged);
        step_merged.id = 123;
        assert(mk_merge_segments_position_budget(step_trajectory, position_tolerance,
            step_velocity, step_acceleration, step_jerk, lower, upper, 1, 0.01, &step_merged) == MK_ERROR_INVALID_ARGUMENT);
        assert(step_merged.id == 0);
        assert(mk_merge_segments_position_budget(step_trajectory, nullptr,
            step_velocity, step_acceleration, step_jerk, lower, upper, 2, 0.01, &step_merged) == MK_ERROR_INVALID_ARGUMENT);
        assert(step_merged.id == 0);
        assert(mk_merge_segments_position_budget(step_trajectory, position_tolerance,
            step_velocity, step_acceleration, step_jerk, lower, upper, 2, 0.01, nullptr) == MK_ERROR_INVALID_ARGUMENT);
        mk_trajectory_destroy(step_trajectory);
        mk_time_law_destroy(law);
        mk_path_destroy(path);
    }

    // An input shaper convolves a move with delayed copies of itself: a quadratic run (accelerating at 8 m/s^2 for 0.1 s)
    // shaped by two equal impulses 20 ms apart, and a second joint that is only delayed by 10 ms.
    {
        mk_segment run{};
        run.struct_size = sizeof(run);
        run.t0_ns = 0;
        run.duration_ns = 100'000'000;
        run.degree = 2;
        run.joint_count = 2;
        run.coefficients[0].value[2] = 4.0;
        run.coefficients[1].value[2] = 4.0;
        mk_trajectory_handle original{}, shaped{};
        assert(mk_trajectory_create(2, &original) == MK_OK);
        assert(mk_trajectory_append_segment(original, &run) == MK_OK);
        uint32_t counts[2] = {2, 1};
        double delays[2 * MK_MAX_SHAPER_IMPULSES] = {}, amplitudes[2 * MK_MAX_SHAPER_IMPULSES] = {};
        delays[1] = 0.02; amplitudes[0] = amplitudes[1] = 0.5;
        delays[MK_MAX_SHAPER_IMPULSES] = 0.01; amplitudes[MK_MAX_SHAPER_IMPULSES] = 1.0;
        assert(mk_shape_trajectory(original, counts, delays, amplitudes, 2, 2 * MK_MAX_SHAPER_IMPULSES, &shaped) == MK_OK);
        auto at = [&](mk_trajectory_handle h, double seconds, int joint) {
            mk_trajectory_state state{};
            state.struct_size = sizeof(state);
            assert(mk_trajectory_evaluate(h, static_cast<int64_t>(std::llround(seconds * 1e9)), &state) == MK_OK);
            return state.position[joint];
        };
        auto held = [&](double seconds, int joint) {
            if (seconds <= 0.0) return 0.0;
            return at(original, std::min(seconds, 0.1), joint);
        };
        // The longest delay (20 ms) lengthens the move; the joint with one impulse is the original 10 ms later.
        for (double time : {0.005, 0.015, 0.03, 0.07, 0.1, 0.11, 0.119}) {
            assert(std::abs(at(shaped, time, 0) - 0.5 * (held(time, 0) + held(time - 0.02, 0))) < 1e-12);
            assert(std::abs(at(shaped, time, 1) - held(time - 0.01, 1)) < 1e-12);
        }
        assert(std::abs(at(shaped, 0.12, 0) - 0.04) < 1e-12);
        uint32_t pieces = 0;
        assert(mk_trajectory_segment_count(shaped, &pieces) == MK_OK && pieces >= 3);
        // Amplitudes that do not add up to one, a negative delay and no impulses are refused.
        mk_trajectory_handle none{};
        amplitudes[1] = 0.6;
        assert(mk_shape_trajectory(original, counts, delays, amplitudes, 2, 2 * MK_MAX_SHAPER_IMPULSES, &none) == MK_ERROR_INVALID_ARGUMENT);
        amplitudes[1] = 0.5; delays[1] = -0.02;
        assert(mk_shape_trajectory(original, counts, delays, amplitudes, 2, 2 * MK_MAX_SHAPER_IMPULSES, &none) == MK_ERROR_INVALID_ARGUMENT);
        delays[1] = 0.02; counts[0] = 0;
        assert(mk_shape_trajectory(original, counts, delays, amplitudes, 2, 2 * MK_MAX_SHAPER_IMPULSES, &none) == MK_ERROR_INVALID_ARGUMENT);
        mk_trajectory_destroy(shaped);
        mk_trajectory_destroy(original);
    }

    // Pressure advance on a rest-to-rest plan: an extruder (joint 0) whose rate rises smoothly to 10 rad/s over 50 ms (five
    // segments; a smoothstep, so the plan is continuous in acceleration as a lowered one is), holds for 400 ms in one long
    // segment and falls the same way, as the straight-line grid lowers a bead. The advanced joint starts and ends exactly
    // in the plan's own state (the plan before or after meets it there), is continuous in position, velocity and
    // acceleration, and away from the ends it is the plan plus `lead` seconds of the window's mean velocity everywhere,
    // inside the long segment too, where the window reaches the rise and the fall.
    {
        const double lead = 0.04, window = 0.04, rate = 10.0, ramp = 0.05, cruise = 0.4;
        const double T = 2 * ramp + cruise, total = rate * ramp + rate * cruise;
        mk_trajectory_handle plan{}, advanced{};
        assert(mk_trajectory_create(2, &plan) == MK_OK);
        // Position and its first four derivatives at `t` (held at rest beyond the ends).
        auto exact = [&](double t, int order) -> double {
            if (t <= 0.0) return 0.0;
            if (t >= T) return order == 0 ? total : 0.0;
            if (t >= ramp && t <= ramp + cruise)
                return order == 0 ? rate * ramp / 2.0 + rate * (t - ramp) : order == 1 ? rate : 0.0;
            const bool rising = t < ramp;
            const double x = (rising ? t : T - t) / ramp, sign = rising ? 1.0 : -1.0;
            switch (order) {
                case 0: return rising ? rate * ramp * (x * x * x - x * x * x * x / 2.0) : total - rate * ramp * (x * x * x - x * x * x * x / 2.0);
                case 1: return rate * (3.0 * x * x - 2.0 * x * x * x);
                case 2: return sign * rate * 6.0 * x * (1.0 - x) / ramp;
                case 3: return rate * 6.0 * (1.0 - 2.0 * x) / (ramp * ramp);
                default: return -sign * 12.0 * rate / (ramp * ramp * ramp);
            }
        };
        auto add = [&](double t0, double t1) {
            mk_segment piece{};
            piece.struct_size = sizeof(piece);
            piece.t0_ns = static_cast<int64_t>(std::llround(t0 * 1e9));
            piece.duration_ns = static_cast<int64_t>(std::llround(t1 * 1e9)) - piece.t0_ns;
            piece.degree = 4;
            piece.joint_count = 2;
            // The plan's Taylor coefficients at the piece's start, its derivatives taken from inside the piece (the rise
            // and the fall meet the cruise at piece boundaries).
            const double factorial[5] = {1, 1, 2, 6, 24};
            for (int k = 0; k <= 4; ++k) piece.coefficients[0].value[k] = exact(t0 + 1e-12, k) / factorial[k];
            piece.coefficients[0].value[0] = exact(t0, 0);
            piece.coefficients[1].value[0] = 0.25;  // a joint that holds still keeps its value
            assert(mk_trajectory_append_segment(plan, &piece) == MK_OK);
        };
        for (int i = 0; i < 5; ++i) add(ramp * i / 5, ramp * (i + 1) / 5);
        add(ramp, ramp + cruise);
        for (int i = 0; i < 5; ++i) add(ramp + cruise + ramp * i / 5, ramp + cruise + ramp * (i + 1) / 5);
        assert(mk_advance_joint(plan, 0, lead, window, &advanced) == MK_OK);
        auto state = [&](mk_trajectory_handle h, double t) {
            mk_trajectory_state out{};
            out.struct_size = sizeof(out);
            assert(mk_trajectory_evaluate(h, static_cast<int64_t>(std::llround(t * 1e9)), &out) == MK_OK);
            return out;
        };
        // The plan itself is the profile above.
        for (double t = 0.0; t <= T; t += 0.001) assert(std::abs(state(plan, t).position[0] - exact(t, 0)) < 1e-9);
        for (double t : {0.0, T}) {
            const auto a = state(plan, t), b = state(advanced, t);
            assert(std::abs(a.position[0] - b.position[0]) < 1e-12);
            assert(std::abs(a.velocity[0] - b.velocity[0]) < 1e-9);
            assert(std::abs(a.acceleration[0] - b.acceleration[0]) < 1e-6);
            assert(b.position[1] == 0.25 && a.position[1] == 0.25);
        }
        // Continuous everywhere: a nanosecond either side of every millisecond.
        for (double t = 0.001; t < T; t += 0.001) {
            const auto before = state(advanced, t - 1e-9), after = state(advanced, t + 1e-9);
            assert(std::abs(before.position[0] - after.position[0]) < 1e-7);
            assert(std::abs(before.velocity[0] - after.velocity[0]) < 1e-5);
            assert(std::abs(before.acceleration[0] - after.acceleration[0]) < 1e-2);
        }
        // Away from the ends the lead is the whole of it: the plan plus lead times the window's mean velocity.
        double worst = 0.0;
        for (double t = window; t <= T - window + 1e-12; t += 0.0005) {
            const double mean = (exact(t + window / 2, 0) - exact(t - window / 2, 0)) / window;
            worst = std::max(worst, std::abs(state(advanced, t).position[0] - (exact(t, 0) + lead * mean)));
        }
        assert(worst < 1e-9);
        mk_trajectory_destroy(advanced);
        mk_trajectory_destroy(plan);
    }
}
