#include "nativekit_scene_render.hpp"

#include "handles.hpp"
#include "scene_internal.hpp"

#include <array>
#include <cstddef>
#include <cmath>
#include <condition_variable>
#include <cstring>
#include <limits>
#include <memory>
#include <mutex>
#include <new>
#include <stdexcept>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace {

/**
 * An executor's render-image steps: how many are queued, and what the latest one produced. Steps
 * run on the render executor; the platform executor queues them and reads the results.
 */
struct RenderImageSteps {
    std::mutex mutex;
    std::uint32_t pending = 0;
    /** Retained; replaced, and the old reference released, by each step that renders. */
    nk_graphics_image image{};
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::uint32_t sample_count = 1;
    std::uint32_t max_sample_count = 1;
    nkgpu_result result = NKGPU_OK;

    ~RenderImageSteps() {
        if (image.id)
            (void)nk_graphics_image_release(image);
    }
};

struct RenderRegistry {
    std::mutex mutex;
    nkscene::HandleTable<nkscene::RenderPlan> plans;
    nkscene::HandleTable<nkscene::NativeKitGpuExecutor> executors;
    nkscene::HandleTable<nkscene::SceneSpatialIndex> spatial_indices;
    nkscene::HandleTable<nkscene::GpuPickRequest> pick_requests;
    std::unordered_map<const nkscene::NativeKitGpuExecutor *, std::shared_ptr<RenderImageSteps>>
        image_steps;
    /** Executors whose renderer the render executor owns: another thread has no context for it. */
    std::unordered_set<const nkscene::NativeKitGpuExecutor *> render_owned;
};

RenderRegistry &registry() {
    static auto *const value = new RenderRegistry();
    return *value;
}

/**
 * The plan behind `handle`, ready to change. A queued render-image step reads the plan as it was
 * queued, so while one holds it the handle moves to a copy, which the change then edits. Call with
 * the registry locked.
 */
std::shared_ptr<nkscene::RenderPlan> writable_plan_locked(RenderRegistry &state,
                                                          nkscene_render_plan handle) {
    const auto unpacked = nkscene::unpack_handle(handle);
    auto plan = state.plans.get(unpacked);
    // The table and `plan` are two references; any more are queued steps.
    if (plan && plan.use_count() > 2) {
        auto copy = std::make_shared<nkscene::RenderPlan>(*plan);
        state.plans.replace(unpacked, copy);
        plan = std::move(copy);
    }
    return plan;
}

/** The render-image step state of `executor`, made on first use. Call with the registry locked. */
std::shared_ptr<RenderImageSteps> image_steps_locked(RenderRegistry &state,
                                                     const nkscene::NativeKitGpuExecutor &executor) {
    auto &steps = state.image_steps[&executor];
    if (!steps)
        steps = std::make_shared<RenderImageSteps>();
    return steps;
}

void NKS_CALL release_executor_task(void *) {}

void NKS_CALL delete_executor_box(void *data) {
    delete static_cast<std::shared_ptr<nkscene::NativeKitGpuExecutor> *>(data);
}

/**
 * Drops a reference to an executor. The last one frees its GPU resources, which has to happen in the
 * graphics context they were used in. The render executor's are freed there: from another thread that
 * release is queued. Any other executor is freed here, where its owner uses it. Freeing those on the
 * render thread would delete a shader program its owner's context still has bound.
 */
void release_executor(std::shared_ptr<nkscene::NativeKitGpuExecutor> executor, bool render_owned) {
    if (!executor || !render_owned || nk_executor_is_current(NK_EXECUTOR_RENDER))
        return;
    auto *box = new (std::nothrow) std::shared_ptr<nkscene::NativeKitGpuExecutor>(std::move(executor));
    if (!box)
        return;
    if (nk_dispatch_to_render(release_executor_task, delete_executor_box, box) != NK_OK)
        delete box;
}

/** A capture handed to the render executor, and the caller waiting for it. */
template <class Capture> struct RenderCapture {
    Capture *capture = nullptr;
    std::mutex mutex;
    std::condition_variable finished;
    bool done = false;

    static void NKS_CALL run(void *data) { (*static_cast<RenderCapture *>(data)->capture)(); }
    /** Runs once after `run`, or in its place when the task is discarded, so the caller always wakes. */
    static void NKS_CALL finish(void *data) {
        auto &task = *static_cast<RenderCapture *>(data);
        std::lock_guard lock(task.mutex);
        task.done = true;
        // Notified under the lock: the waiting caller's stack holds this task.
        task.finished.notify_all();
    }
};

/**
 * Calls `capture(executor, plan)`, which returns a nkscene_result, where the executor's renderer may be used: on the
 * render executor when that owns the renderer, waiting for it, and otherwise here.
 */
template <class Capture>
nkscene_result capture_with(nkscene_render_executor executor_handle, nkscene_render_plan plan_handle, Capture capture) {
    auto &state = registry();
    std::shared_ptr<nkscene::NativeKitGpuExecutor> executor;
    std::shared_ptr<nkscene::RenderPlan> plan;
    bool elsewhere = false;
    {
        std::lock_guard lock(state.mutex);
        executor = state.executors.get(nkscene::unpack_handle(executor_handle));
        plan = state.plans.get(nkscene::unpack_handle(plan_handle));
        if (!executor || !plan)
            return NKS_ERROR_INVALID_HANDLE;
        elsewhere = state.render_owned.count(executor.get()) && !nk_executor_is_current(NK_EXECUTOR_RENDER);
    }
    nkscene_result result = NKS_ERROR_INVALID_STATE;
    auto locked = [&] {
        std::lock_guard lock(state.mutex);
        result = capture(*executor, *plan);
    };
    if (!elsewhere) {
        locked();
        return result;
    }
    RenderCapture<decltype(locked)> task;
    task.capture = &locked;
    const nk_result dispatched = nk_dispatch_to_render(task.run, task.finish, &task);
    if (dispatched == NK_ERROR_NOT_INITIALIZED) {
        // No NativeKit runtime is bound (headless process without a render thread): run inline.
        locked();
        return result;
    }
    if (dispatched != NK_OK)
        return NKS_ERROR_INVALID_STATE;
    std::unique_lock lock(task.mutex);
    task.finished.wait(lock, [&] { return task.done; });
    return result;
}

/**
 * One queued render of a plan into its executor's image. It holds the executor weakly: a step
 * never drops the last reference, and one whose executor was destroyed renders nothing.
 */
struct RenderImageStep {
    std::weak_ptr<nkscene::NativeKitGpuExecutor> executor;
    std::shared_ptr<nkscene::RenderPlan> plan;
    std::shared_ptr<const nkscene::SceneSnapshot> snapshot;
    std::shared_ptr<RenderImageSteps> steps;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::uint32_t sample_count = 1;
    std::array<float, 4> clear{};
};

