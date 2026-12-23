#include "cadkit_internal.hpp"
#include <BRepAdaptor_Curve.hxx>
#include <BRepAdaptor_Surface.hxx>
#include <BRepMesh_IncrementalMesh.hxx>
#include <GCPnts_QuasiUniformDeflection.hxx>
#include <Poly_PolygonOnTriangulation.hxx>
#include <Poly_Triangulation.hxx>
#include <BRep_Tool.hxx>
#include <cerrno>
#include <cstdlib>
#include <ctime>
#include <gp_Pnt.hxx>
#include <gp_Vec.hxx>
#include <GeomAbs_CurveType.hxx>
#include <GeomAbs_SurfaceType.hxx>
#include <Geom_Surface.hxx>
#include <NCollection_IndexedMap.hxx>
#include <Standard_Failure.hxx>
#include <TopAbs_Orientation.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp_Explorer.hxx>
#include <TopLoc_Location.hxx>
#include <TopExp.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Shape.hxx>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <exception>
#include <limits>
#include <mutex>
#include <new>
#include <optional>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

using namespace cadkit_internal;

namespace cadkit_internal {

cad_result insert_mesh(MeshData mesh, cad_mesh* out_mesh) {
    if (out_mesh == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_mesh must not be null");
    }

    std::lock_guard lock(g_meshes_mutex);
    try {
        std::uint16_t slot = 0;
        if (!g_free_mesh_slots.empty()) {
            slot = g_free_mesh_slots.back();
            g_free_mesh_slots.pop_back();
            auto& entry = g_meshes[slot - 1];
            entry.mesh.emplace(std::move(mesh));
            *out_mesh = encode_handle(HandleKind::Mesh, slot, entry.generation);
            return CAD_OK;
        }

        if (g_meshes.size() >= kSlotMask) {
            return fail(CAD_ERROR_OUT_OF_MEMORY, "mesh handle table is full");
        }

        g_meshes.emplace_back();
        auto& entry = g_meshes.back();
        entry.mesh.emplace(std::move(mesh));
        slot = static_cast<std::uint16_t>(g_meshes.size());
        *out_mesh = encode_handle(HandleKind::Mesh, slot, entry.generation);
        return CAD_OK;
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

cad_result build_mesh(
    const TopoDS_Shape& shape,
    const cad_mesh_options& options,
    MeshData& out_mesh) {
    BRepMesh_IncrementalMesh mesher(
        shape,
        options.linear_deflection,
        false,
        options.angular_deflection,
        false);
    if (!mesher.IsDone()) {
        return fail(CAD_ERROR_OPERATION_FAILED, "OCCT tessellation did not complete");
    }

    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> face_map;
    TopExp::MapShapes(shape, TopAbs_FACE, face_map);

    for (TopExp_Explorer explorer(shape, TopAbs_FACE); explorer.More(); explorer.Next()) {
        const auto face = TopoDS::Face(explorer.Current());
        const auto face_index = face_map.FindIndex(face);
        if (face_index <= 0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "tessellated face is missing from topology map");
        }

        const auto first_index = out_mesh.indices.size();
        TopLoc_Location location;
        const auto& triangulation = BRep_Tool::Triangulation(face, location);
        if (triangulation.IsNull() || !triangulation->HasGeometry()) {
            out_mesh.face_ranges.push_back({
                static_cast<std::uint32_t>(face_index - 1),
                static_cast<std::uint32_t>(first_index),
                0u});
            continue;
        }

        const auto location_transform = location.Transformation();

        // Curved faces are shaded from the surface itself: each vertex takes the surface normal at
        // its own parameters, so shading is smooth across the facets. Planar faces keep the flat
        // triangle normal, which is already exact for them.
        TopLoc_Location surface_location;
        occ::handle<Geom_Surface> surface;
        if (triangulation->HasUVNodes() &&
            BRepAdaptor_Surface(face, false).GetType() != GeomAbs_Plane) {
            surface = BRep_Tool::Surface(face, surface_location);
        }
        const bool smooth = !surface.IsNull();
        std::vector<gp_Vec> node_normals(smooth ? triangulation->NbNodes() : 0);
        // 0: not evaluated yet, 1: usable, 2: undefined here, as at a pole or apex.
        std::vector<char> node_state(node_normals.size(), 0);
        const auto surface_normal = [&](int node) -> const gp_Vec* {
            auto& state = node_state[static_cast<std::size_t>(node - 1)];
            if (state == 0) {
                state = 2;
                try {
                    const auto uv = triangulation->UVNode(node);
                    gp_Pnt point;
                    gp_Vec derivative_u;
                    gp_Vec derivative_v;
                    surface->D1(uv.X(), uv.Y(), point, derivative_u, derivative_v);
                    derivative_u.Transform(surface_location.Transformation());
                    derivative_v.Transform(surface_location.Transformation());
                    const auto length_u = derivative_u.Magnitude();
                    const auto length_v = derivative_v.Magnitude();
                    auto direction = derivative_u.Crossed(derivative_v);
                    if (length_u > 1e-12 && length_v > 1e-12 &&
                        direction.Magnitude() > 1e-9 * length_u * length_v) {
                        direction.Normalize();
                        if (std::isfinite(direction.X()) && std::isfinite(direction.Y()) &&
                            std::isfinite(direction.Z())) {
                            node_normals[static_cast<std::size_t>(node - 1)] = direction;
                            state = 1;
                        }
                    }
                } catch (const Standard_Failure&) {
                    state = 2;
                }
            }
            return state == 1 ? &node_normals[static_cast<std::size_t>(node - 1)] : nullptr;
        };

        for (int triangle_index = 1;
             triangle_index <= triangulation->NbTriangles();
             ++triangle_index) {
            int node1 = 0;
            int node2 = 0;
            int node3 = 0;
            triangulation->Triangle(triangle_index).Get(node1, node2, node3);

            gp_Pnt point1 = triangulation->Node(node1);
            gp_Pnt point2 = triangulation->Node(node2);
            gp_Pnt point3 = triangulation->Node(node3);
            point1.Transform(location_transform);
            point2.Transform(location_transform);
            point3.Transform(location_transform);

            if (face.Orientation() == TopAbs_REVERSED) {
                std::swap(point2, point3);
                std::swap(node2, node3);
            }

            const gp_Vec edge1(point1, point2);
            const gp_Vec edge2(point1, point3);
            auto normal = edge1.Crossed(edge2);
            if (normal.SquareMagnitude() <= 1e-30) {
                continue;
            }
            normal.Normalize();

            if (out_mesh.vertices.size() >
                std::numeric_limits<std::uint32_t>::max() - 3u) {
                return fail(CAD_ERROR_OPERATION_FAILED, "mesh exceeds 32-bit index range");
            }

            // The surface gives the direction at each vertex and the triangle gives the sign, so
            // a face's orientation cannot flip the shading. Where the surface normal is undefined,
            // or disagrees with the triangle by more than about 75 degrees, the flat normal stays.
            gp_Vec vertex_normals[3] = {normal, normal, normal};
            if (smooth) {
                const int nodes[3] = {node1, node2, node3};
                for (int corner = 0; corner < 3; ++corner) {
                    const auto* direction = surface_normal(nodes[corner]);
                    if (direction == nullptr) {
                        continue;
                    }
                    const auto alignment = direction->Dot(normal);
                    if (std::abs(alignment) >= 0.25) {
                        vertex_normals[corner] = alignment < 0.0 ? direction->Reversed() : *direction;
                    }
                }
            }

            const auto first_index = static_cast<std::uint32_t>(out_mesh.vertices.size());
            out_mesh.vertices.push_back({point1.X(), point1.Y(), point1.Z()});
            out_mesh.vertices.push_back({point2.X(), point2.Y(), point2.Z()});
            out_mesh.vertices.push_back({point3.X(), point3.Y(), point3.Z()});
            for (const auto& vertex_normal : vertex_normals) {
                out_mesh.normals.push_back({vertex_normal.X(), vertex_normal.Y(), vertex_normal.Z()});
            }
            out_mesh.indices.push_back(first_index);
            out_mesh.indices.push_back(first_index + 1u);
            out_mesh.indices.push_back(first_index + 2u);
        }

        const auto face_index_count = out_mesh.indices.size() - first_index;
        if (face_index_count > std::numeric_limits<std::uint32_t>::max()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "mesh face range exceeds 32-bit index range");
        }
        out_mesh.face_ranges.push_back({
            static_cast<std::uint32_t>(face_index - 1),
            static_cast<std::uint32_t>(first_index),
            static_cast<std::uint32_t>(face_index_count)});
    }

    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> edge_map;
    TopExp::MapShapes(shape, TopAbs_EDGE, edge_map);
    for (int edge_index = 1; edge_index <= edge_map.Extent(); ++edge_index) {
        const auto edge = TopoDS::Edge(edge_map(edge_index));
        occ::handle<Poly_PolygonOnTriangulation> polygon;
        occ::handle<Poly_Triangulation> triangulation;
        TopLoc_Location location;
        BRep_Tool::PolygonOnTriangulation(edge, polygon, triangulation, location);
        if (polygon.IsNull() || triangulation.IsNull()) {
            BRepAdaptor_Curve curve(edge);
            GCPnts_QuasiUniformDeflection points(curve, options.linear_deflection);
            if (points.IsDone()) {
                for (int point_index = 1; point_index < points.NbPoints(); ++point_index) {
                    const auto first = points.Value(point_index);
                    const auto second = points.Value(point_index + 1);
                    if (first.SquareDistance(second) <= 1e-18)
                        continue;
                    out_mesh.edge_segment_endpoints.push_back({first.X(), first.Y(), first.Z()});
                    out_mesh.edge_segment_endpoints.push_back({second.X(), second.Y(), second.Z()});
                    out_mesh.edge_segment_ids.push_back(static_cast<std::uint32_t>(edge_index - 1));
                }
            }
            continue;
        }
        const auto transform = location.Transformation();
        for (int node_index = 1; node_index < polygon->NbNodes(); ++node_index) {
            auto first = triangulation->Node(polygon->Node(node_index));
            auto second = triangulation->Node(polygon->Node(node_index + 1));
            first.Transform(transform);
            second.Transform(transform);
            if (first.SquareDistance(second) <= 1e-18)
                continue;
            out_mesh.edge_segment_endpoints.push_back({first.X(), first.Y(), first.Z()});
            out_mesh.edge_segment_endpoints.push_back({second.X(), second.Y(), second.Z()});
            out_mesh.edge_segment_ids.push_back(static_cast<std::uint32_t>(edge_index - 1));
        }
    }

    if (out_mesh.vertices.empty()) {
        return fail(CAD_ERROR_OPERATION_FAILED, "shape produced no triangles");
    }
    return CAD_OK;
}

template <typename Value, typename Values>
cad_result copy_mesh_values(
    cad_mesh handle,
    Value* output,
    std::uint32_t capacity,
    Values values) {
    std::lock_guard lock(g_meshes_mutex);
    auto* entry = lookup_mesh_locked(handle);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "mesh handle is invalid or stale");
    }

    const auto& source = values(*entry->mesh);
    if (source.size() > std::numeric_limits<std::uint32_t>::max()) {
        return fail(CAD_ERROR_OPERATION_FAILED, "mesh buffer exceeds 32-bit count range");
    }
    if (capacity < source.size()) {
        return fail(CAD_ERROR_BUFFER_TOO_SMALL, "mesh output buffer is too small");
    }
    if (!source.empty() && output == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "mesh output buffer must not be null");
    }

    if (!source.empty()) {
        std::copy(source.begin(), source.end(), output);
    }
    return CAD_OK;
}

