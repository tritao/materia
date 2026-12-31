#pragma once

#include "nativekit_scene_render.hpp"
#include "capture_profiler.hpp"
#include "env_util.hpp"
#include "buffer_pages.hpp"
#include "display_detail.hpp"
#include "material_batches.hpp"
#include "merged_draws.hpp"
#include "visible_parts.hpp"
#include "render_internal.hpp"
#include "section_contours.hpp"

#include <array>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <map>
#include <memory>
#include <optional>
#include <ranges>
#include <unordered_map>
#include <utility>
#include <vector>

#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif

namespace nkscene {

struct SceneVertex {
    std::array<float, 3> position{};
    std::array<float, 3> normal{0.0f, 0.0f, 1.0f};
    std::array<float, 2> texcoord{};
    std::array<float, 4> color{1.0f, 1.0f, 1.0f, 1.0f};
};

struct PickVertex {
    std::array<float, 3> position{};
    /** The triangle's id (index + 1): what picking reads back and maps to a subelement. */
    float face_id = 0.0f;
    /** The triangle's subelement plus one (a CAD triangle's B-rep face), 0 outside every range and for caps: what the
        visible-surface buffer holds, so strokes can ask which face a pixel shows. */
    float subelement = 0.0f;
};

struct StrokeVertex {
    std::array<float, 3> start{};
    std::array<float, 3> end{};
    std::array<float, 2> coordinate{};
    /** Step height the edge outlines (object units); 0 draws at full weight. */
    float step = 0.0f;
    /** The two faces the edge bounds (subelement ids), -1 where unknown: visibility by face identity. */
    std::array<float, 2> faces{-1.0f, -1.0f};
};

/* A face as the visible-surface buffer holds it: its subelement plus one in 24 bits, so 0 stays free for caps and for
   triangles outside every range. */
constexpr std::uint32_t face_key(std::uint32_t subelement) { return ((subelement & 0x00ffffffu) + 1u) & 0x00ffffffu; }

constexpr std::uint32_t vertex_stride = sizeof(SceneVertex);
constexpr std::uint32_t pick_vertex_stride = sizeof(PickVertex);
constexpr std::uint32_t stroke_vertex_stride = sizeof(StrokeVertex);
constexpr std::uint32_t instance_stride = sizeof(float) * 24;
constexpr std::uint32_t default_viewport_width = 1024;
constexpr std::uint32_t default_viewport_height = 768;

static_assert(sizeof(SceneVertex) == sizeof(float) * 12);
static_assert(sizeof(PickVertex) == sizeof(float) * 5);
static_assert(sizeof(StrokeVertex) == sizeof(float) * 11);

// One depth format for scene, capture and pick passes, matching the published bit count.
constexpr nkgpu_image_format kSceneDepthFormat = NKGPU_IMAGEFORMAT_DEPTH24_STENCIL8;
static_assert(NKS_RENDER_DEPTH_BITS == 24, "kSceneDepthFormat must carry NKS_RENDER_DEPTH_BITS");

struct StrokeUniformData {
    /** Target width and height in pixels, and the line's half width in pixels. */
    std::array<float, 4> viewport_width_height_half_width{};
};

/*
 * How the visible-surface buffer measures distance. `axis` gives a world point's distance along the view direction:
 * dot(axis.xyz, point) + axis.w. `unproject` takes a pixel and the distance shown there back to the world: its last row gives
 * the clip-space w at a distance, from (0, 0, distance, 1); the others the point, from (ndc * w, distance, 1).
 */
struct SurfaceSpace {
    std::array<float, 4> axis{};
    std::array<float, 16> unproject{};
};

SurfaceSpace surface_space(const std::array<float, 16> &view_projection) noexcept;

/* The matrices a shader needs to move between world points and texels of the visible-surface buffer. */
struct SampledSurfaceSpace {
    std::array<float, 16> view_projection{};
    std::array<float, 16> unproject{};
};

/* Shaders take a texel's row as (ndc.y + 1) / 2, which holds where rows count from the bottom (OpenGL). D3D11 and Metal
 * count them from the top, so there both matrices get y negated. CPU readbacks are top down on every backend and use
 * surface_space directly. */
SampledSurfaceSpace sampled_surface_space(nkgpu_backend backend, const std::array<float, 16> &view_projection) noexcept;

constexpr float no_surface_distance = 1.0e30f;
constexpr float farthest_surface_distance = 1.0e29f;


bool surface_point(const SurfaceSpace &space, std::uint32_t x, std::uint32_t y,
                   std::uint32_t width, std::uint32_t height, float distance, Vec3 &point) noexcept;
float window_depth(const std::array<float, 16> &view_projection, const Vec3 &point) noexcept;

struct PickOutputUniformData {
    // x: 1 for the visible-surface buffer; y: double sided; z: 1 and 2 for a cap's steps; w: a cap's plane.
    std::array<float, 4> output{};
    std::array<float, 4> surface_axis{};
};

/* The line shader's view of the visible-surface buffer (stroke_fragment.glsl). */
struct StrokeSurfaceUniformData {
    std::array<float, 16> view_projection{};
    std::array<float, 16> unproject{};
    std::array<float, 4> axis{};
    // xy: buffer size; w: tolerance in world units.
    std::array<float, 4> viewport{};
};

struct InstanceData {
    std::array<float, 16> transform;
    std::array<float, 4> pick_color;
    std::array<float, 4> highlight_tint{};
};

static_assert(sizeof(InstanceData) == instance_stride);

// The signed-distance shader contributes only within radius half_width + 1
// of a cap's endpoint. A circumscribed half-diamond covers that disk using
// one triangle, with the same affine cap-depth ramp as the former quad.
// Round sqrt(2) upward.
constexpr float stroke_cap_extent = 1.414214f;
constexpr std::array<std::array<float, 2>, 12> stroke_corners{{
        {{0.0f, -1.0f}}, {{0.0f, 1.0f}}, {{1.0f, 1.0f}},
        {{0.0f, -1.0f}}, {{1.0f, 1.0f}}, {{1.0f, -1.0f}},
        {{-stroke_cap_extent, 0.0f}}, {{0.0f, stroke_cap_extent}}, {{0.0f, -stroke_cap_extent}},
        {{1.0f, stroke_cap_extent}}, {{1.0f + stroke_cap_extent, 0.0f}}, {{1.0f, -stroke_cap_extent}}}};

// Both body triangles share two vertices. Cap corners have a different
// extent and must stay distinct to preserve the original coverage.
constexpr std::array<unsigned, 10> stroke_unique{0,1,2,5,6,7,8,9,10,11};
constexpr std::array<unsigned, 12> stroke_pattern{0,1,2,0,2,3,4,5,6,7,8,9};
static_assert([] {
    for (unsigned i = 0; i < stroke_corners.size(); ++i)
        if (stroke_corners[stroke_unique[stroke_pattern[i]]] != stroke_corners[i]) return false;
    return true;
}());

struct ClipUniformData {
    std::array<std::array<float, 4>, RenderPlan::max_clip_planes> planes{};
    std::array<float, 4> count{};
};

struct MaterialUniformData {
    std::array<float, 4> base_color{};
    std::array<float, 4> surface_params{};
    std::array<float, 4> emissive{};
    std::array<float, 4> texture_flags{}; // x = normal map, y/z = sRGB base/emissive maps; w = 0 single, 1 double, 2 cap, 3 stencil-only
};

static_assert(sizeof(MaterialUniformData) == sizeof(float) * 16);

bool invert_matrix(const std::array<float, 16> &matrix, std::array<float, 16> &inverse) noexcept;

struct LightingUniformData {
    // Fits the minimum GLES3 fragment uniform budget alongside materials and clip planes.
    static constexpr std::size_t max_lights = 32;
    std::array<std::array<float, 4>, max_lights> light_position_type{};
    std::array<std::array<float, 4>, max_lights> light_direction_range{};
    std::array<std::array<float, 4>, max_lights> light_color_intensity{};
    std::array<std::array<float, 4>, max_lights> light_cones{};
    std::array<float, 4> ambient_sky{0.35f, 0.35f, 0.35f, 0.0f};
    std::array<float, 4> ambient_ground{0.35f, 0.35f, 0.35f, 0.0f};
    // x = studio shading, y = light count, z = room reflection, w = exposure (0: clamp, no tone mapping).
    // In studio shading light_cones[i].z is light i's soft-panel angular radius (0: point light), and
    // light_cones[0].w is 1 for a studio environment (StudioLighting::environment).
    std::array<float, 4> lighting_mode{};
    std::array<float, 4> camera_position{}; // xyz = world-space eye, w = perspective
    std::array<float, 4> camera_view_direction{0.0f, 0.0f, 1.0f, 0.0f};
    std::array<float, 4> ao_params{};
    std::array<float, 4> ao_viewport{};
    std::array<float, 16> ao_unproject{};
};

static_assert(sizeof(LightingUniformData) == sizeof(float) * (32 * 4 * 4 + 44));

struct PostProcessUniformData {
    std::array<float, 4> color_params{};
    std::array<float, 4> distortion_params{};
    std::array<std::int32_t, 4> random_params{};
};

struct WorkplaneUniformData {
    std::array<float, 4> eye_spacing{};
    std::array<float, 4> forward{};
    std::array<float, 4> right{};
    std::array<float, 4> up{};
};

static_assert(sizeof(PostProcessUniformData) == sizeof(float) * 8 + sizeof(std::int32_t) * 4);

static_assert(sizeof(ClipUniformData) ==
              RenderPlan::max_clip_planes * sizeof(float) * 4 + sizeof(float) * 4);

struct BatchKey {
    GeometryId geometry;
    MaterialId material;

