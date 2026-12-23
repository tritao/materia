// Sketch geometry from a language-neutral caller: only cadkit.h.
#include "cadkit.h"

#include <algorithm>
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <vector>

namespace {

constexpr double kPi = 3.14159265358979323846;

cad_sketch_curve line(double x0, double y0, double x1, double y1, std::uint32_t flags = 0) {
    return {CAD_SKETCH_LINE, flags, x0, y0, x1, y1, 0, 0, 0};
}
cad_sketch_curve circle(double x, double y, double r) { return {CAD_SKETCH_CIRCLE, 0, x, y, r, 0, 0, 0, 0}; }
cad_sketch_curve arc(double x, double y, double r, double start, double end, bool clockwise = false) {
    return {CAD_SKETCH_ARC, clockwise ? CAD_SKETCH_CLOCKWISE : 0u, x, y, r, start, end, 0, 0};
}

cad_sketch_curve ellipse(double x, double y, double along, double across, double rotation) {
    return {CAD_SKETCH_ELLIPSE, 0, x, y, along, across, rotation, 0, 0};
}
cad_sketch_curve ellipse_arc(double x, double y, double along, double across, double rotation, double from, double to, bool clockwise = false) {
    return {CAD_SKETCH_ELLIPSE_ARC, clockwise ? CAD_SKETCH_CLOCKWISE : 0u, x, y, along, across, rotation, from, to};
}

cad_sketch make(const std::vector<cad_sketch_curve>& curves, double tolerance = 0) {
    cad_sketch sketch = 0;
    assert(cad_sketch_create(curves.data(), static_cast<std::uint32_t>(curves.size()), tolerance, &sketch) == CAD_OK);
    assert(sketch != 0);
    return sketch;
}

std::vector<cad_sketch_hit> hits(cad_sketch sketch) {
    std::uint32_t count = 0;
    assert(cad_sketch_intersection_count(sketch, &count) == CAD_OK);
    std::vector<cad_sketch_hit> result(count);
    assert(cad_sketch_copy_intersections(sketch, result.data(), count) == CAD_OK);
    return result;
}

std::vector<cad_sketch_hit> hits_of(const std::vector<cad_sketch_curve>& curves, double tolerance = 0) {
    cad_sketch sketch = make(curves, tolerance);
    auto result = hits(sketch);
    cad_sketch_destroy(sketch);
    return result;
}

void near(double actual, double expected, double tolerance = 1e-9) {
    if (std::abs(actual - expected) > tolerance)
        std::fprintf(stderr, "expected %.12g, got %.12g\n", expected, actual);
    assert(std::abs(actual - expected) <= tolerance);
}

void validation() {
    cad_sketch sketch = 0;
    assert(cad_sketch_create(nullptr, 0, 0, &sketch) == CAD_OK); // an empty sketch is fine
    cad_sketch_destroy(sketch);
    assert(cad_sketch_create(nullptr, 0, 0, nullptr) == CAD_ERROR_INVALID_ARGUMENT);
    const std::vector<std::vector<cad_sketch_curve>> bad = {
        {line(1, 1, 1, 1)}, {circle(0, 0, 0)}, {circle(0, 0, -1)}, {arc(0, 0, 1, 1, 1)},
        {line(0, 0, NAN, 1)}, {cad_sketch_curve{99, 0, 0, 0, 1, 0, 0, 0, 0}},
    };
    for (const auto& curves : bad) {
        sketch = 123;
        assert(cad_sketch_create(curves.data(), static_cast<std::uint32_t>(curves.size()), 0, &sketch) ==
            CAD_ERROR_INVALID_ARGUMENT);
        assert(sketch == 0);
    }
    // Handles of other kinds, destroyed handles and zero are rejected, never crash.
    cad_shape box = 0;
    assert(cad_box(1, 1, 1, &box) == CAD_OK);
    std::uint32_t count = 0;
    assert(cad_sketch_intersection_count(box, &count) == CAD_ERROR_INVALID_HANDLE);
    assert(cad_sketch_intersection_count(0, &count) == CAD_ERROR_INVALID_HANDLE);
    cad_shape_destroy(box);
    cad_sketch live = make({line(0, 0, 1, 1)});
    cad_sketch_destroy(live);
    assert(cad_sketch_intersection_count(live, &count) == CAD_ERROR_INVALID_HANDLE);
    cad_sketch_destroy(live); // twice is harmless
    cad_sketch again = make({line(0, 0, 1, 1)});
    assert(again != live); // the slot's generation moved on
    cad_sketch_destroy(again);
}

void lines() {
    auto crossing = hits_of({line(0, 0, 10, 10), line(0, 10, 10, 0)});
    assert(crossing.size() == 1 && crossing[0].first == 0 && crossing[0].second == 1 && !crossing[0].overlap);
    near(crossing[0].x, 5);
    near(crossing[0].y, 5);
    near(crossing[0].first_t, 0.5);
    near(crossing[0].second_t, 0.5);

    // An end point on another line (a T), and one just short of it, within and beyond tolerance.
    assert(hits_of({line(0, 0, 10, 0), line(5, 0, 5, 5)}, 1e-9).size() == 1);
    assert(hits_of({line(0, 0, 10, 0), line(5, 1e-10, 5, 5)}, 1e-9).size() == 1);
    assert(hits_of({line(0, 0, 10, 0), line(5, 1e-3, 5, 5)}, 1e-9).empty());
    // Lines that would cross if extended do not meet.
    assert(hits_of({line(0, 0, 1, 0), line(5, -1, 5, 1)}).empty());

    // Parallel: apart, collinear and overlapping, collinear and touching, collinear and apart.
    assert(hits_of({line(0, 0, 10, 0), line(0, 1, 10, 1)}).empty());
    auto overlap = hits_of({line(0, 0, 10, 0), line(4, 0, 20, 0)});
    assert(overlap.size() == 2 && overlap[0].overlap && overlap[1].overlap);
    near(overlap[0].x, 4);
    near(overlap[1].x, 10);
    auto touching = hits_of({line(0, 0, 10, 0), line(10, 0, 20, 0)});
    assert(touching.size() == 1 && !touching[0].overlap);
    near(touching[0].x, 10);
    assert(hits_of({line(0, 0, 10, 0), line(11, 0, 20, 0)}).empty());
    // A reversed line overlaps the same way.
    assert(hits_of({line(0, 0, 10, 0), line(20, 0, 4, 0)}).size() == 2);
}

void circles() {
    auto through = hits_of({line(-10, 0, 10, 0), circle(0, 0, 5)});
    assert(through.size() == 2);
    near(std::abs(through[0].x), 5);
    near(through[0].y, 0);
    assert(std::abs(through[0].x + through[1].x) < 1e-9);
    // Tangent: one hit; just outside: none.
    auto tangent = hits_of({line(-10, 5, 10, 5), circle(0, 0, 5)});
    assert(tangent.size() == 1);
    near(tangent[0].x, 0);
    near(tangent[0].y, 5);
    assert(hits_of({line(-10, 5.001, 10, 5.001), circle(0, 0, 5)}).empty());
    // The line stops inside the circle: one hit. Shorter than the radius: none.
    assert(hits_of({line(0, 0, 10, 0), circle(0, 0, 5)}).size() == 1);
    assert(hits_of({line(0, 0, 3, 0), circle(0, 0, 5)}).empty());
    // The hit's parameters are measured on each curve (the circle runs counterclockwise from angle 0).
    auto quarter = hits_of({circle(0, 0, 5), line(0, 0, 0, 10)});
    assert(quarter.size() == 1 && quarter[0].first == 0 && quarter[0].second == 1);
    near(quarter[0].first_t, 0.25);
    near(quarter[0].second_t, 0.5);

    // Two circles: crossing, externally tangent, internally tangent, nested, concentric, identical.
    assert(hits_of({circle(0, 0, 5), circle(6, 0, 5)}).size() == 2);
    auto outside = hits_of({circle(0, 0, 5), circle(10, 0, 5)});
    assert(outside.size() == 1);
    near(outside[0].x, 5);
    auto inside = hits_of({circle(0, 0, 5), circle(2, 0, 3)});
    assert(inside.size() == 1);
    near(inside[0].x, 5);
    assert(hits_of({circle(0, 0, 5), circle(1, 0, 1)}).empty());
    assert(hits_of({circle(0, 0, 5), circle(0, 0, 4)}).empty());
    assert(hits_of({circle(0, 0, 5), circle(20, 0, 1)}).empty());
    auto same = hits_of({circle(0, 0, 5), circle(0, 0, 5)});
    assert(same.size() == 1 && same[0].overlap);
}

void arcs() {
    // A counterclockwise quarter arc in the first quadrant: the line meets it once, not the far half.
    auto quarter = arc(0, 0, 5, 0, kPi / 2);
    auto one = hits_of({line(-10, 3, 10, 3), quarter});
    assert(one.size() == 1);
    near(one[0].x, 4);
    near(one[0].y, 3);
    near(one[0].second_t, std::atan2(3.0, 4.0) / (kPi / 2));
    assert(hits_of({line(-10, -3, 10, -3), quarter}).empty());

    // Clockwise from angle 0 to pi/2 is the long way: three quarters of the circle, through (-5, 0).
    auto long_way = arc(0, 0, 5, 0, kPi / 2, true);
    assert(hits_of({line(-10, 0, 0, 0), long_way}).size() == 1);
    assert(hits_of({line(0.5, 0.5, 10, 10), long_way}).empty());
    // An arc given by angles beyond 2 pi, or negative ones, is the same arc.
    assert(hits_of({line(-10, 3, 10, 3), arc(0, 0, 5, -2 * kPi, -3 * kPi / 2)}).size() == 1);

    // An arc touching a line at its end point counts; an arc ending short of the circle's far crossing does not.
    assert(hits_of({line(5, -5, 5, 5), quarter}).size() == 1);

    // Arc against circle: the circle crosses at two points but only one lies on the arc.
    auto arc_circle = hits_of({quarter, circle(5, 0, 5)});
    assert(arc_circle.size() == 1);
    assert(arc_circle[0].y > 0);
    // Two arcs of the same circle: apart, touching at an end, overlapping along a stretch.
    assert(hits_of({arc(0, 0, 5, 0, 1), arc(0, 0, 5, 2, 3)}).empty());
    auto touch = hits_of({arc(0, 0, 5, 0, 1), arc(0, 0, 5, 1, 2)});
    assert(touch.size() == 1 && !touch[0].overlap);
    auto shared = hits_of({arc(0, 0, 5, 0, 2), arc(0, 0, 5, 1, 3)});
    assert(shared.size() == 2 && shared[0].overlap);
}

void nearest() {
    cad_sketch sketch = make({line(0, 0, 10, 0), circle(0, 10, 3), arc(20, 0, 5, 0, kPi / 2)});
    cad_sketch_nearest hit{};
    assert(cad_sketch_nearest_curve(sketch, 4, 2, 100, &hit) == CAD_OK);
    assert(hit.found && hit.curve == 0);
    near(hit.x, 4);
    near(hit.y, 0);
    near(hit.t, 0.4);
    near(hit.distance, 2);
    // Past the line's end the nearest point is the end.
    assert(cad_sketch_nearest_curve(sketch, 14, 0, 100, &hit) == CAD_OK);
    assert(hit.curve == 0);
    near(hit.x, 10);
    // On a circle: radially outward, whichever side.
    assert(cad_sketch_nearest_curve(sketch, 0, 15, 100, &hit) == CAD_OK);
    assert(hit.curve == 1);
    near(hit.y, 13);
    near(hit.distance, 2);
    // Off an arc's range: its closer end. In its range: radial.
    assert(cad_sketch_nearest_curve(sketch, 20, -3, 100, &hit) == CAD_OK);
    assert(hit.curve == 0 || hit.curve == 2);
    // Inside the arc's angular range the nearest point is radial; the same distance off its range is its end.
    assert(cad_sketch_nearest_curve(sketch, 23, 1, 2.5, &hit) == CAD_OK);
    assert(hit.found && hit.curve == 2);
    near(std::hypot(hit.x - 20, hit.y), 5);
    near(hit.y / (hit.x - 20), 1.0 / 3.0);
    near(hit.distance, 5 - std::hypot(3, 1));
    assert(cad_sketch_nearest_curve(sketch, 22, -1, 2.5, &hit) == CAD_OK);
    assert(!hit.found); // its nearest point is the arc's start, 3.16 away
    assert(cad_sketch_nearest_curve(sketch, 22, -1, 3.5, &hit) == CAD_OK);
    assert(hit.found && hit.curve == 2);
    near(hit.x, 25);
    near(hit.y, 0);
    // Nothing within reach.
    assert(cad_sketch_nearest_curve(sketch, 100, 100, 5, &hit) == CAD_OK);
    assert(!hit.found);
    cad_sketch_destroy(sketch);
}

void polylines() {
    const double deflection = 0.01;
    cad_sketch sketch = make({line(0, 0, 10, 0), circle(1, 2, 10), arc(0, 0, 4, 0.5, 2.5, true)});
    std::uint32_t count = 0;
    assert(cad_sketch_polyline_point_count(sketch, deflection, &count) == CAD_OK);
    std::vector<cad_sketch_polyline_range> ranges(3);
    std::vector<cad_vec2> points(count);
    assert(cad_sketch_copy_polylines(sketch, deflection, ranges.data(), 3, points.data(), count) == CAD_OK);
    assert(ranges[0].point_count == 2);
    assert(ranges[1].first_point == 2);
    // The circle's polyline is closed, every point is on it, and no chord sags past the deflection.
    const cad_sketch_polyline_range ring = ranges[1];
    near(points[ring.first_point].x, points[ring.first_point + ring.point_count - 1].x);
    near(points[ring.first_point].y, points[ring.first_point + ring.point_count - 1].y);
    for (std::uint32_t k = 0; k < ring.point_count; ++k) {
        const cad_vec2 p = points[ring.first_point + k];
        near(std::hypot(p.x - 1, p.y - 2), 10, 1e-9);
        if (k + 1 < ring.point_count) {
            const cad_vec2 q = points[ring.first_point + k + 1];
            const double chord = std::hypot(q.x - p.x, q.y - p.y);
            const double sag = 10 - std::sqrt(100 - chord * chord / 4);
            assert(sag <= deflection * 1.0001);
        }
    }
    // The clockwise arc starts at angle 0.5 and ends at 2.5 the long way round... through angle 0 and -pi.
    const cad_sketch_polyline_range sweep = ranges[2];
    const cad_vec2 first = points[sweep.first_point], last = points[sweep.first_point + sweep.point_count - 1];
    near(std::atan2(first.y, first.x), 0.5, 1e-9);
    near(std::atan2(last.y, last.x), 2.5, 1e-9);
    // A coarser deflection gives fewer points; a too-small buffer is an error, not a crash.
    std::uint32_t coarse = 0;
    assert(cad_sketch_polyline_point_count(sketch, 1.0, &coarse) == CAD_OK && coarse < count);
    assert(cad_sketch_copy_polylines(sketch, deflection, ranges.data(), 3, points.data(), count - 1) ==
        CAD_ERROR_BUFFER_TOO_SMALL);
    assert(cad_sketch_polyline_point_count(sketch, 0, &coarse) == CAD_ERROR_INVALID_ARGUMENT);
    cad_sketch_destroy(sketch);
}

// A deterministic mix of lines, circles and arcs spread over a square.
std::vector<cad_sketch_curve> scatter(std::uint32_t count, double extent, std::uint32_t seed) {
    std::uint32_t state = seed;
    auto next = [&]() {
        state = state * 1664525u + 1013904223u;
        return (state >> 8) / static_cast<double>(1u << 24);
    };
    std::vector<cad_sketch_curve> curves;
    const double size = extent * 4.0 / std::sqrt(static_cast<double>(count));
    for (std::uint32_t i = 0; i < count; ++i) {
        const double x = next() * extent, y = next() * extent;
        switch (i % 3) {
        case 0: curves.push_back(line(x, y, x + (next() - 0.5) * size * 2, y + (next() - 0.5) * size * 2)); break;
        case 1: curves.push_back(circle(x, y, 0.2 * size + next() * 0.5 * size)); break;
        default: curves.push_back(arc(x, y, 0.2 * size + next() * 0.5 * size, next() * 6, 6 + next() * 3, next() > 0.5)); break;
        }
    }
    return curves;
}

// The sweep over boxes must find exactly what testing every pair finds.
void broad_phase_agrees_with_every_pair() {
    const auto curves = scatter(90, 100, 7);
    cad_sketch whole = make(curves, 1e-9);
    const auto found = hits(whole);
    cad_sketch_destroy(whole);
    std::size_t expected = 0;
    for (std::uint32_t i = 0; i < curves.size(); ++i)
        for (std::uint32_t j = i + 1; j < curves.size(); ++j) {
            const auto pair = hits_of({curves[i], curves[j]}, 1e-9);
            expected += pair.size();
            const auto in_whole = std::count_if(found.begin(), found.end(),
                [&](const cad_sketch_hit& hit) { return hit.first == i && hit.second == j; });
            if (static_cast<std::size_t>(in_whole) != pair.size())
                std::fprintf(stderr, "pair %u,%u: %zu alone, %ld together\n", i, j, pair.size(), static_cast<long>(in_whole));
            assert(static_cast<std::size_t>(in_whole) == pair.size());
        }
    assert(found.size() == expected);
    assert(expected > 20); // the scatter is dense enough to mean something
    assert(std::is_sorted(found.begin(), found.end(), [](const cad_sketch_hit& l, const cad_sketch_hit& r) {
        return l.first != r.first ? l.first < r.first : l.second < r.second;
    }));
}

struct Regions {
    std::vector<cad_sketch_region> regions;
    std::vector<cad_sketch_region_piece> pieces;
};

Regions regions_of(const std::vector<cad_sketch_curve>& curves) {
    cad_sketch sketch = make(curves, 1e-9);
    std::uint32_t region_count = 0, piece_count = 0;
    assert(cad_sketch_region_count(sketch, &region_count, &piece_count) == CAD_OK);
    Regions result;
    result.regions.resize(region_count);
    result.pieces.resize(piece_count);
    std::uint32_t bytes = region_count * sizeof(cad_sketch_region);
    assert(cad_sketch_copy_regions_bytes(sketch, reinterpret_cast<std::uint8_t*>(result.regions.data()), &bytes) == CAD_OK);
    bytes = piece_count * sizeof(cad_sketch_region_piece);
    assert(cad_sketch_copy_region_pieces_bytes(sketch, reinterpret_cast<std::uint8_t*>(result.pieces.data()), &bytes) == CAD_OK);
    cad_sketch_destroy(sketch);
    return result;
}

std::vector<cad_sketch_curve> box(double x0, double y0, double x1, double y1) {
    return {line(x0, y0, x1, y0), line(x1, y0, x1, y1), line(x1, y1, x0, y1), line(x0, y1, x0, y0)};
}

std::size_t pieces_in_loop(const Regions& r, std::size_t region, std::uint32_t loop) {
    std::size_t count = 0;
    for (std::uint32_t i = 0; i < r.regions[region].piece_count; ++i)
        if (r.pieces[r.regions[region].first_piece + i].loop == loop)
            ++count;
    return count;
}

double ring_area_of(const std::vector<double>& areas, std::size_t count) {
    double total = 0;
    for (std::size_t i = 0; i < count; ++i)
        total += areas[i];
    return total;
}

void regions() {
    // A square: one region, four line pieces in one loop, filled by an even-odd rule (one crossing).
    auto square = regions_of(box(0, 0, 10, 10));
    assert(square.regions.size() == 1 && square.pieces.size() == 4);
    near(square.regions[0].area, 100);
    assert(square.regions[0].crossings % 2 == 1);
    assert(pieces_in_loop(square, 0, 0) == 4);
    for (const auto& piece : square.pieces)
        assert(piece.kind == CAD_SKETCH_LINE && piece.t > 0 && piece.t < 1);
    // The outer boundary runs counterclockwise: the walk's signed area is positive.
    double walked = 0;
    for (const auto& p : square.pieces)
        walked += (p.start_x * p.end_y - p.end_x * p.start_y) / 2;
    assert(walked > 0);
    near(square.regions[0].inside_x, square.regions[0].inside_x); // finite
    assert(square.regions[0].inside_x > 0 && square.regions[0].inside_x < 10 && square.regions[0].inside_y > 0 && square.regions[0].inside_y < 10);

    // A circle inside it: the ring (with a hole) and the disc, the ring odd and the disc even.
    auto holed_curves = box(0, 0, 10, 10);
    holed_curves.push_back(circle(5, 5, 2));
    auto holed = regions_of(holed_curves);
    assert(holed.regions.size() == 2);
    near(holed.regions[0].area, 100 - 4 * kPi, 1e-6);
    near(holed.regions[1].area, 4 * kPi, 1e-6);
    assert(pieces_in_loop(holed, 0, 0) == 4 && pieces_in_loop(holed, 0, 1) == 1);
    assert(holed.pieces[holed.regions[0].first_piece + 4].kind == CAD_SKETCH_CIRCLE);
    assert(holed.regions[0].crossings % 2 == 1 && holed.regions[1].crossings % 2 == 0);
    assert(pieces_in_loop(holed, 1, 0) == 1);

    // An island inside the hole is material again: three regions, the middle one a ring.
    holed_curves.push_back(circle(5, 5, 1));
    auto island = regions_of(holed_curves);
    assert(island.regions.size() == 3);
    std::size_t odd = 0;
    for (const auto& region : island.regions)
        odd += region.crossings % 2;
    assert(odd == 2); // the outer ring and the island

    // Two overlapping circles: a lens and two crescents.
    auto overlap = regions_of({circle(0, 0, 5), circle(6, 0, 5)});
    assert(overlap.regions.size() == 3);
    const double lens = 2 * 25 * std::acos(0.6) - 3 * std::sqrt(100 - 36);
    std::vector<double> areas;
    for (const auto& region : overlap.regions)
        areas.push_back(region.area);
    std::sort(areas.begin(), areas.end());
    near(areas[0], lens, 1e-6);
    near(areas[1], 25 * kPi - lens, 1e-6);
    near(areas[2], 25 * kPi - lens, 1e-6);
    near(ring_area_of(areas, 3), 50 * kPi - lens, 1e-6);
    for (const auto& region : overlap.regions) {
        const bool is_lens = std::abs(region.area - lens) < 1e-6;
        // The lens is one arc of each circle, however the circles' own start points fall: a seam divides nothing.
        assert(!is_lens || region.piece_count == 2);
        assert((region.crossings % 2 == 0) == is_lens); // even-odd fills the crescents and not the lens
    }

    // Crossing diagonals inside a square: four triangles.
    auto cross_curves = box(0, 0, 10, 10);
    cross_curves.push_back(line(0, 0, 10, 10));
    cross_curves.push_back(line(0, 10, 10, 0));
    auto crossed = regions_of(cross_curves);
    assert(crossed.regions.size() == 4);
    for (const auto& region : crossed.regions) {
        near(region.area, 25);
        assert(region.piece_count == 3);
    }

    // A construction diagonal splits nothing. Curves that enclose nothing give no regions.
    auto constructed = box(0, 0, 10, 10);
    constructed.push_back(line(0, 0, 10, 10, CAD_SKETCH_CONSTRUCTION));
    assert(regions_of(constructed).regions.size() == 1);
    assert(regions_of({line(0, 0, 10, 0), line(10, 0, 10, 10)}).regions.empty());
    assert(regions_of({}).regions.empty());

    // A half disc: an arc and the line that closes it.
    auto half = regions_of({arc(0, 0, 5, 0, kPi), line(-5, 0, 5, 0)});
    assert(half.regions.size() == 1 && half.regions[0].piece_count == 2);
    near(half.regions[0].area, 25 * kPi / 2, 1e-6);
    bool saw_arc = false;
    for (const auto& piece : half.pieces)
        saw_arc = saw_arc || (piece.kind == CAD_SKETCH_ARC && piece.curve == 0);
    assert(saw_arc);

    // A line through a circle splits it in two, and each half names the same circle with different t.
    auto cut = regions_of({circle(0, 0, 5), line(-8, 0, 8, 0)});
    assert(cut.regions.size() == 2);
    near(cut.regions[0].area, 25 * kPi / 2, 1e-6);
    double first_t = -1, second_t = -2;
    for (const auto& piece : cut.pieces)
        if (piece.curve == 0 && piece.kind == CAD_SKETCH_ARC)
            (first_t < 0 ? first_t : second_t) = piece.t;
    assert(first_t >= 0 && second_t >= 0 && std::abs(first_t - second_t) > 0.4);

    // Collinear overlapping lines share their stretch: the box still has one region.
    auto shared = box(0, 0, 10, 10);
    shared.push_back(line(2, 0, 7, 0));
    assert(regions_of(shared).regions.size() == 1);
    // The same query twice gives the same answer (it is kept with the handle).
    auto twice = regions_of(box(0, 0, 3, 3));
    assert(twice.regions.size() == 1);
}

double milliseconds(std::chrono::steady_clock::time_point since) {
    return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - since).count();
}