template <typename Value, typename Values>
cad_result copy_mesh_bytes(
    cad_mesh handle,
    std::uint8_t* output,
    std::uint32_t* byte_capacity,
    Values values) {
    if (byte_capacity == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "byte_capacity must not be null");
    }

    std::lock_guard lock(g_meshes_mutex);
    auto* entry = lookup_mesh_locked(handle);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "mesh handle is invalid or stale");
    }

    const auto& source = values(*entry->mesh);
    if (source.size() > std::numeric_limits<std::uint32_t>::max() / sizeof(Value)) {
        return fail(CAD_ERROR_OPERATION_FAILED, "mesh byte buffer exceeds 32-bit range");
    }
    const auto required = static_cast<std::uint32_t>(source.size() * sizeof(Value));
    const auto capacity = *byte_capacity;
    *byte_capacity = required;
    if (capacity < required || (required != 0 && output == nullptr)) {
        return fail(CAD_ERROR_BUFFER_TOO_SMALL, "mesh byte output buffer is too small");
    }
    if (required != 0) {
        std::memcpy(output, source.data(), required);
    }
    return CAD_OK;
}

template <typename Values>
cad_result mesh_value_count(
    cad_mesh handle,
    std::uint32_t* out_count,
    Values values) {
    if (out_count == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_count must not be null");
    }

    std::lock_guard lock(g_meshes_mutex);
    auto* entry = lookup_mesh_locked(handle);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "mesh handle is invalid or stale");
    }

    const auto& source = values(*entry->mesh);
    if (source.size() > std::numeric_limits<std::uint32_t>::max()) {
        return fail(CAD_ERROR_OPERATION_FAILED, "mesh buffer exceeds 32-bit count range");
    }
    *out_count = static_cast<std::uint32_t>(source.size());
    return CAD_OK;
}

} // namespace cadkit_internal

