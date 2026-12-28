#include "feature_graph_common.hpp"
#include "manifold_brep_ops.hpp"

#include <manifold/manifold.h>
#include <manifold/polygon.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <exception>
#include <limits>
#include <memory>
#include <new>
#include <string>
#include <vector>

namespace {

const char* manifold_error_label(manifold::Manifold::Error error) {
    switch (error) {
    case manifold::Manifold::Error::NoError: return "no error";
    case manifold::Manifold::Error::NonFiniteVertex: return "non-finite vertex";
    case manifold::Manifold::Error::NotManifold: return "not manifold";
    case manifold::Manifold::Error::VertexOutOfBounds: return "vertex out of bounds";
    case manifold::Manifold::Error::PropertiesWrongLength: return "properties wrong length";
    case manifold::Manifold::Error::MissingPositionProperties: return "missing position properties";
    case manifold::Manifold::Error::MergeVectorsDifferentLengths: return "merge vectors different lengths";
    case manifold::Manifold::Error::MergeIndexOutOfBounds: return "merge index out of bounds";
    case manifold::Manifold::Error::TransformWrongLength: return "transform wrong length";
    case manifold::Manifold::Error::RunIndexWrongLength: return "run index wrong length";
    case manifold::Manifold::Error::FaceIDWrongLength: return "face ID wrong length";
    case manifold::Manifold::Error::InvalidConstruction: return "invalid construction";
    case manifold::Manifold::Error::ResultTooLarge: return "result too large";
    case manifold::Manifold::Error::InvalidTangents: return "invalid tangents";
    case manifold::Manifold::Error::Cancelled: return "cancelled";
    }
    return "unknown manifold error";
}

bool op_uses_target(std::uint32_t opcode) {
    switch (opcode) {
    case CAD_FEATURE_OP_HOLE:
    case CAD_FEATURE_OP_FUSE:
    case CAD_FEATURE_OP_CUT:
    case CAD_FEATURE_OP_COMMON:
    case CAD_FEATURE_OP_TRANSLATE:
    case CAD_FEATURE_OP_TRANSFORM:
    case CAD_FEATURE_OP_FILLET:
    case CAD_FEATURE_OP_CHAMFER:
    case CAD_FEATURE_OP_LINEAR_PATTERN:
    case CAD_FEATURE_OP_CIRCULAR_PATTERN:
    case CAD_FEATURE_OP_SHELL:
    case CAD_FEATURE_OP_MIRROR:
    case CAD_FEATURE_OP_DRAFT:
    case CAD_FEATURE_OP_RIB:
    case CAD_FEATURE_OP_SPLIT:
    case CAD_FEATURE_OP_DELETE_FACE:
    case CAD_FEATURE_OP_OFFSET_FACE:
        return true;
    default:
        return false;
    }
}

bool op_uses_tool(std::uint32_t opcode) {
    switch (opcode) {
    case CAD_FEATURE_OP_FUSE:
    case CAD_FEATURE_OP_CUT:
    case CAD_FEATURE_OP_COMMON:
        return true;
    default:
        return false;
    }
}

// Ops that make a solid of their own rather than combine or change others.
bool op_makes_solid(std::uint32_t opcode) {
    switch (opcode) {
    case CAD_FEATURE_OP_BOX:
    case CAD_FEATURE_OP_CYLINDER:
    case CAD_FEATURE_OP_SPHERE:
    case CAD_FEATURE_OP_EXTRUDE:
    case CAD_FEATURE_OP_REVOLVE:
    case CAD_FEATURE_OP_MESH_INPUT:
    case CAD_FEATURE_OP_LOFT:
    case CAD_FEATURE_OP_SWEEP:
    case CAD_FEATURE_OP_IMPORT_MESH:
        return true;
    default:
        return false;
    }
}

manifold::Polygons to_manifold_polygons(const std::vector<std::vector<cad_vec2>>& loops) {
    manifold::Polygons polys;
    polys.reserve(loops.size());
    for (const auto& loop : loops) {
        manifold::SimplePolygon poly;
        poly.reserve(loop.size());
        for (const auto& pt : loop) {
            poly.emplace_back(pt.x, pt.y);
        }
        polys.push_back(std::move(poly));
    }
    return polys;
}

manifold::vec3 to_mvec3(const cad_vec3& v) {
    return manifold::vec3(v.x, v.y, v.z);
}

std::string op_prefix(std::uint32_t index, std::uint32_t opcode) {
    return "manifold feature graph op " + std::to_string(index) + " (" +
           cadkit::feature_graph_opcode_label(opcode) + "): ";
}

manifold::Manifold build_manifold_cylinder(
    const cad_vec3& origin,
    const cad_vec3& axis,
    double from_val,
    double to_val,
    double radius,
    int circular_segments) {
    const double length = to_val - from_val;
    manifold::Manifold cyl = manifold::Manifold::Cylinder(
        length, radius, radius, circular_segments, false);

    const manifold::vec3 dz = manifold::la::normalize(manifold::vec3(axis.x, axis.y, axis.z));
    const manifold::vec3 helper = (std::abs(dz.z) < 0.9)
        ? manifold::vec3(0.0, 0.0, 1.0)
        : manifold::vec3(1.0, 0.0, 0.0);
    const manifold::vec3 dx = manifold::la::normalize(helper - dz * manifold::la::dot(helper, dz));
    const manifold::vec3 dy = manifold::la::cross(dz, dx);
    const manifold::vec3 start(
        origin.x + dz.x * from_val,
        origin.y + dz.y * from_val,
        origin.z + dz.z * from_val);

    const manifold::mat3x4 transform(dx, dy, dz, start);
    return cyl.Transform(transform);
}

cadkit::FeatureGraphStatus check_manifold_status(
    const manifold::Manifold& solid,
    const std::string& context) {
    const auto status = solid.Status();
    if (status != manifold::Manifold::Error::NoError) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            context + "manifold failed: " + manifold_error_label(status));
    }
    return cadkit::FeatureGraphStatus::success();
}

cadkit::FeatureGraphStatus build_manifold_extrude_solid(
    std::uint32_t op_index,
    std::uint32_t opcode,
    const cadkit::FeatureGraphFrame& frame,
    const cad_vec3& origin,
    const std::vector<std::vector<cad_vec2>>& loops,
    double height,
    double draft_deg,
    manifold::Manifold& out_solid) {
    if (std::abs(draft_deg) <= 1e-12) {
        const manifold::Polygons polys = to_manifold_polygons(loops);
        const double abs_height = std::abs(height);
        manifold::Manifold solid = manifold::Manifold::Extrude(polys, abs_height);
        const auto st = check_manifold_status(solid, op_prefix(op_index, opcode));
        if (!st.ok()) return st;

        const double z_shift = (height < 0.0) ? height : 0.0;
        const manifold::vec3 shifted_origin(
            origin.x + frame.dz.x * z_shift,
            origin.y + frame.dz.y * z_shift,
            origin.z + frame.dz.z * z_shift);
        const manifold::mat3x4 xform(
            to_mvec3(frame.dx), to_mvec3(frame.dy), to_mvec3(frame.dz), shifted_origin);
        out_solid = solid.Transform(xform);
        return check_manifold_status(out_solid, op_prefix(op_index, opcode));
    }

    constexpr double kPi = 3.14159265358979323846;
    const double signed_offset = -std::abs(height) * std::tan(draft_deg * (kPi / 180.0));
    std::vector<std::vector<cad_vec2>> offset_loops(loops.size());
    for (std::size_t l = 0; l < loops.size(); ++l) {
        if (!cadkit::offset_polygon_loop_2d(loops[l], signed_offset, offset_loops[l])) {
            return cadkit::FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(op_index, opcode) + "draft angle collapses profile loop " + std::to_string(l));
        }
    }

    const bool pos_h = (height > 0.0);
    const double z_bot = pos_h ? 0.0 : height;
    const double z_top = pos_h ? height : 0.0;
    const auto& bot_loops = pos_h ? loops : offset_loops;
    const auto& top_loops = pos_h ? offset_loops : loops;

    std::vector<std::size_t> loop_vert_starts;
    loop_vert_starts.reserve(loops.size());
    std::size_t verts_per_cap = 0u;
    for (const auto& lp : loops) {
        loop_vert_starts.push_back(verts_per_cap);
        verts_per_cap += lp.size();
    }

    manifold::MeshGL64 mesh_gl;
    mesh_gl.numProp = 3;
    mesh_gl.vertProperties.reserve(verts_per_cap * 2u * 3u);
    for (const auto& lp : bot_loops) {
        for (const auto& pt : lp) {
            mesh_gl.vertProperties.push_back(pt.x);
            mesh_gl.vertProperties.push_back(pt.y);
            mesh_gl.vertProperties.push_back(z_bot);
        }
    }
    for (const auto& lp : top_loops) {
        for (const auto& pt : lp) {
            mesh_gl.vertProperties.push_back(pt.x);
            mesh_gl.vertProperties.push_back(pt.y);
            mesh_gl.vertProperties.push_back(z_top);
        }
    }

    auto bot_idx = [](std::size_t local_v) -> std::uint64_t {
        return static_cast<std::uint64_t>(local_v);
    };
    auto top_idx = [verts_per_cap](std::size_t local_v) -> std::uint64_t {
        return static_cast<std::uint64_t>(verts_per_cap + local_v);
    };

    auto build_polys_idx = [&](const std::vector<std::vector<cad_vec2>>& cap_loops) {
        manifold::PolygonsIdx polys_idx;
        polys_idx.reserve(cap_loops.size());
        for (std::size_t l = 0; l < cap_loops.size(); ++l) {
            manifold::SimplePolygonIdx poly;
            poly.reserve(cap_loops[l].size());
            const std::size_t off = loop_vert_starts[l];
            for (std::size_t j = 0; j < cap_loops[l].size(); ++j) {
                poly.push_back({{cap_loops[l][j].x, cap_loops[l][j].y}, static_cast<int>(off + j)});
            }
            polys_idx.push_back(std::move(poly));
        }
        return polys_idx;
    };

    const auto bot_tris = manifold::TriangulateIdx(build_polys_idx(bot_loops));
    const auto top_tris = manifold::TriangulateIdx(build_polys_idx(top_loops));
    if (bot_tris.empty() || top_tris.empty()) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, opcode) + "drafted extrude cap triangulation produced no triangles");
    }

    mesh_gl.triVerts.reserve((bot_tris.size() + top_tris.size() + verts_per_cap * 2u) * 3u);
    for (const auto& tri : bot_tris) {
        mesh_gl.triVerts.push_back(bot_idx(static_cast<std::size_t>(tri[0])));
        mesh_gl.triVerts.push_back(bot_idx(static_cast<std::size_t>(tri[2])));
        mesh_gl.triVerts.push_back(bot_idx(static_cast<std::size_t>(tri[1])));
    }
    for (const auto& tri : top_tris) {
        mesh_gl.triVerts.push_back(top_idx(static_cast<std::size_t>(tri[0])));
        mesh_gl.triVerts.push_back(top_idx(static_cast<std::size_t>(tri[1])));
        mesh_gl.triVerts.push_back(top_idx(static_cast<std::size_t>(tri[2])));
    }

    auto vtx_dist_sq = [&](std::uint64_t ia, std::uint64_t ib) -> double {
        const std::size_t pa = static_cast<std::size_t>(ia) * 3u;
        const std::size_t pb = static_cast<std::size_t>(ib) * 3u;
        const double dx = mesh_gl.vertProperties[pb + 0u] - mesh_gl.vertProperties[pa + 0u];
        const double dy = mesh_gl.vertProperties[pb + 1u] - mesh_gl.vertProperties[pa + 1u];
        const double dz = mesh_gl.vertProperties[pb + 2u] - mesh_gl.vertProperties[pa + 2u];
        return dx * dx + dy * dy + dz * dz;
    };

    for (std::size_t l = 0; l < loops.size(); ++l) {
        const std::size_t n_l = loops[l].size();
        const std::size_t off = loop_vert_starts[l];
        for (std::size_t j = 0; j < n_l; ++j) {
            const std::size_t jn = (j + 1u == n_l) ? 0u : (j + 1u);
            const std::uint64_t a = bot_idx(off + j);
            const std::uint64_t b = bot_idx(off + jn);
            const std::uint64_t c = top_idx(off + jn);
            const std::uint64_t d = top_idx(off + j);
            if (vtx_dist_sq(a, c) <= vtx_dist_sq(b, d)) {
                mesh_gl.triVerts.push_back(a);
                mesh_gl.triVerts.push_back(b);
                mesh_gl.triVerts.push_back(c);
                mesh_gl.triVerts.push_back(a);
                mesh_gl.triVerts.push_back(c);
                mesh_gl.triVerts.push_back(d);
            } else {
                mesh_gl.triVerts.push_back(a);
                mesh_gl.triVerts.push_back(b);
                mesh_gl.triVerts.push_back(d);
                mesh_gl.triVerts.push_back(b);
                mesh_gl.triVerts.push_back(c);
                mesh_gl.triVerts.push_back(d);
            }
        }
    }

    manifold::Manifold solid(mesh_gl);
    const auto st = check_manifold_status(solid, op_prefix(op_index, opcode));
    if (!st.ok()) return st;
    if (solid.IsEmpty() || !(solid.Volume() > 0.0)) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_OPERATION_FAILED,
            op_prefix(op_index, opcode) + "drafted extrude produced an empty or non-positive-volume solid");
    }
    const manifold::mat3x4 xform(
        to_mvec3(frame.dx), to_mvec3(frame.dy), to_mvec3(frame.dz), to_mvec3(origin));
    out_solid = solid.Transform(xform);
    return check_manifold_status(out_solid, op_prefix(op_index, opcode));
}

