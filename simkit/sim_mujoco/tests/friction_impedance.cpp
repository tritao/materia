#include <mujoco/mujoco.h>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <initializer_list>

// A free hanging workpiece held by two fixed pads. There is no attachment,
// controller, compound-mesh filtering or actuator to explain tangential drift.
// This characterizes the pinned soft-contact solver before a cabinet profile
// is chosen; it does not establish a physical rubber/aluminium calibration.
struct GripResult {double normal, upward, drift, speed;};

GripResult grip(double impedance_ratio) {
    constexpr auto xml = R"(<mujoco>
      <option timestep="0.001" integrator="implicitfast" cone="elliptic"
              solver="Newton" iterations="100" tolerance="1e-10" gravity="0 0 -9.81"/>
      <default><geom friction="1.5 0.005 0.0001" condim="3" solref="0.005 1"/></default>
      <worldbody>
        <geom type="box" size="0.005 0.02 0.02" pos="-0.029975 0 0"/>
        <geom type="box" size="0.005 0.02 0.02" pos="0.029975 0 0"/>
        <body><freejoint/><geom type="box" size="0.025 0.035 0.0015" mass="0.1533"/></body>
      </worldbody>
    </mujoco>)";
    char error[2048] = {};
    auto* spec = mj_parseXMLString(xml,nullptr,error,sizeof(error));
    if (!spec) std::fprintf(stderr,"Grip fixture: %s\n",error);
    assert(spec);
    auto* model = mj_compile(spec,nullptr);
    mj_deleteSpec(spec);
    assert(model);
    model->opt.impratio = impedance_ratio;
    auto* data = mj_makeData(model);
    assert(data);
    double start = 0;
    for (int tick = 0; tick < 3000; ++tick) {
        mj_step(model,data);
        if (tick == 999) start = data->qpos[2];
    }
    GripResult result{0,0,data->qpos[2]-start,data->qvel[2]};
    for (int i = 0; i < data->ncon; ++i) {
        const auto& contact = data->contact[i];
        double force[6] = {};
        mj_contactForce(model,data,i,force);
        result.normal += force[0];
        const double sign = model->geom_bodyid[contact.geom[1]] == 1 ? 1 : -1;
        for (int axis = 0; axis < 3; ++axis) result.upward += sign*contact.frame[3*axis+2]*force[axis];
    }
    assert(data->ncon == 8);
    assert(std::abs(data->qpos[2]) < 0.02); // Still inside both physical pads.
    assert(result.normal > 10 && result.normal < 12);
    assert(std::abs(result.upward-0.1533*9.81) < 0.005);
    std::printf("Grip impedance %.0f: normal %.9g N, upward %.9g N, drift %.9g m, speed %.9g m/s\n",
        impedance_ratio,result.normal,result.upward,result.drift,result.speed);
    mj_deleteData(data);
    mj_deleteModel(model);
    return result;
}

int main() {
    const auto baseline = grip(1), ten = grip(10), hundred = grip(100);
    // Adequate Coulomb capacity and balanced weight do not by themselves
    // establish a stationary grasp in the regularized friction model.
    assert(std::abs(baseline.speed) > 1e-4);
    for (const auto& result : {ten,hundred})
        assert(std::abs(result.normal-baseline.normal) < 1e-5);
    assert(std::abs(ten.speed) < std::abs(baseline.speed)/5);
    assert(std::abs(hundred.speed) < std::abs(baseline.speed)/50);
    std::puts("Friction impedance: load-balanced grasp drift isolated without changing friction or normal load.");
}
