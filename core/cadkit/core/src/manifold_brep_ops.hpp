#pragma once

// Shell, draft, chamfer and fillet on triangle meshes, for the Manifold FeatureGraph executor.
//
// Both families work from `SolidTopology`, which recovers planes, surfaces and sharp edges from a
// watertight mesh:
//   - Shell and draft move face planes and re-solve every vertex from the planes that meet there, so
//     the mesh keeps its connectivity (`offset_planes`). This is exact for planar solids, convex or
//     not, and treats a faceted cylinder as the prism it is.
//   - Chamfer and fillet sweep a cross-section along runs of selected edges on a planar face, mitred
//     at each vertex (`finish_edges`). Cutters are subtracted on convex edges and added on concave ones.
//
// Nothing here guesses: geometry outside these rules is reported as unsupported and left unchanged.
// Header-only so the browser build, which compiles `manifold_feature_graph.cpp` alone, needs no
// change to its source list. No OCCT, no exceptions.

#include <manifold/manifold.h>
#include <manifold/polygon.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <map>
#include <numeric>
#include <unordered_map>
#include <utility>
#include <vector>

namespace cadkit {
namespace manifold_brep {

using manifold::vec3;
namespace la = manifold::la;

inline constexpr double kPi = 3.14159265358979323846;
inline constexpr int kNone = -1;

// Which op made each original mesh, and how coarsely that op facets its curves.
struct SourceOps {
    struct Entry {
        int op = kNone;
        double facet_deg = 0.0; // 0 for ops that make planar faces only
    };
    std::unordered_map<std::uint32_t, Entry> by_original;

    // `solid` as one original mesh attributed to `op`.
    manifold::Manifold tag(const manifold::Manifold& solid, int op, double facet_deg) {
        manifold::Manifold original = solid.AsOriginal();
        if (original.OriginalID() >= 0) {
            by_original[static_cast<std::uint32_t>(original.OriginalID())] = {op, facet_deg};
        }
        return original;
    }
};

class DisjointSets {
public:
    explicit DisjointSets(std::size_t n) : parent_(n) { std::iota(parent_.begin(), parent_.end(), 0); }
    int find(int i) {
        while (parent_[static_cast<std::size_t>(i)] != i) {
            auto& p = parent_[static_cast<std::size_t>(i)];
            p = parent_[static_cast<std::size_t>(p)];
            i = p;
        }
        return i;
    }
    void unite(int a, int b) {
        a = find(a);
        b = find(b);
        if (a != b) parent_[static_cast<std::size_t>(std::max(a, b))] = std::min(a, b);
    }
    // Dense labels in order of first appearance.
    std::vector<int> labels(int& out_count) {
        std::vector<int> dense(parent_.size(), kNone);
        std::vector<int> result(parent_.size());
        out_count = 0;
        for (std::size_t i = 0; i < parent_.size(); ++i) {
            auto& label = dense[static_cast<std::size_t>(find(static_cast<int>(i)))];
            if (label == kNone) label = out_count++;
            result[i] = label;
        }
        return result;
    }

private:
    std::vector<int> parent_;
};

template <typename T>
decltype(auto) at(T& values, int i) {
    return values[static_cast<std::size_t>(i)];
}

inline int next_half(int h) { return h % 3 == 2 ? h - 2 : h + 1; }

struct Plane {
    vec3 normal{0.0, 0.0, 0.0};
    double offset = 0.0;
};

struct SolidTopology {
    std::vector<vec3> vertices;
    std::vector<int> start;       // half-edge -> start vertex; half-edge 3t+k belongs to triangle t
    std::vector<int> twin;        // half-edge -> opposite half-edge
    std::vector<int> tri_op;      // triangle -> op that made it, or kNone
    std::vector<int> tri_plane;   // triangle -> `planes` index (coplanar region, across ops)
    std::vector<int> tri_face;    // triangle -> CAD face (smooth region made by one op)
    std::vector<int> tri_surface; // triangle -> faces joined across coplanar seams
    std::vector<Plane> planes;
    std::vector<double> plane_area;
    std::vector<int> plane_surface;
    std::vector<int> surface_plane_count;
    std::vector<char> sharp;      // half-edge -> its two sides meet at a visible angle
    int face_count = 0;
    double scale = 1.0;

    int triangle_count() const { return static_cast<int>(tri_op.size()); }
    int half_count() const { return static_cast<int>(start.size()); }
    int end(int h) const { return at(start, next_half(h)); }
    const vec3& from(int h) const { return at(vertices, at(start, h)); }
    const vec3& to(int h) const { return at(vertices, end(h)); }
    int plane_of(int h) const { return at(tri_plane, h / 3); }
    int surface_of(int h) const { return at(tri_surface, h / 3); }
    int op_of(int h) const { return at(tri_op, h / 3); }
    vec3 direction(int h) const { return la::normalize(to(h) - from(h)); }
    bool planar_surface(int plane) const { return at(surface_plane_count, at(plane_surface, plane)) == 1; }

    // Direction in the half-edge's own face, away from the edge.
    vec3 inward(int h) const {
        return la::normalize(la::cross(at(planes, plane_of(h)).normal, direction(h)));
    }
    bool convex(int h) const {
        return la::dot(inward(h), at(planes, plane_of(at(twin, h))).normal) < 0.0;
    }

    // The next half-edge around the outline of the plane that `h` bounds.
    int next_boundary(int h) const {
        int next = next_half(h);
        while (plane_of(at(twin, next)) == plane_of(h)) next = next_half(at(twin, next));
        return next;
    }

    // Winding number test. `p` must not lie on the surface.
    bool contains(const vec3& p) const {
        double solid_angle = 0.0;
        for (int t = 0; t < triangle_count(); ++t) {
            const vec3 a = from(3 * t) - p;
            const vec3 b = from(3 * t + 1) - p;
            const vec3 c = from(3 * t + 2) - p;
            const double la_ = la::length(a);
            const double lb = la::length(b);
            const double lc = la::length(c);
            solid_angle += 2.0 * std::atan2(
                la::dot(a, la::cross(b, c)),
                la_ * lb * lc + la::dot(a, b) * lc + la::dot(b, c) * la_ + la::dot(c, a) * lb);
        }
        return solid_angle > 2.0 * kPi;
    }

