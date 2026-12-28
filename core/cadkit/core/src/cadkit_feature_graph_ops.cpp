#include "cadkit_feature_graph_ops.hpp"

#include "naming_adapters.hpp"

#include <BRepAdaptor_Curve.hxx>
#include <BRepAdaptor_Surface.hxx>
#include <BRepAlgoAPI_Common.hxx>
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepAlgoAPI_Fuse.hxx>
#include <BRepBndLib.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_MakePolygon.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepBuilderAPI_Transform.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepClass_FaceClassifier.hxx>
#include <BRepExtrema_DistShapeShape.hxx>
#include <BRepFilletAPI_MakeChamfer.hxx>
#include <BRepFilletAPI_MakeFillet.hxx>
#include <BRepGProp.hxx>
#include <BRepGProp_Face.hxx>
#include <BRepLib.hxx>
#include <BRepOffsetAPI_DraftAngle.hxx>
#include <BRepOffsetAPI_MakeOffsetShape.hxx>
#include <BRepOffsetAPI_MakePipe.hxx>
#include <BRepOffsetAPI_MakePipeShell.hxx>
#include <BRepOffsetAPI_MakeThickSolid.hxx>
#include <BRepOffsetAPI_ThruSections.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRepPrimAPI_MakeCylinder.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <BRepPrimAPI_MakeRevol.hxx>
#include <BRepPrimAPI_MakeSphere.hxx>
#include <BRepTools.hxx>
#include <BRep_Builder.hxx>
#include <BRep_Tool.hxx>
#include <Bnd_Box.hxx>
#include <GC_MakeArcOfCircle.hxx>
#include <GC_MakeCircle.hxx>
#include <GProp_GProps.hxx>
#include <GeomAbs_CurveType.hxx>
#include <GeomAbs_SurfaceType.hxx>
#include <Geom_BSplineCurve.hxx>
#include <Geom_BezierCurve.hxx>
#include <Geom_Surface.hxx>
#include <NCollection_IndexedDataMap.hxx>
#include <NCollection_IndexedMap.hxx>
#include <NCollection_List.hxx>
#include <TopAbs_Orientation.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp.hxx>
#include <TopExp_Explorer.hxx>
#include <TopLoc_Location.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Compound.hxx>
#include <TopoDS_Edge.hxx>
#include <TopoDS_Face.hxx>
#include <TopoDS_Solid.hxx>
#include <TopoDS_Vertex.hxx>
#include <TopoDS_Wire.hxx>
#include <gp_Ax1.hxx>
#include <gp_Ax2.hxx>
#include <gp_Ax3.hxx>
#include <gp_Dir.hxx>
#include <gp_Pln.hxx>
#include <gp_Pnt.hxx>
#include <gp_Trsf.hxx>
#include <gp_Vec.hxx>

#include <algorithm>
#include <charconv>
#include <cmath>
#include <cstdint>
#include <string>
#include <utility>
#include <vector>

using namespace cadkit_internal;

namespace {

constexpr double kPi = 3.14159265358979323846;

double vec3_len_sq(const cad_vec3& v) {
    return v.x * v.x + v.y * v.y + v.z * v.z;
}

cad_vec3 vec3_normalize(const cad_vec3& v) {
    const double len = std::sqrt(vec3_len_sq(v));
    if (!std::isfinite(len) || len <= 1e-24) {
        return {0.0, 0.0, 1.0};
    }
    return {v.x / len, v.y / len, v.z / len};
}

std::string op_prefix(std::uint32_t index, std::uint32_t opcode) {
    return "feature graph op " + std::to_string(index) + " (" +
           cadkit::feature_graph_opcode_label(opcode) + "): ";
}

naming::NamedShape apply_rigid_trsf(const naming::NamedShape& input, const gp_Trsf& trsf, bool unnamed) {
    BRepBuilderAPI_Transform op(input.shape, trsf, false);
    TopoDS_Shape moved = op.Shape();
    naming::NamedShape out;
    out.shape = std::move(moved);
    out.unnamed = unnamed;
    out.names = unnamed ? naming::unnamed_marker() : naming::carry_rigid(input, out.shape);
    return out;
}

naming::NamedShape apply_copy_trsf(const naming::NamedShape& input, const gp_Trsf& trsf, bool unnamed) {
    BRepBuilderAPI_Transform op(input.shape, trsf, true);
    TopoDS_Shape moved = op.Shape();
    naming::NamedShape out;
    out.shape = std::move(moved);
    out.unnamed = unnamed;
    if (unnamed) {
        out.names = naming::unnamed_marker();
    } else {
        naming::AlgorithmHistory<BRepBuilderAPI_Transform> history(op);
        out.names = naming::propagate({input}, &history, out.shape);
    }
    return out;
}

cadkit::FeatureGraphStatus combine_pattern_copies(
    std::uint32_t op_index,
    std::uint32_t opcode,
    std::vector<naming::NamedShape>& copies,
    bool unnamed,
    naming::NamedShape& out_result) {
    if (copies.empty()) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, opcode) + "pattern produced no instances");
    }
    if (copies.size() == 1u) {
        out_result = std::move(copies[0]);
        return cadkit::FeatureGraphStatus::success();
    }

    // Fast path: if all instance AABBs are pairwise disjoint, a TopoDS_Compound is
    // exact, avoids BOP overhead, and works natively as multi-solid Cut/Fuse tools.
    // Otherwise run a single-pass general BRepAlgoAPI_Fuse so overlapping instances
    // merge cleanly with exact volume parity against Manifold.
    std::vector<Bnd_Box> boxes(copies.size());
    bool any_overlap = false;
    for (std::size_t k = 0; k < copies.size(); ++k) {
        BRepBndLib::AddOptimal(copies[k].shape, boxes[k], true, false);
        boxes[k].Enlarge(1e-5);
        for (std::size_t prev = 0; prev < k && !any_overlap; ++prev) {
            if (!boxes[k].IsOut(boxes[prev])) {
                any_overlap = true;
            }
        }
    }

    if (!any_overlap) {
        BRep_Builder builder;
        TopoDS_Compound compound;
        builder.MakeCompound(compound);
        for (const auto& copy : copies) {
            builder.Add(compound, copy.shape);
        }
        out_result.shape = compound;
        out_result.unnamed = unnamed;
        out_result.names = unnamed ? naming::unnamed_marker() : naming::propagate(copies, nullptr, compound);
        return cadkit::FeatureGraphStatus::success();
    }

    BRepAlgoAPI_Fuse operation;
    NCollection_List<TopoDS_Shape> arguments;
    arguments.Append(copies[0].shape);
    NCollection_List<TopoDS_Shape> tools;
    for (std::size_t k = 1u; k < copies.size(); ++k) {
        tools.Append(copies[k].shape);
    }
    operation.SetArguments(arguments);
    operation.SetTools(tools);
    operation.SetNonDestructive(true);
    operation.SetToFillHistory(!unnamed);
    operation.SetRunParallel(false);
    operation.Build();
    if (!operation.IsDone() || operation.HasErrors()) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, opcode) + "OCCT pattern fuse failed");
    }
    const TopoDS_Shape shape = operation.Shape();
    if (shape.IsNull() || !BRepCheck_Analyzer(shape).IsValid()) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, opcode) + "OCCT pattern fuse produced invalid topology");
    }
    out_result.shape = shape;
    out_result.unnamed = unnamed;
    if (unnamed) {
        out_result.names = naming::unnamed_marker();
    } else {
        naming::AlgorithmHistory<BRepAlgoAPI_Fuse> history(operation);
        out_result.names = naming::propagate(copies, &history, out_result.shape);
    }
    return cadkit::FeatureGraphStatus::success();
}

naming::NamedShape build_cylinder_solid(
    const cad_vec3& origin,
    const cad_vec3& axis,
    double from_val,
    double to_val,
    double radius,
    bool unnamed) {
    const double length = to_val - from_val;
    BRepPrimAPI_MakeCylinder builder(radius, length);
    TopoDS_Shape raw = builder.Shape();

    naming::NamedShape base;
    base.shape = raw;
    base.unnamed = unnamed;
    if (unnamed) {
        base.names = naming::unnamed_marker();
    } else {
        auto& faces = builder.Cylinder();
        base.names = naming::role_names(raw, {
            {faces.LateralFace(), "cyl.side"},
            {faces.TopFace(), "cyl.top"},
            {faces.BottomFace(), "cyl.bottom"}
        });
    }

    const gp_Dir dz(axis.x, axis.y, axis.z);
    const gp_Vec helper = (std::abs(dz.Z()) < 0.9) ? gp_Vec(0.0, 0.0, 1.0) : gp_Vec(1.0, 0.0, 0.0);
    const gp_Vec dz_vec(dz.X(), dz.Y(), dz.Z());
    const gp_Vec proj = helper - dz_vec * helper.Dot(dz_vec);
    const gp_Dir dx(proj);
    const gp_Dir dy = dz.Crossed(dx);
    const gp_Pnt start(
        origin.x + dz.X() * from_val,
        origin.y + dz.Y() * from_val,
        origin.z + dz.Z() * from_val);

    gp_Trsf trsf;
    trsf.SetValues(
        dx.X(), dy.X(), dz.X(), start.X(),
        dx.Y(), dy.Y(), dz.Y(), start.Y(),
        dx.Z(), dy.Z(), dz.Z(), start.Z());
    return apply_rigid_trsf(base, trsf, unnamed);
}

template <typename Operation>
cadkit::FeatureGraphStatus run_boolean_op(
    std::uint32_t op_index,
    std::uint32_t opcode,
    const naming::NamedShape& first,
    const naming::NamedShape& second,
    bool unnamed,
    naming::NamedShape& out_result) {
    Operation operation;
    NCollection_List<TopoDS_Shape> arguments;
    arguments.Append(first.shape);
    NCollection_List<TopoDS_Shape> tools;
    tools.Append(second.shape);
    operation.SetArguments(arguments);
    operation.SetTools(tools);
    operation.SetNonDestructive(true);
    operation.SetToFillHistory(!unnamed);
    operation.SetRunParallel(true);
    operation.Build();

    if (!operation.IsDone() || operation.HasErrors()) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, opcode) + "OCCT boolean operation failed");
    }
    const TopoDS_Shape shape = operation.Shape();
    if (shape.IsNull() || !BRepCheck_Analyzer(shape).IsValid()) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, opcode) + "OCCT boolean produced invalid topology");
    }

    out_result.shape = shape;
    out_result.unnamed = unnamed;
    if (unnamed) {
        out_result.names = naming::unnamed_marker();
    } else {
        naming::AlgorithmHistory<Operation> history(operation);
        out_result.names = naming::propagate({first, second}, &history, out_result.shape);
    }
    return cadkit::FeatureGraphStatus::success();
}

bool compute_face_outward_normal(const TopoDS_Face& face, cad_vec3& out_normal) {
    const BRepAdaptor_Surface adaptor(face);
    if (adaptor.GetType() == GeomAbs_Plane) {
        gp_Dir dir = adaptor.Plane().Axis().Direction();
        if (face.Orientation() == TopAbs_REVERSED) {
            dir.Reverse();
        }
        out_normal = {dir.X(), dir.Y(), dir.Z()};
        return true;
    }

    TopLoc_Location location;
    const auto surface = BRep_Tool::Surface(face, location);
    if (surface.IsNull()) {
        return false;
    }
    double u_min = 0.0;
    double u_max = 0.0;
    double v_min = 0.0;
    double v_max = 0.0;
    BRepTools::UVBounds(face, u_min, u_max, v_min, v_max);
    if (!std::isfinite(u_min) || !std::isfinite(u_max) ||
        !std::isfinite(v_min) || !std::isfinite(v_max)) {
        return false;
    }
    const double u_mid = u_min + (u_max - u_min) * 0.5;
    const double v_mid = v_min + (v_max - v_min) * 0.5;
    gp_Pnt point;
    gp_Vec du;
    gp_Vec dv;
    surface->D1(u_mid, v_mid, point, du, dv);
    du.Transform(location.Transformation());
    dv.Transform(location.Transformation());
    gp_Vec normal = du.Crossed(dv);
    if (normal.SquareMagnitude() <= 1e-30) {
        BRepGProp_Face prop_face(face);
        prop_face.Normal(u_mid, v_mid, point, normal);
    }
    if (normal.SquareMagnitude() <= 1e-30) {
        return false;
    }
    normal.Normalize();
    if (face.Orientation() == TopAbs_REVERSED) {
        normal.Reverse();
    }
    if (!std::isfinite(normal.X()) || !std::isfinite(normal.Y()) || !std::isfinite(normal.Z())) {
        return false;
    }
    out_normal = {normal.X(), normal.Y(), normal.Z()};
    return true;
}

