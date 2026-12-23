#include "cadkit_internal.hpp"
#include <BRepBuilderAPI_MakeSolid.hxx>
#include <BRepBuilderAPI_Sewing.hxx>
#include <BRepFill.hxx>
#include <BRepLib.hxx>
#include <BRepTools_WireExplorer.hxx>
#include <ElSLib.hxx>
#include <GeomConvert.hxx>
#include <Geom_TrimmedCurve.hxx>
#include <NCollection_Array2.hxx>
#include <Geom2dConvert.hxx>
#include <Geom2d_TrimmedCurve.hxx>
#include <ShapeFix_Shell.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <ShapeUpgrade_UnifySameDomain.hxx>
#include <TopoDS_Face.hxx>
#include <gp_Ax2.hxx>
#include <gp_Ax3.hxx>
#include <TopoDS_Wire.hxx>
#include <BRepAlgoAPI_Common.hxx>
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepAlgoAPI_Fuse.hxx>
#include <BRepAdaptor_Surface.hxx>
#include <BRepBndLib.hxx>
#include <BRepBuilderAPI_Transform.hxx>
#include <BRepFilletAPI_MakeChamfer.hxx>
#include <BRepFilletAPI_MakeFillet.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <BRepPrimAPI_MakeRevol.hxx>
#include <BRepTools.hxx>
#include <BRep_Tool.hxx>
#include <BRepGProp.hxx>
#include <Bnd_Box.hxx>
#include <cerrno>
#include <cstdlib>
#include <ctime>
#include <gp_Ax1.hxx>
#include <gp_Dir.hxx>
#include <gp_Pnt.hxx>
#include <gp_Trsf.hxx>
#include <gp_Vec.hxx>
#include <GProp_GProps.hxx>
#include <Geom_BSplineSurface.hxx>
#include <GeomAbs_CurveType.hxx>
#include <GeomAbs_SurfaceType.hxx>
#include <Geom_CylindricalSurface.hxx>
#include <Geom_Surface.hxx>
#include <NCollection_List.hxx>
#include <Standard_Failure.hxx>
#include <TopAbs_Orientation.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp_Explorer.hxx>
#include <TopExp.hxx>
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

template <typename Builder>
cad_result configure_all_edge_finish(
    Builder& operation,
    const TopoDS_Shape& source,
    double amount,
    const char* operation_name) {
    bool has_edge = false;
    for (TopExp_Explorer explorer(source, TopAbs_EDGE); explorer.More(); explorer.Next()) {
        operation.Add(amount, TopoDS::Edge(explorer.Current()));
        has_edge = true;
    }
    if (!has_edge) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "edge finish requires at least one edge");
    }

    operation.Build();
    if (!operation.IsDone() || operation.Shape().IsNull()) {
        return fail(CAD_ERROR_OPERATION_FAILED, operation_name);
    }
    return CAD_OK;
}

cad_result collect_selected_edges(
    const TopoDS_Shape& source,
    const cad_shape_ref* edge_handles,
    std::uint32_t edge_count,
    std::vector<TopoDS_Shape>& out_edges) {
    if (edge_handles == nullptr || edge_count == 0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "selected edge list must not be empty");
    }

    std::vector<TopoDS_Shape> source_edges;
    for (TopExp_Explorer explorer(source, TopAbs_EDGE); explorer.More(); explorer.Next()) {
        source_edges.push_back(explorer.Current());
    }
    if (source_edges.empty()) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "edge finish requires at least one edge");
    }

    out_edges.reserve(edge_count);
    for (std::uint32_t index = 0; index < edge_count; ++index) {
        TopoDS_Shape selected;
        const auto copy_result = copy_shape(edge_handles[index].shape, selected);
        if (copy_result != CAD_OK) {
            return copy_result;
        }
        if (selected.IsNull() || selected.ShapeType() != TopAbs_EDGE) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, "selected edge handle is not an edge");
        }

        bool belongs_to_source = false;
        for (const auto& source_edge : source_edges) {
            if (selected.IsSame(source_edge)) {
                belongs_to_source = true;
                break;
            }
        }
        if (!belongs_to_source) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, "selected edge does not belong to shape");
        }

        for (const auto& previous : out_edges) {
            if (selected.IsSame(previous)) {
                return fail(CAD_ERROR_INVALID_ARGUMENT, "selected edge list contains duplicates");
            }
        }
        out_edges.push_back(std::move(selected));
    }
    return CAD_OK;
}

