#pragma once

#include "cadkit.h"

#include <Geom2d_BSplineCurve.hxx>
#include <NCollection_Array1.hxx>

#include <cmath>
#include <cstdint>
#include <mutex>
#include <optional>
#include <vector>

// The curve data behind a cad_sketch handle, shared by the closed-form queries (sketch2d.cpp) and the
// region finder (sketch_regions.cpp). Internal: nothing here crosses the C ABI.
namespace cadkit_sketch {

constexpr double kPi = 3.14159265358979323846;
constexpr double kTwoPi = 2.0 * kPi;

struct Curve {
    cad_sketch_curve_kind kind = CAD_SKETCH_LINE;
    // Line: start (x0, y0) and direction (dx, dy) over t in [0, 1]. Circle and arc: centre, radius,
    // the counterclockwise start angle and sweep (a circle sweeps 2 pi).
    double x0 = 0, y0 = 0, dx = 0, dy = 0;
    double cx = 0, cy = 0, radius = 0, start = 0, sweep = 0;
    double min_x = 0, min_y = 0, max_x = 0, max_y = 0;
    bool full = false;
    // A clockwise arc is stored as the counterclockwise one from its end, and its parameter runs the other way.
    bool reversed = false;
    // Construction geometry is queried like any other but encloses no region.
    bool construction = false;
    // Ellipse and elliptic arc: semi-axes with ea >= eb and the direction psi of the longer one, so that the point at eccentric angle t is
    // centre + (ea cos t) (cos psi, sin psi) + (eb sin t) (-sin psi, cos psi). start and sweep are in t (a full ellipse sweeps 2 pi). `radius`
    // holds eb, which is what angle slack is measured against.
    double ea = 0, eb = 0, psi = 0;
    // Spline: the control points and degree (a clamped uniform B-spline on 0..1), and the same curve as an OCCT curve.
    std::vector<cad_vec2> poles;
    std::vector<double> weights; // empty for a plain spline
    int degree = 0;
    occ::handle<Geom2d_BSplineCurve> bspline;
};

struct RegionData {
    std::vector<cad_sketch_region> regions;
    std::vector<cad_sketch_region_piece> pieces;
};

struct SketchData {
    std::vector<Curve> curves;
    double tolerance = 0;
    std::optional<std::vector<cad_sketch_hit>> hits;
    std::optional<RegionData> regions;
    // The curves of the last offset (cad_sketch_offset), until the next one.
    std::optional<std::vector<cad_sketch_curve>> offset;
};

inline double normalized_angle(double angle) {
    angle = std::fmod(angle, kTwoPi);
    return angle < 0 ? angle + kTwoPi : angle;
}

inline bool is_ellipse(const Curve& curve) {
    return curve.kind == CAD_SKETCH_ELLIPSE || curve.kind == CAD_SKETCH_ELLIPSE_ARC;
}

inline bool is_spline(const Curve& curve) {
    return curve.kind == CAD_SKETCH_SPLINE;
}

// The knots and multiplicities of the clamped uniform B-spline of `degree` on `pole_count` control points, on 0..1.
inline void clamped_uniform_knots(int pole_count, int degree, NCollection_Array1<double>& knots, NCollection_Array1<int>& mults) {
    const int interior = pole_count - degree - 1;
    knots = NCollection_Array1<double>(1, interior + 2);
    mults = NCollection_Array1<int>(1, interior + 2);
    for (int i = 0; i < interior + 2; ++i) {
        knots(i + 1) = static_cast<double>(i) / (interior + 1);
        mults(i + 1) = (i == 0 || i == interior + 1) ? degree + 1 : 1;
    }
}

// The point at angle `angle` of a circle or arc, or at eccentric angle `angle` of an ellipse.
inline cad_vec2 point_at_angle(const Curve& curve, double angle) {
    if (is_ellipse(curve)) {
        const double x = curve.ea * std::cos(angle), y = curve.eb * std::sin(angle);
        const double c = std::cos(curve.psi), s = std::sin(curve.psi);
        return {curve.cx + x * c - y * s, curve.cy + x * s + y * c};
    }
    return {curve.cx + curve.radius * std::cos(angle), curve.cy + curve.radius * std::sin(angle)};
}

// The angle of a point seen from the centre of a circle or arc, or its eccentric angle on an ellipse.
inline double angle_of(const Curve& curve, double x, double y) {
    if (is_ellipse(curve)) {
        const double c = std::cos(curve.psi), s = std::sin(curve.psi);
        const double qx = x - curve.cx, qy = y - curve.cy;
        return std::atan2((-qx * s + qy * c) / curve.eb, (qx * c + qy * s) / curve.ea);
    }
    return std::atan2(y - curve.cy, x - curve.cx);
}

inline cad_vec2 point_at(const Curve& curve, double t) {
    if (curve.kind == CAD_SKETCH_LINE)
        return {curve.x0 + curve.dx * t, curve.y0 + curve.dy * t};
    if (is_spline(curve)) {
        const gp_Pnt2d p = curve.bspline->Value(t);
        return {p.X(), p.Y()};
    }
    const double angle = curve.start + curve.sweep * (curve.reversed ? 1.0 - t : t);
    return point_at_angle(curve, angle);
}

// Parameter along an arc or circle of the point at `angle`, or none when that point is off the arc.
inline std::optional<double> arc_parameter_ccw(const Curve& curve, double angle, double tolerance) {
    if (curve.full)
        return normalized_angle(angle - curve.start) / kTwoPi;
    const double slack = tolerance / curve.radius;
    double offset = normalized_angle(angle - curve.start);
    if (offset > curve.sweep + slack) {
        // Just before the start counts as the start.
        if (kTwoPi - offset <= slack)
            return 0.0;
        return std::nullopt;
    }
    return std::min(1.0, offset / curve.sweep);
}

inline std::optional<double> arc_parameter(const Curve& curve, double angle, double tolerance) {
    const auto stored = arc_parameter_ccw(curve, angle, tolerance);
    if (!stored || !curve.reversed)
        return stored;
    return 1.0 - *stored;
}

// The parameter of the point (x, y) if it lies on the spline within `tolerance`.
std::optional<double> spline_parameter(const Curve& curve, double x, double y, double tolerance);

// Parameter of the point (x, y), known to lie on the curve's circle or line, if it is on the curve.
inline std::optional<double> parameter_of(const Curve& curve, double x, double y, double tolerance) {
    if (curve.kind == CAD_SKETCH_LINE) {
        const double length = std::hypot(curve.dx, curve.dy);
        const double t = ((x - curve.x0) * curve.dx + (y - curve.y0) * curve.dy) / (length * length);
        const double slack = tolerance / length;
        if (t < -slack || t > 1 + slack)
            return std::nullopt;
        return std::clamp(t, 0.0, 1.0);
    }
    if (is_spline(curve))
        return spline_parameter(curve, x, y, tolerance);
    return arc_parameter(curve, angle_of(curve, x, y), tolerance);
}


// The sketch behind a handle, or null; the caller holds `table_mutex()`.
SketchData* lookup_sketch(cad_sketch handle);
std::mutex& table_mutex();

// How far (x, y) is from the curve (the nearest point on it).
double curve_distance(const Curve& curve, double x, double y);

} // namespace cadkit_sketch