bool is_linear_edge_parallel_to_axis(const TopoDS_Edge& edge, const cad_vec3& unit_axis) {
    const BRepAdaptor_Curve curve(edge);
    const auto type = curve.GetType();
    bool is_line = (type == GeomAbs_Line);
    if (!is_line && type == GeomAbs_BSplineCurve) {
        const auto bs = curve.BSpline();
        is_line = !bs.IsNull() && bs->Degree() == 1 && bs->NbPoles() == 2 && !bs->IsPeriodic();
    } else if (!is_line && type == GeomAbs_BezierCurve) {
        const auto bz = curve.Bezier();
        is_line = !bz.IsNull() && bz->Degree() == 1 && bz->NbPoles() == 2;
    }
    if (!is_line) {
        return false;
    }
    const double u0 = curve.FirstParameter();
    const double u1 = curve.LastParameter();
    if (!std::isfinite(u0) || !std::isfinite(u1) || u1 < u0) {
        return false;
    }
    gp_Pnt pt;
    gp_Vec tang;
    curve.D1(u0 + (u1 - u0) * 0.5, pt, tang);
    if (tang.SquareMagnitude() <= 1e-30) {
        return false;
    }
    tang.Normalize();
    const double dot = tang.X() * unit_axis.x + tang.Y() * unit_axis.y + tang.Z() * unit_axis.z;
    return std::isfinite(dot) && std::abs(dot) >= 0.95;
}

const std::vector<std::string>& tag_fields_of(const cadkit::FeatureGraphRequest& request, std::uint32_t op_index) {
    static const std::vector<std::string> none;
    return op_index < request.tag_fields.size() ? request.tag_fields[op_index] : none;
}

// Resolves the element indices an op picks (FeatureGraphRequest::tag_fields) on `source`.
cadkit::FeatureGraphStatus read_picks(
    std::uint32_t op_index,
    const cad_feature_op& op,
    const std::vector<std::string>& fields,
    const TopoDS_Shape& source,
    TopAbs_ShapeEnum kind,
    std::vector<TopoDS_Shape>& out_picks) {
    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> elements;
    TopExp::MapShapes(source, kind, elements);
    for (const auto& field : fields) {
        int index = -1;
        const char* end = field.data() + field.size();
        const auto parsed = std::from_chars(field.data(), end, index);
        if (parsed.ec != std::errc() || parsed.ptr != end || index < 0 || index >= elements.Extent()) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(op_index, op.opcode) + "picks an unknown element \"" + field + "\"");
        }
        out_picks.push_back(elements(index + 1));
    }
    return cadkit::FeatureGraphStatus::success();
}

template <typename Builder>
cadkit::FeatureGraphStatus run_edge_finish_op(
    std::uint32_t op_index,
    const cadkit::FeatureGraphRequest& request,
    const cad_feature_op& op,
    const naming::NamedShape& source,
    bool unnamed,
    naming::NamedShape& out_result) {
    const double amount = op.p0;
    const std::uint32_t flags = op.flags;
    const std::uint32_t geom_flags = flags & (
        CAD_FEATURE_EDGE_SELECT_TOP |
        CAD_FEATURE_EDGE_SELECT_BOTTOM |
        CAD_FEATURE_EDGE_SELECT_VERTICAL);
    const bool has_tag_filter = (flags & CAD_FEATURE_EDGE_SELECT_FEATURE_TAG) != 0u;

    std::string target_atom_tag;
    if (has_tag_filter) {
        if (unnamed || !source.names || naming::is_unnamed_marker(source.names)) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(op_index, op.opcode) +
                    "feature_tag edge selector requires topological naming (cannot use CAD_FEATURE_GRAPH_FLAG_UNNAMED)");
        }
        const auto tag_idx = static_cast<std::size_t>(op.tool);
        if (tag_idx >= request.feature_tags.size() || request.feature_tags[tag_idx].empty()) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(op_index, op.opcode) +
                    "feature_tag edge selector requires non-empty feature_tags for op " + std::to_string(op.tool));
        }
        target_atom_tag = naming::atom(request.feature_tags[tag_idx]);
    }

    const cad_vec3 unit_axis = (vec3_len_sq(op.a) > 1e-24)
        ? vec3_normalize(op.a)
        : cad_vec3{0.0, 0.0, 1.0};

    Builder operation(source.shape);
    std::size_t matched_edges = 0u;

    using ShapeIndexMap = NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher>;
    using ShapeListMap = NCollection_IndexedDataMap<TopoDS_Shape, NCollection_List<TopoDS_Shape>, TopTools_ShapeMapHasher>;

    const auto& picked = tag_fields_of(request, op_index);
    if (!picked.empty()) {
        std::vector<TopoDS_Shape> edges;
        auto st = read_picks(op_index, op, picked, source.shape, TopAbs_EDGE, edges);
        if (!st.ok()) return st;
        for (const auto& edge : edges) operation.Add(amount, TopoDS::Edge(edge));
        matched_edges = edges.size();
    } else if (flags == CAD_FEATURE_EDGE_SELECT_ALL) {
        ShapeIndexMap edge_map;
        TopExp::MapShapes(source.shape, TopAbs_EDGE, edge_map);
        for (int e = 1; e <= edge_map.Extent(); ++e) {
            const TopoDS_Edge edge = TopoDS::Edge(edge_map(e));
            if (BRep_Tool::Degenerated(edge)) continue;
            operation.Add(amount, edge);
            ++matched_edges;
        }
    } else {
        ShapeIndexMap edge_map;
        ShapeIndexMap face_map;
        ShapeListMap edge_to_faces;
        TopExp::MapShapes(source.shape, TopAbs_EDGE, edge_map);
        TopExp::MapShapes(source.shape, TopAbs_FACE, face_map);
        TopExp::MapShapesAndAncestors(source.shape, TopAbs_EDGE, TopAbs_FACE, edge_to_faces);

        const int face_count = face_map.Extent();
        std::vector<bool> face_has_normal(static_cast<std::size_t>(face_count), false);
        std::vector<cad_vec3> face_normals(static_cast<std::size_t>(face_count), {0.0, 0.0, 0.0});
        if ((geom_flags & (CAD_FEATURE_EDGE_SELECT_TOP | CAD_FEATURE_EDGE_SELECT_BOTTOM)) != 0u) {
            for (int f = 1; f <= face_count; ++f) {
                cad_vec3 n{0.0, 0.0, 0.0};
                if (compute_face_outward_normal(TopoDS::Face(face_map(f)), n)) {
                    face_has_normal[static_cast<std::size_t>(f - 1)] = true;
                    face_normals[static_cast<std::size_t>(f - 1)] = n;
                }
            }
        }

        const std::vector<std::string>* face_names = nullptr;
        const std::vector<std::string>* edge_names = nullptr;
        const std::vector<std::vector<std::string>>* face_aliases = nullptr;
        if (has_tag_filter) {
            face_names = &source.names->names(source.shape, naming::ElementKind::Face);
            edge_names = &source.names->names(source.shape, naming::ElementKind::Edge);
            face_aliases = &source.names->aliases(naming::ElementKind::Face);
        }

        constexpr double kNormalAlignThreshold = 0.95;

        for (int e = 1; e <= edge_map.Extent(); ++e) {
            const TopoDS_Edge edge = TopoDS::Edge(edge_map(e));
            if (BRep_Tool::Degenerated(edge)) continue;
            if (!edge_to_faces.Contains(edge)) continue;

            std::vector<std::size_t> adj_faces;
            for (const auto& f_shape : edge_to_faces.FindFromKey(edge)) {
                const int f_idx = face_map.FindIndex(f_shape);
                if (f_idx <= 0) continue;
                const auto zero_idx = static_cast<std::size_t>(f_idx - 1);
                if (std::find(adj_faces.begin(), adj_faces.end(), zero_idx) == adj_faces.end()) {
                    adj_faces.push_back(zero_idx);
                }
            }
            // Skip seam edges (both sides on the same face) and open boundary edges.
            if (adj_faces.size() < 2u) continue;

            bool geom_ok = (geom_flags == 0u);
            if (!geom_ok) {
                if ((geom_flags & CAD_FEATURE_EDGE_SELECT_TOP) != 0u) {
                    for (std::size_t f_idx : adj_faces) {
                        if (face_has_normal[f_idx]) {
                            const auto& n = face_normals[f_idx];
                            const double dot = n.x * unit_axis.x + n.y * unit_axis.y + n.z * unit_axis.z;
                            if (dot >= kNormalAlignThreshold) {
                                geom_ok = true;
                                break;
                            }
                        }
                    }
                }
                if (!geom_ok && (geom_flags & CAD_FEATURE_EDGE_SELECT_BOTTOM) != 0u) {
                    for (std::size_t f_idx : adj_faces) {
                        if (face_has_normal[f_idx]) {
                            const auto& n = face_normals[f_idx];
                            const double dot = n.x * unit_axis.x + n.y * unit_axis.y + n.z * unit_axis.z;
                            if (dot <= -kNormalAlignThreshold) {
                                geom_ok = true;
                                break;
                            }
                        }
                    }
                }
                if (!geom_ok && (geom_flags & CAD_FEATURE_EDGE_SELECT_VERTICAL) != 0u) {
                    if (is_linear_edge_parallel_to_axis(edge, unit_axis)) {
                        geom_ok = true;
                    }
                }
            }
            if (!geom_ok) continue;

            bool tag_ok = !has_tag_filter;
            if (has_tag_filter) {
                const auto e_idx = static_cast<std::size_t>(e - 1);
                if (e_idx < edge_names->size() &&
                    naming::creator_tag((*edge_names)[e_idx]) == target_atom_tag) {
                    tag_ok = true;
                }
                for (std::size_t f_idx : adj_faces) {
                    if (tag_ok) break;
                    if (f_idx < face_names->size() &&
                        naming::creator_tag((*face_names)[f_idx]) == target_atom_tag) {
                        tag_ok = true;
                        break;
                    }
                    if (f_idx < face_aliases->size()) {
                        for (const auto& alias : (*face_aliases)[f_idx]) {
                            if (naming::creator_tag(alias) == target_atom_tag) {
                                tag_ok = true;
                                break;
                            }
                        }
                    }
                }
            }
            if (!tag_ok) continue;

            operation.Add(amount, edge);
            ++matched_edges;
        }
    }

    if (matched_edges == 0u) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            op_prefix(op_index, op.opcode) + "edge finish selector matched 0 edges");
    }
    if (op.p1 > 0.0) {
        const auto expected_count = static_cast<std::size_t>(std::llround(op.p1));
        if (matched_edges != expected_count) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(op_index, op.opcode) + "edge finish selector matched " +
                    std::to_string(matched_edges) + " edge(s), expected " + std::to_string(expected_count));
        }
    }
    operation.Build();
    if (!operation.IsDone() || operation.Shape().IsNull() || !BRepCheck_Analyzer(operation.Shape()).IsValid()) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, op.opcode) + "edge finish produced invalid topology");
    }
    out_result.shape = operation.Shape();
    out_result.unnamed = unnamed;
    out_result.names = unnamed ? naming::unnamed_marker() : operation_names(source, operation);
    return cadkit::FeatureGraphStatus::success();
}

cadkit::FeatureGraphStatus build_occt_loft_solid(
    std::uint32_t op_index,
    const cad_feature_op& op,
    const cadkit::FeatureGraphFrame& frame,
    const std::vector<double>& stations,
    const std::vector<std::vector<cad_vec2>>& sections,
    bool ruled,
    bool unnamed,
    naming::NamedShape& out_produced) {
    auto point_3d = [&](const cad_vec2& uv, double z_station) -> gp_Pnt {
        return gp_Pnt(
            op.a.x + uv.x * frame.dx.x + uv.y * frame.dy.x + z_station * frame.dz.x,
            op.a.y + uv.x * frame.dx.y + uv.y * frame.dy.y + z_station * frame.dz.y,
            op.a.z + uv.x * frame.dx.z + uv.y * frame.dy.z + z_station * frame.dz.z);
    };

    BRepOffsetAPI_ThruSections loft(true, ruled);
    loft.CheckCompatibility(true);

    std::vector<naming::NamedShape> named_wires;
    named_wires.reserve(sections.size());
    for (std::size_t k = 0; k < sections.size(); ++k) {
        const auto& loop = sections[k];
        const double z = stations[k];
        BRepBuilderAPI_MakePolygon poly;
        for (const auto& uv : loop) {
            poly.Add(point_3d(uv, z));
        }
        poly.Close();
        if (!poly.IsDone()) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                op_prefix(op_index, op.opcode) + "failed to build closed section wire " + std::to_string(k));
        }
        const TopoDS_Wire wire = poly.Wire();
        loft.AddWire(wire);

        naming::NamedShape named_wire;
        named_wire.shape = wire;
        named_wire.unnamed = unnamed;
        if (unnamed) {
            named_wire.names = naming::unnamed_marker();
        } else {
            auto map = naming::editable_copy(*naming::index_names(wire));
            naming::ShapeIndex edge_index;
            naming::ShapeIndex vertex_index;
            TopExp::MapShapes(wire, TopAbs_EDGE, edge_index);
            TopExp::MapShapes(wire, TopAbs_VERTEX, vertex_index);
            const std::size_t n = loop.size();
            for (int e = 1; e <= edge_index.Extent(); ++e) {
                TopoDS_Vertex va;
                TopoDS_Vertex vb;
                TopExp::Vertices(TopoDS::Edge(edge_index(e)), va, vb);
                const gp_Pnt pa = BRep_Tool::Pnt(va);
                const gp_Pnt pb = BRep_Tool::Pnt(vb);
                for (std::size_t s = 0; s < n; ++s) {
                    const gp_Pnt p = point_3d(loop[s], z);
                    const gp_Pnt q = point_3d(loop[(s + 1u) % n], z);
                    if ((pa.Distance(p) < 1e-6 && pb.Distance(q) < 1e-6) ||
                        (pa.Distance(q) < 1e-6 && pb.Distance(p) < 1e-6)) {
                        map->edges[static_cast<std::size_t>(e - 1)] = "seg." + std::to_string(s);
                        break;
                    }
                }
            }
            for (int v = 1; v <= vertex_index.Extent(); ++v) {
                const gp_Pnt pos = BRep_Tool::Pnt(TopoDS::Vertex(vertex_index(v)));
                for (std::size_t s = 0; s < n; ++s) {
                    if (pos.Distance(point_3d(loop[s], z)) < 1e-6) {
                        map->vertices[static_cast<std::size_t>(v - 1)] = "pt." + std::to_string(s);
                        break;
                    }
                }
            }
            named_wire.names = map;
        }
        named_wires.push_back(std::move(named_wire));
    }

    loft.Build();
    if (!loft.IsDone() || loft.Shape().IsNull()) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, op.opcode) + "OCCT loft failed");
    }

    TopoDS_Shape shape = loft.Shape();
    GProp_GProps vol_props;
    BRepGProp::VolumeProperties(shape, vol_props);
    if (vol_props.Mass() < 0.0 && shape.ShapeType() == TopAbs_SOLID) {
        TopoDS_Solid solid = TopoDS::Solid(shape);
        BRepLib::OrientClosedSolid(solid);
        shape = solid;
        BRepGProp::VolumeProperties(shape, vol_props);
    }

    if (!BRepCheck_Analyzer(shape).IsValid() || !std::isfinite(vol_props.Mass()) || vol_props.Mass() <= 0.0) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, op.opcode) + "OCCT loft produced invalid or zero-volume topology");
    }

    out_produced.shape = shape;
    out_produced.unnamed = unnamed;
    out_produced.names = unnamed ? naming::unnamed_marker() : naming::loft_names(named_wires, loft);
    return cadkit::FeatureGraphStatus::success();
}

