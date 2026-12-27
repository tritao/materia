// Zero-OCCT WebAssembly entry point for Materia's Manifold FeatureGraph backend.
// Links directly against vendored elalish/manifold v3.5.5,
// core/cadkit/core/src/feature_graph_common.cpp, and
// core/cadkit/core/src/manifold_feature_graph.cpp with MANIFOLD_PAR=-1.

#include "feature_graph_common.hpp"

#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

static_assert(sizeof(cad_feature_op) == 128, "cad_feature_op must remain fixed 128-byte POD");

namespace {

std::string g_last_error;
std::vector<float> g_positions;
std::vector<float> g_normals;
std::vector<std::uint32_t> g_indices;

} // namespace

struct mw_mesh_meta {
    std::uint32_t vertex_count;
    std::uint32_t triangle_count;
    std::uint32_t index_count;
    std::uint32_t watertight;
    std::uint32_t skipped_brep_ops;
    std::uint32_t positions_ptr;
    std::uint32_t normals_ptr;
    std::uint32_t indices_ptr;
    double volume;
    double min_x;
    double min_y;
    double min_z;
    double max_x;
    double max_y;
    double max_z;
};

static_assert(sizeof(mw_mesh_meta) == 88, "mw_mesh_meta must remain 88 bytes");

#define MW_EXPORT(name) __attribute__((export_name(name)))