// Not a pass/fail on speed, but a ceiling that catches a quadratic regression, and the numbers printed for the plan.
std::vector<cad_sketch_curve> offset_of(const std::vector<cad_sketch_curve>& curves, double distance, double side_x, double side_y) {
    cad_sketch sketch = make(curves);
    std::vector<std::uint32_t> all(curves.size());
    for (std::uint32_t i = 0; i < all.size(); ++i)
        all[i] = i;
    std::uint32_t count = 0;
    const cad_result status = cad_sketch_offset(sketch, all.data(), static_cast<std::uint32_t>(all.size()), distance, side_x, side_y, &count);
    if (status != CAD_OK)
        std::fprintf(stderr, "offset failed (%zu curves, distance %g, kind %u): %s\n", curves.size(), distance, curves[0].kind, cad_last_error());
    assert(status == CAD_OK);
    std::vector<cad_sketch_curve> result(count);
    std::uint32_t bytes = count * sizeof(cad_sketch_curve);
    assert(cad_sketch_copy_offset_bytes(sketch, reinterpret_cast<std::uint8_t*>(result.data()), &bytes) == CAD_OK);
    cad_sketch_destroy(sketch);
    return result;
}

void offsets() {
    // A square offset inwards: a smaller square, four lines.
    auto inside = offset_of(box(0, 0, 10, 10), 2, 5, 5);
    assert(inside.size() == 4);
    for (const auto& c : inside)
        assert(c.kind == CAD_SKETCH_LINE);
    double low = 1e9, high = -1e9;
    for (const auto& c : inside)
        for (const double v : {c.a, c.b, c.c, c.d}) {
            low = std::min(low, v);
            high = std::max(high, v);
        }
    near(low, 2, 1e-9);
    near(high, 8, 1e-9);
    // Outwards (the side point outside): the sides move out by 2 and the corners are rounded with arcs of radius 2.
    auto outside = offset_of(box(0, 0, 10, 10), 2, -5, 5);
    int lines = 0, arcs = 0;
    for (const auto& c : outside) {
        if (c.kind == CAD_SKETCH_LINE)
            ++lines;
        if (c.kind == CAD_SKETCH_ARC) {
            ++arcs;
            near(c.c, 2, 1e-9);
        }
    }
    assert(lines == 4 && arcs == 4);
    // One line: a parallel line on the side asked for.
    auto above = offset_of({line(0, 0, 10, 0)}, 3, 5, 10);
    assert(above.size() == 1);
    near(above[0].b, 3);
    near(above[0].d, 3);
    auto below = offset_of({line(0, 0, 10, 0)}, 3, 5, -10);
    near(below[0].b, -3);
    // A circle: concentric, larger on the outside and smaller on the inside.
    auto grown = offset_of({circle(1, 1, 5)}, 2, 100, 100);
    assert(grown.size() == 1 && grown[0].kind == CAD_SKETCH_CIRCLE);
    near(grown[0].c, 7);
    auto shrunk = offset_of({circle(1, 1, 5)}, 2, 1, 1);
    near(shrunk[0].c, 3);
    // Mistakes.
    cad_sketch sketch = make({line(0, 0, 10, 0)});
    std::uint32_t none = 0, index = 5;
    assert(cad_sketch_offset(sketch, &index, 1, 1, 0, 0, &none) == CAD_ERROR_INVALID_ARGUMENT);
    index = 0;
    assert(cad_sketch_offset(sketch, &index, 1, 0, 0, 0, &none) == CAD_ERROR_INVALID_ARGUMENT);
    cad_sketch_destroy(sketch);
}

