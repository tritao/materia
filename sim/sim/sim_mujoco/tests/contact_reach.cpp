// Contact detection with the pairs out of reach left out finds the contacts of the full detection, in the same order.

#include "../src/contact_reach.hpp"

#include <cassert>
#include <cstdio>
#include <random>

namespace {

// A two-link arm with a gripper finger, a small wheel that spins fast, a ball-jointed flap, two free bodies, and
// obstacles, some of them met only through compiled pairs.
constexpr const char *mechanism = R"(
<mujoco>
  <worldbody>
    <geom name="floor" type="plane" size="0 0 1"/>
    <geom name="wall" type="box" size=".05 .5 .5" pos=".9 0 .5"/>
    <body name="table" pos=".5 0 .2">
      <geom name="top" type="box" size=".3 .3 .02"/><geom name="post" type="cylinder" size=".03 .1" pos="0 0 -.1"/>
    </body>
    <body name="shoulder" pos="0 0 .3">
      <joint name="shoulder" axis="0 0 1"/><geom type="capsule" size=".04" fromto="0 0 0 .4 0 0"/>
      <body name="elbow" pos=".4 0 0">
        <joint name="elbow" axis="0 1 0"/>
        <geom type="capsule" size=".03" fromto="0 0 0 .3 0 0"/><geom type="box" size=".02 .06 .02" pos=".3 0 0"/>
        <body name="finger" pos=".32 0 0">
          <joint name="finger" type="slide" axis="0 1 0"/>
          <geom name="pad" type="box" size=".02 .01 .03" contype="0" conaffinity="0" margin=".002"/>
        </body>
        <body name="wheel" pos=".1 0 .06">
          <joint name="wheel" axis="0 1 0"/>
          <geom type="cylinder" size=".03 .01" euler="90 0 0"/><geom type="box" size=".035 .005 .005"/>
        </body>
      </body>
    </body>
    <body name="flap" pos=".5 .35 .5"><joint name="flap" type="ball"/><geom type="ellipsoid" size=".1 .02 .06" pos=".08 0 0"/></body>
    <body name="block" pos=".5 0 .27"><freejoint/><geom name="block" type="box" size=".05 .04 .05"/></body>
    <body name="bead" pos=".4 .1 .25"><freejoint/><geom name="bead" type="sphere" size=".03"/></body>
  </worldbody>
  <contact>
    <pair geom1="pad" geom2="block"/><pair geom1="pad" geom2="top"/><pair geom1="pad" geom2="wall"/>
    <pair geom1="pad" geom2="post"/><pair geom1="pad" geom2="bead" margin=".05"/><pair geom1="pad" geom2="floor"/>
    <exclude body1="table" body2="bead"/>
  </contact>
</mujoco>
)";

std::vector<double> contacts(const mjModel *model, mjData *data, const std::vector<mjtNum> &qpos) {
    std::copy(qpos.begin(), qpos.end(), data->qpos);
    mj_kinematics(model, data);
    mj_comPos(model, data);
    mj_collision(model, data);
    std::vector<double> found;
    for (int index = 0; index < data->ncon; ++index) {
        const auto &contact = data->contact[index];
        found.insert(found.end(), {double(contact.geom[0]), double(contact.geom[1]), double(contact.dim), contact.dist,
            contact.includemargin});
        found.insert(found.end(), contact.pos, contact.pos + 3);
        found.insert(found.end(), contact.frame, contact.frame + 9);
        found.insert(found.end(), contact.friction, contact.friction + 5);
        found.insert(found.end(), contact.solref, contact.solref + mjNREF);
    }
    return found;
}

} // namespace

