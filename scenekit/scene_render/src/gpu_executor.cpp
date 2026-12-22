#include "nativekit_scene_render.hpp"
#include "scene_shader_sources.hpp"
#include "capture_profiler.hpp"
#include "render_internal.hpp"
#include "section_contours.hpp"
#include "material_batches.hpp"
#include "surface_lod.hpp"

#include <algorithm>
#include <array>
#include <initializer_list>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <cstdlib>
#include <limits>
#include <thread>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

namespace nkscene {

namespace {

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

SurfaceSpace surface_space(const std::array<float, 16> &view_projection) noexcept {
    using Row = std::array<double, 4>;
    const auto row = [&](int index) {
        return Row{view_projection[index], view_projection[4 + index], view_projection[8 + index], view_projection[12 + index]};
    };
    const auto length = [](const Row &v) { return std::sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]); };
    const auto cross = [](const Row &a, const Row &b) {
        return Row{a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0], 0};
    };
    const Row x = row(0), y = row(1), w = row(3);
    // In perspective, w grows along the view direction. In a parallel view it is constant, and depth does.
    const double per_distance = length(w);
    const bool perspective = per_distance > 1.0e-12;
    Row axis = perspective ? w : row(2);
    const double scale = perspective ? per_distance : std::max(length(axis), 1.0e-30);
    for (auto &component : axis) component /= scale;

    SurfaceSpace result;
    for (int index = 0; index < 4; ++index) result.axis[index] = static_cast<float>(axis[index]);
    // A point satisfies x.point = ndc.x * w - x.w, y.point = ndc.y * w - y.w and axis.point = distance - axis.w.
    const Row to_x = cross(y, axis), to_y = cross(axis, x), to_axis = cross(x, y);
    const double determinant = x[0] * to_x[0] + x[1] * to_x[1] + x[2] * to_x[2];
    if (determinant == 0) return result;
    for (int index = 0; index < 3; ++index) {
        result.unproject[index] = static_cast<float>(to_x[index] / determinant);
        result.unproject[4 + index] = static_cast<float>(to_y[index] / determinant);
        result.unproject[8 + index] = static_cast<float>(to_axis[index] / determinant);
        result.unproject[12 + index] = static_cast<float>(
            -(to_x[index] * x[3] + to_y[index] * y[3] + to_axis[index] * axis[3]) / determinant);
    }
    result.unproject[11] = static_cast<float>(perspective ? per_distance : 0.0);
    result.unproject[15] = static_cast<float>(perspective ? 0.0 : w[3]);
    return result;
}

// The distance the visible-surface buffer holds where nothing is shown; readers compare with a little less.
constexpr float no_surface_distance = 1.0e30f;
constexpr float farthest_surface_distance = 1.0e29f;

/* The world point shown at a pixel (counted from the top left) at a distance; false when the view projection is singular. */
bool surface_point(const SurfaceSpace &space, std::uint32_t x, std::uint32_t y, std::uint32_t width, std::uint32_t height,
                   float distance, Vec3 &point) noexcept {
    const auto &m = space.unproject;
    const double w = static_cast<double>(m[11]) * distance + m[15];
    if (w == 0 || !std::isfinite(w)) return false;
    const double ndc_x = (x + 0.5) / width * 2 - 1, ndc_y = 1 - (y + 0.5) / height * 2;
    const auto component = [&](int row) {
        return static_cast<float>(m[row] * ndc_x * w + m[4 + row] * ndc_y * w + static_cast<double>(m[8 + row]) * distance + m[12 + row]);
    };
    point = {component(0), component(1), component(2)};
    return true;
}

/* A world point's window depth: 0 at the near plane, 1 at the far plane. */
float window_depth(const std::array<float, 16> &view_projection, const Vec3 &point) noexcept {
    const auto clip = [&](int row) {
        return static_cast<double>(view_projection[row]) * point.x + static_cast<double>(view_projection[4 + row]) * point.y +
               static_cast<double>(view_projection[8 + row]) * point.z + view_projection[12 + row];
    };
    return static_cast<float>(clip(2) / clip(3) * 0.5 + 0.5);
}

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

std::array<float, 4> encode_pick_id(std::uint32_t id) {
    return {static_cast<float>(id & 0xffu) / 255.0f, static_cast<float>((id >> 8) & 0xffu) / 255.0f,
            static_cast<float>((id >> 16) & 0xffu) / 255.0f, 1.0f};
}

std::uint32_t decode_pick_id(const std::array<std::uint8_t, 4> &pixel) {
    return static_cast<std::uint32_t>(pixel[0]) | (static_cast<std::uint32_t>(pixel[1]) << 8) |
           (static_cast<std::uint32_t>(pixel[2]) << 16);
}

std::size_t vertex_format_size(VertexFormat format) noexcept {
    switch (format) {
    case VertexFormat::Float32x2:
        return sizeof(float) * 2;
    case VertexFormat::Float32x3:
        return sizeof(float) * 3;
    case VertexFormat::Float32x4:
        return sizeof(float) * 4;
    case VertexFormat::Unorm8x4:
    case VertexFormat::Snorm8x4:
        return 4;
    }
    return 0;
}

bool decode_vertex_stream(const GeometryVertexStream &stream, std::size_t index,
                          std::array<float, 4> &out) noexcept {
    const auto element_size = vertex_format_size(stream.format);
    const auto stride = stream.stride ? stream.stride : element_size;
    if (!element_size || index >= stream.count || stride < element_size ||
        index > (std::numeric_limits<std::size_t>::max() - element_size) / stride)
        return false;
    const auto offset = index * stride;
    if (offset + element_size > stream.data.size())
        return false;
    const auto *source = reinterpret_cast<const std::uint8_t *>(stream.data.data()) + offset;
    switch (stream.format) {
    case VertexFormat::Float32x2: {
        float values[2];
        std::memcpy(values, source, sizeof(values));
        out = {values[0], values[1], 0.0f, 1.0f};
        return true;
    }
    case VertexFormat::Float32x3: {
        float values[3];
        std::memcpy(values, source, sizeof(values));
        out = {values[0], values[1], values[2], 1.0f};
        return true;
    }
    case VertexFormat::Float32x4:
        std::memcpy(out.data(), source, sizeof(float) * 4);
        return true;
    case VertexFormat::Unorm8x4:
        for (std::size_t component = 0; component < 4; ++component)
            out[component] = static_cast<float>(source[component]) / 255.0f;
        return true;
    case VertexFormat::Snorm8x4:
        for (std::size_t component = 0; component < 4; ++component) {
            const auto value = static_cast<float>(static_cast<std::int8_t>(source[component]));
            out[component] = std::max(-1.0f, value / 127.0f);
        }
        return true;
    }
    return false;
}

bool pack_geometry_vertices(const GeometryResource &resource, std::vector<SceneVertex> &out) {
    out.resize(resource.payload->vertices.size());
    for (std::size_t index = 0; index < out.size(); ++index)
        out[index] = SceneVertex{resource.payload->vertices[index].position};
    for (const auto &stream : resource.payload->streams) {
        if (stream.count != out.size())
            return false;
        if (out.empty()) continue;
        // Matching float streams can scatter directly into the interleaved GPU record.
        // Resolve the layout and validate its complete byte range once, not per vertex.
        std::size_t destination = 0, bytes = 0;
        switch (stream.semantic) {
        case VertexSemantic::Position:
            if (stream.format == VertexFormat::Float32x3) {
                destination = offsetof(SceneVertex, position); bytes = sizeof(float) * 3;
            }
            break;
        case VertexSemantic::Normal:
            if (stream.format == VertexFormat::Float32x3) {
                destination = offsetof(SceneVertex, normal); bytes = sizeof(float) * 3;
            }
            break;
        case VertexSemantic::Texcoord0:
            if (stream.format == VertexFormat::Float32x2) {
                destination = offsetof(SceneVertex, texcoord); bytes = sizeof(float) * 2;
            }
            break;
        case VertexSemantic::Color0:
            if (stream.format == VertexFormat::Float32x4) {
                destination = offsetof(SceneVertex, color); bytes = sizeof(float) * 4;
            }
            break;
        default: break;
        }
        if (bytes) {
            const auto stride = stream.stride ? stream.stride : bytes;
            if (stride < bytes ||
                (stream.count - 1) > (std::numeric_limits<std::size_t>::max() - bytes) / stride ||
                (stream.count - 1) * stride + bytes > stream.data.size())
                return false;
            const auto *source = reinterpret_cast<const std::uint8_t *>(stream.data.data());
            auto *target = reinterpret_cast<std::uint8_t *>(out.data()) + destination;
            const auto copy = [&]<std::size_t Size>() {
                for (std::size_t index = 0; index < out.size(); ++index)
                    std::memcpy(target + index * sizeof(SceneVertex), source + index * stride, Size);
            };
            switch (bytes) {
            case 8: copy.template operator()<8>(); break;
            case 12: copy.template operator()<12>(); break;
            case 16: copy.template operator()<16>(); break;
            }
            continue;
        }
        for (std::size_t index = 0; index < out.size(); ++index) {
            std::array<float, 4> value{};
            if (!decode_vertex_stream(stream, index, value))
                return false;
            switch (stream.semantic) {
            case VertexSemantic::Position:
                out[index].position = {value[0], value[1], value[2]};
                break;
            case VertexSemantic::Normal:
                out[index].normal = {value[0], value[1], value[2]};
                break;
            case VertexSemantic::Texcoord0:
                out[index].texcoord = {value[0], value[1]};
                break;
            case VertexSemantic::Color0:
                out[index].color = value;
                break;
            case VertexSemantic::Tangent:
            case VertexSemantic::Texcoord1:
                break;
            }
        }
    }
    return true;
}

LightingUniformData lighting_uniform_data(const RenderPlan &plan,
                                          const SceneSnapshot &snapshot) noexcept {
    LightingUniformData result;
    if (plan.studio_lighting().enabled) {
        const auto &studio = plan.studio_lighting();
        result.lighting_mode = {1.0f, 3.0f, studio.reflection, studio.exposure};
        for (std::size_t index = 0; index < 3; ++index) {
            const auto &direction = studio.directions[index];
            const auto &color = studio.colors[index];
            result.light_position_type[index] = {direction[0], direction[1], direction[2], 1.0f};
            result.light_color_intensity[index] = {color[0], color[1], color[2], direction[3]};
            result.light_cones[index] = {0.0f, 0.0f, studio.light_radii[index], 0.0f};
        }
        result.light_cones[0][3] = studio.environment ? 1.0f : 0.0f;
        result.ao_params = plan.studio_lighting().surface_detail;
        result.ao_params[1] = 0.0f; // enabled only after the capture depth prepass
        result.ambient_sky = plan.studio_lighting().ambient_sky;
        result.ambient_ground = plan.studio_lighting().ambient_ground;
        return result;
    }
    std::size_t count = 0;
    for (const auto &node : snapshot.nodes()) {
        if (!node.light.valid())
            continue;
        const auto *light = snapshot.find_light(node.light);
        if (!light || count == LightingUniformData::max_lights)
            continue;
        const auto &matrix = node.world_transform.transform.matrix;
        std::array<float, 3> travel{-matrix[0], -matrix[1], -matrix[2]};
        const auto length = std::sqrt(travel[0] * travel[0] + travel[1] * travel[1] +
                                      travel[2] * travel[2]);
        if (length <= 1.0e-6f || !std::isfinite(length))
            continue;
        for (auto &component : travel)
            component /= length;
        const auto type = static_cast<float>(static_cast<std::uint32_t>(light->type));
        result.light_position_type[count] = light->type == LightType::Directional
                                                ? std::array<float, 4>{travel[0], travel[1],
                                                                       travel[2], type}
                                                : std::array<float, 4>{matrix[12], matrix[13],
                                                                       matrix[14], type};
        result.light_direction_range[count] = {travel[0], travel[1], travel[2], light->range};
        result.light_color_intensity[count] = {light->color[0], light->color[1],
                                               light->color[2], light->intensity * 0.65f};
        result.light_cones[count] = {std::cos(light->inner_cone_angle),
                                     std::cos(light->outer_cone_angle), 0.0f, 0.0f};
        ++count;
    }
    if (count == 0) {
        result.light_position_type[0] = {0.35f, 0.45f, 0.82f, 1.0f};
        result.light_color_intensity[0] = {1.0f, 1.0f, 1.0f, 0.65f};
        count = 1;
    }
    result.lighting_mode[1] = static_cast<float>(count);
    return result;
}

