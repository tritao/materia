#pragma once

#include "nativekit_gpu.h"
#include "scene_shader_sources.h"
#include <cstdint>

namespace nkscene::bench {

// Scoped to a single fixed-size repeat case on the render thread. The same
// executor owns the visible-surface pass and the edge draws for every frame.
struct TileMask {
    inline static thread_local TileMask *active = nullptr;
    nkgpu_renderer renderer;
    nkgpu_shader shader{};
    nkgpu_pipeline pipeline{};
    nkgpu_buffer buffer{};
    nkgpu_sampler sampler{};
    unsigned columns, rows;

    TileMask(nkgpu_renderer r, unsigned width, unsigned height)
        : renderer(r), columns((width + 7) / 8), rows((height + 7) / 8) {}
    TileMask(const TileMask &) = delete;
    TileMask &operator=(const TileMask &) = delete;
    ~TileMask() {
        if (active == this) active = nullptr;
        if (buffer.id) nkgpu_buffer_destroy(renderer, buffer);
        if (sampler.id) nkgpu_sampler_destroy(renderer, sampler);
        if (pipeline.id) nkgpu_pipeline_destroy(renderer, pipeline);
        if (shader.id) nkgpu_shader_destroy(renderer, shader);
    }

    bool initialize(unsigned visibility_words = 0) {
        nkgpu_features features{};
        features.struct_size = sizeof(features);
        if (active || nkgpu_query_backend(renderer) != NKGPU_BACKEND_GLCORE ||
            nkgpu_query_features(renderer, &features) != NKGPU_OK ||
            !features.compute || !features.storage_buffer || !features.timestamps) return false;
        nkgpu_shader_builder sb{};
        nkgpu_pipeline_builder pb{};
        nkgpu_buffer_desc desc{};
        desc.struct_size = sizeof(desc);
        desc.size = columns * rows * sizeof(std::uint32_t);
        desc.usage = NKGPU_BUFFER_STORAGE;
        if (visibility_words) {
            desc.size = visibility_words * sizeof(std::uint32_t);
            desc.dynamic_update = 1;
        }
        const auto compute = visibility_words ? shader_source::visibility_gl : shader_source::tile_mask_gl;
        if (nkgpu_shader_begin_compute(renderer, NKGPU_SHADERLANGUAGE_GLSL, compute, &sb) != NKGPU_OK ||
            nkgpu_shader_compute_threads(sb, 8, 8, 1) != NKGPU_OK ||
            nkgpu_shader_texture(sb, 0, 0, NKGPU_SHADERSTAGE_COMPUTE, "ids") != NKGPU_OK ||
            nkgpu_shader_storage_buffer(sb, 1, NKGPU_SHADERSTAGE_COMPUTE, 0) != NKGPU_OK ||
            nkgpu_shader_end(sb, &shader) != NKGPU_OK ||
            nkgpu_buffer_create_desc(renderer, &desc, &buffer) != NKGPU_OK ||
            nkgpu_sampler_create(renderer, NKGPU_FILTER_NEAREST, NKGPU_FILTER_NEAREST,
                                 NKGPU_WRAP_CLAMP_TO_EDGE, NKGPU_WRAP_CLAMP_TO_EDGE, &sampler) != NKGPU_OK ||
            nkgpu_pipeline_begin_compute(renderer, shader, &pb) != NKGPU_OK ||
            nkgpu_pipeline_end(pb, &pipeline) != NKGPU_OK) return false;
        if (!visibility_words) active = this;
        return true;
    }

    nkgpu_result dispatch(nkgpu_image ids) const {
        auto result = nkgpu_begin_compute_pass(renderer);
        if (result != NKGPU_OK) return result;
        if ((result = nkgpu_apply_pipeline(renderer, pipeline)) == NKGPU_OK &&
            (result = nkgpu_apply_image(renderer, 0, ids)) == NKGPU_OK &&
            (result = nkgpu_apply_sampler(renderer, 0, sampler)) == NKGPU_OK &&
            (result = nkgpu_apply_storage_buffer(renderer, 1, buffer)) == NKGPU_OK)
            result = nkgpu_dispatch(renderer, columns, rows, 1);
        const auto end = nkgpu_end_pass(renderer);
        return result == NKGPU_OK ? end : result;
    }
};
} // namespace nkscene::bench