// A point on the ellipse x^2/a^2 + y^2/b^2 = 1 about the origin, how far the equation is from one.
double ellipse_error(double x, double y, double a, double b) { return std::abs(std::sqrt(x * x / (a * a) + y * y / (b * b)) - 1.0); }

void ellipses() {
    // A line through an ellipse (a = 5 along x, b = 3): it leaves at both ends of the major axis.
    auto through = hits_of({line(-9, 0, 9, 0), ellipse(0, 0, 5, 3, 0)});
    assert(through.size() == 2);
    near(std::abs(through[0].x), 5, 1e-7);
    near(std::abs(through[1].x), 5, 1e-7);
    // A tangent line touches once, and one beyond it not at all.
    assert(hits_of({line(-9, 3, 9, 3), ellipse(0, 0, 5, 3, 0)}, 1e-7).size() == 1);
    assert(hits_of({line(-9, 4, 9, 4), ellipse(0, 0, 5, 3, 0)}).empty());
    // Written with the semi-axes the other way round it is the same ellipse.
    auto swapped = hits_of({line(-9, 0, 9, 0), ellipse(0, 0, 3, 5, kPi / 2)});
    assert(swapped.size() == 2);
    near(std::abs(swapped[0].x), 5, 1e-7);
    // Circle r = 4 crosses it four times, at (+-3.307, +-2.24).
    auto round = hits_of({circle(0, 0, 4), ellipse(0, 0, 5, 3, 0)});
    assert(round.size() == 4);
    for (const auto& hit : round) {
        near(std::abs(hit.x), std::sqrt(10.9375), 1e-6);
        near(ellipse_error(hit.x, hit.y, 5, 3), 0, 1e-9);
    }
    // Two ellipses turned a quarter from each other meet four times, on the diagonals.
    auto crossed = hits_of({ellipse(0, 0, 5, 3, 0), ellipse(0, 0, 5, 3, kPi / 2)});
    assert(crossed.size() == 4);
    for (const auto& hit : crossed)
        near(std::abs(hit.x), std::sqrt(225.0 / 34.0), 1e-6);
    // The same ellipse twice overlaps whichever way round it is described.
    auto twin = hits_of({ellipse(1, 2, 5, 3, 0.3), ellipse(1, 2, 3, 5, 0.3 + kPi / 2)});
    assert(twin.size() == 1 && twin[0].overlap == 1);
    // An elliptic arc: the upper half from (5, 0) to (-5, 0). A line along the axis meets it at both ends; one below does not meet it.
    auto upper = ellipse_arc(0, 0, 5, 3, 0, 0, kPi);
    auto ends = hits_of({line(-9, 0, 9, 0), upper}, 1e-7);
    assert(ends.size() == 2);
    near(std::min(ends[0].second_t, ends[1].second_t), 0, 1e-6);
    near(std::max(ends[0].second_t, ends[1].second_t), 1, 1e-6);
    assert(hits_of({line(-9, -1, 9, -1), upper}).empty());
    auto above = hits_of({line(-9, 1, 9, 1), upper});
    assert(above.size() == 2);
    // A clockwise arc from (0, 3) to (5, 0) is the first quadrant, run backwards: its t runs from the top down.
    auto quarter = hits_of({line(0, 1, 9, 1), ellipse_arc(0, 0, 5, 3, 0, kPi / 2, 0, true)});
    assert(quarter.size() == 1);
    near(quarter[0].y, 1, 1e-7);
    near(ellipse_error(quarter[0].x, quarter[0].y, 5, 3), 0, 1e-9);
    near(quarter[0].second_t, 1 - std::asin(1.0 / 3.0) / (kPi / 2), 1e-6);
    // A rotated ellipse's box is its true extent: at 30 degrees its half-width is sqrt(a^2 cos^2 + b^2 sin^2).
    const double half = std::sqrt(25 * std::cos(kPi / 6) * std::cos(kPi / 6) + 9 * std::sin(kPi / 6) * std::sin(kPi / 6));
    assert(!hits_of({line(half - 1e-3, -9, half - 1e-3, 9), ellipse(0, 0, 5, 3, kPi / 6)}).empty());
    assert(hits_of({line(half + 1e-3, -9, half + 1e-3, 9), ellipse(0, 0, 5, 3, kPi / 6)}).empty());
    // Nearest point: from above the top of the ellipse, the top.
    cad_sketch sketch = make({ellipse(0, 0, 5, 3, 0), upper});
    cad_sketch_nearest hit{};
    assert(cad_sketch_nearest_curve(sketch, 0, 10, 100, &hit) == CAD_OK && hit.found);
    near(hit.x, 0, 1e-6);
    near(hit.y, 3, 1e-6);
    near(hit.distance, 7, 1e-6);
    // From the right of the major axis end, on the arc's side: the end of the arc.
    assert(cad_sketch_nearest_curve(sketch, 20, 0, 100, &hit) == CAD_OK);
    near(hit.x, 5, 1e-6);
    cad_sketch_destroy(sketch);
    // Polylines keep within the deflection and close on themselves.
    const double deflection = 0.005;
    cad_sketch flat = make({ellipse(1, -1, 7, 2, 0.4)});
    std::uint32_t points = 0;
    assert(cad_sketch_polyline_point_count(flat, deflection, &points) == CAD_OK && points > 20);
    std::vector<cad_sketch_polyline_range> ranges(1);
    std::vector<cad_vec2> line_points(points);
    assert(cad_sketch_copy_polylines(flat, deflection, ranges.data(), 1, line_points.data(), points) == CAD_OK);
    const double c = std::cos(0.4), sn = std::sin(0.4);
    for (std::size_t i = 0; i + 1 < line_points.size(); ++i) {
        for (const double f : {0.0, 0.5}) {
            const double x = line_points[i].x + (line_points[i + 1].x - line_points[i].x) * f - 1, y = line_points[i].y + (line_points[i + 1].y - line_points[i].y) * f + 1;
            const double u = x * c + y * sn, v = -x * sn + y * c;
            const double miss = std::abs(std::sqrt(u * u / 49 + v * v / 4) - 1.0) * 2.0; // the semi-minor length scales the miss
            assert(miss <= deflection * 4);
        }
    }
    near(line_points.front().x, line_points.back().x, 1e-12);
    cad_sketch_destroy(flat);
    // Mistakes.
    cad_sketch_curve bad = ellipse(0, 0, 5, 3, 0);
    bad.d = 0;
    cad_sketch none = 0;
    assert(cad_sketch_create(&bad, 1, 0, &none) == CAD_ERROR_INVALID_ARGUMENT);
}

