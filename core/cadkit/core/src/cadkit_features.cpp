#include "cadkit_internal.hpp"
#include "naming_adapters.hpp"

#include <BRepAdaptor_Surface.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_MakeSolid.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepBuilderAPI_Sewing.hxx>
#include <BRepBuilderAPI_Transform.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepFill.hxx>
#include <BRepLib.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <BRepPrimAPI_MakeRevol.hxx>
#include <BRepTools.hxx>
#include <BRepTools_WireExplorer.hxx>
#include <BRep_Tool.hxx>
#include <ElSLib.hxx>
#include <Geom2dConvert.hxx>
#include <Geom2d_TrimmedCurve.hxx>
#include <GeomAbs_SurfaceType.hxx>
#include <GeomConvert.hxx>
#include <Geom_BSplineSurface.hxx>
#include <Geom_CylindricalSurface.hxx>
#include <Geom_TrimmedCurve.hxx>
#include <NCollection_Array1.hxx>
#include <NCollection_Array2.hxx>
#include <ShapeFix_Shell.hxx>
#include <Standard_Failure.hxx>
#include <TopAbs_Orientation.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Face.hxx>
#include <TopoDS_Shape.hxx>
#include <TopoDS_Wire.hxx>
#include <gp_Ax1.hxx>
#include <gp_Ax2.hxx>
#include <gp_Ax3.hxx>
#include <gp_Dir.hxx>
#include <gp_Pnt.hxx>
#include <gp_Trsf.hxx>
#include <gp_Vec.hxx>

#include <cmath>
#include <cstdint>
#include <exception>
#include <new>
#include <vector>

using namespace cadkit_internal;

