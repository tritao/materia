#include "cadkit_internal.hpp"

#include <BRepAlgoAPI_Common.hxx>
#include <BRepBndLib.hxx>
#include <BRepBuilderAPI_Copy.hxx>
#include <BRepExtrema_DistShapeShape.hxx>
#include <BRepGProp.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRep_Builder.hxx>
#include <Bnd_Box.hxx>
#include <Extrema_ExtAlgo.hxx>
#include <Extrema_ExtFlag.hxx>
#include <GProp_GProps.hxx>
#include <NCollection_IndexedMap.hxx>
#include <NCollection_List.hxx>
#include <Standard_Failure.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp.hxx>
#include <TopExp_Explorer.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Compound.hxx>
#include <TopoDS_Face.hxx>
#include <TopoDS_Shape.hxx>
#include <TopoDS_Solid.hxx>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <exception>
#include <limits>
#include <mutex>
#include <new>
#include <stdexcept>
#include <string>
#include <thread>
#include <utility>
#include <vector>

using namespace cadkit_internal;

namespace {

double solid_volume_cached(SolidBoxInfo& s, ShapeSpatialCache& cache) {
    std::lock_guard lock(cache.mutex);
    if (!s.volume_computed) {
        GProp_GProps props;
        BRepGProp::VolumeProperties(s.solid, props);
        s.volume = props.Mass();
        s.volume_computed = true;
    }
    return s.volume;
}

double compute_shape_distance_exact(
    const TopoDS_Shape& first_shape,
    ShapeSpatialCache& first_cache,
    const TopoDS_Shape& second_shape,
    ShapeSpatialCache& second_cache) {
    ensure_tol_bounds(first_shape, first_cache);
    ensure_tol_bounds(second_shape, second_cache);
    if (!first_cache.tol_bounds_void && !second_cache.tol_bounds_void) {
        ensure_faces(first_shape, first_cache);
        ensure_faces(second_shape, second_cache);
        const bool first_large = first_cache.faces.size() > 16 && !first_cache.has_free_geometry;
        const bool second_large = second_cache.faces.size() > 16 && !second_cache.has_free_geometry;
        if (first_large || second_large) {
            const bool swap_ab = second_large && (!first_large || second_cache.faces.size() > first_cache.faces.size());
            const TopoDS_Shape& big_shape = swap_ab ? second_shape : first_shape;
            ShapeSpatialCache& big_cache = swap_ab ? second_cache : first_cache;
            const TopoDS_Shape& small_shape = swap_ab ? first_shape : second_shape;
            ShapeSpatialCache& small_cache = swap_ab ? first_cache : second_cache;

            if (boxes_overlap(big_cache.tol_min[0], big_cache.tol_min[1], big_cache.tol_min[2],
                              big_cache.tol_max[0], big_cache.tol_max[1], big_cache.tol_max[2],
                              small_cache.tol_min[0], small_cache.tol_min[1], small_cache.tol_min[2],
                              small_cache.tol_max[0], small_cache.tol_max[1], small_cache.tol_max[2], 1e-4)) {
                ensure_solids(big_shape, big_cache);
                ensure_solids(small_shape, small_cache);
                if (!big_cache.solids.empty()) {
                    if (small_cache.has_any_vertex &&
                        classify_point_in_solids(big_shape, big_cache, small_cache.first_vertex, 1e-7) == TopAbs_IN) {
                        return 0.0;
                    }
                    for (const auto& s : small_cache.solids) {
                        for (const auto& v : s.shell_vertices) {
                            if (classify_point_in_solids(big_shape, big_cache, v, 1e-7) == TopAbs_IN) {
                                return 0.0;
                            }
                        }
                    }
                }
                if (!small_cache.solids.empty()) {
                    for (const auto& s : big_cache.solids) {
                        for (const auto& v : s.shell_vertices) {
                            if (classify_point_in_solids(small_shape, small_cache, v, 1e-7) == TopAbs_IN) {
                                return 0.0;
                            }
                        }
                    }
                }
                if (!small_cache.has_free_geometry && !small_cache.faces.empty()) {
                    std::vector<uint8_t> big_touch(big_cache.faces.size(), 0);
                    std::vector<uint8_t> small_touch(small_cache.faces.size(), 0);
                    std::vector<std::size_t> big_cand;
                    for (std::size_t i = 0; i < big_cache.faces.size(); ++i) {
                        const auto& fb = big_cache.faces[i];
                        if (boxes_overlap(fb.xmin, fb.ymin, fb.zmin, fb.xmax, fb.ymax, fb.zmax,
                                          small_cache.tol_min[0], small_cache.tol_min[1], small_cache.tol_min[2],
                                          small_cache.tol_max[0], small_cache.tol_max[1], small_cache.tol_max[2], 1e-4)) {
                            big_cand.push_back(i);
                        }
                    }
                    std::size_t nb_t = 0, ns_t = 0;
                    for (std::size_t j = 0; j < small_cache.faces.size(); ++j) {
                        const auto& fs = small_cache.faces[j];
                        if (!boxes_overlap(fs.xmin, fs.ymin, fs.zmin, fs.xmax, fs.ymax, fs.zmax,
                                           big_cache.tol_min[0], big_cache.tol_min[1], big_cache.tol_min[2],
                                           big_cache.tol_max[0], big_cache.tol_max[1], big_cache.tol_max[2], 1e-4)) {
                            continue;
                        }
                        for (std::size_t i : big_cand) {
                            const auto& fb = big_cache.faces[i];
                            if (boxes_overlap(fb.xmin, fb.ymin, fb.zmin, fb.xmax, fb.ymax, fb.zmax,
                                              fs.xmin, fs.ymin, fs.zmin, fs.xmax, fs.ymax, fs.zmax, 1e-4)) {
                                if (!big_touch[i]) { big_touch[i] = 1; nb_t++; }
                                if (!small_touch[j]) { small_touch[j] = 1; ns_t++; }
                            }
                        }
                    }
                    if (nb_t > 0 && ns_t > 0 && (nb_t < big_cache.faces.size() || ns_t < small_cache.faces.size())) {
                        BRep_Builder tbuilder;
                        TopoDS_Compound tb, ts;
                        tbuilder.MakeCompound(tb);
                        tbuilder.MakeCompound(ts);
                        for (std::size_t i = 0; i < big_cache.faces.size(); ++i)
                            if (big_touch[i]) tbuilder.Add(tb, big_cache.faces[i].face);
                        for (std::size_t j = 0; j < small_cache.faces.size(); ++j)
                            if (small_touch[j]) tbuilder.Add(ts, small_cache.faces[j].face);
                        BRepExtrema_DistShapeShape tq;
                        tq.SetFlag(Extrema_ExtFlag_MIN);
                        tq.SetAlgo(Extrema_ExtAlgo_Tree);
                        tq.LoadS1(tb);
                        tq.LoadS2(ts);
                        tq.Perform();
                        if (tq.IsDone() && tq.NbSolution() > 0 && tq.Value() == 0.0) {
                            return 0.0;
                        }
                    }
                }
            }

            const std::size_t nf = big_cache.faces.size();
            std::vector<double> lbs(nf);
            double min_lb = std::numeric_limits<double>::infinity();
            for (std::size_t i = 0; i < nf; ++i) {
                const auto& f = big_cache.faces[i];
                const double lb = box_min_dist(
                    f.xmin, f.ymin, f.zmin, f.xmax, f.ymax, f.zmax,
                    small_cache.tol_min[0], small_cache.tol_min[1], small_cache.tol_min[2],
                    small_cache.tol_max[0], small_cache.tol_max[1], small_cache.tol_max[2]);
                lbs[i] = lb;
                if (lb < min_lb) min_lb = lb;
            }

            std::vector<uint8_t> tested(nf, 0);
            BRep_Builder builder;
            TopoDS_Compound initial_faces;
            builder.MakeCompound(initial_faces);
            std::size_t initial_count = 0;
            const double cutoff = min_lb + 1.0;
            for (std::size_t i = 0; i < nf; ++i) {
                if (lbs[i] <= cutoff) {
                    builder.Add(initial_faces, big_cache.faces[i].face);
                    tested[i] = 1;
                    initial_count++;
                }
            }
            if (initial_count > 0 && initial_count < nf / 2) {
                BRepExtrema_DistShapeShape query;
                query.SetFlag(Extrema_ExtFlag_MIN);
                query.SetAlgo(Extrema_ExtAlgo_Tree);
                query.LoadS1(initial_faces);
                query.LoadS2(small_shape);
                query.Perform();
                if (query.IsDone() && query.NbSolution() > 0) {
                    double best = query.Value();
                    if (std::isfinite(best) && best >= 0.0) {
                        if (best == 0.0) return 0.0;
                        TopoDS_Compound rem_faces;
                        builder.MakeCompound(rem_faces);
                        std::size_t rem_count = 0;
                        for (std::size_t i = 0; i < nf; ++i) {
                            if (!tested[i] && lbs[i] <= best + 1e-6) {
                                builder.Add(rem_faces, big_cache.faces[i].face);
                                rem_count++;
                            }
                        }
                        if (rem_count == 0) return best;
                        BRepExtrema_DistShapeShape rem_query;
                        rem_query.SetFlag(Extrema_ExtFlag_MIN);
                        rem_query.SetAlgo(Extrema_ExtAlgo_Tree);
                        rem_query.LoadS1(rem_faces);
                        rem_query.LoadS2(small_shape);
                        rem_query.Perform();
                        if (rem_query.IsDone() && rem_query.NbSolution() > 0) {
                            const double rem_val = rem_query.Value();
                            if (std::isfinite(rem_val) && rem_val >= 0.0) {
                                return std::min(best, rem_val);
                            }
                        }
                    }
                }
            }
        }
    }

    BRepExtrema_DistShapeShape distance;
    distance.SetFlag(Extrema_ExtFlag_MIN);
    distance.SetAlgo(Extrema_ExtAlgo_Tree);
    distance.LoadS1(first_shape);
    distance.LoadS2(second_shape);
    distance.Perform();
    if (!distance.IsDone() || distance.NbSolution() == 0) {
        throw std::runtime_error("OCCT could not measure the distance between the shapes");
    }
    const double value = distance.Value();
    if (!std::isfinite(value) || value < 0.0) {
        throw std::runtime_error("OCCT distance is not finite");
    }
    return value;
}

double compute_common_volume_exact(
    const TopoDS_Shape& first_shape,
    ShapeSpatialCache& first_cache,
    const TopoDS_Shape& second_shape,
    ShapeSpatialCache& second_cache,
    bool same_shape,
    bool allow_parallel_bop) {
    ensure_exact_bounds(first_shape, first_cache);
    ensure_exact_bounds(second_shape, second_cache);
    if (first_cache.exact_bounds_void || second_cache.exact_bounds_void) return 0.0;
    const double ox = std::min(first_cache.exact_max[0], second_cache.exact_max[0]) -
                      std::max(first_cache.exact_min[0], second_cache.exact_min[0]);
    const double oy = std::min(first_cache.exact_max[1], second_cache.exact_max[1]) -
                      std::max(first_cache.exact_min[1], second_cache.exact_min[1]);
    const double oz = std::min(first_cache.exact_max[2], second_cache.exact_max[2]) -
                      std::max(first_cache.exact_min[2], second_cache.exact_min[2]);
    if (ox <= 1e-8 || oy <= 1e-8 || oz <= 1e-8) return 0.0;

    ensure_tol_bounds(first_shape, first_cache);
    ensure_tol_bounds(second_shape, second_cache);
    if (first_cache.tol_bounds_void || second_cache.tol_bounds_void) return 0.0;

    ensure_solids(first_shape, first_cache);
    ensure_solids(second_shape, second_cache);
    if (first_cache.pure_solids && second_cache.pure_solids && !same_shape) {
        ensure_faces(first_shape, first_cache);
        ensure_faces(second_shape, second_cache);
        auto plane_separates_box = [](const FaceBoxInfo& pf, const FaceBoxInfo& ob) -> bool {
            if (pf.surface_type != GeomAbs_Plane && !pf.is_planar_quad) return false;
            const double nx = pf.plane_normal.X(), ny = pf.plane_normal.Y(), nz = pf.plane_normal.Z();
            const double oxp = pf.plane_origin.X(), oyp = pf.plane_origin.Y(), ozp = pf.plane_origin.Z();
            const double xs[2] = {ob.xmin, ob.xmax};
            const double ys[2] = {ob.ymin, ob.ymax};
            const double zs[2] = {ob.zmin, ob.zmax};
            double smin = std::numeric_limits<double>::infinity();
            double smax = -std::numeric_limits<double>::infinity();
            for (int ix = 0; ix < 2; ++ix)
                for (int iy = 0; iy < 2; ++iy)
                    for (int iz = 0; iz < 2; ++iz) {
                        const double s = (xs[ix] - oxp) * nx + (ys[iy] - oyp) * ny + (zs[iz] - ozp) * nz;
                        if (s < smin) smin = s;
                        if (s > smax) smax = s;
                    }
            const double tau = std::max(pf.tolerance, 1e-6) + std::max(ob.tolerance, 1e-6) + 1e-5;
            return (smin > tau) || (smax < -tau);
        };
        auto parallel_cyls_disjoint = [](const FaceBoxInfo& a, const FaceBoxInfo& b) -> bool {
            if (!a.is_cylinder || !b.is_cylinder) return false;
            const double cx = a.cyl_axis.Y() * b.cyl_axis.Z() - a.cyl_axis.Z() * b.cyl_axis.Y();
            const double cy = a.cyl_axis.Z() * b.cyl_axis.X() - a.cyl_axis.X() * b.cyl_axis.Z();
            const double cz = a.cyl_axis.X() * b.cyl_axis.Y() - a.cyl_axis.Y() * b.cyl_axis.X();
            if (cx * cx + cy * cy + cz * cz > 1e-12) return false;
            const double dx = b.cyl_origin.X() - a.cyl_origin.X();
            const double dy = b.cyl_origin.Y() - a.cyl_origin.Y();
            const double dz = b.cyl_origin.Z() - a.cyl_origin.Z();
            const double along = dx * a.cyl_axis.X() + dy * a.cyl_axis.Y() + dz * a.cyl_axis.Z();
            const double px = dx - along * a.cyl_axis.X();
            const double py = dy - along * a.cyl_axis.Y();
            const double pz = dz - along * a.cyl_axis.Z();
            const double d_axis = std::sqrt(px * px + py * py + pz * pz);
            const double pad = std::max(a.tolerance, 1e-6) + std::max(b.tolerance, 1e-6) + 1e-5;
            if (d_axis > a.cyl_radius + b.cyl_radius + pad) return true;
            if (d_axis + std::min(a.cyl_radius, b.cyl_radius) + pad < std::max(a.cyl_radius, b.cyl_radius)) return true;
            return false;
        };

        std::vector<std::size_t> cand_a;
        for (std::size_t i = 0; i < first_cache.faces.size(); ++i) {
            const auto& f = first_cache.faces[i];
            if (boxes_overlap(f.xmin, f.ymin, f.zmin, f.xmax, f.ymax, f.zmax,
                              second_cache.tol_min[0], second_cache.tol_min[1], second_cache.tol_min[2],
                              second_cache.tol_max[0], second_cache.tol_max[1], second_cache.tol_max[2], 1e-4)) {
                cand_a.push_back(i);
            }
        }
        bool boundary_may_meet = false;
        std::vector<uint8_t> mark_a;
        std::vector<uint8_t> mark_b;
        std::size_t count_a = 0, count_b = 0;
        if (!cand_a.empty()) {
            mark_a.assign(first_cache.faces.size(), 0);
            mark_b.assign(second_cache.faces.size(), 0);
            for (std::size_t j = 0; j < second_cache.faces.size(); ++j) {
                const auto& fb = second_cache.faces[j];
                if (!boxes_overlap(fb.xmin, fb.ymin, fb.zmin, fb.xmax, fb.ymax, fb.zmax,
                                   first_cache.tol_min[0], first_cache.tol_min[1], first_cache.tol_min[2],
                                   first_cache.tol_max[0], first_cache.tol_max[1], first_cache.tol_max[2], 1e-4)) {
                    continue;
                }
                for (std::size_t i : cand_a) {
                    const auto& fa = first_cache.faces[i];
                    if (!boxes_overlap(fa.xmin, fa.ymin, fa.zmin, fa.xmax, fa.ymax, fa.zmax,
                                       fb.xmin, fb.ymin, fb.zmin, fb.xmax, fb.ymax, fb.zmax, 1e-4)) {
                        continue;
                    }
                    if (plane_separates_box(fa, fb) || plane_separates_box(fb, fa) || parallel_cyls_disjoint(fa, fb)) {
                        continue;
                    }
                    boundary_may_meet = true;
                    if (!mark_a[i]) { mark_a[i] = 1; count_a++; }
                    if (!mark_b[j]) { mark_b[j] = 1; count_b++; }
                }
            }
            if (boundary_may_meet && count_a > 0 && count_b > 0 &&
                (count_a * count_b <= 400) &&
                (count_a < first_cache.faces.size() || count_b < second_cache.faces.size())) {
                BRep_Builder mbuilder;
                TopoDS_Compound ma, mb;
                mbuilder.MakeCompound(ma);
                mbuilder.MakeCompound(mb);
                for (std::size_t i = 0; i < first_cache.faces.size(); ++i)
                    if (mark_a[i]) mbuilder.Add(ma, first_cache.faces[i].face);
                for (std::size_t j = 0; j < second_cache.faces.size(); ++j)
                    if (mark_b[j]) mbuilder.Add(mb, second_cache.faces[j].face);
                BRepExtrema_DistShapeShape dq;
                dq.SetFlag(Extrema_ExtFlag_MIN);
                dq.SetAlgo(Extrema_ExtAlgo_Tree);
                dq.LoadS1(ma);
                dq.LoadS2(mb);
                dq.Perform();
                if (dq.IsDone() && dq.NbSolution() > 0 && dq.Value() > 1e-5) {
                    boundary_may_meet = false;
                }
            }
        }
        if (!boundary_may_meet) {
            bool can_resolve = true;
            bool any_inside = false;
            bool all_single_shell = true;
            double total_vol = 0.0;
            for (auto& sb : second_cache.solids) {
                if (!sb.all_shells_have_vertex) { can_resolve = false; break; }
                if (sb.shell_count != 1) all_single_shell = false;
                bool sb_in = false;
                for (const auto& v : sb.shell_vertices) {
                    const auto st = classify_point_in_solids(first_shape, first_cache, v, 1e-6);
                    if (st == TopAbs_ON) { can_resolve = false; break; }
                    if (st == TopAbs_IN) { sb_in = true; any_inside = true; }
                }
                if (!can_resolve) break;
                if (sb_in && sb.shell_count == 1) total_vol += solid_volume_cached(sb, second_cache);
            }
            if (can_resolve) {
                for (auto& sa : first_cache.solids) {
                    if (!sa.all_shells_have_vertex) { can_resolve = false; break; }
                    if (sa.shell_count != 1) all_single_shell = false;
                    bool sa_in = false;
                    for (const auto& v : sa.shell_vertices) {
                        const auto st = classify_point_in_solids(second_shape, second_cache, v, 1e-6);
                        if (st == TopAbs_ON) { can_resolve = false; break; }
                        if (st == TopAbs_IN) { sa_in = true; any_inside = true; }
                    }
                    if (!can_resolve) break;
                    if (sa_in && sa.shell_count == 1) total_vol += solid_volume_cached(sa, first_cache);
                }
            }
            if (can_resolve && (!any_inside || all_single_shell)) {
                return total_vol;
            }
        }
    }

    BRepAlgoAPI_Common operation;
    NCollection_List<TopoDS_Shape> arguments, tools;
    arguments.Append(first_shape);
    tools.Append(second_shape);
    operation.SetArguments(arguments);
    operation.SetTools(tools);
    operation.SetNonDestructive(true);
    operation.SetToFillHistory(false);
    operation.SetRunParallel(allow_parallel_bop);
    operation.Build();
    if (!operation.IsDone() || operation.HasErrors()) {
        throw std::runtime_error("OCCT boolean operation failed");
    }
    const TopoDS_Shape result = operation.Shape();
    if (result.IsNull() || !TopExp_Explorer(result, TopAbs_SOLID).More()) return 0.0;
    GProp_GProps props;
    BRepGProp::VolumeProperties(result, props);
    const double vol = props.Mass();
    if (!std::isfinite(vol)) throw std::runtime_error("OCCT volume is not finite");
    return vol > 0.0 ? vol : 0.0;
}

constexpr double kFillEps = 1e-7;

double shape_solid_volume(const TopoDS_Shape& shape) {
    if (shape.IsNull() || !TopExp_Explorer(shape, TopAbs_SOLID).More()) return 0.0;
    GProp_GProps props;
    BRepGProp::VolumeProperties(shape, props);
    const double v = props.Mass();
    return (std::isfinite(v) && v > 0.0) ? v : 0.0;
}

double shape_surface_area(const TopoDS_Shape& shape) {
    if (shape.IsNull() || !TopExp_Explorer(shape, TopAbs_FACE).More()) return 0.0;
    GProp_GProps props;
    BRepGProp::SurfaceProperties(shape, props);
    const double a = props.Mass();
    return (std::isfinite(a) && a > 0.0) ? a : 0.0;
}

TopoDS_Shape clip_solids_z(
    const TopoDS_Shape& target,
    double x0, double x1, double y0, double y1,
    double min_z, double max_z) {
    BRep_Builder builder;
    TopoDS_Compound out;
    builder.MakeCompound(out);
    if (target.IsNull() || max_z <= min_z + kFillEps) return out;

    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> smap;
    TopExp::MapShapes(target, TopAbs_SOLID, smap);
    if (smap.Extent() == 0) return out;

    TopoDS_Compound straddling;
    builder.MakeCompound(straddling);
    int straddle_count = 0;
    TopoDS_Shape single_straddle;
    for (int i = 1; i <= smap.Extent(); ++i) {
        const TopoDS_Shape& s = smap(i);
        Bnd_Box sb;
        BRepBndLib::AddOptimal(s, sb, false, false);
        if (sb.IsVoid()) continue;
        double sx0, sy0, sz0, sx1, sy1, sz1;
        sb.Get(sx0, sy0, sz0, sx1, sy1, sz1);
        if (sz1 <= min_z + kFillEps || sz0 >= max_z - kFillEps) continue;
        if (sz0 >= min_z - kFillEps && sz1 <= max_z + kFillEps) {
            builder.Add(out, s);
        } else {
            single_straddle = s;
            builder.Add(straddling, s);
            straddle_count++;
        }
    }
    if (straddle_count > 0) {
        TopoDS_Shape box = BRepPrimAPI_MakeBox(gp_Pnt(x0, y0, min_z), gp_Pnt(x1, y1, max_z)).Shape();
        BRepAlgoAPI_Common op;
        NCollection_List<TopoDS_Shape> args, tools;
        args.Append(straddle_count == 1 ? single_straddle : TopoDS_Shape(straddling));
        tools.Append(box);
        op.SetArguments(args);
        op.SetTools(tools);
        op.SetNonDestructive(true);
        op.SetToFillHistory(false);
        op.SetRunParallel(false);
        op.Build();
        if (!op.IsDone() || op.HasErrors()) {
            throw std::runtime_error("OCCT z-clip boolean failed");
        }
        NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> rmap;
        TopExp::MapShapes(op.Shape(), TopAbs_SOLID, rmap);
        for (int i = 1; i <= rmap.Extent(); ++i) {
            builder.Add(out, rmap(i));
        }
    }
    return out;
}

cad_result run_pair_batch_exact(
    const cad_shape_ref* shapes, uint32_t shape_count,
    const uint32_t* pair_indices, uint32_t pair_index_count,
    bool is_volume,
    uint8_t* output, uint32_t* byte_capacity) {
    clear_error();
    if (byte_capacity == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "byte_capacity must not be null");
    }
    if ((shape_count > 0 && shapes == nullptr) ||
        (pair_index_count > 0 && pair_indices == nullptr) ||
        (pair_index_count % 2 != 0)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "invalid batch pair arguments");
    }
    const uint32_t pair_count = pair_index_count / 2;
    const uint32_t needed = pair_count * static_cast<uint32_t>(sizeof(double));
    if (output == nullptr || *byte_capacity < needed) {
        *byte_capacity = needed;
        if (needed == 0) return CAD_OK;
        return fail(CAD_ERROR_BUFFER_TOO_SMALL, "batch output buffer is too small");
    }
    if (pair_count == 0) {
        *byte_capacity = 0;
        return CAD_OK;
    }

    std::vector<TopoDS_Shape> orig_shapes(shape_count);
    std::vector<std::shared_ptr<ShapeSpatialCache>> orig_caches(shape_count);
    std::vector<uint8_t> loaded(shape_count, 0);
    for (uint32_t k = 0; k < pair_count; ++k) {
        const uint32_t a = pair_indices[2 * k];
        const uint32_t b = pair_indices[2 * k + 1];
        if (a >= shape_count || b >= shape_count) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, "batch shape index out of range");
        }
        if (!loaded[a]) {
            const auto rc = copy_shape_spatial(shapes[a].shape, orig_shapes[a], orig_caches[a]);
            if (rc != CAD_OK) return rc;
            loaded[a] = 1;
        }
        if (!loaded[b]) {
            const auto rc = copy_shape_spatial(shapes[b].shape, orig_shapes[b], orig_caches[b]);
            if (rc != CAD_OK) return rc;
            loaded[b] = 1;
        }
    }

    try {
        std::vector<double> results(pair_count, 0.0);
        std::vector<uint32_t> active_pairs;
        active_pairs.reserve(pair_count);
        std::vector<uint32_t> ref_count(shape_count, 0);

        if (is_volume) {
            // Fast pre-filter on main thread using exact AABBs (already cached on loaded shapes).
            for (uint32_t k = 0; k < pair_count; ++k) {
                const uint32_t a = pair_indices[2 * k];
                const uint32_t b = pair_indices[2 * k + 1];
                ensure_exact_bounds(orig_shapes[a], *orig_caches[a]);
                ensure_exact_bounds(orig_shapes[b], *orig_caches[b]);
                if (orig_caches[a]->exact_bounds_void || orig_caches[b]->exact_bounds_void) {
                    results[k] = 0.0;
                    continue;
                }
                const double ox = std::min(orig_caches[a]->exact_max[0], orig_caches[b]->exact_max[0]) -
                                  std::max(orig_caches[a]->exact_min[0], orig_caches[b]->exact_min[0]);
                const double oy = std::min(orig_caches[a]->exact_max[1], orig_caches[b]->exact_max[1]) -
                                  std::max(orig_caches[a]->exact_min[1], orig_caches[b]->exact_min[1]);
                const double oz = std::min(orig_caches[a]->exact_max[2], orig_caches[b]->exact_max[2]) -
                                  std::max(orig_caches[a]->exact_min[2], orig_caches[b]->exact_min[2]);
                if (ox <= 1e-8 || oy <= 1e-8 || oz <= 1e-8) {
                    results[k] = 0.0;
                    continue;
                }
                active_pairs.push_back(k);
                ref_count[a]++;
                ref_count[b]++;
            }
        } else {
            for (uint32_t k = 0; k < pair_count; ++k) {
                active_pairs.push_back(k);
                ref_count[pair_indices[2 * k]]++;
                ref_count[pair_indices[2 * k + 1]]++;
            }
        }

        const uint32_t n_active = static_cast<uint32_t>(active_pairs.size());
        const uint32_t hw = std::max<uint32_t>(1, std::thread::hardware_concurrency());
        const uint32_t n_threads = (n_active >= 4 && hw > 1)
            ? std::min<uint32_t>(std::min<uint32_t>(8u, hw), n_active) : 1u;

        if (n_threads == 1) {
            for (uint32_t k : active_pairs) {
                const uint32_t a = pair_indices[2 * k];
                const uint32_t b = pair_indices[2 * k + 1];
                results[k] = is_volume
                    ? compute_common_volume_exact(orig_shapes[a], *orig_caches[a],
                                                  orig_shapes[b], *orig_caches[b],
                                                  shapes[a].shape == shapes[b].shape, true)
                    : compute_shape_distance_exact(orig_shapes[a], *orig_caches[a],
                                                   orig_shapes[b], *orig_caches[b]);
            }
        } else {
            // Only deep-copy shapes referenced by >= 2 active pairs (unique shapes stay untouched by other threads).
            std::vector<uint32_t> shared_ids;
            std::vector<int32_t> shared_slot(shape_count, -1);
            for (uint32_t i = 0; i < shape_count; ++i) {
                if (ref_count[i] > 1) {
                    shared_slot[i] = static_cast<int32_t>(shared_ids.size());
                    shared_ids.push_back(i);
                }
            }
            // Pre-populate bounds/faces/solids ONCE on each shared original shape, then transfer
            // those precomputed numeric caches to each worker's deep copy (avoids 8x BRepBndLib::AddOptimal!).
            for (uint32_t id : shared_ids) {
                ensure_exact_bounds(orig_shapes[id], *orig_caches[id]);
                ensure_tol_bounds(orig_shapes[id], *orig_caches[id]);
                ensure_faces(orig_shapes[id], *orig_caches[id]);
                ensure_solids(orig_shapes[id], *orig_caches[id]);
            }
            auto clone_spatial_cache = [](const TopoDS_Shape& copied, const ShapeSpatialCache& src) {
                auto dst = std::make_shared<ShapeSpatialCache>();
                dst->exact_bounds_ready = src.exact_bounds_ready;
                dst->exact_bounds_void = src.exact_bounds_void;
                for (int i = 0; i < 3; ++i) { dst->exact_min[i] = src.exact_min[i]; dst->exact_max[i] = src.exact_max[i]; }
                dst->tol_bounds_ready = src.tol_bounds_ready;
                dst->tol_bounds_void = src.tol_bounds_void;
                for (int i = 0; i < 3; ++i) { dst->tol_min[i] = src.tol_min[i]; dst->tol_max[i] = src.tol_max[i]; }
                NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> fmap;
                TopExp::MapShapes(copied, TopAbs_FACE, fmap);
                if (static_cast<std::size_t>(fmap.Extent()) == src.faces.size()) {
                    dst->has_free_geometry = src.has_free_geometry;
                    dst->faces.reserve(src.faces.size());
                    for (std::size_t i = 0; i < src.faces.size(); ++i) {
                        FaceBoxInfo fi = src.faces[i];
                        fi.face = TopoDS::Face(fmap(static_cast<int>(i) + 1));
                        dst->faces.push_back(std::move(fi));
                    }
                    dst->faces_ready = true;
                }
                NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> smap;
                TopExp::MapShapes(copied, TopAbs_SOLID, smap);
                if (static_cast<std::size_t>(smap.Extent()) == src.solids.size()) {
                    dst->pure_solids = src.pure_solids;
                    dst->has_any_vertex = src.has_any_vertex;
                    dst->first_vertex = src.first_vertex;
                    dst->solids.reserve(src.solids.size());
                    for (std::size_t i = 0; i < src.solids.size(); ++i) {
                        const auto& ss = src.solids[i];
                        SolidBoxInfo si;
                        si.solid = TopoDS::Solid(smap(static_cast<int>(i) + 1));
                        si.xmin = ss.xmin; si.ymin = ss.ymin; si.zmin = ss.zmin;
                        si.xmax = ss.xmax; si.ymax = ss.ymax; si.zmax = ss.zmax;
                        si.shell_vertices = ss.shell_vertices;
                        si.all_shells_have_vertex = ss.all_shells_have_vertex;
                        si.shell_count = ss.shell_count;
                        si.volume_computed = ss.volume_computed;
                        si.volume = ss.volume;
                        dst->solids.push_back(std::move(si));
                    }
                    dst->solids_ready = true;
                }
                return dst;
            };
            struct WorkerCopies {
                std::vector<TopoDS_Shape> shapes;
                std::vector<std::shared_ptr<ShapeSpatialCache>> caches;
            };
            std::vector<WorkerCopies> workers(n_threads);
            for (uint32_t t = 0; t < n_threads; ++t) {
                workers[t].shapes.resize(shared_ids.size());
                workers[t].caches.resize(shared_ids.size());
                for (std::size_t s = 0; s < shared_ids.size(); ++s) {
                    workers[t].shapes[s] = BRepBuilderAPI_Copy(orig_shapes[shared_ids[s]], true, false).Shape();
                    workers[t].caches[s] = clone_spatial_cache(workers[t].shapes[s], *orig_caches[shared_ids[s]]);
                }
            }

            std::atomic<uint32_t> next_idx{0};
            std::atomic<bool> failed{false};
            std::mutex err_mutex;
            std::string err_msg;
            std::vector<std::thread> pool;
            pool.reserve(n_threads);
            for (uint32_t t = 0; t < n_threads; ++t) {
                pool.emplace_back([&, t]() {
                    try {
                        auto& w = workers[t];
                        while (!failed.load(std::memory_order_relaxed)) {
                            const uint32_t pos = next_idx.fetch_add(1, std::memory_order_relaxed);
                            if (pos >= n_active) break;
                            const uint32_t k = active_pairs[pos];
                            const uint32_t a = pair_indices[2 * k];
                            const uint32_t b = pair_indices[2 * k + 1];
                            const int32_t sa = shared_slot[a];
                            const int32_t sb = shared_slot[b];
                            const TopoDS_Shape& shape_a = (sa >= 0) ? w.shapes[sa] : orig_shapes[a];
                            ShapeSpatialCache& cache_a = (sa >= 0) ? *w.caches[sa] : *orig_caches[a];
                            const TopoDS_Shape& shape_b = (sb >= 0) ? w.shapes[sb] : orig_shapes[b];
                            ShapeSpatialCache& cache_b = (sb >= 0) ? *w.caches[sb] : *orig_caches[b];
                            results[k] = is_volume
                                ? compute_common_volume_exact(shape_a, cache_a, shape_b, cache_b,
                                                              shapes[a].shape == shapes[b].shape, false)
                                : compute_shape_distance_exact(shape_a, cache_a, shape_b, cache_b);
                        }
                    } catch (const Standard_Failure& e) {
                        std::lock_guard lk(err_mutex);
                        if (!failed.exchange(true)) err_msg = e.what() ? e.what() : "OCCT batch query failure";
                    } catch (const std::exception& e) {
                        std::lock_guard lk(err_mutex);
                        if (!failed.exchange(true)) err_msg = e.what();
                    } catch (...) {
                        std::lock_guard lk(err_mutex);
                        if (!failed.exchange(true)) err_msg = "unknown batch query exception";
                    }
                });
            }
            for (auto& th : pool) th.join();
            if (failed.load()) {
                return fail(CAD_ERROR_OPERATION_FAILED, err_msg.c_str());
            }
        }

        std::memcpy(output, results.data(), needed);
        *byte_capacity = needed;
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

} // namespace

