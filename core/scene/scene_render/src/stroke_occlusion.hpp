#pragma once

#include "nativekit_scene.hpp"
#include <algorithm>
#include <cmath>

namespace nkscene::render_internal {

// A face-identified stroke cannot be visible when all four surface samples
// belong to other instances. Prove this for the entire instance with one
// opaque triangle. Never infer coverage from a mesh's bounding box.
class StrokeOcclusion {
    using Matrix = std::array<float, 16>;
    struct Point { double x, y, z; };
    struct Cover {
        Point a, b, c;
        double area;
    };
    static constexpr unsigned capacity = 16;
    std::array<Cover, capacity> covers{};
    unsigned count = 0;
    const Matrix &projection;
    double width, height;

    bool project(const Matrix &model, const std::array<float,3> &p, Point &out) const {
        const auto row = [&](int i) {
            return model[i]*p[0] + model[i+4]*p[1] + model[i+8]*p[2] + model[i+12];
        };
        const float x = row(0), y = row(1), z = row(2);
        const auto clip = [&](int i) {
            return projection[i]*x + projection[i+4]*y + projection[i+8]*z + projection[i+12];
        };
        const double w = clip(3);
        if (!(w > 1e-4)) return false;
        out = {0.5*width*(1 + clip(0)/w), 0.5*height*(1 + clip(1)/w), clip(2)/w};
        return std::isfinite(out.x) && std::isfinite(out.y) && std::abs(out.z) < 0.99999;
    }

    static double side(Point a, Point b, Point p) {
        return (b.x-a.x)*(p.y-a.y) - (b.y-a.y)*(p.x-a.x);
    }

public:
    StrokeOcclusion(const Matrix &vp, unsigned w, unsigned h) : projection(vp), width(w), height(h) {}
    bool empty() const { return count == 0; }

    void add(const Matrix &model, const GeometryPayload &mesh) {
        // Only use front-facing triangles of orientation-preserving instances.
        const auto &m = model;
        const double det = m[0]*(m[5]*m[10]-m[6]*m[9]) + m[1]*(m[6]*m[8]-m[4]*m[10]) +
                           m[2]*(m[4]*m[9]-m[5]*m[8]);
        if (!(det > 1e-6)) return;
        const auto vertex = [&](unsigned i, Point &v) {
            return project(model, mesh.vertices[mesh.indexed() ? mesh.indices[i] : i].position, v);
        };
        for (unsigned i = 0; i < mesh.element_count(); i += 3) {
            Cover t;
            if (!vertex(i,t.a) || !vertex(i+1,t.b) || !vertex(i+2,t.c)) continue;
            t.area = side(t.a,t.b,t.c);
            if (!(t.area > 1024)) continue;
            if (count < capacity) covers[count++] = t;
            else {
                auto smallest = std::min_element(covers.begin(), covers.end(),
                    [](const auto &a, const auto &b) { return a.area < b.area; });
                if (t.area > smallest->area) *smallest = t;
            }
        }
    }

    bool hidden(const Matrix &model, const Bounds &bounds) const {
        // Include the cap footprint, 2x2 visibility taps and raster rounding.
        constexpr double guard = 4;
        double x0 = width, x1 = 0, y0 = height, y1 = 0, nearest = 1;
        for (unsigned i = 0; i < 8; ++i) {
            Point p;
            if (!project(model, {(i&1 ? bounds.maximum : bounds.minimum)[0],
                                 (i&2 ? bounds.maximum : bounds.minimum)[1],
                                 (i&4 ? bounds.maximum : bounds.minimum)[2]}, p)) return false;
            x0 = std::min(x0,p.x); x1 = std::max(x1,p.x);
            y0 = std::min(y0,p.y); y1 = std::max(y1,p.y);
            nearest = std::min(nearest,p.z);
        }
        // Border samples are clamped inward by the shader.
        if (x0 < guard || y0 < guard || x1 > width-guard || y1 > height-guard) return false;
        for (unsigned i = 0; i < count; ++i) {
            const auto &t = covers[i];
            // Screen depth and the three half-plane functions are affine.
            // Their extrema over the expanded rectangle occur at its corners.
            const auto behind = [&](Point p) {
                const double a = side(t.b,t.c,p), b = side(t.c,t.a,p), c = side(t.a,t.b,p);
                return a > 0 && b > 0 && c > 0 &&
                       a*t.a.z + b*t.b.z + c*t.c.z < (nearest - 1e-4)*t.area;
            };
            if (behind({x0-guard,y0-guard,0}) && behind({x1+guard,y0-guard,0}) &&
                behind({x0-guard,y1+guard,0}) && behind({x1+guard,y1+guard,0})) return true;
        }
        return false;
    }
};

} // namespace nkscene::render_internal
