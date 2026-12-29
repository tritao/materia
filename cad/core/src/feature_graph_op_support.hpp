// Helpers shared by the OCCT FeatureGraph op runners.
#pragma once

#include "cadkit_internal.hpp"
#include "feature_graph_executor.hpp"
#include "naming.hpp"

#include <BRepAdaptor_Surface.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepGProp.hxx>
#include <BRepGProp_Face.hxx>
#include <BRepLib.hxx>
#include <BRepTools.hxx>
#include <BRep_Builder.hxx>
#include <BRep_Tool.hxx>
#include <GProp_GProps.hxx>
#include <GeomAbs_SurfaceType.hxx>
#include <Geom_Surface.hxx>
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
#include <TopoDS_Face.hxx>
#include <TopoDS_Solid.hxx>
#include <gp_Dir.hxx>
#include <gp_Pln.hxx>
#include <gp_Pnt.hxx>
#include <gp_Vec.hxx>

#include <charconv>
#include <cmath>
#include <cstdint>
#include <string>
#include <vector>

namespace cadkit_internal::feature_graph_ops {

inline double vec3_len_sq(const cad_vec3& v) {
    return v.x * v.x + v.y * v.y + v.z * v.z;
}

inline cad_vec3 vec3_normalize(const cad_vec3& v) {
    const double len = std::sqrt(vec3_len_sq(v));
    if (!std::isfinite(len) || len <= 1e-24) {
        return {0.0, 0.0, 1.0};
    }
    return {v.x / len, v.y / len, v.z / len};
}

inline std::string op_prefix(std::uint32_t index, std::uint32_t opcode) {
    return "feature graph op " + std::to_string(index) + " (" +
           cadkit::feature_graph_opcode_label(opcode) + "): ";
}

inline bool compute_face_outward_normal(const TopoDS_Face& face, cad_vec3& out_normal) {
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

inline const std::vector<std::string>& tag_fields_of(const cadkit::FeatureGraphRequest& request, std::uint32_t op_index) {
    static const std::vector<std::string> none;
    return op_index < request.tag_fields.size() ? request.tag_fields[op_index] : none;
}

// Resolves the element indices an op picks (FeatureGraphRequest::tag_fields) on `source`.
inline cadkit::FeatureGraphStatus read_picks(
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

inline double ensure_positive_solid_orientation(TopoDS_Shape& shape) {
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

// The one solid of an op's target, for ops that work on a single solid. Its faces are those of `source`.
inline cadkit::FeatureGraphStatus single_solid(
    std::uint32_t op_index,
    std::uint32_t opcode,
    const TopoDS_Shape& source,
    TopoDS_Shape& out_solid) {
    TopExp_Explorer solids(source, TopAbs_SOLID);
    if (!solids.More()) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT, op_prefix(op_index, opcode) + "target contains no solid");
    }
    out_solid = solids.Current();
    solids.Next();
    if (solids.More()) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT, op_prefix(op_index, opcode) + "requires a single solid");
    }
    return cadkit::FeatureGraphStatus::success();
}

} // namespace cadkit_internal::feature_graph_ops
