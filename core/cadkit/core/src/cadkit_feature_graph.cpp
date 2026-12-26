#include "feature_graph_executor.hpp"

#include "cadkit_internal.hpp"
#include "naming_adapters.hpp"

#include <BRepAlgoAPI_Common.hxx>
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepAlgoAPI_Fuse.hxx>
#include <BRepBndLib.hxx>
#include <BRepBuilderAPI_Transform.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepFilletAPI_MakeChamfer.hxx>
#include <BRepFilletAPI_MakeFillet.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRepPrimAPI_MakeCylinder.hxx>
#include <BRepPrimAPI_MakeSphere.hxx>
#include <BRep_Builder.hxx>
#include <Bnd_Box.hxx>
#include <NCollection_List.hxx>
#include <Standard_Failure.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Compound.hxx>
#include <gp_Dir.hxx>
#include <gp_Pnt.hxx>
#include <gp_Trsf.hxx>
#include <gp_Vec.hxx>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <exception>
#include <limits>
#include <mutex>
#include <new>
#include <optional>
#include <sstream>
#include <string>
#include <vector>

using namespace cadkit_internal;

namespace {

struct FeatureBatchEntry {
    std::uint16_t generation = 1;
    std::optional<cadkit::FeatureGraphOutput> batch;
};

struct FeatureBatchTable {
    std::mutex mutex;
    std::vector<FeatureBatchEntry> entries;
    std::vector<std::uint16_t> free_slots;
};

FeatureBatchTable& feature_batch_table() {
    static auto* const instance = new FeatureBatchTable();
    return *instance;
}

std::mutex& g_feature_batches_mutex = feature_batch_table().mutex;
std::vector<FeatureBatchEntry>& g_feature_batches = feature_batch_table().entries;
std::vector<std::uint16_t>& g_free_feature_batch_slots = feature_batch_table().free_slots;

FeatureBatchEntry* lookup_feature_batch_locked(cad_feature_batch handle) {
    std::uint16_t slot = 0;
    std::uint16_t generation = 0;
    if (!decode_handle(handle, HandleKind::FeatureBatch, slot, generation)) {
        return nullptr;
    }
    const auto index = static_cast<std::size_t>(slot - 1);
    if (index >= g_feature_batches.size()) {
        return nullptr;
    }
    auto& entry = g_feature_batches[index];
    if (entry.generation != generation || !entry.batch.has_value()) {
        return nullptr;
    }
    return &entry;
}

cad_result insert_feature_batch(cadkit::FeatureGraphOutput output, cad_feature_batch* out_batch) {
    if (out_batch == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_batch must not be null");
    }
    std::lock_guard lock(g_feature_batches_mutex);
    try {
        std::uint16_t slot = 0;
        if (!g_free_feature_batch_slots.empty()) {
            slot = g_free_feature_batch_slots.back();
            g_free_feature_batch_slots.pop_back();
            auto& entry = g_feature_batches[slot - 1];
            entry.batch.emplace(std::move(output));
            *out_batch = encode_handle(HandleKind::FeatureBatch, slot, entry.generation);
            return CAD_OK;
        }
        if (g_feature_batches.size() >= kSlotMask) {
            return fail(CAD_ERROR_OUT_OF_MEMORY, "feature batch handle table is full");
        }
        g_feature_batches.emplace_back();
        auto& entry = g_feature_batches.back();
        entry.batch.emplace(std::move(output));
        slot = static_cast<std::uint16_t>(g_feature_batches.size());
        *out_batch = encode_handle(HandleKind::FeatureBatch, slot, entry.generation);
        return CAD_OK;
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

bool vec3_finite(const cad_vec3& v) {
    return std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z);
}

double vec3_len_sq(const cad_vec3& v) {
    return v.x * v.x + v.y * v.y + v.z * v.z;
}

const char* opcode_label(std::uint32_t opcode) {
    switch (opcode) {
    case CAD_FEATURE_OP_BOX: return "box";
    case CAD_FEATURE_OP_CYLINDER: return "cylinder";
    case CAD_FEATURE_OP_HOLE: return "hole";
    case CAD_FEATURE_OP_FUSE: return "fuse";
    case CAD_FEATURE_OP_CUT: return "cut";
    case CAD_FEATURE_OP_COMMON: return "common";
    case CAD_FEATURE_OP_TRANSLATE: return "translate";
    case CAD_FEATURE_OP_TRANSFORM: return "transform";
    case CAD_FEATURE_OP_SPHERE: return "sphere";
    case CAD_FEATURE_OP_FILLET_ALL: return "fillet_all";
    case CAD_FEATURE_OP_CHAMFER_ALL: return "chamfer_all";
    default: return "unknown";
    }
}

std::string op_prefix(std::uint32_t index, std::uint32_t opcode) {
    return "feature graph op " + std::to_string(index) + " (" + opcode_label(opcode) + "): ";
}

std::vector<std::string> split_tags(const char* tags) {
    std::vector<std::string> out;
    if (tags == nullptr || tags[0] == '\0') return out;
    std::string current;
    for (const char* p = tags; *p != '\0'; ++p) {
        if (*p == '\n') {
            out.push_back(std::move(current));
            current.clear();
        } else if (*p != '\r') {
            current.push_back(*p);
        }
    }
    out.push_back(std::move(current));
    return out;
}

naming::NamedShape apply_rigid_trsf(const naming::NamedShape& input, const gp_Trsf& trsf, bool unnamed) {
    BRepBuilderAPI_Transform op(input.shape, trsf, false);
    TopoDS_Shape moved = op.Shape();
    naming::NamedShape out;
    out.shape = std::move(moved);
    out.unnamed = unnamed;
    out.names = unnamed ? naming::unnamed_marker() : naming::carry_rigid(input, out.shape);
    return out;
}

naming::NamedShape build_cylinder_solid(
    const cad_vec3& origin,
    const cad_vec3& axis,
    double from_val,
    double to_val,
    double radius,
    bool unnamed) {
    const double length = to_val - from_val;
    BRepPrimAPI_MakeCylinder builder(radius, length);
    TopoDS_Shape raw = builder.Shape();

    naming::NamedShape base;
    base.shape = raw;
    base.unnamed = unnamed;
    if (unnamed) {
        base.names = naming::unnamed_marker();
    } else {
        auto& faces = builder.Cylinder();
        base.names = naming::role_names(raw, {
            {faces.LateralFace(), "cyl.side"},
            {faces.TopFace(), "cyl.top"},
            {faces.BottomFace(), "cyl.bottom"}
        });
    }

    const gp_Dir dz(axis.x, axis.y, axis.z);
    const gp_Vec helper = (std::abs(dz.Z()) < 0.9) ? gp_Vec(0.0, 0.0, 1.0) : gp_Vec(1.0, 0.0, 0.0);
    const gp_Vec dz_vec(dz.X(), dz.Y(), dz.Z());
    const gp_Vec proj = helper - dz_vec * helper.Dot(dz_vec);
    const gp_Dir dx(proj);
    const gp_Dir dy = dz.Crossed(dx);
    const gp_Pnt start(
        origin.x + dz.X() * from_val,
        origin.y + dz.Y() * from_val,
        origin.z + dz.Z() * from_val);

    gp_Trsf trsf;
    trsf.SetValues(
        dx.X(), dy.X(), dz.X(), start.X(),
        dx.Y(), dy.Y(), dz.Y(), start.Y(),
        dx.Z(), dy.Z(), dz.Z(), start.Z());
    return apply_rigid_trsf(base, trsf, unnamed);
}

template <typename Operation>
cadkit::FeatureGraphStatus run_boolean_op(
    std::uint32_t op_index,
    std::uint32_t opcode,
    const naming::NamedShape& first,
    const naming::NamedShape& second,
    bool unnamed,
    naming::NamedShape& out_result) {
    Operation operation;
    NCollection_List<TopoDS_Shape> arguments;
    arguments.Append(first.shape);
    NCollection_List<TopoDS_Shape> tools;
    tools.Append(second.shape);
    operation.SetArguments(arguments);
    operation.SetTools(tools);
    operation.SetNonDestructive(true);
    operation.SetToFillHistory(!unnamed);
    operation.SetRunParallel(true);
    operation.Build();

    if (!operation.IsDone() || operation.HasErrors()) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, opcode) + "OCCT boolean operation failed");
    }
    const TopoDS_Shape shape = operation.Shape();
    if (shape.IsNull() || !BRepCheck_Analyzer(shape).IsValid()) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, opcode) + "OCCT boolean produced invalid topology");
    }

    out_result.shape = shape;
    out_result.unnamed = unnamed;
    if (unnamed) {
        out_result.names = naming::unnamed_marker();
    } else {
        naming::AlgorithmHistory<Operation> history(operation);
        out_result.names = naming::propagate({first, second}, &history, out_result.shape);
    }
    return cadkit::FeatureGraphStatus::success();
}

