#include "nativekit_scene.h"
#include "nativekit_sim.h"
#include "nativekit_sim_mujoco.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <limits>
#include <initializer_list>
#include <cstring>
#include <cstdlib>
#include <algorithm>
#include <thread>

namespace {
constexpr double pi=3.14159265358979323846;
bool exact_inertia=true;
unsigned no_slip_iterations=8;
unsigned jacobian=NKSIM_JACOBIAN_AUTO;
double contact_time_constant=0.001;
double lead_m=0.001;
double maximum_effort=0.02;
double tightening_effort=0;
double retention_seconds=0;
struct Fixture {
    nkscene_scene scene=0;
    nksim_world world=0;
    nksim_body screw=0,seat=0;
    nksim_joint motor=0,thread=0;
    double lead=0;
    double initial_z=0;
    explicit Fixture(double dt,double hand,bool physical=true):lead(hand*lead_m) {
        assert(nkscene_scene_create(&scene)==NKS_OK);
        nksim_world_desc d{};d.struct_size=sizeof(d);d.scene=scene;
        d.fixed_timestep=dt;d.physics_substeps=8;
        assert((physical ? nksim_mujoco_world_create(&d,&world) : nksim_world_create(&d,&world))==NKSIM_OK);
        if (physical) {
            assert(nksim_world_configure_exact_constraint_inertia(world,2)==NKSIM_ERROR_INVALID_ARGUMENT);
            assert(nksim_world_configure_exact_constraint_inertia(world,exact_inertia ? 1 : 0)==NKSIM_OK);
            assert(nksim_world_configure_noslip(world,no_slip_iterations,1e-12)==NKSIM_OK);
            assert(nksim_world_configure_jacobian(world,3)==NKSIM_ERROR_INVALID_ARGUMENT);
            assert(nksim_world_configure_jacobian(0,jacobian)==NKSIM_ERROR_INVALID_HANDLE);
            assert(nksim_world_configure_jacobian(world,jacobian)==NKSIM_OK);
        }
        const double half[]={0.02,0.02,0.002};nksim_shape plate=0,head=0;
        assert(nksim_shape_create_box(world,half,&plate)==NKSIM_OK);
        assert(nksim_shape_create_cylinder(world,0.005,0.002,&head)==NKSIM_OK);
        nksim_surface surface{};surface.struct_size=sizeof(surface);surface.friction_dimensions=1;
        surface.contact_time_constant=contact_time_constant;surface.contact_damping_ratio=1;
        assert(nksim_shape_set_surface(world,plate,&surface)==NKSIM_OK);
        assert(nksim_shape_set_surface(world,head,&surface)==NKSIM_OK);
        seat=body(-0.002,0,plate);
        const auto nut=body(-0.01,0),base=body(0.03,0),spindle=body(0.03,0.1);
        screw=body(0.00105,0.01,head);
        nksim_joint_desc j{};j.struct_size=sizeof(j);j.type=NKSIM_JOINT_REVOLUTE;
        j.body_a=base;j.body_b=spindle;j.axis_a[2]=-1;
        j.lower_limit=-20;j.upper_limit=20;j.max_force=maximum_effort;
        assert(nksim_joint_create(world,&j,&motor)==NKSIM_OK);
        j.type=NKSIM_JOINT_HELICAL;j.body_a=nut;j.body_b=screw;j.anchor_a[2]=0.01105;
        j.lead=lead;j.lead_stiffness=1e7;j.lead_damping_ratio=1;
        j.lead_armature=0.1*1e-6/std::pow(lead/(2*pi),2);
        j.friction_loss=0.001;j.max_force=-1;
        assert(nksim_joint_create(world,&j,&thread)==NKSIM_OK);
        couple();
        initial_z=pose().position[2];
    }
    ~Fixture(){nksim_world_destroy(world);nkscene_scene_destroy(scene);}
    void couple() {
        nksim_joint_coupling_desc socket{};socket.struct_size=sizeof(socket);
        socket.leader=motor;socket.follower=thread;socket.ratio=1;
        assert(nksim_joint_couple(world,&socket)==NKSIM_OK);
    }
    nksim_body body(double z,double mass,nksim_shape shape=0) {
        nkscene_transaction tx=0;assert(nkscene_transaction_begin(scene,&tx)==NKS_OK);
        nkscene_node_id node{};assert(nkscene_tx_create_node(tx,&node)==NKS_OK);
        nkscene_transform t{};t.matrix[0]=t.matrix[5]=t.matrix[10]=t.matrix[15]=1;
        t.matrix[14]=static_cast<float>(z);
        assert(nkscene_tx_set_transform(tx,node,&t)==NKS_OK);
        nkscene_change_set change=0;assert(nkscene_transaction_commit_with_changes(tx,&change)==NKS_OK);
        nkscene_change_set_destroy(change);
        nksim_body_desc d{};d.struct_size=sizeof(d);d.node=node;d.shape=shape;d.mass=mass;
        d.motion_type=mass>0 ? NKSIM_MOTION_DYNAMIC : NKSIM_MOTION_STATIC;
        d.collision_layer=d.collision_mask=1;
        if (mass>0) {d.has_inertial_properties=1;d.inertia_tensor[0]=d.inertia_tensor[4]=d.inertia_tensor[8]=1e-6;}
        nksim_body b=0;assert(nksim_body_create(world,&d,&b)==NKSIM_OK);return b;
    }
    void step(int ticks) {
        for (int i=0;i<ticks;++i) {
            nksim_step_result result{};result.struct_size=sizeof(result);
            assert(nksim_world_step(world,&result)==NKSIM_OK);nkscene_change_set_destroy(result.scene_changes);
        }
    }
    void drive(double speed) {
        nksim_joint_target target{};target.struct_size=sizeof(target);target.joint=motor;
        // Explicit 0.003 Nm/(rad/s) velocity-servo gain; a mass-normalized
        // free-motion controller need not develop its ceiling against friction.
        target.mode=speed==0 ? NKSIM_JOINT_TARGET_EFFORT : NKSIM_JOINT_TARGET_SERVO;
        target.velocity=speed;target.damping=speed==0 ? 0 : 0.003;target.max_force=speed*lead>0 ? tightening_effort : maximum_effort;
        assert(nksim_world_set_joint_targets(world,&target,1)==NKSIM_OK);
    }
    nksim_joint_state state(nksim_joint joint) {
        nksim_joint_state s{};s.struct_size=sizeof(s);assert(nksim_joint_get_state(world,joint,&s)==NKSIM_OK);return s;
    }
    nksim_body_state pose() {
        nksim_body_state s{};s.struct_size=sizeof(s);assert(nksim_body_get_state(world,screw,&s)==NKSIM_OK);return s;
    }
    double clamp() {
        nksim_contact contacts[64]{};uint32_t count=0;
        assert(nksim_world_get_contacts(world,contacts,64,&count)==NKSIM_OK && count<=64);
        double force=0;
        for (uint32_t i=0;i<count;++i) {
            auto &c=contacts[i];
            if ((c.body_a==screw && c.body_b==seat)||(c.body_b==screw && c.body_a==seat)) {
                assert(c.active && c.wrench_valid);
                force+=(c.body_a==screw ? 1 : -1)*c.force_on_body_a[2];
            }
        }
        return force;
    }
    double flank_load() {
        return 1e7*std::abs(lead/(2*pi)*state(thread).position-(initial_z-pose().position[2]));
    }
};

void run(double dt,double hand,bool loaded) {
    Fixture f(dt,hand);
    assert(nksim_joint_configure_helix_friction(f.world,f.motor,0.0003)==NKSIM_ERROR_INVALID_STATE);
    assert(nksim_joint_configure_helix_friction(f.world,0,0.0003)==NKSIM_ERROR_INVALID_HANDLE);
    assert(nksim_joint_configure_helix_friction(f.world,f.thread,-1)==NKSIM_ERROR_INVALID_ARGUMENT);
    assert(nksim_joint_configure_helix_friction(f.world,f.thread,std::numeric_limits<double>::quiet_NaN())==NKSIM_ERROR_INVALID_ARGUMENT);
    assert(nksim_joint_configure_helix_friction(f.world,f.thread,std::numeric_limits<double>::infinity())==NKSIM_ERROR_INVALID_ARGUMENT);
    std::thread foreign([&]{
        assert(nksim_joint_configure_helix_friction(f.world,f.thread,0.0003)==NKSIM_ERROR_WRONG_THREAD);
        assert(nksim_world_configure_exact_constraint_inertia(f.world,1)==NKSIM_ERROR_WRONG_THREAD);
        assert(nksim_world_configure_jacobian(f.world,jacobian)==NKSIM_ERROR_WRONG_THREAD);
        assert(nksim_joint_uncouple(f.world,f.motor,f.thread)==NKSIM_ERROR_WRONG_THREAD);
    });
    foreign.join();
    assert(nksim_joint_configure_helix_friction(f.world,f.thread,loaded ? 0.0003 : 0)==NKSIM_OK);
    f.drive(hand*8);f.step(800);
    assert(nksim_world_configure_exact_constraint_inertia(f.world,1)==NKSIM_ERROR_INVALID_STATE);
    assert(nksim_world_configure_jacobian(f.world,jacobian)==NKSIM_ERROR_INVALID_STATE);
    const auto driven=f.clamp(),angle=f.state(f.thread).position;
    std::printf("helix dt=%g hand=%g loaded=%d driven=%g N flank=%g N angle=%g drive=%g Nm\n",dt,hand,loaded,driven,f.flank_load(),angle,f.state(f.motor).effort);std::fflush(stdout);
    assert(driven>10 && driven<250);
    const int retention_ticks=std::max(800,static_cast<int>(std::ceil(retention_seconds/dt)));
    f.drive(0);f.step(retention_ticks);
    const auto retained=f.clamp();
    std::printf("  zero effort: clamp=%g N, flank=%g N, speed=%g rad/s, axial=%g m/s, drive=%g Nm\n",retained,f.flank_load(),f.state(f.thread).velocity,f.pose().linear_velocity[2],f.state(f.motor).effort);std::fflush(stdout);
    assert(std::abs(f.state(f.motor).effort)<1e-12);
    if (loaded) {
        assert(retained>0.75*driven && std::abs(f.state(f.thread).velocity)<0.01);
        assert(std::abs(f.pose().linear_velocity[2])<1e-6);
        assert(std::abs(retained-f.flank_load())<0.01*retained);
    }
    else assert(retained<0.25*driven);
    f.drive(-hand*8);f.step(400);
    assert(f.clamp()<1 && hand*(angle-f.state(f.thread).position)>0.1);
    f.drive(hand*8);f.step(800);
    const auto tightened=f.clamp();assert(tightened>10 && tightened<250);
    f.drive(0);f.step(200);
    const auto before=f.pose();
    const auto motor_before=f.state(f.motor),thread_before=f.state(f.thread);
    if (hand<0) assert(nksim_world_begin_topology_update(f.world)==NKSIM_OK);
    assert(nksim_joint_uncouple(f.world,f.motor,f.thread)==NKSIM_OK);
    if (hand<0) assert(nksim_world_end_topology_update(f.world)==NKSIM_OK);
    assert(nksim_joint_uncouple(f.world,f.motor,f.thread)==NKSIM_ERROR_INVALID_STATE);
    const auto after=f.pose();double orientation_dot=0;
    for (int axis=0;axis<3;++axis) assert(std::abs(after.position[axis]-before.position[axis])<1e-8);
    for (int axis=0;axis<4;++axis) orientation_dot+=after.rotation[axis]*before.rotation[axis];
    assert(std::abs(orientation_dot)>1-1e-10);
    assert(std::abs(f.state(f.motor).position-motor_before.position)<1e-8);
    assert(std::abs(f.state(f.thread).position-thread_before.position)<1e-8);
    f.step(retention_ticks);
    std::printf("  socket removed: clamp=%g N\n",f.clamp());std::fflush(stdout);
    if (loaded) assert(f.clamp()>0.75*tightened);
    else assert(f.clamp()<0.25*tightened);
    const auto installed_angle=f.state(f.thread).position,spindle_angle=f.state(f.motor).position;
    f.drive(hand*8);f.step(200);
    assert(hand*(f.state(f.motor).position-spindle_angle)>0.1);
    if (loaded) {
        assert(std::abs(f.state(f.thread).position-installed_angle)<0.01);
        assert(f.clamp()>0.75*tightened);
    }
    // Reset with the law still enabled; neither preload nor the last observed
    // clamp may survive as a hidden pose hold. Its configuration does survive.
    assert(nksim_world_reset(f.world)==NKSIM_OK);f.step(10);assert(f.clamp()<1);
    f.couple();f.drive(hand*8);f.step(800);
    const auto reloaded=f.clamp();assert(reloaded>10 && reloaded<250);
    f.drive(0);f.step(200);
    if (loaded) assert(f.clamp()>0.75*reloaded);
    assert(nksim_joint_configure_helix_friction(f.world,f.thread,0)==NKSIM_OK);
    f.step(800);assert(f.clamp()<0.25*reloaded);
}
}
int main(int argc,char** argv) {
    for (int i=1;i<argc;++i) {
        if (std::strncmp(argv[i],"--jacobian=",11)==0) {
            const char* mode=argv[i]+11;
            if (std::strcmp(mode,"auto")==0) jacobian=NKSIM_JACOBIAN_AUTO;
            else if (std::strcmp(mode,"dense")==0) jacobian=NKSIM_JACOBIAN_DENSE;
            else if (std::strcmp(mode,"sparse")==0) jacobian=NKSIM_JACOBIAN_SPARSE;
            else {std::fprintf(stderr,"Unknown Jacobian mode: %s\n",mode);return 2;}
            continue;
        }
        if (std::strcmp(argv[i],"--approximate")==0) {exact_inertia=false;continue;}
        const char* value=nullptr;enum {NoSlip,Contact,Lead,Effort,Tightening,Retention} option=NoSlip;
        if (std::strncmp(argv[i],"--noslip=",9)==0) value=argv[i]+9;
        else if (std::strncmp(argv[i],"--contact-time-constant=",24)==0) {value=argv[i]+24;option=Contact;}
        else if (std::strncmp(argv[i],"--lead-mm=",10)==0) {value=argv[i]+10;option=Lead;}
        else if (std::strncmp(argv[i],"--maximum-effort=",17)==0) {value=argv[i]+17;option=Effort;}
        else if (std::strncmp(argv[i],"--tightening-effort=",20)==0) {value=argv[i]+20;option=Tightening;}
        else if (std::strncmp(argv[i],"--retention-seconds=",20)==0) {value=argv[i]+20;option=Retention;}
        else {std::fprintf(stderr,"Unknown helix characterization option: %s\n",argv[i]);return 2;}
        char* end=nullptr;const double parsed=std::strtod(value,&end);
        if (end==value || *end || !std::isfinite(parsed) ||
            (option==NoSlip ? parsed<0 || parsed>64 || parsed!=std::floor(parsed) : parsed<=0)) {
            std::fprintf(stderr,"Invalid helix characterization value: %s\n",argv[i]);return 2;
        }
        if (option==NoSlip) no_slip_iterations=static_cast<unsigned>(parsed);
        else if (option==Contact) contact_time_constant=parsed;
        else if (option==Lead) lead_m=parsed/1000;
        else if (option==Effort) maximum_effort=parsed;
        else if (option==Tightening) tightening_effort=parsed;
        else retention_seconds=parsed;
    }
    if (tightening_effort==0) tightening_effort=maximum_effort;
    if (tightening_effort>maximum_effort || !(lead_m>0) || retention_seconds>3600) {
        std::fprintf(stderr,"Invalid effort, lead or retention horizon (maximum 3600 s)\n");return 2;
    }
    std::printf("Constraint inertia: %s; NoSlip %u; contact time constant %g s; lead %g m; tightening %g Nm; tool ceiling %g Nm\n",
        exact_inertia ? "exact" : "approximate",no_slip_iterations,contact_time_constant,lead_m,tightening_effort,maximum_effort);std::fflush(stdout);
    std::printf("Jacobian: %s\n",jacobian==NKSIM_JACOBIAN_DENSE ? "dense" : jacobian==NKSIM_JACOBIAN_SPARSE ? "sparse" : "auto");
    std::printf("Retention horizon: %g s (zero preserves the 800-tick default)\n",retention_seconds);std::fflush(stdout);
    {Fixture f(0.001,1,false);
        assert(nksim_joint_configure_helix_friction(f.world,f.thread,0.0003)==NKSIM_ERROR_UNSUPPORTED);
        assert(nksim_world_configure_exact_constraint_inertia(f.world,1)==NKSIM_ERROR_UNSUPPORTED);
        assert(nksim_world_configure_jacobian(f.world,jacobian)==NKSIM_ERROR_UNSUPPORTED);
        assert(nksim_joint_uncouple(f.world,f.motor,f.thread)==NKSIM_OK);
        assert(nksim_joint_uncouple(f.world,f.motor,f.thread)==NKSIM_ERROR_INVALID_STATE);
        assert(f.state(f.motor).position==0 && f.state(f.thread).position==0);
    }
    for (double dt : {0.001,0.002}) for (double hand : {1.0,-1.0}) for (bool loaded : {false,true}) run(dt,hand,loaded);
    std::puts("Helix friction: measured clamp, zero effort, socket removal, reversal and reset passed.");
}
