#include "gpu_executor_internal.hpp"
#include "scene_shader_sources.hpp"
#if NKSCENE_REPEAT_BENCHMARK
#include "../bench/indirect.hpp"
#include "../bench/visibility.hpp"
#endif
#include "section_contours.hpp"
#include "surface_lod.hpp"

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <initializer_list>
#include <limits>
#include <map>
#include <string>
#include <thread>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

namespace nkscene {

void destroy_batch_buffers(GpuExecutorState &state) noexcept {
    state.batches.clear();
    state.batch_by_key.clear();
    state.free_batches.clear();
    state.batch_instances.clear();
}
bool set_failure(GpuExecutorState &state, GpuExecutionStats &stats, nkgpu_result result) {
    stats.result = result;
    state.last_result = result;
    return false;
}

/*
 * Surface pipelines come in an opaque and a blended variant. The blended one
 * fades a fragment over what is already drawn and leaves depth unwritten, so
 * translucent surfaces never hide what lies behind them. The shader outputs
 * unpremultiplied color, hence SRC_ALPHA rather than ONE for the color factor.
 */
/* The sample count that names the line layer's pass: one RGBA8 sample per pixel and no depth attachment. */

nkgpu_result cap_pipeline_state(nkgpu_pipeline_builder builder,int mode) {
    nkgpu_stencil_state stencil{};stencil.enabled=1;stencil.read_mask=1;stencil.write_mask=mode==3?0:1;stencil.reference=1;
    auto op=mode==1?NKGPU_STENCILOP_ZERO:mode==2?NKGPU_STENCILOP_INVERT:NKGPU_STENCILOP_KEEP;
    stencil.front=stencil.back={mode==3?NKGPU_COMPAREFUNC_EQUAL:NKGPU_COMPAREFUNC_ALWAYS,NKGPU_STENCILOP_KEEP,op,op};
    auto result=nkgpu_pipeline_stencil(builder,&stencil);if(result!=NKGPU_OK)return result;
    nkgpu_depth_state depth{};depth.enabled=1;depth.write_enabled=mode==3;
    depth.compare=mode==3?NKGPU_COMPAREFUNC_LESS_EQUAL:NKGPU_COMPAREFUNC_ALWAYS;
    return nkgpu_pipeline_depth(builder,&depth);
}
bool ensure_pipeline(GpuExecutorState &state, GpuExecutionStats &stats, bool indexed, bool blended,
                     std::uint32_t samples, int cap_mode) {
    auto &set = state.pipelines[pipeline_slot(samples)];
    auto &pipeline = cap_mode ? (cap_mode == 2 && indexed ? set.indexed_parity : set.caps[cap_mode-1])
                             : blended ? (indexed ? set.indexed_blend : set.blend) : (indexed ? set.indexed : set.surface);
    if (pipeline.id)
        return true;

    if (!state.ao_sampler.id) {
        const auto status = nkgpu_sampler_create(state.renderer, NKGPU_FILTER_NEAREST, NKGPU_FILTER_NEAREST,
            NKGPU_WRAP_CLAMP_TO_EDGE, NKGPU_WRAP_CLAMP_TO_EDGE, &state.ao_sampler);
        if (status != NKGPU_OK) return set_failure(state, stats, status);
    }
    const auto sources =
        render_internal::scene_shader_sources(nkgpu_query_backend(state.renderer), false);
    if (!sources.vertex || !sources.fragment)
        return set_failure(state, stats, NKGPU_ERROR_UNSUPPORTED);

    nkgpu_result result = NKGPU_OK;
    if (!state.shader.id) {
        nkgpu_shader_builder shader_builder{};
        auto vertex = sources.vertex;
#if NKSCENE_REPEAT_BENCHMARK
        if (bench::Visibility::device()) vertex = shader_source::surface_test_gl;
#endif
        result = nkgpu_shader_begin(state.renderer, sources.language, vertex,
                                    sources.fragment, &shader_builder);
        if (result != NKGPU_OK)
            return set_failure(state, stats, result);
        const auto attribute = [&](std::uint32_t location, const char *name, const char *semantic) {
            return nkgpu_shader_attribute(shader_builder, location, name, semantic, location);
        };
        if ((result = attribute(0, "position", "TEXCOORD")) != NKGPU_OK ||
            (result = attribute(1, "transform0", "TEXCOORD")) != NKGPU_OK ||
            (result = attribute(2, "transform1", "TEXCOORD")) != NKGPU_OK ||
            (result = attribute(3, "transform2", "TEXCOORD")) != NKGPU_OK ||
            (result = attribute(4, "transform3", "TEXCOORD")) != NKGPU_OK ||
            (result = attribute(5, "normal", "TEXCOORD")) != NKGPU_OK ||
            (result = attribute(6, "texcoord0", "TEXCOORD")) != NKGPU_OK ||
            (result = attribute(7, "color0", "TEXCOORD")) != NKGPU_OK ||
            (result = attribute(8, "highlight_tint", "TEXCOORD")) != NKGPU_OK ||
#if NKSCENE_REPEAT_BENCHMARK
            (bench::Visibility::device() &&
             ((result = attribute(9, "pick_color", "TEXCOORD")) != NKGPU_OK ||
              (result = nkgpu_shader_uniform_block(shader_builder, 4, NKGPU_SHADERSTAGE_VERTEX, 16)) != NKGPU_OK ||
              (result = nkgpu_shader_uniform(shader_builder, 4, 0, "visibility_params", NKGPU_UNIFORMTYPE_FLOAT4, 1)) != NKGPU_OK ||
              (result = nkgpu_shader_storage_buffer(shader_builder, 6, NKGPU_SHADERSTAGE_VERTEX, 1)) != NKGPU_OK)) ||
#endif
            (result = nkgpu_shader_uniform_block(shader_builder, 1, NKGPU_SHADERSTAGE_VERTEX,
                                                 sizeof(float) * 16)) != NKGPU_OK ||
            (result = nkgpu_shader_uniform(shader_builder, 1, 0, "view_params",
                                           NKGPU_UNIFORMTYPE_FLOAT4, 4)) != NKGPU_OK ||
            (result = nkgpu_shader_uniform_block(shader_builder, 0, NKGPU_SHADERSTAGE_FRAGMENT,
                                                 sizeof(MaterialUniformData))) != NKGPU_OK ||
            (result = nkgpu_shader_uniform(shader_builder, 0, 0, "material_uniforms",
                                           NKGPU_UNIFORMTYPE_FLOAT4, 4)) != NKGPU_OK ||
            (result = nkgpu_shader_uniform_block(shader_builder, 3, NKGPU_SHADERSTAGE_FRAGMENT,
                                                 sizeof(LightingUniformData))) != NKGPU_OK ||
            (result = nkgpu_shader_uniform(shader_builder, 3, 0, "lighting_uniforms",
                                           NKGPU_UNIFORMTYPE_FLOAT4,
                                           sizeof(LightingUniformData) / sizeof(std::array<float, 4>))) != NKGPU_OK ||
            (result = nkgpu_shader_texture(shader_builder, 0, 0, NKGPU_SHADERSTAGE_FRAGMENT,
                                           "base_color_texture_image_scene_sampler")) != NKGPU_OK ||
            (result = nkgpu_shader_texture(shader_builder, 1, 0, NKGPU_SHADERSTAGE_FRAGMENT,
                                           "metallic_roughness_texture_image_scene_sampler")) != NKGPU_OK ||
            (result = nkgpu_shader_texture(shader_builder, 2, 0, NKGPU_SHADERSTAGE_FRAGMENT,
                                           "normal_texture_image_scene_sampler")) != NKGPU_OK ||
            (result = nkgpu_shader_texture(shader_builder, 3, 0, NKGPU_SHADERSTAGE_FRAGMENT,
                                           "occlusion_texture_image_scene_sampler")) != NKGPU_OK ||
            (result = nkgpu_shader_texture(shader_builder, 4, 0, NKGPU_SHADERSTAGE_FRAGMENT,
                                           "emissive_texture_image_scene_sampler")) != NKGPU_OK ||
            (result = nkgpu_shader_texture(shader_builder, 5, 0, NKGPU_SHADERSTAGE_FRAGMENT,
                                           "ao_distance_texture_image_ao_sampler")) != NKGPU_OK ||
            (result = nkgpu_shader_uniform_block(shader_builder, 2, NKGPU_SHADERSTAGE_FRAGMENT,
                                                 sizeof(ClipUniformData))) != NKGPU_OK ||
            (result = nkgpu_shader_uniform(shader_builder, 2, 0, "clip_params",
                                           NKGPU_UNIFORMTYPE_FLOAT4,
                                           RenderPlan::max_clip_planes + 1)) != NKGPU_OK ||
            (result = nkgpu_shader_end(shader_builder, &state.shader)) != NKGPU_OK)
            return set_failure(state, stats, result);
    }

    nkgpu_pipeline_builder pipeline_builder{};
    if ((result = nkgpu_pipeline_begin(state.renderer, state.shader, vertex_stride,
                                       &pipeline_builder)) != NKGPU_OK)
        return set_failure(state, stats, result);
    if ((result = nkgpu_pipeline_attribute(pipeline_builder, 0, 0, 0, NKGPU_VERTEXFORMAT_FLOAT3)) !=
            NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 1, 1, 0, NKGPU_VERTEXFORMAT_FLOAT4)) !=
            NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 2, 1, sizeof(float) * 4,
                                           NKGPU_VERTEXFORMAT_FLOAT4)) != NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 3, 1, sizeof(float) * 8,
                                           NKGPU_VERTEXFORMAT_FLOAT4)) != NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 4, 1, sizeof(float) * 12,
                                           NKGPU_VERTEXFORMAT_FLOAT4)) != NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 5, 0, sizeof(float) * 3,
                                           NKGPU_VERTEXFORMAT_FLOAT3)) != NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 6, 0, sizeof(float) * 6,
                                           NKGPU_VERTEXFORMAT_FLOAT2)) != NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 7, 0, sizeof(float) * 8,
                                           NKGPU_VERTEXFORMAT_FLOAT4)) != NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 8, 1, sizeof(float) * 20,
                                           NKGPU_VERTEXFORMAT_FLOAT4)) != NKGPU_OK ||
