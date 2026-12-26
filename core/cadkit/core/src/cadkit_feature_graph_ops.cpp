#include "cadkit_feature_graph_ops.hpp"

#include "naming_adapters.hpp"

#include <BRepAlgoAPI_Common.hxx>
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepAlgoAPI_Fuse.hxx>
#include <BRepBndLib.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_MakePolygon.hxx>
#include <BRepBuilderAPI_Transform.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepClass_FaceClassifier.hxx>
#include <BRepExtrema_DistShapeShape.hxx>
#include <BRepFilletAPI_MakeChamfer.hxx>
#include <BRepFilletAPI_MakeFillet.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRepPrimAPI_MakeCylinder.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <BRepPrimAPI_MakeRevol.hxx>
#include <BRepPrimAPI_MakeSphere.hxx>
#include <BRep_Builder.hxx>
#include <BRep_Tool.hxx>
#include <Bnd_Box.hxx>
#include <NCollection_List.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Compound.hxx>
#include <TopoDS_Face.hxx>
#include <TopoDS_Vertex.hxx>
#include <TopoDS_Wire.hxx>
#include <gp_Ax1.hxx>
#include <gp_Ax3.hxx>
#include <gp_Dir.hxx>
#include <gp_Pln.hxx>
#include <gp_Pnt.hxx>
#include <gp_Trsf.hxx>
#include <gp_Vec.hxx>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <string>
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

template <typename Builder>
cadkit::FeatureGraphStatus run_edge_finish_op(
    std::uint32_t op_index,
    std::uint32_t opcode,
    const naming::NamedShape& source,
    double amount,
    bool unnamed,
    naming::NamedShape& out_result) {
    Builder operation(source.shape);
    bool has_edge = false;
    for (TopExp_Explorer explorer(source.shape, TopAbs_EDGE); explorer.More(); explorer.Next()) {
        operation.Add(amount, TopoDS::Edge(explorer.Current()));
        has_edge = true;
    }
    if (!has_edge) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            op_prefix(op_index, opcode) + "edge finish requires at least one edge");
    }
    operation.Build();
    if (!operation.IsDone() || operation.Shape().IsNull() || !BRepCheck_Analyzer(operation.Shape()).IsValid()) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, opcode) + "edge finish produced invalid topology");
    }
    out_result.shape = operation.Shape();
    out_result.unnamed = unnamed;
    out_result.names = unnamed ? naming::unnamed_marker() : operation_names(source, operation);
    return cadkit::FeatureGraphStatus::success();
}

void maybe_stamp(
    naming::NamedShape& entry,
    const std::string& tag,
    const std::vector<naming::NamedShape>& inputs,
    bool unnamed) {
    if (unnamed || tag.empty() || !entry.names) return;
    entry.names = naming::stamp(entry.shape, *entry.names, tag, inputs);
}

