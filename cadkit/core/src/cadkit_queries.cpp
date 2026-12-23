#include "cadkit_internal.hpp"
#include <Geom_RectangularTrimmedSurface.hxx>
#include <BRepExtrema_DistShapeShape.hxx>
#include <gp_Ax2.hxx>
#include <gp_Ax3.hxx>
#include <BRepAdaptor_Curve.hxx>
#include <BRepAdaptor_Surface.hxx>
#include <BRepBndLib.hxx>
#include <BRepTools.hxx>
#include <BRep_Tool.hxx>
#include <BRepGProp.hxx>
#include <Bnd_Box.hxx>
#include <cerrno>
#include <cstdlib>
#include <ctime>
#include <gp_Ax1.hxx>
#include <gp_Pnt.hxx>
#include <gp_Vec.hxx>
#include <GProp_GProps.hxx>
#include <Geom_BezierSurface.hxx>
#include <Geom_BSplineCurve.hxx>
#include <Geom_BezierCurve.hxx>
#include <Geom_BSplineSurface.hxx>
#include <GeomAbs_CurveType.hxx>
#include <GeomAbs_SurfaceType.hxx>
#include <Geom_ConicalSurface.hxx>
#include <Geom_CylindricalSurface.hxx>
#include <Geom_Plane.hxx>
#include <Geom_SphericalSurface.hxx>
#include <Geom_Surface.hxx>
#include <Geom_ToroidalSurface.hxx>
#include <NCollection_IndexedMap.hxx>
#include <NCollection_List.hxx>
#include <Standard_Failure.hxx>
#include <TopAbs_Orientation.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopLoc_Location.hxx>
#include <TopExp.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <NCollection_IndexedDataMap.hxx>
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

// A ruled line/line loft is stored by OCCT as a degree-one B-spline even
// when its complete boundary patch is planar. Coplanarity of every control
// point certifies the whole patch (the rational basis is a convex combination);
// checking corners or sampled normals alone would accept twisted surfaces.
bool planar_bilinear_surface(const Handle(Geom_BSplineSurface)& surface) {
    if (surface->UDegree() != 1 || surface->VDegree() != 1) {
        return false;
    }
    const auto origin = surface->Pole(1, 1);
    gp_Vec first;
    double maximum_distance_squared = 0.0;
    for (int u = 1; u <= surface->NbUPoles(); ++u) {
        for (int v = 1; v <= surface->NbVPoles(); ++v) {
            const gp_Vec delta(origin, surface->Pole(u, v));
            if (delta.SquareMagnitude() > maximum_distance_squared) {
                maximum_distance_squared = delta.SquareMagnitude();
                first = delta;
            }
        }
    }
    if (maximum_distance_squared <= 1e-24) {
        return false;
    }
    gp_Vec normal;
    double maximum_cross_squared = 0.0;
    for (int u = 1; u <= surface->NbUPoles(); ++u) {
        for (int v = 1; v <= surface->NbVPoles(); ++v) {
            const auto cross = first.Crossed(gp_Vec(origin, surface->Pole(u, v)));
            if (cross.SquareMagnitude() > maximum_cross_squared) {
                maximum_cross_squared = cross.SquareMagnitude();
                normal = cross;
            }
        }
    }
    if (maximum_cross_squared <= 1e-24 * maximum_distance_squared) {
        return false;
    }
    normal.Normalize();
    // Round-off allowance for the control-point plane test, not a fit allowance.
    const double tolerance = 128 * std::numeric_limits<double>::epsilon()
        * std::max(1.0, std::sqrt(maximum_distance_squared));
    for (int u = 1; u <= surface->NbUPoles(); ++u) {
        for (int v = 1; v <= surface->NbVPoles(); ++v) {
            if (std::abs(normal.Dot(gp_Vec(origin, surface->Pole(u, v)))) > tolerance) {
                return false;
            }
        }
    }
    return true;
}