template <typename Builder>
cadkit::FeatureGraphStatus run_edge_finish_op(
    std::uint32_t op_index,
    std::uint32_t opcode,
    const naming::NamedShape& source,
    double amount,
    bool unnamed,
    naming::NamedShape& out_result) {
    Builder operation(source.shape);
    bool has_edge = false;
    for (TopExp_Explorer explorer(source.shape, TopAbs_EDGE); explorer.More(); explorer.Next()) {
        operation.Add(amount, TopoDS::Edge(explorer.Current()));
        has_edge = true;
    }
    if (!has_edge) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            op_prefix(op_index, opcode) + "edge finish requires at least one edge");
    }
    operation.Build();
    if (!operation.IsDone() || operation.Shape().IsNull() || !BRepCheck_Analyzer(operation.Shape()).IsValid()) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, opcode) + "edge finish produced invalid topology");
    }
    out_result.shape = operation.Shape();
    out_result.unnamed = unnamed;
    out_result.names = unnamed ? naming::unnamed_marker() : operation_names(source, operation);
    return cadkit::FeatureGraphStatus::success();
}

void maybe_stamp(
    naming::NamedShape& entry,
    const std::string& tag,
    const std::vector<naming::NamedShape>& inputs,
    bool unnamed) {
    if (unnamed || tag.empty() || !entry.names) return;
    entry.names = naming::stamp(entry.shape, *entry.names, tag, inputs);
}

