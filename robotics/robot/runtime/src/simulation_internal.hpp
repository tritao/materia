#pragma once

#include "simulation.hpp"

#include <vector>

namespace robotkit::sim_detail {

struct Xform {
    double pos[3] = {0.0, 0.0, 0.0};
    double rot[4] = {0.0, 0.0, 0.0, 1.0};
};

bool valid_pose(const double position[3], const double rotation[4]);
bool valid_contact_surface(const double friction[3], uint32_t friction_dimensions,
                           double contact_time_constant, double contact_damping_ratio,
                           uint32_t contact_filter);
void require_sim(nksim_result result, const char *operation);
void require_scene(nkscene_result result, const char *operation);
bool spring_coupling(const rk_robot_runtime_blueprint &blueprint, uint32_t index);
nksim_shape create_collision_shape(nksim_world world, const rk_simulation_link_shape &source);
bool valid_link_shape(const rk_simulation_link_shape &shape, uint32_t link_count);
void quat_rotate(const double q[4], const double v[3], double out[3]);
void quat_multiply(const double a[4], const double b[4], double out[4]);
Xform xform_compose(const Xform &a, const Xform &b);
Xform xform_inverse(const Xform &a);
Xform xform_from(const double pos[3], const double rot[4]);
nkscene_transform to_scene_transform(const Xform &x);
std::vector<Xform> link_rest_poses(const rk_robot_runtime_blueprint &blueprint, uint32_t robot_index,
                                   uint32_t root);
rk_result from_sim(nksim_result result);
rk_result set_body_pose(nksim_world world, nksim_body body, const double position[3],
                        const double rotation[4]);
rk_result set_node_pose(nkscene_scene scene, nkscene_node_id node,
                        const double position[3], const double rotation[4]);
double yaw_of(const double rotation[4]);
void yaw_rotation(double yaw, double out[4]);
void angular_velocity_between(const double from[4], const double to[4], double dt, double out[3]);
bool valid_drive_geometry(double value);

} // namespace robotkit::sim_detail