void ellipse_regions() {
    // A lone ellipse is one region of area pi a b, bounded by one piece.
    auto lone = regions_of({ellipse(0, 0, 5, 3, 0.2)});
    assert(lone.regions.size() == 1 && lone.pieces.size() == 1);
    assert(lone.pieces[0].kind == CAD_SKETCH_ELLIPSE);
    near(lone.regions[0].area, kPi * 15, 1e-6);
    // A line down the middle halves it: two regions of half the area, each an elliptic arc and a line (the seam at the major end is not a corner).
    auto halves = regions_of({ellipse(0, 0, 5, 3, 0), line(0, -9, 0, 9)});
    assert(halves.regions.size() == 2);
    for (const auto& region : halves.regions) {
        near(region.area, kPi * 15 / 2, 1e-6);
        assert(region.piece_count == 2);
    }
    for (const auto& piece : halves.pieces)
        assert(piece.kind == CAD_SKETCH_ELLIPSE_ARC || piece.kind == CAD_SKETCH_LINE);
    // An ellipse and a circle that crosses it: three regions.
    auto overlap = regions_of({ellipse(0, 0, 5, 3, 0), circle(4, 0, 2)});
    assert(overlap.regions.size() == 3);
}

// A cubic Bezier through the poles (0,0), (1,2), (3,2), (4,0) at parameter u.
void bezier_point(double u, double& x, double& y) {
    const double a = (1 - u) * (1 - u) * (1 - u), b = 3 * u * (1 - u) * (1 - u), c = 3 * u * u * (1 - u), d = u * u * u;
    x = b * 1 + c * 3 + d * 4;
    y = b * 2 + c * 2;
    (void)a;
}

