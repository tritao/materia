#pragma once

#include "gpu_executor_internal.hpp"
#include "tile_mask.hpp"
#include <bit>
#include <cmath>

namespace nkscene::bench {

// Benchmark only. Each test uses this frame's visible-surface IDs. Never
// extrapolate a previous camera's visibility through a doorway.
struct Visibility {
    inline static thread_local Visibility *active = nullptr;
    TileMask mask;
    std::vector<uint32_t> words;
    std::vector<uint32_t> visible;
    unsigned tiles;
    bool background = false;
    bool enabled = false;
    bool surfaces = false, gpu = false;
    static Visibility *device() { return active && active->gpu ? active : nullptr; }
    size_t hidden_surfaces = 0;
    size_t rejected = 0, empty_groups = 0;

    Visibility(nkgpu_renderer renderer, unsigned width, unsigned height)
        : mask(renderer, width, height), tiles(mask.columns * mask.rows) {}
    ~Visibility() { if (active == this) active = nullptr; }

    bool initialize(size_t items) {
        if (active || items >= (1u << 24)) return false;
        const std::string_view mode(std::getenv("NKSCENE_REPEAT_OCCLUSION"));
        gpu = mode == "gpu";
        surfaces = gpu || mode == "surfaces" || mode == "prepass-surfaces" || mode == "camera" || mode == "frustum" || mode == "gather";
        words.resize(tiles + 33 * (1 + (items >> 10)));
        visible.resize(1 + (items >> 5));
        if (!mask.initialize(unsigned(words.size()))) return false;
        active = this;
        return true;
    }

    bool can_filter_surface(const GpuExecutorState &state, const MaterialResource *material,
                            const GpuExecutorState::GeometryGpu &geometry, unsigned samples) const {
        return enabled && surfaces && samples == 1 && state.surface_buffer_ready &&
               material && material_in_surface_buffer(*material->state) &&
               geometry.pick_buffer && geometry.lods.empty();
    }

    nkgpu_result reset(const RenderPlan &plan) {
        hidden_surfaces = rejected = empty_groups = 0;
        enabled = plan.camera().enabled && !plan.camera().orthographic &&
                  plan.clip_planes().empty() && !plan.full_detail();
        if (!enabled) return NKGPU_OK;
        std::fill(words.begin(), words.end(), 0);
        return nkgpu_buffer_update(mask.renderer, mask.buffer, 0,
            reinterpret_cast<const uint8_t *>(words.data()), words.size()*sizeof(uint32_t));
    }

    nkgpu_result collect() {
        nkgpu_buffer_readback_desc desc{};
        desc.struct_size = sizeof(desc);
        desc.buffer = mask.buffer;
        desc.size = words.size()*sizeof(uint32_t);
        nkgpu_readback rb{};
        auto result = nkgpu_readback_begin_buffer(mask.renderer, &desc, &rb);
        if (result != NKGPU_OK) return result;
        nkgpu_readback_info info{};
        info.struct_size = sizeof(info);
        uint32_t bytes = 0;
        result = wait_for_readback(mask.renderer, rb, info);
        if (result == NKGPU_OK)
            result = nkgpu_readback_read(mask.renderer, rb, reinterpret_cast<uint8_t *>(words.data()), desc.size, &bytes);
        nkgpu_readback_destroy(mask.renderer, rb);
        if (result != NKGPU_OK) return result;
        if (bytes != desc.size) return NKGPU_ERROR_UNKNOWN;
        background = std::any_of(words.begin(), words.begin()+tiles, [](auto v) { return v != 0; });
        std::fill(visible.begin(), visible.end(), 0);
        for (size_t root = tiles, first = 0; root < words.size(); root += 33, first += 32) {
            uint32_t leaves = words[root];
            if (!leaves) ++empty_groups;
            while (leaves) {
                const auto i = std::countr_zero(leaves);
                if (first+i >= visible.size()) return NKGPU_ERROR_UNKNOWN;
                visible[first+i] = words[root+1+i];
                leaves &= leaves-1;
            }
        }
        return NKGPU_OK;
    }

    // The face-identified stroke shader also accepts an empty neighbour.
    // Test a padded screen rectangle, retaining any near-plane ambiguity.
    bool touches_background(const RenderPlan &plan, const InstanceData &record, const Bounds &bounds) const {
        if (!background) return false;
        const auto &m = record.transform;
        const auto &vp = plan.view_projection();
        const float width = mask.columns*8, height = mask.rows*8;
        float left = width, right = 0, bottom = height, top = 0;
        for (unsigned i = 0; i < 8; ++i) {
            const float x = (i&1 ? bounds.maximum : bounds.minimum)[0];
            const float y = (i&2 ? bounds.maximum : bounds.minimum)[1];
            const float z = (i&4 ? bounds.maximum : bounds.minimum)[2];
            const auto world = [&](int k) { return x*m[k]+y*m[k+4]+z*m[k+8]+m[k+12]; };
            const float a = world(0), b = world(1), c = world(2);
            const auto clip = [&](int k) { return a*vp[k]+b*vp[k+4]+c*vp[k+8]+vp[k+12]; };
            const float w = clip(3);
            if (!(w > 1e-4f)) return true;
            const float u = width*.5f*(1+clip(0)/w), v = height*.5f*(1+clip(1)/w);
            if (!std::isfinite(u) || !std::isfinite(v)) return true;
            left = std::min(left,u); right = std::max(right,u);
            bottom = std::min(bottom,v); top = std::max(top,v);
        }
        const auto tile = [](float x, float size) { return unsigned(std::clamp(x,0.f,size-1))/8; };
        for (auto y = tile(bottom-4,height); y <= tile(top+4,height); ++y)
            for (auto x = tile(left-4,width); x <= tile(right+4,width); ++x)
                if (words[y*mask.columns+x]) return true;
        return false;
    }

    struct Run { uint32_t start, count; };
    std::vector<Run> runs;
    bool hidden(uint32_t id) const {
        return id && (id >> 5) < visible.size() && !(visible[id >> 5] & (1u << (id & 31)));
    }
    void filter(const RenderPlan &plan, const GpuExecutorState::BatchGpu &batch, const Bounds *bounds) {
        runs.clear();
        const auto end = bounds ? batch.stroke_first + batch.stroke_count : batch.pick_ids.size();
        for (auto i = bounds ? batch.stroke_first : 0u; i < end; ++i) {
            const auto id = batch.pick_ids[i];
            if (hidden(id) && (!bounds || !touches_background(plan, batch.records[i], *bounds))) {
                if (bounds) ++rejected;
                else ++hidden_surfaces;
                continue;
            }
            if (runs.empty() || runs.back().start + runs.back().count != i) runs.push_back({i,1});
            else ++runs.back().count;
        }
    }
};
} // namespace nkscene::bench