extern "C" CADKIT_API cad_result cad_shape_tessellate(
    cad_shape shape,
    const cad_mesh_options* options,
    cad_mesh* out_mesh) {
    clear_error();
    if (out_mesh == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_mesh must not be null");
    }
    *out_mesh = 0;

    const cad_mesh_options default_options{0.1, 0.5};
    const auto& effective_options = options == nullptr ? default_options : *options;
    if (!std::isfinite(effective_options.linear_deflection) ||
        !std::isfinite(effective_options.angular_deflection) ||
        effective_options.linear_deflection <= 0.0 ||
        effective_options.angular_deflection <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "mesh options must be finite and positive");
    }

    TopoDS_Shape source;
    const auto copy_result = copy_shape(shape, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        MeshData mesh;
        const auto build_result = build_mesh(source, effective_options, mesh);
        if (build_result != CAD_OK) {
            return build_result;
        }
        return insert_mesh(std::move(mesh), out_mesh);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_mesh_vertex_count(
    cad_mesh mesh,
    std::uint32_t* out_count) {
    clear_error();
    return mesh_value_count(mesh, out_count, [](const MeshData& value) -> const auto& {
        return value.vertices;
    });
}

extern "C" CADKIT_API cad_result cad_mesh_index_count(
    cad_mesh mesh,
    std::uint32_t* out_count) {
    clear_error();
    return mesh_value_count(mesh, out_count, [](const MeshData& value) -> const auto& {
        return value.indices;
    });
}

extern "C" CADKIT_API cad_result cad_mesh_face_range_count(
    cad_mesh mesh,
    std::uint32_t* out_count) {
    clear_error();
    return mesh_value_count(mesh, out_count, [](const MeshData& value) -> const auto& {
        return value.face_ranges;
    });
}

extern "C" CADKIT_API cad_result cad_mesh_face_range_at(
    cad_mesh mesh,
    std::uint32_t index,
    cad_mesh_face_range* out_range) {
    clear_error();
    if (out_range == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_range must not be null");
    }
    *out_range = {};

    std::lock_guard lock(g_meshes_mutex);
    auto* entry = lookup_mesh_locked(mesh);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "mesh handle is invalid or stale");
    }
    if (index >= entry->mesh->face_ranges.size()) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "mesh face range index is out of range");
    }
    *out_range = entry->mesh->face_ranges[index];
    return CAD_OK;
}