    friend bool operator==(const BatchKey &, const BatchKey &) = default;
};

/* The order batches are drawn in. It follows from what is drawn alone, not from when a batch came into view: the
   order decides which of two coinciding faces shows. Geometry comes first, as in a view that has just been opened. */
struct BatchKeyOrder {
    bool operator()(const BatchKey &left, const BatchKey &right) const noexcept {
        return std::pair{left.geometry.value, left.material.value} <
               std::pair{right.geometry.value, right.material.value};
    }
};

struct BatchKeyHash {
    std::size_t operator()(const BatchKey &key) const noexcept {
        const auto geometry = std::hash<std::uint64_t>{}(key.geometry.value);
        const auto material = std::hash<std::uint64_t>{}(key.material.value);
        return geometry ^ (material + 0x9e3779b9u + (geometry << 6) + (geometry >> 2));
    }
};

struct DesiredBatch {
    BatchKey key;
    std::vector<NodeId> instances;
    std::vector<std::uint64_t> transform_revisions;
    std::vector<std::array<float, 16>> transforms;
    std::vector<std::uint32_t> pick_ids;
    std::vector<std::array<float, 4>> highlight_tints;
};

inline std::array<float, 4> encode_pick_id(std::uint32_t id) {
    return {static_cast<float>(id & 0xffu) / 255.0f, static_cast<float>((id >> 8) & 0xffu) / 255.0f,
            static_cast<float>((id >> 16) & 0xffu) / 255.0f, 1.0f};
}

inline std::uint32_t decode_pick_id(const std::array<std::uint8_t, 4> &pixel) {
    return static_cast<std::uint32_t>(pixel[0]) | (static_cast<std::uint32_t>(pixel[1]) << 8) |
           (static_cast<std::uint32_t>(pixel[2]) << 16);
}


constexpr std::uint32_t line_layer_samples = 0;
constexpr float line_density_limit = 0.3f;

inline std::size_t pipeline_slot(std::uint32_t samples) {
    return samples == line_layer_samples ? 2 : samples > 1 ? 1 : 0;
}

struct GpuExecutorState {
    BufferPages vertices{NKGPU_BUFFER_VERTEX, 256 * 1024, true};
    // Apart from the surface vertices, whose offsets then stay whole vertices: a merged draw names them by index.
    BufferPages stroke_vertices{NKGPU_BUFFER_VERTEX, 256 * 1024, true};
    BufferPages indices{NKGPU_BUFFER_INDEX, 128 * 1024, true};
    BufferPages instances{NKGPU_BUFFER_VERTEX, 16 * 1024, false};
    BufferPages::Slice stroke_indices{};
    std::size_t stroke_capacity = 0;
    BufferPages picks{NKGPU_BUFFER_VERTEX, 256 * 1024, true};
    BufferPages contour_pages{NKGPU_BUFFER_VERTEX, 64 * 1024, true};

