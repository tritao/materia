#include "gpu_executor_internal.hpp"
#if NKSCENE_REPEAT_BENCHMARK
#include "../bench/repeat_scene.hpp"
#endif
#include "scene_shader_sources.hpp"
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

struct NativeKitGpuExecutor::State : GpuExecutorState {
    using GpuExecutorState::GpuExecutorState;
};

struct GpuPickRequest::State {
    nkgpu_renderer renderer{};
    nkgpu_readback color_readback{};
    nkgpu_readback subelement_readback{};
    nkgpu_readback distance_readback{};
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::uint32_t x = 0;
    std::uint32_t y = 0;
    std::uint64_t snapshot_revision = 0;
    std::uint64_t plan_source_revision = 0;
    std::uint64_t plan_view_signature = 0;
    std::uint32_t state = NKS_RENDER_PICK_PENDING;
    nkgpu_result error = NKGPU_OK;
    PickResult result;

    ~State() {
        if (!renderer.id)
            return;
        if (color_readback.id)
            (void)nkgpu_readback_destroy(renderer, color_readback);
        if (subelement_readback.id)
            (void)nkgpu_readback_destroy(renderer, subelement_readback);
        if (distance_readback.id)
            (void)nkgpu_readback_destroy(renderer, distance_readback);
    }
};

GpuPickRequest::~GpuPickRequest() = default;
GpuPickRequest::GpuPickRequest(GpuPickRequest &&) noexcept = default;
GpuPickRequest &GpuPickRequest::operator=(GpuPickRequest &&) noexcept = default;


NativeKitGpuExecutor::NativeKitGpuExecutor() : state_(std::make_unique<State>()) {}

NativeKitGpuExecutor::NativeKitGpuExecutor(nkgpu_renderer renderer)
    : state_(std::make_unique<State>()) {
    state_->renderer = renderer;
}

NativeKitGpuExecutor::~NativeKitGpuExecutor() = default;

NativeKitGpuExecutor::NativeKitGpuExecutor(NativeKitGpuExecutor &&) noexcept = default;

NativeKitGpuExecutor &NativeKitGpuExecutor::operator=(NativeKitGpuExecutor &&) noexcept = default;

void NativeKitGpuExecutor::set_renderer(nkgpu_renderer renderer) noexcept {
    if (state_->renderer.id == renderer.id)
        return;
    state_->release_gpu();
    state_->renderer = renderer;
    state_->last_result = NKGPU_OK;
}

std::uint32_t NativeKitGpuExecutor::set_sample_count(std::uint32_t requested) {
    requested = requested == 0 ? 1 : requested;
    // An unchanged request keeps what the GPU was asked about it; each render-image step repeats it.
    if (requested != state_->requested_samples) {
        state_->requested_samples = requested;
        state_->samples_resolved = false;
    }
    return resolve_samples(*state_);
}

void NativeKitGpuExecutor::set_surface_multi_draw(bool enabled) {
    state_->merging.enabled = enabled;
}

void NativeKitGpuExecutor::set_skip_hidden(bool enabled) {
    state_->hiding.enabled = enabled;
}

std::uint32_t NativeKitGpuExecutor::sample_count() {
    return resolve_samples(*state_);
}

std::uint32_t NativeKitGpuExecutor::max_sample_count() {
    return supported_samples(*state_, 16);
}

nkgpu_renderer NativeKitGpuExecutor::renderer() const noexcept {
    return state_->renderer;
}

nkgpu_result NativeKitGpuExecutor::last_result() const noexcept {
    return state_->last_result;
}