bool has_any_solid(const TopoDS_Shape& shape) {
    if (shape.IsNull()) return false;
    TopExp_Explorer solids(shape, TopAbs_SOLID);
    return solids.More();
}

bool compute_bounds(const TopoDS_Shape& shape, cad_bounds& out_bounds) {
    Bnd_Box box;
    BRepBndLib::AddOptimal(shape, box, true, false);
    if (box.IsVoid()) return false;
    box.Get(
        out_bounds.min.x, out_bounds.min.y, out_bounds.min.z,
        out_bounds.max.x, out_bounds.max.y, out_bounds.max.z);
    return true;
}

} // namespace

namespace cadkit {

FeatureGraphStatus validate_feature_graph_request(const FeatureGraphRequest& request) {
    if (request.ops == nullptr || request.op_count == 0) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            "feature graph requires at least one operation");
    }
    if (request.output_op_index < -1 ||
        (request.output_op_index >= 0 &&
         static_cast<std::uint32_t>(request.output_op_index) >= request.op_count)) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            "feature graph output_op_index " + std::to_string(request.output_op_index) +
                " out of range for op_count " + std::to_string(request.op_count));
    }
    for (std::size_t i = 0; i < request.export_indices.size(); ++i) {
        if (request.export_indices[i] >= request.op_count) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                "feature graph export index " + std::to_string(request.export_indices[i]) +
                    " out of range for op_count " + std::to_string(request.op_count));
        }
    }

    auto require_input = [&](std::uint32_t i, std::uint32_t opcode, std::int32_t idx, const char* role)
        -> FeatureGraphStatus {
        if (idx < 0 || static_cast<std::uint32_t>(idx) >= i) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(i, opcode) + role + " index " + std::to_string(idx) + " out of range");
        }
        return FeatureGraphStatus::success();
    };

    for (std::uint32_t i = 0; i < request.op_count; ++i) {
        const auto& op = request.ops[i];
        switch (op.opcode) {
        case CAD_FEATURE_OP_BOX:
            if (!vec3_finite(op.a) || !vec3_finite(op.b) ||
                op.b.x <= 0.0 || op.b.y <= 0.0 || op.b.z <= 0.0) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "box requires finite origin and positive dimensions");
            }
            break;

        case CAD_FEATURE_OP_CYLINDER: {
            const double axis_len_sq = vec3_len_sq(op.b);
            if (!vec3_finite(op.a) || !vec3_finite(op.b) ||
                !std::isfinite(axis_len_sq) || axis_len_sq <= 1e-24) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "cylinder requires finite origin and nonzero axis");
            }
            const double span = op.p1 - op.p0;
            if (!std::isfinite(op.p0) || !std::isfinite(op.p1) || !std::isfinite(op.p2) ||
                !std::isfinite(span) || op.p2 <= 0.0 || span <= 0.0) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "cylinder requires positive radius and finite to > from");
            }
            break;
        }

        case CAD_FEATURE_OP_HOLE: {
            auto st = require_input(i, op.opcode, op.target, "target");
            if (!st.ok()) return st;
            const double axis_len_sq = vec3_len_sq(op.b);
            if (!vec3_finite(op.a) || !vec3_finite(op.b) ||
                !std::isfinite(axis_len_sq) || axis_len_sq <= 1e-24) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "hole requires finite origin and nonzero axis");
            }
            const double span = op.p1 - op.p0;
            if (!std::isfinite(op.p0) || !std::isfinite(op.p1) || !std::isfinite(op.p2) ||
                !std::isfinite(span) || op.p2 <= 0.0 || span <= 0.0) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "hole requires positive radius and finite to > from");
            }
            break;
        }

        case CAD_FEATURE_OP_FUSE:
        case CAD_FEATURE_OP_CUT:
        case CAD_FEATURE_OP_COMMON: {
            auto st = require_input(i, op.opcode, op.target, "target");
            if (!st.ok()) return st;
            st = require_input(i, op.opcode, op.tool, "tool");
            if (!st.ok()) return st;
            break;
        }

        case CAD_FEATURE_OP_TRANSLATE: {
            auto st = require_input(i, op.opcode, op.target, "target");
            if (!st.ok()) return st;
            if (!vec3_finite(op.a)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "translation vector must be finite");
            }
            break;
        }

        case CAD_FEATURE_OP_TRANSFORM: {
            auto st = require_input(i, op.opcode, op.target, "target");
            if (!st.ok()) return st;
            const double len_sq_b = vec3_len_sq(op.b);
            const double len_sq_c = vec3_len_sq(op.c);
            if (!vec3_finite(op.a) || !vec3_finite(op.b) || !vec3_finite(op.c) ||
                !std::isfinite(len_sq_b) || len_sq_b <= 1e-24 ||
                !std::isfinite(len_sq_c) || len_sq_c <= 1e-24) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "transform requires finite origin and nonzero x/z axes");
            }
            const double len_b = std::sqrt(len_sq_b);
            const double len_c = std::sqrt(len_sq_c);
            const double denom = len_b * len_c;
            const double dot = (op.b.x * op.c.x + op.b.y * op.c.y + op.b.z * op.c.z) / denom;
            if (!std::isfinite(dot) || std::abs(dot) >= 1e-6) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "transform x and z axes must be perpendicular");
            }
            break;
        }

        case CAD_FEATURE_OP_SPHERE:
            if (!vec3_finite(op.a) || !std::isfinite(op.p0) || op.p0 <= 0.0) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "sphere requires finite center and positive radius");
            }
            break;

        case CAD_FEATURE_OP_FILLET_ALL:
        case CAD_FEATURE_OP_CHAMFER_ALL: {
            auto st = require_input(i, op.opcode, op.target, "target");
            if (!st.ok()) return st;
            if (!std::isfinite(op.p0) || op.p0 <= 0.0) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "edge finish amount must be finite and positive");
            }
            break;
        }

        default:
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(i, op.opcode) + "unsupported opcode " + std::to_string(op.opcode));
        }
    }
    return FeatureGraphStatus::success();
}