#if NKSCENE_REPEAT_BENCHMARK
        (bench::Visibility::device() &&
         (result = nkgpu_pipeline_attribute(pipeline_builder, 9, 1, sizeof(float)*16, NKGPU_VERTEXFORMAT_FLOAT4)) != NKGPU_OK) ||
#endif
        (result = nkgpu_pipeline_vertex_buffer(pipeline_builder, 0, vertex_stride,
                                               NKGPU_VERTEXSTEP_PER_VERTEX, 1)) != NKGPU_OK ||
        (result = nkgpu_pipeline_vertex_buffer(pipeline_builder, 1, instance_stride,
                                               NKGPU_VERTEXSTEP_PER_INSTANCE, 1)) != NKGPU_OK ||
        (result = nkgpu_pipeline_primitive_type(pipeline_builder, NKGPU_PRIMITIVETYPE_TRIANGLES)) !=
            NKGPU_OK ||
        (indexed && (result = nkgpu_pipeline_index_type(pipeline_builder,
                                                        NKGPU_INDEXTYPE_UINT32)) != NKGPU_OK) ||
        (result = nkgpu_pipeline_depth_stencil(pipeline_builder, 1)) != NKGPU_OK ||
        (result = nkgpu_pipeline_cull_mode(pipeline_builder, NKGPU_CULLMODE_NONE, NKGPU_FACEWINDING_CCW)) != NKGPU_OK)
        return set_failure(state, stats, result);
    if (blended) {
        nkgpu_depth_state depth{};
        depth.enabled = 1;
        depth.compare = NKGPU_COMPAREFUNC_LESS_EQUAL;
        depth.write_enabled = 0;
        nkgpu_blend_state blend{};
        blend.enabled = 1;
        blend.src_rgb = NKGPU_BLENDFACTOR_SRC_ALPHA;
        blend.dst_rgb = NKGPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA;
        blend.op_rgb = NKGPU_BLENDOP_ADD;
        blend.src_alpha = NKGPU_BLENDFACTOR_ONE;
        blend.dst_alpha = NKGPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA;
        blend.op_alpha = NKGPU_BLENDOP_ADD;
        if ((result = nkgpu_pipeline_depth(pipeline_builder, &depth)) != NKGPU_OK ||
            (result = nkgpu_pipeline_blend(pipeline_builder, &blend)) != NKGPU_OK)
            return set_failure(state, stats, result);
    }
    if(cap_mode && ((result=cap_pipeline_state(pipeline_builder,cap_mode))!=NKGPU_OK ||
        (cap_mode!=3 && (result=nkgpu_pipeline_color_write_mask(pipeline_builder,NKGPU_COLORMASK_NONE))!=NKGPU_OK)))
        return set_failure(state,stats,result);
    if (samples > 1 && (result = nkgpu_pipeline_multisample(pipeline_builder, samples, 0)) != NKGPU_OK)
        return set_failure(state, stats, result);
    if ((result = nkgpu_pipeline_end(pipeline_builder, &pipeline)) != NKGPU_OK)
        return set_failure(state, stats, result);
    return true;
}

/* Binds this frame's visible-surface buffer, from which strokes and contours take their visibility. `by_depth` is set for
   the strokes of a part the buffer leaves out (a blended or masked material): they cannot match their own faces there. */