bool NativeKitGpuExecutor::synchronize(const RenderPlan &plan, const SceneSnapshot &snapshot,
                                       GpuExecutionStats &stats) {
    state_->last_result = NKGPU_OK;
    // Merging decides how the geometry below is laid out.
    (void)state_->merges_draws();

    struct DeltaWork {
        bool full_rebuild = false;
        bool layout_changed = false;
        bool resource_delta_complete = true;
        std::vector<NodeId> transforms;
        std::vector<NodeId> layout_nodes;
        std::vector<GeometryId> geometries;
        std::vector<MaterialId> materials;
    } work;
    auto collect_delta = [&work](const auto &delta) {
        work.full_rebuild = work.full_rebuild || delta.full_rebuild;
        work.layout_changed = work.layout_changed || delta.layout_changed;
        work.resource_delta_complete =
            work.resource_delta_complete && delta.resource_delta_complete;
        work.transforms.insert(work.transforms.end(), delta.transforms.begin(),
                               delta.transforms.end());
        work.layout_nodes.insert(work.layout_nodes.end(),
                                       delta.layout_nodes.begin(),
                                       delta.layout_nodes.end());
        work.geometries.insert(work.geometries.end(), delta.geometries.begin(),
                               delta.geometries.end());
        work.materials.insert(work.materials.end(), delta.materials.begin(), delta.materials.end());
    };

    if (!state_->plan_initialized || state_->plan_identity != plan.gpu_identity_) {
        work.full_rebuild = true;
    } else if (plan.gpu_revision_ < state_->plan_revision) {
        work.full_rebuild = true;
    } else if (plan.gpu_revision_ > state_->plan_revision) {
        auto expected_revision = state_->plan_revision + 1;
        if (plan.gpu_delta_history_.empty() || expected_revision < plan.gpu_delta_history_start_) {
            work.full_rebuild = true;
        } else {
            for (const auto &delta : plan.gpu_delta_history_) {
                if (delta.revision < expected_revision)
                    continue;
                if (delta.revision != expected_revision) {
                    work.full_rebuild = true;
                    break;
                }
                collect_delta(delta);
                ++expected_revision;
            }
            if (expected_revision != plan.gpu_revision_ + 1)
                work.full_rebuild = true;
        }
    }
    if (!work.resource_delta_complete)
        work.full_rebuild = true;

    if (state_->renderer.id && state_->batch_materials.refresh(snapshot, work.full_rebuild)) {
        // Material edits can split/join groups even without a plan/layout delta.
        // Keep source commands and resource updates incremental; reconcile only
        // the GPU grouping, once at this resource boundary.
        work.layout_changed = true;
        work.layout_nodes.clear();
    }

    if (plan.geometry_resources_revision_ != snapshot.geometry_resources_revision() ||
        plan.material_resources_revision_ != snapshot.material_resources_revision()) {
        ResourceChanges resource_changes;
        if (snapshot.resource_changes_since(plan.geometry_resources_revision_,
                                            plan.material_resources_revision_, resource_changes)) {
            work.geometries.insert(work.geometries.end(), resource_changes.geometries.begin(),
                                   resource_changes.geometries.end());
            work.materials.insert(work.materials.end(), resource_changes.materials.begin(),
                                  resource_changes.materials.end());
        } else {
            work.full_rebuild = true;
        }
    }

    if (work.full_rebuild)
        ++stats.full_rebuilds;

    if (work.full_rebuild)
        rebuild_commands(*state_, plan);
    else if (work.layout_changed) {
        if (work.layout_nodes.empty())
            rebuild_commands(*state_, plan);
        else
            patch_commands(*state_, plan, work.layout_nodes, stats);
    }
    stats.commands = state_->commands.size();

    if (work.full_rebuild) {
        if (!prepare_resources(*state_, plan, snapshot, stats))
            return false;
    } else {
        if (!prepare_changed_resources(*state_, snapshot, work.geometries, work.materials, stats))
            return false;
        if (work.layout_changed) {
            if (state_->renderer.id &&
                !synchronize_batches(*state_, plan, stats, work.layout_nodes))
                return false;
        } else if (!patch_instance_records(*state_, plan, work.transforms, stats)) {
            if (stats.result != NKGPU_OK)
                return false;
            // A missing indexed instance means the delta history no longer matches the
            // executor's batch layout. Reconcile from the complete current plan.
            ++stats.full_rebuilds;
            rebuild_commands(*state_, plan);
            stats.commands = state_->commands.size();
            if (!prepare_resources(*state_, plan, snapshot, stats))
                return false;
        }
    }

    if (state_->renderer.id && !simplify_settled_geometry(*state_, snapshot, stats))
        return false;

#if NKSCENE_REPEAT_BENCHMARK
    if (auto *gather = bench::Gather::active) {
        const auto status = gather->prepare(*state_, plan, work.transforms, work.layout_changed,
                                            stats.full_rebuilds != 0);
        if (status != NKGPU_OK) return set_failure(*state_, stats, status);
    }
#endif
    for (auto *pages : {&state_->vertices, &state_->stroke_vertices, &state_->indices, &state_->instances}) {
        const auto result = state_->flush_pages(*pages);
        if (result != NKGPU_OK) return set_failure(*state_, stats, result);
    }
    state_->plan_identity = plan.gpu_identity_;
    state_->plan_revision = plan.gpu_revision_;
    state_->plan_initialized = true;
    return true;
}

GpuExecutionStats NativeKitGpuExecutor::execute(const RenderPlan &plan,
                                                const SceneSnapshot &snapshot) {
    GpuExecutionStats stats;
    state_->surface_buffer_ready = false;
    if (!synchronize(plan, snapshot, stats))
        return stats;

    if (!state_->renderer.id) {
        stats.draw_calls = stats.commands;
        return stats;
    }
    prepare_display_detail(*state_, plan, snapshot, false);
    if (!ensure_surface_pipelines(*state_, snapshot, 1, stats))
        return stats;
    // Strokes and contours take their visibility from the visible-surface prepass.
    if (frame_has_lines(*state_, plan)) {
        if (render_pick_pass(*state_, plan, snapshot, std::max(state_->viewport_width, 1u),
                             std::max(state_->viewport_height, 1u), stats, true) != NKGPU_OK) {
            stats.result = state_->last_result;
            return stats;
        }
        state_->surface_buffer_ready = true;
        // Pipelines cannot be made inside the pass. This one draws straight to the window: there is no layer to limit.
        if (!ensure_stroke_pipeline(*state_, stats, 1, indexed_strokes()))
            return stats;
    }

    if(!prepare_caps_pass(*state_,plan,snapshot,state_->viewport_width,state_->viewport_height,1,false,stats) ||
       !prepare_contours_pass(*state_,plan,snapshot,1,stats))return stats;
    auto result = nkgpu_begin_frame(state_->renderer);
    if (result != NKGPU_OK) {
        set_failure(*state_, stats, result);
        return stats;
    }
    const auto clip_data = clip_uniform_data(plan);
    auto lighting_data = lighting_uniform_data(plan, snapshot);
    set_lighting_camera(lighting_data, plan);
    result = draw_surfaces(*state_, plan, snapshot, clip_data, lighting_data, 1, stats);
    if (result != NKGPU_OK) {
        set_failure(*state_, stats, result);
        (void)nkgpu_end_frame(state_->renderer);
        return stats;
    }
    if (!draw_stroke_batches(*state_, plan, snapshot, 1, stats)) {
        (void)nkgpu_end_frame(state_->renderer);
        return stats;
    }
    if(!draw_contours_pass(*state_,plan,snapshot,1,stats)) {
        (void)nkgpu_end_frame(state_->renderer);return stats;
    }
    result = nkgpu_end_frame(state_->renderer);
    if (result != NKGPU_OK)
        set_failure(*state_, stats, result);
    return stats;
}

nkgpu_result NativeKitGpuExecutor::capture_rgba8(const RenderPlan &plan,
                                                 const SceneSnapshot &snapshot,
                                                 std::uint32_t width, std::uint32_t height,
                                                 std::array<float, 4> clear_color,
                                                 std::vector<std::uint8_t> &out_pixels,
                                                 RgbaPostProcess post_process,
                                                 nk_graphics_image *out_image) {
    out_pixels.clear();
    if (out_image)
        return render_image(plan, snapshot, width, height, clear_color, *out_image, post_process);
    return render_offscreen(plan, snapshot, width, height, clear_color, post_process, &out_pixels, nullptr);
}

