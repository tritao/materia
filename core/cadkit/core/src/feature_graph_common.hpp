#pragma once

// Zero-OCCT pure-data FeatureGraph types, validator, and geometry/pattern math helpers.
// Compiled identically by OCCT native (`cadkit_feature_graph.cpp`), Manifold native
// (`manifold_feature_graph.cpp`), and wasm32 (`machines/web/site/manifold-preview.wasm`).

#include "cadkit.h"

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

namespace cadkit {

// Backend-agnostic FeatureGraph batch execution request.
// Consumed identically by the OCCT B-Rep executor and alternate executors
// (such as the Manifold mesh/boolean backend) without changing callers.
struct FeatureGraphRequest {
    const cad_feature_op* ops = nullptr;
    std::uint32_t op_count = 0;
    const double* profile_xy = nullptr;
    std::uint32_t profile_xy_count = 0;
    const std::uint32_t* profile_loop_counts = nullptr;
    std::uint32_t profile_loop_count = 0;
    const double* profile_loop_z = nullptr;
    std::uint32_t profile_loop_z_count = 0;
    const double* path_xyz = nullptr;
    std::uint32_t path_xyz_count = 0;
    const double* input_mesh_xyz = nullptr;
    std::uint32_t input_mesh_xyz_count = 0;
    const std::uint32_t* input_mesh_indices = nullptr;
    std::uint32_t input_mesh_index_count = 0;
    const cad_shape_ref* import_shapes = nullptr;
    std::uint32_t import_shape_count = 0;
    std::vector<std::string> feature_tags;
    // Per op: the profile's feature tag, its face name, then the curve each profile edge lies on, loop after loop.
    // A loft gives these for each section; a sweep adds the tag of its path and the curve each path segment lies on.
    // For an edge finish, a shell or a draft, the indices of the edges or faces of its target to use instead of its
    // selector.
    // For a face edit or a full-round fillet, the faces of its target by index, by name, or by the feature that made them.
    // Empty for an op with none of these.
    std::vector<std::vector<std::string>> tag_fields;
    std::int32_t output_op_index = -1;
    std::uint32_t flags = 0;
    std::vector<std::uint32_t> export_indices;
};

struct FeatureGraphFrame {
    cad_vec3 dx;
    cad_vec3 dy;
    cad_vec3 dz;
};

struct FeatureGraphRigidTransform {
    cad_vec3 rx;
    cad_vec3 ry;
    cad_vec3 rz;
    cad_vec3 t;
};

struct FeatureGraphSweepFrame {
    cad_vec3 origin;
    cad_vec3 x_axis;
    cad_vec3 y_axis;
    cad_vec3 tangent;
    cad_vec3 ortho_x;
    cad_vec3 ortho_y;
};

inline constexpr std::uint32_t kMaxFeaturePatternInstances = 256u;
inline constexpr std::uint32_t kMaxFeatureLoftSections = 64u;
inline constexpr std::uint32_t kMaxFeatureSweepPathPoints = 1024u;
inline constexpr std::uint32_t kFeatureHoleValidFlags =
    CAD_FEATURE_HOLE_FLAG_COUNTERBORE |
    CAD_FEATURE_HOLE_FLAG_COUNTERSINK;
inline constexpr std::uint32_t kFeatureLoftValidFlags =
    CAD_FEATURE_OP_FLAG_LOFT_RULED |
    CAD_FEATURE_OP_FLAG_LOFT_SPINE;
inline constexpr std::uint32_t kFeatureSweepValidFlags =
    CAD_FEATURE_OP_FLAG_SWEEP_CLOSED |
    CAD_FEATURE_OP_FLAG_SWEEP_LOCK_AXIS;
inline constexpr std::uint32_t kFeatureEdgeSelectValidFlags =
    CAD_FEATURE_EDGE_SELECT_TOP |
    CAD_FEATURE_EDGE_SELECT_BOTTOM |
    CAD_FEATURE_EDGE_SELECT_VERTICAL |
    CAD_FEATURE_EDGE_SELECT_FEATURE_TAG;
inline constexpr std::uint32_t kFeatureShellFaceSelectMask =
    CAD_FEATURE_FACE_SELECT_TOP |
    CAD_FEATURE_FACE_SELECT_BOTTOM |
    CAD_FEATURE_FACE_SELECT_FRONT |
    CAD_FEATURE_FACE_SELECT_BACK |
    CAD_FEATURE_FACE_SELECT_LEFT |
    CAD_FEATURE_FACE_SELECT_RIGHT |
    CAD_FEATURE_FACE_SELECT_FEATURE_TAG;
inline constexpr std::uint32_t kFeatureShellValidFlags =
    kFeatureShellFaceSelectMask | CAD_FEATURE_OP_FLAG_SHELL_OUTWARD;
inline constexpr std::uint32_t kFeatureFaceEditValidFlags =
    CAD_FEATURE_FACE_SELECT_TOP |
    CAD_FEATURE_FACE_SELECT_BOTTOM |
    CAD_FEATURE_FACE_SELECT_FRONT |
    CAD_FEATURE_FACE_SELECT_BACK |
    CAD_FEATURE_FACE_SELECT_LEFT |
    CAD_FEATURE_FACE_SELECT_RIGHT |
    CAD_FEATURE_FACE_SELECT_HOLE |
    CAD_FEATURE_FACE_SELECT_BOSS |
    CAD_FEATURE_FACE_SELECT_FILLET;
inline constexpr std::uint32_t kFeatureMirrorValidFlags =
    CAD_FEATURE_OP_FLAG_MIRROR_KEEP_ORIGINAL;
inline constexpr std::uint32_t kFeatureDraftValidFlags =
    CAD_FEATURE_FACE_SELECT_FEATURE_TAG;
inline constexpr std::uint32_t kFeatureRibValidFlags =
    CAD_FEATURE_RIB_FLAG_OPEN_WEB |
    CAD_FEATURE_RIB_FLAG_SIDE_POSITIVE |
    CAD_FEATURE_RIB_FLAG_SIDE_NEGATIVE;
inline constexpr std::uint32_t kFeatureSplitValidFlags =
    CAD_FEATURE_SPLIT_FLAG_KEEP_NEGATIVE;
inline constexpr double kMaxFeatureDraftAngleDeg = 85.0;

struct FeatureGraphStatus {
    cad_result code = CAD_OK;
    std::string message;