// The angle between neighbouring facets of the curved faces that `op` makes, or 0 when it makes none.
double op_facet_deg(const cad_feature_op& op, int segments) {
    switch (op.opcode) {
    case CAD_FEATURE_OP_CYLINDER:
    case CAD_FEATURE_OP_SPHERE:
    case CAD_FEATURE_OP_HOLE:
        return 360.0 / segments;
    case CAD_FEATURE_OP_REVOLVE:
        return 360.0 / (op.p1 >= 3.0 ? op.p1 : static_cast<double>(segments));
    default:
        return 0.0;
    }
}

// Whether faces in the mesh can carry the tag of an op. Booleans, moves and patterns make no faces of
// their own that the mesh could tell apart.
bool op_marks_faces(std::uint32_t opcode) {
    switch (opcode) {
    case CAD_FEATURE_OP_HOLE:
    case CAD_FEATURE_OP_RIB:
    case CAD_FEATURE_OP_FILLET:
    case CAD_FEATURE_OP_CHAMFER:
    case CAD_FEATURE_OP_SHELL:
        return true;
    default:
        return op_makes_solid(opcode);
    }
}

// Run a fillet, chamfer, shell or draft op on `solid`. False when any part of it is outside what the
// mesh backend does; `solid` then holds the edges that could be finished, or is unchanged.
bool apply_brep_op(
    const cadkit::FeatureGraphRequest& request,
    const cad_feature_op& op,
    cadkit::manifold_brep::OpContext& context,
    manifold::Manifold& solid) {
    namespace brep = cadkit::manifold_brep;
    if (op.opcode == CAD_FEATURE_OP_DELETE_FACE || op.opcode == CAD_FEATURE_OP_OFFSET_FACE ||
        (op.opcode == CAD_FEATURE_OP_FILLET &&
         (op.flags & (CAD_FEATURE_FILLET_FLAG_VARIABLE | CAD_FEATURE_FILLET_FLAG_FULL_ROUND)) != 0u)) {
        return false;
    }
    const bool edge_op = op.opcode == CAD_FEATURE_OP_FILLET || op.opcode == CAD_FEATURE_OP_CHAMFER;
    const std::uint32_t tag_flag = edge_op
        ? CAD_FEATURE_EDGE_SELECT_FEATURE_TAG
        : CAD_FEATURE_FACE_SELECT_FEATURE_TAG;
    brep::TagFilter tag;
    if ((op.flags & tag_flag) != 0u) {
        if (!op_marks_faces(request.ops[op.tool].opcode)) return false;
        tag = {true, op.tool};
    }
    const auto is_zero = [](const cad_vec3& v) { return v.x * v.x + v.y * v.y + v.z * v.z <= 1e-24; };
    const cad_vec3 up = is_zero(op.a) ? cad_vec3{0.0, 0.0, 1.0} : op.a;

    if (edge_op) {
        brep::EdgeSelector selector;
        selector.top = (op.flags & CAD_FEATURE_EDGE_SELECT_TOP) != 0u;
        selector.bottom = (op.flags & CAD_FEATURE_EDGE_SELECT_BOTTOM) != 0u;
        selector.vertical = (op.flags & CAD_FEATURE_EDGE_SELECT_VERTICAL) != 0u;
        selector.axis = manifold::la::normalize(to_mvec3(up));
        const auto finish = op.opcode == CAD_FEATURE_OP_FILLET ? brep::EdgeFinish::Fillet : brep::EdgeFinish::Chamfer;
        return brep::finish_selected_edges(context, solid, finish, op.p0, selector, tag).unsupported == 0;
    }
    if (op.opcode == CAD_FEATURE_OP_DRAFT) {
        return brep::draft(
            context, solid, to_mvec3(op.a), manifold::la::normalize(to_mvec3(op.b)), op.p0, tag);
    }

    const auto frame = cadkit::build_feature_graph_frame(up, is_zero(op.b) ? nullptr : &op.b);
    const std::pair<std::uint32_t, manifold::vec3> directions[] = {
        {CAD_FEATURE_FACE_SELECT_TOP, to_mvec3(frame.dz)},
        {CAD_FEATURE_FACE_SELECT_BOTTOM, -to_mvec3(frame.dz)},
        {CAD_FEATURE_FACE_SELECT_FRONT, -to_mvec3(frame.dy)},
        {CAD_FEATURE_FACE_SELECT_BACK, to_mvec3(frame.dy)},
        {CAD_FEATURE_FACE_SELECT_LEFT, -to_mvec3(frame.dx)},
        {CAD_FEATURE_FACE_SELECT_RIGHT, to_mvec3(frame.dx)},
    };
    brep::FaceDirections accepted;
    for (const auto& [flag, direction] : directions) {
        if ((op.flags & flag) != 0u) accepted.accepted.push_back(direction);
    }
    const bool outward = (op.flags & CAD_FEATURE_OP_FLAG_SHELL_OUTWARD) != 0u;
    const bool any_open = (op.flags & cadkit::kFeatureShellFaceSelectMask) != 0u;
    return brep::shell(context, solid, op.p0, outward, any_open, accepted, tag);
}

// Facets per circle for a request: the explicit count, else what its LOD flag asks for.
cadkit::FeatureGraphStatus resolve_circular_segments(
    std::uint32_t requested,
    std::uint32_t flags,
    std::uint32_t& out_segments) {
    using Executor = cadkit::ManifoldFeatureGraphExecutor;
    const std::uint32_t lod = flags & (CAD_FEATURE_GRAPH_FLAG_LOD_PREVIEW | CAD_FEATURE_GRAPH_FLAG_LOD_QUALITY);
    if (lod == (CAD_FEATURE_GRAPH_FLAG_LOD_PREVIEW | CAD_FEATURE_GRAPH_FLAG_LOD_QUALITY)) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT, "LOD_PREVIEW and LOD_QUALITY are mutually exclusive");
    }
    if (requested != 0u &&
        (requested < Executor::kMinCircularSegments || requested > Executor::kMaxCircularSegments)) {
        return cadkit::FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT, "circular_segments must be 0 (default) or in [3, 4096]");
    }
    out_segments = requested != 0u ? requested
        : lod == CAD_FEATURE_GRAPH_FLAG_LOD_PREVIEW ? Executor::kPreviewCircularSegments
        : lod == CAD_FEATURE_GRAPH_FLAG_LOD_QUALITY ? Executor::kQualityCircularSegments
        : Executor::kDefaultCircularSegments;
    return cadkit::FeatureGraphStatus::success();
}

