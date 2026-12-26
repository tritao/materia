#include "feature_graph_executor.hpp"

#include "cadkit_internal.hpp"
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
#include <Standard_Failure.hxx>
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
#include <exception>
#include <limits>
#include <mutex>
#include <new>
#include <optional>
#include <sstream>
#include <string>
#include <vector>

using namespace cadkit_internal;

namespace {

struct FeatureBatchEntry {
    std::uint16_t generation = 1;
    std::optional<cadkit::FeatureGraphOutput> batch;
};

struct FeatureBatchTable {
    std::mutex mutex;
    std::vector<FeatureBatchEntry> entries;
    std::vector<std::uint16_t> free_slots;
};

FeatureBatchTable& feature_batch_table() {
    static auto* const instance = new FeatureBatchTable();
    return *instance;
}

std::mutex& g_feature_batches_mutex = feature_batch_table().mutex;
std::vector<FeatureBatchEntry>& g_feature_batches = feature_batch_table().entries;
std::vector<std::uint16_t>& g_free_feature_batch_slots = feature_batch_table().free_slots;

FeatureBatchEntry* lookup_feature_batch_locked(cad_feature_batch handle) {
    std::uint16_t slot = 0;
    std::uint16_t generation = 0;
    if (!decode_handle(handle, HandleKind::FeatureBatch, slot, generation)) {
        return nullptr;
    }
    const auto index = static_cast<std::size_t>(slot - 1);
    if (index >= g_feature_batches.size()) {
        return nullptr;
    }
    auto& entry = g_feature_batches[index];
    if (entry.generation != generation || !entry.batch.has_value()) {
        return nullptr;
    }
    return &entry;
}

cad_result insert_feature_batch(cadkit::FeatureGraphOutput output, cad_feature_batch* out_batch) {
    if (out_batch == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_batch must not be null");
    }
    std::lock_guard lock(g_feature_batches_mutex);
    try {
        std::uint16_t slot = 0;
        if (!g_free_feature_batch_slots.empty()) {
            slot = g_free_feature_batch_slots.back();
            g_free_feature_batch_slots.pop_back();
            auto& entry = g_feature_batches[slot - 1];
            entry.batch.emplace(std::move(output));
            *out_batch = encode_handle(HandleKind::FeatureBatch, slot, entry.generation);
            return CAD_OK;
        }
        if (g_feature_batches.size() >= kSlotMask) {
            return fail(CAD_ERROR_OUT_OF_MEMORY, "feature batch handle table is full");
        }
        g_feature_batches.emplace_back();
        auto& entry = g_feature_batches.back();
        entry.batch.emplace(std::move(output));
        slot = static_cast<std::uint16_t>(g_feature_batches.size());
        *out_batch = encode_handle(HandleKind::FeatureBatch, slot, entry.generation);
        return CAD_OK;
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

static_assert(sizeof(cad_feature_op) == 128, "cad_feature_op must remain fixed 128-byte zero-padding POD");

constexpr double kPi = 3.14159265358979323846;

bool vec3_finite(const cad_vec3& v) {
    return std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z);
}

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

cad_vec3 vec3_cross(const cad_vec3& a, const cad_vec3& b) {
    return {
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    };
}

double vec3_dot(const cad_vec3& a, const cad_vec3& b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

double signed_area_2d(const double* xy, std::uint32_t count) {
    double sum = 0.0;
    for (std::uint32_t i = 0; i < count; ++i) {
        const std::uint32_t next = (i + 1u == count) ? 0u : (i + 1u);
        const double x0 = xy[static_cast<std::size_t>(i) * 2u + 0u];
        const double y0 = xy[static_cast<std::size_t>(i) * 2u + 1u];
        const double x1 = xy[static_cast<std::size_t>(next) * 2u + 0u];
        const double y1 = xy[static_cast<std::size_t>(next) * 2u + 1u];
        sum += x0 * y1 - x1 * y0;
    }
    return 0.5 * sum;
}

bool point_strictly_inside_polygon_2d(double px, double py, const double* poly_xy, std::uint32_t count) {
    bool inside = false;
    for (std::uint32_t i = 0, j = count - 1u; i < count; j = i++) {
        const double xi = poly_xy[static_cast<std::size_t>(i) * 2u + 0u];
        const double yi = poly_xy[static_cast<std::size_t>(i) * 2u + 1u];
        const double xj = poly_xy[static_cast<std::size_t>(j) * 2u + 0u];
        const double yj = poly_xy[static_cast<std::size_t>(j) * 2u + 1u];

        // Reject points lying directly on a polygon edge.
        const double ex = xj - xi;
        const double ey = yj - yi;
        const double seg_len_sq = ex * ex + ey * ey;
        if (seg_len_sq > 1e-24) {
            const double t = std::clamp(((px - xi) * ex + (py - yi) * ey) / seg_len_sq, 0.0, 1.0);
            const double dx = px - (xi + t * ex);
            const double dy = py - (yi + t * ey);
            if (dx * dx + dy * dy <= 1e-16) {
                return false;
            }
        }

        const bool crosses = ((yi > py) != (yj > py)) &&
            (px < (xj - xi) * (py - yi) / (yj - yi) + xi);
        if (crosses) {
            inside = !inside;
        }
    }
    return inside;
}

const char* opcode_label(std::uint32_t opcode) {
    switch (opcode) {
    case CAD_FEATURE_OP_BOX: return "box";
    case CAD_FEATURE_OP_CYLINDER: return "cylinder";
    case CAD_FEATURE_OP_HOLE: return "hole";
    case CAD_FEATURE_OP_FUSE: return "fuse";
    case CAD_FEATURE_OP_CUT: return "cut";
    case CAD_FEATURE_OP_COMMON: return "common";
    case CAD_FEATURE_OP_TRANSLATE: return "translate";
    case CAD_FEATURE_OP_TRANSFORM: return "transform";
    case CAD_FEATURE_OP_SPHERE: return "sphere";
    case CAD_FEATURE_OP_FILLET_ALL: return "fillet_all";
    case CAD_FEATURE_OP_CHAMFER_ALL: return "chamfer_all";
    case CAD_FEATURE_OP_EXTRUDE: return "extrude";
    case CAD_FEATURE_OP_REVOLVE: return "revolve";
    case CAD_FEATURE_OP_LINEAR_PATTERN: return "linear_pattern";
    case CAD_FEATURE_OP_CIRCULAR_PATTERN: return "circular_pattern";
    default: return "unknown";
    }
}

std::string op_prefix(std::uint32_t index, std::uint32_t opcode) {
    return "feature graph op " + std::to_string(index) + " (" + opcode_label(opcode) + "): ";
}

std::vector<std::string> split_tags(const char* tags) {
    std::vector<std::string> out;
    if (tags == nullptr || tags[0] == '\0') return out;
    std::string current;
    for (const char* p = tags; *p != '\0'; ++p) {
        if (*p == '\n') {
            out.push_back(std::move(current));
            current.clear();
        } else if (*p != '\r') {
            current.push_back(*p);
        }
    }
    out.push_back(std::move(current));
    return out;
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

namespace cadkit {

FeatureGraphFrame build_feature_graph_frame(
    const cad_vec3& z_axis,
    const cad_vec3* optional_x_axis) {
    const cad_vec3 dz = vec3_normalize(z_axis);
    if (optional_x_axis != nullptr && vec3_len_sq(*optional_x_axis) > 1e-24) {
        const cad_vec3 raw_dx = vec3_normalize(*optional_x_axis);
        const cad_vec3 dy = vec3_normalize(vec3_cross(dz, raw_dx));
        const cad_vec3 dx = vec3_normalize(vec3_cross(dy, dz));
        return {dx, dy, dz};
    }
    const cad_vec3 helper = (std::abs(dz.z) < 0.9) ? cad_vec3{0.0, 0.0, 1.0} : cad_vec3{1.0, 0.0, 0.0};
    const double d = vec3_dot(helper, dz);
    const cad_vec3 proj{helper.x - dz.x * d, helper.y - dz.y * d, helper.z - dz.z * d};
    const cad_vec3 dx = vec3_normalize(proj);
    const cad_vec3 dy = vec3_normalize(vec3_cross(dz, dx));
    return {dx, dy, dz};
}

std::vector<std::uint64_t> compute_profile_loop_offsets(const FeatureGraphRequest& request) {
    std::vector<std::uint64_t> offsets;
    offsets.reserve(request.profile_loop_count);
    std::uint64_t cursor = 0;
    for (std::uint32_t k = 0; k < request.profile_loop_count; ++k) {
        offsets.push_back(cursor);
        cursor += static_cast<std::uint64_t>(request.profile_loop_counts[k]);
    }
    return offsets;
}

std::vector<std::vector<cad_vec2>> extract_oriented_profile_loops(
    const FeatureGraphRequest& request,
    const cad_feature_op& op,
    const std::vector<std::uint64_t>& loop_offsets) {
    std::vector<std::vector<cad_vec2>> loops;
    loops.reserve(op.profile_loop_count);
    for (std::uint32_t l = 0; l < op.profile_loop_count; ++l) {
        const std::uint32_t loop_idx = op.profile_loop_offset + l;
        const std::uint32_t vert_count = request.profile_loop_counts[loop_idx];
        const double* xy = request.profile_xy + loop_offsets[loop_idx] * 2u;
        const double area = signed_area_2d(xy, vert_count);
        const bool want_ccw = (l == 0u);
        const bool reverse = want_ccw ? (area < 0.0) : (area > 0.0);
        std::vector<cad_vec2> pts;
        pts.reserve(vert_count);
        if (!reverse) {
            for (std::uint32_t v = 0; v < vert_count; ++v) {
                pts.push_back({xy[static_cast<std::size_t>(v) * 2u + 0u],
                               xy[static_cast<std::size_t>(v) * 2u + 1u]});
            }
        } else {
            for (std::uint32_t v = 0; v < vert_count; ++v) {
                const std::uint32_t src = vert_count - 1u - v;
                pts.push_back({xy[static_cast<std::size_t>(src) * 2u + 0u],
                               xy[static_cast<std::size_t>(src) * 2u + 1u]});
            }
        }
        loops.push_back(std::move(pts));
    }
    return loops;
}

cad_vec3 resolve_circular_pattern_radial(
    const cad_vec3& unit_axis,
    const cad_vec3& optional_radial) {
    cad_vec3 raw = optional_radial;
    if (vec3_len_sq(raw) <= 1e-24) {
        raw = (std::abs(unit_axis.x) > 0.999) ? cad_vec3{0.0, 1.0, 0.0} : cad_vec3{1.0, 0.0, 0.0};
    }
    const double d = vec3_dot(raw, unit_axis);
    const cad_vec3 proj{
        raw.x - unit_axis.x * d,
        raw.y - unit_axis.y * d,
        raw.z - unit_axis.z * d
    };
    return vec3_normalize(proj);
}

double compute_circular_pattern_step_deg(
    std::uint32_t count,
    double angle_deg) {
    if (count <= 1u) return 0.0;
    const bool full_circle = std::abs(angle_deg - 360.0) <= 1e-9 || angle_deg >= 360.0;
    if (full_circle) {
        return 360.0 / static_cast<double>(count);
    }
    return angle_deg / static_cast<double>(count - 1u);
}

FeatureGraphRigidTransform compute_circular_pattern_instance_transform(
    const cad_vec3& origin,
    const cad_vec3& unit_axis,
    const cad_vec3& unit_radial,
    double angle_rad,
    double radius,
    bool orient) {
    const double c = std::cos(angle_rad);
    const double s = std::sin(angle_rad);
    const double t = 1.0 - c;
    const double ux = unit_axis.x;
    const double uy = unit_axis.y;
    const double uz = unit_axis.z;

    const cad_vec3 rx{
        t * ux * ux + c,
        t * uy * ux + s * uz,
        t * uz * ux - s * uy
    };
    const cad_vec3 ry{
        t * ux * uy - s * uz,
        t * uy * uy + c,
        t * uz * uy + s * ux
    };
    const cad_vec3 rz{
        t * ux * uz + s * uy,
        t * uy * uz - s * ux,
        t * uz * uz + c
    };

    const cad_vec3 orbital = (radius > 0.0)
        ? cad_vec3{
              (rx.x * unit_radial.x + ry.x * unit_radial.y + rz.x * unit_radial.z) * radius,
              (rx.y * unit_radial.x + ry.y * unit_radial.y + rz.y * unit_radial.z) * radius,
              (rx.z * unit_radial.x + ry.z * unit_radial.y + rz.z * unit_radial.z) * radius
          }
        : cad_vec3{0.0, 0.0, 0.0};

    if (!orient) {
        return {
            {1.0, 0.0, 0.0},
            {0.0, 1.0, 0.0},
            {0.0, 0.0, 1.0},
            orbital
        };
    }

    const cad_vec3 rot_origin{
        rx.x * origin.x + ry.x * origin.y + rz.x * origin.z,
        rx.y * origin.x + ry.y * origin.y + rz.y * origin.z,
        rx.z * origin.x + ry.z * origin.y + rz.z * origin.z
    };
    return {
        rx,
        ry,
        rz,
        {
            origin.x - rot_origin.x + orbital.x,
            origin.y - rot_origin.y + orbital.y,
            origin.z - rot_origin.z + orbital.z
        }
    };
}

FeatureGraphStatus validate_feature_graph_request(const FeatureGraphRequest& request) {
    if (request.ops == nullptr || request.op_count == 0) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            "feature graph requires at least one operation");
    }
    if (request.profile_loop_count > 0 && request.profile_loop_counts == nullptr) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            "profile_loop_counts must not be null when profile_loop_count > 0");
    }
    if (request.profile_xy_count > 0 && request.profile_xy == nullptr) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            "profile_xy must not be null when profile_xy_count > 0");
    }
    if ((request.profile_xy_count % 2u) != 0u) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            "profile_xy_count must be even (pairs of x, y coordinates)");
    }

    std::vector<std::uint64_t> loop_offsets;
    loop_offsets.reserve(request.profile_loop_count);
    std::uint64_t total_profile_verts = 0;
    const std::uint64_t available_verts = static_cast<std::uint64_t>(request.profile_xy_count) / 2u;
    for (std::uint32_t k = 0; k < request.profile_loop_count; ++k) {
        const std::uint32_t n = request.profile_loop_counts[k];
        if (n < 3u) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                "profile loop " + std::to_string(k) + " requires at least 3 vertices (got " +
                    std::to_string(n) + ")");
        }
        if (n > available_verts || total_profile_verts > available_verts - n) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                "profile_xy buffer too small for profile_loop_counts");
        }
        loop_offsets.push_back(total_profile_verts);
        total_profile_verts += n;
    }

    auto validate_profile_loops = [&](std::uint32_t i, const cad_feature_op& op, bool require_non_negative_r)
        -> FeatureGraphStatus {
        if (op.profile_loop_count == 0u) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(i, op.opcode) + "requires at least one profile loop");
        }
        const std::uint64_t end_loop =
            static_cast<std::uint64_t>(op.profile_loop_offset) + static_cast<std::uint64_t>(op.profile_loop_count);
        if (end_loop > static_cast<std::uint64_t>(request.profile_loop_count)) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(i, op.opcode) + "profile loop range [" + std::to_string(op.profile_loop_offset) +
                    ", " + std::to_string(end_loop) + ") exceeds profile_loop_count " +
                    std::to_string(request.profile_loop_count));
        }

        const std::uint32_t outer_idx = op.profile_loop_offset;
        const std::uint32_t outer_count = request.profile_loop_counts[outer_idx];
        const double* outer_xy = request.profile_xy + loop_offsets[outer_idx] * 2u;
        double outer_abs_area = 0.0;
        double total_hole_abs_area = 0.0;

        for (std::uint32_t l = 0; l < op.profile_loop_count; ++l) {
            const std::uint32_t loop_idx = op.profile_loop_offset + l;
            const std::uint32_t count = request.profile_loop_counts[loop_idx];
            const double* xy = request.profile_xy + loop_offsets[loop_idx] * 2u;

            for (std::uint32_t v = 0; v < count; ++v) {
                const double x = xy[static_cast<std::size_t>(v) * 2u + 0u];
                const double y = xy[static_cast<std::size_t>(v) * 2u + 1u];
                if (!std::isfinite(x) || !std::isfinite(y)) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "profile loop " + std::to_string(l) +
                            " contains non-finite vertex coordinates");
                }
                if (require_non_negative_r) {
                    if (x < 0.0) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "revolve profile vertex radial coordinate must be >= 0");
                    }
                    if (l > 0u && x <= 1e-9) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "revolve hole loop " + std::to_string(l) +
                                " must have strictly positive radial coordinates");
                    }
                }
            }
            for (std::uint32_t v = 0; v < count; ++v) {
                const std::uint32_t next = (v + 1u == count) ? 0u : (v + 1u);
                const double dx = xy[static_cast<std::size_t>(next) * 2u + 0u] -
                                  xy[static_cast<std::size_t>(v) * 2u + 0u];
                const double dy = xy[static_cast<std::size_t>(next) * 2u + 1u] -
                                  xy[static_cast<std::size_t>(v) * 2u + 1u];
                const double seg_len_sq = dx * dx + dy * dy;
                if (!std::isfinite(seg_len_sq) || seg_len_sq <= 1e-18) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "profile loop " + std::to_string(l) +
                            " has duplicate or zero-length consecutive vertices");
                }
            }
            const double area = signed_area_2d(xy, count);
            if (!std::isfinite(area) || std::abs(area) <= 1e-12) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "profile loop " + std::to_string(l) +
                        " has zero or degenerate area");
            }
            if (l == 0u) {
                outer_abs_area = std::abs(area);
            } else {
                total_hole_abs_area += std::abs(area);
                for (std::uint32_t v = 0; v < count; ++v) {
                    const double hx = xy[static_cast<std::size_t>(v) * 2u + 0u];
                    const double hy = xy[static_cast<std::size_t>(v) * 2u + 1u];
                    if (!point_strictly_inside_polygon_2d(hx, hy, outer_xy, outer_count)) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "hole loop " + std::to_string(l) +
                                " vertex " + std::to_string(v) + " is not strictly inside outer profile");
                    }
                }
            }
        }
        if (op.profile_loop_count > 1u && total_hole_abs_area >= outer_abs_area - 1e-12) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(i, op.opcode) + "hole loops exceed outer profile area");
        }
        return FeatureGraphStatus::success();
    };
    if (request.output_op_index < -1 ||
        (request.output_op_index >= 0 &&
         static_cast<std::uint32_t>(request.output_op_index) >= request.op_count)) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            "feature graph output_op_index " + std::to_string(request.output_op_index) +
                " out of range for op_count " + std::to_string(request.op_count));
    }
    for (std::size_t i = 0; i < request.export_indices.size(); ++i) {
        if (request.export_indices[i] >= request.op_count) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                "feature graph export index " + std::to_string(request.export_indices[i]) +
                    " out of range for op_count " + std::to_string(request.op_count));
        }
    }

    auto require_input = [&](std::uint32_t i, std::uint32_t opcode, std::int32_t idx, const char* role)
        -> FeatureGraphStatus {
        if (idx < 0 || static_cast<std::uint32_t>(idx) >= i) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(i, opcode) + role + " index " + std::to_string(idx) + " out of range");
        }
        return FeatureGraphStatus::success();
    };

    for (std::uint32_t i = 0; i < request.op_count; ++i) {
        const auto& op = request.ops[i];
        switch (op.opcode) {
        case CAD_FEATURE_OP_BOX:
            if (!vec3_finite(op.a) || !vec3_finite(op.b) ||
                op.b.x <= 0.0 || op.b.y <= 0.0 || op.b.z <= 0.0) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "box requires finite origin and positive dimensions");
            }
            break;

        case CAD_FEATURE_OP_CYLINDER: {
            const double axis_len_sq = vec3_len_sq(op.b);
            if (!vec3_finite(op.a) || !vec3_finite(op.b) ||
                !std::isfinite(axis_len_sq) || axis_len_sq <= 1e-24) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "cylinder requires finite origin and nonzero axis");
            }
            const double span = op.p1 - op.p0;
            if (!std::isfinite(op.p0) || !std::isfinite(op.p1) || !std::isfinite(op.p2) ||
                !std::isfinite(span) || op.p2 <= 0.0 || span <= 0.0) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "cylinder requires positive radius and finite to > from");
            }
            break;
        }

        case CAD_FEATURE_OP_HOLE: {
            auto st = require_input(i, op.opcode, op.target, "target");
            if (!st.ok()) return st;
            const double axis_len_sq = vec3_len_sq(op.b);
            if (!vec3_finite(op.a) || !vec3_finite(op.b) ||
                !std::isfinite(axis_len_sq) || axis_len_sq <= 1e-24) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "hole requires finite origin and nonzero axis");
            }
            const double span = op.p1 - op.p0;
            if (!std::isfinite(op.p0) || !std::isfinite(op.p1) || !std::isfinite(op.p2) ||
                !std::isfinite(span) || op.p2 <= 0.0 || span <= 0.0) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "hole requires positive radius and finite to > from");
            }
            break;
        }

        case CAD_FEATURE_OP_FUSE:
        case CAD_FEATURE_OP_CUT:
        case CAD_FEATURE_OP_COMMON: {
            auto st = require_input(i, op.opcode, op.target, "target");
            if (!st.ok()) return st;
            st = require_input(i, op.opcode, op.tool, "tool");
            if (!st.ok()) return st;
            break;
        }

        case CAD_FEATURE_OP_TRANSLATE: {
            auto st = require_input(i, op.opcode, op.target, "target");
            if (!st.ok()) return st;
            if (!vec3_finite(op.a)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "translation vector must be finite");
            }
            break;
        }

        case CAD_FEATURE_OP_TRANSFORM: {
            auto st = require_input(i, op.opcode, op.target, "target");
            if (!st.ok()) return st;
            const double len_sq_b = vec3_len_sq(op.b);
            const double len_sq_c = vec3_len_sq(op.c);
            if (!vec3_finite(op.a) || !vec3_finite(op.b) || !vec3_finite(op.c) ||
                !std::isfinite(len_sq_b) || len_sq_b <= 1e-24 ||
                !std::isfinite(len_sq_c) || len_sq_c <= 1e-24) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "transform requires finite origin and nonzero x/z axes");
            }
            const double len_b = std::sqrt(len_sq_b);
            const double len_c = std::sqrt(len_sq_c);
            const double denom = len_b * len_c;
            const double dot = (op.b.x * op.c.x + op.b.y * op.c.y + op.b.z * op.c.z) / denom;
            if (!std::isfinite(dot) || std::abs(dot) >= 1e-6) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "transform x and z axes must be perpendicular");
            }
            break;
        }

        case CAD_FEATURE_OP_SPHERE:
            if (!vec3_finite(op.a) || !std::isfinite(op.p0) || op.p0 <= 0.0) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "sphere requires finite center and positive radius");
            }
            break;

        case CAD_FEATURE_OP_FILLET_ALL:
        case CAD_FEATURE_OP_CHAMFER_ALL: {
            auto st = require_input(i, op.opcode, op.target, "target");
            if (!st.ok()) return st;
            if (!std::isfinite(op.p0) || op.p0 <= 0.0) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "edge finish amount must be finite and positive");
            }
            break;
        }

        case CAD_FEATURE_OP_EXTRUDE: {
            const double len_sq_b = vec3_len_sq(op.b);
            const double len_sq_c = vec3_len_sq(op.c);
            if (!vec3_finite(op.a) || !vec3_finite(op.b) || !vec3_finite(op.c) ||
                !std::isfinite(len_sq_b) || len_sq_b <= 1e-24 ||
                !std::isfinite(len_sq_c) || len_sq_c <= 1e-24) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "extrude requires finite origin and nonzero x/z axes");
            }
            const double dot = vec3_dot(op.b, op.c) / (std::sqrt(len_sq_b) * std::sqrt(len_sq_c));
            if (!std::isfinite(dot) || std::abs(dot) >= 1e-6) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "extrude x and z axes must be perpendicular");
            }
            if (!std::isfinite(op.p0) || std::abs(op.p0) <= 1e-12) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "extrude requires finite nonzero height");
            }
            auto st = validate_profile_loops(i, op, false);
            if (!st.ok()) return st;
            break;
        }

        case CAD_FEATURE_OP_REVOLVE: {
            const double len_sq_b = vec3_len_sq(op.b);
            if (!vec3_finite(op.a) || !vec3_finite(op.b) || !vec3_finite(op.c) ||
                !std::isfinite(len_sq_b) || len_sq_b <= 1e-24) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "revolve requires finite origin and nonzero axis");
            }
            const double len_sq_c = vec3_len_sq(op.c);
            if (!std::isfinite(len_sq_c)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "revolve meridian radial axis overflow");
            }
            if (len_sq_c > 0.0) {
                if (len_sq_c <= 1e-24) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "revolve meridian radial axis magnitude too small");
                }
                const double dot = vec3_dot(op.b, op.c) / (std::sqrt(len_sq_b) * std::sqrt(len_sq_c));
                if (!std::isfinite(dot) || std::abs(dot) >= 1e-6) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "revolve meridian radial axis must be perpendicular to axis");
                }
            }
            if (!std::isfinite(op.p0) || op.p0 <= 1e-6 || op.p0 > 360.0 + 1e-9) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "revolve angle must be finite and in (0, 360] degrees");
            }
            if (!std::isfinite(op.p1) ||
                (op.p1 != 0.0 && (op.p1 < 3.0 || op.p1 > 4096.0))) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "revolve circular_segments must be 0 or in [3, 4096]");
            }
            auto st = validate_profile_loops(i, op, true);
            if (!st.ok()) return st;
            break;
        }

        case CAD_FEATURE_OP_LINEAR_PATTERN: {
            auto st = require_input(i, op.opcode, op.target, "target");
            if (!st.ok()) return st;
            if (!vec3_finite(op.a) || !vec3_finite(op.b) || !vec3_finite(op.c)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "linear pattern requires finite step and offset vectors");
            }
            if (!std::isfinite(op.p0) || std::floor(op.p0) != op.p0 ||
                op.p0 < 1.0 || op.p0 > static_cast<double>(kMaxFeaturePatternInstances)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "linear pattern count must be an integer in [1, 256]");
            }
            if (!std::isfinite(op.p1) || std::floor(op.p1) != op.p1 ||
                op.p1 < 0.0 || op.p1 > static_cast<double>(kMaxFeaturePatternInstances)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "linear pattern second count must be 0 or an integer in [1, 256]");
            }
            const auto count1 = static_cast<std::uint64_t>(op.p0);
            const auto count2 = (op.p1 == 0.0) ? 1ull : static_cast<std::uint64_t>(op.p1);
            if (count1 * count2 > static_cast<std::uint64_t>(kMaxFeaturePatternInstances)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "linear pattern total instance count exceeds maximum 256");
            }
            break;
        }

        case CAD_FEATURE_OP_CIRCULAR_PATTERN: {
            auto st = require_input(i, op.opcode, op.target, "target");
            if (!st.ok()) return st;
            const double axis_len_sq = vec3_len_sq(op.b);
            if (!vec3_finite(op.a) || !vec3_finite(op.b) || !vec3_finite(op.c) ||
                !std::isfinite(axis_len_sq) || axis_len_sq <= 1e-24) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "circular pattern requires finite origin and nonzero axis");
            }
            if (!std::isfinite(op.p0) || std::floor(op.p0) != op.p0 ||
                op.p0 < 1.0 || op.p0 > static_cast<double>(kMaxFeaturePatternInstances)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "circular pattern count must be an integer in [1, 256]");
            }
            if (!std::isfinite(op.p1) || op.p1 <= 1e-6 || op.p1 > 360.0 + 1e-9) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "circular pattern angle_deg must be finite and in (0, 360]");
            }
            if (!std::isfinite(op.p2)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "circular pattern start_angle_deg must be finite");
            }
            if (!std::isfinite(op.p3) || op.p3 < 0.0) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "circular pattern radius must be finite and >= 0");
            }
            if (op.p3 > 0.0) {
                const double c_len_sq = vec3_len_sq(op.c);
                if (!std::isfinite(c_len_sq)) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "circular pattern radial direction overflow");
                }
                if (c_len_sq > 0.0) {
                    const cad_vec3 unit_axis = vec3_normalize(op.b);
                    const double d = vec3_dot(op.c, unit_axis);
                    const cad_vec3 proj{
                        op.c.x - unit_axis.x * d,
                        op.c.y - unit_axis.y * d,
                        op.c.z - unit_axis.z * d
                    };
                    const double proj_len_sq = vec3_len_sq(proj);
                    if (!std::isfinite(proj_len_sq) || proj_len_sq <= 1e-18) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "circular pattern radial direction must not be parallel to axis");
                    }
                }
            }
            break;
        }

        default:
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(i, op.opcode) + "unsupported opcode " + std::to_string(op.opcode));
        }
    }
    return FeatureGraphStatus::success();
}

