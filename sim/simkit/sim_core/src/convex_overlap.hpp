#pragma once

#include <array>
#include <algorithm>
#include <cmath>
#include <limits>
#include <vector>
#include <type_traits>

namespace nksim::geometry {

using Point = std::array<double, 3>;
enum class Overlap { separated, intersecting, unresolved };

inline double dot(const Point &a, const Point &b) {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}
inline Point subtract(const Point &a, const Point &b) {
    return {a[0] - b[0], a[1] - b[1], a[2] - b[2]};
}

/** Outward support planes, derived once for a bounded hull of at most 64
 * vertices. Coplanar triangles share a plane; degenerate hulls have none.
 *
 * Every triple of vertices is a candidate, and nearly all are settled by one of two shortcuts. Each only drops a
 * triple that the full test below would drop too, so the planes, their order and their bits do not depend on them. */
inline std::vector<std::array<double, 4>> hull_planes(const std::vector<double> &coordinates) {
    using Plane = std::array<double, 4>;
    std::vector<Point> points;
    double reach = 0.0; // The largest |x| + |y| + |z|, which bounds how far a rounded or nudged plane moves at a point.
    for (std::size_t i = 0; i < coordinates.size(); i += 3) {
        points.push_back({coordinates[i], coordinates[i + 1], coordinates[i + 2]});
        reach = std::max(reach, std::abs(points.back()[0]) + std::abs(points.back()[1]) + std::abs(points.back()[2]));
    }
    // A point this far from a candidate, before normalising, is beyond 1e-10 of it after, whatever the rounding.
    const double clear = 2e-10 + 1e-13 * reach, clear_squared = clear * clear;
    // Planes within 1e-10 of each other in every term agree on which side a point this deep is.
    const double deep = 4e-10 * (1.0 + reach);
    const auto same = [](const Plane &plane, const Point &normal, double offset) {
        return std::abs(plane[0] - normal[0]) < 1e-10 && std::abs(plane[1] - normal[1]) < 1e-10 &&
               std::abs(plane[2] - normal[2]) < 1e-10 && std::abs(plane[3] - offset) < 1e-10;
    };
    std::vector<Plane> planes;
    std::vector<bool> thick; // Whether the hull reaches deep behind each plane.
    std::size_t above = 0, below = 0; // The points last seen on each side of a candidate; they usually split the next.
    std::size_t recent = 0; // The plane the last coplanar triple was on.
    for (std::size_t a = 0; a < points.size(); ++a)
        for (std::size_t b = a + 1; b < points.size(); ++b)
            for (std::size_t c = b + 1; c < points.size(); ++c) {
                const auto u = subtract(points[b], points[a]), v = subtract(points[c], points[a]);
                Point normal{u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2],
                             u[0] * v[1] - u[1] * v[0]};
                const double squared = dot(normal, normal);
                // An interior plane: one point is clearly above it and another clearly below.
                const double base = dot(normal, points[a]);
                const double first = dot(normal, points[above]) - base, second = dot(normal, points[below]) - base;
                if (first * second < 0.0 && first * first > squared * clear_squared &&
                    second * second > squared * clear_squared) continue;
                const double length = std::sqrt(squared);
                if (length <= 1e-14) continue;
                for (double &value : normal) value /= length;
                double offset = dot(normal, points[a]);
                // On a plane already found, facing either way: the triple is that plane again, or is interior.
                const Point reversed{-normal[0], -normal[1], -normal[2]};
                const auto found = [&](std::size_t index) {
                    return thick[index] && (same(planes[index], normal, offset) || same(planes[index], reversed, -offset));
                };
                if (recent < planes.size() && found(recent)) continue;
                bool known = false;
                for (std::size_t index = 0; index < planes.size() && !known; ++index)
                    if (found(index)) {known = true; recent = index;}
                if (known) continue;
                bool positive = false, negative = false;
                double farthest = 0.0;
                for (std::size_t index = 0; index < points.size() && !(positive && negative); ++index) {
                    const double side = dot(normal, points[index]) - offset;
                    if (side > 1e-10) {positive = true; above = index;}
                    if (side < -1e-10) {negative = true; below = index;}
                    farthest = std::max(farthest, std::abs(side));
                }
                if (positive == negative) continue; // An interior plane or a flat hull.
                if (positive) {normal = reversed; offset = -offset;}
                bool duplicate = false;
                for (const auto &plane : planes) duplicate = duplicate || same(plane, normal, offset);
                if (duplicate) continue;
                planes.push_back({normal[0], normal[1], normal[2], offset});
                thick.push_back(farthest > deep);
            }
    return planes;
}

