// Experimental analytic SDF benchmark. This does not add a SimKit shape or
// change the cabinet's collision representation or acceptance criteria.
#include <mujoco/mujoco.h>
#include "../src/engine_errors.hpp"
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <memory>
#include <new>
#include <stdexcept>
#include <sstream>
#include <iomanip>
#include <string>
#include <vector>

namespace {
constexpr const char* kPlugin = "materia.bench.drilled_plate";
constexpr const char* kAttributes[] = {"half_width", "half_depth", "half_thickness", "bore_radius"};
constexpr std::array<mjtNum,4> kDefault = {0.01,0.006,0.0015,0.0017};

mjtNum geometry_scale = 1;
bool transformed = false;
bool legacy_ccd = false;
std::string partition_directory;
using Vector = std::array<mjtNum,3>;
Vector world_vector(Vector p) {
    if (!transformed) return p;
    constexpr mjtNum c = 0.7071067811865475244;
    return {c*(p[0]+p[2]),p[1],c*(-p[0]+p[2])};
}
Vector world_point(Vector p) {
    p = world_vector(p);
    if (transformed) {p[0] += 0.03; p[1] -= 0.04; p[2] += 0.05;}
    return p;
}
Vector local_point(Vector p) {
    if (!transformed) return p;
    p[0] -= 0.03; p[1] += 0.04; p[2] -= 0.05;
    constexpr mjtNum c = 0.7071067811865475244;
    return {c*(p[0]-p[2]),p[1],c*(p[0]+p[2])};
}

struct Plate {
    std::array<mjtNum,4> a = kDefault;

