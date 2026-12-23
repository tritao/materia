#include "cadkit_internal.hpp"
#include <BRepTools_WireExplorer.hxx>
#include <gp_Pln.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <ElCLib.hxx>
#include <BRepBuilderAPI_MakePolygon.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepOffsetAPI_MakeOffset.hxx>
#include <BRepClass_FaceClassifier.hxx>
#include <ShapeFix_Face.hxx>
#include <ShapeUpgrade_UnifySameDomain.hxx>
#include <TopoDS_Face.hxx>
#include <gp_Circ.hxx>
#include <BRep_Builder.hxx>
#include <gp_Ax2.hxx>
#include <gp_Ax3.hxx>
#include <TopoDS_Compound.hxx>
#include <TopoDS_Wire.hxx>
#include <BRepAlgoAPI_Common.hxx>
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepAlgoAPI_Fuse.hxx>
#include <BRepAdaptor_Curve.hxx>
#include <BRepAdaptor_Surface.hxx>
#include <BRepBndLib.hxx>
#include <GCPnts_QuasiUniformDeflection.hxx>
#include <BRepTools.hxx>
#include <BRep_Tool.hxx>
#include <BRepGProp.hxx>
#include <Bnd_Box.hxx>
#include <cerrno>
#include <cstdlib>
#include <ctime>
#include <gp_Ax1.hxx>
#include <gp_Dir.hxx>
#include <gp_Pnt.hxx>
#include <gp_Vec.hxx>
#include <GProp_GProps.hxx>
#include <GeomAbs_CurveType.hxx>
#include <GeomAbs_SurfaceType.hxx>
#include <NCollection_List.hxx>
#include <Standard_Failure.hxx>
#include <TopAbs_Orientation.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp_Explorer.hxx>
#include <TopExp.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Shape.hxx>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <exception>
#include <limits>
#include <mutex>
#include <new>
#include <optional>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

using namespace cadkit_internal;

// ---- Planar regions, for slicing ---------------------------------------------------------------

