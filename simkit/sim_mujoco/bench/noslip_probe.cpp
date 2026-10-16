// Fixed-state NoSlip regression probe for comparing MuJoCo builds. No state
// integration: both binaries receive exactly the same qpos/qvel for every solve.
#include <mujoco/mujoco.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <memory>
#include <sstream>
#include <stdexcept>
#include <string>

namespace {
void values(const char* name,const mjtNum* data,int count) {
    std::printf(",\"%s\":[",name);
    for (int i=0;i<count;++i) {
        if (!std::isfinite(data[i])) throw std::runtime_error("Nonfinite NoSlip probe value");
        std::printf(i ? ",%.17g" : "%.17g",data[i]);
    }
    std::printf("]");
}
void run(const char* jacobian,const char* cone,const char* solver,const char* integrator,
         int noslip,bool exact,bool islands,int states) {
    std::ostringstream xml;
    xml << "<mujoco><option timestep='0.0001' gravity='0 0 -9.81' tolerance='1e-12' iterations='100' ls_iterations='50'"
        << " jacobian='" << jacobian << "' cone='" << cone << "' solver='" << solver
        << "' integrator='" << integrator << "' noslip_iterations='" << noslip << "' noslip_tolerance='1e-12'>"
        << "<flag warmstart='disable' diagexact='" << (exact ? "enable" : "disable")
        << "' island='" << (islands ? "enable" : "disable") << "'/></option>"
        << "<default><geom condim='6' friction='0.5 0.02 0.001' solref='0.001 1'/></default>"
        << "<worldbody><geom type='plane' size='2 2 0.1'/>";
    for (int body=0;body<2;++body)
        xml << "<body pos='" << (body ? 0.3 : -0.3) << " 0 0.0099'><joint name='free" << body
            << "' type='free' frictionloss='0.01'/><geom type='box' size='0.02 0.02 0.01' mass='0.2'/></body>";
    xml << "</worldbody></mujoco>";
    char error[2048]{};
    std::unique_ptr<mjSpec,decltype(&mj_deleteSpec)> spec(mj_parseXMLString(xml.str().c_str(),nullptr,error,sizeof(error)),mj_deleteSpec);
    if (!spec) throw std::runtime_error(error);
    std::unique_ptr<mjModel,decltype(&mj_deleteModel)> model(mj_compile(spec.get(),nullptr),mj_deleteModel);
    if (!model) throw std::runtime_error(mjs_getError(spec.get()));
    std::unique_ptr<mjData,decltype(&mj_deleteData)> data(mj_makeData(model.get()),mj_deleteData);
    if (!data) throw std::runtime_error("Probe data allocation failed");
    for (int sample=0;sample<states;++sample) {
        mj_resetData(model.get(),data.get());
        for (int body=0;body<2;++body) {
            const int q=model->jnt_qposadr[body],v=model->jnt_dofadr[body];
            const double angle=0.001*std::sin((sample+1)*0.7+body);
            data->qpos[q+2]=0.0099+0.00004*std::sin((sample+1)*0.3+body);
            data->qpos[q+3]=std::cos(angle/2);data->qpos[q+4]=std::sin(angle/2);
            data->qpos[q+5]=data->qpos[q+6]=0;
            for (int axis=0;axis<6;++axis)
                data->qvel[v+axis]=(axis<3 ? 0.1 : 3.0)*std::sin((sample+1)*0.37+(axis+1)*0.51+body);
        }
        mj_forward(model.get(),data.get());
        for (int i=0;i<mjNWARNING;++i) if (data->warning[i].number) throw std::runtime_error("NoSlip probe physics warning");
        if (!data->nefc || !data->ncon) throw std::runtime_error("NoSlip probe did not exercise contact constraints");
        std::printf("{\"jacobian\":\"%s\",\"cone\":\"%s\",\"solver\":\"%s\",\"integrator\":\"%s\",\"noslip\":%d,\"exact\":%s,\"islands\":%s,\"sample\":%d,\"nv\":%d,\"nefc\":%d,\"ncon\":%d,\"nisland\":%d,\"hasAR\":%s",
            jacobian,cone,solver,integrator,noslip,exact ? "true" : "false",islands ? "true" : "false",sample,
            model->nv,data->nefc,data->ncon,data->nisland,data->efc_AR ? "true" : "false");
        values("qpos",data->qpos,model->nq);values("qvel",data->qvel,model->nv);
        values("qacc",data->qacc,model->nv);values("constraintForce",data->qfrc_constraint,model->nv);
        values("rowForce",data->efc_force,data->nefc);std::printf("}\n");
    }
}
}
int main(int argc,char** argv) {
    try {
        int states=16;
        if (argc==2) {
            char* end=nullptr;const long parsed=std::strtol(argv[1],&end,10);
            if (end==argv[1] || *end || parsed<1 || parsed>256) throw std::runtime_error("State count must be 1..256");
            states=static_cast<int>(parsed);
        } else if (argc!=1) throw std::runtime_error("Usage: noslip_probe [STATE_COUNT]");
        for (const char* jacobian:{"dense","sparse"}) for (const char* cone:{"pyramidal","elliptic"})
            for (const char* solver:{"Newton","CG","PGS"}) for (const char* integrator:{"Euler","RK4","implicitfast","discrete"})
                for (int noslip:{0,1,8}) for (bool exact:{false,true}) for (bool islands:{false,true})
                    run(jacobian,cone,solver,integrator,noslip,exact,islands,states);
        return 0;
    } catch (const std::exception& error) {std::fprintf(stderr,"NoSlip fixed-state probe: %s\n",error.what());return 1;}
}