    // Recover the topology of `gl`. False when the mesh is not a closed 2-manifold.
    static bool build(const manifold::MeshGL64& gl, const SourceOps& sources, SolidTopology& out);
};

inline bool SolidTopology::build(
    const manifold::MeshGL64& gl, const SourceOps& sources, SolidTopology& out) {
    out = {};
    const std::size_t num_vert = static_cast<std::size_t>(gl.NumVert());
    const std::size_t num_tri = static_cast<std::size_t>(gl.NumTri());
    if (num_vert == 0u || num_tri == 0u ||
        num_tri > static_cast<std::size_t>(std::numeric_limits<int>::max() / 3)) {
        return false;
    }

    out.vertices.resize(num_vert);
    vec3 lo(std::numeric_limits<double>::infinity());
    vec3 hi(-std::numeric_limits<double>::infinity());
    for (std::size_t v = 0; v < num_vert; ++v) {
        const std::size_t base = v * static_cast<std::size_t>(gl.numProp);
        out.vertices[v] = {gl.vertProperties[base], gl.vertProperties[base + 1u], gl.vertProperties[base + 2u]};
        lo = la::min(lo, out.vertices[v]);
        hi = la::max(hi, out.vertices[v]);
    }
    out.scale = std::max(la::length(hi - lo), 1e-12);

    // Vertices split for their normals are one vertex here.
    std::vector<int> merged(num_vert);
    std::iota(merged.begin(), merged.end(), 0);
    for (std::size_t i = 0; i < gl.mergeFromVert.size(); ++i) {
        merged[static_cast<std::size_t>(gl.mergeFromVert[i])] = static_cast<int>(gl.mergeToVert[i]);
    }
    out.start.resize(num_tri * 3u);
    for (std::size_t h = 0; h < out.start.size(); ++h) {
        int v = static_cast<int>(gl.triVerts[h]);
        while (at(merged, v) != v) v = at(merged, v);
        out.start[h] = v;
    }

    // Pair half-edges by looking through those that leave each one's end vertex.
    out.twin.assign(out.start.size(), kNone);
    std::vector<int> first_leaving(num_vert + 1u, 0);
    for (const int v : out.start) ++at(first_leaving, v + 1);
    std::partial_sum(first_leaving.begin(), first_leaving.end(), first_leaving.begin());
    std::vector<int> leaving(out.start.size());
    std::vector<int> fill(first_leaving.begin(), first_leaving.end() - 1);
    for (int h = 0; h < out.half_count(); ++h) at(leaving, at(fill, at(out.start, h))++) = h;
    for (int h = 0; h < out.half_count(); ++h) {
        const int v = out.end(h);
        for (int i = at(first_leaving, v); i < at(first_leaving, v + 1); ++i) {
            const int candidate = at(leaving, i);
            if (out.end(candidate) != at(out.start, h)) continue;
            if (at(out.twin, h) != kNone ||
                (at(out.twin, candidate) != kNone && at(out.twin, candidate) != h)) return false;
            at(out.twin, h) = candidate;
        }
    }
    if (std::find(out.twin.begin(), out.twin.end(), kNone) != out.twin.end()) return false;

    out.tri_op.assign(num_tri, kNone);
    std::vector<double> facet_deg(num_tri, 0.0);
    std::vector<std::size_t> tri_run(num_tri, 0u);
    for (std::size_t run = 0; run < gl.runOriginalID.size() && run + 1u < gl.runIndex.size(); ++run) {
        const auto source = sources.by_original.find(gl.runOriginalID[run]);
        for (std::size_t t = static_cast<std::size_t>(gl.runIndex[run]) / 3u;
             t < static_cast<std::size_t>(gl.runIndex[run + 1u]) / 3u; ++t) {
            tri_run[t] = run;
            if (source == sources.by_original.end()) continue;
            out.tri_op[t] = source->second.op;
            facet_deg[t] = source->second.facet_deg;
        }
    }

    // Planes. Slivers have no reliable normal, so they join the triangle across their longest edge.
    std::vector<vec3> area_normal(num_tri);
    std::vector<int> sliver_edge(num_tri, kNone);
    for (int t = 0; t < out.triangle_count(); ++t) {
        at(area_normal, t) = la::cross(out.to(3 * t) - out.from(3 * t), out.from(3 * t + 2) - out.from(3 * t));
        int longest = 3 * t;
        for (int h = 3 * t; h < 3 * t + 3; ++h) {
            if (la::length(out.to(h) - out.from(h)) > la::length(out.to(longest) - out.from(longest))) longest = h;
        }
        const double base = la::length(out.to(longest) - out.from(longest));
        if (la::length(at(area_normal, t)) <= base * out.scale * 1e-8) at(sliver_edge, t) = longest;
    }
    DisjointSets plane_sets(num_tri);
    for (int h = 0; h < out.half_count(); ++h) {
        const int a = h / 3;
        const int b = at(out.twin, h) / 3;
        if (at(sliver_edge, a) == h) plane_sets.unite(a, b);
        if (at(sliver_edge, a) != kNone || at(sliver_edge, b) != kNone || a > b) continue;
        const bool same_source_face = !gl.faceID.empty() && at(tri_run, a) == at(tri_run, b) &&
            at(gl.faceID, a) == at(gl.faceID, b);
        const double cosine = la::dot(la::normalize(at(area_normal, a)), la::normalize(at(area_normal, b)));
        if (same_source_face || cosine > 1.0 - 1e-10) plane_sets.unite(a, b);
    }
    int plane_count = 0;
    out.tri_plane = plane_sets.labels(plane_count);
    out.planes.resize(static_cast<std::size_t>(plane_count));
    out.plane_area.assign(static_cast<std::size_t>(plane_count), 0.0);
    for (int t = 0; t < out.triangle_count(); ++t) {
        at(out.planes, at(out.tri_plane, t)).normal += at(area_normal, t);
    }
    for (auto& plane : out.planes) {
        const double length = la::length(plane.normal);
        if (!(length > 0.0)) return false;
        plane.normal /= length;
    }
    for (int t = 0; t < out.triangle_count(); ++t) {
        const int p = at(out.tri_plane, t);
        const double area = la::length(at(area_normal, t));
        const vec3 center = (out.from(3 * t) + out.from(3 * t + 1) + out.from(3 * t + 2)) / 3.0;
        at(out.plane_area, p) += area;
        at(out.planes, p).offset += area * la::dot(at(out.planes, p).normal, center);
    }
    for (int p = 0; p < plane_count; ++p) at(out.planes, p).offset /= at(out.plane_area, p);

    // Sharp edges, and the smooth regions between them. A coarse curve turns by a whole facet at a time.
    constexpr double kSharpDeg = 15.5;
    constexpr double kMaxFacetDeg = 40.0;
    out.sharp.assign(out.start.size(), 0);
    DisjointSets face_sets(num_tri);
    DisjointSets surface_sets(num_tri);
    for (int h = 0; h < out.half_count(); ++h) {
        const int a = h / 3;
        const int b = at(out.twin, h) / 3;
        const bool coplanar = at(out.tri_plane, a) == at(out.tri_plane, b);
        const bool same_op = at(out.tri_op, a) == at(out.tri_op, b);
        const double limit = same_op
            ? std::max(kSharpDeg, std::min(kMaxFacetDeg, at(facet_deg, a) * 1.05))
            : kSharpDeg;
        const double cosine = la::dot(
            at(out.planes, at(out.tri_plane, a)).normal, at(out.planes, at(out.tri_plane, b)).normal);
        at(out.sharp, h) = !coplanar && cosine < std::cos(limit * (kPi / 180.0)) ? 1 : 0;
        if (at(out.sharp, h)) continue;
        if (same_op) face_sets.unite(a, b);
        if (same_op || coplanar) surface_sets.unite(a, b);
    }
    out.tri_face = face_sets.labels(out.face_count);
    int surface_count = 0;
    out.tri_surface = surface_sets.labels(surface_count);
    out.plane_surface.assign(static_cast<std::size_t>(plane_count), kNone);
    out.surface_plane_count.assign(static_cast<std::size_t>(surface_count), 0);
    for (int t = 0; t < out.triangle_count(); ++t) {
        int& surface = at(out.plane_surface, at(out.tri_plane, t));
        if (surface != kNone) continue;
        surface = at(out.tri_surface, t);
        ++at(out.surface_plane_count, surface);
    }
    return true;
}

inline bool build_topology(const manifold::Manifold& solid, const SourceOps& sources, SolidTopology& out) {
    return SolidTopology::build(solid.GetMeshGL64(), sources, out);
}

// Number the CAD edges: half-edge -> connected chain of sharp edges between the same two regions of
// `region` (per triangle), or kNone for a half-edge that is not sharp.
inline std::vector<int> edge_chains(const SolidTopology& topo, const std::vector<int>& region) {
    std::vector<int> chain(topo.start.size(), kNone);
    std::map<std::pair<int, int>, std::vector<int>> between;
    for (int h = 0; h < topo.half_count(); ++h) {
        const int twin = at(topo.twin, h);
        if (h < twin && at(topo.sharp, h)) between[std::minmax(at(region, h / 3), at(region, twin / 3))].push_back(h);
    }
    int next_id = 0;
    for (const auto& entry : between) {
        const auto& edges = entry.second;
        DisjointSets joined(edges.size());
        std::unordered_map<int, int> seen;
        for (std::size_t i = 0; i < edges.size(); ++i) {
            for (const int v : {at(topo.start, edges[i]), topo.end(edges[i])}) {
                const auto inserted = seen.emplace(v, static_cast<int>(i));
                if (!inserted.second) joined.unite(inserted.first->second, static_cast<int>(i));
            }
        }
        int count = 0;
        const auto labels = joined.labels(count);
        for (std::size_t i = 0; i < edges.size(); ++i) {
            at(chain, edges[i]) = next_id + labels[i];
            at(chain, at(topo.twin, edges[i])) = next_id + labels[i];
        }
        next_id += count;
    }
    return chain;
}

inline bool usable(const manifold::Manifold& solid) {
    return solid.Status() == manifold::Manifold::Error::NoError && !solid.IsEmpty() && solid.Volume() > 0.0;
}

// ---------------------------------------------------------------------------------------------------
// Moving planes: shell and draft

// Triangulate one plane of `topo` anew from its outline, now at `positions`. Appends vertex indices to
// `out`. False when the outline crosses itself or an edge has turned around.
inline bool retriangulate_plane(const SolidTopology& topo, const std::vector<int>& boundary, const vec3& normal,
    const std::vector<vec3>& positions, std::vector<int>& out) {
    const vec3 u = la::normalize(la::cross(std::abs(normal.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0), normal));
    const vec3 v = la::cross(normal, u);
    const auto flat = [&](int vertex) {
        const vec3& p = at(positions, vertex);
        return manifold::vec2(la::dot(p, u), la::dot(p, v));
    };
    const auto turn = [](const manifold::vec2& a, const manifold::vec2& b, const manifold::vec2& c) {
        return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
    };
    for (std::size_t i = 0; i < boundary.size(); ++i) {
        const int h = boundary[i];
        const int a = at(topo.start, h);
        const int b = topo.end(h);
        if (!(la::dot(at(positions, b) - at(positions, a), topo.to(h) - topo.from(h)) > 0.0)) return false;
        for (std::size_t k = i + 1u; k < boundary.size(); ++k) {
            const int c = at(topo.start, boundary[k]);
            const int d = topo.end(boundary[k]);
            if (a == c || a == d || b == c || b == d) continue;
            if (turn(flat(a), flat(b), flat(c)) * turn(flat(a), flat(b), flat(d)) <= 0.0 &&
                turn(flat(c), flat(d), flat(a)) * turn(flat(c), flat(d), flat(b)) <= 0.0) {
                return false;
            }
        }
    }
    manifold::PolygonsIdx loops;
    std::vector<int> pending = boundary;
    while (!pending.empty()) {
        manifold::SimplePolygonIdx loop;
        const int first = pending.back();
        for (int h = first; h != kNone;) {
            const auto found = std::find(pending.begin(), pending.end(), h);
            if (found == pending.end()) return false;
            pending.erase(found);
            loop.push_back({flat(at(topo.start, h)), at(topo.start, h)});
            h = topo.next_boundary(h);
            if (h == first) h = kNone;
        }
        loops.push_back(std::move(loop));
    }
    for (const auto& tri : manifold::TriangulateIdx(loops)) out.insert(out.end(), {tri[0], tri[1], tri[2]});
    return true;
}

// `solid` with each plane of `topo` replaced by the matching entry of `moved`: the same faces and edges,
// every vertex where its planes now meet. `gl` is the mesh `topo` was built from, whose op attribution is
// kept. False when four or more planes no longer share a point, or when a face no longer exists.
inline bool offset_planes(
    const manifold::MeshGL64& gl,
    const SolidTopology& topo,
    const std::vector<Plane>& moved,
    manifold::Manifold& out) {
    std::vector<std::vector<int>> vertex_planes(topo.vertices.size());
    for (int h = 0; h < topo.half_count(); ++h) {
        auto& list = at(vertex_planes, at(topo.start, h));
        const int p = topo.plane_of(h);
        if (std::find(list.begin(), list.end(), p) == list.end()) list.push_back(p);
    }

    const double tolerance = topo.scale * 1e-6;
    std::vector<vec3> positions = topo.vertices;
    for (std::size_t v = 0; v < positions.size(); ++v) {
        // Gram-Schmidt over the planes, most independent first. Fewer than three independent planes
        // (a vertex inside a face or along an edge) leaves the shortest move that satisfies them.
        std::array<vec3, 3> basis;
        std::array<double, 3> along{};
        std::size_t rank = 0u;
        std::vector<int> pending = vertex_planes[v];
        while (!pending.empty()) {
            std::size_t best = 0u;
            double best_length = -1.0;
            vec3 best_residual(0.0);
            double best_height = 0.0;
            for (std::size_t i = 0; i < pending.size(); ++i) {
                const Plane& plane = at(moved, pending[i]);
                vec3 residual = plane.normal;
                double height = plane.offset - la::dot(plane.normal, topo.vertices[v]);
                for (std::size_t k = 0; k < rank; ++k) {
                    const double share = la::dot(plane.normal, basis[k]);
                    residual -= share * basis[k];
                    height -= share * along[k];
                }
                const double length = la::length(residual);
                if (length > best_length) {
                    best = i;
                    best_length = length;
                    best_residual = residual;
                    best_height = height;
                }
            }
            if (rank == 3u || best_length < 1e-4) {
                for (const int p : pending) {
                    const Plane& plane = at(moved, p);
                    double height = plane.offset - la::dot(plane.normal, topo.vertices[v]);
                    for (std::size_t k = 0; k < rank; ++k) height -= la::dot(plane.normal, basis[k]) * along[k];
                    if (std::abs(height) > tolerance) return false;
                }
                break;
            }
            basis[rank] = best_residual / best_length;
            along[rank] = best_height / best_length;
            ++rank;
            pending.erase(pending.begin() + static_cast<std::ptrdiff_t>(best));
        }
        for (std::size_t k = 0; k < rank; ++k) positions[v] += along[k] * basis[k];
    }

    // A face can keep its outline and still fold its old triangles over; those are triangulated again.
    std::vector<char> folded(topo.planes.size(), 0);
    for (int t = 0; t < topo.triangle_count(); ++t) {
        const vec3& a = at(positions, at(topo.start, 3 * t));
        const vec3& b = at(positions, at(topo.start, 3 * t + 1));
        const vec3& c = at(positions, at(topo.start, 3 * t + 2));
        const int plane = at(topo.tri_plane, t);
        if (la::dot(la::cross(b - a, c - a), at(moved, plane).normal) < -tolerance * topo.scale * 1e-3) {
            at(folded, plane) = 1;
        }
    }
    std::vector<std::vector<int>> boundary(topo.planes.size());
    for (int h = 0; h < topo.half_count(); ++h) {
        const int plane = topo.plane_of(h);
        if (at(folded, plane) && topo.plane_of(at(topo.twin, h)) != plane) at(boundary, plane).push_back(h);
    }

    manifold::MeshGL64 mesh;
    mesh.numProp = 3;
    mesh.vertProperties.reserve(positions.size() * 3u);
    for (const vec3& p : positions) mesh.vertProperties.insert(mesh.vertProperties.end(), {p.x, p.y, p.z});
    std::vector<int> triangles;
    triangles.reserve(topo.start.size());
    for (std::size_t run = 0; run < gl.runOriginalID.size() && run + 1u < gl.runIndex.size(); ++run) {
        const std::size_t run_start = triangles.size();
        for (int h = static_cast<int>(gl.runIndex[run]); h < static_cast<int>(gl.runIndex[run + 1u]); h += 3) {
            const int plane = topo.plane_of(h);
            if (!at(folded, plane)) {
                for (int k = 0; k < 3; ++k) triangles.push_back(at(topo.start, h + k));
            } else if (!at(boundary, plane).empty()) {
                if (!retriangulate_plane(topo, at(boundary, plane), at(moved, plane).normal, positions, triangles)) {
                    return false;
                }
                at(boundary, plane).clear();
            }
        }
        if (triangles.size() == run_start) continue;
        mesh.runIndex.push_back(run_start);
        mesh.runOriginalID.push_back(gl.runOriginalID[run]);
    }
    mesh.runIndex.push_back(triangles.size());
    mesh.triVerts.assign(triangles.begin(), triangles.end());
    out = manifold::Manifold(mesh);
    return usable(out);
}

// ---------------------------------------------------------------------------------------------------
// Edge finishing: chamfer and fillet

enum class EdgeFinish { Chamfer, Fillet };

struct FinishResult {
    int finished = 0;    // mesh edges the finish was applied to
    int unsupported = 0; // selected mesh edges left as they were
};

class EdgeFinisher {
public:
    EdgeFinisher(const SolidTopology& topo, EdgeFinish finish, double amount, int segments)
        : topo_(topo), finish_(finish), amount_(amount), segments_(std::max(segments, 8)),
          state_(topo.start.size(), kUnselected), inward_(topo.start.size()), boundary_(topo.planes.size()) {
        for (int h = 0; h < topo.half_count(); ++h) {
            if (topo.plane_of(h) == topo.plane_of(at(topo.twin, h))) continue;
            at(boundary_, topo.plane_of(h)).push_back(h);
            at(inward_, h) = topo.inward(h);
        }
    }