namespace {
TopoDS_Compound planar_compound(const std::vector<TopoDS_Face>& faces) {
    TopoDS_Compound compound;
    BRep_Builder builder;
    builder.MakeCompound(compound);
    for (const auto& face : faces) builder.Add(compound, face);
    return compound;
}

// OCCT booleans treat a face as one side of a thin sheet: two faces on the same plane that look opposite
// ways have nothing in common. A region's faces all look along the plane normal's dominant axis, upwards.
TopoDS_Face looking_up(const TopoDS_Face& face) {
    BRepAdaptor_Surface surface(face);
    if (surface.GetType() != GeomAbs_Plane) return face;
    gp_Dir normal = surface.Plane().Axis().Direction();
    if (face.Orientation() == TopAbs_REVERSED) normal.Reverse();
    const double x = normal.X(), y = normal.Y(), z = normal.Z();
    const double dominant = std::abs(z) >= std::abs(x) && std::abs(z) >= std::abs(y) ? z : (std::abs(y) >= std::abs(x) ? y : x);
    return dominant < 0.0 ? TopoDS::Face(face.Reversed()) : face;
}

std::vector<TopoDS_Face> planar_faces(const TopoDS_Shape& shape) {
    std::vector<TopoDS_Face> faces;
    for (TopExp_Explorer explorer(shape, TopAbs_FACE); explorer.More(); explorer.Next())
        faces.push_back(looking_up(TopoDS::Face(explorer.Current())));
    return faces;
}

gp_Pln plane_of(const TopoDS_Face& face) {
    BRepAdaptor_Surface surface(face);
    require_model(surface.GetType() == GeomAbs_Plane, "slicing regions must be planar");
    return surface.Plane();
}

// Faces from closed wires in one plane: nesting decides which are islands (even depth) and which are holes.
std::vector<TopoDS_Face> faces_from_wires(const std::vector<TopoDS_Wire>& source, const gp_Pln& plane) {
    const auto count = source.size();
    // Every wire counter-clockwise about the plane's normal, so each bounds its inside: offsets keep the winding they
    // were given, and a section of a solid turned over winds the other way.
    std::vector<TopoDS_Wire> wires(source);
    std::vector<TopoDS_Face> bounded(count);
    std::vector<double> areas(count);
    std::vector<gp_Pnt> probes(count);
    for (std::size_t i = 0; i < count; ++i) {
        BRepBuilderAPI_MakeFace maker(plane, wires[i], true);
        require_model(maker.IsDone(), "an offset wire does not bound a face");
        bounded[i] = maker.Face();
        GProp_GProps properties;
        BRepGProp::SurfaceProperties(bounded[i], properties);
        if (properties.Mass() < 0.0) {
            wires[i] = TopoDS::Wire(wires[i].Reversed());
            BRepBuilderAPI_MakeFace turned(plane, wires[i], true);
            require_model(turned.IsDone(), "an offset wire does not bound a face");
            bounded[i] = turned.Face();
        }
        areas[i] = std::abs(properties.Mass());
        TopExp_Explorer vertex(wires[i], TopAbs_VERTEX);
        require_model(vertex.More(), "an offset wire has no vertices");
        probes[i] = BRep_Tool::Pnt(TopoDS::Vertex(vertex.Current()));
    }
    std::vector<int> depth(count, 0), parent(count, -1);
    for (std::size_t i = 0; i < count; ++i) {
        for (std::size_t j = 0; j < count; ++j) {
            if (i == j || areas[j] <= areas[i]) continue;
            BRepClass_FaceClassifier classifier(bounded[j], probes[i], 1e-7);
            if (classifier.State() != TopAbs_IN) continue;
            depth[i] += 1;
            if (parent[i] < 0 || areas[j] < areas[static_cast<std::size_t>(parent[i])]) parent[i] = static_cast<int>(j);
        }
    }
    std::vector<TopoDS_Face> result;
    for (std::size_t i = 0; i < count; ++i) {
        if (depth[i] % 2 != 0) continue;
        BRepBuilderAPI_MakeFace maker(plane, wires[i], true);
        for (std::size_t k = 0; k < count; ++k)
            if (depth[k] % 2 != 0 && parent[k] == static_cast<int>(i)) maker.Add(TopoDS::Wire(wires[k].Reversed()));
        // The wires are wound already (outer counter-clockwise, holes clockwise); ShapeFix's own orientation check
        // turns a correctly wound outer wire inside out when it alone bounds the face, so it is left off.
        ShapeFix_Face fixer(maker.Face());
        fixer.FixOrientationMode() = 0;
        fixer.Perform();
        result.push_back(looking_up(fixer.Face()));
    }
    return result;
}

// An empty region is a compound without faces, which the usual validity check of a result does not accept.
template<class F> cad_result planar_output(cad_shape* output, F action) {
    if (output) *output = 0;
    return model_guard([&]() {
        require_model(output != nullptr, "out_faces must not be null");
        return insert_shape(action(), output, nullptr);
    });
}

// Faces a, b (regions in one plane): 0 cut, 1 common, 2 fuse.
TopoDS_Shape planar_boolean_shapes(const TopoDS_Shape& first, const TopoDS_Shape& second, int operation) {
    const auto a = planar_compound(planar_faces(first)), b = planar_compound(planar_faces(second));
    TopoDS_Shape result;
    // Sections of one prism are the same region made twice, equal to within the tolerance of the shapes
    // they were cut from, so the boolean is told to take that tolerance for coincidence.
    auto run = [&](auto& op) {
        NCollection_List<TopoDS_Shape> arguments, tools;
        arguments.Append(a);
        tools.Append(b);
        op.SetArguments(arguments);
        op.SetTools(tools);
        op.SetFuzzyValue(1e-6);
        op.SetNonDestructive(true);
        op.Build();
        require_model(op.IsDone() && !op.HasErrors(), "planar boolean failed");
        return op.Shape();
    };
    if (operation == 0) { BRepAlgoAPI_Cut op; result = run(op); }
    else if (operation == 1) { BRepAlgoAPI_Common op; result = run(op); }
    else { BRepAlgoAPI_Fuse op; result = run(op); }
    auto faces = planar_faces(result);
    if (faces.empty()) return planar_compound(faces);
    ShapeUpgrade_UnifySameDomain unify(planar_compound(faces), true, true, false);
    unify.Build();
    return planar_compound(planar_faces(unify.Shape()));
}

TopoDS_Shape planar_boolean(cad_shape first, cad_shape second, int operation) {
    return planar_boolean_shapes(model_shape(first), model_shape(second), operation);
}

// One face with a single wire offset on its own. MakeOffset works from the medial axis of everything it is
// given, which crashes OCCT when two SEPARATE loops are concentric circles or arcs (eccentricity below about
// 1e-7, inward offsets, both joins): MAT2d_MiniPath::MinimumL1L2 skips the Extrema_ExtCC2d results when
// IsParallel(). https://github.com/Open-Cascade-SAS/OCCT/issues/1606. A face with a single wire never reaches
// that code, and rectangular frames do not crash, so a face is never offset with its holes: see `offset_face`.
// A region shrunk past its own width collapses, and OCCT says so by failing or by giving nothing: that is an empty
// result. A region grown cannot collapse, so there a failure is OCCT's, and it is reported rather than dropping a
// skirt, or a hole that the part's inset grows, without a word.
// Faces that may overlap fused into one region, pairwise, a tree deep rather than a chain long.
std::vector<TopoDS_Face> planar_union(const std::vector<TopoDS_Face>& faces) {
    if (faces.size() < 2) return faces;
    std::vector<TopoDS_Shape> level;
    for (const auto& face : faces) level.push_back(planar_compound({face}));
    while (level.size() > 1) {
        std::vector<TopoDS_Shape> next;
        for (std::size_t i = 0; i + 1 < level.size(); i += 2) next.push_back(planar_boolean_shapes(level[i], level[i + 1], 2));
        if (level.size() % 2 == 1) next.push_back(level.back());
        level = next;
    }
    return planar_faces(level[0]);
}

// The boundary of `face` swept by a disc of `radius`: a band along each line, an annular sector along each arc and a
// disc at each vertex, fused. A region grown by the radius is the region and this; shrunk, the region less this.
std::vector<TopoDS_Face> boundary_sweep(const TopoDS_Face& face, const gp_Pln& plane, double radius) {
    const gp_Dir up(0.0, 0.0, 1.0);
    std::vector<TopoDS_Face> pieces;
    auto bounded = [&](const TopoDS_Wire& wire) {
        BRepBuilderAPI_MakeFace maker(plane, wire, true);
        require_model(maker.IsDone(), "a swept boundary piece does not bound a face");
        pieces.push_back(looking_up(maker.Face()));
    };
    auto disc = [&](const gp_Pnt& centre, double r) {
        return BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(gp_Circ(gp_Ax2(centre, up), r)).Edge()).Wire();
    };
    auto band = [&](const gp_Pnt& a, const gp_Pnt& b) {
        const gp_Vec along(a, b);
        if (along.Magnitude() < 1e-12) return;
        const gp_Vec side = gp_Vec(up).Crossed(along).Normalized() * radius;
        BRepBuilderAPI_MakePolygon polygon(a.Translated(side), b.Translated(side), b.Translated(-side), a.Translated(-side), true);
        bounded(polygon.Wire());
        bounded(disc(a, radius));
    };
    auto arc = [&](const gp_Pnt& centre, double r, double start, double sweep) {
        const gp_Ax2 axes(centre, up, gp_Dir(1.0, 0.0, 0.0));
        const double low = std::min(start, start + sweep), high = std::max(start, start + sweep), inner = r - radius;
        const gp_Circ outer(axes, r + radius);
        if (high - low >= 2.0 * M_PI - 1e-12) {
            bounded(disc(centre, r + radius));
            if (inner > 1e-9) {
                // The full annulus: the outer disc less the inner one, taken apart again below.
                auto ring = planar_boolean_shapes(planar_compound({pieces.back()}),
                    planar_compound({looking_up(BRepBuilderAPI_MakeFace(plane, disc(centre, inner), true).Face())}), 0);
                pieces.pop_back();
                for (const auto& f : planar_faces(ring)) pieces.push_back(f);
            }
            return;
        }
        BRepBuilderAPI_MakeWire wire;
        const auto outerEdge = BRepBuilderAPI_MakeEdge(outer, low, high).Edge();
        const gp_Pnt outerLow = ElCLib::Value(low, outer), outerHigh = ElCLib::Value(high, outer);
        if (inner > 1e-9) {
            const gp_Circ in(axes, inner);
            const gp_Pnt innerLow = ElCLib::Value(low, in), innerHigh = ElCLib::Value(high, in);
            wire.Add(outerEdge);
            wire.Add(BRepBuilderAPI_MakeEdge(outerHigh, innerHigh).Edge());
            wire.Add(BRepBuilderAPI_MakeEdge(in, low, high).Edge());
            wire.Add(BRepBuilderAPI_MakeEdge(innerLow, outerLow).Edge());
        } else {
            wire.Add(BRepBuilderAPI_MakeEdge(centre, outerLow).Edge());
            wire.Add(outerEdge);
            wire.Add(BRepBuilderAPI_MakeEdge(outerHigh, centre).Edge());
        }
        require_model(wire.IsDone(), "an arc's swept sector could not be built");
        bounded(wire.Wire());
    };
    for (TopExp_Explorer edges(face, TopAbs_EDGE); edges.More(); edges.Next()) {
        const auto edge = TopoDS::Edge(edges.Current());
        BRepAdaptor_Curve curve(edge);
        const double first = curve.FirstParameter(), last = curve.LastParameter();
        if (curve.GetType() == GeomAbs_Line) {
            band(curve.Value(first), curve.Value(last));
        } else if (curve.GetType() == GeomAbs_Circle) {
            const gp_Circ circle = curve.Circle();
            const gp_Pnt centre = circle.Location(), begin = curve.Value(first);
            const double sweep = (last - first) * (circle.Axis().Direction().Z() > 0.0 ? 1.0 : -1.0);
            arc(centre, circle.Radius(), std::atan2(begin.Y() - centre.Y(), begin.X() - centre.X()), sweep);
            bounded(disc(begin, radius));
            bounded(disc(curve.Value(last), radius));
        } else {
            GCPnts_QuasiUniformDeflection sampler(curve, 1e-4);
            require_model(sampler.IsDone(), "a boundary curve could not be sampled");
            for (int i = 2; i <= sampler.NbPoints(); ++i) band(sampler.Value(i - 1), sampler.Value(i));
            bounded(disc(sampler.Value(sampler.NbPoints()), radius));
        }
    }
    return planar_union(pieces);
}