namespace cadkit_internal {

cad_result make_transformed_shape(
    cad_shape handle,
    const gp_Trsf& transform,
    cad_shape* out_shape) {
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    naming::NamedShape source;
    const auto copy_result = copy_named_shape(handle, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        BRepBuilderAPI_Transform operation(source.shape, transform, true);
        auto transformed = operation.Shape();
        naming::AlgorithmHistory<BRepBuilderAPI_Transform> history(operation);
        auto names = naming::propagate({source}, &history, transformed);
        return insert_shape(std::move(transformed), out_shape, std::move(names));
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

TopoDS_Shape extrusion_source(const TopoDS_Shape& source) {
    // A face extracted from a solid may inherit REVERSED orientation (a bore
    // wall, for example). That parent orientation is not a different sweep
    // region. MakePrism builds invalid side topology for reversed quarter-
    // cylinder faces; use the same face geometry with a standalone orientation.
    return source.ShapeType() == TopAbs_FACE ? source.Oriented(TopAbs_FORWARD) : source;
}

cad_result make_extruded_shape(
    cad_shape handle,
    const gp_Vec& delta,
    cad_shape* out_shape) {
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    naming::NamedShape named;
    const auto copy_result = copy_named_shape(handle, named);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    const auto& source = named.shape;

    try {
        BRepPrimAPI_MakePrism operation(extrusion_source(source), delta, true);
        if (operation.Shape().IsNull()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "extrusion produced a null shape");
        }
        return insert_shape(operation.Shape(), out_shape, operation_names(named, operation));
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

cad_result make_revolved_shape(
    cad_shape handle,
    const gp_Ax1& axis,
    double angle,
    cad_shape* out_shape) {
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    naming::NamedShape named;
    const auto copy_result = copy_named_shape(handle, named);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    const auto& source = named.shape;

    try {
        BRepPrimAPI_MakeRevol operation(source, axis, angle, true);
        if (operation.Shape().IsNull()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "revolution produced a null shape");
        }
        // Profiles that meet the axis tangentially revolve into degenerate
        // surfaces (a horn torus) that OCCT sometimes builds invalid.
        if (!BRepCheck_Analyzer(operation.Shape()).IsValid()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "revolution produced invalid topology");
        }
        return insert_shape(operation.Shape(), out_shape, operation_names(named, operation));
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

cad_result make_extrusion_operation(
    cad_shape handle,
    const gp_Vec& delta,
    cad_operation* out_operation) {
    if (out_operation == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    }
    *out_operation = 0;

    naming::NamedShape named;
    const auto copy_result = copy_named_shape(handle, named);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    const auto& source = named.shape;

    try {
        BRepPrimAPI_MakePrism operation(extrusion_source(source), delta, true);
        if (operation.Shape().IsNull()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "extrusion produced a null shape");
        }

        OperationData data;
        data.result = operation.Shape();
        data.result_names = operation_names(named, operation);
        const auto history_result = collect_operation_history(operation, source, nullptr, data);
        if (history_result != CAD_OK) {
            return history_result;
        }
        return insert_operation(std::move(data), out_operation);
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

cad_result make_revolution_operation(
    cad_shape handle,
    const gp_Ax1& axis,
    double angle,
    cad_operation* out_operation) {
    if (out_operation == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    }
    *out_operation = 0;

    naming::NamedShape named;
    const auto copy_result = copy_named_shape(handle, named);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    const auto& source = named.shape;

    try {
        BRepPrimAPI_MakeRevol operation(source, axis, angle, true);
        if (operation.Shape().IsNull()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "revolution produced a null shape");
        }
        // Profiles that meet the axis tangentially revolve into degenerate
        // surfaces (a horn torus) that OCCT sometimes builds invalid.
        if (!BRepCheck_Analyzer(operation.Shape()).IsValid()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "revolution produced invalid topology");
        }

        OperationData data;
        data.result = operation.Shape();
        data.result_names = operation_names(named, operation);
        const auto history_result = collect_operation_history(operation, source, nullptr, data);
        if (history_result != CAD_OK) {
            return history_result;
        }
        return insert_operation(std::move(data), out_operation);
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

cad_result make_transform_operation(
    cad_shape handle,
    const gp_Trsf& transform,
    cad_operation* out_operation) {
    if (out_operation == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    }
    *out_operation = 0;

    naming::NamedShape named;
    const auto copy_result = copy_named_shape(handle, named);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    const auto& source = named.shape;

    try {
        BRepBuilderAPI_Transform operation(source, transform, true);
        if (!operation.IsDone()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "OCCT transform operation failed");
        }

        OperationData data;
        data.result = operation.Shape();
        naming::AlgorithmHistory<BRepBuilderAPI_Transform> naming_history(operation);
        data.result_names = naming::propagate({named}, &naming_history, data.result);
        const auto history_result = collect_operation_history(operation, source, nullptr, data);
        if (history_result != CAD_OK) {
            return history_result;
        }
        return insert_operation(std::move(data), out_operation);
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

extern "C" CADKIT_API cad_result cad_shape_translate(
    cad_shape shape,
    cad_vec3 delta,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (!std::isfinite(delta.x) || !std::isfinite(delta.y) || !std::isfinite(delta.z)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "translation must be finite");
    }

    gp_Trsf transform;
    transform.SetTranslation(gp_Vec(delta.x, delta.y, delta.z));
    return make_transformed_shape(shape, transform, out_shape);
}

extern "C" CADKIT_API cad_result cad_shape_scale(
    cad_shape shape,
    double factor,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (!std::isfinite(factor) || factor <= 1e-12) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "scale factor must be finite and positive");
    }

    gp_Trsf transform;
    transform.SetScale(gp_Pnt(0.0, 0.0, 0.0), factor);
    return make_transformed_shape(shape, transform, out_shape);
}

extern "C" CADKIT_API cad_result cad_shape_rotate(
    cad_shape shape,
    cad_vec3 axis,
    double angle,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (!std::isfinite(axis.x) || !std::isfinite(axis.y) || !std::isfinite(axis.z) ||
        !std::isfinite(angle)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "rotation axis and angle must be finite");
    }

    const auto axis_length = std::sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z);
    if (axis_length <= 1e-15) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "rotation axis must not be zero");
    }

    try {
        const gp_Dir direction(axis.x, axis.y, axis.z);
        gp_Trsf transform;
        transform.SetRotation(gp_Ax1(gp_Pnt(0.0, 0.0, 0.0), direction), angle);
        return make_transformed_shape(shape, transform, out_shape);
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

extern "C" CADKIT_API cad_result cad_shape_mirror(
    cad_shape shape,
    cad_vec3 plane_origin,
    cad_vec3 plane_normal,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (!std::isfinite(plane_origin.x) || !std::isfinite(plane_origin.y) || !std::isfinite(plane_origin.z) ||
        !std::isfinite(plane_normal.x) || !std::isfinite(plane_normal.y) || !std::isfinite(plane_normal.z)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "mirror plane must be finite");
    }
    try {
        gp_Trsf transform;
        transform.SetMirror(gp_Ax2(gp_Pnt(plane_origin.x, plane_origin.y, plane_origin.z),
                                   gp_Dir(plane_normal.x, plane_normal.y, plane_normal.z)));
        return make_transformed_shape(shape, transform, out_shape);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_INVALID_ARGUMENT, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

extern "C" CADKIT_API cad_result cad_shape_extrude(
    cad_shape profile,
    cad_vec3 delta,
    cad_shape* out_shape) {
    clear_error();
    if (!std::isfinite(delta.x) || !std::isfinite(delta.y) ||
        !std::isfinite(delta.z) ||
        (delta.x * delta.x + delta.y * delta.y + delta.z * delta.z) <= 1e-30) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "extrusion vector must be finite and non-zero");
    }
    return make_extruded_shape(profile, gp_Vec(delta.x, delta.y, delta.z), out_shape);
}

