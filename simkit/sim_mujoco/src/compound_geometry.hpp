#pragma once

#include <mujoco/mujoco.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <limits>
#include <memory>
#include <mutex>
#include <shared_mutex>
#include <unordered_map>
#include <vector>

namespace nksim_mujoco::boundary {

inline constexpr mjtNum marker = 7019.3125;
inline constexpr int user_size = 2;
inline bool owns(const mjModel* m, int geom) {
    return m->nuser_geom >= user_size && m->geom_user[m->nuser_geom*geom] == marker;
}

using Plane = std::array<mjtNum, 4>;
using Point = std::array<mjtNum, 3>;
struct SourceMesh {int mesh; std::vector<Point> vertices;};
struct MeshGeometry {
    std::vector<Plane> planes;
    std::vector<std::vector<Point>> faces;
    std::array<mjtNum, 3> minimum{}, maximum{};
    // Maximum compiled-vertex displacement from an authored vertex. Used only
    // to map native witnesses back onto the source face, never to inflate it.
    mjtNum witness_error = 0;
};
struct CoveragePlane {Point normal; mjtNum offset, minimum, maximum, outward;};
struct FaceCoverage {std::vector<std::vector<CoveragePlane>> candidates; bool entire = false;};
struct ModelGeometry {
    std::vector<MeshGeometry> meshes;
    std::vector<std::vector<FaceCoverage>> coverage;
};

// Cache the hull of authoritative collision vertices. Without source metadata,
// use the actual compiled vertices: MuJoCo's older polygon normals can exclude
// even their own float-quantized face centroids. The calculation's degeneracy
// tolerance is relative to geometry size, not a length in metres.
inline MeshGeometry convex_geometry(const std::vector<Point>& vertices) {
    MeshGeometry result;
    // NativeKit bounds each convex piece to 64 vertices. Unknown geometry is
    // never used to hide a contact, and cannot cause unbounded hull work here.
    if (vertices.size() < 4 || vertices.size() > 64) return result;
    result.minimum = result.maximum = vertices[0];
    for (const auto& v : vertices) for (int i = 0; i < 3; ++i) {
        result.minimum[i] = std::min(result.minimum[i],v[i]);
        result.maximum[i] = std::max(result.maximum[i],v[i]);
    }
    mjtNum scale = 0; Point origin{};
    for (int i = 0; i < 3; ++i) {
        origin[i] = (result.minimum[i]+result.maximum[i])*0.5;
        scale = std::max(scale,result.maximum[i]-result.minimum[i]);
    }
    if (!(scale > 0)) return result;
    auto points = vertices;
    for (auto& p : points) for (int i = 0; i < 3; ++i) p[i] = (p[i]-origin[i])/scale;
    constexpr mjtNum epsilon = 128*std::numeric_limits<mjtNum>::epsilon();
    for (std::size_t a = 0; a < points.size(); ++a) for (std::size_t b = a+1; b < points.size(); ++b)
        for (std::size_t c = b+1; c < points.size(); ++c) {
            Point u{},v{},normal{};
            for (int i = 0; i < 3; ++i) {u[i] = points[b][i]-points[a][i]; v[i] = points[c][i]-points[a][i];}
            mju_cross(normal.data(),u.data(),v.data());
            const mjtNum length = mju_norm3(normal.data());
            if (length <= epsilon) continue;
            for (auto& value : normal) value /= length;
            const mjtNum offset = mju_dot3(normal.data(),points[a].data());
            bool positive = false, negative = false;
            for (const auto& point : points) {
                const mjtNum side = mju_dot3(normal.data(),point.data())-offset;
                positive = positive || side > epsilon;
                negative = negative || side < -epsilon;
            }
            if (positive == negative) continue;
            if (positive) for (auto& value : normal) value = -value;
            mjtNum support = -std::numeric_limits<mjtNum>::infinity();
            for (const auto& vertex : vertices) support = std::max(support,mju_dot3(normal.data(),vertex.data()));
            bool duplicate = false;
            for (const auto& plane : result.planes) {
                if (std::abs(plane[0]-normal[0]) < epsilon && std::abs(plane[1]-normal[1]) < epsilon &&
                    std::abs(plane[2]-normal[2]) < epsilon && std::abs(plane[3]-support) < epsilon*scale) {duplicate = true; break;}
            }
            if (!duplicate) result.planes.push_back({normal[0],normal[1],normal[2],support});
        }
    for (const auto& plane : result.planes) {
        std::vector<Point> face;
        for (const auto& vertex : vertices) if (std::abs(mju_dot3(plane.data(),vertex.data())-plane[3]) <= 4*epsilon*scale)
            face.push_back(vertex);
        result.faces.push_back(std::move(face));
    }
    return result;
}

// Coverage planes are fixed in the source geom frame: all participants belong
// to one rigid body. This is the same local-neighborhood proof used at runtime,
// with vertex directions and relative transforms computed once per topology.
inline void prepare_coverage(const mjModel* m, ModelGeometry& geometry) {
    struct View {const MeshGeometry* shape = nullptr; std::array<mjtNum,9> matrix{}; Point minimum{},maximum{};};
    std::vector<View> views(m->ngeom);
    std::vector<MeshGeometry> boxes(m->ngeom);
    geometry.coverage.resize(m->ngeom);
    for (int g = 0; g < m->ngeom; ++g) {
        if (!owns(m,g) || (!m->geom_contype[g] && !m->geom_conaffinity[g])) continue;
        auto& view = views[g];
        if (m->geom_type[g] == mjGEOM_MESH) view.shape = &geometry.meshes[m->geom_dataid[g]];
        else if (m->geom_type[g] == mjGEOM_BOX) {
            auto& box = boxes[g];
            for (int i = 0; i < 3; ++i) {box.minimum[i] = -m->geom_size[3*g+i]; box.maximum[i] = m->geom_size[3*g+i];}
            for (int axis = 0; axis < 3; ++axis) for (mjtNum sign : {-1.0,1.0}) {
                Plane plane{}; plane[axis] = sign; plane[3] = m->geom_size[3*g+axis]; box.planes.push_back(plane);
                std::vector<Point> face;
                for (mjtNum a : {-1.0,1.0}) for (mjtNum b : {-1.0,1.0}) {
                    Point p{}; p[axis] = sign*plane[3]; p[(axis+1)%3] = a*m->geom_size[3*g+(axis+1)%3];
                    p[(axis+2)%3] = b*m->geom_size[3*g+(axis+2)%3]; face.push_back(p);
                }
                box.faces.push_back(std::move(face));
            }
            view.shape = &box;
        }
        if (!view.shape || view.shape->planes.empty()) {view.shape = nullptr; continue;}
        mju_quat2Mat(view.matrix.data(),m->geom_quat+4*g);
        view.minimum.fill(std::numeric_limits<mjtNum>::infinity()); view.maximum.fill(-std::numeric_limits<mjtNum>::infinity());
        for (int corner = 0; corner < 8; ++corner) {
            Point local{},body{};
            for (int i = 0; i < 3; ++i) local[i] = corner&(1<<i) ? view.shape->maximum[i] : view.shape->minimum[i];
            mju_mulMatVec3(body.data(),view.matrix.data(),local.data()); mju_addTo3(body.data(),m->geom_pos+3*g);
            for (int i = 0; i < 3; ++i) {view.minimum[i] = std::min(view.minimum[i],body[i]); view.maximum[i] = std::max(view.maximum[i],body[i]);}
        }
    }
    for (int g = 0; g < m->ngeom; ++g) {
        const auto& source = views[g]; if (!source.shape) continue;
        auto& coverage = geometry.coverage[g]; coverage.resize(source.shape->faces.size());
        const mjtNum tolerance = 1e-12*std::max(mjtNum(1),m->geom_rbound[g]);
        const int body = m->geom_bodyid[g], first = m->body_geomadr[body];
        for (std::size_t f = 0; f < source.shape->faces.size(); ++f) {
            const auto& face = source.shape->faces[f]; if (face.size() < 3) continue;
            Point minimum{},maximum{}; minimum.fill(std::numeric_limits<mjtNum>::infinity()); maximum.fill(-std::numeric_limits<mjtNum>::infinity());
            for (const auto& p : face) {
                Point position{}; mju_mulMatVec3(position.data(),source.matrix.data(),p.data()); mju_addTo3(position.data(),m->geom_pos+3*g);
                for (int i = 0; i < 3; ++i) {minimum[i] = std::min(minimum[i],position[i]); maximum[i] = std::max(maximum[i],position[i]);}
            }
            for (int other = first; other < first+m->body_geomnum[body]; ++other) {
                const auto& target = views[other];
                if (other == g || !target.shape || m->geom_contype[other] != m->geom_contype[g] || m->geom_conaffinity[other] != m->geom_conaffinity[g]) continue;
                bool overlap = true;
                for (int i = 0; i < 3; ++i) if (minimum[i] > target.maximum[i]+tolerance || maximum[i] < target.minimum[i]-tolerance) overlap = false;
                if (!overlap) continue;
                std::vector<CoveragePlane> candidate; bool possible = true, entire = true;
                for (const auto& plane : target.shape->planes) {
                    Point body_normal{},normal{},delta{};
                    mju_mulMatVec3(body_normal.data(),target.matrix.data(),plane.data());
                    for (int i = 0; i < 3; ++i) {delta[i] = m->geom_pos[3*other+i]-m->geom_pos[3*g+i];
                        normal[i] = source.matrix[i]*body_normal[0]+source.matrix[i+3]*body_normal[1]+source.matrix[i+6]*body_normal[2];}
                    const mjtNum offset = plane[3]+mju_dot3(body_normal.data(),delta.data());
                    mjtNum low = std::numeric_limits<mjtNum>::infinity(), high = -low;
                    for (const auto& p : face) {const auto value = mju_dot3(normal.data(),p.data()); low = std::min(low,value); high = std::max(high,value);}
                    const mjtNum outward = mju_dot3(normal.data(),source.shape->planes[f].data());
                    if (low > offset+tolerance) {possible = false; break;}
                    if (high > offset+tolerance || (low >= offset-tolerance && outward > 0)) entire = false;
                    candidate.push_back({normal,offset,low,high,outward});
                }
                if (!possible) continue;
                coverage[f].candidates.push_back(std::move(candidate));
                if (entire) {coverage[f].entire = true; break;}
            }
        }
    }
}

inline bool cached_coverage(const FaceCoverage& coverage, const mjtNum* point, mjtNum tolerance) {
    if (coverage.entire) return true;
    for (const auto& candidate : coverage.candidates) {
        bool covered = true;
        for (const auto& plane : candidate) {
            const mjtNum value = mju_dot3(plane.normal.data(),point), distance = value-plane.offset;
            if (distance > tolerance || (distance >= -tolerance &&
                (plane.maximum-value > tolerance || (plane.minimum-value >= -tolerance && plane.outward > 0)))) {covered = false; break;}
        }
        if (covered) return true;
    }
    return false;
}

inline std::shared_mutex geometry_mutex;
inline std::unordered_map<const mjModel*,std::shared_ptr<const ModelGeometry>> geometry_models;

inline void prepare(const mjModel* model, const std::vector<SourceMesh>& sources = {}) {
    auto geometry = std::make_shared<ModelGeometry>();
    geometry->meshes.reserve(model->nmesh);
    std::vector<const SourceMesh*> source(model->nmesh,nullptr);
    for (const auto& entry : sources) if (entry.mesh >= 0 && entry.mesh < model->nmesh) source[entry.mesh] = &entry;
    for (int i = 0; i < model->nmesh; ++i) {
        std::vector<Point> vertices;
        for (int j = 0; j < model->mesh_vertnum[i]; ++j) {
            const auto* v = model->mesh_vert+3*(model->mesh_vertadr[i]+j);
            vertices.push_back({v[0],v[1],v[2]});
        }
        auto mesh = convex_geometry(source[i] ? source[i]->vertices : vertices);
        if (source[i] && !mesh.planes.empty()) for (const auto& compiled : vertices) {
            mjtNum nearest = std::numeric_limits<mjtNum>::infinity();
            for (const auto& authored : source[i]->vertices) {
                mjtNum delta[3]; mju_sub3(delta,compiled.data(),authored.data());
                nearest = std::min(nearest,mju_norm3(delta));
            }
            mesh.witness_error = std::max(mesh.witness_error,nearest);
        }
        geometry->meshes.push_back(std::move(mesh));
    }
    prepare_coverage(model,*geometry);
    std::unique_lock lock(geometry_mutex);
    geometry_models[model] = std::move(geometry);
}
inline void release(const mjModel* model) {
    std::unique_lock lock(geometry_mutex); geometry_models.erase(model);
}
inline std::shared_ptr<const ModelGeometry> lookup(const mjModel* model) {
    std::shared_lock lock(geometry_mutex);
    const auto found = geometry_models.find(model);
    return found == geometry_models.end() ? nullptr : found->second;
}

} // namespace nksim_mujoco::boundary