cad_surface_kind surface_kind_from_occt(const Handle(Geom_Surface)& surface) {
    if (surface.IsNull()) {
        return CAD_SURFACE_UNKNOWN;
    }
    // Ruled circular sections retain an analytic cone/cylinder under a UV
    // trimming wrapper. The wrapper changes bounds, not the supporting surface.
    if (surface->IsKind(STANDARD_TYPE(Geom_RectangularTrimmedSurface))) {
        const auto trimmed = Handle(Geom_RectangularTrimmedSurface)::DownCast(surface);
        return surface_kind_from_occt(trimmed->BasisSurface());
    }
    if (surface->IsKind(STANDARD_TYPE(Geom_Plane))) {
        return CAD_SURFACE_PLANE;
    }
    if (surface->IsKind(STANDARD_TYPE(Geom_CylindricalSurface))) {
        return CAD_SURFACE_CYLINDER;
    }
    if (surface->IsKind(STANDARD_TYPE(Geom_ConicalSurface))) {
        return CAD_SURFACE_CONE;
    }
    if (surface->IsKind(STANDARD_TYPE(Geom_SphericalSurface))) {
        return CAD_SURFACE_SPHERE;
    }
    if (surface->IsKind(STANDARD_TYPE(Geom_ToroidalSurface))) {
        return CAD_SURFACE_TORUS;
    }
    if (surface->IsKind(STANDARD_TYPE(Geom_BezierSurface))) {
        return CAD_SURFACE_BEZIER;
    }
    if (surface->IsKind(STANDARD_TYPE(Geom_BSplineSurface))) {
        if (planar_bilinear_surface(Handle(Geom_BSplineSurface)::DownCast(surface))) {
            return CAD_SURFACE_PLANE;
        }
        return CAD_SURFACE_BSPLINE;
    }
    return CAD_SURFACE_UNKNOWN;
}

// A non-periodic degree-one curve with two distinct poles is exactly a line
// segment. Positive rational weights change only its parameterization. Do not
// infer straightness from sampled points or endpoints of higher-degree curves.
template<typename Curve>
bool linear_two_pole_curve(const Curve& curve) {
    if (curve.IsNull() || curve->Degree() != 1 || curve->NbPoles() != 2 || curve->IsPeriodic()) return false;
    for (int index = 1; index <= 2; ++index) {
        const auto pole = curve->Pole(index);
        if (!std::isfinite(pole.X()) || !std::isfinite(pole.Y()) || !std::isfinite(pole.Z())
            || !std::isfinite(curve->Weight(index)) || !(curve->Weight(index) > 0)) return false;
    }
    const auto length = curve->Pole(1).Distance(curve->Pole(2));
    return std::isfinite(length) && length > 0;
}