extern "C" CADKIT_API cad_result cad_shape_revolve(
    cad_shape profile,
    cad_vec3 axis_origin,
    cad_vec3 axis_direction,
    double angle,
    cad_shape* out_shape) {
    clear_error();
    if (!std::isfinite(axis_origin.x) || !std::isfinite(axis_origin.y) ||
        !std::isfinite(axis_origin.z) || !std::isfinite(axis_direction.x) ||
        !std::isfinite(axis_direction.y) || !std::isfinite(axis_direction.z) ||
        !std::isfinite(angle)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "revolution axis and angle must be finite");
    }
    const auto axis_length_squared = axis_direction.x * axis_direction.x +
        axis_direction.y * axis_direction.y + axis_direction.z * axis_direction.z;
    if (axis_length_squared <= 1e-30) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "revolution axis direction must not be zero");
    }
    if (std::abs(angle) <= 1e-15) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "revolution angle must not be zero");
    }

    try {
        const gp_Ax1 axis(
            gp_Pnt(axis_origin.x, axis_origin.y, axis_origin.z),
            gp_Dir(axis_direction.x, axis_direction.y, axis_direction.z));
        return make_revolved_shape(profile, axis, angle, out_shape);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_INVALID_ARGUMENT, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, error);
    } catch (...) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "unknown revolution argument failure");
    }
}

extern "C" CADKIT_API cad_result cad_shape_translate_operation(
    cad_shape shape,
    cad_vec3 delta,
    cad_operation* out_operation) {
    clear_error();
    if (out_operation == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    }
    *out_operation = 0;
    if (!std::isfinite(delta.x) || !std::isfinite(delta.y) || !std::isfinite(delta.z)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "translation must be finite");
    }

    gp_Trsf transform;
    transform.SetTranslation(gp_Vec(delta.x, delta.y, delta.z));
    return make_transform_operation(shape, transform, out_operation);
}

extern "C" CADKIT_API cad_result cad_shape_rotate_operation(
    cad_shape shape,
    cad_vec3 axis,
    double angle,
    cad_operation* out_operation) {
    clear_error();
    if (out_operation == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    }
    *out_operation = 0;
    if (!std::isfinite(axis.x) || !std::isfinite(axis.y) || !std::isfinite(axis.z) ||
        !std::isfinite(angle)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "rotation axis and angle must be finite");
    }

    const auto axis_length = std::sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z);
    if (axis_length <= 1e-15) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "rotation axis must not be zero");
    }

    try {
        const gp_Dir direction(axis.x, axis.y, axis.z);
        gp_Trsf transform;
        transform.SetRotation(gp_Ax1(gp_Pnt(0.0, 0.0, 0.0), direction), angle);
        return make_transform_operation(shape, transform, out_operation);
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

extern "C" CADKIT_API cad_result cad_shape_mirror_operation(
    cad_shape shape,
    cad_vec3 plane_origin,
    cad_vec3 plane_normal,
    cad_operation* out_operation) {
    clear_error();
    if (out_operation == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    }
    *out_operation = 0;
    if (!std::isfinite(plane_origin.x) || !std::isfinite(plane_origin.y) || !std::isfinite(plane_origin.z) ||
        !std::isfinite(plane_normal.x) || !std::isfinite(plane_normal.y) || !std::isfinite(plane_normal.z)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "mirror plane must be finite");
    }
    try {
        gp_Trsf transform;
        transform.SetMirror(gp_Ax2(gp_Pnt(plane_origin.x, plane_origin.y, plane_origin.z),
                                   gp_Dir(plane_normal.x, plane_normal.y, plane_normal.z)));
        return make_transform_operation(shape, transform, out_operation);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_INVALID_ARGUMENT, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

extern "C" CADKIT_API cad_result cad_shape_extrude_operation(
    cad_shape profile,
    cad_vec3 delta,
    cad_operation* out_operation) {
    clear_error();
    if (!std::isfinite(delta.x) || !std::isfinite(delta.y) ||
        !std::isfinite(delta.z) ||
        (delta.x * delta.x + delta.y * delta.y + delta.z * delta.z) <= 1e-30) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "extrusion vector must be finite and non-zero");
    }
    return make_extrusion_operation(profile, gp_Vec(delta.x, delta.y, delta.z), out_operation);
}

