#pragma once
#include "gpu_executor_internal.hpp"
#include "tile_mask.hpp"
#include <cstring>
#include <fstream>

namespace nkscene::bench {

// Benchmark-only mirror of the paged instance streams. Keep draw ranges stable
// within a frame, allowing one dispatch to produce all indexed draw commands.
struct Indirect {
    struct Batch {
        float lo[4], hi[4];
        uint32_t first, count, elements, index;
    };
    struct Command { uint32_t elements, count, index, vertex, instance; };
    static_assert(sizeof(Batch) == 48 && sizeof(Command) == 20);
    inline static thread_local Indirect *active = nullptr;
    nkgpu_renderer renderer;
    nkgpu_shader shader{};
    nkgpu_pipeline pipeline{};
    nkgpu_buffer metadata{}, source{}, output{}, commands{};
    std::vector<Batch> batches;
    std::vector<InstanceData> records;
    static TileMask *vertex_mask() { return active ? nullptr : TileMask::active; }
    std::vector<size_t> slots;

    explicit Indirect(nkgpu_renderer r) : renderer(r) {}
    Indirect(const Indirect &) = delete;
    ~Indirect() {
        if (active == this) active = nullptr;
        for (auto b : {metadata, source, output, commands})
            if (b.id) nkgpu_buffer_destroy(renderer, b);
        if (pipeline.id) nkgpu_pipeline_destroy(renderer, pipeline);
        if (shader.id) nkgpu_shader_destroy(renderer, shader);
    }

    bool initialize() {
        if (active || !indexed_strokes() || !nkgpu_supports_draw_indexed_indirect(renderer)) return false;
        nkgpu_shader_builder sb{};
        nkgpu_pipeline_builder pb{};
        if (nkgpu_shader_begin_compute(renderer, NKGPU_SHADERLANGUAGE_GLSL, shader_source::compact_gl, &sb) != NKGPU_OK ||
            nkgpu_shader_compute_threads(sb, 64, 1, 1) != NKGPU_OK ||
            nkgpu_shader_uniform_block(sb, 0, NKGPU_SHADERSTAGE_COMPUTE, 80) != NKGPU_OK ||
            nkgpu_shader_uniform(sb, 0, 0, "view_params", NKGPU_UNIFORMTYPE_FLOAT4, 5) != NKGPU_OK) return false;
        for (unsigned i = 0; i < 5; ++i)
            if (nkgpu_shader_storage_buffer(sb, i, NKGPU_SHADERSTAGE_COMPUTE, i < 3) != NKGPU_OK) return false;
        if (nkgpu_shader_end(sb, &shader) != NKGPU_OK ||
            nkgpu_pipeline_begin_compute(renderer, shader, &pb) != NKGPU_OK ||
            nkgpu_pipeline_end(pb, &pipeline) != NKGPU_OK) return false;
        active = this;
        return true;
    }

    nkgpu_result replace(nkgpu_buffer &buffer, size_t bytes, const void *data = nullptr) {
        if (bytes > UINT32_MAX) return NKGPU_ERROR_INVALID_ARGUMENT;
        if (buffer.id) nkgpu_buffer_destroy(renderer, buffer);
        buffer = {};
        nkgpu_buffer_desc desc{};
        desc.struct_size = sizeof(desc);
        desc.size = uint32_t(bytes);
        desc.usage = nkgpu_buffer_usage(NKGPU_BUFFER_STORAGE | (&buffer == &output ? NKGPU_BUFFER_VERTEX : 0));
        desc.data = static_cast<const uint8_t *>(data);
        desc.data_size = data ? desc.size : 0;
        desc.dynamic_update = &buffer == &source;
        return nkgpu_buffer_create_desc(renderer, &desc, &buffer);
    }