    // Exact distance for one centred through-bore strictly inside a box's XY
    // footprint. In the void above/below a rim, distance is Euclidean to the
    // rim; max(box,-cylinder) alone would underestimate that distance.
    mjtNum evaluate(const mjtNum p[3], mjtNum* gradient = nullptr) const {
        const mjtNum radial = std::hypot(p[0],p[1]);
        if (radial < a[3]) {
            const mjtNum dr = a[3]-radial, dz = std::max(std::abs(p[2])-a[2],mjtNum(0));
            const mjtNum distance = std::hypot(dr,dz);
            if (gradient) {
                gradient[0] = -dr/distance*(radial > 0 ? p[0]/radial : 1);
                gradient[1] = -dr/distance*(radial > 0 ? p[1]/radial : 0);
                gradient[2] = dz/distance*(p[2] < 0 ? -1 : 1);
            }
            return distance;
        }
        mjtNum q[3], outside[3], g[3]{};
        for (int i = 0; i < 3; ++i) {q[i] = std::abs(p[i])-a[i]; outside[i] = std::max(q[i],mjtNum(0));}
        const mjtNum length = std::sqrt(outside[0]*outside[0]+outside[1]*outside[1]+outside[2]*outside[2]);
        const mjtNum maximum = std::max({q[0],q[1],q[2]});
        const mjtNum box = length+std::min(maximum,mjtNum(0)), hole = a[3]-radial;
        if (gradient) {
            if (hole > box) {g[0] = -p[0]/radial; g[1] = -p[1]/radial;}
            else if (length > 0) for (int i = 0; i < 3; ++i) g[i] = outside[i]/length*(p[i] < 0 ? -1 : 1);
            else {
                const int axis = q[0] >= q[1] && q[0] >= q[2] ? 0 : q[1] >= q[2] ? 1 : 2;
                g[axis] = p[axis] < 0 ? -1 : 1;
            }
            std::copy_n(g,3,gradient);
        }
        return std::max(box,hole);
    }
};

mjtNum number(const char* text, mjtNum fallback) {
    if (!text || !*text) return fallback;
    char* end = nullptr;
    const double value = std::strtod(text,&end);
    if (end == text || *end || !std::isfinite(value) || value <= 0)
        throw std::runtime_error("Invalid analytic plate attribute");
    return value;
}

void register_plugin() {
    mjpPlugin plugin; mjp_defaultPlugin(&plugin);
    plugin.name = kPlugin; plugin.capabilityflags = mjPLUGIN_SDF;
    plugin.nattribute = 4; plugin.attributes = kAttributes;
    plugin.nstate = +[](const mjModel*,int) {return 0;};
    plugin.init = +[](const mjModel* m,mjData* d,int instance) {
        auto plate = std::unique_ptr<Plate>(new(std::nothrow) Plate);
        if (!plate) return -1;
        try {
            for (int i = 0; i < 4; ++i) plate->a[i] = number(mj_getPluginConfig(m,instance,kAttributes[i]),kDefault[i]);
            if (plate->a[3] >= std::min(plate->a[0],plate->a[1])) return -1;
        } catch (...) {return -1;}
        d->plugin_data[instance] = reinterpret_cast<uintptr_t>(plate.release());
        return 0;
    };
    plugin.destroy = +[](mjData* d,int instance) {delete reinterpret_cast<Plate*>(d->plugin_data[instance]); d->plugin_data[instance] = 0;};
    plugin.copy = +[](mjData* dest,const mjModel*,const mjData* src,int instance) {
        *reinterpret_cast<Plate*>(dest->plugin_data[instance]) = *reinterpret_cast<const Plate*>(src->plugin_data[instance]);
    };
    plugin.reset = +[](const mjModel*,mjtNum*,void*,int) {};
    plugin.compute = +[](const mjModel*,mjData*,int,int) {};
    plugin.sdf_distance = +[](const mjtNum p[3],const mjData* d,int instance) {
        return reinterpret_cast<const Plate*>(d->plugin_data[instance])->evaluate(p);
    };
    plugin.sdf_gradient = +[](mjtNum g[3],const mjtNum p[3],const mjData* d,int instance) {
        reinterpret_cast<const Plate*>(d->plugin_data[instance])->evaluate(p,g);
    };
    plugin.sdf_staticdistance = +[](const mjtNum p[3],const mjtNum* a) {
        Plate plate; std::copy_n(a,4,plate.a.begin()); return plate.evaluate(p);
    };
    plugin.sdf_attribute = +[](mjtNum* a,const char** names,const char** values) {
        for (int i = 0; i < 4; ++i) {
            a[i] = kDefault[i];
            for (int j = 0; j < 4; ++j) if (std::string(names[j]) == kAttributes[i]) a[i] = number(values[j],kDefault[i]);
        }
    };
    plugin.sdf_aabb = +[](mjtNum box[6],const mjtNum* a) {
        box[0] = box[1] = box[2] = 0; std::copy_n(a,3,box+3);
    };
    mjp_registerPlugin(&plugin);
}

void require(bool condition,const char* message) {if (!condition) throw std::runtime_error(message);}

void field_checks() {
    Plate plate;
    const mjtNum centre[3]{}; require(std::abs(plate.evaluate(centre)-0.0017) < 1e-12,"Bore centre must be empty");
    const mjtNum material[3] = {0.0019,0,0}; require(std::abs(plate.evaluate(material)+0.0002) < 1e-12,"Bore wall distance");
    const mjtNum rim[3] = {0.0015,0,0.0016};
    require(std::abs(plate.evaluate(rim)-std::hypot(0.0002,0.0001)) < 1e-12,"Euclidean distance around rim");
    for (const auto& p : std::array<std::array<mjtNum,3>,5>{{
            {0.002,0.0003,0}, {0.001,0.0002,0.002}, {0.011,0.007,0.002},
            {0.004,0.002,0.0016}, {0.0004,-0.0007,-0.0017}}}) {
        mjtNum gradient[3]; plate.evaluate(p.data(),gradient);
        for (int axis = 0; axis < 3; ++axis) {
            auto lo = p, hi = p; lo[axis] -= 1e-9; hi[axis] += 1e-9;
            const mjtNum difference = (plate.evaluate(hi.data())-plate.evaluate(lo.data()))/2e-9;
            require(std::abs(difference-gradient[axis]) < 1e-5,"Analytic gradient must agree with independent finite difference");
        }
    }
}

using Model = std::unique_ptr<mjModel,decltype(&mj_deleteModel)>;
using Data = std::unique_ptr<mjData,decltype(&mj_deleteData)>;

// Explicit test mass and consistent sphere inertia avoid compiler minimum-
// inertia rejection at smaller scales. Loaded fixtures use the authored scale.
Model model(int starts,int iterations,int representation = 0,const std::string& shape = "sphere",mjtNum probe_radius = 0.0005) {
    const bool primitive = representation == 1;
    const bool partition = representation == 2;
    std::ostringstream config; config << std::setprecision(17);
    for (int i = 0; i < 4; ++i) config << "<config key=\"" << kAttributes[i] << "\" value=\"" << kDefault[i]*geometry_scale << "\"/>";
    std::ostringstream radius; radius << std::setprecision(17) << probe_radius*geometry_scale;
    std::ostringstream size;
    size << std::setprecision(17);
    if (shape == "box") size << "0.0006 0.0008 0.0003";
    else if (shape == "cylinder" || shape == "capsule") size << radius.str() << " 0.0003";
    else {require(shape == "sphere","Unknown benchmark probe shape"); size << radius.str();}
    require(!partition || (!partition_directory.empty() && geometry_scale == 1),"Partition requires an exported fixture at unit scale");
    const std::string partition_asset = partition ? "<include file=\""+partition_directory+"/plate-assets.xml\"/>" : "";
    require(!primitive || geometry_scale == 1,"Primitive reference requires unit geometry scale");
    const std::string pose = transformed ? R"( pos="0.03 -0.04 0.05" quat="0.9238795325112867 0 0.3826834323650898 0")" : "";
    const std::string plate_geom = partition ? "<body"+pose+"><include file=\""+partition_directory+"/plate-geoms.xml\"/></body>" : primitive
        ? R"(<geom type="box" name="plate" size="0.01 0.006 0.0015")"+pose+"/>"
        : R"(<geom type="sdf" name="plate" mesh="plate")"+pose+R"(><plugin instance="plate"/></geom>)";
    const std::string xml = std::string(R"(<mujoco>
      <extension><plugin plugin="materia.bench.drilled_plate"><instance name="plate">)")+config.str()+R"(</instance></plugin></extension>
      <asset><mesh name="plate"><plugin instance="plate"/></mesh>)"+partition_asset+R"(</asset>
      <option gravity="0 0 0" sdf_initpoints=")"+std::to_string(starts)+"\" sdf_iterations=\""+std::to_string(iterations)+R"("/>
      <default><geom condim="1" margin="0" gap="0"/></default>
      <worldbody>
        )"+plate_geom+R"(
        <body name="gauge"><freejoint/><geom type=")"+shape+R"(" size=")"+size.str()+R"(" mass="0.001"/></body>
      </worldbody></mujoco>)";
    char error[2048]{};
    std::unique_ptr<mjSpec,decltype(&mj_deleteSpec)> spec(mj_parseXMLString(xml.c_str(),nullptr,error,sizeof(error)),mj_deleteSpec);
    if (!spec) throw std::runtime_error(error);
    Model result(mj_compile(spec.get(),nullptr),mj_deleteModel);
    if (!result) throw std::runtime_error(mjs_getError(spec.get()));
    if (legacy_ccd) result->opt.disableflags |= mjDSBL_NATIVECCD;
    return result;
}

struct Metrics {
    int queries = 0, missed = 0, false_contacts = 0, bad_normals = 0, peak_contacts = 0;
    int surface_deviations = 0;
    double maximum_normal_error_deg = 0, maximum_surface_deviation_deg = 0;
};

void query(const mjModel* m,mjData* d,Metrics& result,const std::array<mjtNum,3>& unscaled_point,
           bool expected,const std::array<mjtNum,3>& normal,bool bore_wall = false) {
    auto point = unscaled_point;
    for (auto& value : point) value *= geometry_scale;
    point = world_point(point);
    std::copy(point.begin(),point.end(),d->qpos); d->qpos[3] = 1;
    std::fill_n(d->qvel,m->nv,0); mj_forward(m,d);
    int count = 0;
    for (int i = 0; i < d->ncon; ++i) {
        const auto& c = d->contact[i];
        if (c.dist >= 0) continue;
        count++;
        // Geom ids may be reordered by type; orient the normal away from plate.
        const int plate = mj_name2id(m,mjOBJ_GEOM,"plate");
        const mjtNum sign = c.geom[0] == plate ? 1 : -1;
        // addPreContact shifts the stored position by half the penetration
        // along its inward normal. Recover the original gradient witness.
        std::array<mjtNum,3> witness;
        for (int axis = 0; axis < 3; ++axis)
            witness[axis] = c.pos[axis]+0.5*c.dist*sign*c.frame[axis];
        const auto local_witness = local_point(witness);
        auto oracle = normal;
        if (bore_wall) {
            // Curved-wall contacts need the normal at the contact location,
            // not the gauge centre line. This oracle comes from cylinder
            // geometry independently of the plugin's distance/gradient code.
            const mjtNum radius = std::hypot(local_witness[0],local_witness[1]);
            require(radius > 0,"Bore contact needs a nonzero radial location");
            oracle = {-local_witness[0]/radius,-local_witness[1]/radius,0};
        }
        oracle = world_vector(oracle);
        const mjtNum surface_dot = sign*(c.frame[0]*oracle[0]+c.frame[1]*oracle[1]+c.frame[2]*oracle[2]);
        if (expected) {
            result.maximum_surface_deviation_deg = std::max(result.maximum_surface_deviation_deg,
                std::acos(std::clamp(surface_dot,mjtNum(-1),mjtNum(1)))*180/3.14159265358979323846);
            if (surface_dot < 0.9961946980917455) result.surface_deviations++;
        }
        // MuJoCo defines this contact normal from the two SDFs' midsurface.
        // Independently differentiate the analytic cylinder/plane and sphere
        // at the witness. Plate-normal deviation is a separate measurement,
        // not an error in that documented construction.
        mjtNum sphere[3], interface[3];
        for (int axis = 0; axis < 3; ++axis) sphere[axis] = witness[axis]-point[axis];
        const mjtNum sphere_length = std::sqrt(sphere[0]*sphere[0]+sphere[1]*sphere[1]+sphere[2]*sphere[2]);
        require(sphere_length > 0,"Contact witness cannot be at the gauge centre");
        for (int axis = 0; axis < 3; ++axis) interface[axis] = oracle[axis]-sphere[axis]/sphere_length;
        const mjtNum interface_length = std::sqrt(interface[0]*interface[0]+interface[1]*interface[1]+interface[2]*interface[2]);
        require(interface_length > 0,"Contact interface normal must be defined");
        const mjtNum dot = sign*(c.frame[0]*interface[0]+c.frame[1]*interface[1]+c.frame[2]*interface[2])/interface_length;
        const double error_deg = std::acos(std::clamp(dot,mjtNum(-1),mjtNum(1)))*180/3.14159265358979323846;
        if (expected) result.maximum_normal_error_deg = std::max(result.maximum_normal_error_deg,error_deg);
        if (expected && error_deg > 0.001) {
            result.bad_normals++;
            std::fprintf(stderr,"SDF normal mismatch: centre=(%.9g,%.9g,%.9g) witness=(%.9g,%.9g,%.9g) normal=(%.6g,%.6g,%.6g) dot=%.6g distance=%.9g\n",
                point[0],point[1],point[2],c.pos[0],c.pos[1],c.pos[2],sign*c.frame[0],sign*c.frame[1],sign*c.frame[2],dot,c.dist);
        }
    }
    result.queries++; result.peak_contacts = std::max(result.peak_contacts,count);
    if (expected && count == 0) result.missed++;
    if (!expected && count != 0) result.false_contacts++;
    for (int i = 0; i < mjNWARNING; ++i) require(!d->warning[i].number,"SDF query produced a physics warning");
}

Metrics sweep(const mjModel* m,mjData* d,mjtNum overlap) {
    Metrics result;
    query(m,d,result,{0,0,0},false,{0,0,0});
    for (int i = 0; i < 36; ++i) {
        const mjtNum angle = i*2*3.14159265358979323846/36, x = std::cos(angle), y = std::sin(angle);
        query(m,d,result,{0.0011*x,0.0011*y,0},false,{0,0,0});
        query(m,d,result,{(0.0012+overlap)*x,(0.0012+overlap)*y,0},true,{-x,-y,0},true);
    }
    query(m,d,result,{0.004,0,0.0021},false,{0,0,0});
    query(m,d,result,{0.004,0,0.002-overlap},true,{0,0,1});
    query(m,d,result,{0.004,0,-0.002+overlap},true,{0,0,-1});
    query(m,d,result,{0.0106,0,0},false,{0,0,0});
    query(m,d,result,{0.0105-overlap,0,0},true,{1,0,0});
    return result;
}

// A separate physical test at the authored scale. Sphere mass/inertia agree;
// geometry and soft-contact defaults are identical for SDF and primitive tops.
// The curved wall has no primitive equivalent and is checked independently.
int loaded_sweep(bool extended = false) {
    require(geometry_scale == 1,"Loaded fixture requires unit geometry scale");
    int failures = 0;
    struct Fixture {std::string name,shape; int representation; bool wall = false, bridge = false; double y = 0;};
    std::vector<Fixture> fixtures;
    if (!extended) fixtures = {{"sdf-top","sphere",0},{"primitive-top","sphere",1},{"sdf-wall","sphere",0,true}};
    else {
        for (const std::string shape : {"box","cylinder","capsule"}) {
            fixtures.push_back({"sdf-"+shape,shape,0});
            fixtures.push_back({"primitive-"+shape,shape,1});
            if (!partition_directory.empty()) fixtures.push_back({"partition-"+shape,shape,2});
        }
        if (!partition_directory.empty()) fixtures.push_back({"partition-capsule-off-seam","capsule",2,false,false,0.0004});
        fixtures.push_back({"sdf-bridge","sphere",0,false,true});
        if (!partition_directory.empty()) fixtures.push_back({"partition-bridge","sphere",2,false,true});
    }
    for (int starts : {20,100}) for (const auto& fixture : fixtures) {
        const bool wall = fixture.wall, bridge = fixture.bridge;
        const double radius = bridge ? 0.002 : 0.0005;
        const double half_height = fixture.shape == "sphere" || fixture.shape == "capsule" ? radius : 0.0003;
        const double rest_height = bridge ? 0.0015+std::sqrt(radius*radius-0.0017*0.0017) : 0.0015+half_height;
        auto m = model(starts,10,fixture.representation,fixture.shape,radius);
        m->opt.timestep = 0.0005;
        for (int geom = 0; geom < m->ngeom; ++geom) m->geom_solref[2*geom] = 0.005;
        const auto gravity = world_vector(wall ? Vector{9.81,0,0} : Vector{0,0,-9.81});
        std::copy(gravity.begin(),gravity.end(),m->opt.gravity);
        const auto support_direction = world_vector(wall ? Vector{-1,0,0} : Vector{0,0,1});
        Data d(mj_makeData(m.get()),mj_deleteData);
        require(bool(d),"Loaded SDF allocation failed");
        const auto initial = world_point(wall ? Vector{0.00115,0,0} : Vector{bridge ? 0.0 : 0.004,fixture.y,rest_height+0.0001});
        std::copy(initial.begin(),initial.end(),d->qpos);
        const double half_angle = ((transformed ? 45.0 : 0.0)+(fixture.shape == "capsule" ? 90.0 : 0.0))*3.14159265358979323846/360;
        d->qpos[3] = std::cos(half_angle); d->qpos[5] = std::sin(half_angle);
        const int gauge = mj_name2id(m.get(),mjOBJ_BODY,"gauge");
        double force_sum = 0, maximum_speed = 0, maximum_penetration = 0;
        double peak_force = 0, maximum_lateral_drift = 0;
        int supported = 0, peak_contacts = 0;
        const auto start = std::chrono::steady_clock::now();
        for (int tick = 0; tick < 2000; ++tick) {
            mj_step(m.get(),d.get());
            for (int i = 0; i < mjNWARNING; ++i)
                require(!d->warning[i].number,"Loaded query produced a physics warning");
            for (int i = 0; i < m->nq; ++i) require(std::isfinite(d->qpos[i]),"Nonfinite loaded pose");
            for (int i = 0; i < m->nv; ++i) require(std::isfinite(d->qvel[i]),"Nonfinite loaded velocity");
            double support = 0;
            for (int i = 0; i < d->ncon; ++i) {
                const auto& c = d->contact[i];
                mjtNum wrench[6]; mj_contactForce(m.get(),d.get(),i,wrench);
                const double sign = m->geom_bodyid[c.geom[1]] == gauge ? 1 : -1;
                for (int j = 0; j < 3; ++j) for (int axis = 0; axis < 3; ++axis)
                    support += support_direction[axis]*sign*c.frame[3*j+axis]*wrench[j];
            }
            peak_force = std::max(peak_force,support);
            peak_contacts = std::max(peak_contacts,d->ncon);
            if (tick >= 1600) {
                force_sum += support;
                if (support > 0.5*0.001*9.81) supported++;
                const double speed = std::sqrt(d->qvel[0]*d->qvel[0]+d->qvel[1]*d->qvel[1]+d->qvel[2]*d->qvel[2]);
                maximum_speed = std::max(maximum_speed,speed);
                const auto position = local_point({d->qpos[0],d->qpos[1],d->qpos[2]});
                const double penetration = wall ? std::hypot(position[0],position[1])-0.0012 : bridge ? radius-std::hypot(0.0017-std::hypot(position[0],position[1]),position[2]-0.0015) : rest_height-position[2];
                maximum_penetration = std::max(maximum_penetration,penetration);
                const double lateral = wall ? std::hypot(position[1],position[2]) : std::hypot(position[0]-(bridge ? 0.0 : 0.004),position[1]-fixture.y);
                maximum_lateral_drift = std::max(maximum_lateral_drift,lateral);
            }
        }
        const double mean_force = force_sum/400;
        const bool accepted = supported >= 380 && maximum_speed < 1e-4 &&
            maximum_penetration < 5e-5 && maximum_lateral_drift < 5e-5 &&
            std::abs(mean_force-0.001*9.81) < 0.2*0.001*9.81;
        const double ms = std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-start).count();
        std::printf("{\"experiment\":\"loaded-drilled-plate\",\"fixture\":\"%s\",\"transformed\":%s,\"nativeCcd\":%s,\"starts\":%d,\"steps\":2000,\"timestepSeconds\":0.0005,\"contactTimeConstantSeconds\":0.005,\"simulatedSeconds\":1,\"tailSteps\":400,\"supportedTailSteps\":%d,\"meanSupportN\":%.9g,\"peakSupportN\":%.9g,\"maximumTailSpeedMps\":%.9g,\"maximumTailPenetrationM\":%.9g,\"maximumTailLateralDriftM\":%.9g,\"peakContacts\":%d,\"accepted\":%s,\"elapsedMs\":%.3f}\n",
            fixture.name.c_str(),transformed ? "true" : "false",legacy_ccd ? "false" : "true",starts,supported,mean_force,peak_force,maximum_speed,maximum_penetration,maximum_lateral_drift,peak_contacts,accepted ? "true" : "false",ms);
        std::fflush(stdout);
        if (!accepted) failures++;
    }
    return failures ? EXIT_FAILURE : EXIT_SUCCESS;
}
}