    // Build the cutters and fillers for every sharp edge that `select(half_edge)` accepts.
    template <typename Select>
    FinishResult run(Select select) {
        for (int h = 0; h < topo_.half_count(); ++h) {
            if (h < at(topo_.twin, h) && at(topo_.sharp, h) && select(h)) set_state(h, kSelected);
        }

        std::vector<int> by_area(topo_.planes.size());
        std::iota(by_area.begin(), by_area.end(), 0);
        std::stable_sort(by_area.begin(), by_area.end(), [&](int a, int b) {
            return at(topo_.plane_area, a) > at(topo_.plane_area, b);
        });
        // Whole loops first: they mitre at inner corners and follow curved rims, which open runs cannot.
        for (const bool closed : {true, false}) {
            for (const int plane : by_area) {
                for (const int h : at(boundary_, plane)) {
                    if (at(state_, h) == kSelected) sweep_from(h, closed);
                }
            }
        }
        add_corners();

        FinishResult result;
        for (int h = 0; h < topo_.half_count(); ++h) {
            if (h > at(topo_.twin, h)) continue;
            result.finished += at(state_, h) == kFinished ? 1 : 0;
            result.unsupported += at(state_, h) == kSelected ? 1 : 0;
        }
        cutter_ = combine(cutters_);
        filler_ = combine(fillers_);
        return result;
    }