std::vector<TopoDS_Face> offset_simple(const TopoDS_Face& face, const gp_Pln& plane, double signed_distance) {
    const bool growing = signed_distance > 0.0;
    std::vector<TopoDS_Wire> wires;
    bool done = false;
    try {
        BRepOffsetAPI_MakeOffset offset(face, GeomAbs_Arc);
        offset.Perform(signed_distance);
        done = offset.IsDone() && !offset.Shape().IsNull();
        if (done)
            for (TopExp_Explorer explorer(offset.Shape(), TopAbs_WIRE); explorer.More(); explorer.Next())
                wires.push_back(TopoDS::Wire(explorer.Current()));
    } catch (const Standard_Failure&) {
        done = false;
    }
    if (done && (!wires.empty() || !growing)) return wires.empty() ? std::vector<TopoDS_Face>{} : faces_from_wires(wires, plane);
    // MakeOffset fails on some boundaries (short edges, notches closing at the offset); the swept boundary does not,
    // and tells a collapse (nothing left) from a failure.
    const auto sweep = boundary_sweep(face, plane, std::abs(signed_distance));
    return planar_faces(planar_boolean_shapes(planar_compound({face}), planar_compound(sweep), growing ? 2 : 0));
}

// `wire` with every circular edge about -Z rebuilt as the same arc about +Z. OCCT's planar offset (8.0.1) offsets
// arcs of a circle whose axis points down the wrong way, growing a region it is asked to shrink; sections of solids
// built along -Z have such circles.
TopoDS_Wire upward_arcs(const TopoDS_Wire& wire, const TopoDS_Face& face) {
    bool downward = false;
    for (TopExp_Explorer edges(wire, TopAbs_EDGE); edges.More(); edges.Next()) {
        BRepAdaptor_Curve curve(TopoDS::Edge(edges.Current()));
        if (curve.GetType() == GeomAbs_Circle && curve.Circle().Axis().Direction().Z() < 0.0) downward = true;
    }
    if (!downward) return wire;
    BRepBuilderAPI_MakeWire maker;
    for (BRepTools_WireExplorer explorer(wire, face); explorer.More(); explorer.Next()) {
        const auto edge = explorer.Current();
        BRepAdaptor_Curve curve(edge);
        if (curve.GetType() != GeomAbs_Circle || curve.Circle().Axis().Direction().Z() >= 0.0) {
            maker.Add(edge);
            continue;
        }
        const gp_Circ circle = curve.Circle();
        const bool reversed = edge.Orientation() == TopAbs_REVERSED;
        const double first = curve.FirstParameter(), last = curve.LastParameter();
        const gp_Pnt begin = curve.Value(reversed ? last : first), centre = circle.Location();
        // About -Z the parameter runs clockwise seen from above: forward edges turn clockwise, reversed ones not.
        const double sweep = reversed ? last - first : first - last;
        const double start = std::atan2(begin.Y() - centre.Y(), begin.X() - centre.X());
        const gp_Circ up(gp_Ax2(centre, gp_Dir(0.0, 0.0, 1.0), gp_Dir(1.0, 0.0, 0.0)), circle.Radius());
        if (sweep > 0.0) maker.Add(BRepBuilderAPI_MakeEdge(up, start, start + sweep).Edge());
        else maker.Add(TopoDS::Edge(BRepBuilderAPI_MakeEdge(up, start + sweep, start).Edge().Reversed()));
    }
    require_model(maker.IsDone(), "a boundary with downward arcs could not be rebuilt");
    return maker.Wire();
}

