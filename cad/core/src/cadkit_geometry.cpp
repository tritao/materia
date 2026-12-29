#include "cadkit_internal.hpp"

#include <BRepAdaptor_Curve.hxx>
#include <BRepAdaptor_Surface.hxx>
#include <BRepGProp.hxx>
#include <BRepTools.hxx>
#include <BRep_Tool.hxx>
#include <GProp_GProps.hxx>
#include <GeomAbs_CurveType.hxx>
#include <GeomAbs_SurfaceType.hxx>
#include <Geom_BSplineCurve.hxx>
#include <Geom_BSplineSurface.hxx>
#include <Geom_BezierCurve.hxx>
#include <Geom_BezierSurface.hxx>
#include <Geom_ConicalSurface.hxx>
#include <Geom_CylindricalSurface.hxx>
#include <Geom_Plane.hxx>
#include <Geom_RectangularTrimmedSurface.hxx>
#include <Geom_SphericalSurface.hxx>
#include <Geom_Surface.hxx>
#include <Geom_ToroidalSurface.hxx>
#include <Standard_Failure.hxx>
#include <TopAbs_Orientation.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopLoc_Location.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Shape.hxx>
#include <gp_Ax1.hxx>
#include <gp_Ax2.hxx>
#include <gp_Ax3.hxx>
#include <gp_Pnt.hxx>
#include <gp_Vec.hxx>

#include <algorithm>
#include <cmath>
#include <exception>
#include <limits>
#include <new>

using namespace cadkit_internal;

namespace {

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
