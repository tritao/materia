#include "cadkit.h"

#include <BOPAlgo_Builder.hxx>
#include <Geom2dAPI_InterCurveCurve.hxx>
#include <Geom2d_Line.hxx>
#include <gp_Dir2d.hxx>
#include <gp_Pnt2d.hxx>
#include <BRepAdaptor_Curve.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_MakePolygon.hxx>
#include <BRepGProp.hxx>
#include <BRepMesh_IncrementalMesh.hxx>
#include <BRepTools.hxx>
#include <BRep_Tool.hxx>
#include <GProp_GProps.hxx>
#include <NCollection_DataMap.hxx>
#include <NCollection_IndexedMap.hxx>
#include <Poly_Triangulation.hxx>
#include <Standard_Failure.hxx>
#include <TopExp.hxx>
#include <TopExp_Explorer.hxx>
#include <TopLoc_Location.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Edge.hxx>
#include <TopoDS_Face.hxx>
#include <TopoDS_Vertex.hxx>
#include <TopoDS_Wire.hxx>
#include <gp_Ax2.hxx>
#include <gp_Circ.hxx>
#include <gp_Pnt.hxx>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <exception>
#include <limits>
#include <string>
#include <vector>

#include "handle.hpp"
#include "sketch2d.hpp"
#include "sketch_edge.hpp"

// Regions of a sketch: the bounded areas its curves enclose. A large plane face is split by
// the sketch's edges with OCCT's General Fuse, which handles crossings, overlaps and tolerances; the faces that do not
// touch the large face's own boundary are the regions. Each region's boundary is reported as ordered pieces of the
// sketch's curves, so the caller can build wires without knowing anything about OCCT.

using namespace cadkit_sketch;