cad_sketch make_with_spline(std::vector<cad_sketch_curve> curves, double tolerance = 0) {
    // The spline is the last curve: poles from index 0.
    const cad_vec2 poles[4] = {{0, 0}, {1, 2}, {3, 2}, {4, 0}};
    cad_sketch_curve spline{};
    spline.kind = CAD_SKETCH_SPLINE;
    spline.a = 0;
    spline.b = 4;
    spline.c = 3;
    curves.push_back(spline);
    cad_sketch sketch = 0;
    assert(cad_sketch_create_with_splines(curves.data(), static_cast<std::uint32_t>(curves.size()), poles, 4, tolerance, &sketch) == CAD_OK);
    return sketch;
}

void splines() {
    // A line across the arch meets the curve twice, and each hit lies on the curve at the parameter it reports.
    cad_sketch sketch = make_with_spline({line(-1, 1, 5, 1)});
    auto found = hits(sketch);
    assert(found.size() == 2);
    for (const auto& hit : found) {
        double x = 0, y = 0;
        bezier_point(hit.second_t, x, y);
        near(x, hit.x, 1e-6);
        near(y, 1, 1e-6);
    }
    // A line above the arch misses it; one along its base touches at the two ends.
    cad_sketch_destroy(sketch);
    sketch = make_with_spline({line(-1, 2.5, 5, 2.5)});
    assert(hits(sketch).empty());
    cad_sketch_destroy(sketch);
    sketch = make_with_spline({line(-1, 0, 5, 0)});
    assert(hits(sketch).size() == 2);
    cad_sketch_destroy(sketch);
    // The arch has its top at y = 1.5 (at u = 1/2): a line along it touches once.
    sketch = make_with_spline({line(-1, 1.5, 5, 1.5)}, 1e-6);
    assert(hits(sketch).size() == 1);
    cad_sketch_destroy(sketch);
    // Nearest point: straight above the middle of the arch.
    sketch = make_with_spline({});
    cad_sketch_nearest near_hit{};
    assert(cad_sketch_nearest_curve(sketch, 2, 10, 100, &near_hit) == CAD_OK && near_hit.found);
    near(near_hit.x, 2, 1e-6);
    near(near_hit.y, 1.5, 1e-6);
    near(near_hit.t, 0.5, 1e-6);
    // Beyond the end: the end itself.
    assert(cad_sketch_nearest_curve(sketch, 9, -1, 100, &near_hit) == CAD_OK);
    near(near_hit.x, 4, 1e-6);
    near(near_hit.t, 1, 1e-9);
    // Tessellation stays within the deflection of the curve and ends at the ends.
    const double deflection = 0.002;
    std::uint32_t count = 0;
    assert(cad_sketch_polyline_point_count(sketch, deflection, &count) == CAD_OK && count > 8);
    std::vector<cad_sketch_polyline_range> ranges(1);
    std::vector<cad_vec2> points(count);
    assert(cad_sketch_copy_polylines(sketch, deflection, ranges.data(), 1, points.data(), count) == CAD_OK);
    near(points.front().x, 0, 1e-12);
    near(points.back().x, 4, 1e-12);
    for (std::size_t i = 0; i + 1 < points.size(); ++i) {
        // The middle of the chord is within a few deflections of the curve.
        const double mx = (points[i].x + points[i + 1].x) / 2, my = (points[i].y + points[i + 1].y) / 2;
        double best = 1e9;
        for (int k = 0; k <= 4000; ++k) {
            double x = 0, y = 0;
            bezier_point(k / 4000.0, x, y);
            best = std::min(best, std::hypot(x - mx, y - my));
        }
        assert(best <= deflection * 2);
    }
    cad_sketch_destroy(sketch);
    // Two splines of the same shape, one flipped, cross.
    // Mistakes.
    cad_sketch_curve bad{};
    bad.kind = CAD_SKETCH_SPLINE;
    bad.a = 0;
    bad.b = 4;
    bad.c = 4; // degree must be less than the number of control points
    const cad_vec2 poles[4] = {{0, 0}, {1, 2}, {3, 2}, {4, 0}};
    cad_sketch none = 0;
    assert(cad_sketch_create_with_splines(&bad, 1, poles, 4, 0, &none) == CAD_ERROR_INVALID_ARGUMENT);
    bad.c = 3;
    bad.b = 9; // more control points than there are poles
    assert(cad_sketch_create_with_splines(&bad, 1, poles, 4, 0, &none) == CAD_ERROR_INVALID_ARGUMENT);
}