ClipUniformData clip_uniform_data(const RenderPlan &plan) {
    ClipUniformData result;
    const auto planes = plan.clip_planes();
    result.count[0] = static_cast<float>(planes.size());
    for (std::size_t index = 0; index < planes.size(); ++index)
        result.planes[index] = planes[index];
    return result;
}

void append_instances(DesiredBatch &desired, const RenderPlan &plan, const InstanceBatch &batch) {
    const auto transforms = plan.transforms();
    for (const auto node : batch.instances) {
        const auto item_index = plan.item_index(node);
        const auto *item =
            item_index == static_cast<std::size_t>(-1) ? nullptr : &plan.items()[item_index];
        if (!item || has_render_flag(item->flags, RenderFlags::Hidden) ||
            has_render_flag(item->flags, RenderFlags::Culled) ||
            item->transformIndex >= transforms.size())
            continue;
        const auto &transform = transforms[item->transformIndex];
        desired.instances.push_back(node);
        desired.transform_revisions.push_back(transform.revision);
        desired.transforms.push_back(transform.transform.matrix);
        desired.pick_ids.push_back(item->pickId);
        desired.highlight_tints.push_back(item->highlight_tint);
    }
}

DesiredBatch desired_batch(const RenderPlan &plan, BatchKey key,
                           const render_internal::BatchMaterials &materials) {
    DesiredBatch desired{key};
    for (const auto index : plan.batches_for_geometry(key.geometry)) {
        const auto &batch = plan.batches()[index];
        if (materials.canonical(batch.material) == key.material)
            append_instances(desired, plan, batch);
    }
    return desired;
}

std::vector<DesiredBatch> desired_batches(const RenderPlan &plan,
                                         const render_internal::BatchMaterials &materials) {
    std::vector<DesiredBatch> result;
    result.reserve(plan.batches().size());
    std::unordered_map<BatchKey, std::size_t, BatchKeyHash> groups;
    for (const auto &batch : plan.batches()) {
        const BatchKey key{batch.geometry, materials.canonical(batch.material)};
        const auto [found, inserted] = groups.try_emplace(key, result.size());
        if (inserted) result.push_back(DesiredBatch{key});
        append_instances(result[found->second], plan, batch);
    }
    std::erase_if(result, [](const auto &batch) { return batch.instances.empty(); });
    return result;
}

} // namespace

