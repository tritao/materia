// Reduced engaged-thread process fixture, not thread acquisition or a calibrated
// fastener model. The helix is a joint equality with declared Coulomb friction;
// the screw head bears on an actual contact surface. A host owns spindle commands.
#include <mujoco/mujoco.h>
#include "../src/engine_errors.hpp"
#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstdio>
#include <iostream>
#include <fstream>
#include <memory>
#include <sstream>
#include <stdexcept>
#include <string>

int main(int argc,char** argv) {
  try {
    nksim_mujoco::engine_errors::Scope errors;
    if (argc < 2 || argc > 3) throw std::runtime_error("Usage: fastening_fixture CASE [MODEL.xml]");
    const std::string mode=argv[1];
    if (mode != "nominal" && mode != "missing" && mode != "stripped" && mode != "early-jam" &&
        mode != "wrong-lead" && mode != "incomplete" && mode != "overload")
      throw std::runtime_error("Unknown fastening fixture");
    const bool present=mode != "missing", coupled=present && mode != "stripped";
    const double pitch=mode == "wrong-lead" ? 0.00025 : 0.0005;
    std::ostringstream xml;
    xml.precision(17);
    xml << R"(<mujoco>
      <option timestep="0.0001" gravity="0 0 0" integrator="implicitfast" iterations="100" tolerance="1e-12" noslip_iterations="8" noslip_tolerance="1e-12"><flag diagexact="enable"/></option>
      <default><geom condim="1" friction="0 0 0" solref="0.001 1" solimp="0.99 0.99 0.001"/></default>
      <worldbody>
        <geom name="seat" type="box" size="0.02 0.02 0.001" pos="0 0 -0.001"/>
        <body name="spindle">
          <inertial pos="0 0 0.0045" mass="0.05" diaginertia="0.0000002 0.0000002 0.0000002"/>
          <joint name="advance" type="slide" axis="0 0 -1"/>
          <joint name="turn" type="hinge" axis="0 0 -1" frictionloss="0.001" )";
    if (mode == "early-jam") xml << R"(limited="true" range="0 1" solreflimit="0.001 1" )";
    xml << "/>";
    if (present) xml << R"(<geom name="head" type="cylinder" size="0.00275 0.0015" pos="0 0 0.0045"/>)";
    xml << "</body></worldbody>";
    if (coupled) xml << R"(<equality><joint joint1="advance" joint2="turn" polycoef="0 )"
      << pitch/(2*3.14159265358979323846) << R"( 0 0 0" solref="0.0003 1" solimp="0.999 0.999 0.001"/></equality>)";
    const double gain=mode == "overload" ? 0.01 : 0.002;
    const double torque_limit=mode == "overload" ? 0.03 : 0.012;
    xml << R"(<actuator><velocity name="driver" joint="turn" kv=")" << gain
      << R"(" forcelimited="true" forcerange="-)" << torque_limit << " " << torque_limit
      << R"("/></actuator><custom>
        <numeric name="thread_prevailing_torque_nm" data="0.001"/>
        <numeric name="thread_load_friction_radius_m" data="0.000156"/>
      </custom></mujoco>)";
    if (argc == 3) {
      std::ofstream model_file(argv[2]); model_file << xml.str();
      if (!model_file) throw std::runtime_error("Cannot save fastening model inputs");
    }
    char error[2048]{};
    std::unique_ptr<mjSpec,decltype(&mj_deleteSpec)> spec(mj_parseXMLString(xml.str().c_str(),nullptr,error,sizeof(error)),mj_deleteSpec);
    if (!spec) throw std::runtime_error(error);
    std::unique_ptr<mjModel,decltype(&mj_deleteModel)> m(mj_compile(spec.get(),nullptr),mj_deleteModel);
    if (!m) throw std::runtime_error(mjs_getError(spec.get()));
    std::unique_ptr<mjData,decltype(&mj_deleteData)> d(mj_makeData(m.get()),mj_deleteData);
    if (!d) throw std::runtime_error("Fastening data allocation failed");
    const int slide=mj_name2id(m.get(),mjOBJ_JOINT,"advance"), turn=mj_name2id(m.get(),mjOBJ_JOINT,"turn");
    const int depth_q=m->jnt_qposadr[slide],angle_q=m->jnt_qposadr[turn];
    const int depth_v=m->jnt_dofadr[slide],angle_v=m->jnt_dofadr[turn];
    const double prevailing=m->numeric_data[m->numeric_adr[mj_name2id(m.get(),mjOBJ_NUMERIC,"thread_prevailing_torque_nm")]];
    const double friction_radius=m->numeric_data[m->numeric_adr[mj_name2id(m.get(),mjOBJ_NUMERIC,"thread_load_friction_radius_m")]];
    const int spindle=mj_name2id(m.get(),mjOBJ_BODY,"spindle");
    // Explicit reduced thread friction: prevailing torque plus Coulomb flank
    // friction proportional to measured clamp. The chosen reference coefficient
    // is not a supplier calibration. Unlike constant friction, it can self-lock
    // under load without preventing unloaded rundown.
    auto measured_clamp=[&] {
      double clamp=0;
      for (int i=0;i<d->ncon;++i) {
        const auto& c=d->contact[i];
        mjtNum wrench[6]; mj_contactForce(m.get(),d.get(),i,wrench);
        const double sign=m->geom_bodyid[c.geom[1]] == spindle ? 1 : -1;
        for (int j=0;j<3;++j) clamp += sign*c.frame[3*j+2]*wrench[j];
      }
      return std::max(0.0,clamp);
    };
    unsigned long long sequence=0;
    auto publish=[&] {
      mj_forward(m.get(),d.get());
      for (int i=0;i<mjNWARNING;++i) if (d->warning[i].number) throw std::runtime_error("Fastening physics warning");
      for (int i=0;i<m->nq;++i) if (!std::isfinite(d->qpos[i])) throw std::runtime_error("Nonfinite fastening position");
      for (int i=0;i<m->nv;++i) if (!std::isfinite(d->qvel[i])) throw std::runtime_error("Nonfinite fastening velocity");
      if (std::getenv("FASTENING_DIAGNOSTICS") && d->time > 5.4 && d->time < 5.41) {
        std::fprintf(stderr,"q=(%g,%g) constraint=(%g,%g) eqref=(%g,%g) dt=%g nefc=%d\n",d->qpos[depth_q],d->qpos[angle_q],d->qfrc_constraint[depth_v],d->qfrc_constraint[angle_v],m->neq ? m->eq_solref[0] : 0,m->neq ? m->eq_solref[1] : 0,m->opt.timestep,d->nefc);
        for (int i=0;i<d->nefc;++i) std::fprintf(stderr,"row %d type%d pos=%g k=%g b=%g imp=%g force=%g\n",i,d->efc_type[i],d->efc_pos[i],d->efc_KBIP[4*i],d->efc_KBIP[4*i+1],d->efc_KBIP[4*i+2],d->efc_force[i]);
      }
      double clamp=0;
      for (int i=0;i<d->ncon;++i) {
        const auto& c=d->contact[i];
        mjtNum wrench[6]; mj_contactForce(m.get(),d.get(),i,wrench);
        const double sign=m->geom_bodyid[c.geom[1]] == spindle ? 1 : -1;
        for (int j=0;j<3;++j) clamp += sign*c.frame[3*j+2]*wrench[j];
      }
      // The applied actuator control acknowledges zero drive independently of
      // measured rest: a stalled spindle can be stationary with nonzero drive.
      std::printf("{\"sequence\":\"%llu\",\"sourceClock\":\"mujoco-fastening\",\"fastenerId\":\"fixture-screw\",\"timeSeconds\":%.17g,\"present\":%s,\"driveStopped\":%s,\"angleRad\":%.17g,\"advanceM\":%.17g,\"angularSpeedRadps\":%.17g,\"axialSpeedMps\":%.17g,\"torqueNm\":%.17g,\"clampForceN\":%.17g}\n",
        ++sequence,d->time,present ? "true" : "false",d->ctrl[0] == 0 ? "true" : "false",d->qpos[angle_q],d->qpos[depth_q],d->qvel[angle_v],d->qvel[depth_v],d->actuator_force[0],std::max(0.0,clamp));
      std::fflush(stdout);
    };
    publish();
    std::string command;
    while (std::getline(std::cin,command)) {
      if (command == "quit") return 0;
      // A separate clock read after receipt does not refresh the acquisition.
      // This fixture is paused between explicit step commands; its clock domain
      // measures simulation freshness, not host wall-clock transport latency.
      if (command == "clock") {
        std::printf("{\"kind\":\"clock\",\"sourceClock\":\"mujoco-fastening\",\"timeSeconds\":%.17g}\n",d->time);
        std::fflush(stdout);continue;
      }
      std::istringstream input(command); std::string verb,extra; double speed;
      if (!(input >> verb >> speed) || verb != "step" || (input >> extra) ||
          !std::isfinite(speed) || speed < 0 || speed > 8)
        throw std::runtime_error("Expected step SPEED, bounded to [0,8] rad/s");
      for (int substep=0;substep<50;++substep) {
        d->ctrl[0]=mode == "incomplete" && d->time > 2 ? 0 : speed;
        m->dof_frictionloss[angle_v]=prevailing+friction_radius*measured_clamp();
        mj_step(m.get(),d.get());
        for (int i=0;i<mjNWARNING;++i) if (d->warning[i].number) throw std::runtime_error("Fastening step warning");
      }
      publish();
    }
    return 0;
  } catch (const std::exception& error) {std::fprintf(stderr,"Fastening fixture: %s\n",error.what());}
    catch (const nksim_mujoco::engine_errors::Failure&) {std::fprintf(stderr,"Fastening fixture: MuJoCo failed\n");}
  return 1;
}
