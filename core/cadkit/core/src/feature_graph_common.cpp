#include "feature_graph_common.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>
#include <string>
#include <vector>

static_assert(sizeof(cad_feature_op) == 128, "cad_feature_op must remain fixed 128-byte zero-padding POD");
static_assert(sizeof(cad_feature_profile_loop) == 16, "cad_feature_profile_loop must remain fixed 16-byte zero-padding POD");

namespace {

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

double point_segment_dist_sq_2d(
    double px, double py,
    double ax, double ay,
    double bx, double by) {
    const double ex = bx - ax;
    const double ey = by - ay;
    const double seg_len_sq = ex * ex + ey * ey;
    if (!std::isfinite(seg_len_sq) || seg_len_sq <= 1e-24) {
        const double dx = px - ax;
        const double dy = py - ay;
        return dx * dx + dy * dy;
    }
    const double proj = (px - ax) * ex + (py - ay) * ey;
    if (!std::isfinite(proj)) {
        return std::numeric_limits<double>::infinity();
    }
    const double t = std::clamp(proj / seg_len_sq, 0.0, 1.0);
    const double dx = px - (ax + t * ex);
    const double dy = py - (ay + t * ey);
    return dx * dx + dy * dy;
}

bool segments_touch_or_intersect_2d(
    double ax, double ay, double bx, double by,
    double cx, double cy, double dx, double dy,
    double eps) {
    const double min_ax = std::min(ax, bx) - eps;
    const double max_ax = std::max(ax, bx) + eps;
    const double min_cx = std::min(cx, dx);
    const double max_cx = std::max(cx, dx);
    if (max_ax < min_cx || max_cx < min_ax) return false;

    const double min_ay = std::min(ay, by) - eps;
    const double max_ay = std::max(ay, by) + eps;
    const double min_cy = std::min(cy, dy);
    const double max_cy = std::max(cy, dy);
    if (max_ay < min_cy || max_cy < min_ay) return false;

    const double eps_sq = eps * eps;
    const double d0 = point_segment_dist_sq_2d(ax, ay, cx, cy, dx, dy);
    const double d1 = point_segment_dist_sq_2d(bx, by, cx, cy, dx, dy);
    const double d2 = point_segment_dist_sq_2d(cx, cy, ax, ay, bx, by);
    const double d3 = point_segment_dist_sq_2d(dx, dy, ax, ay, bx, by);
    if (!std::isfinite(d0) || !std::isfinite(d1) || !std::isfinite(d2) || !std::isfinite(d3)) {
        return true;
    }
    if (d0 <= eps_sq || d1 <= eps_sq || d2 <= eps_sq || d3 <= eps_sq) {
        return true;
    }

    auto orient = [](double px, double py, double qx, double qy, double rx, double ry) {
        return (qx - px) * (ry - py) - (qy - py) * (rx - px);
    };
    const double o1 = orient(ax, ay, bx, by, cx, cy);
    const double o2 = orient(ax, ay, bx, by, dx, dy);
    const double o3 = orient(cx, cy, dx, dy, ax, ay);
    const double o4 = orient(cx, cy, dx, dy, bx, by);
    if (!std::isfinite(o1) || !std::isfinite(o2) || !std::isfinite(o3) || !std::isfinite(o4)) {
        return true;
    }
    return ((o1 > 0.0) != (o2 > 0.0)) && ((o3 > 0.0) != (o4 > 0.0));
}

bool loops_touch_or_intersect_2d(
    const double* a_xy, std::uint32_t a_count,
    const double* b_xy, std::uint32_t b_count,
    double eps) {
    for (std::uint32_t i = 0; i < a_count; ++i) {
        const std::uint32_t inext = (i + 1u == a_count) ? 0u : (i + 1u);
        const double ax = a_xy[static_cast<std::size_t>(i) * 2u + 0u];
        const double ay = a_xy[static_cast<std::size_t>(i) * 2u + 1u];
        const double bx = a_xy[static_cast<std::size_t>(inext) * 2u + 0u];
        const double by = a_xy[static_cast<std::size_t>(inext) * 2u + 1u];
        for (std::uint32_t j = 0; j < b_count; ++j) {
            const std::uint32_t jnext = (j + 1u == b_count) ? 0u : (j + 1u);
            const double cx = b_xy[static_cast<std::size_t>(j) * 2u + 0u];
            const double cy = b_xy[static_cast<std::size_t>(j) * 2u + 1u];
            const double dx = b_xy[static_cast<std::size_t>(jnext) * 2u + 0u];
            const double dy = b_xy[static_cast<std::size_t>(jnext) * 2u + 1u];
            if (segments_touch_or_intersect_2d(ax, ay, bx, by, cx, cy, dx, dy, eps)) {
                return true;
            }
        }
    }
    return false;
}

bool point_strictly_inside_polygon_2d(double px, double py, const double* poly_xy, std::uint32_t count) {
    bool inside = false;
    for (std::uint32_t i = 0, j = count - 1u; i < count; j = i++) {
        const double xi = poly_xy[static_cast<std::size_t>(i) * 2u + 0u];
        const double yi = poly_xy[static_cast<std::size_t>(i) * 2u + 1u];
        const double xj = poly_xy[static_cast<std::size_t>(j) * 2u + 0u];
        const double yj = poly_xy[static_cast<std::size_t>(j) * 2u + 1u];

        // Reject points lying directly on a polygon edge.
        const double dist_sq = point_segment_dist_sq_2d(px, py, xi, yi, xj, yj);
        if (!std::isfinite(dist_sq) || dist_sq <= 1e-16) {
            return false;
        }

        if ((yi > py) != (yj > py)) {
            const double x_cross = (xj - xi) * (py - yi) / (yj - yi) + xi;
            if (!std::isfinite(x_cross)) {
                return false;
            }
            if (px < x_cross) {
                inside = !inside;
            }
        }
    }
    return inside;
}

std::string op_prefix(std::uint32_t index, std::uint32_t opcode) {
    return "feature graph op " + std::to_string(index) + " (" +
           cadkit::feature_graph_opcode_label(opcode) + "): ";
}

} // namespace

namespace cadkit {

const char* feature_graph_opcode_label(std::uint32_t opcode) {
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
    case CAD_FEATURE_OP_FILLET: return "fillet";
    case CAD_FEATURE_OP_CHAMFER: return "chamfer";
    case CAD_FEATURE_OP_EXTRUDE: return "extrude";
    case CAD_FEATURE_OP_REVOLVE: return "revolve";
    case CAD_FEATURE_OP_LINEAR_PATTERN: return "linear_pattern";
    case CAD_FEATURE_OP_CIRCULAR_PATTERN: return "circular_pattern";
    case CAD_FEATURE_OP_MESH_INPUT: return "mesh_input";
    case CAD_FEATURE_OP_LOFT: return "loft";
    case CAD_FEATURE_OP_SWEEP: return "sweep";
    case CAD_FEATURE_OP_SHELL: return "shell";
    case CAD_FEATURE_OP_MIRROR: return "mirror";
    case CAD_FEATURE_OP_DRAFT: return "draft";
    case CAD_FEATURE_OP_RIB: return "rib";
    case CAD_FEATURE_OP_SPLIT: return "split";
    case CAD_FEATURE_OP_IMPORT_MESH: return "import_mesh";
    case CAD_FEATURE_OP_DELETE_FACE: return "delete_face";
    case CAD_FEATURE_OP_OFFSET_FACE: return "offset_face";
    default: return "unknown";
    }
}

