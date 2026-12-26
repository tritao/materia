#include "cadkit_internal.hpp"

#include <BRepAlgoAPI_Common.hxx>
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepBuilderAPI_Copy.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepExtrema_DistShapeShape.hxx>
#include <BRepGProp.hxx>
#include <BRep_Builder.hxx>
#include <Extrema_ExtAlgo.hxx>
#include <Extrema_ExtFlag.hxx>
#include <GProp_GProps.hxx>
#include <IntCurvesFace_Intersector.hxx>
#include <NCollection_IndexedMap.hxx>
#include <NCollection_List.hxx>
#include <Standard_Failure.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Compound.hxx>
#include <TopoDS_Edge.hxx>
#include <TopoDS_Face.hxx>
#include <TopoDS_Shape.hxx>
#include <gp_Lin.hxx>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <exception>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <thread>
#include <utility>
#include <vector>

using namespace cadkit_internal;

namespace {

// Fast exact test whether a line segment (p1, p2) can have a 1D overlap > eps with a bilinear patch.
// Returns true ONLY if it is mathematically proven the segment CANNOT overlap by > eps.
bool bilinear_provably_no_1d_overlap(
    const SolidFaceInter& fi,
    const gp_Pnt& p1, const gp_Pnt& p2, double dist, double eps) {
    if (dist <= 1e-6) return false;
    const gp_Dir dir((p2.X() - p1.X()) / dist, (p2.Y() - p1.Y()) / dist, (p2.Z() - p1.Z()) / dist);
    // For a non-planar bilinear patch, a straight segment can only have > eps overlap if
    // the ray-patch polynomial is degenerate/grazing, OR has a near-tangent hit.
    // Checking with t in [-eps, dist + eps] and min_cos_angle = 0.05 (so 2*tau / 0.05 << 0.1*eps):
    const double tau = std::max(fi.tolerance, 1e-6);
    if (2.0 * tau / 0.05 >= 0.1 * eps) return false;
    const int hits = ray_bilinear_hits(fi, p1, dir, -eps, dist + eps, 0.0, 0.05);
    // If hits >= 0, every intersection on [-eps, dist+eps] is an isolated transverse point
    // crossing at angle > ~3 deg (thickness < 0.1*eps), so 1D overlap length is provably < eps!
    return hits >= 0;
}

// Fast exact test whether a line segment (p1, p2) can have a 1D overlap > eps with a cylinder face.
// Returns true ONLY if it is mathematically proven the segment CANNOT overlap by > eps.
bool cylinder_provably_no_1d_overlap(
    const SolidFaceInter& fi,
    const gp_Pnt& p1, const gp_Pnt& p2, double dist, double eps) {
    if (!fi.is_cylinder || dist <= 1e-6 || fi.cyl_radius <= 1e-6) return false;
    const double dx = (p2.X() - p1.X()) / dist;
    const double dy = (p2.Y() - p1.Y()) / dist;
    const double dz = (p2.Z() - p1.Z()) / dist;
    const double ax = fi.cyl_axis.X(), ay = fi.cyl_axis.Y(), az = fi.cyl_axis.Z();
    // Component of dir perpendicular to cylinder axis
    const double da = dx * ax + dy * ay + dz * az;
    const double px = dx - da * ax, py = dy - da * ay, pz = dz - da * az;
    const double plen2 = px * px + py * py + pz * pz;
    const double rx = p1.X() - fi.cyl_origin.X();
    const double ry = p1.Y() - fi.cyl_origin.Y();
    const double rz = p1.Z() - fi.cyl_origin.Z();
    const double ra = rx * ax + ry * ay + rz * az;
    const double qx = rx - ra * ax, qy = ry - ra * ay, qz = rz - ra * az;
    const double tau = std::max(fi.tolerance, 1e-6);
    if (plen2 < 1e-6) {
        // Nearly parallel to cylinder axis (could lie on a generator!).
        // Check radial distance at both endpoints.
        const double r1 = std::sqrt(qx * qx + qy * qy + qz * qz);
        const double q2x = qx + dist * px, q2y = qy + dist * py, q2z = qz + dist * pz;
        const double r2 = std::sqrt(q2x * q2x + q2y * q2y + q2z * q2z);
        const double margin = tau + 1e-4;
        if ((r1 > fi.cyl_radius + margin && r2 > fi.cyl_radius + margin) ||
            (r1 < fi.cyl_radius - margin && r2 < fi.cyl_radius - margin)) {
            return true;
        }
        return false;
    }
    // Line is not parallel to cylinder axis; shortest distance from infinite line to cylinder axis:
    const double plen = std::sqrt(plen2);
    const double ux = px / plen, uy = py / plen, uz = pz / plen;
    const double proj = qx * ux + qy * uy + qz * uz;
    const double cx = qx - proj * ux, cy = qy - proj * uy, cz = qz - proj * uz;
    const double axis_dist = std::sqrt(cx * cx + cy * cy + cz * cz);
    if (axis_dist > fi.cyl_radius + tau + 1e-4) {
        return true; // Infinite line completely misses the cylinder!
    }
    // If the line crosses the cylinder cleanly away from tangency:
    // Crossing angle sine with cylinder surface is sqrt(1 - (axis_dist/R)^2) * plen.
    if (axis_dist < fi.cyl_radius * 0.95 && plen > 0.1) {
        const double sin_ang = std::sqrt(std::max(0.0, 1.0 - (axis_dist / fi.cyl_radius) * (axis_dist / fi.cyl_radius))) * plen;
        if (sin_ang > 0.05 && (2.0 * tau / sin_ang) < 0.1 * eps) {
            return true; // Isolated transverse point crossings only, never a 1D segment > eps!
        }
    }
    return false;
}

// Fast exact check: returns true if the open segment (p1, p2) provably has zero-length
// intersection with `obs` (midpoint strictly OUT and no face of `obs` crosses/grazes the open segment).
bool segment_provably_outside_solid(
    const gp_Pnt& p1, const gp_Pnt& p2, double dist,
    double sx0, double sy0, double sz0, double sx1, double sy1, double sz1,
    const TopoDS_Shape& shape, ShapeSpatialCache& cache, double eps) {
    if (dist <= 1e-4) return false;
    ensure_solids(shape, cache);
    const gp_Dir dir((p2.X() - p1.X()) / dist, (p2.Y() - p1.Y()) / dist, (p2.Z() - p1.Z()) / dist);
    const gp_Lin line(p1, dir);
    const gp_Pnt mid(0.5 * (p1.X() + p2.X()), 0.5 * (p1.Y() + p2.Y()), 0.5 * (p1.Z() + p2.Z()));
    const double pad = eps + 1e-5;
    std::lock_guard lock(cache.mutex);
    for (auto& s : cache.solids) {
        if (!boxes_overlap(sx0, sy0, sz0, sx1, sy1, sz1, s.xmin, s.ymin, s.zmin, s.xmax, s.ymax, s.zmax, pad)) {
            continue;
        }
        // Check midpoint is strictly outside this solid.
        if (point_in_box(mid, s.xmin, s.ymin, s.zmin, s.xmax, s.ymax, s.zmax, 1e-4)) {
            const auto st = ray_parity_point_in_solid_locked(s, mid, 1e-5);
            if (st != TopAbs_OUT) return false;
        }
        ensure_solid_faces_locked(s);
        for (auto& fi : s.solid_faces) {
            if (!boxes_overlap(sx0, sy0, sz0, sx1, sy1, sz1,
                               fi.xmin, fi.ymin, fi.zmin, fi.xmax, fi.ymax, fi.zmax, pad)) {
                continue;
            }
            if (fi.surface_type == GeomAbs_Plane || fi.is_planar_quad) {
                const double s1 = (p1.X() - fi.plane_origin.X()) * fi.plane_normal.X() +
                                  (p1.Y() - fi.plane_origin.Y()) * fi.plane_normal.Y() +
                                  (p1.Z() - fi.plane_origin.Z()) * fi.plane_normal.Z();
                const double s2 = (p2.X() - fi.plane_origin.X()) * fi.plane_normal.X() +
                                  (p2.Y() - fi.plane_origin.Y()) * fi.plane_normal.Y() +
                                  (p2.Z() - fi.plane_origin.Z()) * fi.plane_normal.Z();
                const double tau = std::max(fi.tolerance, 1e-6);
                if ((s1 > tau && s2 > tau) || (s1 < -tau && s2 < -tau)) continue;
                const double ds = s2 - s1;
                if (std::abs(ds) > 1e-9) {
                    const double t = -s1 / ds * dist;
                    if (t < 1e-5 || t > dist - 1e-5) continue;
                    const gp_Pnt hit(p1.X() + t * dir.X(), p1.Y() + t * dir.Y(), p1.Z() + t * dir.Z());
                    if (!point_in_box(hit, fi.xmin, fi.ymin, fi.zmin, fi.xmax, fi.ymax, fi.zmax, pad)) continue;
                }
            }
            if (fi.is_bilinear) {
                const int bhits = ray_bilinear_hits(fi, p1, dir, 1e-5, dist - 1e-5, 1e-5, 1e-3);
                if (bhits == 0) continue;
                return false;
            }
            if (!fi.intersector) {
                fi.intersector = std::make_unique<IntCurvesFace_Intersector>(fi.face, std::max(fi.tolerance, 1e-7));
            }
            fi.intersector->Perform(line, 1e-5, dist - 1e-5);
            if (!fi.intersector->IsDone()) return false;
            if (fi.intersector->NbPnt() > 0) return false;
        }
    }
    return true;
}

double total_edge_length(const TopoDS_Shape& shape) {
    double total = 0.0;
    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> emap;
    TopExp::MapShapes(shape, TopAbs_EDGE, emap);
    for (int i = 1; i <= emap.Extent(); ++i) {
        GProp_GProps props;
        BRepGProp::LinearProperties(emap(i), props);
        total += props.Mass();
    }
    return total;
}

// Fast exact check: returns true if the open segment (p1, p2) provably lies wholly inside `container`
// (midpoint strictly IN some solid of container and no face of that solid crosses the open segment).
bool segment_provably_inside_solid(
    const gp_Pnt& p1, const gp_Pnt& p2, double dist,
    double sx0, double sy0, double sz0, double sx1, double sy1, double sz1,
    const TopoDS_Shape& shape, ShapeSpatialCache& cache, double eps) {
    if (dist <= 1e-4) return false;
    ensure_solids(shape, cache);
    const gp_Dir dir((p2.X() - p1.X()) / dist, (p2.Y() - p1.Y()) / dist, (p2.Z() - p1.Z()) / dist);
    const gp_Lin line(p1, dir);
    const gp_Pnt mid(0.5 * (p1.X() + p2.X()), 0.5 * (p1.Y() + p2.Y()), 0.5 * (p1.Z() + p2.Z()));
    const double pad = eps + 1e-5;
    std::lock_guard lock(cache.mutex);
    for (auto& s : cache.solids) {
        if (!point_in_box(mid, s.xmin, s.ymin, s.zmin, s.xmax, s.ymax, s.zmax, 1e-4)) continue;
        if (ray_parity_point_in_solid_locked(s, mid, 1e-5) != TopAbs_IN) continue;
        ensure_solid_faces_locked(s);
        bool clear_of_faces = true;
        for (auto& fi : s.solid_faces) {
            if (!boxes_overlap(sx0, sy0, sz0, sx1, sy1, sz1,
                               fi.xmin, fi.ymin, fi.zmin, fi.xmax, fi.ymax, fi.zmax, pad)) {
                continue;
            }
            if (fi.surface_type == GeomAbs_Plane || fi.is_planar_quad) {
                const double s1 = (p1.X() - fi.plane_origin.X()) * fi.plane_normal.X() +
                                  (p1.Y() - fi.plane_origin.Y()) * fi.plane_normal.Y() +
                                  (p1.Z() - fi.plane_origin.Z()) * fi.plane_normal.Z();
                const double s2 = (p2.X() - fi.plane_origin.X()) * fi.plane_normal.X() +
                                  (p2.Y() - fi.plane_origin.Y()) * fi.plane_normal.Y() +
                                  (p2.Z() - fi.plane_origin.Z()) * fi.plane_normal.Z();
                const double tau = std::max(fi.tolerance, 1e-6);
                if ((s1 > tau && s2 > tau) || (s1 < -tau && s2 < -tau)) continue;
                const double ds = s2 - s1;
                if (std::abs(ds) > 1e-9) {
                    const double t = -s1 / ds * dist;
                    if (t < 1e-5 || t > dist - 1e-5) continue;
                    const gp_Pnt hit(p1.X() + t * dir.X(), p1.Y() + t * dir.Y(), p1.Z() + t * dir.Z());
                    if (!point_in_box(hit, fi.xmin, fi.ymin, fi.zmin, fi.xmax, fi.ymax, fi.zmax, pad)) continue;
                }
            }
            if (fi.is_bilinear) {
                const int bhits = ray_bilinear_hits(fi, p1, dir, 1e-5, dist - 1e-5, 1e-5, 1e-3);
                if (bhits == 0) continue;
                clear_of_faces = false;
                break;
            }
            if (!fi.intersector) {
                fi.intersector = std::make_unique<IntCurvesFace_Intersector>(fi.face, std::max(fi.tolerance, 1e-7));
            }
            fi.intersector->Perform(line, 1e-5, dist - 1e-5);
            if (!fi.intersector->IsDone() || fi.intersector->NbPnt() > 0) {
                clear_of_faces = false;
                break;
            }
        }
        if (clear_of_faces) return true;
    }
    return false;
}

bool segment_is_clear(
    const gp_Pnt& p1,
    const gp_Pnt& p2,
    double dist,
    const TopoDS_Shape& container_shape,
    ShapeSpatialCache& container_cache,
    const std::vector<std::pair<TopoDS_Shape, std::shared_ptr<ShapeSpatialCache>>>& obstacles,
    std::vector<SolidFaceInter>& all_faces,
    double eps) {
    const double sx0 = std::min(p1.X(), p2.X());
    const double sy0 = std::min(p1.Y(), p2.Y());
    const double sz0 = std::min(p1.Z(), p2.Z());
    const double sx1 = std::max(p1.X(), p2.X());
    const double sy1 = std::max(p1.Y(), p2.Y());
    const double sz1 = std::max(p1.Z(), p2.Z());

    // Stage 1: Exact necessary-condition point classification at interior sample points.
    if (dist > 1e-4) {
        constexpr double pt_tol = 1e-5;
        constexpr double ts[3] = {0.5, 0.25, 0.75};
        for (double t : ts) {
            const gp_Pnt pt(
                p1.X() + t * (p2.X() - p1.X()),
                p1.Y() + t * (p2.Y() - p1.Y()),
                p1.Z() + t * (p2.Z() - p1.Z()));
            if (classify_point_in_solids(container_shape, container_cache, pt, pt_tol) == TopAbs_OUT) {
                return false;
            }
            for (const auto& obs : obstacles) {
                if (obs.second->tol_bounds_void) continue;
                if (!point_in_box(pt, obs.second->tol_min[0], obs.second->tol_min[1], obs.second->tol_min[2],
                                  obs.second->tol_max[0], obs.second->tol_max[1], obs.second->tol_max[2], pt_tol + 1e-4)) {
                    continue;
                }
                if (classify_point_in_solids(obs.first, *obs.second, pt, pt_tol) == TopAbs_IN) {
                    return false;
                }
            }
        }
    }

    // Stage 2: Exact unnamed OCCT segment checks (with provable fast paths skipping heavy booleans).
    TopoDS_Edge seg;
    bool seg_built = false;
    auto get_seg = [&]() -> const TopoDS_Edge& {
        if (!seg_built) {
            seg = BRepBuilderAPI_MakeEdge(p1, p2).Edge();
            seg_built = true;
        }
        return seg;
    };

    if (!segment_provably_inside_solid(p1, p2, dist, sx0, sy0, sz0, sx1, sy1, sz1, container_shape, container_cache, eps)) {
        BRepAlgoAPI_Cut cut;
        NCollection_List<TopoDS_Shape> args, tools;
        args.Append(get_seg());
        tools.Append(container_shape);
        cut.SetArguments(args);
        cut.SetTools(tools);
        cut.SetNonDestructive(true);
        cut.SetToFillHistory(false);
        cut.SetRunParallel(false);
        cut.Build();
        if (!cut.IsDone() || cut.HasErrors()) return false;
        if (total_edge_length(cut.Shape()) > eps) return false;
    }

    for (const auto& obs : obstacles) {
        if (obs.second->tol_bounds_void) continue;
        if (!boxes_overlap(sx0, sy0, sz0, sx1, sy1, sz1,
                           obs.second->tol_min[0], obs.second->tol_min[1], obs.second->tol_min[2],
                           obs.second->tol_max[0], obs.second->tol_max[1], obs.second->tol_max[2], eps + 1e-5)) {
            continue;
        }
        if (segment_provably_outside_solid(p1, p2, dist, sx0, sy0, sz0, sx1, sy1, sz1, obs.first, *obs.second, eps)) {
            continue;
        }
        BRepAlgoAPI_Common common;
        NCollection_List<TopoDS_Shape> args, tools;
        args.Append(get_seg());
        tools.Append(obs.first);
        common.SetArguments(args);
        common.SetTools(tools);
        common.SetNonDestructive(true);
        common.SetToFillHistory(false);
        common.SetRunParallel(false);
        common.Build();
        if (!common.IsDone() || common.HasErrors()) return false;
        if (total_edge_length(common.Shape()) > eps) return false;
    }

    // Check zero-length contact against all nearby boundary faces.
    BRep_Builder builder;
    TopoDS_Compound nearby;
    builder.MakeCompound(nearby);
    bool has_nearby = false;
    for (const auto& f : all_faces) {
        if (!boxes_overlap(sx0, sy0, sz0, sx1, sy1, sz1,
                           f.xmin, f.ymin, f.zmin, f.xmax, f.ymax, f.zmax, eps + 1e-5)) {
            continue;
        }
        if (f.surface_type == GeomAbs_Plane || f.is_planar_quad) {
            const double nx = f.plane_normal.X();
            const double ny = f.plane_normal.Y();
            const double nz = f.plane_normal.Z();
            const double s1 = (p1.X() - f.plane_origin.X()) * nx +
                              (p1.Y() - f.plane_origin.Y()) * ny +
                              (p1.Z() - f.plane_origin.Z()) * nz;
            const double s2 = (p2.X() - f.plane_origin.X()) * nx +
                              (p2.Y() - f.plane_origin.Y()) * ny +
                              (p2.Z() - f.plane_origin.Z()) * nz;
            const double tau = std::max(f.tolerance, 1e-6);
            if ((s1 > tau && s2 > tau) || (s1 < -tau && s2 < -tau)) {
                continue;
            }
            const double ds = std::abs(s2 - s1);
            if (ds > 0.0 && (2.0 * tau * dist / ds) < 0.1 * eps) {
                continue;
            }
        } else if (f.is_bilinear) {
            if (bilinear_provably_no_1d_overlap(f, p1, p2, dist, eps)) {
                continue;
            }
        } else if (f.is_cylinder) {
            if (cylinder_provably_no_1d_overlap(f, p1, p2, dist, eps)) {
                continue;
            }
        }
        builder.Add(nearby, f.face);
        has_nearby = true;
    }
    if (has_nearby) {
        BRepAlgoAPI_Common common;
        NCollection_List<TopoDS_Shape> args, tools;
        args.Append(get_seg());
        tools.Append(nearby);
        common.SetArguments(args);
        common.SetTools(tools);
        common.SetNonDestructive(true);
        common.SetToFillHistory(false);
        common.SetRunParallel(false);
        common.Build();
        if (!common.IsDone() || common.HasErrors()) return false;
        if (total_edge_length(common.Shape()) > eps) return false;
    }
    return true;
}

struct WitnessBufferCache {
    std::vector<cad_shape> faces;
    std::vector<uint32_t> pair_indices;
    cad_shape container = 0;
    std::vector<cad_shape> obstacles;
    double max_distance = 0.0;
    double eps = 0.0;
    std::vector<uint8_t> bytes;
    bool valid = false;
};

thread_local WitnessBufferCache g_witness_cache;

} // namespace