nkgpu_result NativeKitGpuExecutor::render_image(const RenderPlan &plan, const SceneSnapshot &snapshot,
                                               std::uint32_t width, std::uint32_t height,
                                               std::array<float, 4> clear_color,
                                               nk_graphics_image &out_image, RgbaPostProcess post_process) {
    out_image = {};
#if NKSCENE_REPEAT_BENCHMARK
    if (state_->renderer.id)
        bench::repeat_scene(state_->renderer, plan, snapshot);
#endif
    return render_offscreen(plan, snapshot, width, height, clear_color, post_process, nullptr, &out_image);
}

/* Whether no side of the view cuts the box: a part it cuts may come into view with the next move of the camera. */
static bool inside_view(const Bounds &bounds, const std::array<float, 16> &transform,
                        const std::array<float, 16> &view_projection) {
    if (!bounds.valid) return false;
    const auto clip = [&](std::size_t row, std::size_t column) {
        float sum = 0;
        for (std::size_t i = 0; i < 4; ++i) sum += view_projection[i * 4 + row] * transform[column * 4 + i];
        return sum;
    };
    std::array<float, 4> w;
    for (std::size_t column = 0; column < 4; ++column) w[column] = clip(3, column);
    for (std::size_t row = 0; row < 2; ++row) {
        // The least of w + x and of w - x over the box's corners.
        float low = w[3], high = w[3];
        for (std::size_t column = 0; column < 4; ++column) {
            const auto value = clip(row, column);
            if (column == 3) {
                low += value;
                high -= value;
                continue;
            }
            const auto least = [&](float slope) {
                return std::min(slope * bounds.minimum[column], slope * bounds.maximum[column]);
            };
            low += least(w[column] + value);
            high += least(w[column] - value);
        }
        if (!(low >= 0 && high >= 0)) return false;
    }
    return true;
}

/* Parts the view cuts are drawn whatever the picture says, up to this many triangles each. Beyond that a strip of one
   showing an image late costs less than long, detailed members under a roof, drawn in full each image for nothing. */
static constexpr std::uint32_t cut_part_triangles = 500;

/* Decides which parts this image leaves out, and has its visible-surface buffer tested for the images after it. */
static void find_hidden_parts(GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                              std::uint32_t width, std::uint32_t height) {
    auto &hiding = state.hiding;
    // A section cuts parts open and draws its caps and contours apart from them.
    hiding.active = hiding.enabled && plan.camera_moving() && plan.camera().enabled && plan.clip_planes().empty() &&
                    state.surface_buffer_ready;
    // Pick ids are positions in the plan's items, so another list of items makes them name other parts.
    if (!hiding.active || hiding.plan_identity != state.plan_identity ||
        hiding.source_revision != plan.source_revision())
        hiding.parts.reset(state.renderer);
    if (!hiding.active) return;
    hiding.plan_identity = state.plan_identity;
    hiding.source_revision = plan.source_revision();
    hiding.parts.collect(state.renderer);
    hiding.parts.test(state.renderer, state.pick_color, width, height, [&](const auto &add) {
        for (const auto &batch : state.draw_order()) {
            const auto *geometry = snapshot.find_geometry(batch.key.geometry);
            const auto gpu = state.geometry_resources.find(batch.key.geometry);
            if (!geometry || gpu == state.geometry_resources.end() || !state.in_surface_buffer(snapshot, batch))
                continue;
            const bool heavy = (gpu->second.pick_vertex_count + gpu->second.stroke_element_count) / 3 > cut_part_triangles;
            for (std::size_t instance = 0; instance < batch.records.size(); ++instance)
                if (heavy || inside_view(geometry->bounds, batch.records[instance].transform, plan.view_projection()))
                    add(batch.pick_ids[instance]);
        }
    });
}