FeatureGraphStatus OcctFeatureGraphExecutor::execute(
    const FeatureGraphRequest& request,
    FeatureGraphOutput& out) const {
    const auto validation = validate_feature_graph_request(request);
    if (!validation.ok()) {
        return validation;
    }

    const bool unnamed = (request.flags & CAD_FEATURE_GRAPH_FLAG_UNNAMED) != 0;

    try {
        // Every intermediate TopoDS_Shape lives solely in this local RAII vector.
        std::vector<naming::NamedShape> results(request.op_count);
        std::vector<bool> consumed(request.op_count, false);

        for (std::uint32_t i = 0; i < request.op_count; ++i) {
            const auto& op = request.ops[i];
            const std::string tag = (i < request.feature_tags.size()) ? request.feature_tags[i] : std::string();
            naming::NamedShape produced;

            switch (op.opcode) {
            case CAD_FEATURE_OP_BOX: {
                TopoDS_Shape raw = BRepPrimAPI_MakeBox(op.b.x, op.b.y, op.b.z).Shape();
                naming::NamedShape base;
                base.shape = raw;
                base.unnamed = unnamed;
                base.names = unnamed ? naming::unnamed_marker() : naming::box_names(raw);
                if (op.a.x != 0.0 || op.a.y != 0.0 || op.a.z != 0.0) {
                    gp_Trsf trsf;
                    trsf.SetTranslation(gp_Vec(op.a.x, op.a.y, op.a.z));
                    produced = apply_rigid_trsf(base, trsf, unnamed);
                } else {
                    produced = std::move(base);
                }
                maybe_stamp(produced, tag, {}, unnamed);
                break;
            }

            case CAD_FEATURE_OP_CYLINDER: {
                produced = build_cylinder_solid(op.a, op.b, op.p0, op.p1, op.p2, unnamed);
                maybe_stamp(produced, tag, {}, unnamed);
                break;
            }

            case CAD_FEATURE_OP_SPHERE: {
                BRepPrimAPI_MakeSphere builder(op.p0);
                TopoDS_Shape raw = builder.Shape();
                naming::NamedShape base;
                base.shape = raw;
                base.unnamed = unnamed;
                base.names = unnamed
                    ? naming::unnamed_marker()
                    : naming::role_names(raw, {{builder.Sphere().LateralFace(), "sphere"}});
                if (op.a.x != 0.0 || op.a.y != 0.0 || op.a.z != 0.0) {
                    gp_Trsf trsf;
                    trsf.SetTranslation(gp_Vec(op.a.x, op.a.y, op.a.z));
                    produced = apply_rigid_trsf(base, trsf, unnamed);
                } else {
                    produced = std::move(base);
                }
                maybe_stamp(produced, tag, {}, unnamed);
                break;
            }

            case CAD_FEATURE_OP_HOLE: {
                const auto target_idx = static_cast<std::size_t>(op.target);
                naming::NamedShape tool = build_cylinder_solid(op.a, op.b, op.p0, op.p1, op.p2, unnamed);
                auto st = run_boolean_op<BRepAlgoAPI_Cut>(
                    i, op.opcode, results[target_idx], tool, unnamed, produced);
                if (!st.ok()) return st;
                consumed[target_idx] = true;
                maybe_stamp(produced, tag, {results[target_idx]}, unnamed);
                break;
            }

            case CAD_FEATURE_OP_FUSE: {
                const auto first_idx = static_cast<std::size_t>(op.target);
                const auto second_idx = static_cast<std::size_t>(op.tool);
                auto st = run_boolean_op<BRepAlgoAPI_Fuse>(
                    i, op.opcode, results[first_idx], results[second_idx], unnamed, produced);
                if (!st.ok()) return st;
                consumed[first_idx] = true;
                consumed[second_idx] = true;
                maybe_stamp(produced, tag, {results[first_idx], results[second_idx]}, unnamed);
                break;
            }

            case CAD_FEATURE_OP_CUT: {
                const auto first_idx = static_cast<std::size_t>(op.target);
                const auto second_idx = static_cast<std::size_t>(op.tool);
                auto st = run_boolean_op<BRepAlgoAPI_Cut>(
                    i, op.opcode, results[first_idx], results[second_idx], unnamed, produced);
                if (!st.ok()) return st;
                consumed[first_idx] = true;
                consumed[second_idx] = true;
                maybe_stamp(produced, tag, {results[first_idx], results[second_idx]}, unnamed);
                break;
            }

            case CAD_FEATURE_OP_COMMON: {
                const auto first_idx = static_cast<std::size_t>(op.target);
                const auto second_idx = static_cast<std::size_t>(op.tool);
                auto st = run_boolean_op<BRepAlgoAPI_Common>(
                    i, op.opcode, results[first_idx], results[second_idx], unnamed, produced);
                if (!st.ok()) return st;
                consumed[first_idx] = true;
                consumed[second_idx] = true;
                maybe_stamp(produced, tag, {results[first_idx], results[second_idx]}, unnamed);
                break;
            }

            case CAD_FEATURE_OP_TRANSLATE: {
                const auto target_idx = static_cast<std::size_t>(op.target);
                gp_Trsf trsf;
                trsf.SetTranslation(gp_Vec(op.a.x, op.a.y, op.a.z));
                produced = apply_rigid_trsf(results[target_idx], trsf, unnamed);
                consumed[target_idx] = true;
                maybe_stamp(produced, tag, {results[target_idx]}, unnamed);
                break;
            }

            case CAD_FEATURE_OP_TRANSFORM: {
                const auto target_idx = static_cast<std::size_t>(op.target);
                const gp_Dir raw_dx(op.b.x, op.b.y, op.b.z);
                const gp_Dir dz(op.c.x, op.c.y, op.c.z);
                const gp_Dir dy = dz.Crossed(raw_dx);
                const gp_Dir dx = dy.Crossed(dz);
                gp_Trsf trsf;
                trsf.SetValues(
                    dx.X(), dy.X(), dz.X(), op.a.x,
                    dx.Y(), dy.Y(), dz.Y(), op.a.y,
                    dx.Z(), dy.Z(), dz.Z(), op.a.z);
                produced = apply_rigid_trsf(results[target_idx], trsf, unnamed);
                consumed[target_idx] = true;
                maybe_stamp(produced, tag, {results[target_idx]}, unnamed);
                break;
            }

            case CAD_FEATURE_OP_FILLET_ALL: {
                const auto target_idx = static_cast<std::size_t>(op.target);
                auto st = run_edge_finish_op<BRepFilletAPI_MakeFillet>(
                    i, op.opcode, results[target_idx], op.p0, unnamed, produced);
                if (!st.ok()) return st;
                consumed[target_idx] = true;
                maybe_stamp(produced, tag, {results[target_idx]}, unnamed);
                break;
            }

            case CAD_FEATURE_OP_CHAMFER_ALL: {
                const auto target_idx = static_cast<std::size_t>(op.target);
                auto st = run_edge_finish_op<BRepFilletAPI_MakeChamfer>(
                    i, op.opcode, results[target_idx], op.p0, unnamed, produced);
                if (!st.ok()) return st;
                consumed[target_idx] = true;
                maybe_stamp(produced, tag, {results[target_idx]}, unnamed);
                break;
            }

            default:
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "unsupported opcode");
            }

            results[i] = std::move(produced);
        }

        // Select final output shape.
        if (request.output_op_index >= 0) {
            const auto out_idx = static_cast<std::size_t>(request.output_op_index);
            out.shape = results[out_idx].shape;
            out.names = results[out_idx].names;
        } else {
            std::vector<std::size_t> unconsumed;
            unconsumed.reserve(request.op_count);
            for (std::size_t i = 0; i < request.op_count; ++i) {
                if (!consumed[i]) unconsumed.push_back(i);
            }
            if (unconsumed.size() == 1) {
                out.shape = results[unconsumed[0]].shape;
                out.names = results[unconsumed[0]].names;
            } else if (unconsumed.size() > 1) {
                BRep_Builder builder;
                TopoDS_Compound compound;
                builder.MakeCompound(compound);
                std::vector<naming::NamedShape> members;
                members.reserve(unconsumed.size());
                for (std::size_t idx : unconsumed) {
                    builder.Add(compound, results[idx].shape);
                    if (!unnamed) members.push_back(results[idx]);
                }
                out.shape = compound;
                out.names = unnamed ? naming::unnamed_marker() : naming::propagate(members, nullptr, compound);
            } else {
                out.shape = results.back().shape;
                out.names = results.back().names;
            }
        }

        if (out.shape.IsNull() || !has_any_solid(out.shape)) {
            return FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                "feature graph produced an empty solid");
        }
        if (!BRepCheck_Analyzer(out.shape).IsValid()) {
            return FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                "feature graph produced invalid topology");
        }

        out.has_bounds = compute_bounds(out.shape, out.bounds);
        if (!out.has_bounds) {
            return FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                "feature graph produced a shape with void bounds");
        }

        out.exported.clear();
        out.exported.reserve(request.export_indices.size());
        for (std::uint32_t idx : request.export_indices) {
            out.exported.push_back(results[idx]);
        }

        return FeatureGraphStatus::success();
    } catch (const Standard_Failure& error) {
        std::string msg = error.what();
        if (msg.empty()) msg = "OCCT exception during feature graph execution";
        return FeatureGraphStatus::error(CAD_ERROR_OPERATION_FAILED, std::move(msg));
    } catch (const std::bad_alloc& error) {
        return FeatureGraphStatus::error(CAD_ERROR_OUT_OF_MEMORY, error.what());
    } catch (const std::exception& error) {
        return FeatureGraphStatus::error(CAD_ERROR_OPERATION_FAILED, error.what());
    } catch (...) {
        return FeatureGraphStatus::error(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

} // namespace cadkit

extern "C" CADKIT_API cad_result cad_feature_graph_execute(
    const cad_feature_op* ops,
    uint32_t op_count,
    const char* feature_tags,
    int32_t output_op_index,
    uint32_t flags,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    cadkit::FeatureGraphOutput output;
    try {
        cadkit::FeatureGraphRequest request;
        request.ops = ops;
        request.op_count = op_count;
        request.feature_tags = split_tags(feature_tags);
        request.output_op_index = output_op_index;
        request.flags = flags;

        const cadkit::OcctFeatureGraphExecutor executor;
        const auto status = executor.execute(request, output);
        if (!status.ok()) {
            return fail(status.code, status.message.c_str());
        }
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }

    return insert_shape(
        std::move(output.shape),
        out_shape,
        std::move(output.names),
        true,
        output.has_bounds ? &output.bounds : nullptr);
}

extern "C" CADKIT_API cad_result cad_feature_graph_execute_batch(
    const cad_feature_op* ops,
    uint32_t op_count,
    const char* feature_tags,
    int32_t output_op_index,
    uint32_t flags,
    const uint32_t* export_indices,
    uint32_t export_count,
    cad_feature_batch* out_batch) {
    clear_error();
    if (out_batch == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_batch must not be null");
    }
    *out_batch = 0;
    if (export_count > 0 && export_indices == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "export_indices must not be null when export_count > 0");
    }

    cadkit::FeatureGraphOutput output;
    try {
        cadkit::FeatureGraphRequest request;
        request.ops = ops;
        request.op_count = op_count;
        request.feature_tags = split_tags(feature_tags);
        request.output_op_index = output_op_index;
        request.flags = flags;
        if (export_count > 0) {
            request.export_indices.assign(export_indices, export_indices + export_count);
        }

        const cadkit::OcctFeatureGraphExecutor executor;
        const auto status = executor.execute(request, output);
        if (!status.ok()) {
            return fail(status.code, status.message.c_str());
        }
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }

    return insert_feature_batch(std::move(output), out_batch);
}

