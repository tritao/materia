#include "brep_edit_ops.hpp"

#include "feature_graph_op_support.hpp"
#include "naming_adapters.hpp"

#include <BRepAdaptor_Curve.hxx>
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepAlgoAPI_Defeaturing.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepClass3d_SolidClassifier.hxx>
#include <BRepClass_FaceClassifier.hxx>
#include <BRepExtrema_DistShapeShape.hxx>
#include <BRepBuilderAPI_MakeVertex.hxx>
#include <BRepOffset_MakeOffset.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <GC_MakeArcOfCircle.hxx>
#include <Geom2d_Curve.hxx>
#include <Geom_TrimmedCurve.hxx>
#include <BRepTools_History.hxx>
#include <NCollection_Array1.hxx>
#include <ShapeUpgrade_UnifySameDomain.hxx>
#include <NCollection_IndexedDataMap.hxx>
#include <TopoDS_Vertex.hxx>
#include <TopoDS_Wire.hxx>
#include <gp_Cone.hxx>
#include <gp_Cylinder.hxx>
#include <gp_Lin.hxx>
#include <gp_Pnt2d.hxx>
#include <gp_Sphere.hxx>
#include <gp_Torus.hxx>

#include <algorithm>
#include <array>
#include <limits>
#include <optional>

namespace cadkit_internal::feature_graph_ops {

namespace {

using cadkit::FeatureGraphStatus;
using FaceMap = NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher>;
using AncestorMap =
    NCollection_IndexedDataMap<TopoDS_Shape, NCollection_List<TopoDS_Shape>, TopTools_ShapeMapHasher>;

constexpr double kTau = 2.0 * 3.14159265358979323846;
constexpr double kAngleTolerance = 1e-6;
constexpr double kLengthTolerance = 1e-5;

FeatureGraphStatus bad_input(std::uint32_t op_index, const cad_feature_op& op, const std::string& message) {
    return FeatureGraphStatus::error(CAD_ERROR_INVALID_ARGUMENT, op_prefix(op_index, op.opcode) + message);
}

FeatureGraphStatus failed(std::uint32_t op_index, const cad_feature_op& op, const std::string& message) {
    return FeatureGraphStatus::error(CAD_ERROR_OPERATION_FAILED, op_prefix(op_index, op.opcode) + message);
}

// The outward normal of `face` at `u`, `v`, and the point there.
std::optional<gp_Dir> normal_at(const TopoDS_Face& face, double u, double v, gp_Pnt& out_point) {
    const BRepAdaptor_Surface surface(face);
    gp_Vec du;
    gp_Vec dv;
    surface.D1(u, v, out_point, du, dv);
    gp_Vec normal = du.Crossed(dv);
    if (normal.Magnitude() <= 1e-12) return std::nullopt;
    if (face.Orientation() == TopAbs_REVERSED) normal.Reverse();
    return gp_Dir(normal);
}

std::optional<gp_Dir> plane_normal(const TopoDS_Face& face) {
    const BRepAdaptor_Surface surface(face);
    if (surface.GetType() != GeomAbs_Plane) return std::nullopt;
    gp_Dir normal = surface.Plane().Axis().Direction();
    // A left-handed plane turns the normal of the surface against its axis.
    if (!surface.Plane().Direct()) normal.Reverse();
    if (face.Orientation() == TopAbs_REVERSED) normal.Reverse();
    return normal;
}

// The outward normal of `face` beside the middle of its `edge`.
std::optional<gp_Dir> normal_along(const TopoDS_Face& face, const TopoDS_Edge& edge) {
    double first = 0.0;
    double last = 0.0;
    const auto curve = BRep_Tool::CurveOnSurface(edge, face, first, last);
    if (curve.IsNull()) return plane_normal(face);
    const gp_Pnt2d uv = curve->Value(0.5 * (first + last));
    gp_Pnt point;
    return normal_at(face, uv.X(), uv.Y(), point);
}

// The solid's faces, and which of them lie on either side of each edge.
struct Neighbours {
    FaceMap faces;
    AncestorMap by_edge;

    explicit Neighbours(const TopoDS_Shape& shape) {
        TopExp::MapShapes(shape, TopAbs_FACE, faces);
        TopExp::MapShapesAndUniqueAncestors(shape, TopAbs_EDGE, TopAbs_FACE, by_edge);
    }

