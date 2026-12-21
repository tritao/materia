#include "../src/planar_contact_manifold.hpp"
#include <array>
#include <cassert>
#include <cstdio>
#include <memory>

using Wrench = std::array<double, 6>;

// Support of the actual elliptic or pyramidal cone at one newton normal load.
// Moment arms remain those of each original contact, including interior points.
double support(const std::vector<mjContact> &contacts, const Wrench &w, int cone) {
    double result = -1e100;
    for (const auto &c : contacts) {
        const mjtNum force[] = {w[0] + w[4]*c.pos[2] - w[5]*c.pos[1],
            w[1] + w[5]*c.pos[0] - w[3]*c.pos[2],
            w[2] + w[3]*c.pos[1] - w[4]*c.pos[0]};
        const mjtNum torque[] = {w[3], w[4], w[5]};
        const double directions[] = {mju_dot3(force, c.frame+3), mju_dot3(force, c.frame+6),
            mju_dot3(torque, c.frame), mju_dot3(torque, c.frame+3), mju_dot3(torque, c.frame+6)};
        double friction = 0;
        for (int i = 0; i < c.dim-1; ++i) {
            const double value = c.friction[i]*directions[i];
            friction = cone == mjCONE_PYRAMIDAL ? std::max(friction, std::abs(value))
                : friction + value*value;
        }
        if (cone == mjCONE_ELLIPTIC) friction = std::sqrt(friction);
        result = std::max(result, mju_dot3(force, c.frame) + friction);
    }
    return result;
}

void cone_support_is_preserved(int cone) {
    auto model = std::make_unique<mjModel>();
    auto data = std::make_unique<mjData>();
    int bodies[] = {0, 1};
    model->geom_bodyid = bodies;
    model->opt.cone = cone;
    std::vector<mjContact> original;
    for (int x = -3; x <= 3; ++x) for (int y = -3; y <= 3; ++y) {
        mjContact c{};
        c.geom[0] = 0; c.geom[1] = 1; c.dim = 4; c.efc_address = 0;
        c.frame[2] = c.frame[3] = c.frame[7] = 1;
        c.friction[0] = c.friction[1] = .8; c.friction[2] = .002;
        c.pos[0] = x*.01; c.pos[1] = y*.01;
        c.dist = -1e-6 + 1e-5*c.pos[0];
        original.push_back(c);
    }
    original.push_back(original.front());
    auto verify = [&](const std::vector<mjContact> &before, bool expected) {
        auto contacts = before;
        data->contact = contacts.data(); data->ncon = contacts.size();
        const bool changed = nksim_mujoco::detail::reduce_coplanar_contacts(model.get(), data.get());
        assert(changed == expected);
        contacts.resize(data->ncon);
        const Wrench diagonal_force{1, 1, 0, 0, 0, 0};
        std::printf("Cone=%d contacts=%zu -> %zu diagonal support=%.12g -> %.12g\n", cone,
            before.size(), contacts.size(), support(before, diagonal_force, cone), support(contacts, diagonal_force, cone));
        std::fflush(stdout);
        assert(std::abs(support(before, diagonal_force, cone) - support(contacts, diagonal_force, cone)) < 1e-12);
        for (int k = 0; k < 1000; ++k) {
            Wrench w;
            for (int j = 0; j < 6; ++j) w[j] = std::sin(k*.731 + j*1.173);
            assert(std::abs(support(before, w, cone) - support(contacts, w, cone)) < 1e-12);
        }
        return contacts.size();
    };
    assert(verify(original, true) == 4);
    auto stepped = original; stepped[24].pos[2] = .001;
    assert(verify(stepped, false) == stepped.size());
    auto penetration = original; penetration[24].dist -= .001;
    assert(verify(penetration, false) == penetration.size());
    auto material = original;
    for (auto &c : material) if (c.pos[0] > 0) c.friction[0] = c.friction[1] = .2;
    assert(verify(material, true) == 8);

    // A rotated interior pyramid has a distinct support extreme even with
    // isotropic coefficients. An elliptic disk is invariant under that rotation.
    auto rotated = original[24];
    const auto angle = std::sqrt(.5);
    rotated.frame[3] = angle; rotated.frame[4] = angle;
    rotated.frame[6] = -angle; rotated.frame[7] = angle;
    auto mixed_axes = original; mixed_axes.push_back(rotated);
    assert(verify(mixed_axes, true) == (cone == mjCONE_PYRAMIDAL ? 5 : 4));

    // Sliding and rolling anisotropy retain tangent orientation under either cone.
    auto anisotropic = mixed_axes;
    for (auto &c : anisotropic) c.friction[1] = .2;
    assert(verify(anisotropic, true) == 5);
    auto rolling = mixed_axes;
    for (auto &c : rolling) { c.dim = 6; c.friction[3] = .003; c.friction[4] = .001; }
    assert(verify(rolling, true) == 5);
}

int main() {
    cone_support_is_preserved(mjCONE_PYRAMIDAL);
    cone_support_is_preserved(mjCONE_ELLIPTIC);
    std::puts("Coplanar support: actual friction cones preserve 1000 wrench directions, tangent axes and material boundaries.");
}