    // Material to remove from convex edges and to add to concave ones. Empty when there is none.
    const manifold::Manifold& cutter() const { return cutter_; }
    const manifold::Manifold& filler() const { return filler_; }

private:
    enum State : char { kUnselected, kSelected, kFinished };

    struct Point {
        double x; // into the run's face
        double y; // along the run's (convex-side) normal
    };

    struct Section {
        std::vector<Point> points;
        double reach = 0.0; // how far along each face the finish extends
    };

    // The angle an edge makes, seen in the plane across it. For concave edges the solid is taken inside
    // out, so that one description serves both.
    struct Corner {
        bool convex = true;
        double sign = 1.0;
        Point other_normal{0.0, 0.0};
    };

    void set_state(int h, State state) {
        at(state_, h) = state;
        at(state_, at(topo_.twin, h)) = state;
    }

    static manifold::Manifold combine(const std::vector<manifold::Manifold>& parts) {
        return parts.empty() ? manifold::Manifold() : manifold::Manifold::BatchBoolean(parts, manifold::OpType::Add);
    }

    Corner corner_of(int h) const {
        Corner corner;
        corner.convex = topo_.convex(h);
        corner.sign = corner.convex ? 1.0 : -1.0;
        const vec3 other = corner.sign * at(topo_.planes, topo_.plane_of(at(topo_.twin, h))).normal;
        const vec3 normal = corner.sign * at(topo_.planes, topo_.plane_of(h)).normal;
        corner.other_normal = {la::dot(other, at(inward_, h)), la::dot(other, normal)};
        return corner;
    }

