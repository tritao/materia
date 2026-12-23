#include "nativekit_scene_render.h"

#include <assert.h>
#include <stddef.h>

static void resource_batches_publish_complete_data(void) {
    nkscene_scene scene = NKS_INVALID_SCENE;
    assert(nkscene_scene_create(&scene) == NKS_OK);

    const nkscene_geometry_vertex vertices[] = {
        {{0.0f, 0.0f, 0.0f}}, {{1.0f, 0.0f, 0.0f}}, {{0.0f, 1.0f, 0.0f}}};
    nkscene_geometry_data geometry_data[2] = {{0}};
    for (size_t index = 0; index < 2; ++index) {
        geometry_data[index].struct_size = sizeof(geometry_data[index]);
        geometry_data[index].vertices = vertices;
        geometry_data[index].vertex_count = 3;
        geometry_data[index].bounds.valid = 1;
        geometry_data[index].bounds.maximum[0] = (float)index + 1.0f;
        geometry_data[index].bounds.maximum[1] = 1.0f;
    }

    nkscene_geometry_data invalid_geometry[2] = {geometry_data[0], geometry_data[1]};
    invalid_geometry[1].struct_size = 0;
    nkscene_geometry_id first_geometry = {77};
    assert(nkscene_geometry_create_batch(scene, invalid_geometry, 2, &first_geometry) ==
           NKS_ERROR_INVALID_ARGUMENT);
    assert(first_geometry.value == 77);
    assert(nkscene_geometry_create_batch(scene, geometry_data, 2, &first_geometry) == NKS_OK);
    assert(first_geometry.value == 1);
    nkscene_geometry_id next_geometry = NKS_INVALID_GEOMETRY;
    assert(nkscene_geometry_create(scene, &next_geometry) == NKS_OK);
    assert(next_geometry.value == first_geometry.value + 2);

    nkscene_material_data material_data[2] = {{0}};
    for (size_t index = 0; index < 2; ++index) {
        material_data[index].struct_size = sizeof(material_data[index]);
        material_data[index].base_color[0] = 0.2f + (float)index * 0.2f;
        material_data[index].base_color[1] = 0.4f;
        material_data[index].base_color[2] = 0.8f;
        material_data[index].base_color[3] = 1.0f;
        material_data[index].opacity = 1.0f;
        material_data[index].flags = NKS_MATERIAL_OPAQUE;
    }
    nkscene_material_data invalid_material[2] = {material_data[0], material_data[1]};
    invalid_material[1].struct_size = 0;
    nkscene_material_id first_material = {77};
    assert(nkscene_material_create_batch(scene, invalid_material, 2, &first_material) ==
           NKS_ERROR_INVALID_ARGUMENT);
    assert(first_material.value == 77);
    assert(nkscene_material_create_batch(scene, material_data, 2, &first_material) == NKS_OK);
    assert(first_material.value == 1);
    nkscene_material_id next_material = NKS_INVALID_MATERIAL;
    assert(nkscene_material_create(scene, &next_material) == NKS_OK);
    assert(next_material.value == first_material.value + 2);

    nkscene_transaction transaction = NKS_INVALID_TRANSACTION;
    assert(nkscene_transaction_begin(scene, &transaction) == NKS_OK);
    nkscene_node_id node = NKS_INVALID_NODE;
    assert(nkscene_tx_create_node(transaction, &node) == NKS_OK);
    assert(nkscene_tx_set_geometry(transaction, node, first_geometry) == NKS_OK);
    assert(nkscene_tx_set_material(transaction, node, first_material) == NKS_OK);
    assert(nkscene_transaction_commit(transaction) == NKS_OK);

    nkscene_snapshot snapshot = {0};
    assert(nkscene_scene_snapshot(scene, &snapshot) == NKS_OK);
    nkscene_snapshot_node node_data = {0};
    node_data.struct_size = sizeof(node_data);
    assert(nkscene_snapshot_get_node(snapshot, 0, &node_data) == NKS_OK);
    assert(node_data.node.value == node.value);
    assert(node_data.geometry.value == first_geometry.value);
    assert(node_data.material.value == first_material.value);
    assert(node_data.bounds.valid == 1);
    assert(node_data.bounds.maximum[0] == 1.0f);

    nkscene_snapshot_destroy(snapshot);
    nkscene_scene_destroy(scene);
}

