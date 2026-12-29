#include "surface_lod.hpp"
#include "../third_party/meshoptimizer/meshoptimizer.h"

#include <algorithm>
#include <cmath>
#include <limits>
#include <numeric>
#include <map>

namespace nkscene::render_internal {

// Only interior samples on a smooth run of the same edge may move.
// Lock endpoints, corners and junctions across all copies of a position.
using Point = std::array<float, 3>;
struct EdgeSample {
    unsigned degree = 0;
    std::uint32_t edge = 0;
    Point direction{};
    bool smooth = false;

    void add(const Point &from, const Point &to, std::uint32_t id) {
        Point delta{};
        for (unsigned i = 0; i < 3; ++i) delta[i] = to[i] - from[i];
        if (++degree == 1) {
            edge = id;
            direction = delta;
        } else if (degree == 2 && edge == id) {
            // Outgoing tangents must be within 30 degrees of opposite.
            const auto dot = std::inner_product(direction.begin(), direction.end(), delta.begin(), 0.0);
            const auto a = std::inner_product(direction.begin(), direction.end(), direction.begin(), 0.0);
            const auto b = std::inner_product(delta.begin(), delta.end(), delta.begin(), 0.0);
            smooth = dot < 0 && dot * dot > 0.75 * a * b;
        }
    }
};

std::vector<SurfaceLod> build_surface_lods(const float *positions, const float *normals,
    std::size_t vertex_count, std::size_t stride, std::span<const std::uint32_t> indices,
    std::span<const GeometryPayload::StrokeSegment> strokes) {
    std::vector<SurfaceLod> levels;
    const auto count = indices.empty() ? vertex_count : indices.size();
    // Generation runs synchronously on geometry revision. Limit this path
    // to small fittings so complex stroked assemblies keep their source mesh.
    if (!strokes.empty() && (count < 96 * 3 || count > 1024 * 3)) return levels;
    if (!positions || !normals || stride < 12 || stride % sizeof(float) ||
        (strokes.empty() && count < surface_lod_min_triangles * 3) || count % 3 ||
        vertex_count > std::numeric_limits<std::uint32_t>::max()) return levels;
    for (std::size_t i = 0; i < vertex_count; ++i) {
        const auto *p = reinterpret_cast<const float *>(reinterpret_cast<const char *>(positions) + i*stride);
        const auto *n = reinterpret_cast<const float *>(reinterpret_cast<const char *>(normals) + i*stride);
        for (unsigned axis = 0; axis < 3; ++axis)
            if (!std::isfinite(p[axis]) || !std::isfinite(n[axis])) return levels;
    }
    for (const auto index : indices) if (index >= vertex_count) return levels;
    const auto scale = meshopt_simplifyScale(positions, vertex_count, stride);
    if (!(scale > 0) || !std::isfinite(scale)) return levels;
    std::vector<std::uint32_t> sequential;
    if (indices.empty()) {
        sequential.resize(vertex_count);
        std::iota(sequential.begin(), sequential.end(), 0u);
        indices = sequential;
    }
    // CAD triangle soups repeat vertices. Join exact position/normal matches in
    // the display-only index input, retaining original vertex representatives
    // and every normal discontinuity. Untextured, constant-colour eligibility
    // is checked by the executor before invoking this helper.
    const meshopt_Stream streams[] = {{positions,12,stride}, {normals,12,stride}};
    std::vector<std::uint32_t> welded(indices.size());
    meshopt_generateShadowIndexBufferMulti(welded.data(), indices.data(), indices.size(),
        vertex_count, streams, 2);
    indices = welded;
    std::vector<unsigned char> locks;
    if (!strokes.empty()) {
        std::map<Point, EdgeSample> samples;
        for (const auto &stroke : strokes) {
            for (unsigned axis = 0; axis < 3; ++axis)
                if (!std::isfinite(stroke.start[axis]) || !std::isfinite(stroke.end[axis])) return {};
            samples[stroke.start].add(stroke.start, stroke.end, stroke.subelement);
            samples[stroke.end].add(stroke.end, stroke.start, stroke.subelement);
        }
        locks.resize(vertex_count);
        for (std::size_t index = 0; index < vertex_count; ++index) {
            const auto *p = reinterpret_cast<const float *>(reinterpret_cast<const char *>(positions) + index*stride);
            const auto it = samples.find({p[0], p[1], p[2]});
            if (it != samples.end() && (it->second.degree != 2 || !it->second.smooth))
                locks[index] = meshopt_SimplifyVertex_Lock;
        }
    }
    constexpr float weights[] = {0.5f, 0.5f, 0.5f};
    const auto target = std::max<std::size_t>(strokes.empty() ? 384 : 72, count / 64 / 3 * 3);
    auto previous_count = count;
    for (const float tolerance : {0.0001f, 0.001f, 0.01f}) {
        SurfaceLod level;
        level.indices.resize(count); // The simplifier requires the full input capacity.
        float error = 0;
        // Flat-shaded CAD has a normal discontinuity at almost every triangle.
        // Permit attribute-aware collapses, bounded by the weighted normal and
        // position metric, while retaining open boundaries and source vertices.
        const auto reduced = meshopt_simplifyWithAttributes(level.indices.data(), indices.data(), count,
            positions, vertex_count, stride, normals, stride, weights, 3, locks.empty() ? nullptr : locks.data(), target,
            tolerance, meshopt_SimplifyLockBorder | meshopt_SimplifyPermissive, &error);
        if (reduced < 3 || reduced >= previous_count * 0.8 || !std::isfinite(error)) continue;
        level.indices.resize(reduced);
        level.error = error * scale;
        previous_count = reduced;
        levels.push_back(std::move(level));
    }
    return levels;
}

double surface_lod_pixel_scale(const Bounds &bounds, const std::array<float,16> &projection,
    const std::array<float,16> &model, unsigned width, unsigned height, double error_radius) {
    const auto infinity = std::numeric_limits<double>::infinity();
    if (!bounds.valid || !width || !height || !(error_radius >= 0)) return infinity;
    // The shader computes world.xyz from model, then projects vec4(world.xyz, 1).
    // Over a box, each clip coordinate spans its value at the centre plus or minus the
    // sum of the half extents' projections, so no corner needs projecting.
    struct Row { double centre, extent, norm; };
    const auto project = [&](unsigned row) {
        Row result{projection[12+row], 0, 0};
        for (unsigned k = 0; k < 3; ++k) result.centre += double(projection[k*4+row]) * model[12+k];
        for (unsigned axis = 0; axis < 3; ++axis) {
            double scale = 0;
            for (unsigned k = 0; k < 3; ++k) scale += double(projection[k*4+row]) * model[axis*4+k];
            const double low = bounds.minimum[axis], high = bounds.maximum[axis];
            result.centre += scale * ((low + high) * 0.5);
            result.extent += std::abs(scale * ((high - low) * 0.5));
            result.norm += scale * scale;
        }
        result.norm = std::sqrt(result.norm);
        return result;
    };
    const auto x = project(0), y = project(1), w = project(3);
    const auto min_w = w.centre - w.extent - error_radius * w.norm;
    const auto max_x = std::abs(x.centre) + x.extent + error_radius * x.norm;
    const auto max_y = std::abs(y.centre) + y.extent + error_radius * y.norm;
    if (!(min_w > 0) || !std::isfinite(min_w) || !std::isfinite(max_x) || !std::isfinite(max_y)) return infinity;
    const auto dx = width * 0.5 * (x.norm/min_w + max_x*w.norm/(min_w*min_w));
    const auto dy = height * 0.5 * (y.norm/min_w + max_y*w.norm/(min_w*min_w));
    return std::sqrt(dx*dx + dy*dy);
}

} // namespace nkscene::render_internal
