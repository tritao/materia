#include "cadkit_internal.hpp"

#include <BRepBndLib.hxx>
#include <BRepExtrema_DistShapeShape.hxx>
#include <BRepGProp.hxx>
#include <Bnd_Box.hxx>
#include <GProp_GProps.hxx>
#include <NCollection_IndexedDataMap.hxx>
#include <NCollection_IndexedMap.hxx>
#include <NCollection_List.hxx>
#include <Standard_Failure.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopoDS_Shape.hxx>

#include <cmath>
#include <cstdint>
#include <exception>
#include <limits>
#include <mutex>
#include <new>
#include <vector>

using namespace cadkit_internal;

namespace cadkit_internal {

bool shape_kind_to_occt(cad_shape_kind kind, TopAbs_ShapeEnum& out_kind) {
    switch (kind) {
    case CAD_SHAPE_COMPOUND:
        out_kind = TopAbs_COMPOUND;
        return true;
    case CAD_SHAPE_COMPSOLID:
        out_kind = TopAbs_COMPSOLID;
        return true;
    case CAD_SHAPE_SOLID:
        out_kind = TopAbs_SOLID;
        return true;
    case CAD_SHAPE_SHELL:
        out_kind = TopAbs_SHELL;
        return true;
    case CAD_SHAPE_FACE:
        out_kind = TopAbs_FACE;
        return true;
    case CAD_SHAPE_WIRE:
        out_kind = TopAbs_WIRE;
        return true;
    case CAD_SHAPE_EDGE:
        out_kind = TopAbs_EDGE;
        return true;
    case CAD_SHAPE_VERTEX:
        out_kind = TopAbs_VERTEX;
        return true;
    case CAD_SHAPE_UNKNOWN:
        return false;
    }
    return false;
}

cad_shape_kind shape_kind_from_occt(TopAbs_ShapeEnum kind) {
    switch (kind) {
    case TopAbs_COMPOUND:
        return CAD_SHAPE_COMPOUND;
    case TopAbs_COMPSOLID:
        return CAD_SHAPE_COMPSOLID;
    case TopAbs_SOLID:
        return CAD_SHAPE_SOLID;
    case TopAbs_SHELL:
        return CAD_SHAPE_SHELL;
    case TopAbs_FACE:
        return CAD_SHAPE_FACE;
    case TopAbs_WIRE:
        return CAD_SHAPE_WIRE;
    case TopAbs_EDGE:
        return CAD_SHAPE_EDGE;
    case TopAbs_VERTEX:
        return CAD_SHAPE_VERTEX;
    case TopAbs_SHAPE:
        return CAD_SHAPE_UNKNOWN;
    }
    return CAD_SHAPE_UNKNOWN;
}

cad_result collect_ancestors(const TopoDS_Shape& source, const TopoDS_Shape& sub,
    cad_shape_kind kind, std::vector<TopoDS_Shape>& output) {
    TopAbs_ShapeEnum ancestor_kind = TopAbs_SHAPE;
    if (!shape_kind_to_occt(kind, ancestor_kind) || ancestor_kind >= sub.ShapeType()) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "ancestor kind must strictly contain the subshape kind");
    }
    NCollection_IndexedDataMap<TopoDS_Shape, NCollection_List<TopoDS_Shape>, TopTools_ShapeMapHasher> map;
    TopExp::MapShapesAndAncestors(source, sub.ShapeType(), ancestor_kind, map);
    if (!map.Contains(sub)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "subshape is not a member of the source shape");
    }
    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> unique;
    for (const auto& ancestor : map.FindFromKey(sub)) {
        if (!unique.Contains(ancestor)) {
            unique.Add(ancestor);
            output.push_back(ancestor);
        }
    }
    return CAD_OK;
}