extern "C" CADKIT_API cad_result cad_wall_witness_pairs(
    const cad_shape_ref* faces, uint32_t face_count,
    const uint32_t* pair_indices, uint32_t pair_index_count,
    cad_shape container,
    const cad_shape_ref* obstacles, uint32_t obstacle_count,
    double max_distance, double eps,
    uint8_t* output, uint32_t* byte_capacity) {
    clear_error();
    if (byte_capacity == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "byte_capacity must not be null");
    }
    if ((face_count > 0 && faces == nullptr) ||
        (pair_index_count > 0 && pair_indices == nullptr) ||
        (pair_index_count % 2 != 0) ||
        (obstacle_count > 0 && obstacles == nullptr) ||
        !std::isfinite(max_distance) || !std::isfinite(eps) || eps < 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "invalid wall witness pair arguments");
    }

    // Check thread_local cache for the second call of the OUT_BUFFER two-call protocol.
    bool cache_hit = g_witness_cache.valid &&
        g_witness_cache.container == container &&
        g_witness_cache.max_distance == max_distance &&
        g_witness_cache.eps == eps &&
        g_witness_cache.faces.size() == face_count &&
        g_witness_cache.pair_indices.size() == pair_index_count &&
        g_witness_cache.obstacles.size() == obstacle_count;
    if (cache_hit) {
        for (uint32_t i = 0; i < face_count && cache_hit; ++i)
            if (g_witness_cache.faces[i] != faces[i].shape) cache_hit = false;
        for (uint32_t i = 0; i < obstacle_count && cache_hit; ++i)
            if (g_witness_cache.obstacles[i] != obstacles[i].shape) cache_hit = false;
        if (cache_hit && pair_index_count > 0 &&
            std::memcmp(g_witness_cache.pair_indices.data(), pair_indices, pair_index_count * sizeof(uint32_t)) != 0) {
            cache_hit = false;
        }
    }

    if (cache_hit && output != nullptr) {
        const uint32_t needed = static_cast<uint32_t>(g_witness_cache.bytes.size());
        if (*byte_capacity < needed) {
            *byte_capacity = needed;
            return fail(CAD_ERROR_BUFFER_TOO_SMALL, "wall witness output buffer is too small");
        }
        if (needed > 0) std::memcpy(output, g_witness_cache.bytes.data(), needed);
        *byte_capacity = needed;
        g_witness_cache.valid = false;
        g_witness_cache.bytes.clear();
        return CAD_OK;
    }

    TopoDS_Shape container_shape;
    std::shared_ptr<ShapeSpatialCache> container_cache;
    auto rc = copy_shape_spatial(container, container_shape, container_cache);
    if (rc != CAD_OK) return rc;

    std::vector<SolidFaceInter> face_infos;
    face_infos.reserve(face_count);
    for (uint32_t i = 0; i < face_count; ++i) {
        TopoDS_Shape fshape;
        std::shared_ptr<ShapeSpatialCache> fcache;
        rc = copy_shape_spatial(faces[i].shape, fshape, fcache);
        if (rc != CAD_OK) return rc;
        ensure_faces(fshape, *fcache);
        if (fcache->faces.empty()) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, "wall witness face handle is not a face");
        }
        const auto& src = fcache->faces[0];
        SolidFaceInter fi;
        fi.face = src.face;
        fi.xmin = src.xmin; fi.ymin = src.ymin; fi.zmin = src.zmin;
        fi.xmax = src.xmax; fi.ymax = src.ymax; fi.zmax = src.zmax;
        fi.tolerance = src.tolerance;
        fi.surface_type = src.surface_type;
        fi.plane_origin = src.plane_origin;
        fi.plane_normal = src.plane_normal;
        fi.is_bilinear = src.is_bilinear;
        fi.is_planar_quad = src.is_planar_quad;
        fi.q00 = src.q00; fi.q10 = src.q10; fi.q01 = src.q01; fi.q11 = src.q11;
        fi.is_cylinder = src.is_cylinder;
        fi.cyl_origin = src.cyl_origin;
        fi.cyl_axis = src.cyl_axis;
        fi.cyl_radius = src.cyl_radius;
        face_infos.push_back(std::move(fi));
    }

    std::vector<std::pair<TopoDS_Shape, std::shared_ptr<ShapeSpatialCache>>> obs_list;
    obs_list.reserve(obstacle_count);
    for (uint32_t i = 0; i < obstacle_count; ++i) {
        TopoDS_Shape oshape;
        std::shared_ptr<ShapeSpatialCache> ocache;
        rc = copy_shape_spatial(obstacles[i].shape, oshape, ocache);
        if (rc != CAD_OK) return rc;
        ensure_tol_bounds(oshape, *ocache);
        ensure_solids(oshape, *ocache);
        obs_list.emplace_back(std::move(oshape), std::move(ocache));
    }

    try {
        ensure_solids(container_shape, *container_cache);
        const uint32_t pair_count = pair_index_count / 2;
        for (uint32_t k = 0; k < pair_count; ++k) {
            if (pair_indices[2 * k] >= face_count || pair_indices[2 * k + 1] >= face_count) {
                return fail(CAD_ERROR_INVALID_ARGUMENT, "wall witness face index out of range");
            }
        }
        std::vector<uint8_t> bytes;
        auto append_record_to = [](std::vector<uint8_t>& out, uint32_t left, uint32_t right, double dist, const gp_Pnt& p1, const gp_Pnt& p2) {
            const std::size_t off = out.size();
            out.resize(off + 64);
            uint8_t* dst = out.data() + off;
            std::memcpy(dst + 0, &left, 4);
            std::memcpy(dst + 4, &right, 4);
            const double vals[7] = {dist, p1.X(), p1.Y(), p1.Z(), p2.X(), p2.Y(), p2.Z()};
            std::memcpy(dst + 8, vals, 56);
        };

        const uint32_t hw = std::max<uint32_t>(1, std::thread::hardware_concurrency());
        const uint32_t cap_threads = (pair_count >= 1024) ? 12u : 8u;
        const uint32_t n_threads = (pair_count >= 256 && hw > 1) ? std::min<uint32_t>(cap_threads, hw) : 1;

        if (n_threads == 1) {
            uint32_t current_left = UINT32_MAX;
            BRepExtrema_DistShapeShape extrema;
            extrema.SetFlag(Extrema_ExtFlag_MIN);
            extrema.SetAlgo(Extrema_ExtAlgo_Tree);
            for (uint32_t k = 0; k < pair_count; ++k) {
                const uint32_t left = pair_indices[2 * k];
                const uint32_t right = pair_indices[2 * k + 1];
                if (left != current_left) {
                    extrema.LoadS1(face_infos[left].face);
                    current_left = left;
                }
                extrema.LoadS2(face_infos[right].face);
                extrema.Perform();
                if (!extrema.IsDone() || extrema.NbSolution() == 0) continue;
                const double dist = extrema.Value();
                if (!std::isfinite(dist) || dist <= eps || dist >= max_distance - eps) continue;
                const int nsol = extrema.NbSolution();
                for (int sol = 1; sol <= nsol; ++sol) {
                    const gp_Pnt p1 = extrema.PointOnShape1(sol);
                    const gp_Pnt p2 = extrema.PointOnShape2(sol);
                    if (segment_is_clear(p1, p2, dist, container_shape, *container_cache, obs_list, face_infos, eps)) {
                        append_record_to(bytes, left, right, dist, p1, p2);
                    }
                }
            }
        } else {
            // Partition pair_indices into contiguous left-face chunks for LoadS1 reuse & balanced stealing.
            std::vector<std::pair<uint32_t, uint32_t>> chunks;
            uint32_t start = 0;
            while (start < pair_count) {
                uint32_t end = start + 1;
                const uint32_t anchor = pair_indices[2 * start];
                while (end < pair_count && (pair_indices[2 * end] == anchor || (end - start) < 32)) {
                    end++;
                }
                chunks.emplace_back(start, end);
                start = end;
            }
            std::vector<std::vector<uint8_t>> chunk_out(chunks.size());
            std::atomic<std::size_t> next_chunk{0};
            std::atomic<bool> failed{false};
            std::mutex err_mutex;
            std::string err_msg;

            // Prepare per-thread independent deep copies of OCCT shapes for 100% race-free execution.
            struct WorkerState {
                TopoDS_Shape container;
                std::shared_ptr<ShapeSpatialCache> container_cache;
                std::vector<std::pair<TopoDS_Shape, std::shared_ptr<ShapeSpatialCache>>> obs;
                std::vector<SolidFaceInter> faces;
            };
            std::vector<WorkerState> workers(n_threads);
            // Deep-copy sequentially on main thread (OCCT BRepBuilderAPI_Copy reads shared TShape).
            for (uint32_t t = 0; t < n_threads; ++t) {
                auto& w = workers[t];
                w.container = BRepBuilderAPI_Copy(container_shape, true, false).Shape();
                w.container_cache = std::make_shared<ShapeSpatialCache>();
                ensure_solids(w.container, *w.container_cache);
                w.obs.reserve(obstacle_count);
                for (uint32_t o = 0; o < obstacle_count; ++o) {
                    TopoDS_Shape oc = BRepBuilderAPI_Copy(obs_list[o].first, true, false).Shape();
                    auto ocache = std::make_shared<ShapeSpatialCache>();
                    ensure_tol_bounds(oc, *ocache);
                    ensure_solids(oc, *ocache);
                    w.obs.emplace_back(std::move(oc), std::move(ocache));
                }
                w.faces.reserve(face_count);
                for (uint32_t f = 0; f < face_count; ++f) {
                    SolidFaceInter fi;
                    fi.face = TopoDS::Face(BRepBuilderAPI_Copy(face_infos[f].face, true, false).Shape());
                    fi.xmin = face_infos[f].xmin; fi.ymin = face_infos[f].ymin; fi.zmin = face_infos[f].zmin;
                    fi.xmax = face_infos[f].xmax; fi.ymax = face_infos[f].ymax; fi.zmax = face_infos[f].zmax;
                    fi.tolerance = face_infos[f].tolerance;
                    fi.surface_type = face_infos[f].surface_type;
                    fi.plane_origin = face_infos[f].plane_origin;
                    fi.plane_normal = face_infos[f].plane_normal;
                    fi.is_bilinear = face_infos[f].is_bilinear;
                    fi.is_planar_quad = face_infos[f].is_planar_quad;
                    fi.q00 = face_infos[f].q00; fi.q10 = face_infos[f].q10;
                    fi.q01 = face_infos[f].q01; fi.q11 = face_infos[f].q11;
                    fi.is_cylinder = face_infos[f].is_cylinder;
                    fi.cyl_origin = face_infos[f].cyl_origin;
                    fi.cyl_axis = face_infos[f].cyl_axis;
                    fi.cyl_radius = face_infos[f].cyl_radius;
                    w.faces.push_back(std::move(fi));
                }
            }

            std::vector<std::thread> pool;
            pool.reserve(n_threads);
            for (uint32_t t = 0; t < n_threads; ++t) {
                pool.emplace_back([&, t]() {
                    try {
                        auto& w = workers[t];
                        uint32_t current_left = UINT32_MAX;
                        BRepExtrema_DistShapeShape extrema;
                        extrema.SetFlag(Extrema_ExtFlag_MIN);
                        extrema.SetAlgo(Extrema_ExtAlgo_Tree);
                        while (!failed.load(std::memory_order_relaxed)) {
                            const std::size_t cid = next_chunk.fetch_add(1, std::memory_order_relaxed);
                            if (cid >= chunks.size()) break;
                            const auto [cstart, cend] = chunks[cid];
                            auto& out = chunk_out[cid];
                            for (uint32_t k = cstart; k < cend; ++k) {
                                const uint32_t left = pair_indices[2 * k];
                                const uint32_t right = pair_indices[2 * k + 1];
                                if (left != current_left) {
                                    extrema.LoadS1(w.faces[left].face);
                                    current_left = left;
                                }
                                extrema.LoadS2(w.faces[right].face);
                                extrema.Perform();
                                if (!extrema.IsDone() || extrema.NbSolution() == 0) continue;
                                const double dist = extrema.Value();
                                if (!std::isfinite(dist) || dist <= eps || dist >= max_distance - eps) continue;
                                const int nsol = extrema.NbSolution();
                                for (int sol = 1; sol <= nsol; ++sol) {
                                    const gp_Pnt p1 = extrema.PointOnShape1(sol);
                                    const gp_Pnt p2 = extrema.PointOnShape2(sol);
                                    if (segment_is_clear(p1, p2, dist, w.container, *w.container_cache, w.obs, w.faces, eps)) {
                                        append_record_to(out, left, right, dist, p1, p2);
                                    }
                                }
                            }
                        }
                    } catch (const Standard_Failure& e) {
                        std::lock_guard lk(err_mutex);
                        if (!failed.exchange(true)) {
                            err_msg = e.what() ? e.what() : "OCCT worker failure";
                        }
                    } catch (const std::exception& e) {
                        std::lock_guard lk(err_mutex);
                        if (!failed.exchange(true)) err_msg = e.what();
                    } catch (...) {
                        std::lock_guard lk(err_mutex);
                        if (!failed.exchange(true)) err_msg = "unknown worker exception";
                    }
                });
            }
            for (auto& th : pool) th.join();
            if (failed.load()) {
                return fail(CAD_ERROR_OPERATION_FAILED, err_msg.c_str());
            }
            std::size_t total_bytes = 0;
            for (const auto& c : chunk_out) total_bytes += c.size();
            bytes.reserve(total_bytes);
            for (const auto& c : chunk_out) {
                if (!c.empty()) bytes.insert(bytes.end(), c.begin(), c.end());
            }
        }

        const uint32_t needed = static_cast<uint32_t>(bytes.size());
        if (output == nullptr || *byte_capacity < needed) {
            g_witness_cache.faces.resize(face_count);
            for (uint32_t i = 0; i < face_count; ++i) g_witness_cache.faces[i] = faces[i].shape;
            g_witness_cache.pair_indices.assign(pair_indices, pair_indices + pair_index_count);
            g_witness_cache.container = container;
            g_witness_cache.obstacles.resize(obstacle_count);
            for (uint32_t i = 0; i < obstacle_count; ++i) g_witness_cache.obstacles[i] = obstacles[i].shape;
            g_witness_cache.max_distance = max_distance;
            g_witness_cache.eps = eps;
            g_witness_cache.bytes = std::move(bytes);
            g_witness_cache.valid = true;
            *byte_capacity = needed;
            if (needed == 0) return CAD_OK;
            return fail(CAD_ERROR_BUFFER_TOO_SMALL, "wall witness output buffer is too small");
        }
        if (needed > 0) std::memcpy(output, bytes.data(), needed);
        *byte_capacity = needed;
        g_witness_cache.valid = false;
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}