    // The face across `edge` from `face`, or a null face when there is none, as on a seam.
    TopoDS_Face across(const TopoDS_Shape& edge, const TopoDS_Shape& face) const {
        if (by_edge.Contains(edge)) {
            for (const auto& other : by_edge.FindFromKey(edge)) {
                if (!other.IsSame(face)) return TopoDS::Face(faces(faces.FindIndex(other)));
            }
        }
        return {};
    }
};

struct RoundWall {
    int face = 0;
    gp_Ax1 axis;
    double radius = 0.0; // 0 for a cone
    double span = 0.0;
};

// A cylinder or cone that is convex (a boss) or concave (a hole).
std::optional<RoundWall> round_wall(const TopoDS_Face& face, int index, bool convex) {
    const BRepAdaptor_Surface surface(face);
    RoundWall wall;
    wall.face = index;
    if (surface.GetType() == GeomAbs_Cylinder) {
        wall.axis = surface.Cylinder().Axis();
        wall.radius = surface.Cylinder().Radius();
    } else if (surface.GetType() == GeomAbs_Cone) {
        wall.axis = surface.Cone().Axis();
    } else {
        return std::nullopt;
    }
    wall.span = surface.LastUParameter() - surface.FirstUParameter();
    gp_Pnt point;
    const auto normal = normal_at(
        face, 0.5 * (surface.FirstUParameter() + surface.LastUParameter()),
        0.5 * (surface.FirstVParameter() + surface.LastVParameter()), point);
    if (!normal) return std::nullopt;
    const gp_Vec from_axis(wall.axis.Location(), point);
    const gp_Vec along(wall.axis.Direction());
    const gp_Vec radial = from_axis - along * from_axis.Dot(along);
    if ((radial.Dot(gp_Vec(*normal)) > 0.0) != convex) return std::nullopt;
    return wall;
}

// The walls of whole round holes or bosses. An imported cylinder is often two halves, so pieces on one surface count
// together; a concave or convex blend never makes the full turn.
std::vector<bool> select_round_walls(const Neighbours& solid, bool convex, double radius) {
    std::vector<RoundWall> walls;
    for (int f = 1; f <= solid.faces.Extent(); ++f) {
        if (const auto wall = round_wall(TopoDS::Face(solid.faces(f)), f, convex)) walls.push_back(*wall);
    }
    std::vector<bool> selected(static_cast<std::size_t>(solid.faces.Extent()) + 1u, false);
    for (const auto& wall : walls) {
        if (radius > 0.0 && std::abs(wall.radius - radius) > kLengthTolerance) continue;
        double span = 0.0;
        for (const auto& other : walls) {
            if (std::abs(other.radius - wall.radius) <= kLengthTolerance &&
                other.axis.IsCoaxial(wall.axis, 1e-4, kLengthTolerance)) {
                span += other.span;
            }
        }
        if (span >= kTau - 1e-3) selected[static_cast<std::size_t>(wall.face)] = true;
    }
    return selected;
}

// Adds the faces with only selected faces around them: the bottom of a blind hole, the end of a boss, a step.
void enclose(const Neighbours& solid, std::vector<bool>& selected) {
    for (bool grown = true; grown;) {
        grown = false;
        for (int f = 1; f <= solid.faces.Extent(); ++f) {
            const auto at = static_cast<std::size_t>(f);
            if (selected[at]) continue;
            bool enclosed = false;
            for (TopExp_Explorer edges(solid.faces(f), TopAbs_EDGE); edges.More(); edges.Next()) {
                if (BRep_Tool::Degenerated(TopoDS::Edge(edges.Current()))) continue;
                const TopoDS_Face other = solid.across(edges.Current(), solid.faces(f));
                if (other.IsNull()) continue;
                enclosed = selected[static_cast<std::size_t>(solid.faces.FindIndex(other))];
                if (!enclosed) break;
            }
            if (enclosed) selected[at] = grown = true;
        }
    }
}

double blend_radius(const BRepAdaptor_Surface& surface) {
    switch (surface.GetType()) {
    case GeomAbs_Cylinder: return surface.Cylinder().Radius();
    case GeomAbs_Torus: return surface.Torus().MinorRadius();
    case GeomAbs_Sphere: return surface.Sphere().Radius();
    default: return 0.0;
    }
}

std::vector<bool> select_blends(const Neighbours& solid, double radius) {
    std::vector<bool> selected(static_cast<std::size_t>(solid.faces.Extent()) + 1u, false);
    for (int f = 1; f <= solid.faces.Extent(); ++f) {
        const TopoDS_Face face = TopoDS::Face(solid.faces(f));
        const BRepAdaptor_Surface surface(face);
        if (surface.GetType() == GeomAbs_Plane) continue;
        if (radius > 0.0 && std::abs(blend_radius(surface) - radius) > kLengthTolerance) continue;
        int tangent = 0;
        for (TopExp_Explorer edges(face, TopAbs_EDGE); edges.More(); edges.Next()) {
            const TopoDS_Edge edge = TopoDS::Edge(edges.Current());
            if (BRep_Tool::Degenerated(edge)) continue;
            const TopoDS_Face other = solid.across(edge, face);
            if (other.IsNull()) continue;
            const auto here = normal_along(face, edge);
            const auto there = normal_along(other, edge);
            if (here && there && here->Angle(*there) < 1e-3) ++tangent;
        }
        selected[static_cast<std::size_t>(f)] = tangent >= 2;
    }
    return selected;
}

std::vector<bool> select_outermost(const Neighbours& solid, std::uint32_t flag) {
    const gp_Dir toward = flag == CAD_FEATURE_FACE_SELECT_TOP ? gp_Dir(0, 0, 1)
        : flag == CAD_FEATURE_FACE_SELECT_BOTTOM ? gp_Dir(0, 0, -1)
        : flag == CAD_FEATURE_FACE_SELECT_FRONT ? gp_Dir(0, -1, 0)
        : flag == CAD_FEATURE_FACE_SELECT_BACK ? gp_Dir(0, 1, 0)
        : flag == CAD_FEATURE_FACE_SELECT_LEFT ? gp_Dir(-1, 0, 0)
        : gp_Dir(1, 0, 0);
    const auto count = static_cast<std::size_t>(solid.faces.Extent()) + 1u;
    std::vector<double> reach(count, -std::numeric_limits<double>::infinity());
    double furthest = -std::numeric_limits<double>::infinity();
    for (int f = 1; f <= solid.faces.Extent(); ++f) {
        const TopoDS_Face face = TopoDS::Face(solid.faces(f));
        const auto normal = plane_normal(face);
        if (!normal || normal->Angle(toward) > kAngleTolerance) continue;
        const gp_Pnt at = BRepAdaptor_Surface(face).Plane().Location();
        reach[static_cast<std::size_t>(f)] = gp_Vec(at.XYZ()).Dot(gp_Vec(toward));
        furthest = std::max(furthest, reach[static_cast<std::size_t>(f)]);
    }
    std::vector<bool> selected(count, false);
    for (std::size_t f = 1; f < count; ++f) selected[f] = std::isfinite(reach[f]) && reach[f] >= furthest - kLengthTolerance;
    return selected;
}

// The faces of `source` that `field` names: one by index or persistent name, or with a trailing `:` all those a
// feature made.
FeatureGraphStatus resolve_face_field(
    std::uint32_t op_index,
    const cad_feature_op& op,
    const std::string& field,
    const naming::NamedShape& source,
    std::vector<TopoDS_Shape>& out_faces) {
    if (!field.empty() && field.find_first_not_of("0123456789") == std::string::npos) {
        return read_picks(op_index, op, {field}, source.shape, TopAbs_FACE, out_faces);
    }
    if (field.empty()) return bad_input(op_index, op, "picks a face with an empty name");
    if (!source.names || naming::is_unnamed_marker(source.names)) {
        return bad_input(op_index, op, "picking a face by name requires topological naming");
    }
    FaceMap faces;
    TopExp::MapShapes(source.shape, TopAbs_FACE, faces);
    const auto& names = source.names->names(source.shape, naming::ElementKind::Face);
    const auto& aliases = source.names->aliases(naming::ElementKind::Face);
    const auto names_of = [&](std::size_t f) {
        std::vector<std::string> all{names[f]};
        if (f < aliases.size()) all.insert(all.end(), aliases[f].begin(), aliases[f].end());
        return all;
    };
    const auto count = std::min(names.size(), static_cast<std::size_t>(faces.Extent()));

    if (field.back() == ':') {
        const std::string tag = naming::atom(field.substr(0, field.size() - 1u));
        const std::size_t before = out_faces.size();
        for (std::size_t f = 0; f < count; ++f) {
            const auto all = names_of(f);
            if (std::any_of(all.begin(), all.end(), [&](const std::string& name) { return naming::creator_tag(name) == tag; })) {
                out_faces.push_back(faces(static_cast<int>(f) + 1));
            }
        }
        if (out_faces.size() == before) return bad_input(op_index, op, "no face was made by feature \"" + tag + "\"");
        return FeatureGraphStatus::success();
    }

    // The exact name, or else the one face whose name differs only in what a later split or duplicate added.
    naming::NameMatch best{naming::MatchGrade::None, 0.0};
    std::vector<std::size_t> matches;
    for (std::size_t f = 0; f < count; ++f) {
        naming::NameMatch match{naming::MatchGrade::None, 0.0};
        for (const auto& name : names_of(f)) {
            const auto found = naming::match_name(field, name);
            if (found.grade > match.grade || (found.grade == match.grade && found.overlap > match.overlap)) match = found;
        }
        if (match.grade == naming::MatchGrade::None) continue;
        if (match.grade > best.grade || (match.grade == best.grade && match.overlap > best.overlap)) {
            best = match;
            matches.clear();
        }
        if (match.grade == best.grade && match.overlap == best.overlap) matches.push_back(f);
    }
    if (matches.empty()) return bad_input(op_index, op, "no face is named \"" + field + "\"");
    if (matches.size() > 1u) {
        return bad_input(
            op_index, op, std::to_string(matches.size()) + " faces match the name \"" + field + "\" equally well");
    }
    out_faces.push_back(faces(static_cast<int>(matches[0]) + 1));
    return FeatureGraphStatus::success();
}

FeatureGraphStatus select_faces(
    std::uint32_t op_index,
    const cadkit::FeatureGraphRequest& request,
    const cad_feature_op& op,
    const naming::NamedShape& source,
    double radius,
    bool with_ends,
    std::vector<TopoDS_Shape>& out_faces) {
    const auto& fields = tag_fields_of(request, op_index);
    FaceMap chosen;
    if (!fields.empty()) {
        std::vector<TopoDS_Shape> picked;
        for (const auto& field : fields) {
            auto st = resolve_face_field(op_index, op, field, source, picked);
            if (!st.ok()) return st;
        }
        for (const auto& face : picked) chosen.Add(face);
    } else if (op.flags == 0u) {
        return bad_input(op_index, op, "needs picked faces or exactly one face selector");
    } else {
        const Neighbours solid(source.shape);
        std::vector<bool> selected;
        if (op.flags == CAD_FEATURE_FACE_SELECT_FILLET) {
            selected = select_blends(solid, radius);
        } else if (op.flags == CAD_FEATURE_FACE_SELECT_HOLE || op.flags == CAD_FEATURE_FACE_SELECT_BOSS) {
            selected = select_round_walls(solid, op.flags == CAD_FEATURE_FACE_SELECT_BOSS, radius);
            if (with_ends) enclose(solid, selected);
        } else {
            selected = select_outermost(solid, op.flags);
        }
        for (int f = 1; f <= solid.faces.Extent(); ++f) {
            if (selected[static_cast<std::size_t>(f)]) chosen.Add(solid.faces(f));
        }
        if (chosen.IsEmpty()) return bad_input(op_index, op, "the face selector matched no face");
    }
    for (int f = 1; f <= chosen.Extent(); ++f) out_faces.push_back(chosen(f));
    return FeatureGraphStatus::success();
}

double volume_of(const TopoDS_Shape& shape) {
    GProp_GProps props;
    BRepGProp::VolumeProperties(shape, props);
    return props.Mass();
}

// The circle in the cross-section of a full round that touches the center face and both sides.
struct RoundSection {
    gp_Dir along;
    gp_Dir normals[3]; // center, then the sides
    gp_Pnt center;
    double radius = 0.0;

