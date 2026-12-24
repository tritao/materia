#include "gpu_executor_internal.hpp"
#include "scene_shader_sources.hpp"
#if NKSCENE_REPEAT_BENCHMARK
#include "../bench/indirect.hpp"
#include "../bench/visibility.hpp"
#include "../bench/prepass.hpp"
#include "../bench/resident.hpp"
#include "../bench/gather.hpp"
#endif
#include "section_contours.hpp"
#include "surface_lod.hpp"
#include "stroke_occlusion.hpp"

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
#include <map>
#include <numeric>
#include <optional>
#include <string>
#include <thread>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

namespace nkscene {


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
    const auto append = [&](const SceneNode &node) {
        if (!node.light.valid())
            return;
        const auto *light = snapshot.find_light(node.light);
        if (!light)
            return;
        const auto &matrix = node.world_transform.transform.matrix;
        std::array<float, 3> travel{-matrix[0], -matrix[1], -matrix[2]};
        const auto length = std::sqrt(travel[0] * travel[0] + travel[1] * travel[1] +
                                      travel[2] * travel[2]);
        if (length <= 1.0e-6f || !std::isfinite(length))
            return;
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
    };
#if NKSCENE_REPEAT_BENCHMARK
    if (render_internal::reference_lighting) {
        for (const auto &node : snapshot.nodes()) {
            if (count == LightingUniformData::max_lights) break;
            append(node);
        }
    } else
#endif
    for (const auto *node : snapshot.light_nodes()) {
        if (count == LightingUniformData::max_lights) break;
        append(*node);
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

// A batch shares a draw. Keep the whole batch when even one instance is
// resolvable. Exact picks, section cuts and inspection views use all geometry.
void prepare_display_detail(GpuExecutorState &state, const RenderPlan &plan,
                            const SceneSnapshot &snapshot, bool enabled) {
#if NKSCENE_REPEAT_BENCHMARK
    if (render_internal::reference_display) enabled = false;
    const bool occlusion = !render_internal::reference_occlusion;
#else
    constexpr bool occlusion = true;
#endif
    const bool filter = enabled && plan.camera().enabled && !plan.full_detail() &&
                        plan.clip_planes().empty();
    const auto &projection = plan.view_projection();
    const bool affine = projection[3] == 0 && projection[7] == 0 && projection[11] == 0;
    constexpr double threshold = 0.9; // Conservative diameter in framebuffer pixels.
    // Shortlist a bounded number of large surfaces using the scale already
    // computed for display detail. Ranking affects savings only, never visibility.
    struct Candidate {
        double score = 0;
        const InstanceData *record = nullptr;
        const GeometryPayload *mesh = nullptr;
    };
    std::array<Candidate, 8> candidates{};
    auto smallest_candidate = candidates.begin();
    const auto opaque = [&](const auto &batch) {
        const auto *material = snapshot.find_material(batch.key.material);
        return material && material_in_surface_buffer(*material->state);
    };
    for (auto &batch : state.draw_order()) {
        batch.skip_display = false;
        batch.display_stroke_elements = 0;
        batch.stroke_first = 0;
        batch.stroke_count = static_cast<std::uint32_t>(batch.records.size());
        if (batch.records.empty()) continue;
        const auto found = state.geometry_resources.find(batch.key.geometry);
        if (found == state.geometry_resources.end()) continue;
        const auto &gpu = found->second;
        batch.display_stroke_elements = gpu.stroke_element_count;
        if (!filter) continue;
        const auto *resource = snapshot.find_geometry(batch.key.geometry);
        if (!resource || !resource->bounds.valid) continue;
        const auto &bounds = resource->bounds;
        const double diameter = render_internal::local_diameter(bounds);
        if (!std::isfinite(diameter)) continue;
        const double smallest = gpu.edges.empty() ? diameter : std::min(diameter, gpu.edges.back().diameter);
        double scale = 0;
        const auto &first = batch.records.front().transform;
        for (const auto &record : batch.records) {
            // Copies with the same linear transform have identical scale in an orthographic view.
            if (affine && &record != &batch.records.front() &&
                std::equal(first.begin(), first.begin() + 12, record.transform.begin())) continue;
            const auto pixels = render_internal::surface_lod_pixel_scale(bounds, projection,
                record.transform, state.viewport_width, state.viewport_height, 0);
            scale = std::max(scale, pixels);
            if (scale * smallest >= threshold) break;
        }
        if (!(scale > 0) || !std::isfinite(scale)) continue;
        const auto end = std::partition_point(gpu.edges.begin(), gpu.edges.end(),
            [scale](const auto &edge) { return edge.diameter * scale >= threshold; });
        if (end != gpu.edges.end())
            batch.display_stroke_elements = end == gpu.edges.begin() ? 0 :
                std::prev(end)->end_segment * stroke_corners.size();
        batch.skip_display = diameter * scale < threshold && !batch.display_stroke_elements;
        if (occlusion && gpu.simple_occluder && diameter * scale > 100) {
            const auto &lo = bounds.minimum, &hi = bounds.maximum;
            const double x = hi[0]-lo[0], y = hi[1]-lo[1], z = hi[2]-lo[2];
            const double score = (x*y + y*z + z*x) * scale * scale;
            if (score > smallest_candidate->score && opaque(batch)) {
                *smallest_candidate = {score, &batch.records.front(), resource->payload.get()};
                smallest_candidate = std::min_element(candidates.begin(), candidates.end(),
                    [](const auto &a, const auto &b) { return a.score < b.score; });
            }
        }
    }
    render_internal::StrokeOcclusion coverage(projection, state.viewport_width, state.viewport_height);
    for (const auto &candidate : candidates)
        if (candidate.record) coverage.add(candidate.record->transform, *candidate.mesh);
    if (coverage.empty()) return;
    for (auto &batch : state.draw_order()) {
        // Avoid projecting tiny draws whose submission costs less than the test.
        if (batch.display_stroke_elements * std::uint64_t(batch.stroke_count) < 32 * stroke_corners.size() ||
            !opaque(batch)) continue;
        const auto &bounds = state.geometry_resources.at(batch.key.geometry).face_stroke_bounds;
        if (!bounds.valid) continue;
        // Trim only covered ends. Interior gaps cost less than splitting the
        // draw or rewriting the instance buffer shared with other passes.
        auto end = batch.stroke_count;
        while (batch.stroke_first < end && coverage.hidden(batch.records[batch.stroke_first].transform, bounds))
            ++batch.stroke_first;
        while (end > batch.stroke_first + 1 && coverage.hidden(batch.records[end-1].transform, bounds))
            --end;
        batch.stroke_count = end - batch.stroke_first;
        if (!batch.stroke_count) batch.display_stroke_elements = 0;
    }
}

bool GpuExecutorState::in_surface_buffer(const SceneSnapshot &snapshot, const BatchGpu &batch) {
    const auto *material = snapshot.find_material(batch.key.material);
    return !batch.skip_display && (!material || material_in_surface_buffer(*material->state));
}

/* Whether passes may join their draws this frame. */
static bool may_merge(GpuExecutorState &state) {
#if NKSCENE_REPEAT_BENCHMARK
    // These modes replace the draws with their own.
    if (bench::Visibility::active || bench::Resident::active || bench::Indirect::active || bench::Prepass::active)
        return false;
#endif
    return state.merges_draws();
}

/* The command for one draw from the start of its buffers, or nothing when an offset is not a whole element. */
static std::optional<DrawCommand> draw_command(const BufferPages::Slice &indices, std::uint32_t index_count,
                                               const BufferPages::Slice &vertices, std::uint32_t stride,
                                               const GpuExecutorState::BatchGpu &batch, std::uint32_t first_instance,
                                               std::uint32_t instance_count) {
    if (vertices.offset() % stride || batch.instance_offset() % instance_stride) return std::nullopt;
    return DrawCommand{index_count, instance_count,
                       indices.offset() / static_cast<std::uint32_t>(sizeof(std::uint32_t)),
                       static_cast<std::int32_t>(vertices.offset() / stride),
                       batch.instance_offset() / instance_stride + first_instance};
}

static GpuExecutorState::StrokeDraw resolve_stroke_draw(const GpuExecutorState &state, const RenderPlan &plan,
                                                        const SceneSnapshot &snapshot,
                                                        const GpuExecutorState::BatchGpu &batch) {
    const auto geometry = state.geometry_resources.find(batch.key.geometry);
    if (geometry == state.geometry_resources.end() || !geometry->second.stroke_buffer ||
        !batch.display_stroke_elements)
        return {};
    // An object with no alpha shows nothing, edges included.
    const auto *material = snapshot.find_material(batch.key.material);
    if (material && material_is_invisible(*material->state))
        return {};
    return {&batch, &geometry->second, stroke_color_for(plan, material), batch.stroke_first, batch.stroke_count,
            material && !material_in_surface_buffer(*material->state)};
}

bool prepare_stroke_runs(GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot) {
    auto &merge = state.merging.strokes;
    merge.clear();
    if (!may_merge(state) || !indexed_strokes())
        return false;
    for (const auto &batch : state.draw_order()) {
        auto draw = resolve_stroke_draw(state, plan, snapshot, batch);
        if (!draw.batch) continue;
        bool expressed = true;
        state.for_each_shown(snapshot, batch, draw.first_instance, draw.instance_count, [&](auto first, auto count) {
            draw.first_instance = first;
            draw.instance_count = count;
            const auto command = draw_command(state.stroke_indices, batch.display_stroke_elements,
                                              draw.geometry->stroke_buffer, stroke_vertex_stride, batch, first, count);
            if (!command) {
                expressed = false;
                return;
            }
            merge.add(draw, &*command, [](const auto &left, const auto &right) {
                return left.color == right.color && left.by_depth == right.by_depth &&
                       left.geometry->stroke_buffer.handle().id == right.geometry->stroke_buffer.handle().id &&
                       left.batch->instance_buffer().id == right.batch->instance_buffer().id;
            });
        });
        if (!expressed) return false;
    }
    return merge.upload(state.renderer);
}

bool draw_stroke_batches(GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                         std::uint32_t samples, GpuExecutionStats &stats, bool merged) {
    if (!frame_has_strokes(state))
        return true;
    // Strokes have no depth test; without this frame's visible-surface buffer they would show hidden edges.
    if (!state.surface_buffer_ready)
        return set_failure(state, stats, NKGPU_ERROR_WRONG_STATE);
    if (!ensure_stroke_pipeline(state, stats, samples, indexed_strokes()))
        return false;
    const auto &pipelines = state.pipelines[pipeline_slot(samples)];
    const auto &stroke_pipeline = indexed_strokes() ? pipelines.indexed_stroke : pipelines.stroke;
    const auto width = std::max(state.viewport_width, 1u);
    const auto height = std::max(state.viewport_height, 1u);
    StrokeUniformData viewport{{static_cast<float>(width), static_cast<float>(height), 0.85f, 0.0f}};
    const auto clip_data = clip_uniform_data(plan);
    bool globals_bound = false;
    // A merged run binds whole buffers: its commands say where in them each draw starts.
    const auto bind = [&](const GpuExecutorState::StrokeDraw &stroke) -> nkgpu_result {
        nkgpu_result result = NKGPU_OK;
        if (!globals_bound) {
            if ((result = nkgpu_apply_pipeline(state.renderer, stroke_pipeline)) != NKGPU_OK ||
                (indexed_strokes() && (result = nkgpu_apply_index_buffer(state.renderer,
                    state.stroke_indices.handle(),
#if NKSCENE_REPEAT_BENCHMARK
                    bench::Indirect::active ? 0 :
#endif
                    merged ? 0 : state.stroke_indices.offset())) != NKGPU_OK) ||
                (result = nkgpu_apply_uniform_data(state.renderer, 1,
                    reinterpret_cast<const std::uint8_t *>(plan.view_projection().data()),
                    sizeof(float) * 16)) != NKGPU_OK ||
                (result = nkgpu_apply_uniform_data(state.renderer, 2,
                    reinterpret_cast<const std::uint8_t *>(&clip_data), sizeof(clip_data))) != NKGPU_OK)
                return result;
#if NKSCENE_REPEAT_BENCHMARK
            if (auto *device = bench::Visibility::device())
                if ((result = nkgpu_apply_storage_buffer(state.renderer, 3, device->mask.buffer)) != NKGPU_OK)
                    return result;
            if (const auto *mask = bench::Indirect::vertex_mask())
                if ((result = nkgpu_apply_storage_buffer(state.renderer, 3, mask->buffer)) != NKGPU_OK)
                    return result;
#endif
            globals_bound = true;
        }
#if NKSCENE_REPEAT_BENCHMARK
        const auto *material = snapshot.find_material(stroke.batch->key.material);
        if (auto *device = bench::Visibility::device())
            viewport.viewport_width_height_half_width[3] = device->enabled && material &&
                material_in_surface_buffer(*material->state) && stroke.geometry->face_stroke_bounds.valid;
        if (bench::Indirect::vertex_mask())
            viewport.viewport_width_height_half_width[3] = material && material_in_surface_buffer(*material->state);
#endif
        if ((result = nkgpu_apply_uniform_data(state.renderer, 3,
                reinterpret_cast<const std::uint8_t *>(&viewport), sizeof(viewport))) != NKGPU_OK ||
            (result = apply_stroke_surfaces(state, plan, stroke.by_depth)) != NKGPU_OK ||
            (result = nkgpu_apply_uniform_data(state.renderer, 0,
                reinterpret_cast<const std::uint8_t *>(stroke.color.data()), sizeof(stroke.color))) != NKGPU_OK)
            return result;
        const auto &vertices = stroke.geometry->stroke_buffer;
        return nkgpu_apply_vertex_buffer(state.renderer, 0, vertices.handle(), merged ? 0 : vertices.offset());
    };
    if (merged) {
        const auto &merge = state.merging.strokes;
        for (const auto &run : merge.runs()) {
            const auto strokes = merge.draws(run);
            auto result = bind(strokes.front());
            if (result == NKGPU_OK)
                result = nkgpu_apply_vertex_buffer(state.renderer, 1, strokes.front().batch->instance_buffer(), 0);
            if (result == NKGPU_OK)
                result = merge.submit(state.renderer, run);
            if (result != NKGPU_OK)
                return set_failure(state, stats, result);
            if (state.capture_profiler)
                for (const auto &stroke : strokes)
                    state.capture_profiler->triangles(stroke.batch->display_stroke_elements, stroke.instance_count);
            ++stats.draw_calls;
        }
        return true;
    }
    struct Shown {
        std::uint32_t first, count;
    };
    std::vector<Shown> shown;
    for (const auto &batch : state.draw_order()) {
        const auto stroke = resolve_stroke_draw(state, plan, snapshot, batch);
        if (!stroke.batch)
            continue;
        shown.clear();
        state.for_each_shown(snapshot, batch, stroke.first_instance, stroke.instance_count,
                             [&](auto first, auto count) { shown.push_back({first, count}); });
        if (shown.empty()) continue;
#if NKSCENE_REPEAT_BENCHMARK
        const auto *material = snapshot.find_material(batch.key.material);
        auto *visibility = bench::Visibility::active;
        const bool filtered = visibility && !visibility->gpu && visibility->enabled && stroke.geometry->face_stroke_bounds.valid &&
                              material && material_in_surface_buffer(*material->state);
        if (filtered) {
            visibility->filter(plan, batch, &stroke.geometry->face_stroke_bounds);
            if (visibility->runs.empty()) continue;
        }
#endif
        auto result = bind(stroke);
#if NKSCENE_REPEAT_BENCHMARK
        if (!batch.resident_slots.empty()) {
            const auto draw = [&](uint32_t first, uint32_t count) {
                if (result == NKGPU_OK)
                    result = bench::Resident::draw(state, batch, first, count, batch.display_stroke_elements, &stats);
            };
            if (filtered) {
                for (const auto &run : visibility->runs) draw(run.start,run.count);
            } else draw(batch.stroke_first,batch.stroke_count);
            if (result != NKGPU_OK) return set_failure(state, stats, result);
            continue;
        }
        if (filtered) {
            for (const auto &run : visibility->runs) {
                if (result == NKGPU_OK)
                    result = nkgpu_apply_vertex_buffer(state.renderer, 1, batch.instance_buffer(),
                        batch.instance_offset() + run.start * instance_stride);
                if (result == NKGPU_OK)
                    result = nkgpu_draw(state.renderer, 0, batch.display_stroke_elements, run.count);
                if (result != NKGPU_OK) return set_failure(state, stats, result);
                if (state.capture_profiler) state.capture_profiler->triangles(batch.display_stroke_elements, run.count);
                ++stats.draw_calls;
            }
            continue;
        }
        if (auto *compact = bench::Indirect::active) {
            if (result == NKGPU_OK) result = compact->draw(&batch - state.batches.data());
            if (state.capture_profiler)
                state.capture_profiler->triangles(batch.display_stroke_elements, batch.stroke_count);
            ++stats.draw_calls;
        } else
#endif
        for (const auto &run : shown) {
            if (result == NKGPU_OK)
                result = nkgpu_apply_vertex_buffer(state.renderer, 1, batch.instance_buffer(),
                    batch.instance_offset() + run.first * instance_stride);
            if (result == NKGPU_OK)
                result = nkgpu_draw(state.renderer, 0, batch.display_stroke_elements, run.count);
            if (state.capture_profiler) state.capture_profiler->triangles(batch.display_stroke_elements, run.count);
            ++stats.draw_calls;
        }
        if (result != NKGPU_OK)
            return set_failure(state, stats, result);
    }
    return true;
}

/* Makes the surface pipelines the scene's batches need, before a frame begins. */

#include "section_caps.hpp"
#include "section_contour_gpu.hpp"

bool prepare_caps_pass(GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                       unsigned width, unsigned height, unsigned samples, bool picking, GpuExecutionStats &stats) {
    return prepare_caps(state, plan, snapshot, width, height, samples, picking, stats);
}
nkgpu_result draw_caps_pass(GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                            const LightingUniformData &lighting, unsigned samples, bool picking,
                            bool visible_surfaces, GpuExecutionStats &stats) {
    return draw_caps(state, plan, snapshot, lighting, samples, picking, visible_surfaces, stats);
}
bool prepare_contours_pass(GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                           unsigned samples, GpuExecutionStats &stats) {
    return prepare_contours(state, plan, snapshot, samples, stats);
}
bool draw_contours_pass(GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                        unsigned samples, GpuExecutionStats &stats) {
    return draw_contours(state, plan, snapshot, samples, stats);
}

/* The coarser index list one batch may use at its projected size, or null for the original triangles. */
static const GpuExecutorState::GeometryGpu::Lod *
choose_surface_lod(const GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                   const GpuExecutorState::BatchGpu &batch, const GpuExecutorState::GeometryGpu &geometry,
                   const MaterialResource *material) {
    if (plan.full_detail() || !plan.clip_planes().empty() ||
        geometry.lods.empty() || !material) return nullptr;
    const auto &s = *material->state;
    if (s.alpha_mode != AlphaMode::Opaque || s.base_color[3]*s.opacity < 1.0f ||
        s.base_color_texture.valid() || s.metallic_roughness_texture.valid() ||
        s.normal_texture.valid() || s.emissive_texture.valid() || s.occlusion_texture.valid()) return nullptr;
    const auto *resource = snapshot.find_geometry(batch.key.geometry);
    if (!resource) return nullptr;
    float radius = 0;
    for (const auto &level : geometry.lods) radius = std::max(radius, level.error);
    double scale = 0;
    const auto &projection = plan.view_projection();
    const bool affine = projection[3] == 0 && projection[7] == 0 && projection[11] == 0;
    const auto &first = batch.records.front().transform;
    // One level for the entire existing instance group: the largest
    // projected instance controls quality, with no camera-time uploads.
    for (const auto &record : batch.records) {
        if (affine && &record != &batch.records.front() &&
            std::equal(first.begin(), first.begin() + 12, record.transform.begin())) continue;
        const auto projected = render_internal::surface_lod_pixel_scale(resource->bounds,
            plan.view_projection(), record.transform, state.viewport_width, state.viewport_height, radius);
        if (!std::isfinite(projected)) return nullptr;
        scale = std::max(scale, projected);
    }
    for (auto level = geometry.lods.rbegin(); level != geometry.lods.rend(); ++level)
        if (level->error * scale <= render_internal::surface_lod_pixel_error) return &*level;
    return nullptr;
}

static GpuExecutorState::SurfaceDraw resolve_surface_draw(const GpuExecutorState &state, const RenderPlan &plan,
                                                          const SceneSnapshot &snapshot,
                                                          const GpuExecutorState::BatchGpu &batch,
                                                          std::uint32_t samples, bool blended, bool image_lod) {
    GpuExecutorState::SurfaceDraw draw{&batch};
    draw.instance_count = static_cast<std::uint32_t>(batch.instances.size());
    const auto geometry = state.geometry_resources.find(batch.key.geometry);
    if (geometry == state.geometry_resources.end() || !geometry->second.buffer)
        return draw;
    draw.geometry = &geometry->second;
    draw.original_count = geometry->second.indexed ? geometry->second.index_count : geometry->second.vertex_count;
    if (image_lod && !blended)
        draw.lod = choose_surface_lod(state, plan, snapshot, batch, geometry->second,
                                      snapshot.find_material(batch.key.material));
    draw.element_count = draw.lod ? draw.lod->index_count : draw.original_count;
    draw.indexed = draw.lod || geometry->second.indexed;
    const auto &set = state.pipelines[pipeline_slot(samples)];
    draw.pipeline = blended ? (draw.indexed ? set.indexed_blend : set.blend)
                            : (draw.indexed ? set.indexed : set.surface);
    return draw;
}

bool prepare_surface_runs(GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                          std::uint32_t samples) {
    auto &merge = state.merging.surfaces;
    merge.clear();
    if (!may_merge(state))
        return false;
    for (const auto &batch : state.draw_order()) {
        if (batch.skip_display || batch.instances.empty()) continue;
        const auto *material = snapshot.find_material(batch.key.material);
        if (material && material_is_blended(*material->state)) continue;
        auto draw = resolve_surface_draw(state, plan, snapshot, batch, samples, false, true);
        if (!draw.element_count) continue;
        state.for_each_shown(snapshot, batch, 0, draw.instance_count, [&](auto first, auto count) {
            draw.first_instance = first;
            draw.instance_count = count;
            std::optional<DrawCommand> command;
            if (draw.indexed)
                command = draw_command(draw.indices(), draw.element_count, draw.geometry->buffer, vertex_stride, batch,
                                       first, count);
            merge.add(draw, command ? &*command : nullptr, [](const auto &left, const auto &right) {
                return left.pipeline.id == right.pipeline.id && left.batch->key.material == right.batch->key.material &&
                       left.geometry->buffer.handle().id == right.geometry->buffer.handle().id &&
                       left.indices().handle().id == right.indices().handle().id &&
                       left.batch->instance_buffer().id == right.batch->instance_buffer().id;
            });
        });
    }
    return merge.upload(state.renderer);
}

nkgpu_result draw_surfaces(GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                           const ClipUniformData &clip_data, const LightingUniformData &lighting_data,
                           std::uint32_t samples, GpuExecutionStats &stats, bool image_lod, bool merged) {
    nkgpu_pipeline active_pipeline{};
    // `at_page_start` binds whole buffers, for draws whose commands say where in them they start.
    const auto bind = [&](const GpuExecutorState::SurfaceDraw &surface, std::size_t first_instance,
                          bool at_page_start) -> nkgpu_result {
        const auto &batch = *surface.batch;
        const auto *material = snapshot.find_material(batch.key.material);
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
        if (active_pipeline.id != surface.pipeline.id) {
            if ((result = nkgpu_apply_pipeline(state.renderer, surface.pipeline)) != NKGPU_OK ||
                (result = nkgpu_apply_uniform_data(state.renderer, 1,
                    reinterpret_cast<const std::uint8_t *>(plan.view_projection().data()), sizeof(float) * 16)) != NKGPU_OK ||
                (result = nkgpu_apply_uniform_data(state.renderer, 3,
                    reinterpret_cast<const std::uint8_t *>(&lighting_data), sizeof(lighting_data))) != NKGPU_OK ||
                (result = nkgpu_apply_uniform_data(state.renderer, 2,
                    reinterpret_cast<const std::uint8_t *>(&clip_data), sizeof(clip_data))) != NKGPU_OK)
                return result;
            active_pipeline = surface.pipeline;
        }
#if NKSCENE_REPEAT_BENCHMARK
        if (auto *device = bench::Visibility::device()) {
            const bool eligible = device->can_filter_surface(state, material, *surface.geometry, samples);
            const float config[4] = {eligible ? float(device->tiles) : 0.f};
            if ((result = nkgpu_apply_storage_buffer(state.renderer, 6, device->mask.buffer)) != NKGPU_OK ||
                (result = nkgpu_apply_uniform_data(state.renderer, 4, reinterpret_cast<const uint8_t *>(config),
                                                    sizeof(config))) != NKGPU_OK) return result;
        }
#endif
        if ((result = nkgpu_apply_vertex_buffer(state.renderer, 0, surface.geometry->buffer.handle(), at_page_start ? 0 : surface.geometry->buffer.offset())) !=
                NKGPU_OK ||
            (surface.indexed &&
             (result = nkgpu_apply_index_buffer(state.renderer, surface.indices().handle(),
                                                at_page_start ? 0 : surface.indices().offset())) != NKGPU_OK) ||
            (result = nkgpu_apply_vertex_buffer(
                 state.renderer, 1, batch.instance_buffer(),
                 at_page_start ? 0 : batch.instance_offset() + static_cast<std::uint32_t>(first_instance * instance_stride))) != NKGPU_OK ||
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
                 sizeof(material_data))) != NKGPU_OK)
            return result;
        return NKGPU_OK;
    };
    const auto draw_resolved = [&](const GpuExecutorState::SurfaceDraw &surface, std::size_t first_instance,
                                   std::size_t instance_count) -> nkgpu_result {
        const auto *lod = surface.lod;
        const auto element_count = surface.element_count, original_count = surface.original_count;
        auto result = bind(surface, first_instance, false);
        if (result != NKGPU_OK)
            return result;
#if NKSCENE_REPEAT_BENCHMARK
        const auto &batch = *surface.batch;
        if (!batch.resident_slots.empty()) {
            if (lod && state.capture_profiler)
                state.capture_profiler->surfaceLod(original_count, element_count, instance_count);
            return bench::Resident::draw(state, batch, first_instance, instance_count, element_count, &stats);
        }
#endif
        if ((result = nkgpu_draw(state.renderer, 0, element_count,
                                 static_cast<std::uint32_t>(instance_count))) != NKGPU_OK)
            return result;
        if (state.capture_profiler) state.capture_profiler->triangles(element_count, instance_count);
#if NKSCENE_REPEAT_BENCHMARK
        if (lod && surface.geometry->stroke_element_count)
            render_internal::cad_triangles_saved += std::uint64_t(original_count-element_count)/3 * instance_count;
#endif
        if (lod && state.capture_profiler) state.capture_profiler->surfaceLod(original_count, element_count, instance_count);
        ++stats.draw_calls;
        return NKGPU_OK;
    };
    const auto draw = [&](const auto &batch, std::size_t first_instance, std::size_t instance_count,
                          bool blended) -> nkgpu_result {
        const auto surface = resolve_surface_draw(state, plan, snapshot, batch, samples, blended, image_lod);
        return surface.element_count ? draw_resolved(surface, first_instance, instance_count) : NKGPU_OK;
    };
    const auto draw_run = [&](const auto &run) -> nkgpu_result {
        const auto &merge = state.merging.surfaces;
        const auto surfaces = merge.draws(run);
        if (!run.merged)
            return draw_resolved(surfaces.front(), surfaces.front().first_instance, surfaces.front().instance_count);
        auto result = bind(surfaces.front(), 0, true);
        if (result == NKGPU_OK)
            result = merge.submit(state.renderer, run);
        if (result != NKGPU_OK)
            return result;
        if (state.capture_profiler)
            for (const auto &surface : surfaces) {
                const auto instances = surface.instance_count;
                state.capture_profiler->triangles(surface.element_count, instances);
                if (surface.lod)
                    state.capture_profiler->surfaceLod(surface.original_count, surface.element_count, instances);
            }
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
    if (merged)
        for (const auto &run : state.merging.surfaces.runs())
            if (const auto result = draw_run(run); result != NKGPU_OK)
                return result;
    for (const auto &[key, index] : state.batch_by_key) {
        const auto &batch = state.batches[index];
        if (batch.skip_display) continue;
        const auto *material = snapshot.find_material(batch.key.material);
        if (!material || !material_is_blended(*material->state)) {
            if (merged) continue;
#if NKSCENE_REPEAT_BENCHMARK
            auto *visibility = bench::Visibility::active;
            if (visibility && !visibility->gpu && visibility->surfaces) {
                const auto geometry = state.geometry_resources.find(batch.key.geometry);
                if (geometry != state.geometry_resources.end() &&
                    visibility->can_filter_surface(state, material, geometry->second, samples)) {
                    visibility->filter(plan, batch, nullptr);
                    for (const auto &run : visibility->runs) {
                        const auto result = draw(batch, run.start, run.count, false);
                        if (result != NKGPU_OK) return result;
                    }
                    continue;
                }
            }
#endif
            nkgpu_result result = NKGPU_OK;
            state.for_each_shown(snapshot, batch, 0, static_cast<std::uint32_t>(batch.instances.size()),
                                 [&](auto first, auto count) {
                                     if (result == NKGPU_OK) result = draw(batch, first, count, false);
                                 });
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
    if(auto result=draw_caps_pass(state,plan,snapshot,lighting_data,samples,false,false,stats);result!=NKGPU_OK)return result;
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
static GpuExecutorState::PickDraw resolve_pick_draw(const GpuExecutorState &state, const SceneSnapshot &snapshot,
                                                    const GpuExecutorState::BatchGpu &batch, bool visible_surfaces) {
    if (visible_surfaces && batch.skip_display) return {};
    const auto *material = snapshot.find_material(batch.key.material);
    if (visible_surfaces && material && !material_in_surface_buffer(*material->state)) return {};
    const auto geometry = state.geometry_resources.find(batch.key.geometry);
    if (geometry == state.geometry_resources.end() || !geometry->second.pick_buffer ||
        !geometry->second.pick_vertex_count)
        return {};
    const auto &indices = geometry->second.visibility_indices;
    return {&batch, &geometry->second, visible_surfaces && indices ? &indices : nullptr,
            material && has_material_flag(material->state->flags, MaterialFlags::DoubleSided)};
}

/* The indices 0 to `count` - 1, or more. */
static void ensure_sequence(GpuExecutorState &state, std::size_t count) {
    auto &merging = state.merging;
    if (count <= merging.sequence_size) return;
    merging.sequence_size = std::bit_ceil(count);
    std::vector<std::uint32_t> values(merging.sequence_size);
    std::iota(values.begin(), values.end(), 0u);
    merging.sequence = state.indices.store(values);
}

static bool prepare_pick_runs(GpuExecutorState &state, const SceneSnapshot &snapshot, bool visible_surfaces) {
    auto &merge = visible_surfaces ? state.merging.visible : state.merging.picks;
    merge.clear();
    for (const auto &batch : state.draw_order()) {
        auto draw = resolve_pick_draw(state, snapshot, batch, visible_surfaces);
        if (!draw.batch || batch.instances.empty()) continue;
        if (!draw.indices) draw.indices = &state.merging.sequence;
        const auto command = draw_command(*draw.indices, draw.geometry->pick_vertex_count, draw.geometry->pick_buffer,
                                          pick_vertex_stride, batch, 0,
                                          static_cast<std::uint32_t>(batch.instances.size()));
        if (!command) return false;
        merge.add(draw, &*command, [](const auto &left, const auto &right) {
            return left.double_sided == right.double_sided &&
                   left.geometry->pick_buffer.handle().id == right.geometry->pick_buffer.handle().id &&
                   left.indices->handle().id == right.indices->handle().id &&
                   left.batch->instance_buffer().id == right.batch->instance_buffer().id;
        });
    }
    return merge.upload(state.renderer);
}

nkgpu_result render_pick_pass(GpuExecutorState &state, const RenderPlan &plan, const SceneSnapshot &snapshot,
                              std::uint32_t width, std::uint32_t height, GpuExecutionStats &stats,
                              bool visible_surfaces) {
    if (!ensure_pick_targets(state, width, height, stats))
        return state.last_result;
    const bool may_merge_picks = may_merge(state);
    std::size_t unindexed = 0;
    for (const auto &batch : state.draw_order()) {
        if (visible_surfaces && batch.skip_display) continue;
        const auto *material = snapshot.find_material(batch.key.material);
        if (visible_surfaces && material && !material_in_surface_buffer(*material->state)) continue;
        const auto *resource = snapshot.find_geometry(batch.key.geometry);
        if (resource && state.geometry_resources.contains(resource->id) &&
            !ensure_pick_geometry(state, *resource, stats)) return state.last_result;
        const auto geometry = state.geometry_resources.find(batch.key.geometry);
        if (geometry == state.geometry_resources.end() || !geometry->second.pick_buffer)
            continue;
        const auto element_count = geometry->second.pick_vertex_count;
        const bool indexed = visible_surfaces && geometry->second.visibility_indices;
        if (element_count && !ensure_pick_pipeline(state, stats, 0, indexed))
            return state.last_result;
        if (!indexed) unindexed = std::max<std::size_t>(unindexed, element_count);
    }
    if (may_merge_picks && unindexed) {
        if (!ensure_pick_pipeline(state, stats, 0, true)) return state.last_result;
        ensure_sequence(state, unindexed);
    }

#if NKSCENE_REPEAT_BENCHMARK
    auto *prepass = visible_surfaces ? bench::Prepass::active : nullptr;
    if (prepass) prepass->prepare(state, plan, snapshot);
#endif
    const auto indices = state.flush_pages(state.indices);
    if (indices != NKGPU_OK) return state.last_result = indices;
    const auto uploaded = state.flush_pages(state.picks);
    if (uploaded != NKGPU_OK) return state.last_result = uploaded;
    if(!prepare_caps_pass(state,plan,snapshot,width,height,1,true,stats))return state.last_result;
    const bool merged = may_merge_picks && prepare_pick_runs(state, snapshot, visible_surfaces);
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

#if NKSCENE_REPEAT_BENCHMARK
    if (auto *gather = bench::Gather::active) {
        result = gather->dispatch();
        if (result != NKGPU_OK) return fail_frame(result);
    }
#endif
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
    nkgpu_pipeline active_pipeline{};
    // A merged run binds whole buffers: its commands say where in them each draw starts.
    const auto bind = [&](const GpuExecutorState::PickDraw &draw) -> nkgpu_result {
        nkgpu_result result = NKGPU_OK;
        const auto pipeline = draw.indices ? state.visibility_pipeline : state.pick_pipeline;
        if (active_pipeline.id != pipeline.id) {
            if ((result = nkgpu_apply_pipeline(state.renderer, pipeline)) != NKGPU_OK ||
                (result = nkgpu_apply_uniform_data(state.renderer, 1,
                    reinterpret_cast<const std::uint8_t *>(plan.view_projection().data()), sizeof(float) * 16)) != NKGPU_OK ||
                (result = nkgpu_apply_uniform_data(state.renderer, 2,
                    reinterpret_cast<const std::uint8_t *>(&clip_data), sizeof(clip_data))) != NKGPU_OK)
                return result;
            active_pipeline = pipeline;
        }
        const PickOutputUniformData pick_output{
            {visible_surfaces ? 1.0f : 0.0f, draw.double_sided ? 1.0f : 0.0f, 0, 0}, surface_axis};
        const auto &vertices = draw.geometry->pick_buffer;
        if ((draw.indices && (result = nkgpu_apply_index_buffer(state.renderer, draw.indices->handle(),
                                                                merged ? 0 : draw.indices->offset())) != NKGPU_OK) ||
            (result = nkgpu_apply_uniform_data(state.renderer, 0,
                 reinterpret_cast<const std::uint8_t *>(&pick_output), sizeof(pick_output))) != NKGPU_OK)
            return result;
        return nkgpu_apply_vertex_buffer(state.renderer, 0, vertices.handle(), merged ? 0 : vertices.offset());
    };
    if (merged) {
        const auto &merge = visible_surfaces ? state.merging.visible : state.merging.picks;
        for (const auto &run : merge.runs()) {
            const auto draws = merge.draws(run);
            if ((result = bind(draws.front())) != NKGPU_OK ||
                (result = nkgpu_apply_vertex_buffer(state.renderer, 1, draws.front().batch->instance_buffer(), 0)) !=
                    NKGPU_OK ||
                (result = merge.submit(state.renderer, run)) != NKGPU_OK)
                return fail_frame(result);
            if (state.capture_profiler)
                for (const auto &draw : draws)
                    state.capture_profiler->triangles(draw.geometry->pick_vertex_count, draw.batch->instances.size());
        }
    } else for (const auto &batch : state.draw_order()) {
        const auto draw = resolve_pick_draw(state, snapshot, batch, visible_surfaces);
        if (!draw.batch)
            continue;
        const auto element_count = draw.geometry->pick_vertex_count;
#if NKSCENE_REPEAT_BENCHMARK
        const auto *runs = prepass && prepass->enabled && snapshot.find_material(batch.key.material) ?
            &prepass->ranges[&batch-state.batches.data()] : nullptr;
        if (runs && runs->empty()) continue;
#endif
        if ((result = bind(draw)) != NKGPU_OK)
            return fail_frame(result);
        const auto submit = [&](uint32_t first, uint32_t count) {
#if NKSCENE_REPEAT_BENCHMARK
            if (!batch.resident_slots.empty())
                return result = bench::Resident::draw(state, batch, first, count, element_count, nullptr);
#endif
            result = nkgpu_apply_vertex_buffer(state.renderer, 1, batch.instance_buffer(),
                                               batch.instance_offset()+first*instance_stride);
            if (result == NKGPU_OK) result = nkgpu_draw(state.renderer, 0, element_count, count);
            if (result == NKGPU_OK && state.capture_profiler)
                state.capture_profiler->triangles(element_count, count);
            return result;
        };
#if NKSCENE_REPEAT_BENCHMARK
        if (runs) {
            for (const auto &run : *runs)
                if (submit(run.first, run.count) != NKGPU_OK) return fail_frame(result);
            continue;
        }
#endif
        if (submit(0, static_cast<uint32_t>(batch.instances.size())) != NKGPU_OK)
            return fail_frame(result);
    }
    if((result=draw_caps_pass(state,plan,snapshot,LightingUniformData{},1,true,visible_surfaces,stats))!=NKGPU_OK)return fail_frame(result);
    if(state.capture_profiler)state.capture_profiler->pass("aoResolve");
    if ((result = nkgpu_end_pass(state.renderer)) != NKGPU_OK) {
        pass_active = false;
        if(state.capture_profiler)state.capture_profiler->pause();
        (void)nkgpu_end_frame(state.renderer);
        state.last_result = result;
        return result;
    }
    pass_active = false;
#if NKSCENE_REPEAT_BENCHMARK
    auto *visibility = bench::Visibility::active;
    if (visible_surfaces && visibility && visibility->enabled) {
        if (state.capture_profiler) state.capture_profiler->pass("visibility");
        result = visibility->mask.dispatch(state.pick_color);
        if (result != NKGPU_OK) return fail_frame(result);
    }
    if (visible_surfaces && bench::TileMask::active) {
        if (state.capture_profiler) state.capture_profiler->pass("tileMask");
        result = bench::TileMask::active->dispatch(state.pick_color);
        if (result == NKGPU_OK && bench::Indirect::active) {
            if (state.capture_profiler) state.capture_profiler->pass("compact");
            result = bench::Indirect::active->dispatch(state, plan);
        }
        if (result != NKGPU_OK) return fail_frame(result);
    }
#endif
    if(state.capture_profiler)state.capture_profiler->pause();
    if ((result = nkgpu_end_frame(state.renderer)) != NKGPU_OK) {
        state.last_result = result;
        return result;
    }
#if NKSCENE_REPEAT_BENCHMARK
    if (visible_surfaces && visibility && visibility->enabled && !visibility->gpu)
        return state.last_result = visibility->collect();
#endif
    return NKGPU_OK;
}

nkgpu_result wait_for_readback(nkgpu_renderer renderer, nkgpu_readback readback,
                               nkgpu_readback_info &info) {
    info = {};
    info.struct_size = sizeof(info);
    auto result = nkgpu_readback_query(renderer, readback, &info);
    if (result != NKGPU_OK || info.state != NKGPU_READBACK_PENDING)
        return result;

    // A full-site benchmark can take longer than the interactive readback budget.
    int timeout_seconds = 2;
#if NKSCENE_REPEAT_BENCHMARK
    if (std::getenv("NKSCENE_REPEAT_DIR")) timeout_seconds = 30;
#endif
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(timeout_seconds);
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
nkgpu_result read_back_pick_image(GpuExecutorState &state, nkgpu_image image, std::uint32_t width,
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
nkgpu_result begin_pick_readback(GpuExecutorState &state, nkgpu_image image, std::uint32_t x, std::uint32_t y,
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


} // namespace nkscene
