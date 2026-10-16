// Characterize consistency between the coupled servo solve and integration
// when other, independently implicit joint dampers share the mass matrix.
#include <mujoco/mujoco.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <memory>
#include <sstream>
#include <stdexcept>

namespace {
bool trial(const char* integrator,const char* solver,const char* jacobian,int noslip,double h,int source) {
  constexpr double Ip=4e-6,Ic=8.636477520317598e-7,Ba=.01,Bb=.005,D=.2,Fmax=.012;
  std::ostringstream xml;
  xml.precision(17);
  xml << "<mujoco><option gravity='0 0 0' timestep='" << h << "' integrator='" << integrator
      << "' solver='" << solver << "' jacobian='" << jacobian << "' iterations='200' tolerance='1e-14' noslip_iterations='" << noslip
      << "' noslip_tolerance='1e-14'/><worldbody><body><joint name='parent' type='hinge' axis='0 0 1' damping='" << (source==0 ? Ba : 0) << "'/>"
      << "<inertial pos='0 0 0' mass='.001' diaginertia='4e-6 4e-6 4e-6'/><body>"
      << "<joint name='relative' type='hinge' axis='0 0 1' damping='.005'/><inertial pos='0 0 0' mass='.001' "
      << "diaginertia='8.636477520317598e-7 8.636477520317598e-7 8.636477520317598e-7'/></body></body></worldbody>";
  if (source==2) xml << "<tendon><fixed damping='.01'><joint joint='parent' coef='1'/><joint joint='relative' coef='.5'/></fixed></tendon>";
  xml << "<actuator><general joint='relative' gainprm='0' biastype='affine' biasprm='0 0 -.2' forcelimited='true' forcerange='-.012 .012'/>";
  if (source==1) xml << "<general joint='parent' gainprm='0' biastype='affine' biasprm='0 0 -.01'/>";
  xml << "</actuator></mujoco>";
  char error[2048]{};
  std::unique_ptr<mjSpec,decltype(&mj_deleteSpec)> spec(mj_parseXMLString(xml.str().c_str(),nullptr,error,sizeof(error)),mj_deleteSpec);
  if (!spec) throw std::runtime_error(error);
  std::unique_ptr<mjModel,decltype(&mj_deleteModel)> model(mj_compile(spec.get(),nullptr),mj_deleteModel);
  if (!model) throw std::runtime_error(mjs_getError(spec.get()));
  std::unique_ptr<mjData,decltype(&mj_deleteData)> data(mj_makeData(model.get()),mj_deleteData);
  if (!data) throw std::runtime_error("Damped fixture allocation failed");
  data->qvel[0]=.1;data->qvel[1]=.6864514779427751;
  // Independent exact 2x2 backward-Euler solve, with an active-set bound.
  double rhsA=(Ip+Ic)*data->qvel[0]+Ic*data->qvel[1];
  double rhsB=Ic*(data->qvel[0]+data->qvel[1]);
  // Preserve each scheme's existing choice of implicit damping classes. Euler
  // takes only joint dampers implicitly; discrete+PGS excludes rank couplings.
  const bool explicitClass=source!=0 &&
      (model->opt.integrator==mjINT_EULER || (model->opt.integrator==mjINT_DISCRETE && model->opt.solver==mjSOL_PGS));
  const double ratio=source==2 ? .5 : 0;
  const double effectiveBa=explicitClass ? 0 : Ba;
  if (explicitClass) {
    const double effort=-Ba*(data->qvel[0]+ratio*data->qvel[1]);
    rhsA+=h*effort;rhsB+=h*ratio*effort;
  }
  const double aa=Ip+Ic+h*effectiveBa,ab=Ic+h*effectiveBa*ratio,bb=Ic+h*(Bb+effectiveBa*ratio*ratio);
  double denominator=aa*(bb+h*D)-ab*ab;
  double va=((bb+h*D)*rhsA-ab*rhsB)/denominator;
  double vb=(aa*rhsB-ab*rhsA)/denominator;
  double force=-D*vb;
  if (std::abs(force)>Fmax) {
    force=std::clamp(force,-Fmax,Fmax);denominator=aa*bb-ab*ab;
    va=(bb*rhsA-ab*(rhsB+h*force))/denominator;
    vb=(aa*(rhsB+h*force)-ab*rhsA)/denominator;
  }
  mj_step(model.get(),data.get());
  for (int i=0;i<mjNWARNING;i++) if (data->warning[i].number) throw std::runtime_error("Damped servo engine warning");
  const double velocityError=std::max(std::abs(va-data->qvel[0]),std::abs(vb-data->qvel[1]));
  const double forceError=std::abs(force-data->actuator_force[0]);
  const double lawError=std::abs(data->actuator_force[0]-std::clamp(-D*data->qvel[1],-Fmax,Fmax));
  const bool passed=std::isfinite(velocityError) && velocityError<1e-9 && forceError<1e-10 && lawError<1e-10;
  std::printf("{\"integrator\":\"%s\",\"solver\":\"%s\",\"jacobian\":\"%s\",\"noslip\":%d,\"dampingSource\":\"%s\",\"dt\":%.17g,\"velocityError\":%.17g,\"forceError\":%.17g,\"endVelocityLawError\":%.17g,\"passed\":%s}\n",
      integrator,solver,jacobian,noslip,source==0 ? "joint" : source==1 ? "parent-actuator" : "tendon",h,velocityError,forceError,lawError,passed ? "true" : "false");
  return passed;
}
}
int main() {
  try {
    bool passed=true;
    for (const char* integrator:{"Euler","implicitfast","discrete"})
      for (const char* solver:{"Newton","CG","PGS"}) for (const char* jacobian:{"dense","sparse"})
        for (int noslip:{0,1,8}) for (double h:{1e-4,2.5e-5}) for (int source:{0,1,2}) passed=trial(integrator,solver,jacobian,noslip,h,source) && passed;
    return passed ? 0 : 1;
  } catch (const std::exception& error) {std::fprintf(stderr,"Servo damping diagnostic: %s\n",error.what());return 1;}
}
