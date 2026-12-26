#include "cadkit.h"

#include <Geom2dAPI_InterCurveCurve.hxx>
#include <Geom2dAPI_ProjectPointOnCurve.hxx>
#include <Geom2d_Circle.hxx>
#include <Geom2d_Curve.hxx>
#include <Geom2d_Ellipse.hxx>
#include <Geom2d_Line.hxx>
#include <NCollection_Array1.hxx>
#include <Standard_Failure.hxx>
#include <gp_Ax2d.hxx>
#include <gp_Dir2d.hxx>
#include <gp_Pnt2d.hxx>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <cstdint>
#include <exception>
#include <limits>
#include <mutex>
#include <new>
#include <optional>
#include <string>
#include <vector>

#include "handle.hpp"
#include "sketch2d.hpp"

// Sketch geometry: lines, circles and arcs are solved in closed form;
// curve kinds without one (splines, conics) are answered through OCCT's Geom2d algorithms when they
// are added, behind the same handle.

using namespace cadkit_sketch;

namespace {

using cadkit_handles::HandleKind;

struct SketchEntry {
    std::uint16_t generation = 1;
    std::optional<SketchData> sketch;
};

struct SketchTable {
    std::mutex mutex;
    std::vector<SketchEntry> entries;
    std::vector<std::uint16_t> free_slots;
};

SketchTable& sketch_table() {
    static auto* const instance = new SketchTable();
    return *instance;
}

std::mutex& g_mutex = sketch_table().mutex;
std::vector<SketchEntry>& g_entries = sketch_table().entries;
std::vector<std::uint16_t>& g_free_slots = sketch_table().free_slots;

cad_result fail(cad_result result, const std::string& message) {
    cadkit_handles::set_last_error(message);
    return result;
}

void bound(Curve& curve) {
    if (curve.kind == CAD_SKETCH_LINE) {
        curve.min_x = std::min(curve.x0, curve.x0 + curve.dx);
        curve.max_x = std::max(curve.x0, curve.x0 + curve.dx);
        curve.min_y = std::min(curve.y0, curve.y0 + curve.dy);
        curve.max_y = std::max(curve.y0, curve.y0 + curve.dy);
        return;
    }
    if (is_spline(curve)) {
        // The curve lies in the hull of its control points.
        curve.min_x = curve.max_x = curve.poles[0].x;
        curve.min_y = curve.max_y = curve.poles[0].y;
        for (const cad_vec2& pole : curve.poles) {
            curve.min_x = std::min(curve.min_x, pole.x);
            curve.max_x = std::max(curve.max_x, pole.x);
            curve.min_y = std::min(curve.min_y, pole.y);
            curve.max_y = std::max(curve.max_y, pole.y);
        }
        return;
    }
    if (is_ellipse(curve)) {
        // The extremes in x and y are where the derivative of the coordinate vanishes; they count when they lie on the arc.
        const double c = std::cos(curve.psi), sn = std::sin(curve.psi);
        const double angles[4] = {std::atan2(-curve.eb * sn, curve.ea * c), std::atan2(-curve.eb * sn, curve.ea * c) + kPi,
            std::atan2(curve.eb * c, curve.ea * sn), std::atan2(curve.eb * c, curve.ea * sn) + kPi};
        bool first = true;
        auto include = [&](double angle) {
            const cad_vec2 p = point_at_angle(curve, angle);
            curve.min_x = first ? p.x : std::min(curve.min_x, p.x);
            curve.max_x = first ? p.x : std::max(curve.max_x, p.x);
            curve.min_y = first ? p.y : std::min(curve.min_y, p.y);
            curve.max_y = first ? p.y : std::max(curve.max_y, p.y);
            first = false;
        };
        include(curve.start);
        include(curve.start + curve.sweep);
        for (const double angle : angles)
            if (curve.full || normalized_angle(angle - curve.start) <= curve.sweep)
                include(angle);
        return;
    }
    if (curve.full) {
        curve.min_x = curve.cx - curve.radius;
        curve.max_x = curve.cx + curve.radius;
        curve.min_y = curve.cy - curve.radius;
        curve.max_y = curve.cy + curve.radius;
        return;
    }
    const cad_vec2 a = point_at(curve, 0), b = point_at(curve, 1);
    curve.min_x = std::min(a.x, b.x);
    curve.max_x = std::max(a.x, b.x);
    curve.min_y = std::min(a.y, b.y);
    curve.max_y = std::max(a.y, b.y);
    // An axis extreme is on the arc when its angle lies inside the sweep.
    for (int quadrant = 0; quadrant < 4; ++quadrant) {
        const double offset = normalized_angle(quadrant * kPi / 2 - curve.start);
        if (offset > curve.sweep)
            continue;
        const double angle = quadrant * kPi / 2;
        const double x = curve.cx + curve.radius * std::cos(angle), y = curve.cy + curve.radius * std::sin(angle);
        curve.min_x = std::min(curve.min_x, x);
        curve.max_x = std::max(curve.max_x, x);
        curve.min_y = std::min(curve.min_y, y);
        curve.max_y = std::max(curve.max_y, y);
    }
}

bool is_finite(double value) {
    return std::isfinite(value);
}

struct Pair {
    std::vector<cad_sketch_hit>* out;
    std::uint32_t first, second;
    double tolerance;