extern "C" CADKIT_API cad_result cad_mesh_copy_face_ranges(
    cad_mesh mesh,
    cad_mesh_face_range* output,
    std::uint32_t capacity) {
    clear_error();
    return copy_mesh_values(mesh, output, capacity, [](const MeshData& value) -> const auto& {
        return value.face_ranges;
    });
}

extern "C" CADKIT_API cad_result cad_mesh_copy_vertices(
    cad_mesh mesh,
    cad_vec3* output,
    std::uint32_t capacity) {
    clear_error();
    return copy_mesh_values(mesh, output, capacity, [](const MeshData& value) -> const auto& {
        return value.vertices;
    });
}

extern "C" CADKIT_API cad_result cad_mesh_copy_normals(
    cad_mesh mesh,
    cad_vec3* output,
    std::uint32_t capacity) {
    clear_error();
    return copy_mesh_values(mesh, output, capacity, [](const MeshData& value) -> const auto& {
        return value.normals;
    });
}

extern "C" CADKIT_API cad_result cad_mesh_copy_indices(
    cad_mesh mesh,
    std::uint32_t* output,
    std::uint32_t capacity) {
    clear_error();
    return copy_mesh_values(mesh, output, capacity, [](const MeshData& value) -> const auto& {
        return value.indices;
    });
}

extern "C" CADKIT_API cad_result cad_mesh_copy_vertices_bytes(
    cad_mesh mesh,
    std::uint8_t* output,
    std::uint32_t* byte_capacity) {
    clear_error();
    return copy_mesh_bytes<cad_vec3>(mesh, output, byte_capacity, [](const MeshData& value) -> const auto& {
        return value.vertices;
    });
}

extern "C" CADKIT_API cad_result cad_mesh_copy_normals_bytes(
    cad_mesh mesh,
    std::uint8_t* output,
    std::uint32_t* byte_capacity) {
    clear_error();
    return copy_mesh_bytes<cad_vec3>(mesh, output, byte_capacity, [](const MeshData& value) -> const auto& {
        return value.normals;
    });
}

extern "C" CADKIT_API cad_result cad_mesh_copy_indices_bytes(
    cad_mesh mesh,
    std::uint8_t* output,
    std::uint32_t* byte_capacity) {
    clear_error();
    return copy_mesh_bytes<std::uint32_t>(mesh, output, byte_capacity, [](const MeshData& value) -> const auto& {
        return value.indices;
    });
}

extern "C" CADKIT_API cad_result cad_mesh_copy_edge_segments_bytes(
    cad_mesh mesh,
    std::uint8_t* output,
    std::uint32_t* byte_capacity) {
    clear_error();
    return copy_mesh_bytes<cad_vec3>(mesh, output, byte_capacity, [](const MeshData& value) -> const auto& {
        return value.edge_segment_endpoints;
    });
}

extern "C" CADKIT_API cad_result cad_mesh_copy_edge_ids_bytes(
    cad_mesh mesh,
    std::uint8_t* output,
    std::uint32_t* byte_capacity) {
    clear_error();
    return copy_mesh_bytes<std::uint32_t>(mesh, output, byte_capacity, [](const MeshData& value) -> const auto& {
        return value.edge_segment_ids;
    });
}