template <typename Builder>
cad_result configure_selected_edge_finish(
    Builder& operation,
    const TopoDS_Shape& source,
    const cad_shape_ref* edge_handles,
    std::uint32_t edge_count,
    double amount,
    const char* operation_name) {
    std::vector<TopoDS_Shape> selected_edges;
    const auto collect_result = collect_selected_edges(
        source, edge_handles, edge_count, selected_edges);
    if (collect_result != CAD_OK) {
        return collect_result;
    }

    for (const auto& selected_edge : selected_edges) {
        operation.Add(amount, TopoDS::Edge(selected_edge));
    }
    operation.Build();
    if (!operation.IsDone() || operation.Shape().IsNull()) {
        return fail(CAD_ERROR_OPERATION_FAILED, operation_name);
    }
    return CAD_OK;
}

template <typename Builder>
cad_result make_edge_finish_shape(
    cad_shape handle,
    double amount,
    cad_shape* out_shape,
    const char* operation_name) {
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
        Builder operation(source);
        const auto configure_result = configure_all_edge_finish(
            operation, source, amount, operation_name);
        if (configure_result != CAD_OK) {
            return configure_result;
        }
        return insert_shape(operation.Shape(), out_shape, operation_names(named, operation));
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown edge finish exception");
    }
}

template <typename Builder>
cad_result make_edge_finish_operation(
    cad_shape handle,
    double amount,
    cad_operation* out_operation,
    const char* operation_name) {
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
        Builder operation(source);
        const auto configure_result = configure_all_edge_finish(
            operation, source, amount, operation_name);
        if (configure_result != CAD_OK) {
            return configure_result;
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
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown edge finish exception");
    }
}

template <typename Builder>
cad_result make_selected_edge_finish_shape(
    cad_shape handle,
    const cad_shape_ref* edge_handles,
    std::uint32_t edge_count,
    double amount,
    cad_shape* out_shape,
    const char* operation_name) {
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
        Builder operation(source);
        const auto configure_result = configure_selected_edge_finish(
            operation,
            source,
            edge_handles,
            edge_count,
            amount,
            operation_name);
        if (configure_result != CAD_OK) {
            return configure_result;
        }
        return insert_shape(operation.Shape(), out_shape, operation_names(named, operation));
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown edge finish exception");
    }
}

template <typename Builder>
cad_result make_selected_edge_finish_operation(
    cad_shape handle,
    const cad_shape_ref* edge_handles,
    std::uint32_t edge_count,
    double amount,
    cad_operation* out_operation,
    const char* operation_name) {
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
        Builder operation(source);
        const auto configure_result = configure_selected_edge_finish(
            operation,
            source,
            edge_handles,
            edge_count,
            amount,
            operation_name);
        if (configure_result != CAD_OK) {
            return configure_result;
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
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown edge finish exception");
    }
}


template <typename Operation>
std::string boolean_warning_summary(const Operation& operation) {
    if (!operation.HasWarnings()) {
        return {};
    }
    std::ostringstream dump;
    operation.DumpWarnings(dump);
    std::istringstream lines(dump.str());
    std::vector<std::string> names;
    for (std::string line; std::getline(lines, line);) {
        if (!line.empty() && std::find(names.begin(), names.end(), line) == names.end()) {
            names.push_back(line);
        }
    }
    std::string summary = " (warnings:";
    for (size_t index = 0; index < names.size(); ++index) {
        summary += (index == 0 ? " " : ", ") + names[index];
    }
    return summary + ")";
}

