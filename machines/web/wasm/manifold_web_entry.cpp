// Zero-OCCT WebAssembly entry point for Materia's Manifold FeatureGraph backend.
// Links directly against vendored elalish/manifold v3.5.5 and
// core/cadkit/core/src/manifold_feature_graph.cpp with MANIFOLD_PAR=-1.

#include "feature_graph_executor.hpp"
#include "cadkit_internal.hpp"

#include <manifold/manifold.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <exception>
#include <limits>
#include <new>
#include <string>
#include <vector>

static_assert(sizeof(cad_feature_op) == 128, "cad_feature_op must remain fixed 128-byte POD");

namespace {

std::string g_last_error;
std::vector<float> g_positions;
std::vector<float> g_normals;
std::vector<std::uint32_t> g_indices;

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

const char* opcode_label_web(std::uint32_t opcode) {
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

std::string op_prefix_web(std::uint32_t index, std::uint32_t opcode) {
    return "feature graph op " + std::to_string(index) + " (" + opcode_label_web(opcode) + "): ";
}

} // namespace

namespace cadkit_internal {

void clear_error() {
    g_last_error.clear();
}

cad_result fail(cad_result code, const char* message) {
    g_last_error = (message != nullptr) ? message : "unknown error";
    return code;
}

cad_result fail(cad_result code, const std::exception& error) {
    g_last_error = error.what() != nullptr ? error.what() : "exception";
    return code;
}

cad_result insert_mesh(MeshData&&, cad_mesh* out_mesh) {
    if (out_mesh != nullptr) {
        *out_mesh = 1u;
    }
    return CAD_OK;
}

} // namespace cadkit_internal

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
                op_prefix_web(i, op.opcode) + "requires at least one profile loop");
        }
        const std::uint64_t end_loop =
            static_cast<std::uint64_t>(op.profile_loop_offset) + static_cast<std::uint64_t>(op.profile_loop_count);
        if (end_loop > static_cast<std::uint64_t>(request.profile_loop_count)) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix_web(i, op.opcode) + "profile loop range out of bounds");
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
                        op_prefix_web(i, op.opcode) + "non-finite profile coordinates");
                }
                if (require_non_negative_r) {
                    if (x < 0.0) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix_web(i, op.opcode) + "revolve radial coordinate must be >= 0");
                    }
                    if (l > 0u && x <= 1e-9) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix_web(i, op.opcode) + "revolve hole loop must have r > 0");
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
                        op_prefix_web(i, op.opcode) + "duplicate or zero-length consecutive vertices");
                }
            }
            const double area = signed_area_2d(xy, count);
            if (!std::isfinite(area) || std::abs(area) <= 1e-12) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix_web(i, op.opcode) + "zero or degenerate profile area");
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
                            op_prefix_web(i, op.opcode) + "hole loop vertex outside outer profile");
                    }
                }
            }
        }
        if (op.profile_loop_count > 1u && total_hole_abs_area >= outer_abs_area - 1e-12) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix_web(i, op.opcode) + "hole loops exceed outer profile area");
        }
        return FeatureGraphStatus::success();
    };

    if (request.output_op_index < -1 ||
        (request.output_op_index >= 0 &&
         static_cast<std::uint32_t>(request.output_op_index) >= request.op_count)) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            "feature graph output_op_index out of range");
    }

    auto require_input = [&](std::uint32_t i, std::uint32_t opcode, std::int32_t idx, const char* role)
        -> FeatureGraphStatus {
        if (idx < 0 || static_cast<std::uint32_t>(idx) >= i) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix_web(i, opcode) + role + " index " + std::to_string(idx) + " out of range");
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
                    op_prefix_web(i, op.opcode) + "box requires finite origin and positive dimensions");
            }
            break;

        case CAD_FEATURE_OP_CYLINDER: {
            const double axis_len_sq = vec3_len_sq(op.b);
            if (!vec3_finite(op.a) || !vec3_finite(op.b) ||
                !std::isfinite(axis_len_sq) || axis_len_sq <= 1e-24) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix_web(i, op.opcode) + "cylinder requires finite origin and nonzero axis");
            }
            const double span = op.p1 - op.p0;
            if (!std::isfinite(op.p0) || !std::isfinite(op.p1) || !std::isfinite(op.p2) ||
                !std::isfinite(span) || op.p2 <= 0.0 || span <= 0.0) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix_web(i, op.opcode) + "cylinder requires positive radius and finite to > from");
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
                    op_prefix_web(i, op.opcode) + "hole requires finite origin and nonzero axis");
            }
            const double span = op.p1 - op.p0;
            if (!std::isfinite(op.p0) || !std::isfinite(op.p1) || !std::isfinite(op.p2) ||
                !std::isfinite(span) || op.p2 <= 0.0 || span <= 0.0) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix_web(i, op.opcode) + "hole requires positive radius and finite to > from");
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
                    op_prefix_web(i, op.opcode) + "translation vector must be finite");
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
                    op_prefix_web(i, op.opcode) + "transform requires finite origin and nonzero x/z axes");
            }
            const double dot = vec3_dot(op.b, op.c) / (std::sqrt(len_sq_b) * std::sqrt(len_sq_c));
            if (!std::isfinite(dot) || std::abs(dot) >= 1e-6) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix_web(i, op.opcode) + "transform x and z axes must be perpendicular");
            }
            break;
        }

        case CAD_FEATURE_OP_SPHERE:
            if (!vec3_finite(op.a) || !std::isfinite(op.p0) || op.p0 <= 0.0) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix_web(i, op.opcode) + "sphere requires finite center and positive radius");
            }
            break;

        case CAD_FEATURE_OP_FILLET_ALL:
        case CAD_FEATURE_OP_CHAMFER_ALL: {
            auto st = require_input(i, op.opcode, op.target, "target");
            if (!st.ok()) return st;
            if (!std::isfinite(op.p0) || op.p0 <= 0.0) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix_web(i, op.opcode) + "edge finish amount must be finite and positive");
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
                    op_prefix_web(i, op.opcode) + "extrude requires finite origin and nonzero x/z axes");
            }
            const double dot = vec3_dot(op.b, op.c) / (std::sqrt(len_sq_b) * std::sqrt(len_sq_c));
            if (!std::isfinite(dot) || std::abs(dot) >= 1e-6) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix_web(i, op.opcode) + "extrude x and z axes must be perpendicular");
            }
            if (!std::isfinite(op.p0) || std::abs(op.p0) <= 1e-12) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix_web(i, op.opcode) + "extrude requires finite nonzero height");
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
                    op_prefix_web(i, op.opcode) + "revolve requires finite origin and nonzero axis");
            }
            const double len_sq_c = vec3_len_sq(op.c);
            if (!std::isfinite(len_sq_c)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix_web(i, op.opcode) + "revolve radial axis overflow");
            }
            if (len_sq_c > 0.0) {
                if (len_sq_c <= 1e-24) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix_web(i, op.opcode) + "revolve radial axis magnitude too small");
                }
                const double dot = vec3_dot(op.b, op.c) / (std::sqrt(len_sq_b) * std::sqrt(len_sq_c));
                if (!std::isfinite(dot) || std::abs(dot) >= 1e-6) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix_web(i, op.opcode) + "revolve radial axis must be perpendicular to axis");
                }
            }
            if (!std::isfinite(op.p0) || op.p0 <= 1e-6 || op.p0 > 360.0 + 1e-9) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix_web(i, op.opcode) + "revolve angle must be in (0, 360] degrees");
            }
            if (!std::isfinite(op.p1) ||
                (op.p1 != 0.0 && (op.p1 < 3.0 || op.p1 > 4096.0))) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix_web(i, op.opcode) + "revolve circular_segments must be 0 or in [3, 4096]");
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
                    op_prefix_web(i, op.opcode) + "linear pattern requires finite step and offset vectors");
            }
            if (!std::isfinite(op.p0) || std::floor(op.p0) != op.p0 ||
                op.p0 < 1.0 || op.p0 > static_cast<double>(kMaxFeaturePatternInstances)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix_web(i, op.opcode) + "linear pattern count must be an integer in [1, 256]");
            }
            if (!std::isfinite(op.p1) || std::floor(op.p1) != op.p1 ||
                op.p1 < 0.0 || op.p1 > static_cast<double>(kMaxFeaturePatternInstances)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix_web(i, op.opcode) + "linear pattern second count must be 0 or an integer in [1, 256]");
            }
            const auto count1 = static_cast<std::uint64_t>(op.p0);
            const auto count2 = (op.p1 == 0.0) ? 1ull : static_cast<std::uint64_t>(op.p1);
            if (count1 * count2 > static_cast<std::uint64_t>(kMaxFeaturePatternInstances)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix_web(i, op.opcode) + "linear pattern total instance count exceeds maximum 256");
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
                    op_prefix_web(i, op.opcode) + "circular pattern requires finite origin and nonzero axis");
            }
            if (!std::isfinite(op.p0) || std::floor(op.p0) != op.p0 ||
                op.p0 < 1.0 || op.p0 > static_cast<double>(kMaxFeaturePatternInstances)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix_web(i, op.opcode) + "circular pattern count must be an integer in [1, 256]");
            }
            if (!std::isfinite(op.p1) || op.p1 <= 1e-6 || op.p1 > 360.0 + 1e-9) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix_web(i, op.opcode) + "circular pattern angle_deg must be finite and in (0, 360]");
            }
            if (!std::isfinite(op.p2)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix_web(i, op.opcode) + "circular pattern start_angle_deg must be finite");
            }
            if (!std::isfinite(op.p3) || op.p3 < 0.0) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix_web(i, op.opcode) + "circular pattern radius must be finite and >= 0");
            }
            if (op.p3 > 0.0) {
                const double c_len_sq = vec3_len_sq(op.c);
                if (!std::isfinite(c_len_sq)) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix_web(i, op.opcode) + "circular pattern radial direction overflow");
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
                            op_prefix_web(i, op.opcode) + "circular pattern radial direction must not be parallel to axis");
                    }
                }
            }
            break;
        }

        default:
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix_web(i, op.opcode) + "unsupported opcode");
        }
    }
    return FeatureGraphStatus::success();
}

} // namespace cadkit