int main() {
    char error[500] = "";
    auto *spec = mj_parseXMLString(mechanism, nullptr, error, sizeof(error));
    if (!spec) { std::fprintf(stderr, "%s\n", error); return 1; }
    auto *model = mj_compile(spec, nullptr);
    assert(model);
    mjcb_contactfilter = &nksim_mujoco::collision_filter;
    auto *data = mj_makeData(model);
    auto *untouched = mj_copyModel(nullptr, model);
    const int wheel = mj_name2id(model, mjOBJ_JOINT, "wheel");
    const auto pairs = model->npair;
    assert(pairs == 6 && model->nexclude == 1);

    nksim_mujoco::ContactReach reach;
    std::mt19937 random(7);
    std::uniform_real_distribution<double> unit(-1.0, 1.0);
    int held = 0, lost = 0, touching = 0, turned = 0, fewer = 0;
    for (int trial = 0; trial < 3000; ++trial) {
        std::vector<mjtNum> qpos(model->qpos0, model->qpos0 + model->nq);
        for (int joint = 0; joint < model->njnt; ++joint) {
            const int at = model->jnt_qposadr[joint], type = model->jnt_type[joint];
            const int turn = type == mjJNT_FREE ? at + 3 : at;
            if (type == mjJNT_FREE) for (int axis = 0; axis < 3; ++axis) qpos[at + axis] += 0.1 * unit(random);
            if (type == mjJNT_FREE || type == mjJNT_BALL) {
                for (int axis = 0; axis < 4; ++axis) qpos[turn + axis] = unit(random);
                mju_normalize4(qpos.data() + turn);
            } else qpos[at] = (type == mjJNT_SLIDE ? 0.05 : 0.8) * unit(random);
        }
        const double speed = std::pow(10.0, 1.5 * unit(random) - 0.5);
        std::vector<mjtNum> qvel(model->nv);
        for (auto &value : qvel) value = speed * unit(random);
        qvel[model->jnt_dofadr[wheel]] = 600.0;
        // Each pose moves on from the last, a little faster than expected at the end. The full detection goes first:
        // while pairs are left out, they are for every model on this thread.
        constexpr double duration = 0.02;
        constexpr int steps = 10;
        std::vector<std::vector<mjtNum>> poses{qpos};
        for (int step = 0; step < steps; ++step) {
            auto next = poses.back();
            mj_integratePos(model, next.data(), qvel.data(), 2.2 * duration / steps);
            poses.push_back(std::move(next));
        }
        std::vector<std::vector<double>> full;
        for (const auto &pose : poses) full.push_back(contacts(untouched, data, pose));

        std::copy(qvel.begin(), qvel.end(), data->qvel);
        contacts(model, data, qpos);
        reach.find(model, data, qpos.data(), duration);
        assert(reach.known());
        fewer += model->npair < pairs;
        for (std::size_t step = 0; step < poses.size(); ++step) {
            if (!reach.holds(model, poses[step].data())) { ++lost; break; }
            // As between ticks: the model is whole while suspended, and what was found lasts.
            if (step == poses.size() / 2) {
                reach.suspend(model);
                assert(model->npair == pairs && reach.known());
                reach.resume(model);
            }
            assert(contacts(model, data, poses[step]) == full[step]);
            ++held;
            touching += !full[step].empty();
            turned += std::abs(poses[step][model->jnt_qposadr[wheel]] - qpos[model->jnt_qposadr[wheel]]) > 4.0;
        }
        reach.forget(model);
        assert(!reach.known());
        // Letting go puts the model back as it was.
        assert(model->npair == pairs);
        for (mjtSize pair = 0; pair < pairs; ++pair) assert(model->pair_geom2[pair] == untouched->pair_geom2[pair]);
        assert(std::memcmp(model->geom_contype, untouched->geom_contype, sizeof(int) * model->ngeom) == 0);
        assert(std::memcmp(model->body_conaffinity, untouched->body_conaffinity, sizeof(int) * model->nbody) == 0);
        assert(std::memcmp(model->bvh_aabb, untouched->bvh_aabb, sizeof(mjtNum) * 6 * model->nbvh) == 0);
    }
    // Every case above was met: a wheel turned far past its circle still holds, and the allowances do run out.
    assert(held > 10000 && lost > 1000 && touching > 5000 && turned > 1000 && fewer > 1000);
    mj_deleteModel(untouched);
    mj_deleteData(data);
    mj_deleteModel(model);
    mj_deleteSpec(spec);
    return 0;
}