nkgpu_result NativeKitGpuExecutor::render_offscreen(
    const RenderPlan &plan, const SceneSnapshot &snapshot, std::uint32_t width, std::uint32_t height,
    std::array<float, 4> clear_color, RgbaPostProcess post_process,
    std::vector<std::uint8_t> *out_pixels, nk_graphics_image *out_image) {
    if (!width || !height) {
        state_->last_result = NKGPU_ERROR_INVALID_ARGUMENT;
        return state_->last_result;
    }
    if (!state_->renderer.id) {
        state_->last_result = NKGPU_ERROR_INVALID_HANDLE;
        return state_->last_result;
    }
    for (const auto component : clear_color) {
        if (!std::isfinite(component)) {
            state_->last_result = NKGPU_ERROR_INVALID_ARGUMENT;
            return state_->last_result;
        }
    }

    state_->viewport_width = width;
    state_->viewport_height = height;

    auto *profiler = state_->capture_profiler.get();
    if (profiler) profiler->inventory(plan, snapshot);
    render_internal::CaptureProfiler::Sample timing;
    if (profiler) {
        timing = profiler->start(state_->renderer);
        timing.view_projection=plan.view_projection();
        timing.clip_plane_count=plan.clip_planes().size();
    }
    render_internal::CaptureProfiler::Binding timing_scope(profiler,timing);
    GpuExecutionStats stats;
    if (!synchronize(plan, snapshot, stats))
        return state_->last_result;
    if (profiler) profiler->synchronized(timing);
    const auto samples = resolve_samples(*state_);
    sync_msaa_pipelines(*state_, samples);
    if (!ensure_capture_targets(*state_, width, height, samples, stats))
        return state_->last_result;
    if (plan.workplane_grid().enabled && !ensure_workplane_pipeline(*state_, stats, samples))
        return state_->last_result;
    const auto apply_post_process = post_process.enabled();
    if (apply_post_process &&
        (!ensure_postprocess_target(*state_, width, height, stats) ||
         !ensure_postprocess_pipeline(*state_, stats)))
        return state_->last_result;
    if (!ensure_surface_pipelines(*state_, snapshot, samples, stats))
        return state_->last_result;

    prepare_display_detail(*state_, plan, snapshot, true);
#if NKSCENE_REPEAT_BENCHMARK
    if (auto *visibility = bench::Visibility::active) {
        const auto status = visibility->reset(plan);
        if (status != NKGPU_OK) return status;
    }
    if (auto *compact = bench::Indirect::active) {
        const auto status = compact->prepare(*state_, snapshot);
        if (status != NKGPU_OK) return status;
    }
#endif
    const auto &detail = plan.studio_lighting().surface_detail;
    const bool use_ao = plan.studio_lighting().enabled && detail[0] > 0.0f && detail[1] > 0.0f;
    // The visible-surface prepass holds each pixel's part and position: ambient occlusion samples it, and strokes
    // take their visibility from it.
    const bool lines = frame_has_lines(*state_, plan);
    const bool surfaces = use_ao || lines;
    if (surfaces && render_pick_pass(*state_, plan, snapshot, width, height, stats, true) != NKGPU_OK)
        return state_->last_result;
    state_->surface_buffer_ready = surfaces;
    find_hidden_parts(*state_, plan, snapshot, width, height);
    if (lines && !ensure_line_layer(*state_, width, height, stats))
        return state_->last_result;
    if(!prepare_caps_pass(*state_,plan,snapshot,width,height,samples,false,stats) ||
       !prepare_contours_pass(*state_,plan,snapshot,line_layer_samples,stats))return state_->last_result;
    const bool merged_surfaces = prepare_surface_runs(*state_, plan, snapshot, samples);
    const bool merged_strokes = lines && prepare_stroke_runs(*state_, plan, snapshot);
    if (profiler) profiler->prepared(timing);
    auto result = nkgpu_frame_begin(state_->renderer);
    if (result != NKGPU_OK) {
        state_->last_result = result;
        return result;
    }
    bool pass_active = false;
    auto fail_frame = [&](nkgpu_result failure) {
        if (profiler) profiler->abort(timing);
        if (pass_active)
            (void)nkgpu_end_pass(state_->renderer);
        (void)nkgpu_end_frame(state_->renderer);
        state_->last_result = failure;
        return failure;
    };

#if NKSCENE_REPEAT_BENCHMARK
    // A view without a surface prepass first consumes the stream here.
    if (auto *gather = bench::Gather::active; !surfaces && gather) {
        result = gather->dispatch();
        if (result != NKGPU_OK) return fail_frame(result);
    }
#endif
    nkgpu_render_pass_desc pass{};
    pass.struct_size = sizeof(pass);
    pass.color_count = 1;
    // Multisampled passes draw into the multisampled image and keep only its resolve.
    const bool multisampled = samples > 1;
    pass.colors[0].image = multisampled ? state_->capture_msaa_color : state_->capture_color;
    if (multisampled)
        pass.colors[0].resolve_image = state_->capture_color;
    pass.colors[0].action.load_action = NKGPU_LOADACTION_CLEAR;
    pass.colors[0].action.store_action = multisampled ? NKGPU_STOREACTION_DISCARD : NKGPU_STOREACTION_STORE;
    pass.colors[0].action.clear_color = {
        clear_color[0], clear_color[1], clear_color[2], clear_color[3]};
    pass.depth_stencil = state_->capture_depth;
    pass.depth_stencil_action.load_action = NKGPU_LOADACTION_CLEAR;
    pass.depth_stencil_action.store_action = multisampled ? NKGPU_STOREACTION_DISCARD : NKGPU_STOREACTION_STORE;
    pass.depth_stencil_action.clear_depth = 1.0f;
    result = nkgpu_begin_render_pass(state_->renderer, &pass);
    if (result != NKGPU_OK)
        return fail_frame(result);
    pass_active = true;
    if (profiler) profiler->begin(timing);

    if ((result = nkgpu_apply_viewport(state_->renderer, 0, 0, static_cast<std::int32_t>(width),
                                       static_cast<std::int32_t>(height))) != NKGPU_OK)
        return fail_frame(result);

    if (plan.workplane_grid().enabled) {
        const auto &grid = plan.workplane_grid();
        WorkplaneUniformData data{grid.eye_spacing, grid.forward, grid.right, grid.up};
        if ((result = nkgpu_apply_pipeline(state_->renderer,
                                            state_->pipelines[pipeline_slot(samples)].workplane)) != NKGPU_OK ||
            (result = nkgpu_apply_vertex_buffer(state_->renderer, 0,
                                                 state_->workplane_vertex_buffer, 0)) != NKGPU_OK ||
            (result = nkgpu_apply_uniform_data(state_->renderer, 0,
                 reinterpret_cast<const std::uint8_t *>(&data), sizeof(data))) != NKGPU_OK ||
            (result = nkgpu_draw(state_->renderer, 0, 3, 1)) != NKGPU_OK)
            return fail_frame(result);
        if (profiler) profiler->triangles(3);
    }

    const auto clip_data = clip_uniform_data(plan);
    const auto lighting_start = timing.active ? std::chrono::steady_clock::now()
                                              : std::chrono::steady_clock::time_point{};
    auto lighting_data = lighting_uniform_data(plan, snapshot);
    if (timing.active)
        timing.lighting_ms = std::chrono::duration<double, std::milli>(
            std::chrono::steady_clock::now() - lighting_start).count();
    set_lighting_camera(lighting_data, plan);
    if (use_ao) {
        lighting_data.ao_params = detail;
        lighting_data.ao_viewport = {1.0f / width, 1.0f / height, 0.0f, 0.0f};
        lighting_data.ao_unproject = surface_space(plan.view_projection()).unproject;
    }
    if ((result = draw_surfaces(*state_, plan, snapshot, clip_data, lighting_data, samples, stats, true,
                                merged_surfaces)) !=
        NKGPU_OK)
        return fail_frame(result);
    if(profiler)profiler->pass("resolve");
    if ((result = nkgpu_end_pass(state_->renderer)) != NKGPU_OK) {
        pass_active = false;
        if (profiler) profiler->abort(timing);
        (void)nkgpu_end_frame(state_->renderer);
        state_->last_result = result;
        return result;
    }
    pass_active = false;
    if(profiler)profiler->end(timing);

    if (lines) {
        const auto begin_pass = [&](std::initializer_list<nkgpu_image> targets, nkgpu_load_action load) {
            nkgpu_render_pass_desc desc{};
            desc.struct_size = sizeof(desc);
            for (const auto target : targets) {
                auto &color = desc.colors[desc.color_count++];
                color.image = target;
                color.action.load_action = load;
                color.action.store_action = NKGPU_STOREACTION_STORE;
            }
            result = nkgpu_begin_render_pass(state_->renderer, &desc);
            pass_active = result == NKGPU_OK;
            if (pass_active)
                result = nkgpu_apply_viewport(state_->renderer, 0, 0, static_cast<std::int32_t>(width),
                                              static_cast<std::int32_t>(height));
            return result == NKGPU_OK;
        };
        const auto end_pass = [&] {
            pass_active = false;
            result = nkgpu_end_pass(state_->renderer);
            return result == NKGPU_OK;
        };
        if (!begin_pass({state_->line_layer, state_->outline_layer}, NKGPU_LOADACTION_CLEAR))
            return fail_frame(result);
        if (profiler) profiler->pass("surfaceEdges");
        if (!draw_stroke_batches(*state_, plan, snapshot, line_layer_samples, stats, merged_strokes))
            return fail_frame(stats.result);
        if (profiler) profiler->pass("contours");
        if (!draw_contours_pass(*state_, plan, snapshot, line_layer_samples, stats))
            return fail_frame(stats.result);
        if (!end_pass())
            return fail_frame(result);
        if (profiler) profiler->pass("lineComposite");
        const std::array<float, 4> params{1.0f / width, 1.0f / height, line_density_limit, 0.0f};
        if (!begin_pass({state_->capture_color}, NKGPU_LOADACTION_LOAD) ||
            (result = nkgpu_apply_pipeline(state_->renderer, state_->lines_pipeline)) != NKGPU_OK ||
            (result = nkgpu_apply_vertex_buffer(state_->renderer, 0, state_->lines_vertex_buffer, 0)) != NKGPU_OK ||
            (result = nkgpu_apply_image(state_->renderer, 0, state_->line_layer)) != NKGPU_OK ||
            (result = nkgpu_apply_image(state_->renderer, 1, state_->outline_layer)) != NKGPU_OK ||
            (result = nkgpu_apply_sampler(state_->renderer, 0, state_->lines_sampler)) != NKGPU_OK ||
            (result = nkgpu_apply_uniform_data(state_->renderer, 0, reinterpret_cast<const std::uint8_t *>(params.data()),
                                               sizeof(params))) != NKGPU_OK ||
            (result = nkgpu_draw(state_->renderer, 0, 3, 1)) != NKGPU_OK || !end_pass())
            return fail_frame(result);
        if (profiler) profiler->triangles(3);
        if (profiler) profiler->end(timing);
    }

    if (apply_post_process) {
        /* Keep the raw scene in capture_color and run image-space effects in
         * a separate pass. Sampling and rendering to the same image in one
         * pass is undefined on several graphics APIs. */
        if (profiler) profiler->pass("postProcess");
        nkgpu_render_pass_desc post_pass{};
        post_pass.struct_size = sizeof(post_pass);
        post_pass.color_count = 1;
        post_pass.colors[0].image = state_->postprocess_color;
        post_pass.colors[0].action.load_action = NKGPU_LOADACTION_CLEAR;
        post_pass.colors[0].action.store_action = NKGPU_STOREACTION_STORE;
        post_pass.colors[0].action.clear_color = {0.0f, 0.0f, 0.0f, 1.0f};
        if ((result = nkgpu_begin_render_pass(state_->renderer, &post_pass)) != NKGPU_OK)
            return fail_frame(result);
        pass_active = true;

        if ((result = nkgpu_apply_viewport(state_->renderer, 0, 0,
                                           static_cast<std::int32_t>(width),
                                           static_cast<std::int32_t>(height))) != NKGPU_OK ||
            (result = nkgpu_apply_pipeline(state_->renderer, state_->postprocess_pipeline)) !=
                NKGPU_OK ||
            (result = nkgpu_apply_vertex_buffer(state_->renderer, 0,
                                                state_->postprocess_vertex_buffer, 0)) != NKGPU_OK ||
            (result = nkgpu_apply_image(state_->renderer, 0, state_->capture_color)) != NKGPU_OK ||
            (result = nkgpu_apply_sampler(state_->renderer, 0,
                                          state_->postprocess_sampler)) != NKGPU_OK)
            return fail_frame(result);

        if (profiler) profiler->triangles(3);
        PostProcessUniformData post_data;
        post_data.color_params = {post_process.exposure_stops, post_process.gain,
                                  post_process.noise_stddev, post_process.quantization};
        post_data.distortion_params = {post_process.distortion_k1, post_process.distortion_k2,
                                       post_process.dropout_probability, 0.0f};
        post_data.random_params = {
            static_cast<std::int32_t>(static_cast<std::uint32_t>(post_process.seed)),
            static_cast<std::int32_t>(static_cast<std::uint32_t>(post_process.seed >> 32)),
            static_cast<std::int32_t>(static_cast<std::uint32_t>(post_process.sequence)),
            static_cast<std::int32_t>(static_cast<std::uint32_t>(post_process.sequence >> 32))};
        if ((result = nkgpu_apply_uniform_data(
                 state_->renderer, 0, reinterpret_cast<const std::uint8_t *>(&post_data),
                 sizeof(float) * 8)) != NKGPU_OK ||
            (result = nkgpu_apply_uniform_data(
                 state_->renderer, 1,
                 reinterpret_cast<const std::uint8_t *>(post_data.random_params.data()),
                 sizeof(std::int32_t) * 4)) != NKGPU_OK ||
            (result = nkgpu_draw(state_->renderer, 0, 3, 1)) != NKGPU_OK)
            return fail_frame(result);

        if ((result = nkgpu_end_pass(state_->renderer)) != NKGPU_OK) {
            pass_active = false;
            if (profiler) profiler->abort(timing);
            (void)nkgpu_end_frame(state_->renderer);
            state_->last_result = result;
            return result;
        }
        pass_active = false;
    }
    if (profiler) profiler->end(timing);
    if ((result = nkgpu_end_frame(state_->renderer)) != NKGPU_OK) {
        if (profiler) profiler->abort(timing);
        state_->last_result = result;
        return result;
    }
    if (profiler) profiler->submitted(timing);

    if (out_image) {
        result = nkgpu_image_get_graphics_image(
            state_->renderer,
            apply_post_process ? state_->postprocess_color : state_->capture_color, out_image);
        if (profiler) {
            timing.graphics_image_id = out_image->id;
            profiler->finish(timing, false);
        }
        state_->last_result = result;
        return result;
    }

    nkgpu_image_readback_desc readback_desc{};
    readback_desc.struct_size = sizeof(readback_desc);
    readback_desc.image = apply_post_process ? state_->postprocess_color : state_->capture_color;
    readback_desc.width = width;
    readback_desc.height = height;
    nkgpu_readback readback{};
    result = nkgpu_readback_begin_image(state_->renderer, &readback_desc, &readback);
    if (result != NKGPU_OK) {
        state_->last_result = result;
        return result;
    }

    nkgpu_readback_info info{};
    result = wait_for_readback(state_->renderer, readback, info);
    if (result == NKGPU_OK && info.state == NKGPU_READBACK_READY && info.size != 0) {
        out_pixels->resize(info.size);
        std::uint32_t read_size = 0;
        result = nkgpu_readback_read(state_->renderer, readback, out_pixels->data(), info.size,
                                     &read_size);
        timing.readback_bytes = read_size;
        if (result == NKGPU_OK && read_size != info.size)
            result = NKGPU_ERROR_UNKNOWN;
    } else if (result == NKGPU_OK) {
        result = info.state == NKGPU_READBACK_PENDING ? NKGPU_ERROR_WRONG_STATE
                                                       : NKGPU_ERROR_UNKNOWN;
    }
    (void)nkgpu_readback_destroy(state_->renderer, readback);
    if (profiler) profiler->finish(timing, true);
    if (result != NKGPU_OK)
        out_pixels->clear();
    state_->last_result = result;
    return result;
}

