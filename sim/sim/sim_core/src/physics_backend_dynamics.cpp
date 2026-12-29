#include "physics_backend_internal.hpp"

namespace nksim::test_backend {

nksim_result TestPhysicsBackend::advance_efforts(double h) {
    std::vector<FreeCoordinate> coordinates;
    for (const auto &b : bodies)
        if (b.desc.motion_type == NKSIM_MOTION_DYNAMIC && parent_joint(b.id) == nullptr)
            for (int axis = 0; axis < 6; ++axis)
                coordinates.push_back({b.id, 0, axis});
    for (const auto &j : joints) {
        bool follower = false;
        for (const auto &c : couplings)
            if (c.follower == j.id)
                follower = true;
        if (j.target_mode == NKSIM_JOINT_TARGET_EFFORT && !follower && j.desc.type != NKSIM_JOINT_FIXED)
            coordinates.push_back({0, j.id, 0});
    }
    force_coordinates = coordinates;
    const auto n = coordinates.size();
    std::vector<double> mass(n * n, 0), force(n, 0), velocity(n, 0);
    for (std::size_t k = 0; k < n; ++k) {
        const auto &d = coordinates[k];
        if (d.joint)
            velocity[k] = find_joint(d.joint)->state.velocity;
        else {
            const auto &s = find_body(d.body)->state;
            velocity[k] = d.axis < 3 ? s.linear_velocity[d.axis] : s.angular_velocity[d.axis - 3];
        }
    }
    for (const auto &j : joints)
        previous_joint_velocity.emplace(j.id, j.state.velocity);
    std::vector<KinematicBias> bias(bodies.size());
    // Recursion in world coordinates, with unknown generalized accelerations set to zero.
    std::function<KinematicBias(std::uint64_t)> kinematics = [&](std::uint64_t id) -> KinematicBias {
        const int bi = body_index(id);
        if (bias[bi].ready)
            return bias[bi];
        const auto &b = bodies[bi];
        auto result = KinematicBias{};
        const auto *j = b.desc.motion_type == NKSIM_MOTION_DYNAMIC ? parent_joint(id) : nullptr;
        if (!j) {
            result.v = b.state.linear_velocity;
            result.w = b.state.angular_velocity;
            if (b.desc.motion_type != NKSIM_MOTION_DYNAMIC) {
                const auto old = previous_root_velocity.find(b.id);
                if (old != previous_root_velocity.end()) {
                    result.a = scale(sub(result.v, old->second.first), 1 / h);
                    result.alpha = scale(sub(result.w, old->second.second), 1 / h);
                }
            }
        } else {
            const auto &p = *find_body(j->desc.body_a);
            const auto pk = kinematics(p.id);
            const auto axis = rotate(p.state.rotation, j->desc.axis_a);
            const auto origin = add(p.state.position, rotate(p.state.rotation, j->desc.anchor_a));
            const auto r = sub(b.state.position, p.state.position), rj = sub(b.state.position, origin);
            Vec3 linear{}, angular{};
            if (j->desc.type == NKSIM_JOINT_PRISMATIC)
                linear = axis;
            else if (j->desc.type == NKSIM_JOINT_REVOLUTE || j->desc.type == NKSIM_JOINT_HELICAL) {
                angular = axis;
                linear = cross3(axis, rj);
                if (j->desc.type == NKSIM_JOINT_HELICAL)
                    linear = add(linear, scale(axis, j->desc.lead / (2 * 3.14159265358979323846)));
            }
            const double qd = j->state.velocity;
            double qdd = 0;
            for (const auto &[source, ratio] : coordinate_sources(j->id)) {
                const auto *leader = find_joint(source);
                bool force = false;
                for (const auto &d : coordinates)
                    if (d.joint == source)
                        force = true;
                if (!force)
                    qdd += ratio * (leader->state.velocity - previous_joint_velocity.at(leader->id)) / h;
            }
            const auto relative_v = scale(linear, qd), relative_w = scale(angular, qd);
            result.v = add(add(pk.v, cross3(pk.w, r)), relative_v);
            result.w = add(pk.w, relative_w);
            result.alpha = add(add(pk.alpha, cross3(pk.w, relative_w)), scale(angular, qdd));
            result.a = add(add(add(pk.a, cross3(pk.alpha, r)), cross3(pk.w, cross3(pk.w, r))),
                           add(add(scale(cross3(pk.w, relative_v), 2), scale(linear, qdd)),
                               cross3(relative_w, cross3(relative_w, rj))));
        }
        result.ready = true;
        bias[bi] = result;
        return result;
    };
    for (const auto &b : bodies) {
        if (b.desc.motion_type != NKSIM_MOTION_DYNAMIC || b.desc.mass <= 0)
            continue;
        const auto kin = kinematics(b.id);
        const auto offset = rotate(b.state.rotation, b.desc.center_of_mass),
                   center = add(b.state.position, offset);
        std::array<double, 9> inertia = b.desc.inertia_tensor;
        if (!b.desc.has_inertial_properties) {
            // Polyhedral fallback inertias are resolved at creation; boxes have this direct formula.
            if (b.desc.shape_type != NKSIM_SHAPE_BOX)
                return NKSIM_ERROR_UNSUPPORTED;
            const auto &r = b.desc.shape_parameters;
            inertia.fill(0);
            inertia[0] = b.desc.mass * (r[1] * r[1] + r[2] * r[2]) / 3;
            inertia[4] = b.desc.mass * (r[0] * r[0] + r[2] * r[2]) / 3;
            inertia[8] = b.desc.mass * (r[0] * r[0] + r[1] * r[1]) / 3;
        }
        auto inertia_times = [&](Vec3 v) {
            v = rotate(conjugate(b.state.rotation), v);
            Vec3 answer{};
            for (int r = 0; r < 3; ++r)
                for (int c = 0; c < 3; ++c)
                    answer[r] += inertia[r * 3 + c] * v[c];
            return rotate(b.state.rotation, answer);
        };
        std::vector<SpatialColumn> jac(n);
        auto current = &b;
        while (true) {
            const auto *j =
                current->desc.motion_type == NKSIM_MOTION_DYNAMIC ? parent_joint(current->id) : nullptr;
            if (!j) {
                for (std::size_t k = 0; k < n; ++k)
                    if (coordinates[k].body == current->id) {
                        Vec3 axis{};
                        axis[coordinates[k].axis % 3] = 1;
                        if (coordinates[k].axis < 3)
                            jac[k].linear = axis;
                        else {
                            jac[k].angular = axis;
                            jac[k].linear = cross3(axis, sub(center, current->state.position));
                        }
                    }
                break;
            }
            const auto &p = *find_body(j->desc.body_a);
            for (const auto &[col, ratio] : force_mapping(j->id)) {
                const auto axis = scale(rotate(p.state.rotation, j->desc.axis_a), ratio);
                if (j->desc.type == NKSIM_JOINT_PRISMATIC)
                    jac[col].linear = add(jac[col].linear, axis);
                else if (j->desc.type == NKSIM_JOINT_REVOLUTE || j->desc.type == NKSIM_JOINT_HELICAL) {
                    jac[col].angular = add(jac[col].angular, axis);
                    jac[col].linear =
                        add(jac[col].linear,
                            cross3(axis, sub(center, add(p.state.position,
                                                         rotate(p.state.rotation, j->desc.anchor_a)))));
                    if (j->desc.type == NKSIM_JOINT_HELICAL)
                        jac[col].linear = add(jac[col].linear,
                                              scale(axis, j->desc.lead / (2 * 3.14159265358979323846)));
                }
            }
            current = &p;
        }
        const auto acceleration =
            add(add(kin.a, cross3(kin.alpha, offset)), cross3(kin.w, cross3(kin.w, offset)));
        const auto net_force =
            sub(add(b.force, scale(gravity, b.desc.mass)), scale(acceleration, b.desc.mass));
        const auto net_torque =
            sub(b.torque, add(inertia_times(kin.alpha), cross3(kin.w, inertia_times(kin.w))));
        std::vector<std::size_t> active;
        std::vector<Vec3> inertia_jac(n);
        for (std::size_t i = 0; i < n; ++i)
            if (dot3(jac[i].linear, jac[i].linear) + dot3(jac[i].angular, jac[i].angular) > 0) {
                active.push_back(i);
                inertia_jac[i] = inertia_times(jac[i].angular);
            }
        for (auto i : active) {
            force[i] += dot3(jac[i].linear, net_force) + dot3(jac[i].angular, net_torque);
            for (auto j : active)
                mass[i * n + j] += b.desc.mass * dot3(jac[i].linear, jac[j].linear) +
                                   dot3(jac[i].angular, inertia_jac[j]);
        }
    }
    for (const auto &j : joints) {
        const auto mapping = force_mapping(j.id);
        if (mapping.empty())
            continue;
        double effort = j.target_mode == NKSIM_JOINT_TARGET_EFFORT ? j.state.effort : 0;
        const double cap = j.effort_limit != 0 ? j.effort_limit : j.desc.max_force;
        if (cap > 0)
            effort = std::clamp(effort, -cap, cap);
        if (cap < 0)
            effort = 0;
        for (const auto &[col, ratio] : mapping) {
            force[col] += ratio * (effort - j.desc.damping * j.state.velocity);
            for (const auto &[other, weight] : mapping)
                // Implicit viscous damping uses the same effective inertia for external
                // forces and contact impulses, preserving blocked-drive reaction forces.
                mass[col * n + other] += ratio * weight * (j.desc.armature + h * j.desc.damping);
        }
    }
    // Factor independent inertia components separately, preserving all nonzero couplings.
    force_blocks.clear();
    std::vector<bool> assigned(n, false);
    for (std::size_t start = 0; start < n; ++start)
        if (!assigned[start]) {
            std::vector<std::size_t> block{start};
            assigned[start] = true;
            for (std::size_t at = 0; at < block.size(); ++at)
                for (std::size_t other = 0; other < n; ++other)
                    if (!assigned[other] &&
                        (mass[block[at] * n + other] != 0 || mass[other * n + block[at]] != 0)) {
                        assigned[other] = true;
                        block.push_back(other);
                    }
            std::sort(block.begin(), block.end());
            force_blocks.push_back(std::move(block));
        }
    force_lower.assign(n * n, 0);
    auto &lower = force_lower;
    std::vector<double> acceleration(n, 0);
    for (const auto &block : force_blocks) {
        for (std::size_t ii = 0; ii < block.size(); ++ii)
            for (std::size_t jj = 0; jj <= ii; ++jj) {
                const auto i = block[ii], j = block[jj];
                double value = mass[i * n + j];
                for (std::size_t kk = 0; kk < jj; ++kk) {
                    const auto k = block[kk];
                    value -= lower[i * n + k] * lower[j * n + k];
                }
                if (i == j) {
                    if (!(value > 0) || !std::isfinite(value))
                        return NKSIM_ERROR_BACKEND;
                    lower[i * n + i] = std::sqrt(value);
                } else
                    lower[i * n + j] = value / lower[j * n + j];
            }
        for (std::size_t ii = 0; ii < block.size(); ++ii) {
            const auto i = block[ii];
            double value = force[i];
            for (std::size_t jj = 0; jj < ii; ++jj) {
                const auto j = block[jj];
                value -= lower[i * n + j] * acceleration[j];
            }
            acceleration[i] = value / lower[i * n + i];
        }
        for (std::size_t ii = block.size(); ii > 0; --ii) {
            const auto i = block[ii - 1];
            double value = acceleration[i];
            for (std::size_t jj = ii; jj < block.size(); ++jj) {
                const auto j = block[jj];
                value -= lower[j * n + i] * acceleration[j];
            }
            acceleration[i] = value / lower[i * n + i];
        }
    }
    force_velocity.resize(n);
    for (std::size_t k = 0; k < n; ++k) {
        const auto &d = coordinates[k];
        const double v = velocity[k] + h * acceleration[k];
        force_velocity[k] = v;
        if (d.joint)
            find_joint(d.joint)->state.velocity = v;
        else if (d.axis < 3)
            find_body(d.body)->state.linear_velocity[d.axis] = v;
        else
            find_body(d.body)->state.angular_velocity[d.axis - 3] = v;
    }
    for (const auto &j : joints)
        previous_joint_velocity[j.id] = j.state.velocity;
    enforce_couplings();
    return NKSIM_OK;
}

std::vector<std::pair<std::uint64_t, double>> TestPhysicsBackend::coordinate_sources(std::uint64_t id) const {
    std::vector<double> weights(joints.size(), 0);
    std::size_t index = 0;
    for (; index < joints.size(); ++index)
        if (joints[index].id == id)
            break;
    if (index == joints.size())
        return {};
    weights[index] = 1;
    for (auto it = follower_order.rbegin(); it != follower_order.rend(); ++it) {
        std::size_t follower = 0;
        for (; follower < joints.size(); ++follower)
            if (joints[follower].id == *it)
                break;
        if (follower == joints.size() || weights[follower] == 0)
            continue;
        const double weight = weights[follower];
        weights[follower] = 0;
        for (const auto &c : couplings)
            if (c.follower == *it)
                for (std::size_t leader = 0; leader < joints.size(); ++leader)
                    if (joints[leader].id == c.leader) {
                        weights[leader] += weight * c.ratio;
                        break;
                    }
    }
    std::vector<std::pair<std::uint64_t, double>> result;
    for (std::size_t i = 0; i < joints.size(); ++i)
        if (weights[i] != 0)
            result.push_back({joints[i].id, weights[i]});
    return result;
}
std::vector<std::pair<std::size_t, double>> TestPhysicsBackend::force_mapping(std::uint64_t id) const {
    std::vector<std::pair<std::size_t, double>> result;
    for (const auto &[source, ratio] : coordinate_sources(id))
        for (std::size_t col = 0; col < force_coordinates.size(); ++col)
            if (force_coordinates[col].joint == source) {
                result.push_back({col, ratio});
                break;
            }
    return result;
}
std::vector<Vec3> TestPhysicsBackend::raw_point_jacobian(std::uint64_t id, const Vec3 &point) const {
    std::vector<Vec3> result(force_coordinates.size());
    const auto *current = find_body(id);
    while (current) {
        const auto *joint =
            current->desc.motion_type == NKSIM_MOTION_DYNAMIC ? parent_joint(current->id) : nullptr;
        if (!joint) {
            for (std::size_t i = 0; i < force_coordinates.size(); ++i)
                if (force_coordinates[i].body == current->id) {
                    Vec3 axis{};
                    axis[force_coordinates[i].axis % 3] = 1;
                    result[i] = force_coordinates[i].axis < 3
                                    ? axis
                                    : cross3(axis, sub(point, current->state.position));
                }
            break;
        }
        const auto *parent = find_body(joint->desc.body_a);
        for (const auto &[col, ratio] : force_mapping(joint->id)) {
            const auto axis = scale(rotate(parent->state.rotation, joint->desc.axis_a), ratio);
            if (joint->desc.type == NKSIM_JOINT_PRISMATIC)
                result[col] = add(result[col], axis);
            else if (joint->desc.type == NKSIM_JOINT_REVOLUTE ||
                     joint->desc.type == NKSIM_JOINT_HELICAL) {
                result[col] = add(
                    result[col],
                    cross3(axis, sub(point, add(parent->state.position,
                                                rotate(parent->state.rotation, joint->desc.anchor_a)))));
                if (joint->desc.type == NKSIM_JOINT_HELICAL)
                    result[col] =
                        add(result[col], scale(axis, joint->desc.lead / (2 * 3.14159265358979323846)));
            }
        }
        current = parent;
    }
    return result;
}
TestPhysicsBackend::PointVelocity TestPhysicsBackend::body_velocity(std::uint64_t id) const {
    const auto *b = find_body(id);
    const auto *j = b->desc.motion_type == NKSIM_MOTION_DYNAMIC ? parent_joint(id) : nullptr;
    if (!j)
        return {b->state.linear_velocity, b->state.angular_velocity};
    const auto *p = find_body(j->desc.body_a);
    auto pv = body_velocity(p->id);
    const auto axis = rotate(p->state.rotation, j->desc.axis_a);
    const auto origin = add(p->state.position, rotate(p->state.rotation, j->desc.anchor_a));
    Vec3 relative_v{}, relative_w{};
    if (j->desc.type == NKSIM_JOINT_PRISMATIC)
        relative_v = scale(axis, j->state.velocity);
    else if (j->desc.type == NKSIM_JOINT_REVOLUTE || j->desc.type == NKSIM_JOINT_HELICAL) {
        relative_w = scale(axis, j->state.velocity);
        relative_v = cross3(relative_w, sub(b->state.position, origin));
        if (j->desc.type == NKSIM_JOINT_HELICAL)
            relative_v = add(
                relative_v, scale(axis, j->state.velocity * j->desc.lead / (2 * 3.14159265358979323846)));
    }
    return {add(add(pv.v, cross3(pv.w, sub(b->state.position, p->state.position))), relative_v),
            add(pv.w, relative_w)};
}
Vec3 TestPhysicsBackend::point_velocity(std::uint64_t id, const Vec3 &point) const {
    auto b = find_body(id);
    auto v = body_velocity(id);
    return add(v.v, cross3(v.w, sub(point, b->state.position)));
}
double TestPhysicsBackend::row_velocity(const ImpulseRow &row) const {
    double v = row.known;
    for (auto i : row.active_j)
        v += row.j[i] * force_velocity[i];
    return v;
}
TestPhysicsBackend::ImpulseRow TestPhysicsBackend::make_impulse_row(std::vector<double> jac, double known) const {
    ImpulseRow row;
    row.j = std::move(jac);
    row.known = known;
    row.response = row.j;
    const auto n = force_coordinates.size();
    for (std::size_t i = 0; i < n; ++i)
        if (row.j[i] != 0)
            row.active_j.push_back(i);
    if(row.active_j.empty())return row;
    for (const auto &block : force_blocks) {
        bool active = false;
        for (auto i : block)
            if (row.j[i] != 0) {
                active = true;
                break;
            }
        if (!active)
            continue;
        for (std::size_t ii = 0; ii < block.size(); ++ii) {
            const auto i = block[ii];
            double v = row.response[i];
            for (std::size_t jj = 0; jj < ii; ++jj) {
                auto j = block[jj];
                v -= force_lower[i * n + j] * row.response[j];
            }
            row.response[i] = v / force_lower[i * n + i];
        }
        for (std::size_t ii = block.size(); ii > 0; --ii) {
            const auto i = block[ii - 1];
            double v = row.response[i];
            for (std::size_t jj = ii; jj < block.size(); ++jj) {
                auto j = block[jj];
                v -= force_lower[j * n + i] * row.response[j];
            }
            row.response[i] = v / force_lower[i * n + i];
        }
        for (auto i : block)
            if (row.response[i] != 0)
                row.active_response.push_back(i);
    }
    double effective = 0;
    for (auto i : row.active_j)
        effective += row.j[i] * row.response[i];
    row.inverse_effective = effective > 1e-20 ? 1 / effective : 0;
    return row;
}
TestPhysicsBackend::ImpulseRow TestPhysicsBackend::contact_row(std::uint64_t a, std::uint64_t b, const Vec3 &point, const Vec3 &direction) const {
    auto ja = point_jacobian(a, point), jb = point_jacobian(b, point);
    std::vector<double> row(ja.size());
    double known = dot3(sub(point_velocity(b, point), point_velocity(a, point)), direction);
    for (std::size_t i = 0; i < row.size(); ++i) {
        row[i] = dot3(sub(jb[i], ja[i]), direction);
        known -= row[i] * force_velocity[i];
    }
    return make_impulse_row(std::move(row), known);
}
std::vector<Vec3> TestPhysicsBackend::raw_angular_jacobian(std::uint64_t id) const {
    std::vector<Vec3> result(force_coordinates.size());
    const auto *current = find_body(id);
    while (current) {
        const auto *j =
            current->desc.motion_type == NKSIM_MOTION_DYNAMIC ? parent_joint(current->id) : nullptr;
        if (!j) {
            for (std::size_t i = 0; i < force_coordinates.size(); ++i)
                if (force_coordinates[i].body == current->id && force_coordinates[i].axis >= 3)
                    result[i][force_coordinates[i].axis - 3] = 1;
            break;
        }
        const auto *parent = find_body(j->desc.body_a);
        if (j->desc.type == NKSIM_JOINT_REVOLUTE || j->desc.type == NKSIM_JOINT_HELICAL)
            for (auto [col, ratio] : force_mapping(j->id))
                result[col] =
                    add(result[col], scale(rotate(parent->state.rotation, j->desc.axis_a), ratio));
        current = parent;
    }
    return result;
}
const TestPhysicsBackend::BodyJacobian &TestPhysicsBackend::body_jacobian(std::uint64_t id) const {
    auto found = step_jacobians.find(id);
    if (found == step_jacobians.end())
        found = step_jacobians
                    .emplace(id, BodyJacobian{raw_point_jacobian(id, find_body(id)->state.position),
                                              raw_angular_jacobian(id)})
                    .first;
    return found->second;
}
std::vector<Vec3> TestPhysicsBackend::point_jacobian(std::uint64_t id, const Vec3 &point) const {
    const auto &jac = body_jacobian(id);
    auto result = jac.linear;
    const auto offset = sub(point, find_body(id)->state.position);
    for (std::size_t i = 0; i < result.size(); ++i)
        result[i] = add(result[i], cross3(jac.angular[i], offset));
    return result;
}
TestPhysicsBackend::ImpulseRow TestPhysicsBackend::angular_row(std::uint64_t a, std::uint64_t b, const Vec3 &direction) const {
    const auto &ja = body_jacobian(a).angular, &jb = body_jacobian(b).angular;
    std::vector<double> row(ja.size());
    double known = dot3(sub(body_velocity(b).w, body_velocity(a).w), direction);
    for (std::size_t i = 0; i < row.size(); ++i) {
        row[i] = dot3(sub(jb[i], ja[i]), direction);
        known -= row[i] * force_velocity[i];
    }
    return make_impulse_row(std::move(row), known);
}
void TestPhysicsBackend::apply_impulse(const ImpulseRow &row, double impulse) {
    if (impulse == 0)
        return;
    for (auto i : row.active_response)
        force_velocity[i] += row.response[i] * impulse;
}
TestPhysicsBackend::FrictionMetric TestPhysicsBackend::friction_metric(const ImpulseRow &u, const ImpulseRow &v) {
    const double uu = u.inverse_effective > 0 ? 1 / u.inverse_effective : 0,
                 vv = v.inverse_effective > 0 ? 1 / v.inverse_effective : 0;
    double uv = 0;
    for (auto i : u.active_j)
        uv += u.j[i] * v.response[i];
    const double trace = uu + vv;
    if (trace <= 1e-20)
        return {};
    const double det = uu * vv - uv * uv;
    if (det > 1e-12 * trace * trace)
        return {vv / det, -uv / det, uu / det};
    // Rank-1 tangent mobility: the Moore-Penrose pseudoinverse A / trace^2 acts
    // along the single movable direction without amplifying orthogonal noise.
    const double scale = 1 / (trace * trace);
    return {uu * scale, uv * scale, vv * scale};
}
void TestPhysicsBackend::solve_friction_disk(const ImpulseRow &u, const ImpulseRow &v, const FrictionMetric &metric,
                         double &iu, double &iv, double cap) {
    if (cap <= 0) {
        apply_impulse(u, -iu);
        apply_impulse(v, -iv);
        iu = iv = 0;
        return;
    }
    const double speed_u = row_velocity(u), speed_v = row_velocity(v);
    const double du = -metric.uu * speed_u - metric.uv * speed_v,
                 dv = -metric.uv * speed_u - metric.vv * speed_v;
    double nu = iu + du, nv = iv + dv;
    const double magnitude = std::sqrt(nu * nu + nv * nv);
    if (magnitude > cap && magnitude > 0) {
        nu *= cap / magnitude;
        nv *= cap / magnitude;
    }
    apply_impulse(u, nu - iu);
    apply_impulse(v, nv - iv);
    iu = nu;
    iv = nv;
}

nksim_result TestPhysicsBackend::force_step(double h) {
    step_jacobians.clear();
    auto outcome = advance_efforts(h);
    if (outcome != NKSIM_OK)
        return outcome;
    if (contact_geometry.size() > 16384)
        contact_geometry.clear();
    std::vector<std::size_t> welded(bodies.size());
    for (std::size_t i = 0; i < welded.size(); ++i)
        welded[i] = i;
    auto weld_root = [&](std::size_t i) {
        while (welded[i] != i)
            i = welded[i];
        return i;
    };
    for (const auto &joint : joints)
        if (joint.desc.type == NKSIM_JOINT_FIXED) {
            const auto a = body_index(joint.desc.body_a), b = body_index(joint.desc.body_b);
            if (a >= 0 && b >= 0)
                welded[weld_root(b)] = weld_root(a);
        }
    for (auto &group : welded)
        group = weld_root(group);
    std::set<std::pair<std::size_t, std::size_t>> adjacent;
    for (const auto &joint : joints)
        if (joint.desc.type != NKSIM_JOINT_FIXED) {
            const auto ai = body_index(joint.desc.body_a), bi = body_index(joint.desc.body_b);
            if (ai >= 0 && bi >= 0) {
                auto a = welded[ai], b = welded[bi];
                if (a > b)
                    std::swap(a, b);
                adjacent.insert({a, b});
            }
        }
    std::vector<ImpulseContact> rows;
    std::vector<std::vector<TestBody>> pieces(bodies.size());
    std::vector<std::vector<ForceBounds>> bounds(bodies.size());
    std::vector<ForceBounds> body_bounds(bodies.size());
    for (std::size_t i = 0; i < bodies.size(); ++i) {
        const auto &body = bodies[i];
        const int count = std::max(1, static_cast<int>(body.desc.shape_parts.size()));
        pieces[i].reserve(count);
        bounds[i].reserve(count);
        for (int part = 0; part < count; ++part) {
            pieces[i].push_back(part_body(body, body.desc.shape_parts.empty() ? -1 : part));
            bounds[i].push_back(piece_bounds(pieces[i].back()));
            body_bounds[i].include(bounds[i].back().minimum);
            body_bounds[i].include(bounds[i].back().maximum);
        }
    }
    for (std::size_t ai = 0; ai < bodies.size(); ++ai)
        for (std::size_t bi = ai + 1; bi < bodies.size(); ++bi) {
            const auto &a = bodies[ai], &b = bodies[bi];
            if (!body_bounds[ai].overlaps(body_bounds[bi]))
                continue;
            if (excluded_pairs.count({std::min(a.id, b.id), std::max(a.id, b.id)}))
                continue;
            // A held body follows its carrier: the two do not push on each other.
            if (a.carrier.target.carrier == b.id || b.carrier.target.carrier == a.id)
                continue;
            const bool layered = (a.desc.collision_mask & b.desc.collision_layer) ||
                                 (b.desc.collision_mask & a.desc.collision_layer);
            if (a.desc.motion_type == NKSIM_MOTION_STATIC && b.desc.motion_type == NKSIM_MOTION_STATIC)
                continue;
            const int count_a = std::max(1, static_cast<int>(a.desc.shape_parts.size())),
                      count_b = std::max(1, static_cast<int>(b.desc.shape_parts.size()));
            for (int ia = 0; ia < count_a; ++ia)
                for (int ib = 0; ib < count_b; ++ib) {
                    if (!bounds[ai][ia].overlaps(bounds[bi][ib]))
                        continue;
                    const int pa = a.desc.shape_parts.empty() ? -1 : ia,
                              pb = b.desc.shape_parts.empty() ? -1 : ib;
                    const BackendShapePart default_surface;
                    const auto &part_a = pa < 0 ? default_surface : a.desc.shape_parts[pa],
                               &part_b = pb < 0 ? default_surface : b.desc.shape_parts[pb];
                    const BackendContactPair *explicit_pair = nullptr;
                    for (const auto &pair : force_pairs)
                        if ((pair.body_a == a.id && pair.body_b == b.id &&
                             pair.part_a == static_cast<unsigned>(ia) &&
                             pair.part_b == static_cast<unsigned>(ib)) ||
                            (pair.body_a == b.id && pair.body_b == a.id &&
                             pair.part_a == static_cast<unsigned>(ib) &&
                             pair.part_b == static_cast<unsigned>(ia)))
                            explicit_pair = &pair;
                    auto group_a = welded[ai], group_b = welded[bi];
                    if (group_a > group_b)
                        std::swap(group_a, group_b);
                    const bool adjacent_moving =
                        adjacent.count({group_a, group_b}) &&
                        bodies[group_a].desc.motion_type != NKSIM_MOTION_STATIC &&
                        bodies[group_b].desc.motion_type != NKSIM_MOTION_STATIC;
                    if (!explicit_pair && (group_a == group_b || adjacent_moving))
                        continue;
                    const bool environment =
                        layered &&
                        ((part_a.contact_filter == NKSIM_CONTACT_PAIRS_AND_ENVIRONMENT &&
                          part_b.contact_filter == NKSIM_CONTACT_LAYERS) ||
                         (part_b.contact_filter == NKSIM_CONTACT_PAIRS_AND_ENVIRONMENT &&
                          part_a.contact_filter == NKSIM_CONTACT_LAYERS)) &&
                        !same_articulation(a.id, b.id);
                    if (!explicit_pair && !environment &&
                        !(layered && part_a.contact_filter == NKSIM_CONTACT_LAYERS &&
                          part_b.contact_filter == NKSIM_CONTACT_LAYERS))
                        continue;
                    const auto &piece_a = pieces[ai][ia], &piece_b = pieces[bi][ib];
                    const auto supported = [](auto type) {
                        return type == NKSIM_SHAPE_BOX || type == NKSIM_SHAPE_CONVEX;
                    };
                    if (!supported(piece_a.desc.shape_type) || !supported(piece_b.desc.shape_type))
                        return NKSIM_ERROR_UNSUPPORTED;
                    Vec3 normal{};
                    auto manifold = geometry_manifold(a, pa, b, pb, piece_a, piece_b, normal);
                    for (const auto &[point, depth] : manifold) {
                        ImpulseContact c;
                        auto surface = [&](const BackendShapePart &value) {
                            const auto dimensions =
                                value.friction_dimensions ? value.friction_dimensions : 3;
                            c.friction =
                                dimensions >= 3 ? (value.friction[0] > 0 ? value.friction[0] : .5) : 0;
                            c.torsion = dimensions >= 4 ? value.friction[1] : 0;
                            c.rolling = dimensions >= 6 ? value.friction[2] : 0;
                            c.time_constant = value.contact_time_constant;
                            c.damping_ratio =
                                value.contact_damping_ratio > 0 ? value.contact_damping_ratio : 1;
                        };
                        // Symmetric piece mixing; an explicit pair supplies its own surface.
                        BackendShapePart mixed;
                        const BackendShapePart defaults;
                        const auto &sa = pa >= 0 ? a.desc.shape_parts[pa] : defaults,
                                   &sb = pb >= 0 ? b.desc.shape_parts[pb] : defaults;
                        mixed.friction_dimensions =
                            std::max(sa.friction_dimensions ? sa.friction_dimensions : 3,
                                     sb.friction_dimensions ? sb.friction_dimensions : 3);
                        for (int axis = 0; axis < 3; ++axis)
                            mixed.friction[axis] = std::max(sa.friction[axis], sb.friction[axis]);
                        mixed.contact_time_constant =
                            std::max(sa.contact_time_constant, sb.contact_time_constant);
                        mixed.contact_damping_ratio =
                            std::max(sa.contact_damping_ratio, sb.contact_damping_ratio);
                        surface(mixed);
                        if (environment)
                            surface(part_a.contact_filter == NKSIM_CONTACT_PAIRS_AND_ENVIRONMENT
                                        ? part_a
                                        : part_b);
                        if (explicit_pair)
                            surface(explicit_pair->surface);
                        c.contact.part_a = pa;
                        c.contact.part_b = pb;
                        c.contact.body_a = a.id;
                        c.contact.body_b = b.id;
                        c.contact.position = point;
                        c.contact.normal = normal;
                        c.contact.distance = -depth;
                        c.contact.active = true;
                        c.u = cross3(normal, std::abs(normal[2]) < .9 ? Vec3{0, 0, 1} : Vec3{1, 0, 0});
                        c.u = scale(c.u, 1 / std::sqrt(dot3(c.u, c.u)));
                        c.v = cross3(normal, c.u);
                        c.normal = contact_row(a.id, b.id, point, normal);
                        if (c.normal.inverse_effective == 0) {
                            contacts.push_back(c.contact);
                            continue;
                        }
                        auto tangent_u = contact_row(a.id, b.id, point, c.u);
                        auto tangent_v = contact_row(a.id, b.id, point, c.v);
                        const double normal_mobility = 1 / c.normal.inverse_effective;
                        const double tangent_mobility =
                            (tangent_u.inverse_effective > 0 ? 1 / tangent_u.inverse_effective : 0) +
                            (tangent_v.inverse_effective > 0 ? 1 / tangent_v.inverse_effective : 0);
                        // A contact whose normal is orthogonal to every free degree of freedom (within
                        // kinematic pose tolerance) has no normal mobility; inverting its tiny residual
                        // projection would invent unphysical normal impulses along a tangential slide.
                        if (tangent_mobility > 0 && normal_mobility <= 1e-6 * tangent_mobility) {
                            contacts.push_back(c.contact);
                            continue;
                        }
                        if (c.friction > 0) {
                            c.tangent_u = std::move(tangent_u);
                            c.tangent_v = std::move(tangent_v);
                            c.sliding_metric = friction_metric(c.tangent_u, c.tangent_v);
                        }
                        if (c.time_constant > 0 && c.normal.inverse_effective > 0) {
                            const double rate = 2 * c.damping_ratio / c.time_constant +
                                                h / (c.time_constant * c.time_constant);
                            c.compliance = 1 / (c.normal.inverse_effective * h * rate);
                            c.bias_factor = 1 / (2 * c.damping_ratio * c.time_constant + h);
                        }
                        if (c.torsion > 0)
                            c.angular[0] = angular_row(a.id, b.id, normal);
                        if (c.rolling > 0) {
                            c.angular[1] = angular_row(a.id, b.id, c.u);
                            c.angular[2] = angular_row(a.id, b.id, c.v);
                            c.rolling_metric = friction_metric(c.angular[1], c.angular[2]);
                        }
                        rows.push_back(std::move(c));
                    }
                }
        }
    std::vector<LimitImpulse> limits;
    for (const auto &j : joints) {
        if (j.desc.type == NKSIM_JOINT_FIXED)
            continue;
        const auto mapping = force_mapping(j.id);
        if (mapping.empty())
            continue;
        double speed = 0;
        for (const auto &[col, ratio] : mapping)
            speed += ratio * force_velocity[col];
        double known = j.state.velocity;
        for (const auto &[col, ratio] : mapping)
            known -= ratio * find_joint(force_coordinates[col].joint)->state.velocity;
        speed += known;
        const double predicted = j.state.position + h * speed;
        for (int side : {-1, 1}) {
            const double bound = side < 0 ? j.desc.lower_limit : j.desc.upper_limit;
            if ((side < 0 && predicted >= bound) || (side > 0 && predicted <= bound))
                continue;
            std::vector<double> jac(force_coordinates.size());
            for (const auto &[col, ratio] : mapping)
                jac[col] = -side * ratio;
            LimitImpulse row;
            row.row = make_impulse_row(std::move(jac), -side * known);
            row.target = -side * (bound - j.state.position) / h;
            limits.push_back(std::move(row));
        }
    }
    for (int iteration = 0; iteration < 48; ++iteration) {
        for (auto &limit : limits) {
            const double old = limit.impulse;
            limit.impulse = std::max(0.0, old + (limit.target - row_velocity(limit.row)) *
                                                    limit.row.inverse_effective);
            apply_impulse(limit.row, limit.impulse - old);
        }
        for (auto &c : rows) {
            const double bias = c.time_constant > 0 ? c.bias_factor * (-c.contact.distance)
                                                    : .2 * std::max(0.0, -c.contact.distance - 1e-6) / h;
            const double response =
                c.normal.inverse_effective / (1 + c.compliance * c.normal.inverse_effective);
            const double old = c.normal_impulse;
            c.normal_impulse =
                std::max(0.0, old + (bias - row_velocity(c.normal) - c.compliance * old) * response);
            apply_impulse(c.normal, c.normal_impulse - old);
            solve_friction_disk(c.tangent_u, c.tangent_v, c.sliding_metric, c.impulse_u, c.impulse_v,
                                c.friction * c.normal_impulse);
            const double cap = c.torsion * c.normal_impulse, old_torsion = c.angular_impulse[0];
            c.angular_impulse[0] = std::clamp(
                old_torsion - row_velocity(c.angular[0]) * c.angular[0].inverse_effective, -cap, cap);
            apply_impulse(c.angular[0], c.angular_impulse[0] - old_torsion);
            solve_friction_disk(c.angular[1], c.angular[2], c.rolling_metric, c.angular_impulse[1],
                                c.angular_impulse[2], c.rolling * c.normal_impulse);
        }
    }
    // Write the solved velocities, then integrate once, after contact resolution.
    for (std::size_t k = 0; k < force_coordinates.size(); ++k) {
        const auto &d = force_coordinates[k];
        if (d.joint)
            find_joint(d.joint)->state.velocity = force_velocity[k];
        else if (d.axis < 3)
            find_body(d.body)->state.linear_velocity[d.axis] = force_velocity[k];
        else
            find_body(d.body)->state.angular_velocity[d.axis - 3] = force_velocity[k];
    }
    enforce_couplings();
    for (auto &b : bodies)
        if (b.desc.motion_type == NKSIM_MOTION_DYNAMIC && parent_joint(b.id) == nullptr) {
            b.state.position = add(b.state.position, scale(b.state.linear_velocity, h));
            double speed = std::sqrt(dot3(b.state.angular_velocity, b.state.angular_velocity));
            if (speed > 0) {
                const double f = std::sin(speed * h / 2) / speed;
                const auto &w = b.state.angular_velocity;
                b.state.rotation = normalize(
                    multiply({w[0] * f, w[1] * f, w[2] * f, std::cos(speed * h / 2)}, b.state.rotation));
            }
        }
    for (auto &j : joints) {
        if (j.target_mode != NKSIM_JOINT_TARGET_POSITION && j.target_mode != NKSIM_JOINT_TARGET_SERVO)
            j.state.position += h * j.state.velocity;
        clamp_joint_position(j);
    }
    enforce_couplings();
    outcome = recompute_articulated_poses(0);
    if (outcome != NKSIM_OK)
        return outcome;
    std::vector<PointVelocity> published;
    for (const auto &b : bodies)
        published.push_back(body_velocity(b.id));
    for (std::size_t i = 0; i < bodies.size(); ++i)
        if (bodies[i].desc.motion_type == NKSIM_MOTION_DYNAMIC && parent_joint(bodies[i].id) != nullptr) {
            bodies[i].state.linear_velocity = published[i].v;
            bodies[i].state.angular_velocity = published[i].w;
        }
    record_velocity_history();
    for (const auto &c : rows) {
        auto observation = c.contact;
        observation.force_on_body_a = scale(add(scale(c.contact.normal, c.normal_impulse),
                                                add(scale(c.u, c.impulse_u), scale(c.v, c.impulse_v))),
                                            -1 / h);
        observation.torque_on_body_a =
            scale(add(scale(c.contact.normal, c.angular_impulse[0]),
                      add(scale(c.u, c.angular_impulse[1]), scale(c.v, c.angular_impulse[2]))),
                  -1 / h);
        observation.wrench_valid = c.normal.inverse_effective > 0;
        contacts.push_back(observation);
    }
    return NKSIM_OK;
}

} // namespace nksim::test_backend