// Compile core/cadkit/core/src/manifold_feature_graph.cpp directly under -fno-exceptions
// without modifying any files outside machines/web/.
#if !defined(__cpp_exceptions)
static const std::bad_alloc kNoExceptDummyError;
#define try if (true)
#define catch(...) else if (const std::bad_alloc& error = kNoExceptDummyError; false)
#endif
#include "manifold_feature_graph.cpp"
#if !defined(__cpp_exceptions)
#undef try
#undef catch
#endif

struct mw_mesh_meta {
    std::uint32_t vertex_count;
    std::uint32_t triangle_count;
    std::uint32_t index_count;
    std::uint32_t watertight;
    std::uint32_t skipped_brep_ops;
    std::uint32_t positions_ptr;
    std::uint32_t normals_ptr;
    std::uint32_t indices_ptr;
    double volume;
    double min_x;
    double min_y;
    double min_z;
    double max_x;
    double max_y;
    double max_z;
};

static_assert(sizeof(mw_mesh_meta) == 88, "mw_mesh_meta must remain 88 bytes");

#define MW_EXPORT(name) __attribute__((export_name(name)))

extern "C" {

MW_EXPORT("mw_alloc")
void* mw_alloc(std::uint32_t size) {
    return std::malloc(size == 0u ? 1u : static_cast<std::size_t>(size));
}

MW_EXPORT("mw_free")
void mw_free(void* ptr) {
    std::free(ptr);
}

MW_EXPORT("mw_op_stride")
std::uint32_t mw_op_stride() {
    return static_cast<std::uint32_t>(sizeof(cad_feature_op));
}

MW_EXPORT("mw_release_mesh")
void mw_release_mesh() {
    std::vector<float>().swap(g_positions);
    std::vector<float>().swap(g_normals);
    std::vector<std::uint32_t>().swap(g_indices);
}

MW_EXPORT("mw_last_error")
const char* mw_last_error() {
    return g_last_error.c_str();
}

MW_EXPORT("mw_execute_feature_graph_ex")
std::int32_t mw_execute_feature_graph_ex(
    const cad_feature_op* ops_ptr,
    std::uint32_t op_count,
    const double* profile_xy_ptr,
    std::uint32_t profile_xy_count,
    const std::uint32_t* profile_loop_counts_ptr,
    std::uint32_t profile_loop_count,
    std::int32_t output_op_index,
    std::uint32_t flags,
    std::uint32_t circular_segments,
    mw_mesh_meta* out_meta_ptr) {
    g_last_error.clear();
    if (out_meta_ptr == nullptr) {
        g_last_error = "out_meta_ptr must not be null";
        return static_cast<std::int32_t>(CAD_ERROR_INVALID_ARGUMENT);
    }
    std::memset(out_meta_ptr, 0, sizeof(mw_mesh_meta));

    cadkit::FeatureGraphRequest request;
    request.ops = ops_ptr;
    request.op_count = op_count;
    request.profile_xy = profile_xy_ptr;
    request.profile_xy_count = profile_xy_count;
    request.profile_loop_counts = profile_loop_counts_ptr;
    request.profile_loop_count = profile_loop_count;
    request.output_op_index = output_op_index;
    request.flags = flags;

    cadkit::FeatureGraphMeshOutput output;
    const cadkit::ManifoldFeatureGraphExecutor executor;
    const auto status = executor.execute_mesh(request, circular_segments, output);
    if (!status.ok()) {
        g_last_error = status.message;
        return static_cast<std::int32_t>(status.code);
    }

    const std::size_t vcount = output.vertices.size();
    const std::size_t icount = output.indices.size();
    g_positions.resize(vcount * 3u);
    g_normals.resize(vcount * 3u);
    for (std::size_t i = 0; i < vcount; ++i) {
        g_positions[i * 3u + 0u] = static_cast<float>(output.vertices[i].x);
        g_positions[i * 3u + 1u] = static_cast<float>(output.vertices[i].y);
        g_positions[i * 3u + 2u] = static_cast<float>(output.vertices[i].z);
        g_normals[i * 3u + 0u] = static_cast<float>(output.normals[i].x);
        g_normals[i * 3u + 1u] = static_cast<float>(output.normals[i].y);
        g_normals[i * 3u + 2u] = static_cast<float>(output.normals[i].z);
    }
    g_indices = std::move(output.indices);

    out_meta_ptr->vertex_count = static_cast<std::uint32_t>(vcount);
    out_meta_ptr->triangle_count = output.summary.triangle_count;
    out_meta_ptr->index_count = static_cast<std::uint32_t>(icount);
    out_meta_ptr->watertight = output.summary.watertight;
    out_meta_ptr->skipped_brep_ops = output.summary.skipped_brep_ops;
    out_meta_ptr->positions_ptr = static_cast<std::uint32_t>(reinterpret_cast<std::uintptr_t>(g_positions.data()));
    out_meta_ptr->normals_ptr = static_cast<std::uint32_t>(reinterpret_cast<std::uintptr_t>(g_normals.data()));
    out_meta_ptr->indices_ptr = static_cast<std::uint32_t>(reinterpret_cast<std::uintptr_t>(g_indices.data()));
    out_meta_ptr->volume = output.summary.volume;
    out_meta_ptr->min_x = output.summary.bounds.min.x;
    out_meta_ptr->min_y = output.summary.bounds.min.y;
    out_meta_ptr->min_z = output.summary.bounds.min.z;
    out_meta_ptr->max_x = output.summary.bounds.max.x;
    out_meta_ptr->max_y = output.summary.bounds.max.y;
    out_meta_ptr->max_z = output.summary.bounds.max.z;
    return static_cast<std::int32_t>(CAD_OK);
}

MW_EXPORT("mw_execute_feature_graph")
std::int32_t mw_execute_feature_graph(
    const cad_feature_op* ops_ptr,
    std::uint32_t op_count,
    const double* profile_xy_ptr,
    std::uint32_t profile_xy_count,
    const std::uint32_t* profile_loop_counts_ptr,
    std::uint32_t profile_loop_count,
    std::uint32_t circular_segments,
    mw_mesh_meta* out_meta_ptr) {
    return mw_execute_feature_graph_ex(
        ops_ptr,
        op_count,
        profile_xy_ptr,
        profile_xy_count,
        profile_loop_counts_ptr,
        profile_loop_count,
        -1,
        0u,
        circular_segments,
        out_meta_ptr);
}

} // extern "C"