// Group the triangles of `out` by CAD face and record each face's range and the sharp edges between
// faces. With `op_ids`, a range names the op that made the face instead of numbering it.
void add_faces_and_edges(
    const manifold::MeshGL64& gl,
    const cadkit::manifold_brep::SourceOps& sources,
    bool op_ids,
    cadkit::FeatureGraphMeshOutput& out) {
    namespace brep = cadkit::manifold_brep;
    brep::SolidTopology topo;
    if (!brep::SolidTopology::build(gl, sources, topo)) return;

    std::vector<std::uint32_t> count(static_cast<std::size_t>(topo.face_count), 0u);
    std::vector<int> op_of(static_cast<std::size_t>(topo.face_count), brep::kNone);
    for (int t = 0; t < topo.triangle_count(); ++t) {
        const int face = brep::at(topo.tri_face, t);
        brep::at(count, face) += 3u;
        brep::at(op_of, face) = brep::at(topo.tri_op, t);
    }
    std::vector<std::uint32_t> next(count.size(), 0u);
    std::uint32_t first = 0u;
    out.face_ranges.reserve(count.size());
    for (std::size_t face = 0; face < count.size(); ++face) {
        const std::uint32_t id = op_ids && op_of[face] >= 0
            ? static_cast<std::uint32_t>(op_of[face])
            : static_cast<std::uint32_t>(face);
        out.face_ranges.push_back({id, first, count[face]});
        next[face] = first;
        first += count[face];
    }
    std::vector<std::uint32_t> grouped(out.indices.size());
    for (int t = 0; t < topo.triangle_count(); ++t) {
        std::uint32_t& slot = brep::at(next, brep::at(topo.tri_face, t));
        for (int k = 0; k < 3; ++k) grouped[slot++] = brep::at(out.indices, 3 * t + k);
    }
    out.indices = std::move(grouped);

    const auto chain = brep::edge_chains(topo, topo.tri_face);
    for (int h = 0; h < topo.half_count(); ++h) {
        if (brep::at(chain, h) == brep::kNone || h > brep::at(topo.twin, h)) continue;
        for (const manifold::vec3& p : {topo.from(h), topo.to(h)}) out.edge_segment_endpoints.push_back({p.x, p.y, p.z});
        out.edge_segment_ids.push_back(static_cast<std::uint32_t>(brep::at(chain, h)));
    }
}

// What one op made. Every solid here follows from this op and the ops before it alone, never from later
// ops or from which output was asked for, and is evaluated by the same booleans in the same order each
// time. That is what lets a cached run reuse it and still give the mesh of an uncached one bit for bit.
struct OpResult {
    manifold::Manifold solid;
    bool evaluated = false; // whether `solid` is set; only cuts put it off
    int cut_target = cadkit::manifold_brep::kNone; // Hole and Cut: the op they cut
    manifold::Manifold cut_tool;
    manifold::Manifold merged_cut; // see OpResults::merged_cut
    bool has_merged_cut = false;
    bool skipped = false; // a B-Rep op that could not be done in full
};

// Manifold defers booleans and transforms, and how it groups deferred ones depends on who else holds the
// operands. Evaluating each result on the spot keeps that from leaking into the mesh.
manifold::Manifold evaluate(manifold::Manifold solid) {
    static_cast<void>(solid.Status());
    return solid;
}

class OpResults {
public:
    std::vector<OpResult> ops;

    // The solid as op `i` left it. The last cut of a run of cuts is a boolean of its own, so that changing
    // only that cut leaves the rest of the run as it was.
    const manifold::Manifold& solid(std::size_t i) {
        OpResult& op = ops[i];
        if (!op.evaluated) {
            op.solid = evaluate(merged_cut(static_cast<std::size_t>(op.cut_target)) - op.cut_tool);
            op.evaluated = true;
        }
        return op.solid;
    }

private:
    // The same solid with its whole run of cuts made in one boolean, which is much faster than one each.
    const manifold::Manifold& merged_cut(std::size_t i) {
        OpResult& op = ops[i];
        if (!is_cut(i) || !is_cut(static_cast<std::size_t>(op.cut_target))) return solid(i);
        if (!op.has_merged_cut) {
            std::vector<manifold::Manifold> tools;
            std::size_t base = i;
            for (; is_cut(base); base = static_cast<std::size_t>(ops[base].cut_target)) {
                tools.push_back(ops[base].cut_tool);
            }
            std::reverse(tools.begin(), tools.end());
            const auto tool = evaluate(manifold::Manifold::BatchBoolean(tools, manifold::OpType::Add));
            op.merged_cut = evaluate(solid(base) - tool);
            op.has_merged_cut = true;
        }
        return op.merged_cut;
    }

    bool is_cut(std::size_t i) const { return ops[i].cut_target != cadkit::manifold_brep::kNone; }
};

// Call `visit(data, byte_count)` for each piece of the side tables that `op` reads. The request must be valid.
template <typename Visit>
void visit_op_inputs(
    const cadkit::FeatureGraphRequest& request,
    const cad_feature_op& op,
    const std::vector<std::uint64_t>& loop_offsets,
    Visit&& visit) {
    const auto visit_range = [&](const auto* table, std::size_t first, std::size_t count) {
        if (count > 0u) visit(static_cast<const void*>(table + first), count * sizeof(*table));
    };
    switch (op.opcode) {
    case CAD_FEATURE_OP_EXTRUDE:
    case CAD_FEATURE_OP_REVOLVE:
    case CAD_FEATURE_OP_LOFT:
    case CAD_FEATURE_OP_SWEEP:
    case CAD_FEATURE_OP_RIB: {
        const std::size_t first = op.profile_loop_offset;
        const std::size_t count = op.profile_loop_count;
        if (count > 0u) {
            std::size_t vertices = 0u;
            for (std::size_t k = 0; k < count; ++k) vertices += request.profile_loop_counts[first + k];
            visit_range(request.profile_loop_counts, first, count);
            visit_range(request.profile_xy, static_cast<std::size_t>(loop_offsets[first]) * 2u, vertices * 2u);
            if (op.opcode == CAD_FEATURE_OP_LOFT) visit_range(request.profile_loop_z, first, count);
        }
        if (op.opcode == CAD_FEATURE_OP_SWEEP) {
            visit_range(
                request.path_xyz, static_cast<std::size_t>(op.p0) * 3u, static_cast<std::size_t>(op.p1) * 3u);
        }
        break;
    }
    case CAD_FEATURE_OP_MESH_INPUT:
        visit_range(request.input_mesh_xyz, 0u, request.input_mesh_xyz_count);
        visit_range(request.input_mesh_indices, 0u, request.input_mesh_index_count);
        break;
    case CAD_FEATURE_OP_IMPORT_MESH:
        visit_range(
            request.input_mesh_xyz, static_cast<std::size_t>(op.p0),
            static_cast<std::size_t>(op.profile_loop_offset) * 3u);
        visit_range(request.input_mesh_indices, static_cast<std::size_t>(op.p2), op.profile_loop_count);
        break;
    default:
        break;
    }
}

// An op and the bytes of everything it reads besides other ops.
struct OpInputs {
    cad_feature_op op = {};
    std::shared_ptr<const std::vector<unsigned char>> data; // null when it reads nothing else

    static OpInputs of(
        const cadkit::FeatureGraphRequest& request,
        const cad_feature_op& op,
        const std::vector<std::uint64_t>& loop_offsets) {
        std::vector<unsigned char> data;
        visit_op_inputs(request, op, loop_offsets, [&](const void* bytes, std::size_t size) {
            const auto* first = static_cast<const unsigned char*>(bytes);
            data.insert(data.end(), first, first + size);
        });
        OpInputs inputs;
        inputs.op = op;
        if (!data.empty()) inputs.data = std::make_shared<const std::vector<unsigned char>>(std::move(data));
        return inputs;
    }

    bool matches(
        const cadkit::FeatureGraphRequest& request,
        const cad_feature_op& other,
        const std::vector<std::uint64_t>& loop_offsets) const {
        static_assert(sizeof(cad_feature_op) == 128, "an op without padding can be compared as bytes");
        if (std::memcmp(&op, &other, sizeof(op)) != 0) return false;
        const std::size_t total = data ? data->size() : 0u;
        std::size_t seen = 0u;
        bool same = true;
        visit_op_inputs(request, other, loop_offsets, [&](const void* bytes, std::size_t size) {
            same = same && size <= total - seen && std::memcmp(data->data() + seen, bytes, size) == 0;
            if (same) seen += size;
        });
        return same && seen == total;
    }
};

} // namespace

