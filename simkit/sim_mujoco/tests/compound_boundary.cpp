#include "../src/compound_boundary.hpp"
#include <cassert>
#include <cstdio>
#include <string>
#include <sstream>

namespace boundary = nksim_mujoco::boundary;

struct LoadResult {double height; double load; double upward; int contacts;};

LoadResult annular_support(bool marked, double tilt = 0, bool source_vertices = false) {
    std::ostringstream assets, support, flange;
    std::vector<std::vector<boundary::Point>> authored;
    assets.precision(17);
    auto ring = [&](const char* prefix, int pieces, double inner, double outer, double height, std::ostringstream& geoms) {
        for (int i = 0; i < pieces; ++i) {
            const std::string name = std::string(prefix)+std::to_string(i);
            authored.emplace_back();
            assets << "<mesh name='" << name << "' vertex='";
            for (double z : {0.0, height}) for (double angle : {2*std::acos(-1.0)*i/pieces, 2*std::acos(-1.0)*(i+1)/pieces})
                for (double radius : {inner, outer}) {
                    const boundary::Point point{radius*std::cos(angle),radius*std::sin(angle),z};
                    authored.back().push_back(point);
                    assets << point[0] << ' ' << point[1] << ' ' << point[2] << ' ';
                }
            assets << "'/>";
            geoms << "<geom type='mesh' mesh='" << name << "' condim='3' friction='.7 0 0' solref='.0005 1' user='"
                  << (marked ? "7019.3125 1" : "0 0") << "'/>";
        }
    };
    ring("support", 48, .00125, .004, .01, support);
    ring("flange", 48, .0017, .046, .003, flange);
    std::ostringstream pose; pose.precision(17);
    pose << "<body name='plate' pos='" << (tilt == 0 ? 0 : .00017) << " 0 " << (tilt == 0 ? .0098 : .01005)
         << "' quat='" << std::cos(tilt/2) << " 0 " << std::sin(tilt/2) << " 0'>";
    const std::string xml = "<mujoco><size nuser_geom='2'/><option timestep='.00025' gravity='0 0 -9.81' integrator='implicitfast'/>"
        "<asset>"+assets.str()+"</asset><worldbody><body>"+support.str()+"</body>"+pose.str()+
        "<freejoint/><inertial pos='0 0 .0015' mass='.15' diaginertia='.0000801 .0000801 .00016'/>"+
        flange.str()+"</body></worldbody></mujoco>";
    char error[2048]{};
    auto* spec = mj_parseXMLString(xml.c_str(), nullptr, error, sizeof(error)); assert(spec);
    auto* model = mj_compile(spec, nullptr);
    if (!model) std::fprintf(stderr, "%s\n", mjs_getError(spec));
    assert(model);
    auto* data = mj_makeData(model); assert(data);
    std::vector<boundary::SourceMesh> sources;
    if (source_vertices) for (int g = 0; g < model->ngeom; ++g) {
        boundary::SourceMesh source{model->geom_dataid[g],{}};
        mjtNum matrix[9]; mju_quat2Mat(matrix,model->geom_quat+4*g);
        for (const auto& point : authored[g]) {
            boundary::Point local{}; boundary::local_point(local.data(),point.data(),model->geom_pos+3*g,matrix);
            source.vertices.push_back(local);
        }
        sources.push_back(std::move(source));
    }
    boundary::prepare(model,sources);
    mj_forward(model, data);
    // Compiled float vertices may differ from authored double vertices. This
    // check concerns the compiled-geometry fallback, not the source hull.
    if (!source_vertices) for (int g = 0; g < model->ngeom; ++g) {
        const int mesh = model->geom_dataid[g], first = model->mesh_polyadr[mesh];
        for (int f = first; f < first+model->mesh_polynum[mesh]; ++f) {
            mjtNum point[3]{};
            const int count = model->mesh_polyvertnum[f], start = model->mesh_polyvertadr[f];
            for (int j = 0; j < count; ++j) {
                const int vertex = model->mesh_vertadr[mesh]+model->mesh_polyvert[start+j];
                for (int axis = 0; axis < 3; ++axis) point[axis] += model->mesh_vert[3*vertex+axis]/mjtNum(count);
            }
            mjtNum world[3]; mju_mulMatVec3(world, data->geom_xmat+9*g, point); mju_addTo3(world, data->geom_xpos+3*g);
            if (!boundary::contains(model,data,g,world,1e-12)) std::fprintf(stderr,"Compiled face centroid escaped its convex mesh: geom %d face %d\n",g,f);
            assert(boundary::contains(model,data,g,world,1e-12));
        }
    }
    for (int i = 0; i < 128; ++i) mj_step(model, data);
    mj_forward(model, data);
    LoadResult result{data->xpos[3*mj_name2id(model,mjOBJ_BODY,"plate")+2],0,0,data->ncon};
    for (int i = 0; i < data->ncon; ++i) {
        mjtNum force[6]{}; mj_contactForce(model, data, i, force);
        result.load += mju_norm3(force);
        result.upward += force[0]*data->contact[i].frame[2]+force[1]*data->contact[i].frame[5]+force[2]*data->contact[i].frame[8];
    }
    boundary::release(model); mj_deleteData(data); mj_deleteModel(model); mj_deleteSpec(spec);
    return result;
}