    nkgpu_result flush_pages(BufferPages &pages) {
        const auto result = pages.flush(renderer);
        // Keep the staging data for retry. Give the UI its slots back if the
        // scene cannot fit, including pages uploaded earlier in this frame.
        if (result == NKGPU_ERROR_OUT_OF_MEMORY)
            for (auto *pool : {&vertices, &stroke_vertices, &indices, &instances, &picks, &contour_pages})
                pool->evict();
        return result;
    }

    struct GeometryGpu {
        struct Lod { BufferPages::Slice buffer{}; std::uint32_t index_count = 0; float error = 0; };
        std::vector<Lod> lods;
        std::vector<render_internal::EdgeRange> edges;
        unsigned lod_wait = 0; // Frames left before it is simplified again, while in settling_geometries.
        unsigned lod_rebuilds = 0; // How often that has happened.
        BufferPages::Slice buffer{};
        BufferPages::Slice index_buffer{};
        BufferPages::Slice pick_buffer{};
        BufferPages::Slice visibility_indices{};
        BufferPages::Slice stroke_buffer{};
        std::uint64_t revision = 0;
        std::uint64_t pick_revision = 0;
        std::uint32_t vertex_count = 0;
        std::uint32_t index_count = 0;
        std::uint32_t pick_vertex_count = 0;
        bool simple_occluder = false;
        Bounds face_stroke_bounds{};
        std::uint32_t stroke_element_count = 0;
        bool indexed = false;
    };

    struct MaterialGpu {
        std::array<nkgpu_image, 5> images{};
        nkgpu_sampler sampler{};
        std::uint64_t material_revision = 0;
        std::array<std::uint64_t, 5> image_revisions{};
        std::uint64_t sampler_revision = 0;
        std::array<bool, 5> owns_images{};
        bool owns_sampler = false;
        bool has_normal_map = false;
        bool base_color_srgb = false;
        bool emissive_srgb = false;
    };

    struct BatchGpu {
        BatchKey key;
        BufferPages::Slice buffer{};
        std::vector<NodeId> instances;
        std::vector<InstanceData> records;
        nkgpu_buffer instance_buffer() const {
            return buffer.handle();
        }
        uint32_t instance_offset() const {
            return buffer.offset();
        }
        bool skip_display = false;
        std::uint32_t display_stroke_elements = 0;
        std::uint32_t stroke_first = 0, stroke_count = 0;
        std::vector<std::uint64_t> transform_revisions;
        std::vector<std::uint32_t> pick_ids;
    };

    /* What a batch draws in the surface pass this frame; nothing when `element_count` is 0. */
    struct SurfaceDraw {
        const BatchGpu *batch = nullptr;
        const GeometryGpu *geometry = nullptr;
        const GeometryGpu::Lod *lod = nullptr;
        nkgpu_pipeline pipeline{};
        std::uint32_t original_count = 0, element_count = 0;
        std::uint32_t first_instance = 0, instance_count = 0;
        bool indexed = false;

        const BufferPages::Slice &indices() const { return lod ? lod->buffer : geometry->index_buffer; }
    };

    /* What a batch draws in the edge pass; nothing without a `batch`. */
    struct StrokeDraw {
        const BatchGpu *batch = nullptr;
        const GeometryGpu *geometry = nullptr;
        std::array<float, 4> color{};
        std::uint32_t first_instance = 0, instance_count = 0;
        /** The visible-surface buffer leaves the part out, as it does glass: its edges go by depth alone. */
        bool by_depth = false;
    };

