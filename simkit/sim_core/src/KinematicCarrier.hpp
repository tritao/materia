#pragma once

#include "PhysicsBackend.hpp"

#include <cmath>

namespace nksim {

/** A held body's local offset may change, while its carrier follows measured physics. */
class KinematicCarrier {
    using Vec3 = std::array<double, 3>;
    using Quat = std::array<double, 4>;

    static Quat conjugate(const Quat &q) { return {-q[0], -q[1], -q[2], q[3]}; }
    static Quat multiply(const Quat &a, const Quat &b) {
        return {a[3]*b[0]+a[0]*b[3]+a[1]*b[2]-a[2]*b[1],
                a[3]*b[1]-a[0]*b[2]+a[1]*b[3]+a[2]*b[0],
                a[3]*b[2]+a[0]*b[1]-a[1]*b[0]+a[2]*b[3],
                a[3]*b[3]-a[0]*b[0]-a[1]*b[1]-a[2]*b[2]};
    }
    static Vec3 cross(const Vec3 &a, const Vec3 &b) {
        return {a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0]};
    }
    static Vec3 rotate(const Quat &q, const Vec3 &v) {
        const Vec3 axis{q[0], q[1], q[2]};
        const auto first = cross(axis, v), second = cross(axis, first);
        return {v[0]+2*(q[3]*first[0]+second[0]), v[1]+2*(q[3]*first[1]+second[1]),
                v[2]+2*(q[3]*first[2]+second[2])};
    }
    BackendBodyCarrier from{};
    bool changing = false;

public:
    BackendBodyCarrier target{};

    static BackendBodyCarrier relative(const BackendBodyState &parent, const BackendBodyState &child) {
        BackendBodyCarrier result;
        const auto inverse = conjugate(parent.rotation);
        result.position = rotate(inverse, {child.position[0]-parent.position[0],
            child.position[1]-parent.position[1], child.position[2]-parent.position[2]});
        result.rotation = multiply(inverse, child.rotation);
        return result;
    }

    void bind(const BackendBodyCarrier &next, const BackendBodyState &child, const BackendBodyState &parent) {
        from = relative(parent, child);
        target = next;
        changing = true;
    }

    static void relative_twist(const BackendBodyState &parent, const BackendBodyState &child,
                                Vec3 &linear, Vec3 &angular) {
        const Vec3 offset{child.position[0]-parent.position[0], child.position[1]-parent.position[1],
            child.position[2]-parent.position[2]};
        const auto transport = cross(parent.angular_velocity, offset);
        Vec3 velocity{}, spin{};
        for (int axis = 0; axis < 3; ++axis) {
            velocity[axis] = child.linear_velocity[axis]-parent.linear_velocity[axis]-transport[axis];
            spin[axis] = child.angular_velocity[axis]-parent.angular_velocity[axis];
        }
        linear = rotate(conjugate(parent.rotation), velocity);
        angular = rotate(conjugate(parent.rotation), spin);
    }

    /** Compose pose and point velocity; local twist is expressed in the carrier's axes. */
    static BackendBodyState compose(const BackendBodyState &parent, const BackendBodyCarrier &local,
                                     const Vec3 &linear = {}, const Vec3 &angular = {}) {
        BackendBodyState result;
        const auto offset = rotate(parent.rotation, local.position);
        result.rotation = multiply(parent.rotation, local.rotation);
        const auto translated = rotate(parent.rotation, linear), turned = rotate(parent.rotation, angular);
        const auto transport = cross(parent.angular_velocity, offset);
        for (int axis = 0; axis < 3; ++axis) {
            result.position[axis] = parent.position[axis] + offset[axis];
            result.linear_velocity[axis] = parent.linear_velocity[axis] + transport[axis] + translated[axis];
            result.angular_velocity[axis] = parent.angular_velocity[axis] + turned[axis];
        }
        return result;
    }

    BackendBodyState at(const BackendBodyState &parent, double phase, double dt) const {
        if (!changing) return compose(parent, target);
        auto local = target;
        Vec3 linear{}, angular{};
        for (int axis = 0; axis < 3; ++axis) {
            linear[axis] = (target.position[axis]-from.position[axis]) / dt;
            local.position[axis] = from.position[axis] + phase * (target.position[axis]-from.position[axis]);
        }
        auto delta = multiply(target.rotation, conjugate(from.rotation));
        if (delta[3] < 0) for (auto &value : delta) value = -value;
        const auto sine = std::sqrt(delta[0]*delta[0]+delta[1]*delta[1]+delta[2]*delta[2]);
        if (sine > 1e-12) {
            const auto angle = 2 * std::atan2(sine, delta[3]);
            const auto half = phase * angle / 2;
            Quat rotation{delta[0]*std::sin(half)/sine, delta[1]*std::sin(half)/sine,
                delta[2]*std::sin(half)/sine, std::cos(half)};
            local.rotation = multiply(rotation, from.rotation);
            for (int axis = 0; axis < 3; ++axis) angular[axis] = delta[axis]*angle/(sine*dt);
        } else local.rotation = from.rotation;
        return compose(parent, local, linear, angular);
    }

    void finish() { changing = false; }
    void clear() { target = {}; changing = false; }
};

} // namespace nksim