    // The same corner, so one cross-section fits both edges.
    static bool same_corner(const Corner& a, const Corner& b) {
        return a.convex == b.convex && std::abs(a.other_normal.x - b.other_normal.x) < 2e-3 &&
            std::abs(a.other_normal.y - b.other_normal.y) < 2e-3;
    }

    bool make_section(const Corner& corner, Section& out) const {
        const Point n2 = corner.other_normal;
        Point t2{n2.y, -n2.x};
        if (t2.y > 0.0) t2 = {-t2.x, -t2.y};
        const double interior = std::acos(std::max(-1.0, std::min(1.0, t2.x)));
        if (interior < 20.0 * (kPi / 180.0) || interior > 165.0 * (kPi / 180.0)) return false;

        out.points.clear();
        if (finish_ == EdgeFinish::Chamfer) {
            out.reach = amount_;
            out.points = {{amount_, 0.0}, {amount_ * t2.x, amount_ * t2.y}};
        } else {
            out.reach = amount_ / std::tan(interior * 0.5);
            // Fillets are small next to the parts they round: half the facets of a full-size circle do.
            // Inner points sit just outside the arc so that the facets enclose the arc's own area.
            const double sweep = kPi - interior;
            const int steps = std::max(3, static_cast<int>(std::ceil(segments_ * sweep / (4.0 * kPi))));
            const double inner = steps - 2.0;
            const double radius = amount_ *
                (std::sqrt(1.0 + inner * sweep / std::sin(sweep / steps)) - 1.0) / inner;
            for (int k = 0; k <= steps; ++k) {
                const double angle = kPi * 0.5 + sweep * k / steps;
                const double at_radius = k == 0 || k == steps ? amount_ : radius;
                out.points.push_back(
                    {out.reach + at_radius * std::cos(angle), at_radius * std::sin(angle) - amount_});
            }
            out.points.back() = {out.reach * t2.x, out.reach * t2.y};
        }
        // Reach slightly past both faces so that the cut leaves no skin.
        const double over = overhang(out.reach);
        const double mitre = over / (1.0 + n2.y);
        const Point last = out.points.back();
        out.points.push_back({last.x + over * n2.x, last.y + over * n2.y});
        out.points.push_back({mitre * n2.x, mitre * (1.0 + n2.y)});
        out.points.push_back({out.points.front().x, over});
        return true;
    }

    double overhang(double reach) const { return std::max(reach * 1e-3, topo_.scale * 1e-6); }

    // The face beside `h` is wide enough for the finish, and for the one coming from its far side.
    bool has_room(int h, double reach) const {
        const vec3 origin = topo_.from(h);
        const vec3 along = topo_.direction(h);
        const vec3 inward = at(inward_, h);
        const double length = la::length(topo_.to(h) - origin);
        const double tolerance = topo_.scale * 1e-7;
        for (const int other : at(boundary_, topo_.plane_of(h))) {
            if (other == h || la::dot(at(inward_, other), inward) > -0.5) continue;
            const double a = la::dot(topo_.from(other) - origin, along);
            const double b = la::dot(topo_.to(other) - origin, along);
            if (std::max(a, b) < tolerance || std::min(a, b) > length - tolerance) continue;
            // Only the stretch of the other edge that lies straight across from this one counts.
            const auto depth_at = [&](double station) {
                const double share = std::abs(b - a) < tolerance ? 0.0 : (station - a) / (b - a);
                return la::dot(topo_.from(other) + share * (topo_.to(other) - topo_.from(other)) - origin, inward);
            };
            const double gap = std::min(depth_at(std::max(0.0, std::min(a, b))), depth_at(std::min(length, std::max(a, b))));
            if (gap < -tolerance) continue;
            const double needed = at(state_, other) == kUnselected ? reach : 2.0 * reach;
            if (gap < needed - tolerance) return false;
        }
        return true;
    }