namespace cadkit {

struct ManifoldFeatureGraphCache::Run {
    std::uint32_t circular_segments = 0u;
    std::uint32_t flags = 0u;
    std::vector<OpInputs> inputs;
    OpResults results;
    manifold_brep::SourceOps sources;
};

ManifoldFeatureGraphCache::ManifoldFeatureGraphCache() = default;
ManifoldFeatureGraphCache::~ManifoldFeatureGraphCache() = default;

void ManifoldFeatureGraphCache::clear() { last_run_.reset(); }

FeatureGraphStatus ManifoldFeatureGraphExecutor::execute_mesh(
    const FeatureGraphRequest& request,
    std::uint32_t circular_segments,
    FeatureGraphMeshOutput& out) const {
    cad_manifold_cache_stats stats = {};
    return run(request, circular_segments, nullptr, out, stats);
}

FeatureGraphStatus ManifoldFeatureGraphExecutor::execute_mesh_cached(
    const FeatureGraphRequest& request,
    std::uint32_t circular_segments,
    ManifoldFeatureGraphCache& cache,
    FeatureGraphMeshOutput& out,
    cad_manifold_cache_stats& out_stats) const {
    return run(request, circular_segments, &cache, out, out_stats);
}

FeatureGraphStatus ManifoldFeatureGraphExecutor::run(
    const FeatureGraphRequest& request,
    std::uint32_t circular_segments,
    ManifoldFeatureGraphCache* cache,
    FeatureGraphMeshOutput& out,
    cad_manifold_cache_stats& out_stats) {
    out_stats = {};
    const auto validation = validate_feature_graph_request(request);
    if (!validation.ok()) {
        return validation;
    }

    std::uint32_t resolved_segments = 0u;
    const auto lod_status = resolve_circular_segments(circular_segments, request.flags, resolved_segments);
    if (!lod_status.ok()) {
        return lod_status;
    }
    const int segs = static_cast<int>(resolved_segments);
    const bool strict_brep_ops = (request.flags & CAD_FEATURE_GRAPH_FLAG_STRICT_BREP_OPS) != 0u;

#if defined(__cpp_exceptions)
    try {
#endif
        std::vector<bool> consumed(request.op_count, false);
        for (std::uint32_t i = 0; i < request.op_count; ++i) {
            const auto& op = request.ops[i];
            if (op_uses_target(op.opcode) && op.target >= 0) consumed[static_cast<std::size_t>(op.target)] = true;
            if (op_uses_tool(op.opcode) && op.tool >= 0) consumed[static_cast<std::size_t>(op.tool)] = true;
        }
        const std::vector<std::uint64_t> loop_offsets = compute_profile_loop_offsets(request);

        // Start from the results of the leading ops that are the same as in the cached run. The copies share
        // their meshes with the cache, which keeps its own until this run has succeeded.
        std::uint32_t reused = 0u;
        OpResults results;
        manifold_brep::SourceOps sources;
        const ManifoldFeatureGraphCache::Run* last = cache != nullptr ? cache->last_run_.get() : nullptr;
        if (last != nullptr && last->circular_segments == resolved_segments && last->flags == request.flags) {
            while (reused < request.op_count && reused < last->inputs.size() &&
                   last->inputs[reused].matches(request, request.ops[reused], loop_offsets)) {
                ++reused;
            }
            results.ops.assign(last->results.ops.begin(), last->results.ops.begin() + reused);
            for (const auto& source : last->sources.by_original) {
                if (source.second.op < static_cast<int>(reused)) sources.by_original.insert(source);
            }
        }
        results.ops.resize(request.op_count);

        for (std::uint32_t i = reused; i < request.op_count; ++i) {
            const auto& op = request.ops[i];
            OpResult produced;

            switch (op.opcode) {
            case CAD_FEATURE_OP_BOX: {
                produced.solid = manifold::Manifold::Cube(
                    manifold::vec3(op.b.x, op.b.y, op.b.z), false);
                if (op.a.x != 0.0 || op.a.y != 0.0 || op.a.z != 0.0) {
                    produced.solid = produced.solid.Translate(manifold::vec3(op.a.x, op.a.y, op.a.z));
                }
                break;
            }

            case CAD_FEATURE_OP_CYLINDER: {
                produced.solid = build_manifold_cylinder(op.a, op.b, op.p0, op.p1, op.p2, segs);
                break;
            }

            case CAD_FEATURE_OP_SPHERE: {
                produced.solid = manifold::Manifold::Sphere(op.p0, segs);
                if (op.a.x != 0.0 || op.a.y != 0.0 || op.a.z != 0.0) {
                    produced.solid = produced.solid.Translate(manifold::vec3(op.a.x, op.a.y, op.a.z));
                }
                break;
            }

            case CAD_FEATURE_OP_HOLE: {
                manifold::Manifold tool;
                if ((op.flags & (CAD_FEATURE_HOLE_FLAG_COUNTERBORE | CAD_FEATURE_HOLE_FLAG_COUNTERSINK)) != 0u) {
                    const auto meridian = build_hole_meridian_profile(op);
                    const manifold::Polygons polys = to_manifold_polygons({meridian});
                    manifold::Manifold solid = manifold::Manifold::Revolve(polys, segs, 360.0);
                    const auto st = check_manifold_status(solid, op_prefix(i, op.opcode));
                    if (!st.ok()) return st;
                    const auto frame = build_feature_graph_frame(op.b, nullptr);
                    const manifold::mat3x4 xform(
                        to_mvec3(frame.dx), to_mvec3(frame.dy), to_mvec3(frame.dz), to_mvec3(op.a));
                    tool = solid.Transform(xform);
                } else {
                    tool = build_manifold_cylinder(op.a, op.b, op.p0, op.p1, op.p2, segs);
                }
                tool = sources.tag(tool, static_cast<int>(i), op_facet_deg(op, segs));
                produced.cut_target = op.target;
                produced.cut_tool = std::move(tool);
                break;
            }

            case CAD_FEATURE_OP_FUSE: {
                const auto first_idx = static_cast<std::size_t>(op.target);
                const auto second_idx = static_cast<std::size_t>(op.tool);
                produced.solid = results.solid(first_idx) + results.solid(second_idx);
                break;
            }

            case CAD_FEATURE_OP_CUT: {
                produced.cut_target = op.target;
                produced.cut_tool = results.solid(static_cast<std::size_t>(op.tool));
                break;
            }

            case CAD_FEATURE_OP_COMMON: {
                const auto first_idx = static_cast<std::size_t>(op.target);
                const auto second_idx = static_cast<std::size_t>(op.tool);
                produced.solid = results.solid(first_idx) ^ results.solid(second_idx);
                break;
            }

            case CAD_FEATURE_OP_TRANSLATE: {
                const auto target_idx = static_cast<std::size_t>(op.target);
                produced.solid = results.solid(target_idx).Translate(manifold::vec3(op.a.x, op.a.y, op.a.z));
                break;
            }

            case CAD_FEATURE_OP_TRANSFORM: {
                const auto target_idx = static_cast<std::size_t>(op.target);
                const manifold::vec3 raw_dx = manifold::la::normalize(
                    manifold::vec3(op.b.x, op.b.y, op.b.z));
                const manifold::vec3 dz = manifold::la::normalize(
                    manifold::vec3(op.c.x, op.c.y, op.c.z));
                const manifold::vec3 dy = manifold::la::normalize(manifold::la::cross(dz, raw_dx));
                const manifold::vec3 dx = manifold::la::normalize(manifold::la::cross(dy, dz));
                const manifold::vec3 origin(op.a.x, op.a.y, op.a.z);
                const manifold::mat3x4 transform(dx, dy, dz, origin);
                produced.solid = results.solid(target_idx).Transform(transform);
                break;
            }

            case CAD_FEATURE_OP_FILLET:
            case CAD_FEATURE_OP_CHAMFER:
            case CAD_FEATURE_OP_SHELL:
            case CAD_FEATURE_OP_DRAFT:
            case CAD_FEATURE_OP_DELETE_FACE:
            case CAD_FEATURE_OP_OFFSET_FACE: {
                const auto target_idx = static_cast<std::size_t>(op.target);
                produced.solid = results.solid(target_idx);
                const auto st = check_manifold_status(produced.solid, op_prefix(i, op.opcode));
                if (!st.ok()) return st;
                manifold_brep::OpContext context{sources, static_cast<int>(i), segs};
                if (!apply_brep_op(request, op, context, produced.solid)) {
                    if (strict_brep_ops) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_UNSUPPORTED,
                            op_prefix(i, op.opcode) +
                                "B-Rep op is not supported on this geometry in strict Manifold mode");
                    }
                    produced.skipped = true;
                }
                break;
            }

            case CAD_FEATURE_OP_MIRROR: {
                const auto target_idx = static_cast<std::size_t>(op.target);
                const manifold::Manifold& orig = results.solid(target_idx);
                const double n_len = std::sqrt(op.b.x * op.b.x + op.b.y * op.b.y + op.b.z * op.b.z);
                const manifold::vec3 unit_n(op.b.x / n_len, op.b.y / n_len, op.b.z / n_len);
                const manifold::vec3 origin(op.a.x, op.a.y, op.a.z);
                manifold::Manifold mirrored = orig.Translate(-origin).Mirror(unit_n).Translate(origin);
                if ((op.flags & CAD_FEATURE_OP_FLAG_MIRROR_KEEP_ORIGINAL) != 0u) {
                    produced.solid = orig + mirrored;
                } else {
                    produced.solid = std::move(mirrored);
                }
                const auto st = check_manifold_status(produced.solid, op_prefix(i, op.opcode));
                if (!st.ok()) return st;
                break;
            }

            case CAD_FEATURE_OP_EXTRUDE: {
                const auto loops = extract_oriented_profile_loops(request, op, loop_offsets);
                const auto frame = build_feature_graph_frame(op.c, &op.b);
                const auto st = build_manifold_extrude_solid(
                    i, op.opcode, frame, op.a, loops, op.p0, op.p1, produced.solid);
                if (!st.ok()) return st;
                break;
            }

            case CAD_FEATURE_OP_REVOLVE: {
                const auto loops = extract_oriented_profile_loops(request, op, loop_offsets);
                const manifold::Polygons polys = to_manifold_polygons(loops);
                const int rev_segs = (op.p1 >= 3.0) ? static_cast<int>(std::llround(op.p1)) : segs;
                const double angle_deg = (std::abs(op.p0 - 360.0) <= 1e-9 || op.p0 >= 360.0) ? 360.0 : op.p0;
                manifold::Manifold solid = manifold::Manifold::Revolve(polys, rev_segs, angle_deg);
                const auto st = check_manifold_status(solid, op_prefix(i, op.opcode));
                if (!st.ok()) return st;

                const double c_len_sq = op.c.x * op.c.x + op.c.y * op.c.y + op.c.z * op.c.z;
                const cad_vec3* opt_x = (c_len_sq > 1e-24) ? &op.c : nullptr;
                const auto frame = build_feature_graph_frame(op.b, opt_x);
                const manifold::mat3x4 xform(
                    to_mvec3(frame.dx), to_mvec3(frame.dy), to_mvec3(frame.dz), to_mvec3(op.a));
                produced.solid = solid.Transform(xform);
                break;
            }

            case CAD_FEATURE_OP_LINEAR_PATTERN: {
                const auto target_idx = static_cast<std::size_t>(op.target);
                const manifold::Manifold& src = results.solid(target_idx);
                const auto count1 = static_cast<std::uint32_t>(op.p0);
                const auto count2 = (op.p1 == 0.0) ? 1u : static_cast<std::uint32_t>(op.p1);
                const std::uint32_t total = count1 * count2;
                std::vector<manifold::Manifold> copies;
                copies.reserve(total);
                for (std::uint32_t j = 0; j < count2; ++j) {
                    for (std::uint32_t k = 0; k < count1; ++k) {
                        const double dx = op.c.x + op.a.x * static_cast<double>(k) + op.b.x * static_cast<double>(j);
                        const double dy = op.c.y + op.a.y * static_cast<double>(k) + op.b.y * static_cast<double>(j);
                        const double dz = op.c.z + op.a.z * static_cast<double>(k) + op.b.z * static_cast<double>(j);
                        if (dx != 0.0 || dy != 0.0 || dz != 0.0) {
                            copies.push_back(src.Translate(manifold::vec3(dx, dy, dz)));
                        } else {
                            copies.push_back(src);
                        }
                    }
                }
                produced.solid = (copies.size() == 1u)
                    ? std::move(copies[0])
                    : manifold::Manifold::BatchBoolean(copies, manifold::OpType::Add);
                const auto st = check_manifold_status(produced.solid, op_prefix(i, op.opcode));
                if (!st.ok()) return st;
                break;
            }

            case CAD_FEATURE_OP_CIRCULAR_PATTERN: {
                constexpr double kPi = 3.14159265358979323846;
                const auto target_idx = static_cast<std::size_t>(op.target);
                const manifold::Manifold& src = results.solid(target_idx);
                const auto count = static_cast<std::uint32_t>(op.p0);
                const double axis_len = std::sqrt(op.b.x * op.b.x + op.b.y * op.b.y + op.b.z * op.b.z);
                const cad_vec3 unit_axis{op.b.x / axis_len, op.b.y / axis_len, op.b.z / axis_len};
                const cad_vec3 unit_radial = (op.p3 > 0.0)
                    ? resolve_circular_pattern_radial(unit_axis, op.c)
                    : cad_vec3{1.0, 0.0, 0.0};
                const double step_deg = compute_circular_pattern_step_deg(count, op.p1);
                const bool orient = (op.flags & CAD_FEATURE_OP_FLAG_CIRCULAR_NO_ORIENT) == 0u;
                std::vector<manifold::Manifold> copies;
                copies.reserve(count);
                for (std::uint32_t k = 0; k < count; ++k) {
                    const double angle_rad = (op.p2 + step_deg * static_cast<double>(k)) * (kPi / 180.0);
                    const auto xf = compute_circular_pattern_instance_transform(
                        op.a, unit_axis, unit_radial, angle_rad, op.p3, orient);
                    if (!orient) {
                        if (xf.t.x != 0.0 || xf.t.y != 0.0 || xf.t.z != 0.0) {
                            copies.push_back(src.Translate(to_mvec3(xf.t)));
                        } else {
                            copies.push_back(src);
                        }
                    } else {
                        const manifold::mat3x4 xform(
                            to_mvec3(xf.rx), to_mvec3(xf.ry), to_mvec3(xf.rz), to_mvec3(xf.t));
                        copies.push_back(src.Transform(xform));
                    }
                }
                produced.solid = (copies.size() == 1u)
                    ? std::move(copies[0])
                    : manifold::Manifold::BatchBoolean(copies, manifold::OpType::Add);
                const auto st = check_manifold_status(produced.solid, op_prefix(i, op.opcode));
                if (!st.ok()) return st;
                break;
            }

            case CAD_FEATURE_OP_MESH_INPUT: {
                manifold::MeshGL64 mesh_gl;
                mesh_gl.numProp = 3;
                mesh_gl.vertProperties.assign(
                    request.input_mesh_xyz,
                    request.input_mesh_xyz + request.input_mesh_xyz_count);
                mesh_gl.triVerts.reserve(request.input_mesh_index_count);
                for (std::uint32_t k = 0; k < request.input_mesh_index_count; ++k) {
                    mesh_gl.triVerts.push_back(static_cast<std::uint64_t>(request.input_mesh_indices[k]));
                }
                mesh_gl.Merge();
                produced.solid = manifold::Manifold(mesh_gl);
                const auto st = check_manifold_status(produced.solid, op_prefix(i, op.opcode));
                if (!st.ok()) return st;
                break;
            }

            case CAD_FEATURE_OP_LOFT: {
                // A preview of a loft along a spine is the straight loft through its sections.
                if ((op.flags & CAD_FEATURE_OP_FLAG_LOFT_SPINE) != 0u) {
                    if (strict_brep_ops) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_UNSUPPORTED,
                            op_prefix(i, op.opcode) + "a loft along a spine is not supported in strict Manifold mode");
                    }
                    produced.skipped = true;
                }
                std::vector<double> stations = resolve_loft_stations(request, op);
                std::vector<std::vector<cad_vec2>> raw_sections =
                    extract_loft_section_loops(request, op, loop_offsets);
                if (stations.size() >= 2u && stations.back() < stations.front()) {
                    std::reverse(stations.begin(), stations.end());
                    std::reverse(raw_sections.begin(), raw_sections.end());
                }
                const auto sections = align_and_resample_loft_sections(raw_sections);
                const std::size_t n_sec = sections.size();
                const std::size_t m = sections[0].size();
                if (n_sec < 2u || m < 3u) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_OPERATION_FAILED,
                        op_prefix(i, op.opcode) + "loft section alignment produced degenerate sections");
                }

                manifold::MeshGL64 mesh_gl;
                mesh_gl.numProp = 3;
                mesh_gl.vertProperties.reserve(n_sec * m * 3u);
                for (std::size_t k = 0; k < n_sec; ++k) {
                    const double z = stations[k];
                    for (std::size_t j = 0; j < m; ++j) {
                        mesh_gl.vertProperties.push_back(sections[k][j].x);
                        mesh_gl.vertProperties.push_back(sections[k][j].y);
                        mesh_gl.vertProperties.push_back(z);
                    }
                }

                auto vtx_idx = [m](std::size_t sec, std::size_t j) -> std::uint64_t {
                    return static_cast<std::uint64_t>(sec * m + j);
                };

                auto to_simple_poly = [](const std::vector<cad_vec2>& loop) {
                    manifold::SimplePolygon poly;
                    poly.reserve(loop.size());
                    for (const auto& pt : loop) {
                        poly.emplace_back(pt.x, pt.y);
                    }
                    return poly;
                };

                // Bottom cap at z_0 (outward normal -Z -> reverse CCW triangles).
                const auto bottom_tris = manifold::Triangulate(manifold::Polygons{to_simple_poly(sections.front())});
                // Top cap at z_{N-1} (outward normal +Z -> keep CCW triangles).
                const auto top_tris = manifold::Triangulate(manifold::Polygons{to_simple_poly(sections.back())});
                if (bottom_tris.empty() || top_tris.empty()) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_OPERATION_FAILED,
                        op_prefix(i, op.opcode) + "loft cap triangulation produced no triangles");
                }

                mesh_gl.triVerts.reserve((bottom_tris.size() + top_tris.size() + (n_sec - 1u) * m * 2u) * 3u);
                for (const auto& tri : bottom_tris) {
                    mesh_gl.triVerts.push_back(vtx_idx(0u, static_cast<std::size_t>(tri[0])));
                    mesh_gl.triVerts.push_back(vtx_idx(0u, static_cast<std::size_t>(tri[2])));
                    mesh_gl.triVerts.push_back(vtx_idx(0u, static_cast<std::size_t>(tri[1])));
                }
                for (const auto& tri : top_tris) {
                    mesh_gl.triVerts.push_back(vtx_idx(n_sec - 1u, static_cast<std::size_t>(tri[0])));
                    mesh_gl.triVerts.push_back(vtx_idx(n_sec - 1u, static_cast<std::size_t>(tri[1])));
                    mesh_gl.triVerts.push_back(vtx_idx(n_sec - 1u, static_cast<std::size_t>(tri[2])));
                }

                // Side wall quads between consecutive sections (k, k + 1).
                auto dist_sq_3d = [&](std::size_t s0, std::size_t j0, std::size_t s1, std::size_t j1) -> double {
                    const double dx = sections[s1][j1].x - sections[s0][j0].x;
                    const double dy = sections[s1][j1].y - sections[s0][j0].y;
                    const double dz = stations[s1] - stations[s0];
                    return dx * dx + dy * dy + dz * dz;
                };

                for (std::size_t k = 0; k + 1u < n_sec; ++k) {
                    for (std::size_t j = 0; j < m; ++j) {
                        const std::size_t jn = (j + 1u == m) ? 0u : (j + 1u);
                        const std::uint64_t a = vtx_idx(k, j);
                        const std::uint64_t b = vtx_idx(k, jn);
                        const std::uint64_t c = vtx_idx(k + 1u, jn);
                        const std::uint64_t d = vtx_idx(k + 1u, j);
                        if (dist_sq_3d(k, j, k + 1u, jn) <= dist_sq_3d(k, jn, k + 1u, j)) {
                            mesh_gl.triVerts.push_back(a);
                            mesh_gl.triVerts.push_back(b);
                            mesh_gl.triVerts.push_back(c);
                            mesh_gl.triVerts.push_back(a);
                            mesh_gl.triVerts.push_back(c);
                            mesh_gl.triVerts.push_back(d);
                        } else {
                            mesh_gl.triVerts.push_back(a);
                            mesh_gl.triVerts.push_back(b);
                            mesh_gl.triVerts.push_back(d);
                            mesh_gl.triVerts.push_back(b);
                            mesh_gl.triVerts.push_back(c);
                            mesh_gl.triVerts.push_back(d);
                        }
                    }
                }

                manifold::Manifold solid(mesh_gl);
                const auto st = check_manifold_status(solid, op_prefix(i, op.opcode));
                if (!st.ok()) return st;
                if (solid.IsEmpty() || !(solid.Volume() > 0.0)) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_OPERATION_FAILED,
                        op_prefix(i, op.opcode) + "loft produced an empty or non-positive-volume solid");
                }

                const auto frame = build_feature_graph_frame(op.c, &op.b);
                const manifold::mat3x4 xform(
                    to_mvec3(frame.dx), to_mvec3(frame.dy), to_mvec3(frame.dz), to_mvec3(op.a));
                produced.solid = solid.Transform(xform);
                break;
            }

            case CAD_FEATURE_OP_SWEEP: {
                const bool closed = (op.flags & CAD_FEATURE_OP_FLAG_SWEEP_CLOSED) != 0u;
                const auto loops = extract_oriented_profile_loops(request, op, loop_offsets);
                const auto pts = extract_sweep_path_points(request, op);
                const auto frames = compute_sweep_frames_for_op(pts, op);
                const std::size_t n_stations = frames.size();
                if (n_stations < 2u || loops.empty()) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_OPERATION_FAILED,
                        op_prefix(i, op.opcode) + "sweep produced degenerate stations or empty profile");
                }

                std::vector<std::size_t> loop_vert_starts;
                loop_vert_starts.reserve(loops.size());
                std::size_t verts_per_station = 0u;
                for (const auto& lp : loops) {
                    loop_vert_starts.push_back(verts_per_station);
                    verts_per_station += lp.size();
                }

                manifold::MeshGL64 mesh_gl;
                mesh_gl.numProp = 3;
                mesh_gl.vertProperties.reserve(n_stations * verts_per_station * 3u);
                for (std::size_t k = 0; k < n_stations; ++k) {
                    const auto& fr = frames[k];
                    for (const auto& lp : loops) {
                        for (const auto& uv : lp) {
                            mesh_gl.vertProperties.push_back(
                                fr.origin.x + uv.x * fr.x_axis.x + uv.y * fr.y_axis.x);
                            mesh_gl.vertProperties.push_back(
                                fr.origin.y + uv.x * fr.x_axis.y + uv.y * fr.y_axis.y);
                            mesh_gl.vertProperties.push_back(
                                fr.origin.z + uv.x * fr.x_axis.z + uv.y * fr.y_axis.z);
                        }
                    }
                }

                auto vtx_idx = [verts_per_station](std::size_t station, std::size_t local_v) -> std::uint64_t {
                    return static_cast<std::uint64_t>(station * verts_per_station + local_v);
                };

                auto vtx_dist_sq = [&](std::uint64_t ia, std::uint64_t ib) -> double {
                    const std::size_t pa = static_cast<std::size_t>(ia) * 3u;
                    const std::size_t pb = static_cast<std::size_t>(ib) * 3u;
                    const double dx = mesh_gl.vertProperties[pb + 0u] - mesh_gl.vertProperties[pa + 0u];
                    const double dy = mesh_gl.vertProperties[pb + 1u] - mesh_gl.vertProperties[pa + 1u];
                    const double dz = mesh_gl.vertProperties[pb + 2u] - mesh_gl.vertProperties[pa + 2u];
                    return dx * dx + dy * dy + dz * dz;
                };

                const std::size_t seg_count = closed ? n_stations : (n_stations - 1u);
                mesh_gl.triVerts.reserve(seg_count * verts_per_station * 6u);
                for (std::size_t k = 0; k < seg_count; ++k) {
                    const std::size_t kn = (k + 1u == n_stations) ? 0u : (k + 1u);
                    for (std::size_t l = 0; l < loops.size(); ++l) {
                        const std::size_t n_l = loops[l].size();
                        const std::size_t off = loop_vert_starts[l];
                        for (std::size_t j = 0; j < n_l; ++j) {
                            const std::size_t jn = (j + 1u == n_l) ? 0u : (j + 1u);
                            const std::uint64_t a = vtx_idx(k, off + j);
                            const std::uint64_t b = vtx_idx(k, off + jn);
                            const std::uint64_t c = vtx_idx(kn, off + jn);
                            const std::uint64_t d = vtx_idx(kn, off + j);
                            if (vtx_dist_sq(a, c) <= vtx_dist_sq(b, d)) {
                                mesh_gl.triVerts.push_back(a);
                                mesh_gl.triVerts.push_back(b);
                                mesh_gl.triVerts.push_back(c);
                                mesh_gl.triVerts.push_back(a);
                                mesh_gl.triVerts.push_back(c);
                                mesh_gl.triVerts.push_back(d);
                            } else {
                                mesh_gl.triVerts.push_back(a);
                                mesh_gl.triVerts.push_back(b);
                                mesh_gl.triVerts.push_back(d);
                                mesh_gl.triVerts.push_back(b);
                                mesh_gl.triVerts.push_back(c);
                                mesh_gl.triVerts.push_back(d);
                            }
                        }
                    }
                }

                if (!closed) {
                    manifold::PolygonsIdx polys_idx;
                    polys_idx.reserve(loops.size());
                    for (std::size_t l = 0; l < loops.size(); ++l) {
                        manifold::SimplePolygonIdx poly;
                        poly.reserve(loops[l].size());
                        const std::size_t off = loop_vert_starts[l];
                        for (std::size_t j = 0; j < loops[l].size(); ++j) {
                            poly.push_back({{loops[l][j].x, loops[l][j].y}, static_cast<int>(off + j)});
                        }
                        polys_idx.push_back(std::move(poly));
                    }
                    const auto cap_tris = manifold::TriangulateIdx(polys_idx);
                    if (cap_tris.empty()) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_OPERATION_FAILED,
                            op_prefix(i, op.opcode) + "sweep end-cap triangulation produced no triangles");
                    }
                    // Start cap at station 0 (outward normal -tangent -> reverse CCW triangles).
                    for (const auto& tri : cap_tris) {
                        mesh_gl.triVerts.push_back(vtx_idx(0u, static_cast<std::size_t>(tri[0])));
                        mesh_gl.triVerts.push_back(vtx_idx(0u, static_cast<std::size_t>(tri[2])));
                        mesh_gl.triVerts.push_back(vtx_idx(0u, static_cast<std::size_t>(tri[1])));
                    }
                    // End cap at station N-1 (outward normal +tangent -> keep CCW triangles).
                    for (const auto& tri : cap_tris) {
                        mesh_gl.triVerts.push_back(vtx_idx(n_stations - 1u, static_cast<std::size_t>(tri[0])));
                        mesh_gl.triVerts.push_back(vtx_idx(n_stations - 1u, static_cast<std::size_t>(tri[1])));
                        mesh_gl.triVerts.push_back(vtx_idx(n_stations - 1u, static_cast<std::size_t>(tri[2])));
                    }
                }

                manifold::Manifold solid(mesh_gl);
                const auto st = check_manifold_status(solid, op_prefix(i, op.opcode));
                if (!st.ok()) return st;
                if (solid.IsEmpty() || !(solid.Volume() > 0.0)) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_OPERATION_FAILED,
                        op_prefix(i, op.opcode) + "sweep produced an empty or non-positive-volume solid");
                }
                produced.solid = std::move(solid);
                break;
            }

            case CAD_FEATURE_OP_RIB: {
                FeatureGraphRibGeometry geom;
                std::string rib_err;
                if (!resolve_rib_geometry(request, op, loop_offsets, geom, rib_err)) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + rib_err);
                }
                manifold::Manifold rib_solid;
                const auto st = build_manifold_extrude_solid(
                    i, op.opcode, geom.frame, geom.origin, geom.loops, geom.height, geom.draft_deg, rib_solid);
                if (!st.ok()) return st;
                rib_solid = sources.tag(rib_solid, static_cast<int>(i), 0.0);

                if (op.target >= 0) {
                    const auto target_idx = static_cast<std::size_t>(op.target);
                    produced.solid = results.solid(target_idx) + rib_solid;
                    const auto fuse_st = check_manifold_status(produced.solid, op_prefix(i, op.opcode));
                    if (!fuse_st.ok()) return fuse_st;
                } else {
                    produced.solid = std::move(rib_solid);
                }
                break;
            }

            case CAD_FEATURE_OP_SPLIT: {
                const auto target_idx = static_cast<std::size_t>(op.target);
                const manifold::Manifold& orig = results.solid(target_idx);
                const double n_len = std::sqrt(op.b.x * op.b.x + op.b.y * op.b.y + op.b.z * op.b.z);
                const bool keep_neg = (op.flags & CAD_FEATURE_SPLIT_FLAG_KEEP_NEGATIVE) != 0u;
                const double sign = keep_neg ? -1.0 : 1.0;
                const manifold::vec3 keep_n(
                    sign * op.b.x / n_len,
                    sign * op.b.y / n_len,
                    sign * op.b.z / n_len);
                const double origin_offset =
                    op.a.x * keep_n.x + op.a.y * keep_n.y + op.a.z * keep_n.z;
                produced.solid = orig.TrimByPlane(keep_n, origin_offset);
                const auto st = check_manifold_status(produced.solid, op_prefix(i, op.opcode));
                if (!st.ok()) return st;
                if (produced.solid.IsEmpty() || !(produced.solid.Volume() > 1e-9)) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_OPERATION_FAILED,
                        op_prefix(i, op.opcode) + "split plane removes the entire solid");
                }
                break;
            }

            case CAD_FEATURE_OP_IMPORT_MESH: {
                const std::size_t xyz_begin = static_cast<std::size_t>(op.p0);
                const std::size_t xyz_end = xyz_begin + static_cast<std::size_t>(op.profile_loop_offset) * 3u;
                const std::size_t idx_begin = static_cast<std::size_t>(op.p2);
                const std::uint32_t idx_count = op.profile_loop_count;
                manifold::MeshGL64 mesh_gl;
                mesh_gl.numProp = 3;
                mesh_gl.vertProperties.assign(
                    request.input_mesh_xyz + xyz_begin,
                    request.input_mesh_xyz + xyz_end);
                mesh_gl.triVerts.reserve(idx_count);
                for (std::uint32_t k = 0; k < idx_count; ++k) {
                    mesh_gl.triVerts.push_back(static_cast<std::uint64_t>(request.input_mesh_indices[idx_begin + k]));
                }
                mesh_gl.Merge();
                manifold::Manifold solid(mesh_gl);
                auto st = check_manifold_status(solid, op_prefix(i, op.opcode));
                if (!st.ok()) return st;
                if (solid.IsEmpty() || !(solid.Volume() > 1e-12)) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_OPERATION_FAILED,
                        op_prefix(i, op.opcode) + "imported mesh is not a positive-volume watertight solid");
                }
                const double scale = op.p1;
                if (std::abs(scale - 1.0) > 1e-12) {
                    solid = solid.Scale(manifold::vec3(scale, scale, scale));
                }
                const bool has_x = (op.b.x * op.b.x + op.b.y * op.b.y + op.b.z * op.b.z) > 1e-24;
                const bool has_z = (op.c.x * op.c.x + op.c.y * op.c.y + op.c.z * op.c.z) > 1e-24;
                const bool has_origin =
                    std::abs(op.a.x) > 1e-12 || std::abs(op.a.y) > 1e-12 || std::abs(op.a.z) > 1e-12;
                if (has_x || has_z || has_origin) {
                    const cad_vec3 z_vec = has_z ? op.c : cad_vec3{0.0, 0.0, 1.0};
                    const cad_vec3* x_ptr = has_x ? &op.b : nullptr;
                    const auto frame = build_feature_graph_frame(z_vec, x_ptr);
                    const manifold::mat3x4 xf(
                        manifold::vec3(frame.dx.x, frame.dx.y, frame.dx.z),
                        manifold::vec3(frame.dy.x, frame.dy.y, frame.dy.z),
                        manifold::vec3(frame.dz.x, frame.dz.y, frame.dz.z),
                        manifold::vec3(op.a.x, op.a.y, op.a.z));
                    solid = solid.Transform(xf);
                }
                st = check_manifold_status(solid, op_prefix(i, op.opcode));
                if (!st.ok()) return st;
                produced.solid = std::move(solid);
                break;
            }

            default:
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "unsupported opcode");
            }

            if (op_makes_solid(op.opcode)) {
                produced.solid = sources.tag(produced.solid, static_cast<int>(i), op_facet_deg(op, segs));
            }
            if (produced.cut_target == manifold_brep::kNone) {
                produced.solid = evaluate(std::move(produced.solid));
                produced.evaluated = true;
            }
            results.ops[i] = std::move(produced);
        }

        // Select final output solid identically to OcctFeatureGraphExecutor.
        manifold::Manifold final_solid;
        if (request.output_op_index >= 0) {
            final_solid = results.solid(static_cast<std::size_t>(request.output_op_index));
        } else {
            std::vector<manifold::Manifold> unconsumed;
            unconsumed.reserve(request.op_count);
            for (std::size_t i = 0; i < request.op_count; ++i) {
                if (!consumed[i]) {
                    unconsumed.push_back(results.solid(i));
                }
            }
            if (unconsumed.size() == 1) {
                final_solid = std::move(unconsumed[0]);
            } else if (unconsumed.size() > 1) {
                final_solid = manifold::Manifold::BatchBoolean(unconsumed, manifold::OpType::Add);
            } else {
                final_solid = results.solid(request.op_count - 1u);
            }
        }

        const auto final_status = check_manifold_status(final_solid, "manifold feature graph: ");
        if (!final_status.ok()) {
            return final_status;
        }
        if (final_solid.IsEmpty() || final_solid.NumTri() == 0) {
            return FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                "manifold feature graph produced an empty solid");
        }

        const manifold::Box bbox = final_solid.BoundingBox();
        if (!bbox.IsFinite()) {
            return FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                "manifold feature graph produced non-finite bounds");
        }
        const double volume = final_solid.Volume();

        // Compute crease-aware smooth/flat vertex normals (sharp edges split at >= 52.5 deg)
        // so planar box faces get exact flat shading while cylinders/spheres shade smoothly.
        const manifold::Manifold shaded = final_solid.CalculateNormals(0, 52.5);
        const auto shaded_status = check_manifold_status(shaded, "manifold normal calculation: ");
        if (!shaded_status.ok()) {
            return shaded_status;
        }

        const manifold::MeshGL64 gl = shaded.GetMeshGL64(0);
        const std::size_t num_vert = static_cast<std::size_t>(gl.NumVert());
        const std::size_t num_tri = static_cast<std::size_t>(gl.NumTri());
        const std::size_t num_prop = static_cast<std::size_t>(gl.numProp);

        if (num_vert == 0 || num_tri == 0 || num_prop < 6) {
            return FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                "manifold mesh export produced no triangles or missing normals");
        }
        if (num_vert > std::numeric_limits<std::uint32_t>::max() ||
            gl.triVerts.size() > std::numeric_limits<std::uint32_t>::max() ||
            num_tri > std::numeric_limits<std::uint32_t>::max()) {
            return FeatureGraphStatus::error(
                CAD_ERROR_OPERATION_FAILED,
                "manifold mesh exceeds 32-bit index range");
        }

        out.vertices.clear();
        out.normals.clear();
        out.indices.clear();
        out.face_ranges.clear();
        out.edge_segment_endpoints.clear();
        out.edge_segment_ids.clear();
        out.vertices.reserve(num_vert);
        out.normals.reserve(num_vert);
        out.indices.reserve(gl.triVerts.size());

        for (std::size_t v = 0; v < num_vert; ++v) {
            const std::size_t base = v * num_prop;
            out.vertices.push_back({
                gl.vertProperties[base + 0],
                gl.vertProperties[base + 1],
                gl.vertProperties[base + 2]
            });
            double nx = gl.vertProperties[base + 3];
            double ny = gl.vertProperties[base + 4];
            double nz = gl.vertProperties[base + 5];
            const double len_sq = nx * nx + ny * ny + nz * nz;
            if (std::isfinite(len_sq) && len_sq > 1e-24) {
                const double inv_len = 1.0 / std::sqrt(len_sq);
                nx *= inv_len;
                ny *= inv_len;
                nz *= inv_len;
            } else {
                nx = 0.0;
                ny = 0.0;
                nz = 1.0;
            }
            out.normals.push_back({nx, ny, nz});
        }

        for (const std::uint64_t idx : gl.triVerts) {
            out.indices.push_back(static_cast<std::uint32_t>(idx));
        }

        add_faces_and_edges(
            gl, sources, (request.flags & CAD_FEATURE_GRAPH_FLAG_FACE_OP_IDS) != 0u, out);

        out.summary.bounds.min = {bbox.min.x, bbox.min.y, bbox.min.z};
        out.summary.bounds.max = {bbox.max.x, bbox.max.y, bbox.max.z};
        out.summary.volume = volume;
        out.summary.triangle_count = static_cast<std::uint32_t>(num_tri);
        out.summary.skipped_brep_ops = static_cast<std::uint32_t>(std::count_if(
            results.ops.begin(), results.ops.end(), [](const OpResult& op) { return op.skipped; }));
        out.summary.watertight = (final_solid.Status() == manifold::Manifold::Error::NoError) ? 1u : 0u;
        out.summary.reserved = 0u;

        if (cache != nullptr) {
            auto next = std::make_unique<ManifoldFeatureGraphCache::Run>();
            next->circular_segments = resolved_segments;
            next->flags = request.flags;
            next->inputs.reserve(request.op_count);
            for (std::uint32_t i = 0; i < request.op_count; ++i) {
                next->inputs.push_back(
                    i < reused ? last->inputs[i] : OpInputs::of(request, request.ops[i], loop_offsets));
            }
            next->results = std::move(results);
            next->sources = std::move(sources);
            cache->last_run_ = std::move(next);
        }
        out_stats.reused_ops = reused;
        out_stats.executed_ops = request.op_count - reused;
        out_stats.cache_hit = reused > 0u ? 1u : 0u;
        return FeatureGraphStatus::success();
