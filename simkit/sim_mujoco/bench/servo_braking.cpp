// Isolate bounded viscous braking from contact, sockets and thread constraints.
// An unforced rotor must dissipate energy without reversing under -clip(D*w).
#include <mujoco/mujoco.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <memory>
#include <sstream>
#include <stdexcept>
#include <vector>

namespace {
double exact(double speed, double dt, double inertia, double damping, double limit) {
  const double threshold=limit/damping;
  const double saturated=std::max(0.0,(speed-threshold)*inertia/limit);
  return dt<=saturated ? speed-limit*dt/inertia
      : std::min(speed,threshold)*std::exp(-(dt-saturated)*damping/inertia);
}
void trial(const char* integrator,double inertia,double dt,double damping,double limit,bool oracle) {
  std::ostringstream xml;
  xml.precision(17);
  xml << "<mujoco><option gravity='0 0 0' integrator='" << integrator << "' timestep='" << dt
      << "'/><worldbody><body><inertial pos='0 0 0' mass='.001' diaginertia='" << inertia << " " << inertia << " " << inertia
      << "'/><joint name='rotor' type='hinge' axis='0 0 1'/></body></worldbody><actuator>"
      << "<general joint='rotor' gainprm='0' biastype='affine' biasprm='0 0 " << (oracle ? 0 : -damping)
      << "' forcelimited='true' forcerange='" << -limit << " " << limit << "'/></actuator></mujoco>";
  char error[2048]{};
  std::unique_ptr<mjSpec,decltype(&mj_deleteSpec)> spec(mj_parseXMLString(xml.str().c_str(),nullptr,error,sizeof(error)),mj_deleteSpec);
  if (!spec) throw std::runtime_error(error);
  std::unique_ptr<mjModel,decltype(&mj_deleteModel)> model(mj_compile(spec.get(),nullptr),mj_deleteModel);
  if (!model) throw std::runtime_error(mjs_getError(spec.get()));
  if (model->nv!=1 || model->nactuator!=1) throw std::runtime_error("Expected one rotor and actuator");
  std::unique_ptr<mjData,decltype(&mj_deleteData)> data(mj_makeData(model.get()),mj_deleteData);
  if (!data) throw std::runtime_error("Servo fixture allocation failed");
  data->qvel[0]=0.6864514779427751;
  const double initial=data->qvel[0];
  double previous=initial,peak=initial,minimum=initial,peakEffort=0,analytical=initial;
  int energyIncreases=0,reversals=0;
  for (int step=0;step<std::lround(2.0/dt);++step) {
    if (oracle) {
      // Exact backward-Euler solution of I*(w_next-w)/h = -clip(D*w_next).
      // This oracle knows the isolated scalar inertia. It is not a general
      // actuator fix: coupled robots/contacts require a coupled implicit solve.
      const double predicted=data->qvel[0]/(1+dt*damping/inertia);
      model->actuator_biasprm[0]=std::clamp(-damping*predicted,-limit,limit);
    }
    mj_step(model.get(),data.get());
    // The experimental engine can represent the motor as an internal bounded
    // force row; it must reclassify that force into actuator accounting.
    if (data->ncon || data->ne || data->nl || data->nefc!=data->nf || std::abs(data->qfrc_constraint[0])>1e-10)
      throw std::runtime_error("Rotor probe must have no external constraint forces");
    if (!std::isfinite(data->qvel[0])) throw std::runtime_error("Nonfinite rotor speed");
    for (int i=0;i<mjNWARNING;++i) if (data->warning[i].number) throw std::runtime_error("Rotor simulation warning");
    const double speed=data->qvel[0];
    if (speed*speed>previous*previous+1e-20) ++energyIncreases;
    if (speed*previous<0 && std::abs(speed)>1e-12) ++reversals;
    peak=std::max(peak,std::abs(speed));minimum=std::min(minimum,speed);
    peakEffort=std::max(peakEffort,std::abs(data->qfrc_actuator[0]));
    analytical=exact(analytical,dt,inertia,damping,limit);previous=speed;
  }
  const bool dissipative=energyIncreases==0 && reversals==0 && peak<=initial+1e-12;
  if (peakEffort>limit+1e-12) throw std::runtime_error("Rotor actuator exceeded its force limit");
  if (oracle && (!dissipative || std::abs(data->qvel[0])>0.01))
    throw std::runtime_error("Scalar implicit braking oracle failed energy/rest checks");
  std::printf("{\"integrator\":\"%s\",\"control\":\"%s\",\"inertia\":%.17g,\"dt\":%.17g,\"damping\":%.17g,\"limit\":%.17g,"
              "\"initialSpeed\":%.17g,\"finalSpeed\":%.17g,\"exactFinalSpeed\":%.17g,\"peakSpeed\":%.17g,"
              "\"minimumSpeed\":%.17g,\"peakEffort\":%.17g,\"energyIncreases\":%d,\"reversals\":%d,"
              "\"dissipative\":%s,\"rested\":%s}\n",
              integrator,oracle ? "scalar-backward-euler-oracle" : "affine-saturated",inertia,dt,damping,limit,initial,data->qvel[0],analytical,peak,minimum,peakEffort,
              energyIncreases,reversals,dissipative ? "true" : "false",std::abs(data->qvel[0])<=0.01 ? "true" : "false");
}
}
int main(int argc,char** argv) {
  try {
    std::vector<double> inertias={1e-8,1e-7,1e-6,6e-5};
    if (argc==2) {
      char* end=nullptr;const double extra=std::strtod(argv[1],&end);
      if (end==argv[1] || *end || !std::isfinite(extra) || extra<=0)
        throw std::runtime_error("Additional inertia must be finite and positive");
      inertias.push_back(extra);
    } else if (argc!=1) throw std::runtime_error("Usage: servo_braking_probe [ADDITIONAL_INERTIA_KG_M2]");
    for (const char* integrator:{"Euler","implicitfast","discrete"})
      for (double inertia:inertias)
        for (double dt:{1e-4,2.5e-5}) for (bool oracle:{false,true}) trial(integrator,inertia,dt,0.2,0.012,oracle);
    return 0;
  } catch (const std::exception& error) {std::fprintf(stderr,"Servo braking probe: %s\n",error.what());return 1;}
}