    // Finish the longest run through `h` that one cross-section fits. With `closed`, whole loops only.
    void sweep_from(int h, bool closed) {
        const Corner corner = corner_of(h);
        const auto continues = [&](int candidate) {
            return at(state_, candidate) == kSelected && same_corner(corner, corner_of(candidate));
        };
        std::vector<int> run{h};
        bool loop = false;
        for (int next = topo_.next_boundary(h); continues(next); next = topo_.next_boundary(next)) {
            if (next == h) {
                loop = true;
                break;
            }
            if (run.size() > at(boundary_, topo_.plane_of(h)).size()) return;
            run.push_back(next);
        }
        if (loop != closed) return;
        if (!loop) {
            // Extend backwards too, by finding which boundary edge leads here.
            for (bool grew = true; grew;) {
                grew = false;
                for (const int candidate : at(boundary_, topo_.plane_of(h))) {
                    if (topo_.end(candidate) != at(topo_.start, run.front()) || !continues(candidate) ||
                        topo_.next_boundary(candidate) != run.front()) {
                        continue;
                    }
                    run.insert(run.begin(), candidate);
                    grew = true;
                    break;
                }
            }
        }

        Section section;
        manifold::Manifold tool;
        bool ok = make_section(corner, section);
        for (const int e : run) ok = ok && has_room(e, section.reach) && has_room(at(topo_.twin, e), section.reach);
        ok = ok && sweep(run, loop, corner, section, tool);
        if (!ok) return; // still selected: the face on the other side may do better
        (corner.convex ? cutters_ : fillers_).push_back(tool);
        for (const int e : run) set_state(e, kFinished);
    }

    // How far past `vertex` (0 for none) a run leaving along `outward` has to go. False when it ends
    // against material that is not square to it.
    bool end_extension(int edge, int vertex, const vec3& outward, const Corner& corner,
        const Section& section, double& out_extension) const {
        const vec3 inward = at(inward_, edge);
        const vec3 normal = corner.sign * at(topo_.planes, topo_.plane_of(edge)).normal;
        const vec3 other = corner.sign * at(topo_.planes, topo_.plane_of(at(topo_.twin, edge))).normal;
        const vec3 origin = at(topo_.vertices, vertex);
        const double probe = section.reach * 0.02;
        const vec3 point = origin + probe * outward - probe * 0.5 * la::normalize(normal + other);
        const bool blocked = topo_.contains(point) == corner.convex;

        bool square = false;
        double extension = overhang(section.reach);
        for (int h = 0; h < topo_.half_count(); ++h) {
            if (at(topo_.start, h) != vertex) continue;
            const int plane = topo_.plane_of(h);
            if (plane == topo_.plane_of(edge) || plane == topo_.plane_of(at(topo_.twin, edge))) continue;
            const vec3 end_normal = corner.sign * at(topo_.planes, plane).normal;
            const double facing = la::dot(end_normal, outward);
            square = square || std::abs(facing) > 0.9999;
            if (facing < 0.05) continue;
            for (const Point& p : section.points) {
                extension = std::max(extension, overhang(section.reach) -
                    la::dot(p.x * inward + p.y * normal, end_normal) / facing);
            }
        }
        out_extension = blocked ? 0.0 : extension;
        return blocked ? square : extension < 4.0 * section.reach;
    }

    bool sweep(const std::vector<int>& run, bool loop, const Corner& corner, const Section& section,
        manifold::Manifold& out) const {
        const std::size_t count = run.size();
        const std::size_t stations = loop ? count : count + 1u;
        const std::size_t m = section.points.size();
        const vec3 normal = corner.sign * at(topo_.planes, topo_.plane_of(run.front())).normal;
        if (loop && count < 3u) return false;

        std::vector<vec3> origin(stations);
        std::vector<vec3> across(stations);
        for (std::size_t i = 0; i < stations; ++i) {
            const int before = i > 0u ? run[i - 1u] : (loop ? run.back() : run.front());
            const int after = i < count ? run[i] : run.back();
            const vec3 a = at(inward_, before);
            const vec3 b = at(inward_, after);
            const double spread = 1.0 + la::dot(a, b);
            if (spread < 0.05) return false;
            origin[i] = i < count ? topo_.from(run[i]) : topo_.to(run.back());
            across[i] = (a + b) / spread;
        }
        if (!loop) {
            double extension = 0.0;
            const vec3 first = -topo_.direction(run.front());
            if (!end_extension(run.front(), at(topo_.start, run.front()), first, corner, section, extension)) return false;
            origin.front() += extension * first;
            const vec3 last = topo_.direction(run.back());
            if (!end_extension(run.back(), topo_.end(run.back()), last, corner, section, extension)) return false;
            origin.back() += extension * last;
        }

        manifold::MeshGL64 mesh;
        mesh.numProp = 3;
        mesh.vertProperties.reserve(stations * m * 3u);
        for (std::size_t i = 0; i < stations; ++i) {
            for (const Point& p : section.points) {
                const vec3 v = origin[i] + p.x * across[i] + p.y * normal;
                mesh.vertProperties.insert(mesh.vertProperties.end(), {v.x, v.y, v.z});
            }
        }
        const auto position = [&](std::size_t i, std::size_t j) {
            const std::size_t base = (i * m + j) * 3u;
            return vec3(mesh.vertProperties[base], mesh.vertProperties[base + 1u], mesh.vertProperties[base + 2u]);
        };
        for (std::size_t i = 0; i < count; ++i) {
            const std::size_t n = (i + 1u) % stations;
            for (std::size_t j = 0; j < m; ++j) {
                // Mitres past the end of a short edge would turn the sweep inside out.
                if (!(la::dot(position(n, j) - position(i, j), topo_.direction(run[i])) > 0.0)) return false;
                const std::size_t k = (j + 1u) % m;
                for (const std::size_t v : {i * m + j, n * m + j, n * m + k, i * m + j, n * m + k, i * m + k}) {
                    mesh.triVerts.push_back(v);
                }
            }
        }
        if (!loop) {
            manifold::SimplePolygonIdx polygon;
            for (std::size_t j = m; j-- > 0u;) { // sections run clockwise
                polygon.push_back({{section.points[j].x, section.points[j].y}, static_cast<int>(j)});
            }
            const auto caps = manifold::TriangulateIdx({polygon});
            if (caps.size() + 2u != m) return false;
            const std::size_t last = (stations - 1u) * m;
            for (const auto& tri : caps) {
                for (const int k : {0, 2, 1}) mesh.triVerts.push_back(static_cast<std::size_t>(tri[k]));
                for (const int k : {0, 1, 2}) mesh.triVerts.push_back(last + static_cast<std::size_t>(tri[k]));
            }
        }
        out = manifold::Manifold(mesh);
        if (out.Status() == manifold::Manifold::Error::NoError && out.Volume() < 0.0) {
            for (std::size_t t = 0; t < mesh.triVerts.size(); t += 3u) std::swap(mesh.triVerts[t + 1u], mesh.triVerts[t + 2u]);
            out = manifold::Manifold(mesh);
        }
        return usable(out);
    }