cadkit::FeatureGraphStatus build_occt_pipe_solid(
    std::uint32_t op_index,
    std::uint32_t opcode,
    const std::vector<cad_vec3>& spine_pts,
    const std::vector<cadkit::FeatureGraphSweepFrame>& frames,
    bool closed,
    const std::vector<cad_vec2>& loop,
    const cad_vec3& profile_origin,
    const cad_vec3& profile_x,
    const cad_vec3& profile_y,
    const std::string& edge_prefix,
    bool unnamed,
    naming::NamedShape& out_solid,
    bool force_frame_loft = false) {
    BRepBuilderAPI_MakePolygon spine_poly;
    if (closed) {
        const gp_Pnt mid0(
            0.5 * (spine_pts[0].x + spine_pts[1].x),
            0.5 * (spine_pts[0].y + spine_pts[1].y),
            0.5 * (spine_pts[0].z + spine_pts[1].z));
        spine_poly.Add(mid0);
        for (std::size_t k = 1u; k < spine_pts.size(); ++k) {
            spine_poly.Add(gp_Pnt(spine_pts[k].x, spine_pts[k].y, spine_pts[k].z));
        }
        spine_poly.Add(gp_Pnt(spine_pts[0].x, spine_pts[0].y, spine_pts[0].z));
        spine_poly.Close();
    } else {
        for (const auto& pt : spine_pts) {
            spine_poly.Add(gp_Pnt(pt.x, pt.y, pt.z));
        }
    }
    if (!spine_poly.IsDone()) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, opcode) + "failed to build 3D sweep spine wire");
    }
    const TopoDS_Wire spine_wire = spine_poly.Wire();

    auto point_3d = [&](const cad_vec2& uv) -> gp_Pnt {
        return gp_Pnt(
            profile_origin.x + uv.x * profile_x.x + uv.y * profile_y.x,
            profile_origin.y + uv.x * profile_x.y + uv.y * profile_y.y,
            profile_origin.z + uv.x * profile_x.z + uv.y * profile_y.z);
    };

    BRepBuilderAPI_MakePolygon prof_poly;
    for (const auto& uv : loop) {
        prof_poly.Add(point_3d(uv));
    }
    prof_poly.Close();
    if (!prof_poly.IsDone()) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, opcode) + "failed to build closed sweep profile wire");
    }
    const TopoDS_Wire prof_wire = prof_poly.Wire();

    naming::NamedShape named_prof;
    named_prof.shape = prof_wire;
    named_prof.unnamed = unnamed;
    if (unnamed) {
        named_prof.names = naming::unnamed_marker();
    } else {
        auto map = naming::editable_copy(*naming::index_names(prof_wire));
        naming::ShapeIndex edge_index;
        naming::ShapeIndex vertex_index;
        TopExp::MapShapes(prof_wire, TopAbs_EDGE, edge_index);
        TopExp::MapShapes(prof_wire, TopAbs_VERTEX, vertex_index);
        const std::size_t n = loop.size();
        for (int e = 1; e <= edge_index.Extent(); ++e) {
            TopoDS_Vertex va, vb;
            TopExp::Vertices(TopoDS::Edge(edge_index(e)), va, vb);
            const gp_Pnt pa = BRep_Tool::Pnt(va);
            const gp_Pnt pb = BRep_Tool::Pnt(vb);
            for (std::size_t s = 0; s < n; ++s) {
                const gp_Pnt p = point_3d(loop[s]);
                const gp_Pnt q = point_3d(loop[(s + 1u) % n]);
                if ((pa.Distance(p) < 1e-6 && pb.Distance(q) < 1e-6) ||
                    (pa.Distance(q) < 1e-6 && pb.Distance(p) < 1e-6)) {
                    map->edges[static_cast<std::size_t>(e - 1)] = edge_prefix + "seg." + std::to_string(s);
                    break;
                }
            }
        }
        for (int v = 1; v <= vertex_index.Extent(); ++v) {
            const gp_Pnt pos = BRep_Tool::Pnt(TopoDS::Vertex(vertex_index(v)));
            for (std::size_t s = 0; s < n; ++s) {
                if (pos.Distance(point_3d(loop[s])) < 1e-6) {
                    map->vertices[static_cast<std::size_t>(v - 1)] = edge_prefix + "pt." + std::to_string(s);
                    break;
                }
            }
        }
        named_prof.names = map;
    }

    auto try_build_pipe = [&](BRepBuilderAPI_TransitionMode mode, TopoDS_Shape& built_shape,
                              naming::ElementMapPtr& built_names) -> bool {
        try {
            BRepOffsetAPI_MakePipeShell pipe(spine_wire);
            pipe.SetDiscreteMode();
            pipe.SetTransitionMode(mode);
            pipe.Add(prof_wire, false, false);
            pipe.Build();
            if (!pipe.IsDone() || !pipe.MakeSolid()) {
                return false;
            }
            TopoDS_Shape candidate = pipe.Shape();
            if (candidate.IsNull()) {
                return false;
            }
            GProp_GProps vol_props;
            BRepGProp::VolumeProperties(candidate, vol_props);
            if (vol_props.Mass() < 0.0 && candidate.ShapeType() == TopAbs_SOLID) {
                TopoDS_Solid solid = TopoDS::Solid(candidate);
                BRepLib::OrientClosedSolid(solid);
                candidate = solid;
                BRepGProp::VolumeProperties(candidate, vol_props);
            }
            if (!BRepCheck_Analyzer(candidate).IsValid() ||
                !std::isfinite(vol_props.Mass()) || vol_props.Mass() <= 0.0) {
                return false;
            }
            built_shape = candidate;
            built_names = unnamed ? naming::unnamed_marker() : naming::pipe_shell_names(named_prof, pipe, candidate);
            return true;
        } catch (const Standard_Failure&) {
            return false;
        }
    };

    auto try_build_bishop_ruled_loft = [&](TopoDS_Shape& built_shape,
                                           naming::ElementMapPtr& built_names) -> bool {
        if (closed || frames.size() < 2u) {
            return false;
        }
        try {
            BRepOffsetAPI_ThruSections loft(true, true);
            loft.CheckCompatibility(false);
            std::vector<naming::NamedShape> named_wires;
            named_wires.reserve(frames.size());
            for (const auto& fr : frames) {
                BRepBuilderAPI_MakePolygon sec_poly;
                for (const auto& uv : loop) {
                    sec_poly.Add(gp_Pnt(
                        fr.origin.x + uv.x * fr.x_axis.x + uv.y * fr.y_axis.x,
                        fr.origin.y + uv.x * fr.x_axis.y + uv.y * fr.y_axis.y,
                        fr.origin.z + uv.x * fr.x_axis.z + uv.y * fr.y_axis.z));
                }
                sec_poly.Close();
                if (!sec_poly.IsDone()) {
                    return false;
                }
                const TopoDS_Wire sec_wire = sec_poly.Wire();
                loft.AddWire(sec_wire);
                naming::NamedShape nw;
                nw.shape = sec_wire;
                nw.unnamed = unnamed;
                nw.names = unnamed ? naming::unnamed_marker() : naming::index_names(sec_wire);
                named_wires.push_back(std::move(nw));
            }
            loft.Build();
            if (!loft.IsDone() || loft.Shape().IsNull()) {
                return false;
            }
            TopoDS_Shape candidate = loft.Shape();
            GProp_GProps vol_props;
            BRepGProp::VolumeProperties(candidate, vol_props);
            if (vol_props.Mass() < 0.0 && candidate.ShapeType() == TopAbs_SOLID) {
                TopoDS_Solid solid = TopoDS::Solid(candidate);
                BRepLib::OrientClosedSolid(solid);
                candidate = solid;
                BRepGProp::VolumeProperties(candidate, vol_props);
            }
            if (!BRepCheck_Analyzer(candidate).IsValid() ||
                !std::isfinite(vol_props.Mass()) || vol_props.Mass() <= 0.0) {
                return false;
            }
            built_shape = candidate;
            built_names = unnamed ? naming::unnamed_marker() : naming::loft_names(named_wires, loft);
            return true;
        } catch (const Standard_Failure&) {
            return false;
        }
    };

    TopoDS_Shape shape;
    naming::ElementMapPtr names;
    const bool built = force_frame_loft
        ? try_build_bishop_ruled_loft(shape, names)
        : (try_build_pipe(BRepBuilderAPI_RightCorner, shape, names) ||
           try_build_bishop_ruled_loft(shape, names));
    if (!built) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, opcode) + "OCCT sweep failed to build valid solid");
    }

    out_solid.shape = shape;
    out_solid.unnamed = unnamed;
    out_solid.names = std::move(names);
    return cadkit::FeatureGraphStatus::success();
}

