#include "feature_graph_executor.hpp"

#include "cadkit_feature_graph_ops.hpp"
#include "cadkit_internal.hpp"

#include <BRepCheck_Analyzer.hxx>
#include <BRep_Builder.hxx>
#include <Standard_Failure.hxx>
#include <TopoDS_Compound.hxx>

#include <cstdint>
#include <exception>
#include <limits>
#include <mutex>
#include <new>
#include <optional>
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

static_assert(sizeof(cad_feature_op) == 128, "cad_feature_op must remain fixed 128-byte zero-padding POD");
static_assert(sizeof(cad_feature_profile_loop) == 16, "cad_feature_profile_loop must remain fixed 16-byte zero-padding POD");

bool unpack_profile_loops(
    const cad_feature_profile_loop* profile_loops,
    uint32_t profile_loop_count,
    uint32_t profile_xy_count,
    std::vector<std::uint32_t>& out_counts,
    std::vector<double>& out_z,
    const char*& err_msg) {
    if (profile_loop_count == 0u) return true;
    if (profile_loops == nullptr) {
        err_msg = "profile_loops must not be null when profile_loop_count > 0";
        return false;
    }
    const std::uint64_t avail_verts = static_cast<std::uint64_t>(profile_xy_count) / 2u;
    if (static_cast<std::uint64_t>(profile_loop_count) > avail_verts / 2u) {
        err_msg = "profile_xy buffer too small for profile_loop_count";
        return false;
    }
    out_counts.reserve(profile_loop_count);
    out_z.reserve(profile_loop_count);
    for (uint32_t k = 0; k < profile_loop_count; ++k) {
        out_counts.push_back(profile_loops[k].vertex_count);
        out_z.push_back(profile_loops[k].station_z);
    }
    return true;
}

// One line per op: its tag, then optionally, after tabs, what it names or picks (FeatureGraphRequest::tag_fields).
void read_tags(const char* tags, cadkit::FeatureGraphRequest& request) {
    if (tags == nullptr || tags[0] == '\0') return;
    std::vector<std::string> fields(1);
    auto finish = [&]() {
        request.feature_tags.push_back(std::move(fields[0]));
        fields.erase(fields.begin());
        request.tag_fields.push_back(std::move(fields));
        fields.assign(1, std::string());
    };
    for (const char* p = tags; *p != '\0'; ++p) {
        if (*p == '\n') {
            finish();
        } else if (*p == '\t') {
            fields.emplace_back();
        } else if (*p != '\r') {
            fields.back().push_back(*p);
        }
    }
    finish();
}

// The tag each op stamps its new names with. An op without one is a step of the feature whose tagged op follows it (a
// pocket's tool, a thread's sweep), so it is named after that feature, counting back from it: unlike an op index, that does
// not change when a feature is added before it. `fg<index>` names the ops of a program that has no tag left to count from.
std::vector<std::string> stamp_tags(const cadkit::FeatureGraphRequest& request) {
    std::vector<std::string> tags(request.op_count);
    std::size_t owner = request.op_count;
    for (std::size_t i = request.op_count; i-- > 0;) {
        if (i < request.feature_tags.size() && !request.feature_tags[i].empty()) {
            owner = i;
            tags[i] = request.feature_tags[i];
        } else if (owner < request.op_count) {
            tags[i] = tags[owner] + "." + std::to_string(owner - i);
        } else {
            tags[i] = "fg" + std::to_string(i);
        }
    }
    return tags;
}

} // namespace

namespace cadkit {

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
        const std::vector<std::uint64_t> loop_offsets = compute_profile_loop_offsets(request);
        const std::vector<std::string> tags = stamp_tags(request);