FeatureGraphFrame build_feature_graph_frame(
    const cad_vec3& z_axis,
    const cad_vec3* optional_x_axis) {
    const cad_vec3 dz = vec3_normalize(z_axis);
    if (optional_x_axis != nullptr && vec3_len_sq(*optional_x_axis) > 1e-24) {
        const cad_vec3 raw_dx = vec3_normalize(*optional_x_axis);
        const cad_vec3 cross = vec3_cross(dz, raw_dx);
        const double cross_len_sq = vec3_len_sq(cross);
        if (std::isfinite(cross_len_sq) && cross_len_sq > 1e-24) {
            const cad_vec3 dy = vec3_normalize(cross);
            const cad_vec3 dx = vec3_normalize(vec3_cross(dy, dz));
            return {dx, dy, dz};
        }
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

std::vector<double> resolve_loft_stations(
    const FeatureGraphRequest& request,
    const cad_feature_op& op) {
    std::vector<double> stations;
    stations.reserve(op.profile_loop_count);
    for (std::uint32_t k = 0; k < op.profile_loop_count; ++k) {
        stations.push_back(request.profile_loop_z[op.profile_loop_offset + k]);
    }
    return stations;
}

std::vector<std::vector<cad_vec2>> extract_loft_section_loops(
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
        const bool reverse = (area < 0.0);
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

namespace {

std::vector<double> compute_loop_cum_lengths(const std::vector<cad_vec2>& loop) {
    const std::size_t n = loop.size();
    std::vector<double> cum(n + 1u, 0.0);
    for (std::size_t i = 0; i < n; ++i) {
        const std::size_t next = (i + 1u == n) ? 0u : (i + 1u);
        const double dx = loop[next].x - loop[i].x;
        const double dy = loop[next].y - loop[i].y;
        cum[i + 1u] = cum[i] + std::sqrt(dx * dx + dy * dy);
    }
    return cum;
}

cad_vec2 sample_loop_norm(
    const std::vector<cad_vec2>& loop,
    const std::vector<double>& cum,
    double norm_s) {
    const std::size_t n = loop.size();
    const double perimeter = cum.back();
    if (n == 0u || perimeter <= 1e-24) {
        return n > 0u ? loop[0] : cad_vec2{0.0, 0.0};
    }
    double s = norm_s - std::floor(norm_s);
    if (s < 0.0) s += 1.0;
    if (s >= 1.0) s = 0.0;
    const double target = s * perimeter;
    auto it = std::upper_bound(cum.begin(), cum.end() - 1, target);
    std::size_t idx = (it == cum.begin()) ? 0u : static_cast<std::size_t>((it - cum.begin()) - 1);
    if (idx >= n) idx = n - 1u;
    const std::size_t next = (idx + 1u == n) ? 0u : (idx + 1u);
    const double seg_len = cum[idx + 1u] - cum[idx];
    const double t = (seg_len > 1e-24) ? std::clamp((target - cum[idx]) / seg_len, 0.0, 1.0) : 0.0;
    return {
        loop[idx].x + (loop[next].x - loop[idx].x) * t,
        loop[idx].y + (loop[next].y - loop[idx].y) * t
    };
}

cad_vec2 loop_centroid_perimeter(
    const std::vector<cad_vec2>& loop,
    const std::vector<double>& cum) {
    const std::size_t n = loop.size();
    const double perimeter = cum.back();
    if (n == 0u || perimeter <= 1e-24) return {0.0, 0.0};
    double cx = 0.0;
    double cy = 0.0;
    for (std::size_t i = 0; i < n; ++i) {
        const std::size_t next = (i + 1u == n) ? 0u : (i + 1u);
        const double seg = cum[i + 1u] - cum[i];
        cx += 0.5 * (loop[i].x + loop[next].x) * seg;
        cy += 0.5 * (loop[i].y + loop[next].y) * seg;
    }
    return {cx / perimeter, cy / perimeter};
}

} // namespace

std::vector<std::vector<cad_vec2>> align_loft_sections_cyclic(
    const std::vector<std::vector<cad_vec2>>& sections) {
    if (sections.size() <= 1u) return sections;

    std::vector<std::vector<cad_vec2>> aligned;
    aligned.reserve(sections.size());
    aligned.push_back(sections[0]);

    constexpr std::size_t kProbeCount = 64u;
    for (std::size_t k = 1u; k < sections.size(); ++k) {
        const auto& prev = aligned.back();
        const auto& curr = sections[k];
        const std::size_t n_curr = curr.size();
        if (n_curr == 0u) {
            aligned.push_back(curr);
            continue;
        }
        const auto prev_cum = compute_loop_cum_lengths(prev);
        const auto curr_cum = compute_loop_cum_lengths(curr);
        const cad_vec2 prev_c = loop_centroid_perimeter(prev, prev_cum);
        const cad_vec2 curr_c = loop_centroid_perimeter(curr, curr_cum);
        const double curr_perim = curr_cum.back();

        std::vector<cad_vec2> prev_probes(kProbeCount);
        for (std::size_t m = 0; m < kProbeCount; ++m) {
            const cad_vec2 p = sample_loop_norm(prev, prev_cum, static_cast<double>(m) / static_cast<double>(kProbeCount));
            prev_probes[m] = {p.x - prev_c.x, p.y - prev_c.y};
        }

        std::size_t best_shift = 0u;
        double best_score = -std::numeric_limits<double>::infinity();
        for (std::size_t v = 0; v < n_curr; ++v) {
            const double shift_s = (curr_perim > 1e-24) ? (curr_cum[v] / curr_perim) : 0.0;
            double score = 0.0;
            for (std::size_t m = 0; m < kProbeCount; ++m) {
                const double s = shift_s + static_cast<double>(m) / static_cast<double>(kProbeCount);
                const cad_vec2 q = sample_loop_norm(curr, curr_cum, s);
                const double qx = q.x - curr_c.x;
                const double qy = q.y - curr_c.y;
                score += prev_probes[m].x * qx + prev_probes[m].y * qy;
            }
            if (score > best_score) {
                best_score = score;
                best_shift = v;
            }
        }

        std::vector<cad_vec2> rotated;
        rotated.reserve(n_curr);
        for (std::size_t i = 0; i < n_curr; ++i) {
            rotated.push_back(curr[(best_shift + i) % n_curr]);
        }
        aligned.push_back(std::move(rotated));
    }
    return aligned;
}

std::vector<std::vector<cad_vec2>> align_and_resample_loft_sections(
    const std::vector<std::vector<cad_vec2>>& sections) {
    auto aligned = align_loft_sections_cyclic(sections);
    if (aligned.size() <= 1u) return aligned;

    const std::size_t first_count = aligned[0].size();
    bool same_counts = true;
    for (std::size_t k = 1u; k < aligned.size(); ++k) {
        if (aligned[k].size() != first_count) {
            same_counts = false;
            break;
        }
    }
    if (same_counts) return aligned;

    std::vector<std::vector<double>> cums;
    cums.reserve(aligned.size());
    std::vector<double> raw_params;
    for (const auto& loop : aligned) {
        auto cum = compute_loop_cum_lengths(loop);
        const double perim = cum.back();
        if (perim > 1e-24) {
            for (std::size_t i = 0; i < loop.size(); ++i) {
                raw_params.push_back(cum[i] / perim);
            }
        }
        cums.push_back(std::move(cum));
    }
    std::sort(raw_params.begin(), raw_params.end());

    constexpr double kParamMergeEps = 1e-5;
    std::vector<double> merged_params;
    merged_params.reserve(raw_params.size());
    for (double s : raw_params) {
        if (s < 0.0 || s >= 1.0 - kParamMergeEps) continue;
        if (merged_params.empty() || (s - merged_params.back()) >= kParamMergeEps) {
            merged_params.push_back(s);
        }
    }
    if (merged_params.size() < 3u) {
        return aligned;
    }

    std::vector<std::vector<cad_vec2>> resampled;
    resampled.reserve(aligned.size());
    for (std::size_t k = 0; k < aligned.size(); ++k) {
        std::vector<cad_vec2> pts;
        pts.reserve(merged_params.size());
        for (double s : merged_params) {
            pts.push_back(sample_loop_norm(aligned[k], cums[k], s));
        }
        resampled.push_back(std::move(pts));
    }
    return resampled;
}

std::vector<cad_vec2> extract_fillet_radius_law(
    const FeatureGraphRequest& request,
    const cad_feature_op& op,
    const std::vector<std::uint64_t>& loop_offsets) {
    const double* xy = request.profile_xy + loop_offsets[op.profile_loop_offset] * 2u;
    std::vector<cad_vec2> law(request.profile_loop_counts[op.profile_loop_offset]);
    for (std::size_t k = 0; k < law.size(); ++k) law[k] = {xy[2u * k], xy[2u * k + 1u]};
    return law;
}

std::vector<cad_vec3> extract_sweep_path_points(
    const FeatureGraphRequest& request,
    const cad_feature_op& op) {
    const auto offset = static_cast<std::size_t>(op.p0);
    const auto count = static_cast<std::size_t>(op.p1);
    std::vector<cad_vec3> pts;
    pts.reserve(count);
    for (std::size_t k = 0; k < count; ++k) {
        const std::size_t base = (offset + k) * 3u;
        pts.push_back({
            request.path_xyz[base + 0u],
            request.path_xyz[base + 1u],
            request.path_xyz[base + 2u]
        });
    }
    return pts;
}

namespace {

cad_vec3 parallel_transport_vec(
    const cad_vec3& t_prev,
    const cad_vec3& x_prev,
    const cad_vec3& t_curr) {
    const double c = std::clamp(vec3_dot(t_prev, t_curr), -1.0, 1.0);
    const cad_vec3 axis = vec3_cross(t_prev, t_curr);
    const double s_sq = vec3_len_sq(axis);
    cad_vec3 x_rot = x_prev;
    if (s_sq > 1e-24) {
        const double s = std::sqrt(s_sq);
        const cad_vec3 u{axis.x / s, axis.y / s, axis.z / s};
        const cad_vec3 ux = vec3_cross(u, x_prev);
        const double u_dot_x = vec3_dot(u, x_prev);
        const double omc = 1.0 - c;
        x_rot = {
            x_prev.x * c + ux.x * s + u.x * (u_dot_x * omc),
            x_prev.y * c + ux.y * s + u.y * (u_dot_x * omc),
            x_prev.z * c + ux.z * s + u.z * (u_dot_x * omc)
        };
    }
    const double d = vec3_dot(x_rot, t_curr);
    const cad_vec3 proj{
        x_rot.x - t_curr.x * d,
        x_rot.y - t_curr.y * d,
        x_rot.z - t_curr.z * d
    };
    return vec3_normalize(proj);
}

FeatureGraphSweepFrame project_sweep_miter_frame(
    const cad_vec3& origin,
    const cad_vec3& t_ref,
    const cad_vec3& t_other,
    const cad_vec3& ortho_x,
    const cad_vec3& ortho_y,
    const cad_vec3& out_tangent) {
    const cad_vec3 bisector{
        t_ref.x + t_other.x,
        t_ref.y + t_other.y,
        t_ref.z + t_other.z
    };
    const double b_len_sq = vec3_len_sq(bisector);
    if (!std::isfinite(b_len_sq) || b_len_sq <= 1e-24) {
        return {origin, ortho_x, ortho_y, out_tangent, ortho_x, ortho_y};
    }
    const double b_len = std::sqrt(b_len_sq);
    const cad_vec3 m{bisector.x / b_len, bisector.y / b_len, bisector.z / b_len};
    // Clamp cos(half_angle) >= 0.25 (max 4x miter stretch; exact for all bends <= 151 deg).
    const double denom = std::max(vec3_dot(t_ref, m), 0.25);
    const double kx = vec3_dot(ortho_x, m) / denom;
    const double ky = vec3_dot(ortho_y, m) / denom;
    const cad_vec3 x_miter{
        ortho_x.x - t_ref.x * kx,
        ortho_x.y - t_ref.y * kx,
        ortho_x.z - t_ref.z * kx
    };
    const cad_vec3 y_miter{
        ortho_y.x - t_ref.x * ky,
        ortho_y.y - t_ref.y * ky,
        ortho_y.z - t_ref.z * ky
    };
    return {origin, x_miter, y_miter, out_tangent, ortho_x, ortho_y};
}

} // namespace

std::vector<FeatureGraphSweepFrame> compute_sweep_frames(
    const std::vector<cad_vec3>& points,
    const cad_vec3* optional_x_axis,
    bool closed) {
    const std::size_t n = points.size();
    std::vector<FeatureGraphSweepFrame> frames;
    if (n < 2u || (closed && n < 3u)) return frames;

    const std::size_t seg_count = closed ? n : (n - 1u);
    std::vector<cad_vec3> seg_t(seg_count);
    std::vector<double> seg_len(seg_count, 0.0);
    for (std::size_t k = 0; k < seg_count; ++k) {
        const std::size_t kn = (k + 1u == n) ? 0u : (k + 1u);
        const cad_vec3 diff{
            points[kn].x - points[k].x,
            points[kn].y - points[k].y,
            points[kn].z - points[k].z
        };
        seg_len[k] = std::sqrt(vec3_len_sq(diff));
        seg_t[k] = vec3_normalize(diff);
    }

    std::vector<cad_vec3> seg_x(seg_count);
    std::vector<cad_vec3> seg_y(seg_count);
    const auto init = build_feature_graph_frame(seg_t[0], optional_x_axis);
    seg_x[0] = init.dx;
    seg_y[0] = init.dy;
    for (std::size_t k = 1u; k < seg_count; ++k) {
        seg_x[k] = parallel_transport_vec(seg_t[k - 1u], seg_x[k - 1u], seg_t[k]);
        seg_y[k] = vec3_normalize(vec3_cross(seg_t[k], seg_x[k]));
    }

    // Eliminate closed-loop 3D holonomy twist by distributing -phi uniformly along arc length.
    if (closed) {
        const cad_vec3 x_wrap = parallel_transport_vec(seg_t[seg_count - 1u], seg_x[seg_count - 1u], seg_t[0]);
        const double phi = std::atan2(vec3_dot(x_wrap, seg_y[0]), vec3_dot(x_wrap, seg_x[0]));
        if (std::isfinite(phi) && std::abs(phi) > 1e-9) {
            double total_len = 0.0;
            for (double l : seg_len) total_len += l;
            if (total_len > 1e-12) {
                double accum = 0.0;
                for (std::size_t k = 1u; k < seg_count; ++k) {
                    accum += seg_len[k - 1u];
                    const double delta = -phi * (accum / total_len);
                    const double cd = std::cos(delta);
                    const double sd = std::sin(delta);
                    const cad_vec3 nx{
                        seg_x[k].x * cd + seg_y[k].x * sd,
                        seg_x[k].y * cd + seg_y[k].y * sd,
                        seg_x[k].z * cd + seg_y[k].z * sd
                    };
                    seg_x[k] = vec3_normalize(nx);
                    seg_y[k] = vec3_normalize(vec3_cross(seg_t[k], seg_x[k]));
                }
            }
        }
    }

    frames.reserve(n);
    if (!closed) {
        frames.push_back({points[0], seg_x[0], seg_y[0], seg_t[0], seg_x[0], seg_y[0]});
        for (std::size_t k = 1u; k + 1u < n; ++k) {
            frames.push_back(project_sweep_miter_frame(
                points[k], seg_t[k - 1u], seg_t[k], seg_x[k - 1u], seg_y[k - 1u], seg_t[k]));
        }
        frames.push_back({
            points[n - 1u],
            seg_x[seg_count - 1u],
            seg_y[seg_count - 1u],
            seg_t[seg_count - 1u],
            seg_x[seg_count - 1u],
            seg_y[seg_count - 1u]
        });
    } else {
        for (std::size_t k = 0; k < n; ++k) {
            const std::size_t prev_seg = (k == 0u) ? (seg_count - 1u) : (k - 1u);
            frames.push_back(project_sweep_miter_frame(
                points[k], seg_t[k], seg_t[prev_seg], seg_x[k], seg_y[k], seg_t[k]));
        }
    }
    return frames;
}

std::vector<cad_vec2> build_hole_meridian_profile(const cad_feature_op& op) {
    constexpr double kPi = 3.14159265358979323846;
    const double z0 = op.p0;
    const double z1 = op.p1;
    const double r_bore = op.p2;
    const double r_recess = op.p3;
    const double entry_margin = (op.c.y > 0.0) ? op.c.y : 0.0;

    if ((op.flags & CAD_FEATURE_HOLE_FLAG_COUNTERBORE) != 0u) {
        const double z_step = z0 + entry_margin + op.c.x;
        return {
            {0.0, z0},
            {r_recess, z0},
            {r_recess, z_step},
            {r_bore, z_step},
            {r_bore, z1},
            {0.0, z1}
        };
    }

    if ((op.flags & CAD_FEATURE_HOLE_FLAG_COUNTERSINK) != 0u) {
        const double half_rad = (op.c.x * 0.5) * (kPi / 180.0);
        const double h_cone = (r_recess - r_bore) / std::tan(half_rad);
        const double z_entry = z0 + entry_margin;
        const double z_cone_end = z_entry + h_cone;
        if (entry_margin > 1e-12) {
            return {
                {0.0, z0},
                {r_recess, z0},
                {r_recess, z_entry},
                {r_bore, z_cone_end},
                {r_bore, z1},
                {0.0, z1}
            };
        }
        return {
            {0.0, z0},
            {r_recess, z0},
            {r_bore, z_cone_end},
            {r_bore, z1},
            {0.0, z1}
        };
    }

    return {
        {0.0, z0},
        {r_bore, z0},
        {r_bore, z1},
        {0.0, z1}
    };
}

std::vector<FeatureGraphSweepFrame> compute_sweep_frames_for_op(
    const std::vector<cad_vec3>& points,
    const cad_feature_op& op) {
    const bool closed = (op.flags & CAD_FEATURE_OP_FLAG_SWEEP_CLOSED) != 0u;
    if ((op.flags & CAD_FEATURE_OP_FLAG_SWEEP_LOCK_AXIS) == 0u) {
        const cad_vec3* opt_x = (vec3_len_sq(op.a) > 1e-24) ? &op.a : nullptr;
        return compute_sweep_frames(points, opt_x, closed);
    }

    const std::size_t n = points.size();
    std::vector<FeatureGraphSweepFrame> frames;
    if (n < 2u || (closed && n < 3u)) return frames;

    const cad_vec3 unit_u = vec3_normalize(op.b);
    const std::size_t seg_count = closed ? n : (n - 1u);
    std::vector<cad_vec3> seg_t(seg_count);
    for (std::size_t k = 0; k < seg_count; ++k) {
        const std::size_t kn = (k + 1u == n) ? 0u : (k + 1u);
        seg_t[k] = vec3_normalize({
            points[kn].x - points[k].x,
            points[kn].y - points[k].y,
            points[kn].z - points[k].z
        });
    }

    frames.reserve(n);
    for (std::size_t k = 0; k < n; ++k) {
        const cad_vec3 rel{
            points[k].x - op.c.x,
            points[k].y - op.c.y,
            points[k].z - op.c.z
        };
        const double axial = vec3_dot(rel, unit_u);
        const cad_vec3 rad_raw{
            rel.x - unit_u.x * axial,
            rel.y - unit_u.y * axial,
            rel.z - unit_u.z * axial
        };
        const cad_vec3 radial = vec3_normalize(rad_raw);

        cad_vec3 tang;
        if (!closed && k == 0u) {
            tang = seg_t[0];
        } else if (!closed && k + 1u == n) {
            tang = seg_t[seg_count - 1u];
        } else {
            const std::size_t prev = (k == 0u) ? (seg_count - 1u) : (k - 1u);
            const std::size_t curr = (k == seg_count) ? (seg_count - 1u) : k;
            tang = vec3_normalize({
                seg_t[prev].x + seg_t[curr].x,
                seg_t[prev].y + seg_t[curr].y,
                seg_t[prev].z + seg_t[curr].z
            });
        }

        // Orient axial y-axis so det([x_axis, y_axis, tang]) > 0 for both right- and left-handed helices.
        const cad_vec3 cross_ru = vec3_cross(radial, unit_u);
        const double orient = vec3_dot(cross_ru, tang);
        const double sign_y = (orient >= 0.0) ? 1.0 : -1.0;
        const cad_vec3 y_axis{unit_u.x * sign_y, unit_u.y * sign_y, unit_u.z * sign_y};
        frames.push_back({points[k], radial, y_axis, tang, radial, y_axis});
    }
    return frames;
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

cad_vec3 mirror_point_across_plane(
    const cad_vec3& pt,
    const cad_vec3& plane_origin,
    const cad_vec3& unit_normal) {
    const double d =
        (pt.x - plane_origin.x) * unit_normal.x +
        (pt.y - plane_origin.y) * unit_normal.y +
        (pt.z - plane_origin.z) * unit_normal.z;
    return {
        pt.x - 2.0 * d * unit_normal.x,
        pt.y - 2.0 * d * unit_normal.y,
        pt.z - 2.0 * d * unit_normal.z
    };
}

FeatureGraphRigidTransform compute_mirror_transform(
    const cad_vec3& plane_origin,
    const cad_vec3& unit_normal) {
    const double nx = unit_normal.x;
    const double ny = unit_normal.y;
    const double nz = unit_normal.z;
    const double d = plane_origin.x * nx + plane_origin.y * ny + plane_origin.z * nz;
    return {
        {1.0 - 2.0 * nx * nx, -2.0 * ny * nx, -2.0 * nz * nx},
        {-2.0 * nx * ny, 1.0 - 2.0 * ny * ny, -2.0 * nz * ny},
        {-2.0 * nx * nz, -2.0 * ny * nz, 1.0 - 2.0 * nz * nz},
        {2.0 * d * nx, 2.0 * d * ny, 2.0 * d * nz}
    };
}

bool offset_polygon_loop_2d(
    const std::vector<cad_vec2>& loop,
    double signed_offset,
    std::vector<cad_vec2>& out_loop) {
    const std::size_t n = loop.size();
    if (n < 3u || !std::isfinite(signed_offset)) {
        return false;
    }
    if (std::abs(signed_offset) <= 1e-12) {
        out_loop = loop;
        return true;
    }

    std::vector<cad_vec2> tangents(n);
    std::vector<cad_vec2> normals(n);
    double orig_area_2 = 0.0;
    for (std::size_t i = 0; i < n; ++i) {
        const std::size_t next = (i + 1u == n) ? 0u : (i + 1u);
        const double dx = loop[next].x - loop[i].x;
        const double dy = loop[next].y - loop[i].y;
        const double len = std::sqrt(dx * dx + dy * dy);
        if (!std::isfinite(len) || len <= 1e-12) {
            return false;
        }
        const double tx = dx / len;
        const double ty = dy / len;
        tangents[i] = {tx, ty};
        normals[i] = {ty, -tx};
        orig_area_2 += loop[i].x * loop[next].y - loop[next].x * loop[i].y;
    }
    if (!std::isfinite(orig_area_2) || std::abs(orig_area_2) <= 2e-12) {
        return false;
    }

    out_loop.clear();
    out_loop.reserve(n);
    for (std::size_t i = 0; i < n; ++i) {
        const std::size_t prev = (i == 0u) ? (n - 1u) : (i - 1u);
        const auto& n0 = normals[prev];
        const auto& n1 = normals[i];
        const double det = n0.x * n1.y - n0.y * n1.x;
        double vx = 0.0;
        double vy = 0.0;
        if (std::abs(det) <= 1e-9) {
            const double t_dot = tangents[prev].x * tangents[i].x + tangents[prev].y * tangents[i].y;
            if (!std::isfinite(t_dot) || t_dot <= 0.0) {
                return false;
            }
            vx = n1.x * signed_offset;
            vy = n1.y * signed_offset;
        } else {
            vx = signed_offset * (n1.y - n0.y) / det;
            vy = signed_offset * (n0.x - n1.x) / det;
        }
        const double rx = loop[i].x + vx;
        const double ry = loop[i].y + vy;
        if (!std::isfinite(rx) || !std::isfinite(ry)) {
            return false;
        }
        out_loop.push_back({rx, ry});
    }

    // Reject collapsed/flipped edges, flipped winding, or degenerate area.
    double new_area_2 = 0.0;
    for (std::size_t i = 0; i < n; ++i) {
        const std::size_t next = (i + 1u == n) ? 0u : (i + 1u);
        const double ex = out_loop[next].x - out_loop[i].x;
        const double ey = out_loop[next].y - out_loop[i].y;
        const double proj = ex * tangents[i].x + ey * tangents[i].y;
        const double seg_len_sq = ex * ex + ey * ey;
        if (!std::isfinite(proj) || !std::isfinite(seg_len_sq) || proj <= 1e-7 || seg_len_sq <= 1e-18) {
            return false;
        }
        new_area_2 += out_loop[i].x * out_loop[next].y - out_loop[next].x * out_loop[i].y;
    }
    if (!std::isfinite(new_area_2) || std::abs(new_area_2) <= 2e-12 ||
        ((new_area_2 > 0.0) != (orig_area_2 > 0.0))) {
        return false;
    }

    // Reject self-touching or self-intersecting non-adjacent edges.
    for (std::size_t i = 0; i < n; ++i) {
        const std::size_t inext = (i + 1u == n) ? 0u : (i + 1u);
        for (std::size_t j = i + 2u; j < n; ++j) {
            if (i == 0u && j + 1u == n) continue;
            const std::size_t jnext = (j + 1u == n) ? 0u : (j + 1u);
            if (segments_touch_or_intersect_2d(
                    out_loop[i].x, out_loop[i].y, out_loop[inext].x, out_loop[inext].y,
                    out_loop[j].x, out_loop[j].y, out_loop[jnext].x, out_loop[jnext].y,
                    1e-9)) {
                return false;
            }
        }
    }

    return true;
}

bool thicken_open_polyline_2d(
    const std::vector<cad_vec2>& polyline,
    double left_offset,
    double right_offset,
    std::vector<cad_vec2>& out_ccw_loop) {
    const std::size_t m = polyline.size();
    if (m < 2u || !std::isfinite(left_offset) || !std::isfinite(right_offset) ||
        left_offset < 0.0 || right_offset < 0.0 || (left_offset + right_offset) <= 1e-9) {
        return false;
    }

    const std::size_t seg_count = m - 1u;
    std::vector<cad_vec2> tangents(seg_count);
    std::vector<cad_vec2> left_normals(seg_count);
    for (std::size_t k = 0; k < seg_count; ++k) {
        const double dx = polyline[k + 1u].x - polyline[k].x;
        const double dy = polyline[k + 1u].y - polyline[k].y;
        const double len = std::sqrt(dx * dx + dy * dy);
        if (!std::isfinite(len) || len <= 1e-9) {
            return false;
        }
        const double tx = dx / len;
        const double ty = dy / len;
        tangents[k] = {tx, ty};
        left_normals[k] = {-ty, tx};
    }

    for (std::size_t k = 1u; k < seg_count; ++k) {
        const double dot_t = tangents[k - 1u].x * tangents[k].x + tangents[k - 1u].y * tangents[k].y;
        if (!std::isfinite(dot_t) || dot_t <= -0.999) {
            return false;
        }
    }

    std::vector<cad_vec2> left_rail;
    std::vector<cad_vec2> right_rail;
    left_rail.reserve(m + 4u);
    right_rail.reserve(m + 4u);

    left_rail.push_back({
        polyline[0].x + left_normals[0].x * left_offset,
        polyline[0].y + left_normals[0].y * left_offset
    });
    right_rail.push_back({
        polyline[0].x - left_normals[0].x * right_offset,
        polyline[0].y - left_normals[0].y * right_offset
    });

    for (std::size_t k = 1u; k + 1u < m; ++k) {
        const auto& n0 = left_normals[k - 1u];
        const auto& n1 = left_normals[k];
        const double dot_n = std::clamp(n0.x * n1.x + n0.y * n1.y, -1.0, 1.0);
        const double denom = 1.0 + dot_n;
        if (!std::isfinite(denom) || denom <= 1e-4) {
            return false;
        }
        const cad_vec2 bis{n0.x + n1.x, n0.y + n1.y};
        const double cos_half = std::sqrt(std::max(0.0, 0.5 * denom));
        const double cross_t =
            tangents[k - 1u].x * tangents[k].y - tangents[k - 1u].y * tangents[k].x;

        if (left_offset <= 1e-12) {
            left_rail.push_back(polyline[k]);
        } else if (cos_half < 0.25 && cross_t < 0.0) {
            left_rail.push_back({polyline[k].x + n0.x * left_offset, polyline[k].y + n0.y * left_offset});
            left_rail.push_back({polyline[k].x + n1.x * left_offset, polyline[k].y + n1.y * left_offset});
        } else {
            left_rail.push_back({
                polyline[k].x + left_offset * bis.x / denom,
                polyline[k].y + left_offset * bis.y / denom
            });
        }

        if (right_offset <= 1e-12) {
            right_rail.push_back(polyline[k]);
        } else if (cos_half < 0.25 && cross_t > 0.0) {
            right_rail.push_back({polyline[k].x - n0.x * right_offset, polyline[k].y - n0.y * right_offset});
            right_rail.push_back({polyline[k].x - n1.x * right_offset, polyline[k].y - n1.y * right_offset});
        } else {
            right_rail.push_back({
                polyline[k].x - right_offset * bis.x / denom,
                polyline[k].y - right_offset * bis.y / denom
            });
        }
    }

    const auto& n_last = left_normals[seg_count - 1u];
    left_rail.push_back({
        polyline[m - 1u].x + n_last.x * left_offset,
        polyline[m - 1u].y + n_last.y * left_offset
    });
    right_rail.push_back({
        polyline[m - 1u].x - n_last.x * right_offset,
        polyline[m - 1u].y - n_last.y * right_offset
    });

    out_ccw_loop.clear();
    out_ccw_loop.reserve(right_rail.size() + left_rail.size());
    for (const auto& pt : right_rail) {
        if (!std::isfinite(pt.x) || !std::isfinite(pt.y)) return false;
        out_ccw_loop.push_back(pt);
    }
    for (std::size_t idx = left_rail.size(); idx > 0u; --idx) {
        const auto& pt = left_rail[idx - 1u];
        if (!std::isfinite(pt.x) || !std::isfinite(pt.y)) return false;
        out_ccw_loop.push_back(pt);
    }

    const std::size_t n = out_ccw_loop.size();
    if (n < 4u) return false;

    double area_2 = 0.0;
    for (std::size_t i = 0; i < n; ++i) {
        const std::size_t next = (i + 1u == n) ? 0u : (i + 1u);
        const double ex = out_ccw_loop[next].x - out_ccw_loop[i].x;
        const double ey = out_ccw_loop[next].y - out_ccw_loop[i].y;
        const double seg_len_sq = ex * ex + ey * ey;
        if (!std::isfinite(seg_len_sq) || seg_len_sq <= 1e-18) {
            return false;
        }
        area_2 += out_ccw_loop[i].x * out_ccw_loop[next].y - out_ccw_loop[next].x * out_ccw_loop[i].y;
    }
    if (!std::isfinite(area_2) || area_2 <= 2e-12) {
        return false;
    }

    for (std::size_t i = 0; i < n; ++i) {
        const std::size_t inext = (i + 1u == n) ? 0u : (i + 1u);
        for (std::size_t j = i + 2u; j < n; ++j) {
            if (i == 0u && j + 1u == n) continue;
            const std::size_t jnext = (j + 1u == n) ? 0u : (j + 1u);
            if (segments_touch_or_intersect_2d(
                    out_ccw_loop[i].x, out_ccw_loop[i].y,
                    out_ccw_loop[inext].x, out_ccw_loop[inext].y,
                    out_ccw_loop[j].x, out_ccw_loop[j].y,
                    out_ccw_loop[jnext].x, out_ccw_loop[jnext].y,
                    1e-9)) {
                return false;
            }
        }
    }

    return true;
}

bool resolve_rib_geometry(
    const FeatureGraphRequest& request,
    const cad_feature_op& op,
    const std::vector<std::uint64_t>& loop_offsets,
    FeatureGraphRibGeometry& out_geom,
    std::string& out_error) {
    const bool open_web = (op.flags & CAD_FEATURE_RIB_FLAG_OPEN_WEB) != 0u;
    const bool side_pos = (op.flags & CAD_FEATURE_RIB_FLAG_SIDE_POSITIVE) != 0u;
    const bool side_neg = (op.flags & CAD_FEATURE_RIB_FLAG_SIDE_NEGATIVE) != 0u;

    out_geom.frame = build_feature_graph_frame(op.c, &op.b);
    out_geom.draft_deg = op.p2;
    out_geom.loops.clear();

    if (open_web) {
        const std::uint32_t loop_idx = op.profile_loop_offset;
        const std::uint32_t vert_count = request.profile_loop_counts[loop_idx];
        const double* xy = request.profile_xy + loop_offsets[loop_idx] * 2u;
        std::vector<cad_vec2> polyline;
        polyline.reserve(vert_count);
        for (std::uint32_t v = 0; v < vert_count; ++v) {
            polyline.push_back({
                xy[static_cast<std::size_t>(v) * 2u + 0u],
                xy[static_cast<std::size_t>(v) * 2u + 1u]
            });
        }
        const double left_off = side_pos ? op.p0 : (side_neg ? 0.0 : 0.5 * op.p0);
        const double right_off = side_neg ? op.p0 : (side_pos ? 0.0 : 0.5 * op.p0);
        std::vector<cad_vec2> thickened;
        if (!thicken_open_polyline_2d(polyline, left_off, right_off, thickened)) {
            out_error = "open-web rib polyline thickening failed (self-intersection or collapsed corner)";
            return false;
        }
        out_geom.loops.push_back(std::move(thickened));
        out_geom.origin = op.a;
        out_geom.height = op.p1;
    } else {
        out_geom.loops = extract_oriented_profile_loops(request, op, loop_offsets);
        if (side_pos) {
            out_geom.origin = op.a;
            out_geom.height = op.p0;
        } else if (side_neg) {
            out_geom.origin = op.a;
            out_geom.height = -op.p0;
        } else {
            out_geom.origin = {
                op.a.x - out_geom.frame.dz.x * (0.5 * op.p0),
                op.a.y - out_geom.frame.dz.y * (0.5 * op.p0),
                op.a.z - out_geom.frame.dz.z * (0.5 * op.p0)
            };
            out_geom.height = op.p0;
        }
    }
    return true;
}

static FeatureGraphStatus validate_import_mesh_op(
    const FeatureGraphRequest& request,
    std::uint32_t i,
    const cad_feature_op& op) {
    if ((op.flags & ~CAD_FEATURE_OP_FLAG_IMPORT_KEEP_NAMES) != 0u) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            op_prefix(i, op.opcode) + "unknown import_mesh flags " + std::to_string(op.flags));
    }
    if (op.target != CAD_FEATURE_OP_NO_INPUT || op.tool != CAD_FEATURE_OP_NO_INPUT) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            op_prefix(i, op.opcode) + "import_mesh does not take target or tool inputs");
    }
    if (!vec3_finite(op.a) || !vec3_finite(op.b) || !vec3_finite(op.c)) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            op_prefix(i, op.opcode) + "import_mesh requires finite origin and frame vectors");
    }
    const double b_len_sq = vec3_len_sq(op.b);
    const double c_len_sq = vec3_len_sq(op.c);
    const cad_vec3 z_dir = c_len_sq > 1e-24 ? vec3_normalize(op.c) : cad_vec3{0.0, 0.0, 1.0};
    if (b_len_sq > 1e-24) {
        const cad_vec3 x_dir = vec3_normalize(op.b);
        const double dot_xz = std::abs(vec3_dot(x_dir, z_dir));
        if (!std::isfinite(dot_xz) || dot_xz >= 1.0 - 1e-6) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(i, op.opcode) + "import_mesh x_axis must not be parallel to axis");
        }
    }
    if (!std::isfinite(op.p0) || op.p0 < 0.0 || std::floor(op.p0) != op.p0) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            op_prefix(i, op.opcode) + "import_mesh index/offset p0 must be a non-negative integer");
    }
    if (!std::isfinite(op.p1) || op.p1 <= 1e-12) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            op_prefix(i, op.opcode) + "import_mesh scale p1 must be finite and positive");
    }
    if (request.import_shapes != nullptr && request.import_shape_count > 0u) {
        const auto shape_idx = static_cast<std::uint64_t>(op.p0);
        if (shape_idx >= static_cast<std::uint64_t>(request.import_shape_count)) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(i, op.opcode) + "import_mesh shape index p0 out of range");
        }
        if (op.p2 != 0.0 || op.p3 != 0.0 || op.profile_loop_offset != 0u || op.profile_loop_count != 0u) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(i, op.opcode) + "import_mesh shape mode requires p2, p3, and profile loop fields to be zero");
        }
        if (request.import_shapes[shape_idx].shape == 0u) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_HANDLE,
                op_prefix(i, op.opcode) + "import_mesh shape handle must not be zero");
        }
        return FeatureGraphStatus::success();
    }
    if (!std::isfinite(op.p2) || op.p2 < 0.0 || std::floor(op.p2) != op.p2) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            op_prefix(i, op.opcode) + "import_mesh index_offset p2 must be a non-negative integer");
    }
    const auto xyz_offset = static_cast<std::uint64_t>(op.p0);
    const auto index_offset = static_cast<std::uint64_t>(op.p2);
    const std::uint32_t vertex_count = op.profile_loop_offset;
    const std::uint32_t index_count = op.profile_loop_count;
    if (request.input_mesh_xyz == nullptr || request.input_mesh_indices == nullptr ||
        (xyz_offset % 3ull) != 0ull || vertex_count < 4u || index_count < 12u || (index_count % 3u) != 0u) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            op_prefix(i, op.opcode) + "import_mesh slice requires a valid closed triangle mesh");
    }
    const std::uint64_t xyz_end = xyz_offset + static_cast<std::uint64_t>(vertex_count) * 3ull;
    const std::uint64_t idx_end = index_offset + static_cast<std::uint64_t>(index_count);
    if (xyz_end > static_cast<std::uint64_t>(request.input_mesh_xyz_count) ||
        idx_end > static_cast<std::uint64_t>(request.input_mesh_index_count)) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            op_prefix(i, op.opcode) + "import_mesh slice exceeds mesh buffer bounds");
    }
    for (std::uint64_t k = xyz_offset; k < xyz_end; ++k) {
        if (!std::isfinite(request.input_mesh_xyz[k])) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(i, op.opcode) + "import_mesh contains non-finite vertex coordinates");
        }
    }
    for (std::uint64_t k = index_offset; k < idx_end; ++k) {
        if (request.input_mesh_indices[k] >= vertex_count) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(i, op.opcode) + "import_mesh triangle index out of range");
        }
    }
    return FeatureGraphStatus::success();
}