cadkit::FeatureGraphStatus run_shell_op(
    std::uint32_t op_index,
    const cadkit::FeatureGraphRequest& request,
    const cad_feature_op& op,
    const naming::NamedShape& source,
    bool unnamed,
    naming::NamedShape& out_result) {
    TopoDS_Shape solid_shape = source.shape;
    if (solid_shape.ShapeType() != TopAbs_SOLID) {
        TopExp_Explorer exp(solid_shape, TopAbs_SOLID);
        if (!exp.More()) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(op_index, op.opcode) + "shell target contains no solid");
        }
        TopoDS_Shape first_solid = exp.Current();
        exp.Next();
        if (exp.More()) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(op_index, op.opcode) + "shell requires a single solid");
        }
        solid_shape = first_solid;
    }

    const std::uint32_t select_flags = op.flags & cadkit::kFeatureShellFaceSelectMask;
    const std::uint32_t dir_flags = select_flags & (
        CAD_FEATURE_FACE_SELECT_TOP |
        CAD_FEATURE_FACE_SELECT_BOTTOM |
        CAD_FEATURE_FACE_SELECT_FRONT |
        CAD_FEATURE_FACE_SELECT_BACK |
        CAD_FEATURE_FACE_SELECT_LEFT |
        CAD_FEATURE_FACE_SELECT_RIGHT);
    const bool has_tag_filter = (select_flags & CAD_FEATURE_FACE_SELECT_FEATURE_TAG) != 0u;
    const bool outward = (op.flags & CAD_FEATURE_OP_FLAG_SHELL_OUTWARD) != 0u;
    const double signed_thickness = outward ? op.p0 : -op.p0;

    std::string target_atom_tag;
    if (has_tag_filter) {
        if (unnamed || !source.names || naming::is_unnamed_marker(source.names)) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(op_index, op.opcode) +
                    "feature_tag face selector requires topological naming (cannot use CAD_FEATURE_GRAPH_FLAG_UNNAMED)");
        }
        const auto tag_idx = static_cast<std::size_t>(op.tool);
        if (tag_idx >= request.feature_tags.size() || request.feature_tags[tag_idx].empty()) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(op_index, op.opcode) +
                    "feature_tag face selector requires non-empty feature_tags for op " + std::to_string(op.tool));
        }
        target_atom_tag = naming::atom(request.feature_tags[tag_idx]);
    }

    using ShapeIndexMap = NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher>;
    ShapeIndexMap face_map;
    TopExp::MapShapes(solid_shape, TopAbs_FACE, face_map);
    ShapeIndexMap source_face_map;
    if (has_tag_filter) {
        TopExp::MapShapes(source.shape, TopAbs_FACE, source_face_map);
    }

    NCollection_List<TopoDS_Shape> removed;
    const auto& picked = tag_fields_of(request, op_index);
    if (!picked.empty()) {
        std::vector<TopoDS_Shape> faces;
        auto st = read_picks(op_index, op, picked, source.shape, TopAbs_FACE, faces);
        if (!st.ok()) return st;
        for (const auto& face : faces) removed.Append(face);
    } else if (select_flags != CAD_FEATURE_FACE_SELECT_NONE) {
        const cad_vec3 z_ref = (vec3_len_sq(op.a) > 1e-24) ? vec3_normalize(op.a) : cad_vec3{0.0, 0.0, 1.0};
        const cad_vec3* opt_x = (vec3_len_sq(op.b) > 1e-24) ? &op.b : nullptr;
        const auto ref_frame = cadkit::build_feature_graph_frame(z_ref, opt_x);

        const std::vector<std::string>* face_names = nullptr;
        const std::vector<std::vector<std::string>>* face_aliases = nullptr;
        if (has_tag_filter) {
            face_names = &source.names->names(source.shape, naming::ElementKind::Face);
            face_aliases = &source.names->aliases(naming::ElementKind::Face);
        }

        constexpr double kNormalAlignThreshold = 0.95;
        for (int f = 1; f <= face_map.Extent(); ++f) {
            const TopoDS_Face face = TopoDS::Face(face_map(f));

            bool geom_ok = (dir_flags == 0u);
            if (!geom_ok) {
                cad_vec3 n{0.0, 0.0, 0.0};
                if (compute_face_outward_normal(face, n)) {
                    const double dot_x = n.x * ref_frame.dx.x + n.y * ref_frame.dx.y + n.z * ref_frame.dx.z;
                    const double dot_y = n.x * ref_frame.dy.x + n.y * ref_frame.dy.y + n.z * ref_frame.dy.z;
                    const double dot_z = n.x * ref_frame.dz.x + n.y * ref_frame.dz.y + n.z * ref_frame.dz.z;
                    if (((dir_flags & CAD_FEATURE_FACE_SELECT_TOP) != 0u && dot_z >= kNormalAlignThreshold) ||
                        ((dir_flags & CAD_FEATURE_FACE_SELECT_BOTTOM) != 0u && dot_z <= -kNormalAlignThreshold) ||
                        ((dir_flags & CAD_FEATURE_FACE_SELECT_FRONT) != 0u && dot_y <= -kNormalAlignThreshold) ||
                        ((dir_flags & CAD_FEATURE_FACE_SELECT_BACK) != 0u && dot_y >= kNormalAlignThreshold) ||
                        ((dir_flags & CAD_FEATURE_FACE_SELECT_LEFT) != 0u && dot_x <= -kNormalAlignThreshold) ||
                        ((dir_flags & CAD_FEATURE_FACE_SELECT_RIGHT) != 0u && dot_x >= kNormalAlignThreshold)) {
                        geom_ok = true;
                    }
                }
            }
            if (!geom_ok) continue;

            bool tag_ok = !has_tag_filter;
            if (has_tag_filter) {
                const int src_idx = source_face_map.FindIndex(face);
                if (src_idx > 0) {
                    const auto f_idx = static_cast<std::size_t>(src_idx - 1);
                    if (f_idx < face_names->size() &&
                        naming::creator_tag((*face_names)[f_idx]) == target_atom_tag) {
                        tag_ok = true;
                    }
                    if (!tag_ok && f_idx < face_aliases->size()) {
                        for (const auto& alias : (*face_aliases)[f_idx]) {
                            if (naming::creator_tag(alias) == target_atom_tag) {
                                tag_ok = true;
                                break;
                            }
                        }
                    }
                }
            }
            if (!tag_ok) continue;

            removed.Append(face);
        }

        if (removed.Extent() == 0) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(op_index, op.opcode) + "shell face selector matched 0 faces");
        }
        if (removed.Extent() >= face_map.Extent()) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(op_index, op.opcode) + "shell cannot remove every face of solid");
        }
    }

    if (removed.Extent() == 0) {
        // Closed hollow cavity: offset the closed solid and subtract the inner solid from the outer solid.
        BRepOffsetAPI_MakeOffsetShape offset_maker;
        offset_maker.PerformByJoin(solid_shape, signed_thickness, 1e-3);
        if (!offset_maker.IsDone() || offset_maker.Shape().IsNull()) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                op_prefix(op_index, op.opcode) + "OCCT closed shell offset failed");
        }
        naming::NamedShape offset_named;
        offset_named.shape = offset_maker.Shape();
        offset_named.unnamed = unnamed;
        if (unnamed) {
            offset_named.names = naming::unnamed_marker();
        } else {
            naming::AlgorithmHistory<BRepOffsetAPI_MakeOffsetShape> history(offset_maker);
            offset_named.names = naming::propagate({source}, &history, offset_named.shape);
        }

        const naming::NamedShape& outer = outward ? offset_named : source;
        const naming::NamedShape& inner = outward ? source : offset_named;
        return run_boolean_op<BRepAlgoAPI_Cut>(
            op_index, op.opcode, outer, inner, unnamed, out_result);
    }

    BRepOffsetAPI_MakeThickSolid shell;
    shell.MakeThickSolidByJoin(solid_shape, removed, signed_thickness, 1e-3);
    if (!shell.IsDone() || shell.Shape().IsNull()) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, op.opcode) + "OCCT MakeThickSolidByJoin failed");
    }
    TopoDS_Shape shape = shell.Shape();
    GProp_GProps vol_props;
    BRepGProp::VolumeProperties(shape, vol_props);
    if (!BRepCheck_Analyzer(shape).IsValid() || !std::isfinite(vol_props.Mass()) || vol_props.Mass() <= 0.0) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, op.opcode) + "OCCT shell produced invalid or zero-volume topology");
    }

    out_result.shape = shape;
    out_result.unnamed = unnamed;
    out_result.names = unnamed ? naming::unnamed_marker() : naming::shell_names(source, shell);
    return cadkit::FeatureGraphStatus::success();
}

double ensure_positive_solid_orientation(TopoDS_Shape& shape) {
    GProp_GProps vol_props;
    BRepGProp::VolumeProperties(shape, vol_props);
    if (vol_props.Mass() >= 0.0) {
        return vol_props.Mass();
    }
    if (shape.ShapeType() == TopAbs_SOLID) {
        TopoDS_Solid solid = TopoDS::Solid(shape);
        BRepLib::OrientClosedSolid(solid);
        shape = solid;
    } else if (shape.ShapeType() == TopAbs_COMPOUND) {
        BRep_Builder builder;
        TopoDS_Compound rebuilt;
        builder.MakeCompound(rebuilt);
        for (TopExp_Explorer exp(shape, TopAbs_SOLID); exp.More(); exp.Next()) {
            TopoDS_Solid solid = TopoDS::Solid(exp.Current());
            GProp_GProps sub_props;
            BRepGProp::VolumeProperties(solid, sub_props);
            if (sub_props.Mass() < 0.0) {
                BRepLib::OrientClosedSolid(solid);
            }
            builder.Add(rebuilt, solid);
        }
        shape = rebuilt;
    }
    BRepGProp::VolumeProperties(shape, vol_props);
    return vol_props.Mass();
}

cadkit::FeatureGraphStatus run_draft_op(
    std::uint32_t op_index,
    const cadkit::FeatureGraphRequest& request,
    const cad_feature_op& op,
    const naming::NamedShape& source,
    bool unnamed,
    naming::NamedShape& out_result) {
    TopoDS_Shape solid_shape = source.shape;
    if (solid_shape.ShapeType() != TopAbs_SOLID) {
        TopExp_Explorer exp(solid_shape, TopAbs_SOLID);
        if (!exp.More()) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(op_index, op.opcode) + "draft target contains no solid");
        }
        TopoDS_Shape first_solid = exp.Current();
        exp.Next();
        if (exp.More()) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(op_index, op.opcode) + "draft requires a single solid");
        }
        solid_shape = first_solid;
    }

    const bool has_tag_filter = (op.flags & CAD_FEATURE_FACE_SELECT_FEATURE_TAG) != 0u;
    std::string target_atom_tag;
    if (has_tag_filter) {
        if (unnamed || !source.names || naming::is_unnamed_marker(source.names)) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(op_index, op.opcode) +
                    "feature_tag face selector requires topological naming (cannot use CAD_FEATURE_GRAPH_FLAG_UNNAMED)");
        }
        const auto tag_idx = static_cast<std::size_t>(op.tool);
        if (tag_idx >= request.feature_tags.size() || request.feature_tags[tag_idx].empty()) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(op_index, op.opcode) +
                    "feature_tag face selector requires non-empty feature_tags for op " + std::to_string(op.tool));
        }
        target_atom_tag = naming::atom(request.feature_tags[tag_idx]);
    }

    using ShapeIndexMap = NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher>;
    ShapeIndexMap face_map;
    TopExp::MapShapes(solid_shape, TopAbs_FACE, face_map);
    ShapeIndexMap source_face_map;
    const std::vector<std::string>* face_names = nullptr;
    const std::vector<std::vector<std::string>>* face_aliases = nullptr;
    if (has_tag_filter) {
        TopExp::MapShapes(source.shape, TopAbs_FACE, source_face_map);
        face_names = &source.names->names(source.shape, naming::ElementKind::Face);
        face_aliases = &source.names->aliases(naming::ElementKind::Face);
    }

    const cad_vec3 unit_pull = vec3_normalize(op.b);
    const gp_Dir pull_dir(unit_pull.x, unit_pull.y, unit_pull.z);
    const gp_Pln neutral_plane(gp_Pnt(op.a.x, op.a.y, op.a.z), pull_dir);
    const double angle_rad = op.p0 * (kPi / 180.0);

    std::vector<TopoDS_Shape> picks;
    auto picked = read_picks(
        op_index, op, tag_fields_of(request, op_index), source.shape, TopAbs_FACE, picks);
    if (!picked.ok()) return picked;
    // A picked wall must lie along the pull; the selector takes the walls near enough to it.
    const double max_dot_pull = picks.empty() ? 0.05 : 1e-8;

    BRepOffsetAPI_DraftAngle draft(solid_shape);
    std::size_t matched_faces = 0u;

    for (int f = 1; f <= face_map.Extent(); ++f) {
        const TopoDS_Face face = TopoDS::Face(face_map(f));
        if (!picks.empty() &&
            std::none_of(picks.begin(), picks.end(), [&](const TopoDS_Shape& pick) { return pick.IsSame(face); })) {
            continue;
        }
        cad_vec3 n{0.0, 0.0, 0.0};
        if (!compute_face_outward_normal(face, n)) continue;
        const double dot_pull = n.x * unit_pull.x + n.y * unit_pull.y + n.z * unit_pull.z;
        if (!std::isfinite(dot_pull) || std::abs(dot_pull) > max_dot_pull) continue;

        if (has_tag_filter) {
            bool tag_ok = false;
            const int src_idx = source_face_map.FindIndex(face);
            if (src_idx > 0) {
                const auto f_idx = static_cast<std::size_t>(src_idx - 1);
                if (f_idx < face_names->size() &&
                    naming::creator_tag((*face_names)[f_idx]) == target_atom_tag) {
                    tag_ok = true;
                }
                if (!tag_ok && f_idx < face_aliases->size()) {
                    for (const auto& alias : (*face_aliases)[f_idx]) {
                        if (naming::creator_tag(alias) == target_atom_tag) {
                            tag_ok = true;
                            break;
                        }
                    }
                }
            }
            if (!tag_ok) continue;
        }

        draft.Add(face, pull_dir, angle_rad, neutral_plane);
        if (!draft.AddDone()) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                op_prefix(op_index, op.opcode) + "OCCT DraftAngle rejected selected side face");
        }
        ++matched_faces;
    }

    if (matched_faces == 0u) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            op_prefix(op_index, op.opcode) + "draft face selector matched 0 side faces");
    }

    draft.Build();
    if (!draft.IsDone() || draft.Shape().IsNull()) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, op.opcode) + "OCCT DraftAngle failed to rebuild solid");
    }

    TopoDS_Shape shape = draft.Shape();
    const double vol = ensure_positive_solid_orientation(shape);
    if (!BRepCheck_Analyzer(shape).IsValid() || !std::isfinite(vol) || vol <= 0.0) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, op.opcode) + "OCCT draft produced invalid or zero-volume topology");
    }

    out_result.shape = shape;
    out_result.unnamed = unnamed;
    out_result.names = unnamed ? naming::unnamed_marker() : naming::draft_names(source, draft);
    return cadkit::FeatureGraphStatus::success();
}