FeatureGraphStatus OcctFeatureGraphExecutor::execute(
    const FeatureGraphRequest& request,
    FeatureGraphOutput& out) const {
    const auto validation = validate_feature_graph_request(request);
    if (!validation.ok()) {
        return validation;
    }

    const bool unnamed = (request.flags & CAD_FEATURE_GRAPH_FLAG_UNNAMED) != 0;

    try {
        // Every intermediate TopoDS_Shape lives solely in this local RAII vector.
        std::vector<naming::NamedShape> results(request.op_count);
        std::vector<bool> consumed(request.op_count, false);
        const std::vector<std::uint64_t> loop_offsets = compute_profile_loop_offsets(request);

        for (std::uint32_t i = 0; i < request.op_count; ++i) {
            const auto& op = request.ops[i];
            const std::string tag = (i < request.feature_tags.size()) ? request.feature_tags[i] : std::string();
            naming::NamedShape produced;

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
                    produced = apply_rigid_trsf(base, trsf, unnamed);
                } else {
                    produced = std::move(base);
                }
                maybe_stamp(produced, tag, {}, unnamed);
                break;
            }

            case CAD_FEATURE_OP_CYLINDER: {
                produced = build_cylinder_solid(op.a, op.b, op.p0, op.p1, op.p2, unnamed);
                maybe_stamp(produced, tag, {}, unnamed);
                break;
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
                    produced = apply_rigid_trsf(base, trsf, unnamed);
                } else {
                    produced = std::move(base);
                }
                maybe_stamp(produced, tag, {}, unnamed);
                break;
            }

            case CAD_FEATURE_OP_HOLE: {
                const auto target_idx = static_cast<std::size_t>(op.target);
                naming::NamedShape tool = build_cylinder_solid(op.a, op.b, op.p0, op.p1, op.p2, unnamed);
                auto st = run_boolean_op<BRepAlgoAPI_Cut>(
                    i, op.opcode, results[target_idx], tool, unnamed, produced);
                if (!st.ok()) return st;
                consumed[target_idx] = true;
                maybe_stamp(produced, tag, {results[target_idx]}, unnamed);
                break;
            }

            case CAD_FEATURE_OP_FUSE: {
                const auto first_idx = static_cast<std::size_t>(op.target);
                const auto second_idx = static_cast<std::size_t>(op.tool);
                auto st = run_boolean_op<BRepAlgoAPI_Fuse>(
                    i, op.opcode, results[first_idx], results[second_idx], unnamed, produced);
                if (!st.ok()) return st;
                consumed[first_idx] = true;
                consumed[second_idx] = true;
                maybe_stamp(produced, tag, {results[first_idx], results[second_idx]}, unnamed);
                break;
            }

            case CAD_FEATURE_OP_CUT: {
                const auto first_idx = static_cast<std::size_t>(op.target);
                const auto second_idx = static_cast<std::size_t>(op.tool);
                auto st = run_boolean_op<BRepAlgoAPI_Cut>(
                    i, op.opcode, results[first_idx], results[second_idx], unnamed, produced);
                if (!st.ok()) return st;
                consumed[first_idx] = true;
                consumed[second_idx] = true;
                maybe_stamp(produced, tag, {results[first_idx], results[second_idx]}, unnamed);
                break;
            }

            case CAD_FEATURE_OP_COMMON: {
                const auto first_idx = static_cast<std::size_t>(op.target);
                const auto second_idx = static_cast<std::size_t>(op.tool);
                auto st = run_boolean_op<BRepAlgoAPI_Common>(
                    i, op.opcode, results[first_idx], results[second_idx], unnamed, produced);
                if (!st.ok()) return st;
                consumed[first_idx] = true;
                consumed[second_idx] = true;
                maybe_stamp(produced, tag, {results[first_idx], results[second_idx]}, unnamed);
                break;
            }

            case CAD_FEATURE_OP_TRANSLATE: {
                const auto target_idx = static_cast<std::size_t>(op.target);
                gp_Trsf trsf;
                trsf.SetTranslation(gp_Vec(op.a.x, op.a.y, op.a.z));
                produced = apply_rigid_trsf(results[target_idx], trsf, unnamed);
                consumed[target_idx] = true;
                maybe_stamp(produced, tag, {results[target_idx]}, unnamed);
                break;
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
                produced = apply_rigid_trsf(results[target_idx], trsf, unnamed);
                consumed[target_idx] = true;
                maybe_stamp(produced, tag, {results[target_idx]}, unnamed);
                break;
            }

            case CAD_FEATURE_OP_FILLET_ALL: {
                const auto target_idx = static_cast<std::size_t>(op.target);
                auto st = run_edge_finish_op<BRepFilletAPI_MakeFillet>(
                    i, op.opcode, results[target_idx], op.p0, unnamed, produced);
                if (!st.ok()) return st;
                consumed[target_idx] = true;
                maybe_stamp(produced, tag, {results[target_idx]}, unnamed);
                break;
            }

            case CAD_FEATURE_OP_CHAMFER_ALL: {
                const auto target_idx = static_cast<std::size_t>(op.target);
                auto st = run_edge_finish_op<BRepFilletAPI_MakeChamfer>(
                    i, op.opcode, results[target_idx], op.p0, unnamed, produced);
                if (!st.ok()) return st;
                consumed[target_idx] = true;
                maybe_stamp(produced, tag, {results[target_idx]}, unnamed);
                break;
            }

            case CAD_FEATURE_OP_EXTRUDE: {
                const auto loops = extract_oriented_profile_loops(request, op, loop_offsets);
                const auto frame = build_feature_graph_frame(op.c, &op.b);
                naming::NamedShape profile_face;
                auto face_st = build_planar_profile_face(
                    i, op.opcode, op.a, frame.dx, frame.dy, frame.dz, loops, unnamed, profile_face);
                if (!face_st.ok()) return face_st;

                const gp_Vec delta(frame.dz.x * op.p0, frame.dz.y * op.p0, frame.dz.z * op.p0);
                BRepPrimAPI_MakePrism prism(profile_face.shape, delta, true);
                if (!prism.IsDone() || prism.Shape().IsNull() || !BRepCheck_Analyzer(prism.Shape()).IsValid()) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_OPERATION_FAILED,
                        op_prefix(i, op.opcode) + "OCCT extrude produced invalid topology");
                }
                produced.shape = prism.Shape();
                produced.unnamed = unnamed;
                produced.names = unnamed ? naming::unnamed_marker() : operation_names(profile_face, prism);
                maybe_stamp(produced, tag, {}, unnamed);
                break;
            }

            case CAD_FEATURE_OP_REVOLVE: {
                const auto loops = extract_oriented_profile_loops(request, op, loop_offsets);
                const cad_vec3* opt_x = (vec3_len_sq(op.c) > 1e-24) ? &op.c : nullptr;
                const auto frame = build_feature_graph_frame(op.b, opt_x);
                const cad_vec3 neg_dy{-frame.dy.x, -frame.dy.y, -frame.dy.z};
                naming::NamedShape profile_face;
                auto face_st = build_planar_profile_face(
                    i, op.opcode, op.a, frame.dx, frame.dz, neg_dy, loops, unnamed, profile_face);
                if (!face_st.ok()) return face_st;

                const gp_Ax1 axis(
                    gp_Pnt(op.a.x, op.a.y, op.a.z),
                    gp_Dir(frame.dz.x, frame.dz.y, frame.dz.z));
                const bool full_turn = std::abs(op.p0 - 360.0) <= 1e-9 || op.p0 >= 360.0;
                const double angle_rad = std::min(op.p0, 360.0) * (kPi / 180.0);
                if (full_turn) {
                    BRepPrimAPI_MakeRevol revol(profile_face.shape, axis, true);
                    if (!revol.IsDone() || revol.Shape().IsNull() || !BRepCheck_Analyzer(revol.Shape()).IsValid()) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_OPERATION_FAILED,
                            op_prefix(i, op.opcode) + "OCCT full revolve produced invalid topology");
                    }
                    produced.shape = revol.Shape();
                    produced.unnamed = unnamed;
                    produced.names = unnamed ? naming::unnamed_marker() : operation_names(profile_face, revol);
                } else {
                    BRepPrimAPI_MakeRevol revol(profile_face.shape, axis, angle_rad, true);
                    if (!revol.IsDone() || revol.Shape().IsNull() || !BRepCheck_Analyzer(revol.Shape()).IsValid()) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_OPERATION_FAILED,
                            op_prefix(i, op.opcode) + "OCCT partial revolve produced invalid topology");
                    }
                    produced.shape = revol.Shape();
                    produced.unnamed = unnamed;
                    produced.names = unnamed ? naming::unnamed_marker() : operation_names(profile_face, revol);
                }
                maybe_stamp(produced, tag, {}, unnamed);
                break;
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
                auto st = combine_pattern_copies(i, op.opcode, copies, unnamed, produced);
                if (!st.ok()) return st;
                consumed[target_idx] = true;
                maybe_stamp(produced, tag, {results[target_idx]}, unnamed);
                break;
            }

            case CAD_FEATURE_OP_CIRCULAR_PATTERN: {
                const auto target_idx = static_cast<std::size_t>(op.target);
                const auto count = static_cast<std::uint32_t>(op.p0);
                const cad_vec3 unit_axis = vec3_normalize(op.b);
                const cad_vec3 unit_radial = (op.p3 > 0.0)
                    ? resolve_circular_pattern_radial(unit_axis, op.c)
                    : cad_vec3{1.0, 0.0, 0.0};
                const double step_deg = compute_circular_pattern_step_deg(count, op.p1);
                const bool orient = (op.flags & CAD_FEATURE_OP_FLAG_CIRCULAR_NO_ORIENT) == 0u;
                std::vector<naming::NamedShape> copies;
                copies.reserve(count);
                for (std::uint32_t k = 0; k < count; ++k) {
                    const double angle_rad = (op.p2 + step_deg * static_cast<double>(k)) * (kPi / 180.0);
                    const auto xf = compute_circular_pattern_instance_transform(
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
                auto st = combine_pattern_copies(i, op.opcode, copies, unnamed, produced);
                if (!st.ok()) return st;
                consumed[target_idx] = true;
                maybe_stamp(produced, tag, {results[target_idx]}, unnamed);
                break;
            }

            default:
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "unsupported opcode");
            }

            results[i] = std::move(produced);
        }

        // Select final output shape.
        if (request.output_op_index >= 0) {
            const auto out_idx = static_cast<std::size_t>(request.output_op_index);
            out.shape = results[out_idx].shape;
            out.names = results[out_idx].names;
        } else {
            std::vector<std::size_t> unconsumed;
            unconsumed.reserve(request.op_count);
            for (std::size_t i = 0; i < request.op_count; ++i) {
                if (!consumed[i]) unconsumed.push_back(i);
            }
            if (unconsumed.size() == 1) {
                out.shape = results[unconsumed[0]].shape;
                out.names = results[unconsumed[0]].names;
            } else if (unconsumed.size() > 1) {
                BRep_Builder builder;
                TopoDS_Compound compound;
                builder.MakeCompound(compound);
                std::vector<naming::NamedShape> members;
                members.reserve(unconsumed.size());
                for (std::size_t idx : unconsumed) {
                    builder.Add(compound, results[idx].shape);
                    if (!unnamed) members.push_back(results[idx]);
                }
                out.shape = compound;
                out.names = unnamed ? naming::unnamed_marker() : naming::propagate(members, nullptr, compound);
            } else {
                out.shape = results.back().shape;
                out.names = results.back().names;
            }
        }

        if (out.shape.IsNull() || !has_any_solid(out.shape)) {
            return FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                "feature graph produced an empty solid");
        }
        if (!BRepCheck_Analyzer(out.shape).IsValid()) {
            return FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                "feature graph produced invalid topology");
        }

        out.has_bounds = compute_bounds(out.shape, out.bounds);
        if (!out.has_bounds) {
            return FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                "feature graph produced a shape with void bounds");
        }

        out.exported.clear();
        out.exported.reserve(request.export_indices.size());
        for (std::uint32_t idx : request.export_indices) {
            out.exported.push_back(results[idx]);
        }

        return FeatureGraphStatus::success();
    } catch (const Standard_Failure& error) {
        std::string msg = error.what();
        if (msg.empty()) msg = "OCCT exception during feature graph execution";
        return FeatureGraphStatus::error(CAD_ERROR_OPERATION_FAILED, std::move(msg));
    } catch (const std::bad_alloc& error) {
        return FeatureGraphStatus::error(CAD_ERROR_OUT_OF_MEMORY, error.what());
    } catch (const std::exception& error) {
        return FeatureGraphStatus::error(CAD_ERROR_OPERATION_FAILED, error.what());
    } catch (...) {
        return FeatureGraphStatus::error(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

} // namespace cadkit

extern "C" CADKIT_API cad_result cad_feature_graph_execute_with_profiles(
    const cad_feature_op* ops,
    uint32_t op_count,
    const double* profile_xy,
    uint32_t profile_xy_count,
    const uint32_t* profile_loop_counts,
    uint32_t profile_loop_count,
    const char* feature_tags,
    int32_t output_op_index,
    uint32_t flags,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    cadkit::FeatureGraphOutput output;
    try {
        cadkit::FeatureGraphRequest request;
        request.ops = ops;
        request.op_count = op_count;
        request.profile_xy = profile_xy;
        request.profile_xy_count = profile_xy_count;
        request.profile_loop_counts = profile_loop_counts;
        request.profile_loop_count = profile_loop_count;
        request.feature_tags = split_tags(feature_tags);
        request.output_op_index = output_op_index;
        request.flags = flags;

        const cadkit::OcctFeatureGraphExecutor executor;
        const auto status = executor.execute(request, output);
        if (!status.ok()) {
            return fail(status.code, status.message.c_str());
        }
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }

    return insert_shape(
        std::move(output.shape),
        out_shape,
        std::move(output.names),
        true,
        output.has_bounds ? &output.bounds : nullptr);
}

extern "C" CADKIT_API cad_result cad_feature_graph_execute(
    const cad_feature_op* ops,
    uint32_t op_count,
    const char* feature_tags,
    int32_t output_op_index,
    uint32_t flags,
    cad_shape* out_shape) {
    return cad_feature_graph_execute_with_profiles(
        ops, op_count, nullptr, 0, nullptr, 0, feature_tags, output_op_index, flags, out_shape);
}

extern "C" CADKIT_API cad_result cad_feature_graph_execute_batch_with_profiles(
    const cad_feature_op* ops,
    uint32_t op_count,
    const double* profile_xy,
    uint32_t profile_xy_count,
    const uint32_t* profile_loop_counts,
    uint32_t profile_loop_count,
    const char* feature_tags,
    int32_t output_op_index,
    uint32_t flags,
    const uint32_t* export_indices,
    uint32_t export_count,
    cad_feature_batch* out_batch) {
    clear_error();
    if (out_batch == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_batch must not be null");
    }
    *out_batch = 0;
    if (export_count > 0 && export_indices == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "export_indices must not be null when export_count > 0");
    }

    cadkit::FeatureGraphOutput output;
    try {
        cadkit::FeatureGraphRequest request;
        request.ops = ops;
        request.op_count = op_count;
        request.profile_xy = profile_xy;
        request.profile_xy_count = profile_xy_count;
        request.profile_loop_counts = profile_loop_counts;
        request.profile_loop_count = profile_loop_count;
        request.feature_tags = split_tags(feature_tags);
        request.output_op_index = output_op_index;
        request.flags = flags;
        if (export_count > 0) {
            request.export_indices.assign(export_indices, export_indices + export_count);
        }

        const cadkit::OcctFeatureGraphExecutor executor;
        const auto status = executor.execute(request, output);
        if (!status.ok()) {
            return fail(status.code, status.message.c_str());
        }
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }

    return insert_feature_batch(std::move(output), out_batch);
}