cad_curve_kind curve_kind_from_occt(GeomAbs_CurveType kind) {
    switch (kind) {
    case GeomAbs_Line:
        return CAD_CURVE_LINE;
    case GeomAbs_Circle:
        return CAD_CURVE_CIRCLE;
    case GeomAbs_Ellipse:
        return CAD_CURVE_ELLIPSE;
    case GeomAbs_Hyperbola:
        return CAD_CURVE_HYPERBOLA;
    case GeomAbs_Parabola:
        return CAD_CURVE_PARABOLA;
    case GeomAbs_BezierCurve:
        return CAD_CURVE_BEZIER;
    case GeomAbs_BSplineCurve:
        return CAD_CURVE_BSPLINE;
    case GeomAbs_OffsetCurve:
        return CAD_CURVE_OFFSET;
    case GeomAbs_OtherCurve:
        return CAD_CURVE_UNKNOWN;
    }
    return CAD_CURVE_UNKNOWN;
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

extern "C" CADKIT_API cad_result cad_face_surface_kind(
    cad_shape face,
    cad_surface_kind* out_kind) {
    clear_error();
    if (out_kind == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_kind must not be null");
    }
    *out_kind = CAD_SURFACE_UNKNOWN;

    TopoDS_Shape source;
    const auto copy_result = copy_shape(face, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_FACE) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be a face");
    }

    try {
        TopLoc_Location location;
        const auto surface = BRep_Tool::Surface(TopoDS::Face(source), location);
        *out_kind = surface_kind_from_occt(surface);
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

extern "C" CADKIT_API cad_result cad_face_center(
    cad_shape face,
    cad_vec3* out_center) {
    clear_error();
    if (out_center == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_center must not be null");
    }
    *out_center = {};

    TopoDS_Shape source;
    const auto copy_result = copy_shape(face, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_FACE) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be a face");
    }

    try {
        GProp_GProps properties;
        BRepGProp::SurfaceProperties(source, properties);
        const auto center = properties.CentreOfMass();
        if (!std::isfinite(center.X()) || !std::isfinite(center.Y()) ||
            !std::isfinite(center.Z())) {
            return fail(CAD_ERROR_OPERATION_FAILED, "face center is not finite");
        }
        *out_center = {center.X(), center.Y(), center.Z()};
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

extern "C" CADKIT_API cad_result cad_face_area(
    cad_shape face,
    double* out_area) {
    clear_error();
    if (out_area == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_area must not be null");
    }
    *out_area = 0.0;

    TopoDS_Shape source;
    const auto copy_result = copy_shape(face, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_FACE) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be a face");
    }

    try {
        GProp_GProps properties;
        BRepGProp::SurfaceProperties(source, properties);
        const auto area = properties.Mass();
        if (!std::isfinite(area) || area < 0.0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "face area is not finite");
        }
        *out_area = area;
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

extern "C" CADKIT_API cad_result cad_face_normal(
    cad_shape face,
    cad_vec3* out_normal) {
    clear_error();
    if (out_normal == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_normal must not be null");
    }
    *out_normal = {};

    TopoDS_Shape source;
    const auto copy_result = copy_shape(face, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_FACE) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be a face");
    }

    try {
        const auto topo_face = TopoDS::Face(source);
        TopLoc_Location location;
        const auto surface = BRep_Tool::Surface(topo_face, location);
        if (surface.IsNull()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "face has no surface");
        }

        double u_min = 0.0;
        double u_max = 0.0;
        double v_min = 0.0;
        double v_max = 0.0;
        BRepTools::UVBounds(topo_face, u_min, u_max, v_min, v_max);
        if (!std::isfinite(u_min) || !std::isfinite(u_max) ||
            !std::isfinite(v_min) || !std::isfinite(v_max)) {
            return fail(CAD_ERROR_OPERATION_FAILED, "face parameter bounds are not finite");
        }

        gp_Pnt point;
        gp_Vec derivative_u;
        gp_Vec derivative_v;
        surface->D1(
            u_min + (u_max - u_min) * 0.5,
            v_min + (v_max - v_min) * 0.5,
            point,
            derivative_u,
            derivative_v);
        derivative_u.Transform(location.Transformation());
        derivative_v.Transform(location.Transformation());
        auto normal = derivative_u.Crossed(derivative_v);
        if (normal.SquareMagnitude() <= 1e-30) {
            return fail(CAD_ERROR_OPERATION_FAILED, "face normal is degenerate");
        }
        normal.Normalize();
        if (source.Orientation() == TopAbs_REVERSED) {
            normal.Reverse();
        }
        if (!std::isfinite(normal.X()) || !std::isfinite(normal.Y()) ||
            !std::isfinite(normal.Z())) {
            return fail(CAD_ERROR_OPERATION_FAILED, "face normal is not finite");
        }
        *out_normal = {normal.X(), normal.Y(), normal.Z()};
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

extern "C" CADKIT_API cad_result cad_edge_curve_kind(
    cad_shape edge,
    cad_curve_kind* out_kind) {
    clear_error();
    if (out_kind == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_kind must not be null");
    }
    *out_kind = CAD_CURVE_UNKNOWN;

    TopoDS_Shape source;
    const auto copy_result = copy_shape(edge, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_EDGE) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be an edge");
    }

    try {
        const BRepAdaptor_Curve curve(TopoDS::Edge(source));
        *out_kind = curve_kind_from_occt(curve.GetType());
        if ((curve.GetType() == GeomAbs_BSplineCurve && linear_two_pole_curve(curve.BSpline()))
            || (curve.GetType() == GeomAbs_BezierCurve && linear_two_pole_curve(curve.Bezier()))) {
            *out_kind = CAD_CURVE_LINE;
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

extern "C" CADKIT_API cad_result cad_edge_length(
    cad_shape edge,
    double* out_length) {
    clear_error();
    if (out_length == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_length must not be null");
    }
    *out_length = 0.0;

    TopoDS_Shape source;
    const auto copy_result = copy_shape(edge, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_EDGE) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be an edge");
    }

    try {
        GProp_GProps properties;
        BRepGProp::LinearProperties(source, properties);
        const auto length = properties.Mass();
        if (!std::isfinite(length) || length < 0.0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "edge length is not finite");
        }
        *out_length = length;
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

namespace {

cad_axis axis_from_occt(const gp_Ax3& position, double radius) {
    const auto& origin = position.Location();
    const auto& direction = position.Direction();
    const auto& reference = position.XDirection();
    return {{origin.X(), origin.Y(), origin.Z()},
        {direction.X(), direction.Y(), direction.Z()},
        {reference.X(), reference.Y(), reference.Z()}, radius};
}

cad_axis axis_from_occt(const gp_Ax2& position, double radius) {
    return axis_from_occt(gp_Ax3(position), radius);
}

bool axis_is_finite(const cad_axis& axis) {
    return std::isfinite(axis.origin.x) && std::isfinite(axis.origin.y) &&
        std::isfinite(axis.origin.z) && std::isfinite(axis.direction.x) &&
        std::isfinite(axis.direction.y) && std::isfinite(axis.direction.z) &&
        std::isfinite(axis.reference.x) && std::isfinite(axis.reference.y) &&
        std::isfinite(axis.reference.z) && std::isfinite(axis.radius);
}

}  // namespace

extern "C" CADKIT_API cad_result cad_face_axis(
    cad_shape face,
    cad_axis* out_axis) {
    clear_error();
    if (out_axis == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_axis must not be null");
    }
    *out_axis = {};

    TopoDS_Shape source;
    const auto copy_result = copy_shape(face, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_FACE) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be a face");
    }

    try {
        const BRepAdaptor_Surface surface(TopoDS::Face(source));
        cad_axis axis {};
        switch (surface.GetType()) {
        case GeomAbs_Plane:
            axis = axis_from_occt(surface.Plane().Position(), 0.0);
            break;
        case GeomAbs_Cylinder: {
            const auto cylinder = surface.Cylinder();
            axis = axis_from_occt(cylinder.Position(), cylinder.Radius());
            break;
        }
        case GeomAbs_Cone: {
            const auto cone = surface.Cone();
            axis = axis_from_occt(cone.Position(), cone.RefRadius());
            break;
        }
        case GeomAbs_Sphere: {
            const auto sphere = surface.Sphere();
            axis = axis_from_occt(sphere.Position(), sphere.Radius());
            break;
        }
        case GeomAbs_Torus: {
            const auto torus = surface.Torus();
            axis = axis_from_occt(torus.Position(), torus.MajorRadius());
            break;
        }
        case GeomAbs_SurfaceOfRevolution: {
            const auto revolution = surface.AxeOfRevolution();
            axis = axis_from_occt(gp_Ax2(revolution.Location(), revolution.Direction()), 0.0);
            break;
        }
        default:
            return fail(CAD_ERROR_INVALID_ARGUMENT, "face has no axis");
        }
        if (!axis_is_finite(axis)) {
            return fail(CAD_ERROR_OPERATION_FAILED, "face axis is not finite");
        }
        *out_axis = axis;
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

extern "C" CADKIT_API cad_result cad_edge_axis(
    cad_shape edge,
    cad_axis* out_axis) {
    clear_error();
    if (out_axis == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_axis must not be null");
    }
    *out_axis = {};

    TopoDS_Shape source;
    const auto copy_result = copy_shape(edge, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_EDGE) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be an edge");
    }

    try {
        const BRepAdaptor_Curve curve(TopoDS::Edge(source));
        cad_axis axis {};
        switch (curve.GetType()) {
        case GeomAbs_Circle: {
            const auto circle = curve.Circle();
            axis = axis_from_occt(circle.Position(), circle.Radius());
            break;
        }
        case GeomAbs_Ellipse: {
            const auto ellipse = curve.Ellipse();
            axis = axis_from_occt(ellipse.Position(), ellipse.MajorRadius());
            break;
        }
        default:
            return fail(CAD_ERROR_INVALID_ARGUMENT, "edge is not circular");
        }
        if (!axis_is_finite(axis)) {
            return fail(CAD_ERROR_OPERATION_FAILED, "edge axis is not finite");
        }
        *out_axis = axis;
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

extern "C" CADKIT_API cad_result cad_edge_tangent_at(
    cad_shape edge,
    double parameter,
    cad_vec3* out_tangent) {
    clear_error();
    if (out_tangent == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_tangent must not be null");
    }
    *out_tangent = {};
    if (!std::isfinite(parameter) || parameter < 0.0 || parameter > 1.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "edge parameter must be finite and in [0, 1]");
    }

    TopoDS_Shape source;
    const auto copy_result = copy_shape(edge, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_EDGE) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be an edge");
    }

    try {
        const BRepAdaptor_Curve curve(TopoDS::Edge(source));
        const auto first = curve.FirstParameter();
        const auto last = curve.LastParameter();
        if (!std::isfinite(first) || !std::isfinite(last) || last < first) {
            return fail(CAD_ERROR_OPERATION_FAILED, "edge parameter range is invalid");
        }

        const auto value = first + (last - first) * parameter;
        gp_Pnt point;
        gp_Vec tangent;
        curve.D1(value, point, tangent);
        if (tangent.SquareMagnitude() <= 1e-30) {
            return fail(CAD_ERROR_OPERATION_FAILED, "edge tangent is degenerate");
        }
        tangent.Normalize();
        if (source.Orientation() == TopAbs_REVERSED) {
            tangent.Reverse();
        }
        if (!std::isfinite(tangent.X()) || !std::isfinite(tangent.Y()) ||
            !std::isfinite(tangent.Z())) {
            return fail(CAD_ERROR_OPERATION_FAILED, "edge tangent is not finite");
        }
        *out_tangent = {tangent.X(), tangent.Y(), tangent.Z()};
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

extern "C" CADKIT_API cad_result cad_edge_position_at(
    cad_shape edge,
    double parameter,
    cad_vec3* out_position) {
    clear_error();
    if (out_position == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_position must not be null");
    }
    *out_position = {};
    if (!std::isfinite(parameter) || parameter < 0.0 || parameter > 1.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "edge parameter must be finite and in [0, 1]");
    }

    TopoDS_Shape source;
    const auto copy_result = copy_shape(edge, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_EDGE) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be an edge");
    }

    try {
        const BRepAdaptor_Curve curve(TopoDS::Edge(source));
        const auto first = curve.FirstParameter();
        const auto last = curve.LastParameter();
        if (!std::isfinite(first) || !std::isfinite(last) || last < first) {
            return fail(CAD_ERROR_OPERATION_FAILED, "edge parameter range is invalid");
        }
        const auto value = first + (last - first) * parameter;
        gp_Pnt point;
        curve.D0(value, point);
        if (!std::isfinite(point.X()) || !std::isfinite(point.Y()) ||
            !std::isfinite(point.Z())) {
            return fail(CAD_ERROR_OPERATION_FAILED, "edge position is not finite");
        }
        *out_position = {point.X(), point.Y(), point.Z()};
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

extern "C" CADKIT_API cad_result cad_vertex_position(
    cad_shape vertex,
    cad_vec3* out_position) {
    clear_error();
    if (out_position == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_position must not be null");
    }
    *out_position = {};

    TopoDS_Shape source;
    const auto copy_result = copy_shape(vertex, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_VERTEX) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be a vertex");
    }

    try {
        const auto point = BRep_Tool::Pnt(TopoDS::Vertex(source));
        if (!std::isfinite(point.X()) || !std::isfinite(point.Y()) ||
            !std::isfinite(point.Z())) {
            return fail(CAD_ERROR_OPERATION_FAILED, "vertex position is not finite");
        }
        *out_position = {point.X(), point.Y(), point.Z()};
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
