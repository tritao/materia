#pragma once

#include "cadkit.h"
#include "handle.hpp"
#include "naming.hpp"

#include <BRepCheck_Analyzer.hxx>
#include <BRepClass3d_SolidClassifier.hxx>
#include <Bnd_Box.hxx>
#include <GeomAbs_SurfaceType.hxx>
#include <IntCurvesFace_Intersector.hxx>
#include <NCollection_IndexedMap.hxx>
#include <NCollection_List.hxx>
#include <Standard_Failure.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopAbs_State.hxx>
#include <TopExp.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Face.hxx>
#include <TopoDS_Shape.hxx>
#include <TopoDS_Solid.hxx>
#include <TopoDS_Wire.hxx>
#include <gp_Dir.hxx>
#include <gp_Pnt.hxx>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <exception>
#include <initializer_list>
#include <memory>
#include <mutex>
#include <new>
#include <optional>
#include <string>
#include <vector>

namespace cadkit_internal {

namespace naming = cadkit_naming;

using cadkit_handles::HandleKind;
using cadkit_handles::decode_handle;
using cadkit_handles::encode_handle;
using cadkit_handles::advance_generation;
using cadkit_handles::kGenerationMask;
using cadkit_handles::kSlotMask;

struct FaceBoxInfo {
    TopoDS_Face face;
    double xmin = 0.0, ymin = 0.0, zmin = 0.0;
    double xmax = 0.0, ymax = 0.0, zmax = 0.0;
    double tolerance = 1e-7;
    GeomAbs_SurfaceType surface_type = GeomAbs_OtherSurface;
    gp_Pnt plane_origin;
    gp_Dir plane_normal;
    bool is_bilinear = false;
    bool is_planar_quad = false;
    gp_Pnt q00, q10, q01, q11;
    bool is_cylinder = false;
    gp_Pnt cyl_origin;
    gp_Dir cyl_axis;
    double cyl_radius = 0.0;
};

struct SolidFaceInter {
    TopoDS_Face face;
    double xmin = 0.0, ymin = 0.0, zmin = 0.0;
    double xmax = 0.0, ymax = 0.0, zmax = 0.0;
    double tolerance = 1e-7;
    GeomAbs_SurfaceType surface_type = GeomAbs_OtherSurface;
    gp_Pnt plane_origin;
    gp_Dir plane_normal;
    bool is_bilinear = false;
    bool is_planar_quad = false;
    gp_Pnt q00, q10, q01, q11;
    bool is_cylinder = false;
    gp_Pnt cyl_origin;
    gp_Dir cyl_axis;
    double cyl_radius = 0.0;
    std::unique_ptr<IntCurvesFace_Intersector> intersector;
};

struct SolidBoxInfo {
    TopoDS_Solid solid;
    double xmin = 0.0, ymin = 0.0, zmin = 0.0;
    double xmax = 0.0, ymax = 0.0, zmax = 0.0;
    std::vector<gp_Pnt> shell_vertices;
    bool all_shells_have_vertex = true;
    int shell_count = 0;
    bool volume_computed = false;
    double volume = 0.0;
    bool solid_faces_ready = false;
    std::vector<SolidFaceInter> solid_faces;
    std::unique_ptr<BRepClass3d_SolidClassifier> classifier;
};

struct ShapeSpatialCache {
    std::mutex mutex;
    bool optimal_bounds_ready = false;
    bool optimal_bounds_void = true;
    double opt_min[3] = {0.0, 0.0, 0.0};
    double opt_max[3] = {0.0, 0.0, 0.0};

    bool tol_bounds_ready = false;
    bool tol_bounds_void = true;
    double tol_min[3] = {0.0, 0.0, 0.0};
    double tol_max[3] = {0.0, 0.0, 0.0};

    bool exact_bounds_ready = false;
    bool exact_bounds_void = true;
    double exact_min[3] = {0.0, 0.0, 0.0};
    double exact_max[3] = {0.0, 0.0, 0.0};

    bool faces_ready = false;
    bool has_free_geometry = false;
    std::vector<FaceBoxInfo> faces;

    bool solids_ready = false;
    bool pure_solids = false;
    bool has_any_vertex = false;
    gp_Pnt first_vertex;
    std::vector<SolidBoxInfo> solids;