cadkit::FeatureGraphStatus build_planar_profile_face(
    std::uint32_t op_index,
    std::uint32_t opcode,
    const cad_vec3& origin,
    const cad_vec3& u_dir,
    const cad_vec3& v_dir,
    const cad_vec3& plane_normal,
    const std::vector<std::vector<cad_vec2>>& loops,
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

    std::vector<TopoDS_Wire> wires;
    wires.reserve(loops.size());
    for (std::size_t l = 0; l < loops.size(); ++l) {
        const auto& loop = loops[l];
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
        maybe_stamp(out_produced, tag, {}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_CYLINDER: {
        out_produced = build_cylinder_solid(op.a, op.b, op.p0, op.p1, op.p2, unnamed);
        maybe_stamp(out_produced, tag, {}, unnamed);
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
        maybe_stamp(out_produced, tag, {}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_HOLE: {
        const auto target_idx = static_cast<std::size_t>(op.target);
        naming::NamedShape tool = build_cylinder_solid(op.a, op.b, op.p0, op.p1, op.p2, unnamed);
        auto st = run_boolean_op<BRepAlgoAPI_Cut>(
            op_index, op.opcode, results[target_idx], tool, unnamed, out_produced);
        if (!st.ok()) return st;
        consumed[target_idx] = true;
        maybe_stamp(out_produced, tag, {results[target_idx]}, unnamed);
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
        maybe_stamp(out_produced, tag, {results[first_idx], results[second_idx]}, unnamed);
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
        maybe_stamp(out_produced, tag, {results[first_idx], results[second_idx]}, unnamed);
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
        maybe_stamp(out_produced, tag, {results[first_idx], results[second_idx]}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_TRANSLATE: {
        const auto target_idx = static_cast<std::size_t>(op.target);
        gp_Trsf trsf;
        trsf.SetTranslation(gp_Vec(op.a.x, op.a.y, op.a.z));
        out_produced = apply_rigid_trsf(results[target_idx], trsf, unnamed);
        consumed[target_idx] = true;
        maybe_stamp(out_produced, tag, {results[target_idx]}, unnamed);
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
        maybe_stamp(out_produced, tag, {results[target_idx]}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_FILLET_ALL: {
        const auto target_idx = static_cast<std::size_t>(op.target);
        auto st = run_edge_finish_op<BRepFilletAPI_MakeFillet>(
            op_index, op.opcode, results[target_idx], op.p0, unnamed, out_produced);
        if (!st.ok()) return st;
        consumed[target_idx] = true;
        maybe_stamp(out_produced, tag, {results[target_idx]}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_CHAMFER_ALL: {
        const auto target_idx = static_cast<std::size_t>(op.target);
        auto st = run_edge_finish_op<BRepFilletAPI_MakeChamfer>(
            op_index, op.opcode, results[target_idx], op.p0, unnamed, out_produced);
        if (!st.ok()) return st;
        consumed[target_idx] = true;
        maybe_stamp(out_produced, tag, {results[target_idx]}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_EXTRUDE: {
        const auto loops = cadkit::extract_oriented_profile_loops(request, op, loop_offsets);
        const auto frame = cadkit::build_feature_graph_frame(op.c, &op.b);
        naming::NamedShape profile_face;
        auto face_st = build_planar_profile_face(
            op_index, op.opcode, op.a, frame.dx, frame.dy, frame.dz, loops, unnamed, profile_face);
        if (!face_st.ok()) return face_st;

        const gp_Vec delta(frame.dz.x * op.p0, frame.dz.y * op.p0, frame.dz.z * op.p0);
        BRepPrimAPI_MakePrism prism(profile_face.shape, delta, true);
        if (!prism.IsDone() || prism.Shape().IsNull() || !BRepCheck_Analyzer(prism.Shape()).IsValid()) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                op_prefix(op_index, op.opcode) + "OCCT extrude produced invalid topology");
        }
        out_produced.shape = prism.Shape();
        out_produced.unnamed = unnamed;
        out_produced.names = unnamed ? naming::unnamed_marker() : operation_names(profile_face, prism);
        maybe_stamp(out_produced, tag, {}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    case CAD_FEATURE_OP_REVOLVE: {
        const auto loops = cadkit::extract_oriented_profile_loops(request, op, loop_offsets);
        const cad_vec3* opt_x = (vec3_len_sq(op.c) > 1e-24) ? &op.c : nullptr;
        const auto frame = cadkit::build_feature_graph_frame(op.b, opt_x);
        const cad_vec3 neg_dy{-frame.dy.x, -frame.dy.y, -frame.dy.z};
        naming::NamedShape profile_face;
        auto face_st = build_planar_profile_face(
            op_index, op.opcode, op.a, frame.dx, frame.dz, neg_dy, loops, unnamed, profile_face);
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
        maybe_stamp(out_produced, tag, {}, unnamed);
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
        maybe_stamp(out_produced, tag, {results[target_idx]}, unnamed);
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
        maybe_stamp(out_produced, tag, {results[target_idx]}, unnamed);
        return cadkit::FeatureGraphStatus::success();
    }

    default:
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            op_prefix(op_index, op.opcode) + "unsupported opcode");
    }
}

} // namespace cadkit_internal::feature_graph_ops
