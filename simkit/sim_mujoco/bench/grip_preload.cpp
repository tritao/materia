#include "nativekit_scene.h"
#include "nativekit_sim.h"
#include "nativekit_sim_mujoco.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>

// Identification fixture, not executed assembly: two force-driven jaws start
// 10 um from a free workpiece. No body attachment, invented force feedback or
// outer force controller is used. Every result is measured through the public
// simulation API. The carrier masses are experimental inputs, not robot ratings.
namespace {
void check(int result, const char* operation) {
    if (result != 0) throw std::runtime_error(std::string(operation)+": "+std::to_string(result));
}
struct Owner {
    nkscene_scene scene = 0;
    nksim_world world = 0;
    ~Owner() {if (world) nksim_world_destroy(world); if (scene) nkscene_scene_destroy(scene);}
};
struct SnapshotOwner {
    nksim_snapshot value = 0;
    ~SnapshotOwner() {if (value) nksim_snapshot_destroy(value);}
};
nkscene_node_id node(nkscene_scene scene, double x, double y) {
    nkscene_transaction tx = 0; check(nkscene_transaction_begin(scene,&tx),"begin node");
    nkscene_node_id value{}; check(nkscene_tx_create_node(tx,&value),"node");
    nkscene_transform transform{};
    transform.matrix[0] = transform.matrix[5] = transform.matrix[10] = transform.matrix[15] = 1;
    transform.matrix[12] = static_cast<float>(x); transform.matrix[13] = static_cast<float>(y);
    check(nkscene_tx_set_transform(tx,value,&transform),"pose node");
    nkscene_change_set changes = 0; check(nkscene_transaction_commit_with_changes(tx,&changes),"commit node");
    nkscene_change_set_destroy(changes); return value;
}
nksim_body body(Owner& owner, double x, double y, double mass, std::array<double,3> half, double tc) {
    nksim_shape shape = 0;
    if (half[0] > 0) {
        check(nksim_shape_create_box(owner.world,half.data(),&shape),"box");
        nksim_surface surface{}; surface.struct_size = sizeof(surface);
        surface.friction_dimensions = 3; surface.friction[0] = 1.5;
        surface.contact_time_constant = tc; surface.contact_damping_ratio = 1;
        check(nksim_shape_set_surface(owner.world,shape,&surface),"surface");
    }
    nksim_body_desc desc{}; desc.struct_size = sizeof(desc); desc.node = node(owner.scene,x,y);
    desc.motion_type = mass > 0 ? NKSIM_MOTION_DYNAMIC : NKSIM_MOTION_STATIC;
    desc.mass = mass; desc.shape = shape; desc.collision_layer = desc.collision_mask = 1;
    if (mass > 0) {
        desc.has_inertial_properties = 1;
        for (int i = 0; i < 3; ++i)
            desc.inertia_tensor[4*i] = half[0] == 0 ? mass*0.001
                : mass*(half[(i+1)%3]*half[(i+1)%3]+half[(i+2)%3]*half[(i+2)%3])/3;
    }
    nksim_body result = 0; check(nksim_body_create(owner.world,&desc,&result),"body"); return result;
}
nksim_joint joint(Owner& owner, nksim_body parent, nksim_body child, int axis, double sign, double y, double limit) {
    nksim_joint_desc desc{}; desc.struct_size = sizeof(desc); desc.type = NKSIM_JOINT_PRISMATIC;
    desc.body_a = parent; desc.body_b = child; desc.axis_a[axis] = sign; desc.anchor_a[1] = y;
    desc.lower_limit = -0.01; desc.upper_limit = 0.01; desc.max_force = limit;
    nksim_joint result = 0; check(nksim_joint_create(owner.world,&desc,&result),"joint"); return result;
}
void target(nksim_world world, nksim_joint joint, unsigned mode, double value, double ceiling) {
    nksim_joint_target command{}; command.struct_size = sizeof(command); command.joint = joint;
    command.mode = mode; command.target = value; command.max_force = ceiling;
    check(nksim_world_set_joint_targets(world,&command,1),"target");
}
struct Sample {double force, carrierX, partX, partZ, peakPair, minimumJawPair;};
Sample sample(nksim_world world, nksim_body part, nksim_body wall, nksim_joint axis,nksim_body left,nksim_body right) {
    nksim_joint_state joint{}; joint.struct_size = sizeof(joint);
    check(nksim_joint_get_state(world,axis,&joint),"axis state");
    nksim_body_state pose{}; pose.struct_size = sizeof(pose);
    check(nksim_body_get_state(world,part,&pose),"part state");
    SnapshotOwner capture; check(nksim_world_snapshot(world,&capture.value),"snapshot");
    const auto snapshot = capture.value;
    std::map<nksim_body,double> pairs; double force = 0; uint64_t count = 0;
    check(nksim_snapshot_get_contact_count(snapshot,&count),"contact count");
    for (uint64_t i = 0; i < count; ++i) {
        nksim_contact contact{}; contact.struct_size = sizeof(contact);
        check(nksim_snapshot_get_contact(snapshot,i,&contact),"contact");
        if (!contact.active || (contact.body_a != part && contact.body_b != part)) continue;
        nksim_contact_wrench wrench{}; wrench.struct_size = sizeof(wrench);
        check(nksim_snapshot_get_contact_wrench(snapshot,i,&wrench),"wrench");
        if (!wrench.available) throw std::runtime_error("Missing measured contact wrench");
        const double sign = contact.body_b == part ? 1 : -1;
        const auto other = contact.body_b == part ? contact.body_a : contact.body_b;
        if (other == wall) force -= sign*wrench.force_on_b[0];
        double magnitude = 0;
        for (double f : wrench.force_on_b) magnitude += f*f;
        pairs[other] += std::sqrt(magnitude);
    }
    double peak = 0; for (const auto& pair : pairs) peak = std::max(peak,pair.second);
    for (double value : {force,joint.position,pose.position[0],pose.position[2],peak})
        if (!std::isfinite(value)) throw std::runtime_error("Nonfinite identification observation");
    return {force,joint.position,pose.position[0],pose.position[2],peak,std::min(pairs[left],pairs[right])};
}
void run(double mass, double tc, double ratio) {
    Owner owner; check(nkscene_scene_create(&owner.scene),"scene");
    nksim_world_desc desc{}; desc.struct_size = sizeof(desc); desc.scene = owner.scene;
    desc.fixed_timestep = 0.01; desc.physics_substeps = 40; desc.gravity[2] = -9.81;
    desc.integrator = NKSIM_INTEGRATOR_IMPLICIT_FAST; desc.friction_cone = NKSIM_FRICTION_CONE_ELLIPTIC;
    desc.solver_iterations = 100;
    check(nksim_mujoco_world_create(&desc,&owner.world),"world");
    check(nksim_world_configure_friction_impedance(owner.world,ratio),"friction impedance");
    check(nksim_world_begin_topology_update(owner.world),"begin fixture");
    const auto base = body(owner,0,0,0,{0,0,0},0);
    const auto carrier = body(owner,0,0,mass,{0,0,0},0);
    const auto left = body(owner,0,-0.03001,0.1,{0.02,0.005,0.04},tc);
    const auto right = body(owner,0,0.03001,0.1,{0.02,0.005,0.04},tc);
    const auto part = body(owner,0,0,0.1533,{0.0015,0.025,0.035},0.0005);
    // The stop fits between the fingers; neither jaw may push on it directly.
    const auto wall = body(owner,0.0068,0,0,{0.005,0.024,0.05},0.0005);
    const auto axis = joint(owner,base,carrier,0,1,0,100);
    const auto jawL = joint(owner,carrier,left,1,1,-0.03001,12);
    const auto jawR = joint(owner,carrier,right,1,-1,0.03001,12);
    check(nksim_world_end_topology_update(owner.world),"commit fixture");
    target(owner.world,axis,NKSIM_JOINT_TARGET_POSITION,0,100);
    target(owner.world,jawL,NKSIM_JOINT_TARGET_EFFORT,12,12);
    target(owner.world,jawR,NKSIM_JOINT_TARGET_EFFORT,12,12);
    constexpr double omega = 2*3.14159265358979323846*10;
    // Approximate 3 N preload from the documented 10 Hz native position loop.
    // This only chooses a fixed input; output force always comes from contacts.
    const double reference = 0.0003+3/((mass+0.2)*omega*omega);
    const int ramp = static_cast<int>(std::ceil(reference/0.00001));
    std::vector<Sample> held; double peak = 0; bool refused = false, graspLost = false;
    for (int tick = 0; tick < 100+ramp+200; ++tick) {
        if (tick >= 100 && tick < 100+ramp)
            target(owner.world,axis,NKSIM_JOINT_TARGET_POSITION,std::min(reference,(tick-99)*0.00001),100);
        nksim_step_result step{}; step.struct_size = sizeof(step);
        check(nksim_world_step(owner.world,&step),"step"); nkscene_change_set_destroy(step.scene_changes);
        const auto current = sample(owner.world,part,wall,axis,left,right);
        peak = std::max(peak,current.peakPair);
        if (current.peakPair > 60) {refused = true; break;}
        if (tick >= 100 && current.minimumJawPair < 1) {graspLost = true; refused = true; break;}
        if (tick >= 100+ramp+50) held.push_back(current);
    }
    double mean = 0, variance = 0, minimum = 0, maximum = 0, slip = 0, minimumJaw = 0, gap = 0, verticalSlip = 0;
    if (!held.empty()) {
        minimum = maximum = held.front().force;
        for (const auto& s : held) {mean += s.force; minimum = std::min(minimum,s.force); maximum = std::max(maximum,s.force);}
        mean /= held.size(); for (const auto& s : held) variance += (s.force-mean)*(s.force-mean);
        variance /= held.size();
        slip = (held.back().partX-held.back().carrierX)-(held.front().partX-held.front().carrierX);
        verticalSlip = held.back().partZ-held.front().partZ;
        minimumJaw = held.front().minimumJawPair;
        for (const auto& s : held) minimumJaw = std::min(minimumJaw,s.minimumJawPair);
        gap = static_cast<double>(static_cast<float>(0.0068))-0.005-0.0015-held.back().partX;
    }
    std::printf("{\"carrierMassKg\":%.9g,\"padTimeConstantSeconds\":%.9g,\"frictionImpedanceRatio\":%.9g,"
        "\"fixedReferenceM\":%.9g,\"refused\":%s,\"observations\":%zu,\"meanForceN\":%.9g,\"stdForceN\":%.9g,"
        "\"minimumForceN\":%.9g,\"maximumForceN\":%.9g,\"peakPairN\":%.9g,\"relativeSlipM\":%.9g,"
        "\"minimumJawPairN\":%.9g,\"finalGapM\":%.9g,\"graspLost\":%s,\"verticalSlipM\":%.9g,\"sampleSpanSeconds\":%.9g}\n",
        mass,tc,ratio,reference,refused ? "true" : "false",held.size(),mean,std::sqrt(variance),minimum,maximum,peak,slip,
        minimumJaw,gap,graspLost ? "true" : "false",verticalSlip,held.empty() ? 0.0 : (held.size()-1)*0.01);
}
}
int main() {
    try {
        for (double mass : {1.0,100.0}) for (double tc : {0.0005,0.005}) for (double ratio : {1.0,10.0,100.0}) run(mass,tc,ratio);
        return 0;
    } catch (const std::exception& error) {std::fprintf(stderr,"Grip identification: %s\n",error.what()); return 1;}
}