namespace {

using EdgeIndex = NCollection_DataMap<TopoDS_Shape, int, TopTools_ShapeMapHasher>;
using ShapeSet = NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher>;

cad_result fail(cad_result result, const std::string& message) {
    cadkit_handles::set_last_error(message);
    return result;
}

bool is_arc_kind(std::uint32_t kind) {
    return kind == CAD_SKETCH_ARC || kind == CAD_SKETCH_ELLIPSE_ARC;
}

struct Piece {
    cad_sketch_region_piece value;
    std::size_t source = 0; // index into the filtered curve list
    TopoDS_Vertex first;
    TopoDS_Vertex last;
};

// Transversal crossings of the ray from (x, y) at `angle` with the curve.
int ray_crossings(const Curve& curve, double x, double y, double dx, double dy) {
    int count = 0;
    if (curve.kind == CAD_SKETCH_LINE) {
        const double ex = curve.dx, ey = curve.dy;
        const double denominator = dx * ey - dy * ex;
        if (std::abs(denominator) < 1e-14)
            return 0;
        const double rx = curve.x0 - x, ry = curve.y0 - y;
        const double along = (rx * ey - ry * ex) / denominator;
        const double across = (rx * dy - ry * dx) / denominator;
        return along > 0 && across >= 0 && across < 1 ? 1 : 0;
    }
    if (is_spline(curve)) {
        // Where the ray meets the whole spline, ahead of its start; the intersector gives the points.
        occ::handle<Geom2d_Line> ray = new Geom2d_Line(gp_Pnt2d(x, y), gp_Dir2d(dx, dy));
        Geom2dAPI_InterCurveCurve meet(ray, curve.bspline, 1e-9);
        for (int i = 1; i <= meet.NbPoints(); ++i) {
            const gp_Pnt2d p = meet.Point(i);
            if ((p.X() - x) * dx + (p.Y() - y) * dy > 0)
                ++count;
        }
        return count;
    }
    if (is_ellipse(curve)) {
        // In the ellipse's own frame, scaled to a unit circle, the ray is still a ray: solve |p + s d|^2 = 1 there.
        const double c = std::cos(curve.psi), sn = std::sin(curve.psi);
        const double qx = x - curve.cx, qy = y - curve.cy;
        const double px = (qx * c + qy * sn) / curve.ea, py = (-qx * sn + qy * c) / curve.eb;
        const double ex = (dx * c + dy * sn) / curve.ea, ey = (-dx * sn + dy * c) / curve.eb;
        const double a = ex * ex + ey * ey, b = px * ex + py * ey, k = px * px + py * py - 1;
        const double discriminant = b * b - a * k;
        if (discriminant <= 0)
            return 0;
        const double root = std::sqrt(discriminant);
        for (const double s : {(-b - root) / a, (-b + root) / a}) {
            if (s <= 0)
                continue;
            if (arc_parameter(curve, angle_of(curve, x + dx * s, y + dy * s), 0.0))
                ++count;
        }
        return count;
    }
    // |p + s d - c|^2 = r^2 with |d| = 1.
    const double px = x - curve.cx, py = y - curve.cy;
    const double b = px * dx + py * dy, c = px * px + py * py - curve.radius * curve.radius;
    const double discriminant = b * b - c;
    if (discriminant <= 0)
        return 0;
    const double root = std::sqrt(discriminant);
    for (const double s : {-b - root, -b + root}) {
        if (s <= 0)
            continue;
        const double hx = x + dx * s, hy = y + dy * s;
        if (arc_parameter(curve, std::atan2(hy - curve.cy, hx - curve.cx), 0.0))
            ++count;
    }
    return count;
}

double signed_area(const std::vector<Piece>& pieces, std::size_t from, std::size_t to) {
    double area = 0;
    auto edge = [&](double ax, double ay, double bx, double by) { area += (ax * by - bx * ay) / 2; };
    for (std::size_t i = from; i < to; ++i) {
        const auto& p = pieces[i].value;
        edge(p.start_x, p.start_y, p.mid_x, p.mid_y);
        edge(p.mid_x, p.mid_y, p.end_x, p.end_y);
    }
    return area;
}

void reverse_loop(std::vector<Piece>& pieces, std::size_t from, std::size_t to) {
    std::reverse(pieces.begin() + static_cast<std::ptrdiff_t>(from), pieces.begin() + static_cast<std::ptrdiff_t>(to));
    for (std::size_t i = from; i < to; ++i) {
        std::swap(pieces[i].value.start_x, pieces[i].value.end_x);
        std::swap(pieces[i].value.start_y, pieces[i].value.end_y);
        std::swap(pieces[i].first, pieces[i].last);
    }
}

// The edges of a wire in walking order, without those inside the region (spurs) or outside it.
double distance_to(const Curve& curve, double x, double y) {
    return curve_distance(curve, x, y);
}

double turn_from(double from, double to, double direction) {
    double delta = std::fmod(direction * (to - from), kTwoPi);
    return delta < 0 ? delta + kTwoPi : delta;
}

// Pieces of one circle that meet at the circle's own start point and nowhere else are one arc: the start point
// of an edge is an accident of how it was built, and must not decide where a region's boundary is divided.
void merge_seams(std::vector<Piece>& pieces, std::size_t from, std::size_t& to, const std::vector<Curve>& curves, double tolerance) {
    bool changed = true;
    while (changed && to - from > 2) {
        changed = false;
        for (std::size_t i = from; i < to && !changed; ++i) {
            const std::size_t j = i + 1 < to ? i + 1 : from;
            Piece& a = pieces[i];
            Piece& b = pieces[j];
            if (a.source != b.source || !is_arc_kind(a.value.kind) || !is_arc_kind(b.value.kind))
                continue;
            const Curve& curve = curves[a.source];
            if (!curve.full)
                continue;
            const double jx = a.value.end_x, jy = a.value.end_y;
            const cad_vec2 seam = point_at(curve, 0);
            const double slack = std::max(tolerance * 100.0, 1e-9 * curve.radius);
            if (std::hypot(jx - seam.x, jy - seam.y) > slack)
                continue;
            bool other = false;
            for (std::size_t k = 0; k < curves.size() && !other; ++k)
                other = k != a.source && distance_to(curves[k], jx, jy) <= slack;
            if (other)
                continue;
            // The merged arc: from a's start to b's end, the way a travels, its middle half way round.
            const double start = angle_of(curve, a.value.start_x, a.value.start_y);
            const double middle = angle_of(curve, a.value.mid_x, a.value.mid_y);
            const double join = angle_of(curve, jx, jy);
            const double finish = angle_of(curve, b.value.end_x, b.value.end_y);
            const double direction = turn_from(start, middle, 1.0) <= kPi ? 1.0 : -1.0;
            const double sweep = turn_from(start, join, direction) + turn_from(join, finish, direction);
            const double half = start + direction * sweep / 2;
            Piece merged = a;
            merged.value.end_x = b.value.end_x;
            merged.value.end_y = b.value.end_y;
            const cad_vec2 middle_point = point_at_angle(curve, half);
            merged.value.mid_x = middle_point.x;
            merged.value.mid_y = middle_point.y;
            merged.last = b.last;
            const auto where = parameter_of(curve, merged.value.mid_x, merged.value.mid_y, std::max(tolerance * 1e3, 1e-9));
            merged.value.t = where ? *where : 0.0;
            pieces[i] = merged;
            pieces.erase(pieces.begin() + static_cast<std::ptrdiff_t>(j));
            --to;
            changed = true;
        }
    }
}

// Arcs of a whole circle are ordered along it by where they start going counterclockwise, which does not depend on which
// way a region's boundary happens to walk them; a start within rounding of the circle's own start counts as the start.
void order_by_ccw_start(std::vector<Piece>& pieces, std::size_t from, std::size_t to, const std::vector<Curve>& curves) {
    for (std::size_t i = from; i < to; ++i) {
        Piece& piece = pieces[i];
        const Curve& curve = curves[piece.source];
        if (!curve.full || !is_arc_kind(piece.value.kind))
            continue;
        const double a_start = angle_of(curve, piece.value.start_x, piece.value.start_y);
        const double a_mid = angle_of(curve, piece.value.mid_x, piece.value.mid_y);
        const double a_end = angle_of(curve, piece.value.end_x, piece.value.end_y);
        const bool walks_ccw = turn_from(a_start, a_mid, 1.0) < turn_from(a_start, a_end, 1.0);
        double t = normalized_angle(walks_ccw ? a_start : a_end) / kTwoPi;
        if (t > 1.0 - 1e-6)
            t = 0.0;
        piece.value.t = t;
    }
}

bool order_loop(const TopoDS_Wire& wire, const EdgeIndex& source, const std::vector<Curve>& curves, const std::vector<std::uint32_t>& original,
    double tolerance, std::uint32_t loop, std::vector<Piece>& out, std::string& error) {
    struct Raw {
        TopoDS_Edge edge;
        TopoDS_Vertex first, last;
        bool used = false;
    };
    std::vector<Raw> raw;
    for (TopExp_Explorer explorer(wire, TopAbs_EDGE); explorer.More(); explorer.Next()) {
        const TopoDS_Edge edge = TopoDS::Edge(explorer.Current());
        if (edge.Orientation() != TopAbs_FORWARD && edge.Orientation() != TopAbs_REVERSED)
            continue;
        Raw item;
        item.edge = edge;
        TopExp::Vertices(edge, item.first, item.last, Standard_True);
        raw.push_back(item);
    }
    // An edge walked in both directions is a spur reaching into the region: not part of its boundary.
    std::vector<bool> keep(raw.size(), true);
    for (std::size_t i = 0; i < raw.size(); ++i)
        for (std::size_t j = i + 1; j < raw.size(); ++j)
            if (raw[i].edge.IsSame(raw[j].edge))
                keep[i] = keep[j] = false;
    std::vector<Raw> edges;
    for (std::size_t i = 0; i < raw.size(); ++i)
        if (keep[i])
            edges.push_back(raw[i]);
    if (edges.empty())
        return true;
    std::size_t placed = 0;
    TopoDS_Vertex cursor = edges[0].first;
    const std::size_t begin = out.size();
    while (placed < edges.size()) {
        std::size_t found = edges.size();
        for (std::size_t i = 0; i < edges.size(); ++i)
            if (!edges[i].used && edges[i].first.IsSame(cursor)) {
                found = i;
                break;
            }
        if (found == edges.size()) {
            error = "a region's boundary does not close";
            return false;
        }
        Raw& item = edges[found];
        item.used = true;
        ++placed;
        cursor = item.last;
        const int* index = source.Seek(item.edge);
        if (index == nullptr) {
            error = "a region's edge has no source curve";
            return false;
        }
        const Curve& curve = curves[static_cast<std::size_t>(*index)];
        Piece piece;
        piece.first = item.first;
        piece.last = item.last;
        const gp_Pnt a = BRep_Tool::Pnt(item.first), b = BRep_Tool::Pnt(item.last);
        BRepAdaptor_Curve adaptor(item.edge);
        const gp_Pnt m = adaptor.Value((adaptor.FirstParameter() + adaptor.LastParameter()) / 2);
        const bool closed = item.first.IsSame(item.last);
        piece.source = static_cast<std::size_t>(*index);
        piece.value.curve = original[static_cast<std::size_t>(*index)];
        if (curve.kind == CAD_SKETCH_LINE)
            piece.value.kind = CAD_SKETCH_LINE;
        else if (is_spline(curve))
            piece.value.kind = CAD_SKETCH_SPLINE;
        else if (is_ellipse(curve))
            piece.value.kind = closed ? CAD_SKETCH_ELLIPSE : CAD_SKETCH_ELLIPSE_ARC;
        else
            piece.value.kind = closed ? CAD_SKETCH_CIRCLE : CAD_SKETCH_ARC;
        piece.value.loop = loop;
        piece.value.reserved = 0;
        piece.value.start_x = a.X();
        piece.value.start_y = a.Y();
        piece.value.mid_x = m.X();
        piece.value.mid_y = m.Y();
        piece.value.end_x = b.X();
        piece.value.end_y = b.Y();
        const auto where = parameter_of(curve, m.X(), m.Y(), std::max(tolerance * 1e3, 1e-9));
        piece.value.t = where ? *where : 0.0;
        // Where the piece starts and ends along its curve: a spline's edge says so in its own parameter; the others are measured.
        if (is_spline(curve)) {
            const bool forward = item.edge.Orientation() == TopAbs_FORWARD;
            piece.value.t_start = forward ? adaptor.FirstParameter() : adaptor.LastParameter();
            piece.value.t_end = forward ? adaptor.LastParameter() : adaptor.FirstParameter();
        } else {
            const auto start = parameter_of(curve, a.X(), a.Y(), std::max(tolerance * 1e3, 1e-9)), end = parameter_of(curve, b.X(), b.Y(), std::max(tolerance * 1e3, 1e-9));
            piece.value.t_start = start ? *start : 0.0;
            piece.value.t_end = end ? *end : 1.0;
        }
        out.push_back(piece);
    }
    (void)begin;
    return true;
}

bool compute(const std::vector<Curve>& all, double tolerance, RegionData& result, std::string& error) {
    std::vector<Curve> curves;
    std::vector<std::uint32_t> original;
    for (std::size_t i = 0; i < all.size(); ++i)
        if (!all[i].construction) {
            curves.push_back(all[i]);
            original.push_back(static_cast<std::uint32_t>(i));
        }
    if (curves.empty())
        return true;
    double low_x = curves[0].min_x, low_y = curves[0].min_y, high_x = curves[0].max_x, high_y = curves[0].max_y;
    for (const Curve& curve : curves) {
        low_x = std::min(low_x, curve.min_x);
        low_y = std::min(low_y, curve.min_y);
        high_x = std::max(high_x, curve.max_x);
        high_y = std::max(high_y, curve.max_y);
    }
    const double extent = std::max(std::hypot(high_x - low_x, high_y - low_y), 1e-9);
    const double pad = extent + 1.0;

    std::vector<TopoDS_Edge> edges;
    for (const Curve& curve : curves) {
        TopoDS_Edge edge = make_edge(curve);
        if (edge.IsNull()) {
            error = "a sketch curve could not be made into an edge";
            return false;
        }
        edges.push_back(edge);
    }
    BRepBuilderAPI_MakePolygon polygon;
    polygon.Add(gp_Pnt(low_x - pad, low_y - pad, 0));
    polygon.Add(gp_Pnt(high_x + pad, low_y - pad, 0));
    polygon.Add(gp_Pnt(high_x + pad, high_y + pad, 0));
    polygon.Add(gp_Pnt(low_x - pad, high_y + pad, 0));
    polygon.Close();
    BRepBuilderAPI_MakeFace maker(polygon.Wire(), Standard_True);
    const TopoDS_Face big = maker.Face();

    BOPAlgo_Builder builder;
    builder.AddArgument(big);
    for (const auto& edge : edges)
        builder.AddArgument(edge);
    builder.SetFuzzyValue(tolerance);
    builder.SetRunParallel(Standard_False);
    builder.Perform();
    if (builder.HasErrors()) {
        error = "splitting the plane by the sketch's curves failed";
        return false;
    }

    EdgeIndex source;
    for (std::size_t i = 0; i < edges.size(); ++i) {
        const auto& split = builder.Modified(edges[i]);
        if (split.IsEmpty()) {
            if (!builder.IsDeleted(edges[i]))
                source.Bind(edges[i], static_cast<int>(i));
            continue;
        }
        for (const auto& piece : split)
            source.Bind(piece, static_cast<int>(i));
    }
    ShapeSet boundary;
    for (TopExp_Explorer explorer(big, TopAbs_EDGE); explorer.More(); explorer.Next()) {
        boundary.Add(explorer.Current());
        for (const auto& piece : builder.Modified(explorer.Current()))
            boundary.Add(piece);
    }
    std::vector<TopoDS_Shape> faces;
    const auto& split_faces = builder.Modified(big);
    if (split_faces.IsEmpty())
        faces.push_back(big);
    else
        for (const auto& face : split_faces)
            faces.push_back(face);

    struct Found {
        cad_sketch_region region;
        std::vector<Piece> pieces;
    };
    std::vector<Found> found;
    for (const auto& shape : faces) {
        const TopoDS_Face face = TopoDS::Face(shape);
        bool unbounded = false;
        for (TopExp_Explorer explorer(face, TopAbs_EDGE); explorer.More() && !unbounded; explorer.Next())
            unbounded = boundary.Contains(explorer.Current());
        if (unbounded)
            continue;
        Found region{};
        const TopoDS_Wire outer = BRepTools::OuterWire(face);
        std::uint32_t loop = 1;
        std::vector<Piece> pieces;
        for (TopExp_Explorer explorer(face, TopAbs_WIRE); explorer.More(); explorer.Next()) {
            const TopoDS_Wire wire = TopoDS::Wire(explorer.Current());
            const bool is_outer = wire.IsSame(outer);
            const std::size_t from = pieces.size();
            if (!order_loop(wire, source, curves, original, tolerance, is_outer ? 0u : loop, pieces, error))
                return false;
            if (!is_outer)
                ++loop;
            if (pieces.size() == from)
                continue;
            std::size_t end = pieces.size();
            merge_seams(pieces, from, end, curves, tolerance);
            order_by_ccw_start(pieces, from, pieces.size(), curves);
            // The outer boundary runs counterclockwise, a hole clockwise.
            const double area = signed_area(pieces, from, pieces.size());
            if ((is_outer && area < 0) || (!is_outer && area > 0))
                reverse_loop(pieces, from, pieces.size());
        }
        if (pieces.empty())
            continue;
        GProp_GProps properties;
        BRepGProp::SurfaceProperties(face, properties);
        region.region.area = std::abs(properties.Mass());
        // A point strictly inside: the middle of the largest triangle of a mesh of the region.
        BRepMesh_IncrementalMesh(face, std::max(extent / 100.0, 1e-9), Standard_False, 0.5, Standard_False);
        TopLoc_Location location;
        const auto& triangulation = BRep_Tool::Triangulation(face, location);
        double best = -1;
        region.region.inside_x = pieces[0].value.mid_x;
        region.region.inside_y = pieces[0].value.mid_y;
        if (!triangulation.IsNull())
            for (int t = 1; t <= triangulation->NbTriangles(); ++t) {
                int n1 = 0, n2 = 0, n3 = 0;
                triangulation->Triangle(t).Get(n1, n2, n3);
                gp_Pnt a = triangulation->Node(n1), b = triangulation->Node(n2), c = triangulation->Node(n3);
                const double triangle = std::abs((b.X() - a.X()) * (c.Y() - a.Y()) - (c.X() - a.X()) * (b.Y() - a.Y())) / 2;
                if (triangle > best) {
                    best = triangle;
                    region.region.inside_x = (a.X() + b.X() + c.X()) / 3;
                    region.region.inside_y = (a.Y() + b.Y() + c.Y()) / 3;
                }
            }
        // Even-odd parity against every curve, along a direction no sketch is likely to line up with.
        const double dx = std::cos(0.7316), dy = std::sin(0.7316);
        std::uint32_t crossings = 0;
        for (const Curve& curve : curves)
            crossings += static_cast<std::uint32_t>(ray_crossings(curve, region.region.inside_x, region.region.inside_y, dx, dy));
        region.region.crossings = crossings;
        region.region.piece_count = static_cast<std::uint32_t>(pieces.size());
        region.pieces = std::move(pieces);
        found.push_back(std::move(region));
    }
    // Largest first, then left to right: the same sketch always lists its regions in the same order.
    std::stable_sort(found.begin(), found.end(), [](const Found& l, const Found& r) {
        if (std::abs(l.region.area - r.region.area) > 1e-9 * std::max(l.region.area, r.region.area))
            return l.region.area > r.region.area;
        return l.region.inside_x < r.region.inside_x;
    });
    for (auto& item : found) {
        item.region.first_piece = static_cast<std::uint32_t>(result.pieces.size());
        result.regions.push_back(item.region);
        for (const auto& piece : item.pieces)
            result.pieces.push_back(piece.value);
    }
    return true;
}

// Compute once and keep; the caller holds the table lock.
cad_result ensure(SketchData& data) {
    if (data.regions)
        return CAD_OK;
    RegionData result;
    std::string error;
    try {
        if (!compute(data.curves, data.tolerance, result, error))
            return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const Standard_Failure& failure) {
        return fail(CAD_ERROR_OPERATION_FAILED, std::string("finding regions failed: ") + failure.what());
    } catch (const std::exception& failure) {
        return fail(CAD_ERROR_OPERATION_FAILED, failure.what());
    }
    data.regions = std::move(result);
    return CAD_OK;
}

template <typename Action>
cad_result with_regions(cad_sketch handle, Action action) {
    std::lock_guard lock(table_mutex());
    SketchData* data = lookup_sketch(handle);
    if (data == nullptr)
        return fail(CAD_ERROR_INVALID_HANDLE, "invalid or destroyed sketch handle");
    const cad_result status = ensure(*data);
    if (status != CAD_OK)
        return status;
    return action(*data->regions);
}

cad_result copy_bytes(const void* source, std::uint64_t bytes, std::uint8_t* output, std::uint32_t* byte_capacity) {
    if (byte_capacity == nullptr)
        return fail(CAD_ERROR_INVALID_ARGUMENT, "byte_capacity must not be null");
    if (bytes > std::numeric_limits<std::uint32_t>::max())
        return fail(CAD_ERROR_OPERATION_FAILED, "region byte buffer exceeds 32-bit range");
    const std::uint32_t required = static_cast<std::uint32_t>(bytes), capacity = *byte_capacity;
    *byte_capacity = required;
    if (capacity < required || (required != 0 && output == nullptr))
        return fail(CAD_ERROR_BUFFER_TOO_SMALL, "region byte output buffer is too small");
    if (required != 0)
        std::memcpy(output, source, required);
    return CAD_OK;
}

} // namespace

