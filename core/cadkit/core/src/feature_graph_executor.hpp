#pragma once

#include "cadkit.h"
#include "naming.hpp"

#include <TopoDS_Shape.hxx>

#include <cstdint>
#include <string>
#include <vector>

namespace cadkit {

// Backend-agnostic FeatureGraph batch execution request.
// Consumed identically by the OCCT B-Rep executor today and future alternate
// executors (such as a Manifold mesh/boolean backend) without changing callers.
struct FeatureGraphRequest {
    const cad_feature_op* ops = nullptr;
    std::uint32_t op_count = 0;
    const double* profile_xy = nullptr;
    std::uint32_t profile_xy_count = 0;
    const std::uint32_t* profile_loop_counts = nullptr;
    std::uint32_t profile_loop_count = 0;
    std::vector<std::string> feature_tags;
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

inline constexpr std::uint32_t kMaxFeaturePatternInstances = 256u;

// Evaluated B-Rep output, RAII-owned inside C++ until explicitly inserted into
// the handle table. Intermediate op shapes never leave the executor.
struct FeatureGraphOutput {
    TopoDS_Shape shape;
    cadkit_naming::ElementMapPtr names;
    cad_bounds bounds = {{0.0, 0.0, 0.0}, {0.0, 0.0, 0.0}};
    bool has_bounds = false;
    std::vector<cadkit_naming::NamedShape> exported;
};

struct FeatureGraphStatus {
    cad_result code = CAD_OK;
    std::string message;

    bool ok() const { return code == CAD_OK; }
    static FeatureGraphStatus success() { return {CAD_OK, {}}; }
    static FeatureGraphStatus error(cad_result c, std::string msg) { return {c, std::move(msg)}; }
};

// Abstract backend executor interface for flat POD FeatureGraph batches.
class FeatureGraphExecutor {
public:
    virtual ~FeatureGraphExecutor() = default;
    virtual const char* backend_name() const = 0;
    virtual FeatureGraphStatus execute(const FeatureGraphRequest& request, FeatureGraphOutput& out) const = 0;
};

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

// Production OCCT B-Rep FeatureGraph batch executor.
// Keeps every intermediate TopoDS_Shape on the C++ stack/vector (RAII) so zero
// intermediate native handles are allocated or leaked across FFI.
class OcctFeatureGraphExecutor final : public FeatureGraphExecutor {
public:
    const char* backend_name() const override { return "occt"; }
    FeatureGraphStatus execute(const FeatureGraphRequest& request, FeatureGraphOutput& out) const override;
};

// Evaluated mesh output for mesh/CSG FeatureGraph executors (e.g. Manifold).
struct FeatureGraphMeshOutput {
    std::vector<cad_vec3> vertices;
    std::vector<cad_vec3> normals;
    std::vector<std::uint32_t> indices;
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

// Fast-preview Manifold CSG mesh FeatureGraph executor.
// Consumes the exact same flat `cad_feature_op` buffer and validator as
// `OcctFeatureGraphExecutor`, producing a watertight indexed triangle mesh
// with zero OCCT allocations.
class ManifoldFeatureGraphExecutor final : public FeatureGraphMeshExecutor {
public:
    static constexpr std::uint32_t kDefaultCircularSegments = 64u;
    static constexpr std::uint32_t kMinCircularSegments = 3u;
    static constexpr std::uint32_t kMaxCircularSegments = 4096u;

    const char* backend_name() const override { return "manifold"; }
    FeatureGraphStatus execute_mesh(
        const FeatureGraphRequest& request,
        std::uint32_t circular_segments,
        FeatureGraphMeshOutput& out) const override;
};

} // namespace cadkit
