// Regression test: exiting with live MotionKit and TrajectoryKit handles across
// shared libraries must not crash during static-destruction teardown.
#include "eaik_fixtures.h"
#include "motionkit.h"

#include <cassert>

int main() {
    // 1. Live TrajectoryKit trajectory handle.
    mk_trajectory_handle traj{};
    assert(mk_trajectory_create(1, &traj) == MK_OK && traj.id != 0);

    // 2. Live MotionKit path + timed law + trajectory + timing session.
    mk_path_sample samples[2]{};
    samples[0].struct_size = sizeof(mk_path_sample);
    samples[0].joint_count = 1;
    samples[0].s = 0.0;
    samples[0].position[0] = 0.0;
    samples[0].first[0] = 1.0;

    samples[1].struct_size = sizeof(mk_path_sample);
    samples[1].joint_count = 1;
    samples[1].s = 1.0;
    samples[1].position[0] = 1.0;
    samples[1].first[0] = 1.0;

    mk_path_handle path{};
    assert(mk_path_create(samples, 2, &path) == MK_OK && path.id != 0);

    const double max_v[1] = {1.0};
    const double max_a[1] = {2.0};
    mk_timing_report report{};
    report.struct_size = sizeof(report);
    mk_time_law_handle law{};
    mk_trajectory_handle timed_traj{};
    assert(mk_time_path(path, max_v, max_a, 1, nullptr, 0, 0.0, 0.0, 1e-4, 0, &report, &law, &timed_traj) == MK_OK);
    assert(law.id != 0 && timed_traj.id != 0);

    mk_path_timing_session_handle session{};
    assert(mk_path_timing_session_create(path, max_v, max_a, 1, nullptr, 0, 1e-4, 0, &session) == MK_OK);
    assert(session.id != 0);

    // 3. Live EAIK solver handle.
    const auto model = eaik_fixtures::published()[0];
    mk_eaik_handle solver{};
    assert(mk_eaik_create(&model, &solver) == MK_OK && solver.id != 0);

    // Intentionally leave all handles alive at process exit.
    return 0;
}