    bool subshapes_ready[9] = {false, false, false, false, false, false, false, false, false};
    std::vector<TopoDS_Shape> subshapes[9];
};

struct ShapeEntry {
    std::uint16_t generation = 1;
    std::optional<TopoDS_Shape> shape;
    naming::ElementMapPtr names;
    std::shared_ptr<ShapeSpatialCache> spatial;
    bool valid = false;
    bool unnamed = false;
};

struct MeshData {
    std::vector<cad_vec3> vertices;
    std::vector<cad_vec3> normals;
    std::vector<std::uint32_t> indices;
    std::vector<cad_mesh_face_range> face_ranges;
    std::vector<cad_vec3> edge_segment_endpoints;
    std::vector<std::uint32_t> edge_segment_ids;
};

struct MeshEntry {
    std::uint16_t generation = 1;
    std::optional<MeshData> mesh;
};

struct HistoryRelation {
    TopoDS_Shape source;
    TopoDS_Shape target;
};

struct OperationData {
    TopoDS_Shape result;
    naming::ElementMapPtr result_names;
    std::vector<HistoryRelation> generated;
    std::vector<HistoryRelation> modified;
    std::vector<HistoryRelation> deleted;
};

struct OperationEntry {
    std::uint16_t generation = 1;
    std::optional<OperationData> operation;
};

// Backed by an immortal handle-table singleton in cadkit_core.cpp so exiting
// with live OCCT shapes, meshes, or operation handles never triggers
// static-destruction order crashes against OCCT's own static registries.
extern std::mutex& g_shapes_mutex;
extern std::vector<ShapeEntry>& g_shapes;
extern std::vector<std::uint16_t>& g_free_slots;
extern std::mutex& g_meshes_mutex;
extern std::vector<MeshEntry>& g_meshes;
extern std::vector<std::uint16_t>& g_free_mesh_slots;
extern std::mutex& g_operations_mutex;
extern std::vector<OperationEntry>& g_operations;
extern std::vector<std::uint16_t>& g_free_operation_slots;
extern thread_local std::string g_last_error;

// Live `cad_manifold_cache` handles (defined in manifold_feature_graph.cpp).
std::uint32_t live_manifold_cache_count();

// Error & handle helpers (defined in cadkit_core.cpp)
void clear_error();
cad_result fail(cad_result result, const char* message);
cad_result fail(cad_result result, const std::exception& error);
cad_result fail_occt(cad_result result, const Standard_Failure& error);

ShapeEntry* lookup_locked(cad_shape handle);
MeshEntry* lookup_mesh_locked(cad_mesh handle);
OperationEntry* lookup_operation_locked(cad_operation handle);

cad_result insert_shape(TopoDS_Shape shape, cad_shape* out_shape,
    naming::ElementMapPtr names = nullptr, bool valid = false,
    const cad_bounds* precomputed_bounds = nullptr);
cad_result copy_shape(cad_shape handle, TopoDS_Shape& out_shape);
cad_result copy_shape_spatial(cad_shape handle, TopoDS_Shape& out_shape, std::shared_ptr<ShapeSpatialCache>& out_cache);
cad_result copy_named_shape(cad_shape handle, naming::NamedShape& out_shape, bool need_names = true);
bool all_unnamed(std::initializer_list<cad_shape> handles);
void release_shape_locked(cad_shape handle);

cad_result insert_operation(OperationData operation, cad_operation* out_operation);
cad_result insert_mesh(MeshData mesh, cad_mesh* out_mesh);
void release_operation_locked(cad_operation handle);
cad_result copy_operation_result(cad_operation handle, TopoDS_Shape& out_shape,
    naming::ElementMapPtr* out_names = nullptr);
cad_result copy_operation_history_shape(cad_operation handle, cad_history_relation relation,
    std::uint32_t index, bool target, TopoDS_Shape& out_shape);

template <typename Operation>
cad_result collect_operation_history(
    Operation& operation,
    const TopoDS_Shape& first,
    const TopoDS_Shape* second,
    OperationData& out_data) {
    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> source_map;
    source_map.Add(first);
    TopExp::MapShapes(first, source_map);
    if (second != nullptr) {
        source_map.Add(*second);
        TopExp::MapShapes(*second, source_map);
    }

    for (int index = 1; index <= source_map.Extent(); ++index) {
        const auto source = source_map(index);

        const auto& generated = operation.Generated(source);
        for (NCollection_List<TopoDS_Shape>::Iterator iterator(generated);
             iterator.More();
             iterator.Next()) {
            if (!iterator.Value().IsNull()) {
                out_data.generated.push_back({source, iterator.Value()});
            }
        }

        const auto& modified = operation.Modified(source);
        for (NCollection_List<TopoDS_Shape>::Iterator iterator(modified);
             iterator.More();
             iterator.Next()) {
            if (!iterator.Value().IsNull()) {
                out_data.modified.push_back({source, iterator.Value()});
            }
        }

        if (operation.IsDeleted(source)) {
            out_data.deleted.push_back({source, TopoDS_Shape()});
        }
    }
    return CAD_OK;
}

// Queries helpers (defined in cadkit_queries.cpp)
bool shape_kind_to_occt(cad_shape_kind kind, TopAbs_ShapeEnum& out_kind);
cad_shape_kind shape_kind_from_occt(TopAbs_ShapeEnum kind);

inline bool boxes_overlap(
    double ax0, double ay0, double az0, double ax1, double ay1, double az1,
    double bx0, double by0, double bz0, double bx1, double by1, double bz1,
    double pad) {
    return !(ax1 + pad < bx0 || bx1 + pad < ax0 ||
             ay1 + pad < by0 || by1 + pad < ay0 ||
             az1 + pad < bz0 || bz1 + pad < az0);
}

inline double box_min_dist(
    double ax0, double ay0, double az0, double ax1, double ay1, double az1,
    double bx0, double by0, double bz0, double bx1, double by1, double bz1) {
    const double dx = std::max(0.0, std::max(ax0 - bx1, bx0 - ax1));
    const double dy = std::max(0.0, std::max(ay0 - by1, by0 - ay1));
    const double dz = std::max(0.0, std::max(az0 - bz1, bz0 - az1));
    return std::sqrt(dx * dx + dy * dy + dz * dz);
}

inline bool point_in_box(const gp_Pnt& p, double x0, double y0, double z0, double x1, double y1, double z1, double pad) {
    return p.X() >= x0 - pad && p.X() <= x1 + pad &&
           p.Y() >= y0 - pad && p.Y() <= y1 + pad &&
           p.Z() >= z0 - pad && p.Z() <= z1 + pad;
}

void ensure_tol_bounds(const TopoDS_Shape& shape, ShapeSpatialCache& cache);
void ensure_exact_bounds(const TopoDS_Shape& shape, ShapeSpatialCache& cache);
void ensure_faces(const TopoDS_Shape& shape, ShapeSpatialCache& cache);
void ensure_solids(const TopoDS_Shape& shape, ShapeSpatialCache& cache);
void ensure_solid_faces_locked(SolidBoxInfo& s);
int ray_bilinear_hits(
    const SolidFaceInter& fi,
    const gp_Pnt& o, const gp_Dir& dir,
    double t_min, double t_max, double t_margin,
    double min_cos_angle);
TopAbs_State ray_parity_point_in_solid_locked(SolidBoxInfo& s, const gp_Pnt& pt, double tol);
TopAbs_State classify_point_in_solids(const TopoDS_Shape& shape, ShapeSpatialCache& cache, const gp_Pnt& pt, double tol);

// Modeling helpers (defined in cadkit_core.cpp)
struct ModelingFailure { cad_result code; std::string message; };
inline void require_model(bool condition, const char* message) {
    if (!condition) throw ModelingFailure{CAD_ERROR_INVALID_ARGUMENT, message};
}
TopoDS_Shape model_shape(cad_shape handle);
bool shape_known_valid(cad_shape handle);
void mark_shape_valid(cad_shape handle);
naming::NamedShape model_named(cad_shape handle, bool need_names = true);
gp_Pnt model_point(cad_vec3 p);
gp_Dir model_direction(cad_vec3 p);
TopoDS_Wire model_wire(cad_shape handle);

template<class F>
cad_result model_guard(F action) {
    clear_error();
    try { return action(); }
    catch (const ModelingFailure& error) { return fail(error.code, error.message.c_str()); }
    catch (const Standard_Failure& error) { return fail_occt(CAD_ERROR_OPERATION_FAILED, error); }
    catch (const std::bad_alloc& error) { return fail(CAD_ERROR_OUT_OF_MEMORY, error); }
    catch (const std::exception& error) { return fail(CAD_ERROR_OPERATION_FAILED, error); }
    catch (...) { return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception"); }
}

template<class F>
cad_result model_output(cad_shape* output, F action, naming::ElementMapPtr* names = nullptr) {
    if (output) *output = 0;
    return model_guard([&]() {
        require_model(output != nullptr, "out_shape must not be null");
        TopoDS_Shape shape = action();
        if (shape.IsNull() || !BRepCheck_Analyzer(shape).IsValid())
            return fail(CAD_ERROR_OPERATION_FAILED, "modeling operation produced invalid topology");
        return insert_shape(shape, output, names ? *names : nullptr);
    });
}

template<class F>
cad_result model_record(cad_shape* output, cad_operation* history, F action,
    naming::ElementMapPtr* names = nullptr, bool already_valid = false) {
    if (output) *output = 0;
    if (history) *history = 0;
    return model_guard([&]() {
        require_model(output != nullptr || history != nullptr, "result output must not be null");
        OperationData data;
        auto shape = action(history ? &data : nullptr);
        if (shape.IsNull() || (!already_valid && !BRepCheck_Analyzer(shape).IsValid()))
            return fail(CAD_ERROR_OPERATION_FAILED, "modeling operation produced invalid topology");
        if (history) {
            data.result = shape;
            data.result_names = names ? *names : nullptr;
            return insert_operation(std::move(data), history);
        }
        return insert_shape(shape, output, names ? *names : nullptr, true);
    });
}

} // namespace cadkit_internal