int main(int argc,char** argv) {
    try {
        nksim_mujoco::engine_errors::Scope errors;
        require(argc <= 7,"Usage: drilled_sdf [geometry-scale] [--loaded|--shapes] [--transformed] [--partition DIRECTORY]");
        bool loaded = false, extended = false;
        for (int arg = 1; arg < argc; ++arg) {
            if (std::string(argv[arg]) == "--loaded") loaded = true;
            else if (std::string(argv[arg]) == "--shapes") {loaded = true; extended = true;}
            else if (std::string(argv[arg]) == "--partition") {require(arg+1 < argc,"Partition directory required"); partition_directory = argv[++arg];}
            else if (std::string(argv[arg]) == "--legacy-ccd") legacy_ccd = true;
            else if (std::string(argv[arg]) == "--transformed") transformed = true;
            else geometry_scale = number(argv[arg],1);
        }
        field_checks(); register_plugin();
        if (loaded) return loaded_sweep(extended);
        int failures = 0;
        for (int starts : {20,50,100}) for (int iterations : {10,40}) for (mjtNum overlap : {1e-6,1e-5,1e-4}) {
            auto m = model(starts,iterations); Data d(mj_makeData(m.get()),mj_deleteData);
            require(bool(d),"SDF data allocation failed");
            const auto start = std::chrono::steady_clock::now();
            const auto result = sweep(m.get(),d.get(),overlap);
            // Copy/reset must preserve the plugin's independently owned geometry.
            Data copy(mj_makeData(m.get()),mj_deleteData); require(bool(copy),"SDF copy allocation failed");
            mj_copyData(copy.get(),m.get(),d.get()); mj_resetData(m.get(),d.get());
            const auto replay = sweep(m.get(),d.get(),overlap), copied = sweep(m.get(),copy.get(),overlap);
            require(result.missed == replay.missed && result.missed == copied.missed &&
                    result.false_contacts == replay.false_contacts && result.false_contacts == copied.false_contacts &&
                    result.bad_normals == replay.bad_normals && result.bad_normals == copied.bad_normals,
                    "SDF collision results changed after copy/reset");
            const auto ms = std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-start).count();
            std::printf("{\"experiment\":\"analytic-drilled-plate\",\"geometryScale\":%.9g,\"transformed\":%s,\"nativeCcd\":%s,\"starts\":%d,\"iterations\":%d,\"overlapM\":%.9g,\"queriesPerSweep\":%d,\"sweeps\":3,\"missed\":%d,\"falseContacts\":%d,\"badInterfaceNormals\":%d,\"interfaceNormalToleranceDeg\":0.001,\"maximumInterfaceNormalErrorDeg\":%.6f,\"surfaceDeviationScreenDeg\":5,\"surfaceDeviations\":%d,\"maximumSurfaceDeviationDeg\":%.6f,\"peakContacts\":%d,\"elapsedMs\":%.3f}\n",
                geometry_scale,transformed ? "true" : "false",legacy_ccd ? "false" : "true",starts,iterations,overlap*geometry_scale,result.queries,result.missed,result.false_contacts,result.bad_normals,result.maximum_normal_error_deg,result.surface_deviations,result.maximum_surface_deviation_deg,result.peak_contacts,ms);
            std::fflush(stdout);
            failures += result.missed+result.false_contacts+result.bad_normals;
        }
        return failures ? EXIT_FAILURE : EXIT_SUCCESS;
    } catch (const std::exception& error) {std::fprintf(stderr,"SDF benchmark: %s\n",error.what());}
      catch (const nksim_mujoco::engine_errors::Failure&) {std::fprintf(stderr,"SDF benchmark: MuJoCo failed\n");}
    return EXIT_FAILURE;
}
