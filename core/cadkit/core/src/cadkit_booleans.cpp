#include "cadkit_internal.hpp"
#include "naming_adapters.hpp"

#include <BRepAlgoAPI_Common.hxx>
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepAlgoAPI_Fuse.hxx>
#include <BRepBndLib.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepFilletAPI_MakeChamfer.hxx>
#include <BRepFilletAPI_MakeFillet.hxx>
#include <BRepGProp.hxx>
#include <BRepGProp_Domain.hxx>
#include <BRepGProp_Face.hxx>
#include <BRepGProp_Sinert.hxx>
#include <BRepGProp_Vinert.hxx>
#include <Bnd_Box.hxx>
#include <GProp_GProps.hxx>
#include <NCollection_DataMap.hxx>
#include <NCollection_List.hxx>
#include <ShapeUpgrade_UnifySameDomain.hxx>
#include <Standard_Failure.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Shape.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <gp_Pnt.hxx>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <exception>
#include <new>
#include <sstream>
#include <string>
#include <vector>

using namespace cadkit_internal;

namespace cadkit_internal {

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

} // namespace cadkit_internal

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

namespace {

/** How often a shape uses a face, and how often outwards less inwards: what the face counts for in its area and volume. */
struct FaceUse {
    int count = 0;
    int outward = 0;
};
using FaceUses = NCollection_DataMap<TopoDS_Shape, FaceUse, TopTools_ShapeMapHasher>;

FaceUses face_uses(const TopoDS_Shape& shape) {
    FaceUses uses;
    for (TopExp_Explorer faces(shape, TopAbs_FACE); faces.More(); faces.Next()) {
        const auto& face = faces.Current();
        if (!uses.IsBound(face)) uses.Bind(face, {});
        auto& use = uses.ChangeFind(face);
        ++use.count;
        if (face.Orientation() == TopAbs_FORWARD) ++use.outward;
        if (face.Orientation() == TopAbs_REVERSED) --use.outward;
    }
    return uses;
}

struct FaceMeasure {
    double area = 0.0;
    double volume = 0.0;
};

/** The area of the faces `others` does not use alike, and the volume between them and `reference`. */
FaceMeasure measure_other_faces(const FaceUses& uses, const FaceUses& others, const gp_Pnt& reference) {
    constexpr double precision = 1e-10;
    FaceMeasure result;
    for (FaceUses::Iterator entry(uses); entry.More(); entry.Next()) {
        const auto& use = entry.Value();
        const auto* other = others.Seek(entry.Key());
        if (other && other->count == use.count && other->outward == use.outward) continue;
        const auto face = TopoDS::Face(entry.Key().Oriented(TopAbs_FORWARD));
        BRepGProp_Face surface(face);
        BRepGProp_Domain boundary(face);
        BRepGProp_Sinert area;
        area.SetLocation(reference);
        area.Perform(surface, boundary, precision);
        BRepGProp_Vinert volume;
        volume.SetLocation(reference);
        volume.Perform(surface, boundary, precision);
        result.area += use.count * area.Mass();
        result.volume += use.outward * volume.Mass();
    }
    return result;
}

} // namespace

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
        // Area and volume differ by what the faces found on only one side contribute, so only those are integrated to the
        // checks' precision. The coarse whole only scales the tolerance.
        GProp_GProps area_scale, volume_scale;
        BRepGProp::SurfaceProperties(source.shape, area_scale);
        BRepGProp::VolumeProperties(source.shape, volume_scale);
        const auto unchanged = [](double a, double b, double scale) {
            return std::isfinite(a) && std::isfinite(b) && std::isfinite(scale) &&
                std::abs(a-b) <= 1e-6 + 1e-9 * std::abs(scale);
        };
        const gp_Pnt reference = before.IsVoid() ? gp_Pnt() :
            gp_Pnt((before.CornerMin().XYZ() + before.CornerMax().XYZ()) / 2);
        const auto uses_before = face_uses(source.shape), uses_after = face_uses(data.result);
        const auto part_before = measure_other_faces(uses_before, uses_after, reference);
        const auto part_after = measure_other_faces(uses_after, uses_before, reference);
        if (!unchanged(part_before.area, part_after.area, area_scale.Mass()) ||
            !unchanged(part_before.volume, part_after.volume, volume_scale.Mass()))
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
