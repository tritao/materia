#include "cadkit_internal.hpp"
#include <TopoDS_Wire.hxx>
#include <Standard_Version.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRepPrimAPI_MakeCylinder.hxx>
#include <BRepPrimAPI_MakeSphere.hxx>
#include <cerrno>
#include <cstdlib>
#include <ctime>
#include <gp_Dir.hxx>
#include <gp_Pnt.hxx>
#include <Standard_Failure.hxx>
#include <TopAbs_Orientation.hxx>
#include <TopAbs_ShapeEnum.hxx>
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
#include "naming_adapters.hpp"

using namespace cadkit_internal;

namespace cadkit_internal {

namespace {
struct CoreHandleTables {
    std::mutex shapes_mutex;
    std::vector<ShapeEntry> shapes;
    std::vector<std::uint16_t> free_slots;
    std::mutex meshes_mutex;
    std::vector<MeshEntry> meshes;
    std::vector<std::uint16_t> free_mesh_slots;
    std::mutex operations_mutex;
    std::vector<OperationEntry> operations;
    std::vector<std::uint16_t> free_operation_slots;
};

CoreHandleTables& core_handle_tables() {
    static auto* const instance = new CoreHandleTables();
    return *instance;
}
} // namespace

std::mutex& g_shapes_mutex = core_handle_tables().shapes_mutex;
std::vector<ShapeEntry>& g_shapes = core_handle_tables().shapes;
std::vector<std::uint16_t>& g_free_slots = core_handle_tables().free_slots;
std::mutex& g_meshes_mutex = core_handle_tables().meshes_mutex;
std::vector<MeshEntry>& g_meshes = core_handle_tables().meshes;
std::vector<std::uint16_t>& g_free_mesh_slots = core_handle_tables().free_mesh_slots;
std::mutex& g_operations_mutex = core_handle_tables().operations_mutex;
std::vector<OperationEntry>& g_operations = core_handle_tables().operations;
std::vector<std::uint16_t>& g_free_operation_slots = core_handle_tables().free_operation_slots;
thread_local std::string g_last_error;

void clear_error() {
    g_last_error.clear();
}

cad_result fail(cad_result result, const char* message) {
    g_last_error = message;
    return result;
}

cad_result fail(cad_result result, const std::exception& error) {
    g_last_error = error.what();
    return result;
}

cad_result fail_occt(cad_result result, const Standard_Failure& error) {
    g_last_error = error.what();
    if (g_last_error.empty()) {
        g_last_error = "OCCT operation failed";
    }
    return result;
}

ShapeEntry* lookup_locked(cad_shape handle) {
    std::uint16_t slot = 0;
    std::uint16_t generation = 0;
    if (!decode_handle(handle, HandleKind::Shape, slot, generation)) {
        return nullptr;
    }

    const auto index = static_cast<std::size_t>(slot - 1);
    if (index >= g_shapes.size()) {
        return nullptr;
    }

    auto& entry = g_shapes[index];
    if (entry.generation != generation || !entry.shape.has_value()) {
        return nullptr;
    }
    return &entry;
}

MeshEntry* lookup_mesh_locked(cad_mesh handle) {
    std::uint16_t slot = 0;
    std::uint16_t generation = 0;
    if (!decode_handle(handle, HandleKind::Mesh, slot, generation)) {
        return nullptr;
    }

    const auto index = static_cast<std::size_t>(slot - 1);
    if (index >= g_meshes.size()) {
        return nullptr;
    }

    auto& entry = g_meshes[index];
    if (entry.generation != generation || !entry.mesh.has_value()) {
        return nullptr;
    }
    return &entry;
}

OperationEntry* lookup_operation_locked(cad_operation handle) {
    std::uint16_t slot = 0;
    std::uint16_t generation = 0;
    if (!decode_handle(handle, HandleKind::Operation, slot, generation)) {
        return nullptr;
    }

    const auto index = static_cast<std::size_t>(slot - 1);
    if (index >= g_operations.size()) {
        return nullptr;
    }

    auto& entry = g_operations[index];
    if (entry.generation != generation || !entry.operation.has_value()) {
        return nullptr;
    }
    return &entry;
}

cad_result insert_shape(TopoDS_Shape shape, cad_shape* out_shape, naming::ElementMapPtr names, bool valid,
    const cad_bounds* precomputed_bounds) {
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    // The unnamed marker (naming::unnamed_marker) makes an unnamed entry: no names stored.
    const bool unnamed = naming::is_unnamed_marker(names);
    if (unnamed) names = nullptr;

    auto init_spatial = [&](ShapeEntry& entry) {
        entry.spatial = std::make_shared<ShapeSpatialCache>();
        if (precomputed_bounds != nullptr) {
            entry.spatial->optimal_bounds_ready = true;
            entry.spatial->optimal_bounds_void = false;
            entry.spatial->opt_min[0] = precomputed_bounds->min.x;
            entry.spatial->opt_min[1] = precomputed_bounds->min.y;
            entry.spatial->opt_min[2] = precomputed_bounds->min.z;
            entry.spatial->opt_max[0] = precomputed_bounds->max.x;
            entry.spatial->opt_max[1] = precomputed_bounds->max.y;
            entry.spatial->opt_max[2] = precomputed_bounds->max.z;
        }
    };

    std::lock_guard lock(g_shapes_mutex);
    try {
        std::uint16_t slot = 0;
        if (!g_free_slots.empty()) {
            slot = g_free_slots.back();
            g_free_slots.pop_back();
            auto& entry = g_shapes[slot - 1];
            entry.shape.emplace(std::move(shape));
            entry.names = std::move(names);
            init_spatial(entry);
            entry.valid = valid;
            entry.unnamed = unnamed;
            *out_shape = encode_handle(HandleKind::Shape, slot, entry.generation);
            return CAD_OK;
        }

        if (g_shapes.size() >= kSlotMask) {
            return fail(CAD_ERROR_OUT_OF_MEMORY, "shape handle table is full");
        }

        g_shapes.emplace_back();
        auto& entry = g_shapes.back();
        entry.shape.emplace(std::move(shape));
        entry.names = std::move(names);
        init_spatial(entry);
        entry.valid = valid;
        entry.unnamed = unnamed;
        slot = static_cast<std::uint16_t>(g_shapes.size());
        *out_shape = encode_handle(HandleKind::Shape, slot, entry.generation);
        return CAD_OK;
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

cad_result copy_shape(cad_shape handle, TopoDS_Shape& out_shape) {
    std::lock_guard lock(g_shapes_mutex);
    auto* entry = lookup_locked(handle);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "shape handle is invalid or stale");
    }

    try {
        out_shape = *entry->shape;
        return CAD_OK;
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

cad_result copy_shape_spatial(cad_shape handle, TopoDS_Shape& out_shape, std::shared_ptr<ShapeSpatialCache>& out_cache) {
    std::lock_guard lock(g_shapes_mutex);
    auto* entry = lookup_locked(handle);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "shape handle is invalid or stale");
    }

    try {
        out_shape = *entry->shape;
        out_cache = entry->spatial;
        return CAD_OK;
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

// A shape and its names; a shape nothing named gets weak index names now.
// `need_names` false: the caller makes an unnamed result and reads no names, so an unnamed shape is not given index names.
cad_result copy_named_shape(cad_shape handle, naming::NamedShape& out_shape, bool need_names) {
    std::lock_guard lock(g_shapes_mutex);
    auto* entry = lookup_locked(handle);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "shape handle is invalid or stale");
    }

    try {
        if (!entry->names && (need_names || !entry->unnamed)) {
            entry->names = naming::index_names(*entry->shape);
        }
        out_shape.shape = *entry->shape;
        out_shape.names = entry->names;
        out_shape.unnamed = entry->unnamed;
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

// Whether every shape in `handles` was made unnamed (an invalid handle counts as named; the operation reports it).
bool all_unnamed(std::initializer_list<cad_shape> handles) {
    std::lock_guard lock(g_shapes_mutex);
    for (auto handle : handles) {
        auto* entry = lookup_locked(handle);
        if (entry == nullptr || !entry->unnamed) return false;
    }
    return true;
}

void release_shape_locked(cad_shape handle) {
    auto* entry = lookup_locked(handle);
    if (entry == nullptr) {
        return;
    }

    const auto slot = static_cast<std::uint16_t>(handle & kSlotMask);
    entry->shape.reset();
    entry->names.reset();
    entry->spatial.reset();
    entry->unnamed = false;
    if (advance_generation(entry->generation)) {
        g_free_slots.push_back(slot);
    }
}

cad_result copy_operation_result(
    cad_operation handle,
    TopoDS_Shape& out_shape,
    naming::ElementMapPtr* out_names) {
    std::lock_guard lock(g_operations_mutex);
    auto* entry = lookup_operation_locked(handle);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "operation handle is invalid or stale");
    }
    try {
        out_shape = entry->operation->result;
        if (out_names != nullptr) *out_names = entry->operation->result_names;
        return CAD_OK;
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

const std::vector<HistoryRelation>* history_relations(
    const OperationData& operation,
    cad_history_relation relation) {
    switch (relation) {
    case CAD_HISTORY_GENERATED:
        return &operation.generated;
    case CAD_HISTORY_MODIFIED:
        return &operation.modified;
    case CAD_HISTORY_DELETED:
        return &operation.deleted;
    }
    return nullptr;
}

cad_result copy_operation_history_shape(
    cad_operation handle,
    cad_history_relation relation,
    std::uint32_t index,
    bool target,
    TopoDS_Shape& out_shape) {
    std::lock_guard lock(g_operations_mutex);
    auto* entry = lookup_operation_locked(handle);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "operation handle is invalid or stale");
    }
    const auto* relations = history_relations(*entry->operation, relation);
    if (relations == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "history relation is invalid");
    }
    if (target && relation == CAD_HISTORY_DELETED) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "deleted history entries have no target");
    }
    if (index >= relations->size()) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "history index is out of range");
    }

    try {
        out_shape = target ? (*relations)[index].target : (*relations)[index].source;
        return CAD_OK;
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}