extern "C" CADKIT_API cad_result cad_sheet_bend_region_operation(
    cad_shape profile, double thickness, double angle, double allowance, double inner_radius,
    cad_operation* out_operation) {
    clear_error();
    if (out_operation == nullptr) return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    *out_operation = 0;
    if (!std::isfinite(thickness) || thickness <= 0 || !std::isfinite(angle) ||
        std::abs(angle) <= 1e-15 || std::abs(angle) >= 2 * std::acos(-1.0) ||
        !std::isfinite(allowance) || allowance <= 0 || !std::isfinite(inner_radius) || inner_radius < 0)
        return fail(CAD_ERROR_INVALID_ARGUMENT, "mapped bend needs positive thickness and allowance, nonnegative radius and a nonzero angle below a full turn");
    TopoDS_Shape source;
    const auto copied = copy_shape(profile, source);
    if (copied != CAD_OK) return copied;
    if (source.ShapeType() != TopAbs_FACE)
        return fail(CAD_ERROR_INVALID_ARGUMENT, "mapped bend profile must be one planar XY face");
    try {
        const auto face = TopoDS::Face(source);
        const BRepAdaptor_Surface adaptor(face);
        if (adaptor.GetType() != GeomAbs_Plane)
            return fail(CAD_ERROR_INVALID_ARGUMENT, "mapped bend profile must be planar");
        const auto plane = adaptor.Plane();
        if (std::abs(plane.Axis().Direction().Z()) < 1 - 1e-12 || std::abs(plane.Location().Z()) > 1e-8)
            return fail(CAD_ERROR_INVALID_ARGUMENT, "mapped bend profile must lie on global XY");
        const bool up = angle > 0;
        const gp_Ax3 axes(gp_Pnt(0, 0, up ? inner_radius : -thickness - inner_radius),
                          gp_Dir(0, 1, 0), gp_Dir(0, 0, up ? -1 : 1));
        const occ::handle<Geom_CylindricalSurface> surfaces[2] = {
            new Geom_CylindricalSurface(axes, inner_radius),
            new Geom_CylindricalSurface(axes, inner_radius + thickness)};
        std::vector<TopoDS_Wire> wires[2];
        OperationData data;
        BRepBuilderAPI_Sewing sewing(1e-7);
        const auto outer = BRepTools::OuterWire(face);
        std::vector<TopoDS_Wire> source_wires{outer};
        for (TopExp_Explorer explorer(face, TopAbs_WIRE); explorer.More(); explorer.Next())
            if (!explorer.Current().IsSame(outer)) source_wires.push_back(TopoDS::Wire(explorer.Current()));
        if (inner_radius == 0 && source_wires.size() != 1)
            return fail(CAD_ERROR_INVALID_ARGUMENT, "collapsed-axis radial regions must be decomposed into hole-free sectors");
        for (const auto& wire : source_wires) {
            BRepBuilderAPI_MakeWire builders[2];
            for (BRepTools_WireExplorer explorer(wire, face); explorer.More(); explorer.Next()) {
                const auto edge = explorer.Current();
                double first = 0, last = 0;
                auto curve = BRep_Tool::CurveOnSurface(edge, face, first, last);
                if (curve.IsNull()) return fail(CAD_ERROR_OPERATION_FAILED, "profile boundary has no planar pcurve");
                auto mapped = Geom2dConvert::CurveToBSplineCurve(new Geom2d_TrimmedCurve(curve, first, last));
                for (int pole = 1; pole <= mapped->NbPoles(); ++pole) {
                    const auto uv = mapped->Pole(pole);
                    const auto point = ElSLib::Value(uv.X(), uv.Y(), plane);
                    mapped->SetPole(pole, gp_Pnt2d(-angle * point.X() / allowance, point.Y()));
                }
                TopoDS_Edge radial_edges[2];
                for (int skin = inner_radius == 0 ? 1 : 0; skin < 2; ++skin) {
                    radial_edges[skin] = BRepBuilderAPI_MakeEdge(mapped, surfaces[skin]).Edge();
                    if (!BRepLib::BuildCurves3d(radial_edges[skin], 1e-8))
                        return fail(CAD_ERROR_OPERATION_FAILED, "mapped boundary 3D curve could not meet tolerance");
                    auto oriented = radial_edges[skin]; oriented.Orientation(edge.Orientation());
                    builders[skin].Add(oriented);
                }
                TopoDS_Face side;
                if (inner_radius > 0) side = BRepFill::Face(radial_edges[0], radial_edges[1]);
                else {
                    // A ruled surface reaches the axis directly. Its constant-y cap is a
                    // valid degenerate surface edge, rather than a zero-radius cylinder.
                    double curve_first = 0, curve_last = 0;
                    auto outer_curve = BRep_Tool::Curve(radial_edges[1], curve_first, curve_last);
                    auto spline = GeomConvert::CurveToBSplineCurve(new Geom_TrimmedCurve(outer_curve, curve_first, curve_last));
                    NCollection_Array2<gp_Pnt> poles(1, spline->NbPoles(), 1, 2);
                    NCollection_Array2<double> weights(1, spline->NbPoles(), 1, 2);
                    for (int pole = 1; pole <= spline->NbPoles(); ++pole) {
                        const auto point = spline->Pole(pole);
                        poles(pole, 1) = gp_Pnt(0, point.Y(), axes.Location().Z());
                        poles(pole, 2) = point;
                        weights(pole, 1) = weights(pole, 2) = spline->Weight(pole);
                    }
                    NCollection_Array1<double> radial_knots(1, 2); radial_knots(1) = 0; radial_knots(2) = 1;
                    NCollection_Array1<int> radial_mults(1, 2); radial_mults(1) = radial_mults(2) = 2;
                    occ::handle<Geom_BSplineSurface> ruled = new Geom_BSplineSurface(
                        poles, weights, spline->Knots(), radial_knots, spline->Multiplicities(), radial_mults, spline->Degree(), 1);
                    side = BRepBuilderAPI_MakeFace(ruled, spline->FirstParameter(), spline->LastParameter(), 0, 1, 1e-8).Face();
                }
                sewing.Add(side); data.generated.push_back({edge, side});
            }
            for (int skin = inner_radius == 0 ? 1 : 0; skin < 2; ++skin) {
                auto mapped_wire = builders[skin].Wire();
                if (up) mapped_wire.Reverse();
                wires[skin].push_back(mapped_wire);
            }
        }
        for (int skin = inner_radius == 0 ? 1 : 0; skin < 2; ++skin) {
            BRepBuilderAPI_MakeFace builder(surfaces[skin], wires[skin][0], true);
            for (std::size_t hole = 1; hole < wires[skin].size(); ++hole) builder.Add(wires[skin][hole]);
            auto skin_face = builder.Face();
            if (skin == 0) skin_face.Reverse();
            sewing.Add(skin_face); data.generated.push_back({face, skin_face});
        }
        sewing.Perform();
        const auto sewed = sewing.SewedShape();
        if (sewed.ShapeType() != TopAbs_SHELL)
            return fail(CAD_ERROR_OPERATION_FAILED, "mapped bend did not sew into one shell");
        ShapeFix_Shell fixer(TopoDS::Shell(sewed));
        fixer.FixFaceOrientation(TopoDS::Shell(sewed));
        auto solid = BRepBuilderAPI_MakeSolid(fixer.Shell()).Solid();
        if (!BRepLib::OrientClosedSolid(solid) || !BRepCheck_Analyzer(solid).IsValid())
            return fail(CAD_ERROR_OPERATION_FAILED, "mapped bend produced invalid solid topology");
        data.result = solid;
        for (auto& relation : data.generated)
            if (sewing.IsModifiedSubShape(relation.target)) relation.target = sewing.ModifiedSubShape(relation.target);
        return insert_operation(std::move(data), out_operation);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown mapped bend exception");
    }
}