// A face grown by `distance` (negative shrinks). Its outer boundary and each hole are offset separately, the
// outer region one way and every hole region the other, and the holes are cut out of the outer result.
std::vector<TopoDS_Face> offset_face(const TopoDS_Face& face, double distance) {
    // Offsets are built on the plane the face looks along: a region's faces look up (`looking_up`), but a section of a
    // solid turned over lies on a surface whose own normal points down, and faces built on that would look down too.
    const auto surface = plane_of(face);
    gp_Dir normal = surface.Axis().Direction();
    if (face.Orientation() == TopAbs_REVERSED) normal.Reverse();
    const gp_Pln plane(surface.Location(), normal);
    const auto outer = BRepTools::OuterWire(face);
    auto region = [&](const TopoDS_Wire& boundary) {
        const auto wire = upward_arcs(boundary, face);
        BRepBuilderAPI_MakeFace maker(plane, wire, true);
        require_model(maker.IsDone(), "a boundary does not bound a face");
        return looking_up(maker.Face());
    };
    auto grown = planar_faces(planar_compound(offset_simple(region(outer), plane, distance)));
    if (grown.empty()) return {};
    std::vector<TopoDS_Face> holes;
    for (TopExp_Explorer wires(face, TopAbs_WIRE); wires.More(); wires.Next()) {
        const auto wire = TopoDS::Wire(wires.Current());
        if (wire.IsSame(outer)) continue;
        for (const auto& piece : offset_simple(region(wire), plane, -distance)) holes.push_back(piece);
    }
    if (holes.empty()) return grown;
    return planar_faces(planar_boolean_shapes(planar_compound(grown), planar_compound(holes), 0));
}
}  // namespace