cad_result insert_operation(OperationData operation, cad_operation* out_operation) {
    if (out_operation == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    }

    std::lock_guard lock(g_operations_mutex);
    try {
        std::uint16_t slot = 0;
        if (!g_free_operation_slots.empty()) {
            slot = g_free_operation_slots.back();
            g_free_operation_slots.pop_back();
            auto& entry = g_operations[slot - 1];
            entry.operation.emplace(std::move(operation));
            *out_operation = encode_handle(HandleKind::Operation, slot, entry.generation);
            return CAD_OK;
        }

        if (g_operations.size() >= kSlotMask) {
            return fail(CAD_ERROR_OUT_OF_MEMORY, "operation handle table is full");
        }

        g_operations.emplace_back();
        auto& entry = g_operations.back();
        entry.operation.emplace(std::move(operation));
        slot = static_cast<std::uint16_t>(g_operations.size());
        *out_operation = encode_handle(HandleKind::Operation, slot, entry.generation);
        return CAD_OK;
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

void release_operation_locked(cad_operation handle) {
    auto* entry = lookup_operation_locked(handle);
    if (entry == nullptr) {
        return;
    }

    const auto slot = static_cast<std::uint16_t>(handle & kSlotMask);
    entry->operation.reset();
    if (advance_generation(entry->generation)) {
        g_free_operation_slots.push_back(slot);
    }
}

TopoDS_Shape model_shape(cad_shape handle) {
    TopoDS_Shape shape;
    auto result = copy_shape(handle, shape);
    if (result != CAD_OK) throw ModelingFailure{result, g_last_error};
    return shape;
}
// Whether the shape behind `handle` is known to be valid; `mark_valid` records a check that passed.
bool shape_known_valid(cad_shape handle) {
    std::lock_guard lock(g_shapes_mutex);
    auto* entry = lookup_locked(handle);
    return entry != nullptr && entry->valid;
}

void mark_shape_valid(cad_shape handle) {
    std::lock_guard lock(g_shapes_mutex);
    if (auto* entry = lookup_locked(handle)) entry->valid = true;
}

naming::NamedShape model_named(cad_shape handle, bool need_names) {
    naming::NamedShape shape;
    auto result = copy_named_shape(handle, shape, need_names);
    if (result != CAD_OK) throw ModelingFailure{result, g_last_error};
    return shape;
}
gp_Pnt model_point(cad_vec3 p) {
    require_model(std::isfinite(p.x) && std::isfinite(p.y) && std::isfinite(p.z),
                  "coordinates must be finite");
    return gp_Pnt(p.x, p.y, p.z);
}
gp_Dir model_direction(cad_vec3 p) {
    auto point = model_point(p);
    require_model(point.SquareDistance(gp_Pnt(0, 0, 0)) > 1e-24, "direction must be nonzero");
    return gp_Dir(p.x, p.y, p.z);
}
TopoDS_Wire model_wire(cad_shape handle) {
    auto shape = model_shape(handle);
    require_model(shape.ShapeType() == TopAbs_WIRE, "expected a wire");
    return TopoDS::Wire(shape);
}

} // namespace cadkit_internal

void cadkit_handles::set_last_error(const std::string& message) {
    g_last_error = message;
}

extern "C" CADKIT_API cad_result cad_box(
    double width,
    double depth,
    double height,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (!std::isfinite(width) || !std::isfinite(depth) || !std::isfinite(height) ||
        width <= 0.0 || depth <= 0.0 || height <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "box dimensions must be finite and positive");
    }

    try {
        auto shape = BRepPrimAPI_MakeBox(width, depth, height).Shape();
        auto names = naming::box_names(shape);
        return insert_shape(std::move(shape), out_shape, std::move(names));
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

extern "C" CADKIT_API cad_result cad_cylinder(
    double radius,
    double height,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (!std::isfinite(radius) || !std::isfinite(height) ||
        radius <= 0.0 || height <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "cylinder dimensions must be finite and positive");
    }

    try {
        BRepPrimAPI_MakeCylinder builder(radius, height);
        auto shape = builder.Shape();
        auto& faces = builder.Cylinder();
        auto names = naming::role_names(shape, {{faces.LateralFace(), "cyl.side"},
                                                {faces.TopFace(), "cyl.top"},
                                                {faces.BottomFace(), "cyl.bottom"}});
        return insert_shape(std::move(shape), out_shape, std::move(names));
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

extern "C" CADKIT_API cad_result cad_sphere(
    double radius,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (!std::isfinite(radius) || radius <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "sphere radius must be finite and positive");
    }

    try {
        BRepPrimAPI_MakeSphere builder(radius);
        auto shape = builder.Shape();
        auto names = naming::role_names(shape, {{builder.Sphere().LateralFace(), "sphere"}});
        return insert_shape(std::move(shape), out_shape, std::move(names));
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

extern "C" CADKIT_API cad_result cad_shape_clone(
    cad_shape shape,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    // A clone is the same shape: unnamed stays unnamed.
    const bool unnamed = all_unnamed({shape});
    naming::NamedShape source;
    const auto copy_result = copy_named_shape(shape, source, !unnamed);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    return insert_shape(std::move(source.shape), out_shape, unnamed ? naming::unnamed_marker() : std::move(source.names));
}

extern "C" CADKIT_API cad_result cad_shape_is_unnamed(cad_shape shape, uint8_t* out_unnamed) {
    clear_error();
    if (out_unnamed == nullptr) return fail(CAD_ERROR_INVALID_ARGUMENT, "out_unnamed must not be null");
    std::lock_guard lock(g_shapes_mutex);
    auto* entry = lookup_locked(shape);
    if (entry == nullptr) return fail(CAD_ERROR_INVALID_HANDLE, "shape handle is invalid or stale");
    *out_unnamed = entry->unnamed ? 1 : 0;
    return CAD_OK;
}

extern "C" CADKIT_API cad_result cad_shape_without_names(
    cad_shape shape,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    naming::NamedShape source;
    const auto copy_result = copy_named_shape(shape, source, false);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    return insert_shape(std::move(source.shape), out_shape, naming::unnamed_marker());
}

extern "C" CADKIT_API cad_result cad_operation_result_shape(
    cad_operation operation,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    TopoDS_Shape result;
    naming::ElementMapPtr names;
    const auto copy_result = copy_operation_result(operation, result, &names);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    return insert_shape(std::move(result), out_shape, std::move(names));
}

extern "C" CADKIT_API cad_result cad_operation_history_count(
    cad_operation operation,
    cad_history_relation relation,
    std::uint32_t* out_count) {
    clear_error();
    if (out_count == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_count must not be null");
    }
    *out_count = 0;

    std::lock_guard lock(g_operations_mutex);
    auto* entry = lookup_operation_locked(operation);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "operation handle is invalid or stale");
    }
    const auto* relations = history_relations(*entry->operation, relation);
    if (relations == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "history relation is invalid");
    }
    if (relations->size() > std::numeric_limits<std::uint32_t>::max()) {
        return fail(CAD_ERROR_OPERATION_FAILED, "history count exceeds 32-bit range");
    }
    *out_count = static_cast<std::uint32_t>(relations->size());
    return CAD_OK;
}

extern "C" CADKIT_API cad_result cad_operation_history_source_at(
    cad_operation operation,
    cad_history_relation relation,
    std::uint32_t index,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    TopoDS_Shape source;
    const auto copy_result = copy_operation_history_shape(
        operation,
        relation,
        index,
        false,
        source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    return insert_shape(std::move(source), out_shape);
}

extern "C" CADKIT_API cad_result cad_operation_history_target_at(
    cad_operation operation,
    cad_history_relation relation,
    std::uint32_t index,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    TopoDS_Shape target;
    const auto copy_result = copy_operation_history_shape(
        operation,
        relation,
        index,
        true,
        target);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    return insert_shape(std::move(target), out_shape);
}

extern "C" CADKIT_API cad_result cad_resource_counts_get(cad_resource_counts* out_counts) {
    clear_error();
    if (out_counts == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_counts must not be null");
    }
    *out_counts = {};
    {
        std::lock_guard lock(g_shapes_mutex);
        out_counts->shape_count = static_cast<std::uint32_t>(std::count_if(
            g_shapes.begin(), g_shapes.end(), [](const ShapeEntry& entry) {
                return entry.shape.has_value();
            }));
    }
    {
        std::lock_guard lock(g_meshes_mutex);
        out_counts->mesh_count = static_cast<std::uint32_t>(std::count_if(
            g_meshes.begin(), g_meshes.end(), [](const MeshEntry& entry) {
                return entry.mesh.has_value();
            }));
    }
    {
        std::lock_guard lock(g_operations_mutex);
        out_counts->operation_count = static_cast<std::uint32_t>(std::count_if(
            g_operations.begin(), g_operations.end(), [](const OperationEntry& entry) {
                return entry.operation.has_value();
            }));
    }
    out_counts->manifold_cache_count = live_manifold_cache_count();
    return CAD_OK;
}

extern "C" CADKIT_API void cad_shape_destroy(cad_shape shape) {
    clear_error();
    std::lock_guard lock(g_shapes_mutex);
    release_shape_locked(shape);
}

extern "C" CADKIT_API void cad_mesh_destroy(cad_mesh mesh) {
    clear_error();
    std::lock_guard lock(g_meshes_mutex);
    auto* entry = lookup_mesh_locked(mesh);
    if (entry == nullptr) {
        return;
    }

    const auto slot = static_cast<std::uint16_t>(mesh & kSlotMask);
    entry->mesh.reset();
    if (advance_generation(entry->generation)) {
        g_free_mesh_slots.push_back(slot);
    }
}

extern "C" CADKIT_API void cad_operation_destroy(cad_operation operation) {
    clear_error();
    std::lock_guard lock(g_operations_mutex);
    release_operation_locked(operation);
}

extern "C" CADKIT_API const char* cad_occt_version(void) {
    return OCC_VERSION_STRING_EXT;
}

extern "C" CADKIT_API const char* cad_last_error(void) {
    return g_last_error.c_str();
}