extern "C" CADKIT_API cad_result cad_feature_batch_result_shape(
    cad_feature_batch batch,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    TopoDS_Shape shape;
    naming::ElementMapPtr names;
    cad_bounds bounds = {{0.0, 0.0, 0.0}, {0.0, 0.0, 0.0}};
    bool has_bounds = false;
    {
        std::lock_guard lock(g_feature_batches_mutex);
        auto* entry = lookup_feature_batch_locked(batch);
        if (entry == nullptr) {
            return fail(CAD_ERROR_INVALID_HANDLE, "feature batch handle is invalid or stale");
        }
        shape = entry->batch->shape;
        names = entry->batch->names;
        bounds = entry->batch->bounds;
        has_bounds = entry->batch->has_bounds;
    }

    return insert_shape(
        std::move(shape),
        out_shape,
        std::move(names),
        true,
        has_bounds ? &bounds : nullptr);
}

extern "C" CADKIT_API cad_result cad_feature_batch_bounds(
    cad_feature_batch batch,
    cad_bounds* out_bounds) {
    clear_error();
    if (out_bounds == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_bounds must not be null");
    }
    *out_bounds = {{0.0, 0.0, 0.0}, {0.0, 0.0, 0.0}};

    std::lock_guard lock(g_feature_batches_mutex);
    auto* entry = lookup_feature_batch_locked(batch);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "feature batch handle is invalid or stale");
    }
    if (!entry->batch->has_bounds) {
        return fail(CAD_ERROR_OPERATION_FAILED, "feature batch has no bounds");
    }
    *out_bounds = entry->batch->bounds;
    return CAD_OK;
}