    /* What a batch draws in a picking or visible-surface pass; nothing without a `batch`. */
    struct PickDraw {
        const BatchGpu *batch = nullptr;
        const GeometryGpu *geometry = nullptr;
        /** Null to draw the vertices as they come. */
        const BufferPages::Slice *indices = nullptr;
        bool double_sided = false;
    };

    /* Draws that share their buffers and uniforms go to the GPU in one call, a pass at a time. */
    struct Merging {
        bool enabled = false;
        /** Whether this renderer can merge; unset until it was asked. */
        std::optional<bool> supported;
        MergedDraws<SurfaceDraw> surfaces;
        MergedDraws<StrokeDraw> strokes;
        /** For the visible-surface buffer, and for exact picks. */
        MergedDraws<PickDraw> visible, picks;
        /** 0, 1, 2...: indices for geometry that has none, since only indexed draws merge. */
        BufferPages::Slice sequence{};
        std::size_t sequence_size = 0;
    } merging;

    /* Parts the last images did not show, left out while the view moves. */
    struct Hiding {
        /* The browser reads the picture back by waiting for the GPU, which costs more than the parts left out; phones
           and tablets are untested. */
#if defined(__EMSCRIPTEN__) || defined(__ANDROID__) || (defined(TARGET_OS_IPHONE) && TARGET_OS_IPHONE)
        bool enabled = false;
#else
        bool enabled = true;
#endif
        /** Whether this image leaves parts out. */
        bool active = false;
        std::uint64_t plan_identity = 0, source_revision = 0;
        VisibleParts parts;
    } hiding;

    /* Whether the visible-surface buffer holds what this batch draws, so its parts can be found hidden. */
    static bool in_surface_buffer(const SceneSnapshot &snapshot, const BatchGpu &batch);

    /* Calls `draw(first, count)` for the instances among `count` from `first` that this image draws. */
    template <class Draw>
    void for_each_shown(const SceneSnapshot &snapshot, const BatchGpu &batch, std::uint32_t first, std::uint32_t count,
                        const Draw &draw) const {
        if (hiding.active && in_surface_buffer(snapshot, batch))
            hiding.parts.for_each_run(batch.pick_ids, first, count, draw);
        else if (count)
            draw(first, count);
    }

    /* Whether draws merge on this renderer. The first call that says so also makes what is uploaded from then on share
       fewer buffers; a backend that cannot merge keeps the small ones. */
    bool merges_draws() {
        if (!merging.enabled || !renderer.id) return false;
        if (!merging.supported) {
            merging.supported = nkgpu_supports_multi_draw_indexed_indirect(renderer) != 0;
            if (*merging.supported) {
                for (auto *pages : {&vertices, &stroke_vertices, &picks, &indices})
                    pages->use_growing_pages(256 * 1024, 8 * 1024 * 1024);
                instances.use_growing_pages(256 * 1024, 1024 * 1024);
            }
        }
        return *merging.supported;
    }

    struct BatchInstance {
        std::size_t batch = 0;
        std::size_t instance = 0;
    };

    /* The pipelines of the surface, stroke and workplane passes for one sample count. */
    struct PassPipelines {
        nkgpu_pipeline surface{};
        nkgpu_pipeline indexed{};
        nkgpu_pipeline blend{};
        nkgpu_pipeline indexed_blend{};
        /** Strokes and section contours, decided by the visible-surface buffer (no depth test). */
        nkgpu_pipeline stroke{}, indexed_stroke{};
        nkgpu_pipeline workplane{};
        std::array<nkgpu_pipeline, 3> caps{};
        nkgpu_pipeline indexed_parity{};
    };

    nkgpu_renderer renderer{};
    nkgpu_shader shader{};
    nkgpu_sampler ao_sampler{};
    /* Slot 0 draws single-sample captures, slot 1 the multisampled capture pass; slot 2 holds only the line layer's stroke
       pipeline; slot 3 draws into the window. A pipeline names its color format, and a window's is the surface's (BGRA8 on
       D3D11 and Metal) while captures are RGBA8, so the two never share one. */
    std::array<PassPipelines, 4> pipelines{};
    /* Set while execute() draws into the window. */
    bool window_pass = false;