inline double ray_hull(const std::vector<std::array<double, 4>> &planes,
                        const Point &origin, const Point &direction, double limit) {
    double near = 0.0, far = limit;
    for (const auto &plane : planes) {
        const Point normal{plane[0], plane[1], plane[2]};
        const double distance = plane[3] - dot(normal, origin);
        const double approach = dot(normal, direction);
        if (std::abs(approach) < 1e-15) {
            if (distance < 0.0) return limit;
        } else {
            const double crossing = distance / approach;
            if (approach > 0.0) far = std::min(far, crossing);
            else near = std::max(near, crossing);
            if (near > far) return limit;
        }
    }
    return near;
}

// The closest point lies on one of the simplex's faces. Enumerating their
// affine projections (at most fifteen) handles degenerate edges and faces
// without choosing a special tetrahedron orientation or discarding a face.
struct Simplex {
    struct SupportPoint {
        Point difference{};
        Point first{};
        Point second{};
    };
    std::array<SupportPoint, 4> points{};
    unsigned count = 0;
};

struct ClosestWitness {
    Point difference{};
    Point first{};
    Point second{};
};

template<class Scalar = double>
inline ClosestWitness closest(Simplex &simplex) {
    using WorkingPoint = std::array<Scalar, 3>;
    auto product = [](const WorkingPoint &a, const WorkingPoint &b) {
        return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
    };
    Scalar best = std::numeric_limits<Scalar>::infinity();
    ClosestWitness nearest{};
    Simplex retained;
    for (unsigned mask = 1; mask < (1u << simplex.count); ++mask) {
        std::array<unsigned, 4> indices{};
        unsigned count = 0;
        for (unsigned i = 0; i < simplex.count; ++i)
            if (mask & (1u << i)) indices[count++] = i;
        const unsigned dimensions = count - 1;
        WorkingPoint origin{};
        for (unsigned axis = 0; axis < 3; ++axis) origin[axis] = simplex.points[indices[0]].difference[axis];
        WorkingPoint edges[3]{};
        Scalar matrix[3][4]{};
        Scalar scale = 0.0;
        for (unsigned i = 0; i < dimensions; ++i)
            for (unsigned axis = 0; axis < 3; ++axis)
                edges[i][axis] = Scalar(simplex.points[indices[i + 1]].difference[axis]) - origin[axis];
        for (unsigned i = 0; i < dimensions; ++i) {
            for (unsigned j = 0; j < dimensions; ++j) {
                matrix[i][j] = product(edges[i], edges[j]);
                scale = std::max(scale, std::abs(matrix[i][j]));
            }
            matrix[i][dimensions] = -product(edges[i], origin);
        }
        constexpr Scalar pivot_tolerance = std::is_same_v<Scalar, double>
            ? Scalar(1e-14) : Scalar(64) * std::numeric_limits<Scalar>::epsilon();
        bool singular = false;
        for (unsigned column = 0; column < dimensions; ++column) {
            unsigned pivot = column;
            for (unsigned row = column + 1; row < dimensions; ++row)
                if (std::abs(matrix[row][column]) > std::abs(matrix[pivot][column])) pivot = row;
            if (std::abs(matrix[pivot][column]) <= scale * pivot_tolerance) {singular = true; break;}
            for (unsigned j = column; j <= dimensions; ++j)
                std::swap(matrix[column][j], matrix[pivot][j]);
            const Scalar divisor = matrix[column][column];
            for (unsigned j = column; j <= dimensions; ++j) matrix[column][j] /= divisor;
            for (unsigned row = 0; row < dimensions; ++row) if (row != column) {
                const Scalar factor = matrix[row][column];
                for (unsigned j = column; j <= dimensions; ++j)
                    matrix[row][j] -= factor * matrix[column][j];
            }
        }
        if (singular) continue; // Its lower-dimensional faces are also enumerated.
        Scalar weights[4] = {1.0, 0.0, 0.0, 0.0};
        for (unsigned i = 0; i < dimensions; ++i) {
            weights[i + 1] = matrix[i][dimensions];
            weights[0] -= weights[i + 1];
        }
        bool outside = false;
        Scalar total = 0.0;
        for (unsigned i = 0; i < count; ++i) {
            if (weights[i] < -1e-12) outside = true;
            weights[i] = std::max(Scalar(0), weights[i]);
            total += weights[i];
        }
        if (outside) continue;
        WorkingPoint difference{}, first{}, second{};
        for (unsigned i = 0; i < count; ++i)
            for (unsigned axis = 0; axis < 3; ++axis) {
                const Scalar weight = weights[i] / total;
                difference[axis] += simplex.points[indices[i]].difference[axis] * weight;
                first[axis] += simplex.points[indices[i]].first[axis] * weight;
                second[axis] += simplex.points[indices[i]].second[axis] * weight;
            }
        const Scalar squared = product(difference, difference);
        if (squared < best) {
            best = squared;
            for (unsigned axis = 0; axis < 3; ++axis) {
                nearest.difference[axis] = double(difference[axis]);
                nearest.first[axis] = double(first[axis]);
                nearest.second[axis] = double(second[axis]);
            }
            retained.count = 0;
            for (unsigned i = 0; i < count; ++i)
                if (weights[i] > 0.0) retained.points[retained.count++] = simplex.points[indices[i]];
        }
    }
    simplex = retained;
    return nearest;
}