void stamp_op(
    naming::NamedShape& entry,
    const std::string& tag,
    const std::vector<naming::NamedShape>& inputs,
    bool unnamed) {
    if (unnamed || !entry.names) return;
    // `cut:bore` names a part of the feature `cut`, innermost part first.
    std::size_t end = tag.size();
    while (true) {
        const std::size_t colon = end == 0 ? std::string::npos : tag.rfind(':', end - 1);
        const std::size_t begin = colon == std::string::npos ? 0 : colon + 1;
        entry.names = naming::stamp(entry.shape, *entry.names, tag.substr(begin, end - begin), inputs);
        if (begin == 0) return;
        end = colon;
    }
}

// The wire of `points` as exact curves: a run of edges on one curve is the arc through its points, and a loop on one
// curve is a circle. A path that is not `closed` has no edge back to its first point. `out_edges` gets each edge of the wire with the curve it is.
bool build_curve_wire(
    const std::vector<gp_Pnt>& points,
    const std::string* curves,
    TopoDS_Wire& out_wire,
    std::vector<std::pair<TopoDS_Edge, std::string>>& out_edges,
    bool closed = true) {
    const std::size_t n = points.size();
    const std::size_t edge_count = closed ? n : n - 1;
    std::size_t first = 0;
    while (closed && first < n && curves[first] == curves[(first + n - 1) % n]) ++first;
    if (first == n) {
        GC_MakeCircle circle(points[0], points[n / 3], points[(2 * n) / 3]);
        if (!circle.IsDone()) return false;
        const TopoDS_Edge edge = BRepBuilderAPI_MakeEdge(circle.Value());
        out_edges.emplace_back(edge, curves[0]);
        out_wire = BRepBuilderAPI_MakeWire(edge);
        return true;
    }
    BRepBuilderAPI_MakeWire wire;
    for (std::size_t done = 0; done < edge_count;) {
        const std::size_t from = (first + done) % n;
        std::size_t count = 1;
        while (done + count < edge_count && curves[(from + count) % n] == curves[from]) ++count;
        const gp_Pnt& start = points[from];
        const gp_Pnt& end = points[(from + count) % n];
        TopoDS_Edge edge;
        if (count == 1) {
            BRepBuilderAPI_MakeEdge line(start, end);
            if (!line.IsDone()) return false;
            edge = line.Edge();
        } else {
            GC_MakeArcOfCircle arc(start, points[(from + count / 2) % n], end);
            if (!arc.IsDone()) return false;
            edge = BRepBuilderAPI_MakeEdge(arc.Value()).Edge();
        }
        wire.Add(edge);
        if (!wire.IsDone()) return false;
        out_edges.emplace_back(wire.Edge(), curves[from]);
        done += count;
    }
    out_wire = wire.Wire();
    return !closed || out_wire.Closed();
}

cadkit::FeatureGraphStatus build_planar_profile_face(
    std::uint32_t op_index,
    std::uint32_t opcode,
    const cad_vec3& origin,
    const cad_vec3& u_dir,
    const cad_vec3& v_dir,
    const cad_vec3& plane_normal,
    const std::vector<std::vector<cad_vec2>>& loops,
    const std::vector<std::string>& profile_names,
    bool unnamed,
    naming::NamedShape& out_face) {
    auto point_3d = [&](const cad_vec2& uv) -> gp_Pnt {
        return gp_Pnt(
            origin.x + uv.x * u_dir.x + uv.y * v_dir.x,
            origin.y + uv.x * u_dir.y + uv.y * v_dir.y,
            origin.z + uv.x * u_dir.z + uv.y * v_dir.z);
    };

    const gp_Ax3 ax3(
        gp_Pnt(origin.x, origin.y, origin.z),
        gp_Dir(plane_normal.x, plane_normal.y, plane_normal.z),
        gp_Dir(u_dir.x, u_dir.y, u_dir.z));
    const gp_Pln plane(ax3);

    std::size_t edge_count = 0;
    for (const auto& loop : loops) edge_count += loop.size();
    const bool has_curves = !profile_names.empty();
    if (has_curves && profile_names.size() != edge_count + 2) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            op_prefix(op_index, opcode) + "profile names must give a tag, a face and one curve per profile edge");
    }

    std::vector<TopoDS_Wire> wires;
    wires.reserve(loops.size());
    std::vector<std::pair<TopoDS_Edge, std::string>> curve_edges;
    std::size_t curve_offset = 2;
    for (std::size_t l = 0; l < loops.size(); ++l) {
        const auto& loop = loops[l];
        if (has_curves) {
            std::vector<gp_Pnt> points;
            points.reserve(loop.size());
            for (const auto& uv : loop) points.push_back(point_3d(uv));
            TopoDS_Wire wire;
            if (!build_curve_wire(points, &profile_names[curve_offset], wire, curve_edges)) {
                return cadkit::FeatureGraphStatus::error(
                    CAD_ERROR_OPERATION_FAILED,
                    op_prefix(op_index, opcode) + "failed to build the curves of profile loop " + std::to_string(l));
            }
            curve_offset += loop.size();
            wires.push_back(wire);
            continue;
        }
        BRepBuilderAPI_MakePolygon poly;
        for (const auto& uv : loop) {
            poly.Add(point_3d(uv));
        }
        poly.Close();
        if (!poly.IsDone()) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                op_prefix(op_index, opcode) + "failed to build closed polygon wire for loop " + std::to_string(l));
        }
        wires.push_back(poly.Wire());
    }

    BRepBuilderAPI_MakeFace outer_maker(plane, wires[0], true);
    if (!outer_maker.IsDone()) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, opcode) + "failed to build planar face from outer profile loop");
    }
    const TopoDS_Face outer_face = outer_maker.Face();

    TopoDS_Face final_face = outer_face;
    if (wires.size() > 1) {
        BRepBuilderAPI_MakeFace with_holes(outer_face);
        for (std::size_t l = 1; l < wires.size(); ++l) {
            BRepExtrema_DistShapeShape dist_outer(wires[l], wires[0]);
            if (!dist_outer.IsDone() || dist_outer.Value() <= 1e-7) {
                return cadkit::FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(op_index, opcode) + "hole loop " + std::to_string(l) +
                        " touches or intersects the outer profile boundary");
            }
            for (std::size_t prev = 1; prev < l; ++prev) {
                BRepExtrema_DistShapeShape dist_hh(wires[l], wires[prev]);
                if (!dist_hh.IsDone() || dist_hh.Value() <= 1e-7) {
                    return cadkit::FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(op_index, opcode) + "hole loops " + std::to_string(prev) +
                            " and " + std::to_string(l) + " touch or overlap");
                }
            }
            const gp_Pnt sample = point_3d(loops[l][0]);
            BRepClass_FaceClassifier cls(outer_face, sample, 1e-7);
            if (cls.State() != TopAbs_IN) {
                return cadkit::FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(op_index, opcode) + "hole loop " + std::to_string(l) +
                        " is not strictly inside the outer profile");
            }
            with_holes.Add(wires[l]);
        }
        if (!with_holes.IsDone()) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                op_prefix(op_index, opcode) + "failed to add hole loops to planar profile face");
        }
        final_face = with_holes.Face();
    }

    if (final_face.IsNull() || !BRepCheck_Analyzer(final_face).IsValid()) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, opcode) + "profile produced an invalid planar face");
    }

    out_face.shape = final_face;
    out_face.unnamed = unnamed;
    if (unnamed) {
        out_face.names = naming::unnamed_marker();
    } else {
        auto map = naming::editable_copy(*naming::index_names(final_face));
        if (!map->faces.empty()) {
            map->faces[0] = "face";
        }
        naming::ShapeIndex edge_index;
        naming::ShapeIndex vertex_index;
        TopExp::MapShapes(final_face, TopAbs_EDGE, edge_index);
        TopExp::MapShapes(final_face, TopAbs_VERTEX, vertex_index);
        if (has_curves) {
            if (!map->faces.empty()) map->faces[0] = naming::atom(profile_names[1]);
            for (const auto& [edge, curve] : curve_edges) {
                const int found = edge_index.FindIndex(edge);
                if (found > 0) map->edges[static_cast<std::size_t>(found - 1)] = naming::atom(curve);
            }
            out_face.names = naming::stamp(final_face, *map, profile_names[0], {});
            return cadkit::FeatureGraphStatus::success();
        }

        for (int e = 1; e <= edge_index.Extent(); ++e) {
            TopoDS_Vertex va, vb;
            TopExp::Vertices(TopoDS::Edge(edge_index(e)), va, vb);
            const gp_Pnt pa = BRep_Tool::Pnt(va);
            const gp_Pnt pb = BRep_Tool::Pnt(vb);
            bool matched = false;
            for (std::size_t l = 0; l < loops.size() && !matched; ++l) {
                const auto& loop = loops[l];
                const std::size_t n = loop.size();
                for (std::size_t k = 0; k < n; ++k) {
                    const gp_Pnt p = point_3d(loop[k]);
                    const gp_Pnt q = point_3d(loop[(k + 1) % n]);
                    if ((pa.Distance(p) < 1e-6 && pb.Distance(q) < 1e-6) ||
                        (pa.Distance(q) < 1e-6 && pb.Distance(p) < 1e-6)) {
                        map->edges[static_cast<std::size_t>(e - 1)] = (l == 0)
                            ? ("seg." + std::to_string(k))
                            : ("hole" + std::to_string(l) + ".seg." + std::to_string(k));
                        matched = true;
                        break;
                    }
                }
            }
        }
        for (int v = 1; v <= vertex_index.Extent(); ++v) {
            const gp_Pnt pos = BRep_Tool::Pnt(TopoDS::Vertex(vertex_index(v)));
            bool matched = false;
            for (std::size_t l = 0; l < loops.size() && !matched; ++l) {
                const auto& loop = loops[l];
                for (std::size_t k = 0; k < loop.size(); ++k) {
                    if (pos.Distance(point_3d(loop[k])) < 1e-6) {
                        map->vertices[static_cast<std::size_t>(v - 1)] = (l == 0)
                            ? ("pt." + std::to_string(k))
                            : ("hole" + std::to_string(l) + ".pt." + std::to_string(k));
                        matched = true;
                        break;
                    }
                }
            }
        }
        out_face.names = map;
    }
    return cadkit::FeatureGraphStatus::success();
}

// The document's loft and sweep: exact curves in place of facets, on the kernel operations the part document uses.
cadkit::FeatureGraphStatus finish_exact_solid(
    std::uint32_t op_index,
    const cad_feature_op& op,
    bool unnamed,
    naming::NamedShape& out_result) {
    GProp_GProps props;
    if (!out_result.shape.IsNull()) BRepGProp::VolumeProperties(out_result.shape, props);
    if (out_result.shape.IsNull() || !BRepCheck_Analyzer(out_result.shape).IsValid() || !(props.Mass() > 0.0)) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, op.opcode) + "exact profiles do not make a solid");
    }
    out_result.unnamed = unnamed;
    if (unnamed) out_result.names = naming::unnamed_marker();
    return cadkit::FeatureGraphStatus::success();
}

cadkit::FeatureGraphStatus run_exact_loft_op(
    std::uint32_t op_index,
    const cad_feature_op& op,
    const std::vector<double>& stations,
    const std::vector<std::vector<cad_vec2>>& sections,
    const std::vector<std::string>& section_names,
    bool unnamed,
    naming::NamedShape& out_result) {
    const auto frame = cadkit::build_feature_graph_frame(op.c, &op.b);
    BRepOffsetAPI_ThruSections loft(true, (op.flags & CAD_FEATURE_OP_FLAG_LOFT_RULED) != 0u);
    std::vector<naming::NamedShape> wires;
    std::size_t offset = 0;
    for (std::size_t k = 0; k < sections.size(); ++k) {
        const std::size_t end = offset + sections[k].size() + 2;
        if (end > section_names.size()) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(op_index, op.opcode) + "loft names must give a tag, a face and one curve per edge of each section");
        }
        const std::vector<std::string> names(section_names.begin() + offset, section_names.begin() + end);
        offset = end;
        const cad_vec3 origin{
            op.a.x + stations[k] * frame.dz.x,
            op.a.y + stations[k] * frame.dz.y,
            op.a.z + stations[k] * frame.dz.z
        };
        naming::NamedShape face;
        auto st = build_planar_profile_face(
            op_index, op.opcode, origin, frame.dx, frame.dy, frame.dz, {sections[k]}, names, unnamed, face);
        if (!st.ok()) return st;
        naming::NamedShape wire;
        wire.shape = TopExp_Explorer(face.shape, TopAbs_WIRE).Current();
        wire.unnamed = unnamed;
        wire.names = unnamed ? naming::unnamed_marker() : naming::restrict_to(face.shape, *face.names, wire.shape);
        loft.AddWire(TopoDS::Wire(wire.shape));
        wires.push_back(std::move(wire));
    }
    loft.Build();
    if (!loft.IsDone()) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED, op_prefix(op_index, op.opcode) + "OCCT loft failed");
    }
    out_result.shape = loft.Shape();
    if (!unnamed) out_result.names = naming::loft_names(wires, loft);
    return finish_exact_solid(op_index, op, unnamed, out_result);
}

