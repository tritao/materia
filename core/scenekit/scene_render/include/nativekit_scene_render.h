#ifndef NATIVEKIT_SCENE_RENDER_H
#define NATIVEKIT_SCENE_RENDER_H

/* ------------------------------------------------------------------------- */
/* Dependencies                                                              */
/* ------------------------------------------------------------------------- */

#include "nativekit_scene.h"
#include "nativekit_gpu.h"

/* ------------------------------------------------------------------------- */
/* Export visibility                                                         */
/* ------------------------------------------------------------------------- */

#if defined(_WIN32)
#if defined(NK_STATIC)
#define NKSRENDER_API
#elif defined(NKSRENDER_BUILDING_LIBRARY)
#define NKSRENDER_API __declspec(dllexport)
#else
#define NKSRENDER_API __declspec(dllimport)
#endif
#else
#define NKSRENDER_API __attribute__((visibility("default")))
#endif

/* ------------------------------------------------------------------------- */
/* C linkage                                                                 */
/* ------------------------------------------------------------------------- */

#ifdef __cplusplus
extern "C" {
#endif

/* ------------------------------------------------------------------------- */
/* Runtime handles                                                           */
/* ------------------------------------------------------------------------- */

typedef uint32_t nkscene_render_plan NK_HANDLE NK_HANDLE_DESTROY(nkscene_render_plan_destroy);
typedef uint32_t
    nkscene_render_executor NK_HANDLE NK_HANDLE_DESTROY(nkscene_render_executor_destroy);
typedef uint32_t
    nkscene_render_spatial_index NK_HANDLE NK_HANDLE_DESTROY(nkscene_render_spatial_index_destroy);
typedef uint32_t
    nkscene_render_pick_request NK_HANDLE NK_HANDLE_DESTROY(nkscene_render_pick_request_destroy);

/* ------------------------------------------------------------------------- */
/* View configuration                                                        */
/* ------------------------------------------------------------------------- */

typedef struct nkscene_render_visibility_override {
    nkscene_node_id node;
    uint32_t visible NK_BOOL32;
} nkscene_render_visibility_override;

typedef struct nkscene_render_material_override {
    nkscene_node_id node;
    nkscene_material_id material;
} nkscene_render_material_override;

typedef struct nkscene_render_source_visibility_override {
    nkscene_entity_id source;
    uint32_t visible NK_BOOL32;
} nkscene_render_source_visibility_override;

typedef struct nkscene_render_source_material_override {
    nkscene_entity_id source;
    nkscene_material_id material;
} nkscene_render_source_material_override;

typedef struct nkscene_render_clip_plane {
    float normal[3];
    float distance;
    uint32_t enabled NK_BOOL32;
} nkscene_render_clip_plane;

typedef struct nkscene_render_camera {
    uint32_t enabled NK_BOOL32;
    nkscene_transform view_projection;
} nkscene_render_camera;

/** One runtime world-space pose override for a scene node. */
typedef struct nkscene_render_pose_override {
    nkscene_node_id node;
    nkscene_transform world_transform;
} nkscene_render_pose_override;

typedef struct nkscene_render_view {
    uint32_t struct_size NK_STRUCT_SIZE;
    nkscene_node_id root;
    uint32_t include_invisible NK_BOOL32;
    const nkscene_render_visibility_override *
        visibility_overrides NK_BORROWED_ARRAY(visibility_override_count);
    uint32_t visibility_override_count;
    const nkscene_render_material_override *
        material_overrides NK_BORROWED_ARRAY(material_override_count);
    uint32_t material_override_count;
    nkscene_render_camera camera;
    const nkscene_render_clip_plane *clip_planes NK_BORROWED_ARRAY(clip_plane_count);
    uint32_t clip_plane_count;
    const nkscene_render_material_override *
        selection_overrides NK_BORROWED_ARRAY(selection_override_count);
    uint32_t selection_override_count;
    const nkscene_render_material_override *hover_overrides NK_BORROWED_ARRAY(hover_override_count);
    uint32_t hover_override_count;
    const nkscene_entity_id *isolated_sources NK_BORROWED_ARRAY(isolated_source_count);
    uint32_t isolated_source_count;
    const nkscene_render_source_visibility_override *
        source_visibility_overrides NK_BORROWED_ARRAY(source_visibility_override_count);
    uint32_t source_visibility_override_count;
    const nkscene_render_source_material_override *
        source_material_overrides NK_BORROWED_ARRAY(source_material_override_count);
    uint32_t source_material_override_count;
    const nkscene_node_id *isolated_nodes NK_BORROWED_ARRAY(isolated_node_count);
    uint32_t isolated_node_count;
    /** Optional scene camera node used when camera.enabled is zero. */
    nkscene_node_id camera_node;
    const nkscene_render_pose_override *pose_overrides NK_BORROWED_ARRAY(pose_override_count);
    uint32_t pose_override_count;
    /** Optional world-space CAD viewport lighting; zero keeps authored scene lighting. */
    uint32_t studio_lighting_enabled NK_BOOL32;
    float studio_light_directions[12]; /* three xyzw values; xyz points toward light */
    float studio_ambient_sky[4];
    float studio_ambient_ground[4];
    float studio_light_colors[12]; /* three RGB values, padded to vec4 */
    /** Optional exact view pose for specular lighting with an explicit camera matrix. */
    uint32_t camera_view_pose_enabled NK_BOOL32;
    float camera_world_position[3];
    float camera_view_direction[3]; /* unit vector from the scene toward the camera */
    uint32_t camera_orthographic NK_BOOL32;
    /** Optional infinite z=0 presentation grid. Ray vectors address clip-space x/y.
        eye_spacing.w is cell size; forward.w is camera distance for fading. */
    uint32_t workplane_grid_enabled NK_BOOL32;
    float workplane_grid_eye_spacing[4];
    float workplane_grid_forward[4];
    float workplane_grid_right[4];
    float workplane_grid_up[4];
    /** Optional studio detail: AO radius in world units, strength [0,1], angular bias [0,1], roughness floor [0,1]. */
    float studio_surface_detail[4];
    /** RGB-only diagnostic tint; selection and hover take precedence. Source materials are retained. */
    const nkscene_render_material_override *diagnostic_overrides NK_BORROWED_ARRAY(diagnostic_override_count);
    uint32_t diagnostic_override_count;
    /** Optional studio environment; zero keeps point lights, a 0.6 room reflection and clamped colour.
        light_radii xyz: angular radius in radians of each studio light's soft panel, which metal reflects
        (zero keeps a point light). environment x: room reflection strength [0,1]; y: exposure before PBR
        Neutral tone mapping, zero for clamped colour without tone mapping. */
    uint32_t studio_environment_enabled NK_BOOL32;
    float studio_light_radii[4];
    float studio_environment[4];
    /** Optional edge contrast with a studio environment: CAD edges of parts whose base colour has a linear
        luminance below edges_on_dark.w are drawn edges_on_dark.rgb, others edges_on_light.rgb (display
        colours). Zero luminance keeps one dark edge colour for every part. */
    float studio_edges_on_light[4];
    float studio_edges_on_dark[4];
    /** Optional: retain original surface triangles for inspection/face overlays.
        Zero permits automatic display LOD; picking always uses original geometry. */
    uint32_t full_detail NK_BOOL32;
    /** Optional: the camera is being moved, so parts hidden behind others in the last images may be left out where
        the renderer has that turned on. Pass zero for the image the view comes to rest on. */
    uint32_t camera_moving NK_BOOL32;
} nkscene_render_view;

/* ------------------------------------------------------------------------- */
/* Render state                                                              */
/* ------------------------------------------------------------------------- */

typedef struct nkscene_render_update {
    uint32_t struct_size NK_STRUCT_SIZE;
    uint32_t plan_rebuilt NK_BOOL32;
    uint32_t geometry_rebuilt NK_BOOL32;
    uint64_t patched_instances;
    uint64_t patched_visibility;
    uint64_t patched_materials;
    uint64_t rebuilt_batches;
    uint64_t updated_geometry_resources;
    uint64_t updated_material_resources;
    uint64_t invalidated_items;
    uint64_t patched_culling;
    uint64_t visible_items;
    uint64_t culled_items;
} nkscene_render_update;

/**
 * Depth-buffer bits of every scene pass. Cameras size their near plane from this
 * resolution; the renderer derives its depth format and stroke tie budget from it.
 */
enum { NKS_RENDER_DEPTH_BITS = 24 };

/* ------------------------------------------------------------------------- */
/* Spatial queries and picking                                               */
/* ------------------------------------------------------------------------- */

/** Section picks set the cap tag and a zero-based plane index; they never name a B-rep face. */
enum { NKS_RENDER_CAP_SUBELEMENT_TAG = 0x80000000u, NKS_RENDER_CAP_PLANE_MASK = 31u };

typedef struct nkscene_render_pick_result {
    nkscene_node_id node;
    nkscene_entity_id source;
    uint32_t subelement;
    float world_position[3];
    float depth;
} nkscene_render_pick_result;

typedef struct nkscene_render_ray {
    float origin[3];
    float direction[3];
} nkscene_render_ray;

/** What one ray sees first; `hit` is zero when it sees nothing. `depth` is the distance along the unit ray,
 * `normal` the facing side's geometric normal, and `albedo` the material's base colour times its base-colour
 * texture at the interpolated texcoord0 (nearest texel, repeating). */
typedef struct nkscene_render_surface_sample {
    uint32_t hit NK_BOOL32;
    uint32_t reserved;
    nkscene_node_id node;
    nkscene_entity_id source;
    float world_position[3];
    float normal[3];
    float depth;
    float albedo[4];
} nkscene_render_surface_sample;

typedef struct nkscene_render_spatial_node {
    nkscene_node_id node;
} nkscene_render_spatial_node;

enum {
    NKS_RENDER_PICK_PENDING = 1,
    NKS_RENDER_PICK_READY = 2,
    NKS_RENDER_PICK_STALE = 3,
    NKS_RENDER_PICK_FAILED = 4
};

/* ------------------------------------------------------------------------- */
/* Execution state                                                           */
/* ------------------------------------------------------------------------- */

/** What an executor's render-image steps last produced (nkscene_render_executor_render_image_step). */
typedef struct nkscene_render_image_status {
    uint32_t struct_size NK_STRUCT_SIZE;
    /**
     * The latest rendered image's nk_graphics_image id, retained for the caller, who releases it;
     * 0 before the first.
     */
    uint32_t image_id;
    /** The image's size in pixels. */
    uint32_t width;
    uint32_t height;
    /**
     * The sample count the image rendered with: the step's request, clamped to what the GPU can
     * render and resolve and rounded down to a power of two. The image itself is single-sample.
     */
    uint32_t sample_count;
    /** The largest sample count this GPU can render the image with; 1 before the first step ran. */
    uint32_t max_sample_count;
    /** The latest step's GPU result; NKGPU_OK unless its render failed. */
    nkgpu_result result;
    /** Steps queued and not yet run. */
    uint32_t pending;
} nkscene_render_image_status;

typedef struct nkscene_render_execution_stats {
    uint32_t struct_size NK_STRUCT_SIZE;
    nkgpu_result result;
    uint64_t geometry_resources_created;
    uint64_t geometry_resources_updated;
    uint64_t material_resources_created;
    uint64_t material_resources_updated;
    uint64_t instance_buffers_created;
    uint64_t instance_records_updated;
    uint64_t commands;
    uint64_t draw_calls;
} nkscene_render_execution_stats;

/* ------------------------------------------------------------------------- */
/* Render plan                                                               */
/* ------------------------------------------------------------------------- */

NKSRENDER_API nkscene_result NKS_CALL
nkscene_render_plan_compile(nkscene_snapshot snapshot, const nkscene_render_view *view,
                            nkscene_render_plan *out_plan NK_OUT NK_OWNED);
NKSRENDER_API void NKS_CALL nkscene_render_plan_destroy(nkscene_render_plan plan);
NKSRENDER_API nkscene_result NKS_CALL
nkscene_render_plan_get_item_count(nkscene_render_plan plan, uint64_t *out_count NK_OUT);
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_plan_update(
    nkscene_render_plan plan, nkscene_snapshot snapshot, nkscene_change_set changes,
    const nkscene_render_view *view, nkscene_render_update *out_update NK_INOUT);
/** Refreshes a plan when no scene ChangeSet is available. */
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_plan_refresh(
    nkscene_render_plan plan, nkscene_snapshot snapshot, const nkscene_render_view *view,
    nkscene_render_update *out_update NK_INOUT);
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_plan_pick(
    nkscene_render_plan plan, nkscene_snapshot snapshot, uint32_t primitive,
    const float world_position[3], float depth, nkscene_render_pick_result *out_result NK_OUT);

/* ------------------------------------------------------------------------- */
/* Spatial index                                                             */
/* ------------------------------------------------------------------------- */

/** Builds a read-only spatial index for one immutable scene snapshot. */
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_spatial_index_create(
    nkscene_snapshot snapshot, nkscene_render_spatial_index *out_index NK_OUT NK_OWNED);
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_spatial_index_create_with_view(
    nkscene_snapshot snapshot, const nkscene_render_view *view,
    nkscene_render_spatial_index *out_index NK_OUT NK_OWNED);
/** Refit an existing no-view index after one transform-only node update.
 * Returns NKS_OK with out_updated=0 when a full rebuild is required.
 */
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_spatial_index_update_node(
    nkscene_render_spatial_index index, nkscene_snapshot snapshot, nkscene_node_id node,
    uint32_t *out_updated NK_OUT);
/** Advances the index across a compatible snapshot and refits the supplied nodes.
 * The array must contain every node whose world bounds changed. Empty arrays advance
 * metadata-only revisions. Returns out_updated=0 when a rebuild is required.
 */
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_spatial_index_update_nodes(
    nkscene_render_spatial_index index, nkscene_snapshot snapshot,
    const nkscene_node_id *nodes NK_IN_ARRAY(node_count), uint64_t node_count,
    uint32_t *out_updated NK_OUT);
NKSRENDER_API void NKS_CALL
nkscene_render_spatial_index_destroy(nkscene_render_spatial_index index);
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_spatial_index_get_revision(
    nkscene_render_spatial_index index, uint64_t *out_revision NK_OUT);
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_spatial_index_query_bounds(
    nkscene_render_spatial_index index, const nkscene_bounds *bounds, uint64_t *out_count NK_OUT);
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_spatial_index_query_ray(
    nkscene_render_spatial_index index, const nkscene_render_ray *ray, uint64_t *out_count NK_OUT);
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_spatial_index_get_node(
    nkscene_render_spatial_index index, uint64_t result_index,
    nkscene_render_spatial_node *out_result NK_OUT);
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_spatial_index_pick_ray(
    nkscene_render_spatial_index index, const nkscene_render_ray *ray,
    nkscene_render_pick_result *out_result NK_OUT);
/** Picks against one view using the index's retained scene bounds and its pose overrides. */
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_spatial_index_pick_ray_with_view(
    nkscene_render_spatial_index index, const nkscene_render_view *view,
    const nkscene_render_ray *ray, nkscene_render_pick_result *out_result NK_OUT);
/** Picks tagged CAD strokes within an angular radius, respecting the presented view. */
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_spatial_index_pick_ray_with_view_edges(
    nkscene_render_spatial_index index, const nkscene_render_view *view,
    const nkscene_render_ray *ray, float angular_tolerance,
    nkscene_render_pick_result *out_result NK_OUT);
/** Performs nearest-hit picking for a batch of rays against one immutable snapshot.
 * `rays` and `out_results` must each reference `ray_count` elements.
 */
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_spatial_index_pick_rays(
    nkscene_render_spatial_index index,
    const nkscene_render_ray *rays NK_IN_ARRAY(ray_count), uint64_t ray_count,
    nkscene_render_pick_result *out_results NK_OUT_ARRAY(ray_count));
/** Samples the nearest surface and its appearance for a batch of rays against triangle geometry.
 * `rays` and `out_samples` must each reference `ray_count` elements. */
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_spatial_index_sample_rays(
    nkscene_render_spatial_index index, const nkscene_render_ray *rays NK_IN_ARRAY(ray_count),
    uint64_t ray_count, nkscene_render_surface_sample *out_samples NK_OUT_ARRAY(ray_count));

/* ------------------------------------------------------------------------- */
/* GPU executor                                                              */
/* ------------------------------------------------------------------------- */

/**
 * Creates an executor bound to a GPU renderer. Pass a zero renderer for the
 * headless resource and command path. The renderer must outlive the executor.
 */
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_executor_create(
    nkgpu_renderer renderer, nkscene_render_executor *out_executor NK_OUT NK_OWNED);
/**
 * Creates an executor around the renderer a canvas draws with (nkcanvas_renderer_get_gpu_renderer). The render executor
 * owns that renderer: image steps run there, and a capture called from another thread runs there while the caller waits.
 */
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_executor_create_from_renderer_id(
    uint32_t renderer_id, nkscene_render_executor *out_executor NK_OUT NK_OWNED);
NKSRENDER_API void NKS_CALL nkscene_render_executor_destroy(nkscene_render_executor executor);
/** Executes a plan and reports resource, instance, command, and draw counters. */
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_executor_execute(
    nkscene_render_executor executor, nkscene_render_plan plan, nkscene_snapshot snapshot,
    nkscene_render_execution_stats *out_stats NK_OUT);
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_executor_get_last_result(
    nkscene_render_executor executor, nkgpu_result *out_result NK_OUT);
/** Renders into an offscreen RGBA8 target and copies tightly packed pixels. */
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_executor_capture_rgba8(
    nkscene_render_executor executor, nkscene_render_plan plan, nkscene_snapshot snapshot,
    uint32_t width, uint32_t height, float clear_red, float clear_green, float clear_blue,
    float clear_alpha, uint8_t *pixels, uint64_t pixel_size);
/**
 * Renders the plan's depth-tested pick pass and reads each pixel's window depth
 * (0 at the near plane, 1 at the far plane and for background) as native-endian
 * float32, rows from the top of the image down, as pick pixel coordinates.
 * depth_size must be width * height * 4 bytes.
 */
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_executor_capture_depth(
    nkscene_render_executor executor, nkscene_render_plan plan, nkscene_snapshot snapshot,
    uint32_t width, uint32_t height, uint8_t *depth, uint64_t depth_size);
/**
 * Renders the same depth-tested pick pass and reads, per pixel and rows from the
 * top down, which drawn object and which face won it, as native-endian uint32:
 * `objects` holds the pass's encoded instance ID (0 is background; equal values
 * are the same drawn instance), `faces` the face ID within it (section caps are
 * NKS_RENDER_CAP_SUBELEMENT_TAG | plane). Each buffer is width * height * 4 bytes.
 */
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_executor_capture_surface_ids(
    nkscene_render_executor executor, nkscene_render_plan plan, nkscene_snapshot snapshot,
    uint32_t width, uint32_t height, uint8_t *objects, uint64_t objects_size, uint8_t *faces,
    uint64_t faces_size);
/**
 * Makes a surface-frame step that renders the plan into a sampled GPU image owned by the
 * executor, at `sample_count` samples clamped to what the GPU supports. Submit it with the frame
 * of the surface whose GPU renderer the executor uses, before the work that draws the image: the
 * step runs on the render executor, which owns that renderer. It renders the plan and snapshot as
 * they are now: changing the plan afterwards does not change what it draws. Call on the platform
 * executor.
 *
 * A render that fails does not fail the frame: the step reports it through
 * nkscene_render_executor_get_image_status().
 */
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_executor_render_image_step(
    nkscene_render_executor executor, nkscene_render_plan plan, nkscene_snapshot snapshot,
    uint32_t width, uint32_t height, uint32_t sample_count, float clear_red, float clear_green,
    float clear_blue, float clear_alpha, nk_surface_frame_step *out_step NK_OUT);
/**
 * Reports what the executor's render-image steps last produced. The image is a reference
 * retained for the caller: release it with nk_graphics_image_release().
 */
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_executor_get_image_status(
    nkscene_render_executor executor, nkscene_render_image_status *out_status NK_OUT);
/** Runs the GPU ID pass and resolves one pixel to scene ownership. */
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_executor_pick_pixel(
    nkscene_render_executor executor, nkscene_render_plan plan, nkscene_snapshot snapshot,
    uint32_t width, uint32_t height, uint32_t x, uint32_t y,
    nkscene_render_pick_result *out_result NK_OUT);
/** Starts an asynchronous GPU ID pass and pixel readback. */
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_executor_pick_pixel_begin(
    nkscene_render_executor executor, nkscene_render_plan plan, nkscene_snapshot snapshot,
    uint32_t width, uint32_t height, uint32_t x, uint32_t y,
    nkscene_render_pick_request *out_request NK_OUT NK_OWNED);
NKSRENDER_API void NKS_CALL
nkscene_render_pick_request_destroy(nkscene_render_pick_request request);
/** Polls an asynchronous pick without blocking. A ready result is valid only for the
 * supplied current plan and snapshot; otherwise the state is stale. */
NKSRENDER_API nkscene_result NKS_CALL nkscene_render_executor_pick_pixel_poll(
    nkscene_render_executor executor, nkscene_render_pick_request request,
    nkscene_render_plan current_plan, nkscene_snapshot current_snapshot, uint32_t *out_state NK_OUT,
    nkgpu_result *out_error NK_OUT, nkscene_render_pick_result *out_result NK_OUT);

#ifdef __cplusplus
}
#endif /* __cplusplus */

#endif /* NATIVEKIT_SCENE_RENDER_H */