struct Fixture {
    mjSpec* spec = nullptr;
    mjModel* model = nullptr;
    mjData* data = nullptr;
    explicit Fixture(const std::string& geometry, const std::string& assets = "") {
        const auto xml = "<mujoco><size nuser_geom='2'/><asset>"+assets+"</asset><worldbody>"
            "<body name='tiles' pos='.3 -.2 .1' euler='.1 .2 .3'><inertial pos='.1 .2 .3' mass='1' diaginertia='.01 .02 .025'/>"+
            geometry+"</body></worldbody></mujoco>";
        char error[2048]{};
        spec = mj_parseXMLString(xml.c_str(), nullptr, error, sizeof(error));
        if (!spec) std::fprintf(stderr, "%s\n", error);
        assert(spec);
        model = mj_compile(spec, nullptr);
        if (!model) std::fprintf(stderr, "%s\n", mjs_getError(spec));
        assert(model);
        data = mj_makeData(model); assert(data); boundary::prepare(model); mj_forward(model, data);
    }
    ~Fixture() {boundary::release(model); mj_deleteData(data); mj_deleteModel(model); mj_deleteSpec(spec);}
    void logical_boxes(double authored_gap) {
        std::vector<boundary::SourceMesh> sources;
        for (int side = 0; side < 2; ++side) {
            const int geom = mj_name2id(model,mjOBJ_GEOM,side ? "right" : "left");
            boundary::SourceMesh source{model->geom_dataid[geom],{}};
            mjtNum matrix[9]; mju_quat2Mat(matrix,model->geom_quat+4*geom);
            for (double x : {side ? 0.0 : -1.0,side ? 1.0 : 0.0}) for (double y : {-1.0,1.0}) for (double z : {-1.0,1.0}) {
                const mjtNum point[3] = {x+(side ? authored_gap : 0),y,z}; boundary::Point local{};
                boundary::local_point(local.data(),point,model->geom_pos+3*geom,matrix);
                source.vertices.push_back(local);
            }
            sources.push_back(std::move(source));
        }
        boundary::prepare(model,sources);
    }
    bool hidden(const char* geom, double x, double y, double z, double nx, double ny, double nz) {
        const int body = mj_name2id(model, mjOBJ_BODY, "tiles"), g = mj_name2id(model, mjOBJ_GEOM, geom);
        const mjtNum local[3] = {x,y,z}, direction[3] = {nx,ny,nz}; mjtNum point[3], normal[3];
        mju_mulMatVec(point, data->xmat+9*body, local, 3, 3); mju_addTo3(point, data->xpos+3*body);
        mju_mulMatVec(normal, data->xmat+9*body, direction, 3, 3);
        const bool cached = boundary::internal_face(model, data, g, point, normal);
        const bool reference = boundary::internal_face(model, data, g, point, normal,nullptr,false);
        assert(cached == reference);
        return cached;
    }
};

