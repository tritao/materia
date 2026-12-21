#pragma once

#include <mujoco/mujoco.h>

#include <algorithm>
#include <cmath>
#include <vector>

namespace nksim_mujoco::detail {

// Interior points of one planar, uniform-material patch add no support-wrench
// extremes. Keep its full convex boundary, rather than a bounding rectangle.
inline bool reduce_coplanar_contacts(const mjModel *model, mjData *data) {
    if (data->ncon < 16) return false;
    struct Group {
        int a, b;
        std::vector<int> indices;
    };
    std::vector<Group> groups;
    auto same_patch = [model](const mjContact &a, const mjContact &b) {
        if (a.dim != b.dim || a.includemargin != b.includemargin) return false;
        for (int i = 0; i < 3; ++i)
            if (std::abs(a.frame[i] - b.frame[i]) > 1e-10) return false;
        for (int i = 0; i < 5; ++i)
            if (a.friction[i] != b.friction[i] || a.solimp[i] != b.solimp[i]) return false;
        for (int i = 0; i < 2; ++i)
            if (a.solref[i] != b.solref[i] || a.solreffriction[i] != b.solreffriction[i]) return false;
        // Pyramidal friction depends on tangent axes even with equal coefficients.
        // Elliptic friction is rotation invariant only when both tangent pairs are isotropic.
        if (model->opt.cone == mjCONE_PYRAMIDAL ||
            a.friction[0] != a.friction[1] || a.friction[3] != a.friction[4])
            for (int i = 3; i < 9; ++i)
                if (std::abs(a.frame[i] - b.frame[i]) > 1e-10) return false;
        return true;
    };
    for (int i = 0; i < data->ncon; ++i) {
        const auto &c = data->contact[i];
        if (c.exclude || c.efc_address < 0 || c.geom[0] < 0 || c.geom[1] < 0) continue;
        int a = model->geom_bodyid[c.geom[0]], b = model->geom_bodyid[c.geom[1]];
        auto found = std::find_if(groups.begin(), groups.end(), [&](const Group &g) {
            return a == g.a && b == g.b && same_patch(c, data->contact[g.indices.front()]);
        });
        if (found == groups.end()) groups.push_back({a, b, {i}});
        else found->indices.push_back(i);
    }
    std::vector<bool> keep(data->ncon, true);
    bool changed = false;
    for (const auto &g : groups) {
        if (g.indices.size() <= 8) continue;
        const auto &base = data->contact[g.indices.front()];
        struct Point {
            double u, v, z, depth;
            int index;
        };
        std::vector<Point> points;
        for (int i : g.indices) {
            const auto &c = data->contact[i];
            double p[3];
            for (int j = 0; j < 3; ++j) p[j] = c.pos[j] - base.pos[j];
            points.push_back({mju_dot3(p, base.frame + 3), mju_dot3(p, base.frame + 6),
                              mju_dot3(p, base.frame), c.dist, i});
        }
        auto cross = [](const Point &a, const Point &b, const Point &c) {
            return (b.u - a.u) * (c.v - a.v) - (b.v - a.v) * (c.u - a.u);
        };
        const auto &p0 = points.front();
        std::size_t one = 0, two = 0;
        double length = 0, area = 0;
        for (std::size_t i = 1; i < points.size(); ++i) {
            double d = points[i].u * points[i].u + points[i].v * points[i].v;
            if (d > length) { length = d; one = i; }
        }
        if (length < 1e-18) continue;
        for (std::size_t i = 1; i < points.size(); ++i) {
            double a = std::abs(cross(p0, points[one], points[i]));
            if (a > area) { area = a; two = i; }
        }
        if (area < 1e-18) continue;
        const auto &p1 = points[one], &p2 = points[two];
        double det = cross(p0, p1, p2);
        auto affine = [&](double a, double b, double c, const Point &p) {
            double u = ((b - a) * p2.v - (c - a) * p1.v) / det,
                   v = (p1.u * (c - a) - p2.u * (b - a)) / det;
            return a + u * p.u + v * p.v;
        };
        // Parallel normals alone do not make a stepped or curved surface planar.
        // Check both contact location and penetration as affine patch fields.
        bool planar = true;
        for (const auto &p : points)
            if (std::abs(p.z - affine(p0.z, p1.z, p2.z, p)) > 1e-9 ||
                std::abs(p.depth - affine(p0.depth, p1.depth, p2.depth, p)) > 1e-9) {
                planar = false;
                break;
            }
        if (!planar) continue;
        std::sort(points.begin(), points.end(), [](const Point &a, const Point &b) {
            return a.u != b.u ? a.u < b.u : a.v != b.v ? a.v < b.v : a.index < b.index;
        });
        points.erase(std::unique(points.begin(), points.end(), [](const Point &a, const Point &b) {
            return std::abs(a.u - b.u) < 1e-10 && std::abs(a.v - b.v) < 1e-10;
        }), points.end());
        if (points.size() < 3) continue;
        std::vector<Point> hull;
        for (const auto &p : points) {
            while (hull.size() >= 2 && cross(hull[hull.size() - 2], hull.back(), p) <= 1e-18)
                hull.pop_back();
            hull.push_back(p);
        }
        auto lower = hull.size();
        for (auto i = points.rbegin() + 1; i != points.rend(); ++i) {
            while (hull.size() > lower && cross(hull[hull.size() - 2], hull.back(), *i) <= 1e-18)
                hull.pop_back();
            hull.push_back(*i);
        }
        if (hull.size() > 1) hull.pop_back();
        if (hull.size() < 3 || hull.size() >= g.indices.size()) continue;
        for (int i : g.indices) keep[i] = false;
        for (const auto &p : hull) keep[p.index] = true;
        changed = true;
    }
    if (!changed) return false;
    int target = 0;
    for (int i = 0; i < data->ncon; ++i)
        if (keep[i]) data->contact[target++] = data->contact[i];
    data->ncon = target;
    return true;
}

} // namespace nksim_mujoco::detail