nkgpu_result apply_stroke_surfaces(GpuExecutorState &state, const RenderPlan &plan, bool by_depth) {
    StrokeSurfaceUniformData data;
    const auto space = surface_space(plan.view_projection());
    data.view_projection = plan.view_projection();
    data.unproject = space.unproject;
    data.axis = space.axis;
    data.viewport = {static_cast<float>(std::max(state.viewport_width, 1u)),
                     static_cast<float>(std::max(state.viewport_height, 1u)), by_depth ? 1.0f : 0.0f, 1.0e-6f};
    nkgpu_result result = NKGPU_OK;
#if NKSCENE_REPEAT_BENCHMARK
    if (render_internal::reference_edges && !by_depth) data.viewport[2] = -1.f;
#endif
    if ((result = nkgpu_apply_image(state.renderer, 0, state.pick_color)) != NKGPU_OK ||
        (result = nkgpu_apply_image(state.renderer, 1, state.surface_distances)) != NKGPU_OK ||
        (result = nkgpu_apply_image(state.renderer, 2, state.pick_subelement)) != NKGPU_OK ||
        (result = nkgpu_apply_sampler(state.renderer, 0, state.surface_sampler)) != NKGPU_OK)
        return result;
    return nkgpu_apply_uniform_data(state.renderer, 4, reinterpret_cast<const std::uint8_t *>(&data), sizeof(data));
}
bool ensure_stroke_pipeline(GpuExecutorState &state, GpuExecutionStats &stats, std::uint32_t samples, bool indexed) {
    auto &set = state.pipelines[pipeline_slot(samples)];
    auto &pipeline = indexed ? set.indexed_stroke : set.stroke;
    if (pipeline.id)
        return true;
    nkgpu_result result = NKGPU_OK;
    if (!state.surface_sampler.id &&
        (result = nkgpu_sampler_create(state.renderer, NKGPU_FILTER_NEAREST, NKGPU_FILTER_NEAREST,
                                       NKGPU_WRAP_CLAMP_TO_EDGE, NKGPU_WRAP_CLAMP_TO_EDGE, &state.surface_sampler)) != NKGPU_OK)
        return set_failure(state, stats, result);
    if (!state.stroke_shader.id) {
        const auto sources = render_internal::stroke_shader_sources(
            nkgpu_query_backend(state.renderer));
        if (!sources.vertex || !sources.fragment)
            return set_failure(state, stats, NKGPU_ERROR_UNSUPPORTED);
        nkgpu_shader_builder shader_builder{};
#if NKSCENE_REPEAT_BENCHMARK
        const auto vertex = bench::Visibility::device() ? shader_source::stroke_test_gl :
                            bench::Indirect::vertex_mask() ? shader_source::tile_vertex_gl : sources.vertex;
#else
        const auto vertex = sources.vertex;
#endif
        result = nkgpu_shader_begin(state.renderer, sources.language, vertex, sources.fragment, &shader_builder);
        if (result != NKGPU_OK)
            return set_failure(state, stats, result);
        const auto attribute = [&](std::uint32_t location, const char *name) {
            return nkgpu_shader_attribute(shader_builder, location, name, "TEXCOORD", location);
        };
        if ((result = nkgpu_shader_attribute(shader_builder, 0, "start_position", "TEXCOORD", 0)) != NKGPU_OK ||
            (result = nkgpu_shader_attribute(shader_builder, 1, "end_position", "TEXCOORD", 1)) != NKGPU_OK ||
            (result = nkgpu_shader_attribute(shader_builder, 2, "stroke_coordinate", "TEXCOORD", 2)) != NKGPU_OK ||
            (result = attribute(3, "transform0")) != NKGPU_OK ||
            (result = attribute(4, "transform1")) != NKGPU_OK ||
            (result = attribute(5, "transform2")) != NKGPU_OK ||
            (result = attribute(6, "transform3")) != NKGPU_OK ||
            (result = attribute(7, "stroke_step")) != NKGPU_OK ||
            (result = attribute(8, "pick_color")) != NKGPU_OK ||
            (result = attribute(9, "stroke_faces")) != NKGPU_OK ||
            (result = nkgpu_shader_uniform_block(shader_builder, 4, NKGPU_SHADERSTAGE_FRAGMENT,
                                                 sizeof(StrokeSurfaceUniformData))) != NKGPU_OK ||
            (result = nkgpu_shader_uniform(shader_builder, 4, 0, "surface_params",
                                           NKGPU_UNIFORMTYPE_FLOAT4, sizeof(StrokeSurfaceUniformData) / sizeof(std::array<float, 4>))) != NKGPU_OK ||
            (result = nkgpu_shader_texture(shader_builder, 0, 0, NKGPU_SHADERSTAGE_FRAGMENT,
                                           "pick_ids_texture_image_stroke_sampler")) != NKGPU_OK ||
            (result = nkgpu_shader_texture(shader_builder, 1, 0, NKGPU_SHADERSTAGE_FRAGMENT,
                                           "surface_distance_texture_image_stroke_sampler")) != NKGPU_OK ||
            (result = nkgpu_shader_texture(shader_builder, 2, 0, NKGPU_SHADERSTAGE_FRAGMENT,
                                           "pick_faces_texture_image_stroke_sampler")) != NKGPU_OK ||
            (result = nkgpu_shader_uniform_block(shader_builder, 1, NKGPU_SHADERSTAGE_VERTEX,
                                                 sizeof(float) * 16)) != NKGPU_OK ||
            (result = nkgpu_shader_uniform(shader_builder, 1, 0, "view_params",
                                           NKGPU_UNIFORMTYPE_FLOAT4, 4)) != NKGPU_OK ||
            (result = nkgpu_shader_uniform_block(shader_builder, 3, NKGPU_SHADERSTAGE_VERTEX,
                                                 sizeof(StrokeUniformData))) != NKGPU_OK ||
            (result = nkgpu_shader_uniform(shader_builder, 3, 0, "stroke_view_params",
                                           NKGPU_UNIFORMTYPE_FLOAT4, 1)) != NKGPU_OK ||
            (result = nkgpu_shader_uniform_block(shader_builder, 0, NKGPU_SHADERSTAGE_FRAGMENT,
                                                 sizeof(float) * 4)) != NKGPU_OK ||
            (result = nkgpu_shader_uniform(shader_builder, 0, 0, "stroke_color_params",
                                           NKGPU_UNIFORMTYPE_FLOAT4, 0)) != NKGPU_OK ||
            (result = nkgpu_shader_uniform_block(shader_builder, 2, NKGPU_SHADERSTAGE_FRAGMENT,
                                                 sizeof(ClipUniformData))) != NKGPU_OK ||
            (result = nkgpu_shader_uniform(shader_builder, 2, 0, "clip_params",
                                           NKGPU_UNIFORMTYPE_FLOAT4,
                                           RenderPlan::max_clip_planes + 1)) != NKGPU_OK ||
#if NKSCENE_REPEAT_BENCHMARK
            ((bench::Indirect::vertex_mask() || bench::Visibility::device()) &&
             (result = nkgpu_shader_storage_buffer(shader_builder, 3, NKGPU_SHADERSTAGE_VERTEX, 1)) != NKGPU_OK) ||
#endif
            (result = nkgpu_shader_end(shader_builder, &state.stroke_shader)) != NKGPU_OK)
            return set_failure(state, stats, result);
    }

    nkgpu_pipeline_builder pipeline_builder{};
    if ((result = nkgpu_pipeline_begin(state.renderer, state.stroke_shader, stroke_vertex_stride,
                                       &pipeline_builder)) != NKGPU_OK)
        return set_failure(state, stats, result);
    if ((result = nkgpu_pipeline_attribute(pipeline_builder, 0, 0, 0,
                                           NKGPU_VERTEXFORMAT_FLOAT3)) != NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 1, 0, sizeof(float) * 3,
                                           NKGPU_VERTEXFORMAT_FLOAT3)) != NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 2, 0, sizeof(float) * 6,
                                           NKGPU_VERTEXFORMAT_FLOAT2)) != NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 3, 1, 0,
                                           NKGPU_VERTEXFORMAT_FLOAT4)) != NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 4, 1, sizeof(float) * 4,
                                           NKGPU_VERTEXFORMAT_FLOAT4)) != NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 5, 1, sizeof(float) * 8,
                                           NKGPU_VERTEXFORMAT_FLOAT4)) != NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 6, 1, sizeof(float) * 12,
                                           NKGPU_VERTEXFORMAT_FLOAT4)) != NKGPU_OK ||
        (result = nkgpu_pipeline_vertex_buffer(pipeline_builder, 0, stroke_vertex_stride,
                                               NKGPU_VERTEXSTEP_PER_VERTEX, 1)) != NKGPU_OK ||
        (result = nkgpu_pipeline_vertex_buffer(pipeline_builder, 1, instance_stride,
                                               NKGPU_VERTEXSTEP_PER_INSTANCE, 1)) != NKGPU_OK ||
        (result = nkgpu_pipeline_primitive_type(pipeline_builder,
                                                NKGPU_PRIMITIVETYPE_TRIANGLES)) != NKGPU_OK)
        return set_failure(state, stats, result);

    if ((indexed && (result = nkgpu_pipeline_index_type(pipeline_builder, NKGPU_INDEXTYPE_UINT32)) != NKGPU_OK) ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 7, 0, offsetof(StrokeVertex, step),
                                           NKGPU_VERTEXFORMAT_FLOAT)) != NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 8, 1, offsetof(InstanceData, pick_color),
                                           NKGPU_VERTEXFORMAT_FLOAT4)) != NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 9, 0, offsetof(StrokeVertex, faces),
                                           NKGPU_VERTEXFORMAT_FLOAT2)) != NKGPU_OK)
        return set_failure(state, stats, result);
    if ((result = nkgpu_pipeline_cull_mode(pipeline_builder, NKGPU_CULLMODE_NONE,
                                           NKGPU_FACEWINDING_CCW)) != NKGPU_OK)
        return set_failure(state, stats, result);

    nkgpu_depth_state depth{};
    depth.enabled = 1;
    // Lines are decided by the visible-surface buffer in the shader, once per point on the edge for the whole ribbon.
    depth.compare = NKGPU_COMPAREFUNC_ALWAYS;
    depth.write_enabled = 0;
    nkgpu_blend_state blend{};
    blend.enabled = 1;
    blend.src_rgb = NKGPU_BLENDFACTOR_ONE;
    blend.dst_rgb = NKGPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA;
    blend.op_rgb = NKGPU_BLENDOP_ADD;
    blend.src_alpha = NKGPU_BLENDFACTOR_ONE;
    blend.dst_alpha = NKGPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA;
    blend.op_alpha = NKGPU_BLENDOP_ADD;
    if (samples == line_layer_samples) {
        if ((result = nkgpu_pipeline_depth_stencil(pipeline_builder, 0)) != NKGPU_OK ||
            (result = nkgpu_pipeline_color_target(pipeline_builder, 0, NKGPU_IMAGEFORMAT_RGBA8,
                                                  NKGPU_COLORMASK_RGBA, &blend)) != NKGPU_OK ||
            (result = nkgpu_pipeline_color_target(pipeline_builder, 1, NKGPU_IMAGEFORMAT_R8,
                                                  NKGPU_COLORMASK_RGBA, &blend)) != NKGPU_OK ||
            (result = nkgpu_pipeline_end(pipeline_builder, &pipeline)) != NKGPU_OK)
            return set_failure(state, stats, result);
        return true;
    }
    if ((result = nkgpu_pipeline_depth(pipeline_builder, &depth)) != NKGPU_OK ||
        (result = nkgpu_pipeline_blend(pipeline_builder, &blend)) != NKGPU_OK ||
        (result = nkgpu_pipeline_end(pipeline_builder, &pipeline)) != NKGPU_OK)
        return set_failure(state, stats, result);
    return true;
}