    void add(const Curve& a, const Curve& b, double x, double y, bool overlap) const {
        const auto ta = parameter_of(a, x, y, tolerance);
        const auto tb = parameter_of(b, x, y, tolerance);
        if (!ta || !tb)
            return;
        out->push_back({first, second, x, y, *ta, *tb, overlap ? 1u : 0u, 0u});
    }
};

void line_line(const Curve& a, const Curve& b, const Pair& pair) {
    const double la = std::hypot(a.dx, a.dy), lb = std::hypot(b.dx, b.dy);
    const double denominator = a.dx * b.dy - a.dy * b.dx;
    const double rx = b.x0 - a.x0, ry = b.y0 - a.y0;
    if (std::abs(denominator) <= 1e-12 * la * lb) {
        // Parallel: only a shared line can meet.
        if (std::abs(rx * a.dy - ry * a.dx) / la > pair.tolerance)
            return;
        const double t0 = (rx * a.dx + ry * a.dy) / (la * la);
        const double t1 = t0 + (b.dx * a.dx + b.dy * a.dy) / (la * la);
        const double low = std::max(0.0, std::min(t0, t1)), high = std::min(1.0, std::max(t0, t1));
        const double slack = pair.tolerance / la;
        if (high < low - slack)
            return;
        if (high - low <= slack) {
            const cad_vec2 point = point_at(a, std::clamp((low + high) / 2, 0.0, 1.0));
            pair.add(a, b, point.x, point.y, false);
            return;
        }
        const cad_vec2 p = point_at(a, low), q = point_at(a, high);
        pair.add(a, b, p.x, p.y, true);
        pair.add(a, b, q.x, q.y, true);
        return;
    }
    const double t = (rx * b.dy - ry * b.dx) / denominator;
    const double u = (rx * a.dy - ry * a.dx) / denominator;
    const double slack_a = pair.tolerance / la, slack_b = pair.tolerance / lb;
    if (t < -slack_a || t > 1 + slack_a || u < -slack_b || u > 1 + slack_b)
        return;
    const cad_vec2 point = point_at(a, std::clamp(t, 0.0, 1.0));
    pair.out->push_back({pair.first, pair.second, point.x, point.y, std::clamp(t, 0.0, 1.0), std::clamp(u, 0.0, 1.0), 0u, 0u});
}

void line_circle(const Curve& line, const Curve& circle, const Pair& pair, bool line_first) {
    const double length = std::hypot(line.dx, line.dy);
    const double ux = line.dx / length, uy = line.dy / length;
    const double px = line.x0 - circle.cx, py = line.y0 - circle.cy;
    // Foot of the centre's perpendicular, as a distance along the line, and its distance from the centre.
    const double along = -(px * ux + py * uy);
    const double height = std::abs(px * uy - py * ux);
    auto add = [&](double distance, bool tangent) {
        const double x = line.x0 + ux * distance, y = line.y0 + uy * distance;
        // Land exactly on the circle so both parameters are measured on it.
        const double angle = std::atan2(y - circle.cy, x - circle.cx);
        const double hx = circle.cx + circle.radius * std::cos(angle), hy = circle.cy + circle.radius * std::sin(angle);
        const auto on_line = parameter_of(line, x, y, pair.tolerance);
        const auto on_circle = arc_parameter(circle, angle, pair.tolerance);
        if (!on_line || !on_circle)
            return;
        const double ta = line_first ? *on_line : *on_circle, tb = line_first ? *on_circle : *on_line;
        const double rx = tangent ? x : hx, ry = tangent ? y : hy;
        pair.out->push_back({pair.first, pair.second, rx, ry, ta, tb, 0u, 0u});
    };
    if (std::abs(height - circle.radius) <= pair.tolerance) {
        add(along, true);
        return;
    }
    if (height > circle.radius)
        return;
    const double half = std::sqrt(circle.radius * circle.radius - height * height);
    add(along - half, false);
    add(along + half, false);
}

void circle_circle(const Curve& a, const Curve& b, const Pair& pair) {
    const double dx = b.cx - a.cx, dy = b.cy - a.cy;
    const double distance = std::hypot(dx, dy);
    const double tolerance = pair.tolerance;
    if (distance <= tolerance) {
        if (std::abs(a.radius - b.radius) > tolerance)
            return;
        // The same circle: arcs meet along the part they share.
        if (a.full && b.full) {
            const cad_vec2 point = point_at(a, 0);
            pair.out->push_back({pair.first, pair.second, point.x, point.y, 0.0, *arc_parameter(b, 0, tolerance), 1u, 0u});
            return;
        }
        std::vector<cad_sketch_hit> shared;
        const Pair local{&shared, pair.first, pair.second, tolerance};
        for (const double t : {0.0, 1.0}) {
            if (!a.full) {
                const cad_vec2 p = point_at(a, t);
                local.add(a, b, p.x, p.y, true);
            }
            if (!b.full) {
                const cad_vec2 p = point_at(b, t);
                local.add(a, b, p.x, p.y, true);
            }
        }
        // A shared stretch has two distinct ends; coincident end points collapse to one touch.
        std::vector<cad_sketch_hit> distinct;
        for (const auto& hit : shared) {
            bool seen = false;
            for (const auto& other : distinct)
                seen = seen || std::hypot(hit.x - other.x, hit.y - other.y) <= tolerance;
            if (!seen)
                distinct.push_back(hit);
        }
        for (auto& hit : distinct)
            hit.overlap = distinct.size() > 1 ? 1u : 0u;
        pair.out->insert(pair.out->end(), distinct.begin(), distinct.end());
        return;
    }
    const double outer = a.radius + b.radius, inner = std::abs(a.radius - b.radius);
    if (distance > outer + tolerance || distance < inner - tolerance)
        return;
    const double along = (a.radius * a.radius - b.radius * b.radius + distance * distance) / (2 * distance);
    const bool tangent = std::abs(distance - outer) <= tolerance || std::abs(distance - inner) <= tolerance;
    const double height = tangent ? 0.0 : std::sqrt(std::max(0.0, a.radius * a.radius - along * along));
    const double ux = dx / distance, uy = dy / distance;
    const double mx = a.cx + ux * along, my = a.cy + uy * along;
    auto add = [&](double x, double y) {
        // Measure both parameters on their own circles.
        const double angle_a = std::atan2(y - a.cy, x - a.cx), angle_b = std::atan2(y - b.cy, x - b.cx);
        const auto ta = arc_parameter(a, angle_a, tolerance), tb = arc_parameter(b, angle_b, tolerance);
        if (ta && tb)
            pair.out->push_back({pair.first, pair.second, x, y, *ta, *tb, 0u, 0u});
    };
    if (tangent) {
        add(mx, my);
        return;
    }
    add(mx - uy * height, my + ux * height);
    add(mx + uy * height, my - ux * height);
}

// The whole conic or line a curve lies on, for OCCT's intersector.
occ::handle<Geom2d_Curve> carrier(const Curve& curve) {
    if (curve.kind == CAD_SKETCH_LINE)
        return new Geom2d_Line(gp_Pnt2d(curve.x0, curve.y0), gp_Dir2d(curve.dx, curve.dy));
    if (is_spline(curve))
        return occ::handle<Geom2d_Curve>(curve.bspline);
    if (is_ellipse(curve))
        return new Geom2d_Ellipse(gp_Ax2d(gp_Pnt2d(curve.cx, curve.cy), gp_Dir2d(std::cos(curve.psi), std::sin(curve.psi))), curve.ea, curve.eb, true);
    return new Geom2d_Circle(gp_Ax2d(gp_Pnt2d(curve.cx, curve.cy), gp_Dir2d(1, 0)), curve.radius, true);
}

bool same_ellipse(const Curve& a, const Curve& b, double tolerance) {
    if (!is_ellipse(a) || !is_ellipse(b) || std::hypot(a.cx - b.cx, a.cy - b.cy) > tolerance || std::abs(a.ea - b.ea) > tolerance
        || std::abs(a.eb - b.eb) > tolerance)
        return false;
    if (std::abs(a.ea - a.eb) <= tolerance)
        return true; // a circle: any axis direction
    // The axis direction is defined modulo a half turn.
    const double turn = std::fmod(std::abs(a.psi - b.psi), kPi);
    return std::min(turn, kPi - turn) * a.ea <= tolerance;
}

// Anything meeting an ellipse or a spline: intersect the whole carriers with OCCT, then keep the points that lie on both curves.
void with_conic(const Curve& a, const Curve& b, const Pair& pair) {
    const double tolerance = pair.tolerance;
    if (same_ellipse(a, b, tolerance)) {
        // The same ellipse: arcs meet along the part they share, as for circles.
        if (a.full && b.full) {
            const cad_vec2 point = point_at(a, 0);
            const auto tb = parameter_of(b, point.x, point.y, tolerance);
            pair.out->push_back({pair.first, pair.second, point.x, point.y, 0.0, tb ? *tb : 0.0, 1u, 0u});
            return;
        }
        std::vector<cad_sketch_hit> shared;
        const Pair local{&shared, pair.first, pair.second, tolerance};
        for (const double t : {0.0, 1.0}) {
            if (!a.full) {
                const cad_vec2 p = point_at(a, t);
                local.add(a, b, p.x, p.y, true);
            }
            if (!b.full) {
                const cad_vec2 p = point_at(b, t);
                local.add(a, b, p.x, p.y, true);
            }
        }
        std::vector<cad_sketch_hit> distinct;
        for (const auto& hit : shared) {
            bool seen = false;
            for (const auto& other : distinct)
                seen = seen || std::hypot(hit.x - other.x, hit.y - other.y) <= tolerance;
            if (!seen)
                distinct.push_back(hit);
        }
        for (auto& hit : distinct)
            hit.overlap = distinct.size() > 1 ? 1u : 0u;
        pair.out->insert(pair.out->end(), distinct.begin(), distinct.end());
        return;
    }
    Geom2dAPI_InterCurveCurve meet(carrier(a), carrier(b), tolerance);
    for (int i = 1; i <= meet.NbPoints(); ++i) {
        const gp_Pnt2d p = meet.Point(i);
        // Measure both parameters on their own curves (the intersector's point is only as good as its tolerance).
        pair.add(a, b, p.X(), p.Y(), false);
    }
}

void intersect(const Curve& a, const Curve& b, const Pair& pair) {
    if (is_ellipse(a) || is_ellipse(b) || is_spline(a) || is_spline(b))
        with_conic(a, b, pair);
    else if (a.kind == CAD_SKETCH_LINE && b.kind == CAD_SKETCH_LINE)
        line_line(a, b, pair);
    else if (a.kind == CAD_SKETCH_LINE)
        line_circle(a, b, pair, true);
    else if (b.kind == CAD_SKETCH_LINE)
        line_circle(b, a, pair, false);
    else
        circle_circle(a, b, pair);
}

// Every pair whose boxes meet, found by sweeping the boxes in x order.
const std::vector<cad_sketch_hit>& all_hits(SketchData& data) {
    if (data.hits)
        return *data.hits;
    std::vector<cad_sketch_hit> hits;
    const auto& curves = data.curves;
    std::vector<std::uint32_t> order(curves.size());
    for (std::uint32_t i = 0; i < order.size(); ++i)
        order[i] = i;
    const double slack = data.tolerance;
    std::sort(order.begin(), order.end(), [&](std::uint32_t l, std::uint32_t r) {
        return curves[l].min_x != curves[r].min_x ? curves[l].min_x < curves[r].min_x : l < r;
    });
    for (std::size_t i = 0; i < order.size(); ++i) {
        const Curve& a = curves[order[i]];
        for (std::size_t j = i + 1; j < order.size(); ++j) {
            const Curve& b = curves[order[j]];
            if (b.min_x > a.max_x + slack)
                break;
            if (b.min_y > a.max_y + slack || b.max_y < a.min_y - slack)
                continue;
            const std::uint32_t first = std::min(order[i], order[j]), second = std::max(order[i], order[j]);
            const Pair pair{&hits, first, second, data.tolerance};
            intersect(curves[first], curves[second], pair);
        }
    }
    std::stable_sort(hits.begin(), hits.end(), [](const cad_sketch_hit& l, const cad_sketch_hit& r) {
        return l.first != r.first ? l.first < r.first : l.second < r.second;
    });
    data.hits = std::move(hits);
    return *data.hits;
}

struct Nearest {
    double distance;
    double x, y, t;
};

Nearest nearest_on(const Curve& curve, double x, double y) {
    if (is_ellipse(curve) || is_spline(curve)) {
        // The feet of the perpendiculars to the whole carrier (up to four); the nearest that is on the arc, else the nearer end.
        Nearest best{std::numeric_limits<double>::infinity(), 0, 0, 0};
        Geom2dAPI_ProjectPointOnCurve projection(gp_Pnt2d(x, y), carrier(curve));
        for (int i = 1; i <= projection.NbPoints(); ++i) {
            const gp_Pnt2d p = projection.Point(i);
            const auto t = parameter_of(curve, p.X(), p.Y(), 0.0);
            const double distance = std::hypot(x - p.X(), y - p.Y());
            if (t && distance < best.distance)
                best = {distance, p.X(), p.Y(), *t};
        }
        // The ends of an open curve can be nearer than any foot.
        if (!curve.full) {
            const cad_vec2 s = point_at(curve, 0), e = point_at(curve, 1);
            const double ds = std::hypot(x - s.x, y - s.y), de = std::hypot(x - e.x, y - e.y);
            if (ds < best.distance)
                best = {ds, s.x, s.y, 0.0};
            if (de < best.distance)
                best = {de, e.x, e.y, 1.0};
        }
        return best;
    }
    if (curve.kind == CAD_SKETCH_LINE) {
        const double length2 = curve.dx * curve.dx + curve.dy * curve.dy;
        const double t = std::clamp(((x - curve.x0) * curve.dx + (y - curve.y0) * curve.dy) / length2, 0.0, 1.0);
        const cad_vec2 p = point_at(curve, t);
        return {std::hypot(x - p.x, y - p.y), p.x, p.y, t};
    }
    const double angle = std::atan2(y - curve.cy, x - curve.cx);
    const auto direct = arc_parameter(curve, angle, 0.0);
    if (direct && std::hypot(x - curve.cx, y - curve.cy) > 0) {
        const cad_vec2 p = point_at(curve, *direct);
        return {std::hypot(x - p.x, y - p.y), p.x, p.y, *direct};
    }
    // Off the arc's angular range (or at its centre): the closer end.
    const cad_vec2 s = point_at(curve, 0), e = point_at(curve, 1);
    const double ds = std::hypot(x - s.x, y - s.y), de = std::hypot(x - e.x, y - e.y);
    return ds <= de ? Nearest{ds, s.x, s.y, 0.0} : Nearest{de, e.x, e.y, 1.0};
}

std::uint32_t segments_for(const Curve& curve, double deflection) {
    if (curve.kind == CAD_SKETCH_LINE)
        return 1;
    if (is_spline(curve)) {
        // Double the number of chords until the middle of each is within the deflection of the curve.
        std::uint32_t count = std::max<std::uint32_t>(8, static_cast<std::uint32_t>(curve.poles.size()) * 2);
        for (; count < (1u << 16); count *= 2) {
            double worst = 0;
            cad_vec2 previous = point_at(curve, 0);
            for (std::uint32_t k = 1; k <= count; ++k) {
                const cad_vec2 next = point_at(curve, static_cast<double>(k) / count), middle = point_at(curve, (k - 0.5) / count);
                worst = std::max(worst, std::hypot(middle.x - (previous.x + next.x) / 2, middle.y - (previous.y + next.y) / 2));
                previous = next;
            }
            if (worst <= deflection)
                break;
        }
        return count;
    }
    if (is_ellipse(curve)) {
        // A chord over a step of the eccentric angle d_t is off the curve by at most ea d_t^2 / 8 (the speed is at most ea).
        const double step = std::sqrt(8.0 * deflection / curve.ea);
        const double count = std::ceil(curve.sweep / std::max(step, 1e-6));
        return static_cast<std::uint32_t>(std::clamp(count, curve.full ? 8.0 : 1.0, 1.0e6));
    }
    const double ratio = std::min(1.0, deflection / curve.radius);
    const double step = 2.0 * std::acos(1.0 - ratio);
    const double count = std::ceil(curve.sweep / std::max(step, 1e-6));
    const double minimum = curve.full ? 8.0 : 1.0;
    return static_cast<std::uint32_t>(std::clamp(count, minimum, 1.0e6));
}

struct Polylines {
    std::vector<cad_sketch_polyline_range> ranges;
    std::vector<cad_vec2> points;
};

std::uint64_t polyline_point_total(const SketchData& data, double deflection) {
    std::uint64_t total = 0;
    for (const Curve& curve : data.curves)
        total += segments_for(curve, deflection) + 1;
    return total;
}

Polylines build_polylines(const SketchData& data, double deflection) {
    Polylines result;
    result.ranges.reserve(data.curves.size());
    result.points.reserve(polyline_point_total(data, deflection));
    for (const Curve& curve : data.curves) {
        const std::uint32_t segments = segments_for(curve, deflection);
        result.ranges.push_back({static_cast<std::uint32_t>(result.points.size()), segments + 1});
        for (std::uint32_t k = 0; k <= segments; ++k)
            result.points.push_back(k == segments && curve.full ? point_at(curve, 0.0)
                                                                : point_at(curve, static_cast<double>(k) / segments));
    }
    return result;
}

cad_result copy_bytes(const void* source, std::uint64_t bytes, std::uint8_t* output, std::uint32_t* byte_capacity) {
    if (byte_capacity == nullptr)
        return fail(CAD_ERROR_INVALID_ARGUMENT, "byte_capacity must not be null");
    if (bytes > std::numeric_limits<std::uint32_t>::max())
        return fail(CAD_ERROR_OPERATION_FAILED, "sketch byte buffer exceeds 32-bit range");
    const std::uint32_t required = static_cast<std::uint32_t>(bytes), capacity = *byte_capacity;
    *byte_capacity = required;
    if (capacity < required || (required != 0 && output == nullptr))
        return fail(CAD_ERROR_BUFFER_TOO_SMALL, "sketch byte output buffer is too small");
    if (required != 0)
        std::memcpy(output, source, required);
    return CAD_OK;
}

SketchEntry* lookup_locked(cad_sketch handle) {
    std::uint16_t slot = 0, generation = 0;
    if (!cadkit_handles::decode_handle(handle, HandleKind::Sketch, slot, generation))
        return nullptr;
    const auto index = static_cast<std::size_t>(slot - 1);
    if (index >= g_entries.size())
        return nullptr;
    auto& entry = g_entries[index];
    if (entry.generation != generation || !entry.sketch)
        return nullptr;
    return &entry;
}

template <typename Action>
cad_result with_sketch(cad_sketch handle, Action action) {
    std::lock_guard lock(g_mutex);
    SketchEntry* entry = lookup_locked(handle);
    if (!entry)
        return fail(CAD_ERROR_INVALID_HANDLE, "invalid or destroyed sketch handle");
    try {
        return action(*entry->sketch);
    } catch (const std::bad_alloc&) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, "out of memory in a sketch query");
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error.what());
    }
}

} // namespace

