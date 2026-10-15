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

using Plane = std::array<mjtNum, 4>;
using Point = std::array<mjtNum, 3>;
struct SourceMesh {int mesh; std::vector<Point> vertices;};
struct MeshGeometry {
    std::vector<Plane> planes;
    std::vector<std::vector<Point>> faces;
    std::array<mjtNum, 3> minimum{}, maximum{};
};
struct ModelGeometry {std::vector<MeshGeometry> meshes;};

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

inline std::shared_mutex geometry_mutex;
inline std::unordered_map<const mjModel*,std::shared_ptr<const ModelGeometry>> geometry_models;

inline void prepare(const mjModel* model, const std::vector<SourceMesh>& sources = {}) {
    auto geometry = std::make_shared<ModelGeometry>();
    geometry->meshes.reserve(model->nmesh);
    std::vector<const SourceMesh*> source(model->nmesh,nullptr);
    for (const auto& entry : sources) if (entry.mesh >= 0 && entry.mesh < model->nmesh) source[entry.mesh] = &entry;
    for (int i = 0; i < model->nmesh; ++i) {
        if (source[i]) {geometry->meshes.push_back(convex_geometry(source[i]->vertices)); continue;}
        std::vector<Point> vertices;
        for (int j = 0; j < model->mesh_vertnum[i]; ++j) {
            const auto* v = model->mesh_vert+3*(model->mesh_vertadr[i]+j);
            vertices.push_back({v[0],v[1],v[2]});
        }
        geometry->meshes.push_back(convex_geometry(vertices));
    }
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