/*
 * A material draws in the blended pass when it asks for blending, or when it
 * is marked non-opaque and its base alpha is below one. Alpha alone never
 * moves an opaque-marked material out of the opaque pass, and mask materials
 * stay opaque and cut out in the shader.
 */
bool material_is_blended(const MaterialState &state) {
    if (state.alpha_mode == AlphaMode::Blend)
        return true;
    return !(state.flags & static_cast<std::uint32_t>(MaterialFlags::Opaque)) &&
           state.base_color[3] * state.opacity < 1.0f;
}

/* A blended surface with no base alpha contributes nothing at any fragment. */
bool material_is_invisible(const MaterialState &state) {
    return material_is_blended(state) && state.base_color[3] * state.opacity <= 0.0f;
}

/* Whether the visible-surface buffer holds this material's surfaces: blended and alpha-masked ones are left out, so
   their own edges cannot find their faces there and take their visibility from depth instead. */
bool material_in_surface_buffer(const MaterialState &state) {
    return !material_is_invisible(state) && !material_is_blended(state) && state.alpha_mode != AlphaMode::Mask;
}

std::array<float,4> stroke_color_for(const RenderPlan &plan,const MaterialResource *material) {
    const auto &studio=plan.studio_lighting();
    const auto &light = studio.edges_on_light, &dark = studio.edges_on_dark;
    if (studio.edge_contrast_luminance > 0.0f && material) {
        const auto linear = [](float value) {
            return value <= 0.04045f ? value / 12.92f : std::pow((value + 0.055f) / 1.055f, 2.4f);
        };
        const auto &base = material->state->base_color;
        const auto luminance = 0.2126f * linear(base[0]) + 0.7152f * linear(base[1]) + 0.0722f * linear(base[2]);
        if (luminance < studio.edge_contrast_luminance)
            return std::array<float, 4>{dark[0], dark[1], dark[2], 1.0f};
    }
    return std::array<float, 4>{light[0], light[1], light[2], 1.0f};
}

/* Whether any batch draws strokes. */
bool frame_has_strokes(const GpuExecutorState &state) {
    return std::any_of(state.batches.begin(), state.batches.end(), [](const auto &batch) {
        return batch.display_stroke_elements != 0;
    });
}

/* Whether the frame draws lines, strokes or section contours, which take their visibility from the visible-surface
   buffer. */