namespace {
cad_result create_impl(const cad_sketch_curve* curves, std::uint32_t curve_count, const cad_vec2* poles, std::uint32_t pole_count, double tolerance,
    cad_sketch* out_sketch);
}

extern "C" CADKIT_API cad_result cad_sketch_create(
    const cad_sketch_curve* curves, std::uint32_t curve_count, double tolerance, cad_sketch* out_sketch) {
    return create_impl(curves, curve_count, nullptr, 0, tolerance, out_sketch);
}

extern "C" CADKIT_API cad_result cad_sketch_create_with_splines(const cad_sketch_curve* curves, std::uint32_t curve_count, const cad_vec2* poles,
    std::uint32_t pole_count, double tolerance, cad_sketch* out_sketch) {
    return create_impl(curves, curve_count, poles, pole_count, tolerance, out_sketch);
}

namespace {
cad_result create_impl(const cad_sketch_curve* curves, std::uint32_t curve_count, const cad_vec2* poles, std::uint32_t pole_count, double tolerance,
    cad_sketch* out_sketch) {
    if (out_sketch == nullptr)
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_sketch must not be null");
    *out_sketch = 0;
    if (curves == nullptr && curve_count > 0)
        return fail(CAD_ERROR_INVALID_ARGUMENT, "curves must not be null");
    try {
        SketchData data;
        data.curves.reserve(curve_count);
        double low_x = std::numeric_limits<double>::max(), low_y = low_x;
        double high_x = std::numeric_limits<double>::lowest(), high_y = high_x;
        for (std::uint32_t i = 0; i < curve_count; ++i) {
            const cad_sketch_curve& in = curves[i];
            const std::string where = "sketch curve " + std::to_string(i) + ": ";
            if (!is_finite(in.a) || !is_finite(in.b) || !is_finite(in.c) || !is_finite(in.d) || !is_finite(in.e))
                return fail(CAD_ERROR_INVALID_ARGUMENT, where + "coordinates must be finite");
            Curve curve;
            if (in.kind == CAD_SKETCH_LINE) {
                curve.kind = CAD_SKETCH_LINE;
                curve.x0 = in.a;
                curve.y0 = in.b;
                curve.dx = in.c - in.a;
                curve.dy = in.d - in.b;
                if (std::hypot(curve.dx, curve.dy) <= 0)
                    return fail(CAD_ERROR_INVALID_ARGUMENT, where + "a line needs two different end points");
            } else if (in.kind == CAD_SKETCH_CIRCLE || in.kind == CAD_SKETCH_ARC) {
                curve.kind = static_cast<cad_sketch_curve_kind>(in.kind);
                curve.cx = in.a;
                curve.cy = in.b;
                curve.radius = in.c;
                if (!(curve.radius > 0))
                    return fail(CAD_ERROR_INVALID_ARGUMENT, where + "the radius must be positive");
                if (in.kind == CAD_SKETCH_CIRCLE) {
                    curve.full = true;
                    curve.start = 0;
                    curve.sweep = kTwoPi;
                } else {
                    // Counterclockwise from `start`: a clockwise arc is the counterclockwise one from its end.
                    const bool clockwise = (in.flags & CAD_SKETCH_CLOCKWISE) != 0;
                    const double from = clockwise ? in.e : in.d, to = clockwise ? in.d : in.e;
                    double sweep = std::fmod(to - from, kTwoPi);
                    if (std::abs(to - from) <= 1e-12)
                        return fail(CAD_ERROR_INVALID_ARGUMENT, where + "an arc needs a sweep");
                    if (sweep <= 0)
                        sweep += kTwoPi;
                    curve.start = normalized_angle(from);
                    curve.sweep = sweep;
                    curve.full = false;
                    curve.reversed = clockwise;
                }
            } else if (in.kind == CAD_SKETCH_ELLIPSE || in.kind == CAD_SKETCH_ELLIPSE_ARC) {
                if (!(in.c > 0) || !(in.d > 0))
                    return fail(CAD_ERROR_INVALID_ARGUMENT, where + "the semi-axes must be positive");
                if (!is_finite(in.f) || !is_finite(in.g))
                    return fail(CAD_ERROR_INVALID_ARGUMENT, where + "coordinates must be finite");
                curve.kind = static_cast<cad_sketch_curve_kind>(in.kind);
                curve.cx = in.a;
                curve.cy = in.b;
                // Keep the longer semi-axis as the major one: a quarter turn of the frame moves each eccentric angle back a quarter turn.
                double shift = 0;
                if (in.c >= in.d) {
                    curve.ea = in.c;
                    curve.eb = in.d;
                    curve.psi = in.e;
                } else {
                    curve.ea = in.d;
                    curve.eb = in.c;
                    curve.psi = in.e + kPi / 2;
                    shift = -kPi / 2;
                }
                curve.radius = curve.eb;
                if (in.kind == CAD_SKETCH_ELLIPSE) {
                    curve.full = true;
                    curve.start = 0;
                    curve.sweep = kTwoPi;
                } else {
                    const bool clockwise = (in.flags & CAD_SKETCH_CLOCKWISE) != 0;
                    const double from = (clockwise ? in.g : in.f) + shift, to = (clockwise ? in.f : in.g) + shift;
                    double sweep = std::fmod(to - from, kTwoPi);
                    if (std::abs(to - from) <= 1e-12)
                        return fail(CAD_ERROR_INVALID_ARGUMENT, where + "an arc needs a sweep");
                    if (sweep <= 0)
                        sweep += kTwoPi;
                    curve.start = normalized_angle(from);
                    curve.sweep = sweep;
                    curve.full = false;
                    curve.reversed = clockwise;
                }
            } else if (in.kind == CAD_SKETCH_SPLINE) {
                const double first = in.a, count = in.b, degree = in.c;
                if (poles == nullptr || !(first >= 0) || !(count >= 2) || first + count > pole_count || first != std::floor(first) || count != std::floor(count))
                    return fail(CAD_ERROR_INVALID_ARGUMENT, where + "a spline's control points are not in the poles");
                if (!(degree >= 1) || degree != std::floor(degree) || degree >= count)
                    return fail(CAD_ERROR_INVALID_ARGUMENT, where + "a spline's degree must be at least 1 and less than its control point count");
                curve.kind = CAD_SKETCH_SPLINE;
                curve.degree = static_cast<int>(degree);
                curve.poles.assign(poles + static_cast<std::size_t>(first), poles + static_cast<std::size_t>(first + count));
                for (const cad_vec2& pole : curve.poles)
                    if (!is_finite(pole.x) || !is_finite(pole.y))
                        return fail(CAD_ERROR_INVALID_ARGUMENT, where + "coordinates must be finite");
                if (std::hypot(curve.poles.front().x - curve.poles.back().x, curve.poles.front().y - curve.poles.back().y) <= 0
                    && curve.poles.size() == 2)
                    return fail(CAD_ERROR_INVALID_ARGUMENT, where + "a spline needs two different end points");
                NCollection_Array1<gp_Pnt2d> array(1, static_cast<int>(count));
                for (int i = 0; i < static_cast<int>(count); ++i)
                    array(i + 1) = gp_Pnt2d(curve.poles[static_cast<std::size_t>(i)].x, curve.poles[static_cast<std::size_t>(i)].y);
                NCollection_Array1<double> knots;
                NCollection_Array1<int> mults;
                clamped_uniform_knots(static_cast<int>(count), curve.degree, knots, mults);
                curve.bspline = new Geom2d_BSplineCurve(array, knots, mults, curve.degree);
                curve.full = false;
            } else if (in.kind == CAD_SKETCH_CONIC) {
                if (!is_finite(in.f) || !is_finite(in.g) || !(in.g > 0))
                    return fail(CAD_ERROR_INVALID_ARGUMENT, where + "a conic's weight must be positive and its coordinates finite");
                curve.kind = CAD_SKETCH_SPLINE;
                curve.degree = 2;
                curve.poles = {{in.a, in.b}, {in.c, in.d}, {in.e, in.f}};
                curve.weights = {1.0, in.g, 1.0};
                if (std::hypot(in.a - in.e, in.b - in.f) <= 0)
                    return fail(CAD_ERROR_INVALID_ARGUMENT, where + "a conic needs two different end points");
                NCollection_Array1<gp_Pnt2d> array(1, 3);
                for (int i = 0; i < 3; ++i)
                    array(i + 1) = gp_Pnt2d(curve.poles[static_cast<std::size_t>(i)].x, curve.poles[static_cast<std::size_t>(i)].y);
                NCollection_Array1<double> weights(1, 3);
                for (int i = 0; i < 3; ++i)
                    weights(i + 1) = curve.weights[static_cast<std::size_t>(i)];
                NCollection_Array1<double> knots;
                NCollection_Array1<int> mults;
                clamped_uniform_knots(3, 2, knots, mults);
                curve.bspline = new Geom2d_BSplineCurve(array, weights, knots, mults, 2);
                curve.full = false;
            } else {
                return fail(CAD_ERROR_INVALID_ARGUMENT, where + "unknown curve kind");
            }
            curve.construction = (in.flags & CAD_SKETCH_CONSTRUCTION) != 0;
            bound(curve);
            low_x = std::min(low_x, curve.min_x);
            low_y = std::min(low_y, curve.min_y);
            high_x = std::max(high_x, curve.max_x);
            high_y = std::max(high_y, curve.max_y);
            data.curves.push_back(curve);
        }
        const double extent = curve_count == 0 ? 0.0 : std::hypot(high_x - low_x, high_y - low_y);
        data.tolerance = tolerance > 0 ? tolerance : std::max(1e-9 * extent, std::numeric_limits<double>::min());

        std::lock_guard lock(g_mutex);
        std::uint16_t slot = 0;
        if (!g_free_slots.empty()) {
            slot = g_free_slots.back();
            g_free_slots.pop_back();
        } else {
            if (g_entries.size() >= cadkit_handles::kSlotMask)
                return fail(CAD_ERROR_OUT_OF_MEMORY, "sketch handle table is full");
            g_entries.emplace_back();
            slot = static_cast<std::uint16_t>(g_entries.size());
        }
        auto& entry = g_entries[slot - 1];
        entry.sketch.emplace(std::move(data));
        *out_sketch = cadkit_handles::encode_handle(HandleKind::Sketch, slot, entry.generation);
        return CAD_OK;
    } catch (const std::bad_alloc&) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, "out of memory creating a sketch");
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error.what());
    }
}

} // namespace

