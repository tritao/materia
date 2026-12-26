// A process may end with live RobotKit runtime handles that nobody destroyed (for example after an
// uncaught exception). Static destruction must still exit cleanly without cross-TU teardown UB.

#include "robotkit_runtime.h"

#include <cassert>
#include <memory>

int main() {
    auto blueprint = std::make_unique<rk_robot_runtime_blueprint>();
    blueprint->struct_size = sizeof(*blueprint);
    blueprint->revision = 1;
    blueprint->joint_count = 1;
    blueprint->link_count = 2;
    blueprint->collision_approximation = RK_COLLISION_APPROXIMATION_BOUNDS_BOX;
    for (uint32_t link = 0; link < blueprint->link_count; ++link) {
        blueprint->links[link].mass = 1.0;
        blueprint->links[link].inertia_tensor[0] = 1.0;
        blueprint->links[link].inertia_tensor[4] = 1.0;
        blueprint->links[link].inertia_tensor[8] = 1.0;
    }
    blueprint->joints[0].joint = 0;
    blueprint->joints[0].type = RK_RUNTIME_JOINT_REVOLUTE;
    blueprint->joints[0].parent_link = 0;
    blueprint->joints[0].child_link = 1;
    blueprint->joints[0].lower_limit = -1.0;
    blueprint->joints[0].upper_limit = 1.0;
    blueprint->joints[0].max_effort = (blueprint->joints[0].limit_flags |= RK_LIMIT_EFFORT, 3.0);
    blueprint->joints[0].parent_frame_rotation[3] = 1.0;
    blueprint->joints[0].child_frame_rotation[3] = 1.0;
    blueprint->joints[0].axis[2] = 1.0;

    rk_robot_runtime runtime = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_robot_runtime_create(blueprint.get(), &runtime) == RK_OK);
    assert(runtime != RK_INVALID_ROBOT_RUNTIME);

    rk_robot_command command{};
    command.struct_size = sizeof(command);
    command.sequence = 1;
    command.kind = RK_COMMAND_JOINT_TARGETS;
    command.target_count = 1;
    command.targets[0].joint = 0;
    command.targets[0].mode = RK_TARGET_POSITION;
    command.targets[0].target = 0.5;
    command.targets[0].max_rate = 5.0;
    assert(rk_robot_runtime_submit(runtime, &command) == RK_OK);

    // Intentionally leave `runtime` alive at process exit.
    return 0;
}