    bool ok() const { return code == CAD_OK; }
    static FeatureGraphStatus success() { return {CAD_OK, {}}; }
    static FeatureGraphStatus error(cad_result c, std::string msg) { return {c, std::move(msg)}; }
};

// Human-readable label for a `cad_feature_op.opcode` value.
const char* feature_graph_opcode_label(std::uint32_t opcode);

// Pure-data command-buffer validator shared by every FeatureGraph backend.
FeatureGraphStatus validate_feature_graph_request(const FeatureGraphRequest& request);

// Shared pure-data frame & 2D profile helpers used by every FeatureGraph backend
// so OCCT and Manifold decode local frames and loop winding identically.
FeatureGraphFrame build_feature_graph_frame(
    const cad_vec3& z_axis,
    const cad_vec3* optional_x_axis);
std::vector<std::uint64_t> compute_profile_loop_offsets(const FeatureGraphRequest& request);
std::vector<std::vector<cad_vec2>> extract_oriented_profile_loops(
    const FeatureGraphRequest& request,
    const cad_feature_op& op,
    const std::vector<std::uint64_t>& loop_offsets);

// Shared pure-data loft helpers so OCCT and Manifold agree identically on section
// station heights, CCW winding, minimum-twist seam alignment, and vertex resampling.
std::vector<double> resolve_loft_stations(
    const FeatureGraphRequest& request,
    const cad_feature_op& op);
std::vector<std::vector<cad_vec2>> extract_loft_section_loops(
    const FeatureGraphRequest& request,
    const cad_feature_op& op,
    const std::vector<std::uint64_t>& loop_offsets);
std::vector<std::vector<cad_vec2>> align_loft_sections_cyclic(
    const std::vector<std::vector<cad_vec2>>& sections);
std::vector<std::vector<cad_vec2>> align_and_resample_loft_sections(
    const std::vector<std::vector<cad_vec2>>& sections);

// Shared pure-data hole meridian profile helper so OCCT native, Manifold native, and
// browser manifold-preview.wasm revolve identical counterbore and countersink cutters.
std::vector<cad_vec2> build_hole_meridian_profile(const cad_feature_op& op);

// The (u, radius) points of a variable fillet's law.
std::vector<cad_vec2> extract_fillet_radius_law(
    const FeatureGraphRequest& request,
    const cad_feature_op& op,
    const std::vector<std::uint64_t>& loop_offsets);

// Shared pure-data sweep helpers so OCCT and Manifold agree on 3D spine waypoints,
// parallel-transport (Bishop) frames, axis-locked helical meridian frames, closed-loop
// twist closure, and miter-plane half-angle cross-section projection at every interior bend.
std::vector<cad_vec3> extract_sweep_path_points(
    const FeatureGraphRequest& request,
    const cad_feature_op& op);
std::vector<FeatureGraphSweepFrame> compute_sweep_frames(
    const std::vector<cad_vec3>& points,
    const cad_vec3* optional_x_axis,
    bool closed);
std::vector<FeatureGraphSweepFrame> compute_sweep_frames_for_op(
    const std::vector<cad_vec3>& points,
    const cad_feature_op& op);

// Shared pure-data circular pattern helpers so OCCT and Manifold compute identical
// angular stepping and 3D rigid transforms for every pattern instance.
cad_vec3 resolve_circular_pattern_radial(
    const cad_vec3& unit_axis,
    const cad_vec3& optional_radial);
double compute_circular_pattern_step_deg(
    std::uint32_t count,
    double angle_deg);
FeatureGraphRigidTransform compute_circular_pattern_instance_transform(
    const cad_vec3& origin,
    const cad_vec3& unit_axis,
    const cad_vec3& unit_radial,
    double angle_rad,
    double radius,
    bool orient);

// Shared pure-data mirror & 2D polygon offset helpers so OCCT and Manifold
// agree identically on mirror planes and drafted extrusion top cross-sections.
cad_vec3 mirror_point_across_plane(
    const cad_vec3& pt,
    const cad_vec3& plane_origin,
    const cad_vec3& unit_normal);
FeatureGraphRigidTransform compute_mirror_transform(
    const cad_vec3& plane_origin,
    const cad_vec3& unit_normal);
bool offset_polygon_loop_2d(
    const std::vector<cad_vec2>& loop,
    double signed_offset,
    std::vector<cad_vec2>& out_loop);

// Shared pure-data structural rib helpers so OCCT native, Manifold native, and
// browser manifold-preview.wasm produce identical 2D thickened strips and
// extrusion frames for both closed gusset ribs and open-polyline web ribs.
struct FeatureGraphRibGeometry {
    std::vector<std::vector<cad_vec2>> loops;
    cad_vec3 origin;
    FeatureGraphFrame frame;
    double height = 0.0;
    double draft_deg = 0.0;
};

bool thicken_open_polyline_2d(
    const std::vector<cad_vec2>& polyline,
    double left_offset,
    double right_offset,
    std::vector<cad_vec2>& out_ccw_loop);
bool resolve_rib_geometry(
    const FeatureGraphRequest& request,
    const cad_feature_op& op,
    const std::vector<std::uint64_t>& loop_offsets,
    FeatureGraphRibGeometry& out_geom,
    std::string& out_error);

// Evaluated mesh output for mesh/CSG FeatureGraph executors (e.g. Manifold).
struct FeatureGraphMeshOutput {
    std::vector<cad_vec3> vertices;
    std::vector<cad_vec3> normals;
    std::vector<std::uint32_t> indices;
    // Same meaning as on tessellated B-Rep meshes: `indices` grouped by CAD face, and two endpoints
    // plus one edge number per sharp segment.
    std::vector<cad_mesh_face_range> face_ranges;
    std::vector<cad_vec3> edge_segment_endpoints;
    std::vector<std::uint32_t> edge_segment_ids;
    cad_feature_mesh_summary summary = {
        {{0.0, 0.0, 0.0}, {0.0, 0.0, 0.0}},
        0.0,
        0u,
        0u,
        0u,
        0u
    };
};

// Abstract mesh-backend executor interface consuming the exact same
// FeatureGraphRequest command buffer as FeatureGraphExecutor.
class FeatureGraphMeshExecutor {
public:
    virtual ~FeatureGraphMeshExecutor() = default;
    virtual const char* backend_name() const = 0;
    virtual FeatureGraphStatus execute_mesh(
        const FeatureGraphRequest& request,
        std::uint32_t circular_segments,
        FeatureGraphMeshOutput& out) const = 0;
};

// The op results of the last successful Manifold run, for `execute_mesh_cached`. Not thread safe.
class ManifoldFeatureGraphCache {
public:
    ManifoldFeatureGraphCache();
    ~ManifoldFeatureGraphCache();
    ManifoldFeatureGraphCache(const ManifoldFeatureGraphCache&) = delete;
    ManifoldFeatureGraphCache& operator=(const ManifoldFeatureGraphCache&) = delete;