nkgpu_result NativeKitGpuExecutor::capture_depth(const RenderPlan &plan,
                                                 const SceneSnapshot &snapshot,
                                                 std::uint32_t width, std::uint32_t height,
                                                 std::vector<float> &out_depth) {
    out_depth.clear();
    if (!width || !height) {
        state_->last_result = NKGPU_ERROR_INVALID_ARGUMENT;
        return state_->last_result;
    }
    if (!state_->renderer.id) {
        state_->last_result = NKGPU_ERROR_INVALID_HANDLE;
        return state_->last_result;
    }

    GpuExecutionStats stats;
    if (!synchronize(plan, snapshot, stats))
        return state_->last_result;
    auto result = render_pick_pass(*state_, plan, snapshot, width, height, stats);
    if (result != NKGPU_OK)
        return result;

    const auto pixel_count = static_cast<std::size_t>(width) * height;
    out_depth.resize(pixel_count);
    result = read_back_pick_image(*state_, state_->surface_distances, width, height,
                                  pixel_count * sizeof(float),
                                  reinterpret_cast<std::uint8_t *>(out_depth.data()));
    if (result != NKGPU_OK)
        out_depth.clear();
    const auto space = surface_space(plan.view_projection());
    for (std::size_t index = 0; index < out_depth.size(); ++index) {
        Vec3 point;
        const auto x = static_cast<std::uint32_t>(index % width), y = static_cast<std::uint32_t>(index / width);
        out_depth[index] = out_depth[index] < farthest_surface_distance &&
                                   surface_point(space, x, y, width, height, out_depth[index], point)
                               ? window_depth(plan.view_projection(), point) : 1.0f;
    }
    state_->last_result = result;
    return result;
}