        for (std::uint32_t i = 0; i < request.op_count; ++i) {
            naming::NamedShape produced;
            const auto st = feature_graph_ops::execute_occt_op(
                i, request, loop_offsets, tags[i], unnamed, results, consumed, produced);
            if (!st.ok()) {
                return st;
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

        if (out.shape.IsNull() || !feature_graph_ops::has_any_solid(out.shape)) {
            return FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                "feature graph produced an empty solid");
        }
        if (!BRepCheck_Analyzer(out.shape).IsValid()) {
            return FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                "feature graph produced invalid topology");
        }

        out.has_bounds = feature_graph_ops::compute_bounds(out.shape, out.bounds);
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

extern "C" CADKIT_API cad_result cad_feature_graph_execute_with_inputs(
    const cad_feature_op* ops,
    uint32_t op_count,
    const double* profile_xy,
    uint32_t profile_xy_count,
    const cad_feature_profile_loop* profile_loops,
    uint32_t profile_loop_count,
    const double* path_xyz,
    uint32_t path_xyz_count,
    const cad_shape_ref* import_shapes,
    uint32_t import_shape_count,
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
        std::vector<std::uint32_t> loop_counts;
        std::vector<double> loop_z;
        const char* unpack_err = nullptr;
        if (!unpack_profile_loops(profile_loops, profile_loop_count, profile_xy_count, loop_counts, loop_z, unpack_err)) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, unpack_err);
        }
        cadkit::FeatureGraphRequest request;
        request.ops = ops;
        request.op_count = op_count;
        request.profile_xy = profile_xy;
        request.profile_xy_count = profile_xy_count;
        request.profile_loop_counts = loop_counts.empty() ? nullptr : loop_counts.data();
        request.profile_loop_count = profile_loop_count;
        request.profile_loop_z = loop_z.empty() ? nullptr : loop_z.data();
        request.profile_loop_z_count = profile_loop_count;
        request.path_xyz = path_xyz;
        request.path_xyz_count = path_xyz_count;
        request.import_shapes = import_shapes;
        request.import_shape_count = import_shape_count;
        read_tags(feature_tags, request);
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

extern "C" CADKIT_API cad_result cad_feature_graph_execute_with_profiles(
    const cad_feature_op* ops,
    uint32_t op_count,
    const double* profile_xy,
    uint32_t profile_xy_count,
    const cad_feature_profile_loop* profile_loops,
    uint32_t profile_loop_count,
    const double* path_xyz,
    uint32_t path_xyz_count,
    const char* feature_tags,
    int32_t output_op_index,
    uint32_t flags,
    cad_shape* out_shape) {
    return cad_feature_graph_execute_with_inputs(
        ops,
        op_count,
        profile_xy,
        profile_xy_count,
        profile_loops,
        profile_loop_count,
        path_xyz,
        path_xyz_count,
        nullptr,
        0,
        feature_tags,
        output_op_index,
        flags,
        out_shape);
}

extern "C" CADKIT_API cad_result cad_feature_graph_execute(
    const cad_feature_op* ops,
    uint32_t op_count,
    const char* feature_tags,
    int32_t output_op_index,
    uint32_t flags,
    cad_shape* out_shape) {
    return cad_feature_graph_execute_with_profiles(
        ops, op_count, nullptr, 0, nullptr, 0, nullptr, 0, feature_tags, output_op_index, flags, out_shape);
}

extern "C" CADKIT_API cad_result cad_feature_graph_execute_batch_with_inputs(
    const cad_feature_op* ops,
    uint32_t op_count,
    const double* profile_xy,
    uint32_t profile_xy_count,
    const cad_feature_profile_loop* profile_loops,
    uint32_t profile_loop_count,
    const double* path_xyz,
    uint32_t path_xyz_count,
    const cad_shape_ref* import_shapes,
    uint32_t import_shape_count,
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
        std::vector<std::uint32_t> loop_counts;
        std::vector<double> loop_z;
        const char* unpack_err = nullptr;
        if (!unpack_profile_loops(profile_loops, profile_loop_count, profile_xy_count, loop_counts, loop_z, unpack_err)) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, unpack_err);
        }
        cadkit::FeatureGraphRequest request;
        request.ops = ops;
        request.op_count = op_count;
        request.profile_xy = profile_xy;
        request.profile_xy_count = profile_xy_count;
        request.profile_loop_counts = loop_counts.empty() ? nullptr : loop_counts.data();
        request.profile_loop_count = profile_loop_count;
        request.profile_loop_z = loop_z.empty() ? nullptr : loop_z.data();
        request.profile_loop_z_count = profile_loop_count;
        request.path_xyz = path_xyz;
        request.path_xyz_count = path_xyz_count;
        request.import_shapes = import_shapes;
        request.import_shape_count = import_shape_count;
        read_tags(feature_tags, request);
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

