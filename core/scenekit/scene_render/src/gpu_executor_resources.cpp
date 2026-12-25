#include "gpu_executor_internal.hpp"
#include "scene_shader_sources.hpp"
#if NKSCENE_REPEAT_BENCHMARK
#include "../bench/resident.hpp"
#include "../bench/gather.hpp"
#endif
#include "section_contours.hpp"
#include "surface_lod.hpp"
#include "../third_party/meshoptimizer/meshoptimizer.h"

#include <algorithm>
#include <array>
#include <bit>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <initializer_list>
#include <limits>
#include <numeric>
#include <map>
#include <string>
#include <thread>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

namespace nkscene {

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
    DesiredBatch desired{};
    desired.key = key;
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
        if (inserted) {
            DesiredBatch initial{};
            initial.key = key;
            result.push_back(std::move(initial));
        }
        append_instances(result[found->second], plan, batch);
    }
    std::erase_if(result, [](const auto &batch) { return batch.instances.empty(); });
    return result;
}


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

namespace {

// CAD exports often supply triangle soups. Shares only byte-identical shaded
// vertices, preserving seams, primitive order and the original payload used by
// the independent triangle-id pass. Returns the indices that draw the vertices:
// the payload's own, or `shared` when sharing saves an upload. The same payload
// always gives the same vertices, so a geometry simplified later refers to the
// ones already uploaded.
const std::vector<std::uint32_t> &share_vertices(const GeometryResource &resource, std::vector<SceneVertex> &vertices,
                                                 std::vector<std::uint32_t> &shared) {
    const auto &indices = resource.payload->indices;
    const auto count = vertices.size();
    // Some exporters supply an explicit index for every soup vertex.
    if (count < 96 || (!indices.empty() && indices.size() != count))
        return indices;
    std::vector<std::uint32_t> remap(count);
    const auto unique = meshopt_generateVertexRemap(remap.data(), indices.empty() ? nullptr : indices.data(), count,
                                                    vertices.data(), count, sizeof(SceneVertex));
    // Require a net upload saving after accounting for the index buffer.
    if (unique * sizeof(SceneVertex) + (indices.empty() ? count * sizeof(std::uint32_t) : 0) >=
        count * sizeof(SceneVertex))
        return indices;
    meshopt_remapVertexBuffer(vertices.data(), vertices.data(), count, sizeof(SceneVertex), remap.data());
    vertices.resize(unique);
    if (indices.empty()) {
        shared = std::move(remap);
    } else {
        shared.resize(count);
        meshopt_remapIndexBuffer(shared.data(), indices.data(), count, remap.data());
    }
    return shared;
}

// Adds the simplified index buffers of a geometry drawn from these vertices and indices.
void build_geometry_lods(GpuExecutorState &state, const GeometryResource &resource,
                         const std::vector<SceneVertex> &packed_vertices, const std::vector<std::uint32_t> &indices,
                         GpuExecutorState::GeometryGpu &cached) {
    if (packed_vertices.empty() ||
        !std::all_of(packed_vertices.begin(), packed_vertices.end(), [&](const auto &v) {
            return v.color == packed_vertices.front().color;
        }))
        return;
    const auto levels = render_internal::build_surface_lods(packed_vertices.front().position.data(),
        packed_vertices.front().normal.data(), packed_vertices.size(), sizeof(SceneVertex), indices,
        resource.payload->stroke_segments);
    for (const auto &level : levels)
        cached.lods.push_back({state.indices.store(level.indices), static_cast<std::uint32_t>(level.indices.size()),
                               level.error});
}

} // namespace