cad_result collect_subshapes(
    const TopoDS_Shape& shape,
    cad_shape_kind kind,
    std::vector<TopoDS_Shape>& out_subshapes) {
    TopAbs_ShapeEnum occt_kind = TopAbs_SHAPE;
    if (!shape_kind_to_occt(kind, occt_kind)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape kind is invalid");
    }

    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> subshape_map;
    TopExp::MapShapes(shape, occt_kind, subshape_map);
    out_subshapes.reserve(static_cast<std::size_t>(subshape_map.Extent()));
    for (int index = 1; index <= subshape_map.Extent(); ++index) {
        out_subshapes.push_back(subshape_map(index));
    }
    return CAD_OK;
}

template <typename Measure>
cad_result measure_shape(
    cad_shape handle,
    double* output,
    Measure measure) {
    if (output == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "output must not be null");
    }
    *output = 0.0;

    TopoDS_Shape source;
    const auto copy_result = copy_shape(handle, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        GProp_GProps properties;
        measure(source, properties);
        const auto value = properties.Mass();
        if (!std::isfinite(value)) {
            return fail(CAD_ERROR_OPERATION_FAILED, "OCCT measurement is not finite");
        }
        *output = value;
        return CAD_OK;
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

} // namespace cadkit_internal

extern "C" CADKIT_API cad_result cad_shape_bounds(
    cad_shape shape,
    cad_bounds* out_bounds) {
    clear_error();
    if (out_bounds == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_bounds must not be null");
    }

    std::lock_guard lock(g_shapes_mutex);
    auto* entry = lookup_locked(shape);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "shape handle is invalid or stale");
    }

    try {
        Bnd_Box bounds;
        BRepBndLib::AddOptimal(*entry->shape, bounds, true, false);
        if (bounds.IsVoid()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "shape has no bounds");
        }

        double xmin = 0.0;
        double ymin = 0.0;
        double zmin = 0.0;
        double xmax = 0.0;
        double ymax = 0.0;
        double zmax = 0.0;
        bounds.Get(xmin, ymin, zmin, xmax, ymax, zmax);
        out_bounds->min = {xmin, ymin, zmin};
        out_bounds->max = {xmax, ymax, zmax};
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_shape_area(
    cad_shape shape,
    double* out_area) {
    clear_error();
    return measure_shape(shape, out_area, [](const TopoDS_Shape& source, GProp_GProps& properties) {
        BRepGProp::SurfaceProperties(source, properties);
    });
}

extern "C" CADKIT_API cad_result cad_shape_volume(
    cad_shape shape,
    double* out_volume) {
    clear_error();
    return measure_shape(shape, out_volume, [](const TopoDS_Shape& source, GProp_GProps& properties) {
        BRepGProp::VolumeProperties(source, properties);
    });
}

extern "C" CADKIT_API cad_result cad_shape_volume_with_tolerance(
    cad_shape shape, double relative_tolerance, double* out_volume) {
    clear_error();
    if (!std::isfinite(relative_tolerance) || relative_tolerance < 1e-12 || relative_tolerance > 1e-3)
        return fail(CAD_ERROR_INVALID_ARGUMENT, "adaptive volume tolerance must be between 1e-12 and 1e-3");
    return measure_shape(shape, out_volume, [relative_tolerance](const TopoDS_Shape& source, GProp_GProps& properties) {
        BRepGProp::VolumeProperties(source, properties, relative_tolerance);
    });
}