extern "C" CADKIT_API cad_result cad_sketch_intersection_count(cad_sketch sketch, std::uint32_t* out_count) {
    if (out_count == nullptr)
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_count must not be null");
    return with_sketch(sketch, [&](SketchData& data) {
        *out_count = static_cast<std::uint32_t>(all_hits(data).size());
        return CAD_OK;
    });
}

extern "C" CADKIT_API cad_result cad_sketch_copy_intersections(
    cad_sketch sketch, cad_sketch_hit* output, std::uint32_t capacity) {
    return with_sketch(sketch, [&](SketchData& data) {
        const auto& hits = all_hits(data);
        if (capacity < hits.size())
            return fail(CAD_ERROR_BUFFER_TOO_SMALL, "intersection output is too small");
        if (!hits.empty() && output == nullptr)
            return fail(CAD_ERROR_INVALID_ARGUMENT, "output must not be null");
        std::copy(hits.begin(), hits.end(), output);
        return CAD_OK;
    });
}

extern "C" CADKIT_API cad_result cad_sketch_nearest_curve(
    cad_sketch sketch, double x, double y, double max_distance, cad_sketch_nearest* out_nearest) {
    if (out_nearest == nullptr)
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_nearest must not be null");
    if (!is_finite(x) || !is_finite(y))
        return fail(CAD_ERROR_INVALID_ARGUMENT, "the query point must be finite");
    return with_sketch(sketch, [&](SketchData& data) {
        *out_nearest = {};
        double best = max_distance;
        for (std::uint32_t i = 0; i < data.curves.size(); ++i) {
            const Curve& curve = data.curves[i];
            // A curve whose box is farther than the best so far cannot be nearer.
            if (x < curve.min_x - best || x > curve.max_x + best || y < curve.min_y - best || y > curve.max_y + best)
                continue;
            const Nearest found = nearest_on(curve, x, y);
            if (found.distance <= best && (!out_nearest->found || found.distance < out_nearest->distance)) {
                *out_nearest = {1u, i, found.x, found.y, found.t, found.distance};
                best = found.distance;
            }
        }
        return CAD_OK;
    });
}