extern "C" CADKIT_API cad_result cad_shape_distance(
    cad_shape first,
    cad_shape second,
    double* out_distance) {
    clear_error();
    if (out_distance == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_distance must not be null");
    }
    *out_distance = 0.0;

    TopoDS_Shape first_shape;
    std::shared_ptr<ShapeSpatialCache> first_cache;
    const auto first_result = copy_shape_spatial(first, first_shape, first_cache);
    if (first_result != CAD_OK) {
        return first_result;
    }
    TopoDS_Shape second_shape;
    std::shared_ptr<ShapeSpatialCache> second_cache;
    const auto second_result = copy_shape_spatial(second, second_shape, second_cache);
    if (second_result != CAD_OK) {
        return second_result;
    }
    try {
        *out_distance = compute_shape_distance_exact(first_shape, *first_cache, second_shape, *second_cache);
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

extern "C" CADKIT_API cad_result cad_common_volume(
    cad_shape first,
    cad_shape second,
    double* out_volume) {
    clear_error();
    if (out_volume == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_volume must not be null");
    }
    *out_volume = 0.0;

    TopoDS_Shape first_shape;
    std::shared_ptr<ShapeSpatialCache> first_cache;
    const auto first_result = copy_shape_spatial(first, first_shape, first_cache);
    if (first_result != CAD_OK) return first_result;
    TopoDS_Shape second_shape;
    std::shared_ptr<ShapeSpatialCache> second_cache;
    const auto second_result = copy_shape_spatial(second, second_shape, second_cache);
    if (second_result != CAD_OK) return second_result;

    try {
        *out_volume = compute_common_volume_exact(first_shape, *first_cache, second_shape, *second_cache,
                                                  first == second, true);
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

extern "C" CADKIT_API cad_result cad_shape_distance_witness(
    cad_shape first, cad_shape second, uint32_t solution_index,
    cad_distance_witness* out_witness) {
    clear_error();
    if (out_witness == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_witness must not be null");
    }
    *out_witness = {};
    TopoDS_Shape a, b;
    const auto first_result = copy_shape(first, a);
    if (first_result != CAD_OK) return first_result;
    const auto second_result = copy_shape(second, b);
    if (second_result != CAD_OK) return second_result;
    try {
        BRepExtrema_DistShapeShape query(a, b);
        if (!query.IsDone() || query.NbSolution() == 0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "OCCT could not locate a distance witness");
        }
        const double value = query.Value();
        if (!std::isfinite(value) || value < 0.0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "OCCT distance is not finite");
        }
        out_witness->distance = value;
        if (value == 0.0) {
            if (solution_index != 0) return fail(CAD_ERROR_INVALID_ARGUMENT, "Distance witness index out of range");
            return CAD_OK;
        }
        const auto count = static_cast<uint32_t>(query.NbSolution());
        if (solution_index >= count) return fail(CAD_ERROR_INVALID_ARGUMENT, "Distance witness index out of range");
        const auto p = query.PointOnShape1(static_cast<int>(solution_index) + 1);
        const auto q = query.PointOnShape2(static_cast<int>(solution_index) + 1);
        out_witness->first = {p.X(), p.Y(), p.Z()};
        out_witness->second = {q.X(), q.Y(), q.Z()};
        out_witness->count = count;
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    }
}

extern "C" CADKIT_API cad_result cad_z_slab_volumes(
    cad_shape shape,
    const double* heights, uint32_t height_count,
    uint8_t* output, uint32_t* byte_capacity) {
    clear_error();
    if (byte_capacity == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "byte_capacity must not be null");
    }
    if (height_count > 0 && heights == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "heights must not be null");
    }
    const uint32_t needed = height_count * static_cast<uint32_t>(sizeof(double));
    if (output == nullptr || *byte_capacity < needed) {
        *byte_capacity = needed;
        if (needed == 0) return CAD_OK;
        return fail(CAD_ERROR_BUFFER_TOO_SMALL, "z slab volumes output buffer is too small");
    }
    if (height_count == 0) {
        *byte_capacity = 0;
        return CAD_OK;
    }

    TopoDS_Shape source;
    std::shared_ptr<ShapeSpatialCache> cache;
    const auto rc = copy_shape_spatial(shape, source, cache);
    if (rc != CAD_OK) return rc;

    try {
        ensure_exact_bounds(source, *cache);
        if (cache->exact_bounds_void) {
            std::memset(output, 0, needed);
            *byte_capacity = needed;
            return CAD_OK;
        }
        const double x_lo = cache->exact_min[0], y_lo = cache->exact_min[1], z_lo_raw = cache->exact_min[2];
        const double x_hi = cache->exact_max[0], y_hi = cache->exact_max[1], z_hi_raw = cache->exact_max[2];
        const double dx = x_hi - x_lo, dy = y_hi - y_lo, dz = z_hi_raw - z_lo_raw;
        const double pad = std::max(1.0, std::sqrt(dx * dx + dy * dy + dz * dz));
        const double x0 = x_lo - pad, x1 = x_hi + pad;
        const double y0 = y_lo - pad, y1 = y_hi + pad;
        const double z_lo = z_lo_raw - pad, z_hi = z_hi_raw + pad;

        const double total_vol = shape_solid_volume(source);
        std::vector<double> result(height_count, 0.0);
        std::vector<uint32_t> interior;
        interior.reserve(height_count);
        for (uint32_t i = 0; i < height_count; ++i) {
            const double h = heights[i];
            if (!std::isfinite(h)) {
                return fail(CAD_ERROR_INVALID_ARGUMENT, "non-finite z slab height");
            }
            if (h <= z_lo) result[i] = 0.0;
            else if (h >= z_hi) result[i] = total_vol;
            else interior.push_back(i);
        }

        if (!interior.empty()) {
            const uint32_t m = static_cast<uint32_t>(interior.size());
            const uint32_t hw = std::max<uint32_t>(1, std::thread::hardware_concurrency());
            const uint32_t n_slabs = (m >= 8 && hw > 1) ? std::min<uint32_t>(std::min<uint32_t>(8u, hw), m) : 1u;

            struct SlabRange {
                uint32_t left;
                uint32_t right; // inclusive index into `interior`
                double lo_z;
                double hi_z;
            };
            std::vector<SlabRange> slabs;
            slabs.reserve(n_slabs);
            for (uint32_t s = 0; s < n_slabs; ++s) {
                const uint32_t l = (s * m) / n_slabs;
                const uint32_t r = ((s + 1) * m) / n_slabs - 1;
                const double lo_z = (s == 0) ? z_lo : heights[interior[l - 1]];
                const double hi_z = heights[interior[r]];
                slabs.push_back({l, r, lo_z, hi_z});
            }

            std::vector<double> slab_vols(n_slabs, 0.0);
            std::vector<double> rel_vols(m, 0.0);
            std::atomic<bool> failed{false};
            std::mutex err_mutex;
            std::string err_msg;

            auto solve_slab = [&](const TopoDS_Shape& base_shape, uint32_t s_idx) {
                const auto& sr = slabs[s_idx];
                TopoDS_Shape slab = clip_solids_z(base_shape, x0, x1, y0, y1, sr.lo_z, sr.hi_z);
                const double svol = shape_solid_volume(slab);
                slab_vols[s_idx] = svol;
                rel_vols[sr.right] = svol;
                if (sr.left < sr.right) {
                    auto recurse = [&](auto&& self, const TopoDS_Shape& reg, double lo, double hi,
                                       double base_v, uint32_t l, uint32_t r) -> void {
                        if (l > r) return;
                        const uint32_t mid = l + (r - l) / 2;
                        const double hm = heights[interior[mid]];
                        TopoDS_Shape low_part = clip_solids_z(reg, x0, x1, y0, y1, lo, hm);
                        const double lv = shape_solid_volume(low_part);
                        rel_vols[mid] = base_v + lv;
                        if (l < mid) self(self, low_part, lo, hm, base_v, l, mid - 1);
                        if (mid < r) {
                            TopoDS_Shape high_part = clip_solids_z(reg, x0, x1, y0, y1, hm, hi);
                            self(self, high_part, hm, hi, base_v + lv, mid + 1, r);
                        }
                    };
                    recurse(recurse, slab, sr.lo_z, sr.hi_z, 0.0, sr.left, sr.right - 1);
                }
            };

            if (n_slabs == 1) {
                solve_slab(source, 0);
            } else {
                std::vector<TopoDS_Shape> copies(n_slabs);
                for (uint32_t s = 0; s < n_slabs; ++s) {
                    copies[s] = BRepBuilderAPI_Copy(source, true, false).Shape();
                }
                std::vector<std::thread> pool;
                pool.reserve(n_slabs);
                for (uint32_t s = 0; s < n_slabs; ++s) {
                    pool.emplace_back([&, s]() {
                        try {
                            solve_slab(copies[s], s);
                        } catch (const Standard_Failure& e) {
                            std::lock_guard lk(err_mutex);
                            if (!failed.exchange(true)) err_msg = e.what() ? e.what() : "OCCT z-slab failure";
                        } catch (const std::exception& e) {
                            std::lock_guard lk(err_mutex);
                            if (!failed.exchange(true)) err_msg = e.what();
                        } catch (...) {
                            std::lock_guard lk(err_mutex);
                            if (!failed.exchange(true)) err_msg = "unknown z-slab exception";
                        }
                    });
                }
                for (auto& th : pool) th.join();
                if (failed.load()) {
                    return fail(CAD_ERROR_OPERATION_FAILED, err_msg.c_str());
                }
            }

            double prefix = 0.0;
            for (uint32_t s = 0; s < n_slabs; ++s) {
                const auto& sr = slabs[s];
                for (uint32_t k = sr.left; k <= sr.right; ++k) {
                    result[interior[k]] = prefix + rel_vols[k];
                }
                prefix += slab_vols[s];
            }
        }

        std::memcpy(output, result.data(), needed);
        *byte_capacity = needed;
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

extern "C" CADKIT_API cad_result cad_z_vented_above(
    cad_shape shape,
    cad_shape open_shape,
    const double* heights, uint32_t height_count,
    double eps,
    uint8_t* output, uint32_t* byte_capacity) {
    clear_error();
    if (byte_capacity == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "byte_capacity must not be null");
    }
    if ((height_count > 0 && heights == nullptr) || !std::isfinite(eps) || eps < 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "invalid z_vented_above arguments");
    }
    const uint32_t needed = height_count;
    if (output == nullptr || *byte_capacity < needed) {
        *byte_capacity = needed;
        if (needed == 0) return CAD_OK;
        return fail(CAD_ERROR_BUFFER_TOO_SMALL, "z vented above output buffer is too small");
    }
    if (height_count == 0) {
        *byte_capacity = 0;
        return CAD_OK;
    }

    TopoDS_Shape source, open_s;
    std::shared_ptr<ShapeSpatialCache> cache, open_cache;
    auto rc = copy_shape_spatial(shape, source, cache);
    if (rc != CAD_OK) return rc;
    rc = copy_shape_spatial(open_shape, open_s, open_cache);
    if (rc != CAD_OK) return rc;

    try {
        ensure_exact_bounds(source, *cache);
        ensure_exact_bounds(open_s, *open_cache);
        if (cache->exact_bounds_void) {
            std::memset(output, 1, needed);
            *byte_capacity = needed;
            return CAD_OK;
        }
        const double x_lo = cache->exact_min[0], y_lo = cache->exact_min[1], z_lo_raw = cache->exact_min[2];
        const double x_hi = cache->exact_max[0], y_hi = cache->exact_max[1], z_hi_raw = cache->exact_max[2];
        const double dx = x_hi - x_lo, dy = y_hi - y_lo, dz = z_hi_raw - z_lo_raw;
        const double pad = std::max(1.0, std::sqrt(dx * dx + dy * dy + dz * dz));
        const double x0 = x_lo - pad, x1 = x_hi + pad;
        const double y0 = y_lo - pad, y1 = y_hi + pad;
        const double z_hi = z_hi_raw + pad;
        const double open_min_z = open_cache->exact_bounds_void ? z_hi : open_cache->exact_min[2];

        std::vector<uint8_t> flags(height_count, 0);
        const uint32_t hw = std::max<uint32_t>(1, std::thread::hardware_concurrency());
        const uint32_t n_threads = (height_count >= 4 && hw > 1)
            ? std::min<uint32_t>(std::min<uint32_t>(8u, hw), height_count) : 1u;

        auto run_chunk = [&](const TopoDS_Shape& src, const TopoDS_Shape& opn, uint32_t start, uint32_t end) {
            TopoDS_Shape current = src;
            for (uint32_t k = start; k < end; ++k) {
                const double h = heights[k];
                if (!std::isfinite(h)) {
                    throw std::invalid_argument("non-finite z height");
                }
                if (h >= z_hi) {
                    flags[k] = 1;
                    current = TopoDS_Shape();
                    continue;
                }
                current = clip_solids_z(current, x0, x1, y0, y1, h, z_hi);
                NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> smap;
                TopExp::MapShapes(current, TopAbs_SOLID, smap);
                int pos_count = 0;
                TopoDS_Shape only_solid;
                for (int i = 1; i <= smap.Extent(); ++i) {
                    if (shape_solid_volume(smap(i)) > eps) {
                        pos_count++;
                        only_solid = smap(i);
                        if (pos_count > 1) break;
                    }
                }
                if (pos_count == 0) {
                    flags[k] = 1;
                } else if (pos_count == 1) {
                    Bnd_Box sb;
                    BRepBndLib::AddOptimal(only_solid, sb, false, false);
                    double sx0, sy0, sz0, sx1, sy1, sz1;
                    if (!sb.IsVoid()) {
                        sb.Get(sx0, sy0, sz0, sx1, sy1, sz1);
                        if (sz1 >= open_min_z - 1e-4) {
                            BRepAlgoAPI_Common op;
                            NCollection_List<TopoDS_Shape> args, tools;
                            args.Append(only_solid);
                            tools.Append(opn);
                            op.SetArguments(args);
                            op.SetTools(tools);
                            op.SetNonDestructive(true);
                            op.SetToFillHistory(false);
                            op.SetRunParallel(false);
                            op.Build();
                            if (op.IsDone() && !op.HasErrors() && shape_surface_area(op.Shape()) > eps) {
                                flags[k] = 1;
                            }
                        }
                    }
                }
            }
        };

        if (n_threads == 1) {
            run_chunk(source, open_s, 0, height_count);
        } else {
            std::vector<TopoDS_Shape> src_copies(n_threads), opn_copies(n_threads);
            for (uint32_t t = 0; t < n_threads; ++t) {
                src_copies[t] = BRepBuilderAPI_Copy(source, true, false).Shape();
                opn_copies[t] = BRepBuilderAPI_Copy(open_s, true, false).Shape();
            }
            std::atomic<bool> failed{false};
            std::mutex err_mutex;
            std::string err_msg;
            std::vector<std::thread> pool;
            pool.reserve(n_threads);
            for (uint32_t t = 0; t < n_threads; ++t) {
                const uint32_t start = (t * height_count) / n_threads;
                const uint32_t end = ((t + 1) * height_count) / n_threads;
                pool.emplace_back([&, t, start, end]() {
                    try {
                        run_chunk(src_copies[t], opn_copies[t], start, end);
                    } catch (const Standard_Failure& e) {
                        std::lock_guard lk(err_mutex);
                        if (!failed.exchange(true)) err_msg = e.what() ? e.what() : "OCCT z-vented failure";
                    } catch (const std::exception& e) {
                        std::lock_guard lk(err_mutex);
                        if (!failed.exchange(true)) err_msg = e.what();
                    } catch (...) {
                        std::lock_guard lk(err_mutex);
                        if (!failed.exchange(true)) err_msg = "unknown z-vented exception";
                    }
                });
            }
            for (auto& th : pool) th.join();
            if (failed.load()) {
                return fail(CAD_ERROR_OPERATION_FAILED, err_msg.c_str());
            }
        }

        std::memcpy(output, flags.data(), needed);
        *byte_capacity = needed;
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

extern "C" CADKIT_API cad_result cad_common_volume_batch(
    const cad_shape_ref* shapes, uint32_t shape_count,
    const uint32_t* pair_indices, uint32_t pair_index_count,
    uint8_t* output, uint32_t* byte_capacity) {
    return run_pair_batch_exact(shapes, shape_count, pair_indices, pair_index_count, true, output, byte_capacity);
}

extern "C" CADKIT_API cad_result cad_shape_distance_batch(
    const cad_shape_ref* shapes, uint32_t shape_count,
    const uint32_t* pair_indices, uint32_t pair_index_count,
    uint8_t* output, uint32_t* byte_capacity) {
    return run_pair_batch_exact(shapes, shape_count, pair_indices, pair_index_count, false, output, byte_capacity);
}
