// Exercise the public NativeKit adapter, not a hand-authored MJCF actuator.
#include "nativekit_scene.h"
#include "nativekit_sim.h"
#include "nativekit_sim_mujoco.h"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <stdexcept>

namespace {
void check(bool ok,const char* message) {if (!ok) throw std::runtime_error(message);}
struct Fixture {
  nkscene_scene scene=0;
  nksim_world world=0;
  nksim_joint joint=0;
  static constexpr double inertia=8.636477520317598e-7;
  Fixture(double h,unsigned integrator,unsigned jacobian,unsigned noslip,double armature=0) {
    check(nkscene_scene_create(&scene)==NKS_OK,"Create scene");
    nksim_world_desc d{};d.struct_size=sizeof(d);d.scene=scene;d.fixed_timestep=h;d.physics_substeps=1;
    check(nksim_mujoco_world_create(&d,&world)==NKSIM_OK,"Create MuJoCo world");
    check(nksim_world_configure_integration(world,1,integrator)==NKSIM_OK,"Configure integrator");
    check(nksim_world_configure_jacobian(world,jacobian)==NKSIM_OK,"Configure Jacobian");
    check(nksim_world_configure_noslip(world,noslip,1e-12)==NKSIM_OK,"Configure NoSlip");
    auto base=body(0),rotor=body(.001);
    nksim_joint_desc j{};j.struct_size=sizeof(j);j.type=NKSIM_JOINT_REVOLUTE;
    j.body_a=base;j.body_b=rotor;j.axis_a[2]=1;j.lower_limit=-1;j.upper_limit=1;j.max_force=.02;j.armature=armature;
    check(nksim_joint_create(world,&j,&joint)==NKSIM_OK,"Create rotor joint");
    check(nksim_joint_set_state(world,joint,0,.6864514779427751)==NKSIM_OK,"Initialize rotor velocity");
  }
  ~Fixture() {if (world) nksim_world_destroy(world);if (scene) nkscene_scene_destroy(scene);}
  nksim_body body(double mass) {
    nkscene_transaction tx=0;check(nkscene_transaction_begin(scene,&tx)==NKS_OK,"Begin body transaction");
    nkscene_node_id node{};check(nkscene_tx_create_node(tx,&node)==NKS_OK,"Create body node");
    nkscene_change_set changes=0;check(nkscene_transaction_commit_with_changes(tx,&changes)==NKS_OK,"Commit body node");
    nkscene_change_set_destroy(changes);
    nksim_body_desc d{};d.struct_size=sizeof(d);d.node=node;d.mass=mass;
    d.motion_type=mass>0 ? NKSIM_MOTION_DYNAMIC : NKSIM_MOTION_STATIC;
    if (mass>0) {d.has_inertial_properties=1;d.inertia_tensor[0]=d.inertia_tensor[4]=d.inertia_tensor[8]=inertia;}
    nksim_body b=0;check(nksim_body_create(world,&d,&b)==NKSIM_OK,"Create body");return b;
  }
  void command(bool servo,double effort=0) {
    nksim_joint_target t{};t.struct_size=sizeof(t);t.joint=joint;
    t.mode=servo ? NKSIM_JOINT_TARGET_SERVO : NKSIM_JOINT_TARGET_EFFORT;
    t.target=effort;t.damping=servo ? .2 : 0;t.max_force=servo ? .012 : .004;
    check(nksim_world_set_joint_targets(world,&t,1)==NKSIM_OK,"Set rotor command");
  }
  nksim_joint_state state() {
    nksim_joint_state s{};s.struct_size=sizeof(s);
    check(nksim_joint_get_state(world,joint,&s)==NKSIM_OK,"Read rotor state");return s;
  }
  unsigned boundedRows() {
    const auto before=state();
    nksim_mujoco_actuator_stats stats{};stats.struct_size=sizeof(stats);
    check(nksim_mujoco_world_get_actuator_stats(world,&stats)==NKSIM_OK,"Read actuator diagnostics");
    check(stats.actuator_count==1 && stats.bounded_servo_compiled==1,"Expected one drive with bounded-servo support");
    const auto after=state();
    check(before.position==after.position && before.velocity==after.velocity && before.effort==after.effort,
        "Actuator diagnostics changed rotor state");
    return stats.bounded_servo_rows;
  }
  void step() {
    nksim_step_result r{};r.struct_size=sizeof(r);
    check(nksim_world_step(world,&r)==NKSIM_OK,"Step rotor");nkscene_change_set_destroy(r.scene_changes);
  }
};
bool trial(double h,unsigned integrator,unsigned jacobian,unsigned noslip) {
  Fixture f(h,integrator,jacobian,noslip);
  double maximumError=0,maximumEffort=0;
  auto servoStep=[&]() {
    const double before=f.state().velocity;
    const double force=std::clamp(-.2*before/(1+h*.2/Fixture::inertia),-.012,.012);
    const double expected=before+h*force/Fixture::inertia;
    f.step();auto after=f.state();
    check(f.boundedRows()==1,"Velocity servo silently fell back to legacy integration");
    check(std::isfinite(after.velocity) && std::isfinite(after.effort),"Nonfinite native rotor feedback");
    maximumError=std::max(maximumError,std::abs(after.velocity-expected));
    maximumEffort=std::max(maximumEffort,std::abs(after.effort));
  };
  f.command(true);
  for (int i=0;i<64;i++) servoStep();
  const bool rested=std::abs(f.state().velocity)<1e-8;
  nksim_snapshot frozenServo=0;
  check(nksim_world_snapshot(f.world,&frozenServo)==NKSIM_OK,"Capture servo diagnostics");
  // The same physical drive changes law; another actuator must not keep a
  // position/velocity bias alive while a constant effort is requested.
  f.command(false,.004);double before=f.state().velocity;f.step();auto driven=f.state();
  check(f.boundedRows()==0,"Effort mode retained a bounded-servo row");
  nksim_mujoco_actuator_stats frozenStats{};frozenStats.struct_size=sizeof(frozenStats);
  const auto frozenStatus=nksim_mujoco_snapshot_get_actuator_stats(frozenServo,&frozenStats);
  nksim_snapshot_destroy(frozenServo);
  check(frozenStatus==NKSIM_OK && frozenStats.bounded_servo_rows==1,"Published diagnostics followed live actuator mode");
  maximumError=std::max(maximumError,std::abs(driven.velocity-before-h*.004/Fixture::inertia));
  check(std::abs(driven.effort-.004)<1e-12,"Effort mode retained an old servo law");
  f.command(false,0);before=driven.velocity;f.step();auto coast=f.state();
  check(f.boundedRows()==0,"Coasting retained a bounded-servo row");
  maximumError=std::max(maximumError,std::abs(coast.velocity-before));
  check(std::abs(coast.effort)<1e-12,"Zero effort retained an old servo law");
  f.command(true);for (int i=0;i<64;i++) servoStep();
  const bool passed=rested && std::abs(f.state().velocity)<1e-8 && maximumError<1e-9 && maximumEffort<=.012+1e-12;
  std::printf("{\"integrator\":%u,\"jacobian\":%u,\"noslip\":%u,\"dt\":%.17g,\"maximumVelocityError\":%.17g,\"maximumReportedEffort\":%.17g,\"rested\":%s,\"passed\":%s}\n",
      integrator,jacobian,noslip,h,maximumError,maximumEffort,rested ? "true" : "false",passed ? "true" : "false");
  return passed;
}
// Pinned-engine motor inertia check, independent of the optional bounded solver.
bool armatureTrial(double armature,double h) {
  Fixture f(h,NKSIM_INTEGRATOR_EULER,NKSIM_JACOBIAN_AUTO,8,armature);
  f.command(true);
  double peak=0,effort=0;
  for (int i=0;i<1000;i++) {
    f.step();auto s=f.state();
    check(std::isfinite(s.velocity),"Nonfinite braking feedback");
    peak=std::max(peak,std::abs(s.velocity));effort=std::max(effort,std::abs(s.effort));
  }
  const auto last=f.state();
  const bool rested=std::abs(last.velocity)<.01;
  std::printf("armature=%.9g dt=%.6g peakSpeed=%.9g finalSpeed=%.9g peakEffort=%.9g rested=%s\n",
      armature,h,peak,last.velocity,effort,rested ? "true" : "false");
  return rested;
}

}
int main(int argc,char** argv) {
  try {
    if (argc==2 && std::strcmp(argv[1],"--armature-check")==0) {
      // RE25 reference rotor 10.5 g cm^2, assumed 20:1 reduction: J*n^2.
      // This is an engineering assumption, not a calibrated screwdriver.
      for (double h:{.001,.0001}) {armatureTrial(0,h);armatureTrial(.00042,h);}
      return 0; // Diagnostic: reports both outcomes; neither gates cabinet assembly.
    }
    if (argc!=1) throw std::runtime_error("Usage: native-servo [--armature-check]");
    bool passed=true;
    for (unsigned integrator:{NKSIM_INTEGRATOR_EULER,NKSIM_INTEGRATOR_IMPLICIT_FAST})
      for (unsigned jacobian:{NKSIM_JACOBIAN_AUTO,NKSIM_JACOBIAN_DENSE,NKSIM_JACOBIAN_SPARSE})
        for (unsigned noslip:{0,1,8}) for (double h:{.0001,.000025}) passed=trial(h,integrator,jacobian,noslip) && passed;
    return passed ? 0 : 1;
  } catch (const std::exception& e) {std::fprintf(stderr,"Native servo diagnostic: %s\n",e.what());return 1;}
}
