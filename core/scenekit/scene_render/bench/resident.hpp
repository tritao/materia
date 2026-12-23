#pragma once

#include "gather.hpp"

namespace nkscene::bench {

// The navigation route starts fully visible and changes only its camera.
// Keep the original ranges alive even while an entire batch leaves the view.
struct Resident {
    using Batch = GpuExecutorState::BatchGpu;
    inline static thread_local Resident *active = nullptr;
    std::unordered_map<BatchKey, Batch, BatchKeyHash> original;

    Gather *gather = nullptr;

    ~Resident() {
        if (active == this) active = nullptr;
        render_internal::reference_camera = false;
    }

    bool update(GpuExecutorState &state, const RenderPlan &plan, BatchKey key) {
        if (gather) gather->dirty = true;
        const auto old = state.batch_by_key.find(key);
        auto [saved, first] = original.try_emplace(key);
        if (first) {
            if (old == state.batch_by_key.end()) return false;
            saved->second = std::move(state.batches[old->second]);
        }
        const auto &source = saved->second;
        size_t slot;
        if (old == state.batch_by_key.end()) {
            if (state.free_batches.empty()) return false;
            slot = state.free_batches.back();
            state.free_batches.pop_back();
            state.batch_by_key.emplace(key,slot);
        } else {
            slot = old->second;
        }
        auto &target = state.batches[slot];
        target.key = key;
        target.buffer = source.buffer;
        target.instances.clear();
        target.records.clear();
        target.pick_ids.clear();
        target.transform_revisions.clear();
        target.resident_slots.clear();
        const auto items = plan.items();
        for (uint32_t i = 0; i < source.instances.size(); ++i) {
            const auto node = source.instances[i];
            const auto id = source.pick_ids[i];
            if (!id || id > items.size() || items[id-1].node != node) return false;
            if (has_render_flag(items[id-1].flags, RenderFlags::Culled)) {
                state.batch_instances.erase(node);
                continue;
            }
            state.batch_instances[node] = {slot, target.instances.size()};
            target.instances.push_back(node);
            target.records.push_back(source.records[i]);
            target.pick_ids.push_back(id);
            target.transform_revisions.push_back(source.transform_revisions[i]);
            target.resident_slots.push_back(i);
        }
        if (target.instances.empty()) {
            state.batch_by_key.erase(key);
            state.free_batches.push_back(slot);
            target = {};
        }
        return true;
    }

    // Subdivide logical draw ranges only at gaps in the original GPU buffer.
    static nkgpu_result draw(GpuExecutorState &state, const Batch &batch, uint32_t first,
                             uint32_t count, uint32_t elements, GpuExecutionStats *stats) {
        if (auto *gather = active->gather) {
            auto result = nkgpu_apply_vertex_buffer(state.renderer, 1, gather->output,
                (batch.gather_first + first) * instance_stride);
            if (result == NKGPU_OK) result = nkgpu_draw(state.renderer, 0, elements, count);
            if (result != NKGPU_OK) return result;
            if (state.capture_profiler) state.capture_profiler->triangles(elements, count);
            if (stats) ++stats->draw_calls;
            return NKGPU_OK;
        }
        for (uint32_t end = first + count; first < end;) {
            const auto start = batch.resident_slots[first];
            auto next = first + 1;
            while (next < end && batch.resident_slots[next] == start + next - first) ++next;
            auto result = nkgpu_apply_vertex_buffer(state.renderer, 1, batch.buffer.handle(),
                batch.buffer.offset() + start * instance_stride);
            if (result == NKGPU_OK) result = nkgpu_draw(state.renderer, 0, elements, next-first);
            if (result != NKGPU_OK) return result;
            if (state.capture_profiler) state.capture_profiler->triangles(elements, next-first);
            if (stats) ++stats->draw_calls;
            first = next;
        }
        return NKGPU_OK;
    }
};
} // namespace nkscene::bench