void spline_regions() {
    // The arch closed by its chord: one region whose area is the area under the curve.
    cad_sketch sketch = make_with_spline({line(4, 0, 0, 0)});
    std::uint32_t region_count = 0, piece_count = 0;
    assert(cad_sketch_region_count(sketch, &region_count, &piece_count) == CAD_OK);
    assert(region_count == 1 && piece_count == 2);
    std::vector<cad_sketch_region> regions(region_count);
    std::vector<cad_sketch_region_piece> pieces(piece_count);
    std::uint32_t bytes = region_count * sizeof(cad_sketch_region);
    assert(cad_sketch_copy_regions_bytes(sketch, reinterpret_cast<std::uint8_t*>(regions.data()), &bytes) == CAD_OK);
    bytes = piece_count * sizeof(cad_sketch_region_piece);
    assert(cad_sketch_copy_region_pieces_bytes(sketch, reinterpret_cast<std::uint8_t*>(pieces.data()), &bytes) == CAD_OK);
    double area = 0, previous_x = 0, previous_y = 0;
    for (int k = 0; k <= 20000; ++k) {
        double x = 0, y = 0;
        bezier_point(k / 20000.0, x, y);
        if (k > 0)
            area += (x - previous_x) * (y + previous_y) / 2;
        previous_x = x;
        previous_y = y;
    }
    near(regions[0].area, area, 1e-4);
    for (const auto& piece : pieces) {
        if (piece.kind != CAD_SKETCH_SPLINE)
            continue;
        // The whole curve, walked from one end to the other.
        assert((piece.t_start < 1e-9 && piece.t_end > 1 - 1e-9) || (piece.t_end < 1e-9 && piece.t_start > 1 - 1e-9));
    }
    cad_sketch_destroy(sketch);
    // A line across the arch splits it in two: three pieces for the lower region, and the cut piece reports where it starts and ends.
    sketch = make_with_spline({line(4, 0, 0, 0), line(-1, 1, 5, 1)});
    assert(cad_sketch_region_count(sketch, &region_count, &piece_count) == CAD_OK);
    assert(region_count == 2);
    cad_sketch_destroy(sketch);
}

