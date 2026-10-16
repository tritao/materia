// Inverse dynamics must derive actuator clamp state from the supplied state,
// even when no forward actuation cache has ever been populated.
#include <mujoco/mujoco.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <memory>
#include <sstream>
#include <stdexcept>

namespace {
bool trial(const char* integrator,const char* solver,const char* jacobian,int noslip,int state) {
  std::ostringstream xml;
  xml << "<mujoco><option gravity='0 0 0' timestep='.0001' integrator='" << integrator
      << "' solver='" << solver << "' jacobian='" << jacobian
      << "' iterations='200' tolerance='1e-14' noslip_iterations='" << noslip << "' noslip_tolerance='1e-14'/>"
      << "<worldbody><body><joint name='parent' type='hinge' axis='0 0 1'/>"
      << "<inertial pos='0 0 0' mass='.001' diaginertia='4e-6 4e-6 4e-6'/><body>"
      << "<joint name='relative' type='hinge' axis='0 0 1'/><inertial pos='0 0 0' mass='.001' "
      << "diaginertia='8.636477520317598e-7 8.636477520317598e-7 8.636477520317598e-7'/></body></body></worldbody>"
      << "<actuator><general joint='relative' gainprm='.2' biastype='affine' biasprm='0 0 -.2' forcelimited='true' forcerange='-.012 .012'/>"
      << "<general joint='parent' gainprm='1' biastype='affine' biasprm='0 -.1 -.05' forcelimited='true' forcerange='-.0005 .0005'/>"
      << "</actuator></mujoco>";
  char error[2048]{};
  std::unique_ptr<mjSpec,decltype(&mj_deleteSpec)> spec(mj_parseXMLString(xml.str().c_str(),nullptr,error,sizeof(error)),mj_deleteSpec);
  if (!spec) throw std::runtime_error(error);
  std::unique_ptr<mjModel,decltype(&mj_deleteModel)> model(mj_compile(spec.get(),nullptr),mj_deleteModel);
  if (!model) throw std::runtime_error(mjs_getError(spec.get()));
  auto m=model.get();
  std::unique_ptr<mjData,decltype(&mj_deleteData)> forward(mj_makeData(m),mj_deleteData),primed(mj_makeData(m),mj_deleteData),fresh(mj_makeData(m),mj_deleteData);
  if (!forward || !primed || !fresh) throw std::runtime_error("Inverse fixture allocation failed");
  auto d=forward.get();
  d->qpos[0]=.01;d->qpos[1]=.02;d->qvel[0]=.1;d->qvel[1]=.6864514779427751;
  d->ctrl[0]=.03;d->ctrl[1]=state==0 ? 0 : state==1 ? .006 : .03;
  d->qfrc_applied[0]=.001;d->qfrc_applied[1]=.002;
  mj_forward(m,d);
  if (d->nf!=1) throw std::runtime_error("Inverse fixture must have exactly one bounded servo row");
  const double parentForce=d->actuator_force[1];
  if ((state==1 && std::abs(parentForce)>1e-12) || (state!=1 && std::abs(parentForce)<.0004999))
    throw std::runtime_error("Inverse fixture did not exercise its intended actuator clamp state");
  mj_copyData(primed.get(),m,d);
  mju_copy(fresh->qpos,d->qpos,m->nq);mju_copy(fresh->qvel,d->qvel,m->nv);
  mju_copy(fresh->ctrl,d->ctrl,m->nu);mju_copy(fresh->qacc,d->qacc,m->nv);
  mju_copy(fresh->qfrc_applied,d->qfrc_applied,m->nv);
  mj_inverse(m,primed.get());mj_inverse(m,fresh.get());
  double primedError=0,freshError=0;
  for (int k=0;k<m->nv;k++) {
    const double expected=d->qfrc_applied[k]+d->qfrc_actuator[k];
    primedError=std::max(primedError,std::abs(primed->qfrc_inverse[k]-expected));
    freshError=std::max(freshError,std::abs(fresh->qfrc_inverse[k]-expected));
  }
  for (auto data:{d,primed.get(),fresh.get()}) for (int i=0;i<mjNWARNING;i++)
    if (data->warning[i].number) throw std::runtime_error("Inverse fixture engine warning");
  bool passed=std::isfinite(primedError) && std::isfinite(freshError) && primedError<1e-10 && freshError<1e-10;
  std::printf("{\"integrator\":\"%s\",\"solver\":\"%s\",\"jacobian\":\"%s\",\"noslip\":%d,\"parentForceState\":\"%s\",\"primedError\":%.17g,\"freshError\":%.17g,\"passed\":%s}\n",
      integrator,solver,jacobian,noslip,state==0 ? "negative-clamped" : state==1 ? "unclamped" : "positive-clamped",primedError,freshError,passed ? "true" : "false");
  return passed;
}
}
int main() {
  try {
    bool passed=true;
    for (const char* integrator:{"Euler","implicitfast","discrete"})
      for (const char* solver:{"Newton","CG","PGS"}) for (const char* jacobian:{"dense","sparse"})
        for (int noslip:{0,1,8}) for (int state:{0,1,2}) passed=trial(integrator,solver,jacobian,noslip,state) && passed;
    return passed ? 0 : 1;
  } catch (const std::exception& error) {std::fprintf(stderr,"Fresh inverse diagnostic: %s\n",error.what());return 1;}
}