/** GJK against a support function for the Minkowski difference. A separating
 * plane proves absence; a simplex within two nanometres proves contact. This
 * covers float-backed CAD vertices meeting at a shared boundary. Failure to
 * converge is explicit, never silently reported as absence. */
template<class Scalar, class Support>
Overlap overlap_with_witness_precision(Support support, Point &witness) {
    constexpr double tolerance = 2e-9;
    Simplex simplex;
    simplex.points[simplex.count++] = support(Point{1.0, 0.0, 0.0});
    ClosestWitness nearest{simplex.points[0].difference, simplex.points[0].first,
                          simplex.points[0].second};
    for (unsigned iteration = 0; iteration < 64; ++iteration) {
        const double squared = dot(nearest.difference, nearest.difference);
        if (squared <= tolerance * tolerance) {
            for (unsigned axis = 0; axis < 3; ++axis)
                witness[axis] = (nearest.first[axis] + nearest.second[axis]) * 0.5;
            return Overlap::intersecting;
        }
        const Point point_direction{-nearest.difference[0], -nearest.difference[1], -nearest.difference[2]};
        const auto point = support(point_direction);
        if (dot(nearest.difference, point.difference) > tolerance * std::sqrt(squared))
            return Overlap::separated;
        for (unsigned i = 0; i < simplex.count; ++i)
            if (simplex.points[i].difference == point.difference) return Overlap::unresolved;
        if (simplex.count >= 4) return Overlap::unresolved;
        simplex.points[simplex.count++] = point;
        nearest = closest<Scalar>(simplex);
    }
    return Overlap::unresolved;
}

/** Retry only unresolved contact queries with extended affine arithmetic. The
 * geometric tolerance, support function and explicit failure contract are unchanged. */
template<class Support>
Overlap overlap_with_witness(Support support, Point &witness) {
    const auto ordinary = overlap_with_witness_precision<double>(support, witness);
    return ordinary == Overlap::unresolved
        ? overlap_with_witness_precision<long double>(support, witness) : ordinary;
}

template<class Support>
Overlap overlap(Support support) {
    Point witness{};
    return overlap_with_witness([&](const Point &direction) {
        const Point point = support(direction);
        return Simplex::SupportPoint{point, point, Point{}};
    }, witness);
}

} // namespace nksim::geometry