struct NativeKitGpuExecutor::State {
    struct GeometryGpu {
        struct Lod { nkgpu_buffer buffer{}; std::uint32_t index_count = 0; float error = 0; };
        std::vector<Lod> lods;
        nkgpu_buffer buffer{};
        nkgpu_buffer index_buffer{};
        std::shared_ptr<const GeometryPayload> index_payload;
        nkgpu_buffer pick_buffer{};
        nkgpu_buffer stroke_buffer{};
        std::uint64_t revision = 0;
        std::uint64_t pick_revision = 0;
        std::uint32_t byte_size = 0;
        std::uint32_t index_byte_size = 0;
        std::uint32_t vertex_count = 0;
        std::uint32_t index_count = 0;
        std::uint32_t pick_vertex_count = 0;
        std::uint32_t stroke_vertex_count = 0;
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
        nkgpu_buffer buffer{};
        std::vector<NodeId> instances;
        std::vector<InstanceData> records;
        std::vector<std::uint64_t> transform_revisions;
        std::vector<std::uint32_t> pick_ids;
    };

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
        nkgpu_pipeline stroke{};
        nkgpu_pipeline workplane{};
        std::array<nkgpu_pipeline, 3> caps{};
        nkgpu_pipeline indexed_parity{};
    };

    nkgpu_renderer renderer{};
    nkgpu_shader shader{};
    nkgpu_sampler ao_sampler{};
    /* Slot 0 draws single-sample passes, slot 1 the multisampled capture pass; slot 2 holds only the line layer's stroke
       pipeline. */
    std::array<PassPipelines, 3> pipelines{};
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
    std::array<nkgpu_pipeline,3> pick_caps{};
    struct CapDraw { std::size_t batch, instance, plane; std::array<int,4> scissor; };
    std::vector<CapDraw> caps;
    struct ContourGpu {
        render_internal::SectionContour section;
        nkgpu_buffer buffer{};
        std::uint32_t capacity=0,count=0;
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
    std::unordered_map<MaterialId, std::uint64_t> material_revisions;
    std::unordered_map<MaterialId, MaterialGpu> material_resources;
    std::vector<BatchGpu> batches;
    render_internal::BatchMaterials batch_materials;
    std::unordered_map<BatchKey, std::size_t, BatchKeyHash> batch_by_key;
    std::vector<std::size_t> free_batches;
    std::unordered_map<NodeId, BatchInstance> batch_instances;
    std::vector<GpuCommand> commands;
    std::unordered_map<NodeId, std::size_t> command_by_node;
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

    State() {
        if (const auto *path = std::getenv("NK_SCENE_GPU_TIMINGS"); path && *path) {
            capture_profiler = std::make_unique<render_internal::CaptureProfiler>(path);
            if (!capture_profiler->enabled()) capture_profiler.reset();
        }
    }
    ~State() { release_gpu(); }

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
        for (auto *pipeline : {&set.surface, &set.indexed, &set.blend, &set.indexed_blend, &set.stroke,
                               &set.workplane, &set.caps[0], &set.caps[1], &set.caps[2], &set.indexed_parity}) {
            if (renderer.id && pipeline->id)
                (void)nkgpu_pipeline_destroy(renderer, *pipeline);
            *pipeline = {};
        }
    }

    void release_gpu() noexcept {
        if(renderer.id) {
            for(auto buffer:{cap_vertices,cap_pick_vertices,cap_instances})if(buffer.id)(void)nkgpu_buffer_destroy(renderer,buffer);
            for(auto pipeline:pick_caps)if(pipeline.id)(void)nkgpu_pipeline_destroy(renderer,pipeline);
        }
        cap_vertices={};cap_pick_vertices={};cap_instances={};pick_caps={};caps.clear();
        for(auto &[key,entry]:contours)if(renderer.id&&entry.buffer.id)
            (void)nkgpu_buffer_destroy(renderer,entry.buffer);
        contours.clear();
        if (capture_profiler) capture_profiler->release();
        for (auto &[id, resource] : geometry_resources) {
            (void)id;
            if (renderer.id && resource.buffer.id)
                (void)nkgpu_buffer_destroy(renderer, resource.buffer);
            if (renderer.id && resource.index_buffer.id)
                (void)nkgpu_buffer_destroy(renderer, resource.index_buffer);
            if (renderer.id && resource.pick_buffer.id)
                (void)nkgpu_buffer_destroy(renderer, resource.pick_buffer);
            if (renderer.id && resource.stroke_buffer.id)
                (void)nkgpu_buffer_destroy(renderer, resource.stroke_buffer);
            if (renderer.id) for (const auto &lod : resource.lods)
                (void)nkgpu_buffer_destroy(renderer, lod.buffer);
        }
        for (auto &[id, resource] : material_resources) {
            (void)id;
            for (std::size_t slot = 0; slot < resource.images.size(); ++slot)
                if (resource.owns_images[slot] && resource.images[slot].id)
                    (void)nkgpu_image_destroy(renderer, resource.images[slot]);
            if (resource.owns_sampler && resource.sampler.id)
                (void)nkgpu_sampler_destroy(renderer, resource.sampler);
        }
        for (auto &batch : batches) {
            if (renderer.id && batch.buffer.id)
                (void)nkgpu_buffer_destroy(renderer, batch.buffer);
        }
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
        geometry_resources.clear();
        material_revisions.clear();
        material_resources.clear();
        batches.clear();
        batch_by_key.clear();
        free_batches.clear();
        batch_instances.clear();
        commands.clear();
        command_by_node.clear();
        plan_identity = 0;
        plan_revision = 0;
        plan_initialized = false;
        stroke_shader = {};
        shader = {};
        ao_sampler = {};
        pick_pipeline = {};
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

namespace {

bool valid_geometry_payload(const GeometryResource &resource) {
    const auto vertex_count = resource.payload->vertices.size();
    const auto index_count = resource.payload->indices.size();
    return vertex_count <= std::numeric_limits<std::uint32_t>::max() &&
           index_count <= std::numeric_limits<std::uint32_t>::max() &&
           vertex_count <= std::numeric_limits<std::uint32_t>::max() / sizeof(SceneVertex) &&
           index_count % 3 == 0 &&
           (resource.payload->indices.empty()
                ? vertex_count % 3 == 0
                : !std::any_of(resource.payload->indices.begin(), resource.payload->indices.end(),
                               [vertex_count](std::uint32_t index) {
                                   return static_cast<std::size_t>(index) >= vertex_count;
                               }));
}

template <class StateT> void destroy_batch_buffers(StateT &state) noexcept {
    for (auto &batch : state.batches) {
        if (state.renderer.id && batch.buffer.id)
            (void)nkgpu_buffer_destroy(state.renderer, batch.buffer);
    }
    state.batches.clear();
    state.batch_by_key.clear();
    state.free_batches.clear();
    state.batch_instances.clear();
}

template <class StateT>
bool set_failure(StateT &state, GpuExecutionStats &stats, nkgpu_result result) {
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
constexpr std::uint32_t line_layer_samples = 0;
/* Single-sample passes share one set of pipelines; every multisampled pass shares the other. */
inline std::size_t pipeline_slot(std::uint32_t samples) {
    return samples == line_layer_samples ? 2 : samples > 1 ? 1 : 0;
}

// Clear, parity and cap stages share the attachment's per-sample stencil.
// A scissored fullscreen clear draw avoids ending/restarting a multisample pass.
nkgpu_result cap_pipeline_state(nkgpu_pipeline_builder builder,int mode) {
    nkgpu_stencil_state stencil{};stencil.enabled=1;stencil.read_mask=1;stencil.write_mask=mode==3?0:1;stencil.reference=1;
    auto op=mode==1?NKGPU_STENCILOP_ZERO:mode==2?NKGPU_STENCILOP_INVERT:NKGPU_STENCILOP_KEEP;
    stencil.front=stencil.back={mode==3?NKGPU_COMPAREFUNC_EQUAL:NKGPU_COMPAREFUNC_ALWAYS,NKGPU_STENCILOP_KEEP,op,op};
    auto result=nkgpu_pipeline_stencil(builder,&stencil);if(result!=NKGPU_OK)return result;
    nkgpu_depth_state depth{};depth.enabled=1;depth.write_enabled=mode==3;
    depth.compare=mode==3?NKGPU_COMPAREFUNC_LESS_EQUAL:NKGPU_COMPAREFUNC_ALWAYS;
    return nkgpu_pipeline_depth(builder,&depth);
}

template <class StateT>
bool ensure_pipeline(StateT &state, GpuExecutionStats &stats, bool indexed, bool blended,
                     std::uint32_t samples, int cap_mode = 0) {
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
            (result = attribute(5, "normal", "TEXCOORD")) != NKGPU_OK ||
            (result = attribute(6, "texcoord0", "TEXCOORD")) != NKGPU_OK ||
            (result = attribute(7, "color0", "TEXCOORD")) != NKGPU_OK ||
            (result = attribute(8, "highlight_tint", "TEXCOORD")) != NKGPU_OK ||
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
template <class StateT>
nkgpu_result apply_stroke_surfaces(StateT &state, const RenderPlan &plan, bool by_depth = false) {
    StrokeSurfaceUniformData data;
    const auto space = surface_space(plan.view_projection());
    data.view_projection = plan.view_projection();
    data.unproject = space.unproject;
    data.axis = space.axis;
    data.viewport = {static_cast<float>(std::max(state.viewport_width, 1u)),
                     static_cast<float>(std::max(state.viewport_height, 1u)), by_depth ? 1.0f : 0.0f, 1.0e-6f};
    nkgpu_result result = NKGPU_OK;
    if ((result = nkgpu_apply_image(state.renderer, 0, state.pick_color)) != NKGPU_OK ||
        (result = nkgpu_apply_image(state.renderer, 1, state.surface_distances)) != NKGPU_OK ||
        (result = nkgpu_apply_image(state.renderer, 2, state.pick_subelement)) != NKGPU_OK ||
        (result = nkgpu_apply_sampler(state.renderer, 0, state.surface_sampler)) != NKGPU_OK)
        return result;
    return nkgpu_apply_uniform_data(state.renderer, 4, reinterpret_cast<const std::uint8_t *>(&data), sizeof(data));
}

template <class StateT>
bool ensure_stroke_pipeline(StateT &state, GpuExecutionStats &stats, std::uint32_t samples) {
    auto &pipeline = state.pipelines[pipeline_slot(samples)].stroke;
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
        result = nkgpu_shader_begin(state.renderer, sources.language, sources.vertex,
                                         sources.fragment, &shader_builder);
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

    if ((result = nkgpu_pipeline_attribute(pipeline_builder, 7, 0, offsetof(StrokeVertex, step),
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
template <class StateT> bool frame_has_strokes(const StateT &state) {
    return std::any_of(state.batches.begin(), state.batches.end(), [&](const auto &batch) {
        const auto found = state.geometry_resources.find(batch.key.geometry);
        return found != state.geometry_resources.end() && found->second.stroke_buffer.id &&
               found->second.stroke_vertex_count != 0;
    });
}

/* Whether the frame draws lines, strokes or section contours, which take their visibility from the visible-surface
   buffer. */
template <class StateT> bool frame_has_lines(const StateT &state, const RenderPlan &plan) {
    return frame_has_strokes(state) || !plan.clip_planes().empty();
}

template <class StateT>
bool draw_stroke_batches(StateT &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                         std::uint32_t samples, GpuExecutionStats &stats) {
    if (!frame_has_strokes(state))
        return true;
    // Strokes have no depth test; without this frame's visible-surface buffer they would show hidden edges.
    if (!state.surface_buffer_ready)
        return set_failure(state, stats, NKGPU_ERROR_WRONG_STATE);
    if (!ensure_stroke_pipeline(state, stats, samples))
        return false;
    const auto &stroke_pipeline = state.pipelines[pipeline_slot(samples)].stroke;
    const auto width = std::max(state.viewport_width, 1u);
    const auto height = std::max(state.viewport_height, 1u);
    const StrokeUniformData viewport{{static_cast<float>(width), static_cast<float>(height), 0.85f, 0.0f}};
    const auto clip_data = clip_uniform_data(plan);
    bool globals_bound = false;
    for (const auto &batch : state.batches) {
        const auto geometry = state.geometry_resources.find(batch.key.geometry);
        if (geometry == state.geometry_resources.end() || !geometry->second.stroke_buffer.id ||
            !geometry->second.stroke_vertex_count)
            continue;
        // An object with no alpha shows nothing, edges included.
        const auto *material = snapshot.find_material(batch.key.material);
        if (material && material_is_invisible(*material->state))
            continue;
        const auto color = stroke_color_for(plan,material);
        nkgpu_result result = NKGPU_OK;
        if (!globals_bound) {
            if ((result = nkgpu_apply_pipeline(state.renderer, stroke_pipeline)) != NKGPU_OK ||
                (result = nkgpu_apply_uniform_data(state.renderer, 1,
                    reinterpret_cast<const std::uint8_t *>(plan.view_projection().data()),
                    sizeof(float) * 16)) != NKGPU_OK ||
                (result = nkgpu_apply_uniform_data(state.renderer, 2,
                    reinterpret_cast<const std::uint8_t *>(&clip_data), sizeof(clip_data))) != NKGPU_OK)
                return set_failure(state, stats, result);
            globals_bound = true;
        }
        if (result == NKGPU_OK)
            result = nkgpu_apply_uniform_data(state.renderer, 3,
                reinterpret_cast<const std::uint8_t *>(&viewport), sizeof(viewport));
        if (result == NKGPU_OK)
            result = apply_stroke_surfaces(state, plan, material && !material_in_surface_buffer(*material->state));
        if (result == NKGPU_OK)
            result = nkgpu_apply_uniform_data(state.renderer, 0,
                reinterpret_cast<const std::uint8_t *>(color.data()), sizeof(color));
        if (result == NKGPU_OK)
            result = nkgpu_apply_vertex_buffer(state.renderer, 0,
                                               geometry->second.stroke_buffer, 0);
        if (result == NKGPU_OK)
            result = nkgpu_apply_vertex_buffer(state.renderer, 1, batch.buffer, 0);
        if (result == NKGPU_OK)
            result = nkgpu_draw(state.renderer, 0, geometry->second.stroke_vertex_count,
                                static_cast<std::uint32_t>(batch.instances.size()));
        if (result != NKGPU_OK)
            return set_failure(state, stats, result);
        if (state.capture_profiler) state.capture_profiler->triangles(geometry->second.stroke_vertex_count, batch.instances.size());
        ++stats.draw_calls;
    }
    return true;
}

/* Makes the surface pipelines the scene's batches need, before a frame begins. */
template <class StateT>
bool ensure_surface_pipelines(StateT &state, const SceneSnapshot &snapshot, std::uint32_t samples,
                              GpuExecutionStats &stats) {
    for (const auto &batch : state.batches) {
        const auto geometry = state.geometry_resources.find(batch.key.geometry);
        if (geometry == state.geometry_resources.end())
            continue;
        if (geometry->second.buffer.id) {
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

template<class StateT>
nkgpu_result draw_caps(StateT &,const RenderPlan &,const SceneSnapshot &,const LightingUniformData &,unsigned,bool,bool,GpuExecutionStats &);

/*
 * Draws every surface: opaque batches first, then blended instances from far
 * to near. Instances of a blended batch are drawn one at a time, because two
 * translucent instances can only blend correctly in depth order and a batch's
 * instances are not contiguous in depth. Returns the failing result, if any.
 */
template <class StateT>
nkgpu_result draw_surfaces(StateT &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                           const ClipUniformData &clip_data, const LightingUniformData &lighting_data,
                           std::uint32_t samples, GpuExecutionStats &stats, bool image_lod = false) {
    const auto &set = state.pipelines[pipeline_slot(samples)];
    nkgpu_pipeline active_pipeline{};
    const auto draw = [&](const auto &batch, std::size_t first_instance,
                          std::size_t instance_count, bool blended) -> nkgpu_result {
        const auto geometry = state.geometry_resources.find(batch.key.geometry);
        if (geometry == state.geometry_resources.end() || !geometry->second.buffer.id)
            return NKGPU_OK;
        const auto original_count = geometry->second.indexed ? geometry->second.index_count : geometry->second.vertex_count;
        const auto *material = snapshot.find_material(batch.key.material);
        const auto *lod = [&]() -> const typename StateT::GeometryGpu::Lod * {
            if (!image_lod || blended || plan.full_detail() || !plan.clip_planes().empty() ||
                geometry->second.lods.empty() || !material) return nullptr;
            const auto &s = *material->state;
            if (s.alpha_mode != AlphaMode::Opaque || s.base_color[3]*s.opacity < 1.0f ||
                s.base_color_texture.valid() || s.metallic_roughness_texture.valid() ||
                s.normal_texture.valid() || s.emissive_texture.valid() || s.occlusion_texture.valid()) return nullptr;
            const auto *resource = snapshot.find_geometry(batch.key.geometry);
            if (!resource) return nullptr;
            float radius = 0;
            for (const auto &level : geometry->second.lods) radius = std::max(radius, level.error);
            double scale = 0;
            // One level for the entire existing instance group: the largest
            // projected instance controls quality, with no camera-time uploads.
            for (const auto &record : batch.records) {
                const auto projected = render_internal::surface_lod_pixel_scale(resource->bounds,
                    plan.view_projection(), record.transform, state.viewport_width, state.viewport_height, radius);
                if (!std::isfinite(projected)) return nullptr;
                scale = std::max(scale, projected);
            }
            for (auto level = geometry->second.lods.rbegin(); level != geometry->second.lods.rend(); ++level)
                if (level->error * scale <= render_internal::surface_lod_pixel_error) return &*level;
            return nullptr;
        }();
        const auto element_count = lod ? lod->index_count : original_count;
        const bool indexed = lod || geometry->second.indexed;
        if (!element_count)
            return NKGPU_OK;
        const auto &pipeline =
            blended ? (indexed ? set.indexed_blend : set.blend)
                    : (indexed ? set.indexed : set.surface);
        MaterialUniformData material_data;
        if (material) {
            material_data.base_color = material->state->base_color;
            material_data.base_color[3] *= material->state->opacity;
            material_data.surface_params = {
                material->state->metallic, material->state->roughness,
                material->state->alpha_cutoff,
                static_cast<float>(static_cast<std::uint32_t>(material->state->alpha_mode))};
            material_data.emissive = {material->state->emissive[0], material->state->emissive[1],
                                      material->state->emissive[2], 1.0f};
        }
        const auto material_gpu = state.material_resources.find(batch.key.material);
        if (material_gpu == state.material_resources.end())
            return NKGPU_ERROR_INVALID_HANDLE;
        material_data.texture_flags[3] = material && has_material_flag(material->state->flags, MaterialFlags::DoubleSided) ? 1.0f : 0.0f;
        material_data.texture_flags[0] = material_gpu->second.has_normal_map ? 1.0f : 0.0f;
        material_data.texture_flags[1] = material_gpu->second.base_color_srgb ? 1.0f : 0.0f;
        material_data.texture_flags[2] = material_gpu->second.emissive_srgb ? 1.0f : 0.0f;
        nkgpu_result result = NKGPU_OK;
        // Applying even the same pipeline resets Sokol's required-uniform
        // tracking. Keep it bound between compatible draws, and upload pass
        // uniforms again on every actual pipeline transition (including blend).
        if (active_pipeline.id != pipeline.id) {
            if ((result = nkgpu_apply_pipeline(state.renderer, pipeline)) != NKGPU_OK ||
                (result = nkgpu_apply_uniform_data(state.renderer, 1,
                    reinterpret_cast<const std::uint8_t *>(plan.view_projection().data()), sizeof(float) * 16)) != NKGPU_OK ||
                (result = nkgpu_apply_uniform_data(state.renderer, 3,
                    reinterpret_cast<const std::uint8_t *>(&lighting_data), sizeof(lighting_data))) != NKGPU_OK ||
                (result = nkgpu_apply_uniform_data(state.renderer, 2,
                    reinterpret_cast<const std::uint8_t *>(&clip_data), sizeof(clip_data))) != NKGPU_OK)
                return result;
            active_pipeline = pipeline;
        }
        if ((result = nkgpu_apply_vertex_buffer(state.renderer, 0, geometry->second.buffer, 0)) !=
                NKGPU_OK ||
            (indexed &&
             (result = nkgpu_apply_index_buffer(state.renderer, lod ? lod->buffer : geometry->second.index_buffer,
                                                0)) != NKGPU_OK) ||
            (result = nkgpu_apply_vertex_buffer(
                 state.renderer, 1, batch.buffer,
                 static_cast<std::uint32_t>(first_instance * instance_stride))) != NKGPU_OK ||
            (result = nkgpu_apply_image(state.renderer, 0, material_gpu->second.images[0])) !=
                NKGPU_OK ||
            (result = nkgpu_apply_image(state.renderer, 1, material_gpu->second.images[1])) !=
                NKGPU_OK ||
            (result = nkgpu_apply_image(state.renderer, 2, material_gpu->second.images[2])) !=
                NKGPU_OK ||
            (result = nkgpu_apply_image(state.renderer, 3, material_gpu->second.images[3])) !=
                NKGPU_OK ||
            (result = nkgpu_apply_image(state.renderer, 4, material_gpu->second.images[4])) !=
                NKGPU_OK ||
            (result = nkgpu_apply_image(state.renderer, 5, lighting_data.ao_params[1] > 0.0f
                ? state.surface_distances : material_gpu->second.images[3])) != NKGPU_OK ||
            (result = nkgpu_apply_sampler(state.renderer, 1, state.ao_sampler)) != NKGPU_OK ||
            (result = nkgpu_apply_sampler(state.renderer, 0, material_gpu->second.sampler)) !=
                NKGPU_OK ||
            (result = nkgpu_apply_uniform_data(
                 state.renderer, 0, reinterpret_cast<const std::uint8_t *>(&material_data),
                 sizeof(material_data))) != NKGPU_OK ||
            (result = nkgpu_draw(state.renderer, 0, element_count,
                                 static_cast<std::uint32_t>(instance_count))) != NKGPU_OK)
            return result;
        if (state.capture_profiler) state.capture_profiler->triangles(element_count, instance_count);
        if (lod && state.capture_profiler) state.capture_profiler->surfaceLod(original_count, element_count, instance_count);
        ++stats.draw_calls;
        return NKGPU_OK;
    };

    struct BlendedInstance {
        std::size_t batch;
        std::size_t instance;
        float depth;
    };
    std::vector<BlendedInstance> blended;
    const auto &view_projection = plan.view_projection();
    const auto transforms = plan.transforms();
    for (std::size_t index = 0; index < state.batches.size(); ++index) {
        const auto &batch = state.batches[index];
        const auto *material = snapshot.find_material(batch.key.material);
        if (!material || !material_is_blended(*material->state)) {
            const auto result = draw(batch, 0, batch.instances.size(), false);
            if (result != NKGPU_OK)
                return result;
            continue;
        }
        if (material_is_invisible(*material->state))
            continue;
        for (std::size_t instance = 0; instance < batch.instances.size(); ++instance) {
            const auto item_index = plan.item_index(batch.instances[instance]);
            if (item_index == static_cast<std::size_t>(-1) ||
                plan.items()[item_index].transformIndex >= transforms.size())
                continue;
            const auto &matrix = transforms[plan.items()[item_index].transformIndex].transform.matrix;
            // Clip-space depth of the instance origin; larger is farther.
            const auto x = matrix[12], y = matrix[13], z = matrix[14];
            const auto clip_z = view_projection[2] * x + view_projection[6] * y +
                                view_projection[10] * z + view_projection[14];
            const auto clip_w = view_projection[3] * x + view_projection[7] * y +
                                view_projection[11] * z + view_projection[15];
            blended.push_back({index, instance, clip_w != 0.0f ? clip_z / clip_w : clip_z});
        }
    }
    if(auto result=draw_caps(state,plan,snapshot,lighting_data,samples,false,false,stats);result!=NKGPU_OK)return result;
    active_pipeline = {}; // Caps may have changed the bound pipeline and uniform state.
    std::stable_sort(blended.begin(), blended.end(),
                     [](const BlendedInstance &left, const BlendedInstance &right) {
                         return left.depth > right.depth;
                     });
    for (const auto &entry : blended) {
        const auto result = draw(state.batches[entry.batch], entry.instance, 1, true);
        if (result != NKGPU_OK)
            return result;
    }
    return NKGPU_OK;
}

template <class StateT>
bool ensure_pick_pipeline(StateT &state, GpuExecutionStats &stats, int cap_mode = 0) {
    auto &pipeline = cap_mode ? state.pick_caps[cap_mode-1] : state.pick_pipeline;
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
                                       &pipeline_builder)) != NKGPU_OK)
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

#include "section_caps.hpp"
#include "section_contour_gpu.hpp"

template <class StateT>
bool ensure_pick_targets(StateT &state, std::uint32_t width, std::uint32_t height,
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
template <class StateT>
bool ensure_capture_targets(StateT &state, std::uint32_t width, std::uint32_t height,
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
template <class StateT>
std::uint32_t supported_samples(StateT &state, std::uint32_t requested) {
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
template <class StateT>
std::uint32_t resolve_samples(StateT &state) {
    if (state.samples_resolved)
        return state.effective_samples;
    state.effective_samples = supported_samples(state, state.requested_samples);
    state.samples_resolved = state.renderer.id != 0;
    return state.effective_samples;
}

/* Drops the multisampled pipelines when they were built for another sample count. */
template <class StateT>
void sync_msaa_pipelines(StateT &state, std::uint32_t samples) {
    if (samples <= 1 || state.msaa_pipeline_samples == samples)
        return;
    state.destroy_pass_pipelines(state.pipelines[1]);
    state.msaa_pipeline_samples = samples;
}

template <class StateT>
bool ensure_postprocess_target(StateT &state, std::uint32_t width, std::uint32_t height,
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

template <class StateT>
void destroy_postprocess_pipeline_resources(StateT &state) noexcept {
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

template <class StateT>
bool ensure_postprocess_pipeline(StateT &state, GpuExecutionStats &stats) {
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
constexpr float line_density_limit = 0.3f;

template <class StateT>
bool ensure_line_layer(StateT &state, std::uint32_t width, std::uint32_t height, GpuExecutionStats &stats) {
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
    return ensure_stroke_pipeline(state, stats, line_layer_samples);
}

template <class StateT>
bool ensure_workplane_pipeline(StateT &state, GpuExecutionStats &stats, std::uint32_t samples) {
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

template <class StateT>
bool create_instance_buffer(StateT &state, const DesiredBatch &desired,
                            typename StateT::BatchGpu &target, GpuExecutionStats &stats) {
    std::vector<InstanceData> data;
    data.reserve(desired.transforms.size());
    for (std::size_t index = 0; index < desired.transforms.size(); ++index)
        data.push_back({desired.transforms[index], encode_pick_id(desired.pick_ids[index]),
                        desired.highlight_tints[index]});
    const auto byte_size = data.size() * sizeof(InstanceData);
    if (byte_size > std::numeric_limits<std::uint32_t>::max())
        return set_failure(state, stats, NKGPU_ERROR_INVALID_ARGUMENT);
    nkgpu_buffer_desc descriptor{};
    descriptor.struct_size = sizeof(descriptor);
    descriptor.size = static_cast<std::uint32_t>(byte_size);
    descriptor.usage = NKGPU_BUFFER_VERTEX;
    descriptor.data = reinterpret_cast<const std::uint8_t *>(data.data());
    descriptor.data_size = descriptor.size;
    descriptor.dynamic_update = 1;
    const auto result = nkgpu_buffer_create_desc(state.renderer, &descriptor, &target.buffer);
    if (result != NKGPU_OK)
        return set_failure(state, stats, result);
    target.records = std::move(data);
    target.key = desired.key;
    target.instances = desired.instances;
    target.transform_revisions = desired.transform_revisions;
    target.pick_ids = desired.pick_ids;
    ++stats.instance_buffers_created;
    return true;
}

template <class StateT>
bool ensure_geometry(StateT &state, const GeometryResource &resource, GpuExecutionStats &stats) {
    const bool profile_sample = state.capture_profiler && state.capture_profiler->active();
    const auto packing_started = profile_sample ? std::chrono::steady_clock::now()
                                               : std::chrono::steady_clock::time_point{};
    const auto vertex_count = resource.payload->vertices.size();
    const auto index_count = resource.payload->indices.size();
    if (!valid_geometry_payload(resource))
        return set_failure(state, stats, NKGPU_ERROR_INVALID_ARGUMENT);
    auto &packed_vertices = state.geometry_vertices;
    if (!pack_geometry_vertices(resource, packed_vertices))
        return set_failure(state, stats, NKGPU_ERROR_INVALID_ARGUMENT);

    if (profile_sample)
        state.capture_profiler->packingElapsed(std::chrono::steady_clock::now() - packing_started);

    auto [found, inserted] = state.geometry_resources.try_emplace(resource.id);
    auto &cached = found->second;
    const auto byte_size = packed_vertices.size() * sizeof(SceneVertex);
    const auto index_byte_size = index_count * sizeof(std::uint32_t);
    const auto pick_vertex_count = index_count ? index_count : vertex_count;
    if (pick_vertex_count > std::numeric_limits<std::uint32_t>::max() / sizeof(PickVertex) ||
        pick_vertex_count / 3 > 0x00ffffffu)
        return set_failure(state, stats, NKGPU_ERROR_INVALID_ARGUMENT);
    if (resource.payload->stroke_segments.size() >
        std::numeric_limits<std::uint32_t>::max() / (stroke_corners.size() * sizeof(StrokeVertex)))
        return set_failure(state, stats, NKGPU_ERROR_INVALID_ARGUMENT);
    const bool revision_changed = inserted || cached.revision != resource.revision;
    if (!revision_changed)
        return true;
    for (const auto &lod : cached.lods) (void)nkgpu_buffer_destroy(state.renderer, lod.buffer);
    cached.lods.clear();
    std::vector<StrokeVertex> stroke_vertices;
    stroke_vertices.reserve(resource.payload->stroke_segments.size() * stroke_corners.size());
    for (const auto &segment : resource.payload->stroke_segments)
        for (const auto &corner : stroke_corners)
            stroke_vertices.push_back({segment.start, segment.end, corner, segment.step,
                                       {segment.faces[0] < 0 ? -1.0f : static_cast<float>(face_key(std::uint32_t(segment.faces[0]))),
                                        segment.faces[1] < 0 ? -1.0f : static_cast<float>(face_key(std::uint32_t(segment.faces[1])))}});
    const auto stroke_byte_size = stroke_vertices.size() * sizeof(StrokeVertex);

    if (cached.buffer.id) {
        if (cached.byte_size == byte_size && byte_size != 0) {
            const auto result =
                nkgpu_buffer_update(state.renderer, cached.buffer, 0,
                                    reinterpret_cast<const std::uint8_t *>(packed_vertices.data()),
                                    static_cast<std::uint32_t>(byte_size));
            if (result != NKGPU_OK)
                return set_failure(state, stats, result);
        } else {
            (void)nkgpu_buffer_destroy(state.renderer, cached.buffer);
            cached.buffer = {};
            cached.byte_size = 0;
            cached.vertex_count = 0;
        }
    }
    if (byte_size != 0 && !cached.buffer.id) {
        nkgpu_buffer_desc descriptor{};
        descriptor.struct_size = sizeof(descriptor);
        descriptor.size = static_cast<std::uint32_t>(byte_size);
        descriptor.usage = NKGPU_BUFFER_VERTEX;
        descriptor.data = reinterpret_cast<const std::uint8_t *>(packed_vertices.data());
        descriptor.data_size = descriptor.size;
        descriptor.dynamic_update = 1;
        const auto result = nkgpu_buffer_create_desc(state.renderer, &descriptor, &cached.buffer);
        if (result != NKGPU_OK)
            return set_failure(state, stats, result);
    }

    // Retain immutable source data rather than copying a second index array.
    const bool indices_changed = !cached.index_payload ||
                                 cached.index_payload->indices != resource.payload->indices;
    if (indices_changed && cached.index_buffer.id) {
        if (cached.index_byte_size == index_byte_size && index_byte_size != 0) {
            const auto result = nkgpu_buffer_update(
                state.renderer, cached.index_buffer, 0,
                reinterpret_cast<const std::uint8_t *>(resource.payload->indices.data()),
                static_cast<std::uint32_t>(index_byte_size));
            if (result != NKGPU_OK)
                return set_failure(state, stats, result);
        } else {
            (void)nkgpu_buffer_destroy(state.renderer, cached.index_buffer);
            cached.index_buffer = {};
            cached.index_byte_size = 0;
            cached.index_count = 0;
        }
    }
    if (index_byte_size != 0 && !cached.index_buffer.id) {
        nkgpu_buffer_desc descriptor{};
        descriptor.struct_size = sizeof(descriptor);
        descriptor.size = static_cast<std::uint32_t>(index_byte_size);
        descriptor.usage = NKGPU_BUFFER_INDEX;
        descriptor.data = reinterpret_cast<const std::uint8_t *>(resource.payload->indices.data());
        descriptor.data_size = descriptor.size;
        descriptor.dynamic_update = 1;
        const auto result =
            nkgpu_buffer_create_desc(state.renderer, &descriptor, &cached.index_buffer);
        if (result != NKGPU_OK)
            return set_failure(state, stats, result);
    }
    if (cached.stroke_buffer.id) {
        if (cached.stroke_vertex_count * sizeof(StrokeVertex) == stroke_byte_size &&
            stroke_byte_size != 0) {
            const auto result = nkgpu_buffer_update(
                state.renderer, cached.stroke_buffer, 0,
                reinterpret_cast<const std::uint8_t *>(stroke_vertices.data()),
                static_cast<std::uint32_t>(stroke_byte_size));
            if (result != NKGPU_OK)
                return set_failure(state, stats, result);
        } else {
            (void)nkgpu_buffer_destroy(state.renderer, cached.stroke_buffer);
            cached.stroke_buffer = {};
            cached.stroke_vertex_count = 0;
        }
    }
    if (stroke_byte_size != 0 && !cached.stroke_buffer.id) {
        nkgpu_buffer_desc descriptor{};
        descriptor.struct_size = sizeof(descriptor);
        descriptor.size = static_cast<std::uint32_t>(stroke_byte_size);
        descriptor.usage = NKGPU_BUFFER_VERTEX;
        descriptor.data = reinterpret_cast<const std::uint8_t *>(stroke_vertices.data());
        descriptor.data_size = descriptor.size;
        descriptor.dynamic_update = 1;
        const auto result = nkgpu_buffer_create_desc(state.renderer, &descriptor,
                                                     &cached.stroke_buffer);
        if (result != NKGPU_OK)
            return set_failure(state, stats, result);
    }
    if (resource.payload->stroke_segments.empty() && !packed_vertices.empty() &&
        std::all_of(packed_vertices.begin(), packed_vertices.end(), [&](const auto &v) {
            return v.color == packed_vertices.front().color;
        })) {
        const auto levels = render_internal::build_surface_lods(packed_vertices.front().position.data(),
            packed_vertices.front().normal.data(), packed_vertices.size(), sizeof(SceneVertex), resource.payload->indices);
        for (const auto &level : levels) {
            nkgpu_buffer_desc descriptor{};
            descriptor.struct_size = sizeof(descriptor);
            descriptor.usage = NKGPU_BUFFER_INDEX;
            descriptor.size = static_cast<std::uint32_t>(level.indices.size() * sizeof(std::uint32_t));
            descriptor.data = reinterpret_cast<const std::uint8_t *>(level.indices.data());
            descriptor.data_size = descriptor.size;
            nkgpu_buffer buffer{};
            const auto result = nkgpu_buffer_create_desc(state.renderer, &descriptor, &buffer);
            if (result != NKGPU_OK) return set_failure(state, stats, result);
            cached.lods.push_back({buffer, static_cast<std::uint32_t>(level.indices.size()), level.error});
        }
    }
    cached.index_payload = resource.payload;
    cached.revision = resource.revision;
    cached.byte_size = static_cast<std::uint32_t>(byte_size);
    cached.index_byte_size = static_cast<std::uint32_t>(index_byte_size);
    cached.vertex_count = static_cast<std::uint32_t>(vertex_count);
    cached.index_count = static_cast<std::uint32_t>(index_count);
    cached.stroke_vertex_count = static_cast<std::uint32_t>(stroke_vertices.size());
    cached.indexed = !resource.payload->indices.empty();
    if (inserted)
        ++stats.geometry_resources_created;
    else if (revision_changed)
        ++stats.geometry_resources_updated;
    return true;
}

// Picking data is expanded per triangle and is only needed for a pick/depth pass.
// Keep the last buffer until that pass, then refresh it from the current snapshot.
template <class StateT>
bool ensure_pick_geometry(StateT &state, const GeometryResource &resource,
                          GpuExecutionStats &stats) {
    auto &cached = state.geometry_resources.at(resource.id);
    if (cached.pick_revision == resource.revision) return true;
    const auto index_count = resource.payload->indices.size();
    const auto pick_vertex_count = index_count ? index_count : resource.payload->vertices.size();
    std::vector<SceneVertex> packed_vertices;
    if (!pack_geometry_vertices(resource, packed_vertices))
        return set_failure(state, stats, NKGPU_ERROR_INVALID_ARGUMENT);
    std::vector<float> triangle_subelements(pick_vertex_count / 3, 0.0f);
    for (const auto &range : resource.subelements->ranges)
        for (std::size_t t = range.first_primitive;
             t < std::size_t(range.first_primitive) + range.primitive_count && t < triangle_subelements.size(); ++t)
            triangle_subelements[t] = static_cast<float>(face_key(range.subelement));
    std::vector<PickVertex> pick_vertices;
    pick_vertices.reserve(pick_vertex_count);
    for (std::size_t index = 0; index < pick_vertex_count; ++index) {
        const auto source = index_count ? resource.payload->indices[index] : index;
        pick_vertices.push_back({packed_vertices[source].position,
                                 static_cast<float>(index / 3 + 1),
                                 index / 3 < triangle_subelements.size() ? triangle_subelements[index / 3] : 0.0f});
    }
    const auto pick_byte_size = pick_vertices.size() * sizeof(PickVertex);
    if (cached.pick_buffer.id) {
        if (cached.pick_vertex_count * sizeof(PickVertex) == pick_byte_size &&
            pick_byte_size != 0) {
            const auto result = nkgpu_buffer_update(
                state.renderer, cached.pick_buffer, 0,
                reinterpret_cast<const std::uint8_t *>(pick_vertices.data()),
                static_cast<std::uint32_t>(pick_byte_size));
            if (result != NKGPU_OK)
                return set_failure(state, stats, result);
        } else {
            (void)nkgpu_buffer_destroy(state.renderer, cached.pick_buffer);
            cached.pick_buffer = {};
            cached.pick_vertex_count = 0;
        }
    }
    if (pick_byte_size != 0 && !cached.pick_buffer.id) {
        nkgpu_buffer_desc descriptor{};
        descriptor.struct_size = sizeof(descriptor);
        descriptor.size = static_cast<std::uint32_t>(pick_byte_size);
        descriptor.usage = NKGPU_BUFFER_VERTEX;
        descriptor.data = reinterpret_cast<const std::uint8_t *>(pick_vertices.data());
        descriptor.data_size = descriptor.size;
        descriptor.dynamic_update = 1;
        const auto result = nkgpu_buffer_create_desc(state.renderer, &descriptor,
                                                     &cached.pick_buffer);
        if (result != NKGPU_OK)
            return set_failure(state, stats, result);
    }
    cached.pick_vertex_count = static_cast<std::uint32_t>(pick_vertex_count);
    cached.pick_revision = resource.revision;
    return true;
}

nkgpu_image_format gpu_image_format(ImageFormat format) noexcept {
    switch (format) {
    case ImageFormat::R8:
        return NKGPU_IMAGEFORMAT_R8;
    case ImageFormat::RGBA8:
        return NKGPU_IMAGEFORMAT_RGBA8;
    case ImageFormat::RGBA16F:
        return NKGPU_IMAGEFORMAT_RGBA16F;
    case ImageFormat::R32F:
        return NKGPU_IMAGEFORMAT_R32F;
    }
    return 0;
}

nkgpu_filter gpu_filter(SamplerFilter filter) noexcept {
    return filter == SamplerFilter::Nearest ? NKGPU_FILTER_NEAREST : NKGPU_FILTER_LINEAR;
}

nkgpu_wrap gpu_wrap(SamplerWrap wrap) noexcept {
    return wrap == SamplerWrap::ClampToEdge ? NKGPU_WRAP_CLAMP_TO_EDGE : NKGPU_WRAP_REPEAT;
}

template <class StateT>
bool ensure_default_material_resources(StateT &state, GpuExecutionStats &stats) {
    if (!state.default_image.id) {
        constexpr std::uint8_t white[] = {255, 255, 255, 255};
        nkgpu_image_desc image{};
        image.struct_size = sizeof(image);
        image.width = 1;
        image.height = 1;
        image.format = NKGPU_IMAGEFORMAT_RGBA8;
        image.usage = NKGPU_IMAGE_SAMPLED;
        image.mip_count = 1;
        image.sample_count = 1;
        image.layer_count = 1;
        image.data = white;
        image.data_size = sizeof(white);
        image.type = NKGPU_IMAGETYPE_2D;
        auto result = nkgpu_image_create_desc(state.renderer, &image, &state.default_image);
        if (result != NKGPU_OK)
            return set_failure(state, stats, result);
    }
    if (!state.default_sampler.id) {
        const auto result =
            nkgpu_sampler_create(state.renderer, NKGPU_FILTER_LINEAR, NKGPU_FILTER_LINEAR,
                                 NKGPU_WRAP_REPEAT, NKGPU_WRAP_REPEAT, &state.default_sampler);
        if (result != NKGPU_OK)
            return set_failure(state, stats, result);
    }
    return true;
}

template <class StateT>
bool ensure_material(StateT &state, const SceneSnapshot &snapshot, const MaterialResource &resource,
                     GpuExecutionStats &stats) {
    if (!ensure_default_material_resources(state, stats))
        return false;

    const std::array<TextureId, 5> texture_ids = {
        resource.state->base_color_texture, resource.state->metallic_roughness_texture,
        resource.state->normal_texture, resource.state->occlusion_texture,
        resource.state->emissive_texture};
    std::array<const ImageResource *, 5> images{};
    std::array<std::uint64_t, 5> image_revisions{};
    for (std::size_t slot = 0; slot < texture_ids.size(); ++slot) {
        if (const auto *texture = snapshot.find_texture(texture_ids[slot])) {
            const auto *image = snapshot.find_image(texture->image);
            if (image && gpu_image_format(image->format) != 0) {
                images[slot] = image;
                image_revisions[slot] = image->revision ^ (texture->revision << 1);
            }
        }
    }
    const auto *sampler = resource.state->sampler.valid()
                              ? snapshot.find_sampler(resource.state->sampler)
                              : nullptr;
    const auto sampler_revision = sampler ? sampler->revision : 0;
    auto [found, inserted] = state.material_resources.try_emplace(resource.id);
    auto &cached = found->second;
    if (!inserted && cached.material_revision == resource.revision &&
        cached.image_revisions == image_revisions && cached.sampler_revision == sampler_revision)
        return true;

    for (std::size_t slot = 0; slot < cached.images.size(); ++slot)
        if (cached.owns_images[slot] && cached.images[slot].id)
            (void)nkgpu_image_destroy(state.renderer, cached.images[slot]);
    if (cached.owns_sampler && cached.sampler.id)
        (void)nkgpu_sampler_destroy(state.renderer, cached.sampler);
    cached = {};
    cached.material_revision = resource.revision;
    cached.image_revisions = image_revisions;
    cached.sampler_revision = sampler_revision;
    cached.has_normal_map = images[2] != nullptr;
    cached.base_color_srgb = images[0] && images[0]->format == ImageFormat::RGBA8;
    cached.emissive_srgb = images[4] && images[4]->format == ImageFormat::RGBA8;

    for (std::size_t slot = 0; slot < images.size(); ++slot) {
        const auto *image = images[slot];
        if (!image) {
            cached.images[slot] = state.default_image;
            continue;
        }
        nkgpu_image_desc descriptor{};
        descriptor.struct_size = sizeof(descriptor);
        descriptor.width = image->width;
        descriptor.height = image->height;
        descriptor.format = gpu_image_format(image->format);
        descriptor.usage = NKGPU_IMAGE_SAMPLED;
        descriptor.mip_count = image->mip_count ? image->mip_count : 1;
        descriptor.sample_count = 1;
        descriptor.layer_count = 1;
        descriptor.data = reinterpret_cast<const std::uint8_t *>(image->data.data());
        descriptor.data_size = static_cast<std::uint32_t>(image->data.size());
        descriptor.type = NKGPU_IMAGETYPE_2D;
        const auto result = nkgpu_image_create_desc(state.renderer, &descriptor,
                                                     &cached.images[slot]);
        if (result != NKGPU_OK)
            return set_failure(state, stats, result);
        cached.owns_images[slot] = true;
    }

    if (sampler) {
        const auto result = nkgpu_sampler_create(
            state.renderer, gpu_filter(sampler->min_filter), gpu_filter(sampler->mag_filter),
            gpu_wrap(sampler->wrap_u), gpu_wrap(sampler->wrap_v), &cached.sampler);
        if (result != NKGPU_OK)
            return set_failure(state, stats, result);
        cached.owns_sampler = true;
    } else {
        cached.sampler = state.default_sampler;
    }
    return true;
}

template <class StateT> void rebuild_batch_index(StateT &state) {
    state.batch_by_key.clear();
    state.free_batches.clear();
    state.batch_instances.clear();
    for (std::size_t batch_index = 0; batch_index < state.batches.size(); ++batch_index) {
        const auto &batch = state.batches[batch_index];
        if (!batch.key.geometry.valid() || batch.instances.empty()) {
            state.free_batches.push_back(batch_index);
            continue;
        }
        state.batch_by_key.emplace(batch.key, batch_index);
        for (std::size_t instance = 0; instance < batch.instances.size(); ++instance)
            state.batch_instances[batch.instances[instance]] = {batch_index, instance};
    }
}

template <class StateT> void rebuild_commands(StateT &state, const RenderPlan &plan) {
    state.commands.clear();
    state.command_by_node.clear();
    state.commands.reserve(plan.items().size());
    for (const auto &item : plan.items()) {
        if (has_render_flag(item.flags, RenderFlags::Hidden) ||
            has_render_flag(item.flags, RenderFlags::Culled))
            continue;
        state.command_by_node.emplace(item.node, state.commands.size());
        state.commands.push_back(
            {item.node, item.geometry, item.material, item.transformIndex});
    }
}

template <class StateT> void remove_command(StateT &state, std::size_t command_index) {
    const auto last = state.commands.size() - 1;
    const auto removed = state.commands[command_index].node;
    if (command_index != last) {
        state.commands[command_index] = state.commands[last];
        state.command_by_node[state.commands[command_index].node] = command_index;
    }
    state.commands.pop_back();
    state.command_by_node.erase(removed);
}

template <class StateT>
void patch_commands(StateT &state, const RenderPlan &plan,
                    std::span<const NodeId> affected_nodes, GpuExecutionStats &stats) {
    std::unordered_set<NodeId> seen;
    seen.reserve(affected_nodes.size());
    for (const auto node : affected_nodes) {
        if (!seen.insert(node).second)
            continue;
        const auto item_index = plan.item_index(node);
        const auto *item =
            item_index == static_cast<std::size_t>(-1) ? nullptr : &plan.items()[item_index];
        const bool desired = item && !has_render_flag(item->flags, RenderFlags::Hidden) &&
                             !has_render_flag(item->flags, RenderFlags::Culled);
        const auto found = state.command_by_node.find(node);
        if (!desired) {
            if (found != state.command_by_node.end()) {
                remove_command(state, found->second);
                ++stats.commands_patched;
            }
            continue;
        }
        const GpuCommand command{item->node, item->geometry, item->material,
                                 item->transformIndex};
        if (found == state.command_by_node.end()) {
            state.command_by_node.emplace(node, state.commands.size());
            state.commands.push_back(command);
        } else {
            state.commands[found->second] = command;
        }
        ++stats.commands_patched;
    }
}

template <class StateT> void remove_batch(StateT &state, std::size_t batch_index) noexcept {
    if (batch_index >= state.batches.size())
        return;
    auto &batch = state.batches[batch_index];
    if (!batch.key.geometry.valid())
        return;
    for (const auto node : batch.instances) {
        const auto found = state.batch_instances.find(node);
        if (found != state.batch_instances.end() && found->second.batch == batch_index)
            state.batch_instances.erase(found);
    }
    if (state.renderer.id && batch.buffer.id)
        (void)nkgpu_buffer_destroy(state.renderer, batch.buffer);
    state.batch_by_key.erase(batch.key);
    batch = {};
    state.free_batches.push_back(batch_index);
}

template <class StateT>
bool install_batch(StateT &state, const DesiredBatch &desired, GpuExecutionStats &stats) {
    typename StateT::BatchGpu target;
    if (!create_instance_buffer(state, desired, target, stats))
        return false;
    std::size_t batch_index = 0;
    if (state.free_batches.empty()) {
        batch_index = state.batches.size();
        state.batches.push_back(std::move(target));
    } else {
        batch_index = state.free_batches.back();
        state.free_batches.pop_back();
        state.batches[batch_index] = std::move(target);
    }
    state.batch_by_key[desired.key] = batch_index;
    const auto &batch = state.batches[batch_index];
    for (std::size_t instance = 0; instance < batch.instances.size(); ++instance)
        state.batch_instances[batch.instances[instance]] = {batch_index, instance};
    return true;
}

template <class StateT>
bool update_batch(StateT &state, const DesiredBatch &desired, std::size_t batch_index,
                  GpuExecutionStats &stats) {
    stats.batch_instances_inspected += desired.instances.size();
    auto &have = state.batches[batch_index];
    if (have.instances != desired.instances || have.pick_ids != desired.pick_ids) {
        remove_batch(state, batch_index);
        return install_batch(state, desired, stats);
    }
    std::size_t first = have.records.size(), last = 0, changed = 0;
    for (std::size_t instance = 0; instance < desired.transform_revisions.size(); ++instance) {
        if (desired.transform_revisions[instance] == have.transform_revisions[instance] &&
            desired.highlight_tints[instance] == have.records[instance].highlight_tint)
            continue;
        have.records[instance] = {desired.transforms[instance],
                                  encode_pick_id(desired.pick_ids[instance]),
                                  desired.highlight_tints[instance]};
        first = std::min(first, instance);
        last = instance;
        ++changed;
    }
    if (changed) {
        const auto result = nkgpu_buffer_update(
            state.renderer, have.buffer, static_cast<std::uint32_t>(first * instance_stride),
            reinterpret_cast<const std::uint8_t *>(have.records.data() + first),
            static_cast<std::uint32_t>((last - first + 1) * instance_stride));
        if (result != NKGPU_OK)
            return set_failure(state, stats, result);
        have.transform_revisions = desired.transform_revisions;
        stats.instance_records_updated += changed;
        ++stats.instance_buffer_updates;
    }
    return true;
}

template <class StateT>
bool synchronize_batches(StateT &state, const RenderPlan &plan, GpuExecutionStats &stats,
                         std::span<const NodeId> affected_nodes = {}) {
    if (affected_nodes.empty()) {
        const auto desired = desired_batches(plan, state.batch_materials);
        bool same_layout = desired.size() == state.batch_by_key.size();
        if (same_layout) {
            for (const auto &batch : desired) {
                const auto found = state.batch_by_key.find(batch.key);
                if (found == state.batch_by_key.end()) {
                    same_layout = false;
                    break;
                }
                const auto &current = state.batches[found->second];
                if (current.instances != batch.instances || current.pick_ids != batch.pick_ids) {
                    same_layout = false;
                    break;
                }
            }
        }
        if (!same_layout) {
            destroy_batch_buffers(state);
            state.batches.reserve(desired.size());
            for (const auto &batch : desired)
                if (!install_batch(state, batch, stats))
                    return false;
            rebuild_batch_index(state);
            return true;
        }
        for (const auto &batch : desired) {
            const auto batch_index = state.batch_by_key.at(batch.key);
            if (!update_batch(state, batch, batch_index, stats))
                return false;
        }
        return true;
    }

    std::unordered_set<BatchKey, BatchKeyHash> affected_batches;
    affected_batches.reserve(affected_nodes.size() * 2);
    for (const auto node : affected_nodes) {
        const auto old_instance = state.batch_instances.find(node);
        if (old_instance != state.batch_instances.end() &&
            old_instance->second.batch < state.batches.size())
            affected_batches.insert(state.batches[old_instance->second.batch].key);

        const auto batch_index = plan.batch_index(node);
        if (batch_index != static_cast<std::size_t>(-1)) {
            const auto &batch = plan.batches()[batch_index];
            affected_batches.insert({batch.geometry, state.batch_materials.canonical(batch.material)});
        }
    }

    for (const auto key : affected_batches) {
        ++stats.batches_inspected;
        const auto old = state.batch_by_key.find(key);
        const auto desired = desired_batch(plan, key, state.batch_materials);
        if (desired.instances.empty()) {
            if (old != state.batch_by_key.end())
                remove_batch(state, old->second);
            continue;
        }
        if (old == state.batch_by_key.end()) {
            stats.batch_instances_inspected += desired.instances.size();
            if (!install_batch(state, desired, stats))
                return false;
        } else if (!update_batch(state, desired, old->second, stats)) {
            return false;
        }
    }
    return true;
}

template <class StateT>
bool prepare_geometry_resource(StateT &state, const GeometryResource &resource,
                               GpuExecutionStats &stats) {
    // Snapshot resources are immutable within a revision. Reconciliation may
    // visit every mesh, but unchanged meshes need neither validation nor
    // repacking of their surface, picking and stroke buffers.
    const auto found = state.geometry_resources.find(resource.id);
    if (found != state.geometry_resources.end() && found->second.revision == resource.revision)
        return true;
    if (state.renderer.id) {
        const bool profile_sample = state.capture_profiler && state.capture_profiler->active();
        const auto started = profile_sample ? std::chrono::steady_clock::now()
                                            : std::chrono::steady_clock::time_point{};
        const auto result = ensure_geometry(state, resource, stats);
        if (profile_sample)
            state.capture_profiler->geometryElapsed(std::chrono::steady_clock::now() - started);
        return result;
    }
    if (!valid_geometry_payload(resource))
        return set_failure(state, stats, NKGPU_ERROR_INVALID_ARGUMENT);

    if (found == state.geometry_resources.end()) {
        typename StateT::GeometryGpu cached;
        cached.revision = resource.revision;
        state.geometry_resources.emplace(resource.id, cached);
        ++stats.geometry_resources_created;
    } else if (found->second.revision != resource.revision) {
        found->second.revision = resource.revision;
        ++stats.geometry_resources_updated;
    }
    return true;
}

template <class StateT> void remove_geometry_resource(StateT &state, GeometryId id) noexcept {
    const auto found = state.geometry_resources.find(id);
    if (found == state.geometry_resources.end())
        return;
    if (state.renderer.id && found->second.buffer.id)
        (void)nkgpu_buffer_destroy(state.renderer, found->second.buffer);
    if (state.renderer.id && found->second.index_buffer.id)
        (void)nkgpu_buffer_destroy(state.renderer, found->second.index_buffer);
    if (state.renderer.id && found->second.pick_buffer.id)
        (void)nkgpu_buffer_destroy(state.renderer, found->second.pick_buffer);
    if (state.renderer.id && found->second.stroke_buffer.id)
        (void)nkgpu_buffer_destroy(state.renderer, found->second.stroke_buffer);
    if (state.renderer.id) for (const auto &lod : found->second.lods)
        (void)nkgpu_buffer_destroy(state.renderer, lod.buffer);
    state.geometry_resources.erase(found);
}

template <class StateT>
bool prepare_changed_resources(StateT &state, const SceneSnapshot &snapshot,
                               std::span<const GeometryId> geometries,
                               std::span<const MaterialId> materials, GpuExecutionStats &stats) {
    std::unordered_set<GeometryId> seen_geometries;
    seen_geometries.reserve(geometries.size());
    for (const auto id : geometries) {
        if (!seen_geometries.insert(id).second)
            continue;
        const auto *resource = snapshot.find_geometry(id);
        if (!resource) {
            remove_geometry_resource(state, id);
            continue;
        }
        if (!prepare_geometry_resource(state, *resource, stats))
            return false;
    }

    std::unordered_set<MaterialId> seen_materials;
    seen_materials.reserve(materials.size());
    for (const auto id : materials) {
        if (!seen_materials.insert(id).second)
            continue;
        const auto *resource = snapshot.find_material(id);
        const auto found = state.material_revisions.find(id);
        if (!resource) {
            if (found != state.material_revisions.end())
                state.material_revisions.erase(found);
            continue;
        }
        if (found == state.material_revisions.end()) {
            state.material_revisions.emplace(id, resource->revision);
            ++stats.material_resources_created;
        } else if (found->second != resource->revision) {
            found->second = resource->revision;
            ++stats.material_resources_updated;
        }
        if (state.renderer.id && !ensure_material(state, snapshot, *resource, stats))
            return false;
    }
    return true;
}

template <class StateT>
bool patch_instance_records(StateT &state, const RenderPlan &plan,
                            std::span<const NodeId> nodes, GpuExecutionStats &stats) {
    if (!state.renderer.id)
        return true;
    auto &updates = state.instance_updates;
    updates.clear();
    updates.reserve(nodes.size());
    std::unordered_set<NodeId> seen;
    seen.reserve(nodes.size());
    for (const auto node : nodes) {
        if (!seen.insert(node).second)
            continue;
        const auto item_index = plan.item_index(node);
        if (item_index == static_cast<std::size_t>(-1))
            continue;
        const auto &item = plan.items()[item_index];
        if (has_render_flag(item.flags, RenderFlags::Hidden) ||
            has_render_flag(item.flags, RenderFlags::Culled))
            continue;
        const auto found = state.batch_instances.find(node);
        if (found == state.batch_instances.end() || found->second.batch >= state.batches.size())
            return false;
        if (item.transformIndex >= plan.transforms().size())
            return false;
        auto &batch = state.batches[found->second.batch];
        const auto instance = found->second.instance;
        if (instance >= batch.transform_revisions.size() || instance >= batch.instances.size())
            return false;
        const auto &transform = plan.transforms()[item.transformIndex];
        if (transform.revision == batch.transform_revisions[instance] &&
            item.highlight_tint == batch.records[instance].highlight_tint)
            continue;
        batch.records[instance] = {transform.transform.matrix, encode_pick_id(item.pickId), item.highlight_tint};
        updates.push_back({found->second.batch, instance, transform.revision});
    }
    std::sort(updates.begin(), updates.end(), [](const auto &a, const auto &b) {
        return a.batch < b.batch || (a.batch == b.batch && a.instance < b.instance);
    });
    for (std::size_t begin = 0; begin < updates.size();) {
        std::size_t end = begin + 1;
        while (end < updates.size() && updates[end].batch == updates[begin].batch)
            ++end;
        auto &batch = state.batches[updates[begin].batch];
        const auto first = updates[begin].instance;
        const auto last = updates[end - 1].instance;
        // Include unchanged records between dirty instances: NativeKit updates a persistent
        // buffer once per frame, so separate partial writes would recreate the GPU buffer.
        const auto result = nkgpu_buffer_update(
            state.renderer, batch.buffer, static_cast<std::uint32_t>(first * instance_stride),
            reinterpret_cast<const std::uint8_t *>(batch.records.data() + first),
            static_cast<std::uint32_t>((last - first + 1) * instance_stride));
        if (result != NKGPU_OK)
            return set_failure(state, stats, result);
        for (auto at = begin; at < end; ++at)
            batch.transform_revisions[updates[at].instance] = updates[at].revision;
        stats.instance_records_updated += end - begin;
        ++stats.instance_buffer_updates;
        begin = end;
    }
    return true;
}

template <class StateT>
bool prepare_resources(StateT &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                       GpuExecutionStats &stats) {
    for (const auto &resource : snapshot.geometries()) {
        if (!prepare_geometry_resource(state, resource, stats))
            return false;
    }
    for (const auto &resource : snapshot.materials()) {
        const auto found = state.material_revisions.find(resource.id);
        if (found == state.material_revisions.end()) {
            state.material_revisions.emplace(resource.id, resource.revision);
            ++stats.material_resources_created;
        } else if (found->second != resource.revision) {
            found->second = resource.revision;
            ++stats.material_resources_updated;
        }
        if (state.renderer.id && !ensure_material(state, snapshot, resource, stats))
            return false;
    }

    for (auto found = state.geometry_resources.begin(); found != state.geometry_resources.end();) {
        if (snapshot.find_geometry(found->first)) {
            ++found;
            continue;
        }
        if (state.renderer.id && found->second.buffer.id)
            (void)nkgpu_buffer_destroy(state.renderer, found->second.buffer);
        if (state.renderer.id && found->second.index_buffer.id)
            (void)nkgpu_buffer_destroy(state.renderer, found->second.index_buffer);
        if (state.renderer.id && found->second.pick_buffer.id)
            (void)nkgpu_buffer_destroy(state.renderer, found->second.pick_buffer);
        if (state.renderer.id && found->second.stroke_buffer.id)
            (void)nkgpu_buffer_destroy(state.renderer, found->second.stroke_buffer);
        if (state.renderer.id) for (const auto &lod : found->second.lods)
            (void)nkgpu_buffer_destroy(state.renderer, lod.buffer);
        found = state.geometry_resources.erase(found);
    }
    for (auto found = state.material_revisions.begin(); found != state.material_revisions.end();) {
        if (snapshot.find_material(found->first)) {
            ++found;
            continue;
        }
        found = state.material_revisions.erase(found);
    }
    for (auto found = state.material_resources.begin(); found != state.material_resources.end();) {
        if (snapshot.find_material(found->first)) {
            ++found;
            continue;
        }
        if (state.renderer.id)
            for (std::size_t slot = 0; slot < found->second.images.size(); ++slot)
                if (found->second.owns_images[slot] && found->second.images[slot].id)
                    (void)nkgpu_image_destroy(state.renderer, found->second.images[slot]);
        if (state.renderer.id && found->second.owns_sampler && found->second.sampler.id)
            (void)nkgpu_sampler_destroy(state.renderer, found->second.sampler);
        found = state.material_resources.erase(found);
    }

    if (state.renderer.id && !synchronize_batches(state, plan, stats))
        return false;
    return true;
}

/*
 * Renders every batch's pick geometry into the pick targets (ids, subelements
 * and depth) and submits the frame, leaving the targets ready to read back.
 * The visible-surface variant (opaque surfaces and section caps) writes world
 * positions instead of device depth: the buffer ambient occlusion and line
 * visibility read.
 * On failure the frame is closed, state.last_result holds the result, and it
 * is returned.
 */
template <class StateT>
nkgpu_result render_pick_pass(StateT &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                              std::uint32_t width, std::uint32_t height, GpuExecutionStats &stats,
                              bool visible_surfaces = false) {
    if (!ensure_pick_targets(state, width, height, stats))
        return state.last_result;
    for (const auto &batch : state.batches) {
        const auto *material = snapshot.find_material(batch.key.material);
        if (visible_surfaces && material && !material_in_surface_buffer(*material->state)) continue;
        const auto *resource = snapshot.find_geometry(batch.key.geometry);
        if (resource && state.geometry_resources.contains(resource->id) &&
            !ensure_pick_geometry(state, *resource, stats)) return state.last_result;
        const auto geometry = state.geometry_resources.find(batch.key.geometry);
        if (geometry == state.geometry_resources.end() || !geometry->second.pick_buffer.id)
            continue;
        const auto element_count = geometry->second.pick_vertex_count;
        if (element_count && !ensure_pick_pipeline(state, stats))
            return state.last_result;
    }

    if(!prepare_caps(state,plan,snapshot,width,height,1,true,stats))return state.last_result;
    auto result = nkgpu_frame_begin(state.renderer);
    if (result != NKGPU_OK) {
        state.last_result = result;
        return result;
    }
    bool pass_active = false;
    const auto fail_frame = [&](nkgpu_result failure) {
        if(state.capture_profiler)state.capture_profiler->pause();
        if (pass_active)
            (void)nkgpu_end_pass(state.renderer);
        (void)nkgpu_end_frame(state.renderer);
        state.last_result = failure;
        return failure;
    };

    nkgpu_render_pass_desc pass{};
    pass.struct_size = sizeof(pass);
    pass.color_count = 3;
    pass.colors[0].image = state.pick_color;
    pass.colors[0].action.load_action = NKGPU_LOADACTION_CLEAR;
    pass.colors[0].action.store_action = NKGPU_STOREACTION_STORE;
    pass.colors[0].action.clear_color = {0.0f, 0.0f, 0.0f, 0.0f};
    pass.colors[1].image = state.pick_subelement;
    pass.colors[1].action.load_action = NKGPU_LOADACTION_CLEAR;
    pass.colors[1].action.store_action = NKGPU_STOREACTION_STORE;
    pass.colors[1].action.clear_color = {0.0f, 0.0f, 0.0f, 0.0f};
    pass.colors[2].image = state.surface_distances;
    pass.colors[2].action.load_action = NKGPU_LOADACTION_CLEAR;
    pass.colors[2].action.store_action = NKGPU_STOREACTION_STORE;
    pass.colors[2].action.clear_color = {no_surface_distance, 0.0f, 0.0f, 0.0f};
    pass.depth_stencil = state.pick_depth;
    pass.depth_stencil_action.load_action = NKGPU_LOADACTION_CLEAR;
    pass.depth_stencil_action.store_action = NKGPU_STOREACTION_STORE;
    pass.depth_stencil_action.clear_depth = 1.0f;
    result = nkgpu_begin_render_pass(state.renderer, &pass);
    if (result != NKGPU_OK)
        return fail_frame(result);
    pass_active = true;
    if(state.capture_profiler)state.capture_profiler->pass("aoSurfaces");

    if ((result = nkgpu_apply_viewport(state.renderer, 0, 0, static_cast<std::int32_t>(width),
                                       static_cast<std::int32_t>(height))) != NKGPU_OK)
        return fail_frame(result);

    const auto clip_data = clip_uniform_data(plan);
    const auto surface_axis = surface_space(plan.view_projection()).axis;
    bool globals_bound = false;
    for (const auto &batch : state.batches) {
        const auto *material = snapshot.find_material(batch.key.material);
        const PickOutputUniformData pick_output{{visible_surfaces ? 1.0f : 0.0f,
            material && has_material_flag(material->state->flags, MaterialFlags::DoubleSided) ? 1.0f : 0.0f, 0, 0}, surface_axis};
        if (visible_surfaces && material && !material_in_surface_buffer(*material->state)) continue;
        const auto geometry = state.geometry_resources.find(batch.key.geometry);
        if (geometry == state.geometry_resources.end() || !geometry->second.pick_buffer.id)
            continue;
        const auto element_count = geometry->second.pick_vertex_count;
        if (!element_count)
            continue;
        if (!globals_bound) {
            if ((result = nkgpu_apply_pipeline(state.renderer, state.pick_pipeline)) != NKGPU_OK ||
                (result = nkgpu_apply_uniform_data(state.renderer, 1,
                    reinterpret_cast<const std::uint8_t *>(plan.view_projection().data()), sizeof(float) * 16)) != NKGPU_OK ||
                (result = nkgpu_apply_uniform_data(state.renderer, 2,
                    reinterpret_cast<const std::uint8_t *>(&clip_data), sizeof(clip_data))) != NKGPU_OK)
                return fail_frame(result);
            globals_bound = true;
        }
        if ((result = nkgpu_apply_uniform_data(state.renderer, 0,
                 reinterpret_cast<const std::uint8_t *>(&pick_output), sizeof(pick_output))) != NKGPU_OK ||
            (result = nkgpu_apply_vertex_buffer(state.renderer, 0, geometry->second.pick_buffer, 0)) !=
                NKGPU_OK ||
            (result = nkgpu_apply_vertex_buffer(state.renderer, 1, batch.buffer, 0)) != NKGPU_OK ||
            (result = nkgpu_draw(state.renderer, 0, element_count,
                                 static_cast<std::uint32_t>(batch.instances.size()))) != NKGPU_OK)
            return fail_frame(result);
        if (state.capture_profiler) state.capture_profiler->triangles(element_count, batch.instances.size());
    }
    if((result=draw_caps(state,plan,snapshot,LightingUniformData{},1,true,visible_surfaces,stats))!=NKGPU_OK)return fail_frame(result);
    if(state.capture_profiler)state.capture_profiler->pass("aoResolve");
    if ((result = nkgpu_end_pass(state.renderer)) != NKGPU_OK) {
        pass_active = false;
        if(state.capture_profiler)state.capture_profiler->pause();
        (void)nkgpu_end_frame(state.renderer);
        state.last_result = result;
        return result;
    }
    pass_active = false;
    if(state.capture_profiler)state.capture_profiler->pause();
    if ((result = nkgpu_end_frame(state.renderer)) != NKGPU_OK) {
        state.last_result = result;
        return result;
    }
    return NKGPU_OK;
}

nkgpu_result wait_for_readback(nkgpu_renderer renderer, nkgpu_readback readback,
                               nkgpu_readback_info &info) {
    info = {};
    info.struct_size = sizeof(info);
    auto result = nkgpu_readback_query(renderer, readback, &info);
    if (result != NKGPU_OK || info.state != NKGPU_READBACK_PENDING)
        return result;

    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(2);
    for (int attempt = 0; std::chrono::steady_clock::now() < deadline; ++attempt) {
        if (attempt < 32) {
            std::this_thread::yield();
        } else {
            std::this_thread::sleep_for(std::chrono::microseconds(100));
        }
        result = nkgpu_readback_query(renderer, readback, &info);
        if (result != NKGPU_OK || info.state != NKGPU_READBACK_PENDING)
            break;
    }
    return result;
}

/*
 * Reads a whole pick target back into `destination`, which holds exactly
 * `size` bytes, waiting for the readback to finish.
 */
template <class StateT>
nkgpu_result read_back_pick_image(StateT &state, nkgpu_image image, std::uint32_t width,
                                  std::uint32_t height, std::size_t size,
                                  std::uint8_t *destination) {
    nkgpu_image_readback_desc readback_desc{};
    readback_desc.struct_size = sizeof(readback_desc);
    readback_desc.image = image;
    readback_desc.width = width;
    readback_desc.height = height;
    nkgpu_readback readback{};
    auto result = nkgpu_readback_begin_image(state.renderer, &readback_desc, &readback);
    if (result != NKGPU_OK)
        return result;

    nkgpu_readback_info info{};
    result = wait_for_readback(state.renderer, readback, info);
    if (result == NKGPU_OK && info.state == NKGPU_READBACK_READY && info.size == size) {
        std::uint32_t read_size = 0;
        result = nkgpu_readback_read(state.renderer, readback, destination, info.size, &read_size);
        if (result == NKGPU_OK && read_size != info.size)
            result = NKGPU_ERROR_UNKNOWN;
    } else if (result == NKGPU_OK) {
        result = info.state == NKGPU_READBACK_PENDING ? NKGPU_ERROR_WRONG_STATE
                                                       : NKGPU_ERROR_UNKNOWN;
    }
    (void)nkgpu_readback_destroy(state.renderer, readback);
    return result;
}

template <class StateT>
nkgpu_result begin_pick_readback(StateT &state, nkgpu_image image, std::uint32_t x, std::uint32_t y,
                                 nkgpu_readback &out_readback) {
    nkgpu_image_readback_desc readback_desc{};
    readback_desc.struct_size = sizeof(readback_desc);
    readback_desc.image = image;
    readback_desc.width = 1;
    readback_desc.height = 1;
    readback_desc.x = x;
    readback_desc.y = y;
    return nkgpu_readback_begin_image(state.renderer, &readback_desc, &out_readback);
}

bool invert_matrix(const std::array<float, 16> &matrix, std::array<float, 16> &inverse) noexcept {
    float augmented[4][8]{};
    for (std::size_t row = 0; row < 4; ++row) {
        for (std::size_t column = 0; column < 4; ++column)
            augmented[row][column] = matrix[column * 4 + row];
        augmented[row][4 + row] = 1.0f;
    }
    for (std::size_t column = 0; column < 4; ++column) {
        auto pivot = column;
        for (std::size_t row = column + 1; row < 4; ++row)
            if (std::abs(augmented[row][column]) > std::abs(augmented[pivot][column]))
                pivot = row;
        if (std::abs(augmented[pivot][column]) < 1.0e-8f)
            return false;
        if (pivot != column)
            for (std::size_t index = 0; index < 8; ++index)
                std::swap(augmented[pivot][index], augmented[column][index]);
        const auto divisor = augmented[column][column];
        for (auto &value : augmented[column])
            value /= divisor;
        for (std::size_t row = 0; row < 4; ++row) {
            if (row == column)
                continue;
            const auto factor = augmented[row][column];
            for (std::size_t index = 0; index < 8; ++index)
                augmented[row][index] -= factor * augmented[column][index];
        }
    }
    for (std::size_t row = 0; row < 4; ++row)
        for (std::size_t column = 0; column < 4; ++column)
            inverse[column * 4 + row] = augmented[row][4 + column];
    return true;
}

std::array<float, 4> camera_position_from_view_projection(const RenderPlan &plan) noexcept {
    std::array<float, 16> inverse{};
    if (!invert_matrix(plan.view_projection(), inverse))
        return {0.0f, 0.0f, 1.0f, 0.0f};
    // The near-plane center approximates the eye for perspective cameras. Its
    // offset is only one near-plane distance and keeps SceneCamera ABI stable.
    const float homogeneous[4] = {-inverse[8] + inverse[12],
                                  -inverse[9] + inverse[13],
                                  -inverse[10] + inverse[14],
                                  -inverse[11] + inverse[15]};
    if (std::abs(homogeneous[3]) < 1.0e-8f)
        return {0.0f, 0.0f, 1.0f, 0.0f};
    return {homogeneous[0] / homogeneous[3], homogeneous[1] / homogeneous[3],
            homogeneous[2] / homogeneous[3], 1.0f};
}

void set_lighting_camera(LightingUniformData &lighting, const RenderPlan &plan) noexcept {
    const auto &camera = plan.camera();
    if (!camera.has_view_pose) {
        lighting.camera_position = camera_position_from_view_projection(plan);
        return;
    }
    lighting.camera_position = {camera.position[0], camera.position[1], camera.position[2],
                                camera.orthographic ? 0.0f : 1.0f};
    lighting.camera_view_direction = {camera.view_direction[0], camera.view_direction[1],
                                      camera.view_direction[2], 0.0f};
}

void resolve_pick_result(const RenderPlan &plan, const SceneSnapshot &snapshot,
                         std::uint32_t pick_id, std::uint32_t subelement_id, std::uint32_t x,
                         std::uint32_t y, std::uint32_t width, std::uint32_t height, float distance,
                         PickResult &out_result) {
    out_result = {};
    if (pick_id == 0 || pick_id > plan.items().size())
        return;
    out_result = nkscene::pick(plan, snapshot, pick_id - 1, {}, 0.0f);
    if (distance < farthest_surface_distance &&
        surface_point(surface_space(plan.view_projection()), x, y, width, height, distance, out_result.worldPosition))
        out_result.depth = window_depth(plan.view_projection(), out_result.worldPosition);
    if (subelement_id & cap_subelement_tag) { out_result.subelement={subelement_id}; return; }
    if (subelement_id == 0)
        return;
    const auto &item = plan.items()[pick_id - 1];
    if (const auto *geometry = snapshot.find_geometry(item.geometry)) {
        const auto element_count = geometry->payload->element_count();
        const auto primitive = static_cast<std::size_t>(subelement_id - 1);
        if (primitive < element_count / 3)
            out_result.subelement = {geometry->subelements->id_for_primitive(primitive)};
    }
}

} // namespace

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
        if (!ensure_stroke_pipeline(*state_, stats, 1))
            return stats;
    }

    if(!prepare_caps(*state_,plan,snapshot,state_->viewport_width,state_->viewport_height,1,false,stats) ||
       !prepare_contours(*state_,plan,snapshot,1,stats))return stats;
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
    if(!draw_contours(*state_,plan,snapshot,1,stats)) {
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
        *out_image = {};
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

    const auto &detail = plan.studio_lighting().surface_detail;
    const bool use_ao = plan.studio_lighting().enabled && detail[0] > 0.0f && detail[1] > 0.0f;
    // The visible-surface prepass holds each pixel's part and position: ambient occlusion samples it, and strokes
    // take their visibility from it.
    const bool lines = frame_has_lines(*state_, plan);
    const bool surfaces = use_ao || lines;
    if (surfaces && render_pick_pass(*state_, plan, snapshot, width, height, stats, true) != NKGPU_OK)
        return state_->last_result;
    state_->surface_buffer_ready = surfaces;
    if (lines && !ensure_line_layer(*state_, width, height, stats))
        return state_->last_result;
    if(!prepare_caps(*state_,plan,snapshot,width,height,samples,false,stats) ||
       !prepare_contours(*state_,plan,snapshot,line_layer_samples,stats))return state_->last_result;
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
    auto lighting_data = lighting_uniform_data(plan, snapshot);
    set_lighting_camera(lighting_data, plan);
    if (use_ao) {
        lighting_data.ao_params = detail;
        lighting_data.ao_viewport = {1.0f / width, 1.0f / height, 0.0f, 0.0f};
        lighting_data.ao_unproject = surface_space(plan.view_projection()).unproject;
    }
    if ((result = draw_surfaces(*state_, plan, snapshot, clip_data, lighting_data, samples, stats, true)) !=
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
        if (!draw_stroke_batches(*state_, plan, snapshot, line_layer_samples, stats))
            return fail_frame(stats.result);
        if (profiler) profiler->pass("contours");
        if (!draw_contours(*state_, plan, snapshot, line_layer_samples, stats))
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
    if (profiler) profiler->finish(timing);

    if (out_image) {
        result = nkgpu_image_get_graphics_image(
            state_->renderer,
            apply_post_process ? state_->postprocess_color : state_->capture_color, out_image);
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
        out_pixels.resize(info.size);
        std::uint32_t read_size = 0;
        result = nkgpu_readback_read(state_->renderer, readback, out_pixels.data(), info.size,
                                     &read_size);
        if (result == NKGPU_OK && read_size != info.size)
            result = NKGPU_ERROR_UNKNOWN;
    } else if (result == NKGPU_OK) {
        result = info.state == NKGPU_READBACK_PENDING ? NKGPU_ERROR_WRONG_STATE
                                                       : NKGPU_ERROR_UNKNOWN;
    }
    (void)nkgpu_readback_destroy(state_->renderer, readback);
    if (result != NKGPU_OK)
        out_pixels.clear();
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