extern "C" CADKIT_API cad_result cad_sketch_polyline_point_count(
    cad_sketch sketch, double deflection, std::uint32_t* out_count) {
    if (out_count == nullptr)
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_count must not be null");
    if (!(deflection > 0))
        return fail(CAD_ERROR_INVALID_ARGUMENT, "deflection must be positive");
    return with_sketch(sketch, [&](SketchData& data) {
        const std::uint64_t total = polyline_point_total(data, deflection);
        if (total > std::numeric_limits<std::uint32_t>::max())
            return fail(CAD_ERROR_OUT_OF_MEMORY, "the polylines have too many points");
        *out_count = static_cast<std::uint32_t>(total);
        return CAD_OK;
    });
}

extern "C" CADKIT_API cad_result cad_sketch_copy_polylines(cad_sketch sketch, double deflection,
    cad_sketch_polyline_range* ranges, std::uint32_t range_capacity, cad_vec2* points, std::uint32_t point_capacity) {
    if (!(deflection > 0))
        return fail(CAD_ERROR_INVALID_ARGUMENT, "deflection must be positive");
    return with_sketch(sketch, [&](SketchData& data) {
        if (range_capacity < data.curves.size() || point_capacity < polyline_point_total(data, deflection))
            return fail(CAD_ERROR_BUFFER_TOO_SMALL, "polyline output is too small");
        if (!data.curves.empty() && (ranges == nullptr || points == nullptr))
            return fail(CAD_ERROR_INVALID_ARGUMENT, "output must not be null");
        const Polylines built = build_polylines(data, deflection);
        std::copy(built.ranges.begin(), built.ranges.end(), ranges);
        std::copy(built.points.begin(), built.points.end(), points);
        return CAD_OK;
    });
}