bool frame_has_lines(const GpuExecutorState &state, const RenderPlan &plan) {
    return frame_has_strokes(state) || !plan.clip_planes().empty();
}
bool ensure_surface_pipelines(GpuExecutorState &state, const SceneSnapshot &snapshot, std::uint32_t samples,
                              GpuExecutionStats &stats) {
    for (const auto &batch : state.batches) {
        const auto geometry = state.geometry_resources.find(batch.key.geometry);
        if (geometry == state.geometry_resources.end())
            continue;
        if (geometry->second.buffer) {
            const auto element_count = geometry->second.indexed ? geometry->second.index_count
                                                                 : geometry->second.vertex_count;
            const auto *material = snapshot.find_material(batch.key.material);
            const auto blended = material && material_is_blended(*material->state);
            if (element_count &&
                !ensure_pipeline(state, stats, geometry->second.indexed, blended, samples))
                return false;
            if (!geometry->second.indexed && !geometry->second.lods.empty() &&
                !ensure_pipeline(state, stats, true, blended, samples)) return false;
        }
    }
    return true;
}
bool ensure_pick_pipeline(GpuExecutorState &state, GpuExecutionStats &stats, int cap_mode, bool indexed) {
    auto &pipeline = cap_mode ? state.pick_caps[cap_mode-1] :
                     indexed ? state.visibility_pipeline : state.pick_pipeline;
    const bool stencil_only = cap_mode == 1 || cap_mode == 2;
    if (pipeline.id)
        return true;

    const auto sources =
        render_internal::scene_shader_sources(nkgpu_query_backend(state.renderer), true);
    if (!sources.vertex || !sources.fragment)
        return set_failure(state, stats, NKGPU_ERROR_UNSUPPORTED);

    nkgpu_result result = NKGPU_OK;
    if (!state.pick_shader.id) {
        nkgpu_shader_builder shader_builder{};
        result = nkgpu_shader_begin(state.renderer, sources.language, sources.vertex,
                                    sources.fragment, &shader_builder);
        if (result != NKGPU_OK)
            return set_failure(state, stats, result);
        const auto attribute = [&](std::uint32_t location, const char *name, const char *semantic) {
            return nkgpu_shader_attribute(shader_builder, location, name, semantic, location);
        };
        if ((result = attribute(0, "position", "TEXCOORD")) != NKGPU_OK ||
            (result = attribute(1, "transform0", "TEXCOORD")) != NKGPU_OK ||
            (result = attribute(2, "transform1", "TEXCOORD")) != NKGPU_OK ||
            (result = attribute(3, "transform2", "TEXCOORD")) != NKGPU_OK ||
            (result = attribute(4, "transform3", "TEXCOORD")) != NKGPU_OK ||
            (result = attribute(5, "pick_color", "TEXCOORD")) != NKGPU_OK ||
            (result = attribute(6, "face_id", "TEXCOORD")) != NKGPU_OK ||
            (result = attribute(7, "face_subelement", "TEXCOORD")) != NKGPU_OK ||
            (result = nkgpu_shader_uniform_block(shader_builder, 1, NKGPU_SHADERSTAGE_VERTEX,
                                                 sizeof(float) * 16)) != NKGPU_OK ||
            (result = nkgpu_shader_uniform(shader_builder, 1, 0, "view_params",
                                           NKGPU_UNIFORMTYPE_FLOAT4, 4)) != NKGPU_OK ||
            (result = nkgpu_shader_uniform_block(shader_builder, 0, NKGPU_SHADERSTAGE_FRAGMENT,
                                                 sizeof(PickOutputUniformData))) != NKGPU_OK ||
            (result = nkgpu_shader_uniform(shader_builder, 0, 0, "pick_output_params",
                                           NKGPU_UNIFORMTYPE_FLOAT4, 2)) != NKGPU_OK ||
            (result = nkgpu_shader_uniform_block(shader_builder, 2, NKGPU_SHADERSTAGE_FRAGMENT,
                                                 sizeof(ClipUniformData))) != NKGPU_OK ||
            (result = nkgpu_shader_uniform(shader_builder, 2, 0, "clip_params",
                                           NKGPU_UNIFORMTYPE_FLOAT4,
                                           RenderPlan::max_clip_planes + 1)) != NKGPU_OK ||
            (result = nkgpu_shader_end(shader_builder, &state.pick_shader)) != NKGPU_OK)
            return set_failure(state, stats, result);
    }

    nkgpu_pipeline_builder pipeline_builder{};
    if ((result = nkgpu_pipeline_begin(state.renderer, state.pick_shader, pick_vertex_stride,
                                       &pipeline_builder)) != NKGPU_OK ||
        (indexed && (result = nkgpu_pipeline_index_type(pipeline_builder, NKGPU_INDEXTYPE_UINT32)) != NKGPU_OK))
        return set_failure(state, stats, result);
    if ((result = nkgpu_pipeline_attribute(pipeline_builder, 0, 0, 0, NKGPU_VERTEXFORMAT_FLOAT3)) !=
            NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 6, 0, sizeof(float) * 3,
                                           NKGPU_VERTEXFORMAT_FLOAT)) != NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 7, 0, offsetof(PickVertex, subelement),
                                           NKGPU_VERTEXFORMAT_FLOAT)) != NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 1, 1, 0, NKGPU_VERTEXFORMAT_FLOAT4)) !=
            NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 2, 1, sizeof(float) * 4,
                                           NKGPU_VERTEXFORMAT_FLOAT4)) != NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 3, 1, sizeof(float) * 8,
                                           NKGPU_VERTEXFORMAT_FLOAT4)) != NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 4, 1, sizeof(float) * 12,
                                           NKGPU_VERTEXFORMAT_FLOAT4)) != NKGPU_OK ||
        (result = nkgpu_pipeline_attribute(pipeline_builder, 5, 1, sizeof(float) * 16,
                                           NKGPU_VERTEXFORMAT_FLOAT4)) != NKGPU_OK ||
        (result = nkgpu_pipeline_vertex_buffer(pipeline_builder, 0, pick_vertex_stride,
                                               NKGPU_VERTEXSTEP_PER_VERTEX, 1)) != NKGPU_OK ||
        (result = nkgpu_pipeline_vertex_buffer(pipeline_builder, 1, instance_stride,
                                               NKGPU_VERTEXSTEP_PER_INSTANCE, 1)) != NKGPU_OK ||
        (result = nkgpu_pipeline_primitive_type(pipeline_builder, NKGPU_PRIMITIVETYPE_TRIANGLES)) !=
            NKGPU_OK ||
        (result = nkgpu_pipeline_depth_stencil(pipeline_builder, 1)) != NKGPU_OK ||
        (result = nkgpu_pipeline_cull_mode(pipeline_builder, NKGPU_CULLMODE_NONE, NKGPU_FACEWINDING_CCW)) != NKGPU_OK ||
        // Stencil clear and parity steps of a cap write no colour to any target: the part id, subelement and
        // position must keep the cap or surface already drawn there.
        (result = nkgpu_pipeline_color_target(pipeline_builder, 0, NKGPU_IMAGEFORMAT_RGBA8,
                                              stencil_only ? NKGPU_COLORMASK_NONE : NKGPU_COLORMASK_RGBA, nullptr)) != NKGPU_OK ||
        (result = nkgpu_pipeline_color_target(pipeline_builder, 1, NKGPU_IMAGEFORMAT_RGBA8,
                                              stencil_only ? NKGPU_COLORMASK_NONE : NKGPU_COLORMASK_RGBA, nullptr)) != NKGPU_OK ||
        (result = nkgpu_pipeline_color_target(pipeline_builder, 2,
                                              NKGPU_IMAGEFORMAT_R32F,
                                              stencil_only ? NKGPU_COLORMASK_NONE : NKGPU_COLORMASK_R, nullptr)) != NKGPU_OK ||
        (cap_mode && (result=cap_pipeline_state(pipeline_builder,cap_mode))!=NKGPU_OK) ||
        (result = nkgpu_pipeline_end(pipeline_builder, &pipeline)) != NKGPU_OK)
        return set_failure(state, stats, result);
    return true;
}
bool ensure_pick_targets(GpuExecutorState &state, std::uint32_t width, std::uint32_t height,
                         GpuExecutionStats &stats) {
    if (state.pick_color.id && state.pick_subelement.id && state.surface_distances.id &&
        state.pick_width == width && state.pick_height == height)
        return true;
    if (state.pick_color.id)
        (void)nkgpu_image_destroy(state.renderer, state.pick_color);
    if (state.pick_subelement.id)
        (void)nkgpu_image_destroy(state.renderer, state.pick_subelement);
    if (state.surface_distances.id)
        (void)nkgpu_image_destroy(state.renderer, state.surface_distances);
    if (state.pick_depth.id)
        (void)nkgpu_image_destroy(state.renderer, state.pick_depth);
    state.pick_color = {};
    state.pick_subelement = {};
    state.surface_distances = {};
    state.pick_depth = {};

    nkgpu_image_desc color{};
    color.struct_size = sizeof(color);
    color.width = width;
    color.height = height;
    color.format = NKGPU_IMAGEFORMAT_RGBA8;
    // Sampled by the screen-space edge pass as well as read back by picking.
    color.usage = NKGPU_IMAGE_RENDER_TARGET | NKGPU_IMAGE_SAMPLED;
    color.mip_count = 1;
    color.sample_count = 1;
    color.layer_count = 1;
    auto result = nkgpu_image_create_desc(state.renderer, &color, &state.pick_color);
    if (result != NKGPU_OK)
        return set_failure(state, stats, result);

    result = nkgpu_image_create_desc(state.renderer, &color, &state.pick_subelement);
    if (result != NKGPU_OK) {
        (void)nkgpu_image_destroy(state.renderer, state.pick_color);
        state.pick_color = {};
        return set_failure(state, stats, result);
    }

    nkgpu_image_desc depth_value = color;
    depth_value.format = NKGPU_IMAGEFORMAT_R32F;
    depth_value.usage |= NKGPU_IMAGE_SAMPLED;
    result = nkgpu_image_create_desc(state.renderer, &depth_value, &state.surface_distances);
    if (result != NKGPU_OK) {
        (void)nkgpu_image_destroy(state.renderer, state.pick_color);
        (void)nkgpu_image_destroy(state.renderer, state.pick_subelement);
        state.pick_color = {};
        state.pick_subelement = {};
        return set_failure(state, stats, result);
    }

    nkgpu_image_desc depth{};
    depth.struct_size = sizeof(depth);
    depth.width = width;
    depth.height = height;
    depth.format = kSceneDepthFormat;
    depth.usage = NKGPU_IMAGE_DEPTH_STENCIL;
    depth.mip_count = 1;
    depth.sample_count = 1;
    depth.layer_count = 1;
    result = nkgpu_image_create_desc(state.renderer, &depth, &state.pick_depth);
    if (result != NKGPU_OK) {
        (void)nkgpu_image_destroy(state.renderer, state.pick_color);
        (void)nkgpu_image_destroy(state.renderer, state.pick_subelement);
        (void)nkgpu_image_destroy(state.renderer, state.surface_distances);
        state.pick_color = {};
        state.pick_subelement = {};
        state.surface_distances = {};
        return set_failure(state, stats, result);
    }
    state.pick_width = width;
    state.pick_height = height;
    return true;
}