    std::size_t pass_slot(std::uint32_t samples) const { return window_pass ? 3 : pipeline_slot(samples); }
    PassPipelines &pass_pipelines(std::uint32_t samples) { return pipelines[pass_slot(samples)]; }
    const PassPipelines &pass_pipelines(std::uint32_t samples) const { return pipelines[pass_slot(samples)]; }
    nkgpu_shader stroke_shader{};
    /* The line layer: strokes and contours drawn apart from the scene, so the composite can limit their density. */
    nkgpu_image line_layer{};
    /* The coverage of outlines alone, drawn with the line layer: the composite fades them last. */
    nkgpu_image outline_layer{};
    std::uint32_t line_layer_width = 0, line_layer_height = 0;
    nkgpu_shader lines_shader{};
    nkgpu_pipeline lines_pipeline{};
    nkgpu_buffer lines_vertex_buffer{};
    nkgpu_sampler lines_sampler{};
    nkgpu_shader pick_shader{};
    nkgpu_pipeline pick_pipeline{};
    nkgpu_pipeline visibility_pipeline{};
    std::array<nkgpu_pipeline,3> pick_caps{};
    struct CapDraw { std::size_t batch, instance, plane; std::array<int,4> scissor; };
    std::vector<CapDraw> caps;
    struct ContourGpu {
        render_internal::SectionContour section;
        BufferPages::Slice buffer{};
        std::uint32_t count=0;
        bool uploaded=false;
    };
    std::map<std::pair<std::uint64_t,std::size_t>,ContourGpu> contours;
    nkgpu_buffer cap_vertices{}, cap_pick_vertices{}, cap_instances{};
    nkgpu_shader postprocess_shader{};
    nkgpu_pipeline postprocess_pipeline{};
    nkgpu_buffer postprocess_vertex_buffer{};
    nkgpu_shader workplane_shader{};
    nkgpu_buffer workplane_vertex_buffer{};
    /** Nearest-filtered, for reading the visible-surface buffer in the line pass. */
    nkgpu_sampler surface_sampler{};
    /**
     * This frame's visible-surface buffer is rendered: the part id (pick_color), face (pick_subelement) and
     * distance along the view direction (surface_distances) of the surface each pixel shows. Picking reads it back; ambient occlusion samples it; strokes and section contours
     * take their visibility from it (app/plans/STROKE_VISIBILITY.md).
     */
    bool surface_buffer_ready = false;
    nkgpu_image capture_color{};
    nkgpu_image capture_depth{};
    /* The multisampled color target that resolves into capture_color, when capturing with MSAA. */
    nkgpu_image capture_msaa_color{};
    /* The sample count the capture targets were made for. */
    std::uint32_t capture_samples = 1;
    /* The sample count asked for, the count the GPU supports for it, and whether that is known. */
    std::uint32_t requested_samples = 1;
    std::uint32_t effective_samples = 1;
    bool samples_resolved = false;
    /* The sample count the slot 1 pipelines were built for. */
    std::uint32_t msaa_pipeline_samples = 1;
    nkgpu_image postprocess_color{};
    nkgpu_sampler postprocess_sampler{};
    nkgpu_image pick_color{};
    nkgpu_image pick_subelement{};
    nkgpu_image surface_distances{};
    nkgpu_image pick_depth{};
    nkgpu_image default_image{};
    nkgpu_sampler default_sampler{};
    std::uint32_t capture_width = 0;
    std::uint32_t capture_height = 0;
    std::uint32_t viewport_width = default_viewport_width;
    std::uint32_t viewport_height = default_viewport_height;
    std::uint32_t postprocess_width = 0;
    std::uint32_t postprocess_height = 0;
    std::uint32_t pick_width = 0;
    std::uint32_t pick_height = 0;
    std::unordered_map<GeometryId, GeometryGpu> geometry_resources;
    std::vector<GeometryId> settling_geometries; // Changed since they were last simplified.
    std::unordered_map<MaterialId, std::uint64_t> material_revisions;
    std::unordered_map<MaterialId, MaterialGpu> material_resources;
    std::vector<BatchGpu> batches;
    render_internal::BatchMaterials batch_materials;
    std::map<BatchKey, std::size_t, BatchKeyOrder> batch_by_key;
    /** Slots of `batches` to use again, in no useful order: passes draw in draw_order(). */
    std::vector<std::size_t> free_batches;
    std::unordered_map<NodeId, BatchInstance> batch_instances;
    std::vector<GpuCommand> commands;
    std::unordered_map<NodeId, std::size_t> command_by_node;
    std::uint64_t scene_id = 0;
    std::uint64_t plan_identity = 0;
    std::uint64_t plan_revision = 0;
    bool plan_initialized = false;
    nkgpu_result last_result = NKGPU_OK;

    struct InstanceUpdate {
        std::size_t batch, instance;
        std::uint64_t revision;
    };
    std::vector<InstanceUpdate> instance_updates;
    std::vector<SceneVertex> geometry_vertices;
    std::unique_ptr<render_internal::CaptureProfiler> capture_profiler;

    /* The batches in view, in the order every pass draws them. */
    auto draw_order() {
        return std::views::transform(std::views::values(batch_by_key),
                                     [this](std::size_t slot) -> BatchGpu & { return batches[slot]; });
    }

    GpuExecutorState() {
        if (const auto path = render_internal::env_value("NK_SCENE_GPU_TIMINGS")) {
            capture_profiler = std::make_unique<render_internal::CaptureProfiler>(path->c_str());
            if (!capture_profiler->enabled()) capture_profiler.reset();
        }
        if (const auto merge = render_internal::env_value("NK_SCENE_SURFACE_MULTI_DRAW");
            merge && merge->front() != '0')
            merging.enabled = true;
        if (const auto hide = render_internal::env_value("NK_SCENE_SKIP_HIDDEN"))
            hiding.enabled = hide->front() != '0';
    }
    ~GpuExecutorState() { release_gpu(); }