extern "C" CADKIT_API cad_result cad_shape_section(cad_shape solid, cad_vec3 origin, cad_vec3 normal, cad_shape* output) {
    return planar_output(output, [&]() -> TopoDS_Shape {
        auto source = model_shape(solid);
        gp_Pln plane(model_point(origin), model_direction(normal));
        Bnd_Box box;
        BRepBndLib::Add(source, box);
        require_model(!box.IsVoid(), "cannot section an empty shape");
        // The cutter spans the shape's bounds as seen in the plane.
        double low_u = 1e300, high_u = -1e300, low_v = 1e300, high_v = -1e300;
        const gp_Pnt lower = box.CornerMin(), upper = box.CornerMax();
        for (int corner = 0; corner < 8; ++corner) {
            const gp_Pnt point((corner & 1) ? upper.X() : lower.X(), (corner & 2) ? upper.Y() : lower.Y(), (corner & 4) ? upper.Z() : lower.Z());
            const gp_Vec offset(plane.Location(), point);
            const double u = offset.Dot(gp_Vec(plane.Position().XDirection())), v = offset.Dot(gp_Vec(plane.Position().YDirection()));
            low_u = std::min(low_u, u); high_u = std::max(high_u, u);
            low_v = std::min(low_v, v); high_v = std::max(high_v, v);
        }
        const double margin = 1.0;
        BRepBuilderAPI_MakeFace cutter(plane, low_u - margin, high_u + margin, low_v - margin, high_v + margin);
        require_model(cutter.IsDone(), "section plane could not be built");
        BRepAlgoAPI_Common common(source, cutter.Face());
        require_model(common.IsDone(), "section failed");
        return planar_compound(planar_faces(common.Shape()));
    });
}

extern "C" CADKIT_API cad_result cad_planar_offset(cad_shape faces, double distance, cad_shape* output) {
    return planar_output(output, [&]() -> TopoDS_Shape {
        require_model(std::isfinite(distance), "offset must be finite");
        auto source = planar_faces(model_shape(faces));
        std::vector<TopoDS_Face> result;
        for (const auto& face : source) {
            if (std::abs(distance) < 1e-9) { result.push_back(face); continue; }
            for (const auto& produced : offset_face(face, distance)) result.push_back(produced);
        }
        // Faces grown apart can meet: one region again, since booleans take no overlapping faces in an operand.
        if (distance > 0.0) result = planar_union(result);
        return planar_compound(result);
    });
}