bool ensure_geometry(GpuExecutorState &state, const GeometryResource &resource, GpuExecutionStats &stats) {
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
    cached.lods.clear();
    // Bound both the actual pick vertices and the authored stroke endpoints.
    // User-supplied bounds can omit one or the other.
    // Position streams can override the mesh vertices. Use the mesh for
    // coverage only when its triangles match what the pick pass receives.
    cached.simple_occluder = pick_vertex_count <= 96 &&
        std::equal(packed_vertices.begin(), packed_vertices.end(), resource.payload->vertices.begin(),
                   [](const auto &a, const auto &b) { return a.position == b.position; });
    cached.face_stroke_bounds = {};
    const auto &strokes = resource.payload->stroke_segments;
    if (!strokes.empty() && std::all_of(strokes.begin(), strokes.end(),
                                        [](const auto &s) { return s.faces[0] >= 0; })) {
        auto &box = cached.face_stroke_bounds;
        box = {strokes.front().start, strokes.front().start, true};
        const auto include = [&](const auto &point) {
            for (unsigned axis = 0; axis < 3; ++axis) {
                if (!std::isfinite(point[axis])) box.valid = false;
                box.minimum[axis] = std::min(box.minimum[axis], point[axis]);
                box.maximum[axis] = std::max(box.maximum[axis], point[axis]);
            }
        };
        for (const auto &v : packed_vertices) include(v.position);
        for (const auto &s : strokes) { include(s.start); include(s.end); }
    }
    std::vector<StrokeVertex> stroke_vertices;
    const auto segments = resource.payload->stroke_segments.size();
    const auto corners = indexed_strokes() ? stroke_unique.size() : stroke_corners.size();
    // Every mesh, including a filtered prefix, uses the same index sequence.
    if (indexed_strokes() && segments > state.stroke_capacity) {
        const auto capacity = std::bit_ceil(segments);
        std::vector<std::uint32_t> indices;
        indices.reserve(capacity * stroke_pattern.size());
        for (std::size_t i = 0; i < capacity; ++i)
            for (auto index : stroke_pattern)
                indices.push_back(static_cast<std::uint32_t>(i*stroke_unique.size()+index));
        state.stroke_indices = state.indices.store(indices);
        state.stroke_capacity = capacity;
    }
    stroke_vertices.reserve(segments * corners);
    for (auto index : render_internal::order_edges(*resource.payload, cached.edges)) {
        const auto &segment = resource.payload->stroke_segments[index];
        for (unsigned i = 0; i < corners; ++i) {
            const auto &corner = stroke_corners[indexed_strokes() ? stroke_unique[i] : i];
            stroke_vertices.push_back({segment.start, segment.end, corner, segment.step,
                                       {segment.faces[0] < 0 ? -1.0f : static_cast<float>(face_key(std::uint32_t(segment.faces[0]))),
                                        segment.faces[1] < 0 ? -1.0f : static_cast<float>(face_key(std::uint32_t(segment.faces[1])))}});
        }
    }
    std::vector<std::uint32_t> shared_indices;
    const auto &surface_indices = share_vertices(resource, packed_vertices, shared_indices);
    cached.buffer = state.vertices.store(packed_vertices);
    cached.index_buffer = state.indices.store(surface_indices);
    cached.stroke_buffer = state.stroke_vertices.store(stroke_vertices);
    if (inserted) {
        build_geometry_lods(state, resource, packed_vertices, surface_indices, cached);
    } else {
        cached.lod_wait = render_internal::surface_lod_settle_frames
                          << std::min(cached.lod_rebuilds, render_internal::surface_lod_settle_doublings);
        auto &settling = state.settling_geometries;
        if (std::find(settling.begin(), settling.end(), resource.id) == settling.end())
            settling.push_back(resource.id);
    }
    cached.revision = resource.revision;
    cached.vertex_count = static_cast<std::uint32_t>(packed_vertices.size());
    cached.index_count = static_cast<std::uint32_t>(surface_indices.size());
    cached.stroke_element_count = static_cast<std::uint32_t>(segments * stroke_pattern.size());
    cached.indexed = !surface_indices.empty();
    if (inserted)
        ++stats.geometry_resources_created;
    else if (revision_changed)
        ++stats.geometry_resources_updated;
    return true;
}