extern "C" CADKIT_API cad_result cad_feature_batch_export_count(
    cad_feature_batch batch,
    uint32_t* out_count) {
    clear_error();
    if (out_count == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_count must not be null");
    }
    *out_count = 0;

    std::lock_guard lock(g_feature_batches_mutex);
    auto* entry = lookup_feature_batch_locked(batch);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "feature batch handle is invalid or stale");
    }
    if (entry->batch->exported.size() > std::numeric_limits<std::uint32_t>::max()) {
        return fail(CAD_ERROR_OPERATION_FAILED, "export count exceeds 32-bit range");
    }
    *out_count = static_cast<std::uint32_t>(entry->batch->exported.size());
    return CAD_OK;
}

extern "C" CADKIT_API cad_result cad_feature_batch_export_shape_at(
    cad_feature_batch batch,
    uint32_t index,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    TopoDS_Shape shape;
    naming::ElementMapPtr names;
    {
        std::lock_guard lock(g_feature_batches_mutex);
        auto* entry = lookup_feature_batch_locked(batch);
        if (entry == nullptr) {
            return fail(CAD_ERROR_INVALID_HANDLE, "feature batch handle is invalid or stale");
        }
        if (index >= entry->batch->exported.size()) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, "feature batch export index out of range");
        }
        shape = entry->batch->exported[index].shape;
        names = entry->batch->exported[index].names;
    }

    return insert_shape(std::move(shape), out_shape, std::move(names), true);
}

extern "C" CADKIT_API void cad_feature_batch_destroy(cad_feature_batch batch) {
    clear_error();
    std::lock_guard lock(g_feature_batches_mutex);
    auto* entry = lookup_feature_batch_locked(batch);
    if (entry == nullptr) {
        return;
    }
    const auto slot = static_cast<std::uint16_t>(batch & kSlotMask);
    entry->batch.reset();
    if (advance_generation(entry->generation)) {
        try {
            g_free_feature_batch_slots.push_back(slot);
        } catch (...) {
            // Retire slot rather than letting an exception cross the C ABI boundary.
        }
    }
}