int main(void) {
    resource_batches_publish_complete_data();
    nkscene_scene scene = NKS_INVALID_SCENE;
    assert(nkscene_scene_create(&scene) == NKS_OK);

    nkscene_geometry_id geometry = NKS_INVALID_GEOMETRY;
    nkscene_material_id material = NKS_INVALID_MATERIAL;
    assert(nkscene_geometry_create(scene, &geometry) == NKS_OK);
    assert(nkscene_material_create(scene, &material) == NKS_OK);

    const nkscene_geometry_vertex vertices[] = {
        {{0.0f, 0.0f, 0.0f}},
        {{1.0f, 0.0f, 0.0f}},
        {{0.0f, 1.0f, 0.0f}},
    };
    nkscene_geometry_data geometry_data = {0};
    geometry_data.struct_size = sizeof(geometry_data);
    geometry_data.vertices = vertices;
    geometry_data.vertex_count = 3;
    geometry_data.bounds.valid = 1;
    geometry_data.bounds.maximum[0] = 1.0f;
    geometry_data.bounds.maximum[1] = 1.0f;
    assert(nkscene_geometry_set_data(scene, geometry, &geometry_data) == NKS_OK);

    nkscene_material_data material_data = {0};
    material_data.struct_size = sizeof(material_data);
    material_data.base_color[0] = 0.2f;
    material_data.base_color[1] = 0.4f;
    material_data.base_color[2] = 0.8f;
    material_data.base_color[3] = 1.0f;
    material_data.opacity = 1.0f;
    material_data.flags = NKS_MATERIAL_OPAQUE;
    assert(nkscene_material_set_data(scene, material, &material_data) == NKS_OK);

    nkscene_transaction transaction = NKS_INVALID_TRANSACTION;
    assert(nkscene_transaction_begin(scene, &transaction) == NKS_OK);
    nkscene_node_id node = NKS_INVALID_NODE;
    assert(nkscene_tx_create_node(transaction, &node) == NKS_OK);
    assert(nkscene_tx_set_geometry(transaction, node, geometry) == NKS_OK);
    assert(nkscene_tx_set_material(transaction, node, material) == NKS_OK);
    nkscene_change_set changes = {0};
    assert(nkscene_transaction_commit_with_changes(transaction, &changes) == NKS_OK);

    nkscene_snapshot snapshot = {0};
    assert(nkscene_scene_snapshot(scene, &snapshot) == NKS_OK);
    uint64_t revision = 0;
    assert(nkscene_snapshot_get_revision(snapshot, &revision) == NKS_OK);
    assert(revision == 1);
    assert(nkscene_change_set_get_revision(changes, &revision) == NKS_OK);
    assert(revision == 1);

    nkscene_render_view view = {0};
    view.struct_size = sizeof(view);
    view.camera.enabled = 1;
    view.camera.view_projection.matrix[0] = 1.0f;
    view.camera.view_projection.matrix[5] = 1.0f;
    view.camera.view_projection.matrix[10] = 1.0f;
    view.camera.view_projection.matrix[15] = 1.0f;
    view.camera_view_pose_enabled = 1;
    view.camera_world_position[2] = 2.0f;
    view.camera_view_direction[2] = 1.0f;
    nkscene_render_plan plan = {0};
    /* Override arrays are validated, and a view shorter than the current struct is refused. */
    view.diagnostic_override_count = 1;
    assert(nkscene_render_plan_compile(snapshot, &view, &plan) == NKS_ERROR_INVALID_ARGUMENT);
    view.diagnostic_override_count = 0;
    view.struct_size = offsetof(nkscene_render_view, diagnostic_overrides);
    assert(nkscene_render_plan_compile(snapshot, &view, &plan) == NKS_ERROR_INVALID_ARGUMENT);
    view.struct_size = sizeof(view);
    view.diagnostic_override_count = 1;
    nkscene_render_material_override diagnostic = {node, material};
    view.diagnostic_overrides = &diagnostic;
    assert(nkscene_render_plan_compile(snapshot, &view, &plan) == NKS_OK);
    nkscene_render_plan_destroy(plan);
    view.diagnostic_overrides = NULL;
    view.diagnostic_override_count = 0;
    view.camera_view_direction[2] = 0.0f;
    assert(nkscene_render_plan_compile(snapshot, &view, &plan) == NKS_ERROR_INVALID_ARGUMENT);
    view.camera_view_direction[2] = 1.0f;
    assert(nkscene_render_plan_compile(snapshot, &view, &plan) == NKS_OK);
    uint64_t item_count = 0;
    assert(nkscene_render_plan_get_item_count(plan, &item_count) == NKS_OK);
    assert(item_count == 1);

    nkgpu_renderer renderer = {0};
    nkscene_render_executor executor = 0;
    assert(nkscene_render_executor_create_from_renderer_id(0, &executor) ==
           NKS_ERROR_INVALID_ARGUMENT);
    assert(nkscene_render_executor_create(renderer, &executor) == NKS_OK);
    nkscene_render_pick_request pick_request = 0;
    assert(nkscene_render_executor_pick_pixel_begin(
               executor, plan, snapshot, 1, 1, 0, 0, &pick_request) == NKS_ERROR_INVALID_STATE);
    assert(pick_request == 0);
    nkscene_render_pick_request_destroy(pick_request);
    nkscene_render_execution_stats execution = {0};
    execution.struct_size = sizeof(execution);
    assert(nkscene_render_executor_execute(executor, plan, snapshot, &execution) == NKS_OK);
    assert(execution.result == NKGPU_OK);
    assert(execution.geometry_resources_created == 1);
    assert(execution.commands == 1);
    assert(execution.draw_calls == 1);
    nkgpu_result last_result = NKGPU_ERROR_UNKNOWN;
    assert(nkscene_render_executor_get_last_result(executor, &last_result) == NKS_OK);
    assert(last_result == NKGPU_OK);
    uint8_t capture_pixel[4] = {0};
    assert(nkscene_render_executor_capture_depth(executor, plan, snapshot, 0, 1,
               capture_pixel, sizeof(capture_pixel)) == NKS_ERROR_INVALID_ARGUMENT);
    assert(nkscene_render_executor_capture_depth(executor, plan, snapshot, 1, 1,
               NULL, sizeof(capture_pixel)) == NKS_ERROR_INVALID_ARGUMENT);
    assert(nkscene_render_executor_capture_depth(executor, plan, snapshot, 1, 1,
               capture_pixel, sizeof(capture_pixel) - 1) == NKS_ERROR_INVALID_ARGUMENT);
    // A command-only executor cannot silently provide synthetic sensor depth.
    assert(nkscene_render_executor_capture_depth(executor, plan, snapshot, 1, 1,
               capture_pixel, sizeof(capture_pixel)) == NKS_ERROR_INVALID_ARGUMENT);
    assert(nkscene_render_executor_get_last_result(executor, &last_result) == NKS_OK);
    assert(last_result == NKGPU_ERROR_INVALID_HANDLE);
    assert(nkscene_render_executor_capture_rgba8(executor, plan, snapshot, 1, 1,
               0.0f, 0.0f, 0.0f, 1.0f, NULL, sizeof(capture_pixel)) ==
           NKS_ERROR_INVALID_ARGUMENT);
    assert(nkscene_render_executor_capture_rgba8(executor, plan, snapshot, 1, 1,
               0.0f, 0.0f, 0.0f, 1.0f, capture_pixel, sizeof(capture_pixel)) ==
           NKS_ERROR_INVALID_ARGUMENT);
    nk_surface_frame_step image_step = 123;
    assert(nkscene_render_executor_render_image_step(executor, plan, snapshot, 0, 1, 1,
               0.0f, 0.0f, 0.0f, 1.0f, &image_step) == NKS_ERROR_INVALID_ARGUMENT);
    assert(nkscene_render_executor_render_image_step(executor, plan, snapshot, 1, 1, 0,
               0.0f, 0.0f, 0.0f, 1.0f, &image_step) == NKS_ERROR_INVALID_ARGUMENT);
    assert(nkscene_render_executor_render_image_step(executor, plan, snapshot, 1, 1, 1,
               0.0f, 0.0f, 0.0f, 1.0f, NULL) == NKS_ERROR_INVALID_ARGUMENT);
    assert(nkscene_render_executor_render_image_step(executor, plan, 0, 1, 1, 1,
               0.0f, 0.0f, 0.0f, 1.0f, &image_step) == NKS_ERROR_INVALID_HANDLE);
    assert(image_step == 0);
    /* Frame steps are runtime work: without a NativeKit runtime, none is made. */
    image_step = 123;
    assert(nkscene_render_executor_render_image_step(executor, plan, snapshot, 1, 1, 1,
               0.0f, 0.0f, 0.0f, 1.0f, &image_step) == NKS_ERROR_INVALID_STATE);
    assert(image_step == 0);
    nkscene_render_image_status image_status = {0};
    assert(nkscene_render_executor_get_image_status(executor, &image_status) ==
           NKS_ERROR_INVALID_ARGUMENT);
    assert(nkscene_render_executor_get_image_status(executor, NULL) ==
           NKS_ERROR_INVALID_ARGUMENT);
    image_status.struct_size = sizeof(image_status);
    assert(nkscene_render_executor_get_image_status(0, &image_status) ==
           NKS_ERROR_INVALID_HANDLE);
    /* Nothing rendered yet, and the refused step left nothing pending. */
    assert(nkscene_render_executor_get_image_status(executor, &image_status) == NKS_OK);
    assert(image_status.image_id == 0);
    assert(image_status.width == 0 && image_status.height == 0);
    assert(image_status.pending == 0);
    assert(nkscene_render_executor_get_last_result(executor, &last_result) == NKS_OK);
    assert(last_result == NKGPU_ERROR_INVALID_HANDLE);

    nkscene_render_update refresh = {0};
    refresh.struct_size = sizeof(refresh);
    view.include_invisible = 1;
    assert(nkscene_render_plan_refresh(plan, snapshot, &view, &refresh) == NKS_OK);
    assert(refresh.plan_rebuilt == 0);
    assert(refresh.patched_visibility == 0);
    refresh.struct_size = sizeof(refresh);
    assert(nkscene_render_plan_refresh(plan, snapshot, &view, &refresh) == NKS_OK);
    assert(refresh.plan_rebuilt == 0);

    nkscene_render_pick_result pick = {0};
    const float world_position[3] = {0.0f, 0.0f, 0.0f};
    assert(nkscene_render_plan_pick(plan, snapshot, 0, world_position, 0.5f, &pick) == NKS_OK);
    assert(pick.node.value == node.value);
    assert(pick.subelement == 1);

    nkscene_render_spatial_index spatial_index = 0;
    assert(nkscene_render_spatial_index_create(snapshot, &spatial_index) == NKS_OK);
    assert(nkscene_render_spatial_index_get_revision(spatial_index, &revision) == NKS_OK);
    nkscene_bounds query_bounds = {0};
    query_bounds.valid = 1;
    query_bounds.minimum[0] = -1.0f;
    query_bounds.minimum[1] = -1.0f;
    query_bounds.minimum[2] = -1.0f;
    query_bounds.maximum[0] = 2.0f;
    query_bounds.maximum[1] = 2.0f;
    query_bounds.maximum[2] = 1.0f;
    uint64_t query_count = 0;
    assert(nkscene_render_spatial_index_query_bounds(
               spatial_index, &query_bounds, &query_count) == NKS_OK);
    assert(query_count == 1);
    nkscene_render_spatial_node query_result = {0};
    assert(nkscene_render_spatial_index_get_node(
               spatial_index, 0, &query_result) == NKS_OK);
    assert(query_result.node.value == node.value);
    nkscene_render_ray ray = {{0.25f, 0.25f, 1.0f}, {0.0f, 0.0f, -1.0f}};
    assert(nkscene_render_spatial_index_query_ray(spatial_index, &ray, &query_count) == NKS_OK);
    assert(query_count == 1);
    assert(nkscene_render_spatial_index_pick_ray(spatial_index, &ray, &pick) == NKS_OK);
    assert(pick.node.value == node.value);
    assert(pick.subelement == 1);
    assert(pick.depth == 1.0f);
    nkscene_render_ray rays[1] = {ray};
    nkscene_render_pick_result picks[1] = {{0}};
    assert(nkscene_render_spatial_index_pick_rays(spatial_index, rays, 1, picks) == NKS_OK);
    assert(picks[0].node.value == node.value);
    assert(picks[0].subelement == 1);
    assert(picks[0].depth == 1.0f);
    assert(nkscene_render_spatial_index_pick_rays(spatial_index, NULL, 0, NULL) == NKS_OK);
    assert(nkscene_render_spatial_index_pick_rays(spatial_index, rays, UINT64_MAX,
                                                   picks) ==
           NKS_ERROR_INVALID_ARGUMENT);
    nkscene_render_spatial_index_destroy(spatial_index);
    assert(nkscene_render_spatial_index_get_revision(spatial_index, &revision) ==
           NKS_ERROR_INVALID_HANDLE);

    nkscene_snapshot_destroy(snapshot);
    nkscene_change_set_destroy(changes);

    assert(nkscene_transaction_begin(scene, &transaction) == NKS_OK);
    nkscene_transform transform = {{
        1.0f, 0.0f, 0.0f, 0.0f,
        0.0f, 1.0f, 0.0f, 0.0f,
        0.0f, 0.0f, 1.0f, 0.0f,
        2.0f, 0.0f, 0.0f, 1.0f,
    }};
    assert(nkscene_tx_set_transform(transaction, node, &transform) == NKS_OK);
    changes = 0;
    assert(nkscene_transaction_commit_with_changes(transaction, &changes) == NKS_OK);
    assert(nkscene_scene_snapshot(scene, &snapshot) == NKS_OK);

    nkscene_render_update update = {0};
    update.struct_size = sizeof(update);
    assert(nkscene_render_plan_update(plan, snapshot, changes, &view, &update) == NKS_OK);
    assert(update.plan_rebuilt == 0);
    assert(update.geometry_rebuilt == 0);
    assert(update.patched_instances == 1);
    assert(update.patched_culling == 1);
    assert(update.visible_items == 0);
    assert(update.culled_items == 1);
    assert(update.updated_geometry_resources == 0);
    assert(update.updated_material_resources == 0);

    nkscene_render_plan_destroy(plan);
    assert(nkscene_render_plan_get_item_count(plan, &item_count) == NKS_ERROR_INVALID_HANDLE);
    nkscene_render_executor_destroy(executor);
    assert(nkscene_render_executor_get_last_result(executor, &last_result) == NKS_ERROR_INVALID_HANDLE);
    nkscene_snapshot_destroy(snapshot);
    assert(nkscene_snapshot_get_revision(snapshot, &revision) == NKS_ERROR_INVALID_HANDLE);
    nkscene_change_set_destroy(changes);
    assert(nkscene_change_set_get_revision(changes, &revision) == NKS_ERROR_INVALID_HANDLE);
    nkscene_geometry_destroy(scene, geometry);
    nkscene_material_destroy(scene, material);
    nkscene_scene_destroy(scene);
    return 0;
}
