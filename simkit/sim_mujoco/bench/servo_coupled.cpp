// Independent two-rotor backward-Euler check for the experimental bounded servo.
#include <mujoco/mujoco.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <memory>
#include <sstream>
#include <stdexcept>

namespace {
void check(bool ok, const char* message) { if (!ok) throw std::runtime_error(message); }
void trial(const char* integrator, const char* solver, const char* jacobian,
           int noslip, bool islands, double dt) {
  constexpr double parent=4e-6, child=8.636477520317598e-7, damping=.2, limit=.012;
  std::ostringstream xml;
  xml.precision(17);
  xml << "<mujoco><option gravity='0 0 0' timestep='" << dt << "' integrator='" << integrator
      << "' solver='" << solver << "' jacobian='" << jacobian
      << "' iterations='200' tolerance='1e-14' noslip_iterations='" << noslip
      << "' noslip_tolerance='1e-14'/><worldbody><body>"
      << "<joint type='hinge' axis='0 0 1'/><inertial pos='0 0 0' mass='.001' diaginertia='"
      << parent << " " << parent << " " << parent << "'/><body>"
      << "<joint name='relative' type='hinge' axis='0 0 1'/><inertial pos='0 0 0' mass='.001' diaginertia='"
      << child << " " << child << " " << child << "'/></body></body></worldbody>"
      << "<actuator><general joint='relative' gainprm='0' biastype='affine' biasprm='0 0 -.2' "
      << "forcelimited='true' forcerange='-.012 .012'/></actuator></mujoco>";
  char error[2048]{};
  std::unique_ptr<mjSpec,decltype(&mj_deleteSpec)> spec(mj_parseXMLString(xml.str().c_str(),nullptr,error,sizeof(error)),mj_deleteSpec);
  if (!spec) throw std::runtime_error(error);
  std::unique_ptr<mjModel,decltype(&mj_deleteModel)> model(mj_compile(spec.get(),nullptr),mj_deleteModel);
  if (!model) throw std::runtime_error(mjs_getError(spec.get()));
  if (!islands) model->opt.disableflags |= mjDSBL_ISLAND;
  std::unique_ptr<mjData,decltype(&mj_deleteData)> data(mj_makeData(model.get()),mj_deleteData);
  check(data && model->nv==2,"Two-rotor fixture allocation or shape failed");
  data->qvel[0]=.1; data->qvel[1]=.6864514779427751;
  auto energy=[](double a,double b) {return .5*parent*a*a+.5*child*(a+b)*(a+b);};
  const double momentum=(parent+child)*data->qvel[0]+child*data->qvel[1];
  double maximumVelocityError=0, maximumForceError=0, previousEnergy=energy(data->qvel[0],data->qvel[1]);
  for (int step=0;step<1000;step++) {
    const double a=data->qvel[0], b=data->qvel[1];
    const double force=std::clamp(-damping*b/(1+dt*damping*(1/parent+1/child)),-limit,limit);
    const double expectedA=a-dt*force/parent, expectedB=b+dt*force*(1/parent+1/child);
    mj_step(model.get(),data.get());
    for (int i=0;i<mjNWARNING;i++) check(!data->warning[i].number,"Two-rotor engine warning");
    check(data->ncon==0 && data->ne==0 && data->nl==0,"Unexpected external constraint");
    const double velocityError=std::max(std::abs(data->qvel[0]-expectedA),std::abs(data->qvel[1]-expectedB));
    const double forceError=std::abs(data->actuator_force[0]-force);
    maximumVelocityError=std::max(maximumVelocityError,velocityError);
    maximumForceError=std::max(maximumForceError,forceError);
    check(std::isfinite(velocityError) && velocityError<1e-9,"Coupled velocity differs from independent backward-Euler solution");
    check(forceError<1e-10 && std::abs(data->actuator_force[0])<=limit+1e-12,"Coupled force or bound mismatch");
    check(std::abs(data->qfrc_actuator[0])<1e-12 && std::abs(data->qfrc_actuator[1]-force)<1e-10,
          "Actuator generalized force accounting mismatch");
    check(std::abs(data->qfrc_constraint[0])+std::abs(data->qfrc_constraint[1])<1e-10,"Internal servo leaked into external constraint forces");
    check(std::abs((parent+child)*data->qvel[0]+child*data->qvel[1]-momentum)<1e-13,"Unforced angular momentum changed");
    const double currentEnergy=energy(data->qvel[0],data->qvel[1]);
    check(currentEnergy<=previousEnergy+1e-18,"Coupled braking gained kinetic energy");
    previousEnergy=currentEnergy;
  }
  check(std::abs(data->qvel[1])<1e-8,"Relative rotor failed to stop");
  std::printf("{\"integrator\":\"%s\",\"solver\":\"%s\",\"jacobian\":\"%s\",\"noslip\":%d,\"islands\":%s,\"dt\":%.17g,\"maximumVelocityError\":%.17g,\"maximumForceError\":%.17g,\"passed\":true}\n",
      integrator,solver,jacobian,noslip,islands ? "true" : "false",dt,maximumVelocityError,maximumForceError);
}

void loadedTrial(const char* integrator, const char* solver, const char* jacobian,
                 int noslip, bool islands) {
  std::ostringstream xml;
  xml << "<mujoco><compiler angle='radian'/><option gravity='0 0 0' timestep='.0001' integrator='" << integrator
      << "' solver='" << solver << "' jacobian='" << jacobian
      << "' iterations='200' tolerance='1e-14' noslip_iterations='" << noslip
      << "' noslip_tolerance='1e-14'/><worldbody><body>"
      << "<inertial pos='0 0 0' mass='.001' diaginertia='8.636477520317598e-7 8.636477520317598e-7 8.636477520317598e-7'/>"
      << "<joint name='rotor' type='hinge' axis='0 0 1' limited='true' range='-.001 .001' ref='0'/>"
      << "</body></worldbody><actuator><general joint='rotor' gainprm='.2' biastype='affine' biasprm='0 0 -.2' "
      << "forcelimited='true' forcerange='-.012 .012'/></actuator></mujoco>";
  char error[2048]{};
  std::unique_ptr<mjSpec,decltype(&mj_deleteSpec)> spec(mj_parseXMLString(xml.str().c_str(),nullptr,error,sizeof(error)),mj_deleteSpec);
  if (!spec) throw std::runtime_error(error);
  std::unique_ptr<mjModel,decltype(&mj_deleteModel)> model(mj_compile(spec.get(),nullptr),mj_deleteModel);
  if (!model) throw std::runtime_error(mjs_getError(spec.get()));
  if (!islands) model->opt.disableflags |= mjDSBL_ISLAND;
  std::unique_ptr<mjData,decltype(&mj_deleteData)> data(mj_makeData(model.get()),mj_deleteData);
  check(bool(data),"Loaded fixture allocation failed");
  bool loaded=false, saturated=false;
  double maximumForceError=0;
  for (int step=0;step<1500;step++) {
    data->ctrl[0]=step<1000 ? 10 : 0;
    mj_step(model.get(),data.get());
    for (int i=0;i<mjNWARNING;i++) check(!data->warning[i].number,"Loaded rotor engine warning");
    const double force=std::clamp(.2*(data->ctrl[0]-data->qvel[0]),-.012,.012);
    const double error=std::abs(force-data->actuator_force[0]);
    maximumForceError=std::max(maximumForceError,error);
    check(std::isfinite(error) && error<1e-8,"Loaded servo differs from bounded end-velocity constitutive law");
    check(std::abs(data->actuator_force[0])<=.012+1e-12,"Loaded actuator exceeded torque bound");
    loaded |= data->nl>0 && std::abs(data->qfrc_constraint[0])>1e-5;
    saturated |= std::abs(data->actuator_force[0])>.01199;
    check(std::abs(data->qacc[0]*model->body_inertia[5]-data->qfrc_actuator[0]-data->qfrc_constraint[0])<1e-8,
          "Loaded actuator and external forces do not reproduce applied acceleration");
  }
  check(loaded && saturated,"Loaded fixture must exercise external constraint reaction and torque saturation");
  std::printf("{\"kind\":\"joint-limit\",\"integrator\":\"%s\",\"solver\":\"%s\",\"jacobian\":\"%s\",\"noslip\":%d,\"islands\":%s,\"maximumForceError\":%.17g,\"passed\":true}\n",
      integrator,solver,jacobian,noslip,islands ? "true" : "false",maximumForceError);
}
}
int main() {
  try {
    for (const char* integrator:{"Euler","implicitfast","discrete"})
      for (const char* solver:{"Newton","CG","PGS"})
        for (const char* jacobian:{"dense","sparse"})
          for (int noslip:{0,1,8}) for (bool islands:{false,true}) {
            for (double dt:{1e-4,2.5e-5}) trial(integrator,solver,jacobian,noslip,islands,dt);
            loadedTrial(integrator,solver,jacobian,noslip,islands);
          }
    return 0;
  } catch (const std::exception& error) {
    std::fprintf(stderr,"Coupled servo diagnostic: %s\n",error.what()); return 1;
  }
}