extern "C" CADKIT_API cad_result cad_feature_graph_execute_batch(
    const cad_feature_op* ops,
    uint32_t op_count,
    const char* feature_tags,
    int32_t output_op_index,
    uint32_t flags,
    const uint32_t* export_indices,
    uint32_t export_count,
    cad_feature_batch* out_batch) {
    return cad_feature_graph_execute_batch_with_profiles(
        ops,
        op_count,
        nullptr,
        0,
        nullptr,
        0,
        feature_tags,
        output_op_index,
        flags,
        export_indices,
        export_count,
        out_batch);
}

extern "C" CADKIT_API cad_result cad_feature_batch_result_shape(
    cad_feature_batch batch,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    TopoDS_Shape shape;
    naming::ElementMapPtr names;
    cad_bounds bounds = {{0.0, 0.0, 0.0}, {0.0, 0.0, 0.0}};
    bool has_bounds = false;
    {
        std::lock_guard lock(g_feature_batches_mutex);
        auto* entry = lookup_feature_batch_locked(batch);
        if (entry == nullptr) {
            return fail(CAD_ERROR_INVALID_HANDLE, "feature batch handle is invalid or stale");
        }
        shape = entry->batch->shape;
        names = entry->batch->names;
        bounds = entry->batch->bounds;
        has_bounds = entry->batch->has_bounds;
    }

    return insert_shape(
        std::move(shape),
        out_shape,
        std::move(names),
        true,
        has_bounds ? &bounds : nullptr);
}