template <typename Operation>
cad_result evaluate_boolean(
    cad_shape first_handle,
    cad_shape second_handle,
    bool include_history,
    OperationData& out_data,
    bool unnamed = false) {
    naming::NamedShape first_named;
    const auto first_result = copy_named_shape(first_handle, first_named, !unnamed);
    if (first_result != CAD_OK) {
        return first_result;
    }
    naming::NamedShape second_named;
    const auto second_result = copy_named_shape(second_handle, second_named, !unnamed);
    if (second_result != CAD_OK) {
        return second_result;
    }
    const auto& first = first_named.shape;
    const auto& second = second_named.shape;

    try {
        Operation operation;
        NCollection_List<TopoDS_Shape> arguments;
        arguments.Append(first);
        NCollection_List<TopoDS_Shape> tools;
        tools.Append(second);
        operation.SetArguments(arguments);
        operation.SetTools(tools);
        operation.SetNonDestructive(true);
        // Names need the history even when the caller does not (TN-D12); an unnamed result needs neither.
        operation.SetToFillHistory(include_history || !unnamed);
        // OCCT's parallel mode splits the intersection work across cores; the result is the same (measured on the hobber scene's
        // 38 slow fuses: same volume and face count, build time 33 s -> 12 s).
        operation.SetRunParallel(true);
        operation.Build();
        if (!operation.IsDone() || operation.HasErrors()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "OCCT boolean operation failed");
        }
        // OCCT can report success for a result with broken topology, notably
        // when argument surfaces are tangent along a curve. Its warnings do
        // not separate these cases from correct results (the same alerts
        // appear on both), so check the result and report the warnings to
        // help diagnose it. A result can also be valid but wrong; callers that
        // need certainty must check it against an independent measure.
        if (!BRepCheck_Analyzer(operation.Shape()).IsValid()) {
            const auto message = "OCCT boolean produced invalid topology" +
                boolean_warning_summary(operation);
            return fail(CAD_ERROR_OPERATION_FAILED, message.c_str());
        }

        out_data.result = operation.Shape();
        if (unnamed) {
            out_data.result_names = naming::unnamed_marker();
        } else {
            naming::AlgorithmHistory<Operation> naming_history(operation);
            out_data.result_names = naming::propagate({first_named, second_named}, &naming_history, out_data.result);
        }
        if (include_history) {
            const auto history_result = collect_operation_history(operation, first, &second, out_data);
            if (history_result != CAD_OK) {
                return history_result;
            }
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

template <typename Operation>
cad_result make_boolean_shape(
    cad_shape first_handle,
    cad_shape second_handle,
    cad_shape* out_shape) {
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    OperationData data;
    // Two unnamed inputs make an unnamed result: no history, no naming (see ShapeEntry::unnamed).
    const bool unnamed = all_unnamed({first_handle, second_handle});
    const auto result = evaluate_boolean<Operation>(first_handle, second_handle, false, data, unnamed);
    if (result != CAD_OK) {
        return result;
    }
    return insert_shape(std::move(data.result), out_shape, std::move(data.result_names));
}

template <typename Operation>
cad_result make_boolean_operation(
    cad_shape first_handle,
    cad_shape second_handle,
    cad_operation* out_operation) {
    if (out_operation == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    }
    *out_operation = 0;

    OperationData data;
    const auto result = evaluate_boolean<Operation>(first_handle, second_handle, true, data);
    if (result != CAD_OK) {
        return result;
    }
    return insert_operation(std::move(data), out_operation);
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

extern "C" CADKIT_API cad_result cad_shape_fillet(
    cad_shape shape,
    double radius,
    cad_shape* out_shape) {
    clear_error();
    if (!std::isfinite(radius) || radius <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "fillet radius must be finite and positive");
    }
    return make_edge_finish_shape<BRepFilletAPI_MakeFillet>(
        shape, radius, out_shape, "fillet produced no shape");
}

extern "C" CADKIT_API cad_result cad_shape_chamfer(
    cad_shape shape,
    double distance,
    cad_shape* out_shape) {
    clear_error();
    if (!std::isfinite(distance) || distance <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "chamfer distance must be finite and positive");
    }
    return make_edge_finish_shape<BRepFilletAPI_MakeChamfer>(
        shape, distance, out_shape, "chamfer produced no shape");
}

extern "C" CADKIT_API cad_result cad_shape_fillet_edges(
    cad_shape shape,
    const cad_shape_ref* edges,
    std::uint32_t edge_count,
    double radius,
    cad_shape* out_shape) {
    clear_error();
    if (!std::isfinite(radius) || radius <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "fillet radius must be finite and positive");
    }
    return make_selected_edge_finish_shape<BRepFilletAPI_MakeFillet>(
        shape,
        edges,
        edge_count,
        radius,
        out_shape,
        "fillet produced no shape");
}