extern "C" {

MW_EXPORT("mw_alloc")
void* mw_alloc(std::uint32_t size) {
    return std::malloc(size == 0u ? 1u : static_cast<std::size_t>(size));
}

MW_EXPORT("mw_free")
void mw_free(void* ptr) {
    std::free(ptr);
}

MW_EXPORT("mw_op_stride")
std::uint32_t mw_op_stride() {
    return static_cast<std::uint32_t>(sizeof(cad_feature_op));
}

MW_EXPORT("mw_release_mesh")
void mw_release_mesh() {
    std::vector<float>().swap(g_positions);
    std::vector<float>().swap(g_normals);
    std::vector<std::uint32_t>().swap(g_indices);
}

MW_EXPORT("mw_last_error")
const char* mw_last_error() {
    return g_last_error.c_str();
}

MW_EXPORT("mw_execute_feature_graph_with_meshes")
std::int32_t mw_execute_feature_graph_with_meshes(
    const cad_feature_op* ops_ptr,
    std::uint32_t op_count,
    const double* profile_xy_ptr,
    std::uint32_t profile_xy_count,
    const std::uint32_t* profile_loop_counts_ptr,
    std::uint32_t profile_loop_count,
    const double* profile_loop_z_ptr,
    std::uint32_t profile_loop_z_count,
    const double* path_xyz_ptr,
    std::uint32_t path_xyz_count,
    const double* input_mesh_xyz_ptr,
    std::uint32_t input_mesh_xyz_count,
    const std::uint32_t* input_mesh_indices_ptr,
    std::uint32_t input_mesh_index_count,
    std::int32_t output_op_index,
    std::uint32_t flags,
    std::uint32_t circular_segments,
    mw_mesh_meta* out_meta_ptr) {
    g_last_error.clear();
    if (out_meta_ptr == nullptr) {
        g_last_error = "out_meta_ptr must not be null";
        return static_cast<std::int32_t>(CAD_ERROR_INVALID_ARGUMENT);
    }
    std::memset(out_meta_ptr, 0, sizeof(mw_mesh_meta));

    cadkit::FeatureGraphRequest request;
    request.ops = ops_ptr;
    request.op_count = op_count;
    request.profile_xy = profile_xy_ptr;
    request.profile_xy_count = profile_xy_count;
    request.profile_loop_counts = profile_loop_counts_ptr;
    request.profile_loop_count = profile_loop_count;
    request.profile_loop_z = profile_loop_z_ptr;
    request.profile_loop_z_count = profile_loop_z_count;
    request.path_xyz = path_xyz_ptr;
    request.path_xyz_count = path_xyz_count;
    request.input_mesh_xyz = input_mesh_xyz_ptr;
    request.input_mesh_xyz_count = input_mesh_xyz_count;
    request.input_mesh_indices = input_mesh_indices_ptr;
    request.input_mesh_index_count = input_mesh_index_count;
    request.output_op_index = output_op_index;
    request.flags = flags;

    cadkit::FeatureGraphMeshOutput output;
    const cadkit::ManifoldFeatureGraphExecutor executor;
    const auto status = executor.execute_mesh(request, circular_segments, output);
    if (!status.ok()) {
        g_last_error = status.message;
        return static_cast<std::int32_t>(status.code);
    }

    const std::size_t vcount = output.vertices.size();
    const std::size_t icount = output.indices.size();
    g_positions.resize(vcount * 3u);
    g_normals.resize(vcount * 3u);
    for (std::size_t i = 0; i < vcount; ++i) {
        g_positions[i * 3u + 0u] = static_cast<float>(output.vertices[i].x);
        g_positions[i * 3u + 1u] = static_cast<float>(output.vertices[i].y);
        g_positions[i * 3u + 2u] = static_cast<float>(output.vertices[i].z);
        g_normals[i * 3u + 0u] = static_cast<float>(output.normals[i].x);
        g_normals[i * 3u + 1u] = static_cast<float>(output.normals[i].y);
        g_normals[i * 3u + 2u] = static_cast<float>(output.normals[i].z);
    }
    g_indices = std::move(output.indices);

    out_meta_ptr->vertex_count = static_cast<std::uint32_t>(vcount);
    out_meta_ptr->triangle_count = output.summary.triangle_count;
    out_meta_ptr->index_count = static_cast<std::uint32_t>(icount);
    out_meta_ptr->watertight = output.summary.watertight;
    out_meta_ptr->skipped_brep_ops = output.summary.skipped_brep_ops;
    out_meta_ptr->positions_ptr = static_cast<std::uint32_t>(reinterpret_cast<std::uintptr_t>(g_positions.data()));
    out_meta_ptr->normals_ptr = static_cast<std::uint32_t>(reinterpret_cast<std::uintptr_t>(g_normals.data()));
    out_meta_ptr->indices_ptr = static_cast<std::uint32_t>(reinterpret_cast<std::uintptr_t>(g_indices.data()));
    out_meta_ptr->volume = output.summary.volume;
    out_meta_ptr->min_x = output.summary.bounds.min.x;
    out_meta_ptr->min_y = output.summary.bounds.min.y;
    out_meta_ptr->min_z = output.summary.bounds.min.z;
    out_meta_ptr->max_x = output.summary.bounds.max.x;
    out_meta_ptr->max_y = output.summary.bounds.max.y;
    out_meta_ptr->max_z = output.summary.bounds.max.z;
    return static_cast<std::int32_t>(CAD_OK);
}

MW_EXPORT("mw_execute_feature_graph")
std::int32_t mw_execute_feature_graph(
    const cad_feature_op* ops_ptr,
    std::uint32_t op_count,
    const double* profile_xy_ptr,
    std::uint32_t profile_xy_count,
    const std::uint32_t* profile_loop_counts_ptr,
    std::uint32_t profile_loop_count,
    const double* profile_loop_z_ptr,
    std::uint32_t profile_loop_z_count,
    const double* path_xyz_ptr,
    std::uint32_t path_xyz_count,
    std::int32_t output_op_index,
    std::uint32_t flags,
    std::uint32_t circular_segments,
    mw_mesh_meta* out_meta_ptr) {
    return mw_execute_feature_graph_with_meshes(
        ops_ptr,
        op_count,
        profile_xy_ptr,
        profile_xy_count,
        profile_loop_counts_ptr,
        profile_loop_count,
        profile_loop_z_ptr,
        profile_loop_z_count,
        path_xyz_ptr,
        path_xyz_count,
        nullptr,
        0u,
        nullptr,
        0u,
        output_op_index,
        flags,
        circular_segments,
        out_meta_ptr);
}

} // extern "C"
