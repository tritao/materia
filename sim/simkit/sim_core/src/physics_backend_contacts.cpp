#include "physics_backend_internal.hpp"

namespace nksim::test_backend {

geometry::Overlap convex_overlap(const TestBody &a, int a_piece,
                                 const TestBody &b, int b_piece, Vec3 &witness) {
    const auto support = [](const TestBody &body, int piece, const Vec3 &world_direction) {
        const auto *part = piece < 0 ? nullptr : &body.desc.shape_parts[piece];
        const auto type = part ? part->type : body.desc.shape_type;
        const auto &parameters = part ? part->parameters : body.desc.shape_parameters;
        const auto &vertices = part ? part->vertices : body.desc.shape_vertices;
        auto position = body.state.position;
        auto rotation = body.state.rotation;
        if (part) {
            position = add(position, rotate(rotation, part->position));
            rotation = multiply(rotation, part->rotation);
        }
        const auto local_direction = rotate(conjugate(rotation), world_direction);
        Vec3 local_point{};
        if (type == NKSIM_SHAPE_BOX) {
            for (int axis = 0; axis < 3; ++axis)
                local_point[axis] = local_direction[axis] >= 0.0 ? parameters[axis] : -parameters[axis];
        } else if (type == NKSIM_SHAPE_CONVEX && vertices.size() >= 12 && vertices.size() % 3 == 0) {
            double best = -std::numeric_limits<double>::infinity();
            for (std::size_t index = 0; index < vertices.size(); index += 3) {
                const Vec3 point{vertices[index], vertices[index + 1], vertices[index + 2]};
                const double projection = local_direction[0] * point[0] +
                    local_direction[1] * point[1] + local_direction[2] * point[2];
                if (projection > best) { best = projection; local_point = point; }
            }
        }
        return add(position, rotate(rotation, local_point));
    };
    return geometry::overlap_with_witness([&](const geometry::Point &direction) {
        const auto point_a = support(a, a_piece, direction);
        const Vec3 opposite{-direction[0], -direction[1], -direction[2]};
        const auto point_b = support(b, b_piece, opposite);
        return geometry::Simplex::SupportPoint{sub(point_a, point_b), point_a, point_b};
    }, witness);
}

nksim_result TestPhysicsBackend::step(double dt, std::uint32_t substeps) {
    if (!std::isfinite(dt) || dt <= 0.0 || substeps == 0)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    const double substep = dt / static_cast<double>(substeps);
    // Position targets arrive before the physical cycle. Their measured cycle
    // displacement supplies the prescribed contact velocity for every substep.
    struct PositionCycle {
        std::uint64_t joint;
        double start, end;
    };
    std::vector<PositionCycle> position_cycles;
    if (has_effort_axes()) {
        for (auto &joint : joints)
            if (joint.target_mode == NKSIM_JOINT_TARGET_POSITION) {
                const auto previous = previous_joint_position.find(joint.id);
                position_cycles.push_back(
                    {joint.id,
                     previous == previous_joint_position.end() ? joint.state.position : previous->second,
                     joint.state.position});
                joint.state.velocity = previous == previous_joint_position.end()
                                           ? 0
                                           : (joint.state.position - previous->second) / dt;
            }
        enforce_couplings();
    }
    for (std::uint32_t iteration = 0; iteration < substeps; ++iteration) {
        if (!position_cycles.empty()) {
            const double fraction = static_cast<double>(iteration + 1) / substeps;
            for (const auto &cycle : position_cycles)
                find_joint(cycle.joint)->state.position =
                    cycle.start + fraction * (cycle.end - cycle.start);
            enforce_couplings();
            const auto result = recompute_articulated_poses(0);
            if (result != NKSIM_OK)
                return result;
        }
        contacts.clear();
        const bool force_mode = has_effort_axes();
        if (force_mode) {
            const auto result = force_step(substep);
            if (result != NKSIM_OK)
                return result;
            const auto carried = place_carriers((iteration + 1.0) / substeps, dt);
            if (carried != NKSIM_OK) return carried;
            continue;
        }
        for (auto &body : bodies) {
            if (body.desc.motion_type != NKSIM_MOTION_DYNAMIC)
                continue;
            // F4: a joint-connected body's pose is derived kinematically
            // below, not force-integrated; it must not also free-fall.
            if (parent_joint(body.id) != nullptr)
                continue;
            const double inverse_mass = body.desc.mass > 0.0 ? 1.0 / body.desc.mass : 0.0;
            for (int axis = 0; axis < 3; ++axis) {
                if (!force_mode)
                    body.state.linear_velocity[axis] +=
                        (gravity[axis] + body.force[axis] * inverse_mass) * substep;
                body.state.position[axis] += body.state.linear_velocity[axis] * substep;
            }
            if(force_mode) {
                const double speed=std::sqrt(dot3(body.state.angular_velocity,body.state.angular_velocity));
                if(speed>0) {const double angle=speed*substep, factor=std::sin(angle/2)/speed;
                    const auto w=body.state.angular_velocity;
                    body.state.rotation=normalize(multiply({w[0]*factor,w[1]*factor,w[2]*factor,std::cos(angle/2)},body.state.rotation));}
            }
        }
        // This backend is intentionally kinematic, but velocity targets must
        // still advance joint coordinates for runtime and odometry tests.
        for (auto &joint : joints) {
            if(joint.target_mode != NKSIM_JOINT_TARGET_POSITION && joint.target_mode != NKSIM_JOINT_TARGET_SERVO)
                joint.state.position += joint.state.velocity * substep;
            clamp_joint_position(joint);
        }
        enforce_couplings();
        const auto recompute_result = recompute_articulated_poses(substep);
        if (recompute_result != NKSIM_OK)
            return recompute_result;
        const auto carried = place_carriers((iteration + 1.0) / substeps, dt);
        if (carried != NKSIM_OK) return carried;
        // Deterministic backend's box contacts: each free dynamic body and each obstacle is
        // an oriented box (a convex shape's local bounds, turned with its body). The
        // separating-axis test over both boxes' face normals and their edge crossings finds
        // whether they overlap and the least push that parts them; an axis-aligned bound of a
        // turned box would reach well beyond it, so an arm link at an angle shoved parts it
        // never touched.
        struct Box { Vec3 center; std::array<Vec3, 3> axes; Vec3 half; };
        auto box_of = [](const TestBody &body, int piece) {
            Box box{};
            box.center = body.state.position;
            auto rotation = body.state.rotation;
            const auto *part = piece < 0 ? nullptr : &body.desc.shape_parts[piece];
            const auto type = part ? part->type : body.desc.shape_type;
            const auto &parameters = part ? part->parameters : body.desc.shape_parameters;
            const auto &vertices = part ? part->vertices : body.desc.shape_vertices;
            if (part) {
                box.center = add(box.center,rotate(rotation,part->position));
                rotation = multiply(rotation,part->rotation);
            }
            for (int axis = 0; axis < 3; ++axis) {
                Vec3 local{};
                local[axis] = 1.0;
                box.axes[axis] = rotate(rotation, local);
                box.half[axis] = parameters[axis];
            }
            if (type == NKSIM_SHAPE_CONVEX && !vertices.empty()) {
                Vec3 minimum{INFINITY, INFINITY, INFINITY};
                Vec3 maximum{-INFINITY, -INFINITY, -INFINITY};
                for (std::size_t i = 0; i < vertices.size(); ++i) {
                    const auto axis = i % 3;
                    minimum[axis] = std::min(minimum[axis],
                                             static_cast<double>(vertices[i]));
                    maximum[axis] = std::max(maximum[axis],
                                             static_cast<double>(vertices[i]));
                }
                for (int axis = 0; axis < 3; ++axis) box.half[axis] = (maximum[axis]-minimum[axis])*0.5;
                box.center = add(box.center, rotate(rotation,
                    {(minimum[0] + maximum[0]) * 0.5,
                     (minimum[1] + maximum[1]) * 0.5,
                     (minimum[2] + maximum[2]) * 0.5}));
            }
            return box;
        };
        auto dot3 = [](const Vec3 &a, const Vec3 &b) { return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]; };
        auto cross3 = [](const Vec3 &a, const Vec3 &b) {
            return Vec3{a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]};
        };
        auto radius = [&](const Box &box, const Vec3 &axis) {
            double r = 0.0;
            for (int i = 0; i < 3; ++i) r += std::abs(dot3(box.axes[i], axis)) * box.half[i];
            return r;
        };
        for (auto &moving : bodies) {
            if (moving.desc.motion_type != NKSIM_MOTION_DYNAMIC ||
                parent_joint(moving.id) != nullptr ||
                (moving.desc.shape_type != NKSIM_SHAPE_BOX &&
                 moving.desc.shape_type != NKSIM_SHAPE_CONVEX))
                continue;
            for (const auto &obstacle : bodies) {
                if (obstacle.id == moving.id ||
                    excluded_pairs.count({std::min(moving.id, obstacle.id),
                                          std::max(moving.id, obstacle.id)}) != 0 ||
                    (obstacle.desc.motion_type == NKSIM_MOTION_DYNAMIC &&
                     parent_joint(obstacle.id) == nullptr) ||
                    (obstacle.desc.shape_type != NKSIM_SHAPE_BOX &&
                     obstacle.desc.shape_type != NKSIM_SHAPE_CONVEX) ||
                    (moving.desc.collision_mask & obstacle.desc.collision_layer) == 0 ||
                    (obstacle.desc.collision_mask & moving.desc.collision_layer) == 0)
                    continue;
                // Keep compound gaps: its enclosing box is a broad bound,
                // never a solid contact surface. Recompute the moving pose
                // after each piece resolves a contact.
                const int moving_count = std::max(1,static_cast<int>(moving.desc.shape_parts.size()));
                const int obstacle_count = std::max(1,static_cast<int>(obstacle.desc.shape_parts.size()));
                for (int mi = 0; mi < moving_count; ++mi) for (int oi = 0; oi < obstacle_count; ++oi) {
                    const int m = moving.desc.shape_parts.empty() ? -1 : mi;
                    const int o = obstacle.desc.shape_parts.empty() ? -1 : oi;
                    auto supported = [](uint32_t type) { return type == NKSIM_SHAPE_BOX || type == NKSIM_SHAPE_CONVEX; };
                    if ((m >= 0 && !supported(moving.desc.shape_parts[m].type)) ||
                        (o >= 0 && !supported(obstacle.desc.shape_parts[o].type))) continue;
                    const auto a = box_of(moving,m), b = box_of(obstacle,o);
                    const Vec3 between{a.center[0] - b.center[0], a.center[1] - b.center[1],
                                       a.center[2] - b.center[2]};
                    // Face normals first, so a tie between a face and an edge crossing pushes off
                    // the face; an edge crossing must part the boxes clearly better to be chosen.
                    std::array<Vec3, 15> candidates{};
                    int count = 0;
                    for (int i = 0; i < 3; ++i) candidates[count++] = a.axes[i];
                    for (int i = 0; i < 3; ++i) candidates[count++] = b.axes[i];
                    for (int i = 0; i < 3; ++i)
                        for (int j = 0; j < 3; ++j) candidates[count++] = cross3(a.axes[i], b.axes[j]);
                    bool separated = false;
                    double least = std::numeric_limits<double>::infinity();
                    Vec3 normal{};
                    for (int k = 0; k < count && !separated; ++k) {
                        auto axis = candidates[k];
                        const double length = std::sqrt(dot3(axis, axis));
                        if (length < 1e-9) continue;  // parallel edges: a face axis covers it
                        for (auto &c : axis) c /= length;
                        const double distance = dot3(between, axis);
                        const double penetration = radius(a, axis) + radius(b, axis) - std::abs(distance);
                        if (penetration <= 0.0) { separated = true; break; }
                        const double weighted = k < 6 ? penetration : penetration * 1.05 + 1e-9;
                        if (weighted < least) {
                            least = weighted;
                            const double sign = distance >= 0.0 ? 1.0 : -1.0;
                            normal = {axis[0] * sign, axis[1] * sign, axis[2] * sign};
                        }
                    }
                    if (separated) continue;
                    const double push = radius(a, normal) + radius(b, normal) - std::abs(dot3(between, normal));
                    for (int axis = 0; axis < 3; ++axis) moving.state.position[axis] += normal[axis] * push;
                    const double approach = dot3(moving.state.linear_velocity, normal);
                    if (approach < 0.0)
                        for (int axis = 0; axis < 3; ++axis)
                            moving.state.linear_velocity[axis] -= approach * normal[axis];
                }
            }
        }
        // Contacts are observed once after the complete physics step. The
        // next substep clears this snapshot, so skip the all-pairs sensor
        // narrow phase on intermediate substeps.
        if (iteration + 1 < substeps) continue;
        // The kinematic test backend does not resolve robot contact forces, but
        // contact sensors still need the same geometric hit observations as
        // MuJoCo. Publish overlap points for articulated and kinematic links;
        // keep these observations separate from the free-body response above.
        auto contact_point = [&](const Box &a, const Box &b, const Vec3 &normal) {
            Vec3 reference = std::abs(normal[2]) < 0.9 ? Vec3{0.0, 0.0, 1.0} : Vec3{1.0, 0.0, 0.0};
            auto tangent_u = cross3(normal, reference);
            const double tangent_length = std::sqrt(dot3(tangent_u, tangent_u));
            for (double &axis : tangent_u) axis /= tangent_length;
            auto tangent_v = cross3(normal, tangent_u);
            const double normal_position = (dot3(a.center, normal) + radius(a, normal) +
                dot3(b.center, normal) - radius(b, normal)) * 0.5;
            auto overlap_midpoint = [&](const Vec3 &axis) {
                const double a_center = dot3(a.center, axis), b_center = dot3(b.center, axis);
                const double low = std::max(a_center - radius(a, axis), b_center - radius(b, axis));
                const double high = std::min(a_center + radius(a, axis), b_center + radius(b, axis));
                return low <= high ? (low + high) * 0.5 : (a_center + b_center) * 0.5;
            };
            return add(add(scale(normal, normal_position), scale(tangent_u, overlap_midpoint(tangent_u))),
                       scale(tangent_v, overlap_midpoint(tangent_v)));
        };
        for (auto &moving : bodies) {
            if ((moving.desc.motion_type != NKSIM_MOTION_KINEMATIC && parent_joint(moving.id) == nullptr) ||
                (moving.desc.shape_type != NKSIM_SHAPE_BOX && moving.desc.shape_type != NKSIM_SHAPE_CONVEX))
                continue;
            for (const auto &obstacle : bodies) {
                if (obstacle.id == moving.id ||
                    excluded_pairs.count({std::min(moving.id, obstacle.id), std::max(moving.id, obstacle.id)}) != 0 ||
                    (obstacle.desc.shape_type != NKSIM_SHAPE_BOX && obstacle.desc.shape_type != NKSIM_SHAPE_CONVEX) ||
                    (moving.desc.collision_mask & obstacle.desc.collision_layer) == 0 ||
                    (obstacle.desc.collision_mask & moving.desc.collision_layer) == 0)
                    continue;
                const int moving_count = std::max(1, static_cast<int>(moving.desc.shape_parts.size()));
                const int obstacle_count = std::max(1, static_cast<int>(obstacle.desc.shape_parts.size()));
                for (int mi = 0; mi < moving_count; ++mi) for (int oi = 0; oi < obstacle_count; ++oi) {
                    const int m = moving.desc.shape_parts.empty() ? -1 : mi;
                    const int o = obstacle.desc.shape_parts.empty() ? -1 : oi;
                    auto supported = [](uint32_t type) { return type == NKSIM_SHAPE_BOX || type == NKSIM_SHAPE_CONVEX; };
                    if ((m >= 0 && !supported(moving.desc.shape_parts[m].type)) ||
                        (o >= 0 && !supported(obstacle.desc.shape_parts[o].type))) continue;
                    const auto a = box_of(moving, m), b = box_of(obstacle, o);
                    const Vec3 between = sub(a.center, b.center);
                    std::array<Vec3, 15> candidates{};
                    int count = 0;
                    for (int i = 0; i < 3; ++i) candidates[count++] = a.axes[i];
                    for (int i = 0; i < 3; ++i) candidates[count++] = b.axes[i];
                    for (int i = 0; i < 3; ++i) for (int j = 0; j < 3; ++j)
                        candidates[count++] = cross3(a.axes[i], b.axes[j]);
                    bool separated = false;
                    double least = std::numeric_limits<double>::infinity();
                    Vec3 normal{};
                    for (int k = 0; k < count && !separated; ++k) {
                        auto axis = candidates[k];
                        const double length = std::sqrt(dot3(axis, axis));
                        if (length < 1e-9) continue;
                        for (double &component : axis) component /= length;
                        const double distance = dot3(between, axis);
                        const double penetration = radius(a, axis) + radius(b, axis) - std::abs(distance);
                        if (penetration <= 0.0) { separated = true; break; }
                        const double weighted = k < 6 ? penetration : penetration * 1.05 + 1e-9;
                        if (weighted < least) {
                            least = weighted;
                            // Contact normals point from body_a (moving) toward body_b (obstacle).
                            const double sign = distance >= 0.0 ? -1.0 : 1.0;
                            normal = scale(axis, sign);
                        }
                    }
                    if (separated) continue;
                    const auto moving_type = m < 0 ? moving.desc.shape_type : moving.desc.shape_parts[m].type;
                    const auto obstacle_type = o < 0 ? obstacle.desc.shape_type : obstacle.desc.shape_parts[o].type;
                    Vec3 position = contact_point(a, b, normal);
                    if (moving_type == NKSIM_SHAPE_CONVEX || obstacle_type == NKSIM_SHAPE_CONVEX) {
                        const auto overlap = convex_overlap(moving, m, obstacle, o, position);
                        if (overlap == geometry::Overlap::separated) continue;
                        if (overlap == geometry::Overlap::unresolved) return NKSIM_ERROR_BACKEND;
                    }
                    BackendContact contact{};
                    contact.body_a = moving.id;
                    contact.body_b = obstacle.id;
                    contact.part_a = m;
                    contact.part_b = o;
                    contact.position = position;
                    contact.normal = normal;
                    contact.distance = -least;
                    contact.active = true;
                    contacts.push_back(contact);
                }
            }
        }
        record_velocity_history();
    }
    const auto carried = place_carriers(1.0, dt);
    if (carried != NKSIM_OK) return carried;
    for(const auto &joint:joints)previous_joint_position[joint.id]=joint.state.position;
    for (auto &body : bodies) {
        body.carrier.finish();
        body.force.fill(0.0);
        body.torque.fill(0.0);
    }
    return NKSIM_OK;
}