nk_result NKS_CALL run_render_image_step(void *data, const nk_surface_frame_target *) {
    auto &step = *static_cast<RenderImageStep *>(data);
    nk_graphics_image image{};
    std::uint32_t samples = 1;
    std::uint32_t max_samples = 1;
    nkgpu_result result = NKGPU_OK;
    auto executor = step.executor.lock();
    if (!executor)
        return NK_OK;
    {
        auto &state = registry();
        std::lock_guard lock(state.mutex);
        samples = executor->set_sample_count(step.sample_count);
        max_samples = executor->max_sample_count();
        result = executor->render_image(*step.plan, *step.snapshot, step.width, step.height,
                                        step.clear, image);
    }
    nk_graphics_image previous{};
    {
        std::lock_guard lock(step.steps->mutex);
        step.steps->max_sample_count = max_samples;
        if (result == NKGPU_OK && !image.id)
            result = NKGPU_ERROR_INVALID_HANDLE;
        if (result == NKGPU_OK && image.id != step.steps->image.id) {
            if (nk_graphics_image_retain(image) == NK_OK) {
                previous = step.steps->image;
                step.steps->image = image;
            } else {
                result = NKGPU_ERROR_INVALID_HANDLE;
            }
        }
        step.steps->result = result;
        if (result == NKGPU_OK) {
            step.steps->width = step.width;
            step.steps->height = step.height;
            step.steps->sample_count = samples;
        }
    }
    if (previous.id)
        (void)nk_graphics_image_release(previous);
    // The frame goes on without the scene: its failure is the status the caller reads next.
    return NK_OK;
}

void NKS_CALL release_render_image_step(void *data) {
    std::unique_ptr<RenderImageStep> step(static_cast<RenderImageStep *>(data));
    std::lock_guard lock(step->steps->mutex);
    --step->steps->pending;
}

