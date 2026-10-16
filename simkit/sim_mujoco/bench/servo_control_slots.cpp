// A preceding PID owns several inputs: use the scalar servo's actual control
// block. A preceding SO3 also owns several outputs and must retain fallback.
#include <mujoco/mujoco.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <memory>
#include <sstream>
#include <stdexcept>

namespace {
bool trial(const char* integrator,const char* solver,const char* jacobian,int noslip,bool clamp,double input,bool multiOutput) {
  std::ostringstream xml;
  xml << "<mujoco><option gravity='0 0 0' timestep='.0001' integrator='" << integrator
      << "' solver='" << solver << "' jacobian='" << jacobian << "' iterations='200' tolerance='1e-14' noslip_iterations='" << noslip
      << "' noslip_tolerance='1e-14'/><worldbody><body><joint name='ball' type='ball'/>"
      << "<inertial pos='0 0 0' mass='.001' diaginertia='.0001 .0001 .0001'/></body><body>"
      << "<joint name='rotor' type='hinge' axis='0 0 1'/><inertial pos='0 0 0' mass='.001' "
      << "diaginertia='8.636477520317598e-7 8.636477520317598e-7 8.636477520317598e-7'/></body></worldbody><actuator>";
  if (multiOutput) xml << "<general joint='ball' gaintype='so3' biastype='so3' gainprm='1' biasprm='0 -1 -1' ctrllimited='true' ctrlrange='-.01 .01'/>";
  else xml << "<pid joint='ball' gear='0 0 1' kp='1' kv='1' input='pos vel ff' ctrllimited='true' ctrlrange='-.01 .01'/>";
  xml << "<general joint='rotor' gainprm='.2' biastype='affine' biasprm='0 0 -.2' ctrllimited='true' ctrlrange='-.1 .1' forcelimited='true' forcerange='-.012 .012'/>"
      << "</actuator></mujoco>";
  char error[2048]{};
  std::unique_ptr<mjSpec,decltype(&mj_deleteSpec)> spec(mj_parseXMLString(xml.str().c_str(),nullptr,error,sizeof(error)),mj_deleteSpec);
  if (!spec) throw std::runtime_error(error);
  std::unique_ptr<mjModel,decltype(&mj_deleteModel)> model(mj_compile(spec.get(),nullptr),mj_deleteModel);
  if (!model) throw std::runtime_error(mjs_getError(spec.get()));
  auto m=model.get();
  const int control=m->actuator_ctrladr[1],output=m->actuator_outadr[1];
  const int joint=mj_name2id(m,mjOBJ_JOINT,"rotor"),dof=m->jnt_dofadr[joint];
  if (control<=1 || m->actuator_ctrlnum[1]!=1 || m->actuator_outnum[1]!=1)
    throw std::runtime_error("Control-slot fixture must offset the scalar input with an earlier multi-input actuator");
  if (!clamp) m->opt.disableflags|=mjDSBL_CLAMPCTRL;
  std::unique_ptr<mjData,decltype(&mj_deleteData)> data(mj_makeData(m),mj_deleteData);
  if (!data) throw std::runtime_error("Control-slot fixture allocation failed");
  data->qvel[dof]=.6864514779427751;data->ctrl[control]=input;
  constexpr double inertia=8.636477520317598e-7,h=.0001,D=.2;
  const double target=clamp ? std::clamp(input,-.1,.1) : input;
  // SO3 is explicitly outside this prototype's transmission subset. Require
  // its conservative fallback and the independently known saturated legacy
  // step, rather than claiming that it acquired a bounded-servo row.
  double force=std::clamp(D*(target-data->qvel[dof])/(multiOutput ? 1 : 1+h*D/inertia),-.012,.012);
  const double velocity=data->qvel[dof]+h*force/inertia;
  mj_step(m,data.get());
  for (int i=0;i<mjNWARNING;i++) if (data->warning[i].number) throw std::runtime_error("Control-slot fixture engine warning");
  const double velocityError=std::abs(data->qvel[dof]-velocity),forceError=std::abs(data->actuator_force[output]-force);
  const bool passed=data->nf==(multiOutput ? 0 : 1) && std::isfinite(velocityError) && velocityError<1e-9 && forceError<1e-10;
  std::printf("{\"integrator\":\"%s\",\"solver\":\"%s\",\"jacobian\":\"%s\",\"noslip\":%d,\"prefix\":\"%s\",\"boundedRow\":%s,\"clampControl\":%s,\"controlAddress\":%d,\"outputAddress\":%d,\"input\":%.17g,\"velocityError\":%.17g,\"forceError\":%.17g,\"passed\":%s}\n",
      integrator,solver,jacobian,noslip,multiOutput ? "SO3" : "PID",data->nf==1 ? "true" : "false",clamp ? "true" : "false",control,output,input,velocityError,forceError,passed ? "true" : "false");
  return passed;
}
}
int main() {
  try {
    bool passed=true;
    for (const char* integrator:{"Euler","implicitfast","discrete"})
      for (const char* solver:{"Newton","CG","PGS"}) for (const char* jacobian:{"dense","sparse"})
        for (int noslip:{0,1,8}) for (bool clamp:{false,true}) for (double input:{-.2,.03,.2}) for (bool multi:{false,true})
          passed=trial(integrator,solver,jacobian,noslip,clamp,input,multi) && passed;
    return passed ? 0 : 1;
  } catch (const std::exception& error) {std::fprintf(stderr,"Servo control-slot diagnostic: %s\n",error.what());return 1;}
}