/*
 * The capture targets for one sample count. With more than one sample the scene
 * renders into a multisampled color image that resolves into capture_color,
 * which stays single-sample because it is what post-processing samples and what
 * the caller receives.
 */
bool ensure_capture_targets(GpuExecutorState &state, std::uint32_t width, std::uint32_t height,
                            std::uint32_t samples, GpuExecutionStats &stats) {
    if (state.capture_color.id && state.capture_depth.id && state.capture_width == width &&
        state.capture_height == height && state.capture_samples == samples &&
        (samples <= 1 || state.capture_msaa_color.id))
        return true;
    for (auto *image : {&state.capture_color, &state.capture_depth, &state.capture_msaa_color}) {
        if (image->id)
            (void)nkgpu_image_destroy(state.renderer, *image);
        *image = {};
    }
    const auto discard_targets = [&]() {
        for (auto *image : {&state.capture_color, &state.capture_depth, &state.capture_msaa_color}) {
            if (image->id)
                (void)nkgpu_image_destroy(state.renderer, *image);
            *image = {};
        }
    };

    nkgpu_image_desc color{};
    color.struct_size = sizeof(color);
    color.width = width;
    color.height = height;
    color.format = NKGPU_IMAGEFORMAT_RGBA8;
    /* The first pass is also sampled by the optional post-processing pass. */
    color.usage = NKGPU_IMAGE_RENDER_TARGET | NKGPU_IMAGE_SAMPLED;
    color.mip_count = 1;
    color.sample_count = 1;
    color.layer_count = 1;
    auto result = nkgpu_image_create_desc(state.renderer, &color, &state.capture_color);
    if (result != NKGPU_OK)
        return set_failure(state, stats, result);

    nkgpu_image_desc depth{};
    depth.struct_size = sizeof(depth);
    depth.width = width;
    depth.height = height;
    depth.format = kSceneDepthFormat;
    depth.usage = NKGPU_IMAGE_DEPTH_STENCIL;
    depth.mip_count = 1;
    depth.sample_count = samples;
    depth.layer_count = 1;
    result = nkgpu_image_create_desc(state.renderer, &depth, &state.capture_depth);
    if (result != NKGPU_OK) {
        discard_targets();
        return set_failure(state, stats, result);
    }

    if (samples > 1) {
        nkgpu_image_desc multisampled = color;
        multisampled.usage = NKGPU_IMAGE_RENDER_TARGET;
        multisampled.sample_count = samples;
        result = nkgpu_image_create_desc(state.renderer, &multisampled, &state.capture_msaa_color);
        if (result != NKGPU_OK) {
            discard_targets();
            return set_failure(state, stats, result);
        }
    }
    state.capture_width = width;
    state.capture_height = height;
    state.capture_samples = samples;
    return true;
}

/*
 * The largest sample count up to `requested` that the GPU can render and resolve
 * for both capture formats, or 1. Counts are powers of two.
 */
std::uint32_t supported_samples(GpuExecutorState &state, std::uint32_t requested) {
    if (requested <= 1 || !state.renderer.id)
        return 1;
    nkgpu_features features{};
    features.struct_size = sizeof(features);
    nkgpu_image_format_support color{}, depth{};
    color.struct_size = sizeof(color);
    depth.struct_size = sizeof(depth);
    if (nkgpu_query_features(state.renderer, &features) != NKGPU_OK ||
        nkgpu_query_image_format_support(state.renderer, NKGPU_IMAGEFORMAT_RGBA8, &color) != NKGPU_OK ||
        nkgpu_query_image_format_support(state.renderer, kSceneDepthFormat, &depth) !=
            NKGPU_OK ||
        !color.multisample || !depth.multisample)
        return 1;
    const auto limit = std::min(requested, features.max_samples);
    for (const std::uint32_t candidate : {16u, 8u, 4u, 2u})
        if (candidate <= limit)
            return candidate;
    return 1;
}

/* The sample count capture passes use now, resolved once per requested count and renderer. */
std::uint32_t resolve_samples(GpuExecutorState &state) {
    if (state.samples_resolved)
        return state.effective_samples;
    state.effective_samples = supported_samples(state, state.requested_samples);
    state.samples_resolved = state.renderer.id != 0;
    return state.effective_samples;
}