extern "C" CADKIT_API cad_result cad_sketch_copy_intersections_bytes(
    cad_sketch sketch, std::uint8_t* output, std::uint32_t* byte_capacity) {
    return with_sketch(sketch, [&](SketchData& data) {
        const auto& hits = all_hits(data);
        return copy_bytes(hits.data(), hits.size() * sizeof(cad_sketch_hit), output, byte_capacity);
    });
}

extern "C" CADKIT_API cad_result cad_sketch_copy_polyline_ranges_bytes(
    cad_sketch sketch, double deflection, std::uint8_t* output, std::uint32_t* byte_capacity) {
    if (!(deflection > 0))
        return fail(CAD_ERROR_INVALID_ARGUMENT, "deflection must be positive");
    return with_sketch(sketch, [&](SketchData& data) {
        const Polylines built = build_polylines(data, deflection);
        return copy_bytes(built.ranges.data(), built.ranges.size() * sizeof(cad_sketch_polyline_range), output, byte_capacity);
    });
}

extern "C" CADKIT_API cad_result cad_sketch_copy_polyline_points_bytes(
    cad_sketch sketch, double deflection, std::uint8_t* output, std::uint32_t* byte_capacity) {
    if (!(deflection > 0))
        return fail(CAD_ERROR_INVALID_ARGUMENT, "deflection must be positive");
    return with_sketch(sketch, [&](SketchData& data) {
        const Polylines built = build_polylines(data, deflection);
        return copy_bytes(built.points.data(), built.points.size() * sizeof(cad_vec2), output, byte_capacity);
    });
}