TestPhysicsBackend::ForceBox TestPhysicsBackend::force_box(const TestBody &b) {
    return {b.state.position,
            {b.desc.shape_parameters[0], b.desc.shape_parameters[1], b.desc.shape_parameters[2]},
            {rotate(b.state.rotation, {1, 0, 0}), rotate(b.state.rotation, {0, 1, 0}),
             rotate(b.state.rotation, {0, 0, 1})}};
}
double TestPhysicsBackend::box_radius(const ForceBox &b, const Vec3 &axis) {
    return b.half[0] * std::abs(dot3(b.axes[0], axis)) + b.half[1] * std::abs(dot3(b.axes[1], axis)) +
           b.half[2] * std::abs(dot3(b.axes[2], axis));
}
std::vector<Vec3> TestPhysicsBackend::clip_polygon(const std::vector<Vec3> &polygon, const Vec3 &normal,
                                      double offset) {
    std::vector<Vec3> result;
    if (polygon.empty())
        return result;
    Vec3 previous = polygon.back();
    double pd = dot3(normal, previous) - offset;
    for (const auto &current : polygon) {
        double cd = dot3(normal, current) - offset;
        if ((cd <= 0) != (pd <= 0))
            result.push_back(add(previous, scale(sub(current, previous), pd / (pd - cd))));
        if (cd <= 0)
            result.push_back(current);
        previous = current;
        pd = cd;
    }
    return result;
}
Vec3 TestPhysicsBackend::closest_edge_midpoint(const Vec3 &a0, const Vec3 &a1, const Vec3 &b0, const Vec3 &b1) {
    const auto u = sub(a1, a0), v = sub(b1, b0), w = sub(a0, b0);
    const double aa = dot3(u, u), bb = dot3(u, v), cc = dot3(v, v), dd = dot3(u, w), ee = dot3(v, w);
    double along_a = 0, along_b = 0;
    if (aa <= 1e-24)
        along_b = cc > 1e-24 ? std::clamp(ee / cc, 0.0, 1.0) : 0;
    else if (cc <= 1e-24)
        along_a = std::clamp(-dd / aa, 0.0, 1.0);
    else {
        const double determinant = aa * cc - bb * bb;
        if (determinant > 1e-14 * aa * cc)
            along_a = std::clamp((bb * ee - cc * dd) / determinant, 0.0, 1.0);
        along_b = (bb * along_a + ee) / cc;
        if (along_b < 0) {
            along_b = 0;
            along_a = std::clamp(-dd / aa, 0.0, 1.0);
        } else if (along_b > 1) {
            along_b = 1;
            along_a = std::clamp((bb - dd) / aa, 0.0, 1.0);
        }
    }
    return scale(add(add(a0, scale(u, along_a)), add(b0, scale(v, along_b))), .5);
}
std::pair<Vec3, Vec3> TestPhysicsBackend::supporting_edge(const ForceBox &box, int edge_axis, const Vec3 &direction) {
    auto center = box.center;
    for (int axis = 0; axis < 3; ++axis)
        if (axis != edge_axis)
            center = add(center,
                         scale(box.axes[axis],
                               dot3(box.axes[axis], direction) >= 0 ? box.half[axis] : -box.half[axis]));
    const auto extent = scale(box.axes[edge_axis], box.half[edge_axis]);
    return {sub(center, extent), add(center, extent)};
}
std::vector<std::pair<Vec3, double>> TestPhysicsBackend::box_manifold(const ForceBox &a, const ForceBox &b,
                                                         Vec3 &normal) {
    std::vector<Vec3> axes;
    for (auto n : a.axes)
        axes.push_back(n);
    for (auto n : b.axes)
        axes.push_back(n);
    for (auto x : a.axes)
        for (auto y : b.axes)
            axes.push_back(cross3(x, y));
    const auto between = sub(b.center, a.center);
    double best = std::numeric_limits<double>::infinity();
    int feature = -1;
    for (std::size_t i = 0; i < axes.size(); ++i) {
        auto axis = axes[i];
        double length = std::sqrt(dot3(axis, axis));
        if (length < 1e-12)
            continue;
        axis = scale(axis, 1 / length);
        double depth = box_radius(a, axis) + box_radius(b, axis) - std::abs(dot3(between, axis));
        if (depth <= 0)
            return {};
        double weighted = i < 6 ? depth : depth * 1.01 + 1e-12;
        if (weighted < best) {
            best = weighted;
            normal = dot3(between, axis) >= 0 ? axis : scale(axis, -1);
            feature = static_cast<int>(i);
        }
    }
    std::vector<std::pair<Vec3, double>> result;
    if (feature >= 6) {
        const auto edge_a = supporting_edge(a, (feature - 6) / 3, normal);
        const auto edge_b = supporting_edge(b, (feature - 6) % 3, scale(normal, -1));
        const double depth =
            box_radius(a, normal) + box_radius(b, normal) - std::abs(dot3(between, normal));
        result.push_back(
            {closest_edge_midpoint(edge_a.first, edge_a.second, edge_b.first, edge_b.second), depth});
        return result;
    }
    const auto &reference = feature < 3 ? a : b;
    const auto &incident = feature < 3 ? b : a;
    const auto ref_normal = feature < 3 ? normal : scale(normal, -1);
    const int ref_axis = feature % 3;
    int inc_axis = 0;
    for (int i = 1; i < 3; ++i)
        if (std::abs(dot3(incident.axes[i], ref_normal)) >
            std::abs(dot3(incident.axes[inc_axis], ref_normal)))
            inc_axis = i;
    const auto face_center =
        add(incident.center, scale(incident.axes[inc_axis], dot3(incident.axes[inc_axis], ref_normal) > 0
                                                                ? -incident.half[inc_axis]
                                                                : incident.half[inc_axis]));
    const int u = (inc_axis + 1) % 3, v = (inc_axis + 2) % 3;
    std::vector<Vec3> polygon;
    for (const auto &sign : std::array<std::array<int, 2>, 4>{{{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}})
        polygon.push_back(add(face_center, add(scale(incident.axes[u], sign[0] * incident.half[u]),
                                               scale(incident.axes[v], sign[1] * incident.half[v]))));
    for (int side = 0; side < 3; ++side)
        if (side != ref_axis)
            for (int sign : {-1, 1}) {
                const auto n = scale(reference.axes[side], sign);
                polygon = clip_polygon(polygon, n, dot3(n, reference.center) + reference.half[side]);
            }
    const auto ref_center = add(reference.center, scale(ref_normal, reference.half[ref_axis]));
    for (const auto &p : polygon) {
        double distance = dot3(ref_normal, sub(p, ref_center));
        if (distance <= 0)
            result.push_back({sub(p, scale(ref_normal, distance * .5)), -distance});
    }
    return result;
}
struct ForceHull {
    std::vector<Vec3> vertices, normals;
    std::vector<std::vector<std::size_t>> faces;
    std::vector<std::pair<std::size_t, std::size_t>> edges;
};
TestPhysicsBackend::ForceHull TestPhysicsBackend::force_hull(const std::vector<double> &coordinates) {
    ForceHull hull;
    for (std::size_t i = 0; i + 2 < coordinates.size(); i += 3)
        hull.vertices.push_back({coordinates[i], coordinates[i + 1], coordinates[i + 2]});
    for (const auto &plane : geometry::hull_planes(coordinates)) {
        Vec3 normal{plane[0], plane[1], plane[2]}, center{};
        std::vector<std::size_t> face;
        for (std::size_t i = 0; i < hull.vertices.size(); ++i)
            if (std::abs(dot3(normal, hull.vertices[i]) - plane[3]) < 1e-9) {
                face.push_back(i);
                center = add(center, hull.vertices[i]);
            }
        if (face.size() < 3)
            continue;
        center = scale(center, 1.0 / face.size());
        auto u = cross3(normal, std::abs(normal[2]) < .9 ? Vec3{0, 0, 1} : Vec3{1, 0, 0});
        u = scale(u, 1 / std::sqrt(dot3(u, u)));
        const auto v = cross3(normal, u);
        std::sort(face.begin(), face.end(), [&](auto a, auto b) {
            const auto x = sub(hull.vertices[a], center), y = sub(hull.vertices[b], center);
            return std::atan2(dot3(x, v), dot3(x, u)) < std::atan2(dot3(y, v), dot3(y, u));
        });
        for (std::size_t i = 0; i < face.size(); ++i) {
            auto a = face[i], b = face[(i + 1) % face.size()];
            if (a > b)
                std::swap(a, b);
            if (std::find(hull.edges.begin(), hull.edges.end(), std::make_pair(a, b)) == hull.edges.end())
                hull.edges.push_back({a, b});
        }
        hull.normals.push_back(normal);
        hull.faces.push_back(std::move(face));
    }
    return hull;
}
std::vector<std::pair<Vec3, double>> TestPhysicsBackend::hull_manifold(const ForceHull &a, const ForceHull &b,
                                                          Vec3 &normal) {
    if (a.faces.empty() || b.faces.empty())
        return {};
    double best = std::numeric_limits<double>::infinity(), penetration = 0;
    int kind = -1;
    std::size_t edge_a = 0, edge_b = 0;
    std::set<std::array<long long, 3>> tested_axes;
    auto axis_test = [&](Vec3 axis, int candidate, std::size_t ea = 0, std::size_t eb = 0) {
        double length = std::sqrt(dot3(axis, axis));
        if (length < 1e-12)
            return true;
        axis = scale(axis, 1 / length);
        Vec3 canonical = axis;
        int major = 0;
        for (int i = 1; i < 3; ++i)
            if (std::abs(canonical[i]) > std::abs(canonical[major]))
                major = i;
        if (canonical[major] < 0)
            canonical = scale(canonical, -1);
        std::array<long long, 3> key{};
        for (int i = 0; i < 3; ++i)
            key[i] = std::llround(canonical[i] * 1e12);
        if (!tested_axes.insert(key).second)
            return true;
        double amin = std::numeric_limits<double>::infinity(), amax = -amin, bmin = amin, bmax = -amin;
        for (const auto &p : a.vertices) {
            double x = dot3(p, axis);
            amin = std::min(amin, x);
            amax = std::max(amax, x);
        }
        for (const auto &p : b.vertices) {
            double x = dot3(p, axis);
            bmin = std::min(bmin, x);
            bmax = std::max(bmax, x);
        }
        if (amax <= bmin || bmax <= amin)
            return false;
        double depth = amax - bmin;
        if (bmax - amin < depth) {
            depth = bmax - amin;
            axis = scale(axis, -1);
        }
        double score = candidate == 2 ? depth * 1.01 + 1e-12 : depth;
        if (score < best) {
            best = score;
            penetration = depth;
            normal = axis;
            kind = candidate;
            edge_a = ea;
            edge_b = eb;
        }
        return true;
    };
    for (const auto &n : a.normals)
        if (!axis_test(n, 0))
            return {};
    for (const auto &n : b.normals)
        if (!axis_test(n, 1))
            return {};
    auto distinct_edges = [](const ForceHull &hull) {
        std::vector<std::pair<std::size_t, Vec3>> result;
        for (std::size_t i = 0; i < hull.edges.size(); ++i) {
            auto edge = hull.edges[i];
            auto direction = sub(hull.vertices[edge.second], hull.vertices[edge.first]);
            const double norm = std::sqrt(dot3(direction, direction));
            if (norm < 1e-14)
                continue;
            direction = scale(direction, 1 / norm);
            bool duplicate = false;
            for (const auto &item : result) {
                const auto cross = cross3(direction, item.second);
                if (dot3(cross, cross) < 1e-24) {
                    duplicate = true;
                    break;
                }
            }
            if (!duplicate)
                result.push_back({i, direction});
        }
        return result;
    };
    const auto edges_a = distinct_edges(a), edges_b = distinct_edges(b);
    for (const auto &[i, x] : edges_a)
        for (const auto &[j, y] : edges_b)
            if (!axis_test(cross3(x, y), 2, i, j))
                return {};
    if (kind == 2) {
        auto x = a.edges[edge_a], y = b.edges[edge_b];
        // Select support edges parallel to the winning edge directions.
        auto support = [&](const ForceHull &h, Vec3 direction, Vec3 edge) {
            std::pair<std::size_t, std::size_t> selected{};
            double score = -std::numeric_limits<double>::infinity();
            double ee = dot3(edge, edge);
            for (auto e : h.edges) {
                auto delta = sub(h.vertices[e.second], h.vertices[e.first]);
                if (dot3(cross3(delta, edge), cross3(delta, edge)) > 1e-16 * dot3(delta, delta) * ee)
                    continue;
                double value = dot3(add(h.vertices[e.first], h.vertices[e.second]), direction);
                if (value > score) {
                    score = value;
                    selected = e;
                }
            }
            return selected;
        };
        x = support(a, normal, sub(a.vertices[x.second], a.vertices[x.first]));
        y = support(b, scale(normal, -1), sub(b.vertices[y.second], b.vertices[y.first]));
        return {{closest_edge_midpoint(a.vertices[x.first], a.vertices[x.second], b.vertices[y.first],
                                       b.vertices[y.second]),
                 penetration}};
    }
    const auto &reference = kind == 0 ? a : b;
    const auto &incident = kind == 0 ? b : a;
    const auto rn = kind == 0 ? normal : scale(normal, -1);
    std::size_t rf = 0, inf = 0;
    for (std::size_t i = 1; i < reference.normals.size(); ++i)
        if (dot3(reference.normals[i], rn) > dot3(reference.normals[rf], rn))
            rf = i;
    for (std::size_t i = 1; i < incident.normals.size(); ++i)
        if (dot3(incident.normals[i], rn) < dot3(incident.normals[inf], rn))
            inf = i;
    std::vector<Vec3> polygon;
    for (auto i : incident.faces[inf])
        polygon.push_back(incident.vertices[i]);
    const auto &face = reference.faces[rf];
    for (std::size_t i = 0; i < face.size(); ++i) {
        const auto start = reference.vertices[face[i]],
                   end = reference.vertices[face[(i + 1) % face.size()]];
        const auto outward = cross3(sub(end, start), rn);
        polygon = clip_polygon(polygon, outward, dot3(outward, start));
    }
    std::vector<std::pair<Vec3, double>> result;
    const auto origin = reference.vertices[face[0]];
    for (const auto &p : polygon) {
        double distance = dot3(rn, sub(p, origin));
        if (distance <= 0)
            result.push_back({sub(p, scale(rn, distance * .5)), -distance});
    }
    return result;
}
TestPhysicsBackend::ForceHull TestPhysicsBackend::body_hull(const TestBody &body) {
    std::vector<double> coordinates;
    auto append = [&](Vec3 local) {
        auto world = add(body.state.position, rotate(body.state.rotation, local));
        coordinates.insert(coordinates.end(), world.begin(), world.end());
    };
    if (body.desc.shape_type == NKSIM_SHAPE_BOX) {
        for (int x : {-1, 1})
            for (int y : {-1, 1})
                for (int z : {-1, 1})
                    append({x * body.desc.shape_parameters[0], y * body.desc.shape_parameters[1],
                            z * body.desc.shape_parameters[2]});
    } else if (body.desc.shape_type == NKSIM_SHAPE_CONVEX) {
        for (std::size_t i = 0; i + 2 < body.desc.shape_vertices.size(); i += 3)
            append({body.desc.shape_vertices[i], body.desc.shape_vertices[i + 1],
                    body.desc.shape_vertices[i + 2]});
    }
    return force_hull(coordinates);
}
TestBody TestPhysicsBackend::part_body(const TestBody &body, int index) {
    if (index < 0)
        return body;
    const auto &part = body.desc.shape_parts[index];
    TestBody piece;
    piece.id = body.id;
    piece.state.position = add(body.state.position, rotate(body.state.rotation, part.position));
    piece.state.rotation = multiply(body.state.rotation, part.rotation);
    piece.desc.shape_type = part.type;
    piece.desc.shape_parameters = part.parameters;
    piece.desc.shape_vertices = part.vertices;
    piece.desc.shape_parts.clear();
    return piece;
}
std::map<std::pair<std::uint64_t, int>, ForceHull> local_hulls;
TestPhysicsBackend::ForceHull TestPhysicsBackend::cached_world_hull(const TestBody &body, int part) {
    const auto key = std::make_pair(body.id, part);
    auto found = local_hulls.find(key);
    if (found == local_hulls.end()) {
        TestBody local = body;
        local.state.position = {};
        local.state.rotation = {0, 0, 0, 1};
        found = local_hulls.emplace(key, body_hull(part_body(local, part))).first;
    }
    ForceHull world = found->second;
    for (auto &point : world.vertices)
        point = add(body.state.position, rotate(body.state.rotation, point));
    for (auto &normal : world.normals)
        normal = rotate(body.state.rotation, normal);
    return world;
}
bool TestPhysicsBackend::derive_hull_inertia(BackendBodyDesc &desc) {
    double volume = 0;
    Vec3 first{};
    std::array<double, 9> second{};
    TestBody local;
    local.desc = desc;
    local.state.rotation = {0, 0, 0, 1};
    const int count = std::max(1, static_cast<int>(desc.shape_parts.size()));
    for (int part = 0; part < count; ++part) {
        const auto piece = part_body(local, desc.shape_parts.empty() ? -1 : part);
        if (piece.desc.shape_type != NKSIM_SHAPE_BOX && piece.desc.shape_type != NKSIM_SHAPE_CONVEX)
            return false;
        const auto hull = body_hull(piece);
        if (hull.faces.empty())
            return false;
        for (const auto &face : hull.faces)
            for (std::size_t i = 1; i + 1 < face.size(); ++i) {
                const auto a = hull.vertices[face[0]], b = hull.vertices[face[i]],
                           c = hull.vertices[face[i + 1]];
                const double tetra = dot3(a, cross3(b, c)) / 6;
                volume += tetra;
                const auto sum = add(add(a, b), c);
                first = add(first, scale(sum, tetra / 4));
                for (int r = 0; r < 3; ++r)
                    for (int col = 0; col < 3; ++col)
                        second[r * 3 + col] +=
                            tetra * (sum[r] * sum[col] + a[r] * a[col] + b[r] * b[col] + c[r] * c[col]) /
                            20;
            }
    }
    if (!(volume > 1e-18))
        return false;
    const auto center = scale(first, 1 / volume);
    const double density = desc.mass / volume;
    std::array<double, 9> centered{};
    for (int r = 0; r < 3; ++r)
        for (int c = 0; c < 3; ++c)
            centered[r * 3 + c] = density * second[r * 3 + c] - desc.mass * center[r] * center[c];
    const double trace = centered[0] + centered[4] + centered[8];
    for (int r = 0; r < 3; ++r)
        for (int c = 0; c < 3; ++c)
            desc.inertia_tensor[r * 3 + c] = (r == c ? trace : 0) - centered[r * 3 + c];
    desc.center_of_mass = center;
    desc.has_inertial_properties = true;
    return true;
}

std::vector<std::pair<Vec3, double>> TestPhysicsBackend::geometry_manifold(const TestBody &a, int pa, const TestBody &b,
                                                       int pb, const TestBody &piece_a,
                                                       const TestBody &piece_b, Vec3 &normal) {
    auto &cached = contact_geometry[{a.id, static_cast<std::uint64_t>(pa + 1), b.id,
                                     static_cast<std::uint64_t>(pb + 1)}];
    const auto inverse = conjugate(a.state.rotation);
    const auto position = rotate(inverse, sub(b.state.position, a.state.position));
    const auto rotation = multiply(inverse, b.state.rotation);
    bool unchanged = cached.valid;
    for (int i = 0; i < 3; ++i)
        unchanged = unchanged && std::abs(position[i] - cached.relative_position[i]) < 1e-12;
    for (int i = 0; i < 4; ++i)
        unchanged = unchanged && std::abs(rotation[i] - cached.relative_rotation[i]) < 1e-12;
    if (!unchanged) {
        auto points =
            piece_a.desc.shape_type == NKSIM_SHAPE_BOX && piece_b.desc.shape_type == NKSIM_SHAPE_BOX
                ? box_manifold(force_box(piece_a), force_box(piece_b), normal)
                : hull_manifold(cached_world_hull(a, pa), cached_world_hull(b, pb), normal);
        cached.relative_position = position;
        cached.relative_rotation = rotation;
        cached.normal = rotate(inverse, normal);
        cached.points = std::move(points);
        cached.valid = true;
        for (auto &point : cached.points)
            point.first = rotate(inverse, sub(point.first, a.state.position));
    }
    normal = rotate(a.state.rotation, cached.normal);
    auto points = cached.points;
    for (auto &point : points)
        point.first = add(a.state.position, rotate(a.state.rotation, point.first));
    return points;
}
struct ForceBounds {
    Vec3 minimum{INFINITY, INFINITY, INFINITY}, maximum{-INFINITY, -INFINITY, -INFINITY};
    void include(const Vec3 &p) {
        for (int i = 0; i < 3; ++i) {
            minimum[i] = std::min(minimum[i], p[i]);
            maximum[i] = std::max(maximum[i], p[i]);
        }
    }
    bool overlaps(const ForceBounds &b) const {
        for (int i = 0; i < 3; ++i)
            if (maximum[i] < b.minimum[i] || b.maximum[i] < minimum[i])
                return false;
        return true;
    }
};
TestPhysicsBackend::ForceBounds TestPhysicsBackend::piece_bounds(const TestBody &piece) {
    ForceBounds bounds;
    if (piece.desc.shape_type == NKSIM_SHAPE_BOX) {
        const auto box = force_box(piece);
        Vec3 radius{};
        for (int i = 0; i < 3; ++i)
            for (int j = 0; j < 3; ++j)
                radius[i] += std::abs(box.axes[j][i]) * box.half[j];
        bounds.include(sub(box.center, radius));
        bounds.include(add(box.center, radius));
    } else
        for (std::size_t i = 0; i + 2 < piece.desc.shape_vertices.size(); i += 3)
            bounds.include(add(piece.state.position,
                               rotate(piece.state.rotation,
                                      {piece.desc.shape_vertices[i], piece.desc.shape_vertices[i + 1],
                                       piece.desc.shape_vertices[i + 2]})));
    return bounds;
}

} // namespace nksim::test_backend