    gp_Pnt touch(int face) const { return center.Translated(gp_Vec(normals[face]) * radius); }
};

std::optional<RoundSection> solve_round(const std::array<TopoDS_Face, 3>& faces) {
    RoundSection round;
    std::array<double, 3> offsets{};
    for (int k = 0; k < 3; ++k) {
        const auto normal = plane_normal(faces[static_cast<std::size_t>(k)]);
        if (!normal) return std::nullopt;
        round.normals[k] = *normal;
        const gp_Pnt at = BRepAdaptor_Surface(faces[static_cast<std::size_t>(k)]).Plane().Location();
        offsets[static_cast<std::size_t>(k)] = gp_Vec(at.XYZ()).Dot(gp_Vec(*normal));
    }
    const gp_Vec n(round.normals[0]);
    const gp_Vec cross = n.Crossed(gp_Vec(round.normals[1]));
    if (cross.Magnitude() < kAngleTolerance) return std::nullopt;
    round.along = gp_Dir(cross);
    if (std::abs(gp_Vec(round.normals[2]).Dot(gp_Vec(round.along))) > kAngleTolerance) return std::nullopt;
    // Across the rib: `x` runs toward side 1. Each face puts the circle's center at a distance `radius` inside it.
    const gp_Vec x = gp_Vec(round.along).Crossed(n);
    const double x1 = x.Dot(gp_Vec(round.normals[1]));
    const double z1 = n.Dot(gp_Vec(round.normals[1]));
    const double x2 = x.Dot(gp_Vec(round.normals[2]));
    const double z2 = n.Dot(gp_Vec(round.normals[2]));
    if (x1 * x2 >= 0.0) return std::nullopt;
    // z = h0 - r, x1 cx + z1 z + r = h1 and x2 cx + z2 z + r = h2.
    const double det = x1 * (1.0 - z2) - x2 * (1.0 - z1);
    if (std::abs(det) < 1e-12) return std::nullopt;
    const double b1 = offsets[1] - z1 * offsets[0];
    const double b2 = offsets[2] - z2 * offsets[0];
    round.radius = (x1 * b2 - x2 * b1) / det;
    if (!(round.radius > kLengthTolerance)) return std::nullopt;
    const double cx = (b1 * (1.0 - z2) - b2 * (1.0 - z1)) / det;
    round.center = gp_Pnt((x * cx + n * (offsets[0] - round.radius)).XYZ());
    return round;
}

// The flat faces on either side of `center` that a round can touch, the narrowest pair if there are several.
bool find_sides(const Neighbours& solid, std::array<TopoDS_Face, 3>& faces) {
    const auto center = plane_normal(faces[0]);
    if (!center) return false;
    FaceMap candidates;
    for (TopExp_Explorer edges(faces[0], TopAbs_EDGE); edges.More(); edges.Next()) {
        const TopoDS_Face other = solid.across(edges.Current(), faces[0]);
        if (!other.IsNull() && plane_normal(other)) candidates.Add(other);
    }
    double narrowest = std::numeric_limits<double>::infinity();
    std::array<TopoDS_Face, 3> best = faces;
    for (int i = 1; i <= candidates.Extent(); ++i) {
        for (int j = i + 1; j <= candidates.Extent(); ++j) {
            const std::array<TopoDS_Face, 3> trial{
                faces[0], TopoDS::Face(candidates(i)), TopoDS::Face(candidates(j))};
            const auto round = solve_round(trial);
            if (!round || round->radius >= narrowest) continue;
            narrowest = round->radius;
            best = trial;
        }
    }
    faces = best;
    return std::isfinite(narrowest);
}

// How far the center face runs along the round, `out_from` to `out_to`. An end that meets a wall stops there; an open
// end goes on far enough to take off what a leaning end face leaves beyond it.
FeatureGraphStatus round_extent(
    std::uint32_t op_index,
    const cad_feature_op& op,
    const Neighbours& neighbours,
    const TopoDS_Shape& solid,
    const std::array<TopoDS_Face, 3>& faces,
    const RoundSection& round,
    double& out_from,
    double& out_to) {
    const gp_Vec along(round.along);
    const gp_Vec up(round.normals[0]);
    const auto station = [&](const gp_Pnt& point) { return gp_Vec(round.center, point).Dot(along); };
    out_from = std::numeric_limits<double>::infinity();
    out_to = -out_from;
    for (TopExp_Explorer vertices(faces[0], TopAbs_VERTEX); vertices.More(); vertices.Next()) {
        const double at = station(BRep_Tool::Pnt(TopoDS::Vertex(vertices.Current())));
        out_from = std::min(out_from, at);
        out_to = std::max(out_to, at);
    }
    const double drop = std::max(
        gp_Vec(round.touch(1), round.touch(0)).Dot(up), gp_Vec(round.touch(2), round.touch(0)).Dot(up));
    double before = 0.0;
    double after = 0.0;
    for (TopExp_Explorer edges(BRepTools::OuterWire(faces[0]), TopAbs_EDGE); edges.More(); edges.Next()) {
        const TopoDS_Edge edge = TopoDS::Edge(edges.Current());
        const TopoDS_Face other = neighbours.across(edge, faces[0]);
        if (other.IsNull() || other.IsSame(faces[1]) || other.IsSame(faces[2])) continue;
        const auto normal = plane_normal(other);
        const BRepAdaptor_Curve curve(edge);
        if (!normal || curve.GetType() != GeomAbs_Line || std::abs(gp_Vec(*normal).Dot(along)) < 1e-3) {
            return failed(op_index, op, "a full round needs the center face to end at flat faces across it");
        }
        const gp_Pnt middle = curve.Value(0.5 * (curve.FirstParameter() + curve.LastParameter()));
        const double lean = gp_Vec(*normal).Dot(up);
        const double across = gp_Vec(*normal).Dot(along);
        // Above the edge is solid only beside a wall that goes on up.
        const double probe = std::min(0.01 * round.radius, 0.1);
        const gp_Pnt beside = middle.Translated(up * probe - gp_Vec(*normal) * probe);
        const bool wall = BRepClass3d_SolidClassifier(solid, beside, 1e-7).State() == TopAbs_IN;
        const bool at_end = wall ? across < 0.0 : across > 0.0;
        const double at = station(middle);
        const gp_Pnt first = curve.Value(curve.FirstParameter());
        const gp_Pnt last = curve.Value(curve.LastParameter());
        const bool square = std::abs(station(first) - station(last)) <= kLengthTolerance;
        if (wall && (!square || std::abs(lean) > kAngleTolerance ||
                     std::abs(at - (at_end ? out_to : out_from)) > kLengthTolerance)) {
            return failed(op_index, op, "a full round can only end at a wall square to it");
        }
        if (!wall) {
            const double reach = std::max(0.0, lean) * drop / std::abs(across) + 0.01 * round.radius;
            double& beyond = at_end ? after : before;
            beyond = std::max(beyond, reach);
        }
    }
    out_from -= before;
    out_to += after;
    return FeatureGraphStatus::success();
}

// Cuts `tool` from `source`. The center face touches the tool's round `wall` along a line, where the cut splits it: the
// two halves are merged again. So are the corners the cut lays bare on a wall the rib ends at, with that wall.
FeatureGraphStatus cut_round(
    std::uint32_t op_index,
    const cad_feature_op& op,
    const naming::NamedShape& source,
    const naming::NamedShape& tool,
    const TopoDS_Shape& wall,
    bool unnamed,
    naming::NamedShape& out_result) {
    BRepAlgoAPI_Cut cut;
    NCollection_List<TopoDS_Shape> arguments;
    arguments.Append(source.shape);
    NCollection_List<TopoDS_Shape> tools;
    tools.Append(tool.shape);
    cut.SetArguments(arguments);
    cut.SetTools(tools);
    cut.SetNonDestructive(true);
    cut.SetRunParallel(false);
    cut.Build();
    if (!cut.IsDone() || cut.HasErrors()) return failed(op_index, op, "OCCT could not cut the round");

    std::vector<TopoDS_Shape> halves = naming::shapes_of(cut.Modified(wall));
    if (halves.empty() && !cut.IsDeleted(wall)) halves.push_back(wall);
    // An edge between halves is met twice.
    FaceMap edges;
    FaceMap merged;
    for (const auto& half : halves) {
        for (TopExp_Explorer explorer(half, TopAbs_EDGE); explorer.More(); explorer.Next()) {
            if (!edges.Contains(explorer.Current())) {
                edges.Add(explorer.Current());
                continue;
            }
            merged.Add(explorer.Current());
            TopExp::MapShapes(explorer.Current(), TopAbs_VERTEX, merged);
        }
    }
    FaceMap ends;
    TopExp::MapShapes(tool.shape, TopAbs_FACE, ends);
    const auto is_end = [&](const TopoDS_Shape& element) {
        return element.ShapeType() == TopAbs_FACE && ends.Contains(element) && !element.IsSame(wall);
    };
    for (int f = 1; f <= ends.Extent(); ++f) {
        if (!is_end(ends(f)) || cut.IsDeleted(ends(f))) continue;
        auto corners = naming::shapes_of(cut.Modified(ends(f)));
        if (corners.empty()) corners.push_back(ends(f));
        for (const auto& corner : corners) {
            TopExp::MapShapes(corner, TopAbs_EDGE, merged);
            TopExp::MapShapes(corner, TopAbs_VERTEX, merged);
        }
    }
    ShapeUpgrade_UnifySameDomain unify(cut.Shape(), true, true, false);
    FaceMap elements;
    TopExp::MapShapes(cut.Shape(), TopAbs_EDGE, elements);
    TopExp::MapShapes(cut.Shape(), TopAbs_VERTEX, elements);
    for (int e = 1; e <= elements.Extent(); ++e) {
        if (!merged.Contains(elements(e))) unify.KeepShape(elements(e));
    }
    unify.Build();
    const TopoDS_Shape shape = unify.Shape();
    if (shape.IsNull() || !BRepCheck_Analyzer(shape).IsValid() || !(volume_of(shape) > 0.0)) {
        return failed(op_index, op, "the round leaves no valid solid");
    }
    out_result.shape = shape;
    out_result.unnamed = unnamed;
    if (unnamed) {
        out_result.names = naming::unnamed_marker();
        return FeatureGraphStatus::success();
    }
    const auto unified = unify.History();
    naming::LambdaHistory history;
    history.on_modified = [&](const TopoDS_Shape& element) {
        if (is_end(element)) return std::vector<TopoDS_Shape>{};
        std::vector<TopoDS_Shape> images = naming::shapes_of(cut.Modified(element));
        if (images.empty() && !cut.IsDeleted(element)) images.push_back(element);
        std::vector<TopoDS_Shape> result;
        for (const auto& image : images) {
            auto targets = naming::shapes_of(unified->Modified(image));
            if (targets.empty() && !unified->IsRemoved(image)) targets.push_back(image);
            for (const auto& target : targets) {
                if (std::none_of(result.begin(), result.end(), [&](const TopoDS_Shape& known) { return known.IsSame(target); })) {
                    result.push_back(target);
                }
            }
        }
        return result;
    };
    history.on_deleted = [&](const TopoDS_Shape& element) {
        return is_end(element) || cut.IsDeleted(element);
    };
    out_result.names = naming::propagate({source, tool}, &history, shape);
    return FeatureGraphStatus::success();
}

} // namespace

FeatureGraphStatus run_delete_face_op(
    std::uint32_t op_index,
    const cadkit::FeatureGraphRequest& request,
    const cad_feature_op& op,
    const naming::NamedShape& source,
    bool unnamed,
    naming::NamedShape& out_result) {
    std::vector<TopoDS_Shape> faces;
    auto st = select_faces(op_index, request, op, source, op.p0, true, faces);
    if (!st.ok()) return st;

    BRepAlgoAPI_Defeaturing defeaturing;
    defeaturing.SetShape(source.shape);
    for (const auto& face : faces) defeaturing.AddFaceToRemove(face);
    defeaturing.SetToFillHistory(!unnamed);
    defeaturing.SetRunParallel(false);
    defeaturing.Build();
    // A face it cannot remove is only a warning to OCCT, which then leaves the solid as it was.
    if (!defeaturing.IsDone() || defeaturing.HasErrors() || defeaturing.HasWarnings()) {
        return failed(op_index, op, "the faces around the deleted ones do not close the solid");
    }
    const TopoDS_Shape shape = defeaturing.Shape();
    if (shape.IsNull() || !BRepCheck_Analyzer(shape).IsValid() || !(volume_of(shape) > 0.0)) {
        return failed(op_index, op, "deleting the faces leaves no valid solid");
    }
    out_result.shape = shape;
    out_result.unnamed = unnamed;
    if (unnamed) {
        out_result.names = naming::unnamed_marker();
    } else {
        naming::AlgorithmHistory<BRepAlgoAPI_Defeaturing> history(defeaturing);
        out_result.names = naming::propagate({source}, &history, shape);
    }
    return FeatureGraphStatus::success();
}

FeatureGraphStatus run_offset_face_op(
    std::uint32_t op_index,
    const cadkit::FeatureGraphRequest& request,
    const cad_feature_op& op,
    const naming::NamedShape& source,
    bool unnamed,
    naming::NamedShape& out_result) {
    TopoDS_Shape solid;
    auto st = single_solid(op_index, op.opcode, source.shape, solid);
    if (!st.ok()) return st;
    std::vector<TopoDS_Shape> faces;
    st = select_faces(op_index, request, op, source, op.p1, false, faces);
    if (!st.ok()) return st;

    // Every face is offset by nothing but the chosen ones, and all are extended until they meet again.
    BRepOffset_MakeOffset offset;
    offset.Initialize(solid, 0.0, 1e-7, BRepOffset_Skin, false, false, GeomAbs_Intersection);
    for (const auto& face : faces) offset.SetOffsetOnFace(TopoDS::Face(face), op.p0);
    offset.MakeOffsetShape();
    const TopoDS_Shape shape = offset.IsDone() ? offset.Shape() : TopoDS_Shape();
    if (shape.IsNull() || shape.ShapeType() != TopAbs_SOLID || !BRepCheck_Analyzer(shape).IsValid()) {
        return failed(op_index, op, "the faces around the offset ones do not meet at this distance");
    }
    // Past the far side of the solid the faces still meet, but inside out.
    bool sound = true;
    for (TopExp_Explorer explorer(solid, TopAbs_FACE); sound && explorer.More(); explorer.Next()) {
        const auto& images = offset.Generated(explorer.Current());
        sound = images.Extent() == 1;
        const auto before = plane_normal(TopoDS::Face(explorer.Current()));
        if (!sound || !before) continue;
        const TopoDS_Shape& image = images.First();
        for (TopExp_Explorer moved(shape, TopAbs_FACE); moved.More(); moved.Next()) {
            if (!moved.Current().IsSame(image)) continue;
            const auto after = plane_normal(TopoDS::Face(moved.Current()));
            sound = after && before->Dot(*after) > 0.0;
        }
    }
    const double grown = volume_of(shape) - volume_of(solid);
    if (!sound || !(volume_of(shape) > 0.0) || (grown > 0.0) != (op.p0 > 0.0)) {
        return failed(op_index, op, "the offset distance is more than the solid has room for");
    }
    out_result.shape = shape;
    out_result.unnamed = unnamed;
    out_result.names = unnamed ? naming::unnamed_marker() : naming::face_offset_names(source, offset, shape);
    return FeatureGraphStatus::success();
}

// OCCT's rolling-ball fillet fails when the two blends meet, so the round is cut: a prism with the tangent cylinder as
// its underside takes off everything between it and the center face.
FeatureGraphStatus run_full_round_op(
    std::uint32_t op_index,
    const cadkit::FeatureGraphRequest& request,
    const cad_feature_op& op,
    const naming::NamedShape& source,
    bool unnamed,
    naming::NamedShape& out_result) {
    std::vector<TopoDS_Shape> picked;
    for (const auto& field : tag_fields_of(request, op_index)) {
        const std::size_t before = picked.size();
        auto st = resolve_face_field(op_index, op, field, source, picked);
        if (!st.ok()) return st;
        if (picked.size() != before + 1u) return bad_input(op_index, op, "\"" + field + "\" is more than one face");
    }
    if (picked.size() != 1u && picked.size() != 3u) {
        return bad_input(op_index, op, "a full-round fillet names its center face, or that and two side faces");
    }
    const Neighbours neighbours(source.shape);
    std::array<TopoDS_Face, 3> faces;
    for (std::size_t k = 0; k < picked.size(); ++k) faces[k] = TopoDS::Face(picked[k]);
    if (picked.size() == 1u && !find_sides(neighbours, faces)) {
        return failed(op_index, op, "a full round needs a flat center face with a flat face along either side");
    }
    const auto round = solve_round(faces);
    if (!round) {
        return failed(op_index, op, "a full round needs flat side faces that run parallel along the center face");
    }
    double from = 0.0;
    double to = 0.0;
    auto st = round_extent(op_index, op, neighbours, source.shape, faces, *round, from, to);
    if (!st.ok()) return st;

    const gp_Vec along(round->along);
    const gp_Vec up(round->normals[0]);
    const gp_Pnt top = round->touch(0);
    const double middle = 0.5 * (from + to);
    for (int side = 1; side <= 2; ++side) {
        const TopoDS_Shape point = BRepBuilderAPI_MakeVertex(round->touch(side).Translated(along * middle)).Shape();
        const BRepExtrema_DistShapeShape gap(point, faces[static_cast<std::size_t>(side)]);
        if (!gap.IsDone() || gap.Value() > kLengthTolerance) {
            return failed(op_index, op, "a side face is too short for the full round");
        }
    }

    // Out past both sides, so that the cut only meets them at the cylinder.
    const auto start = [&](const gp_Pnt& point) { return point.Translated(along * from); };
    const double margin = round->radius;
    std::array<gp_Pnt, 6> corners;
    for (int side = 1; side <= 2; ++side) {
        const gp_Pnt touch = round->touch(side);
        const gp_Pnt out = touch.Translated(gp_Vec(round->normals[side]) * margin);
        const gp_Pnt above = out.Translated(up * (gp_Vec(out, top).Dot(up) + margin));
        const std::size_t base = side == 1 ? 0u : 3u;
        corners[side == 1 ? base : base + 2u] = start(touch);
        corners[base + 1u] = start(out);
        corners[side == 1 ? base + 2u : base] = start(above);
    }
    BRepBuilderAPI_MakeWire wire;
    for (std::size_t k = 0; k + 1u < corners.size(); ++k) wire.Add(BRepBuilderAPI_MakeEdge(corners[k], corners[k + 1u]));
    const GC_MakeArcOfCircle arc(corners[5], start(top), corners[0]);
    if (!arc.IsDone()) return failed(op_index, op, "could not build the round");
    const occ::handle<Geom_Curve> arc_curve(arc.Value());
    const TopoDS_Edge arc_edge = BRepBuilderAPI_MakeEdge(arc_curve);
    wire.Add(arc_edge);
    if (!wire.IsDone()) return failed(op_index, op, "could not build the round");
    const TopoDS_Edge round_edge = wire.Edge();
    const BRepBuilderAPI_MakeFace profile(wire.Wire(), true);
    if (!profile.IsDone()) return failed(op_index, op, "could not build the round");
    BRepPrimAPI_MakePrism prism(profile.Face(), along * (to - from));

    const auto walls = naming::shapes_of(prism.Generated(round_edge));
    if (walls.size() != 1u) return failed(op_index, op, "could not build the round");
    naming::NamedShape tool;
    tool.shape = prism.Shape();
    tool.unnamed = unnamed;
    tool.names = unnamed ? naming::unnamed_marker() : naming::role_names(tool.shape, {{walls[0], "round"}});
    return cut_round(op_index, op, source, tool, walls[0], unnamed, out_result);
}

FeatureGraphStatus apply_radius_law(
    std::uint32_t op_index,
    const cad_feature_op& op,
    const std::vector<cad_vec2>& law,
    BRepFilletAPI_MakeFillet& fillet) {
    const auto radius_at = [&](double u) {
        std::size_t k = 1;
        while (k + 1u < law.size() && u > law[k].x) ++k;
        const double t = (u - law[k - 1u].x) / (law[k].x - law[k - 1u].x);
        return law[k - 1u].y + (law[k].y - law[k - 1u].y) * t;
    };
    for (int contour = 1; contour <= fillet.NbContours(); ++contour) {
        const TopoDS_Vertex first = fillet.FirstVertex(contour);
        const TopoDS_Vertex last = fillet.LastVertex(contour);
        if (first.IsNull() || last.IsNull() || first.IsSame(last) || fillet.Closed(contour)) {
            return bad_input(op_index, op, "a variable fillet needs edges with two ends, not a closed loop");
        }
        const gp_Pnt a = BRep_Tool::Pnt(first);
        const gp_Pnt b = BRep_Tool::Pnt(last);
        bool reversed = false;
        for (int axis = 1; axis <= 3; ++axis) {
            if (std::abs(a.Coord(axis) - b.Coord(axis)) <= kLengthTolerance) continue;
            reversed = a.Coord(axis) > b.Coord(axis);
            break;
        }
        const double length = fillet.Length(contour);
        for (int e = 1; e <= fillet.NbEdges(contour); ++e) {
            const TopoDS_Edge edge = fillet.Edge(contour, e);
            // Stations of the edge's ends along the chain, whichever way round it lists them.
            const double s0 = fillet.Abscissa(contour, TopExp::FirstVertex(edge)) / length;
            const double s1 = fillet.Abscissa(contour, TopExp::LastVertex(edge)) / length;
            const double low = std::min(s0, s1);
            const double high = std::max(s0, s1);
            std::vector<gp_Pnt2d> stops{{0.0, radius_at(reversed ? 1.0 - low : low)}};
            for (std::size_t k = 0; k < law.size(); ++k) {
                const double s = reversed ? 1.0 - law[law.size() - 1u - k].x : law[k].x;
                if (s <= low + 1e-9 || s >= high - 1e-9) continue;
                stops.emplace_back((s - low) / (high - low), reversed ? law[law.size() - 1u - k].y : law[k].y);
            }
            stops.emplace_back(1.0, radius_at(reversed ? 1.0 - high : high));
            NCollection_Array1<gp_Pnt2d> radii(1, static_cast<int>(stops.size()));
            for (std::size_t k = 0; k < stops.size(); ++k) radii(static_cast<int>(k) + 1) = stops[k];
            fillet.SetRadius(radii, contour, e);
        }
    }
    return FeatureGraphStatus::success();
}

} // namespace cadkit_internal::feature_graph_ops
