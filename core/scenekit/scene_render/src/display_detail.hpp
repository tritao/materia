#pragma once

#include "surface_lod.hpp"
#include <algorithm>
#include <cmath>
#include <limits>
#include <numeric>
#include <unordered_map>

namespace nkscene::render_internal {

#if NKSCENE_REPEAT_BENCHMARK
// Only the opt-in paired benchmark disables the filter on the render thread.
inline thread_local bool reference_camera = false;
inline thread_local bool reference_lighting = false;
inline thread_local bool reference_visibility = false;
inline thread_local bool reference_edges = false;
inline thread_local bool reference_occlusion = false;
inline thread_local bool reference_vertices = false;
inline thread_local bool reference_cad_lod = false;
inline thread_local std::uint64_t cad_triangles_saved = 0;
inline thread_local bool reference_display = false;
#endif

// A stroke can consist of many short tessellation segments. Classify the
// complete edge, including all segments with the same subelement id.
struct EdgeRange {
    double diameter;
    std::uint32_t end_segment;
};

inline double local_diameter(const Bounds &bounds) {
    if (!bounds.valid) return std::numeric_limits<double>::infinity();
    double square = 0;
    for (unsigned axis = 0; axis < 3; ++axis) {
        const double extent = double(bounds.maximum[axis]) - bounds.minimum[axis];
        if (!(extent >= 0)) return std::numeric_limits<double>::infinity();
        square += extent * extent;
    }
    return std::sqrt(square);
}

// Build once per mesh revision. A display draw needs only a prefix of the
// packed vertex buffer, so zooming never repacks vertices or instance data.
inline std::vector<std::size_t> order_edges(const GeometryPayload &mesh,
                                           std::vector<EdgeRange> &ranges) {
    const auto &segments = mesh.stroke_segments;
    std::unordered_map<std::uint32_t, Bounds> edges;
    for (const auto &s : segments) {
        auto &box = edges[s.subelement];
        if (!box.valid) box = {s.start, s.start, true};
        for (const auto &point : {s.start, s.end})
            for (unsigned axis = 0; axis < 3; ++axis) {
                box.minimum[axis] = std::min(box.minimum[axis], point[axis]);
                box.maximum[axis] = std::max(box.maximum[axis], point[axis]);
            }
    }
    std::vector<std::size_t> order(segments.size());
    std::vector<double> diameters;
    std::iota(order.begin(), order.end(), 0);
    diameters.reserve(segments.size());
    for (const auto &s : segments) diameters.push_back(local_diameter(edges.at(s.subelement)));
    std::stable_sort(order.begin(), order.end(), [&](auto a, auto b) {
        return diameters[a] > diameters[b];
    });
    ranges.clear();
    std::uint32_t count = 0;
    for (auto index : order) {
        if (ranges.empty() || ranges.back().diameter != diameters[index])
            ranges.push_back({diameters[index], count});
        ranges.back().end_segment = ++count;
    }
    return order;
}

} // namespace nkscene::render_internal