bool simplify_settled_geometry(GpuExecutorState &state, const SceneSnapshot &snapshot, GpuExecutionStats &stats) {
    auto &settling = state.settling_geometries;
    bool built = false;
    for (std::size_t index = 0; index < settling.size();) {
        const auto found = state.geometry_resources.find(settling[index]);
        const auto *resource = snapshot.find_geometry(settling[index]);
        if (found != state.geometry_resources.end() && resource) {
            auto &cached = found->second;
            if (cached.lod_wait > 0)
                --cached.lod_wait;
            if (cached.lod_wait > 0 || built) {
                ++index;
                continue;
            }
            auto &packed_vertices = state.geometry_vertices;
            if (!pack_geometry_vertices(*resource, packed_vertices))
                return set_failure(state, stats, NKGPU_ERROR_INVALID_ARGUMENT);
            std::vector<std::uint32_t> shared_indices;
            const auto &indices = share_vertices(*resource, packed_vertices, shared_indices);
            build_geometry_lods(state, *resource, packed_vertices, indices, cached);
            ++cached.lod_rebuilds;
            built = true;
        }
        settling[index] = settling.back();
        settling.pop_back();
    }
    return true;
}

// Picking data is expanded per triangle and is only needed for a pick/depth pass.
// Keep the last buffer until that pass, then refresh it from the current snapshot.
bool ensure_pick_geometry(GpuExecutorState &state, const GeometryResource &resource,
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
    // Visibility reads the B-rep face, never the triangle id. Reuse an
    // existing corner only for identical position and face bits. The draw
    // still visits every triangle in order. Picks and stencil parity keep
    // the original expanded stream, including its unique triangle ids.
    cached.visibility_indices = {};
    // Merged draws need indices whatever they save.
    const bool merges = state.merges_draws();
    bool index_visibility = pick_vertex_count >= 96 || merges;
#if NKSCENE_REPEAT_BENCHMARK
    if (render_internal::reference_visibility) index_visibility = false;
#endif
    if (index_visibility) {
        const meshopt_Stream streams[] = {
            {pick_vertices.front().position.data(), sizeof(PickVertex::position), sizeof(PickVertex)},
            {&pick_vertices.front().subelement, sizeof(float), sizeof(PickVertex)}
        };
        std::vector<std::uint32_t> indices(pick_vertex_count);
        std::iota(indices.begin(), indices.end(), 0u);
        meshopt_generateShadowIndexBufferMulti(indices.data(), indices.data(), indices.size(),
                                                pick_vertex_count, streams, 2);
        // Keep a second index stream only when reuse pays for its bandwidth.
        std::size_t shared = 0;
        for (std::size_t i = 0; i < indices.size(); ++i)
            shared += indices[i] != i;
        if (merges || shared * sizeof(PickVertex) > indices.size() * sizeof(std::uint32_t))
            cached.visibility_indices = state.indices.store(indices);
    }
    cached.pick_buffer = state.picks.store(pick_vertices);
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
bool ensure_default_material_resources(GpuExecutorState &state, GpuExecutionStats &stats) {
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
bool ensure_material(GpuExecutorState &state, const SceneSnapshot &snapshot, const MaterialResource &resource,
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

void rebuild_batch_index(GpuExecutorState &state) {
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

void rebuild_commands(GpuExecutorState &state, const RenderPlan &plan) {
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

void remove_command(GpuExecutorState &state, std::size_t command_index) {
    const auto last = state.commands.size() - 1;
    const auto removed = state.commands[command_index].node;
    if (command_index != last) {
        state.commands[command_index] = state.commands[last];
        state.command_by_node[state.commands[command_index].node] = command_index;
    }
    state.commands.pop_back();
    state.command_by_node.erase(removed);
}
void patch_commands(GpuExecutorState &state, const RenderPlan &plan,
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

void remove_batch(GpuExecutorState &state, std::size_t batch_index) noexcept {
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
    state.batch_by_key.erase(batch.key);
    batch = {};
    state.free_batches.push_back(batch_index);
}
bool install_batch(GpuExecutorState &state, const DesiredBatch &desired, GpuExecutionStats &stats,
                   BufferPages::Slice previous, std::uint32_t offset) {
    GpuExecutorState::BatchGpu target;
    std::vector<InstanceData> data;
    data.reserve(desired.transforms.size());
    for (std::size_t index = 0; index < desired.transforms.size(); ++index)
        data.push_back({desired.transforms[index], encode_pick_id(desired.pick_ids[index]),
                        desired.highlight_tints[index]});
    const auto byte_size = data.size() * sizeof(InstanceData);
    if (byte_size > std::numeric_limits<std::uint32_t>::max())
        return set_failure(state, stats, NKGPU_ERROR_INVALID_ARGUMENT);
#if NKSCENE_REPEAT_BENCHMARK
    // Gather owns the sole vertex stream. Keep CPU metadata for picking and LOD.
    if (!bench::Gather::active)
#endif
    {
        if (previous && state.instances.retain(previous, offset, data.data(), byte_size)) {
            target.buffer = std::move(previous);
        } else {
            previous = {};
            target.buffer = state.instances.store(data);
            ++stats.instance_buffers_created;
        }
    }
    target.records = std::move(data);
    target.key = desired.key;
    target.instances = desired.instances;
    target.transform_revisions = desired.transform_revisions;
    target.pick_ids = desired.pick_ids;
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
static nkgpu_result patch_batch_range(GpuExecutorState &state, const GpuExecutorState::BatchGpu &batch,
                                       std::size_t first, std::size_t last) {
#if NKSCENE_REPEAT_BENCHMARK
    // The persistent gather source is patched once from the plan delta.
    if (bench::Gather::active) return NKGPU_OK;
#endif
    return state.instances.patch(batch.buffer, static_cast<std::uint32_t>(first * instance_stride),
        batch.records.data() + first, static_cast<std::uint32_t>((last - first + 1) * instance_stride));
}

bool update_batch(GpuExecutorState &state, const DesiredBatch &desired, std::size_t batch_index,
                  GpuExecutionStats &stats) {
    stats.batch_instances_inspected += desired.instances.size();
    auto &have = state.batches[batch_index];
    if (have.instances != desired.instances || have.pick_ids != desired.pick_ids) {
        // A camera move can trim just the ends of a row of instances.
        // Reuse a window only when every byte, including pick IDs and tints,
        // matches. Other layout changes use normal batch replacement.
        BufferPages::Slice previous;
        std::uint32_t offset = 0;
        if (!desired.instances.empty() && desired.instances.size() < have.instances.size()) {
            const auto first = std::find(have.instances.begin(), have.instances.end(), desired.instances.front());
            if (first != have.instances.end()) {
                offset = static_cast<std::uint32_t>((first-have.instances.begin()) * instance_stride);
                previous = std::move(have.buffer);
            }
        }
        remove_batch(state, batch_index);
        return install_batch(state, desired, stats, std::move(previous), offset);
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
        const auto result = patch_batch_range(state, have, first, last);
        if (result != NKGPU_OK)
            return set_failure(state, stats, result);
        have.transform_revisions = desired.transform_revisions;
        stats.instance_records_updated += changed;
        ++stats.instance_buffer_updates;
    }
    return true;
}
bool synchronize_batches(GpuExecutorState &state, const RenderPlan &plan, GpuExecutionStats &stats,
                         std::span<const NodeId> affected_nodes) {
    if (affected_nodes.empty()) {
        const auto desired = desired_batches(plan, state.batch_materials);
        stats.batches_inspected += desired.size();
        for (const auto &batch : desired)
            stats.batch_instances_inspected += batch.instances.size();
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
#if NKSCENE_REPEAT_BENCHMARK
        if (auto *resident = bench::Resident::active) {
            if (!resident->update(state, plan, key))
                return set_failure(state, stats, NKGPU_ERROR_WRONG_STATE);
            continue;
        }
#endif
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
bool prepare_geometry_resource(GpuExecutorState &state, const GeometryResource &resource,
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
        typename GpuExecutorState::GeometryGpu cached;
        cached.revision = resource.revision;
        state.geometry_resources.emplace(resource.id, cached);
        ++stats.geometry_resources_created;
    } else if (found->second.revision != resource.revision) {
        found->second.revision = resource.revision;
        ++stats.geometry_resources_updated;
    }
    return true;
}

void remove_geometry_resource(GpuExecutorState &state, GeometryId id) noexcept {
    const auto found = state.geometry_resources.find(id);
    if (found == state.geometry_resources.end())
        return;
    state.geometry_resources.erase(found);
}
bool prepare_changed_resources(GpuExecutorState &state, const SceneSnapshot &snapshot,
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
bool patch_instance_records(GpuExecutorState &state, const RenderPlan &plan,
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
        const auto result = patch_batch_range(state, batch, first, last);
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
bool prepare_resources(GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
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

} // namespace nkscene