extern "C" CADKIT_API cad_result cad_feature_graph_execute_batch_with_profiles(
    const cad_feature_op* ops,
    uint32_t op_count,
    const double* profile_xy,
    uint32_t profile_xy_count,
    const cad_feature_profile_loop* profile_loops,
    uint32_t profile_loop_count,
    const double* path_xyz,
    uint32_t path_xyz_count,
    const char* feature_tags,
    int32_t output_op_index,
    uint32_t flags,
    const uint32_t* export_indices,
    uint32_t export_count,
    cad_feature_batch* out_batch) {
    return cad_feature_graph_execute_batch_with_inputs(
        ops,
        op_count,
        profile_xy,
        profile_xy_count,
        profile_loops,
        profile_loop_count,
        path_xyz,
        path_xyz_count,
        nullptr,
        0,
        feature_tags,
        output_op_index,
        flags,
        export_indices,
        export_count,
        out_batch);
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
    return cad_feature_graph_execute_batch_with_profiles(
        ops,
        op_count,
        nullptr,
        0,
        nullptr,
        0,
        nullptr,
        0,
        feature_tags,
        output_op_index,
        flags,
        export_indices,
        export_count,
        out_batch);
}

static_assert(sizeof(cad_feature_exec_options) == 16, "cad_feature_exec_options must remain fixed 16-byte POD");