extern "C" CADKIT_API cad_result cad_feature_batch_bounds(
    cad_feature_batch batch,
    cad_bounds* out_bounds) {
    clear_error();
    if (out_bounds == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_bounds must not be null");
    }
    *out_bounds = {{0.0, 0.0, 0.0}, {0.0, 0.0, 0.0}};

    std::lock_guard lock(g_feature_batches_mutex);
    auto* entry = lookup_feature_batch_locked(batch);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "feature batch handle is invalid or stale");
    }
    if (!entry->batch->has_bounds) {
        return fail(CAD_ERROR_OPERATION_FAILED, "feature batch has no bounds");
    }
    *out_bounds = entry->batch->bounds;
    return CAD_OK;
}

extern "C" CADKIT_API cad_result cad_feature_batch_export_count(
    cad_feature_batch batch,
    uint32_t* out_count) {
    clear_error();
    if (out_count == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_count must not be null");
    }
    *out_count = 0;

    std::lock_guard lock(g_feature_batches_mutex);
    auto* entry = lookup_feature_batch_locked(batch);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "feature batch handle is invalid or stale");
    }
    if (entry->batch->exported.size() > std::numeric_limits<std::uint32_t>::max()) {
        return fail(CAD_ERROR_OPERATION_FAILED, "export count exceeds 32-bit range");
    }
    *out_count = static_cast<std::uint32_t>(entry->batch->exported.size());
    return CAD_OK;
}