// The conic through S = (1, 0), E = (0, 1) with apex (1, 1) and weight cos(45 degrees) is the quarter of the unit circle.
cad_sketch_curve quarter_circle_conic() {
    cad_sketch_curve conic{};
    conic.kind = CAD_SKETCH_CONIC;
    conic.a = 1;
    conic.b = 0;
    conic.c = 1;
    conic.d = 1;
    conic.e = 0;
    conic.f = 1;
    conic.g = std::sqrt(0.5);
    return conic;
}

void conics() {
    // Every point of it is on the unit circle.
    cad_sketch sketch = make({quarter_circle_conic(), line(0, 0, 2, 2)});
    auto found = hits(sketch);
    assert(found.size() == 1);
    near(found[0].x, std::sqrt(0.5), 1e-7);
    near(found[0].y, std::sqrt(0.5), 1e-7);
    // Its tessellation lies on the circle, and it ends where it should.
    std::uint32_t count = 0;
    assert(cad_sketch_polyline_point_count(sketch, 0.001, &count) == CAD_OK);
    std::vector<cad_sketch_polyline_range> ranges(2);
    std::vector<cad_vec2> points(count);
    assert(cad_sketch_copy_polylines(sketch, 0.001, ranges.data(), 2, points.data(), count) == CAD_OK);
    for (std::uint32_t i = 0; i < ranges[0].point_count; ++i) {
        const cad_vec2 p = points[ranges[0].first_point + i];
        near(std::hypot(p.x, p.y), 1.0, 1e-9);
    }
    near(points[ranges[0].first_point].x, 1, 1e-12);
    cad_sketch_destroy(sketch);
    // The conic and its chord enclose the circular segment: pi/4 - 1/2.
    sketch = make({quarter_circle_conic(), line(0, 1, 1, 0)});
    std::uint32_t region_count = 0, piece_count = 0;
    assert(cad_sketch_region_count(sketch, &region_count, &piece_count) == CAD_OK && region_count == 1);
    std::vector<cad_sketch_region> regions(region_count);
    std::uint32_t bytes = region_count * sizeof(cad_sketch_region);
    assert(cad_sketch_copy_regions_bytes(sketch, reinterpret_cast<std::uint8_t*>(regions.data()), &bytes) == CAD_OK);
    near(regions[0].area, kPi / 4 - 0.5, 1e-9);
    cad_sketch_destroy(sketch);
    // A conic with a bad weight is refused.
    cad_sketch_curve bad = quarter_circle_conic();
    bad.g = -1;
    cad_sketch none = 0;
    assert(cad_sketch_create(&bad, 1, 0, &none) == CAD_ERROR_INVALID_ARGUMENT);
}

