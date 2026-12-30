#include "nativekit_scene.h"

#include "scene_internal.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <limits>
#include <memory>
#include <mutex>
#include <unordered_set>
#include <utility>
#include <vector>

namespace nkscene {
namespace {

std::uint32_t vertex_format_size(nkscene_vertex_format format) noexcept {
    switch (format) {
    case NKS_VERTEX_FORMAT_FLOAT32X2:
        return sizeof(float) * 2;
    case NKS_VERTEX_FORMAT_FLOAT32X3:
        return sizeof(float) * 3;
    case NKS_VERTEX_FORMAT_FLOAT32X4:
        return sizeof(float) * 4;
    case NKS_VERTEX_FORMAT_UNORM8X4:
    case NKS_VERTEX_FORMAT_SNORM8X4:
        return sizeof(std::uint8_t) * 4;
    default:
        return 0;
    }
}

std::uint32_t primitive_width(nkscene_primitive_type primitive) noexcept {
    switch (primitive) {
    case NKS_PRIMITIVE_TRIANGLES:
        return 3;
    case NKS_PRIMITIVE_LINES:
        return 2;
    case NKS_PRIMITIVE_POINTS:
        return 1;
    default:
        return 0;
    }
}

struct PreparedGeometryData {
    GeometryPayload payload;
    Bounds bounds;
    SubelementTable subelements;
};

/** Lower an authored box to the same retained mesh and stroke resources as other geometry. */
nkscene_result prepare_box_geometry(const nkscene_geometry_data *data,
                                    PreparedGeometryData &prepared) {
    const auto has_stroke_fields = data->struct_size >=
        offsetof(nkscene_geometry_data, stroke_segment_count) + sizeof(data->stroke_segment_count);
    if (!data->bounds.valid || data->vertex_count || data->index_count ||
        data->subelement_count || data->stream_count ||
        (has_stroke_fields && data->stroke_segment_count))
        return NKS_ERROR_INVALID_ARGUMENT;
    for (int axis = 0; axis < 3; ++axis) {
        const auto minimum = data->bounds.minimum[axis];
        const auto maximum = data->bounds.maximum[axis];
        if (!std::isfinite(minimum) || !std::isfinite(maximum) || maximum <= minimum)
            return NKS_ERROR_INVALID_ARGUMENT;
        prepared.bounds.minimum[axis] = minimum;
        prepared.bounds.maximum[axis] = maximum;
    }
    prepared.bounds.valid = true;
    const auto x0 = data->bounds.minimum[0], x1 = data->bounds.maximum[0];
    const auto y0 = data->bounds.minimum[1], y1 = data->bounds.maximum[1];
    const auto z0 = data->bounds.minimum[2], z1 = data->bounds.maximum[2];
    auto &payload = prepared.payload;
    payload.vertices.reserve(24);
    payload.indices.reserve(36);
    payload.stroke_segments.reserve(12);
    std::vector<std::array<float, 3>> normals;
    normals.reserve(24);
    const auto face = [&](std::array<std::array<float, 3>, 4> corners,
                          std::array<float, 3> normal) {
        const auto first = static_cast<std::uint32_t>(payload.vertices.size());
        for (const auto &corner : corners) {
            payload.vertices.push_back({corner});
            normals.push_back(normal);
        }
        payload.indices.insert(payload.indices.end(),
                               {first, first + 1, first + 2, first, first + 2, first + 3});
    };
    face({{{x0, y0, z0}, {x0, y1, z0}, {x1, y1, z0}, {x1, y0, z0}}}, {0, 0, -1});
    face({{{x0, y0, z1}, {x1, y0, z1}, {x1, y1, z1}, {x0, y1, z1}}}, {0, 0, 1});
    face({{{x0, y0, z0}, {x1, y0, z0}, {x1, y0, z1}, {x0, y0, z1}}}, {0, -1, 0});
    face({{{x0, y1, z0}, {x0, y1, z1}, {x1, y1, z1}, {x1, y1, z0}}}, {0, 1, 0});
    face({{{x0, y0, z0}, {x0, y0, z1}, {x0, y1, z1}, {x0, y1, z0}}}, {-1, 0, 0});
    face({{{x1, y0, z0}, {x1, y1, z0}, {x1, y1, z1}, {x1, y0, z1}}}, {1, 0, 0});
    GeometryVertexStream positions;
    positions.semantic = VertexSemantic::Position;
    positions.format = VertexFormat::Float32x3;
    positions.stride = sizeof(GeometryVertex);
    positions.count = static_cast<std::uint32_t>(payload.vertices.size());
    positions.data.resize(payload.vertices.size() * sizeof(GeometryVertex));
    std::memcpy(positions.data.data(), payload.vertices.data(), positions.data.size());
    GeometryVertexStream normal_stream;
    normal_stream.semantic = VertexSemantic::Normal;
    normal_stream.format = VertexFormat::Float32x3;
    normal_stream.stride = sizeof(std::array<float, 3>);
    normal_stream.count = positions.count;
    normal_stream.data.resize(normals.size() * sizeof(std::array<float, 3>));
    std::memcpy(normal_stream.data.data(), normals.data(), normal_stream.data.size());
    payload.streams.push_back(std::move(positions));
    payload.streams.push_back(std::move(normal_stream));
    for (const auto y : {y0, y1})
        for (const auto z : {z0, z1})
            payload.stroke_segments.push_back({{x0, y, z}, {x1, y, z}});
    for (const auto x : {x0, x1})
        for (const auto z : {z0, z1})
            payload.stroke_segments.push_back({{x, y0, z}, {x, y1, z}});
    for (const auto x : {x0, x1})
        for (const auto y : {y0, y1})
            payload.stroke_segments.push_back({{x, y, z0}, {x, y, z1}});
    payload.primitive_type = PrimitiveType::Triangles;
    payload.closed = true; // Built-in box.
    return NKS_OK;
}

bool valid_vertex_semantic(nkscene_vertex_semantic semantic) noexcept;

nkscene_result prepare_geometry_data(const nkscene_geometry_data *data,
                                     PreparedGeometryData &prepared) {
    constexpr auto minimum_size =
        offsetof(nkscene_geometry_data, subelement_count) + sizeof(data->subelement_count);
    if (!data || data->struct_size < minimum_size)
        return NKS_ERROR_INVALID_ARGUMENT;
    const auto has_stream_fields = data->struct_size >= offsetof(nkscene_geometry_data, stream_count) + sizeof(data->stream_count);
    const auto stream_count = has_stream_fields ? data->stream_count : 0;
    auto primitive = NKS_PRIMITIVE_TRIANGLES;
    if (has_stream_fields && data->primitive_type != 0)
        primitive = data->primitive_type;
    if (primitive == NKS_PRIMITIVE_BOX)
        return prepare_box_geometry(data, prepared);
    const auto width = primitive_width(primitive);
    if (!width || (stream_count != 0 && !data->streams) ||
        (stream_count == 0 && data->vertex_count != 0 && !data->vertices) ||
        (data->index_count != 0 && !data->indices) ||
        (data->subelement_count != 0 && !data->subelements))
        return NKS_ERROR_INVALID_ARGUMENT;

    auto &streams = prepared.payload.streams;
    auto &vertices = prepared.payload.vertices;
    std::uint32_t vertex_count = data->vertex_count;
    if (stream_count != 0) {
        std::unordered_set<nkscene_vertex_semantic> semantics;
        streams.reserve(stream_count);
        vertex_count = 0;
        bool position_found = false;
        for (uint32_t index = 0; index < stream_count; ++index) {
            const auto &input = data->streams[index];
            if (input.struct_size < sizeof(nkscene_vertex_stream) ||
                !valid_vertex_semantic(input.semantic))
                return NKS_ERROR_INVALID_ARGUMENT;
            const auto element_size = vertex_format_size(input.format);
            if (!element_size || !semantics.insert(input.semantic).second)
                return NKS_ERROR_INVALID_ARGUMENT;
            const auto stride = input.stride == 0 ? element_size : input.stride;
            if (stride < element_size || (input.count != 0 && !input.data) ||
                input.count > std::numeric_limits<std::size_t>::max() / stride)
                return NKS_ERROR_INVALID_ARGUMENT;
            if (input.semantic == NKS_VERTEX_SEMANTIC_POSITION) {
                if (input.format != NKS_VERTEX_FORMAT_FLOAT32X3)
                    return NKS_ERROR_INVALID_ARGUMENT;
                vertex_count = input.count;
                position_found = true;
            }
            GeometryVertexStream output;
            output.semantic = static_cast<VertexSemantic>(input.semantic);
            output.format = static_cast<VertexFormat>(input.format);
            output.stride = stride;
            output.count = input.count;
            output.data.resize(static_cast<std::size_t>(stride) * input.count);
            if (!output.data.empty())
                std::memcpy(output.data.data(), input.data, output.data.size());
            streams.push_back(std::move(output));
        }
        if (!position_found)
            return NKS_ERROR_INVALID_ARGUMENT;
        for (const auto &stream : streams)
            if (stream.count != vertex_count)
                return NKS_ERROR_INVALID_ARGUMENT;

        vertices.resize(vertex_count);
        const auto position = std::find_if(streams.begin(), streams.end(), [](const auto &stream) {
            return stream.semantic == VertexSemantic::Position;
        });
        for (std::uint32_t index = 0; index < vertex_count; ++index) {
            std::memcpy(vertices[index].position.data(),
                        position->data.data() + static_cast<std::size_t>(index) * position->stride,
                        sizeof(vertices[index].position));
        }
    } else {
        vertices.resize(vertex_count);
        for (uint32_t index = 0; index < vertex_count; ++index)
            std::copy(std::begin(data->vertices[index].position),
                      std::end(data->vertices[index].position), vertices[index].position.begin());
        GeometryVertexStream position;
        position.semantic = VertexSemantic::Position;
        position.format = VertexFormat::Float32x3;
        position.stride = sizeof(GeometryVertex);
        position.count = vertex_count;
        position.data.resize(static_cast<std::size_t>(position.stride) * vertex_count);
        if (!position.data.empty())
            std::memcpy(position.data.data(), vertices.data(), position.data.size());
        streams.push_back(std::move(position));
    }

    const auto element_count = data->index_count != 0 ? data->index_count : vertex_count;
    if (element_count % width != 0)
        return NKS_ERROR_INVALID_ARGUMENT;
    const auto *indices = static_cast<const uint32_t *>(data->indices);
    if (data->index_count != 0) {
        for (uint32_t index = 0; index < data->index_count; ++index)
            if (indices[index] >= vertex_count)
                return NKS_ERROR_INVALID_ARGUMENT;
        prepared.payload.indices.assign(indices, indices + data->index_count);
    }
    const auto primitive_count = element_count / width;
    prepared.subelements.ranges.reserve(data->subelement_count);
    for (uint32_t index = 0; index < data->subelement_count; ++index) {
        const auto &range = data->subelements[index];
        if (static_cast<uint64_t>(range.first_primitive) + range.primitive_count > primitive_count)
            return NKS_ERROR_INVALID_ARGUMENT;
        prepared.subelements.ranges.push_back(
            {range.first_primitive, range.primitive_count, range.subelement});
    }
    const auto has_stroke_fields = data->struct_size >=
        offsetof(nkscene_geometry_data, stroke_segment_count) + sizeof(data->stroke_segment_count);
    const auto stroke_segment_count = has_stroke_fields ? data->stroke_segment_count : 0;
    if (stroke_segment_count && !data->stroke_segments)
        return NKS_ERROR_INVALID_ARGUMENT;
    prepared.payload.stroke_segments.reserve(stroke_segment_count);
    for (uint32_t index = 0; index < stroke_segment_count; ++index) {
        const auto &segment = data->stroke_segments[index];
        GeometryPayload::StrokeSegment copied;
        std::copy(std::begin(segment.start), std::end(segment.start), copied.start.begin());
        std::copy(std::begin(segment.end), std::end(segment.end), copied.end.begin());
        copied.subelement = segment.subelement;
        copied.step = segment.step;
        if (!std::isfinite(copied.step) || copied.step < 0.0f)
            return NKS_ERROR_INVALID_ARGUMENT;
        for (int side = 0; side < 2; ++side) {
            // Faces travel to the GPU as floats: subelement ids are exact up to 2^24, which the pick buffer also holds.
            if (segment.faces[side] < -1 || segment.faces[side] >= (1 << 24) - 1) return NKS_ERROR_INVALID_ARGUMENT;
            copied.faces[side] = segment.faces[side];
        }
        for (const auto coordinate : copied.start)
            if (!std::isfinite(coordinate))
                return NKS_ERROR_INVALID_ARGUMENT;
        for (const auto coordinate : copied.end)
            if (!std::isfinite(coordinate))
                return NKS_ERROR_INVALID_ARGUMENT;
        prepared.payload.stroke_segments.push_back(copied);
    }
    prepared.payload.primitive_type = static_cast<PrimitiveType>(primitive);
    prepared.payload.closed = data->struct_size >= sizeof(nkscene_geometry_data) && data->closed != 0;
    prepared.bounds.valid = data->bounds.valid != 0;
    std::copy(std::begin(data->bounds.minimum), std::end(data->bounds.minimum),
              prepared.bounds.minimum.begin());
    std::copy(std::begin(data->bounds.maximum), std::end(data->bounds.maximum),
              prepared.bounds.maximum.begin());
    return NKS_OK;
}

MaterialState prepare_material_data(const nkscene_material_data &data) {
    MaterialState material;
    std::copy(std::begin(data.base_color), std::end(data.base_color), material.base_color.begin());
    material.opacity = data.opacity;
    material.flags = data.flags;
    material.metallic = data.metallic;
    material.roughness = data.roughness;
    std::copy(std::begin(data.emissive), std::end(data.emissive), material.emissive.begin());
    material.alpha_cutoff = data.alpha_cutoff;
    material.alpha_mode = static_cast<AlphaMode>(
        data.alpha_mode == 0 ? static_cast<std::uint32_t>(NKS_MATERIAL_ALPHA_OPAQUE)
                             : data.alpha_mode);
    material.base_color_texture = {data.base_color_texture.value};
    material.metallic_roughness_texture = {data.metallic_roughness_texture.value};
    material.normal_texture = {data.normal_texture.value};
    material.emissive_texture = {data.emissive_texture.value};
    material.occlusion_texture = {data.occlusion_texture.value};
    material.sampler = {data.sampler.value};
    return material;
}

bool valid_vertex_semantic(nkscene_vertex_semantic semantic) noexcept {
    return semantic >= NKS_VERTEX_SEMANTIC_POSITION && semantic <= NKS_VERTEX_SEMANTIC_COLOR0;
}

std::size_t image_format_size(nkscene_image_format format) noexcept {
    switch (format) {
    case NKS_IMAGE_FORMAT_R8:
        return 1;
    case NKS_IMAGE_FORMAT_RGBA8:
        return 4;
    case NKS_IMAGE_FORMAT_RGBA16F:
        return 8;
    case NKS_IMAGE_FORMAT_R32F:
        return 4;
    default:
        return 0;
    }
}

bool valid_sampler_filter(nkscene_sampler_filter filter) noexcept {
    return filter == NKS_SAMPLER_FILTER_NEAREST || filter == NKS_SAMPLER_FILTER_LINEAR;
}

bool valid_sampler_wrap(nkscene_sampler_wrap wrap) noexcept {
    return wrap == NKS_SAMPLER_WRAP_REPEAT || wrap == NKS_SAMPLER_WRAP_CLAMP_TO_EDGE ||
           wrap == NKS_SAMPLER_WRAP_MIRRORED_REPEAT;
}

} // namespace

} // namespace nkscene

