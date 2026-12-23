#pragma once

#include "gpu_executor_internal.hpp"
#include "scene_shader_sources.h"

namespace nkscene::bench {

// The static route begins fully visible. Mirror it once in pick ID order,
// then gather compact ranges for changed batches before any graphics pass.
struct Gather {
    nkgpu_renderer renderer{};
    nkgpu_shader shader{};
    nkgpu_pipeline pipeline{};
    nkgpu_buffer source{}, indices{}, output{};
    std::vector<uint32_t> ids;
    size_t capacity = 0;
    bool dirty = false, pending = false;

    Gather() = default;
    Gather(const Gather &) = delete;
    ~Gather() {
        for (auto buffer : {source, indices, output})
            if (buffer.id) nkgpu_buffer_destroy(renderer, buffer);
        if (pipeline.id) nkgpu_pipeline_destroy(renderer, pipeline);
        if (shader.id) nkgpu_shader_destroy(renderer, shader);
    }

    nkgpu_result allocate(nkgpu_buffer &buffer, uint32_t bytes, const void *data = nullptr) {
        nkgpu_buffer_desc desc{};
        desc.struct_size = sizeof(desc);
        desc.size = bytes;
        desc.usage = nkgpu_buffer_usage(NKGPU_BUFFER_STORAGE | (&buffer == &output ? NKGPU_BUFFER_VERTEX : 0));
        desc.dynamic_update = &buffer == &indices;
        desc.data = static_cast<const uint8_t *>(data);
        desc.data_size = data ? bytes : 0;
        return nkgpu_buffer_create_desc(renderer, &desc, &buffer);
    }

    nkgpu_result initialize(const GpuExecutorState &state, size_t count) {
        if (!count || count > INT32_MAX / instance_stride) return NKGPU_ERROR_INVALID_ARGUMENT;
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

        std::vector<InstanceData> records(count);
        std::vector<bool> seen(count);
        size_t used = 0;
        for (const auto &batch : state.batches) {
            if (batch.records.size() != batch.pick_ids.size()) return NKGPU_ERROR_INVALID_ARGUMENT;
            for (size_t i = 0; i < batch.records.size(); ++i) {
                auto id = batch.pick_ids[i];
                if (!id || id > count || seen[id-1]) return NKGPU_ERROR_INVALID_ARGUMENT;
                seen[id-1] = true;
                records[id-1] = batch.records[i];
                ++used;
            }
        }
        if (used != count) return NKGPU_ERROR_INVALID_ARGUMENT;
        capacity = count;
        ids.reserve((count + 63) & ~size_t(63));
        if ((result = allocate(source, count * instance_stride, records.data())) != NKGPU_OK ||
            (result = allocate(output, count * instance_stride)) != NKGPU_OK) return result;
        return allocate(indices, ((count + 63) / 64) * 64 * sizeof(uint32_t));
    }

    nkgpu_result prepare(GpuExecutorState &state, size_t count) {
        if (!pipeline.id) return initialize(state, count);
        if (!dirty) return NKGPU_OK;
        ids.clear();
        for (auto &batch : state.batches) {
            if (batch.resident_slots.empty()) continue;
            batch.gather_first = static_cast<uint32_t>(ids.size());
            ids.insert(ids.end(), batch.pick_ids.begin(), batch.pick_ids.end());
        }
        if (ids.size() > capacity || count != capacity) return NKGPU_ERROR_INVALID_ARGUMENT;
        dirty = false;
        if (ids.empty()) return NKGPU_OK;
        ids.resize((ids.size() + 63) & ~size_t(63), 0);
        auto result = nkgpu_buffer_update(renderer, indices, 0,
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
