#include "cadkit_internal.hpp"

#include <BRepAdaptor_Curve.hxx>
#include <BRepAdaptor_Surface.hxx>
#include <BRepBndLib.hxx>
#include <BRepClass3d_SolidClassifier.hxx>
#include <BRepGProp.hxx>
#include <BRep_Tool.hxx>
#include <Bnd_Box.hxx>
#include <GProp_GProps.hxx>
#include <Geom_BSplineSurface.hxx>
#include <IntCurveSurface_TransitionOnCurve.hxx>
#include <IntCurvesFace_Intersector.hxx>
#include <NCollection_IndexedDataMap.hxx>
#include <NCollection_IndexedMap.hxx>
#include <NCollection_List.hxx>
#include <Standard_Failure.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp.hxx>
#include <TopExp_Explorer.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Edge.hxx>
#include <TopoDS_Face.hxx>
#include <TopoDS_Shell.hxx>
#include <TopoDS_Shape.hxx>
#include <TopoDS_Solid.hxx>
#include <TopoDS_Vertex.hxx>
#include <gp_Cylinder.hxx>
#include <gp_Lin.hxx>
#include <gp_Pln.hxx>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <exception>
#include <limits>
#include <memory>
#include <mutex>
#include <new>
#include <utility>
#include <vector>

using namespace cadkit_internal;

namespace cadkit_internal {

bool shape_kind_to_occt(cad_shape_kind kind, TopAbs_ShapeEnum& out_kind) {
    switch (kind) {
    case CAD_SHAPE_COMPOUND:
        out_kind = TopAbs_COMPOUND;
        return true;
    case CAD_SHAPE_COMPSOLID:
        out_kind = TopAbs_COMPSOLID;
        return true;
    case CAD_SHAPE_SOLID:
        out_kind = TopAbs_SOLID;
        return true;
    case CAD_SHAPE_SHELL:
        out_kind = TopAbs_SHELL;
        return true;
    case CAD_SHAPE_FACE:
        out_kind = TopAbs_FACE;
        return true;
    case CAD_SHAPE_WIRE:
        out_kind = TopAbs_WIRE;
        return true;
    case CAD_SHAPE_EDGE:
        out_kind = TopAbs_EDGE;
        return true;
    case CAD_SHAPE_VERTEX:
        out_kind = TopAbs_VERTEX;
        return true;
    case CAD_SHAPE_UNKNOWN:
        return false;
    }
    return false;
}

cad_shape_kind shape_kind_from_occt(TopAbs_ShapeEnum kind) {
    switch (kind) {
    case TopAbs_COMPOUND:
        return CAD_SHAPE_COMPOUND;
    case TopAbs_COMPSOLID:
        return CAD_SHAPE_COMPSOLID;
    case TopAbs_SOLID:
        return CAD_SHAPE_SOLID;
    case TopAbs_SHELL:
        return CAD_SHAPE_SHELL;
    case TopAbs_FACE:
        return CAD_SHAPE_FACE;
    case TopAbs_WIRE:
        return CAD_SHAPE_WIRE;
    case TopAbs_EDGE:
        return CAD_SHAPE_EDGE;
    case TopAbs_VERTEX:
        return CAD_SHAPE_VERTEX;
    case TopAbs_SHAPE:
        return CAD_SHAPE_UNKNOWN;
    }
    return CAD_SHAPE_UNKNOWN;
}

namespace {

cad_result collect_ancestors(const TopoDS_Shape& source, const TopoDS_Shape& sub,
    cad_shape_kind kind, std::vector<TopoDS_Shape>& output) {
    TopAbs_ShapeEnum ancestor_kind = TopAbs_SHAPE;
    if (!shape_kind_to_occt(kind, ancestor_kind) || ancestor_kind >= sub.ShapeType()) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "ancestor kind must strictly contain the subshape kind");
    }
    NCollection_IndexedDataMap<TopoDS_Shape, NCollection_List<TopoDS_Shape>, TopTools_ShapeMapHasher> map;
    TopExp::MapShapesAndAncestors(source, sub.ShapeType(), ancestor_kind, map);
    if (!map.Contains(sub)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "subshape is not a member of the source shape");
    }
    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> unique;
    for (const auto& ancestor : map.FindFromKey(sub)) {
        if (!unique.Contains(ancestor)) {
            unique.Add(ancestor);
            output.push_back(ancestor);
        }
    }
    return CAD_OK;
}

cad_result collect_subshapes(
    const TopoDS_Shape& shape,
    cad_shape_kind kind,
    std::vector<TopoDS_Shape>& out_subshapes) {
    TopAbs_ShapeEnum occt_kind = TopAbs_SHAPE;
    if (!shape_kind_to_occt(kind, occt_kind)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape kind is invalid");
    }

    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> subshape_map;
    TopExp::MapShapes(shape, occt_kind, subshape_map);
    out_subshapes.reserve(static_cast<std::size_t>(subshape_map.Extent()));
    for (int index = 1; index <= subshape_map.Extent(); ++index) {
        out_subshapes.push_back(subshape_map(index));
    }
    return CAD_OK;
}

