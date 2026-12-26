#include "cadkit_internal.hpp"

#include <BRepAdaptor_Curve.hxx>
#include <BRepAdaptor_Surface.hxx>
#include <BRepAlgoAPI_Common.hxx>
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepBndLib.hxx>
#include <BRepBuilderAPI_Copy.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepClass3d_SolidClassifier.hxx>
#include <BRepExtrema_DistShapeShape.hxx>
#include <BRepGProp.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRep_Builder.hxx>
#include <BRep_Tool.hxx>
#include <Bnd_Box.hxx>
#include <Extrema_ExtAlgo.hxx>
#include <Extrema_ExtFlag.hxx>
#include <GProp_GProps.hxx>
#include <Geom_BSplineSurface.hxx>
#include <IntCurveSurface_TransitionOnCurve.hxx>
#include <IntCurvesFace_Intersector.hxx>
#include <gp_Cylinder.hxx>
#include <gp_Lin.hxx>
#include <NCollection_IndexedDataMap.hxx>
#include <NCollection_IndexedMap.hxx>
#include <NCollection_List.hxx>
#include <Standard_Failure.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp.hxx>
#include <TopExp_Explorer.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Compound.hxx>
#include <TopoDS_Edge.hxx>
#include <TopoDS_Face.hxx>
#include <TopoDS_Shell.hxx>
#include <TopoDS_Shape.hxx>
#include <TopoDS_Solid.hxx>
#include <TopoDS_Vertex.hxx>
#include <gp_Pln.hxx>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <exception>
#include <limits>
#include <mutex>
#include <new>
#include <thread>
#include <utility>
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

    TopoDS_Shape source;
    std::shared_ptr<ShapeSpatialCache> cache;
    const auto copy_result = copy_shape_spatial(shape, source, cache);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        std::lock_guard lock(cache->mutex);
        if (!cache->optimal_bounds_ready) {
            Bnd_Box bounds;
            BRepBndLib::AddOptimal(source, bounds, true, false);
            cache->optimal_bounds_void = bounds.IsVoid();
            if (!cache->optimal_bounds_void) {
                bounds.Get(cache->opt_min[0], cache->opt_min[1], cache->opt_min[2],
                           cache->opt_max[0], cache->opt_max[1], cache->opt_max[2]);
            }
            cache->optimal_bounds_ready = true;
        }
        if (cache->optimal_bounds_void) {
            return fail(CAD_ERROR_OPERATION_FAILED, "shape has no bounds");
        }
        out_bounds->min = {cache->opt_min[0], cache->opt_min[1], cache->opt_min[2]};
        out_bounds->max = {cache->opt_max[0], cache->opt_max[1], cache->opt_max[2]};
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

    TopAbs_ShapeEnum occt_kind = TopAbs_SHAPE;
    if (!shape_kind_to_occt(kind, occt_kind)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "unsupported shape kind");
    }
    const int kidx = static_cast<int>(occt_kind);

    TopoDS_Shape source;
    std::shared_ptr<ShapeSpatialCache> cache;
    const auto copy_result = copy_shape_spatial(shape, source, cache);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        std::size_t count = 0;
        if (kidx >= 0 && kidx < 9) {
            std::lock_guard lock(cache->mutex);
            if (!cache->subshapes_ready[kidx]) {
                const auto collect_result = collect_subshapes(source, kind, cache->subshapes[kidx]);
                if (collect_result != CAD_OK) return collect_result;
                cache->subshapes_ready[kidx] = true;
            }
            count = cache->subshapes[kidx].size();
        } else {
            std::vector<TopoDS_Shape> subshapes;
            const auto collect_result = collect_subshapes(source, kind, subshapes);
            if (collect_result != CAD_OK) return collect_result;
            count = subshapes.size();
        }
        if (count > std::numeric_limits<std::uint32_t>::max()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "subshape count exceeds 32-bit range");
        }
        *out_count = static_cast<std::uint32_t>(count);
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

    TopAbs_ShapeEnum occt_kind = TopAbs_SHAPE;
    if (!shape_kind_to_occt(kind, occt_kind)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "unsupported shape kind");
    }
    const int kidx = static_cast<int>(occt_kind);
    const bool unnamed = all_unnamed({shape});

    TopoDS_Shape source_shape;
    std::shared_ptr<ShapeSpatialCache> cache;
    const auto spatial_res = copy_shape_spatial(shape, source_shape, cache);
    if (spatial_res != CAD_OK) {
        return spatial_res;
    }

    try {
        TopoDS_Shape sub;
        if (kidx >= 0 && kidx < 9) {
            std::lock_guard lock(cache->mutex);
            if (!cache->subshapes_ready[kidx]) {
                const auto collect_result = collect_subshapes(source_shape, kind, cache->subshapes[kidx]);
                if (collect_result != CAD_OK) return collect_result;
                cache->subshapes_ready[kidx] = true;
            }
            if (index >= cache->subshapes[kidx].size()) {
                return fail(CAD_ERROR_INVALID_ARGUMENT, "subshape index is out of range");
            }
            sub = cache->subshapes[kidx][index];
        } else {
            std::vector<TopoDS_Shape> subshapes;
            const auto collect_result = collect_subshapes(source_shape, kind, subshapes);
            if (collect_result != CAD_OK) return collect_result;
            if (index >= subshapes.size()) {
                return fail(CAD_ERROR_INVALID_ARGUMENT, "subshape index is out of range");
            }
            sub = subshapes[index];
        }
        if (unnamed) {
            return insert_shape(std::move(sub), out_shape, naming::unnamed_marker());
        }
        naming::NamedShape source;
        const auto copy_result = copy_named_shape(shape, source);
        if (copy_result != CAD_OK) {
            return copy_result;
        }
        auto names = naming::restrict_to(source.shape, *source.names, sub);
        return insert_shape(std::move(sub), out_shape, std::move(names));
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

    const bool unnamed = all_unnamed({shape});
    naming::NamedShape source;
    const auto copy_result = copy_named_shape(shape, source, !unnamed);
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
            const auto insert_result = unnamed
                ? insert_shape(subshape, &output[inserted], naming::unnamed_marker())
                : insert_shape(subshape, &output[inserted],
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

namespace {

template <typename FaceInfoT>
void populate_face_geom(FaceInfoT& info) {
    BRepAdaptor_Surface surf(info.face, false);
    info.surface_type = surf.GetType();
    if (info.surface_type == GeomAbs_Plane) {
        const gp_Pln pln = surf.Plane();
        info.plane_origin = pln.Location();
        info.plane_normal = pln.Axis().Direction();
    } else if (info.surface_type == GeomAbs_Cylinder) {
        const gp_Cylinder cyl = surf.Cylinder();
        info.is_cylinder = true;
        info.cyl_origin = cyl.Location();
        info.cyl_axis = cyl.Axis().Direction();
        info.cyl_radius = cyl.Radius();
    } else if (info.surface_type == GeomAbs_BSplineSurface) {
        Handle(Geom_BSplineSurface) bs = surf.BSpline();
        if (!bs.IsNull() && bs->UDegree() == 1 && bs->VDegree() == 1 &&
            bs->NbUPoles() == 2 && bs->NbVPoles() == 2 &&
            !bs->IsURational() && !bs->IsVRational()) {
            int wire_count = 0;
            for (TopExp_Explorer wexp(info.face, TopAbs_WIRE); wexp.More(); wexp.Next()) {
                wire_count++;
            }
            if (wire_count == 1) {
                NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> emap;
                TopExp::MapShapes(info.face, TopAbs_EDGE, emap);
                bool all_lines = (emap.Extent() == 4);
                for (int e = 1; e <= emap.Extent() && all_lines; ++e) {
                    BRepAdaptor_Curve crv(TopoDS::Edge(emap(e)));
                    if (crv.GetType() != GeomAbs_Line) all_lines = false;
                }
                if (all_lines) {
                    const double u0 = surf.FirstUParameter();
                    const double u1 = surf.LastUParameter();
                    const double v0 = surf.FirstVParameter();
                    const double v1 = surf.LastVParameter();
                    const gp_Pnt q00 = surf.Value(u0, v0);
                    const gp_Pnt q10 = surf.Value(u1, v0);
                    const gp_Pnt q01 = surf.Value(u0, v1);
                    const gp_Pnt q11 = surf.Value(u1, v1);
                    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> vmap;
                    TopExp::MapShapes(info.face, TopAbs_VERTEX, vmap);
                    if (vmap.Extent() == 4) {
                        const gp_Pnt corners[4] = {q00, q10, q01, q11};
                        bool matched[4] = {false, false, false, false};
                        const double match_tol = std::max(info.tolerance * 2.0, 1e-5);
                        bool all_match = true;
                        for (int v = 1; v <= 4; ++v) {
                            const gp_Pnt vp = BRep_Tool::Pnt(TopoDS::Vertex(vmap(v)));
                            bool found = false;
                            for (int c = 0; c < 4; ++c) {
                                if (!matched[c] && vp.Distance(corners[c]) <= match_tol) {
                                    matched[c] = true;
                                    found = true;
                                    break;
                                }
                            }
                            if (!found) { all_match = false; break; }
                        }
                        if (all_match) {
                            info.is_bilinear = true;
                            info.q00 = q00;
                            info.q10 = q10;
                            info.q01 = q01;
                            info.q11 = q11;
                            const gp_Vec e1(q00, q10);
                            const gp_Vec e2(q00, q01);
                            const gp_Vec n = e1.Crossed(e2);
                            const double nlen = n.Magnitude();
                            if (nlen > 1e-12) {
                                const gp_Dir nd(n);
                                const double planarity = std::abs(gp_Vec(q00, q11).Dot(gp_Vec(nd)));
                                if (planarity <= 1e-9) {
                                    info.is_planar_quad = true;
                                    info.plane_origin = q00;
                                    info.plane_normal = nd;
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

void ensure_tol_bounds(const TopoDS_Shape& shape, ShapeSpatialCache& cache) {
    std::lock_guard lock(cache.mutex);
    if (cache.tol_bounds_ready) return;
    Bnd_Box bounds;
    BRepBndLib::AddOptimal(shape, bounds, false, true);
    cache.tol_bounds_void = bounds.IsVoid();
    if (!cache.tol_bounds_void) {
        bounds.Get(cache.tol_min[0], cache.tol_min[1], cache.tol_min[2],
                   cache.tol_max[0], cache.tol_max[1], cache.tol_max[2]);
    }
    cache.tol_bounds_ready = true;
}

void ensure_exact_bounds(const TopoDS_Shape& shape, ShapeSpatialCache& cache) {
    std::lock_guard lock(cache.mutex);
    if (cache.exact_bounds_ready) return;
    Bnd_Box bounds;
    BRepBndLib::AddOptimal(shape, bounds, false, false);
    cache.exact_bounds_void = bounds.IsVoid();
    if (!cache.exact_bounds_void) {
        bounds.Get(cache.exact_min[0], cache.exact_min[1], cache.exact_min[2],
                   cache.exact_max[0], cache.exact_max[1], cache.exact_max[2]);
    }
    cache.exact_bounds_ready = true;
}

void ensure_faces(const TopoDS_Shape& shape, ShapeSpatialCache& cache) {
    std::lock_guard lock(cache.mutex);
    if (cache.faces_ready) return;
    cache.has_free_geometry =
        TopExp_Explorer(shape, TopAbs_EDGE, TopAbs_FACE).More() ||
        TopExp_Explorer(shape, TopAbs_VERTEX, TopAbs_FACE).More();
    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> fmap;
    TopExp::MapShapes(shape, TopAbs_FACE, fmap);
    cache.faces.reserve(static_cast<std::size_t>(fmap.Extent()));
    for (int i = 1; i <= fmap.Extent(); ++i) {
        FaceBoxInfo info;
        info.face = TopoDS::Face(fmap(i));
        info.tolerance = BRep_Tool::Tolerance(info.face);
        Bnd_Box fbox;
        BRepBndLib::AddOptimal(info.face, fbox, false, true);
        if (!fbox.IsVoid()) {
            fbox.Get(info.xmin, info.ymin, info.zmin, info.xmax, info.ymax, info.zmax);
        }
        populate_face_geom(info);
        cache.faces.push_back(std::move(info));
    }
    cache.faces_ready = true;
}

void ensure_solids(const TopoDS_Shape& shape, ShapeSpatialCache& cache) {
    std::lock_guard lock(cache.mutex);
    if (cache.solids_ready) return;
    {
        TopExp_Explorer vexp(shape, TopAbs_VERTEX);
        if (vexp.More()) {
            cache.has_any_vertex = true;
            cache.first_vertex = BRep_Tool::Pnt(TopoDS::Vertex(vexp.Current()));
        }
    }
    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> smap;
    TopExp::MapShapes(shape, TopAbs_SOLID, smap);
    cache.pure_solids =
        smap.Extent() > 0 &&
        !TopExp_Explorer(shape, TopAbs_FACE, TopAbs_SOLID).More() &&
        !TopExp_Explorer(shape, TopAbs_EDGE, TopAbs_SOLID).More() &&
        !TopExp_Explorer(shape, TopAbs_VERTEX, TopAbs_SOLID).More();
    cache.solids.reserve(static_cast<std::size_t>(smap.Extent()));
    for (int i = 1; i <= smap.Extent(); ++i) {
        SolidBoxInfo info;
        info.solid = TopoDS::Solid(smap(i));
        Bnd_Box sbox;
        BRepBndLib::AddOptimal(info.solid, sbox, false, true);
        if (!sbox.IsVoid()) {
            sbox.Get(info.xmin, info.ymin, info.zmin, info.xmax, info.ymax, info.zmax);
        }
        for (TopExp_Explorer sexp(info.solid, TopAbs_SHELL); sexp.More(); sexp.Next()) {
            info.shell_count++;
            TopExp_Explorer vexp(sexp.Current(), TopAbs_VERTEX);
            if (vexp.More()) {
                info.shell_vertices.push_back(BRep_Tool::Pnt(TopoDS::Vertex(vexp.Current())));
            } else {
                info.all_shells_have_vertex = false;
            }
        }
        if (info.shell_count == 0) info.all_shells_have_vertex = false;
        cache.solids.push_back(std::move(info));
    }
    cache.solids_ready = true;
}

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

void ensure_solid_faces_locked(SolidBoxInfo& s) {
    if (s.solid_faces_ready) return;
    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> fmap;
    TopExp::MapShapes(s.solid, TopAbs_FACE, fmap);
    s.solid_faces.reserve(static_cast<std::size_t>(fmap.Extent()));
    for (int i = 1; i <= fmap.Extent(); ++i) {
        SolidFaceInter fi;
        fi.face = TopoDS::Face(fmap(i));
        fi.tolerance = BRep_Tool::Tolerance(fi.face);
        Bnd_Box fbox;
        BRepBndLib::AddOptimal(fi.face, fbox, false, true);
        if (!fbox.IsVoid()) {
            fbox.Get(fi.xmin, fi.ymin, fi.zmin, fi.xmax, fi.ymax, fi.zmax);
        }
        populate_face_geom(fi);
        s.solid_faces.push_back(std::move(fi));
    }
    s.solid_faces_ready = true;
}

// Analytical exact ray/line vs untrimmed bilinear patch (Ramsey et al., 2004).
// Returns:
//   >= 0 : exact count of clean transverse hits with t in [t_min, t_max] (and if t in [t_near_lo, t_near_hi] -> -1)
//   -1   : ambiguous (near boundary, grazing, degenerate, or near t_min/t_max) -> fall back to OCCT
int ray_bilinear_hits(
    const SolidFaceInter& fi,
    const gp_Pnt& o, const gp_Dir& dir,
    double t_min, double t_max, double t_margin,
    double min_cos_angle) {
    const double dx = dir.X(), dy = dir.Y(), dz = dir.Z();
    // Construct two unit vectors N1, N2 orthogonal to dir.
    double ax = 0.0, ay = 0.0, az = 0.0;
    if (std::abs(dx) <= std::abs(dy) && std::abs(dx) <= std::abs(dz)) ax = 1.0;
    else if (std::abs(dy) <= std::abs(dz)) ay = 1.0;
    else az = 1.0;
    double n1x = dy * az - dz * ay;
    double n1y = dz * ax - dx * az;
    double n1z = dx * ay - dy * ax;
    const double n1len = std::sqrt(n1x * n1x + n1y * n1y + n1z * n1z);
    if (n1len < 1e-12) return -1;
    n1x /= n1len; n1y /= n1len; n1z /= n1len;
    const double n2x = dy * n1z - dz * n1y;
    const double n2y = dz * n1x - dx * n1z;
    const double n2z = dx * n1y - dy * n1x;

    // S(u,v) - o = a*u*v + b*u + c*v + d
    const double axv = fi.q11.X() - fi.q10.X() - fi.q01.X() + fi.q00.X();
    const double ayv = fi.q11.Y() - fi.q10.Y() - fi.q01.Y() + fi.q00.Y();
    const double azv = fi.q11.Z() - fi.q10.Z() - fi.q01.Z() + fi.q00.Z();
    const double bxv = fi.q10.X() - fi.q00.X();
    const double byv = fi.q10.Y() - fi.q00.Y();
    const double bzv = fi.q10.Z() - fi.q00.Z();
    const double cxv = fi.q01.X() - fi.q00.X();
    const double cyv = fi.q01.Y() - fi.q00.Y();
    const double czv = fi.q01.Z() - fi.q00.Z();
    const double dxv = fi.q00.X() - o.X();
    const double dyv = fi.q00.Y() - o.Y();
    const double dzv = fi.q00.Z() - o.Z();

    const double A1 = axv * n1x + ayv * n1y + azv * n1z;
    const double B1 = bxv * n1x + byv * n1y + bzv * n1z;
    const double C1 = cxv * n1x + cyv * n1y + czv * n1z;
    const double D1 = dxv * n1x + dyv * n1y + dzv * n1z;
    const double A2 = axv * n2x + ayv * n2y + azv * n2z;
    const double B2 = bxv * n2x + byv * n2y + bzv * n2z;
    const double C2 = cxv * n2x + cyv * n2y + czv * n2z;
    const double D2 = dxv * n2x + dyv * n2y + dzv * n2z;

    const double qa = A1 * C2 - A2 * C1;
    const double qb = A1 * D2 - A2 * D1 + B1 * C2 - B2 * C1;
    const double qc = B1 * D2 - B2 * D1;
    const double scale = std::abs(qa) + std::abs(qb) + std::abs(qc);
    if (scale < 1e-11) return -1;

    double vs[2];
    int nv = 0;
    if (std::abs(qa) <= 1e-11 * scale) {
        if (std::abs(qb) <= 1e-11 * scale) return -1;
        vs[nv++] = -qc / qb;
    } else {
        const double disc = qb * qb - 4.0 * qa * qc;
        const double disc_scale = qb * qb + 4.0 * std::abs(qa * qc) + 1e-12;
        if (disc < -1e-10 * disc_scale) {
            return 0;
        }
        if (disc <= 1e-10 * disc_scale) {
            return -1;
        }
        const double sdisc = std::sqrt(disc);
        const double q = -0.5 * (qb + (qb >= 0.0 ? sdisc : -sdisc));
        if (std::abs(q) > 1e-14) {
            vs[nv++] = q / qa;
            vs[nv++] = qc / q;
        } else {
            vs[nv++] = (-qb + sdisc) / (2.0 * qa);
            vs[nv++] = (-qb - sdisc) / (2.0 * qa);
        }
    }

    constexpr double uv_outer = 1e-3;
    constexpr double uv_inner = 1e-4;
    int hits = 0;
    for (int i = 0; i < nv; ++i) {
        const double v = vs[i];
        if (v < -uv_outer || v > 1.0 + uv_outer) continue;
        const double den1 = A1 * v + B1;
        const double den2 = A2 * v + B2;
        double u = 0.0;
        if (std::abs(den1) >= std::abs(den2)) {
            if (std::abs(den1) < 1e-10) return -1;
            u = -(C1 * v + D1) / den1;
        } else {
            if (std::abs(den2) < 1e-10) return -1;
            u = -(C2 * v + D2) / den2;
        }
        if (u < -uv_outer || u > 1.0 + uv_outer) continue;
        // Compute 3D point and ray parameter t.
        const double px = axv * u * v + bxv * u + cxv * v + dxv;
        const double py = ayv * u * v + byv * u + cyv * v + dyv;
        const double pz = azv * u * v + bzv * u + czv * v + dzv;
        const double t = px * dx + py * dy + pz * dz;
        if (t < t_min - t_margin || t > t_max + t_margin) continue;
        // Root lies near or inside [t_min, t_max] and near or inside [0, 1]^2.
        if (u <= uv_inner || u >= 1.0 - uv_inner || v <= uv_inner || v >= 1.0 - uv_inner) return -1;
        if (t <= t_min + t_margin || t >= t_max - t_margin) return -1;
        // Check transverse crossing angle.
        const double dux = axv * v + bxv, duy = ayv * v + byv, duz = azv * v + bzv;
        const double dvx = axv * u + cxv, dvy = ayv * u + cyv, dvz = azv * u + czv;
        const double nx = duy * dvz - duz * dvy;
        const double ny = duz * dvx - dux * dvz;
        const double nz = dux * dvy - duy * dvx;
        const double nlen = std::sqrt(nx * nx + ny * ny + nz * nz);
        if (nlen < 1e-12) return -1;
        const double cos_ang = std::abs(nx * dx + ny * dy + nz * dz) / nlen;
        if (cos_ang < min_cos_angle) return -1;
        hits++;
    }
    return hits;
}

// Fast exact test whether a line segment (p1, p2) can have a 1D overlap > eps with a bilinear patch.
// Returns true ONLY if it is mathematically proven the segment CANNOT overlap by > eps.
bool bilinear_provably_no_1d_overlap(
    const SolidFaceInter& fi,
    const gp_Pnt& p1, const gp_Pnt& p2, double dist, double eps) {
    if (dist <= 1e-6) return false;
    const gp_Dir dir((p2.X() - p1.X()) / dist, (p2.Y() - p1.Y()) / dist, (p2.Z() - p1.Z()) / dist);
    // For a non-planar bilinear patch, a straight segment can only have > eps overlap if
    // the ray-patch polynomial is degenerate/grazing, OR has a near-tangent hit.
    // Checking with t in [-eps, dist + eps] and min_cos_angle = 0.05 (so 2*tau / 0.05 << 0.1*eps):
    const double tau = std::max(fi.tolerance, 1e-6);
    if (2.0 * tau / 0.05 >= 0.1 * eps) return false;
    const int hits = ray_bilinear_hits(fi, p1, dir, -eps, dist + eps, 0.0, 0.05);
    // If hits >= 0, every intersection on [-eps, dist+eps] is an isolated transverse point
    // crossing at angle > ~3 deg (thickness < 0.1*eps), so 1D overlap length is provably < eps!
    return hits >= 0;
}

// Fast exact test whether a line segment (p1, p2) can have a 1D overlap > eps with a cylinder face.
// Returns true ONLY if it is mathematically proven the segment CANNOT overlap by > eps.
bool cylinder_provably_no_1d_overlap(
    const SolidFaceInter& fi,
    const gp_Pnt& p1, const gp_Pnt& p2, double dist, double eps) {
    if (!fi.is_cylinder || dist <= 1e-6 || fi.cyl_radius <= 1e-6) return false;
    const double dx = (p2.X() - p1.X()) / dist;
    const double dy = (p2.Y() - p1.Y()) / dist;
    const double dz = (p2.Z() - p1.Z()) / dist;
    const double ax = fi.cyl_axis.X(), ay = fi.cyl_axis.Y(), az = fi.cyl_axis.Z();
    // Component of dir perpendicular to cylinder axis
    const double da = dx * ax + dy * ay + dz * az;
    const double px = dx - da * ax, py = dy - da * ay, pz = dz - da * az;
    const double plen2 = px * px + py * py + pz * pz;
    const double rx = p1.X() - fi.cyl_origin.X();
    const double ry = p1.Y() - fi.cyl_origin.Y();
    const double rz = p1.Z() - fi.cyl_origin.Z();
    const double ra = rx * ax + ry * ay + rz * az;
    const double qx = rx - ra * ax, qy = ry - ra * ay, qz = rz - ra * az;
    const double tau = std::max(fi.tolerance, 1e-6);
    if (plen2 < 1e-6) {
        // Nearly parallel to cylinder axis (could lie on a generator!).
        // Check radial distance at both endpoints.
        const double r1 = std::sqrt(qx * qx + qy * qy + qz * qz);
        const double q2x = qx + dist * px, q2y = qy + dist * py, q2z = qz + dist * pz;
        const double r2 = std::sqrt(q2x * q2x + q2y * q2y + q2z * q2z);
        const double margin = tau + 1e-4;
        if ((r1 > fi.cyl_radius + margin && r2 > fi.cyl_radius + margin) ||
            (r1 < fi.cyl_radius - margin && r2 < fi.cyl_radius - margin)) {
            return true;
        }
        return false;
    }
    // Line is not parallel to cylinder axis; shortest distance from infinite line to cylinder axis:
    const double plen = std::sqrt(plen2);
    const double ux = px / plen, uy = py / plen, uz = pz / plen;
    const double proj = qx * ux + qy * uy + qz * uz;
    const double cx = qx - proj * ux, cy = qy - proj * uy, cz = qz - proj * uz;
    const double axis_dist = std::sqrt(cx * cx + cy * cy + cz * cz);
    if (axis_dist > fi.cyl_radius + tau + 1e-4) {
        return true; // Infinite line completely misses the cylinder!
    }
    // If the line crosses the cylinder cleanly away from tangency:
    // Crossing angle sine with cylinder surface is sqrt(1 - (axis_dist/R)^2) * plen.
    if (axis_dist < fi.cyl_radius * 0.95 && plen > 0.1) {
        const double sin_ang = std::sqrt(std::max(0.0, 1.0 - (axis_dist / fi.cyl_radius) * (axis_dist / fi.cyl_radius))) * plen;
        if (sin_ang > 0.05 && (2.0 * tau / sin_ang) < 0.1 * eps) {
            return true; // Isolated transverse point crossings only, never a 1D segment > eps!
        }
    }
    return false;
}

// Fast exact AABB-pruned ray-parity point-in-solid test for solids with many faces.
// Uses non-axis-aligned ray directions to avoid symmetry-plane and seam-edge hits.
// Returns TopAbs_IN / TopAbs_OUT when provably exact, or TopAbs_UNKNOWN to fall back.
inline bool ray_hits_box(const gp_Pnt& o, const gp_Dir& d,
                         double xmin, double ymin, double zmin,
                         double xmax, double ymax, double zmax, double pad) {
    double tmin = -pad;
    double tmax = std::numeric_limits<double>::infinity();
    const double ox[3] = {o.X(), o.Y(), o.Z()};
    const double dx[3] = {d.X(), d.Y(), d.Z()};
    const double bmin[3] = {xmin - pad, ymin - pad, zmin - pad};
    const double bmax[3] = {xmax + pad, ymax + pad, zmax + pad};
    for (int i = 0; i < 3; ++i) {
        if (std::abs(dx[i]) < 1e-12) {
            if (ox[i] < bmin[i] || ox[i] > bmax[i]) return false;
        } else {
            const double inv = 1.0 / dx[i];
            double t1 = (bmin[i] - ox[i]) * inv;
            double t2 = (bmax[i] - ox[i]) * inv;
            if (t1 > t2) std::swap(t1, t2);
            if (t1 > tmin) tmin = t1;
            if (t2 < tmax) tmax = t2;
            if (tmin > tmax) return false;
        }
    }
    return tmax >= -pad;
}

TopAbs_State ray_parity_point_in_solid_locked(SolidBoxInfo& s, const gp_Pnt& pt, double tol) {
    ensure_solid_faces_locked(s);
    const double pad = tol + 1e-4;
    static const gp_Dir dirs[2] = {
        gp_Dir(0.7314281, 0.5219317, 0.4388103),
        gp_Dir(-0.4123913, 0.7812347, 0.4685129)
    };
    for (int r = 0; r < 2; ++r) {
        const gp_Dir& dir = dirs[r];
        const gp_Lin ray(pt, dir);
        bool ambiguous = false;
        int crossings = 0;
        for (auto& fi : s.solid_faces) {
            if (!ray_hits_box(pt, dir, fi.xmin, fi.ymin, fi.zmin, fi.xmax, fi.ymax, fi.zmax, pad)) {
                continue;
            }
            if (fi.surface_type == GeomAbs_Plane || fi.is_planar_quad) {
                const double nd = dir.X() * fi.plane_normal.X() +
                                  dir.Y() * fi.plane_normal.Y() +
                                  dir.Z() * fi.plane_normal.Z();
                const double sd = (pt.X() - fi.plane_origin.X()) * fi.plane_normal.X() +
                                  (pt.Y() - fi.plane_origin.Y()) * fi.plane_normal.Y() +
                                  (pt.Z() - fi.plane_origin.Z()) * fi.plane_normal.Z();
                if (std::abs(nd) < 1e-6) {
                    if (std::abs(sd) <= pad) { ambiguous = true; break; }
                    continue;
                }
                const double w = -sd / nd;
                if (w < -pad) continue;
                const gp_Pnt hit(pt.X() + w * dir.X(), pt.Y() + w * dir.Y(), pt.Z() + w * dir.Z());
                if (!point_in_box(hit, fi.xmin, fi.ymin, fi.zmin, fi.xmax, fi.ymax, fi.zmax, pad)) {
                    continue;
                }
            }
            if (fi.is_bilinear) {
                const int bhits = ray_bilinear_hits(fi, pt, dir, 0.0, 1e18, tol * 2.0, 1e-3);
                if (bhits >= 0) {
                    crossings += bhits;
                    continue;
                }
                ambiguous = true;
                break;
            }
            if (!fi.intersector) {
                fi.intersector = std::make_unique<IntCurvesFace_Intersector>(fi.face, std::max(fi.tolerance, 1e-7));
            }
            fi.intersector->Perform(ray, -pad, std::numeric_limits<double>::max());
            if (!fi.intersector->IsDone()) { ambiguous = true; break; }
            const int np = fi.intersector->NbPnt();
            for (int k = 1; k <= np; ++k) {
                const double w = fi.intersector->WParameter(k);
                if (w <= tol * 2.0) { ambiguous = true; break; }
                if (fi.intersector->State(k) != TopAbs_IN) { ambiguous = true; break; }
                const auto tr = fi.intersector->Transition(k);
                if (tr != IntCurveSurface_In && tr != IntCurveSurface_Out) { ambiguous = true; break; }
                crossings++;
            }
            if (ambiguous) break;
        }
        if (!ambiguous) {
            return (crossings & 1) ? TopAbs_IN : TopAbs_OUT;
        }
    }
    return TopAbs_UNKNOWN;
}

TopAbs_State classify_point_in_solids(const TopoDS_Shape& shape, ShapeSpatialCache& cache, const gp_Pnt& pt, double tol) {
    ensure_solids(shape, cache);
    std::lock_guard lock(cache.mutex);
    TopAbs_State result = TopAbs_OUT;
    const double pad = tol + 1e-4;
    for (auto& s : cache.solids) {
        if (!point_in_box(pt, s.xmin, s.ymin, s.zmin, s.xmax, s.ymax, s.zmax, pad)) continue;
        TopAbs_State st = ray_parity_point_in_solid_locked(s, pt, tol);
        if (st == TopAbs_UNKNOWN) {
            if (!s.classifier) {
                s.classifier = std::make_unique<BRepClass3d_SolidClassifier>(s.solid);
            }
            s.classifier->Perform(pt, tol);
            st = s.classifier->State();
        }
        if (st == TopAbs_IN) return TopAbs_IN;
        if (st == TopAbs_ON) result = TopAbs_ON;
    }
    return result;
}

// Fast exact check: returns true if the open segment (p1, p2) provably has zero-length
// intersection with `obs` (midpoint strictly OUT and no face of `obs` crosses/grazes the open segment).
bool segment_provably_outside_solid(
    const gp_Pnt& p1, const gp_Pnt& p2, double dist,
    double sx0, double sy0, double sz0, double sx1, double sy1, double sz1,
    const TopoDS_Shape& shape, ShapeSpatialCache& cache, double eps) {
    if (dist <= 1e-4) return false;
    ensure_solids(shape, cache);
    const gp_Dir dir((p2.X() - p1.X()) / dist, (p2.Y() - p1.Y()) / dist, (p2.Z() - p1.Z()) / dist);
    const gp_Lin line(p1, dir);
    const gp_Pnt mid(0.5 * (p1.X() + p2.X()), 0.5 * (p1.Y() + p2.Y()), 0.5 * (p1.Z() + p2.Z()));
    const double pad = eps + 1e-5;
    std::lock_guard lock(cache.mutex);
    for (auto& s : cache.solids) {
        if (!boxes_overlap(sx0, sy0, sz0, sx1, sy1, sz1, s.xmin, s.ymin, s.zmin, s.xmax, s.ymax, s.zmax, pad)) {
            continue;
        }
        // Check midpoint is strictly outside this solid.
        if (point_in_box(mid, s.xmin, s.ymin, s.zmin, s.xmax, s.ymax, s.zmax, 1e-4)) {
            const auto st = ray_parity_point_in_solid_locked(s, mid, 1e-5);
            if (st != TopAbs_OUT) return false;
        }
        ensure_solid_faces_locked(s);
        for (auto& fi : s.solid_faces) {
            if (!boxes_overlap(sx0, sy0, sz0, sx1, sy1, sz1,
                               fi.xmin, fi.ymin, fi.zmin, fi.xmax, fi.ymax, fi.zmax, pad)) {
                continue;
            }
            if (fi.surface_type == GeomAbs_Plane || fi.is_planar_quad) {
                const double s1 = (p1.X() - fi.plane_origin.X()) * fi.plane_normal.X() +
                                  (p1.Y() - fi.plane_origin.Y()) * fi.plane_normal.Y() +
                                  (p1.Z() - fi.plane_origin.Z()) * fi.plane_normal.Z();
                const double s2 = (p2.X() - fi.plane_origin.X()) * fi.plane_normal.X() +
                                  (p2.Y() - fi.plane_origin.Y()) * fi.plane_normal.Y() +
                                  (p2.Z() - fi.plane_origin.Z()) * fi.plane_normal.Z();
                const double tau = std::max(fi.tolerance, 1e-6);
                if ((s1 > tau && s2 > tau) || (s1 < -tau && s2 < -tau)) continue;
                const double ds = s2 - s1;
                if (std::abs(ds) > 1e-9) {
                    const double t = -s1 / ds * dist;
                    if (t < 1e-5 || t > dist - 1e-5) continue;
                    const gp_Pnt hit(p1.X() + t * dir.X(), p1.Y() + t * dir.Y(), p1.Z() + t * dir.Z());
                    if (!point_in_box(hit, fi.xmin, fi.ymin, fi.zmin, fi.xmax, fi.ymax, fi.zmax, pad)) continue;
                }
            }
            if (fi.is_bilinear) {
                const int bhits = ray_bilinear_hits(fi, p1, dir, 1e-5, dist - 1e-5, 1e-5, 1e-3);
                if (bhits == 0) continue;
                return false;
            }
            if (!fi.intersector) {
                fi.intersector = std::make_unique<IntCurvesFace_Intersector>(fi.face, std::max(fi.tolerance, 1e-7));
            }
            fi.intersector->Perform(line, 1e-5, dist - 1e-5);
            if (!fi.intersector->IsDone()) return false;
            if (fi.intersector->NbPnt() > 0) return false;
        }
    }
    return true;
}

double solid_volume_cached(SolidBoxInfo& s, ShapeSpatialCache& cache) {
    std::lock_guard lock(cache.mutex);
    if (!s.volume_computed) {
        GProp_GProps props;
        BRepGProp::VolumeProperties(s.solid, props);
        s.volume = props.Mass();
        s.volume_computed = true;
    }
    return s.volume;
}

double total_edge_length(const TopoDS_Shape& shape) {
    double total = 0.0;
    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> emap;
    TopExp::MapShapes(shape, TopAbs_EDGE, emap);
    for (int i = 1; i <= emap.Extent(); ++i) {
        GProp_GProps props;
        BRepGProp::LinearProperties(emap(i), props);
        total += props.Mass();
    }
    return total;
}

// Fast exact check: returns true if the open segment (p1, p2) provably lies wholly inside `container`
// (midpoint strictly IN some solid of container and no face of that solid crosses the open segment).
bool segment_provably_inside_solid(
    const gp_Pnt& p1, const gp_Pnt& p2, double dist,
    double sx0, double sy0, double sz0, double sx1, double sy1, double sz1,
    const TopoDS_Shape& shape, ShapeSpatialCache& cache, double eps) {
    if (dist <= 1e-4) return false;
    ensure_solids(shape, cache);
    const gp_Dir dir((p2.X() - p1.X()) / dist, (p2.Y() - p1.Y()) / dist, (p2.Z() - p1.Z()) / dist);
    const gp_Lin line(p1, dir);
    const gp_Pnt mid(0.5 * (p1.X() + p2.X()), 0.5 * (p1.Y() + p2.Y()), 0.5 * (p1.Z() + p2.Z()));
    const double pad = eps + 1e-5;
    std::lock_guard lock(cache.mutex);
    for (auto& s : cache.solids) {
        if (!point_in_box(mid, s.xmin, s.ymin, s.zmin, s.xmax, s.ymax, s.zmax, 1e-4)) continue;
        if (ray_parity_point_in_solid_locked(s, mid, 1e-5) != TopAbs_IN) continue;
        ensure_solid_faces_locked(s);
        bool clear_of_faces = true;
        for (auto& fi : s.solid_faces) {
            if (!boxes_overlap(sx0, sy0, sz0, sx1, sy1, sz1,
                               fi.xmin, fi.ymin, fi.zmin, fi.xmax, fi.ymax, fi.zmax, pad)) {
                continue;
            }
            if (fi.surface_type == GeomAbs_Plane || fi.is_planar_quad) {
                const double s1 = (p1.X() - fi.plane_origin.X()) * fi.plane_normal.X() +
                                  (p1.Y() - fi.plane_origin.Y()) * fi.plane_normal.Y() +
                                  (p1.Z() - fi.plane_origin.Z()) * fi.plane_normal.Z();
                const double s2 = (p2.X() - fi.plane_origin.X()) * fi.plane_normal.X() +
                                  (p2.Y() - fi.plane_origin.Y()) * fi.plane_normal.Y() +
                                  (p2.Z() - fi.plane_origin.Z()) * fi.plane_normal.Z();
                const double tau = std::max(fi.tolerance, 1e-6);
                if ((s1 > tau && s2 > tau) || (s1 < -tau && s2 < -tau)) continue;
                const double ds = s2 - s1;
                if (std::abs(ds) > 1e-9) {
                    const double t = -s1 / ds * dist;
                    if (t < 1e-5 || t > dist - 1e-5) continue;
                    const gp_Pnt hit(p1.X() + t * dir.X(), p1.Y() + t * dir.Y(), p1.Z() + t * dir.Z());
                    if (!point_in_box(hit, fi.xmin, fi.ymin, fi.zmin, fi.xmax, fi.ymax, fi.zmax, pad)) continue;
                }
            }
            if (fi.is_bilinear) {
                const int bhits = ray_bilinear_hits(fi, p1, dir, 1e-5, dist - 1e-5, 1e-5, 1e-3);
                if (bhits == 0) continue;
                clear_of_faces = false;
                break;
            }
            if (!fi.intersector) {
                fi.intersector = std::make_unique<IntCurvesFace_Intersector>(fi.face, std::max(fi.tolerance, 1e-7));
            }
            fi.intersector->Perform(line, 1e-5, dist - 1e-5);
            if (!fi.intersector->IsDone() || fi.intersector->NbPnt() > 0) {
                clear_of_faces = false;
                break;
            }
        }
        if (clear_of_faces) return true;
    }
    return false;
}

bool segment_is_clear(
    const gp_Pnt& p1,
    const gp_Pnt& p2,
    double dist,
    const TopoDS_Shape& container_shape,
    ShapeSpatialCache& container_cache,
    const std::vector<std::pair<TopoDS_Shape, std::shared_ptr<ShapeSpatialCache>>>& obstacles,
    std::vector<SolidFaceInter>& all_faces,
    double eps) {
    const double sx0 = std::min(p1.X(), p2.X());
    const double sy0 = std::min(p1.Y(), p2.Y());
    const double sz0 = std::min(p1.Z(), p2.Z());
    const double sx1 = std::max(p1.X(), p2.X());
    const double sy1 = std::max(p1.Y(), p2.Y());
    const double sz1 = std::max(p1.Z(), p2.Z());

    // Stage 1: Exact necessary-condition point classification at interior sample points.
    if (dist > 1e-4) {
        constexpr double pt_tol = 1e-5;
        constexpr double ts[3] = {0.5, 0.25, 0.75};
        for (double t : ts) {
            const gp_Pnt pt(
                p1.X() + t * (p2.X() - p1.X()),
                p1.Y() + t * (p2.Y() - p1.Y()),
                p1.Z() + t * (p2.Z() - p1.Z()));
            if (classify_point_in_solids(container_shape, container_cache, pt, pt_tol) == TopAbs_OUT) {
                return false;
            }
            for (const auto& obs : obstacles) {
                if (obs.second->tol_bounds_void) continue;
                if (!point_in_box(pt, obs.second->tol_min[0], obs.second->tol_min[1], obs.second->tol_min[2],
                                  obs.second->tol_max[0], obs.second->tol_max[1], obs.second->tol_max[2], pt_tol + 1e-4)) {
                    continue;
                }
                if (classify_point_in_solids(obs.first, *obs.second, pt, pt_tol) == TopAbs_IN) {
                    return false;
                }
            }
        }
    }

    // Stage 2: Exact unnamed OCCT segment checks (with provable fast paths skipping heavy booleans).
    TopoDS_Edge seg;
    bool seg_built = false;
    auto get_seg = [&]() -> const TopoDS_Edge& {
        if (!seg_built) {
            seg = BRepBuilderAPI_MakeEdge(p1, p2).Edge();
            seg_built = true;
        }
        return seg;
    };

    if (!segment_provably_inside_solid(p1, p2, dist, sx0, sy0, sz0, sx1, sy1, sz1, container_shape, container_cache, eps)) {
        BRepAlgoAPI_Cut cut;
        NCollection_List<TopoDS_Shape> args, tools;
        args.Append(get_seg());
        tools.Append(container_shape);
        cut.SetArguments(args);
        cut.SetTools(tools);
        cut.SetNonDestructive(true);
        cut.SetToFillHistory(false);
        cut.SetRunParallel(false);
        cut.Build();
        if (!cut.IsDone() || cut.HasErrors()) return false;
        if (total_edge_length(cut.Shape()) > eps) return false;
    }

    for (const auto& obs : obstacles) {
        if (obs.second->tol_bounds_void) continue;
        if (!boxes_overlap(sx0, sy0, sz0, sx1, sy1, sz1,
                           obs.second->tol_min[0], obs.second->tol_min[1], obs.second->tol_min[2],
                           obs.second->tol_max[0], obs.second->tol_max[1], obs.second->tol_max[2], eps + 1e-5)) {
            continue;
        }
        if (segment_provably_outside_solid(p1, p2, dist, sx0, sy0, sz0, sx1, sy1, sz1, obs.first, *obs.second, eps)) {
            continue;
        }
        BRepAlgoAPI_Common common;
        NCollection_List<TopoDS_Shape> args, tools;
        args.Append(get_seg());
        tools.Append(obs.first);
        common.SetArguments(args);
        common.SetTools(tools);
        common.SetNonDestructive(true);
        common.SetToFillHistory(false);
        common.SetRunParallel(false);
        common.Build();
        if (!common.IsDone() || common.HasErrors()) return false;
        if (total_edge_length(common.Shape()) > eps) return false;
    }

    // Check zero-length contact against all nearby boundary faces.
    BRep_Builder builder;
    TopoDS_Compound nearby;
    builder.MakeCompound(nearby);
    bool has_nearby = false;
    for (const auto& f : all_faces) {
        if (!boxes_overlap(sx0, sy0, sz0, sx1, sy1, sz1,
                           f.xmin, f.ymin, f.zmin, f.xmax, f.ymax, f.zmax, eps + 1e-5)) {
            continue;
        }
        if (f.surface_type == GeomAbs_Plane || f.is_planar_quad) {
            const double nx = f.plane_normal.X();
            const double ny = f.plane_normal.Y();
            const double nz = f.plane_normal.Z();
            const double s1 = (p1.X() - f.plane_origin.X()) * nx +
                              (p1.Y() - f.plane_origin.Y()) * ny +
                              (p1.Z() - f.plane_origin.Z()) * nz;
            const double s2 = (p2.X() - f.plane_origin.X()) * nx +
                              (p2.Y() - f.plane_origin.Y()) * ny +
                              (p2.Z() - f.plane_origin.Z()) * nz;
            const double tau = std::max(f.tolerance, 1e-6);
            if ((s1 > tau && s2 > tau) || (s1 < -tau && s2 < -tau)) {
                continue;
            }
            const double ds = std::abs(s2 - s1);
            if (ds > 0.0 && (2.0 * tau * dist / ds) < 0.1 * eps) {
                continue;
            }
        } else if (f.is_bilinear) {
            if (bilinear_provably_no_1d_overlap(f, p1, p2, dist, eps)) {
                continue;
            }
        } else if (f.is_cylinder) {
            if (cylinder_provably_no_1d_overlap(f, p1, p2, dist, eps)) {
                continue;
            }
        }
        builder.Add(nearby, f.face);
        has_nearby = true;
    }
    if (has_nearby) {
        BRepAlgoAPI_Common common;
        NCollection_List<TopoDS_Shape> args, tools;
        args.Append(get_seg());
        tools.Append(nearby);
        common.SetArguments(args);
        common.SetTools(tools);
        common.SetNonDestructive(true);
        common.SetToFillHistory(false);
        common.SetRunParallel(false);
        common.Build();
        if (!common.IsDone() || common.HasErrors()) return false;
        if (total_edge_length(common.Shape()) > eps) return false;
    }
    return true;
}

struct WitnessBufferCache {
    std::vector<cad_shape> faces;
    std::vector<uint32_t> pair_indices;
    cad_shape container = 0;
    std::vector<cad_shape> obstacles;
    double max_distance = 0.0;
    double eps = 0.0;
    std::vector<uint8_t> bytes;
    bool valid = false;
};

thread_local WitnessBufferCache g_witness_cache;

double compute_shape_distance_exact(
    const TopoDS_Shape& first_shape,
    ShapeSpatialCache& first_cache,
    const TopoDS_Shape& second_shape,
    ShapeSpatialCache& second_cache) {
    ensure_tol_bounds(first_shape, first_cache);
    ensure_tol_bounds(second_shape, second_cache);
    if (!first_cache.tol_bounds_void && !second_cache.tol_bounds_void) {
        ensure_faces(first_shape, first_cache);
        ensure_faces(second_shape, second_cache);
        const bool first_large = first_cache.faces.size() > 16 && !first_cache.has_free_geometry;
        const bool second_large = second_cache.faces.size() > 16 && !second_cache.has_free_geometry;
        if (first_large || second_large) {
            const bool swap_ab = second_large && (!first_large || second_cache.faces.size() > first_cache.faces.size());
            const TopoDS_Shape& big_shape = swap_ab ? second_shape : first_shape;
            ShapeSpatialCache& big_cache = swap_ab ? second_cache : first_cache;
            const TopoDS_Shape& small_shape = swap_ab ? first_shape : second_shape;
            ShapeSpatialCache& small_cache = swap_ab ? first_cache : second_cache;

            if (boxes_overlap(big_cache.tol_min[0], big_cache.tol_min[1], big_cache.tol_min[2],
                              big_cache.tol_max[0], big_cache.tol_max[1], big_cache.tol_max[2],
                              small_cache.tol_min[0], small_cache.tol_min[1], small_cache.tol_min[2],
                              small_cache.tol_max[0], small_cache.tol_max[1], small_cache.tol_max[2], 1e-4)) {
                ensure_solids(big_shape, big_cache);
                ensure_solids(small_shape, small_cache);
                if (!big_cache.solids.empty()) {
                    if (small_cache.has_any_vertex &&
                        classify_point_in_solids(big_shape, big_cache, small_cache.first_vertex, 1e-7) == TopAbs_IN) {
                        return 0.0;
                    }
                    for (const auto& s : small_cache.solids) {
                        for (const auto& v : s.shell_vertices) {
                            if (classify_point_in_solids(big_shape, big_cache, v, 1e-7) == TopAbs_IN) {
                                return 0.0;
                            }
                        }
                    }
                }
                if (!small_cache.solids.empty()) {
                    for (const auto& s : big_cache.solids) {
                        for (const auto& v : s.shell_vertices) {
                            if (classify_point_in_solids(small_shape, small_cache, v, 1e-7) == TopAbs_IN) {
                                return 0.0;
                            }
                        }
                    }
                }
                if (!small_cache.has_free_geometry && !small_cache.faces.empty()) {
                    std::vector<uint8_t> big_touch(big_cache.faces.size(), 0);
                    std::vector<uint8_t> small_touch(small_cache.faces.size(), 0);
                    std::vector<std::size_t> big_cand;
                    for (std::size_t i = 0; i < big_cache.faces.size(); ++i) {
                        const auto& fb = big_cache.faces[i];
                        if (boxes_overlap(fb.xmin, fb.ymin, fb.zmin, fb.xmax, fb.ymax, fb.zmax,
                                          small_cache.tol_min[0], small_cache.tol_min[1], small_cache.tol_min[2],
                                          small_cache.tol_max[0], small_cache.tol_max[1], small_cache.tol_max[2], 1e-4)) {
                            big_cand.push_back(i);
                        }
                    }
                    std::size_t nb_t = 0, ns_t = 0;
                    for (std::size_t j = 0; j < small_cache.faces.size(); ++j) {
                        const auto& fs = small_cache.faces[j];
                        if (!boxes_overlap(fs.xmin, fs.ymin, fs.zmin, fs.xmax, fs.ymax, fs.zmax,
                                           big_cache.tol_min[0], big_cache.tol_min[1], big_cache.tol_min[2],
                                           big_cache.tol_max[0], big_cache.tol_max[1], big_cache.tol_max[2], 1e-4)) {
                            continue;
                        }
                        for (std::size_t i : big_cand) {
                            const auto& fb = big_cache.faces[i];
                            if (boxes_overlap(fb.xmin, fb.ymin, fb.zmin, fb.xmax, fb.ymax, fb.zmax,
                                              fs.xmin, fs.ymin, fs.zmin, fs.xmax, fs.ymax, fs.zmax, 1e-4)) {
                                if (!big_touch[i]) { big_touch[i] = 1; nb_t++; }
                                if (!small_touch[j]) { small_touch[j] = 1; ns_t++; }
                            }
                        }
                    }
                    if (nb_t > 0 && ns_t > 0 && (nb_t < big_cache.faces.size() || ns_t < small_cache.faces.size())) {
                        BRep_Builder tbuilder;
                        TopoDS_Compound tb, ts;
                        tbuilder.MakeCompound(tb);
                        tbuilder.MakeCompound(ts);
                        for (std::size_t i = 0; i < big_cache.faces.size(); ++i)
                            if (big_touch[i]) tbuilder.Add(tb, big_cache.faces[i].face);
                        for (std::size_t j = 0; j < small_cache.faces.size(); ++j)
                            if (small_touch[j]) tbuilder.Add(ts, small_cache.faces[j].face);
                        BRepExtrema_DistShapeShape tq;
                        tq.SetFlag(Extrema_ExtFlag_MIN);
                        tq.SetAlgo(Extrema_ExtAlgo_Tree);
                        tq.LoadS1(tb);
                        tq.LoadS2(ts);
                        tq.Perform();
                        if (tq.IsDone() && tq.NbSolution() > 0 && tq.Value() == 0.0) {
                            return 0.0;
                        }
                    }
                }
            }

            const std::size_t nf = big_cache.faces.size();
            std::vector<double> lbs(nf);
            double min_lb = std::numeric_limits<double>::infinity();
            for (std::size_t i = 0; i < nf; ++i) {
                const auto& f = big_cache.faces[i];
                const double lb = box_min_dist(
                    f.xmin, f.ymin, f.zmin, f.xmax, f.ymax, f.zmax,
                    small_cache.tol_min[0], small_cache.tol_min[1], small_cache.tol_min[2],
                    small_cache.tol_max[0], small_cache.tol_max[1], small_cache.tol_max[2]);
                lbs[i] = lb;
                if (lb < min_lb) min_lb = lb;
            }

            std::vector<uint8_t> tested(nf, 0);
            BRep_Builder builder;
            TopoDS_Compound initial_faces;
            builder.MakeCompound(initial_faces);
            std::size_t initial_count = 0;
            const double cutoff = min_lb + 1.0;
            for (std::size_t i = 0; i < nf; ++i) {
                if (lbs[i] <= cutoff) {
                    builder.Add(initial_faces, big_cache.faces[i].face);
                    tested[i] = 1;
                    initial_count++;
                }
            }
            if (initial_count > 0 && initial_count < nf / 2) {
                BRepExtrema_DistShapeShape query;
                query.SetFlag(Extrema_ExtFlag_MIN);
                query.SetAlgo(Extrema_ExtAlgo_Tree);
                query.LoadS1(initial_faces);
                query.LoadS2(small_shape);
                query.Perform();
                if (query.IsDone() && query.NbSolution() > 0) {
                    double best = query.Value();
                    if (std::isfinite(best) && best >= 0.0) {
                        if (best == 0.0) return 0.0;
                        TopoDS_Compound rem_faces;
                        builder.MakeCompound(rem_faces);
                        std::size_t rem_count = 0;
                        for (std::size_t i = 0; i < nf; ++i) {
                            if (!tested[i] && lbs[i] <= best + 1e-6) {
                                builder.Add(rem_faces, big_cache.faces[i].face);
                                rem_count++;
                            }
                        }
                        if (rem_count == 0) return best;
                        BRepExtrema_DistShapeShape rem_query;
                        rem_query.SetFlag(Extrema_ExtFlag_MIN);
                        rem_query.SetAlgo(Extrema_ExtAlgo_Tree);
                        rem_query.LoadS1(rem_faces);
                        rem_query.LoadS2(small_shape);
                        rem_query.Perform();
                        if (rem_query.IsDone() && rem_query.NbSolution() > 0) {
                            const double rem_val = rem_query.Value();
                            if (std::isfinite(rem_val) && rem_val >= 0.0) {
                                return std::min(best, rem_val);
                            }
                        }
                    }
                }
            }
        }
    }

    BRepExtrema_DistShapeShape distance;
    distance.SetFlag(Extrema_ExtFlag_MIN);
    distance.SetAlgo(Extrema_ExtAlgo_Tree);
    distance.LoadS1(first_shape);
    distance.LoadS2(second_shape);
    distance.Perform();
    if (!distance.IsDone() || distance.NbSolution() == 0) {
        throw std::runtime_error("OCCT could not measure the distance between the shapes");
    }
    const double value = distance.Value();
    if (!std::isfinite(value) || value < 0.0) {
        throw std::runtime_error("OCCT distance is not finite");
    }
    return value;
}

double compute_common_volume_exact(
    const TopoDS_Shape& first_shape,
    ShapeSpatialCache& first_cache,
    const TopoDS_Shape& second_shape,
    ShapeSpatialCache& second_cache,
    bool same_shape,
    bool allow_parallel_bop) {
    ensure_exact_bounds(first_shape, first_cache);
    ensure_exact_bounds(second_shape, second_cache);
    if (first_cache.exact_bounds_void || second_cache.exact_bounds_void) return 0.0;
    const double ox = std::min(first_cache.exact_max[0], second_cache.exact_max[0]) -
                      std::max(first_cache.exact_min[0], second_cache.exact_min[0]);
    const double oy = std::min(first_cache.exact_max[1], second_cache.exact_max[1]) -
                      std::max(first_cache.exact_min[1], second_cache.exact_min[1]);
    const double oz = std::min(first_cache.exact_max[2], second_cache.exact_max[2]) -
                      std::max(first_cache.exact_min[2], second_cache.exact_min[2]);
    if (ox <= 1e-8 || oy <= 1e-8 || oz <= 1e-8) return 0.0;

    ensure_tol_bounds(first_shape, first_cache);
    ensure_tol_bounds(second_shape, second_cache);
    if (first_cache.tol_bounds_void || second_cache.tol_bounds_void) return 0.0;

    ensure_solids(first_shape, first_cache);
    ensure_solids(second_shape, second_cache);
    if (first_cache.pure_solids && second_cache.pure_solids && !same_shape) {
        ensure_faces(first_shape, first_cache);
        ensure_faces(second_shape, second_cache);
        auto plane_separates_box = [](const FaceBoxInfo& pf, const FaceBoxInfo& ob) -> bool {
            if (pf.surface_type != GeomAbs_Plane && !pf.is_planar_quad) return false;
            const double nx = pf.plane_normal.X(), ny = pf.plane_normal.Y(), nz = pf.plane_normal.Z();
            const double oxp = pf.plane_origin.X(), oyp = pf.plane_origin.Y(), ozp = pf.plane_origin.Z();
            const double xs[2] = {ob.xmin, ob.xmax};
            const double ys[2] = {ob.ymin, ob.ymax};
            const double zs[2] = {ob.zmin, ob.zmax};
            double smin = std::numeric_limits<double>::infinity();
            double smax = -std::numeric_limits<double>::infinity();
            for (int ix = 0; ix < 2; ++ix)
                for (int iy = 0; iy < 2; ++iy)
                    for (int iz = 0; iz < 2; ++iz) {
                        const double s = (xs[ix] - oxp) * nx + (ys[iy] - oyp) * ny + (zs[iz] - ozp) * nz;
                        if (s < smin) smin = s;
                        if (s > smax) smax = s;
                    }
            const double tau = std::max(pf.tolerance, 1e-6) + std::max(ob.tolerance, 1e-6) + 1e-5;
            return (smin > tau) || (smax < -tau);
        };
        auto parallel_cyls_disjoint = [](const FaceBoxInfo& a, const FaceBoxInfo& b) -> bool {
            if (!a.is_cylinder || !b.is_cylinder) return false;
            const double cx = a.cyl_axis.Y() * b.cyl_axis.Z() - a.cyl_axis.Z() * b.cyl_axis.Y();
            const double cy = a.cyl_axis.Z() * b.cyl_axis.X() - a.cyl_axis.X() * b.cyl_axis.Z();
            const double cz = a.cyl_axis.X() * b.cyl_axis.Y() - a.cyl_axis.Y() * b.cyl_axis.X();
            if (cx * cx + cy * cy + cz * cz > 1e-12) return false;
            const double dx = b.cyl_origin.X() - a.cyl_origin.X();
            const double dy = b.cyl_origin.Y() - a.cyl_origin.Y();
            const double dz = b.cyl_origin.Z() - a.cyl_origin.Z();
            const double along = dx * a.cyl_axis.X() + dy * a.cyl_axis.Y() + dz * a.cyl_axis.Z();
            const double px = dx - along * a.cyl_axis.X();
            const double py = dy - along * a.cyl_axis.Y();
            const double pz = dz - along * a.cyl_axis.Z();
            const double d_axis = std::sqrt(px * px + py * py + pz * pz);
            const double pad = std::max(a.tolerance, 1e-6) + std::max(b.tolerance, 1e-6) + 1e-5;
            if (d_axis > a.cyl_radius + b.cyl_radius + pad) return true;
            if (d_axis + std::min(a.cyl_radius, b.cyl_radius) + pad < std::max(a.cyl_radius, b.cyl_radius)) return true;
            return false;
        };

        std::vector<std::size_t> cand_a;
        for (std::size_t i = 0; i < first_cache.faces.size(); ++i) {
            const auto& f = first_cache.faces[i];
            if (boxes_overlap(f.xmin, f.ymin, f.zmin, f.xmax, f.ymax, f.zmax,
                              second_cache.tol_min[0], second_cache.tol_min[1], second_cache.tol_min[2],
                              second_cache.tol_max[0], second_cache.tol_max[1], second_cache.tol_max[2], 1e-4)) {
                cand_a.push_back(i);
            }
        }
        bool boundary_may_meet = false;
        std::vector<uint8_t> mark_a;
        std::vector<uint8_t> mark_b;
        std::size_t count_a = 0, count_b = 0;
        if (!cand_a.empty()) {
            mark_a.assign(first_cache.faces.size(), 0);
            mark_b.assign(second_cache.faces.size(), 0);
            for (std::size_t j = 0; j < second_cache.faces.size(); ++j) {
                const auto& fb = second_cache.faces[j];
                if (!boxes_overlap(fb.xmin, fb.ymin, fb.zmin, fb.xmax, fb.ymax, fb.zmax,
                                   first_cache.tol_min[0], first_cache.tol_min[1], first_cache.tol_min[2],
                                   first_cache.tol_max[0], first_cache.tol_max[1], first_cache.tol_max[2], 1e-4)) {
                    continue;
                }
                for (std::size_t i : cand_a) {
                    const auto& fa = first_cache.faces[i];
                    if (!boxes_overlap(fa.xmin, fa.ymin, fa.zmin, fa.xmax, fa.ymax, fa.zmax,
                                       fb.xmin, fb.ymin, fb.zmin, fb.xmax, fb.ymax, fb.zmax, 1e-4)) {
                        continue;
                    }
                    if (plane_separates_box(fa, fb) || plane_separates_box(fb, fa) || parallel_cyls_disjoint(fa, fb)) {
                        continue;
                    }
                    boundary_may_meet = true;
                    if (!mark_a[i]) { mark_a[i] = 1; count_a++; }
                    if (!mark_b[j]) { mark_b[j] = 1; count_b++; }
                }
            }
            if (boundary_may_meet && count_a > 0 && count_b > 0 &&
                (count_a * count_b <= 400) &&
                (count_a < first_cache.faces.size() || count_b < second_cache.faces.size())) {
                BRep_Builder mbuilder;
                TopoDS_Compound ma, mb;
                mbuilder.MakeCompound(ma);
                mbuilder.MakeCompound(mb);
                for (std::size_t i = 0; i < first_cache.faces.size(); ++i)
                    if (mark_a[i]) mbuilder.Add(ma, first_cache.faces[i].face);
                for (std::size_t j = 0; j < second_cache.faces.size(); ++j)
                    if (mark_b[j]) mbuilder.Add(mb, second_cache.faces[j].face);
                BRepExtrema_DistShapeShape dq;
                dq.SetFlag(Extrema_ExtFlag_MIN);
                dq.SetAlgo(Extrema_ExtAlgo_Tree);
                dq.LoadS1(ma);
                dq.LoadS2(mb);
                dq.Perform();
                if (dq.IsDone() && dq.NbSolution() > 0 && dq.Value() > 1e-5) {
                    boundary_may_meet = false;
                }
            }
        }
        if (!boundary_may_meet) {
            bool can_resolve = true;
            bool any_inside = false;
            bool all_single_shell = true;
            double total_vol = 0.0;
            for (auto& sb : second_cache.solids) {
                if (!sb.all_shells_have_vertex) { can_resolve = false; break; }
                if (sb.shell_count != 1) all_single_shell = false;
                bool sb_in = false;
                for (const auto& v : sb.shell_vertices) {
                    const auto st = classify_point_in_solids(first_shape, first_cache, v, 1e-6);
                    if (st == TopAbs_ON) { can_resolve = false; break; }
                    if (st == TopAbs_IN) { sb_in = true; any_inside = true; }
                }
                if (!can_resolve) break;
                if (sb_in && sb.shell_count == 1) total_vol += solid_volume_cached(sb, second_cache);
            }
            if (can_resolve) {
                for (auto& sa : first_cache.solids) {
                    if (!sa.all_shells_have_vertex) { can_resolve = false; break; }
                    if (sa.shell_count != 1) all_single_shell = false;
                    bool sa_in = false;
                    for (const auto& v : sa.shell_vertices) {
                        const auto st = classify_point_in_solids(second_shape, second_cache, v, 1e-6);
                        if (st == TopAbs_ON) { can_resolve = false; break; }
                        if (st == TopAbs_IN) { sa_in = true; any_inside = true; }
                    }
                    if (!can_resolve) break;
                    if (sa_in && sa.shell_count == 1) total_vol += solid_volume_cached(sa, first_cache);
                }
            }
            if (can_resolve && (!any_inside || all_single_shell)) {
                return total_vol;
            }
        }
    }

    BRepAlgoAPI_Common operation;
    NCollection_List<TopoDS_Shape> arguments, tools;
    arguments.Append(first_shape);
    tools.Append(second_shape);
    operation.SetArguments(arguments);
    operation.SetTools(tools);
    operation.SetNonDestructive(true);
    operation.SetToFillHistory(false);
    operation.SetRunParallel(allow_parallel_bop);
    operation.Build();
    if (!operation.IsDone() || operation.HasErrors()) {
        throw std::runtime_error("OCCT boolean operation failed");
    }
    const TopoDS_Shape result = operation.Shape();
    if (result.IsNull() || !TopExp_Explorer(result, TopAbs_SOLID).More()) return 0.0;
    GProp_GProps props;
    BRepGProp::VolumeProperties(result, props);
    const double vol = props.Mass();
    if (!std::isfinite(vol)) throw std::runtime_error("OCCT volume is not finite");
    return vol > 0.0 ? vol : 0.0;
}

} // namespace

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
    std::shared_ptr<ShapeSpatialCache> first_cache;
    const auto first_result = copy_shape_spatial(first, first_shape, first_cache);
    if (first_result != CAD_OK) {
        return first_result;
    }
    TopoDS_Shape second_shape;
    std::shared_ptr<ShapeSpatialCache> second_cache;
    const auto second_result = copy_shape_spatial(second, second_shape, second_cache);
    if (second_result != CAD_OK) {
        return second_result;
    }
    try {
        *out_distance = compute_shape_distance_exact(first_shape, *first_cache, second_shape, *second_cache);
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

extern "C" CADKIT_API cad_result cad_common_volume(
    cad_shape first,
    cad_shape second,
    double* out_volume) {
    clear_error();
    if (out_volume == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_volume must not be null");
    }
    *out_volume = 0.0;

    TopoDS_Shape first_shape;
    std::shared_ptr<ShapeSpatialCache> first_cache;
    const auto first_result = copy_shape_spatial(first, first_shape, first_cache);
    if (first_result != CAD_OK) return first_result;
    TopoDS_Shape second_shape;
    std::shared_ptr<ShapeSpatialCache> second_cache;
    const auto second_result = copy_shape_spatial(second, second_shape, second_cache);
    if (second_result != CAD_OK) return second_result;

    try {
        *out_volume = compute_common_volume_exact(first_shape, *first_cache, second_shape, *second_cache,
                                                  first == second, true);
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

extern "C" CADKIT_API cad_result cad_wall_witness_pairs(
    const cad_shape_ref* faces, uint32_t face_count,
    const uint32_t* pair_indices, uint32_t pair_index_count,
    cad_shape container,
    const cad_shape_ref* obstacles, uint32_t obstacle_count,
    double max_distance, double eps,
    uint8_t* output, uint32_t* byte_capacity) {
    clear_error();
    if (byte_capacity == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "byte_capacity must not be null");
    }
    if ((face_count > 0 && faces == nullptr) ||
        (pair_index_count > 0 && pair_indices == nullptr) ||
        (pair_index_count % 2 != 0) ||
        (obstacle_count > 0 && obstacles == nullptr) ||
        !std::isfinite(max_distance) || !std::isfinite(eps) || eps < 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "invalid wall witness pair arguments");
    }

    // Check thread_local cache for the second call of the OUT_BUFFER two-call protocol.
    bool cache_hit = g_witness_cache.valid &&
        g_witness_cache.container == container &&
        g_witness_cache.max_distance == max_distance &&
        g_witness_cache.eps == eps &&
        g_witness_cache.faces.size() == face_count &&
        g_witness_cache.pair_indices.size() == pair_index_count &&
        g_witness_cache.obstacles.size() == obstacle_count;
    if (cache_hit) {
        for (uint32_t i = 0; i < face_count && cache_hit; ++i)
            if (g_witness_cache.faces[i] != faces[i].shape) cache_hit = false;
        for (uint32_t i = 0; i < obstacle_count && cache_hit; ++i)
            if (g_witness_cache.obstacles[i] != obstacles[i].shape) cache_hit = false;
        if (cache_hit && pair_index_count > 0 &&
            std::memcmp(g_witness_cache.pair_indices.data(), pair_indices, pair_index_count * sizeof(uint32_t)) != 0) {
            cache_hit = false;
        }
    }

    if (cache_hit && output != nullptr) {
        const uint32_t needed = static_cast<uint32_t>(g_witness_cache.bytes.size());
        if (*byte_capacity < needed) {
            *byte_capacity = needed;
            return fail(CAD_ERROR_BUFFER_TOO_SMALL, "wall witness output buffer is too small");
        }
        if (needed > 0) std::memcpy(output, g_witness_cache.bytes.data(), needed);
        *byte_capacity = needed;
        g_witness_cache.valid = false;
        g_witness_cache.bytes.clear();
        return CAD_OK;
    }

    TopoDS_Shape container_shape;
    std::shared_ptr<ShapeSpatialCache> container_cache;
    auto rc = copy_shape_spatial(container, container_shape, container_cache);
    if (rc != CAD_OK) return rc;

    std::vector<SolidFaceInter> face_infos;
    face_infos.reserve(face_count);
    for (uint32_t i = 0; i < face_count; ++i) {
        TopoDS_Shape fshape;
        std::shared_ptr<ShapeSpatialCache> fcache;
        rc = copy_shape_spatial(faces[i].shape, fshape, fcache);
        if (rc != CAD_OK) return rc;
        ensure_faces(fshape, *fcache);
        if (fcache->faces.empty()) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, "wall witness face handle is not a face");
        }
        const auto& src = fcache->faces[0];
        SolidFaceInter fi;
        fi.face = src.face;
        fi.xmin = src.xmin; fi.ymin = src.ymin; fi.zmin = src.zmin;
        fi.xmax = src.xmax; fi.ymax = src.ymax; fi.zmax = src.zmax;
        fi.tolerance = src.tolerance;
        fi.surface_type = src.surface_type;
        fi.plane_origin = src.plane_origin;
        fi.plane_normal = src.plane_normal;
        fi.is_bilinear = src.is_bilinear;
        fi.is_planar_quad = src.is_planar_quad;
        fi.q00 = src.q00; fi.q10 = src.q10; fi.q01 = src.q01; fi.q11 = src.q11;
        fi.is_cylinder = src.is_cylinder;
        fi.cyl_origin = src.cyl_origin;
        fi.cyl_axis = src.cyl_axis;
        fi.cyl_radius = src.cyl_radius;
        face_infos.push_back(std::move(fi));
    }

    std::vector<std::pair<TopoDS_Shape, std::shared_ptr<ShapeSpatialCache>>> obs_list;
    obs_list.reserve(obstacle_count);
    for (uint32_t i = 0; i < obstacle_count; ++i) {
        TopoDS_Shape oshape;
        std::shared_ptr<ShapeSpatialCache> ocache;
        rc = copy_shape_spatial(obstacles[i].shape, oshape, ocache);
        if (rc != CAD_OK) return rc;
        ensure_tol_bounds(oshape, *ocache);
        ensure_solids(oshape, *ocache);
        obs_list.emplace_back(std::move(oshape), std::move(ocache));
    }

    try {
        ensure_solids(container_shape, *container_cache);
        const uint32_t pair_count = pair_index_count / 2;
        for (uint32_t k = 0; k < pair_count; ++k) {
            if (pair_indices[2 * k] >= face_count || pair_indices[2 * k + 1] >= face_count) {
                return fail(CAD_ERROR_INVALID_ARGUMENT, "wall witness face index out of range");
            }
        }
        std::vector<uint8_t> bytes;
        auto append_record_to = [](std::vector<uint8_t>& out, uint32_t left, uint32_t right, double dist, const gp_Pnt& p1, const gp_Pnt& p2) {
            const std::size_t off = out.size();
            out.resize(off + 64);
            uint8_t* dst = out.data() + off;
            std::memcpy(dst + 0, &left, 4);
            std::memcpy(dst + 4, &right, 4);
            const double vals[7] = {dist, p1.X(), p1.Y(), p1.Z(), p2.X(), p2.Y(), p2.Z()};
            std::memcpy(dst + 8, vals, 56);
        };

        const uint32_t hw = std::max<uint32_t>(1, std::thread::hardware_concurrency());
        const uint32_t cap_threads = (pair_count >= 1024) ? 12u : 8u;
        const uint32_t n_threads = (pair_count >= 256 && hw > 1) ? std::min<uint32_t>(cap_threads, hw) : 1;

        if (n_threads == 1) {
            uint32_t current_left = UINT32_MAX;
            BRepExtrema_DistShapeShape extrema;
            extrema.SetFlag(Extrema_ExtFlag_MIN);
            extrema.SetAlgo(Extrema_ExtAlgo_Tree);
            for (uint32_t k = 0; k < pair_count; ++k) {
                const uint32_t left = pair_indices[2 * k];
                const uint32_t right = pair_indices[2 * k + 1];
                if (left != current_left) {
                    extrema.LoadS1(face_infos[left].face);
                    current_left = left;
                }
                extrema.LoadS2(face_infos[right].face);
                extrema.Perform();
                if (!extrema.IsDone() || extrema.NbSolution() == 0) continue;
                const double dist = extrema.Value();
                if (!std::isfinite(dist) || dist <= eps || dist >= max_distance - eps) continue;
                const int nsol = extrema.NbSolution();
                for (int sol = 1; sol <= nsol; ++sol) {
                    const gp_Pnt p1 = extrema.PointOnShape1(sol);
                    const gp_Pnt p2 = extrema.PointOnShape2(sol);
                    if (segment_is_clear(p1, p2, dist, container_shape, *container_cache, obs_list, face_infos, eps)) {
                        append_record_to(bytes, left, right, dist, p1, p2);
                    }
                }
            }
        } else {
            // Partition pair_indices into contiguous left-face chunks for LoadS1 reuse & balanced stealing.
            std::vector<std::pair<uint32_t, uint32_t>> chunks;
            uint32_t start = 0;
            while (start < pair_count) {
                uint32_t end = start + 1;
                const uint32_t anchor = pair_indices[2 * start];
                while (end < pair_count && (pair_indices[2 * end] == anchor || (end - start) < 32)) {
                    end++;
                }
                chunks.emplace_back(start, end);
                start = end;
            }
            std::vector<std::vector<uint8_t>> chunk_out(chunks.size());
            std::atomic<std::size_t> next_chunk{0};
            std::atomic<bool> failed{false};
            std::mutex err_mutex;
            std::string err_msg;

            // Prepare per-thread independent deep copies of OCCT shapes for 100% race-free execution.
            struct WorkerState {
                TopoDS_Shape container;
                std::shared_ptr<ShapeSpatialCache> container_cache;
                std::vector<std::pair<TopoDS_Shape, std::shared_ptr<ShapeSpatialCache>>> obs;
                std::vector<SolidFaceInter> faces;
            };
            std::vector<WorkerState> workers(n_threads);
            // Deep-copy sequentially on main thread (OCCT BRepBuilderAPI_Copy reads shared TShape).
            for (uint32_t t = 0; t < n_threads; ++t) {
                auto& w = workers[t];
                w.container = BRepBuilderAPI_Copy(container_shape, true, false).Shape();
                w.container_cache = std::make_shared<ShapeSpatialCache>();
                ensure_solids(w.container, *w.container_cache);
                w.obs.reserve(obstacle_count);
                for (uint32_t o = 0; o < obstacle_count; ++o) {
                    TopoDS_Shape oc = BRepBuilderAPI_Copy(obs_list[o].first, true, false).Shape();
                    auto ocache = std::make_shared<ShapeSpatialCache>();
                    ensure_tol_bounds(oc, *ocache);
                    ensure_solids(oc, *ocache);
                    w.obs.emplace_back(std::move(oc), std::move(ocache));
                }
                w.faces.reserve(face_count);
                for (uint32_t f = 0; f < face_count; ++f) {
                    SolidFaceInter fi;
                    fi.face = TopoDS::Face(BRepBuilderAPI_Copy(face_infos[f].face, true, false).Shape());
                    fi.xmin = face_infos[f].xmin; fi.ymin = face_infos[f].ymin; fi.zmin = face_infos[f].zmin;
                    fi.xmax = face_infos[f].xmax; fi.ymax = face_infos[f].ymax; fi.zmax = face_infos[f].zmax;
                    fi.tolerance = face_infos[f].tolerance;
                    fi.surface_type = face_infos[f].surface_type;
                    fi.plane_origin = face_infos[f].plane_origin;
                    fi.plane_normal = face_infos[f].plane_normal;
                    fi.is_bilinear = face_infos[f].is_bilinear;
                    fi.is_planar_quad = face_infos[f].is_planar_quad;
                    fi.q00 = face_infos[f].q00; fi.q10 = face_infos[f].q10;
                    fi.q01 = face_infos[f].q01; fi.q11 = face_infos[f].q11;
                    fi.is_cylinder = face_infos[f].is_cylinder;
                    fi.cyl_origin = face_infos[f].cyl_origin;
                    fi.cyl_axis = face_infos[f].cyl_axis;
                    fi.cyl_radius = face_infos[f].cyl_radius;
                    w.faces.push_back(std::move(fi));
                }
            }

            std::vector<std::thread> pool;
            pool.reserve(n_threads);
            for (uint32_t t = 0; t < n_threads; ++t) {
                pool.emplace_back([&, t]() {
                    try {
                        auto& w = workers[t];
                        uint32_t current_left = UINT32_MAX;
                        BRepExtrema_DistShapeShape extrema;
                        extrema.SetFlag(Extrema_ExtFlag_MIN);
                        extrema.SetAlgo(Extrema_ExtAlgo_Tree);
                        while (!failed.load(std::memory_order_relaxed)) {
                            const std::size_t cid = next_chunk.fetch_add(1, std::memory_order_relaxed);
                            if (cid >= chunks.size()) break;
                            const auto [cstart, cend] = chunks[cid];
                            auto& out = chunk_out[cid];
                            for (uint32_t k = cstart; k < cend; ++k) {
                                const uint32_t left = pair_indices[2 * k];
                                const uint32_t right = pair_indices[2 * k + 1];
                                if (left != current_left) {
                                    extrema.LoadS1(w.faces[left].face);
                                    current_left = left;
                                }
                                extrema.LoadS2(w.faces[right].face);
                                extrema.Perform();
                                if (!extrema.IsDone() || extrema.NbSolution() == 0) continue;
                                const double dist = extrema.Value();
                                if (!std::isfinite(dist) || dist <= eps || dist >= max_distance - eps) continue;
                                const int nsol = extrema.NbSolution();
                                for (int sol = 1; sol <= nsol; ++sol) {
                                    const gp_Pnt p1 = extrema.PointOnShape1(sol);
                                    const gp_Pnt p2 = extrema.PointOnShape2(sol);
                                    if (segment_is_clear(p1, p2, dist, w.container, *w.container_cache, w.obs, w.faces, eps)) {
                                        append_record_to(out, left, right, dist, p1, p2);
                                    }
                                }
                            }
                        }
                    } catch (const Standard_Failure& e) {
                        std::lock_guard lk(err_mutex);
                        if (!failed.exchange(true)) {
                            err_msg = e.what() ? e.what() : "OCCT worker failure";
                        }
                    } catch (const std::exception& e) {
                        std::lock_guard lk(err_mutex);
                        if (!failed.exchange(true)) err_msg = e.what();
                    } catch (...) {
                        std::lock_guard lk(err_mutex);
                        if (!failed.exchange(true)) err_msg = "unknown worker exception";
                    }
                });
            }
            for (auto& th : pool) th.join();
            if (failed.load()) {
                return fail(CAD_ERROR_OPERATION_FAILED, err_msg.c_str());
            }
            std::size_t total_bytes = 0;
            for (const auto& c : chunk_out) total_bytes += c.size();
            bytes.reserve(total_bytes);
            for (const auto& c : chunk_out) {
                if (!c.empty()) bytes.insert(bytes.end(), c.begin(), c.end());
            }
        }

        const uint32_t needed = static_cast<uint32_t>(bytes.size());
        if (output == nullptr || *byte_capacity < needed) {
            g_witness_cache.faces.resize(face_count);
            for (uint32_t i = 0; i < face_count; ++i) g_witness_cache.faces[i] = faces[i].shape;
            g_witness_cache.pair_indices.assign(pair_indices, pair_indices + pair_index_count);
            g_witness_cache.container = container;
            g_witness_cache.obstacles.resize(obstacle_count);
            for (uint32_t i = 0; i < obstacle_count; ++i) g_witness_cache.obstacles[i] = obstacles[i].shape;
            g_witness_cache.max_distance = max_distance;
            g_witness_cache.eps = eps;
            g_witness_cache.bytes = std::move(bytes);
            g_witness_cache.valid = true;
            *byte_capacity = needed;
            if (needed == 0) return CAD_OK;
            return fail(CAD_ERROR_BUFFER_TOO_SMALL, "wall witness output buffer is too small");
        }
        if (needed > 0) std::memcpy(output, bytes.data(), needed);
        *byte_capacity = needed;
        g_witness_cache.valid = false;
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

namespace {

constexpr double kFillEps = 1e-7;

double shape_solid_volume(const TopoDS_Shape& shape) {
    if (shape.IsNull() || !TopExp_Explorer(shape, TopAbs_SOLID).More()) return 0.0;
    GProp_GProps props;
    BRepGProp::VolumeProperties(shape, props);
    const double v = props.Mass();
    return (std::isfinite(v) && v > 0.0) ? v : 0.0;
}

double shape_surface_area(const TopoDS_Shape& shape) {
    if (shape.IsNull() || !TopExp_Explorer(shape, TopAbs_FACE).More()) return 0.0;
    GProp_GProps props;
    BRepGProp::SurfaceProperties(shape, props);
    const double a = props.Mass();
    return (std::isfinite(a) && a > 0.0) ? a : 0.0;
}

TopoDS_Shape clip_solids_z(
    const TopoDS_Shape& target,
    double x0, double x1, double y0, double y1,
    double min_z, double max_z) {
    BRep_Builder builder;
    TopoDS_Compound out;
    builder.MakeCompound(out);
    if (target.IsNull() || max_z <= min_z + kFillEps) return out;

    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> smap;
    TopExp::MapShapes(target, TopAbs_SOLID, smap);
    if (smap.Extent() == 0) return out;

    TopoDS_Compound straddling;
    builder.MakeCompound(straddling);
    int straddle_count = 0;
    TopoDS_Shape single_straddle;
    for (int i = 1; i <= smap.Extent(); ++i) {
        const TopoDS_Shape& s = smap(i);
        Bnd_Box sb;
        BRepBndLib::AddOptimal(s, sb, false, false);
        if (sb.IsVoid()) continue;
        double sx0, sy0, sz0, sx1, sy1, sz1;
        sb.Get(sx0, sy0, sz0, sx1, sy1, sz1);
        if (sz1 <= min_z + kFillEps || sz0 >= max_z - kFillEps) continue;
        if (sz0 >= min_z - kFillEps && sz1 <= max_z + kFillEps) {
            builder.Add(out, s);
        } else {
            single_straddle = s;
            builder.Add(straddling, s);
            straddle_count++;
        }
    }
    if (straddle_count > 0) {
        TopoDS_Shape box = BRepPrimAPI_MakeBox(gp_Pnt(x0, y0, min_z), gp_Pnt(x1, y1, max_z)).Shape();
        BRepAlgoAPI_Common op;
        NCollection_List<TopoDS_Shape> args, tools;
        args.Append(straddle_count == 1 ? single_straddle : TopoDS_Shape(straddling));
        tools.Append(box);
        op.SetArguments(args);
        op.SetTools(tools);
        op.SetNonDestructive(true);
        op.SetToFillHistory(false);
        op.SetRunParallel(false);
        op.Build();
        if (!op.IsDone() || op.HasErrors()) {
            throw std::runtime_error("OCCT z-clip boolean failed");
        }
        NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> rmap;
        TopExp::MapShapes(op.Shape(), TopAbs_SOLID, rmap);
        for (int i = 1; i <= rmap.Extent(); ++i) {
            builder.Add(out, rmap(i));
        }
    }
    return out;
}

} // namespace

extern "C" CADKIT_API cad_result cad_z_slab_volumes(
    cad_shape shape,
    const double* heights, uint32_t height_count,
    uint8_t* output, uint32_t* byte_capacity) {
    clear_error();
    if (byte_capacity == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "byte_capacity must not be null");
    }
    if (height_count > 0 && heights == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "heights must not be null");
    }
    const uint32_t needed = height_count * static_cast<uint32_t>(sizeof(double));
    if (output == nullptr || *byte_capacity < needed) {
        *byte_capacity = needed;
        if (needed == 0) return CAD_OK;
        return fail(CAD_ERROR_BUFFER_TOO_SMALL, "z slab volumes output buffer is too small");
    }
    if (height_count == 0) {
        *byte_capacity = 0;
        return CAD_OK;
    }

    TopoDS_Shape source;
    std::shared_ptr<ShapeSpatialCache> cache;
    const auto rc = copy_shape_spatial(shape, source, cache);
    if (rc != CAD_OK) return rc;

    try {
        ensure_exact_bounds(source, *cache);
        if (cache->exact_bounds_void) {
            std::memset(output, 0, needed);
            *byte_capacity = needed;
            return CAD_OK;
        }
        const double x_lo = cache->exact_min[0], y_lo = cache->exact_min[1], z_lo_raw = cache->exact_min[2];
        const double x_hi = cache->exact_max[0], y_hi = cache->exact_max[1], z_hi_raw = cache->exact_max[2];
        const double dx = x_hi - x_lo, dy = y_hi - y_lo, dz = z_hi_raw - z_lo_raw;
        const double pad = std::max(1.0, std::sqrt(dx * dx + dy * dy + dz * dz));
        const double x0 = x_lo - pad, x1 = x_hi + pad;
        const double y0 = y_lo - pad, y1 = y_hi + pad;
        const double z_lo = z_lo_raw - pad, z_hi = z_hi_raw + pad;

        const double total_vol = shape_solid_volume(source);
        std::vector<double> result(height_count, 0.0);
        std::vector<uint32_t> interior;
        interior.reserve(height_count);
        for (uint32_t i = 0; i < height_count; ++i) {
            const double h = heights[i];
            if (!std::isfinite(h)) {
                return fail(CAD_ERROR_INVALID_ARGUMENT, "non-finite z slab height");
            }
            if (h <= z_lo) result[i] = 0.0;
            else if (h >= z_hi) result[i] = total_vol;
            else interior.push_back(i);
        }

        if (!interior.empty()) {
            const uint32_t m = static_cast<uint32_t>(interior.size());
            const uint32_t hw = std::max<uint32_t>(1, std::thread::hardware_concurrency());
            const uint32_t n_slabs = (m >= 8 && hw > 1) ? std::min<uint32_t>(std::min<uint32_t>(8u, hw), m) : 1u;

            struct SlabRange {
                uint32_t left;
                uint32_t right; // inclusive index into `interior`
                double lo_z;
                double hi_z;
            };
            std::vector<SlabRange> slabs;
            slabs.reserve(n_slabs);
            for (uint32_t s = 0; s < n_slabs; ++s) {
                const uint32_t l = (s * m) / n_slabs;
                const uint32_t r = ((s + 1) * m) / n_slabs - 1;
                const double lo_z = (s == 0) ? z_lo : heights[interior[l - 1]];
                const double hi_z = heights[interior[r]];
                slabs.push_back({l, r, lo_z, hi_z});
            }

            std::vector<double> slab_vols(n_slabs, 0.0);
            std::vector<double> rel_vols(m, 0.0);
            std::atomic<bool> failed{false};
            std::mutex err_mutex;
            std::string err_msg;

            auto solve_slab = [&](const TopoDS_Shape& base_shape, uint32_t s_idx) {
                const auto& sr = slabs[s_idx];
                TopoDS_Shape slab = clip_solids_z(base_shape, x0, x1, y0, y1, sr.lo_z, sr.hi_z);
                const double svol = shape_solid_volume(slab);
                slab_vols[s_idx] = svol;
                rel_vols[sr.right] = svol;
                if (sr.left < sr.right) {
                    auto recurse = [&](auto&& self, const TopoDS_Shape& reg, double lo, double hi,
                                       double base_v, uint32_t l, uint32_t r) -> void {
                        if (l > r) return;
                        const uint32_t mid = l + (r - l) / 2;
                        const double hm = heights[interior[mid]];
                        TopoDS_Shape low_part = clip_solids_z(reg, x0, x1, y0, y1, lo, hm);
                        const double lv = shape_solid_volume(low_part);
                        rel_vols[mid] = base_v + lv;
                        if (l < mid) self(self, low_part, lo, hm, base_v, l, mid - 1);
                        if (mid < r) {
                            TopoDS_Shape high_part = clip_solids_z(reg, x0, x1, y0, y1, hm, hi);
                            self(self, high_part, hm, hi, base_v + lv, mid + 1, r);
                        }
                    };
                    recurse(recurse, slab, sr.lo_z, sr.hi_z, 0.0, sr.left, sr.right - 1);
                }
            };

            if (n_slabs == 1) {
                solve_slab(source, 0);
            } else {
                std::vector<TopoDS_Shape> copies(n_slabs);
                for (uint32_t s = 0; s < n_slabs; ++s) {
                    copies[s] = BRepBuilderAPI_Copy(source, true, false).Shape();
                }
                std::vector<std::thread> pool;
                pool.reserve(n_slabs);
                for (uint32_t s = 0; s < n_slabs; ++s) {
                    pool.emplace_back([&, s]() {
                        try {
                            solve_slab(copies[s], s);
                        } catch (const Standard_Failure& e) {
                            std::lock_guard lk(err_mutex);
                            if (!failed.exchange(true)) err_msg = e.what() ? e.what() : "OCCT z-slab failure";
                        } catch (const std::exception& e) {
                            std::lock_guard lk(err_mutex);
                            if (!failed.exchange(true)) err_msg = e.what();
                        } catch (...) {
                            std::lock_guard lk(err_mutex);
                            if (!failed.exchange(true)) err_msg = "unknown z-slab exception";
                        }
                    });
                }
                for (auto& th : pool) th.join();
                if (failed.load()) {
                    return fail(CAD_ERROR_OPERATION_FAILED, err_msg.c_str());
                }
            }

            double prefix = 0.0;
            for (uint32_t s = 0; s < n_slabs; ++s) {
                const auto& sr = slabs[s];
                for (uint32_t k = sr.left; k <= sr.right; ++k) {
                    result[interior[k]] = prefix + rel_vols[k];
                }
                prefix += slab_vols[s];
            }
        }

        std::memcpy(output, result.data(), needed);
        *byte_capacity = needed;
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

extern "C" CADKIT_API cad_result cad_z_vented_above(
    cad_shape shape,
    cad_shape open_shape,
    const double* heights, uint32_t height_count,
    double eps,
    uint8_t* output, uint32_t* byte_capacity) {
    clear_error();
    if (byte_capacity == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "byte_capacity must not be null");
    }
    if ((height_count > 0 && heights == nullptr) || !std::isfinite(eps) || eps < 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "invalid z_vented_above arguments");
    }
    const uint32_t needed = height_count;
    if (output == nullptr || *byte_capacity < needed) {
        *byte_capacity = needed;
        if (needed == 0) return CAD_OK;
        return fail(CAD_ERROR_BUFFER_TOO_SMALL, "z vented above output buffer is too small");
    }
    if (height_count == 0) {
        *byte_capacity = 0;
        return CAD_OK;
    }

    TopoDS_Shape source, open_s;
    std::shared_ptr<ShapeSpatialCache> cache, open_cache;
    auto rc = copy_shape_spatial(shape, source, cache);
    if (rc != CAD_OK) return rc;
    rc = copy_shape_spatial(open_shape, open_s, open_cache);
    if (rc != CAD_OK) return rc;

    try {
        ensure_exact_bounds(source, *cache);
        ensure_exact_bounds(open_s, *open_cache);
        if (cache->exact_bounds_void) {
            std::memset(output, 1, needed);
            *byte_capacity = needed;
            return CAD_OK;
        }
        const double x_lo = cache->exact_min[0], y_lo = cache->exact_min[1], z_lo_raw = cache->exact_min[2];
        const double x_hi = cache->exact_max[0], y_hi = cache->exact_max[1], z_hi_raw = cache->exact_max[2];
        const double dx = x_hi - x_lo, dy = y_hi - y_lo, dz = z_hi_raw - z_lo_raw;
        const double pad = std::max(1.0, std::sqrt(dx * dx + dy * dy + dz * dz));
        const double x0 = x_lo - pad, x1 = x_hi + pad;
        const double y0 = y_lo - pad, y1 = y_hi + pad;
        const double z_hi = z_hi_raw + pad;
        const double open_min_z = open_cache->exact_bounds_void ? z_hi : open_cache->exact_min[2];

        std::vector<uint8_t> flags(height_count, 0);
        const uint32_t hw = std::max<uint32_t>(1, std::thread::hardware_concurrency());
        const uint32_t n_threads = (height_count >= 4 && hw > 1)
            ? std::min<uint32_t>(std::min<uint32_t>(8u, hw), height_count) : 1u;

        auto run_chunk = [&](const TopoDS_Shape& src, const TopoDS_Shape& opn, uint32_t start, uint32_t end) {
            TopoDS_Shape current = src;
            for (uint32_t k = start; k < end; ++k) {
                const double h = heights[k];
                if (!std::isfinite(h)) {
                    throw std::invalid_argument("non-finite z height");
                }
                if (h >= z_hi) {
                    flags[k] = 1;
                    current = TopoDS_Shape();
                    continue;
                }
                current = clip_solids_z(current, x0, x1, y0, y1, h, z_hi);
                NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> smap;
                TopExp::MapShapes(current, TopAbs_SOLID, smap);
                int pos_count = 0;
                TopoDS_Shape only_solid;
                for (int i = 1; i <= smap.Extent(); ++i) {
                    if (shape_solid_volume(smap(i)) > eps) {
                        pos_count++;
                        only_solid = smap(i);
                        if (pos_count > 1) break;
                    }
                }
                if (pos_count == 0) {
                    flags[k] = 1;
                } else if (pos_count == 1) {
                    Bnd_Box sb;
                    BRepBndLib::AddOptimal(only_solid, sb, false, false);
                    double sx0, sy0, sz0, sx1, sy1, sz1;
                    if (!sb.IsVoid()) {
                        sb.Get(sx0, sy0, sz0, sx1, sy1, sz1);
                        if (sz1 >= open_min_z - 1e-4) {
                            BRepAlgoAPI_Common op;
                            NCollection_List<TopoDS_Shape> args, tools;
                            args.Append(only_solid);
                            tools.Append(opn);
                            op.SetArguments(args);
                            op.SetTools(tools);
                            op.SetNonDestructive(true);
                            op.SetToFillHistory(false);
                            op.SetRunParallel(false);
                            op.Build();
                            if (op.IsDone() && !op.HasErrors() && shape_surface_area(op.Shape()) > eps) {
                                flags[k] = 1;
                            }
                        }
                    }
                }
            }
        };

        if (n_threads == 1) {
            run_chunk(source, open_s, 0, height_count);
        } else {
            std::vector<TopoDS_Shape> src_copies(n_threads), opn_copies(n_threads);
            for (uint32_t t = 0; t < n_threads; ++t) {
                src_copies[t] = BRepBuilderAPI_Copy(source, true, false).Shape();
                opn_copies[t] = BRepBuilderAPI_Copy(open_s, true, false).Shape();
            }
            std::atomic<bool> failed{false};
            std::mutex err_mutex;
            std::string err_msg;
            std::vector<std::thread> pool;
            pool.reserve(n_threads);
            for (uint32_t t = 0; t < n_threads; ++t) {
                const uint32_t start = (t * height_count) / n_threads;
                const uint32_t end = ((t + 1) * height_count) / n_threads;
                pool.emplace_back([&, t, start, end]() {
                    try {
                        run_chunk(src_copies[t], opn_copies[t], start, end);
                    } catch (const Standard_Failure& e) {
                        std::lock_guard lk(err_mutex);
                        if (!failed.exchange(true)) err_msg = e.what() ? e.what() : "OCCT z-vented failure";
                    } catch (const std::exception& e) {
                        std::lock_guard lk(err_mutex);
                        if (!failed.exchange(true)) err_msg = e.what();
                    } catch (...) {
                        std::lock_guard lk(err_mutex);
                        if (!failed.exchange(true)) err_msg = "unknown z-vented exception";
                    }
                });
            }
            for (auto& th : pool) th.join();
            if (failed.load()) {
                return fail(CAD_ERROR_OPERATION_FAILED, err_msg.c_str());
            }
        }

        std::memcpy(output, flags.data(), needed);
        *byte_capacity = needed;
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

namespace {

cad_result run_pair_batch_exact(
    const cad_shape_ref* shapes, uint32_t shape_count,
    const uint32_t* pair_indices, uint32_t pair_index_count,
    bool is_volume,
    uint8_t* output, uint32_t* byte_capacity) {
    clear_error();
    if (byte_capacity == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "byte_capacity must not be null");
    }
    if ((shape_count > 0 && shapes == nullptr) ||
        (pair_index_count > 0 && pair_indices == nullptr) ||
        (pair_index_count % 2 != 0)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "invalid batch pair arguments");
    }
    const uint32_t pair_count = pair_index_count / 2;
    const uint32_t needed = pair_count * static_cast<uint32_t>(sizeof(double));
    if (output == nullptr || *byte_capacity < needed) {
        *byte_capacity = needed;
        if (needed == 0) return CAD_OK;
        return fail(CAD_ERROR_BUFFER_TOO_SMALL, "batch output buffer is too small");
    }
    if (pair_count == 0) {
        *byte_capacity = 0;
        return CAD_OK;
    }

    std::vector<TopoDS_Shape> orig_shapes(shape_count);
    std::vector<std::shared_ptr<ShapeSpatialCache>> orig_caches(shape_count);
    std::vector<uint8_t> loaded(shape_count, 0);
    for (uint32_t k = 0; k < pair_count; ++k) {
        const uint32_t a = pair_indices[2 * k];
        const uint32_t b = pair_indices[2 * k + 1];
        if (a >= shape_count || b >= shape_count) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, "batch shape index out of range");
        }
        if (!loaded[a]) {
            const auto rc = copy_shape_spatial(shapes[a].shape, orig_shapes[a], orig_caches[a]);
            if (rc != CAD_OK) return rc;
            loaded[a] = 1;
        }
        if (!loaded[b]) {
            const auto rc = copy_shape_spatial(shapes[b].shape, orig_shapes[b], orig_caches[b]);
            if (rc != CAD_OK) return rc;
            loaded[b] = 1;
        }
    }

    try {
        std::vector<double> results(pair_count, 0.0);
        std::vector<uint32_t> active_pairs;
        active_pairs.reserve(pair_count);
        std::vector<uint32_t> ref_count(shape_count, 0);

        if (is_volume) {
            // Fast pre-filter on main thread using exact AABBs (already cached on loaded shapes).
            for (uint32_t k = 0; k < pair_count; ++k) {
                const uint32_t a = pair_indices[2 * k];
                const uint32_t b = pair_indices[2 * k + 1];
                ensure_exact_bounds(orig_shapes[a], *orig_caches[a]);
                ensure_exact_bounds(orig_shapes[b], *orig_caches[b]);
                if (orig_caches[a]->exact_bounds_void || orig_caches[b]->exact_bounds_void) {
                    results[k] = 0.0;
                    continue;
                }
                const double ox = std::min(orig_caches[a]->exact_max[0], orig_caches[b]->exact_max[0]) -
                                  std::max(orig_caches[a]->exact_min[0], orig_caches[b]->exact_min[0]);
                const double oy = std::min(orig_caches[a]->exact_max[1], orig_caches[b]->exact_max[1]) -
                                  std::max(orig_caches[a]->exact_min[1], orig_caches[b]->exact_min[1]);
                const double oz = std::min(orig_caches[a]->exact_max[2], orig_caches[b]->exact_max[2]) -
                                  std::max(orig_caches[a]->exact_min[2], orig_caches[b]->exact_min[2]);
                if (ox <= 1e-8 || oy <= 1e-8 || oz <= 1e-8) {
                    results[k] = 0.0;
                    continue;
                }
                active_pairs.push_back(k);
                ref_count[a]++;
                ref_count[b]++;
            }
        } else {
            for (uint32_t k = 0; k < pair_count; ++k) {
                active_pairs.push_back(k);
                ref_count[pair_indices[2 * k]]++;
                ref_count[pair_indices[2 * k + 1]]++;
            }
        }

        const uint32_t n_active = static_cast<uint32_t>(active_pairs.size());
        const uint32_t hw = std::max<uint32_t>(1, std::thread::hardware_concurrency());
        const uint32_t n_threads = (n_active >= 4 && hw > 1)
            ? std::min<uint32_t>(std::min<uint32_t>(8u, hw), n_active) : 1u;

        if (n_threads == 1) {
            for (uint32_t k : active_pairs) {
                const uint32_t a = pair_indices[2 * k];
                const uint32_t b = pair_indices[2 * k + 1];
                results[k] = is_volume
                    ? compute_common_volume_exact(orig_shapes[a], *orig_caches[a],
                                                  orig_shapes[b], *orig_caches[b],
                                                  shapes[a].shape == shapes[b].shape, true)
                    : compute_shape_distance_exact(orig_shapes[a], *orig_caches[a],
                                                   orig_shapes[b], *orig_caches[b]);
            }
        } else {
            // Only deep-copy shapes referenced by >= 2 active pairs (unique shapes stay untouched by other threads).
            std::vector<uint32_t> shared_ids;
            std::vector<int32_t> shared_slot(shape_count, -1);
            for (uint32_t i = 0; i < shape_count; ++i) {
                if (ref_count[i] > 1) {
                    shared_slot[i] = static_cast<int32_t>(shared_ids.size());
                    shared_ids.push_back(i);
                }
            }
            // Pre-populate bounds/faces/solids ONCE on each shared original shape, then transfer
            // those precomputed numeric caches to each worker's deep copy (avoids 8x BRepBndLib::AddOptimal!).
            for (uint32_t id : shared_ids) {
                ensure_exact_bounds(orig_shapes[id], *orig_caches[id]);
                ensure_tol_bounds(orig_shapes[id], *orig_caches[id]);
                ensure_faces(orig_shapes[id], *orig_caches[id]);
                ensure_solids(orig_shapes[id], *orig_caches[id]);
            }
            auto clone_spatial_cache = [](const TopoDS_Shape& copied, const ShapeSpatialCache& src) {
                auto dst = std::make_shared<ShapeSpatialCache>();
                dst->exact_bounds_ready = src.exact_bounds_ready;
                dst->exact_bounds_void = src.exact_bounds_void;
                for (int i = 0; i < 3; ++i) { dst->exact_min[i] = src.exact_min[i]; dst->exact_max[i] = src.exact_max[i]; }
                dst->tol_bounds_ready = src.tol_bounds_ready;
                dst->tol_bounds_void = src.tol_bounds_void;
                for (int i = 0; i < 3; ++i) { dst->tol_min[i] = src.tol_min[i]; dst->tol_max[i] = src.tol_max[i]; }
                NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> fmap;
                TopExp::MapShapes(copied, TopAbs_FACE, fmap);
                if (static_cast<std::size_t>(fmap.Extent()) == src.faces.size()) {
                    dst->has_free_geometry = src.has_free_geometry;
                    dst->faces.reserve(src.faces.size());
                    for (std::size_t i = 0; i < src.faces.size(); ++i) {
                        FaceBoxInfo fi = src.faces[i];
                        fi.face = TopoDS::Face(fmap(static_cast<int>(i) + 1));
                        dst->faces.push_back(std::move(fi));
                    }
                    dst->faces_ready = true;
                }
                NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> smap;
                TopExp::MapShapes(copied, TopAbs_SOLID, smap);
                if (static_cast<std::size_t>(smap.Extent()) == src.solids.size()) {
                    dst->pure_solids = src.pure_solids;
                    dst->has_any_vertex = src.has_any_vertex;
                    dst->first_vertex = src.first_vertex;
                    dst->solids.reserve(src.solids.size());
                    for (std::size_t i = 0; i < src.solids.size(); ++i) {
                        const auto& ss = src.solids[i];
                        SolidBoxInfo si;
                        si.solid = TopoDS::Solid(smap(static_cast<int>(i) + 1));
                        si.xmin = ss.xmin; si.ymin = ss.ymin; si.zmin = ss.zmin;
                        si.xmax = ss.xmax; si.ymax = ss.ymax; si.zmax = ss.zmax;
                        si.shell_vertices = ss.shell_vertices;
                        si.all_shells_have_vertex = ss.all_shells_have_vertex;
                        si.shell_count = ss.shell_count;
                        si.volume_computed = ss.volume_computed;
                        si.volume = ss.volume;
                        dst->solids.push_back(std::move(si));
                    }
                    dst->solids_ready = true;
                }
                return dst;
            };
            struct WorkerCopies {
                std::vector<TopoDS_Shape> shapes;
                std::vector<std::shared_ptr<ShapeSpatialCache>> caches;
            };
            std::vector<WorkerCopies> workers(n_threads);
            for (uint32_t t = 0; t < n_threads; ++t) {
                workers[t].shapes.resize(shared_ids.size());
                workers[t].caches.resize(shared_ids.size());
                for (std::size_t s = 0; s < shared_ids.size(); ++s) {
                    workers[t].shapes[s] = BRepBuilderAPI_Copy(orig_shapes[shared_ids[s]], true, false).Shape();
                    workers[t].caches[s] = clone_spatial_cache(workers[t].shapes[s], *orig_caches[shared_ids[s]]);
                }
            }

            std::atomic<uint32_t> next_idx{0};
            std::atomic<bool> failed{false};
            std::mutex err_mutex;
            std::string err_msg;
            std::vector<std::thread> pool;
            pool.reserve(n_threads);
            for (uint32_t t = 0; t < n_threads; ++t) {
                pool.emplace_back([&, t]() {
                    try {
                        auto& w = workers[t];
                        while (!failed.load(std::memory_order_relaxed)) {
                            const uint32_t pos = next_idx.fetch_add(1, std::memory_order_relaxed);
                            if (pos >= n_active) break;
                            const uint32_t k = active_pairs[pos];
                            const uint32_t a = pair_indices[2 * k];
                            const uint32_t b = pair_indices[2 * k + 1];
                            const int32_t sa = shared_slot[a];
                            const int32_t sb = shared_slot[b];
                            const TopoDS_Shape& shape_a = (sa >= 0) ? w.shapes[sa] : orig_shapes[a];
                            ShapeSpatialCache& cache_a = (sa >= 0) ? *w.caches[sa] : *orig_caches[a];
                            const TopoDS_Shape& shape_b = (sb >= 0) ? w.shapes[sb] : orig_shapes[b];
                            ShapeSpatialCache& cache_b = (sb >= 0) ? *w.caches[sb] : *orig_caches[b];
                            results[k] = is_volume
                                ? compute_common_volume_exact(shape_a, cache_a, shape_b, cache_b,
                                                              shapes[a].shape == shapes[b].shape, false)
                                : compute_shape_distance_exact(shape_a, cache_a, shape_b, cache_b);
                        }
                    } catch (const Standard_Failure& e) {
                        std::lock_guard lk(err_mutex);
                        if (!failed.exchange(true)) err_msg = e.what() ? e.what() : "OCCT batch query failure";
                    } catch (const std::exception& e) {
                        std::lock_guard lk(err_mutex);
                        if (!failed.exchange(true)) err_msg = e.what();
                    } catch (...) {
                        std::lock_guard lk(err_mutex);
                        if (!failed.exchange(true)) err_msg = "unknown batch query exception";
                    }
                });
            }
            for (auto& th : pool) th.join();
            if (failed.load()) {
                return fail(CAD_ERROR_OPERATION_FAILED, err_msg.c_str());
            }
        }

        std::memcpy(output, results.data(), needed);
        *byte_capacity = needed;
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

} // namespace

extern "C" CADKIT_API cad_result cad_common_volume_batch(
    const cad_shape_ref* shapes, uint32_t shape_count,
    const uint32_t* pair_indices, uint32_t pair_index_count,
    uint8_t* output, uint32_t* byte_capacity) {
    return run_pair_batch_exact(shapes, shape_count, pair_indices, pair_index_count, true, output, byte_capacity);
}

extern "C" CADKIT_API cad_result cad_shape_distance_batch(
    const cad_shape_ref* shapes, uint32_t shape_count,
    const uint32_t* pair_indices, uint32_t pair_index_count,
    uint8_t* output, uint32_t* byte_capacity) {
    return run_pair_batch_exact(shapes, shape_count, pair_indices, pair_index_count, false, output, byte_capacity);
}