nkscene_result copy_view(const nkscene_render_view *input, nkscene::SceneView &output) {
    if (!input)
        return NKS_OK;
    if (input->struct_size < sizeof(nkscene_render_view))
        return NKS_ERROR_INVALID_ARGUMENT;
    if ((input->diagnostic_override_count != 0 && !input->diagnostic_overrides) ||
        (input->visibility_override_count != 0 && !input->visibility_overrides) ||
        (input->material_override_count != 0 && !input->material_overrides) ||
        (input->clip_plane_count != 0 && !input->clip_planes) ||
        (input->selection_override_count != 0 &&
         !input->selection_overrides) ||
        (input->hover_override_count != 0 && !input->hover_overrides) ||
        (input->isolated_source_count != 0 && !input->isolated_sources) ||
        (input->source_visibility_override_count != 0 &&
         !input->source_visibility_overrides) ||
        (input->source_material_override_count != 0 &&
         !input->source_material_overrides) ||
        (input->isolated_node_count != 0 &&
         !input->isolated_nodes) ||
        (input->pose_override_count != 0 && !input->pose_overrides))
        return NKS_ERROR_INVALID_ARGUMENT;

    output.root = {input->root.value};
    output.include_invisible = input->include_invisible != 0;
    output.full_detail = input->full_detail != 0;
    output.camera_moving = input->camera_moving != 0;
    output.camera_node = {input->camera_node.value};
    output.pose_overrides.reserve(input->pose_override_count);
    for (uint32_t index = 0; index < input->pose_override_count; ++index) {
        const auto &value = input->pose_overrides[index];
        nkscene::PoseOverride pose;
        pose.node = {value.node.value};
        for (uint32_t axis = 0; axis < 16; ++axis)
            pose.world_transform.matrix[axis] = value.world_transform.matrix[axis];
        output.pose_overrides.push_back(pose);
    }
    output.visibility_overrides.reserve(input->visibility_override_count);
    for (uint32_t index = 0; index < input->visibility_override_count; ++index) {
        const auto &value = input->visibility_overrides[index];
        output.visibility_overrides.push_back({{value.node.value}, value.visible != 0});
    }
    output.material_overrides.reserve(input->material_override_count);
    for (uint32_t index = 0; index < input->material_override_count; ++index) {
        const auto &value = input->material_overrides[index];
        output.material_overrides.push_back({{value.node.value}, {value.material.value}});
    }
    output.diagnostic_material_overrides.reserve(input->diagnostic_override_count);
    for (uint32_t index = 0; index < input->diagnostic_override_count; ++index) {
        const auto &value = input->diagnostic_overrides[index];
        output.diagnostic_material_overrides.push_back({{value.node.value}, {value.material.value}});
    }
    output.selection_material_overrides.reserve(input->selection_override_count);
    for (uint32_t index = 0; index < input->selection_override_count; ++index) {
        const auto &value = input->selection_overrides[index];
        output.selection_material_overrides.push_back(
            {{value.node.value}, {value.material.value}});
    }
    output.hover_material_overrides.reserve(input->hover_override_count);
    for (uint32_t index = 0; index < input->hover_override_count; ++index) {
        const auto &value = input->hover_overrides[index];
        output.hover_material_overrides.push_back(
            {{value.node.value}, {value.material.value}});
    }
    output.filter.isolated_sources.reserve(input->isolated_source_count);
    for (uint32_t index = 0; index < input->isolated_source_count; ++index)
        output.filter.isolated_sources.push_back({input->isolated_sources[index].value});
    output.filter.source_visibility_overrides.reserve(input->source_visibility_override_count);
    for (uint32_t index = 0; index < input->source_visibility_override_count; ++index) {
        const auto &value = input->source_visibility_overrides[index];
        output.filter.source_visibility_overrides.push_back(
            {{value.source.value}, value.visible != 0});
    }
    output.filter.source_material_overrides.reserve(input->source_material_override_count);
    for (uint32_t index = 0; index < input->source_material_override_count; ++index) {
        const auto &value = input->source_material_overrides[index];
        output.filter.source_material_overrides.push_back(
            {{value.source.value}, {value.material.value}});
    }
    output.filter.isolated_nodes.reserve(input->isolated_node_count);
    for (uint32_t index = 0; index < input->isolated_node_count; ++index)
        output.filter.isolated_nodes.push_back(
            {input->isolated_nodes[index].value});
    output.clip_planes.reserve(input->clip_plane_count);
    for (uint32_t index = 0; index < input->clip_plane_count; ++index) {
        const auto &value = input->clip_planes[index];
        nkscene::ClipPlane plane;
        for (uint32_t axis = 0; axis < 3; ++axis)
            plane.normal[axis] = value.normal[axis];
        plane.distance = value.distance;
        plane.enabled = value.enabled != 0;
        output.clip_planes.push_back(plane);
    }
    output.camera.enabled = input->camera.enabled != 0;
    for (uint32_t index = 0; index < 16; ++index)
        output.camera.view_projection[index] = input->camera.view_projection.matrix[index];
    if (input->camera_view_pose_enabled) {
        float direction_length_squared = 0.0f;
        for (uint32_t index = 0; index < 3; ++index) {
            if (!std::isfinite(input->camera_world_position[index]) ||
                !std::isfinite(input->camera_view_direction[index]))
                return NKS_ERROR_INVALID_ARGUMENT;
            direction_length_squared += input->camera_view_direction[index] *
                                        input->camera_view_direction[index];
        }
        if (!std::isfinite(direction_length_squared) || direction_length_squared < 1.0e-12f)
            return NKS_ERROR_INVALID_ARGUMENT;
        output.camera.has_view_pose = true;
        output.camera.orthographic = input->camera_orthographic != 0;
        for (uint32_t index = 0; index < 3; ++index) {
            output.camera.position[index] = input->camera_world_position[index];
            output.camera.view_direction[index] = input->camera_view_direction[index];
        }
    }
    if (input->studio_lighting_enabled) {
        output.studio_lighting.enabled = true;
        for (uint32_t light = 0; light < 3; ++light)
            for (uint32_t axis = 0; axis < 4; ++axis)
                output.studio_lighting.directions[light][axis] =
                    input->studio_light_directions[light * 4 + axis];
        for (uint32_t axis = 0; axis < 4; ++axis) {
            output.studio_lighting.ambient_sky[axis] = input->studio_ambient_sky[axis];
            output.studio_lighting.ambient_ground[axis] = input->studio_ambient_ground[axis];
        }
        for (uint32_t light = 0; light < 3; ++light)
            for (uint32_t axis = 0; axis < 4; ++axis)
                output.studio_lighting.colors[light][axis] =
                    input->studio_light_colors[light * 4 + axis];
        if (input->studio_environment_enabled) {
            for (uint32_t light = 0; light < 3; ++light) {
                const auto radius = input->studio_light_radii[light];
                if (!std::isfinite(radius) || radius < 0.0f || radius > 1.5f)
                    return NKS_ERROR_INVALID_ARGUMENT;
                output.studio_lighting.light_radii[light] = radius;
            }
            const auto reflection = input->studio_environment[0];
            const auto exposure = input->studio_environment[1];
            if (!std::isfinite(reflection) || reflection < 0.0f || reflection > 1.0f ||
                !std::isfinite(exposure) || exposure < 0.0f || exposure > 16.0f)
                return NKS_ERROR_INVALID_ARGUMENT;
            output.studio_lighting.environment = true;
            output.studio_lighting.reflection = reflection;
            output.studio_lighting.exposure = exposure;
            for (uint32_t axis = 0; axis < 4; ++axis)
                if (!std::isfinite(input->studio_edges_on_light[axis]) || input->studio_edges_on_light[axis] < 0.0f ||
                    input->studio_edges_on_light[axis] > 1.0f || !std::isfinite(input->studio_edges_on_dark[axis]) ||
                    input->studio_edges_on_dark[axis] < 0.0f || input->studio_edges_on_dark[axis] > 1.0f)
                    return NKS_ERROR_INVALID_ARGUMENT;
            if (input->studio_edges_on_dark[3] > 0.0f)
                for (uint32_t axis = 0; axis < 3; ++axis) {
                    output.studio_lighting.edges_on_light[axis] = input->studio_edges_on_light[axis];
                    output.studio_lighting.edges_on_dark[axis] = input->studio_edges_on_dark[axis];
                }
            output.studio_lighting.edge_contrast_luminance = input->studio_edges_on_dark[3];
        }
    }
    for (uint32_t axis = 0; axis < 4; ++axis) {
        const auto value = input->studio_surface_detail[axis];
        if (!std::isfinite(value) || value < 0.0f || (axis > 0 && value > 1.0f))
            return NKS_ERROR_INVALID_ARGUMENT;
        output.studio_lighting.surface_detail[axis] = value;
    }
    if (input->workplane_grid_enabled) {
        output.workplane_grid.enabled = true;
        for (uint32_t axis = 0; axis < 4; ++axis) {
            const auto eye = input->workplane_grid_eye_spacing[axis];
            const auto forward = input->workplane_grid_forward[axis];
            const auto right = input->workplane_grid_right[axis];
            const auto up = input->workplane_grid_up[axis];
            if (!std::isfinite(eye) || !std::isfinite(forward) ||
                !std::isfinite(right) || !std::isfinite(up))
                return NKS_ERROR_INVALID_ARGUMENT;
            output.workplane_grid.eye_spacing[axis] = eye;
            output.workplane_grid.forward[axis] = forward;
            output.workplane_grid.right[axis] = right;
            output.workplane_grid.up[axis] = up;
        }
        if (output.workplane_grid.eye_spacing[3] <= 0.0f)
            return NKS_ERROR_INVALID_ARGUMENT;
    }
    return NKS_OK;
}

} // namespace