static FeatureGraphStatus validate_split_op(
    std::uint32_t i,
    const cad_feature_op& op) {
    if ((op.flags & ~kFeatureSplitValidFlags) != 0u) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            op_prefix(i, op.opcode) + "unknown split flags " + std::to_string(op.flags));
    }
    const double normal_len_sq = vec3_len_sq(op.b);
    if (!vec3_finite(op.a) || !vec3_finite(op.b) ||
        !std::isfinite(normal_len_sq) || normal_len_sq <= 1e-24) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            op_prefix(i, op.opcode) + "split requires finite plane origin and nonzero normal");
    }
    const cad_vec3 unit_n = vec3_normalize(op.b);
    const double plane_offset = vec3_dot(op.a, unit_n);
    if (!std::isfinite(plane_offset)) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            op_prefix(i, op.opcode) + "split plane offset overflows finite bounds");
    }
    return FeatureGraphStatus::success();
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
    if (request.profile_loop_z_count > 0 && request.profile_loop_z == nullptr) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            "profile_loop_z must not be null when profile_loop_z_count > 0");
    }
    if (request.profile_loop_z_count > 0 && request.profile_loop_z_count != request.profile_loop_count) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            "profile_loop_z_count must be 0 or equal to profile_loop_count");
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
    if (request.path_xyz_count > 0 && request.path_xyz == nullptr) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            "path_xyz must not be null when path_xyz_count > 0");
    }
    if (request.import_shape_count > 0 && request.import_shapes == nullptr) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            "import_shapes must not be null when import_shape_count > 0");
    }
    if ((request.path_xyz_count % 3u) != 0u) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            "path_xyz_count must be divisible by 3 (x, y, z triples)");
    }

    const std::uint64_t available_verts = static_cast<std::uint64_t>(request.profile_xy_count) / 2u;
    if (static_cast<std::uint64_t>(request.profile_loop_count) > available_verts / 2u) {
        return FeatureGraphStatus::error(
            CAD_ERROR_INVALID_ARGUMENT,
            "profile_xy buffer too small for profile_loop_count");
    }

    std::vector<std::uint64_t> loop_offsets;
    loop_offsets.reserve(request.profile_loop_count);
    std::uint64_t total_profile_verts = 0;
    for (std::uint32_t k = 0; k < request.profile_loop_count; ++k) {
        const std::uint32_t n = request.profile_loop_counts[k];
        if (n < 2u) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                "profile loop " + std::to_string(k) + " requires at least 2 vertices (got " +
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

    // The path points [p0, p0 + p1) of a sweep, or of a loft along a spine.
    auto validate_path_range = [&](std::uint32_t i, const cad_feature_op& op, std::uint32_t min_pts)
        -> FeatureGraphStatus {
        const std::string label = op.opcode == CAD_FEATURE_OP_LOFT ? "loft spine" : "sweep path";
        if (!std::isfinite(op.p0) || std::floor(op.p0) != op.p0 || op.p0 < 0.0 ||
            !std::isfinite(op.p1) || std::floor(op.p1) != op.p1 ||
            op.p1 < static_cast<double>(min_pts) ||
            op.p1 > static_cast<double>(kMaxFeatureSweepPathPoints)) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(i, op.opcode) + label + " requires integer offset >= 0 and point count in [" +
                    std::to_string(min_pts) + ", " + std::to_string(kMaxFeatureSweepPathPoints) + "]");
        }
        const std::uint64_t avail_path_pts = static_cast<std::uint64_t>(request.path_xyz_count) / 3u;
        if (request.path_xyz == nullptr || op.p0 + op.p1 > static_cast<double>(avail_path_pts)) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(i, op.opcode) + label + " range [" + std::to_string(static_cast<std::uint64_t>(op.p0)) +
                    ", " + std::to_string(op.p0 + op.p1) + ") exceeds available path_xyz points " +
                    std::to_string(avail_path_pts));
        }
        const auto pts = extract_sweep_path_points(request, op);
        for (std::size_t k = 0; k < pts.size(); ++k) {
            if (!vec3_finite(pts[k])) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + label + " point " + std::to_string(k) + " is non-finite");
            }
        }
        return FeatureGraphStatus::success();
    };

    auto validate_radius_law = [&](std::uint32_t i, const cad_feature_op& op) -> FeatureGraphStatus {
        const auto fail = [&](const char* message) {
            return FeatureGraphStatus::error(CAD_ERROR_INVALID_ARGUMENT, op_prefix(i, op.opcode) + message);
        };
        if (op.profile_loop_count != 1u || op.profile_loop_offset >= request.profile_loop_count) {
            return fail("a variable fillet needs one profile loop with its radius law");
        }
        const auto law = extract_fillet_radius_law(request, op, loop_offsets);
        for (std::size_t k = 0; k < law.size(); ++k) {
            if (!std::isfinite(law[k].y) || !(law[k].y > 0.0)) return fail("fillet radii must be finite and positive");
            if (!std::isfinite(law[k].x) || (k > 0 && !(law[k].x - law[k - 1u].x > 1e-6))) {
                return fail("fillet radius positions must rise from 0 to 1");
            }
        }
        if (law.front().x != 0.0 || law.back().x != 1.0) return fail("fillet radius positions must rise from 0 to 1");
        return FeatureGraphStatus::success();
    };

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
        if (outer_count < 3u) {
            return FeatureGraphStatus::error(
                CAD_ERROR_INVALID_ARGUMENT,
                op_prefix(i, op.opcode) + "closed profile loop 0 requires at least 3 vertices (got " +
                    std::to_string(outer_count) + ")");
        }
        const double* outer_xy = request.profile_xy + loop_offsets[outer_idx] * 2u;
        double outer_abs_area = 0.0;
        double total_hole_abs_area = 0.0;

        for (std::uint32_t l = 0; l < op.profile_loop_count; ++l) {
            const std::uint32_t loop_idx = op.profile_loop_offset + l;
            const std::uint32_t count = request.profile_loop_counts[loop_idx];
            if (count < 3u) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "closed profile loop " + std::to_string(l) +
                        " requires at least 3 vertices (got " + std::to_string(count) + ")");
            }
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
                if (loops_touch_or_intersect_2d(xy, count, outer_xy, outer_count, 1e-9)) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "hole loop " + std::to_string(l) +
                            " touches or intersects outer profile");
                }
                for (std::uint32_t prev = 1u; prev < l; ++prev) {
                    const std::uint32_t prev_idx = op.profile_loop_offset + prev;
                    const std::uint32_t prev_count = request.profile_loop_counts[prev_idx];
                    const double* prev_xy = request.profile_xy + loop_offsets[prev_idx] * 2u;
                    if (loops_touch_or_intersect_2d(xy, count, prev_xy, prev_count, 1e-9)) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "hole loops " + std::to_string(prev) +
                                " and " + std::to_string(l) + " touch or overlap");
                    }
                    if (point_strictly_inside_polygon_2d(xy[0], xy[1], prev_xy, prev_count) ||
                        point_strictly_inside_polygon_2d(prev_xy[0], prev_xy[1], xy, count)) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "hole loops " + std::to_string(prev) +
                                " and " + std::to_string(l) + " must not be nested");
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
                op.b.x <= 0.0 || op.b.y <= 0.0 || op.b.z <= 0.0 ||
                !std::isfinite(op.a.x + op.b.x) ||
                !std::isfinite(op.a.y + op.b.y) ||
                !std::isfinite(op.a.z + op.b.z)) {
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
            const cad_vec3 dz = vec3_normalize(op.b);
            const cad_vec3 p_start{op.a.x + dz.x * op.p0, op.a.y + dz.y * op.p0, op.a.z + dz.z * op.p0};
            const cad_vec3 p_end{op.a.x + dz.x * op.p1, op.a.y + dz.y * op.p1, op.a.z + dz.z * op.p1};
            if (!vec3_finite(p_start) || !vec3_finite(p_end) ||
                !std::isfinite(p_start.x + op.p2) || !std::isfinite(p_start.x - op.p2) ||
                !std::isfinite(p_start.y + op.p2) || !std::isfinite(p_start.y - op.p2) ||
                !std::isfinite(p_start.z + op.p2) || !std::isfinite(p_start.z - op.p2) ||
                !std::isfinite(p_end.x + op.p2) || !std::isfinite(p_end.x - op.p2) ||
                !std::isfinite(p_end.y + op.p2) || !std::isfinite(p_end.y - op.p2) ||
                !std::isfinite(p_end.z + op.p2) || !std::isfinite(p_end.z - op.p2)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "cylinder coordinates overflow finite bounds");
            }
            break;
        }

        case CAD_FEATURE_OP_HOLE: {
            auto st = require_input(i, op.opcode, op.target, "target");
            if (!st.ok()) return st;
            if ((op.flags & ~kFeatureHoleValidFlags) != 0u) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "unknown hole flags " + std::to_string(op.flags));
            }
            const bool is_cbore = (op.flags & CAD_FEATURE_HOLE_FLAG_COUNTERBORE) != 0u;
            const bool is_csink = (op.flags & CAD_FEATURE_HOLE_FLAG_COUNTERSINK) != 0u;
            if (is_cbore && is_csink) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "hole cannot specify both counterbore and countersink");
            }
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
            double max_radius = op.p2;
            if (is_cbore) {
                if (!std::isfinite(op.p3) || op.p3 <= op.p2) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "counterbore radius must be finite and greater than bore radius");
                }
                if (!vec3_finite(op.c) || op.c.x <= 0.0 || op.c.y < 0.0) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "counterbore requires positive depth and non-negative entry margin");
                }
                const double total_recess = op.c.y + op.c.x;
                if (!std::isfinite(total_recess) || total_recess >= span - 1e-9) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "counterbore depth must be shallower than total hole span");
                }
                max_radius = op.p3;
            } else if (is_csink) {
                constexpr double kPi = 3.14159265358979323846;
                if (!std::isfinite(op.p3) || op.p3 <= op.p2) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "countersink radius must be finite and greater than bore radius");
                }
                if (!vec3_finite(op.c) || op.c.x <= 0.0 || op.c.x >= 180.0 || op.c.y < 0.0) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) +
                            "countersink requires angle in (0, 180) degrees and non-negative entry margin");
                }
                const double half_rad = (op.c.x * 0.5) * (kPi / 180.0);
                const double tan_half = std::tan(half_rad);
                if (!std::isfinite(tan_half) || tan_half <= 1e-12) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "countersink angle is degenerate");
                }
                const double h_cone = (op.p3 - op.p2) / tan_half;
                const double total_sink = op.c.y + h_cone;
                if (!std::isfinite(h_cone) || h_cone <= 0.0 ||
                    !std::isfinite(total_sink) || total_sink >= span - 1e-9) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "countersink depth must be shallower than total hole span");
                }
                max_radius = op.p3;
            }
            const cad_vec3 dz = vec3_normalize(op.b);
            const cad_vec3 p_start{op.a.x + dz.x * op.p0, op.a.y + dz.y * op.p0, op.a.z + dz.z * op.p0};
            const cad_vec3 p_end{op.a.x + dz.x * op.p1, op.a.y + dz.y * op.p1, op.a.z + dz.z * op.p1};
            if (!vec3_finite(p_start) || !vec3_finite(p_end) ||
                !std::isfinite(p_start.x + max_radius) || !std::isfinite(p_start.x - max_radius) ||
                !std::isfinite(p_start.y + max_radius) || !std::isfinite(p_start.y - max_radius) ||
                !std::isfinite(p_start.z + max_radius) || !std::isfinite(p_start.z - max_radius) ||
                !std::isfinite(p_end.x + max_radius) || !std::isfinite(p_end.x - max_radius) ||
                !std::isfinite(p_end.y + max_radius) || !std::isfinite(p_end.y - max_radius) ||
                !std::isfinite(p_end.z + max_radius) || !std::isfinite(p_end.z - max_radius)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "hole coordinates overflow finite bounds");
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
            if (!vec3_finite(op.a) || !std::isfinite(op.p0) || op.p0 <= 0.0 ||
                !std::isfinite(op.a.x + op.p0) || !std::isfinite(op.a.x - op.p0) ||
                !std::isfinite(op.a.y + op.p0) || !std::isfinite(op.a.y - op.p0) ||
                !std::isfinite(op.a.z + op.p0) || !std::isfinite(op.a.z - op.p0)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "sphere requires finite center and positive radius");
            }
            break;

        case CAD_FEATURE_OP_FILLET:
        case CAD_FEATURE_OP_CHAMFER: {
            auto st = require_input(i, op.opcode, op.target, "target");
            if (!st.ok()) return st;
            std::uint32_t select_flags = op.flags;
            const std::uint32_t fillet_mode = op.opcode == CAD_FEATURE_OP_FILLET
                ? op.flags & (CAD_FEATURE_FILLET_FLAG_VARIABLE | CAD_FEATURE_FILLET_FLAG_FULL_ROUND)
                : 0u;
            if (fillet_mode != 0u) {
                select_flags &= ~fillet_mode;
                if (op.p0 != 0.0) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "a variable or full-round fillet takes no radius p0");
                }
            } else if (!std::isfinite(op.p0) || op.p0 <= 0.0) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "edge finish amount must be finite and positive");
            }
            if (!std::isfinite(op.p1) || op.p1 < 0.0 || std::floor(op.p1) != op.p1) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "edge finish expected_count must be a non-negative integer");
            }
            if (fillet_mode == CAD_FEATURE_FILLET_FLAG_VARIABLE) {
                const auto st_law = validate_radius_law(i, op);
                if (!st_law.ok()) return st_law;
            } else if (fillet_mode != 0u) {
                const std::size_t faces = i < request.tag_fields.size() ? request.tag_fields[i].size() : 0u;
                // Mesh backends get no tags, so the ops they skip may come without their faces.
                if (op.flags != CAD_FEATURE_FILLET_FLAG_FULL_ROUND || op.p1 != 0.0 ||
                    (!request.tag_fields.empty() && faces != 1u && faces != 3u)) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "a full-round fillet names its center face, or that and two side faces");
                }
                break;
            }
            if ((select_flags & ~kFeatureEdgeSelectValidFlags) != 0u) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "unknown edge selector flags " + std::to_string(op.flags));
            }
            if (!vec3_finite(op.a)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "edge selector reference axis must be finite");
            }
            const double axis_len_sq = vec3_len_sq(op.a);
            if (!std::isfinite(axis_len_sq) || (axis_len_sq > 0.0 && axis_len_sq <= 1e-24)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "edge selector reference axis magnitude must be > 1e-12 when nonzero");
            }
            if ((op.flags & CAD_FEATURE_EDGE_SELECT_FEATURE_TAG) != 0u) {
                st = require_input(i, op.opcode, op.tool, "feature_tag");
                if (!st.ok()) return st;
                if (!request.feature_tags.empty()) {
                    const auto tag_idx = static_cast<std::size_t>(op.tool);
                    if (tag_idx >= request.feature_tags.size() || request.feature_tags[tag_idx].empty()) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "feature_tag op " + std::to_string(op.tool) +
                                " has an empty feature tag");
                    }
                }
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
            if (!std::isfinite(op.p1) || std::abs(op.p1) >= kMaxFeatureDraftAngleDeg) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "extrude draft angle must be finite and in (-85, 85) degrees");
            }
            auto st = validate_profile_loops(i, op, false);
            if (!st.ok()) return st;
            const auto frame = build_feature_graph_frame(op.c, &op.b);
            const cad_vec3 extrude_end{
                op.a.x + frame.dz.x * op.p0,
                op.a.y + frame.dz.y * op.p0,
                op.a.z + frame.dz.z * op.p0
            };
            if (!vec3_finite(extrude_end)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "extrude coordinates overflow finite bounds");
            }
            if (std::abs(op.p1) > 1e-12) {
                constexpr double kPi = 3.14159265358979323846;
                const auto loops = extract_oriented_profile_loops(request, op, loop_offsets);
                const double signed_offset = -std::abs(op.p0) * std::tan(op.p1 * (kPi / 180.0));
                if (!std::isfinite(signed_offset)) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "extrude draft offset overflow");
                }
                std::vector<std::vector<double>> flat_top_loops;
                flat_top_loops.reserve(loops.size());
                double top_outer_abs_area = 0.0;
                double top_holes_abs_area = 0.0;
                for (std::size_t l = 0; l < loops.size(); ++l) {
                    std::vector<cad_vec2> top_loop;
                    if (!offset_polygon_loop_2d(loops[l], signed_offset, top_loop)) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "extrude draft angle collapses or self-intersects profile loop " +
                                std::to_string(l));
                    }
                    std::vector<double> flat;
                    flat.reserve(top_loop.size() * 2u);
                    for (const auto& pt : top_loop) {
                        flat.push_back(pt.x);
                        flat.push_back(pt.y);
                        const cad_vec3 p1_3d{
                            op.a.x + pt.x * frame.dx.x + pt.y * frame.dy.x + op.p0 * frame.dz.x,
                            op.a.y + pt.x * frame.dx.y + pt.y * frame.dy.y + op.p0 * frame.dz.y,
                            op.a.z + pt.x * frame.dx.z + pt.y * frame.dy.z + op.p0 * frame.dz.z
                        };
                        if (!vec3_finite(p1_3d)) {
                            return FeatureGraphStatus::error(
                                CAD_ERROR_INVALID_ARGUMENT,
                                op_prefix(i, op.opcode) + "drafted extrude coordinates overflow finite bounds");
                        }
                    }
                    const double area = signed_area_2d(flat.data(), static_cast<std::uint32_t>(top_loop.size()));
                    if (l == 0u) {
                        top_outer_abs_area = std::abs(area);
                    } else {
                        top_holes_abs_area += std::abs(area);
                        const auto outer_cnt = static_cast<std::uint32_t>(flat_top_loops[0].size() / 2u);
                        const auto hole_cnt = static_cast<std::uint32_t>(top_loop.size());
                        for (const auto& hpt : top_loop) {
                            if (!point_strictly_inside_polygon_2d(
                                    hpt.x, hpt.y, flat_top_loops[0].data(), outer_cnt)) {
                                return FeatureGraphStatus::error(
                                    CAD_ERROR_INVALID_ARGUMENT,
                                    op_prefix(i, op.opcode) + "extrude draft causes hole loop " + std::to_string(l) +
                                        " to exit outer profile");
                            }
                        }
                        if (loops_touch_or_intersect_2d(
                                flat.data(), hole_cnt, flat_top_loops[0].data(), outer_cnt, 1e-9)) {
                            return FeatureGraphStatus::error(
                                CAD_ERROR_INVALID_ARGUMENT,
                                op_prefix(i, op.opcode) + "extrude draft causes hole loop " + std::to_string(l) +
                                    " to touch or intersect outer profile");
                        }
                        for (std::size_t prev = 1u; prev < l; ++prev) {
                            const auto prev_cnt = static_cast<std::uint32_t>(flat_top_loops[prev].size() / 2u);
                            if (loops_touch_or_intersect_2d(
                                    flat.data(), hole_cnt, flat_top_loops[prev].data(), prev_cnt, 1e-9)) {
                                return FeatureGraphStatus::error(
                                    CAD_ERROR_INVALID_ARGUMENT,
                                    op_prefix(i, op.opcode) + "extrude draft causes hole loops " +
                                        std::to_string(prev) + " and " + std::to_string(l) + " to overlap");
                            }
                        }
                    }
                    flat_top_loops.push_back(std::move(flat));
                }
                if (loops.size() > 1u && top_holes_abs_area >= top_outer_abs_area - 1e-12) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "extrude draft causes hole loops to exceed outer profile area");
                }
            }
            for (std::uint32_t l = 0; l < op.profile_loop_count; ++l) {
                const std::uint32_t loop_idx = op.profile_loop_offset + l;
                const std::uint32_t count = request.profile_loop_counts[loop_idx];
                const double* xy = request.profile_xy + loop_offsets[loop_idx] * 2u;
                for (std::uint32_t v = 0; v < count; ++v) {
                    const double u = xy[static_cast<std::size_t>(v) * 2u + 0u];
                    const double w = xy[static_cast<std::size_t>(v) * 2u + 1u];
                    const cad_vec3 p0_3d{
                        op.a.x + u * frame.dx.x + w * frame.dy.x,
                        op.a.y + u * frame.dx.y + w * frame.dy.y,
                        op.a.z + u * frame.dx.z + w * frame.dy.z
                    };
                    const cad_vec3 p1_3d{
                        p0_3d.x + frame.dz.x * op.p0,
                        p0_3d.y + frame.dz.y * op.p0,
                        p0_3d.z + frame.dz.z * op.p0
                    };
                    if (!vec3_finite(p0_3d) || !vec3_finite(p1_3d)) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "extrude profile coordinates overflow finite bounds");
                    }
                }
            }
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
            const cad_vec3* opt_x = (len_sq_c > 1e-24) ? &op.c : nullptr;
            const auto frame = build_feature_graph_frame(op.b, opt_x);
            for (std::uint32_t l = 0; l < op.profile_loop_count; ++l) {
                const std::uint32_t loop_idx = op.profile_loop_offset + l;
                const std::uint32_t count = request.profile_loop_counts[loop_idx];
                const double* xy = request.profile_xy + loop_offsets[loop_idx] * 2u;
                for (std::uint32_t v = 0; v < count; ++v) {
                    const double r = xy[static_cast<std::size_t>(v) * 2u + 0u];
                    const double z = xy[static_cast<std::size_t>(v) * 2u + 1u];
                    const cad_vec3 p_pos{
                        op.a.x + r * frame.dx.x + z * frame.dz.x,
                        op.a.y + r * frame.dx.y + z * frame.dz.y,
                        op.a.z + r * frame.dx.z + z * frame.dz.z
                    };
                    const cad_vec3 p_neg{
                        op.a.x - r * frame.dx.x + z * frame.dz.x,
                        op.a.y - r * frame.dx.y + z * frame.dz.y,
                        op.a.z - r * frame.dx.z + z * frame.dz.z
                    };
                    if (!vec3_finite(p_pos) || !vec3_finite(p_neg)) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "revolve profile coordinates overflow finite bounds");
                    }
                }
            }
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
            const double max_k = static_cast<double>(count1 - 1ull);
            const double max_j = static_cast<double>(count2 - 1ull);
            const cad_vec3 step1_max{op.a.x * max_k, op.a.y * max_k, op.a.z * max_k};
            const cad_vec3 step2_max{op.b.x * max_j, op.b.y * max_j, op.b.z * max_j};
            const cad_vec3 corner1{op.c.x + step1_max.x, op.c.y + step1_max.y, op.c.z + step1_max.z};
            const cad_vec3 corner2{op.c.x + step2_max.x, op.c.y + step2_max.y, op.c.z + step2_max.z};
            const cad_vec3 corner12{
                op.c.x + step1_max.x + step2_max.x,
                op.c.y + step1_max.y + step2_max.y,
                op.c.z + step1_max.z + step2_max.z
            };
            if (!vec3_finite(step1_max) || !vec3_finite(step2_max) ||
                !vec3_finite(corner1) || !vec3_finite(corner2) || !vec3_finite(corner12)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "linear pattern instance translation overflows finite bounds");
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
            const double origin_bound =
                std::abs(op.a.x) + std::abs(op.a.y) + std::abs(op.a.z) + op.p3;
            if (!std::isfinite(origin_bound) || !std::isfinite(origin_bound * 2.0)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "circular pattern origin/radius overflows finite bounds");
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

        case CAD_FEATURE_OP_MESH_INPUT: {
            if (request.input_mesh_xyz == nullptr || request.input_mesh_indices == nullptr ||
                (request.input_mesh_xyz_count % 3u) != 0u || (request.input_mesh_index_count % 3u) != 0u ||
                request.input_mesh_xyz_count < 12u || request.input_mesh_index_count < 12u) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "mesh_input requires non-empty finite triangle mesh buffers");
            }
            const std::uint32_t vert_count = request.input_mesh_xyz_count / 3u;
            for (std::uint32_t k = 0; k < request.input_mesh_xyz_count; ++k) {
                if (!std::isfinite(request.input_mesh_xyz[k])) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "mesh_input contains non-finite vertex coordinates");
                }
            }
            for (std::uint32_t k = 0; k < request.input_mesh_index_count; ++k) {
                if (request.input_mesh_indices[k] >= vert_count) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "mesh_input triangle index out of range");
                }
            }
            break;
        }

        case CAD_FEATURE_OP_LOFT: {
            if ((op.flags & ~kFeatureLoftValidFlags) != 0u) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "unknown loft flags " + std::to_string(op.flags));
            }
            const double len_sq_b = vec3_len_sq(op.b);
            const double len_sq_c = vec3_len_sq(op.c);
            if (!vec3_finite(op.a) || !vec3_finite(op.b) || !vec3_finite(op.c) ||
                !std::isfinite(len_sq_b) || len_sq_b <= 1e-24 ||
                !std::isfinite(len_sq_c) || len_sq_c <= 1e-24) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "loft requires finite origin and nonzero x/z axes");
            }
            const double dot = vec3_dot(op.b, op.c) / (std::sqrt(len_sq_b) * std::sqrt(len_sq_c));
            if (!std::isfinite(dot) || std::abs(dot) >= 1e-6) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "loft x and z axes must be perpendicular");
            }
            if (op.profile_loop_count < 2u || op.profile_loop_count > kMaxFeatureLoftSections) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "loft requires between 2 and " +
                        std::to_string(kMaxFeatureLoftSections) + " section loops");
            }
            const std::uint64_t end_loop =
                static_cast<std::uint64_t>(op.profile_loop_offset) +
                static_cast<std::uint64_t>(op.profile_loop_count);
            if (end_loop > static_cast<std::uint64_t>(request.profile_loop_count)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "loft section loop range [" +
                        std::to_string(op.profile_loop_offset) + ", " + std::to_string(end_loop) +
                        ") exceeds profile_loop_count " + std::to_string(request.profile_loop_count));
            }
            if (request.profile_loop_z == nullptr ||
                end_loop > static_cast<std::uint64_t>(request.profile_loop_z_count)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "loft requires per-section station heights in profile_loop_z");
            }
            const auto stations = resolve_loft_stations(request, op);
            for (double z : stations) {
                if (!std::isfinite(z)) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "loft station heights must be finite");
                }
            }
            bool inc = true;
            bool dec = true;
            for (std::size_t k = 0; k + 1u < stations.size(); ++k) {
                const double dz = stations[k + 1u] - stations[k];
                if (!std::isfinite(dz)) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "loft station delta overflow");
                }
                if (!(dz > 1e-9)) inc = false;
                if (!(dz < -1e-9)) dec = false;
            }
            if (!inc && !dec) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "loft station heights must be strictly monotonic");
            }
            if ((op.flags & CAD_FEATURE_OP_FLAG_LOFT_SPINE) != 0u) {
                if ((op.flags & CAD_FEATURE_OP_FLAG_LOFT_RULED) != 0u) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT, op_prefix(i, op.opcode) + "a loft along a spine cannot be ruled");
                }
                const auto st = validate_path_range(i, op, 2u);
                if (!st.ok()) return st;
                const auto pts = extract_sweep_path_points(request, op);
                for (std::size_t k = 0; k + 1u < pts.size(); ++k) {
                    const cad_vec3 step{
                        pts[k + 1u].x - pts[k].x, pts[k + 1u].y - pts[k].y, pts[k + 1u].z - pts[k].z};
                    if (!(vec3_len_sq(step) > 1e-18)) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "loft spine has duplicate consecutive points");
                    }
                }
            }

            const auto frame = build_feature_graph_frame(op.c, &op.b);
            for (std::uint32_t l = 0; l < op.profile_loop_count; ++l) {
                const std::uint32_t loop_idx = op.profile_loop_offset + l;
                const std::uint32_t count = request.profile_loop_counts[loop_idx];
                if (count < 3u) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "loft section " + std::to_string(l) +
                            " requires at least 3 vertices (got " + std::to_string(count) + ")");
                }
                const double* xy = request.profile_xy + loop_offsets[loop_idx] * 2u;
                for (std::uint32_t v = 0; v < count; ++v) {
                    const double u = xy[static_cast<std::size_t>(v) * 2u + 0u];
                    const double w = xy[static_cast<std::size_t>(v) * 2u + 1u];
                    if (!std::isfinite(u) || !std::isfinite(w)) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "loft section " + std::to_string(l) +
                                " contains non-finite vertex coordinates");
                    }
                    const cad_vec3 p3d{
                        op.a.x + u * frame.dx.x + w * frame.dy.x + stations[l] * frame.dz.x,
                        op.a.y + u * frame.dx.y + w * frame.dy.y + stations[l] * frame.dz.y,
                        op.a.z + u * frame.dx.z + w * frame.dy.z + stations[l] * frame.dz.z
                    };
                    if (!vec3_finite(p3d)) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "loft section " + std::to_string(l) +
                                " coordinates overflow finite bounds");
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
                            op_prefix(i, op.opcode) + "loft section " + std::to_string(l) +
                                " has duplicate or zero-length consecutive vertices");
                    }
                }
                const double area = signed_area_2d(xy, count);
                if (!std::isfinite(area) || std::abs(area) <= 1e-12) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "loft section " + std::to_string(l) +
                            " has zero or degenerate area");
                }
            }
            break;
        }

        case CAD_FEATURE_OP_SWEEP: {
            if ((op.flags & ~kFeatureSweepValidFlags) != 0u) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "unknown sweep flags " + std::to_string(op.flags));
            }
            const bool closed = (op.flags & CAD_FEATURE_OP_FLAG_SWEEP_CLOSED) != 0u;
            auto st = validate_path_range(i, op, closed ? 3u : 2u);
            if (!st.ok()) return st;

            st = validate_profile_loops(i, op, false);
            if (!st.ok()) return st;

            const auto pts = extract_sweep_path_points(request, op);
            const std::size_t seg_count = closed ? pts.size() : (pts.size() - 1u);
            std::vector<cad_vec3> tangents;
            tangents.reserve(seg_count);
            for (std::size_t k = 0; k < seg_count; ++k) {
                const std::size_t kn = (k + 1u == pts.size()) ? 0u : (k + 1u);
                const cad_vec3 diff{
                    pts[kn].x - pts[k].x,
                    pts[kn].y - pts[k].y,
                    pts[kn].z - pts[k].z
                };
                const double len_sq = vec3_len_sq(diff);
                if (!vec3_finite(diff) || !std::isfinite(len_sq) || len_sq <= 1e-18) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "sweep path segment " + std::to_string(k) +
                            " is degenerate or zero-length");
                }
                tangents.push_back(vec3_normalize(diff));
            }
            const std::size_t corner_count = closed ? seg_count : (seg_count - 1u);
            for (std::size_t k = 0; k < corner_count; ++k) {
                const std::size_t kn = (k + 1u == seg_count) ? 0u : (k + 1u);
                const double d = vec3_dot(tangents[k], tangents[kn]);
                if (!std::isfinite(d) || d <= -0.999) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "sweep path folds back 180 degrees at corner " + std::to_string(k));
                }
            }

            const bool lock_axis = (op.flags & CAD_FEATURE_OP_FLAG_SWEEP_LOCK_AXIS) != 0u;
            if (lock_axis) {
                const double axis_len_sq = vec3_len_sq(op.b);
                if (!vec3_finite(op.b) || !vec3_finite(op.c) ||
                    !std::isfinite(axis_len_sq) || axis_len_sq <= 1e-24) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) +
                            "axis-locked sweep requires finite axis origin (c) and nonzero axis direction (b)");
                }
                const cad_vec3 unit_u = vec3_normalize(op.b);
                for (std::size_t k = 0; k < pts.size(); ++k) {
                    const cad_vec3 rel{pts[k].x - op.c.x, pts[k].y - op.c.y, pts[k].z - op.c.z};
                    const double ax = vec3_dot(rel, unit_u);
                    const cad_vec3 rad{
                        rel.x - unit_u.x * ax,
                        rel.y - unit_u.y * ax,
                        rel.z - unit_u.z * ax
                    };
                    const double rad_sq = vec3_len_sq(rad);
                    if (!std::isfinite(rad_sq) || rad_sq <= 1e-18) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "axis-locked sweep point " + std::to_string(k) +
                                " lies on the lock axis");
                    }
                    const cad_vec3 r_hat = vec3_normalize(rad);
                    const std::size_t seg_idx = (k < tangents.size()) ? k : (tangents.size() - 1u);
                    const double det_val = vec3_dot(vec3_cross(r_hat, unit_u), tangents[seg_idx]);
                    if (!std::isfinite(det_val) || std::abs(det_val) <= 1e-4) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "axis-locked sweep tangent at point " + std::to_string(k) +
                                " is coplanar with the meridian plane");
                    }
                }
            } else {
                if (!vec3_finite(op.a)) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "sweep X-axis hint must be finite");
                }
                const double hint_len_sq = vec3_len_sq(op.a);
                if (!std::isfinite(hint_len_sq) || (hint_len_sq > 0.0 && hint_len_sq <= 1e-24)) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "sweep X-axis hint magnitude must be > 1e-12 when nonzero");
                }
                if (hint_len_sq > 1e-24) {
                    const cad_vec3 unit_hint = vec3_normalize(op.a);
                    const double dot_ht = vec3_dot(unit_hint, tangents[0]);
                    if (!std::isfinite(dot_ht) || std::abs(dot_ht) >= 1.0 - 1e-6) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "sweep X-axis hint must not be parallel to initial tangent");
                    }
                }
            }

            const auto frames = compute_sweep_frames_for_op(pts, op);
            const std::uint32_t outer_idx = op.profile_loop_offset;
            const std::uint32_t outer_count = request.profile_loop_counts[outer_idx];
            const double* outer_xy = request.profile_xy + loop_offsets[outer_idx] * 2u;
            for (const auto& fr : frames) {
                if (!vec3_finite(fr.origin) || !vec3_finite(fr.x_axis) || !vec3_finite(fr.y_axis)) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "sweep frame overflow");
                }
                for (std::uint32_t v = 0; v < outer_count; ++v) {
                    const double u = outer_xy[static_cast<std::size_t>(v) * 2u + 0u];
                    const double w = outer_xy[static_cast<std::size_t>(v) * 2u + 1u];
                    const cad_vec3 p3d{
                        fr.origin.x + u * fr.x_axis.x + w * fr.y_axis.x,
                        fr.origin.y + u * fr.x_axis.y + w * fr.y_axis.y,
                        fr.origin.z + u * fr.x_axis.z + w * fr.y_axis.z
                    };
                    if (!vec3_finite(p3d)) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "sweep coordinates overflow finite bounds");
                    }
                }
            }
            break;
        }

        case CAD_FEATURE_OP_SHELL: {
            auto st = require_input(i, op.opcode, op.target, "target");
            if (!st.ok()) return st;
            if (!std::isfinite(op.p0) || op.p0 <= 1e-9) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "shell wall thickness must be finite and positive");
            }
            if ((op.flags & ~kFeatureShellValidFlags) != 0u) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "unknown shell flags " + std::to_string(op.flags));
            }
            if (!vec3_finite(op.a) || !vec3_finite(op.b)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "shell reference axes must be finite");
            }
            const double len_sq_a = vec3_len_sq(op.a);
            const double len_sq_b = vec3_len_sq(op.b);
            if (!std::isfinite(len_sq_a) || (len_sq_a > 0.0 && len_sq_a <= 1e-24)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "shell reference Z-axis magnitude must be > 1e-12 when nonzero");
            }
            if (!std::isfinite(len_sq_b) || (len_sq_b > 0.0 && len_sq_b <= 1e-24)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "shell reference X-axis magnitude must be > 1e-12 when nonzero");
            }
            if (len_sq_b > 1e-24) {
                const cad_vec3 z_ref = (len_sq_a > 1e-24) ? vec3_normalize(op.a) : cad_vec3{0.0, 0.0, 1.0};
                const cad_vec3 x_ref = vec3_normalize(op.b);
                const double dot_xz = vec3_dot(z_ref, x_ref);
                if (!std::isfinite(dot_xz) || std::abs(dot_xz) >= 1e-6) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "shell reference X-axis must be perpendicular to Z-axis");
                }
            }
            if ((op.flags & CAD_FEATURE_FACE_SELECT_FEATURE_TAG) != 0u) {
                st = require_input(i, op.opcode, op.tool, "feature_tag");
                if (!st.ok()) return st;
                if (!request.feature_tags.empty()) {
                    const auto tag_idx = static_cast<std::size_t>(op.tool);
                    if (tag_idx >= request.feature_tags.size() || request.feature_tags[tag_idx].empty()) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "feature_tag op " + std::to_string(op.tool) +
                                " has an empty feature tag");
                    }
                }
            }
            break;
        }

        case CAD_FEATURE_OP_DELETE_FACE:
        case CAD_FEATURE_OP_OFFSET_FACE: {
            auto st = require_input(i, op.opcode, op.target, "target");
            if (!st.ok()) return st;
            const auto fail = [&](const char* message) {
                return FeatureGraphStatus::error(CAD_ERROR_INVALID_ARGUMENT, op_prefix(i, op.opcode) + message);
            };
            const bool offset = op.opcode == CAD_FEATURE_OP_OFFSET_FACE;
            if (offset && (!std::isfinite(op.p0) || std::abs(op.p0) <= 1e-9)) {
                return fail("offset distance must be finite and nonzero");
            }
            const double radius = offset ? op.p1 : op.p0;
            if (!std::isfinite(radius) || radius < 0.0) return fail("face radius must be finite and not negative");
            const bool picked = i < request.tag_fields.size() && !request.tag_fields[i].empty();
            if (picked && op.flags != 0u) return fail("faces are either picked or selected, not both");
            const bool one_selector = op.flags != 0u && (op.flags & ~kFeatureFaceEditValidFlags) == 0u &&
                (op.flags & (op.flags - 1u)) == 0u;
            // Mesh backends get no tags, so the ops they skip may come without their faces.
            if (!picked && !one_selector && (op.flags != 0u || !request.tag_fields.empty())) {
                return fail("needs picked faces or exactly one face selector");
            }
            constexpr std::uint32_t kRound =
                CAD_FEATURE_FACE_SELECT_HOLE | CAD_FEATURE_FACE_SELECT_BOSS | CAD_FEATURE_FACE_SELECT_FILLET;
            if (radius > 0.0 && (op.flags & kRound) == 0u) {
                return fail("a radius goes with the hole, boss or fillet selector");
            }
            break;
        }

        case CAD_FEATURE_OP_MIRROR: {
            auto st = require_input(i, op.opcode, op.target, "target");
            if (!st.ok()) return st;
            if ((op.flags & ~kFeatureMirrorValidFlags) != 0u) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "unknown mirror flags " + std::to_string(op.flags));
            }
            const double normal_len_sq = vec3_len_sq(op.b);
            if (!vec3_finite(op.a) || !vec3_finite(op.b) ||
                !std::isfinite(normal_len_sq) || normal_len_sq <= 1e-24) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "mirror requires finite plane origin and nonzero normal");
            }
            const cad_vec3 unit_n = vec3_normalize(op.b);
            const auto xf = compute_mirror_transform(op.a, unit_n);
            if (!vec3_finite(xf.t)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "mirror plane origin overflows finite bounds");
            }
            break;
        }

        case CAD_FEATURE_OP_DRAFT: {
            auto st = require_input(i, op.opcode, op.target, "target");
            if (!st.ok()) return st;
            if ((op.flags & ~kFeatureDraftValidFlags) != 0u) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "unknown draft flags " + std::to_string(op.flags));
            }
            const double pull_len_sq = vec3_len_sq(op.b);
            if (!vec3_finite(op.a) || !vec3_finite(op.b) ||
                !std::isfinite(pull_len_sq) || pull_len_sq <= 1e-24) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "draft requires finite neutral plane origin and nonzero pull direction");
            }
            if (!std::isfinite(op.p0) || std::abs(op.p0) <= 1e-6 || std::abs(op.p0) >= kMaxFeatureDraftAngleDeg) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "draft angle must be finite, nonzero, and in (-85, 85) degrees");
            }
            if ((op.flags & CAD_FEATURE_FACE_SELECT_FEATURE_TAG) != 0u) {
                st = require_input(i, op.opcode, op.tool, "feature_tag");
                if (!st.ok()) return st;
                if (!request.feature_tags.empty()) {
                    const auto tag_idx = static_cast<std::size_t>(op.tool);
                    if (tag_idx >= request.feature_tags.size() || request.feature_tags[tag_idx].empty()) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "feature_tag op " + std::to_string(op.tool) +
                                " has an empty feature tag");
                    }
                }
            }
            break;
        }

        case CAD_FEATURE_OP_RIB: {
            if ((op.flags & ~kFeatureRibValidFlags) != 0u) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "unknown rib flags " + std::to_string(op.flags));
            }
            const bool open_web = (op.flags & CAD_FEATURE_RIB_FLAG_OPEN_WEB) != 0u;
            const bool side_pos = (op.flags & CAD_FEATURE_RIB_FLAG_SIDE_POSITIVE) != 0u;
            const bool side_neg = (op.flags & CAD_FEATURE_RIB_FLAG_SIDE_NEGATIVE) != 0u;
            if (side_pos && side_neg) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "rib cannot set both SIDE_POSITIVE and SIDE_NEGATIVE");
            }
            if (op.target != CAD_FEATURE_OP_NO_INPUT) {
                auto st = require_input(i, op.opcode, op.target, "target");
                if (!st.ok()) return st;
            }
            const double len_sq_b = vec3_len_sq(op.b);
            const double len_sq_c = vec3_len_sq(op.c);
            if (!vec3_finite(op.a) || !vec3_finite(op.b) || !vec3_finite(op.c) ||
                !std::isfinite(len_sq_b) || len_sq_b <= 1e-24 ||
                !std::isfinite(len_sq_c) || len_sq_c <= 1e-24) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "rib requires finite origin and nonzero x/z axes");
            }
            const double dot = vec3_dot(op.b, op.c) / (std::sqrt(len_sq_b) * std::sqrt(len_sq_c));
            if (!std::isfinite(dot) || std::abs(dot) >= 1e-6) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "rib x and z axes must be perpendicular");
            }
            if (!std::isfinite(op.p0) || op.p0 <= 1e-9) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "rib thickness must be finite and positive");
            }
            if (!std::isfinite(op.p1)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "rib depth must be finite");
            }
            if (!std::isfinite(op.p2) || std::abs(op.p2) >= kMaxFeatureDraftAngleDeg) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "rib draft angle must be finite and in (-85, 85) degrees");
            }
            if (open_web) {
                if (std::abs(op.p1) <= 1e-12) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "open-web rib requires finite nonzero depth p1");
                }
                if (op.profile_loop_count != 1u) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "open-web rib requires exactly 1 open polyline loop");
                }
                const std::uint64_t end_loop =
                    static_cast<std::uint64_t>(op.profile_loop_offset) + 1ull;
                if (end_loop > static_cast<std::uint64_t>(request.profile_loop_count)) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "rib polyline loop index exceeds profile_loop_count");
                }
                const std::uint32_t loop_idx = op.profile_loop_offset;
                const std::uint32_t count = request.profile_loop_counts[loop_idx];
                if (count < 2u) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "open-web rib polyline requires at least 2 vertices");
                }
                const double* xy = request.profile_xy + loop_offsets[loop_idx] * 2u;
                for (std::uint32_t v = 0; v < count; ++v) {
                    const double x = xy[static_cast<std::size_t>(v) * 2u + 0u];
                    const double y = xy[static_cast<std::size_t>(v) * 2u + 1u];
                    if (!std::isfinite(x) || !std::isfinite(y)) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "open-web rib polyline contains non-finite coordinates");
                    }
                }
            } else {
                if (std::abs(op.p1) > 1e-12) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "closed gusset rib expects p1 == 0 (set CAD_FEATURE_RIB_FLAG_OPEN_WEB for open web)");
                }
                auto st = validate_profile_loops(i, op, false);
                if (!st.ok()) return st;
            }

            FeatureGraphRibGeometry geom;
            std::string rib_err;
            if (!resolve_rib_geometry(request, op, loop_offsets, geom, rib_err)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + rib_err);
            }
            const cad_vec3 extrude_end{
                geom.origin.x + geom.frame.dz.x * geom.height,
                geom.origin.y + geom.frame.dz.y * geom.height,
                geom.origin.z + geom.frame.dz.z * geom.height
            };
            if (!vec3_finite(geom.origin) || !vec3_finite(extrude_end)) {
                return FeatureGraphStatus::error(
                    CAD_ERROR_INVALID_ARGUMENT,
                    op_prefix(i, op.opcode) + "rib coordinates overflow finite bounds");
            }
            for (const auto& lp : geom.loops) {
                for (const auto& pt : lp) {
                    const cad_vec3 p0_3d{
                        geom.origin.x + pt.x * geom.frame.dx.x + pt.y * geom.frame.dy.x,
                        geom.origin.y + pt.x * geom.frame.dx.y + pt.y * geom.frame.dy.y,
                        geom.origin.z + pt.x * geom.frame.dx.z + pt.y * geom.frame.dy.z
                    };
                    const cad_vec3 p1_3d{
                        p0_3d.x + geom.frame.dz.x * geom.height,
                        p0_3d.y + geom.frame.dz.y * geom.height,
                        p0_3d.z + geom.frame.dz.z * geom.height
                    };
                    if (!vec3_finite(p0_3d) || !vec3_finite(p1_3d)) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "rib profile coordinates overflow finite bounds");
                    }
                }
            }
            if (std::abs(geom.draft_deg) > 1e-12) {
                constexpr double kPi = 3.14159265358979323846;
                const double signed_offset = -std::abs(geom.height) * std::tan(geom.draft_deg * (kPi / 180.0));
                if (!std::isfinite(signed_offset)) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "rib draft offset overflow");
                }
                std::vector<std::vector<double>> flat_top_loops;
                flat_top_loops.reserve(geom.loops.size());
                double top_outer_abs_area = 0.0;
                double top_holes_abs_area = 0.0;
                for (std::size_t l = 0; l < geom.loops.size(); ++l) {
                    std::vector<cad_vec2> top_loop;
                    if (!offset_polygon_loop_2d(geom.loops[l], signed_offset, top_loop)) {
                        return FeatureGraphStatus::error(
                            CAD_ERROR_INVALID_ARGUMENT,
                            op_prefix(i, op.opcode) + "rib draft angle collapses or self-intersects profile loop " +
                                std::to_string(l));
                    }
                    std::vector<double> flat;
                    flat.reserve(top_loop.size() * 2u);
                    for (const auto& pt : top_loop) {
                        flat.push_back(pt.x);
                        flat.push_back(pt.y);
                        const cad_vec3 p1_3d{
                            geom.origin.x + pt.x * geom.frame.dx.x + pt.y * geom.frame.dy.x +
                                geom.height * geom.frame.dz.x,
                            geom.origin.y + pt.x * geom.frame.dx.y + pt.y * geom.frame.dy.y +
                                geom.height * geom.frame.dz.y,
                            geom.origin.z + pt.x * geom.frame.dx.z + pt.y * geom.frame.dy.z +
                                geom.height * geom.frame.dz.z
                        };
                        if (!vec3_finite(p1_3d)) {
                            return FeatureGraphStatus::error(
                                CAD_ERROR_INVALID_ARGUMENT,
                                op_prefix(i, op.opcode) + "drafted rib coordinates overflow finite bounds");
                        }
                    }
                    const double area = signed_area_2d(flat.data(), static_cast<std::uint32_t>(top_loop.size()));
                    if (l == 0u) {
                        top_outer_abs_area = std::abs(area);
                    } else {
                        top_holes_abs_area += std::abs(area);
                        const auto outer_cnt = static_cast<std::uint32_t>(flat_top_loops[0].size() / 2u);
                        const auto hole_cnt = static_cast<std::uint32_t>(top_loop.size());
                        for (const auto& hpt : top_loop) {
                            if (!point_strictly_inside_polygon_2d(
                                    hpt.x, hpt.y, flat_top_loops[0].data(), outer_cnt)) {
                                return FeatureGraphStatus::error(
                                    CAD_ERROR_INVALID_ARGUMENT,
                                    op_prefix(i, op.opcode) + "rib draft causes hole loop " + std::to_string(l) +
                                        " to exit outer profile");
                            }
                        }
                        if (loops_touch_or_intersect_2d(
                                flat.data(), hole_cnt, flat_top_loops[0].data(), outer_cnt, 1e-9)) {
                            return FeatureGraphStatus::error(
                                CAD_ERROR_INVALID_ARGUMENT,
                                op_prefix(i, op.opcode) + "rib draft causes hole loop " + std::to_string(l) +
                                    " to touch or intersect outer profile");
                        }
                        for (std::size_t prev = 1u; prev < l; ++prev) {
                            const auto prev_cnt = static_cast<std::uint32_t>(flat_top_loops[prev].size() / 2u);
                            if (loops_touch_or_intersect_2d(
                                    flat.data(), hole_cnt, flat_top_loops[prev].data(), prev_cnt, 1e-9)) {
                                return FeatureGraphStatus::error(
                                    CAD_ERROR_INVALID_ARGUMENT,
                                    op_prefix(i, op.opcode) + "rib draft causes hole loops " +
                                        std::to_string(prev) + " and " + std::to_string(l) + " to overlap");
                            }
                        }
                    }
                    flat_top_loops.push_back(std::move(flat));
                }
                if (geom.loops.size() > 1u && top_holes_abs_area >= top_outer_abs_area - 1e-12) {
                    return FeatureGraphStatus::error(
                        CAD_ERROR_INVALID_ARGUMENT,
                        op_prefix(i, op.opcode) + "rib draft causes hole loops to exceed outer profile area");
                }
            }
            break;
        }

        case CAD_FEATURE_OP_SPLIT: {
            auto st = require_input(i, op.opcode, op.target, "target");
            if (!st.ok()) return st;
            st = validate_split_op(i, op);
            if (!st.ok()) return st;
            break;
        }

        case CAD_FEATURE_OP_IMPORT_MESH: {
            const auto st = validate_import_mesh_op(request, i, op);
            if (!st.ok()) return st;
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

} // namespace cadkit