nkgpu_result NativeKitGpuExecutor::capture_pick_ids(const RenderPlan &plan,
                                                    const SceneSnapshot &snapshot,
                                                    std::uint32_t width, std::uint32_t height,
                                                    std::vector<std::uint32_t> &out_ids,
                                                    std::vector<std::uint32_t> *out_subelements) {
    out_ids.clear();
    if (out_subelements)
        out_subelements->clear();
    if (!width || !height) {
        state_->last_result = NKGPU_ERROR_INVALID_ARGUMENT;
        return state_->last_result;
    }
    if (!state_->renderer.id) {
        state_->last_result = NKGPU_ERROR_INVALID_HANDLE;
        return state_->last_result;
    }

    GpuExecutionStats stats;
    if (!synchronize(plan, snapshot, stats))
        return state_->last_result;
    const auto pixel_count = static_cast<std::size_t>(width) * height;
    if (pixel_count > std::numeric_limits<std::uint32_t>::max() / 4u) {
        state_->last_result = NKGPU_ERROR_INVALID_ARGUMENT;
        return state_->last_result;
    }
    auto result = render_pick_pass(*state_, plan, snapshot, width, height, stats);
    if (result != NKGPU_OK)
        return result;

    std::vector<std::uint8_t> pixels(pixel_count * 4u);
    result = read_back_pick_image(*state_, state_->pick_color, width, height, pixels.size(),
                                  pixels.data());
    if (result == NKGPU_OK) {
        out_ids.resize(pixel_count);
        for (std::size_t index = 0; index < pixel_count; ++index) {
            const std::array<std::uint8_t, 4> pixel{
                pixels[index * 4], pixels[index * 4 + 1], pixels[index * 4 + 2],
                pixels[index * 4 + 3]};
            out_ids[index] = decode_pick_id(pixel);
        }
    }
    if (result == NKGPU_OK && out_subelements) {
        result = read_back_pick_image(*state_, state_->pick_subelement, width, height, pixels.size(),
                                      pixels.data());
        if (result == NKGPU_OK) {
            out_subelements->resize(pixel_count);
            for (std::size_t index = 0; index < pixel_count; ++index) {
                const std::array<std::uint8_t, 4> pixel{
                    pixels[index * 4], pixels[index * 4 + 1], pixels[index * 4 + 2],
                    pixels[index * 4 + 3]};
                // Same decoding as pick_pixel: alpha 1..254 tags a section cap's plane.
                (*out_subelements)[index] = pixel[3] > 0 && pixel[3] < 255
                    ? cap_subelement_tag | (pixel[3] - 1u)
                    : decode_pick_id(pixel);
            }
        }
    }
    if (result != NKGPU_OK) {
        out_ids.clear();
        if (out_subelements)
            out_subelements->clear();
    }
    state_->last_result = result;
    return result;
}