    nkgpu_result prepare(const GpuExecutorState &state, const SceneSnapshot &snapshot) {
        std::vector<Batch> next;
        slots.resize(state.batches.size());
        size_t used = 0;
        size_t dirty_first = SIZE_MAX, dirty_end = 0;
        const auto previous = records.size();
        for (const auto &batch : state.batches) {
            if (batch.records.empty()) continue;
            const auto geometry = state.geometry_resources.find(batch.key.geometry);
            if (geometry == state.geometry_resources.end() || !geometry->second.stroke_buffer) continue;
            const auto *material = snapshot.find_material(batch.key.material);
            if (material && material_is_invisible(*material->state)) continue;
            // Reserve the entire batch even if CPU occlusion trims its ends.
            // Otherwise a small edit can move every subsequent record.
            const auto first = used;
            used += batch.records.size();
            if (used > INT32_MAX / sizeof(InstanceData)) return NKGPU_ERROR_INVALID_ARGUMENT;
            if (records.size() < used) records.resize(used);
            const auto *start = batch.records.data();
            auto *dest = records.data() + first;
            const auto bytes = sizeof(InstanceData) * batch.records.size();
            if (previous < used || std::memcmp(dest, start, bytes)) {
                size_t lo = 0, hi = batch.records.size();
                if (previous >= used) {
                    while (!std::memcmp(dest + lo, start + lo, sizeof(InstanceData))) ++lo;
                    while (!std::memcmp(dest + hi - 1, start + hi - 1, sizeof(InstanceData))) --hi;
                }
                dirty_first = std::min(dirty_first, first + lo);
                dirty_end = first + hi;
                std::memcpy(dest + lo, start + lo, (hi - lo) * sizeof(InstanceData));
            }
            if (!batch.display_stroke_elements || !batch.stroke_count) continue;
            const auto &bounds = geometry->second.face_stroke_bounds;
            Batch b{};
            if (bounds.valid && material && material_in_surface_buffer(*material->state)) {
                std::copy_n(bounds.minimum.begin(), 3, b.lo);
                std::copy_n(bounds.maximum.begin(), 3, b.hi);
                b.lo[3] = 1;
            }
            b.first = uint32_t(first + batch.stroke_first);
            b.count = batch.stroke_count;
            b.elements = batch.display_stroke_elements;
            b.index = state.stroke_indices.offset() / sizeof(uint32_t);
            slots[&batch - state.batches.data()] = next.size();
            next.push_back(b);
        }
        const bool resized = previous != used || !output.id;
        records.resize(used);
        if (next.empty()) {
            batches.clear();
            records.clear();
            return NKGPU_OK;
        }
        if (next.size() > 65535) return NKGPU_ERROR_INVALID_ARGUMENT;
        nkgpu_result result;
        if (next.size() != batches.size() &&
            (result = replace(commands, next.size() * sizeof(Command))) != NKGPU_OK) return result;
        if (next.size() != batches.size() || std::memcmp(next.data(), batches.data(), next.size()*sizeof(Batch))) {
            batches.swap(next);
            if ((result = replace(metadata, batches.size()*sizeof(Batch), batches.data())) != NKGPU_OK) return result;
        }
        const auto output_bytes = used * sizeof(InstanceData);
        if (resized && (result = replace(output, output_bytes)) != NKGPU_OK) return result;
        if (resized) return replace(source, output_bytes, records.data());
        if (!dirty_end) return NKGPU_OK;
        return nkgpu_buffer_update(renderer, source, dirty_first * sizeof(InstanceData),
            reinterpret_cast<const uint8_t *>(records.data() + dirty_first),
            (dirty_end - dirty_first) * sizeof(InstanceData));
    }


    nkgpu_result dispatch(const GpuExecutorState &state, const RenderPlan &plan) const {
        if (batches.empty()) return NKGPU_OK;
        float params[20]{};
        std::copy_n(plan.view_projection().data(), 16, params);
        params[16] = float(state.viewport_width);
        params[17] = float(state.viewport_height);
        auto result = nkgpu_begin_compute_pass(renderer);
        if (result != NKGPU_OK) return result;
        result = nkgpu_apply_pipeline(renderer, pipeline);
        unsigned i = 0;
        for (auto b : {TileMask::active->buffer, metadata, source, output, commands})
            if (result == NKGPU_OK) result = nkgpu_apply_storage_buffer(renderer, i++, b);
        if (result == NKGPU_OK)
            result = nkgpu_apply_uniform_data(renderer, 0, reinterpret_cast<const uint8_t *>(params), sizeof(params));
        if (result == NKGPU_OK) result = nkgpu_dispatch(renderer, uint32_t(batches.size()), 1, 1);
        const auto end = nkgpu_end_pass(renderer);
        return result == NKGPU_OK ? end : result;
    }

    nkgpu_result draw(size_t slot) const {
        const auto i = slots[slot];
        const auto result = nkgpu_apply_vertex_buffer(renderer, 1, output, batches[i].first * sizeof(InstanceData));
        return result == NKGPU_OK ? nkgpu_draw_indexed_indirect(renderer, commands, i * sizeof(Command)) : result;
    }

    // Audit only after the timed capture. No readback controls a draw.
    bool audit(std::ostream &file, int copies) const {
        if (batches.empty()) return false;
        std::vector<Command> draws(batches.size());
        nkgpu_buffer_readback_desc desc{};
        desc.struct_size = sizeof(desc);
        desc.buffer = commands;
        desc.size = draws.size() * sizeof(Command);
        nkgpu_readback rb{};
        if (nkgpu_readback_begin_buffer(renderer, &desc, &rb) != NKGPU_OK) return false;
        nkgpu_readback_info info{};
        info.struct_size = sizeof(info);
        uint32_t bytes = 0;
        const bool ok = wait_for_readback(renderer, rb, info) == NKGPU_OK &&
            nkgpu_readback_read(renderer, rb, reinterpret_cast<uint8_t *>(draws.data()), desc.size, &bytes) == NKGPU_OK;
        nkgpu_readback_destroy(renderer, rb);
        if (!ok || bytes != desc.size) return false;
        uint64_t before = 0, after = 0, kept = 0, submitted = 0;
        for (size_t i = 0; i < draws.size(); ++i) {
            const auto &d = draws[i];
            const auto &b = batches[i];
            if (d.count > b.count || d.elements != b.elements || d.index != b.index || d.vertex || d.instance ||
                (!b.lo[3] && d.count != b.count)) return false;
            submitted += b.count;
            kept += d.count;
            before += uint64_t(b.count) * d.elements / 3;
            after += uint64_t(d.count) * d.elements / 3;
        }
        file << copies << ',' << submitted << ',' << kept << ',' << before << ',' << after << std::endl;
        return bool(file);
    }
};
} // namespace nkscene::bench