extern "C" {

nkscene_result NKS_CALL nkscene_geometry_create(nkscene_scene scene,
                                                nkscene_geometry_id *out_geometry) {
    if (!out_geometry)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (!owner)
        return NKS_ERROR_INVALID_HANDLE;
    out_geometry->value = owner->create_geometry().value;
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_geometry_create_batch(
    nkscene_scene scene, const nkscene_geometry_data *data, uint32_t count,
    nkscene_geometry_id *out_first_geometry) {
    if (!out_first_geometry || (count != 0 && !data))
        return NKS_ERROR_INVALID_ARGUMENT;
    std::vector<nkscene::PreparedGeometryData> prepared;
    prepared.reserve(count);
    for (uint32_t index = 0; index < count; ++index) {
        prepared.emplace_back();
        const auto result = nkscene::prepare_geometry_data(&data[index], prepared.back());
        if (result != NKS_OK)
            return result;
    }

    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (!owner)
        return NKS_ERROR_INVALID_HANDLE;
    if (count == 0) {
        out_first_geometry->value = 0;
        return NKS_OK;
    }

    const auto first = owner->reserve_geometry_id();
    out_first_geometry->value = first.value;
    for (uint32_t index = 0; index < count; ++index) {
        const auto id = index == 0 ? first : owner->reserve_geometry_id();
        auto &resource = owner->geometry_store().create(id);
        resource.bounds = prepared[index].bounds;
        resource.payload = std::make_shared<nkscene::GeometryPayload>(
            std::move(prepared[index].payload));
        resource.subelements = std::make_shared<nkscene::SubelementTable>(
            std::move(prepared[index].subelements));
    }
    owner->publish();
    return NKS_OK;
}

void NKS_CALL nkscene_geometry_destroy(nkscene_scene scene, nkscene_geometry_id geometry) {
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (owner)
        owner->destroy_geometry({geometry.value});
}

nkscene_result NKS_CALL nkscene_material_create(nkscene_scene scene,
                                                nkscene_material_id *out_material) {
    if (!out_material)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (!owner)
        return NKS_ERROR_INVALID_HANDLE;
    out_material->value = owner->create_material().value;
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_material_create_batch(
    nkscene_scene scene, const nkscene_material_data *data, uint32_t count,
    nkscene_material_id *out_first_material) {
    if (!out_first_material || (count != 0 && !data))
        return NKS_ERROR_INVALID_ARGUMENT;
    std::vector<nkscene::MaterialState> prepared;
    prepared.reserve(count);
    for (uint32_t index = 0; index < count; ++index) {
        if (data[index].struct_size < sizeof(nkscene_material_data))
            return NKS_ERROR_INVALID_ARGUMENT;
        prepared.push_back(nkscene::prepare_material_data(data[index]));
    }

    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (!owner)
        return NKS_ERROR_INVALID_HANDLE;
    if (count == 0) {
        out_first_material->value = 0;
        return NKS_OK;
    }
    const auto textures_exist = [&](const nkscene::MaterialState &material) {
        const nkscene::TextureId textures[] = {
            material.base_color_texture, material.metallic_roughness_texture,
            material.normal_texture, material.emissive_texture, material.occlusion_texture};
        for (const auto texture : textures)
            if (texture.valid() && !owner->texture_store().find(texture))
                return false;
        return !material.sampler.valid() || owner->sampler_store().find(material.sampler);
    };
    if (std::any_of(prepared.begin(), prepared.end(),
                    [&](const auto &material) { return !textures_exist(material); }))
        return NKS_ERROR_STALE_ID;

    const auto first = owner->reserve_material_id();
    out_first_material->value = first.value;
    for (uint32_t index = 0; index < count; ++index) {
        const auto id = index == 0 ? first : owner->reserve_material_id();
        auto &resource = owner->material_store().create(id);
        resource.state = std::make_shared<nkscene::MaterialState>(std::move(prepared[index]));
    }
    owner->publish();
    return NKS_OK;
}

void NKS_CALL nkscene_material_destroy(nkscene_scene scene, nkscene_material_id material) {
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (owner)
        owner->destroy_material({material.value});
}

nkscene_result NKS_CALL nkscene_geometry_set_data(nkscene_scene scene, nkscene_geometry_id geometry,
                                                  const nkscene_geometry_data *data) {
    // The same validation and payload as creation, so replacing data cannot drift from creating it.
    nkscene::PreparedGeometryData prepared;
    const auto result = nkscene::prepare_geometry_data(data, prepared);
    if (result != NKS_OK)
        return result;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (!owner)
        return NKS_ERROR_INVALID_HANDLE;
    if (!owner->geometry_store().find({geometry.value}))
        return NKS_ERROR_STALE_ID;
    auto &resource = owner->geometry_store().create({geometry.value});
    resource.replace_data(std::move(prepared.payload), prepared.bounds, std::move(prepared.subelements));
    owner->publish();
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_material_set_data(nkscene_scene scene, nkscene_material_id material,
                                                  const nkscene_material_data *data) {
    if (!data || data->struct_size < sizeof(nkscene_material_data))
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (!owner)
        return NKS_ERROR_INVALID_HANDLE;
    if (!owner->material_store().find({material.value}))
        return NKS_ERROR_STALE_ID;
    auto &resource = owner->material_store().create({material.value});
    auto &material_state = resource.edit_state();
    std::copy(std::begin(data->base_color), std::end(data->base_color),
              material_state.base_color.begin());
    material_state.opacity = data->opacity;
    material_state.flags = data->flags;
    material_state.metallic = data->metallic;
    material_state.roughness = data->roughness;
    std::copy(std::begin(data->emissive), std::end(data->emissive),
              material_state.emissive.begin());
    material_state.alpha_cutoff = data->alpha_cutoff;
    material_state.alpha_mode = static_cast<nkscene::AlphaMode>(
        data->alpha_mode == 0 ? static_cast<std::uint32_t>(NKS_MATERIAL_ALPHA_OPAQUE)
                              : data->alpha_mode);
    material_state.base_color_texture = {data->base_color_texture.value};
    material_state.metallic_roughness_texture = {data->metallic_roughness_texture.value};
    material_state.normal_texture = {data->normal_texture.value};
    material_state.emissive_texture = {data->emissive_texture.value};
    material_state.occlusion_texture = {data->occlusion_texture.value};
    material_state.sampler = {data->sampler.value};
    const nkscene::TextureId textures[] = {
        material_state.base_color_texture, material_state.metallic_roughness_texture,
        material_state.normal_texture, material_state.emissive_texture,
        material_state.occlusion_texture};
    for (const auto texture : textures)
        if (texture.valid() && !owner->texture_store().find(texture))
            return NKS_ERROR_STALE_ID;
    if (material_state.sampler.valid() && !owner->sampler_store().find(material_state.sampler))
        return NKS_ERROR_STALE_ID;
    owner->publish();
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_image_create(nkscene_scene scene, nkscene_image_id *out_image) {
    if (!out_image)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (!owner)
        return NKS_ERROR_INVALID_HANDLE;
    out_image->value = owner->create_image().value;
    return NKS_OK;
}

void NKS_CALL nkscene_image_destroy(nkscene_scene scene, nkscene_image_id image) {
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (owner)
        owner->destroy_image({image.value});
}

nkscene_result NKS_CALL nkscene_image_set_data(nkscene_scene scene, nkscene_image_id image,
                                               const nkscene_image_data *data) {
    if (!data || data->struct_size < sizeof(nkscene_image_data) || !data->width || !data->height ||
        !nkscene::image_format_size(data->format) || (data->data_size != 0 && !data->data))
        return NKS_ERROR_INVALID_ARGUMENT;
    const auto mip_count = data->mip_count == 0 ? 1u : data->mip_count;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (!owner)
        return NKS_ERROR_INVALID_HANDLE;
    auto *resource = owner->image_store().find({image.value});
    if (!resource)
        return NKS_ERROR_STALE_ID;
    resource = &owner->image_store().create({image.value});
    resource->width = data->width;
    resource->height = data->height;
    resource->format = static_cast<nkscene::ImageFormat>(data->format);
    resource->mip_count = mip_count;
    resource->data.resize(data->data_size);
    if (!resource->data.empty())
        std::memcpy(resource->data.data(), data->data, resource->data.size());
    owner->publish();
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_texture_create(nkscene_scene scene,
                                               nkscene_texture_id *out_texture) {
    if (!out_texture)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (!owner)
        return NKS_ERROR_INVALID_HANDLE;
    out_texture->value = owner->create_texture().value;
    return NKS_OK;
}

void NKS_CALL nkscene_texture_destroy(nkscene_scene scene, nkscene_texture_id texture) {
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (owner)
        owner->destroy_texture({texture.value});
}

nkscene_result NKS_CALL nkscene_texture_set_data(nkscene_scene scene, nkscene_texture_id texture,
                                                 const nkscene_texture_data *data) {
    if (!data || data->struct_size < sizeof(nkscene_texture_data))
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (!owner)
        return NKS_ERROR_INVALID_HANDLE;
    if (!owner->texture_store().find({texture.value}) ||
        (data->image.value && !owner->image_store().find({data->image.value})))
        return NKS_ERROR_STALE_ID;
    auto &resource = owner->texture_store().create({texture.value});
    resource.image = {data->image.value};
    owner->publish();
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_sampler_create(nkscene_scene scene,
                                               nkscene_sampler_id *out_sampler) {
    if (!out_sampler)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (!owner)
        return NKS_ERROR_INVALID_HANDLE;
    out_sampler->value = owner->create_sampler().value;
    return NKS_OK;
}

void NKS_CALL nkscene_sampler_destroy(nkscene_scene scene, nkscene_sampler_id sampler) {
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (owner)
        owner->destroy_sampler({sampler.value});
}

nkscene_result NKS_CALL nkscene_sampler_set_data(nkscene_scene scene, nkscene_sampler_id sampler,
                                                 const nkscene_sampler_data *data) {
    if (!data || data->struct_size < sizeof(nkscene_sampler_data) ||
        !nkscene::valid_sampler_filter(data->min_filter) ||
        !nkscene::valid_sampler_filter(data->mag_filter) ||
        !nkscene::valid_sampler_wrap(data->wrap_u) || !nkscene::valid_sampler_wrap(data->wrap_v) ||
        !nkscene::valid_sampler_wrap(data->wrap_w) || data->max_anisotropy < 1.0f)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (!owner)
        return NKS_ERROR_INVALID_HANDLE;
    if (!owner->sampler_store().find({sampler.value}))
        return NKS_ERROR_STALE_ID;
    auto &resource = owner->sampler_store().create({sampler.value});
    resource.min_filter = static_cast<nkscene::SamplerFilter>(data->min_filter);
    resource.mag_filter = static_cast<nkscene::SamplerFilter>(data->mag_filter);
    resource.wrap_u = static_cast<nkscene::SamplerWrap>(data->wrap_u);
    resource.wrap_v = static_cast<nkscene::SamplerWrap>(data->wrap_v);
    resource.wrap_w = static_cast<nkscene::SamplerWrap>(data->wrap_w);
    resource.max_anisotropy = data->max_anisotropy;
    owner->publish();
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_camera_create(nkscene_scene scene, nkscene_camera_id *out_camera) {
    if (!out_camera)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (!owner)
        return NKS_ERROR_INVALID_HANDLE;
    out_camera->value = owner->create_camera().value;
    return NKS_OK;
}

void NKS_CALL nkscene_camera_destroy(nkscene_scene scene, nkscene_camera_id camera) {
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (owner)
        owner->destroy_camera({camera.value});
}

nkscene_result NKS_CALL nkscene_camera_set_data(nkscene_scene scene, nkscene_camera_id camera,
                                                const nkscene_camera_data *data) {
    if (!data || data->struct_size < sizeof(nkscene_camera_data) ||
        (data->projection != NKS_CAMERA_PERSPECTIVE &&
         data->projection != NKS_CAMERA_ORTHOGRAPHIC) ||
        data->near_plane <= 0.0f || data->far_plane <= data->near_plane ||
        (data->projection == NKS_CAMERA_PERSPECTIVE && data->fov_y <= 0.0f) ||
        (data->projection == NKS_CAMERA_ORTHOGRAPHIC && data->orthographic_height <= 0.0f) ||
        data->aspect_ratio < 0.0f)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (!owner)
        return NKS_ERROR_INVALID_HANDLE;
    if (!owner->camera_store().find({camera.value}))
        return NKS_ERROR_STALE_ID;
    auto &resource = owner->camera_store().create({camera.value});
    resource.projection = static_cast<nkscene::CameraProjection>(data->projection);
    resource.fov_y = data->fov_y;
    resource.orthographic_height = data->orthographic_height;
    resource.near_plane = data->near_plane;
    resource.far_plane = data->far_plane;
    resource.aspect_ratio = data->aspect_ratio;
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_light_create(nkscene_scene scene, nkscene_light_id *out_light) {
    if (!out_light)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (!owner)
        return NKS_ERROR_INVALID_HANDLE;
    out_light->value = owner->create_light().value;
    owner->publish();
    return NKS_OK;
}

void NKS_CALL nkscene_light_destroy(nkscene_scene scene, nkscene_light_id light) {
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (owner) {
        owner->destroy_light({light.value});
        owner->publish();
    }
}

nkscene_result NKS_CALL nkscene_light_set_data(nkscene_scene scene, nkscene_light_id light,
                                               const nkscene_light_data *data) {
    if (!data || data->struct_size < sizeof(nkscene_light_data) ||
        (data->type != NKS_LIGHT_DIRECTIONAL && data->type != NKS_LIGHT_POINT &&
         data->type != NKS_LIGHT_SPOT) ||
        data->intensity < 0.0f || data->range <= 0.0f || data->inner_cone_angle < 0.0f ||
        data->outer_cone_angle < data->inner_cone_angle)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (!owner)
        return NKS_ERROR_INVALID_HANDLE;
    if (!owner->light_store().find({light.value}))
        return NKS_ERROR_STALE_ID;
    auto &resource = owner->light_store().create({light.value});
    resource.type = static_cast<nkscene::LightType>(data->type);
    std::copy(std::begin(data->color), std::end(data->color), resource.color.begin());
    resource.intensity = data->intensity;
    resource.range = data->range;
    resource.inner_cone_angle = data->inner_cone_angle;
    resource.outer_cone_angle = data->outer_cone_angle;
    owner->publish();
    return NKS_OK;
}

} // extern "C"