int main() {
    const std::string left = "<geom name='left' type='box' pos='-.5 0 0' size='.5 1 1' user='7019.3125 1'/>";
    {
        Fixture f(left+"<geom name='right' type='box' pos='.5 0 0' size='.5 1 1' user='7019.3125 1'/>");
        assert(f.hidden("left", 0,0,0, 1,0,0));
        assert(f.hidden("right", 0,0,0, -1,0,0));
        assert(f.hidden("left", 0,0,1, 1,0,0)); // side normal at a tiled top edge is a ghost
        assert(!f.hidden("left", 0,0,1, 0,0,1)); // the true top normal remains
        assert(!f.hidden("left", 0,1,0, 0,1,0)); // coincident exterior faces
        assert(!f.hidden("left", -1,0,0, -1,0,0));
        for (int y = -10; y <= 10; ++y) for (int z = -10; z <= 10; ++z)
            assert(f.hidden("left",0,y/10.0,z/10.0,1,0,0));
    }
    {
        Fixture gap(left+"<geom name='right' type='box' pos='.50000002 0 0' size='.5 1 1' user='7019.3125 1'/>");
        assert(!gap.hidden("left", 0,0,0, 1,0,0)); // a probe must not jump a real narrow gap
        Fixture masks(left+"<geom name='right' type='box' pos='.5 0 0' size='.5 1 1' contype='2' conaffinity='2' user='7019.3125 1'/>");
        assert(!masks.hidden("left", 0,0,0, 1,0,0));
        Fixture foreign(left+"<geom name='right' type='box' pos='.5 0 0' size='.5 1 1'/>");
        assert(!foreign.hidden("left", 0,0,0, 1,0,0));
        Fixture pair_only("<geom name='left' type='box' pos='-.5 0 0' size='.5 1 1' contype='0' conaffinity='0' user='7019.3125 1'/>"
            "<geom name='right' type='box' pos='.5 0 0' size='.5 1 1' contype='0' conaffinity='0' user='7019.3125 1'/>");
        assert(!pair_only.hidden("left", 0,0,0, 1,0,0));
    }
    {
        const std::string assets = "<mesh name='a' vertex='-1 -1 -1 0 -1 -1 -1 1 -1 0 1 -1 -1 -1 1 0 -1 1 -1 1 1 0 1 1'/>"
            "<mesh name='b' vertex='0 -1 -1 1 -1 -1 0 1 -1 1 1 -1 0 -1 1 1 -1 1 0 1 1 1 1 1'/>";
        Fixture mesh("<geom name='left' type='mesh' mesh='a' user='7019.3125 1'/><geom name='right' type='mesh' mesh='b' user='7019.3125 1'/>", assets);
        assert(mesh.hidden("left", 0,0,0, 1,0,0));
        assert(mesh.hidden("left", 0,0,1, 1,0,0));
        assert(!mesh.hidden("left", 0,0,1, 0,0,1));
        assert(!mesh.hidden("left", -1,0,0, -1,0,0));
        assert(!mesh.hidden("left", 0,1,0, 0,1,0));
        assert(mesh.hidden("left", -.0001,0,.25, 1,0,.001));
        Fixture mesh_gap("<geom name='left' type='mesh' mesh='a' user='7019.3125 1'/>"
            "<geom name='right' type='mesh' mesh='b' pos='.00000002 0 0' user='7019.3125 1'/>", assets);
        assert(!mesh_gap.hidden("left", 0,0,0, 1,0,0));
        mesh_gap.logical_boxes(.00000002);
        assert(!mesh_gap.hidden("left", 0,0,0, 1,0,0)); // authoritative geometry retains an authored gap
        Fixture rounded("<geom name='left' type='mesh' mesh='a' user='7019.3125 1'/>"
            "<geom name='right' type='mesh' mesh='b' user='7019.3125 1'/>", assets);
        const int geom = mj_name2id(rounded.model,mjOBJ_GEOM,"right"), mesh_id = rounded.model->geom_dataid[geom];
        mjtNum matrix[9]; mju_quat2Mat(matrix,rounded.model->geom_quat+4*geom);
        for (int i = 0; i < rounded.model->mesh_vertnum[mesh_id]; ++i) for (int axis = 0; axis < 3; ++axis)
            rounded.model->mesh_vert[3*(rounded.model->mesh_vertadr[mesh_id]+i)+axis] += static_cast<float>(1e-7*matrix[axis]);
        boundary::prepare(rounded.model);
        assert(!rounded.hidden("left", 0,0,0, 1,0,0));
        rounded.logical_boxes(0);
        assert(rounded.hidden("left", 0,0,0, 1,0,0)); // normalized float drift must not open an authored seam
        Fixture witness("<geom name='left' type='mesh' mesh='a' user='7019.3125 1'/>"
            "<geom name='right' type='mesh' mesh='b' user='7019.3125 1'/>", assets);
        const int left_geom = mj_name2id(witness.model,mjOBJ_GEOM,"left"), left_mesh = witness.model->geom_dataid[left_geom];
        mju_quat2Mat(matrix,witness.model->geom_quat+4*left_geom);
        for (int i = 0; i < witness.model->mesh_vertnum[left_mesh]; ++i) for (int axis = 0; axis < 3; ++axis)
            witness.model->mesh_vert[3*(witness.model->mesh_vertadr[left_mesh]+i)+axis] += static_cast<float>(1e-7*matrix[3+axis]);
        witness.logical_boxes(0);
        assert(witness.hidden("left",0,1+1e-8,0,1,0,0)); // map a compiled witness onto the actual face edge
        assert(!witness.hidden("left",0,1+1e-8,0,0,1,0)); // keep the exterior normal at that same edge
        assert(!witness.hidden("left",0,1+1e-6,0,1,0,0)); // never map beyond the measured compilation error
        for (double gap : {2e-8,1e-10}) {
            witness.logical_boxes(gap);
            assert(!witness.hidden("left",0,1+1e-8,0,1,0,0)); // snapping the source face must not inflate coverage
        }
    }
    {
        Fixture hole("<geom name='left' type='box' pos='-.75 0 0' size='.25 1 .1' user='7019.3125 1'/>"
            "<geom type='box' pos='.75 0 0' size='.25 1 .1' user='7019.3125 1'/>"
            "<geom type='box' pos='0 .75 0' size='.5 .25 .1' user='7019.3125 1'/>"
            "<geom type='box' pos='0 -.75 0' size='.5 .25 .1' user='7019.3125 1'/>");
        assert(!hole.hidden("left", -.5,0,0, 1,0,0)); // bore wall remains physical
        assert(!hole.hidden("left", -.5,.5,0, 1,0,0)); // exposed bore edge
        assert(hole.hidden("left", -.5,.75,0, 1,0,0)); // only the covered seam disappears
        for (int y = -10; y <= 10; ++y) {
            const bool hidden = hole.hidden("left",-.5,y/10.0,0,1,0,0);
            assert(hidden == (std::abs(y) > 5));
        }
    }
    boundary::install();
    const auto native = annular_support(false), united = annular_support(true);
    for (double tilt : {-.0064,.0064}) {
        const auto tilted = annular_support(true,tilt,true);
        std::printf("Tilted annular support %.4g: load %.9g N, upward %.9g N, height %.9g, contacts %d\n",tilt,tilted.load,tilted.upward,tilted.height,tilted.contacts);
        assert(std::abs(tilted.height-.01) < .0001);
        assert(std::abs(tilted.upward-.15*9.81) < .1);
        assert(tilted.load < 3*.15*9.81);
    }
    std::printf("Annular support: native %g N / %d contacts; union boundary %g N / %d contacts, height %.9g, upward %g\n",
        native.load, native.contacts, united.load, united.contacts, united.height, united.upward);
    std::fflush(stdout);
    assert(std::abs(united.height-.01) < .0001);
    assert(std::abs(united.upward-.15*9.81) < .1);
    assert(united.load < 3*.15*9.81);
    std::puts("Compound boundary: seams, exterior faces, narrow gaps, masks, meshes and bores passed");
}