extern "C" CADKIT_API cad_result cad_shape_revolve_operation(
    cad_shape profile,
    cad_vec3 axis_origin,
    cad_vec3 axis_direction,
    double angle,
    cad_operation* out_operation) {
    clear_error();
    if (!std::isfinite(axis_origin.x) || !std::isfinite(axis_origin.y) ||
        !std::isfinite(axis_origin.z) || !std::isfinite(axis_direction.x) ||
        !std::isfinite(axis_direction.y) || !std::isfinite(axis_direction.z) ||
        !std::isfinite(angle)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "revolution axis and angle must be finite");
    }
    const auto axis_length_squared = axis_direction.x * axis_direction.x +
        axis_direction.y * axis_direction.y + axis_direction.z * axis_direction.z;
    if (axis_length_squared <= 1e-30) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "revolution axis direction must not be zero");
    }
    if (std::abs(angle) <= 1e-15) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "revolution angle must not be zero");
    }

    try {
        const gp_Ax1 axis(
            gp_Pnt(axis_origin.x, axis_origin.y, axis_origin.z),
            gp_Dir(axis_direction.x, axis_direction.y, axis_direction.z));
        return make_revolution_operation(profile, axis, angle, out_operation);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_INVALID_ARGUMENT, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, error);
    } catch (...) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "unknown revolution argument failure");
    }
}
