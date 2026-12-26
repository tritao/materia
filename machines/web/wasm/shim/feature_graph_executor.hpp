#pragma once

// Zero-OCCT wasm32 shim for core/cadkit/core/src/manifold_feature_graph.cpp.
// Exposes only the pure-data FeatureGraph mesh executor types and helpers
// without pulling in any OpenCASCADE headers.

#include "cadkit.h"

#include <cstdint>
#include <string>
#include <vector>

namespace cadkit {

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

struct FeatureGraphStatus {
    cad_result code = CAD_OK;
    std::string message;

    bool ok() const { return code == CAD_OK; }
    static FeatureGraphStatus success() { return {CAD_OK, {}}; }
    static FeatureGraphStatus error(cad_result c, std::string msg) { return {c, std::move(msg)}; }
};

FeatureGraphStatus validate_feature_graph_request(const FeatureGraphRequest& request);

FeatureGraphFrame build_feature_graph_frame(
    const cad_vec3& z_axis,
    const cad_vec3* optional_x_axis);

std::vector<std::uint64_t> compute_profile_loop_offsets(const FeatureGraphRequest& request);

std::vector<std::vector<cad_vec2>> extract_oriented_profile_loops(
    const FeatureGraphRequest& request,
    const cad_feature_op& op,
    const std::vector<std::uint64_t>& loop_offsets);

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

class FeatureGraphMeshExecutor {
public:
    virtual ~FeatureGraphMeshExecutor() = default;
    virtual const char* backend_name() const = 0;
    virtual FeatureGraphStatus execute_mesh(
        const FeatureGraphRequest& request,
        std::uint32_t circular_segments,
        FeatureGraphMeshOutput& out) const = 0;
};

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