extern "C" CADKIT_API cad_result cad_shape_chamfer_edges(
    cad_shape shape,
    const cad_shape_ref* edges,
    std::uint32_t edge_count,
    double distance,
    cad_shape* out_shape) {
    clear_error();
    if (!std::isfinite(distance) || distance <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "chamfer distance must be finite and positive");
    }
    return make_selected_edge_finish_shape<BRepFilletAPI_MakeChamfer>(
        shape,
        edges,
        edge_count,
        distance,
        out_shape,
        "chamfer produced no shape");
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

extern "C" CADKIT_API cad_result cad_shape_fillet_operation(
    cad_shape shape,
    double radius,
    cad_operation* out_operation) {
    clear_error();
    if (!std::isfinite(radius) || radius <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "fillet radius must be finite and positive");
    }
    return make_edge_finish_operation<BRepFilletAPI_MakeFillet>(
        shape, radius, out_operation, "fillet produced no shape");
}

extern "C" CADKIT_API cad_result cad_shape_chamfer_operation(
    cad_shape shape,
    double distance,
    cad_operation* out_operation) {
    clear_error();
    if (!std::isfinite(distance) || distance <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "chamfer distance must be finite and positive");
    }
    return make_edge_finish_operation<BRepFilletAPI_MakeChamfer>(
        shape, distance, out_operation, "chamfer produced no shape");
}

extern "C" CADKIT_API cad_result cad_shape_fillet_edges_operation(
    cad_shape shape,
    const cad_shape_ref* edges,
    std::uint32_t edge_count,
    double radius,
    cad_operation* out_operation) {
    clear_error();
    if (!std::isfinite(radius) || radius <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "fillet radius must be finite and positive");
    }
    return make_selected_edge_finish_operation<BRepFilletAPI_MakeFillet>(
        shape,
        edges,
        edge_count,
        radius,
        out_operation,
        "fillet produced no shape");
}

extern "C" CADKIT_API cad_result cad_shape_chamfer_edges_operation(
    cad_shape shape,
    const cad_shape_ref* edges,
    std::uint32_t edge_count,
    double distance,
    cad_operation* out_operation) {
    clear_error();
    if (!std::isfinite(distance) || distance <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "chamfer distance must be finite and positive");
    }
    return make_selected_edge_finish_operation<BRepFilletAPI_MakeChamfer>(
        shape,
        edges,
        edge_count,
        distance,
        out_operation,
        "chamfer produced no shape");
}

extern "C" CADKIT_API cad_result cad_fuse(
    cad_shape first,
    cad_shape second,
    cad_shape* out_shape) {
    clear_error();
    return make_boolean_shape<BRepAlgoAPI_Fuse>(first, second, out_shape);
}

extern "C" CADKIT_API cad_result cad_cut(
    cad_shape first,
    cad_shape second,
    cad_shape* out_shape) {
    clear_error();
    return make_boolean_shape<BRepAlgoAPI_Cut>(first, second, out_shape);
}

extern "C" CADKIT_API cad_result cad_cut_many(
    cad_shape first,
    const cad_shape_ref* tools,
    uint32_t tool_count,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (tools == nullptr || tool_count == 0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "cut needs at least one tool");
    }
    // Unnamed when the base and every tool are (see ShapeEntry::unnamed): no history, no naming.
    bool unnamed = all_unnamed({first});
    for (uint32_t index = 0; index < tool_count && unnamed; ++index) unnamed = all_unnamed({tools[index].shape});
    std::vector<naming::NamedShape> inputs(1 + static_cast<std::size_t>(tool_count));
    const auto base_result = copy_named_shape(first, inputs[0], !unnamed);
    if (base_result != CAD_OK) {
        return base_result;
    }
    for (uint32_t index = 0; index < tool_count; ++index) {
        const auto tool_result = copy_named_shape(tools[index].shape, inputs[1 + index], !unnamed);
        if (tool_result != CAD_OK) {
            return tool_result;
        }
    }
    try {
        BRepAlgoAPI_Cut operation;
        NCollection_List<TopoDS_Shape> arguments;
        arguments.Append(inputs[0].shape);
        NCollection_List<TopoDS_Shape> tool_list;
        for (std::size_t index = 1; index < inputs.size(); ++index) tool_list.Append(inputs[index].shape);
        operation.SetArguments(arguments);
        operation.SetTools(tool_list);
        operation.SetNonDestructive(true);
        operation.SetToFillHistory(!unnamed);
        operation.SetRunParallel(true);
        operation.Build();
        if (!operation.IsDone() || operation.HasErrors()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "OCCT boolean operation failed");
        }
        if (!BRepCheck_Analyzer(operation.Shape()).IsValid()) {
            const auto message = "OCCT boolean produced invalid topology" + boolean_warning_summary(operation);
            return fail(CAD_ERROR_OPERATION_FAILED, message.c_str());
        }
        auto result = operation.Shape();
        if (unnamed) return insert_shape(std::move(result), out_shape, naming::unnamed_marker());
        naming::AlgorithmHistory<BRepAlgoAPI_Cut> history(operation);
        auto names = naming::propagate(inputs, &history, result);
        return insert_shape(std::move(result), out_shape, std::move(names));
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

