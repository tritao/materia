// Verify public force/acceleration fields and staged execution independently.
#include <mujoco/mujoco.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <memory>
#include <sstream>
#include <stdexcept>

namespace {
void check(bool ok,const char* message) {if (!ok) throw std::runtime_error(message);}
void close(double a,double b,const char* message) {
  check(std::isfinite(a) && std::isfinite(b) && std::abs(a-b)<1e-8*(1+std::abs(b)),message);
}
template<class Data> void implicitField(Data* d,double expected) {
  // Keep the same oracle buildable against the pre-accounting prototype.
  if constexpr (requires(Data& value) {value.qfrc_actuator_implicit;}) {
    close(d->qfrc_actuator_implicit[0],0,"Unexpected parent implicit actuation");
    close(d->qfrc_actuator_implicit[1],expected,"Implicit actuator force field mismatch");
  }
}
void fields(const mjModel* m,mjData* d) {
  constexpr double parent=4e-6,child=8.636477520317598e-7;
  const double pa=d->efm_active ? m->opt.timestep*m->dof_damping[0] : 0;
  const double pb=d->efm_active ? m->opt.timestep*m->dof_damping[1] : 0;
  const double a=d->qacc_smooth[0],b=d->qacc_smooth[1];
  close((parent+child+pa)*a+child*b,d->qfrc_smooth[0],"Smooth force/acceleration baseline mismatch (parent)");
  close(child*a+(child+pb)*b,d->qfrc_smooth[1],"Smooth force/acceleration baseline mismatch (child)");
  close(d->qfrc_actuator[0],0,"Unexpected parent actuator force");
  close(d->qfrc_actuator[1],d->actuator_force[0]+(m->nout==2 ? d->actuator_force[1] : 0),"Actuator-space and joint-space force mismatch");
  // This fixture has no ordinary friction rows. A solver friction row therefore
  // identifies the experimental implicit servo, independently of enum values.
  const double implicit=d->nf ? d->actuator_force[0] : 0;
  implicitField(d,implicit);
  if (d->nf) {
    const double target=std::clamp(d->ctrl[0],-.1,.1);
    close(d->actuator_force[0],std::clamp(.2*(target-d->qvel[1]-m->opt.timestep*d->qacc[1]),-.012,.012),
          "Implicit force does not match the bounded end-velocity/control law");
  }
  close(d->qfrc_smooth[0],d->qfrc_applied[0]+d->qfrc_passive[0],"Unexpected parent smooth force");
  close(d->qfrc_smooth[1]+implicit,d->qfrc_applied[1]+d->qfrc_passive[1]+d->qfrc_actuator[1],"Implicit actuator was omitted or counted twice");
  close((parent+child+pa)*d->qacc[0]+child*d->qacc[1],d->qfrc_smooth[0]+d->qfrc_constraint[0],"Applied parent force balance mismatch");
  close(child*d->qacc[0]+(child+pb)*d->qacc[1],d->qfrc_smooth[1]+implicit+d->qfrc_constraint[1],"Applied child force balance mismatch");
  check(std::abs(d->actuator_force[0])<=.012+1e-12,"Servo force exceeded its bound");
  for (int r=0;r<d->nefc;r++) {
    double jq=0;
    if (mj_isSparse(m)) {
      for (int k=d->efc_J_rowadr[r];k<d->efc_J_rowadr[r]+d->efc_J_rownnz[r];k++) jq+=d->efc_J[k]*d->qacc_smooth[d->efc_J_colind[k]];
    } else for (int k=0;k<m->nv;k++) jq+=d->efc_J[r*m->nv+k]*d->qacc_smooth[k];
    close(d->efc_b[r],jq-d->efc_aref[r],"Constraint RHS disagrees with its public smooth baseline");
  }
  for (int i=0;i<mjNWARNING;i++) check(!d->warning[i].number,"Servo API fixture generated a warning");
}
void trial(const char* integrator,const char* solver,const char* jacobian,int noslip,bool explicitMotor,bool damped) {
  std::ostringstream xml;
  xml << "<mujoco><option gravity='0 0 0' timestep='.0001' integrator='" << integrator
      << "' solver='" << solver << "' jacobian='" << jacobian << "' iterations='200' tolerance='1e-14' noslip_iterations='" << noslip
      << "' noslip_tolerance='1e-14'/><worldbody><body><joint type='hinge' axis='0 0 1' damping='" << (damped ? .01 : 0) << "'/>"
      << "<inertial pos='0 0 0' mass='.001' diaginertia='4e-6 4e-6 4e-6'/><body>"
      << "<joint name='relative' type='hinge' axis='0 0 1' damping='" << (damped ? .005 : 0) << "'/><inertial pos='0 0 0' mass='.001' "
      << "diaginertia='8.636477520317598e-7 8.636477520317598e-7 8.636477520317598e-7'/></body></body></worldbody>"
      << "<actuator><general joint='relative' gainprm='.2' biastype='affine' biasprm='0 0 -.2' ctrllimited='true' ctrlrange='-.1 .1' forcelimited='true' forcerange='-.012 .012'/>";
  if (explicitMotor) xml << "<motor joint='relative'/>";
  xml << "</actuator></mujoco>";
  char error[2048]{};
  std::unique_ptr<mjSpec,decltype(&mj_deleteSpec)> spec(mj_parseXMLString(xml.str().c_str(),nullptr,error,sizeof(error)),mj_deleteSpec);
  if (!spec) throw std::runtime_error(error);
  std::unique_ptr<mjModel,decltype(&mj_deleteModel)> model(mj_compile(spec.get(),nullptr),mj_deleteModel);
  if (!model) throw std::runtime_error(mjs_getError(spec.get()));
  auto m=model.get();
  std::unique_ptr<mjData,decltype(&mj_deleteData)> primary(mj_makeData(m),mj_deleteData),staged(mj_makeData(m),mj_deleteData),split(mj_makeData(m),mj_deleteData);
  check(primary && staged && split,"Servo API data allocation failed");
  for (auto d:{primary.get(),staged.get(),split.get()}) {
    d->qvel[0]=.1;d->qvel[1]=.6864514779427751;
    d->qfrc_applied[0]=.001;d->qfrc_applied[1]=.002;d->ctrl[0]=.03;
  }
  mj_forward(m,primary.get());
  check(primary->nf==1,"API probe requires an eligible bounded servo row");
  // Exact control derivative for this fixed coupled inertia, in the
  // unsaturated region. qpos advances using end velocity for all three schemes.
  if (primary->nf) {
    constexpr double h=.0001,D=.2,Ip=4e-6,Ic=8.636477520317598e-7;
    const double aa=Ip+Ic+h*(damped ? .01 : 0),bb=Ic+h*(D+(damped ? .005 : 0));
    const double determinant=aa*bb-Ic*Ic;
    double A[16]{},B[8]{};
    mjd_transitionFD(m,primary.get(),1e-6,true,A,B,nullptr,nullptr);
    close(B[2*m->nu],-h*D*Ic/determinant,"Transition derivative has incorrect parent control sensitivity");
    close(B[3*m->nu],h*D*aa/determinant,"Transition derivative has incorrect child control sensitivity");
    close(B[0],h*B[2*m->nu],"Transition parent position derivative mismatch");
    close(B[m->nu],h*B[3*m->nu],"Transition child position derivative mismatch");
    if (explicitMotor) {
      close(B[2*m->nu+1],-h*Ic/determinant,"Explicit motor coupling derivative mismatch (parent)");
      close(B[3*m->nu+1],h*aa/determinant,"Explicit motor coupling derivative mismatch (child)");
    }
    close(A[2*4+3],Ic*(bb-Ic)/determinant,"Transition relative-velocity coupling derivative mismatch");
    close(A[3*4+3],Ic*(aa-Ic)/determinant,"Transition damping derivative mismatch");
    mj_copyData(primary.get(),m,split.get());
  }
  for (int step=0;step<20;step++) {
    auto d=primary.get(),s=staged.get(),p=split.get();
    mj_forward(m,d);fields(m,d);
    check(d->nf==1,"Bounded servo eligibility changed while executing controls");
    // Repeated constraint solves must neither accumulate actuator force nor
    // lose the original smooth baseline.
    const double qa=d->qacc[0],qb=d->qacc[1],force=d->actuator_force[0];
    mj_fwdConstraint(m,d);fields(m,d);
    close(d->qacc[0],qa,"Repeated constraint solve changed parent acceleration");
    close(d->qacc[1],qb,"Repeated constraint solve changed child acceleration");
    close(d->actuator_force[0],force,"Repeated constraint solve accumulated servo force");
    mj_copyData(s,m,d);mj_inverse(m,s);
    for (int k=0;k<2;k++) {
      close(s->qfrc_inverse[k],d->qfrc_applied[k]+d->qfrc_actuator[k],"Inverse dynamics omitted or counted implicit actuation twice");
      close(s->qfrc_constraint[k],d->qfrc_constraint[k],"Forward/inverse external constraint mismatch");
    }
    mj_compareFwdInv(m,d);fields(m,d);
    close(d->solver_fwdinv[0],0,"Forward/inverse constraint diagnostic mismatch");
    close(d->solver_fwdinv[1],0,"Forward/inverse force diagnostic mismatch");
    // Restore the staged input; inverse dynamics above was evaluated at the
    // same state and must not become its implicit source of force caches.
    mj_copyData(s,m,d);
    implicitField(s,d->nf ? d->actuator_force[0] : 0);
    if (model->opt.integrator!=mjINT_DISCRETE) {
      mj_fwdPosition(m,s);mj_fwdVelocity(m,s);mj_fwdActuation(m,s);mj_fwdAcceleration(m,s);mj_fwdConstraint(m,s);fields(m,s);
      for (int k=0;k<2;k++) close(s->qacc[k],d->qacc[k],"Public staged acceleration differs from full forward dynamics");
      close(s->actuator_force[0],d->actuator_force[0],"Public staged actuator force differs from full forward dynamics");
    }
    const double requested=(step%2 ? 1 : -1)*.001;
    const double requestedTarget=step%3==0 ? .2 : .03;
    d->ctrl[0]=requestedTarget;
    if (explicitMotor) d->ctrl[1]=requested;
    mj_step(m,d);mj_step1(m,p);
    // Public split stepping explicitly permits changing control after step1.
    if (explicitMotor) p->ctrl[1]=requested;
    p->ctrl[0]=requestedTarget;
    mj_step2(m,p);
    for (int k=0;k<2;k++) {close(d->qpos[k],p->qpos[k],"Split/full position mismatch");close(d->qvel[k],p->qvel[k],"Split/full velocity mismatch");}
    mj_copyData(s,m,d);
  }
  mj_resetData(m,staged.get());
  close(staged->qfrc_actuator[1],0,"Reset retained previous actuator force");
  implicitField(staged.get(),0);
  std::printf("{\"integrator\":\"%s\",\"solver\":\"%s\",\"jacobian\":\"%s\",\"noslip\":%d,\"explicitMotor\":%s,\"jointDamping\":%s,\"passed\":true}\n",integrator,solver,jacobian,noslip,explicitMotor ? "true" : "false",damped ? "true" : "false");
}
}
int main() {
  try {
    for (const char* integrator:{"Euler","implicitfast","discrete"})
      for (const char* solver:{"Newton","CG","PGS"}) for (const char* jacobian:{"dense","sparse"})
        for (int noslip:{0,1,8}) for (bool motor:{false,true}) for (bool damped:{false,true}) trial(integrator,solver,jacobian,noslip,motor,damped);
    return 0;
  } catch (const std::exception& error) {std::fprintf(stderr,"Servo API diagnostic: %s\n",error.what());return 1;}
}