#if defined(__cpp_exceptions)
    } catch (const std::bad_alloc& error) {
        return FeatureGraphStatus::error(CAD_ERROR_OUT_OF_MEMORY, error.what());
    } catch (const std::exception& error) {
        return FeatureGraphStatus::error(CAD_ERROR_OPERATION_FAILED, error.what());
    } catch (...) {
        return FeatureGraphStatus::error(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
#endif
}

} // namespace cadkit

#if !defined(CADKIT_MANIFOLD_NO_C_API)
#include "cadkit_internal.hpp"

#include <mutex>

namespace {

struct SharedManifoldCache {
    std::mutex mutex; // held for a whole run
    cadkit::ManifoldFeatureGraphCache cache;
};

// `cache` is null in a free slot. Runs hold on to the cache they started with, so clearing or destroying
// a handle never waits for one.
struct ManifoldCacheEntry {
    std::uint16_t generation = 1;
    std::shared_ptr<SharedManifoldCache> cache;
};

struct ManifoldCacheTable {
    std::mutex mutex;
    std::vector<ManifoldCacheEntry> entries;
    std::vector<std::uint16_t> free_slots;
};

ManifoldCacheTable& manifold_cache_table() {
    static auto* const instance = new ManifoldCacheTable();
    return *instance;
}

ManifoldCacheEntry* lookup_manifold_cache_locked(ManifoldCacheTable& table, cad_manifold_cache handle) {
    using namespace cadkit_internal;
    std::uint16_t slot = 0;
    std::uint16_t generation = 0;
    if (!decode_handle(handle, HandleKind::ManifoldCache, slot, generation)) return nullptr;
    const auto index = static_cast<std::size_t>(slot - 1);
    if (index >= table.entries.size()) return nullptr;
    auto& entry = table.entries[index];
    return entry.generation == generation && entry.cache != nullptr ? &entry : nullptr;
}

cad_result execute_manifold(
    const cad_feature_op* ops,
    uint32_t op_count,
    const double* profile_xy,
    uint32_t profile_xy_count,
    const cad_feature_profile_loop* profile_loops,
    uint32_t profile_loop_count,
    const double* path_xyz,
    uint32_t path_xyz_count,
    const double* input_mesh_xyz,
    uint32_t input_mesh_xyz_count,
    const uint32_t* input_mesh_indices,
    uint32_t input_mesh_index_count,
    const cad_feature_mesh_options* options,
    cad_mesh* out_mesh,
    cad_feature_mesh_summary* out_summary,
    SharedManifoldCache* cache,
    cad_manifold_cache_stats* out_stats) {
    using namespace cadkit_internal;
    if (out_mesh == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_mesh must not be null");
    }
    *out_mesh = 0;
    if (out_summary != nullptr) {
        *out_summary = {};
    }

    const int32_t output_op_index = options != nullptr ? options->output_op_index : -1;
    const uint32_t flags = options != nullptr ? options->flags : 0u;
    const uint32_t circular_segments = options != nullptr ? options->circular_segments : 0u;

    cadkit::FeatureGraphMeshOutput output;
    try {
        std::vector<std::uint32_t> loop_counts;
        std::vector<double> loop_z;
        if (profile_loop_count > 0u) {
            if (profile_loops == nullptr) {
                return fail(CAD_ERROR_INVALID_ARGUMENT, "profile_loops must not be null when profile_loop_count > 0");
            }
            const std::uint64_t avail_verts = static_cast<std::uint64_t>(profile_xy_count) / 2u;
            if (static_cast<std::uint64_t>(profile_loop_count) > avail_verts / 2u) {
                return fail(CAD_ERROR_INVALID_ARGUMENT, "profile_xy buffer too small for profile_loop_count");
            }
            loop_counts.reserve(profile_loop_count);
            loop_z.reserve(profile_loop_count);
            for (uint32_t k = 0; k < profile_loop_count; ++k) {
                loop_counts.push_back(profile_loops[k].vertex_count);
                loop_z.push_back(profile_loops[k].station_z);
            }
        }
        cadkit::FeatureGraphRequest request;
        request.ops = ops;
        request.op_count = op_count;
        request.profile_xy = profile_xy;
        request.profile_xy_count = profile_xy_count;
        request.profile_loop_counts = loop_counts.empty() ? nullptr : loop_counts.data();
        request.profile_loop_count = profile_loop_count;
        request.profile_loop_z = loop_z.empty() ? nullptr : loop_z.data();
        request.profile_loop_z_count = profile_loop_count;
        request.path_xyz = path_xyz;
        request.path_xyz_count = path_xyz_count;
        request.input_mesh_xyz = input_mesh_xyz;
        request.input_mesh_xyz_count = input_mesh_xyz_count;
        request.input_mesh_indices = input_mesh_indices;
        request.input_mesh_index_count = input_mesh_index_count;
        request.output_op_index = output_op_index;
        request.flags = flags;

        const cadkit::ManifoldFeatureGraphExecutor executor;
        cad_manifold_cache_stats stats = {};
        cadkit::FeatureGraphStatus status;
        if (cache != nullptr) {
            std::lock_guard lock(cache->mutex);
            status = executor.execute_mesh_cached(request, circular_segments, cache->cache, output, stats);
        } else {
            status = executor.execute_mesh(request, circular_segments, output);
        }
        if (!status.ok()) {
            return fail(status.code, status.message.c_str());
        }

        MeshData mesh;
        mesh.vertices = std::move(output.vertices);
        mesh.normals = std::move(output.normals);
        mesh.indices = std::move(output.indices);
        mesh.face_ranges = std::move(output.face_ranges);
        mesh.edge_segment_endpoints = std::move(output.edge_segment_endpoints);
        mesh.edge_segment_ids = std::move(output.edge_segment_ids);
        const cad_result insert_status = insert_mesh(std::move(mesh), out_mesh);
        if (insert_status != CAD_OK) {
            return insert_status;
        }
        if (out_summary != nullptr) {
            *out_summary = output.summary;
        }
        if (out_stats != nullptr) {
            *out_stats = stats;
        }
        return CAD_OK;
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

} // namespace

namespace cadkit_internal {

std::uint32_t live_manifold_cache_count() {
    auto& table = manifold_cache_table();
    std::lock_guard lock(table.mutex);
    return static_cast<std::uint32_t>(std::count_if(
        table.entries.begin(), table.entries.end(), [](const auto& entry) { return entry.cache != nullptr; }));
}

} // namespace cadkit_internal

extern "C" CADKIT_API cad_result cad_manifold_cache_create(cad_manifold_cache* out_cache) {
    using namespace cadkit_internal;
    clear_error();
    if (out_cache == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_cache must not be null");
    }
    *out_cache = 0;
    try {
        auto cache = std::make_shared<SharedManifoldCache>();
        auto& table = manifold_cache_table();
        std::lock_guard lock(table.mutex);
        if (table.free_slots.empty()) {
            if (table.entries.size() >= kSlotMask) {
                return fail(CAD_ERROR_OUT_OF_MEMORY, "manifold cache handle table is full");
            }
            table.free_slots.reserve(table.entries.size() + 1u); // so that destroying never allocates
            table.entries.emplace_back();
            table.free_slots.push_back(static_cast<std::uint16_t>(table.entries.size()));
        }
        const std::uint16_t slot = table.free_slots.back();
        table.free_slots.pop_back();
        auto& entry = table.entries[slot - 1u];
        entry.cache = std::move(cache);
        *out_cache = encode_handle(HandleKind::ManifoldCache, slot, entry.generation);
        return CAD_OK;
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

extern "C" CADKIT_API cad_result cad_manifold_cache_clear(cad_manifold_cache cache) {
    using namespace cadkit_internal;
    clear_error();
    try {
        auto dropped = std::make_shared<SharedManifoldCache>(); // freed after the table is unlocked
        auto& table = manifold_cache_table();
        std::lock_guard lock(table.mutex);
        auto* entry = lookup_manifold_cache_locked(table, cache);
        if (entry == nullptr) {
            return fail(CAD_ERROR_INVALID_HANDLE, "invalid manifold cache handle");
        }
        entry->cache.swap(dropped);
        return CAD_OK;
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    }
}

extern "C" CADKIT_API void cad_manifold_cache_destroy(cad_manifold_cache cache) {
    using namespace cadkit_internal;
    clear_error();
    std::shared_ptr<SharedManifoldCache> dropped; // freed after the table is unlocked
    auto& table = manifold_cache_table();
    std::lock_guard lock(table.mutex);
    auto* entry = lookup_manifold_cache_locked(table, cache);
    if (entry == nullptr) return;
    entry->cache.swap(dropped);
    if (advance_generation(entry->generation)) {
        table.free_slots.push_back(static_cast<std::uint16_t>(cache & kSlotMask));
    }
}

extern "C" CADKIT_API cad_result cad_feature_graph_execute_manifold_mesh_with_inputs(
    const cad_feature_op* ops,
    uint32_t op_count,
    const double* profile_xy,
    uint32_t profile_xy_count,
    const cad_feature_profile_loop* profile_loops,
    uint32_t profile_loop_count,
    const double* path_xyz,
    uint32_t path_xyz_count,
    const double* input_mesh_xyz,
    uint32_t input_mesh_xyz_count,
    const uint32_t* input_mesh_indices,
    uint32_t input_mesh_index_count,
    const cad_feature_mesh_options* options,
    cad_mesh* out_mesh,
    cad_feature_mesh_summary* out_summary) {
    cadkit_internal::clear_error();
    return execute_manifold(
        ops, op_count, profile_xy, profile_xy_count, profile_loops, profile_loop_count, path_xyz, path_xyz_count,
        input_mesh_xyz, input_mesh_xyz_count, input_mesh_indices, input_mesh_index_count, options, out_mesh, out_summary,
        nullptr, nullptr);
}

extern "C" CADKIT_API cad_result cad_feature_graph_execute_manifold_cached(
    cad_manifold_cache cache,
    const cad_feature_op* ops,
    uint32_t op_count,
    const double* profile_xy,
    uint32_t profile_xy_count,
    const cad_feature_profile_loop* profile_loops,
    uint32_t profile_loop_count,
    const double* path_xyz,
    uint32_t path_xyz_count,
    const double* input_mesh_xyz,
    uint32_t input_mesh_xyz_count,
    const uint32_t* input_mesh_indices,
    uint32_t input_mesh_index_count,
    const cad_feature_mesh_options* options,
    cad_mesh* out_mesh,
    cad_manifold_cached_result* out_result) {
    using namespace cadkit_internal;
    clear_error();
    if (out_mesh != nullptr) {
        *out_mesh = 0;
    }
    if (out_result != nullptr) {
        *out_result = {};
    }
    std::shared_ptr<SharedManifoldCache> shared;
    {
        auto& table = manifold_cache_table();
        std::lock_guard lock(table.mutex);
        const auto* entry = lookup_manifold_cache_locked(table, cache);
        if (entry == nullptr) {
            return fail(CAD_ERROR_INVALID_HANDLE, "invalid manifold cache handle");
        }
        shared = entry->cache;
    }
    return execute_manifold(
        ops, op_count, profile_xy, profile_xy_count, profile_loops, profile_loop_count, path_xyz, path_xyz_count,
        input_mesh_xyz, input_mesh_xyz_count, input_mesh_indices, input_mesh_index_count, options, out_mesh,
        out_result != nullptr ? &out_result->summary : nullptr, shared.get(),
        out_result != nullptr ? &out_result->stats : nullptr);
}

extern "C" CADKIT_API cad_result cad_feature_graph_execute_manifold_mesh_with_profiles(
    const cad_feature_op* ops,
    uint32_t op_count,
    const double* profile_xy,
    uint32_t profile_xy_count,
    const cad_feature_profile_loop* profile_loops,
    uint32_t profile_loop_count,
    const double* path_xyz,
    uint32_t path_xyz_count,
    int32_t output_op_index,
    uint32_t flags,
    uint32_t circular_segments,
    cad_mesh* out_mesh,
    cad_feature_mesh_summary* out_summary) {
    const cad_feature_mesh_options options = {output_op_index, flags, circular_segments, 0u};
    return cad_feature_graph_execute_manifold_mesh_with_inputs(
        ops,
        op_count,
        profile_xy,
        profile_xy_count,
        profile_loops,
        profile_loop_count,
        path_xyz,
        path_xyz_count,
        nullptr,
        0,
        nullptr,
        0,
        &options,
        out_mesh,
        out_summary);
}

extern "C" CADKIT_API cad_result cad_feature_graph_execute_manifold_mesh(
    const cad_feature_op* ops,
    uint32_t op_count,
    int32_t output_op_index,
    uint32_t flags,
    uint32_t circular_segments,
    cad_mesh* out_mesh,
    cad_feature_mesh_summary* out_summary) {
    return cad_feature_graph_execute_manifold_mesh_with_profiles(
        ops,
        op_count,
        nullptr,
        0,
        nullptr,
        0,
        nullptr,
        0,
        output_op_index,
        flags,
        circular_segments,
        out_mesh,
        out_summary);
}
#endif // !defined(CADKIT_MANIFOLD_NO_C_API)
