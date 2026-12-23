#pragma once

#include "gpu_executor_internal.hpp"
#include "scene_shader_sources.h"
#include <bit>

namespace nkscene::bench {

// Own both the persistent source and the visible vertex stream. Source records
// include offscreen nodes, so edits survive a later change of visibility.
struct Gather {
    inline static thread_local Gather *active = nullptr;
    nkgpu_renderer renderer{};
    nkgpu_shader shader{};
    nkgpu_pipeline pipeline{};
    nkgpu_buffer source{}, indices{}, output{};
    std::vector<uint32_t> ids;
    size_t capacity = 0, output_capacity = 0;
    bool pending = false;

    Gather() = default;
    Gather(const Gather &) = delete;
    void release_buffers() {
        for (auto buffer : {source, indices, output})
            if (buffer.id) nkgpu_buffer_destroy(renderer, buffer);
        source = indices = output = {};
        capacity = output_capacity = 0;
        pending = false;
    }
    ~Gather() {
        if (active == this) active = nullptr;
        release_buffers();
        if (pipeline.id) nkgpu_pipeline_destroy(renderer, pipeline);
        if (shader.id) nkgpu_shader_destroy(renderer, shader);
    }

    nkgpu_result allocate(nkgpu_buffer &buffer, uint32_t bytes, const void *data = nullptr) {
        nkgpu_buffer_desc desc{};
        desc.struct_size = sizeof(desc);
        desc.size = bytes;
        desc.usage = nkgpu_buffer_usage(NKGPU_BUFFER_STORAGE | (&buffer == &output ? NKGPU_BUFFER_VERTEX : 0));
        desc.dynamic_update = &buffer != &output;
        desc.data = static_cast<const uint8_t *>(data);
        desc.data_size = data ? bytes : 0;
        return nkgpu_buffer_create_desc(renderer, &desc, &buffer);
    }

    nkgpu_result initialize(const GpuExecutorState &state) {
        renderer = state.renderer;
        nkgpu_shader_builder sb{};
        nkgpu_pipeline_builder pb{};
        auto result = nkgpu_shader_begin_compute(renderer, NKGPU_SHADERLANGUAGE_GLSL, shader_source::gather_gl, &sb);
        if (result != NKGPU_OK) return result;
        if ((result = nkgpu_shader_compute_threads(sb, 64, 1, 1)) != NKGPU_OK) return result;
        for (unsigned i = 0; i < 3; ++i)
            if ((result = nkgpu_shader_storage_buffer(sb, i, NKGPU_SHADERSTAGE_COMPUTE, i < 2)) != NKGPU_OK)
                return result;
        if ((result = nkgpu_shader_end(sb, &shader)) != NKGPU_OK ||
            (result = nkgpu_pipeline_begin_compute(renderer, shader, &pb)) != NKGPU_OK ||
            (result = nkgpu_pipeline_end(pb, &pipeline)) != NKGPU_OK) return result;

        return NKGPU_OK;
    }

    static InstanceData record(const RenderPlan &plan, const RenderItem &item) {
        return {plan.transforms()[item.transformIndex].transform.matrix,
                encode_pick_id(item.pickId), item.highlight_tint};
    }

    nkgpu_result prepare(GpuExecutorState &state, const RenderPlan &plan,
                          std::span<const NodeId> edits, bool layout, bool rebuild) {
        const auto count = plan.items().size();
        if (!count || count > INT32_MAX / instance_stride) return NKGPU_ERROR_INVALID_ARGUMENT;
        nkgpu_result result = NKGPU_OK;
        if (!pipeline.id && (result = initialize(state)) != NKGPU_OK) return result;
        if (count != capacity || rebuild) {
            release_buffers();
            std::vector<InstanceData> records(count);
            std::vector<bool> seen(count);
            for (const auto &item : plan.items()) {
                if (!item.pickId || item.pickId > count || seen[item.pickId-1] ||
                    item.transformIndex >= plan.transforms().size()) return NKGPU_ERROR_INVALID_ARGUMENT;
                seen[item.pickId-1] = true;
                records[item.pickId-1] = record(plan, item);
            }
            if ((result = allocate(source, count * instance_stride, records.data())) != NKGPU_OK ||
                (result = allocate(indices, ((count + 63) / 64) * 64 * sizeof(uint32_t))) != NKGPU_OK)
                return result;
            capacity = count;
            layout = true;
        } else {
            for (auto node : edits) {
                const auto index = plan.item_index(node);
                if (index >= count) continue;
                const auto &item = plan.items()[index];
                if (!item.pickId || item.pickId > count || item.transformIndex >= plan.transforms().size())
                    return NKGPU_ERROR_INVALID_ARGUMENT;
                const auto data = record(plan, item);
                result = nkgpu_buffer_update(renderer, source, (item.pickId-1) * instance_stride,
                    reinterpret_cast<const uint8_t *>(&data), sizeof(data));
                if (result != NKGPU_OK) return result;
            }
        }
        if (!layout) {
            if (!edits.empty() && !ids.empty()) pending = true;
            return NKGPU_OK;
        }
        // Avoid reallocating at every camera boundary. Grow geometrically and
        // shrink only after the working set falls below a quarter of capacity.
        const auto visible = plan.visible_items();
        const auto needed = std::min(capacity, std::bit_ceil(std::max<size_t>(visible, 1024)));
        if (visible > output_capacity || (visible < output_capacity / 4 && needed < output_capacity)) {
            if (output.id) nkgpu_buffer_destroy(renderer, output);
            output = {};
            output_capacity = 0;
            if ((result = allocate(output, needed * instance_stride)) != NKGPU_OK) return result;
            output_capacity = needed;
        }
        ids.clear();
        for (auto &batch : state.batches) {
            if (batch.instances.empty()) continue;
            batch.gathered = output;
            batch.gathered_offset = static_cast<uint32_t>(ids.size() * instance_stride);
            ids.insert(ids.end(), batch.pick_ids.begin(), batch.pick_ids.end());
        }
        if (ids.size() > output_capacity) return NKGPU_ERROR_INVALID_ARGUMENT;
        pending = false;
        if (ids.empty()) return NKGPU_OK;
        ids.resize((ids.size() + 63) & ~size_t(63), 0);
        result = nkgpu_buffer_update(renderer, indices, 0,
            reinterpret_cast<const uint8_t *>(ids.data()), ids.size() * sizeof(uint32_t));
        pending = result == NKGPU_OK;
        return result;
    }

    nkgpu_result dispatch() {
        if (!pending) return NKGPU_OK;
        pending = false;
        auto result = nkgpu_begin_compute_pass(renderer);
        if (result != NKGPU_OK) return result;
        result = nkgpu_apply_pipeline(renderer, pipeline);
        unsigned i = 0;
        for (auto buffer : {source, indices, output})
            if (result == NKGPU_OK) result = nkgpu_apply_storage_buffer(renderer, i++, buffer);
        if (result == NKGPU_OK) result = nkgpu_dispatch(renderer, ids.size() / 64, 1, 1);
        const auto end = nkgpu_end_pass(renderer);
        return result == NKGPU_OK ? end : result;
    }
};
} // namespace nkscene::bench