    void destroy_line_layer() noexcept {
        if (renderer.id) {
            if (line_layer.id) (void)nkgpu_image_destroy(renderer, line_layer);
            if (outline_layer.id) (void)nkgpu_image_destroy(renderer, outline_layer);
            if (lines_pipeline.id) (void)nkgpu_pipeline_destroy(renderer, lines_pipeline);
            if (lines_shader.id) (void)nkgpu_shader_destroy(renderer, lines_shader);
            if (lines_vertex_buffer.id) (void)nkgpu_buffer_destroy(renderer, lines_vertex_buffer);
            if (lines_sampler.id) (void)nkgpu_sampler_destroy(renderer, lines_sampler);
        }
        line_layer = outline_layer = {};
        line_layer_width = line_layer_height = 0;
        lines_pipeline = {};
        lines_shader = {};
        lines_vertex_buffer = {};
        lines_sampler = {};
    }

    void destroy_pass_pipelines(PassPipelines &set) noexcept {
        for (auto *pipeline : {&set.surface, &set.indexed, &set.blend, &set.indexed_blend, &set.stroke, &set.indexed_stroke,
                               &set.workplane, &set.caps[0], &set.caps[1], &set.caps[2], &set.indexed_parity}) {
            if (renderer.id && pipeline->id)
                (void)nkgpu_pipeline_destroy(renderer, *pipeline);
            *pipeline = {};
        }
    }

    void reset_scene_cache() noexcept {
        caps.clear();
        contours.clear();
        hiding.parts.reset(renderer);
        hiding.active = false;
        hiding.plan_identity = 0;
        hiding.source_revision = 0;
        if (renderer.id) {
            for (auto &[id, resource] : material_resources) {
                (void)id;
                for (std::size_t slot = 0; slot < resource.images.size(); ++slot)
                    if (resource.owns_images[slot] && resource.images[slot].id)
                        (void)nkgpu_image_destroy(renderer, resource.images[slot]);
                if (resource.owns_sampler && resource.sampler.id)
                    (void)nkgpu_sampler_destroy(renderer, resource.sampler);
            }
        }
        geometry_resources.clear();
        settling_geometries.clear();
        material_revisions.clear();
        material_resources.clear();
        batch_materials.reset();
        batches.clear();
        batch_by_key.clear();
        free_batches.clear();
        batch_instances.clear();
        commands.clear();
        command_by_node.clear();
        plan_identity = 0;
        plan_revision = 0;
        plan_initialized = false;
        scene_id = 0;
        surface_buffer_ready = false;
    }

