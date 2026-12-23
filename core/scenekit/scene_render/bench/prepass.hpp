#pragma once

#include "gpu_executor_internal.hpp"
#include <algorithm>
#include <chrono>
#include <cmath>
#include <filesystem>
#include <fstream>

namespace nkscene::bench {

// CPU occlusion for the perspective navigation experiment. Each tile stores
// an upper bound on the depth at EVERY sample, never just its centre.
struct Prepass {
    using Matrix = std::array<float,16>;
    struct Point { double x, y, z; };
    struct Run { uint32_t first, count; };
    static constexpr int tile = 8;
    inline static thread_local Prepass *active = nullptr;
    GpuExecutorState *state = nullptr;
    int width = 0, height = 0, pitch = 0, rows = 0;
    bool trial = false, enabled = false;
    size_t rejected = 0, covered = 0;
    double elapsed = 0;
    std::vector<float> depth;
    std::vector<std::vector<Run>> ranges;

    ~Prepass() { if (active == this) active = nullptr; }

    bool project(const Matrix &vp, const Matrix &m, const std::array<float,3> &v, Point &p) const {
        const auto world = [&](int k) { return m[k]*v[0]+m[k+4]*v[1]+m[k+8]*v[2]+m[k+12]; };
        const float x = world(0), y = world(1), z = world(2);
        const auto clip = [&](int k) { return vp[k]*x+vp[k+4]*y+vp[k+8]*z+vp[k+12]; };
        const double w = clip(3);
        if (!(w > .0001)) return false;
        p = {width*.5*(1+clip(0)/w), height*.5*(1+clip(1)/w), clip(2)/w};
        return std::isfinite(p.x) && std::isfinite(p.y) && std::abs(p.z) < .99999;
    }

    static double cross(Point a, Point b, Point p) {
        return (b.x-a.x)*(p.y-a.y)-(b.y-a.y)*(p.x-a.x);
    }

    // Only positive-winding triangles with a positive model determinant.
    // The minimum of each edge function is at one corner of the padded tile.
    void raster(Point a, Point b, Point c) {
        if (!(cross(a,b,c) > tile*tile)) return;
        const int x0 = int(std::clamp(std::min({a.x,b.x,c.x}),0.,double(width)))/tile;
        const int y0 = int(std::clamp(std::min({a.y,b.y,c.y}),0.,double(height)))/tile;
        const int x1 = int(std::clamp(std::max({a.x,b.x,c.x}),0.,double(width)))/tile;
        const int y1 = int(std::clamp(std::max({a.y,b.y,c.y}),0.,double(height)))/tile;
        const float farthest = float(std::max({a.z,b.z,c.z}));
        for (int y=y0; y<y1; ++y) {
            for (int x=x0; x<x1; ++x) {
                auto &d = depth[y*pitch+x];
                if (d <= farthest) continue;
                const auto inside = [=](Point u, Point v) {
                    const double px = x*tile+(v.y > u.y ? tile+.5 : -.5);
                    const double py = y*tile+(v.x < u.x ? tile+.5 : -.5);
                    return cross(u,v,{px,py,0}) > 0;
                };
                if (inside(a,b) && inside(b,c) && inside(c,a)) {
                    if (d == 1) ++covered;
                    d = farthest;
                }
            }
        }
    }

    void add(const Matrix &vp, const Matrix &m, const GeometryPayload &mesh) {
        const double det = m[0]*(m[5]*m[10]-m[6]*m[9]) + m[1]*(m[6]*m[8]-m[4]*m[10]) +
                           m[2]*(m[4]*m[9]-m[5]*m[8]);
        if (!(det > 1e-6)) return;
        const auto vertex = [&](unsigned i, Point &p) {
            return project(vp,m,mesh.vertices[mesh.indexed() ? mesh.indices[i] : i].position,p);
        };
        for (unsigned i=0; i+2<mesh.element_count(); i+=3) {
            Point a,b,c;
            if (vertex(i,a) && vertex(i+1,b) && vertex(i+2,c)) raster(a,b,c);
        }
    }