extern "C" {

nkscene_result NKS_CALL nkscene_render_plan_compile(nkscene_snapshot snapshot_handle,
                                                    const nkscene_render_view *view_input,
                                                    nkscene_render_plan *out_plan) {
    if (!out_plan)
        return NKS_ERROR_INVALID_ARGUMENT;
    *out_plan = 0;
    nkscene::SceneView view;
    const auto view_result = copy_view(view_input, view);
    if (view_result != NKS_OK)
        return view_result;
    const auto snapshot = nkscene::resolve_snapshot_handle(snapshot_handle);
    if (!snapshot)
        return NKS_ERROR_INVALID_HANDLE;

    auto plan = std::make_shared<nkscene::RenderPlan>(nkscene::compile(*snapshot, view));
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto handle = state.plans.create(std::move(plan));
    *out_plan = nkscene::pack_handle(handle);
    return NKS_OK;
}

void NKS_CALL nkscene_render_plan_destroy(nkscene_render_plan plan) {
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    state.plans.remove(nkscene::unpack_handle(plan));
}

nkscene_result NKS_CALL nkscene_render_plan_get_item_count(nkscene_render_plan plan_handle,
                                                           uint64_t *out_count) {
    if (!out_count)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto plan = state.plans.get(nkscene::unpack_handle(plan_handle));
    if (!plan)
        return NKS_ERROR_INVALID_HANDLE;
    *out_count = plan->items().size();
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_render_plan_update(nkscene_render_plan plan_handle,
                                                   nkscene_snapshot snapshot_handle,
                                                   nkscene_change_set changes_handle,
                                                   const nkscene_render_view *view_input,
                                                   nkscene_render_update *out_update) {
    if (!out_update)
        return NKS_ERROR_INVALID_ARGUMENT;
    if (out_update->struct_size < sizeof(nkscene_render_update))
        return NKS_ERROR_INVALID_ARGUMENT;
    nkscene::SceneView view;
    const auto view_result = copy_view(view_input, view);
    if (view_result != NKS_OK)
        return view_result;
    const auto snapshot = nkscene::resolve_snapshot_handle(snapshot_handle);
    const auto changes = nkscene::resolve_change_set_handle(changes_handle);
    if (!snapshot || !changes)
        return NKS_ERROR_INVALID_HANDLE;

    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto plan = writable_plan_locked(state, plan_handle);
    if (!plan)
        return NKS_ERROR_INVALID_HANDLE;
    const auto update = nkscene::update(*plan, *snapshot, *changes, view);
    *out_update = {};
    out_update->struct_size = sizeof(nkscene_render_update);
    out_update->plan_rebuilt = update.plan_rebuilt;
    out_update->geometry_rebuilt = update.geometry_rebuilt;
    out_update->patched_instances = update.patched_instances;
    out_update->patched_visibility = update.patched_visibility;
    out_update->patched_materials = update.patched_materials;
    out_update->rebuilt_batches = update.rebuilt_batches;
    out_update->updated_geometry_resources = update.updated_geometry_resources;
    out_update->updated_material_resources = update.updated_material_resources;
    out_update->invalidated_items = update.invalidated_items;
    out_update->patched_culling = update.patched_culling;
    out_update->visible_items = update.visible_items;
    out_update->culled_items = update.culled_items;
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_render_plan_refresh(nkscene_render_plan plan_handle,
                                                    nkscene_snapshot snapshot_handle,
                                                    const nkscene_render_view *view_input,
                                                    nkscene_render_update *out_update) {
    if (!out_update)
        return NKS_ERROR_INVALID_ARGUMENT;
    if (out_update->struct_size < sizeof(nkscene_render_update))
        return NKS_ERROR_INVALID_ARGUMENT;
    nkscene::SceneView view;
    const auto view_result = copy_view(view_input, view);
    if (view_result != NKS_OK)
        return view_result;
    const auto snapshot = nkscene::resolve_snapshot_handle(snapshot_handle);
    if (!snapshot)
        return NKS_ERROR_INVALID_HANDLE;

    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto plan = writable_plan_locked(state, plan_handle);
    if (!plan)
        return NKS_ERROR_INVALID_HANDLE;
    const auto update = nkscene::refresh(*plan, *snapshot, view);
    *out_update = {};
    out_update->struct_size = sizeof(nkscene_render_update);
    out_update->plan_rebuilt = update.plan_rebuilt;
    out_update->geometry_rebuilt = update.geometry_rebuilt;
    out_update->patched_instances = update.patched_instances;
    out_update->patched_visibility = update.patched_visibility;
    out_update->patched_materials = update.patched_materials;
    out_update->rebuilt_batches = update.rebuilt_batches;
    out_update->updated_geometry_resources = update.updated_geometry_resources;
    out_update->updated_material_resources = update.updated_material_resources;
    out_update->invalidated_items = update.invalidated_items;
    out_update->patched_culling = update.patched_culling;
    out_update->visible_items = update.visible_items;
    out_update->culled_items = update.culled_items;
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_render_plan_pick(nkscene_render_plan plan_handle,
                                                 nkscene_snapshot snapshot_handle,
                                                 uint32_t primitive, const float world_position[3],
                                                 float depth,
                                                 nkscene_render_pick_result *out_result) {
    if (!world_position || !out_result)
        return NKS_ERROR_INVALID_ARGUMENT;
    const auto snapshot = nkscene::resolve_snapshot_handle(snapshot_handle);
    if (!snapshot)
        return NKS_ERROR_INVALID_HANDLE;
    std::shared_ptr<nkscene::RenderPlan> plan;
    {
        auto &state = registry();
        std::lock_guard lock(state.mutex);
        plan = state.plans.get(nkscene::unpack_handle(plan_handle));
        if (!plan)
            return NKS_ERROR_INVALID_HANDLE;
    }
    const auto result =
        nkscene::pick(*plan, *snapshot, primitive,
                      {world_position[0], world_position[1], world_position[2]}, depth);
    *out_result = {};
    out_result->node.value = result.node.value;
    out_result->source.value = result.source.value;
    out_result->subelement = result.subelement.value;
    out_result->world_position[0] = result.worldPosition.x;
    out_result->world_position[1] = result.worldPosition.y;
    out_result->world_position[2] = result.worldPosition.z;
    out_result->depth = result.depth;
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_render_spatial_index_create(
    nkscene_snapshot snapshot_handle, nkscene_render_spatial_index *out_index) {
    if (!out_index)
        return NKS_ERROR_INVALID_ARGUMENT;
    *out_index = 0;
    const auto snapshot = nkscene::resolve_snapshot_handle(snapshot_handle);
    if (!snapshot)
        return NKS_ERROR_INVALID_HANDLE;
    auto index = std::make_shared<nkscene::SceneSpatialIndex>(*snapshot);
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto handle = state.spatial_indices.create(std::move(index));
    if (!handle.valid())
        return NKS_ERROR_OUT_OF_MEMORY;
    *out_index = nkscene::pack_handle(handle);
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_render_spatial_index_create_with_view(
    nkscene_snapshot snapshot_handle, const nkscene_render_view *view_input,
    nkscene_render_spatial_index *out_index) {
    if (!out_index)
        return NKS_ERROR_INVALID_ARGUMENT;
    *out_index = 0;
    nkscene::SceneView view;
    const auto view_result = copy_view(view_input, view);
    if (view_result != NKS_OK)
        return view_result;
    const auto snapshot = nkscene::resolve_snapshot_handle(snapshot_handle);
    if (!snapshot)
        return NKS_ERROR_INVALID_HANDLE;
    auto index = std::make_shared<nkscene::SceneSpatialIndex>(*snapshot, &view);
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto handle = state.spatial_indices.create(std::move(index));
    if (!handle.valid())
        return NKS_ERROR_OUT_OF_MEMORY;
    *out_index = nkscene::pack_handle(handle);
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_render_spatial_index_update_node(
    nkscene_render_spatial_index index_handle, nkscene_snapshot snapshot_handle,
    nkscene_node_id node, uint32_t *out_updated) {
    if (!out_updated)
        return NKS_ERROR_INVALID_ARGUMENT;
    *out_updated = 0;
    const auto snapshot = nkscene::resolve_snapshot_handle(snapshot_handle);
    if (!snapshot)
        return NKS_ERROR_INVALID_HANDLE;
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto index = state.spatial_indices.get(nkscene::unpack_handle(index_handle));
    if (!index)
        return NKS_ERROR_INVALID_HANDLE;
    *out_updated = index->update_node_bounds(*snapshot, {node.value}) ? 1u : 0u;
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_render_spatial_index_update_nodes(
    nkscene_render_spatial_index index_handle, nkscene_snapshot snapshot_handle,
    const nkscene_node_id *nodes, uint64_t node_count, uint32_t *out_updated) {
    if (!out_updated || (node_count != 0 && !nodes) ||
        node_count > std::numeric_limits<std::size_t>::max() / sizeof(nkscene::NodeId))
        return NKS_ERROR_INVALID_ARGUMENT;
    *out_updated = 0;
    const auto snapshot = nkscene::resolve_snapshot_handle(snapshot_handle);
    if (!snapshot)
        return NKS_ERROR_INVALID_HANDLE;
    std::vector<nkscene::NodeId> changed;
    changed.reserve(static_cast<std::size_t>(node_count));
    for (uint64_t index = 0; index < node_count; ++index)
        changed.push_back({nodes[index].value});
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto spatial = state.spatial_indices.get(nkscene::unpack_handle(index_handle));
    if (!spatial)
        return NKS_ERROR_INVALID_HANDLE;
    *out_updated = spatial->update_node_bounds(*snapshot, changed) ? 1u : 0u;
    return NKS_OK;
}

void NKS_CALL nkscene_render_spatial_index_destroy(nkscene_render_spatial_index index) {
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    state.spatial_indices.remove(nkscene::unpack_handle(index));
}

nkscene_result NKS_CALL nkscene_render_spatial_index_get_revision(
    nkscene_render_spatial_index index_handle, uint64_t *out_revision) {
    if (!out_revision)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto index = state.spatial_indices.get(nkscene::unpack_handle(index_handle));
    if (!index)
        return NKS_ERROR_INVALID_HANDLE;
    *out_revision = index->source_revision();
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_render_spatial_index_query_bounds(
    nkscene_render_spatial_index index_handle, const nkscene_bounds *bounds, uint64_t *out_count) {
    if (!bounds || !out_count)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto index = state.spatial_indices.get(nkscene::unpack_handle(index_handle));
    if (!index)
        return NKS_ERROR_INVALID_HANDLE;
    nkscene::Bounds query;
    for (uint32_t axis = 0; axis < 3; ++axis) {
        query.minimum[axis] = bounds->minimum[axis];
        query.maximum[axis] = bounds->maximum[axis];
    }
    query.valid = bounds->valid != 0;
    *out_count = index->query_bounds(query).size();
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_render_spatial_index_query_ray(
    nkscene_render_spatial_index index_handle, const nkscene_render_ray *ray, uint64_t *out_count) {
    if (!ray || !out_count)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto index = state.spatial_indices.get(nkscene::unpack_handle(index_handle));
    if (!index)
        return NKS_ERROR_INVALID_HANDLE;
    const nkscene::Ray query{{ray->origin[0], ray->origin[1], ray->origin[2]},
                             {ray->direction[0], ray->direction[1], ray->direction[2]}};
    *out_count = index->query_ray(query).size();
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_render_spatial_index_get_node(
    nkscene_render_spatial_index index_handle, uint64_t result_index,
    nkscene_render_spatial_node *out_result) {
    if (!out_result)
        return NKS_ERROR_INVALID_ARGUMENT;
    *out_result = {};
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto index = state.spatial_indices.get(nkscene::unpack_handle(index_handle));
    if (!index)
        return NKS_ERROR_INVALID_HANDLE;
    const auto node = index->query_result(result_index);
    if (!node.valid())
        return NKS_ERROR_INVALID_ARGUMENT;
    out_result->node.value = node.value;
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_render_spatial_index_pick_ray(
    nkscene_render_spatial_index index_handle, const nkscene_render_ray *ray,
    nkscene_render_pick_result *out_result) {
    if (!ray || !out_result)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto index = state.spatial_indices.get(nkscene::unpack_handle(index_handle));
    if (!index)
        return NKS_ERROR_INVALID_HANDLE;
    const nkscene::Ray query{{ray->origin[0], ray->origin[1], ray->origin[2]},
                             {ray->direction[0], ray->direction[1], ray->direction[2]}};
    const auto result = index->pick_ray(query);
    *out_result = {};
    out_result->node.value = result.node.value;
    out_result->source.value = result.source.value;
    out_result->subelement = result.subelement.value;
    out_result->world_position[0] = result.worldPosition.x;
    out_result->world_position[1] = result.worldPosition.y;
    out_result->world_position[2] = result.worldPosition.z;
    out_result->depth = result.depth;
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_render_spatial_index_pick_ray_with_view(
    nkscene_render_spatial_index index_handle, const nkscene_render_view *view_input,
    const nkscene_render_ray *ray, nkscene_render_pick_result *out_result) {
    if (!view_input || !ray || !out_result)
        return NKS_ERROR_INVALID_ARGUMENT;
    nkscene::SceneView view;
    const auto view_result = copy_view(view_input, view);
    if (view_result != NKS_OK)
        return view_result;
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto index = state.spatial_indices.get(nkscene::unpack_handle(index_handle));
    if (!index)
        return NKS_ERROR_INVALID_HANDLE;
    const nkscene::Ray query{{ray->origin[0], ray->origin[1], ray->origin[2]},
                             {ray->direction[0], ray->direction[1], ray->direction[2]}};
    const auto result = index->pick_ray(query, view);
    *out_result = {};
    out_result->node.value = result.node.value;
    out_result->source.value = result.source.value;
    out_result->subelement = result.subelement.value;
    out_result->world_position[0] = result.worldPosition.x;
    out_result->world_position[1] = result.worldPosition.y;
    out_result->world_position[2] = result.worldPosition.z;
    out_result->depth = result.depth;
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_render_spatial_index_pick_ray_with_view_edges(
    nkscene_render_spatial_index index_handle, const nkscene_render_view *view_input,
    const nkscene_render_ray *ray, float angular_tolerance,
    nkscene_render_pick_result *out_result) {
    if (!view_input || !ray || !out_result || !std::isfinite(angular_tolerance) ||
        angular_tolerance < 0.0f)
        return NKS_ERROR_INVALID_ARGUMENT;
    nkscene::SceneView view;
    const auto view_result = copy_view(view_input, view);
    if (view_result != NKS_OK)
        return view_result;
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto index = state.spatial_indices.get(nkscene::unpack_handle(index_handle));
    if (!index)
        return NKS_ERROR_INVALID_HANDLE;
    const nkscene::Ray query{{ray->origin[0], ray->origin[1], ray->origin[2]},
                             {ray->direction[0], ray->direction[1], ray->direction[2]}};
    const auto result = index->pick_ray_with_edges(query, view, angular_tolerance);
    *out_result = {};
    out_result->node.value = result.node.value;
    out_result->source.value = result.source.value;
    out_result->subelement = result.subelement.value;
    out_result->world_position[0] = result.worldPosition.x;
    out_result->world_position[1] = result.worldPosition.y;
    out_result->world_position[2] = result.worldPosition.z;
    out_result->depth = result.depth;
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_render_spatial_index_pick_rays(
    nkscene_render_spatial_index index_handle, const nkscene_render_ray *rays,
    uint64_t ray_count, nkscene_render_pick_result *out_results) {
    if ((ray_count != 0 && (!rays || !out_results)))
        return NKS_ERROR_INVALID_ARGUMENT;
    if (ray_count >
            std::numeric_limits<std::size_t>::max() / sizeof(nkscene_render_ray) ||
        ray_count > std::numeric_limits<std::size_t>::max() /
                        sizeof(nkscene_render_pick_result) ||
        ray_count > std::numeric_limits<std::size_t>::max() / sizeof(nkscene::Ray) ||
        ray_count > std::numeric_limits<std::size_t>::max() /
                        sizeof(nkscene::PickResult))
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto index = state.spatial_indices.get(nkscene::unpack_handle(index_handle));
    if (!index)
        return NKS_ERROR_INVALID_HANDLE;

    try {
        std::vector<nkscene::Ray> queries;
        queries.reserve(static_cast<std::size_t>(ray_count));
        for (uint64_t i = 0; i < ray_count; ++i)
            queries.push_back(
                {{rays[i].origin[0], rays[i].origin[1], rays[i].origin[2]},
                 {rays[i].direction[0], rays[i].direction[1], rays[i].direction[2]}});
        const auto results = index->pick_rays(queries);
        for (uint64_t i = 0; i < ray_count; ++i) {
            const auto &result = results[static_cast<std::size_t>(i)];
            out_results[i] = {};
            out_results[i].node.value = result.node.value;
            out_results[i].source.value = result.source.value;
            out_results[i].subelement = result.subelement.value;
            out_results[i].world_position[0] = result.worldPosition.x;
            out_results[i].world_position[1] = result.worldPosition.y;
            out_results[i].world_position[2] = result.worldPosition.z;
            out_results[i].depth = result.depth;
        }
    } catch (const std::bad_alloc &) {
        return NKS_ERROR_OUT_OF_MEMORY;
    } catch (const std::length_error &) {
        return NKS_ERROR_INVALID_ARGUMENT;
    }
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_render_spatial_index_sample_rays(
    nkscene_render_spatial_index index_handle, const nkscene_render_ray *rays,
    uint64_t ray_count, nkscene_render_surface_sample *out_samples) {
    if (ray_count != 0 && (!rays || !out_samples))
        return NKS_ERROR_INVALID_ARGUMENT;
    if (ray_count > std::numeric_limits<std::size_t>::max() / sizeof(nkscene::SurfaceSample))
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto index = state.spatial_indices.get(nkscene::unpack_handle(index_handle));
    if (!index)
        return NKS_ERROR_INVALID_HANDLE;
    try {
        std::vector<nkscene::Ray> queries;
        queries.reserve(static_cast<std::size_t>(ray_count));
        for (uint64_t i = 0; i < ray_count; ++i)
            queries.push_back(
                {{rays[i].origin[0], rays[i].origin[1], rays[i].origin[2]},
                 {rays[i].direction[0], rays[i].direction[1], rays[i].direction[2]}});
        const auto samples = index->sample_rays(queries);
        for (uint64_t i = 0; i < ray_count; ++i) {
            const auto &sample = samples[static_cast<std::size_t>(i)];
            auto &out = out_samples[i];
            out = {};
            out.hit = sample.hit ? 1u : 0u;
            out.node.value = sample.node.value;
            out.source.value = sample.source.value;
            out.world_position[0] = sample.worldPosition.x;
            out.world_position[1] = sample.worldPosition.y;
            out.world_position[2] = sample.worldPosition.z;
            out.normal[0] = sample.normal.x;
            out.normal[1] = sample.normal.y;
            out.normal[2] = sample.normal.z;
            out.depth = sample.depth;
            for (std::size_t channel = 0; channel < 4; ++channel)
                out.albedo[channel] = sample.albedo[channel];
        }
    } catch (const std::bad_alloc &) {
        return NKS_ERROR_OUT_OF_MEMORY;
    } catch (const std::length_error &) {
        return NKS_ERROR_INVALID_ARGUMENT;
    }
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_render_executor_create(nkgpu_renderer renderer,
                                                       nkscene_render_executor *out_executor) {
    if (!out_executor)
        return NKS_ERROR_INVALID_ARGUMENT;
    *out_executor = 0;
    auto executor = std::make_shared<nkscene::NativeKitGpuExecutor>(renderer);
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto handle = state.executors.create(std::move(executor));
    if (!handle.valid())
        return NKS_ERROR_OUT_OF_MEMORY;
    *out_executor = nkscene::pack_handle(handle);
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_render_executor_create_from_renderer_id(
    uint32_t renderer_id, nkscene_render_executor *out_executor) {
    if (!renderer_id)
        return NKS_ERROR_INVALID_ARGUMENT;
    nkgpu_renderer renderer{};
    renderer.id = renderer_id;
    const auto created = nkscene_render_executor_create(renderer, out_executor);
    if (created != NKS_OK)
        return created;
    if (!nkgpu_renderer_is_headless(renderer)) {
        auto &state = registry();
        std::lock_guard lock(state.mutex);
        state.render_owned.insert(state.executors.get(nkscene::unpack_handle(*out_executor)).get());
    }
    return NKS_OK;
}

void NKS_CALL nkscene_render_executor_destroy(nkscene_render_executor executor) {
    std::shared_ptr<nkscene::NativeKitGpuExecutor> removed;
    bool render_owned = false;
    {
        auto &state = registry();
        std::lock_guard lock(state.mutex);
        removed = state.executors.remove(nkscene::unpack_handle(executor));
        if (removed) {
            state.image_steps.erase(removed.get());
            render_owned = state.render_owned.erase(removed.get()) != 0;
        }
    }
    release_executor(std::move(removed), render_owned);
}

nkscene_result NKS_CALL nkscene_render_executor_execute(nkscene_render_executor executor_handle,
                                                        nkscene_render_plan plan_handle,
                                                        nkscene_snapshot snapshot_handle,
                                                        nkscene_render_execution_stats *out_stats) {
    if (!out_stats)
        return NKS_ERROR_INVALID_ARGUMENT;
    if (out_stats->struct_size < sizeof(nkscene_render_execution_stats))
        return NKS_ERROR_INVALID_ARGUMENT;
    const auto snapshot = nkscene::resolve_snapshot_handle(snapshot_handle);
    if (!snapshot)
        return NKS_ERROR_INVALID_HANDLE;

    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto executor = state.executors.get(nkscene::unpack_handle(executor_handle));
    const auto plan = state.plans.get(nkscene::unpack_handle(plan_handle));
    if (!executor || !plan)
        return NKS_ERROR_INVALID_HANDLE;

    const auto stats = executor->execute(*plan, *snapshot);
    *out_stats = {};
    out_stats->struct_size = sizeof(nkscene_render_execution_stats);
    out_stats->result = stats.result;
    out_stats->geometry_resources_created = stats.geometry_resources_created;
    out_stats->geometry_resources_updated = stats.geometry_resources_updated;
    out_stats->material_resources_created = stats.material_resources_created;
    out_stats->material_resources_updated = stats.material_resources_updated;
    out_stats->instance_buffers_created = stats.instance_buffers_created;
    out_stats->instance_records_updated = stats.instance_records_updated;
    out_stats->commands = stats.commands;
    out_stats->draw_calls = stats.draw_calls;
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_render_executor_get_last_result(
    nkscene_render_executor executor_handle, nkgpu_result *out_result) {
    if (!out_result)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto executor = state.executors.get(nkscene::unpack_handle(executor_handle));
    if (!executor)
        return NKS_ERROR_INVALID_HANDLE;
    *out_result = executor->last_result();
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_render_executor_capture_rgba8(
    nkscene_render_executor executor_handle, nkscene_render_plan plan_handle,
    nkscene_snapshot snapshot_handle, uint32_t width, uint32_t height, float clear_red,
    float clear_green, float clear_blue, float clear_alpha, uint8_t *pixels,
    uint64_t pixel_size) {
    if (!width || !height || !pixels || pixel_size != static_cast<uint64_t>(width) * height * 4u)
        return NKS_ERROR_INVALID_ARGUMENT;
    const auto snapshot = nkscene::resolve_snapshot_handle(snapshot_handle);
    if (!snapshot)
        return NKS_ERROR_INVALID_HANDLE;
    return capture_with(executor_handle, plan_handle, [&](nkscene::NativeKitGpuExecutor &executor,
                                                          const nkscene::RenderPlan &plan) -> nkscene_result {
        std::vector<std::uint8_t> captured;
        const auto result = executor.capture_rgba8(plan, *snapshot, width, height,
            {clear_red, clear_green, clear_blue, clear_alpha}, captured);
        if (result != NKGPU_OK)
            return NKS_ERROR_INVALID_ARGUMENT;
        if (captured.size() != pixel_size)
            return NKS_ERROR_INVALID_ARGUMENT;
        std::memcpy(pixels, captured.data(), captured.size());
        return NKS_OK;
    });
}

nkscene_result NKS_CALL nkscene_render_executor_capture_depth(
    nkscene_render_executor executor_handle, nkscene_render_plan plan_handle,
    nkscene_snapshot snapshot_handle, uint32_t width, uint32_t height, uint8_t *depth,
    uint64_t depth_size) {
    if (!width || !height || !depth ||
        depth_size != static_cast<uint64_t>(width) * height * sizeof(float))
        return NKS_ERROR_INVALID_ARGUMENT;
    const auto snapshot = nkscene::resolve_snapshot_handle(snapshot_handle);
    if (!snapshot)
        return NKS_ERROR_INVALID_HANDLE;
    return capture_with(executor_handle, plan_handle, [&](nkscene::NativeKitGpuExecutor &executor,
                                                          const nkscene::RenderPlan &plan) -> nkscene_result {
        std::vector<float> captured;
        if (executor.capture_depth(plan, *snapshot, width, height, captured) != NKGPU_OK)
            return NKS_ERROR_INVALID_ARGUMENT;
        if (captured.size() * sizeof(float) != depth_size)
            return NKS_ERROR_INVALID_ARGUMENT;
        std::memcpy(depth, captured.data(), depth_size);
        return NKS_OK;
    });
}

nkscene_result NKS_CALL nkscene_render_executor_capture_surface_ids(
    nkscene_render_executor executor_handle, nkscene_render_plan plan_handle,
    nkscene_snapshot snapshot_handle, uint32_t width, uint32_t height, uint8_t *objects,
    uint64_t objects_size, uint8_t *faces, uint64_t faces_size) {
    const auto expected = static_cast<uint64_t>(width) * height * sizeof(std::uint32_t);
    if (!width || !height || !objects || !faces || objects_size != expected || faces_size != expected)
        return NKS_ERROR_INVALID_ARGUMENT;
    const auto snapshot = nkscene::resolve_snapshot_handle(snapshot_handle);
    if (!snapshot)
        return NKS_ERROR_INVALID_HANDLE;
    return capture_with(executor_handle, plan_handle, [&](nkscene::NativeKitGpuExecutor &executor,
                                                          const nkscene::RenderPlan &plan) -> nkscene_result {
        std::vector<std::uint32_t> ids, subelements;
        if (executor.capture_pick_ids(plan, *snapshot, width, height, ids, &subelements) != NKGPU_OK)
            return NKS_ERROR_INVALID_ARGUMENT;
        if (ids.size() * sizeof(std::uint32_t) != expected || subelements.size() * sizeof(std::uint32_t) != expected)
            return NKS_ERROR_INVALID_ARGUMENT;
        std::memcpy(objects, ids.data(), expected);
        std::memcpy(faces, subelements.data(), expected);
        return NKS_OK;
    });
}

nkscene_result NKS_CALL nkscene_render_executor_render_image_step(
    nkscene_render_executor executor_handle, nkscene_render_plan plan_handle,
    nkscene_snapshot snapshot_handle, uint32_t width, uint32_t height, uint32_t sample_count,
    float clear_red, float clear_green, float clear_blue, float clear_alpha,
    nk_surface_frame_step *out_step) {
    if (!width || !height || !sample_count || !out_step)
        return NKS_ERROR_INVALID_ARGUMENT;
    *out_step = 0;
    for (const auto component : {clear_red, clear_green, clear_blue, clear_alpha})
        if (!std::isfinite(component))
            return NKS_ERROR_INVALID_ARGUMENT;
    const auto snapshot = nkscene::resolve_snapshot_handle(snapshot_handle);
    if (!snapshot)
        return NKS_ERROR_INVALID_HANDLE;
    auto step = std::make_unique<RenderImageStep>();
    {
        auto &state = registry();
        std::lock_guard lock(state.mutex);
        const auto executor = state.executors.get(nkscene::unpack_handle(executor_handle));
        step->plan = state.plans.get(nkscene::unpack_handle(plan_handle));
        if (!executor || !step->plan)
            return NKS_ERROR_INVALID_HANDLE;
        step->executor = executor;
        step->steps = image_steps_locked(state, *executor);
    }
    step->snapshot = snapshot;
    step->width = width;
    step->height = height;
    step->sample_count = sample_count;
    step->clear = {clear_red, clear_green, clear_blue, clear_alpha};
    auto steps = step->steps;
    {
        std::lock_guard lock(steps->mutex);
        ++steps->pending;
    }
    // From here the step's release owns it, and undoes the pending count, on every path.
    auto *queued = step.release();
    if (nk_surface_frame_step_create(run_render_image_step, release_render_image_step, queued,
                                     out_step) != NK_OK) {
        release_render_image_step(queued);
        return NKS_ERROR_INVALID_STATE;
    }
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_render_executor_get_image_status(
    nkscene_render_executor executor_handle, nkscene_render_image_status *out_status) {
    if (!out_status || out_status->struct_size < sizeof(nkscene_render_image_status))
        return NKS_ERROR_INVALID_ARGUMENT;
    std::shared_ptr<RenderImageSteps> steps;
    {
        auto &state = registry();
        std::lock_guard lock(state.mutex);
        const auto executor = state.executors.get(nkscene::unpack_handle(executor_handle));
        if (!executor)
            return NKS_ERROR_INVALID_HANDLE;
        steps = image_steps_locked(state, *executor);
    }
    std::lock_guard lock(steps->mutex);
    const auto size = out_status->struct_size;
    *out_status = {};
    out_status->struct_size = size;
    if (steps->image.id && nk_graphics_image_retain(steps->image) == NK_OK)
        out_status->image_id = steps->image.id;
    out_status->width = out_status->image_id ? steps->width : 0;
    out_status->height = out_status->image_id ? steps->height : 0;
    out_status->sample_count = steps->sample_count;
    out_status->max_sample_count = steps->max_sample_count;
    out_status->result = steps->result;
    out_status->pending = steps->pending;
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_render_executor_pick_pixel(nkscene_render_executor executor_handle,
                                                           nkscene_render_plan plan_handle,
                                                           nkscene_snapshot snapshot_handle,
                                                           uint32_t width, uint32_t height,
                                                           uint32_t x, uint32_t y,
                                                           nkscene_render_pick_result *out_result) {
    if (!out_result)
        return NKS_ERROR_INVALID_ARGUMENT;
    const auto snapshot = nkscene::resolve_snapshot_handle(snapshot_handle);
    if (!snapshot)
        return NKS_ERROR_INVALID_HANDLE;

    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto executor = state.executors.get(nkscene::unpack_handle(executor_handle));
    const auto plan = state.plans.get(nkscene::unpack_handle(plan_handle));
    if (!executor || !plan)
        return NKS_ERROR_INVALID_HANDLE;

    nkscene::PickResult result;
    const auto gpu_result = executor->pick_pixel(*plan, *snapshot, width, height, x, y, &result);
    *out_result = {};
    out_result->node.value = result.node.value;
    out_result->source.value = result.source.value;
    out_result->subelement = result.subelement.value;
    out_result->world_position[0] = result.worldPosition.x;
    out_result->world_position[1] = result.worldPosition.y;
    out_result->world_position[2] = result.worldPosition.z;
    out_result->depth = result.depth;
    return gpu_result == NKGPU_OK ? NKS_OK : NKS_ERROR_INVALID_STATE;
}

nkscene_result NKS_CALL nkscene_render_executor_pick_pixel_begin(
    nkscene_render_executor executor_handle, nkscene_render_plan plan_handle,
    nkscene_snapshot snapshot_handle, uint32_t width, uint32_t height, uint32_t x, uint32_t y,
    nkscene_render_pick_request *out_request) {
    if (!out_request)
        return NKS_ERROR_INVALID_ARGUMENT;
    *out_request = 0;
    const auto snapshot = nkscene::resolve_snapshot_handle(snapshot_handle);
    if (!snapshot)
        return NKS_ERROR_INVALID_HANDLE;

    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto executor = state.executors.get(nkscene::unpack_handle(executor_handle));
    const auto plan = state.plans.get(nkscene::unpack_handle(plan_handle));
    if (!executor || !plan)
        return NKS_ERROR_INVALID_HANDLE;

    std::shared_ptr<nkscene::GpuPickRequest> request;
    const auto gpu_result =
        executor->begin_pick_pixel(*plan, *snapshot, width, height, x, y, request);
    if (gpu_result != NKGPU_OK)
        return NKS_ERROR_INVALID_STATE;
    const auto handle = state.pick_requests.create(std::move(request));
    if (!handle.valid())
        return NKS_ERROR_OUT_OF_MEMORY;
    *out_request = nkscene::pack_handle(handle);
    return NKS_OK;
}

void NKS_CALL nkscene_render_pick_request_destroy(nkscene_render_pick_request request) {
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    state.pick_requests.remove(nkscene::unpack_handle(request));
}

nkscene_result NKS_CALL nkscene_render_executor_pick_pixel_poll(
    nkscene_render_executor executor_handle, nkscene_render_pick_request request_handle,
    nkscene_render_plan plan_handle, nkscene_snapshot snapshot_handle, uint32_t *out_state,
    nkgpu_result *out_error, nkscene_render_pick_result *out_result) {
    if (!out_state || !out_error || !out_result)
        return NKS_ERROR_INVALID_ARGUMENT;
    *out_state = NKS_RENDER_PICK_FAILED;
    *out_error = NKGPU_ERROR_INVALID_HANDLE;
    *out_result = {};
    const auto snapshot = nkscene::resolve_snapshot_handle(snapshot_handle);
    if (!snapshot)
        return NKS_ERROR_INVALID_HANDLE;

    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto executor = state.executors.get(nkscene::unpack_handle(executor_handle));
    const auto request = state.pick_requests.get(nkscene::unpack_handle(request_handle));
    const auto plan = state.plans.get(nkscene::unpack_handle(plan_handle));
    if (!executor || !request || !plan)
        return NKS_ERROR_INVALID_HANDLE;

    nkscene::PickResult result;
    *out_state = executor->poll_pick_pixel(*request, *plan, *snapshot, &result, out_error);
    out_result->node.value = result.node.value;
    out_result->source.value = result.source.value;
    out_result->subelement = result.subelement.value;
    out_result->world_position[0] = result.worldPosition.x;
    out_result->world_position[1] = result.worldPosition.y;
    out_result->world_position[2] = result.worldPosition.z;
    out_result->depth = result.depth;
    return NKS_OK;
}

} // extern "C"