extern "C" CADKIT_API cad_result cad_shape_mass_properties(
    cad_shape shape,
    cad_mass_properties* out_properties) {
    clear_error();
    if (out_properties == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_properties must not be null");
    }
    *out_properties = {};

    TopoDS_Shape source;
    const auto copy_result = copy_shape(shape, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        GProp_GProps volume_properties;
        GProp_GProps surface_properties;
        BRepGProp::VolumeProperties(source, volume_properties);
        BRepGProp::SurfaceProperties(source, surface_properties);
        const auto volume = volume_properties.Mass();
        const auto area = surface_properties.Mass();
        const auto center = volume_properties.CentreOfMass();
        if (!std::isfinite(volume) || !std::isfinite(area) ||
            !std::isfinite(center.X()) || !std::isfinite(center.Y()) || !std::isfinite(center.Z())) {
            return fail(CAD_ERROR_OPERATION_FAILED, "mass properties are not finite");
        }
        if (volume <= 0.0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "mass properties require a shape with positive volume");
        }
        out_properties->volume = volume;
        out_properties->surface_area = area;
        out_properties->center_of_mass = {center.X(), center.Y(), center.Z()};
        return CAD_OK;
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

extern "C" CADKIT_API cad_result cad_shape_physical_properties(
    cad_shape shape,
    cad_physical_properties* out_properties) {
    clear_error();
    if (out_properties == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_properties must not be null");
    }
    *out_properties = {};

    TopoDS_Shape source;
    const auto copy_result = copy_shape(shape, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        GProp_GProps volume_properties;
        GProp_GProps surface_properties;
        BRepGProp::VolumeProperties(source, volume_properties);
        BRepGProp::SurfaceProperties(source, surface_properties);
        const auto volume = volume_properties.Mass();
        const auto area = surface_properties.Mass();
        const auto center = volume_properties.CentreOfMass();
        const auto matrix = volume_properties.MatrixOfInertia();
        if (!std::isfinite(volume) || !std::isfinite(area) ||
            !std::isfinite(center.X()) || !std::isfinite(center.Y()) || !std::isfinite(center.Z())) {
            return fail(CAD_ERROR_OPERATION_FAILED, "physical properties are not finite");
        }
        if (volume <= 0.0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "physical properties require a shape with positive volume");
        }
        for (int row = 1; row <= 3; ++row) {
            for (int column = 1; column <= 3; ++column) {
                if (!std::isfinite(matrix.Value(row, column))) {
                    return fail(CAD_ERROR_OPERATION_FAILED, "inertia tensor is not finite");
                }
            }
        }
        out_properties->volume = volume;
        out_properties->surface_area = area;
        out_properties->center_of_mass = {center.X(), center.Y(), center.Z()};
        out_properties->inertia = {matrix.Value(1, 1), matrix.Value(1, 2), matrix.Value(1, 3),
            matrix.Value(2, 2), matrix.Value(2, 3), matrix.Value(3, 3)};
        return CAD_OK;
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

extern "C" CADKIT_API cad_result cad_shape_kind_get(
    cad_shape shape,
    cad_shape_kind* out_kind) {
    clear_error();
    if (out_kind == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_kind must not be null");
    }
    *out_kind = CAD_SHAPE_UNKNOWN;

    TopoDS_Shape source;
    const auto copy_result = copy_shape(shape, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    *out_kind = shape_kind_from_occt(source.ShapeType());
    return CAD_OK;
}

extern "C" CADKIT_API cad_result cad_shape_subshape_count(
    cad_shape shape,
    cad_shape_kind kind,
    std::uint32_t* out_count) {
    clear_error();
    if (out_count == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_count must not be null");
    }
    *out_count = 0;

    TopoDS_Shape source;
    const auto copy_result = copy_shape(shape, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        std::vector<TopoDS_Shape> subshapes;
        const auto collect_result = collect_subshapes(source, kind, subshapes);
        if (collect_result != CAD_OK) {
            return collect_result;
        }
        if (subshapes.size() > std::numeric_limits<std::uint32_t>::max()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "subshape count exceeds 32-bit range");
        }
        *out_count = static_cast<std::uint32_t>(subshapes.size());
        return CAD_OK;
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

extern "C" CADKIT_API cad_result cad_shape_subshape_at(
    cad_shape shape,
    cad_shape_kind kind,
    std::uint32_t index,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    naming::NamedShape source;
    const auto copy_result = copy_named_shape(shape, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        std::vector<TopoDS_Shape> subshapes;
        const auto collect_result = collect_subshapes(source.shape, kind, subshapes);
        if (collect_result != CAD_OK) {
            return collect_result;
        }
        if (index >= subshapes.size()) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, "subshape index is out of range");
        }
        auto names = naming::restrict_to(source.shape, *source.names, subshapes[index]);
        return insert_shape(subshapes[index], out_shape, std::move(names));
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

extern "C" CADKIT_API cad_result cad_shape_subshapes(
    cad_shape shape,
    cad_shape_kind kind,
    cad_shape* output,
    std::uint32_t capacity) {
    clear_error();

    naming::NamedShape source;
    const auto copy_result = copy_named_shape(shape, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        std::vector<TopoDS_Shape> subshapes;
        const auto collect_result = collect_subshapes(source.shape, kind, subshapes);
        if (collect_result != CAD_OK) {
            return collect_result;
        }
        if (subshapes.size() > std::numeric_limits<std::uint32_t>::max()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "subshape count exceeds 32-bit range");
        }
        if (capacity < subshapes.size()) {
            return fail(CAD_ERROR_BUFFER_TOO_SMALL, "subshape output buffer is too small");
        }
        if (!subshapes.empty() && output == nullptr) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, "subshape output buffer must not be null");
        }

        std::uint32_t inserted = 0;
        for (const auto& subshape : subshapes) {
            const auto insert_result = insert_shape(subshape, &output[inserted],
                naming::restrict_to(source.shape, *source.names, subshape));
            if (insert_result != CAD_OK) {
                std::lock_guard lock(g_shapes_mutex);
                while (inserted > 0) {
                    --inserted;
                    release_shape_locked(output[inserted]);
                }
                return insert_result;
            }
            ++inserted;
        }
        return CAD_OK;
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

extern "C" CADKIT_API cad_result cad_shape_ancestor_count(cad_shape shape, cad_shape sub,
    cad_shape_kind kind, std::uint32_t* out_count) {
    clear_error();
    if (out_count == nullptr) return fail(CAD_ERROR_INVALID_ARGUMENT, "out_count must not be null");
    *out_count = 0;
    naming::NamedShape source;
    auto result = copy_named_shape(shape, source);
    if (result != CAD_OK) return result;
    TopoDS_Shape member;
    result = copy_shape(sub, member);
    if (result != CAD_OK) return result;
    try {
        std::vector<TopoDS_Shape> ancestors;
        result = collect_ancestors(source.shape, member, kind, ancestors);
        if (result != CAD_OK) return result;
        if (ancestors.size() > std::numeric_limits<std::uint32_t>::max())
            return fail(CAD_ERROR_OPERATION_FAILED, "ancestor count exceeds 32-bit range");
        for (std::size_t index = 0; index < ancestors.size(); ++index) ++*out_count;
        return CAD_OK;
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

extern "C" CADKIT_API cad_result cad_shape_ancestor_at(cad_shape shape, cad_shape sub,
    cad_shape_kind kind, std::uint32_t index, cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    *out_shape = 0;
    naming::NamedShape source;
    auto result = copy_named_shape(shape, source);
    if (result != CAD_OK) return result;
    TopoDS_Shape member;
    result = copy_shape(sub, member);
    if (result != CAD_OK) return result;
    try {
        std::vector<TopoDS_Shape> ancestors;
        result = collect_ancestors(source.shape, member, kind, ancestors);
        if (result != CAD_OK) return result;
        if (index >= ancestors.size()) return fail(CAD_ERROR_INVALID_ARGUMENT, "ancestor index is out of range");
        return insert_shape(ancestors[index], out_shape,
            naming::restrict_to(source.shape, *source.names, ancestors[index]));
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

extern "C" CADKIT_API cad_result cad_shape_ancestors(cad_shape shape, cad_shape sub,
    cad_shape_kind kind, cad_shape* output, std::uint32_t capacity) {
    clear_error();
    naming::NamedShape source;
    auto result = copy_named_shape(shape, source);
    if (result != CAD_OK) return result;
    TopoDS_Shape member;
    result = copy_shape(sub, member);
    if (result != CAD_OK) return result;
    try {
        std::vector<TopoDS_Shape> ancestors;
        result = collect_ancestors(source.shape, member, kind, ancestors);
        if (result != CAD_OK) return result;
        if (capacity < ancestors.size()) return fail(CAD_ERROR_BUFFER_TOO_SMALL, "ancestor output buffer is too small");
        if (!ancestors.empty() && output == nullptr) return fail(CAD_ERROR_INVALID_ARGUMENT, "ancestor output buffer must not be null");
        std::vector<cad_shape> inserted;
        inserted.reserve(ancestors.size());
        try {
            std::uint32_t index = 0;
            for (const auto& ancestor : ancestors) {
                cad_shape handle = 0;
                result = insert_shape(ancestor, &handle, naming::restrict_to(source.shape, *source.names, ancestor));
                if (result != CAD_OK) break;
                inserted.push_back(handle);
                output[index++] = handle;
            }
        } catch (...) {
            std::lock_guard lock(g_shapes_mutex);
            for (const auto handle : inserted) release_shape_locked(handle);
            throw;
        }
        if (result != CAD_OK) {
            std::lock_guard lock(g_shapes_mutex);
            for (const auto handle : inserted) release_shape_locked(handle);
        }
        return result;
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

extern "C" CADKIT_API cad_result cad_shape_is_same(
    cad_shape first,
    cad_shape second,
    std::uint8_t* out_same) {
    clear_error();
    if (out_same == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_same must not be null");
    }
    *out_same = 0;

    TopoDS_Shape first_shape;
    const auto first_result = copy_shape(first, first_shape);
    if (first_result != CAD_OK) {
        return first_result;
    }
    TopoDS_Shape second_shape;
    const auto second_result = copy_shape(second, second_shape);
    if (second_result != CAD_OK) {
        return second_result;
    }
    *out_same = first_shape.IsSame(second_shape) ? 1u : 0u;
    return CAD_OK;
}

extern "C" CADKIT_API cad_result cad_shape_distance(
    cad_shape first,
    cad_shape second,
    double* out_distance) {
    clear_error();
    if (out_distance == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_distance must not be null");
    }
    *out_distance = 0.0;

    TopoDS_Shape first_shape;
    const auto first_result = copy_shape(first, first_shape);
    if (first_result != CAD_OK) {
        return first_result;
    }
    TopoDS_Shape second_shape;
    const auto second_result = copy_shape(second, second_shape);
    if (second_result != CAD_OK) {
        return second_result;
    }
    try {
        BRepExtrema_DistShapeShape distance(first_shape, second_shape);
        if (!distance.IsDone() || distance.NbSolution() == 0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "OCCT could not measure the distance between the shapes");
        }
        const double value = distance.Value();
        if (!std::isfinite(value) || value < 0.0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "OCCT distance is not finite");
        }
        *out_distance = value;
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    }
}

extern "C" CADKIT_API cad_result cad_shape_distance_witness(
    cad_shape first, cad_shape second, uint32_t solution_index,
    cad_distance_witness* out_witness) {
    clear_error();
    if (out_witness == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_witness must not be null");
    }
    *out_witness = {};
    TopoDS_Shape a, b;
    const auto first_result = copy_shape(first, a);
    if (first_result != CAD_OK) return first_result;
    const auto second_result = copy_shape(second, b);
    if (second_result != CAD_OK) return second_result;
    try {
        BRepExtrema_DistShapeShape query(a, b);
        if (!query.IsDone() || query.NbSolution() == 0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "OCCT could not locate a distance witness");
        }
        const double value = query.Value();
        if (!std::isfinite(value) || value < 0.0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "OCCT distance is not finite");
        }
        out_witness->distance = value;
        if (value == 0.0) {
            if (solution_index != 0) return fail(CAD_ERROR_INVALID_ARGUMENT, "Distance witness index out of range");
            return CAD_OK;
        }
        const auto count = static_cast<uint32_t>(query.NbSolution());
        if (solution_index >= count) return fail(CAD_ERROR_INVALID_ARGUMENT, "Distance witness index out of range");
        const auto p = query.PointOnShape1(static_cast<int>(solution_index) + 1);
        const auto q = query.PointOnShape2(static_cast<int>(solution_index) + 1);
        out_witness->first = {p.X(), p.Y(), p.Z()};
        out_witness->second = {q.X(), q.Y(), q.Z()};
        out_witness->count = count;
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    }
}