extern "C" CADKIT_API cad_result cad_feature_graph_execute_checkpointed(
    const cad_feature_op* ops,
    uint32_t op_count,
    const double* profile_xy,
    uint32_t profile_xy_count,
    const cad_feature_profile_loop* profile_loops,
    uint32_t profile_loop_count,
    const double* path_xyz,
    uint32_t path_xyz_count,
    const cad_shape_ref* import_shapes,
    uint32_t import_shape_count,
    const char* feature_tags,
    const cad_feature_exec_options* options,
    const int32_t* checkpoint_ops,
    uint32_t checkpoint_count,
    cad_shape_ref* out_checkpoints,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (checkpoint_count > 0u) {
        if (checkpoint_ops == nullptr || out_checkpoints == nullptr) {
            return fail(
                CAD_ERROR_INVALID_ARGUMENT,
                "checkpoint_ops and out_checkpoints must not be null when checkpoint_count > 0");
        }
        for (uint32_t k = 0; k < checkpoint_count; ++k) {
            out_checkpoints[k].shape = 0;
        }
    }
    const int32_t output_op_index = options != nullptr ? options->output_op_index : CAD_FEATURE_OP_NO_INPUT;
    const uint32_t flags = options != nullptr ? options->flags : 0u;

    cadkit::FeatureGraphOutput output;
    std::vector<std::uint32_t> export_indices;
    std::vector<std::size_t> checkpoint_export_slots;
    try {
        checkpoint_export_slots.assign(checkpoint_count, std::numeric_limits<std::size_t>::max());
        export_indices.reserve(checkpoint_count);
        for (uint32_t k = 0; k < checkpoint_count; ++k) {
            const int32_t cp_op = checkpoint_ops[k];
            if (cp_op < 0) continue;
            if (static_cast<std::uint32_t>(cp_op) >= op_count) {
                return fail(CAD_ERROR_INVALID_ARGUMENT, "checkpoint op index out of range");
            }
            checkpoint_export_slots[k] = export_indices.size();
            export_indices.push_back(static_cast<std::uint32_t>(cp_op));
        }

        std::vector<std::uint32_t> loop_counts;
        std::vector<double> loop_z;
        const char* unpack_err = nullptr;
        if (!unpack_profile_loops(profile_loops, profile_loop_count, profile_xy_count, loop_counts, loop_z, unpack_err)) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, unpack_err);
        }

        cadkit::FeatureGraphRequest request;
        request.ops = ops;
        request.op_count = op_count;
        request.profile_xy = profile_xy;
        request.profile_xy_count = profile_xy_count;
        request.profile_loop_counts = loop_counts.empty() ? nullptr : loop_counts.data();
        request.profile_loop_count = profile_loop_count;
        request.profile_loop_z = loop_z.empty() ? nullptr : loop_z.data();
        request.profile_loop_z_count = profile_loop_count;
        request.path_xyz = path_xyz;
        request.path_xyz_count = path_xyz_count;
        request.import_shapes = import_shapes;
        request.import_shape_count = import_shape_count;
        read_tags(feature_tags, request);
        request.output_op_index = output_op_index;
        request.flags = flags;
        request.export_indices = export_indices;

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

    auto cleanup_allocated = [&]() {
        for (uint32_t k = 0; k < checkpoint_count; ++k) {
            if (out_checkpoints[k].shape != 0) {
                cad_shape_destroy(out_checkpoints[k].shape);
                out_checkpoints[k].shape = 0;
            }
        }
        if (*out_shape != 0) {
            cad_shape_destroy(*out_shape);
            *out_shape = 0;
        }
    };

    const cad_result result_status = insert_shape(
        std::move(output.shape),
        out_shape,
        std::move(output.names),
        true,
        output.has_bounds ? &output.bounds : nullptr);
    if (result_status != CAD_OK) {
        cleanup_allocated();
        return result_status;
    }

    for (uint32_t k = 0; k < checkpoint_count; ++k) {
        const std::size_t slot = checkpoint_export_slots[k];
        if (slot == std::numeric_limits<std::size_t>::max()) continue;
        const cad_result cp_status = insert_shape(
            std::move(output.exported[slot].shape),
            &out_checkpoints[k].shape,
            std::move(output.exported[slot].names),
            true);
        if (cp_status != CAD_OK) {
            cleanup_allocated();
            return cp_status;
        }
    }

    return CAD_OK;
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
    try {
        std::lock_guard lock(g_feature_batches_mutex);
        auto* entry = lookup_feature_batch_locked(batch);
        if (entry == nullptr) {
            return fail(CAD_ERROR_INVALID_HANDLE, "feature batch handle is invalid or stale");
        }
        shape = entry->batch->shape;
        names = entry->batch->names;
        bounds = entry->batch->bounds;
        has_bounds = entry->batch->has_bounds;
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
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

    try {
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
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_feature_batch_export_count(
    cad_feature_batch batch,
    uint32_t* out_count) {
    clear_error();
    if (out_count == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_count must not be null");
    }
    *out_count = 0;

    try {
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
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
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
    try {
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
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }

    return insert_shape(std::move(shape), out_shape, std::move(names), true);
}

extern "C" CADKIT_API void cad_feature_batch_destroy(cad_feature_batch batch) {
    try {
        clear_error();
        std::lock_guard lock(g_feature_batches_mutex);
        auto* entry = lookup_feature_batch_locked(batch);
        if (entry == nullptr) {
            return;
        }
        const auto slot = static_cast<std::uint16_t>(batch & kSlotMask);
        entry->batch.reset();
        if (advance_generation(entry->generation)) {
            g_free_feature_batch_slots.push_back(slot);
        }
    } catch (...) {
        // Never allow an exception to cross the C ABI boundary.
    }
}