std::uint32_t NativeKitGpuExecutor::poll_pick_pixel(GpuPickRequest &request,
                                                    const RenderPlan &current_plan,
                                                    const SceneSnapshot &current_snapshot,
                                                    PickResult *out_result,
                                                    nkgpu_result *out_error) {
    if (!out_result || !out_error || !request.state_) {
        if (out_error)
            *out_error = NKGPU_ERROR_INVALID_ARGUMENT;
        return NKS_RENDER_PICK_FAILED;
    }
    *out_result = {};
    *out_error = NKGPU_OK;
    auto &request_state = *request.state_;
    if (request_state.state != NKS_RENDER_PICK_PENDING) {
        *out_result = request_state.result;
        *out_error = request_state.error;
        return request_state.state;
    }
    if (!state_->renderer.id || request_state.renderer.id != state_->renderer.id) {
        request_state.state = NKS_RENDER_PICK_FAILED;
        request_state.error = NKGPU_ERROR_INVALID_HANDLE;
        *out_error = request_state.error;
        return request_state.state;
    }
    if (request_state.snapshot_revision != current_snapshot.revision() ||
        request_state.plan_source_revision != current_plan.source_revision() ||
        request_state.plan_view_signature != current_plan.view_signature()) {
        request_state.state = NKS_RENDER_PICK_STALE;
        if (request_state.color_readback.id) {
            (void)nkgpu_readback_destroy(request_state.renderer, request_state.color_readback);
            request_state.color_readback = {};
        }
        if (request_state.subelement_readback.id) {
            (void)nkgpu_readback_destroy(request_state.renderer, request_state.subelement_readback);
            request_state.subelement_readback = {};
        }
        if (request_state.distance_readback.id) {
            (void)nkgpu_readback_destroy(request_state.renderer, request_state.distance_readback);
            request_state.distance_readback = {};
        }
        return request_state.state;
    }

    nkgpu_readback_info color_info{};
    color_info.struct_size = sizeof(color_info);
    auto result =
        nkgpu_readback_query(request_state.renderer, request_state.color_readback, &color_info);
    if (result != NKGPU_OK) {
        request_state.state = NKS_RENDER_PICK_FAILED;
        request_state.error = result;
        *out_error = result;
        return request_state.state;
    }
    nkgpu_readback_info subelement_info{};
    subelement_info.struct_size = sizeof(subelement_info);
    result = nkgpu_readback_query(request_state.renderer, request_state.subelement_readback,
                                  &subelement_info);
    if (result != NKGPU_OK) {
        request_state.state = NKS_RENDER_PICK_FAILED;
        request_state.error = result;
        *out_error = result;
        return request_state.state;
    }
    nkgpu_readback_info depth_info{};
    depth_info.struct_size = sizeof(depth_info);
    result =
        nkgpu_readback_query(request_state.renderer, request_state.distance_readback, &depth_info);
    if (result != NKGPU_OK) {
        request_state.state = NKS_RENDER_PICK_FAILED;
        request_state.error = result;
        *out_error = result;
        return request_state.state;
    }
    if (color_info.state == NKGPU_READBACK_PENDING ||
        subelement_info.state == NKGPU_READBACK_PENDING ||
        depth_info.state == NKGPU_READBACK_PENDING)
        return NKS_RENDER_PICK_PENDING;
    if (color_info.state != NKGPU_READBACK_READY || subelement_info.state != NKGPU_READBACK_READY ||
        depth_info.state != NKGPU_READBACK_READY) {
        request_state.state = NKS_RENDER_PICK_FAILED;
        request_state.error = NKGPU_ERROR_UNKNOWN;
        *out_error = request_state.error;
        return request_state.state;
    }

    std::array<std::uint8_t, 4> pixel{};
    std::uint32_t read_size = 0;
    result = nkgpu_readback_read(request_state.renderer, request_state.color_readback, pixel.data(),
                                 pixel.size(), &read_size);
    if (result != NKGPU_OK || read_size < pixel.size()) {
        request_state.state = NKS_RENDER_PICK_FAILED;
        request_state.error = result != NKGPU_OK ? result : NKGPU_ERROR_UNKNOWN;
        *out_error = request_state.error;
        return request_state.state;
    }
    std::array<std::uint8_t, 4> subelement_pixel{};
    read_size = 0;
    result = nkgpu_readback_read(request_state.renderer, request_state.subelement_readback,
                                 subelement_pixel.data(), subelement_pixel.size(), &read_size);
    if (result != NKGPU_OK || read_size < subelement_pixel.size()) {
        request_state.state = NKS_RENDER_PICK_FAILED;
        request_state.error = result != NKGPU_OK ? result : NKGPU_ERROR_UNKNOWN;
        *out_error = request_state.error;
        return request_state.state;
    }
    float distance = no_surface_distance;
    read_size = 0;
    result =
        nkgpu_readback_read(request_state.renderer, request_state.distance_readback,
                            reinterpret_cast<std::uint8_t *>(&distance), sizeof(distance), &read_size);
    if (result != NKGPU_OK || read_size < sizeof(distance)) {
        request_state.state = NKS_RENDER_PICK_FAILED;
        request_state.error = result != NKGPU_OK ? result : NKGPU_ERROR_UNKNOWN;
        *out_error = request_state.error;
        return request_state.state;
    }
    (void)nkgpu_readback_destroy(request_state.renderer, request_state.color_readback);
    (void)nkgpu_readback_destroy(request_state.renderer, request_state.subelement_readback);
    (void)nkgpu_readback_destroy(request_state.renderer, request_state.distance_readback);
    request_state.color_readback = {};
    request_state.subelement_readback = {};
    request_state.distance_readback = {};
    resolve_pick_result(current_plan, current_snapshot, decode_pick_id(pixel),
                        (subelement_pixel[3]>0 && subelement_pixel[3]<255 ? cap_subelement_tag | (subelement_pixel[3]-1) : decode_pick_id(subelement_pixel)), request_state.x, request_state.y,
                        request_state.width, request_state.height, distance, request_state.result);
    request_state.state = NKS_RENDER_PICK_READY;
    *out_result = request_state.result;
    return request_state.state;
}