    void clear();

private:
    friend class ManifoldFeatureGraphExecutor;
    struct Run;
    std::unique_ptr<Run> last_run_;
};

// Fast-preview Manifold CSG mesh FeatureGraph executor.
// Consumes the exact same flat `cad_feature_op` buffer and validator as
// `OcctFeatureGraphExecutor`, producing a watertight indexed triangle mesh
// with zero OCCT allocations.
class ManifoldFeatureGraphExecutor final : public FeatureGraphMeshExecutor {
public:
    static constexpr std::uint32_t kDefaultCircularSegments = 64u;
    static constexpr std::uint32_t kPreviewCircularSegments = 20u;
    static constexpr std::uint32_t kQualityCircularSegments = 48u;
    static constexpr std::uint32_t kMinCircularSegments = 3u;
    static constexpr std::uint32_t kMaxCircularSegments = 4096u;

    const char* backend_name() const override { return "manifold"; }
    FeatureGraphStatus execute_mesh(
        const FeatureGraphRequest& request,
        std::uint32_t circular_segments,
        FeatureGraphMeshOutput& out) const override;
    // The same mesh, bit for bit, executing only the ops after the leading ones `cache` already has.
    // The cache takes over this run's results if it succeeds and stays as it was if it fails.
    FeatureGraphStatus execute_mesh_cached(
        const FeatureGraphRequest& request,
        std::uint32_t circular_segments,
        ManifoldFeatureGraphCache& cache,
        FeatureGraphMeshOutput& out,
        cad_manifold_cache_stats& out_stats) const;

private:
    static FeatureGraphStatus run(
        const FeatureGraphRequest& request,
        std::uint32_t circular_segments,
        ManifoldFeatureGraphCache* cache,
        FeatureGraphMeshOutput& out,
        cad_manifold_cache_stats& out_stats);
};

} // namespace cadkit