/* Drops the multisampled pipelines when they were built for another sample count. */
void sync_msaa_pipelines(GpuExecutorState &state, std::uint32_t samples) {
    if (samples <= 1 || state.msaa_pipeline_samples == samples)
        return;
    state.destroy_pass_pipelines(state.pipelines[1]);
    state.msaa_pipeline_samples = samples;
}
bool ensure_postprocess_target(GpuExecutorState &state, std::uint32_t width, std::uint32_t height,
                               GpuExecutionStats &stats) {
    if (state.postprocess_color.id && state.postprocess_width == width &&
        state.postprocess_height == height)
        return true;

    if (state.postprocess_color.id)
        (void)nkgpu_image_destroy(state.renderer, state.postprocess_color);
    state.postprocess_color = {};

    nkgpu_image_desc color{};
    color.struct_size = sizeof(color);
    color.width = width;
    color.height = height;
    color.format = NKGPU_IMAGEFORMAT_RGBA8;
    color.usage = NKGPU_IMAGE_RENDER_TARGET;
    color.mip_count = 1;
    color.sample_count = 1;
    color.layer_count = 1;
    const auto result = nkgpu_image_create_desc(state.renderer, &color, &state.postprocess_color);
    if (result != NKGPU_OK)
        return set_failure(state, stats, result);
    state.postprocess_width = width;
    state.postprocess_height = height;
    return true;
}
void destroy_postprocess_pipeline_resources(GpuExecutorState &state) noexcept {
    /* Pipeline construction is multi-step. If one step fails, discard every
     * resource created by the attempt so a later CPU fallback or retry does
     * not inherit a half-initialized GPU state. */
    if (state.renderer.id && state.postprocess_sampler.id)
        (void)nkgpu_sampler_destroy(state.renderer, state.postprocess_sampler);
    if (state.renderer.id && state.postprocess_pipeline.id)
        (void)nkgpu_pipeline_destroy(state.renderer, state.postprocess_pipeline);
    if (state.renderer.id && state.postprocess_shader.id)
        (void)nkgpu_shader_destroy(state.renderer, state.postprocess_shader);
    if (state.renderer.id && state.postprocess_vertex_buffer.id)
        (void)nkgpu_buffer_destroy(state.renderer, state.postprocess_vertex_buffer);
    state.postprocess_sampler = {};
    state.postprocess_pipeline = {};
    state.postprocess_shader = {};
    state.postprocess_vertex_buffer = {};
}
bool ensure_postprocess_pipeline(GpuExecutorState &state, GpuExecutionStats &stats) {
    if (state.postprocess_pipeline.id)
        return true;

    const auto sources = render_internal::post_process_shader_sources(
        nkgpu_query_backend(state.renderer));
    if (!sources.vertex || !sources.fragment)
        return set_failure(state, stats, NKGPU_ERROR_UNSUPPORTED);

    const auto fail_setup = [&](nkgpu_result failure) {
        destroy_postprocess_pipeline_resources(state);
        return set_failure(state, stats, failure);
    };

    nkgpu_result result = NKGPU_OK;
    if (!state.postprocess_vertex_buffer.id) {
        constexpr float fullscreen_triangle[] = {
            -1.0f, -1.0f,
            3.0f,  -1.0f,
            -1.0f, 3.0f};
        result = nkgpu_buffer_create(
            state.renderer, reinterpret_cast<const std::uint8_t *>(fullscreen_triangle),
            sizeof(fullscreen_triangle), &state.postprocess_vertex_buffer);
        if (result != NKGPU_OK)
            return fail_setup(result);
    }
    if (!state.postprocess_shader.id) {
        nkgpu_shader_builder shader_builder{};
        result = nkgpu_shader_begin(state.renderer, sources.language, sources.vertex,
                                    sources.fragment, &shader_builder);
        if (result != NKGPU_OK)
            return fail_setup(result);
        if ((result = nkgpu_shader_attribute(shader_builder, 0, "position", "TEXCOORD", 0)) !=
                NKGPU_OK ||
            (result = nkgpu_shader_uniform_block(
                 shader_builder, 0, NKGPU_SHADERSTAGE_FRAGMENT,
                 sizeof(float) * 8)) != NKGPU_OK ||
            (result = nkgpu_shader_uniform(shader_builder, 0, 0, "postprocess_params",
                                           NKGPU_UNIFORMTYPE_FLOAT4, 2)) != NKGPU_OK ||
            (result = nkgpu_shader_uniform_block(
                 shader_builder, 1, NKGPU_SHADERSTAGE_FRAGMENT,
                 sizeof(std::int32_t) * 4)) != NKGPU_OK ||
            (result = nkgpu_shader_uniform(shader_builder, 1, 0, "postprocess_random",
                                           NKGPU_UNIFORMTYPE_INT4, 0)) != NKGPU_OK ||
            (result = nkgpu_shader_texture(shader_builder, 0, 0, NKGPU_SHADERSTAGE_FRAGMENT,
                                           "source_image_image_postprocess_sampler")) != NKGPU_OK ||
            (result = nkgpu_shader_end(shader_builder, &state.postprocess_shader)) != NKGPU_OK)
            return fail_setup(result);
    }

    nkgpu_pipeline_builder pipeline_builder{};
    if ((result = nkgpu_pipeline_begin(state.renderer, state.postprocess_shader,
                                       sizeof(float) * 2,
                                       &pipeline_builder)) != NKGPU_OK)
        return fail_setup(result);
    if ((result = nkgpu_pipeline_attribute(pipeline_builder, 0, 0, 0,
                                           NKGPU_VERTEXFORMAT_FLOAT2)) != NKGPU_OK ||
        (result = nkgpu_pipeline_vertex_buffer(pipeline_builder, 0, sizeof(float) * 2,
                                               NKGPU_VERTEXSTEP_PER_VERTEX, 1)) != NKGPU_OK ||
        (result = nkgpu_pipeline_primitive_type(pipeline_builder,
                                                NKGPU_PRIMITIVETYPE_TRIANGLES)) != NKGPU_OK ||
        (result = nkgpu_pipeline_depth_stencil(pipeline_builder, 0)) != NKGPU_OK ||
        (result = nkgpu_pipeline_color_target(pipeline_builder, 0, NKGPU_IMAGEFORMAT_RGBA8,
                                              NKGPU_COLORMASK_RGBA, nullptr)) != NKGPU_OK ||
        (result = nkgpu_pipeline_end(pipeline_builder, &state.postprocess_pipeline)) != NKGPU_OK)
        return fail_setup(result);

    /* Match the CPU reference's nearest-neighbour distortion lookup. */
    result = nkgpu_sampler_create(state.renderer, NKGPU_FILTER_NEAREST, NKGPU_FILTER_NEAREST,
                                  NKGPU_WRAP_CLAMP_TO_EDGE, NKGPU_WRAP_CLAMP_TO_EDGE,
                                  &state.postprocess_sampler);
    if (result != NKGPU_OK)
        return fail_setup(result);
    return true;
}