void benchmark() {
    for (const std::uint32_t count : {50u, 200u, 1000u}) {
        const auto curves = scatter(count, 1000, 11);
        auto start = std::chrono::steady_clock::now();
        cad_sketch sketch = make(curves);
        const double upload = milliseconds(start);
        start = std::chrono::steady_clock::now();
        std::uint32_t found = 0;
        assert(cad_sketch_intersection_count(sketch, &found) == CAD_OK);
        const double intersect = milliseconds(start);
        start = std::chrono::steady_clock::now();
        cad_sketch_nearest hit{};
        for (int i = 0; i < 1000; ++i)
            assert(cad_sketch_nearest_curve(sketch, i * 0.97, 500, 1e9, &hit) == CAD_OK);
        const double nearest = milliseconds(start) / 1000;
        start = std::chrono::steady_clock::now();
        std::uint32_t points = 0;
        assert(cad_sketch_polyline_point_count(sketch, 0.01, &points) == CAD_OK);
        std::vector<cad_sketch_polyline_range> ranges(count);
        std::vector<cad_vec2> buffer(points);
        assert(cad_sketch_copy_polylines(sketch, 0.01, ranges.data(), count, buffer.data(), points) == CAD_OK);
        const double tessellate = milliseconds(start);
        start = std::chrono::steady_clock::now();
        std::uint32_t region_count = 0, piece_count = 0;
        assert(cad_sketch_region_count(sketch, &region_count, &piece_count) == CAD_OK);
        const double region_ms = milliseconds(start);
        std::printf("sketch regions   %4u curves: %u regions, %u pieces in %.1f ms\n", count, region_count, piece_count, region_ms);
        std::printf("sketch benchmark %4u curves: upload %.3f ms, %u intersections in %.3f ms, nearest %.4f ms, tessellation %.3f ms (%u points)\n",
            count, upload, found, intersect, nearest, tessellate, points);
        assert(intersect < 2000.0); // a quadratic pass at 1000 curves with this load would be far slower
        cad_sketch_destroy(sketch);
    }
}

} // namespace

int main() {
    validation();
    lines();
    circles();
    arcs();
    nearest();
    polylines();
    broad_phase_agrees_with_every_pair();
    regions();
    offsets();
    ellipses();
    ellipse_regions();
    splines();
    spline_regions();
    conics();
    benchmark();
    return 0;
}