nkgpu_result NativeKitGpuExecutor::pick_pixel(const RenderPlan &plan, const SceneSnapshot &snapshot,
                                              std::uint32_t width, std::uint32_t height,
                                              std::uint32_t x, std::uint32_t y,
                                              PickResult *out_result) {
    if (!out_result) {
        state_->last_result = NKGPU_ERROR_INVALID_ARGUMENT;
        return state_->last_result;
    }
    *out_result = {};
    std::shared_ptr<GpuPickRequest> request;
    auto result = begin_pick_pixel(plan, snapshot, width, height, x, y, request);
    if (result != NKGPU_OK)
        return result;
    // GL fences can take whole frames to signal, so bound the wait by time, not by polls.
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(2);
    while (std::chrono::steady_clock::now() < deadline) {
        nkgpu_result error = NKGPU_OK;
        const auto state = poll_pick_pixel(*request, plan, snapshot, out_result, &error);
        if (state == NKS_RENDER_PICK_READY)
            return NKGPU_OK;
        if (state == NKS_RENDER_PICK_FAILED || state == NKS_RENDER_PICK_STALE)
            return state == NKS_RENDER_PICK_FAILED ? error : NKGPU_ERROR_WRONG_STATE;
        std::this_thread::yield();
    }
    state_->last_result = NKGPU_ERROR_WRONG_STATE;
    return state_->last_result;
}

nkgpu_result NativeKitGpuExecutor::begin_pick_pixel(const RenderPlan &plan,
                                                    const SceneSnapshot &snapshot,
                                                    std::uint32_t width, std::uint32_t height,
                                                    std::uint32_t x, std::uint32_t y,
                                                    std::shared_ptr<GpuPickRequest> &out_request) {
    if (!width || !height || x >= width || y >= height) {
        state_->last_result = NKGPU_ERROR_INVALID_ARGUMENT;
        return state_->last_result;
    }
    out_request.reset();
    if (!state_->renderer.id) {
        state_->last_result = NKGPU_ERROR_INVALID_HANDLE;
        return state_->last_result;
    }

    GpuExecutionStats stats;
    if (!synchronize(plan, snapshot, stats))
        return state_->last_result;
    auto result = render_pick_pass(*state_, plan, snapshot, width, height, stats);
    if (result != NKGPU_OK)
        return result;

    auto request = std::make_shared<GpuPickRequest>();
    request->state_ = std::make_unique<GpuPickRequest::State>();
    request->state_->renderer = state_->renderer;
    request->state_->width = width;
    request->state_->height = height;
    request->state_->x = x;
    request->state_->y = y;
    request->state_->snapshot_revision = snapshot.revision();
    request->state_->plan_source_revision = plan.source_revision();
    request->state_->plan_view_signature = plan.view_signature();
    if ((result = begin_pick_readback(*state_, state_->pick_color, x, y,
                                      request->state_->color_readback)) != NKGPU_OK) {
        state_->last_result = result;
        return result;
    }
    if ((result = begin_pick_readback(*state_, state_->pick_subelement, x, y,
                                      request->state_->subelement_readback)) != NKGPU_OK) {
        (void)nkgpu_readback_destroy(state_->renderer, request->state_->color_readback);
        request->state_->color_readback = {};
        state_->last_result = result;
        return result;
    }
    if ((result = begin_pick_readback(*state_, state_->surface_distances, x, y,
                                      request->state_->distance_readback)) != NKGPU_OK) {
        (void)nkgpu_readback_destroy(state_->renderer, request->state_->color_readback);
        (void)nkgpu_readback_destroy(state_->renderer, request->state_->subelement_readback);
        request->state_->color_readback = {};
        request->state_->subelement_readback = {};
        state_->last_result = result;
        return result;
    }
    out_request = std::move(request);
    state_->last_result = NKGPU_OK;
    return NKGPU_OK;
}

std::span<const GpuCommand> NativeKitGpuExecutor::commands() const noexcept {
    return state_->commands;
}

} // namespace nkscene

namespace nkscene::render_internal {

/* GPU submission is isolated from scene hierarchy and resource ownership. */

} // namespace nkscene::render_internal