/* The largest share of a small area lines may cover (app/plans/EDGE_DENSITY.md): above it, they lighten together. */
bool ensure_line_layer(GpuExecutorState &state, std::uint32_t width, std::uint32_t height, GpuExecutionStats &stats) {
    nkgpu_result result = NKGPU_OK;
    if (!state.line_layer.id || !state.outline_layer.id || state.line_layer_width != width || state.line_layer_height != height) {
        for (auto *image : {&state.line_layer, &state.outline_layer}) {
            if (image->id) (void)nkgpu_image_destroy(state.renderer, *image);
            *image = {};
        }
        nkgpu_image_desc layer{};
        layer.struct_size = sizeof(layer);
        layer.width = width;
        layer.height = height;
        layer.format = NKGPU_IMAGEFORMAT_RGBA8;
        layer.usage = NKGPU_IMAGE_RENDER_TARGET | NKGPU_IMAGE_SAMPLED;
        layer.mip_count = layer.sample_count = layer.layer_count = 1;
        if ((result = nkgpu_image_create_desc(state.renderer, &layer, &state.line_layer)) != NKGPU_OK)
            return set_failure(state, stats, result);
        layer.format = NKGPU_IMAGEFORMAT_R8;
        if ((result = nkgpu_image_create_desc(state.renderer, &layer, &state.outline_layer)) != NKGPU_OK)
            return set_failure(state, stats, result);
        state.line_layer_width = width;
        state.line_layer_height = height;
    }
    if (!state.lines_sampler.id &&
        (result = nkgpu_sampler_create(state.renderer, NKGPU_FILTER_LINEAR, NKGPU_FILTER_LINEAR,
                                       NKGPU_WRAP_CLAMP_TO_EDGE, NKGPU_WRAP_CLAMP_TO_EDGE,
                                       &state.lines_sampler)) != NKGPU_OK)
        return set_failure(state, stats, result);
    if (!state.lines_vertex_buffer.id) {
        constexpr float fullscreen_triangle[] = {-1.0f, -1.0f, 3.0f, -1.0f, -1.0f, 3.0f};
        if ((result = nkgpu_buffer_create(state.renderer, reinterpret_cast<const std::uint8_t *>(fullscreen_triangle),
                                          sizeof(fullscreen_triangle), &state.lines_vertex_buffer)) != NKGPU_OK)
            return set_failure(state, stats, result);
    }
    if (!state.lines_shader.id) {
        const auto sources = render_internal::lines_shader_sources(nkgpu_query_backend(state.renderer));
        if (!sources.vertex || !sources.fragment)
            return set_failure(state, stats, NKGPU_ERROR_UNSUPPORTED);
        nkgpu_shader_builder builder{};
        if ((result = nkgpu_shader_begin(state.renderer, sources.language, sources.vertex, sources.fragment,
                                         &builder)) != NKGPU_OK ||
            (result = nkgpu_shader_attribute(builder, 0, "position", "TEXCOORD", 0)) != NKGPU_OK ||
            (result = nkgpu_shader_uniform_block(builder, 0, NKGPU_SHADERSTAGE_FRAGMENT, sizeof(float) * 4)) != NKGPU_OK ||
            (result = nkgpu_shader_uniform(builder, 0, 0, "lines_uniforms", NKGPU_UNIFORMTYPE_FLOAT4, 0)) != NKGPU_OK ||
            (result = nkgpu_shader_texture(builder, 0, 0, NKGPU_SHADERSTAGE_FRAGMENT,
                                           "line_layer_image_lines_sampler")) != NKGPU_OK ||
            (result = nkgpu_shader_texture(builder, 1, 0, NKGPU_SHADERSTAGE_FRAGMENT,
                                           "outline_layer_image_lines_sampler")) != NKGPU_OK ||
            (result = nkgpu_shader_end(builder, &state.lines_shader)) != NKGPU_OK)
            return set_failure(state, stats, result);
    }
    if (!state.lines_pipeline.id) {
        nkgpu_blend_state blend{};
        blend.enabled = 1;
        blend.src_rgb = blend.src_alpha = NKGPU_BLENDFACTOR_ONE;
        blend.dst_rgb = blend.dst_alpha = NKGPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA;
        blend.op_rgb = blend.op_alpha = NKGPU_BLENDOP_ADD;
        nkgpu_pipeline_builder builder{};
        if ((result = nkgpu_pipeline_begin(state.renderer, state.lines_shader, sizeof(float) * 2, &builder)) != NKGPU_OK ||
            (result = nkgpu_pipeline_attribute(builder, 0, 0, 0, NKGPU_VERTEXFORMAT_FLOAT2)) != NKGPU_OK ||
            (result = nkgpu_pipeline_vertex_buffer(builder, 0, sizeof(float) * 2, NKGPU_VERTEXSTEP_PER_VERTEX, 1)) !=
                NKGPU_OK ||
            (result = nkgpu_pipeline_primitive_type(builder, NKGPU_PRIMITIVETYPE_TRIANGLES)) != NKGPU_OK ||
            (result = nkgpu_pipeline_depth_stencil(builder, 0)) != NKGPU_OK ||
            (result = nkgpu_pipeline_color_target(builder, 0, NKGPU_IMAGEFORMAT_RGBA8, NKGPU_COLORMASK_RGBA, &blend)) !=
                NKGPU_OK ||
            (result = nkgpu_pipeline_end(builder, &state.lines_pipeline)) != NKGPU_OK)
            return set_failure(state, stats, result);
    }
    return ensure_stroke_pipeline(state, stats, line_layer_samples, indexed_strokes());
}
bool ensure_workplane_pipeline(GpuExecutorState &state, GpuExecutionStats &stats, std::uint32_t samples) {
    auto &pipeline = state.pipelines[pipeline_slot(samples)].workplane;
    if (pipeline.id)
        return true;
    nkgpu_result result = NKGPU_OK;
    if (!state.workplane_shader.id) {
        const auto sources = render_internal::workplane_shader_sources(
            nkgpu_query_backend(state.renderer));
        if (!sources.vertex || !sources.fragment)
            return set_failure(state, stats, NKGPU_ERROR_UNSUPPORTED);
        constexpr float triangle[] = {-1.0f, -1.0f, 3.0f, -1.0f, -1.0f, 3.0f};
        result = nkgpu_buffer_create(state.renderer,
            reinterpret_cast<const std::uint8_t *>(triangle), sizeof(triangle),
            &state.workplane_vertex_buffer);
        if (result != NKGPU_OK)
            return set_failure(state, stats, result);
        nkgpu_shader_builder shader_builder{};
        if ((result = nkgpu_shader_begin(state.renderer, sources.language, sources.vertex,
                                        sources.fragment, &shader_builder)) != NKGPU_OK)
            return set_failure(state, stats, result);
        if ((result = nkgpu_shader_attribute(shader_builder, 0, "position", "TEXCOORD", 0)) !=
            NKGPU_OK)
            return set_failure(state, stats, result);
        if ((result = nkgpu_shader_uniform_block(shader_builder, 0, NKGPU_SHADERSTAGE_FRAGMENT,
                                                sizeof(WorkplaneUniformData))) != NKGPU_OK)
            return set_failure(state, stats, result);
        if ((result = nkgpu_shader_uniform(shader_builder, 0, 0, "grid_params",
                                           NKGPU_UNIFORMTYPE_FLOAT4, 4)) != NKGPU_OK)
            return set_failure(state, stats, result);
        if ((result = nkgpu_shader_end(shader_builder, &state.workplane_shader)) != NKGPU_OK)
            return set_failure(state, stats, result);
    }
    nkgpu_pipeline_builder pipeline_builder{};
    if ((result = nkgpu_pipeline_begin(state.renderer, state.workplane_shader,
                                       sizeof(float) * 2, &pipeline_builder)) != NKGPU_OK)
        return set_failure(state, stats, result);
    nkgpu_blend_state blend{};
    blend.enabled = 1;
    blend.src_rgb = NKGPU_BLENDFACTOR_ONE;
    blend.dst_rgb = NKGPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA;
    blend.op_rgb = NKGPU_BLENDOP_ADD;
    blend.src_alpha = NKGPU_BLENDFACTOR_ONE;
    blend.dst_alpha = NKGPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA;
    blend.op_alpha = NKGPU_BLENDOP_ADD;
    nkgpu_depth_state grid_depth{};
    grid_depth.enabled = 1;
    grid_depth.compare = NKGPU_COMPAREFUNC_ALWAYS;
    grid_depth.write_enabled = 0;
    if ((result = nkgpu_pipeline_attribute(pipeline_builder, 0, 0, 0,
                                           NKGPU_VERTEXFORMAT_FLOAT2)) != NKGPU_OK ||
        (result = nkgpu_pipeline_vertex_buffer(pipeline_builder, 0, sizeof(float) * 2,
                                               NKGPU_VERTEXSTEP_PER_VERTEX, 1)) != NKGPU_OK ||
        (result = nkgpu_pipeline_primitive_type(pipeline_builder,
                                                NKGPU_PRIMITIVETYPE_TRIANGLES)) != NKGPU_OK ||
        (result = nkgpu_pipeline_depth_stencil(pipeline_builder, 1)) != NKGPU_OK ||
        (result = nkgpu_pipeline_depth(pipeline_builder, &grid_depth)) != NKGPU_OK ||
        (result = nkgpu_pipeline_color_target(pipeline_builder, 0, NKGPU_IMAGEFORMAT_RGBA8,
                                              NKGPU_COLORMASK_RGBA, nullptr)) != NKGPU_OK ||
        (result = nkgpu_pipeline_blend(pipeline_builder, &blend)) != NKGPU_OK)
        return set_failure(state, stats, result);
    if (samples > 1 && (result = nkgpu_pipeline_multisample(pipeline_builder, samples, 0)) != NKGPU_OK)
        return set_failure(state, stats, result);
    if ((result = nkgpu_pipeline_end(pipeline_builder, &pipeline)) != NKGPU_OK)
        return set_failure(state, stats, result);
    return true;
}


} // namespace nkscene