extern "C" CADKIT_API cad_result cad_fuse_many(
    cad_shape first,
    const cad_shape_ref* tools,
    uint32_t tool_count,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (tools == nullptr || tool_count == 0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "fuse needs at least one other shape");
    }
    // Unnamed when every shape is (see ShapeEntry::unnamed): no history, no naming.
    bool unnamed = all_unnamed({first});
    for (uint32_t index = 0; index < tool_count && unnamed; ++index) unnamed = all_unnamed({tools[index].shape});
    std::vector<naming::NamedShape> inputs(1 + static_cast<std::size_t>(tool_count));
    const auto base_result = copy_named_shape(first, inputs[0], !unnamed);
    if (base_result != CAD_OK) {
        return base_result;
    }
    for (uint32_t index = 0; index < tool_count; ++index) {
        const auto tool_result = copy_named_shape(tools[index].shape, inputs[1 + index], !unnamed);
        if (tool_result != CAD_OK) {
            return tool_result;
        }
    }
    try {
        BRepAlgoAPI_Fuse operation;
        NCollection_List<TopoDS_Shape> arguments;
        arguments.Append(inputs[0].shape);
        NCollection_List<TopoDS_Shape> tool_list;
        for (std::size_t index = 1; index < inputs.size(); ++index) tool_list.Append(inputs[index].shape);
        operation.SetArguments(arguments);
        operation.SetTools(tool_list);
        operation.SetNonDestructive(true);
        operation.SetToFillHistory(!unnamed);
        // Serial: a general fuse holds every argument's interference data at once, and OCCT's parallel mode multiplies that
        // (a 13-solid hob of 18,000 B-spline faces: 18 s and 8.1 GB parallel, 35 s and 5.0 GB serial; the editor's 5-solid
        // hob took the same time either way, 2.1 GB serial against 2.8 GB).
        operation.SetRunParallel(false);
        operation.Build();
        if (!operation.IsDone() || operation.HasErrors()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "OCCT boolean operation failed");
        }
        if (!BRepCheck_Analyzer(operation.Shape()).IsValid()) {
            const auto message = "OCCT boolean produced invalid topology" + boolean_warning_summary(operation);
            return fail(CAD_ERROR_OPERATION_FAILED, message.c_str());
        }
        auto result = operation.Shape();
        if (unnamed) return insert_shape(std::move(result), out_shape, naming::unnamed_marker());
        naming::AlgorithmHistory<BRepAlgoAPI_Fuse> history(operation);
        auto names = naming::propagate(inputs, &history, result);
        return insert_shape(std::move(result), out_shape, std::move(names));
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

extern "C" CADKIT_API cad_result cad_common(
    cad_shape first,
    cad_shape second,
    cad_shape* out_shape) {
    clear_error();
    return make_boolean_shape<BRepAlgoAPI_Common>(first, second, out_shape);
}

extern "C" CADKIT_API cad_result cad_fuse_operation(
    cad_shape first,
    cad_shape second,
    cad_operation* out_operation) {
    clear_error();
    return make_boolean_operation<BRepAlgoAPI_Fuse>(first, second, out_operation);
}

extern "C" CADKIT_API cad_result cad_cut_operation(
    cad_shape first,
    cad_shape second,
    cad_operation* out_operation) {
    clear_error();
    return make_boolean_operation<BRepAlgoAPI_Cut>(first, second, out_operation);
}

