#include "simulation_internal.hpp"
#include "virtual_device_endpoint.hpp"
#include "simulation_robot.hpp"
#include "runtime_registry.hpp"
#include "sensor_math.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>
#include <stdexcept>
#include <unordered_map>
#include <vector>

namespace robotkit {
using namespace sim_detail;

rk_result Simulation::add_robot(const rk_robot_runtime_blueprint &blueprint,
                                rk_robot_runtime &out_runtime,
                                const rk_simulation_robot_desc *robot_desc,
                                const rk_simulation_link_hull *extra_hulls,
                                uint32_t extra_hull_count) {
    if (extra_hull_count > 0 && !extra_hulls)
        return RK_ERROR_INVALID_ARGUMENT;
    if (robot_desc && robot_desc->struct_size != sizeof(*robot_desc))
        return RK_ERROR_INVALID_ARGUMENT;
    if (rk_robot_runtime_blueprint_validate(&blueprint) != RK_OK)
        return RK_ERROR_INVALID_ARGUMENT;
    for (uint32_t i = 0; i < blueprint.brake_count; ++i) {
        const auto &brake = blueprint.brakes[i];
        if (!internal::brake_feedback_cadence_valid(blueprint.sensors[brake.released_sensor].update_rate,
                static_cast<uint64_t>(period_.count()), brake.feedback_max_age_ns))
            return RK_ERROR_INVALID_ARGUMENT;
    }
    // A zero-sized initial pose keeps the default placement, so a descriptor
    // can carry collision or device settings without choosing a pose.
    const auto *initial_pose = robot_desc && robot_desc->initial_pose.struct_size != 0
        ? &robot_desc->initial_pose : nullptr;
    Lock lock(session_);
    bool topology_update = false;
    nksim_session_status status{};
    status.struct_size = sizeof(status);
    if (nksim_session_get_status(session_, &status) != NKSIM_OK) return RK_ERROR_BACKEND;
    // Ideal worlds do not execute a step counter/encoder plant. Device protocol
    // and quantization checks must use Physical or the explicit Test backend.
    if (status.fidelity == NKSIM_FIDELITY_IDEAL && robot_desc && robot_desc->virtual_device_enabled)
        return RK_ERROR_UNSUPPORTED;
    // The first tick seals the world layout for every participant.
    const auto world = status.sealed ? 0 : stopped_world();
    if (world == 0)
        return RK_ERROR_INVALID_STATE;
    if (rk_robot_runtime_blueprint_validate(&blueprint) != RK_OK || blueprint.link_count == 0)
        return RK_ERROR_INVALID_ARGUMENT;
    const auto brake_count = robot_desc ? robot_desc->brake_count : 0;
    if (brake_count != blueprint.brake_count) return RK_ERROR_INVALID_ARGUMENT;
    if (brake_count && robot_desc->virtual_device_enabled) return RK_ERROR_UNSUPPORTED;
    for (uint32_t i = 0; i < brake_count; ++i) {
        const auto &brake = robot_desc->brakes[i];
        if (brake.joint >= blueprint.joint_count || brake.reserved ||
            !std::isfinite(brake.holding_effort) || brake.holding_effort <= 0.0 ||
            !std::isfinite(brake.release_delay) || brake.release_delay < 0.0 ||
            !std::isfinite(brake.application_delay) || brake.application_delay < 0.0)
            return RK_ERROR_INVALID_ARGUMENT;
        bool matched = false;
        for (uint32_t j = 0; j < blueprint.brake_count; ++j)
            if (blueprint.brakes[j].joint == brake.joint) matched = true;
        if (!matched) return RK_ERROR_INVALID_ARGUMENT;
        for (uint32_t j = 0; j < i; ++j)
            if (robot_desc->brakes[j].joint == brake.joint) return RK_ERROR_INVALID_ARGUMENT;
    }
    const bool has_cylinder_desc = robot_desc != nullptr;
    const auto cylinder_count = has_cylinder_desc ? robot_desc->cylinder_drive_count : 0;
    if (cylinder_count > RK_MAX_JOINTS) return RK_ERROR_INVALID_ARGUMENT;
    for (uint32_t index = 0; index < cylinder_count; ++index) {
        const auto &drive = robot_desc->cylinder_drives[index];
        if (drive.joint >= blueprint.joint_count ||
            blueprint.joints[drive.joint].type != RK_RUNTIME_JOINT_PRISMATIC ||
            !blueprint.external_joint[drive.joint] ||
            drive.channel_a >= blueprint.channel_count ||
            (drive.channel_b != UINT32_MAX && drive.channel_b >= blueprint.channel_count) ||
            drive.channel_a == drive.channel_b || drive.normally_to_a > 1 ||
            !std::isfinite(drive.extension_force) || drive.extension_force < 0.0 ||
            !std::isfinite(drive.retraction_force) || drive.retraction_force < 0.0 ||
            !std::isfinite(drive.extend_sign) ||
            (drive.extend_sign != 1.0 && drive.extend_sign != -1.0) ||
            !std::isfinite(drive.rated_speed) || drive.rated_speed <= 0.0 ||
            blueprint.channels[drive.channel_a].kind != RK_EVENT_DIGITAL ||
            (drive.channel_b != UINT32_MAX &&
             blueprint.channels[drive.channel_b].kind != RK_EVENT_DIGITAL))
            return RK_ERROR_INVALID_ARGUMENT;
        if (drive.control != RK_CYLINDER_PRESSURE_EFFORT && drive.control != RK_CYLINDER_PRESSURE_HELD && drive.control != RK_CYLINDER_FLOW_LIMITED)
            return RK_ERROR_INVALID_ARGUMENT;
        if (drive.control == RK_CYLINDER_FLOW_LIMITED &&
            (drive.channel_b == UINT32_MAX || !std::isfinite(drive.stroke) || drive.stroke <= 0.0 ||
             !std::isfinite(drive.approach_speed) || drive.approach_speed <= 0.0 ||
             !std::isfinite(drive.working_speed) || drive.working_speed <= 0.0 ||
             !std::isfinite(drive.return_speed) || drive.return_speed <= 0.0 ||
             !std::isfinite(drive.change_point) || drive.change_point < 0.0 || drive.change_point > drive.stroke ||
             !std::isfinite(drive.retracted_position) ||
             std::max({drive.approach_speed, drive.working_speed, drive.return_speed}) > drive.rated_speed))
            return RK_ERROR_INVALID_ARGUMENT;
        for (uint32_t earlier = 0; earlier < index; ++earlier)
            if (robot_desc->cylinder_drives[earlier].joint == drive.joint)
                return RK_ERROR_INVALID_ARGUMENT;
    }
    const bool has_velocity_desc = robot_desc != nullptr;
    const auto velocity_count = has_velocity_desc ? robot_desc->velocity_drive_count : 0;
    if (velocity_count > RK_MAX_JOINTS) return RK_ERROR_INVALID_ARGUMENT;
    for (uint32_t index = 0; index < velocity_count; ++index) {
        const auto &drive = robot_desc->velocity_drives[index];
        if (drive.joint >= blueprint.joint_count ||
            !blueprint.external_joint[drive.joint] ||
            drive.speed_channel >= blueprint.channel_count ||
            drive.direction_channel >= blueprint.channel_count ||
            drive.speed_channel == drive.direction_channel ||
            !std::isfinite(drive.radians_per_speed_unit) || drive.radians_per_speed_unit <= 0.0 ||
            !std::isfinite(drive.max_effort) || drive.max_effort < 0.0 ||
            !std::isfinite(drive.max_rate) || drive.max_rate <= 0.0 ||
            blueprint.channels[drive.speed_channel].kind != RK_EVENT_ANALOG ||
            blueprint.channels[drive.direction_channel].kind != RK_EVENT_ANALOG)
            return RK_ERROR_INVALID_ARGUMENT;
        for (uint32_t earlier = 0; earlier < index; ++earlier)
            if (robot_desc->velocity_drives[earlier].joint == drive.joint)
                return RK_ERROR_INVALID_ARGUMENT;
        for (uint32_t cylinder = 0; cylinder < cylinder_count; ++cylinder)
            if (robot_desc->cylinder_drives[cylinder].joint == drive.joint)
                return RK_ERROR_INVALID_ARGUMENT;
    }
    if (initial_pose && (initial_pose->struct_size < sizeof(*initial_pose) ||
                         !valid_pose(initial_pose->position, initial_pose->rotation)))
        return RK_ERROR_INVALID_ARGUMENT;
    std::shared_ptr<VirtualDeviceEndpoint> virtual_endpoint;
    std::vector<std::size_t> device_measured_joints;
    // How stiffly the device's actuators hold the joints they measure (zero: the default position loop).
    std::vector<double> device_hold_stiffness(blueprint.joint_count, 0.0), device_hold_damping(blueprint.joint_count, 0.0);
    if (robot_desc &&
        robot_desc->virtual_device_enabled) {
#if !defined(RK_HAS_VIRTUAL_DEVICE)
        // Built without the simulated board (RK_BUILD_VIRTUAL_DEVICE).
        return RK_ERROR_UNSUPPORTED;
#else
        VirtualDeviceConfig6 config;
        config.device_tick_hz = robot_desc->virtual_device_tick_hz;
        config.step_tick_hz = robot_desc->virtual_device_step_tick_hz;
        config.offset_ticks = robot_desc->virtual_device_offset_ticks;
        config.drift_ppm = robot_desc->virtual_device_drift_ppm;
        config.baud = robot_desc->virtual_device_baud;
        config.latency_ns = robot_desc->virtual_device_latency_ns;
        config.jitter_ns = robot_desc->virtual_device_jitter_ns;
        config.frame_drop_rate = robot_desc->virtual_device_drop_rate;
        config.corruption_rate = robot_desc->virtual_device_corruption_rate;
        config.seed = robot_desc->virtual_device_seed;
        // An all-zero id names no board, so a caller that leaves it unset gets the default.
        if (std::any_of(robot_desc->virtual_device_controller,
                robot_desc->virtual_device_controller + 16, [](auto byte) { return byte != 0; }))
            std::copy_n(robot_desc->virtual_device_controller, 16, config.controller.begin());
        config.steps_per_unit.assign(robot_desc->virtual_device_steps_per_unit,
            robot_desc->virtual_device_steps_per_unit + blueprint.joint_count);
        config.target_error = robot_desc->virtual_device_target_error;
        config.clock_bound_ns = robot_desc->virtual_device_clock_bound_ns;
        config.link_loss_timeout_ns = robot_desc->virtual_device_link_loss_timeout_ns;
        {
            if (robot_desc->virtual_peripheral_parameter_count > 64) return RK_ERROR_INVALID_ARGUMENT;
            config.peripheral_kind = robot_desc->virtual_peripheral_kind;
            config.external_sensor_mask = robot_desc->virtual_external_sensor_mask;
            config.peripheral_parameters.assign(robot_desc->virtual_peripheral_parameters,
                robot_desc->virtual_peripheral_parameters + robot_desc->virtual_peripheral_parameter_count);
        }
        if (robot_desc->struct_size >= offsetof(rk_simulation_robot_desc, virtual_device_profile) + sizeof(robot_desc->virtual_device_profile) && robot_desc->virtual_device_profile)
            config.profile = robot_desc->virtual_device_profile;
        if (robot_desc->virtual_device_actuator_count > 0) {
            if (robot_desc->virtual_device_actuator_count > 64) return RK_ERROR_INVALID_ARGUMENT;
            for (std::uint32_t i = 0; i < robot_desc->virtual_device_actuator_count; ++i) {
                DeviceActuator6 actuator;
                actuator.joint = robot_desc->virtual_device_actuator_joint[i];
                actuator.ratio = robot_desc->virtual_device_actuator_ratio[i];
                actuator.offset = robot_desc->virtual_device_actuator_offset[i];
                if (robot_desc->struct_size >= sizeof(*robot_desc) && robot_desc->virtual_device_feedback_count) {
                    if (robot_desc->virtual_device_feedback_count != robot_desc->virtual_device_actuator_count)
                        return RK_ERROR_INVALID_ARGUMENT;
                    actuator.feedback_joint = robot_desc->virtual_device_feedback_joint[i];
                    actuator.feedback_ratio = robot_desc->virtual_device_feedback_ratio[i];
                    actuator.feedback_offset = robot_desc->virtual_device_feedback_offset[i];
                }
                actuator.steps_per_unit = robot_desc->virtual_device_actuator_steps_per_unit[i];
                actuator.min_step_ticks = robot_desc->virtual_device_actuator_min_step_ticks[i];
                actuator.direction_setup_ticks =
                    robot_desc->virtual_device_actuator_direction_setup_ticks[i];
                actuator.dual_drive_skew_bound = robot_desc->virtual_device_actuator_skew_bound[i];
                const auto *id = robot_desc->virtual_device_actuator_ids + i * 64;
                const auto *end = std::find(id, id + 64, 0);
                if (end == id || end == id + 64) return RK_ERROR_INVALID_ARGUMENT;
                actuator.id.assign(reinterpret_cast<const char *>(id),
                    reinterpret_cast<const char *>(end));
                config.actuators.push_back(actuator);
            }
        }
        if (robot_desc->struct_size >= offsetof(rk_simulation_robot_desc, virtual_device_feedback_count)) {
            if (robot_desc->virtual_device_input_count > 64) return RK_ERROR_INVALID_ARGUMENT;
            for (std::uint32_t i = 0; i < robot_desc->virtual_device_input_count; ++i) {
                const auto *id = robot_desc->virtual_device_input_switch_ids + i * 64;
                const auto *end = std::find(id, id + 64, 0);
                if (end == id || end == id + 64 ||
                    robot_desc->virtual_device_input_active_high[i] > 1 ||
                    robot_desc->virtual_device_input_active_above[i] > 1) return RK_ERROR_INVALID_ARGUMENT;
                VirtualInputSwitch6 input;
                input.wiring.actuator = robot_desc->virtual_device_input_actuator[i];
                input.wiring.active_high = robot_desc->virtual_device_input_active_high[i] != 0;
                input.wiring.switch_id.assign(reinterpret_cast<const char *>(id), reinterpret_cast<const char *>(end));
                input.active_above = robot_desc->virtual_device_input_active_above[i] != 0;
                input.threshold_steps = robot_desc->virtual_device_input_threshold_steps[i];
                config.inputs.push_back(std::move(input));
            }
        }
        for (std::size_t index = 0; index < config.actuators.size(); ++index) {
            const auto joint = config.actuators[index].measured_joint();
            device_measured_joints.push_back(joint);
            const auto stiffness = robot_desc->virtual_device_actuator_hold_stiffness[index];
            const auto damping = robot_desc->virtual_device_actuator_hold_damping[index];
            if (!std::isfinite(stiffness) || stiffness < 0.0 || !std::isfinite(damping) || damping < 0.0)
                return RK_ERROR_INVALID_ARGUMENT;
            if (joint < blueprint.joint_count) {
                device_hold_stiffness[joint] = stiffness;
                device_hold_damping[joint] = damping;
            }
        }
        // The physical assembly is placed at model q=0. A transmission offset
        // can make that a nonzero shaft position. Start the board there too,
        // rather than pulling the assembly to its motor's absolute zero on
        // the first tick. These are physical counters, not a homing datum.
        for (const auto &actuator : config.actuators)
            config.initial_actuator_positions.push_back(-actuator.measured_ratio() * actuator.measured_offset());
        virtual_endpoint = VirtualDeviceEndpoint::create(blueprint, config);
        if (!virtual_endpoint) return RK_ERROR_INVALID_ARGUMENT;
#endif
    }
    try {
        auto binding = std::shared_ptr<SimulationRobot>(new SimulationRobot(*this));
        for (uint32_t index = 0; index < cylinder_count; ++index) {
            const auto &source = robot_desc->cylinder_drives[index];
            SimulationRobot::CylinderDriveState drive;
            drive.joint = source.joint;
            drive.control = source.control;
            drive.approach_speed = source.approach_speed;
            drive.working_speed = source.working_speed;
            drive.return_speed = source.return_speed;
            drive.change_point = source.change_point;
            drive.retracted_position = source.retracted_position;
            drive.channel_a = blueprint.channels[source.channel_a].id;
            drive.has_channel_b = source.channel_b != UINT32_MAX;
            if (drive.has_channel_b) drive.channel_b = blueprint.channels[source.channel_b].id;
            drive.normally_to_a = source.normally_to_a != 0;
            drive.to_a = drive.normally_to_a;
            drive.extension_force = source.extension_force;
            drive.retraction_force = source.retraction_force;
            drive.extend_sign = source.extend_sign;
            binding->cylinder_drives_.push_back(std::move(drive));
        }
        for (uint32_t index = 0; index < velocity_count; ++index) {
            const auto &source = robot_desc->velocity_drives[index];
            SimulationRobot::VelocityDriveState drive;
            drive.joint = source.joint;
            drive.speed_channel = blueprint.channels[source.speed_channel].id;
            drive.direction_channel = blueprint.channels[source.direction_channel].id;
            drive.radians_per_speed_unit = source.radians_per_speed_unit;
            drive.max_effort = source.max_effort;
            drive.max_rate = source.max_rate;
            binding->velocity_drives_.push_back(std::move(drive));
        }
        const auto robot_index = static_cast<uint32_t>(bindings_.size());
        uint32_t root = 0;
        for (uint32_t candidate = 0; candidate < blueprint.link_count; ++candidate) {
            bool child = false;
            for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint)
                child = child || blueprint.joints[joint].child_link == candidate;
            if (!child) { root = candidate; break; }
        }
        auto rest_poses = link_rest_poses(blueprint, robot_index, root);
        rk_simulation_pose chosen_initial{};
        chosen_initial.struct_size = sizeof(chosen_initial);
        chosen_initial.position[0] = static_cast<double>(robot_index);
        chosen_initial.rotation[3] = 1.0;
        if (initial_pose) {
            chosen_initial = *initial_pose;
            const auto authored_root = xform_from(rest_poses[root].pos, rest_poses[root].rot);
            const auto requested_root = xform_from(chosen_initial.position, chosen_initial.rotation);
            const auto root_delta = xform_compose(requested_root, xform_inverse(authored_root));
            for (auto &rest_pose : rest_poses)
                rest_pose = xform_compose(root_delta, rest_pose);
        }
        nkscene_transaction transaction = 0;
        require_scene(nkscene_transaction_begin(scene_, &transaction),
                      "nkscene_transaction_begin");
        for (uint32_t index = 0; index < blueprint.link_count; ++index) {
            nkscene_node_id node{};
            if (nkscene_tx_create_node(transaction, &node) != NKS_OK) {
                nkscene_transaction_cancel(transaction);
                throw std::runtime_error("nkscene_tx_create_node");
            }
            const auto transform = to_scene_transform(rest_poses[index]);
            if (nkscene_tx_set_transform(transaction, node, &transform) != NKS_OK) {
                nkscene_transaction_cancel(transaction);
                throw std::runtime_error("nkscene_tx_set_transform");
            }
            binding->nodes_.push_back(node);
            nodes_.push_back(node);
        }
        nkscene_change_set changes = 0;
        require_scene(nkscene_transaction_commit_with_changes(transaction, &changes),
                      "nkscene_transaction_commit_with_changes");
        if (changes != 0)
            nkscene_change_set_destroy(changes);

        // A batch the caller has open takes the robot too, and compiles it when the caller ends it.
        const auto began = nksim_world_begin_topology_update(world);
        if (began != NKSIM_ERROR_INVALID_STATE) {
            require_sim(began, "nksim_world_begin_topology_update");
            topology_update = true;
        }
        const bool has_tool = robot_desc &&
            robot_desc->tool_shape_count > 0;
        if (has_tool && (robot_desc->tool_link_index >= blueprint.link_count ||
                         robot_desc->tool_shape_count > 16))
            throw std::invalid_argument("invalid tool attachment link or piece count");
        const auto link_shape_count = robot_desc
            ? robot_desc->link_shape_count : 0;
        if (link_shape_count > RK_MAX_LINK_SHAPES)
            throw std::invalid_argument("too many link collision shapes");
        for (uint32_t index = 0; index < link_shape_count; ++index)
            if (!valid_link_shape(robot_desc->link_shapes[index], blueprint.link_count))
                throw std::invalid_argument("invalid link collision shape");
        const auto contact_pair_count = robot_desc
            ? robot_desc->contact_pair_count : 0;
        if (contact_pair_count > RK_MAX_CONTACT_PAIRS)
            throw std::invalid_argument("too many contact pairs");
        for (uint32_t index = 0; index < contact_pair_count; ++index) {
            const auto &pair = robot_desc->contact_pairs[index];
            if (pair.shape_a >= link_shape_count || pair.shape_b >= link_shape_count ||
                robot_desc->link_shapes[pair.shape_a].link == robot_desc->link_shapes[pair.shape_b].link)
                throw std::invalid_argument("invalid contact pair");
        }
        const auto link_hull_count = robot_desc
            ? robot_desc->link_hull_count : 0;
        if (link_hull_count > RK_MAX_LINK_HULLS)
            throw std::invalid_argument("too many link hulls");
        const auto validate_hull = [&](const rk_simulation_link_hull &hull) {
            if (hull.link >= blueprint.link_count || hull.vertex_count < 4 || hull.vertex_count > 64)
                throw std::invalid_argument("invalid link hull");
            if (!valid_contact_surface(hull.friction, hull.friction_dimensions,
                    hull.contact_time_constant, hull.contact_damping_ratio, hull.contact_filter))
                throw std::invalid_argument("invalid link hull contact surface");
            for (uint32_t coordinate = 0; coordinate < hull.vertex_count * 3; ++coordinate)
                if (!std::isfinite(hull.vertices[coordinate]))
                    throw std::invalid_argument("link hull vertex is not finite");
        };
        for (uint32_t index = 0; index < link_hull_count; ++index)
            validate_hull(robot_desc->link_hulls[index]);
        for (uint32_t index = 0; index < extra_hull_count; ++index)
            validate_hull(extra_hulls[index]);
        // The compound part each link shape becomes, for its contact pairs.
        std::vector<uint32_t> shape_parts(link_shape_count, 0);
        for (uint32_t index = 0; index < blueprint.link_count; ++index) {
            nksim_body_desc desc{};
            desc.struct_size = sizeof(desc);
            desc.node = binding->nodes_[index];
            desc.motion_type = index == root && !blueprint.floating_base
                ? NKSIM_MOTION_KINEMATIC : NKSIM_MOTION_DYNAMIC;
            desc.mass = blueprint.links[index].mass;
            desc.has_inertial_properties = 1;
            std::copy_n(blueprint.links[index].center_of_mass, 3, desc.center_of_mass);
            std::copy_n(blueprint.links[index].inertia_tensor, 9, desc.inertia_tensor);
            desc.shape = shape_;
            desc.rest_contact_group = robot_desc ? robot_desc->rest_contact_group : 0;
            bool has_link_shape = robot_desc;
            const auto hull_count = robot_desc
                ? robot_desc->collision_hull_count[index] : 0;
            if (hull_count != 0 && (hull_count < 4 || hull_count > 64))
                throw std::invalid_argument("invalid link collision hull vertex count");
            if (hull_count > 0) {
                nksim_shape link_shape = 0;
                const auto *vertices = robot_desc->collision_hull_vertices + index * 64 * 3;
                require_sim(nksim_shape_create_convex(world, vertices, hull_count * 3,
                                                      &link_shape), "nksim_shape_create_convex(link)");
                link_shapes_.push_back(link_shape);
                desc.shape = link_shape;
                has_link_shape = true;
            } else if (has_link_shape) {
                double extents[3]{};
                for (int axis = 0; axis < 3; ++axis)
                    extents[axis] = robot_desc->collision_half_extents[index * 3 + axis];
                has_link_shape = extents[0] > 0.0 && extents[1] > 0.0 && extents[2] > 0.0;
                if (has_link_shape) {
                    nksim_shape link_shape = 0;
                    require_sim(nksim_shape_create_box(world, extents, &link_shape),
                                "nksim_shape_create_box(link)");
                    link_shapes_.push_back(link_shape);
                    desc.shape = link_shape;
                }
            }
            // A link with primitive shapes or a tool collides through one
            // compound of its explicit hull or box, the primitives, and the
            // tool pieces, each posed in the link frame.
            std::vector<nksim_shape> children;
            std::vector<nksim_shape_pose> poses;
            const auto add_child = [&](nksim_shape child, const double position[3],
                                       const double rotation[4]) {
                nksim_shape_pose pose{};
                std::copy_n(position, 3, pose.position);
                std::copy_n(rotation, 4, pose.rotation);
                children.push_back(child);
                poses.push_back(pose);
            };
            constexpr double origin[3] = {0.0, 0.0, 0.0};
            constexpr double identity[4] = {0.0, 0.0, 0.0, 1.0};
            // A link made of several parts carries one hull per part, already in
            // the link frame.
            const auto attach_hull = [&](const rk_simulation_link_hull &hull) {
                if (hull.link != index) return;
                if (children.empty() && has_link_shape) add_child(desc.shape, origin, identity);
                nksim_shape piece = 0;
                require_sim(nksim_shape_create_convex(world, hull.vertices, hull.vertex_count * 3, &piece),
                            "nksim_shape_create_convex(link hull)");
                nksim_surface surface{};
                surface.struct_size = sizeof(surface);
                std::copy_n(hull.friction, 3, surface.friction);
                surface.friction_dimensions = hull.friction_dimensions;
                surface.contact_time_constant = hull.contact_time_constant;
                surface.contact_damping_ratio = hull.contact_damping_ratio;
                surface.contact_filter = hull.contact_filter;
                require_sim(nksim_shape_set_surface(world, piece, &surface),
                            "nksim_shape_set_surface(link hull)");
                link_shapes_.push_back(piece);
                add_child(piece, origin, identity);
                has_link_shape = true;
            };
            for (uint32_t hull_index = 0; hull_index < link_hull_count; ++hull_index)
                attach_hull(robot_desc->link_hulls[hull_index]);
            for (uint32_t hull_index = 0; hull_index < extra_hull_count; ++hull_index)
                attach_hull(extra_hulls[hull_index]);
            for (uint32_t shape_index = 0; shape_index < link_shape_count; ++shape_index) {
                const auto &source = robot_desc->link_shapes[shape_index];
                if (source.link != index) continue;
                if (children.empty() && has_link_shape) add_child(desc.shape, origin, identity);
                nksim_shape primitive = create_collision_shape(world, source);
                link_shapes_.push_back(primitive);
                shape_parts[shape_index] = static_cast<uint32_t>(children.size());
                add_child(primitive, source.position, source.rotation);
                has_link_shape = true;
            }
            if (has_tool && index == robot_desc->tool_link_index) {
                if (!std::isfinite(robot_desc->tool_margin) ||
                    robot_desc->tool_margin < 0.0)
                    throw std::invalid_argument("invalid tool contact margin or gap");
                if (children.empty()) add_child(desc.shape, origin, identity);
                binding->tool_link_ = index;
                binding->tool_part_start_ = static_cast<uint32_t>(children.size());
                binding->tool_part_count_ = robot_desc->tool_shape_count;
                for (uint32_t piece = 0; piece < robot_desc->tool_shape_count; ++piece) {
                    const auto &source = robot_desc->tool_shapes[piece];
                    if (!valid_link_shape(source, blueprint.link_count) || source.link != index ||
                        !std::isfinite(robot_desc->tool_shape_gap[piece]) || robot_desc->tool_shape_gap[piece] < 0)
                        throw std::invalid_argument("invalid tool collision shape");
                    nksim_shape tool_shape = create_collision_shape(world, source);
                    require_sim(nksim_shape_set_contact(world, tool_shape,
                        robot_desc->tool_margin, robot_desc->tool_shape_gap[piece]), "nksim_shape_set_contact(tool)");
                    link_shapes_.push_back(tool_shape);
                    add_child(tool_shape, source.position, source.rotation);
                }
                has_link_shape = true;
            }
            if (!children.empty()) {
                nksim_shape compound = 0;
                require_sim(nksim_shape_create_compound(world, children.data(), poses.data(),
                    static_cast<uint32_t>(children.size()), &compound),
                    "nksim_shape_create_compound(link)");
                link_shapes_.push_back(compound);
                desc.shape = compound;
            }
            // Layer 2 is an opt-out category for a robot's own links. It
            // still collides with ordinary layer-1 environment geometry,
            // while two opt-out links do not collide with one another.
            // A link with no shape under the "none" approximation collides
            // with nothing. Clearing only its mask is not enough: a contact
            // forms when either body's layer meets the other's mask, so the
            // environment's own mask would still catch it.
            const bool self_collision_disabled = blueprint.self_collision == RK_SELF_COLLISION_DISABLED;
            const bool collides = has_link_shape ||
                blueprint.collision_approximation != RK_COLLISION_APPROXIMATION_NONE;
            desc.collision_layer = !collides ? 0 : self_collision_disabled ? 2 : 1;
            desc.collision_mask = collides ? 1 : 0;
            nksim_body body = 0;
            require_sim(nksim_body_create(world, &desc, &body), "nksim_body_create");
            binding->bodies_.push_back(body);
            bodies_.push_back(body);
        }
        for (uint32_t index = 0; index < blueprint.joint_count; ++index) {
            const auto &source = blueprint.joints[index];
            nksim_joint_desc desc{};
            desc.struct_size = sizeof(desc);
            desc.type = source.type;
            desc.body_a = binding->bodies_[source.parent_link];
            desc.body_b = binding->bodies_[source.child_link];
            std::copy_n(source.parent_frame_position, 3, desc.anchor_a);
            std::copy_n(source.child_frame_position, 3, desc.anchor_b);
            const auto *q = source.parent_frame_rotation;
            const auto *a = source.axis;
            const double t[3] = {
                2.0 * (q[1]*a[2] - q[2]*a[1]),
                2.0 * (q[2]*a[0] - q[0]*a[2]),
                2.0 * (q[0]*a[1] - q[1]*a[0])
            };
            desc.axis_a[0] = a[0] + q[3]*t[0] + q[1]*t[2] - q[2]*t[1];
            desc.axis_a[1] = a[1] + q[3]*t[1] + q[2]*t[0] - q[0]*t[2];
            desc.axis_a[2] = a[2] + q[3]*t[2] + q[0]*t[1] - q[1]*t[0];
            std::copy_n(source.parent_frame_rotation, 4, desc.rotation_a);
            std::copy_n(source.child_frame_rotation, 4, desc.rotation_b);
            // A cylinder's overtravel is its compressible end cushion: keep
            // the physics stop at the stroke boundary while the runtime tolerates
            // that small penetration in the observed joint position.
            const double overtravel = blueprint.external_joint[index] ? 0.0 : blueprint.joint_overtravel[index];
            desc.lower_limit = source.lower_limit - overtravel;
            desc.upper_limit = source.upper_limit + overtravel;
            // SimKit uses zero for an unspecified force ceiling. A negative
            // sentinel preserves an explicit zero-effort RobotKit limit.
            desc.max_force = (source.limit_flags & RK_LIMIT_EFFORT) && source.max_effort == 0.0
                ? -1.0 : source.max_effort;
            {
                const auto &dynamics = blueprint.joint_dynamics[index];
                desc.armature = dynamics.armature;
                desc.damping = dynamics.damping;
                desc.friction_loss = dynamics.friction_loss;
                desc.limit_time_constant = dynamics.limit_time_constant;
                desc.limit_damping_ratio = dynamics.limit_damping_ratio;
                std::copy_n(dynamics.limit_impedance, 5, desc.limit_impedance);
                desc.bias_force = dynamics.bias_force;
            }
            for (uint32_t drive_index = 0; drive_index < cylinder_count; ++drive_index) {
                const auto &drive = robot_desc->cylinder_drives[drive_index];
                if (drive.joint != index) continue;
                desc.max_force = std::max(desc.max_force,
                    std::max(drive.extension_force, drive.retraction_force));
                if (drive.control == RK_CYLINDER_PRESSURE_EFFORT || drive.control == RK_CYLINDER_PRESSURE_HELD)
                    desc.damping += std::max(drive.extension_force, drive.retraction_force) /
                        drive.rated_speed;
            }
            nksim_joint joint = 0;
            require_sim(nksim_joint_create(world, &desc, &joint), "nksim_joint_create");
            binding->joints_.push_back(joint);
            const bool external_joint = blueprint.external_joint[index] != 0;
            binding->actuated_joints_.push_back(source.type != RK_RUNTIME_JOINT_FIXED && !external_joint);
            joints_.push_back(joint);
        }
        for (uint32_t i = 0; i < brake_count; ++i) {
            const auto &source = robot_desc->brakes[i];
            require_sim(nksim_joint_configure_brake(world, binding->joints_[source.joint],
                source.holding_effort, source.release_delay, source.application_delay), "nksim_joint_configure_brake");
            for (uint32_t j = 0; j < blueprint.brake_count; ++j)
                if (blueprint.brakes[j].joint == source.joint)
                    binding->brakes_.push_back({source.joint, blueprint.channels[blueprint.brakes[j].release_channel].id});
        }
        // A process drive may command its joint before any controller joint
        // target has staged a command. Keep its applied state from the first tick.
        binding->commanded_.resize(blueprint.joint_count);
        // Parallel powered drive shafts need independent targets for squaring.
        // An unpowered idler following the same axis is not a second drive. Keep
        // ordinary single-output transmissions physically constrained so their
        // load and shaft cannot drift apart while tracking a moving target.
        std::vector<uint8_t> independent_coupling(blueprint.joint_count, 0);
        for (uint32_t i = 0; i < blueprint.coupling_count; ++i)
            for (uint32_t k = 0; k < i; ++k)
                if (blueprint.couplings[i].leader == blueprint.couplings[k].leader &&
                    blueprint.couplings[i].follower != blueprint.couplings[k].follower &&
                    (blueprint.joints[blueprint.couplings[i].follower].limit_flags & RK_LIMIT_EFFORT) &&
                    blueprint.joints[blueprint.couplings[i].follower].max_effort > 0.0 &&
                    (blueprint.joints[blueprint.couplings[k].follower].limit_flags & RK_LIMIT_EFFORT) &&
                    blueprint.joints[blueprint.couplings[k].follower].max_effort > 0.0)
                    independent_coupling[blueprint.couplings[i].leader] = 1;
        for (uint32_t pass = 0; pass < blueprint.joint_count; ++pass) {
            bool changed = false;
            for (uint32_t i = 0; i < blueprint.coupling_count; ++i) {
                const auto &term = blueprint.couplings[i];
                if (independent_coupling[term.leader] || independent_coupling[term.follower]) {
                    changed |= !independent_coupling[term.leader] || !independent_coupling[term.follower];
                    independent_coupling[term.leader] = independent_coupling[term.follower] = 1;
                }
            }
            if (!changed) break;
        }
        // Motor-held shafts drive their physical coupling group, including squared drives: both shafts contribute
        // their reflected holds to the load. Independent counter references can differ without adding an axis target.
        uint32_t world_features = 0;
        require_sim(nksim_world_get_features(world, &world_features), "nksim_world_get_features");
        const bool device_holds = virtual_endpoint && robot_desc &&
            (world_features & NKSIM_WORLD_FEATURE_COMPLIANT_COUPLINGS);
        std::vector<uint8_t> motor_held_group(blueprint.joint_count, 0);
        if (world_features & NKSIM_WORLD_FEATURE_COMPLIANT_COUPLINGS) {
            for (uint32_t i = 0; i < blueprint.joint_count; ++i)
                motor_held_group[i] = device_holds ? device_hold_stiffness[i] > 0.0
                    : blueprint.joint_stepper[i].steps_per_unit != 0.0 && blueprint.joint_servo[i].stiffness > 0.0;
            for (bool changed = true; changed;) {
                changed = false;
                for (uint32_t i = 0; i < blueprint.coupling_count; ++i) {
                    const auto leader = blueprint.couplings[i].leader, follower = blueprint.couplings[i].follower;
                    if (motor_held_group[leader] == motor_held_group[follower]) continue;
                    motor_held_group[leader] = motor_held_group[follower] = 1;
                    changed = true;
                }
            }
        }
        std::vector<uint8_t> physical_coupling(blueprint.joint_count, 0);
        for (uint32_t i = 0; i < blueprint.joint_count; ++i)
            physical_coupling[i] = !independent_coupling[i] || motor_held_group[i];
        // A servo hold carries its coupled load. Stepper groups above also combine the reflected holds of squared
        // shafts on backends with compliant coupling support; other independent groups retain their separate targets.
        if (blueprint.struct_size >= offsetof(rk_robot_runtime_blueprint, joint_servo) +
                sizeof(blueprint.joint_servo))
            for (uint32_t i = 0; i < blueprint.joint_count; ++i)
                physical_coupling[i] |= blueprint.joint_servo[i].stiffness > 0.0 && !independent_coupling[i];
        // Multiple-input mechanisms keep their physical summed constraint.
        for (uint32_t i = 0; i < blueprint.coupling_count; ++i)
            for (uint32_t k = 0; k < i; ++k)
                if (blueprint.couplings[i].follower == blueprint.couplings[k].follower)
                    physical_coupling[blueprint.couplings[i].follower] = 1;
        for (uint32_t pass = 0; pass < blueprint.joint_count; ++pass) {
            bool changed = false;
            for (uint32_t i = 0; i < blueprint.coupling_count; ++i) {
                const auto &term = blueprint.couplings[i];
                if (physical_coupling[term.leader] || physical_coupling[term.follower]) {
                    changed |= !physical_coupling[term.leader] || !physical_coupling[term.follower];
                    physical_coupling[term.leader] = physical_coupling[term.follower] = 1;
                }
            }
            if (!changed) break;
        }
        binding->joint_brake_state_.assign(blueprint.joint_count, SimulationRobot::BrakeContact{});
        binding->brake_group_.assign(blueprint.joint_count, 0);
        for (const auto &brake : binding->brakes_) binding->brake_group_[brake.joint] = 1;
        bool expanded = true;
        while (expanded) {
            expanded = false;
            for (uint32_t i = 0; i < blueprint.coupling_count; ++i) {
                const auto &coupling = blueprint.couplings[i];
                if (!(binding->brake_group_[coupling.leader] || binding->brake_group_[coupling.follower])) continue;
                if (!binding->brake_group_[coupling.leader] || !binding->brake_group_[coupling.follower]) expanded = true;
                binding->brake_group_[coupling.leader] = binding->brake_group_[coupling.follower] = 1;
            }
        }
        for (uint32_t index = 0; index < blueprint.coupling_count; ++index) {
            const auto &source = blueprint.couplings[index];
            if (!physical_coupling[source.follower]) {
                binding->kinematic_couplings_.push_back(source);
                continue;
            }
            nksim_joint_coupling_desc coupling{};
            coupling.struct_size = sizeof(coupling);
            coupling.leader = binding->joints_[source.leader];
            coupling.follower = binding->joints_[source.follower];
            coupling.ratio = source.ratio;
            coupling.offset = source.offset;
            coupling.stiffness = blueprint.coupling_stiffness[index];
            coupling.damping_ratio = blueprint.coupling_damping_ratio[index];
            require_sim(nksim_joint_couple(world, &coupling), "nksim_joint_couple");
        }
        for (uint32_t index = 0; index < contact_pair_count; ++index) {
            const auto &source = robot_desc->contact_pairs[index];
            nksim_contact_pair_desc pair{};
            pair.struct_size = sizeof(pair);
            pair.body_a = binding->bodies_[robot_desc->link_shapes[source.shape_a].link];
            pair.part_a = shape_parts[source.shape_a];
            pair.body_b = binding->bodies_[robot_desc->link_shapes[source.shape_b].link];
            pair.part_b = shape_parts[source.shape_b];
            pair.surface.struct_size = sizeof(pair.surface);
            pair.surface.friction_dimensions = source.friction_dimensions;
            std::copy_n(source.friction, 3, pair.surface.friction);
            pair.surface.contact_time_constant = source.contact_time_constant;
            pair.surface.contact_damping_ratio = source.contact_damping_ratio;
            require_sim(nksim_contact_pair_create(world, &pair), "nksim_contact_pair_create");
        }
        const auto closure_count = robot_desc
            ? robot_desc->closure_count : 0;
        if (closure_count > 64) throw std::invalid_argument("too many assembly closures");
        for (uint32_t index = 0; index < closure_count; ++index) {
            const auto &source = robot_desc->closures[index];
            if (source.parent_link >= blueprint.link_count ||
                source.child_link >= blueprint.link_count)
                throw std::invalid_argument("assembly closure references an invalid link");
            nksim_closure_desc closure{};
            closure.struct_size = sizeof(closure);
            closure.type = source.type;
            closure.body_a = binding->bodies_[source.parent_link];
            closure.body_b = binding->bodies_[source.child_link];
            std::copy_n(source.anchor_parent, 3, closure.anchor_a);
            std::copy_n(source.axis_parent, 3, closure.axis_a);
            require_sim(nksim_closure_create(world, &closure), "nksim_closure_create");
        }
        // Servo motor joints (see rk_robot_joint_servo) carry the joints coupled to them, which then
        // take no commands of their own.
        binding->slip_.assign(blueprint.joint_count, 0.0);
        binding->squaring_offset_.assign(blueprint.joint_count, 0.0);
        binding->counter_origin_.assign(blueprint.joint_count, 0.0);
        binding->squaring_hold_.assign(blueprint.joint_count, 0);
        binding->squaring_position_.assign(blueprint.joint_count, 0.0);
        binding->servo_.assign(blueprint.joint_count, rk_robot_joint_servo{});
        binding->servo_feedforward_.assign(blueprint.joint_count, 0.0);
        binding->stepper_.assign(blueprint.joint_count, rk_robot_joint_stepper{});
        binding->motor_position_.assign(blueprint.joint_count, 0.0);
        binding->physical_positions_.assign(blueprint.joint_count, 0.0);
        binding->motor_velocity_.assign(blueprint.joint_count, 0.0);
        binding->motor_modes_.assign(blueprint.joint_count, SimulationRobot::JointCommand{});
        if (!virtual_endpoint) {
            std::copy_n(blueprint.joint_stepper, blueprint.joint_count, binding->stepper_.begin());
            std::vector<uint8_t> counter_group(blueprint.joint_count, 0);
            for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint)
                counter_group[joint] = binding->stepper_[joint].steps_per_unit != 0.0;
            for (bool changed = true; changed;) {
                changed = false;
                for (uint32_t i = 0; i < blueprint.coupling_count; ++i) {
                    const auto a = blueprint.couplings[i].leader, b = blueprint.couplings[i].follower;
                    if (counter_group[a] == counter_group[b]) continue;
                    counter_group[a] = counter_group[b] = 1;
                    changed = true;
                }
            }
            std::vector<uint32_t> measured;
            for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
                const bool counter = binding->stepper_[joint].steps_per_unit != 0.0;
                binding->motor_feedback_enabled_ |= counter;
                if (counter_group[joint] && (counter || blueprint.joint_servo[joint].stiffness > 0.0))
                    measured.push_back(joint);
            }
            if (binding->motor_feedback_enabled_ && !binding->motor_feedback_.configure(blueprint, measured, true))
                throw std::invalid_argument("motor counters cannot observe every independent axis in their coupling group");
        }

        binding->passive_.assign(blueprint.joint_count, 0);
        binding->interpolate_position_ = robot_desc && (robot_desc->flags & RK_SIMULATION_ROBOT_INTERPOLATE_POSITION);
        binding->step_ = fixed_timestep_;
        {
            std::copy_n(blueprint.joint_servo, blueprint.joint_count, binding->servo_.begin());
            std::vector<uint32_t> group(blueprint.joint_count);
            for (uint32_t index = 0; index < blueprint.joint_count; ++index) group[index] = index;
            const auto find = [&group](uint32_t joint) {
                while (group[joint] != joint) joint = group[joint] = group[group[joint]];
                return joint;
            };
            // Only a physical coupling carries a joint; a kinematic one (a squared pair) leaves each joint its own target.
            for (uint32_t index = 0; index < blueprint.coupling_count; ++index)
                if (physical_coupling[blueprint.couplings[index].follower])
                    group[find(blueprint.couplings[index].leader)] = find(blueprint.couplings[index].follower);
            // A backend that does not simulate a drive's dynamics (the deterministic one) sets a follower from its leaders
            // whatever holds it, so a hold carries nothing there: every joint keeps its own target.
            const bool carries = (world_features & NKSIM_WORLD_FEATURE_COMPLIANT_COUPLINGS) != 0;
            std::vector<uint8_t> driven(blueprint.joint_count, 0);
            for (uint32_t index = 0; index < blueprint.joint_count; ++index)
                if (carries && binding->servo_[index].stiffness > 0.0 && physical_coupling[index]) driven[find(index)] = 1;
            for (uint32_t index = 0; index < blueprint.coupling_count; ++index)
                for (const auto joint : {blueprint.couplings[index].leader, blueprint.couplings[index].follower})
                    if (driven[find(joint)] && binding->servo_[joint].stiffness <= 0.0)
                        binding->passive_[joint] = 1;
        }
        if (robot_desc && (robot_desc->flags & RK_SIMULATION_ROBOT_EXPLICIT_EXCLUDES)) {
            if (robot_desc->struct_size < offsetof(rk_simulation_robot_desc, link_excludes) +
                    sizeof(robot_desc->link_excludes) ||
                robot_desc->link_exclude_count > RK_MAX_LINK_EXCLUDES)
                throw std::invalid_argument("explicit link excludes need the descriptor's exclude tail");
            std::vector<uint32_t> pairs;
            for (uint32_t index = 0; index < robot_desc->link_exclude_count; ++index) {
                const auto a = robot_desc->link_excludes[2 * index], b = robot_desc->link_excludes[2 * index + 1];
                if (a >= blueprint.link_count || b >= blueprint.link_count || a == b)
                    throw std::invalid_argument("invalid link exclude");
                pairs.push_back(a);
                pairs.push_back(b);
            }
            require_sim(nksim_world_set_exclusions(world, binding->bodies_.data(), blueprint.link_count,
                                                   pairs.data(), uint32_t(pairs.size())),
                        "nksim_world_set_exclusions");
        }
        if (topology_update) {
            topology_update = false;
            require_sim(nksim_world_end_topology_update(world), "nksim_world_end_topology_update");
        }
        binding->device_free_.assign(blueprint.joint_count, 0);
        binding->device_previous_.assign(blueprint.joint_count, std::nullopt);
        binding->device_hold_stiffness_ = std::move(device_hold_stiffness);
        binding->device_hold_damping_ = std::move(device_hold_damping);
        if (device_holds) {
            // A device drives the joints its actuators measure. The rest of a spring coupling is left to the physics,
            // where the physics simulates springs: a backend with ideal couplings sets a follower from its leaders, so
            // there the device keeps driving every joint it reconstructs. A shaft its motor holds carries its whole
            // mechanism (`motor_held_group`, physical above), rigid or not.
            std::vector<uint8_t> measured(blueprint.joint_count, 0);
            for (const auto joint : device_measured_joints)
                if (joint < blueprint.joint_count) measured[joint] = 1;
            for (uint32_t index = 0; index < blueprint.joint_count; ++index)
                if (motor_held_group[index] && !measured[index]) binding->device_free_[index] = 1;
            for (uint32_t index = 0; index < blueprint.coupling_count; ++index) {
                if (!spring_coupling(blueprint, index)) continue;
                for (const auto joint : {blueprint.couplings[index].leader, blueprint.couplings[index].follower})
                    if (!measured[joint]) binding->device_free_[joint] = 1;
            }
            // The load's rigid partners (the idlers that turn with the carriage) are free with it.
            for (bool changed = true; changed;) {
                changed = false;
                for (uint32_t index = 0; index < blueprint.coupling_count; ++index) {
                    const auto leader = blueprint.couplings[index].leader, follower = blueprint.couplings[index].follower;
                    if (binding->device_free_[leader] == binding->device_free_[follower]) continue;
                    const auto other = binding->device_free_[leader] ? follower : leader;
                    if (measured[other]) continue;
                    binding->device_free_[other] = 1;
                    changed = true;
                }
            }
        }
        if (robot_desc && (robot_desc->flags & RK_SIMULATION_ROBOT_HOLD_AT_REST)) {
            std::vector<uint8_t> held(blueprint.joint_count, 0);
            for (uint32_t index = 0; index < blueprint.joint_count; ++index)
                held[index] = binding->actuated_joints_[index];
            for (uint32_t index = 0; index < blueprint.coupling_count; ++index)
                held[blueprint.couplings[index].follower] = 0;
            // A servo motor is held at rest by its servo, wherever it sits in its couplings.
            for (uint32_t index = 0; index < blueprint.joint_count; ++index) {
                if (binding->servo_[index].stiffness > 0.0) held[index] = binding->actuated_joints_[index];
                // An applied brake holds its joint mechanically until explicitly released.
                if (binding->passive_[index] || binding->device_free_[index] || binding->brake_group_[index]) held[index] = 0;
            }
            for (uint32_t index = 0; index < blueprint.joint_count; ++index)
                    if (blueprint.external_joint[index]) held[index] = 0;
            binding->hold_at_rest(std::move(held));
        }
        bindings_.push_back(binding);
        virtual_bindings_.push_back(virtual_endpoint ? binding : nullptr);
        virtual_devices_.push_back(virtual_endpoint);
        binding->base_body_ = binding->bodies_[root];
        robot_base_bodies_.push_back(binding->base_body_);
        robot_floating_.push_back(blueprint.floating_base != 0);
        robot_initial_poses_.push_back(chosen_initial);
        robot_base_poses_.push_back(chosen_initial);
        robot_tick_poses_.push_back(chosen_initial);
        drives_.emplace_back();
        for (uint32_t i = 0; i < (blueprint.sensor_count ? blueprint.sensor_count : 3); ++i) {
            SimulationRobot::SensorState sensor;
            if (blueprint.sensor_count) sensor.config = blueprint.sensors[i];
            else {
                sensor.config.kind = i + 1;
                sensor.config.link = root;
                sensor.config.rotation[3] = 1.0;
                sensor.config.ray_count = 8;
                sensor.config.max_range = 10.0;
            }
            {
                sensor.joint = blueprint.sensor_joint[i];
                sensor.window_lower = blueprint.sensor_window_lower[i];
                sensor.window_upper = blueprint.sensor_window_upper[i];
                sensor.hysteresis = blueprint.sensor_hysteresis[i];
            }
            if (sensor.config.kind == RK_SENSOR_AT_SPEED) {
                // Resolve the drive's live setpoint into the measured shaft coordinate once.
                // A sum coupling cannot be inverted from one drive's command.
                struct Reference { uint32_t joint; double scale; };
                std::vector<Reference> pending{{sensor.joint, 1.0}};
                std::vector<bool> visited(blueprint.joint_count, false);
                for (std::size_t next = 0; next < pending.size(); ++next) {
                    const auto reference = pending[next];
                    if (reference.joint >= visited.size() || visited[reference.joint]) continue;
                    visited[reference.joint] = true;
                    for (const auto &drive : binding->velocity_drives_)
                        if (drive.joint == reference.joint) {
                            if (sensor.speed_reference_joint != UINT32_MAX)
                                throw std::invalid_argument("At-speed sensor has multiple drive references");
                            sensor.speed_reference_joint = reference.joint;
                            sensor.speed_reference_scale = reference.scale;
                        }
                    for (uint32_t coupling = 0; coupling < blueprint.coupling_count; ++coupling) {
                        const auto &relation = blueprint.couplings[coupling];
                        uint32_t terms = 0;
                        for (uint32_t term = 0; term < blueprint.coupling_count; ++term)
                            if (blueprint.couplings[term].follower == relation.follower) ++terms;
                        if (terms != 1 || relation.ratio == 0.0) continue;
                        if (relation.leader == reference.joint)
                            pending.push_back({relation.follower, reference.scale / relation.ratio});
                        else if (relation.follower == reference.joint)
                            pending.push_back({relation.leader, reference.scale * relation.ratio});
                    }
                }
                // Direct velocity commands also supply a live reference without a process drive.
                if (sensor.speed_reference_joint == UINT32_MAX) sensor.speed_reference_joint = sensor.joint;
            }
            binding->sensors_.push_back(sensor);
        }
        binding->reset_sensors();

        auto runtime = std::make_shared<RobotRuntime>(blueprint,
            virtual_endpoint ? std::static_pointer_cast<RobotEndpoint>(virtual_endpoint)
                             : std::static_pointer_cast<RobotEndpoint>(binding), period_);
        runtime->set_externally_driven(true);
        const auto handle = internal::register_runtime(runtime);
        runtimes_.push_back(std::move(runtime));
        handles_.push_back(handle);
        out_runtime = handle;
        return RK_OK;
    } catch (const std::bad_alloc &) {
        if (topology_update)
            (void)nksim_world_end_topology_update(world);
        return RK_ERROR_OUT_OF_MEMORY;
    } catch (...) {
        if (topology_update)
            (void)nksim_world_end_topology_update(world);
        return RK_ERROR_BACKEND;
    }
}


} // namespace robotkit
