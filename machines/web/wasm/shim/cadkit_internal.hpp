#pragma once

// Zero-OCCT wasm32 shim for cadkit_internal symbols referenced by
// core/cadkit/core/src/manifold_feature_graph.cpp.

#include "cadkit.h"

#include <cstdint>
#include <exception>
#include <vector>

namespace cadkit_internal {

struct MeshData {
    std::vector<cad_vec3> vertices;
    std::vector<cad_vec3> normals;
    std::vector<std::uint32_t> indices;
};

void clear_error();
cad_result fail(cad_result code, const char* message);
cad_result fail(cad_result code, const std::exception& error);
cad_result insert_mesh(MeshData&& mesh, cad_mesh* out_mesh);

} // namespace cadkit_internal