template <typename Measure>
cad_result measure_shape(
    cad_shape handle,
    double* output,
    Measure measure) {
    if (output == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "output must not be null");
    }
    *output = 0.0;

    TopoDS_Shape source;
    const auto copy_result = copy_shape(handle, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        GProp_GProps properties;
        measure(source, properties);
        const auto value = properties.Mass();
        if (!std::isfinite(value)) {
            return fail(CAD_ERROR_OPERATION_FAILED, "OCCT measurement is not finite");
        }
        *output = value;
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

template <typename FaceInfoT>
void populate_face_geom(FaceInfoT& info) {
    BRepAdaptor_Surface surf(info.face, false);
    info.surface_type = surf.GetType();
    if (info.surface_type == GeomAbs_Plane) {
        const gp_Pln pln = surf.Plane();
        info.plane_origin = pln.Location();
        info.plane_normal = pln.Axis().Direction();
    } else if (info.surface_type == GeomAbs_Cylinder) {
        const gp_Cylinder cyl = surf.Cylinder();
        info.is_cylinder = true;
        info.cyl_origin = cyl.Location();
        info.cyl_axis = cyl.Axis().Direction();
        info.cyl_radius = cyl.Radius();
    } else if (info.surface_type == GeomAbs_BSplineSurface) {
        Handle(Geom_BSplineSurface) bs = surf.BSpline();
        if (!bs.IsNull() && bs->UDegree() == 1 && bs->VDegree() == 1 &&
            bs->NbUPoles() == 2 && bs->NbVPoles() == 2 &&
            !bs->IsURational() && !bs->IsVRational()) {
            int wire_count = 0;
            for (TopExp_Explorer wexp(info.face, TopAbs_WIRE); wexp.More(); wexp.Next()) {
                wire_count++;
            }
            if (wire_count == 1) {
                NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> emap;
                TopExp::MapShapes(info.face, TopAbs_EDGE, emap);
                bool all_lines = (emap.Extent() == 4);
                for (int e = 1; e <= emap.Extent() && all_lines; ++e) {
                    BRepAdaptor_Curve crv(TopoDS::Edge(emap(e)));
                    if (crv.GetType() != GeomAbs_Line) all_lines = false;
                }
                if (all_lines) {
                    const double u0 = surf.FirstUParameter();
                    const double u1 = surf.LastUParameter();
                    const double v0 = surf.FirstVParameter();
                    const double v1 = surf.LastVParameter();
                    const gp_Pnt q00 = surf.Value(u0, v0);
                    const gp_Pnt q10 = surf.Value(u1, v0);
                    const gp_Pnt q01 = surf.Value(u0, v1);
                    const gp_Pnt q11 = surf.Value(u1, v1);
                    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> vmap;
                    TopExp::MapShapes(info.face, TopAbs_VERTEX, vmap);
                    if (vmap.Extent() == 4) {
                        const gp_Pnt corners[4] = {q00, q10, q01, q11};
                        bool matched[4] = {false, false, false, false};
                        const double match_tol = std::max(info.tolerance * 2.0, 1e-5);
                        bool all_match = true;
                        for (int v = 1; v <= 4; ++v) {
                            const gp_Pnt vp = BRep_Tool::Pnt(TopoDS::Vertex(vmap(v)));
                            bool found = false;
                            for (int c = 0; c < 4; ++c) {
                                if (!matched[c] && vp.Distance(corners[c]) <= match_tol) {
                                    matched[c] = true;
                                    found = true;
                                    break;
                                }
                            }
                            if (!found) { all_match = false; break; }
                        }
                        if (all_match) {
                            info.is_bilinear = true;
                            info.q00 = q00;
                            info.q10 = q10;
                            info.q01 = q01;
                            info.q11 = q11;
                            const gp_Vec e1(q00, q10);
                            const gp_Vec e2(q00, q01);
                            const gp_Vec n = e1.Crossed(e2);
                            const double nlen = n.Magnitude();
                            if (nlen > 1e-12) {
                                const gp_Dir nd(n);
                                const double planarity = std::abs(gp_Vec(q00, q11).Dot(gp_Vec(nd)));
                                if (planarity <= 1e-9) {
                                    info.is_planar_quad = true;
                                    info.plane_origin = q00;
                                    info.plane_normal = nd;
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

inline bool ray_hits_box(const gp_Pnt& o, const gp_Dir& d,
                         double xmin, double ymin, double zmin,
                         double xmax, double ymax, double zmax, double pad) {
    double tmin = -pad;
    double tmax = std::numeric_limits<double>::infinity();
    const double ox[3] = {o.X(), o.Y(), o.Z()};
    const double dx[3] = {d.X(), d.Y(), d.Z()};
    const double bmin[3] = {xmin - pad, ymin - pad, zmin - pad};
    const double bmax[3] = {xmax + pad, ymax + pad, zmax + pad};
    for (int i = 0; i < 3; ++i) {
        if (std::abs(dx[i]) < 1e-12) {
            if (ox[i] < bmin[i] || ox[i] > bmax[i]) return false;
        } else {
            const double inv = 1.0 / dx[i];
            double t1 = (bmin[i] - ox[i]) * inv;
            double t2 = (bmax[i] - ox[i]) * inv;
            if (t1 > t2) std::swap(t1, t2);
            if (t1 > tmin) tmin = t1;
            if (t2 < tmax) tmax = t2;
            if (tmin > tmax) return false;
        }
    }
    return tmax >= -pad;
}

} // namespace

void ensure_tol_bounds(const TopoDS_Shape& shape, ShapeSpatialCache& cache) {
    std::lock_guard lock(cache.mutex);
    if (cache.tol_bounds_ready) return;
    Bnd_Box bounds;
    BRepBndLib::AddOptimal(shape, bounds, false, true);
    cache.tol_bounds_void = bounds.IsVoid();
    if (!cache.tol_bounds_void) {
        bounds.Get(cache.tol_min[0], cache.tol_min[1], cache.tol_min[2],
                   cache.tol_max[0], cache.tol_max[1], cache.tol_max[2]);
    }
    cache.tol_bounds_ready = true;
}

void ensure_exact_bounds(const TopoDS_Shape& shape, ShapeSpatialCache& cache) {
    std::lock_guard lock(cache.mutex);
    if (cache.exact_bounds_ready) return;
    Bnd_Box bounds;
    BRepBndLib::AddOptimal(shape, bounds, false, false);
    cache.exact_bounds_void = bounds.IsVoid();
    if (!cache.exact_bounds_void) {
        bounds.Get(cache.exact_min[0], cache.exact_min[1], cache.exact_min[2],
                   cache.exact_max[0], cache.exact_max[1], cache.exact_max[2]);
    }
    cache.exact_bounds_ready = true;
}

void ensure_faces(const TopoDS_Shape& shape, ShapeSpatialCache& cache) {
    std::lock_guard lock(cache.mutex);
    if (cache.faces_ready) return;
    cache.has_free_geometry =
        TopExp_Explorer(shape, TopAbs_EDGE, TopAbs_FACE).More() ||
        TopExp_Explorer(shape, TopAbs_VERTEX, TopAbs_FACE).More();
    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> fmap;
    TopExp::MapShapes(shape, TopAbs_FACE, fmap);
    cache.faces.reserve(static_cast<std::size_t>(fmap.Extent()));
    for (int i = 1; i <= fmap.Extent(); ++i) {
        FaceBoxInfo info;
        info.face = TopoDS::Face(fmap(i));
        info.tolerance = BRep_Tool::Tolerance(info.face);
        Bnd_Box fbox;
        BRepBndLib::AddOptimal(info.face, fbox, false, true);
        if (!fbox.IsVoid()) {
            fbox.Get(info.xmin, info.ymin, info.zmin, info.xmax, info.ymax, info.zmax);
        }
        populate_face_geom(info);
        cache.faces.push_back(std::move(info));
    }
    cache.faces_ready = true;
}

void ensure_solids(const TopoDS_Shape& shape, ShapeSpatialCache& cache) {
    std::lock_guard lock(cache.mutex);
    if (cache.solids_ready) return;
    {
        TopExp_Explorer vexp(shape, TopAbs_VERTEX);
        if (vexp.More()) {
            cache.has_any_vertex = true;
            cache.first_vertex = BRep_Tool::Pnt(TopoDS::Vertex(vexp.Current()));
        }
    }
    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> smap;
    TopExp::MapShapes(shape, TopAbs_SOLID, smap);
    cache.pure_solids =
        smap.Extent() > 0 &&
        !TopExp_Explorer(shape, TopAbs_FACE, TopAbs_SOLID).More() &&
        !TopExp_Explorer(shape, TopAbs_EDGE, TopAbs_SOLID).More() &&
        !TopExp_Explorer(shape, TopAbs_VERTEX, TopAbs_SOLID).More();
    cache.solids.reserve(static_cast<std::size_t>(smap.Extent()));
    for (int i = 1; i <= smap.Extent(); ++i) {
        SolidBoxInfo info;
        info.solid = TopoDS::Solid(smap(i));
        Bnd_Box sbox;
        BRepBndLib::AddOptimal(info.solid, sbox, false, true);
        if (!sbox.IsVoid()) {
            sbox.Get(info.xmin, info.ymin, info.zmin, info.xmax, info.ymax, info.zmax);
        }
        for (TopExp_Explorer sexp(info.solid, TopAbs_SHELL); sexp.More(); sexp.Next()) {
            info.shell_count++;
            TopExp_Explorer vexp(sexp.Current(), TopAbs_VERTEX);
            if (vexp.More()) {
                info.shell_vertices.push_back(BRep_Tool::Pnt(TopoDS::Vertex(vexp.Current())));
            } else {
                info.all_shells_have_vertex = false;
            }
        }
        if (info.shell_count == 0) info.all_shells_have_vertex = false;
        cache.solids.push_back(std::move(info));
    }
    cache.solids_ready = true;
}

void ensure_solid_faces_locked(SolidBoxInfo& s) {
    if (s.solid_faces_ready) return;
    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> fmap;
    TopExp::MapShapes(s.solid, TopAbs_FACE, fmap);
    s.solid_faces.reserve(static_cast<std::size_t>(fmap.Extent()));
    for (int i = 1; i <= fmap.Extent(); ++i) {
        SolidFaceInter fi;
        fi.face = TopoDS::Face(fmap(i));
        fi.tolerance = BRep_Tool::Tolerance(fi.face);
        Bnd_Box fbox;
        BRepBndLib::AddOptimal(fi.face, fbox, false, true);
        if (!fbox.IsVoid()) {
            fbox.Get(fi.xmin, fi.ymin, fi.zmin, fi.xmax, fi.ymax, fi.zmax);
        }
        populate_face_geom(fi);
        s.solid_faces.push_back(std::move(fi));
    }
    s.solid_faces_ready = true;
}

// Analytical exact ray/line vs untrimmed bilinear patch (Ramsey et al., 2004).
// Returns:
//   >= 0 : exact count of clean transverse hits with t in [t_min, t_max] (and if t in [t_near_lo, t_near_hi] -> -1)
//   -1   : ambiguous (near boundary, grazing, degenerate, or near t_min/t_max) -> fall back to OCCT
int ray_bilinear_hits(
    const SolidFaceInter& fi,
    const gp_Pnt& o, const gp_Dir& dir,
    double t_min, double t_max, double t_margin,
    double min_cos_angle) {
    const double dx = dir.X(), dy = dir.Y(), dz = dir.Z();
    // Construct two unit vectors N1, N2 orthogonal to dir.
    double ax = 0.0, ay = 0.0, az = 0.0;
    if (std::abs(dx) <= std::abs(dy) && std::abs(dx) <= std::abs(dz)) ax = 1.0;
    else if (std::abs(dy) <= std::abs(dz)) ay = 1.0;
    else az = 1.0;
    double n1x = dy * az - dz * ay;
    double n1y = dz * ax - dx * az;
    double n1z = dx * ay - dy * ax;
    const double n1len = std::sqrt(n1x * n1x + n1y * n1y + n1z * n1z);
    if (n1len < 1e-12) return -1;
    n1x /= n1len; n1y /= n1len; n1z /= n1len;
    const double n2x = dy * n1z - dz * n1y;
    const double n2y = dz * n1x - dx * n1z;
    const double n2z = dx * n1y - dy * n1x;

    // S(u,v) - o = a*u*v + b*u + c*v + d
    const double axv = fi.q11.X() - fi.q10.X() - fi.q01.X() + fi.q00.X();
    const double ayv = fi.q11.Y() - fi.q10.Y() - fi.q01.Y() + fi.q00.Y();
    const double azv = fi.q11.Z() - fi.q10.Z() - fi.q01.Z() + fi.q00.Z();
    const double bxv = fi.q10.X() - fi.q00.X();
    const double byv = fi.q10.Y() - fi.q00.Y();
    const double bzv = fi.q10.Z() - fi.q00.Z();
    const double cxv = fi.q01.X() - fi.q00.X();
    const double cyv = fi.q01.Y() - fi.q00.Y();
    const double czv = fi.q01.Z() - fi.q00.Z();
    const double dxv = fi.q00.X() - o.X();
    const double dyv = fi.q00.Y() - o.Y();
    const double dzv = fi.q00.Z() - o.Z();

    const double A1 = axv * n1x + ayv * n1y + azv * n1z;
    const double B1 = bxv * n1x + byv * n1y + bzv * n1z;
    const double C1 = cxv * n1x + cyv * n1y + czv * n1z;
    const double D1 = dxv * n1x + dyv * n1y + dzv * n1z;
    const double A2 = axv * n2x + ayv * n2y + azv * n2z;
    const double B2 = bxv * n2x + byv * n2y + bzv * n2z;
    const double C2 = cxv * n2x + cyv * n2y + czv * n2z;
    const double D2 = dxv * n2x + dyv * n2y + dzv * n2z;

    const double qa = A1 * C2 - A2 * C1;
    const double qb = A1 * D2 - A2 * D1 + B1 * C2 - B2 * C1;
    const double qc = B1 * D2 - B2 * D1;
    const double scale = std::abs(qa) + std::abs(qb) + std::abs(qc);
    if (scale < 1e-11) return -1;

    double vs[2];
    int nv = 0;
    if (std::abs(qa) <= 1e-11 * scale) {
        if (std::abs(qb) <= 1e-11 * scale) return -1;
        vs[nv++] = -qc / qb;
    } else {
        const double disc = qb * qb - 4.0 * qa * qc;
        const double disc_scale = qb * qb + 4.0 * std::abs(qa * qc) + 1e-12;
        if (disc < -1e-10 * disc_scale) {
            return 0;
        }
        if (disc <= 1e-10 * disc_scale) {
            return -1;
        }
        const double sdisc = std::sqrt(disc);
        const double q = -0.5 * (qb + (qb >= 0.0 ? sdisc : -sdisc));
        if (std::abs(q) > 1e-14) {
            vs[nv++] = q / qa;
            vs[nv++] = qc / q;
        } else {
            vs[nv++] = (-qb + sdisc) / (2.0 * qa);
            vs[nv++] = (-qb - sdisc) / (2.0 * qa);
        }
    }

    constexpr double uv_outer = 1e-3;
    constexpr double uv_inner = 1e-4;
    int hits = 0;
    for (int i = 0; i < nv; ++i) {
        const double v = vs[i];
        if (v < -uv_outer || v > 1.0 + uv_outer) continue;
        const double den1 = A1 * v + B1;
        const double den2 = A2 * v + B2;
        double u = 0.0;
        if (std::abs(den1) >= std::abs(den2)) {
            if (std::abs(den1) < 1e-10) return -1;
            u = -(C1 * v + D1) / den1;
        } else {
            if (std::abs(den2) < 1e-10) return -1;
            u = -(C2 * v + D2) / den2;
        }
        if (u < -uv_outer || u > 1.0 + uv_outer) continue;
        // Compute 3D point and ray parameter t.
        const double px = axv * u * v + bxv * u + cxv * v + dxv;
        const double py = ayv * u * v + byv * u + cyv * v + dyv;
        const double pz = azv * u * v + bzv * u + czv * v + dzv;
        const double t = px * dx + py * dy + pz * dz;
        if (t < t_min - t_margin || t > t_max + t_margin) continue;
        // Root lies near or inside [t_min, t_max] and near or inside [0, 1]^2.
        if (u <= uv_inner || u >= 1.0 - uv_inner || v <= uv_inner || v >= 1.0 - uv_inner) return -1;
        if (t <= t_min + t_margin || t >= t_max - t_margin) return -1;
        // Check transverse crossing angle.
        const double dux = axv * v + bxv, duy = ayv * v + byv, duz = azv * v + bzv;
        const double dvx = axv * u + cxv, dvy = ayv * u + cyv, dvz = azv * u + czv;
        const double nx = duy * dvz - duz * dvy;
        const double ny = duz * dvx - dux * dvz;
        const double nz = dux * dvy - duy * dvx;
        const double nlen = std::sqrt(nx * nx + ny * ny + nz * nz);
        if (nlen < 1e-12) return -1;
        const double cos_ang = std::abs(nx * dx + ny * dy + nz * dz) / nlen;
        if (cos_ang < min_cos_angle) return -1;
        hits++;
    }
    return hits;
}

// Fast exact AABB-pruned ray-parity point-in-solid test for solids with many faces.
// Uses non-axis-aligned ray directions to avoid symmetry-plane and seam-edge hits.
// Returns TopAbs_IN / TopAbs_OUT when provably exact, or TopAbs_UNKNOWN to fall back.
TopAbs_State ray_parity_point_in_solid_locked(SolidBoxInfo& s, const gp_Pnt& pt, double tol) {
    ensure_solid_faces_locked(s);
    const double pad = tol + 1e-4;
    static const gp_Dir dirs[2] = {
        gp_Dir(0.7314281, 0.5219317, 0.4388103),
        gp_Dir(-0.4123913, 0.7812347, 0.4685129)
    };
    for (int r = 0; r < 2; ++r) {
        const gp_Dir& dir = dirs[r];
        const gp_Lin ray(pt, dir);
        bool ambiguous = false;
        int crossings = 0;
        for (auto& fi : s.solid_faces) {
            if (!ray_hits_box(pt, dir, fi.xmin, fi.ymin, fi.zmin, fi.xmax, fi.ymax, fi.zmax, pad)) {
                continue;
            }
            if (fi.surface_type == GeomAbs_Plane || fi.is_planar_quad) {
                const double nd = dir.X() * fi.plane_normal.X() +
                                  dir.Y() * fi.plane_normal.Y() +
                                  dir.Z() * fi.plane_normal.Z();
                const double sd = (pt.X() - fi.plane_origin.X()) * fi.plane_normal.X() +
                                  (pt.Y() - fi.plane_origin.Y()) * fi.plane_normal.Y() +
                                  (pt.Z() - fi.plane_origin.Z()) * fi.plane_normal.Z();
                if (std::abs(nd) < 1e-6) {
                    if (std::abs(sd) <= pad) { ambiguous = true; break; }
                    continue;
                }
                const double w = -sd / nd;
                if (w < -pad) continue;
                const gp_Pnt hit(pt.X() + w * dir.X(), pt.Y() + w * dir.Y(), pt.Z() + w * dir.Z());
                if (!point_in_box(hit, fi.xmin, fi.ymin, fi.zmin, fi.xmax, fi.ymax, fi.zmax, pad)) {
                    continue;
                }
            }
            if (fi.is_bilinear) {
                const int bhits = ray_bilinear_hits(fi, pt, dir, 0.0, 1e18, tol * 2.0, 1e-3);
                if (bhits >= 0) {
                    crossings += bhits;
                    continue;
                }
                ambiguous = true;
                break;
            }
            if (!fi.intersector) {
                fi.intersector = std::make_unique<IntCurvesFace_Intersector>(fi.face, std::max(fi.tolerance, 1e-7));
            }
            fi.intersector->Perform(ray, -pad, std::numeric_limits<double>::max());
            if (!fi.intersector->IsDone()) { ambiguous = true; break; }
            const int np = fi.intersector->NbPnt();
            for (int k = 1; k <= np; ++k) {
                const double w = fi.intersector->WParameter(k);
                if (w <= tol * 2.0) { ambiguous = true; break; }
                if (fi.intersector->State(k) != TopAbs_IN) { ambiguous = true; break; }
                const auto tr = fi.intersector->Transition(k);
                if (tr != IntCurveSurface_In && tr != IntCurveSurface_Out) { ambiguous = true; break; }
                crossings++;
            }
            if (ambiguous) break;
        }
        if (!ambiguous) {
            return (crossings & 1) ? TopAbs_IN : TopAbs_OUT;
        }
    }
    return TopAbs_UNKNOWN;
}

TopAbs_State classify_point_in_solids(const TopoDS_Shape& shape, ShapeSpatialCache& cache, const gp_Pnt& pt, double tol) {
    ensure_solids(shape, cache);
    std::lock_guard lock(cache.mutex);
    TopAbs_State result = TopAbs_OUT;
    const double pad = tol + 1e-4;
    for (auto& s : cache.solids) {
        if (!point_in_box(pt, s.xmin, s.ymin, s.zmin, s.xmax, s.ymax, s.zmax, pad)) continue;
        TopAbs_State st = ray_parity_point_in_solid_locked(s, pt, tol);
        if (st == TopAbs_UNKNOWN) {
            if (!s.classifier) {
                s.classifier = std::make_unique<BRepClass3d_SolidClassifier>(s.solid);
            }
            s.classifier->Perform(pt, tol);
            st = s.classifier->State();
        }
        if (st == TopAbs_IN) return TopAbs_IN;
        if (st == TopAbs_ON) result = TopAbs_ON;
    }
    return result;
}

} // namespace cadkit_internal

extern "C" CADKIT_API cad_result cad_shape_bounds(
    cad_shape shape,
    cad_bounds* out_bounds) {
    clear_error();
    if (out_bounds == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_bounds must not be null");
    }

    TopoDS_Shape source;
    std::shared_ptr<ShapeSpatialCache> cache;
    const auto copy_result = copy_shape_spatial(shape, source, cache);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        std::lock_guard lock(cache->mutex);
        if (!cache->optimal_bounds_ready) {
            Bnd_Box bounds;
            BRepBndLib::AddOptimal(source, bounds, true, false);
            cache->optimal_bounds_void = bounds.IsVoid();
            if (!cache->optimal_bounds_void) {
                bounds.Get(cache->opt_min[0], cache->opt_min[1], cache->opt_min[2],
                           cache->opt_max[0], cache->opt_max[1], cache->opt_max[2]);
            }
            cache->optimal_bounds_ready = true;
        }
        if (cache->optimal_bounds_void) {
            return fail(CAD_ERROR_OPERATION_FAILED, "shape has no bounds");
        }
        out_bounds->min = {cache->opt_min[0], cache->opt_min[1], cache->opt_min[2]};
        out_bounds->max = {cache->opt_max[0], cache->opt_max[1], cache->opt_max[2]};
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_shape_area(
    cad_shape shape,
    double* out_area) {
    clear_error();
    return measure_shape(shape, out_area, [](const TopoDS_Shape& source, GProp_GProps& properties) {
        BRepGProp::SurfaceProperties(source, properties);
    });
}

extern "C" CADKIT_API cad_result cad_shape_volume(
    cad_shape shape,
    double* out_volume) {
    clear_error();
    return measure_shape(shape, out_volume, [](const TopoDS_Shape& source, GProp_GProps& properties) {
        BRepGProp::VolumeProperties(source, properties);
    });
}

extern "C" CADKIT_API cad_result cad_shape_volume_with_tolerance(
    cad_shape shape, double relative_tolerance, double* out_volume) {
    clear_error();
    if (!std::isfinite(relative_tolerance) || relative_tolerance < 1e-12 || relative_tolerance > 1e-3)
        return fail(CAD_ERROR_INVALID_ARGUMENT, "adaptive volume tolerance must be between 1e-12 and 1e-3");
    return measure_shape(shape, out_volume, [relative_tolerance](const TopoDS_Shape& source, GProp_GProps& properties) {
        BRepGProp::VolumeProperties(source, properties, relative_tolerance);
    });
}

extern "C" CADKIT_API cad_result cad_shape_mass_properties(
    cad_shape shape,
    cad_mass_properties* out_properties) {
    clear_error();
    if (out_properties == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_properties must not be null");
    }
    *out_properties = {};

    TopoDS_Shape source;
    const auto copy_result = copy_shape(shape, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        GProp_GProps volume_properties;
        GProp_GProps surface_properties;
        BRepGProp::VolumeProperties(source, volume_properties);
        BRepGProp::SurfaceProperties(source, surface_properties);
        const auto volume = volume_properties.Mass();
        const auto area = surface_properties.Mass();
        const auto center = volume_properties.CentreOfMass();
        if (!std::isfinite(volume) || !std::isfinite(area) ||
            !std::isfinite(center.X()) || !std::isfinite(center.Y()) || !std::isfinite(center.Z())) {
            return fail(CAD_ERROR_OPERATION_FAILED, "mass properties are not finite");
        }
        if (volume <= 0.0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "mass properties require a shape with positive volume");
        }
        out_properties->volume = volume;
        out_properties->surface_area = area;
        out_properties->center_of_mass = {center.X(), center.Y(), center.Z()};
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

extern "C" CADKIT_API cad_result cad_shape_physical_properties(
    cad_shape shape,
    cad_physical_properties* out_properties) {
    clear_error();
    if (out_properties == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_properties must not be null");
    }
    *out_properties = {};

    TopoDS_Shape source;
    const auto copy_result = copy_shape(shape, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        GProp_GProps volume_properties;
        GProp_GProps surface_properties;
        BRepGProp::VolumeProperties(source, volume_properties);
        BRepGProp::SurfaceProperties(source, surface_properties);
        const auto volume = volume_properties.Mass();
        const auto area = surface_properties.Mass();
        const auto center = volume_properties.CentreOfMass();
        const auto matrix = volume_properties.MatrixOfInertia();
        if (!std::isfinite(volume) || !std::isfinite(area) ||
            !std::isfinite(center.X()) || !std::isfinite(center.Y()) || !std::isfinite(center.Z())) {
            return fail(CAD_ERROR_OPERATION_FAILED, "physical properties are not finite");
        }
        if (volume <= 0.0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "physical properties require a shape with positive volume");
        }
        for (int row = 1; row <= 3; ++row) {
            for (int column = 1; column <= 3; ++column) {
                if (!std::isfinite(matrix.Value(row, column))) {
                    return fail(CAD_ERROR_OPERATION_FAILED, "inertia tensor is not finite");
                }
            }
        }
        out_properties->volume = volume;
        out_properties->surface_area = area;
        out_properties->center_of_mass = {center.X(), center.Y(), center.Z()};
        out_properties->inertia = {matrix.Value(1, 1), matrix.Value(1, 2), matrix.Value(1, 3),
            matrix.Value(2, 2), matrix.Value(2, 3), matrix.Value(3, 3)};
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

extern "C" CADKIT_API cad_result cad_shape_kind_get(
    cad_shape shape,
    cad_shape_kind* out_kind) {
    clear_error();
    if (out_kind == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_kind must not be null");
    }
    *out_kind = CAD_SHAPE_UNKNOWN;

    TopoDS_Shape source;
    const auto copy_result = copy_shape(shape, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    *out_kind = shape_kind_from_occt(source.ShapeType());
    return CAD_OK;
}

extern "C" CADKIT_API cad_result cad_shape_subshape_count(
    cad_shape shape,
    cad_shape_kind kind,
    std::uint32_t* out_count) {
    clear_error();
    if (out_count == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_count must not be null");
    }
    *out_count = 0;

    TopAbs_ShapeEnum occt_kind = TopAbs_SHAPE;
    if (!shape_kind_to_occt(kind, occt_kind)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "unsupported shape kind");
    }
    const int kidx = static_cast<int>(occt_kind);

    TopoDS_Shape source;
    std::shared_ptr<ShapeSpatialCache> cache;
    const auto copy_result = copy_shape_spatial(shape, source, cache);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        std::size_t count = 0;
        if (kidx >= 0 && kidx < 9) {
            std::lock_guard lock(cache->mutex);
            if (!cache->subshapes_ready[kidx]) {
                const auto collect_result = collect_subshapes(source, kind, cache->subshapes[kidx]);
                if (collect_result != CAD_OK) return collect_result;
                cache->subshapes_ready[kidx] = true;
            }
            count = cache->subshapes[kidx].size();
        } else {
            std::vector<TopoDS_Shape> subshapes;
            const auto collect_result = collect_subshapes(source, kind, subshapes);
            if (collect_result != CAD_OK) return collect_result;
            count = subshapes.size();
        }
        if (count > std::numeric_limits<std::uint32_t>::max()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "subshape count exceeds 32-bit range");
        }
        *out_count = static_cast<std::uint32_t>(count);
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

extern "C" CADKIT_API cad_result cad_shape_subshape_at(
    cad_shape shape,
    cad_shape_kind kind,
    std::uint32_t index,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    TopAbs_ShapeEnum occt_kind = TopAbs_SHAPE;
    if (!shape_kind_to_occt(kind, occt_kind)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "unsupported shape kind");
    }
    const int kidx = static_cast<int>(occt_kind);
    const bool unnamed = all_unnamed({shape});

    TopoDS_Shape source_shape;
    std::shared_ptr<ShapeSpatialCache> cache;
    const auto spatial_res = copy_shape_spatial(shape, source_shape, cache);
    if (spatial_res != CAD_OK) {
        return spatial_res;
    }

    try {
        TopoDS_Shape sub;
        if (kidx >= 0 && kidx < 9) {
            std::lock_guard lock(cache->mutex);
            if (!cache->subshapes_ready[kidx]) {
                const auto collect_result = collect_subshapes(source_shape, kind, cache->subshapes[kidx]);
                if (collect_result != CAD_OK) return collect_result;
                cache->subshapes_ready[kidx] = true;
            }
            if (index >= cache->subshapes[kidx].size()) {
                return fail(CAD_ERROR_INVALID_ARGUMENT, "subshape index is out of range");
            }
            sub = cache->subshapes[kidx][index];
        } else {
            std::vector<TopoDS_Shape> subshapes;
            const auto collect_result = collect_subshapes(source_shape, kind, subshapes);
            if (collect_result != CAD_OK) return collect_result;
            if (index >= subshapes.size()) {
                return fail(CAD_ERROR_INVALID_ARGUMENT, "subshape index is out of range");
            }
            sub = subshapes[index];
        }
        if (unnamed) {
            return insert_shape(std::move(sub), out_shape, naming::unnamed_marker());
        }
        naming::NamedShape source;
        const auto copy_result = copy_named_shape(shape, source);
        if (copy_result != CAD_OK) {
            return copy_result;
        }
        auto names = naming::restrict_to(source.shape, *source.names, sub);
        return insert_shape(std::move(sub), out_shape, std::move(names));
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

extern "C" CADKIT_API cad_result cad_shape_subshapes(
    cad_shape shape,
    cad_shape_kind kind,
    cad_shape* output,
    std::uint32_t capacity) {
    clear_error();

    const bool unnamed = all_unnamed({shape});
    naming::NamedShape source;
    const auto copy_result = copy_named_shape(shape, source, !unnamed);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        std::vector<TopoDS_Shape> subshapes;
        const auto collect_result = collect_subshapes(source.shape, kind, subshapes);
        if (collect_result != CAD_OK) {
            return collect_result;
        }
        if (subshapes.size() > std::numeric_limits<std::uint32_t>::max()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "subshape count exceeds 32-bit range");
        }
        if (capacity < subshapes.size()) {
            return fail(CAD_ERROR_BUFFER_TOO_SMALL, "subshape output buffer is too small");
        }
        if (!subshapes.empty() && output == nullptr) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, "subshape output buffer must not be null");
        }

        std::uint32_t inserted = 0;
        for (const auto& subshape : subshapes) {
            const auto insert_result = unnamed
                ? insert_shape(subshape, &output[inserted], naming::unnamed_marker())
                : insert_shape(subshape, &output[inserted],
                    naming::restrict_to(source.shape, *source.names, subshape));
            if (insert_result != CAD_OK) {
                std::lock_guard lock(g_shapes_mutex);
                while (inserted > 0) {
                    --inserted;
                    release_shape_locked(output[inserted]);
                }
                return insert_result;
            }
            ++inserted;
        }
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

extern "C" CADKIT_API cad_result cad_shape_ancestor_count(cad_shape shape, cad_shape sub,
    cad_shape_kind kind, std::uint32_t* out_count) {
    clear_error();
    if (out_count == nullptr) return fail(CAD_ERROR_INVALID_ARGUMENT, "out_count must not be null");
    *out_count = 0;
    naming::NamedShape source;
    auto result = copy_named_shape(shape, source);
    if (result != CAD_OK) return result;
    TopoDS_Shape member;
    result = copy_shape(sub, member);
    if (result != CAD_OK) return result;
    try {
        std::vector<TopoDS_Shape> ancestors;
        result = collect_ancestors(source.shape, member, kind, ancestors);
        if (result != CAD_OK) return result;
        if (ancestors.size() > std::numeric_limits<std::uint32_t>::max())
            return fail(CAD_ERROR_OPERATION_FAILED, "ancestor count exceeds 32-bit range");
        for (std::size_t index = 0; index < ancestors.size(); ++index) ++*out_count;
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

extern "C" CADKIT_API cad_result cad_shape_ancestor_at(cad_shape shape, cad_shape sub,
    cad_shape_kind kind, std::uint32_t index, cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    *out_shape = 0;
    naming::NamedShape source;
    auto result = copy_named_shape(shape, source);
    if (result != CAD_OK) return result;
    TopoDS_Shape member;
    result = copy_shape(sub, member);
    if (result != CAD_OK) return result;
    try {
        std::vector<TopoDS_Shape> ancestors;
        result = collect_ancestors(source.shape, member, kind, ancestors);
        if (result != CAD_OK) return result;
        if (index >= ancestors.size()) return fail(CAD_ERROR_INVALID_ARGUMENT, "ancestor index is out of range");
        return insert_shape(ancestors[index], out_shape,
            naming::restrict_to(source.shape, *source.names, ancestors[index]));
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

extern "C" CADKIT_API cad_result cad_shape_ancestors(cad_shape shape, cad_shape sub,
    cad_shape_kind kind, cad_shape* output, std::uint32_t capacity) {
    clear_error();
    naming::NamedShape source;
    auto result = copy_named_shape(shape, source);
    if (result != CAD_OK) return result;
    TopoDS_Shape member;
    result = copy_shape(sub, member);
    if (result != CAD_OK) return result;
    try {
        std::vector<TopoDS_Shape> ancestors;
        result = collect_ancestors(source.shape, member, kind, ancestors);
        if (result != CAD_OK) return result;
        if (capacity < ancestors.size()) return fail(CAD_ERROR_BUFFER_TOO_SMALL, "ancestor output buffer is too small");
        if (!ancestors.empty() && output == nullptr) return fail(CAD_ERROR_INVALID_ARGUMENT, "ancestor output buffer must not be null");
        std::vector<cad_shape> inserted;
        inserted.reserve(ancestors.size());
        try {
            std::uint32_t index = 0;
            for (const auto& ancestor : ancestors) {
                cad_shape handle = 0;
                result = insert_shape(ancestor, &handle, naming::restrict_to(source.shape, *source.names, ancestor));
                if (result != CAD_OK) break;
                inserted.push_back(handle);
                output[index++] = handle;
            }
        } catch (...) {
            std::lock_guard lock(g_shapes_mutex);
            for (const auto handle : inserted) release_shape_locked(handle);
            throw;
        }
        if (result != CAD_OK) {
            std::lock_guard lock(g_shapes_mutex);
            for (const auto handle : inserted) release_shape_locked(handle);
        }
        return result;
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

extern "C" CADKIT_API cad_result cad_shape_is_same(
    cad_shape first,
    cad_shape second,
    std::uint8_t* out_same) {
    clear_error();
    if (out_same == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_same must not be null");
    }
    *out_same = 0;

    TopoDS_Shape first_shape;
    const auto first_result = copy_shape(first, first_shape);
    if (first_result != CAD_OK) {
        return first_result;
    }
    TopoDS_Shape second_shape;
    const auto second_result = copy_shape(second, second_shape);
    if (second_result != CAD_OK) {
        return second_result;
    }
    *out_same = first_shape.IsSame(second_shape) ? 1u : 0u;
    return CAD_OK;
}