extern "C" CADKIT_API void cad_sketch_destroy(cad_sketch handle) {
    std::lock_guard lock(g_mutex);
    SketchEntry* entry = lookup_locked(handle);
    if (!entry)
        return;
    entry->sketch.reset();
    std::uint16_t slot = static_cast<std::uint16_t>(handle & cadkit_handles::kSlotMask);
    if (cadkit_handles::advance_generation(entry->generation))
        g_free_slots.push_back(slot);
}

namespace cadkit_sketch {

std::mutex& table_mutex() {
    return g_mutex;
}

std::optional<double> spline_parameter(const Curve& curve, double x, double y, double tolerance) {
    // The nearest point of the curve (a foot of a perpendicular, or an end), if it is within the tolerance of (x, y).
    double best = std::numeric_limits<double>::infinity(), where = 0;
    Geom2dAPI_ProjectPointOnCurve projection(gp_Pnt2d(x, y), curve.bspline);
    for (int i = 1; i <= projection.NbPoints(); ++i) {
        const double distance = projection.Distance(i);
        if (distance < best) {
            best = distance;
            where = projection.Parameter(i);
        }
    }
    for (const double t : {0.0, 1.0}) {
        const cad_vec2 p = point_at(curve, t);
        const double distance = std::hypot(x - p.x, y - p.y);
        if (distance < best) {
            best = distance;
            where = t;
        }
    }
    if (best > tolerance)
        return std::nullopt;
    return std::clamp(where, 0.0, 1.0);
}

double curve_distance(const Curve& curve, double x, double y) {
    return nearest_on(curve, x, y).distance;
}

SketchData* lookup_sketch(cad_sketch handle) {
    SketchEntry* entry = lookup_locked(handle);
    return entry == nullptr ? nullptr : &*entry->sketch;
}

} // namespace cadkit_sketch