extern "C" CADKIT_API cad_result cad_sketch_region_count(cad_sketch sketch, std::uint32_t* out_regions, std::uint32_t* out_pieces) {
    if (out_regions == nullptr || out_pieces == nullptr)
        return fail(CAD_ERROR_INVALID_ARGUMENT, "output counts must not be null");
    return with_regions(sketch, [&](RegionData& data) {
        *out_regions = static_cast<std::uint32_t>(data.regions.size());
        *out_pieces = static_cast<std::uint32_t>(data.pieces.size());
        return CAD_OK;
    });
}

extern "C" CADKIT_API cad_result cad_sketch_copy_regions_bytes(cad_sketch sketch, std::uint8_t* output, std::uint32_t* byte_capacity) {
    return with_regions(sketch, [&](RegionData& data) {
        return copy_bytes(data.regions.data(), data.regions.size() * sizeof(cad_sketch_region), output, byte_capacity);
    });
}

extern "C" CADKIT_API cad_result cad_sketch_copy_region_pieces_bytes(cad_sketch sketch, std::uint8_t* output, std::uint32_t* byte_capacity) {
    return with_regions(sketch, [&](RegionData& data) {
        return copy_bytes(data.pieces.data(), data.pieces.size() * sizeof(cad_sketch_region_piece), output, byte_capacity);
    });
}