    // Where three finished edges meet squarely, B-Rep kernels blend the corner as well: an octant of a
    // sphere between fillets, a flat triangle between chamfers.
    void add_corners() {
        std::map<int, std::vector<int>> at_vertex;
        for (int h = 0; h < topo_.half_count(); ++h) {
            if (at(state_, h) == kFinished) at_vertex[at(topo_.start, h)].push_back(h);
        }
        for (const auto& [vertex, edges] : at_vertex) {
            if (edges.size() != 3u) continue;
            const bool convex = topo_.convex(edges[0]);
            std::array<vec3, 3> axes;
            bool square = true;
            for (std::size_t i = 0; i < 3u; ++i) {
                axes[i] = topo_.direction(edges[i]);
                square = square && topo_.convex(edges[i]) == convex;
            }
            for (std::size_t i = 0; i < 3u; ++i) {
                square = square && std::abs(la::dot(axes[i], axes[(i + 1u) % 3u])) < 1e-3;
            }
            if (!square) continue;
            if (la::dot(la::cross(axes[0], axes[1]), axes[2]) < 0.0) std::swap(axes[1], axes[2]);

            const double over = overhang(amount_);
            manifold::Manifold corner = manifold::Manifold::Cube(vec3(amount_ + over)).Translate(vec3(-over));
            if (finish_ == EdgeFinish::Fillet) {
                corner -= manifold::Manifold::Sphere(amount_, std::max(12, segments_ / 2)).Translate(vec3(amount_));
            } else {
                corner = corner.TrimByPlane(vec3(-1.0), -2.0 * amount_ / std::sqrt(3.0));
            }
            (convex ? cutters_ : fillers_).push_back(corner.Transform(
                manifold::mat3x4(axes[0], axes[1], axes[2], at(topo_.vertices, vertex))));
        }
    }

    const SolidTopology& topo_;
    EdgeFinish finish_;
    double amount_;
    int segments_;
    std::vector<char> state_;
    std::vector<vec3> inward_;                // half-edge on a plane's outline -> topo.inward()
    std::vector<std::vector<int>> boundary_; // plane -> its outline
    std::vector<manifold::Manifold> cutters_;
    std::vector<manifold::Manifold> fillers_;
    manifold::Manifold cutter_;
    manifold::Manifold filler_;
};

// ---------------------------------------------------------------------------------------------------
// Ops

struct OpContext {
    SourceOps& sources;
    int op = kNone;
    int segments = 64;

    double facet_deg() const { return 720.0 / segments; } // a fillet has half the facets of a circle
};

// Finish the edges of `solid` that `select` accepts. New faces belong to the context's op.
template <typename Select>
FinishResult finish_edges(OpContext& context, const SolidTopology& topo, EdgeFinish finish, double amount,
    manifold::Manifold& solid, Select select) {
    EdgeFinisher finisher(topo, finish, amount, context.segments);
    FinishResult result = finisher.run(select);
    manifold::Manifold finished = solid;
    if (!finisher.cutter().IsEmpty()) {
        finished = finished - context.sources.tag(finisher.cutter(), context.op, context.facet_deg());
    }
    if (!finisher.filler().IsEmpty()) {
        finished = finished + context.sources.tag(finisher.filler(), context.op, context.facet_deg());
    }
    if (result.finished > 0 && !usable(finished)) return {0, result.finished + result.unsupported};
    solid = finished;
    return result;
}

// A FEATURE_TAG selector: faces made by one op, and the edges around them.
struct TagFilter {
    bool active = false;
    int op = kNone;