// Here `a`, `b` and `c` are the x axis, normal and origin of the profile's own plane. `names` are those of the
// profile, then the tag of the path's sketch and the curve each segment of the path lies on.
cadkit::FeatureGraphStatus run_exact_sweep_op(
    std::uint32_t op_index,
    const cad_feature_op& op,
    const std::vector<std::vector<cad_vec2>>& loops,
    const std::vector<cad_vec3>& path,
    const std::vector<std::string>& names,
    bool unnamed,
    naming::NamedShape& out_result) {
    const bool closed = (op.flags & CAD_FEATURE_OP_FLAG_SWEEP_CLOSED) != 0u;
    std::size_t profile_count = 2;
    for (const auto& loop : loops) profile_count += loop.size();
    if (names.size() != profile_count + 1 + path.size() - (closed ? 0 : 1)) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            op_prefix(op_index, op.opcode) + "sweep names must give the profile's, then a tag and one curve per path segment");
    }
    const auto frame = cadkit::build_feature_graph_frame(op.b, &op.a);
    naming::NamedShape profile;
    auto st = build_planar_profile_face(
        op_index, op.opcode, op.c, frame.dx, frame.dy, frame.dz, loops,
        {names.begin(), names.begin() + profile_count}, unnamed, profile);
    if (!st.ok()) return st;

    std::vector<gp_Pnt> points;
    points.reserve(path.size());
    for (const auto& point : path) points.emplace_back(point.x, point.y, point.z);
    TopoDS_Wire wire;
    std::vector<std::pair<TopoDS_Edge, std::string>> edges;
    if (!build_curve_wire(points, &names[profile_count + 1], wire, edges, closed)) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED, op_prefix(op_index, op.opcode) + "failed to build the curves of the sweep path");
    }
    // MakePipe needs continuous tangents along an open path.
    for (std::size_t e = 1; !closed && e < edges.size(); ++e) {
        const BRepAdaptor_Curve before(edges[e - 1].first);
        const BRepAdaptor_Curve after(edges[e].first);
        gp_Pnt at;
        gp_Vec incoming;
        gp_Vec outgoing;
        before.D1(before.LastParameter(), at, incoming);
        after.D1(after.FirstParameter(), at, outgoing);
        if (incoming.Normalized().Dot(outgoing.Normalized()) < 1.0 - 1e-8) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT, op_prefix(op_index, op.opcode) + "sweep path has a sharp corner");
        }
    }
    naming::NamedShape spine;
    spine.shape = wire;
    spine.unnamed = unnamed;
    if (!unnamed) {
        auto map = naming::editable_copy(*naming::index_names(wire));
        naming::ShapeIndex edge_index;
        TopExp::MapShapes(wire, TopAbs_EDGE, edge_index);
        for (const auto& [edge, curve] : edges) {
            const int found = edge_index.FindIndex(edge);
            if (found > 0) map->edges[static_cast<std::size_t>(found - 1)] = naming::atom(curve);
        }
        spine.names = naming::stamp(wire, *map, names[profile_count], {});
    }
    BRepOffsetAPI_MakePipe pipe(wire, profile.shape);
    out_result.shape = pipe.Shape();
    if (!unnamed) out_result.names = naming::pipe_names(profile, spine, pipe);
    return finish_exact_solid(op_index, op, unnamed, out_result);
}

cadkit::FeatureGraphStatus build_occt_extrude_solid(
    std::uint32_t op_index,
    const cad_feature_op& op,
    const cadkit::FeatureGraphFrame& frame,
    const cad_vec3& origin,
    const std::vector<std::vector<cad_vec2>>& loops,
    double height,
    double draft_deg,
    const std::vector<std::string>& profile_names,
    bool unnamed,
    naming::NamedShape& out_produced) {
    if (std::abs(draft_deg) <= 1e-12) {
        naming::NamedShape profile_face;
        auto face_st = build_planar_profile_face(
            op_index, op.opcode, origin, frame.dx, frame.dy, frame.dz, loops, profile_names, unnamed, profile_face);
        if (!face_st.ok()) return face_st;

        const gp_Vec delta(frame.dz.x * height, frame.dz.y * height, frame.dz.z * height);
        BRepPrimAPI_MakePrism prism(profile_face.shape, delta, true);
        if (!prism.IsDone() || prism.Shape().IsNull() || !BRepCheck_Analyzer(prism.Shape()).IsValid()) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                op_prefix(op_index, op.opcode) + "OCCT extrude produced invalid topology");
        }
        out_produced.shape = prism.Shape();
        out_produced.unnamed = unnamed;
        out_produced.names = unnamed ? naming::unnamed_marker() : operation_names(profile_face, prism);
        return cadkit::FeatureGraphStatus::success();
    }

    const double signed_offset = -std::abs(height) * std::tan(draft_deg * (kPi / 180.0));
    std::vector<std::vector<cad_vec2>> offset_loops(loops.size());
    for (std::size_t l = 0; l < loops.size(); ++l) {
        if (!cadkit::offset_polygon_loop_2d(loops[l], signed_offset, offset_loops[l])) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(op_index, op.opcode) + "draft angle collapses profile loop " + std::to_string(l));
        }
    }

    cad_feature_op origin_op = op;
    origin_op.a = origin;

    const bool pos_h = (height > 0.0);
    const double z_bot = pos_h ? 0.0 : height;
    const double z_top = pos_h ? height : 0.0;
    const auto& bot_outer = pos_h ? loops[0] : offset_loops[0];
    const auto& top_outer = pos_h ? offset_loops[0] : loops[0];

    auto st = build_occt_loft_solid(
        op_index, origin_op, frame, {z_bot, z_top}, {bot_outer, top_outer}, true, unnamed, out_produced);
    if (!st.ok()) return st;

    if (loops.size() > 1u) {
        const double eps_z = std::min(0.05, std::abs(height) * 0.01);
        for (std::size_t l = 1u; l < loops.size(); ++l) {
            double hole_z_bot = z_bot;
            double hole_z_top = z_top;
            std::vector<cad_vec2> hole_bot_cw = pos_h ? loops[l] : offset_loops[l];
            std::vector<cad_vec2> hole_top_cw = pos_h ? offset_loops[l] : loops[l];

            const double z_lo_ext = z_bot - eps_z;
            const double z_hi_ext = z_top + eps_z;
            const double s_lo = z_lo_ext / height;
            const double s_hi = z_hi_ext / height;
            std::vector<cad_vec2> ext_bot_cw;
            std::vector<cad_vec2> ext_top_cw;
            if (cadkit::offset_polygon_loop_2d(loops[l], s_lo * signed_offset, ext_bot_cw) &&
                cadkit::offset_polygon_loop_2d(loops[l], s_hi * signed_offset, ext_top_cw)) {
                hole_z_bot = z_lo_ext;
                hole_z_top = z_hi_ext;
                hole_bot_cw = std::move(ext_bot_cw);
                hole_top_cw = std::move(ext_top_cw);
            }

            std::vector<cad_vec2> hole_bot_ccw(hole_bot_cw.rbegin(), hole_bot_cw.rend());
            std::vector<cad_vec2> hole_top_ccw(hole_top_cw.rbegin(), hole_top_cw.rend());
            naming::NamedShape hole_solid;
            st = build_occt_loft_solid(
                op_index, origin_op, frame, {hole_z_bot, hole_z_top}, {hole_bot_ccw, hole_top_ccw},
                true, unnamed, hole_solid);
            if (!st.ok()) return st;

            naming::NamedShape cut_res;
            st = run_boolean_op<BRepAlgoAPI_Cut>(
                op_index, op.opcode, out_produced, hole_solid, unnamed, cut_res);
            if (!st.ok()) return st;
            out_produced = std::move(cut_res);
        }
    }

    return cadkit::FeatureGraphStatus::success();
}

} // namespace