    bool hidden(const Matrix &vp, const Matrix &m, const Bounds &bounds) const {
        double left = width, right = 0, bottom = height, top = 0, nearest = 1;
        for (int i=0; i<8; ++i) {
            Point p;
            if (!project(vp,m,{(i&1 ? bounds.maximum : bounds.minimum)[0],
                               (i&2 ? bounds.maximum : bounds.minimum)[1],
                               (i&4 ? bounds.maximum : bounds.minimum)[2]},p)) return false;
            left = std::min(left,p.x); right = std::max(right,p.x);
            bottom = std::min(bottom,p.y); top = std::max(top,p.y);
            nearest = std::min(nearest,p.z);
        }
        // Positive clip w makes corner extrema sufficient. Keep depth ties,
        // edge rounding and any uncertain clip-plane intersections.
        for (int y=int(std::max(0.,bottom-1))/tile; y<=int(std::min(height-1.,top+1))/tile; ++y)
            for (int x=int(std::max(0.,left-1))/tile; x<=int(std::min(width-1.,right+1))/tile; ++x)
                if (depth[y*pitch+x] >= nearest-1e-5) return false;
        return true;
    }

    void prepare(GpuExecutorState &s, const RenderPlan &plan, const SceneSnapshot &snapshot) {
        state = &s;
        covered = rejected = 0;
        elapsed = 0;
        enabled = trial && plan.camera().enabled && !plan.camera().orthographic &&
                  plan.clip_planes().empty() && !plan.full_detail();
        if (!enabled) return;
        const auto start = std::chrono::steady_clock::now();
        width = s.viewport_width;
        height = s.viewport_height;
        pitch = (width+tile-1)/tile;
        rows = (height+tile-1)/tile;
        depth.assign(pitch*rows,1);
        const auto &vp = plan.view_projection();
        const auto opaque = [&](const auto &batch) {
            const auto *material = snapshot.find_material(batch.key.material);
            return material && material_in_surface_buffer(*material->state);
        };
        for (const auto &batch : s.batches) {
            if (batch.records.empty() || batch.skip_display) continue;
            const auto found = s.geometry_resources.find(batch.key.geometry);
            if (found == s.geometry_resources.end() || !found->second.simple_occluder ||
                !found->second.pick_buffer || !opaque(batch)) continue;
            const auto *resource = snapshot.find_geometry(batch.key.geometry);
            if (!resource) continue;
            for (const auto &record : batch.records) {
                // Shortlist nearby meshes only. This affects coverage, never the far plane.
                const auto &m = record.transform;
                const float w = vp[3]*m[12]+vp[7]*m[13]+vp[11]*m[14]+vp[15];
                if (std::abs(w) <= 12) add(vp,m,*resource->payload);
            }
        }
        ranges.resize(s.batches.size());
        for (size_t index=0; index<s.batches.size(); ++index) {
            auto &runs = ranges[index];
            runs.clear();
            const auto &batch = s.batches[index];
            if (batch.skip_display || batch.records.empty()) continue;
            const auto found = s.geometry_resources.find(batch.key.geometry);
            if (found == s.geometry_resources.end() || !found->second.pick_buffer || !opaque(batch)) continue;
            const auto &bounds = found->second.face_stroke_bounds;
            for (uint32_t i=0; i<batch.records.size(); ++i) {
                if (bounds.valid && hidden(vp,batch.records[i].transform,bounds)) {
                    ++rejected;
                    continue;
                }
                if (runs.empty() || runs.back().first + runs.back().count != i) runs.push_back({i,1});
                else ++runs.back().count;
            }
        }
        elapsed = std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-start).count();
    }

    // Outside timed capture. Store all three raw targets for bitwise comparison.
    bool audit(const std::filesystem::path &directory, int frame) const {
        if (!state) return false;
        std::ofstream file(directory / (std::to_string(frame)+".prepass"), std::ios::binary);
        const auto w = state->viewport_width, h = state->viewport_height;
        std::vector<uint8_t> pixels(w*h*4);
        for (auto image : {state->pick_color,state->pick_subelement,state->surface_distances}) {
            if (read_back_pick_image(*state,image,w,h,pixels.size(),pixels.data()) != NKGPU_OK) return false;
            file.write(reinterpret_cast<const char *>(pixels.data()),pixels.size());
        }
        return bool(file.flush());
    }
};
} // namespace nkscene::bench