    void release_gpu() noexcept {
        if(renderer.id) {
            for(auto buffer:{cap_vertices,cap_pick_vertices,cap_instances})if(buffer.id)(void)nkgpu_buffer_destroy(renderer,buffer);
            for(auto pipeline:pick_caps)if(pipeline.id)(void)nkgpu_pipeline_destroy(renderer,pipeline);
        }
        cap_vertices={};cap_pick_vertices={};cap_instances={};pick_caps={};
        if (capture_profiler) capture_profiler->release();
        reset_scene_cache();
        if (renderer.id && capture_color.id)
            (void)nkgpu_image_destroy(renderer, capture_color);
        if (renderer.id && capture_depth.id)
            (void)nkgpu_image_destroy(renderer, capture_depth);
        if (renderer.id && capture_msaa_color.id)
            (void)nkgpu_image_destroy(renderer, capture_msaa_color);
        if (renderer.id && postprocess_color.id)
            (void)nkgpu_image_destroy(renderer, postprocess_color);
        if (renderer.id && postprocess_vertex_buffer.id)
            (void)nkgpu_buffer_destroy(renderer, postprocess_vertex_buffer);
        if (renderer.id && workplane_vertex_buffer.id)
            (void)nkgpu_buffer_destroy(renderer, workplane_vertex_buffer);
        if (renderer.id && surface_sampler.id)
            (void)nkgpu_sampler_destroy(renderer, surface_sampler);
        if (renderer.id && pick_color.id)
            (void)nkgpu_image_destroy(renderer, pick_color);
        if (renderer.id && pick_subelement.id)
            (void)nkgpu_image_destroy(renderer, pick_subelement);
        if (renderer.id && surface_distances.id)
            (void)nkgpu_image_destroy(renderer, surface_distances);
        if (renderer.id && pick_depth.id)
            (void)nkgpu_image_destroy(renderer, pick_depth);
        if (renderer.id && default_image.id)
            (void)nkgpu_image_destroy(renderer, default_image);
        if (renderer.id && default_sampler.id)
            (void)nkgpu_sampler_destroy(renderer, default_sampler);
        for (auto &set : pipelines)
            destroy_pass_pipelines(set);
        if (renderer.id && stroke_shader.id)
            (void)nkgpu_shader_destroy(renderer, stroke_shader);
        destroy_line_layer();
        if (renderer.id && ao_sampler.id) (void)nkgpu_sampler_destroy(renderer, ao_sampler);
        if (renderer.id && shader.id)
            (void)nkgpu_shader_destroy(renderer, shader);
        if (renderer.id && visibility_pipeline.id)
            (void)nkgpu_pipeline_destroy(renderer, visibility_pipeline);
        if (renderer.id && pick_pipeline.id)
            (void)nkgpu_pipeline_destroy(renderer, pick_pipeline);
        if (renderer.id && pick_shader.id)
            (void)nkgpu_shader_destroy(renderer, pick_shader);
        if (renderer.id && postprocess_sampler.id)
            (void)nkgpu_sampler_destroy(renderer, postprocess_sampler);
        if (renderer.id && postprocess_pipeline.id)
            (void)nkgpu_pipeline_destroy(renderer, postprocess_pipeline);
        if (renderer.id && postprocess_shader.id)
            (void)nkgpu_shader_destroy(renderer, postprocess_shader);
        if (renderer.id && workplane_shader.id)
            (void)nkgpu_shader_destroy(renderer, workplane_shader);
        merging.surfaces.release(renderer);
        merging.strokes.release(renderer);
        merging.visible.release(renderer);
        merging.picks.release(renderer);
        merging.sequence = {};
        merging.sequence_size = 0;
        merging.supported.reset();
        stroke_indices = {};
        stroke_capacity = 0;
        stroke_shader = {};
        shader = {};
        ao_sampler = {};
        pick_pipeline = {};
        visibility_pipeline = {};
        pick_shader = {};
        postprocess_pipeline = {};
        postprocess_shader = {};
        postprocess_vertex_buffer = {};
        workplane_vertex_buffer = {};
        surface_sampler = {};
        workplane_shader = {};
        capture_color = {};
        capture_depth = {};
        capture_msaa_color = {};
        capture_samples = 1;
        samples_resolved = false;
        effective_samples = 1;
        msaa_pipeline_samples = 1;
        postprocess_color = {};
        postprocess_sampler = {};
        pick_color = {};
        pick_subelement = {};
        surface_distances = {};
        pick_depth = {};
        default_image = {};
        default_sampler = {};
        capture_width = 0;
        capture_height = 0;
        viewport_width = default_viewport_width;
        viewport_height = default_viewport_height;
        postprocess_width = 0;
        postprocess_height = 0;
        pick_width = 0;
        pick_height = 0;
    }

};

// Shared helper declarations across gpu_executor_*.cpp
bool material_is_blended(const MaterialState &state);
bool material_is_invisible(const MaterialState &state);
bool material_in_surface_buffer(const MaterialState &state);
std::array<float, 4> stroke_color_for(const RenderPlan &plan, const MaterialResource *material);
void prepare_display_detail(GpuExecutorState &, const RenderPlan &, const SceneSnapshot &, bool enabled);
bool frame_has_strokes(const GpuExecutorState &state);
bool frame_has_lines(const GpuExecutorState &state, const RenderPlan &plan);

// Pipelines & targets (gpu_executor_pipelines.cpp)
void destroy_batch_buffers(GpuExecutorState &state) noexcept;
bool set_failure(GpuExecutorState &state, GpuExecutionStats &stats, nkgpu_result result);
nkgpu_result cap_pipeline_state(nkgpu_pipeline_builder builder, int mode);
bool ensure_pipeline(GpuExecutorState &state, GpuExecutionStats &stats, bool indexed, bool blended,
                     std::uint32_t samples, int cap_mode = 0);
nkgpu_result apply_stroke_surfaces(GpuExecutorState &state, const RenderPlan &plan, bool by_depth = false);
bool ensure_stroke_pipeline(GpuExecutorState &state, GpuExecutionStats &stats, std::uint32_t samples, bool indexed = false);
bool ensure_surface_pipelines(GpuExecutorState &state, const SceneSnapshot &snapshot, std::uint32_t samples,
                              GpuExecutionStats &stats);
bool ensure_pick_pipeline(GpuExecutorState &state, GpuExecutionStats &stats, int cap_mode = 0, bool indexed = false);
bool ensure_pick_targets(GpuExecutorState &state, std::uint32_t width, std::uint32_t height,
                         GpuExecutionStats &stats);
bool ensure_capture_targets(GpuExecutorState &state, std::uint32_t width, std::uint32_t height,
                            std::uint32_t samples, GpuExecutionStats &stats);
std::uint32_t supported_samples(GpuExecutorState &state, std::uint32_t requested);
std::uint32_t resolve_samples(GpuExecutorState &state);
void sync_msaa_pipelines(GpuExecutorState &state, std::uint32_t samples);
bool ensure_postprocess_target(GpuExecutorState &state, std::uint32_t width, std::uint32_t height,
                               GpuExecutionStats &stats);
void destroy_postprocess_pipeline_resources(GpuExecutorState &state) noexcept;
bool ensure_postprocess_pipeline(GpuExecutorState &state, GpuExecutionStats &stats);
bool ensure_line_layer(GpuExecutorState &state, std::uint32_t width, std::uint32_t height,
                       GpuExecutionStats &stats);
bool ensure_workplane_pipeline(GpuExecutorState &state, GpuExecutionStats &stats, std::uint32_t samples);

// Resources & batching (gpu_executor_resources.cpp)
bool valid_geometry_payload(const GeometryResource &resource);
std::size_t vertex_format_size(VertexFormat format) noexcept;
bool decode_vertex_stream(const GeometryVertexStream &stream, std::size_t index,
                          std::array<float, 4> &out) noexcept;
bool pack_geometry_vertices(const GeometryResource &resource, std::vector<SceneVertex> &out);
void append_instances(DesiredBatch &desired, const RenderPlan &plan, const InstanceBatch &batch);
DesiredBatch desired_batch(const RenderPlan &plan, BatchKey key,
                           const render_internal::BatchMaterials &materials);
std::vector<DesiredBatch> desired_batches(const RenderPlan &plan,
                                          const render_internal::BatchMaterials &materials);
bool ensure_geometry(GpuExecutorState &state, const GeometryResource &resource, GpuExecutionStats &stats);
// Once a frame: simplifies geometry that has stopped changing, at most one a frame.
bool simplify_settled_geometry(GpuExecutorState &state, const SceneSnapshot &snapshot, GpuExecutionStats &stats);
bool ensure_pick_geometry(GpuExecutorState &state, const GeometryResource &resource,
                          GpuExecutionStats &stats);
nkgpu_image_format gpu_image_format(ImageFormat format) noexcept;
nkgpu_filter gpu_filter(SamplerFilter filter) noexcept;
nkgpu_wrap gpu_wrap(SamplerWrap wrap) noexcept;
bool ensure_default_material_resources(GpuExecutorState &state, GpuExecutionStats &stats);
bool ensure_material(GpuExecutorState &state, const SceneSnapshot &snapshot, const MaterialResource &resource,
                     GpuExecutionStats &stats);
void rebuild_batch_index(GpuExecutorState &state);
void rebuild_commands(GpuExecutorState &state, const RenderPlan &plan);
void remove_command(GpuExecutorState &state, std::size_t command_index);
void patch_commands(GpuExecutorState &state, const RenderPlan &plan,
                    std::span<const NodeId> affected_nodes, GpuExecutionStats &stats);
void remove_batch(GpuExecutorState &state, std::size_t batch_index) noexcept;
bool install_batch(GpuExecutorState &state, const DesiredBatch &desired, GpuExecutionStats &stats,
                   BufferPages::Slice previous = {}, std::uint32_t offset = 0);
bool update_batch(GpuExecutorState &state, const DesiredBatch &desired, std::size_t batch_index,
                  GpuExecutionStats &stats);
bool synchronize_batches(GpuExecutorState &state, const RenderPlan &plan, GpuExecutionStats &stats,
                         std::span<const NodeId> affected_nodes = {});
bool prepare_geometry_resource(GpuExecutorState &state, const GeometryResource &resource,
                               GpuExecutionStats &stats);
void remove_geometry_resource(GpuExecutorState &state, GeometryId id) noexcept;
bool prepare_changed_resources(GpuExecutorState &state, const SceneSnapshot &snapshot,
                               std::span<const GeometryId> geometries,
                               std::span<const MaterialId> materials, GpuExecutionStats &stats);
bool patch_instance_records(GpuExecutorState &state, const RenderPlan &plan,
                            std::span<const NodeId> changed_nodes, GpuExecutionStats &stats);
bool prepare_resources(GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                       GpuExecutionStats &stats);

// Passes, uniforms & readback (gpu_executor_passes.cpp)
LightingUniformData lighting_uniform_data(const RenderPlan &plan, const SceneSnapshot &snapshot) noexcept;
ClipUniformData clip_uniform_data(const RenderPlan &plan);
bool draw_stroke_batches(GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                         std::uint32_t samples, GpuExecutionStats &stats, bool merged = false);
nkgpu_result draw_surfaces(GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                           const ClipUniformData &clip_data, const LightingUniformData &lighting_data,
                           std::uint32_t samples, GpuExecutionStats &stats, bool image_lod = false,
                           bool merged = false);
/**
 * Group this frame's opaque surface draws, and its edges, and upload their commands: call them last before the frame
 * begins. They return whether the pass can draw the groups (`merged`); when it cannot, it draws batch by batch.
 */
bool prepare_surface_runs(GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                          std::uint32_t samples);
bool prepare_stroke_runs(GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot);
bool prepare_caps_pass(GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                       unsigned width, unsigned height, unsigned samples, bool picking, GpuExecutionStats &stats);
nkgpu_result draw_caps_pass(GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                            const LightingUniformData &lighting, unsigned samples, bool picking,
                            bool visible_surfaces, GpuExecutionStats &stats);
bool prepare_contours_pass(GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                           unsigned samples, GpuExecutionStats &stats);
bool draw_contours_pass(GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                        unsigned samples, GpuExecutionStats &stats);
nkgpu_result render_pick_pass(GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                              std::uint32_t width, std::uint32_t height, GpuExecutionStats &stats,
                              bool visible_surfaces = false);
nkgpu_result wait_for_readback(nkgpu_renderer renderer, nkgpu_readback readback,
                               nkgpu_readback_info &info);
nkgpu_result read_back_pick_image(GpuExecutorState &state, nkgpu_image image, std::uint32_t width,
                                  std::uint32_t height, std::size_t size,
                                  std::uint8_t *destination);
nkgpu_result begin_pick_readback(GpuExecutorState &state, nkgpu_image image, std::uint32_t x, std::uint32_t y,
                                 nkgpu_readback &out_readback);
bool invert_matrix(const std::array<float, 16> &matrix, std::array<float, 16> &inverse) noexcept;
std::array<float, 4> camera_position_from_view_projection(const RenderPlan &plan) noexcept;
void set_lighting_camera(LightingUniformData &lighting, const RenderPlan &plan) noexcept;
void resolve_pick_result(const RenderPlan &plan, const SceneSnapshot &snapshot,
                         std::uint32_t pick_id, std::uint32_t subelement_id, std::uint32_t x,
                         std::uint32_t y, std::uint32_t width, std::uint32_t height, float distance,
                         PickResult &out_result);

} // namespace nkscene