extern "C" CADKIT_API cad_result cad_planar_cut(cad_shape first, cad_shape second, cad_shape* output) {
    return planar_output(output, [&]() { return planar_boolean(first, second, 0); });
}
extern "C" CADKIT_API cad_result cad_planar_common(cad_shape first, cad_shape second, cad_shape* output) {
    return planar_output(output, [&]() { return planar_boolean(first, second, 1); });
}
extern "C" CADKIT_API cad_result cad_planar_fuse(cad_shape first, cad_shape second, cad_shape* output) {
    return planar_output(output, [&]() { return planar_boolean(first, second, 2); });
}

extern "C" CADKIT_API cad_result cad_planar_copy_boundary_bytes(
    cad_shape faces, double chord_tolerance, std::uint8_t* output, std::uint32_t* byte_capacity) {
    return model_guard([&]() {
        require_model(byte_capacity != nullptr, "byte_capacity must not be null");
        require_model(std::isfinite(chord_tolerance) && chord_tolerance > 0.0, "chord tolerance must be positive");
        auto source = planar_faces(model_shape(faces));
        std::vector<double> records;
        double face_index = 0.0;
        for (const auto& face : source) {
            const auto plane = plane_of(face);
            require_model(std::abs(std::abs(plane.Axis().Direction().Z()) - 1.0) < 1e-9, "boundaries are read from horizontal planes");
            const auto outer = BRepTools::OuterWire(face);
            double wire_index = 0.0;
            for (TopExp_Explorer wires(face, TopAbs_WIRE); wires.More(); wires.Next()) {
                const auto wire = TopoDS::Wire(wires.Current());
                const double is_outer = wire.IsSame(outer) ? 1.0 : 0.0;
                auto line = [&](const gp_Pnt& a, const gp_Pnt& b) {
                    records.insert(records.end(), {face_index, wire_index, is_outer, 0.0, a.X(), a.Y(), a.Z(), b.X(), b.Y(), 0.0, 0.0, 0.0, 0.0, 0.0});
                };
                for (BRepTools_WireExplorer explorer(wire, face); explorer.More(); explorer.Next()) {
                    const auto edge = explorer.Current();
                    BRepAdaptor_Curve curve(edge);
                    const bool reversed = edge.Orientation() == TopAbs_REVERSED;
                    const double first = curve.FirstParameter(), last = curve.LastParameter();
                    const gp_Pnt begin = curve.Value(reversed ? last : first), finish = curve.Value(reversed ? first : last);
                    if (curve.GetType() == GeomAbs_Line) {
                        line(begin, finish);
                    } else if (curve.GetType() == GeomAbs_Circle) {
                        const gp_Circ circle = curve.Circle();
                        const gp_Pnt centre = circle.Location();
                        double sweep = (last - first) * (circle.Axis().Direction().Z() > 0.0 ? 1.0 : -1.0);
                        if (reversed) sweep = -sweep;
                        const double start = std::atan2(begin.Y() - centre.Y(), begin.X() - centre.X());
                        records.insert(records.end(), {face_index, wire_index, is_outer, 1.0, begin.X(), begin.Y(), begin.Z(),
                            finish.X(), finish.Y(), centre.X(), centre.Y(), circle.Radius(), start, sweep});
                    } else {
                        GCPnts_QuasiUniformDeflection sampler(curve, chord_tolerance);
                        require_model(sampler.IsDone(), "a boundary curve could not be sampled");
                        std::vector<gp_Pnt> points;
                        for (int i = 1; i <= sampler.NbPoints(); ++i) points.push_back(sampler.Value(i));
                        if (reversed) std::reverse(points.begin(), points.end());
                        for (std::size_t i = 1; i < points.size(); ++i) line(points[i - 1], points[i]);
                    }
                }
                wire_index += 1.0;
            }
            face_index += 1.0;
        }
        require_model(records.size() <= std::numeric_limits<std::uint32_t>::max() / sizeof(double), "boundary exceeds 32-bit range");
        const auto required = static_cast<std::uint32_t>(records.size() * sizeof(double));
        const auto capacity = *byte_capacity;
        *byte_capacity = required;
        if (capacity < required || (required != 0 && output == nullptr))
            return fail(CAD_ERROR_BUFFER_TOO_SMALL, "boundary output buffer is too small");
        if (required != 0) std::memcpy(output, records.data(), required);
        return CAD_OK;
    });
}