extern "C" CADKIT_API cad_result cad_feature_batch_export_shape_at(
    cad_feature_batch batch,
    uint32_t index,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    TopoDS_Shape shape;
    naming::ElementMapPtr names;
    {
        std::lock_guard lock(g_feature_batches_mutex);
        auto* entry = lookup_feature_batch_locked(batch);
        if (entry == nullptr) {
            return fail(CAD_ERROR_INVALID_HANDLE, "feature batch handle is invalid or stale");
        }
        if (index >= entry->batch->exported.size()) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, "feature batch export index out of range");
        }
        shape = entry->batch->exported[index].shape;
        names = entry->batch->exported[index].names;
    }

    return insert_shape(std::move(shape), out_shape, std::move(names), true);
}

extern "C" CADKIT_API void cad_feature_batch_destroy(cad_feature_batch batch) {
    clear_error();
    std::lock_guard lock(g_feature_batches_mutex);
    auto* entry = lookup_feature_batch_locked(batch);
    if (entry == nullptr) {
        return;
    }
    const auto slot = static_cast<std::uint16_t>(batch & kSlotMask);
    entry->batch.reset();
    if (advance_generation(entry->generation)) {
        try {
            g_free_feature_batch_slots.push_back(slot);
        } catch (...) {
            // Retire slot rather than letting an exception cross the C ABI boundary.
        }
    }
}