extern "C" CADKIT_API cad_result cad_common_operation(
    cad_shape first,
    cad_shape second,
    cad_operation* out_operation) {
    clear_error();
    return make_boolean_operation<BRepAlgoAPI_Common>(first, second, out_operation);
}

extern "C" CADKIT_API cad_result cad_shape_refine_operation(cad_shape handle, cad_operation* output) {
    clear_error();
    if (!output) return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    *output = 0;
    naming::NamedShape source;
    const auto copied = copy_named_shape(handle, source);
    if (copied != CAD_OK) return copied;
    try {
        if (!BRepCheck_Analyzer(source.shape).IsValid())
            return fail(CAD_ERROR_INVALID_ARGUMENT, "refinement requires valid input; it is not shape repair");
        ShapeUpgrade_UnifySameDomain unify(source.shape, true, true, false);
        unify.SetSafeInputMode(true);
        unify.AllowInternalEdges(false);
        unify.Build();
        OperationData data;
        data.result = unify.Shape();
        if (data.result.IsNull() || !BRepCheck_Analyzer(data.result).IsValid())
            return fail(CAD_ERROR_OPERATION_FAILED, "refinement produced invalid topology");
        const auto count_solids = [](const TopoDS_Shape& shape) {
            naming::ShapeIndex solids; TopExp::MapShapes(shape, TopAbs_SOLID, solids);
            return solids.Extent();
        };
        if (count_solids(source.shape) != count_solids(data.result))
            return fail(CAD_ERROR_OPERATION_FAILED, "refinement changed the solid count");
        const auto near = [](double a, double b) {
            return std::isfinite(a) && std::isfinite(b) &&
                std::abs(a-b) <= 1e-6 + 1e-9 * std::max(std::abs(a), std::abs(b));
        };
        Bnd_Box before, after;
        BRepBndLib::AddOptimal(source.shape, before, false, false);
        BRepBndLib::AddOptimal(data.result, after, false, false);
        if (before.IsVoid() != after.IsVoid()) return fail(CAD_ERROR_OPERATION_FAILED, "refinement changed empty bounds");
        if (!before.IsVoid()) {
            double a[6], b[6]; before.Get(a[0],a[1],a[2],a[3],a[4],a[5]); after.Get(b[0],b[1],b[2],b[3],b[4],b[5]);
            for (int i=0;i<6;++i) if (!near(a[i],b[i])) return fail(CAD_ERROR_OPERATION_FAILED, "refinement changed shape bounds");
        }
        GProp_GProps area_before, area_after, volume_before, volume_after;
        BRepGProp::SurfaceProperties(source.shape, area_before, 1e-10); BRepGProp::SurfaceProperties(data.result, area_after, 1e-10);
        BRepGProp::VolumeProperties(source.shape, volume_before, 1e-10); BRepGProp::VolumeProperties(data.result, volume_after, 1e-10);
        if (!near(area_before.Mass(),area_after.Mass()) || !near(volume_before.Mass(),volume_after.Mass()))
            return fail(CAD_ERROR_OPERATION_FAILED, "refinement changed shape area or volume");
        // Adapt BRepTools_History's IsRemoved to the common algorithm-history API.
        struct History {
            Handle(BRepTools_History) history;
            const NCollection_List<TopoDS_Shape>& Generated(const TopoDS_Shape& s) {return history->Generated(s);}
            const NCollection_List<TopoDS_Shape>& Modified(const TopoDS_Shape& s) {return history->Modified(s);}
            bool IsDeleted(const TopoDS_Shape& s) {return history->IsRemoved(s);}
        } history{unify.History()};
        if (history.history.IsNull()) return fail(CAD_ERROR_OPERATION_FAILED, "refinement lost topology history");
        naming::AlgorithmHistory<History> naming_history(history);
        data.result_names = naming::propagate({source}, &naming_history, data.result);
        const auto collected = collect_operation_history(history, source.shape, nullptr, data);
        if (collected != CAD_OK) return collected;
        return insert_operation(std::move(data), output);
    } catch (const Standard_Failure& error) {return fail_occt(CAD_ERROR_OPERATION_FAILED, error);}
      catch (const std::bad_alloc& error) {return fail(CAD_ERROR_OUT_OF_MEMORY, error);}
      catch (const std::exception& error) {return fail(CAD_ERROR_OPERATION_FAILED, error);}
      catch (...) {return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception during refinement");}
}