    bool face(int tri_op) const { return !active || tri_op == op; }
};

// Whether each plane matches: 1 yes, 0 no, -1 when only part of it carries the tag.
inline std::vector<int> tagged_planes(const SolidTopology& topo, const TagFilter& tag) {
    std::vector<int> result(topo.planes.size(), -2);
    for (int t = 0; t < topo.triangle_count(); ++t) {
        const int match = tag.face(at(topo.tri_op, t)) ? 1 : 0;
        int& plane = at(result, at(topo.tri_plane, t));
        plane = plane == -2 || plane == match ? match : -1;
    }
    return result;
}

struct FaceDirections {
    std::vector<vec3> accepted; // outward normals; empty accepts every direction
};

// CAD_FEATURE_OP_SHELL. `open` selects by tag and direction; with `any_open` false the solid is hollow
// and closed. False when the solid cannot be shelled exactly, leaving `solid` as it was.
inline bool shell(OpContext& context, manifold::Manifold& solid, double thickness, bool outward,
    bool any_open, const FaceDirections& directions, const TagFilter& tag) {
    const manifold::MeshGL64 gl = solid.GetMeshGL64();
    SolidTopology topo;
    if (!SolidTopology::build(gl, context.sources, topo)) return false;

    std::vector<Plane> moved = topo.planes;
    std::vector<Plane> openings;
    const auto tagged = tagged_planes(topo, tag);
    const double sign = outward ? 1.0 : -1.0;
    for (std::size_t p = 0; p < moved.size(); ++p) {
        bool open = any_open && tagged[p] != 0;
        if (open && !directions.accepted.empty()) {
            open = topo.planar_surface(static_cast<int>(p)) &&
                std::any_of(directions.accepted.begin(), directions.accepted.end(), [&](const vec3& d) {
                    return la::dot(d, moved[p].normal) >= 0.95;
                });
        }
        if (open && tagged[p] < 0) return false;
        // The cavity reaches just past an opening; an outward wall ends level with it.
        moved[p].offset += open ? (outward ? 0.0 : thickness * 0.01) : sign * thickness;
        if (open) openings.push_back(moved[p]);
    }
    if (openings.size() == moved.size() || (any_open && openings.empty())) return false;

    manifold::Manifold wall;
    if (!offset_planes(gl, topo, moved, wall)) return false;

    // A wall of even thickness is round on the far side of every corner that it wraps around.
    SolidTopology wall_topo;
    if (!build_topology(wall, context.sources, wall_topo)) return false;
    const auto is_opening = [&](int plane) {
        const Plane& candidate = at(wall_topo.planes, plane);
        return std::any_of(openings.begin(), openings.end(), [&](const Plane& opening) {
            return la::dot(opening.normal, candidate.normal) > 1.0 - 1e-9 &&
                std::abs(opening.offset - candidate.offset) < topo.scale * 1e-6;
        });
    };
    const FinishResult rounded = finish_edges(context, wall_topo, EdgeFinish::Fillet, thickness, wall, [&](int h) {
        return wall_topo.convex(h) == outward && !is_opening(wall_topo.plane_of(h)) &&
            !is_opening(wall_topo.plane_of(at(wall_topo.twin, h)));
    });
    if (rounded.unsupported > 0) return false;

    wall = context.sources.tag(wall, context.op, context.facet_deg());
    const manifold::Manifold result = outward ? wall - solid : solid - wall;
    if (!usable(result)) return false;
    solid = result;
    return true;
}

// CAD_FEATURE_OP_DRAFT: tilt side faces about where they cross the neutral plane through `origin`.
// False when a selected face cannot be tilted exactly, leaving `solid` as it was.
inline bool draft(OpContext& context, manifold::Manifold& solid, const vec3& origin, const vec3& pull,
    double angle_deg, const TagFilter& tag) {
    const manifold::MeshGL64 gl = solid.GetMeshGL64();
    SolidTopology topo;
    if (!SolidTopology::build(gl, context.sources, topo)) return false;

    std::vector<Plane> moved = topo.planes;
    const auto tagged = tagged_planes(topo, tag);
    std::vector<int> side_planes(topo.surface_plane_count.size(), 0);
    const auto is_side = [&](std::size_t p) { return std::abs(la::dot(topo.planes[p].normal, pull)) <= 0.05; };
    for (std::size_t p = 0; p < moved.size(); ++p) {
        if (is_side(p)) ++at(side_planes, topo.plane_surface[p]);
    }
    const double angle = angle_deg * (kPi / 180.0);
    bool any = false;
    for (std::size_t p = 0; p < moved.size(); ++p) {
        if (!is_side(p) || tagged[p] == 0) continue;
        const int surface = topo.plane_surface[p];
        // Part of a curved face faces sideways, but the face as a whole does not.
        if (tagged[p] < 0 || at(side_planes, surface) != at(topo.surface_plane_count, surface)) return false;
        const Plane& plane = topo.planes[p];
        const vec3 level = la::normalize(plane.normal - la::dot(plane.normal, pull) * pull);
        const vec3 hinge = origin +
            level * ((plane.offset - la::dot(plane.normal, origin)) / la::dot(plane.normal, level));
        moved[p].normal = std::cos(angle) * level + std::sin(angle) * pull;
        moved[p].offset = la::dot(moved[p].normal, hinge);
        any = true;
    }
    manifold::Manifold result;
    if (!any || !offset_planes(gl, topo, moved, result)) return false;
    solid = result;
    return true;
}

struct EdgeSelector {
    bool top = false;
    bool bottom = false;
    bool vertical = false;
    vec3 axis{0.0, 0.0, 1.0};
};

// CAD_FEATURE_OP_CHAMFER and CAD_FEATURE_OP_FILLET.
inline FinishResult finish_selected_edges(OpContext& context, manifold::Manifold& solid, EdgeFinish finish,
    double amount, const EdgeSelector& selector, const TagFilter& tag) {
    SolidTopology topo;
    if (!build_topology(solid, context.sources, topo)) return {0, 1};

    // A mesh edge counts as a straight vertical edge only when its whole CAD edge is straight, not
    // when it is one facet of a rim.
    std::vector<char> straight(topo.start.size(), 0);
    if (selector.vertical) {
        const auto chain = edge_chains(topo, topo.tri_surface);
        std::unordered_map<int, int> first;
        std::unordered_map<int, bool> bent;
        for (int h = 0; h < topo.half_count(); ++h) {
            if (at(chain, h) == kNone) continue;
            const int reference = first.emplace(at(chain, h), h).first->second;
            if (la::length(la::cross(topo.direction(reference), topo.direction(h))) > 1e-4) bent[at(chain, h)] = true;
        }
        for (int h = 0; h < topo.half_count(); ++h) {
            at(straight, h) = at(chain, h) != kNone && bent.count(at(chain, h)) == 0u ? 1 : 0;
        }
    }

    const bool every = !selector.top && !selector.bottom && !selector.vertical;
    const auto faces_axis = [&](int plane, double sign) {
        return topo.planar_surface(plane) && sign * la::dot(at(topo.planes, plane).normal, selector.axis) >= 0.95;
    };
    const FinishResult result = finish_edges(context, topo, finish, amount, solid, [&](int h) {
        const int twin = at(topo.twin, h);
        if (!tag.face(topo.op_of(h)) && !tag.face(topo.op_of(twin))) return false;
        if (every) return true;
        const int a = topo.plane_of(h);
        const int b = topo.plane_of(twin);
        return (selector.top && (faces_axis(a, 1.0) || faces_axis(b, 1.0))) ||
            (selector.bottom && (faces_axis(a, -1.0) || faces_axis(b, -1.0))) ||
            (selector.vertical && at(straight, h) &&
                std::abs(la::dot(topo.direction(h), selector.axis)) >= 0.95);
    });
    return result.finished + result.unsupported == 0 ? FinishResult{0, 1} : result;
}

} // namespace manifold_brep
} // namespace cadkit