namespace cadkit_internal::feature_graph_ops {

bool has_any_solid(const TopoDS_Shape& shape) {
    if (shape.IsNull()) return false;
    TopExp_Explorer solids(shape, TopAbs_SOLID);
    return solids.More();
}

bool compute_bounds(const TopoDS_Shape& shape, cad_bounds& out_bounds) {
    Bnd_Box box;
    BRepBndLib::AddOptimal(shape, box, true, false);
    if (box.IsVoid()) return false;
    box.Get(
        out_bounds.min.x, out_bounds.min.y, out_bounds.min.z,
        out_bounds.max.x, out_bounds.max.y, out_bounds.max.z);
    return true;
}

cadkit::FeatureGraphStatus execute_occt_op(
    std::uint32_t op_index,
    const cadkit::FeatureGraphRequest& request,
    const std::vector<std::uint64_t>& loop_offsets,
    const std::string& tag,
    bool unnamed,
    const std::vector<naming::NamedShape>& results,
    std::vector<bool>& consumed,
    naming::NamedShape& out_produced) {
    const auto& op = request.ops[op_index];

    switch (op.opcode) {
    case CAD_FEATURE_OP_BOX: {
        TopoDS_Shape raw = BRepPrimAPI_MakeBox(op.b.x, op.b.y, op.b.z).Shape();
        naming::NamedShape base;
        base.shape = raw;
        base.unnamed = unnamed;
        base.names = unnamed ? naming::unnamed_marker() : naming::box_names(raw);
        if (op.a.x != 0.0 || op.a.y != 0.0 || op.a.z != 0.0) {
            gp_Trsf trsf;
            trsf.SetTranslation(gp_Vec(op.a.x, op.a.y, op.a.z));
            out_produced = apply_rigid_trsf(base, trsf, unnamed);
        } else {
            out_produced = std::move(base);
        }
        stamp_op(out_produced, tag, {}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_CYLINDER: {
        out_produced = build_cylinder_solid(op.a, op.b, op.p0, op.p1, op.p2, unnamed);
        stamp_op(out_produced, tag, {}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_SPHERE: {
        BRepPrimAPI_MakeSphere builder(op.p0);
        TopoDS_Shape raw = builder.Shape();
        naming::NamedShape base;
        base.shape = raw;
        base.unnamed = unnamed;
        base.names = unnamed
            ? naming::unnamed_marker()
            : naming::role_names(raw, {{builder.Sphere().LateralFace(), "sphere"}});
        if (op.a.x != 0.0 || op.a.y != 0.0 || op.a.z != 0.0) {
            gp_Trsf trsf;
            trsf.SetTranslation(gp_Vec(op.a.x, op.a.y, op.a.z));
            out_produced = apply_rigid_trsf(base, trsf, unnamed);
        } else {
            out_produced = std::move(base);
        }
        stamp_op(out_produced, tag, {}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_HOLE: {
        const auto target_idx = static_cast<std::size_t>(op.target);
        naming::NamedShape tool;
        if ((op.flags & (CAD_FEATURE_HOLE_FLAG_COUNTERBORE | CAD_FEATURE_HOLE_FLAG_COUNTERSINK)) != 0u) {
            const auto meridian = cadkit::build_hole_meridian_profile(op);
            const auto frame = cadkit::build_feature_graph_frame(op.b, nullptr);
            const cad_vec3 neg_dy{-frame.dy.x, -frame.dy.y, -frame.dy.z};
            naming::NamedShape profile_face;
            auto face_st = build_planar_profile_face(
                op_index, op.opcode, op.a, frame.dx, frame.dz, neg_dy, {meridian}, {}, unnamed, profile_face);
            if (!face_st.ok()) return face_st;

            const gp_Ax1 axis(
                gp_Pnt(op.a.x, op.a.y, op.a.z),
                gp_Dir(frame.dz.x, frame.dz.y, frame.dz.z));
            BRepPrimAPI_MakeRevol revol(profile_face.shape, axis, true);
            if (!revol.IsDone() || revol.Shape().IsNull()) {
                return cadkit::FeatureGraphStatus::error(
                    CAD_ERROR_OPERATION_FAILED,
                    op_prefix(op_index, op.opcode) + "OCCT revolved hole cutter failed");
            }
            TopoDS_Shape cutter = revol.Shape();
            const double vol = ensure_positive_solid_orientation(cutter);
            if (!BRepCheck_Analyzer(cutter).IsValid() || !std::isfinite(vol) || vol <= 0.0) {
                return cadkit::FeatureGraphStatus::error(
                    CAD_ERROR_OPERATION_FAILED,
                    op_prefix(op_index, op.opcode) + "OCCT revolved hole cutter produced invalid topology");
            }
            tool.shape = cutter;
            tool.unnamed = unnamed;
            tool.names = unnamed ? naming::unnamed_marker() : operation_names(profile_face, revol);
        } else {
            tool = build_cylinder_solid(op.a, op.b, op.p0, op.p1, op.p2, unnamed);
        }
        auto st = run_boolean_op<BRepAlgoAPI_Cut>(
            op_index, op.opcode, results[target_idx], tool, unnamed, out_produced);
        if (!st.ok()) return st;
        consumed[target_idx] = true;
        stamp_op(out_produced, tag, {results[target_idx]}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_FUSE: {
        const auto first_idx = static_cast<std::size_t>(op.target);
        const auto second_idx = static_cast<std::size_t>(op.tool);
        auto st = run_boolean_op<BRepAlgoAPI_Fuse>(
            op_index, op.opcode, results[first_idx], results[second_idx], unnamed, out_produced);
        if (!st.ok()) return st;
        consumed[first_idx] = true;
        consumed[second_idx] = true;
        stamp_op(out_produced, tag, {results[first_idx], results[second_idx]}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_CUT: {
        const auto first_idx = static_cast<std::size_t>(op.target);
        const auto second_idx = static_cast<std::size_t>(op.tool);
        auto st = run_boolean_op<BRepAlgoAPI_Cut>(
            op_index, op.opcode, results[first_idx], results[second_idx], unnamed, out_produced);
        if (!st.ok()) return st;
        consumed[first_idx] = true;
        consumed[second_idx] = true;
        stamp_op(out_produced, tag, {results[first_idx], results[second_idx]}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_COMMON: {
        const auto first_idx = static_cast<std::size_t>(op.target);
        const auto second_idx = static_cast<std::size_t>(op.tool);
        auto st = run_boolean_op<BRepAlgoAPI_Common>(
            op_index, op.opcode, results[first_idx], results[second_idx], unnamed, out_produced);
        if (!st.ok()) return st;
        consumed[first_idx] = true;
        consumed[second_idx] = true;
        stamp_op(out_produced, tag, {results[first_idx], results[second_idx]}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_TRANSLATE: {
        const auto target_idx = static_cast<std::size_t>(op.target);
        gp_Trsf trsf;
        trsf.SetTranslation(gp_Vec(op.a.x, op.a.y, op.a.z));
        out_produced = apply_rigid_trsf(results[target_idx], trsf, unnamed);
        consumed[target_idx] = true;
        stamp_op(out_produced, tag, {results[target_idx]}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_TRANSFORM: {
        const auto target_idx = static_cast<std::size_t>(op.target);
        const gp_Dir raw_dx(op.b.x, op.b.y, op.b.z);
        const gp_Dir dz(op.c.x, op.c.y, op.c.z);
        const gp_Dir dy = dz.Crossed(raw_dx);
        const gp_Dir dx = dy.Crossed(dz);
        gp_Trsf trsf;
        trsf.SetValues(
            dx.X(), dy.X(), dz.X(), op.a.x,
            dx.Y(), dy.Y(), dz.Y(), op.a.y,
            dx.Z(), dy.Z(), dz.Z(), op.a.z);
        out_produced = apply_rigid_trsf(results[target_idx], trsf, unnamed);
        consumed[target_idx] = true;
        stamp_op(out_produced, tag, {results[target_idx]}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_FILLET: {
        const auto target_idx = static_cast<std::size_t>(op.target);
        auto st = run_edge_finish_op<BRepFilletAPI_MakeFillet>(
            op_index, request, op, results[target_idx], unnamed, out_produced);
        if (!st.ok()) return st;
        consumed[target_idx] = true;
        stamp_op(out_produced, tag, {results[target_idx]}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_CHAMFER: {
        const auto target_idx = static_cast<std::size_t>(op.target);
        auto st = run_edge_finish_op<BRepFilletAPI_MakeChamfer>(
            op_index, request, op, results[target_idx], unnamed, out_produced);
        if (!st.ok()) return st;
        consumed[target_idx] = true;
        stamp_op(out_produced, tag, {results[target_idx]}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_EXTRUDE: {
        const auto loops = cadkit::extract_oriented_profile_loops(request, op, loop_offsets);
        const auto frame = cadkit::build_feature_graph_frame(op.c, &op.b);
        const auto& profile_names = tag_fields_of(request, op_index);
        auto st = build_occt_extrude_solid(
            op_index, op, frame, op.a, loops, op.p0, op.p1, profile_names, unnamed, out_produced);
        if (!st.ok()) return st;
        stamp_op(out_produced, tag, {}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_REVOLVE: {
        const auto loops = cadkit::extract_oriented_profile_loops(request, op, loop_offsets);
        const cad_vec3* opt_x = (vec3_len_sq(op.c) > 1e-24) ? &op.c : nullptr;
        const auto frame = cadkit::build_feature_graph_frame(op.b, opt_x);
        const cad_vec3 neg_dy{-frame.dy.x, -frame.dy.y, -frame.dy.z};
        naming::NamedShape profile_face;
        auto face_st = build_planar_profile_face(
            op_index, op.opcode, op.a, frame.dx, frame.dz, neg_dy, loops, tag_fields_of(request, op_index), unnamed,
            profile_face);
        if (!face_st.ok()) return face_st;

        const gp_Ax1 axis(
            gp_Pnt(op.a.x, op.a.y, op.a.z),
            gp_Dir(frame.dz.x, frame.dz.y, frame.dz.z));
        const bool full_turn = std::abs(op.p0 - 360.0) <= 1e-9 || op.p0 >= 360.0;
        const double angle_rad = std::min(op.p0, 360.0) * (kPi / 180.0);
        if (full_turn) {
            BRepPrimAPI_MakeRevol revol(profile_face.shape, axis, true);
            if (!revol.IsDone() || revol.Shape().IsNull() || !BRepCheck_Analyzer(revol.Shape()).IsValid()) {
                return cadkit::FeatureGraphStatus::error(
                    CAD_ERROR_OPERATION_FAILED,
                    op_prefix(op_index, op.opcode) + "OCCT full revolve produced invalid topology");
            }
            out_produced.shape = revol.Shape();
            out_produced.unnamed = unnamed;
            out_produced.names = unnamed ? naming::unnamed_marker() : operation_names(profile_face, revol);
        } else {
            BRepPrimAPI_MakeRevol revol(profile_face.shape, axis, angle_rad, true);
            if (!revol.IsDone() || revol.Shape().IsNull() || !BRepCheck_Analyzer(revol.Shape()).IsValid()) {
                return cadkit::FeatureGraphStatus::error(
                    CAD_ERROR_OPERATION_FAILED,
                    op_prefix(op_index, op.opcode) + "OCCT partial revolve produced invalid topology");
            }
            out_produced.shape = revol.Shape();
            out_produced.unnamed = unnamed;
            out_produced.names = unnamed ? naming::unnamed_marker() : operation_names(profile_face, revol);
        }
        stamp_op(out_produced, tag, {}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_LINEAR_PATTERN: {
        const auto target_idx = static_cast<std::size_t>(op.target);
        const auto count1 = static_cast<std::uint32_t>(op.p0);
        const auto count2 = (op.p1 == 0.0) ? 1u : static_cast<std::uint32_t>(op.p1);
        const std::uint32_t total = count1 * count2;
        std::vector<naming::NamedShape> copies;
        copies.reserve(total);
        for (std::uint32_t j = 0; j < count2; ++j) {
            for (std::uint32_t k = 0; k < count1; ++k) {
                const double dx = op.c.x + op.a.x * static_cast<double>(k) + op.b.x * static_cast<double>(j);
                const double dy = op.c.y + op.a.y * static_cast<double>(k) + op.b.y * static_cast<double>(j);
                const double dz = op.c.z + op.a.z * static_cast<double>(k) + op.b.z * static_cast<double>(j);
                gp_Trsf trsf;
                if (dx != 0.0 || dy != 0.0 || dz != 0.0) {
                    trsf.SetTranslation(gp_Vec(dx, dy, dz));
                }
                naming::NamedShape inst = apply_copy_trsf(results[target_idx], trsf, unnamed);
                if (!unnamed && inst.names) {
                    const std::string inst_tag = (count2 > 1u)
                        ? ("i" + std::to_string(k) + "." + std::to_string(j))
                        : ("i" + std::to_string(k));
                    inst.names = naming::stamp(inst.shape, *inst.names, inst_tag, {});
                }
                copies.push_back(std::move(inst));
            }
        }
        auto st = combine_pattern_copies(op_index, op.opcode, copies, unnamed, out_produced);
        if (!st.ok()) return st;
        consumed[target_idx] = true;
        stamp_op(out_produced, tag, {results[target_idx]}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_CIRCULAR_PATTERN: {
        const auto target_idx = static_cast<std::size_t>(op.target);
        const auto count = static_cast<std::uint32_t>(op.p0);
        const cad_vec3 unit_axis = vec3_normalize(op.b);
        const cad_vec3 unit_radial = (op.p3 > 0.0)
            ? cadkit::resolve_circular_pattern_radial(unit_axis, op.c)
            : cad_vec3{1.0, 0.0, 0.0};
        const double step_deg = cadkit::compute_circular_pattern_step_deg(count, op.p1);
        const bool orient = (op.flags & CAD_FEATURE_OP_FLAG_CIRCULAR_NO_ORIENT) == 0u;
        std::vector<naming::NamedShape> copies;
        copies.reserve(count);
        for (std::uint32_t k = 0; k < count; ++k) {
            const double angle_rad = (op.p2 + step_deg * static_cast<double>(k)) * (kPi / 180.0);
            const auto xf = cadkit::compute_circular_pattern_instance_transform(
                op.a, unit_axis, unit_radial, angle_rad, op.p3, orient);
            gp_Trsf trsf;
            trsf.SetValues(
                xf.rx.x, xf.ry.x, xf.rz.x, xf.t.x,
                xf.rx.y, xf.ry.y, xf.rz.y, xf.t.y,
                xf.rx.z, xf.ry.z, xf.rz.z, xf.t.z);
            naming::NamedShape inst = apply_copy_trsf(results[target_idx], trsf, unnamed);
            if (!unnamed && inst.names) {
                inst.names = naming::stamp(inst.shape, *inst.names, "i" + std::to_string(k), {});
            }
            copies.push_back(std::move(inst));
        }
        auto st = combine_pattern_copies(op_index, op.opcode, copies, unnamed, out_produced);
        if (!st.ok()) return st;
        consumed[target_idx] = true;
        stamp_op(out_produced, tag, {results[target_idx]}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_LOFT: {
        std::vector<double> stations = cadkit::resolve_loft_stations(request, op);
        std::vector<std::vector<cad_vec2>> raw_sections =
            cadkit::extract_loft_section_loops(request, op, loop_offsets);
        const auto& section_names = tag_fields_of(request, op_index);
        if (!section_names.empty()) {
            auto exact = run_exact_loft_op(
                op_index, op, stations, raw_sections, section_names, unnamed, out_produced);
            if (!exact.ok()) return exact;
            stamp_op(out_produced, tag, {}, unnamed);
            return cadkit::FeatureGraphStatus::success();
        }
        if (stations.size() >= 2u && stations.back() < stations.front()) {
            std::reverse(stations.begin(), stations.end());
            std::reverse(raw_sections.begin(), raw_sections.end());
        }
        const auto frame = cadkit::build_feature_graph_frame(op.c, &op.b);
        const bool ruled = (op.flags & CAD_FEATURE_OP_FLAG_LOFT_RULED) != 0u;

        // Use aligned equal-count resampled sections when sections have different vertex
        // counts or when raw ThruSections fails, so OCCT and Manifold match cleanly with
        // zero edge cross-twist.
        const auto aligned_raw = cadkit::align_loft_sections_cyclic(raw_sections);
        auto st = build_occt_loft_solid(op_index, op, frame, stations, aligned_raw, ruled, unnamed, out_produced);
        if (!st.ok()) {
            const auto resampled = cadkit::align_and_resample_loft_sections(raw_sections);
            st = build_occt_loft_solid(op_index, op, frame, stations, resampled, ruled, unnamed, out_produced);
            if (!st.ok()) return st;
        }
        stamp_op(out_produced, tag, {}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_SWEEP: {
        const bool closed = (op.flags & CAD_FEATURE_OP_FLAG_SWEEP_CLOSED) != 0u;
        const bool lock_axis = (op.flags & CAD_FEATURE_OP_FLAG_SWEEP_LOCK_AXIS) != 0u;
        const auto loops = cadkit::extract_oriented_profile_loops(request, op, loop_offsets);
        const auto pts = cadkit::extract_sweep_path_points(request, op);
        const auto& curve_names = tag_fields_of(request, op_index);
        if (!curve_names.empty()) {
            auto exact = run_exact_sweep_op(op_index, op, loops, pts, curve_names, unnamed, out_produced);
            if (!exact.ok()) return exact;
            stamp_op(out_produced, tag, {}, unnamed);
            return cadkit::FeatureGraphStatus::success();
        }
        const auto frames = cadkit::compute_sweep_frames_for_op(pts, op);
        if (frames.size() != pts.size()) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                op_prefix(op_index, op.opcode) + "failed to compute sweep frames");
        }

        const cad_vec3 start_origin = closed
            ? cad_vec3{
                  0.5 * (pts[0].x + pts[1].x),
                  0.5 * (pts[0].y + pts[1].y),
                  0.5 * (pts[0].z + pts[1].z)
              }
            : pts[0];

        auto st = build_occt_pipe_solid(
            op_index, op.opcode, pts, frames, closed, loops[0],
            start_origin, frames[0].ortho_x, frames[0].ortho_y, "", unnamed, out_produced, lock_axis);
        if (!st.ok()) return st;

        if (loops.size() > 1u) {
            std::vector<cad_vec3> hole_pts = pts;
            cad_vec3 hole_origin = start_origin;
            if (!closed) {
                const cad_vec3 t0 = frames[0].tangent;
                const cad_vec3 tn = frames.back().tangent;
                const double ext = 0.05;
                hole_pts.front() = {
                    pts.front().x - t0.x * ext,
                    pts.front().y - t0.y * ext,
                    pts.front().z - t0.z * ext
                };
                hole_pts.back() = {
                    pts.back().x + tn.x * ext,
                    pts.back().y + tn.y * ext,
                    pts.back().z + tn.z * ext
                };
                hole_origin = hole_pts.front();
            }
            const auto hole_frames = closed ? frames : cadkit::compute_sweep_frames_for_op(hole_pts, op);

            for (std::size_t l = 1u; l < loops.size(); ++l) {
                // Reverse CW inner hole loop to CCW for solid pipe construction before subtracting.
                std::vector<cad_vec2> hole_ccw(loops[l].rbegin(), loops[l].rend());
                naming::NamedShape hole_solid;
                st = build_occt_pipe_solid(
                    op_index, op.opcode, hole_pts, hole_frames, closed, hole_ccw,
                    hole_origin, frames[0].ortho_x, frames[0].ortho_y,
                    "hole" + std::to_string(l) + ".", unnamed, hole_solid, lock_axis);
                if (!st.ok()) return st;

                naming::NamedShape cut_res;
                st = run_boolean_op<BRepAlgoAPI_Cut>(
                    op_index, op.opcode, out_produced, hole_solid, unnamed, cut_res);
                if (!st.ok()) return st;
                out_produced = std::move(cut_res);
            }
        }

        stamp_op(out_produced, tag, {}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_SHELL: {
        const auto target_idx = static_cast<std::size_t>(op.target);
        auto st = run_shell_op(op_index, request, op, results[target_idx], unnamed, out_produced);
        if (!st.ok()) return st;
        consumed[target_idx] = true;
        stamp_op(out_produced, tag, {results[target_idx]}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_MIRROR: {
        const auto target_idx = static_cast<std::size_t>(op.target);
        const cad_vec3 unit_n = vec3_normalize(op.b);
        gp_Trsf mirror_trsf;
        mirror_trsf.SetMirror(gp_Ax2(
            gp_Pnt(op.a.x, op.a.y, op.a.z),
            gp_Dir(unit_n.x, unit_n.y, unit_n.z)));

        naming::NamedShape mirrored = apply_copy_trsf(results[target_idx], mirror_trsf, unnamed);
        const double vol = ensure_positive_solid_orientation(mirrored.shape);
        if (mirrored.shape.IsNull() || !BRepCheck_Analyzer(mirrored.shape).IsValid() ||
            !std::isfinite(vol) || vol <= 0.0) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                op_prefix(op_index, op.opcode) + "OCCT mirror produced invalid or non-positive-volume topology");
        }

        if ((op.flags & CAD_FEATURE_OP_FLAG_MIRROR_KEEP_ORIGINAL) != 0u) {
            if (!unnamed && mirrored.names) {
                mirrored.names = naming::stamp(mirrored.shape, *mirrored.names, "m", {});
            }
            std::vector<naming::NamedShape> copies;
            copies.reserve(2u);
            copies.push_back(results[target_idx]);
            copies.push_back(std::move(mirrored));
            auto st = combine_pattern_copies(op_index, op.opcode, copies, unnamed, out_produced);
            if (!st.ok()) return st;
        } else {
            out_produced = std::move(mirrored);
        }

        consumed[target_idx] = true;
        stamp_op(out_produced, tag, {results[target_idx]}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_DRAFT: {
        const auto target_idx = static_cast<std::size_t>(op.target);
        auto st = run_draft_op(op_index, request, op, results[target_idx], unnamed, out_produced);
        if (!st.ok()) return st;
        consumed[target_idx] = true;
        stamp_op(out_produced, tag, {results[target_idx]}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_RIB: {
        cadkit::FeatureGraphRibGeometry geom;
        std::string rib_err;
        if (!cadkit::resolve_rib_geometry(request, op, loop_offsets, geom, rib_err)) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(op_index, op.opcode) + rib_err);
        }
        naming::NamedShape rib_solid;
        auto st = build_occt_extrude_solid(
            op_index, op, geom.frame, geom.origin, geom.loops, geom.height, geom.draft_deg, {}, unnamed, rib_solid);
        if (!st.ok()) return st;

        if (op.target >= 0) {
            const auto target_idx = static_cast<std::size_t>(op.target);
            st = run_boolean_op<BRepAlgoAPI_Fuse>(
                op_index, op.opcode, results[target_idx], rib_solid, unnamed, out_produced);
            if (!st.ok()) return st;
            consumed[target_idx] = true;
            stamp_op(out_produced, tag, {results[target_idx]}, unnamed);
        } else {
            out_produced = std::move(rib_solid);
            stamp_op(out_produced, tag, {}, unnamed);
        }
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_SPLIT: {
        const auto target_idx = static_cast<std::size_t>(op.target);
        const auto& src = results[target_idx];
        cad_bounds bounds = {{0.0, 0.0, 0.0}, {0.0, 0.0, 0.0}};
        if (!compute_bounds(src.shape, bounds)) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                op_prefix(op_index, op.opcode) + "split target has void bounds");
        }

        const cad_vec3 unit_n = vec3_normalize(op.b);
        const bool keep_neg = (op.flags & CAD_FEATURE_SPLIT_FLAG_KEEP_NEGATIVE) != 0u;
        const cad_vec3 keep_n = keep_neg
            ? cad_vec3{-unit_n.x, -unit_n.y, -unit_n.z}
            : unit_n;

        const double xs[2] = {bounds.min.x, bounds.max.x};
        const double ys[2] = {bounds.min.y, bounds.max.y};
        const double zs[2] = {bounds.min.z, bounds.max.z};
        double min_d = std::numeric_limits<double>::infinity();
        double max_d = -std::numeric_limits<double>::infinity();
        for (double x : xs) {
            for (double y : ys) {
                for (double z : zs) {
                    const double d =
                        (x - op.a.x) * keep_n.x +
                        (y - op.a.y) * keep_n.y +
                        (z - op.a.z) * keep_n.z;
                    if (d < min_d) min_d = d;
                    if (d > max_d) max_d = d;
                }
            }
        }

        if (max_d <= 1e-9) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                op_prefix(op_index, op.opcode) + "split plane removes the entire solid");
        }

        if (min_d >= -1e-9) {
            gp_Trsf identity;
            out_produced = apply_rigid_trsf(src, identity, unnamed);
            consumed[target_idx] = true;
            stamp_op(out_produced, tag, {src}, unnamed);
            return cadkit::FeatureGraphStatus::success();
        }

        const double cx = 0.5 * (bounds.min.x + bounds.max.x);
        const double cy = 0.5 * (bounds.min.y + bounds.max.y);
        const double cz = 0.5 * (bounds.min.z + bounds.max.z);
        const double dx_b = bounds.max.x - bounds.min.x;
        const double dy_b = bounds.max.y - bounds.min.y;
        const double dz_b = bounds.max.z - bounds.min.z;
        const double diag = std::sqrt(dx_b * dx_b + dy_b * dy_b + dz_b * dz_b);
        const double extent = std::max(10.0, diag * 2.0 + 10.0);

        const double center_d =
            (cx - op.a.x) * keep_n.x +
            (cy - op.a.y) * keep_n.y +
            (cz - op.a.z) * keep_n.z;
        const cad_vec3 plane_center{
            cx - keep_n.x * center_d,
            cy - keep_n.y * center_d,
            cz - keep_n.z * center_d
        };
        const cad_vec3 cut_dir{-keep_n.x, -keep_n.y, -keep_n.z};
        const auto frame = cadkit::build_feature_graph_frame(cut_dir, nullptr);

        // Local half-space box [-extent, +extent]^2 x [0, extent] along cut_dir covers
        // the entire discarded half-space `(P - origin) · keep_n <= 0`.
        TopoDS_Shape raw_cutter = BRepPrimAPI_MakeBox(2.0 * extent, 2.0 * extent, extent).Shape();
        naming::NamedShape cutter_base;
        cutter_base.shape = raw_cutter;
        cutter_base.unnamed = unnamed;
        cutter_base.names = unnamed ? naming::unnamed_marker() : naming::box_names(raw_cutter);

        const cad_vec3 box_origin{
            plane_center.x - frame.dx.x * extent - frame.dy.x * extent,
            plane_center.y - frame.dx.y * extent - frame.dy.y * extent,
            plane_center.z - frame.dx.z * extent - frame.dy.z * extent
        };
        gp_Trsf trsf;
        trsf.SetValues(
            frame.dx.x, frame.dy.x, frame.dz.x, box_origin.x,
            frame.dx.y, frame.dy.y, frame.dz.y, box_origin.y,
            frame.dx.z, frame.dy.z, frame.dz.z, box_origin.z);
        naming::NamedShape cutter = apply_rigid_trsf(cutter_base, trsf, unnamed);

        auto st = run_boolean_op<BRepAlgoAPI_Cut>(
            op_index, op.opcode, src, cutter, unnamed, out_produced);
        if (!st.ok()) return st;

        const double vol = ensure_positive_solid_orientation(out_produced.shape);
        if (out_produced.shape.IsNull() || !has_any_solid(out_produced.shape) ||
            !std::isfinite(vol) || vol <= 1e-9) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                op_prefix(op_index, op.opcode) + "split plane removes the entire solid");
        }

        consumed[target_idx] = true;
        stamp_op(out_produced, tag, {src}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_IMPORT_MESH: {
        if (request.import_shapes == nullptr || request.import_shape_count == 0u) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_UNSUPPORTED,
                op_prefix(op_index, op.opcode) +
                    "import_mesh on OCCT requires an import_shapes input table");
        }
        const auto shape_idx = static_cast<std::size_t>(op.p0);
        if (shape_idx >= static_cast<std::size_t>(request.import_shape_count)) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(op_index, op.opcode) + "imported shape index out of range");
        }
        const cad_shape handle = request.import_shapes[shape_idx].shape;
        naming::NamedShape current;
        const cad_result lookup = copy_named_shape(handle, current, !unnamed);
        if (lookup != CAD_OK) {
            return cadkit::FeatureGraphStatus::error(
                lookup,
                op_prefix(op_index, op.opcode) + "imported shape handle is invalid or stale");
        }
        if (unnamed) {
            current.unnamed = true;
            current.names = naming::unnamed_marker();
        }
        if (current.shape.IsNull() || !has_any_solid(current.shape)) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                op_prefix(op_index, op.opcode) + "imported shape contains no solid");
        }
        if (!shape_known_valid(handle)) {
            if (!BRepCheck_Analyzer(current.shape).IsValid()) {
                return cadkit::FeatureGraphStatus::error(
                    CAD_ERROR_OPERATION_FAILED,
                    op_prefix(op_index, op.opcode) + "imported shape has invalid topology");
            }
            mark_shape_valid(handle);
        }

        const double scale = op.p1;
        if (std::abs(scale - 1.0) > 1e-12) {
            gp_Trsf scale_trsf;
            scale_trsf.SetScale(gp_Pnt(0.0, 0.0, 0.0), scale);
            current = apply_copy_trsf(current, scale_trsf, unnamed);
            if (current.shape.IsNull() || !BRepCheck_Analyzer(current.shape).IsValid()) {
                return cadkit::FeatureGraphStatus::error(
                    CAD_ERROR_OPERATION_FAILED,
                    op_prefix(op_index, op.opcode) + "scaled imported shape produced invalid topology");
            }
        }

        const bool has_x = vec3_len_sq(op.b) > 1e-24;
        const bool has_z = vec3_len_sq(op.c) > 1e-24;
        const bool has_origin =
            std::abs(op.a.x) > 1e-12 || std::abs(op.a.y) > 1e-12 || std::abs(op.a.z) > 1e-12;
        if (has_x || has_z || has_origin) {
            const cad_vec3 z_vec = has_z ? op.c : cad_vec3{0.0, 0.0, 1.0};
            const cad_vec3* x_ptr = has_x ? &op.b : nullptr;
            const auto frame = cadkit::build_feature_graph_frame(z_vec, x_ptr);
            gp_Trsf place_trsf;
            place_trsf.SetValues(
                frame.dx.x, frame.dy.x, frame.dz.x, op.a.x,
                frame.dx.y, frame.dy.y, frame.dz.y, op.a.y,
                frame.dx.z, frame.dy.z, frame.dz.z, op.a.z);
            current = apply_rigid_trsf(current, place_trsf, unnamed);
        }

        out_produced = std::move(current);
        if ((op.flags & CAD_FEATURE_OP_FLAG_IMPORT_KEEP_NAMES) == 0u) stamp_op(out_produced, tag, {}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    default:
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            op_prefix(op_index, op.opcode) + "unsupported opcode");
    }
}

} // namespace cadkit_internal::feature_graph_ops
