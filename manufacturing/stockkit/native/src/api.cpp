#include "api_internal.hpp"
#include "boxes.hpp"
#include "components.hpp"
#include "contact.hpp"
#include "contour.hpp"
#include "material_domain.hpp"
#include "prisms.hpp"
#include "sweep.hpp"

#include <algorithm>

namespace {

using namespace stockkit;
using namespace stockkit::api;

sk_result to_lattice(const sk_lattice *in, Lattice &out) {
    if (!in || in->struct_size < sizeof(sk_lattice)) return SK_ERROR_INVALID_ARGUMENT;
    if ((in->axes & ~uint32_t(SK_AXES_ALL)) || !(in->axes & SK_AXES_Z)) return SK_ERROR_INVALID_ARGUMENT;
    if (!finite(in->origin, 3) || !std::isfinite(in->spacing) || !(in->spacing > 0))
        return SK_ERROR_INVALID_ARGUMENT;
    if (in->count[0] == 0 || in->count[1] == 0 || in->count[2] == 0) return SK_ERROR_INVALID_ARGUMENT;
    for (uint32_t axis = 0; axis < 3; ++axis) {
        if (!((in->axes >> axis) & 1)) continue;
        Grid g = Lattice{in->axes, {}, 1, {in->count[0], in->count[1], in->count[2]}, 16}.grid(axis);
        if (uint64_t(g.count[0]) * g.count[1] > (uint64_t(1) << 32)) return SK_ERROR_LIMIT;
    }
    if (in->tile_size > 1024) return SK_ERROR_INVALID_ARGUMENT;
    out.axes = in->axes;
    for (int k = 0; k < 3; ++k) {
        out.origin[k] = in->origin[k];
        out.count[k] = in->count[k];
    }
    out.spacing = in->spacing;
    out.tile = in->tile_size == 0 ? 16 : in->tile_size;
    return SK_OK;
}

void from_lattice(const Lattice &in, sk_lattice &out) {
    out = sk_lattice{};
    out.struct_size = sizeof(sk_lattice);
    out.axes = in.axes;
    for (int k = 0; k < 3; ++k) {
        out.origin[k] = in.origin[k];
        out.count[k] = in.count[k];
    }
    out.spacing = in.spacing;
    out.tile_size = in.tile;
}

/** A framed move's rotation must be proper orthonormal. */
bool proper_rotation(const double *r) {
    for (int a = 0; a < 3; ++a)
        for (int b = 0; b < 3; ++b) {
            double dot = 0;
            for (int c = 0; c < 3; ++c) dot += r[3 * a + c] * r[3 * b + c];
            if (std::abs(dot - (a == b ? 1.0 : 0.0)) > 1e-9) return false;
        }
    return r[0] * (r[4] * r[8] - r[5] * r[7]) - r[1] * (r[3] * r[8] - r[5] * r[6]) + r[2] * (r[3] * r[7] - r[4] * r[6]) > 0;
}

sk_result to_frame(const sk_move *in, Motion &out) {
    if (!(in->flags & SK_MOVE_FRAMED)) return SK_OK;
    if (!finite(in->rotation, 9) || !finite(in->translation, 3) || !proper_rotation(in->rotation)) return SK_ERROR_INVALID_ARGUMENT;
    out.framed = true;
    std::copy_n(in->rotation, 9, out.rotation);
    std::copy_n(in->translation, 3, out.translation);
    return SK_OK;
}

sk_result to_motion(const sk_move *in, Motion &out) {
    if (!in || in->struct_size < sizeof(sk_move)) return SK_ERROR_INVALID_ARGUMENT;
    if (in->kind == SK_MOVE_WIRE) {
        if ((in->flags & SK_MOVE_FRAMED) ||
            !finite(in->start, 3) || !finite(in->end, 3) ||
            !finite(in->start_b, 3) || !finite(in->end_b, 3) ||
            !std::isfinite(in->wire_radius) || !(in->wire_radius > 0) ||
            !std::isfinite(in->wire_tolerance) || !(in->wire_tolerance > 0))
            return SK_ERROR_INVALID_ARGUMENT;
        double twist2 = 0;
        out = Motion{};
        out.wire = true;
        for (int k = 0; k < 3; ++k) {
            out.p0[k] = in->start[k];
            out.p1[k] = in->end[k];
            out.b0[k] = in->start_b[k];
            out.b1[k] = in->end_b[k];
            double d = (out.b1[k] - out.p1[k]) - (out.b0[k] - out.p0[k]);
            twist2 += d * d;
        }
        out.wire_radius = in->wire_radius;
        out.wire_tolerance = in->wire_tolerance;
        // Bound work and reject arithmetic overflow before any stock mutation.
        // Planar tapers stay exact regardless of the requested tolerance.
        if (!std::isfinite(twist2) || wire_piece_count(out) > 4096)
            return SK_ERROR_LIMIT;
        return SK_OK;
    }
    if (in->kind == SK_MOVE_LINE) {
        if (!finite(in->start, 3) || !finite(in->end, 3)) return SK_ERROR_INVALID_ARGUMENT;
        out = Motion{};
        for (int k = 0; k < 3; ++k) {
            out.p0[k] = in->start[k];
            out.p1[k] = in->end[k];
        }
        return to_frame(in, out);
    }
    if (in->kind == SK_MOVE_ARC) {
        double values[] = {in->center[0], in->center[1], in->center[2], in->radius, in->start_angle,
            in->sweep, in->rise};
        if (!finite(values, 7) || in->radius < 0) return SK_ERROR_INVALID_ARGUMENT;
        out = Motion{};
        out.arc = true;
        out.cx = in->center[0];
        out.cy = in->center[1];
        out.z0 = in->center[2];
        out.radius = in->radius;
        out.start_angle = in->start_angle;
        out.sweep = in->sweep;
        out.rise = in->rise;
        return to_frame(in, out);
    }
    return SK_ERROR_INVALID_ARGUMENT;
}

void to_interval(const Interval &in, sk_interval &out) {
    out.struct_size = sizeof(sk_interval);
    out.lo = in.lo;
    out.hi = in.hi;
    for (int k = 0; k < 3; ++k) {
        out.lo_normal[k] = in.lo_normal[k];
        out.hi_normal[k] = in.hi_normal[k];
    }
    out.lo_source = in.lo_source;
    out.hi_source = in.hi_source;
}

} // namespace

extern "C" {

SK_API uint32_t SK_CALL sk_api_version(void) { return SK_API_VERSION; }

SK_API sk_result SK_CALL sk_tool_create(const sk_profile_segment *segments, uint32_t segment_count,
    sk_tool_handle *out_tool) {
    return guarded([&]() -> sk_result {
        if (!out_tool) return SK_ERROR_INVALID_ARGUMENT;
        out_tool->id = 0;
        if (!segments || segment_count == 0) return SK_ERROR_INVALID_ARGUMENT;
        std::vector<Segment> list;
        std::vector<uint32_t> zones;
        for (uint32_t k = 0; k < segment_count; ++k) {
            const sk_profile_segment &in = segments[k];
            if (in.struct_size < sizeof(sk_profile_segment) || in.kind > SK_SEGMENT_ARC || in.zone >= SK_ZONE_COUNT)
                return SK_ERROR_INVALID_ARGUMENT;
            list.push_back({in.kind == SK_SEGMENT_ARC, in.r0, in.z0, in.r1, in.z1, in.center_r, in.center_z});
            zones.push_back(in.zone);
        }
        auto profile = std::make_unique<Tool>();
        std::string error;
        if (!Tool::build(list, zones, *profile, error)) return SK_ERROR_INVALID_ARGUMENT;
        uint32_t id = tools().add(std::move(profile));
        if (id == 0) return SK_ERROR_LIMIT;
        out_tool->id = id;
        return SK_OK;
    });
}

SK_API void SK_CALL sk_tool_destroy(sk_tool_handle tool) {
    guarded([&]() -> sk_result {
        tools().remove(tool.id);
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_tool_get_info(sk_tool_handle tool, sk_tool_info *out_info) {
    return guarded([&]() -> sk_result {
        if (!out_info) return SK_ERROR_INVALID_ARGUMENT;
        Tool *t = tools().get(tool.id);
        if (!t) return SK_ERROR_INVALID_HANDLE;
        out_info->struct_size = sizeof(sk_tool_info);
        out_info->cutting_radius = t->cutting.radius();
        out_info->cutting_height = t->cutting.height();
        out_info->radius = t->cutting.radius();
        out_info->height = t->cutting.height();
        for (const Band &band : t->bands) {
            out_info->radius = std::max(out_info->radius, band.profile.radius());
            out_info->height = std::max(out_info->height, band.profile.height());
        }
        return SK_OK;
    });
}

namespace {

sk_result sweep_ray(sk_tool_handle tool, const sk_move *move, uint32_t axis, double u, double v,
    std::vector<Span> &spans) {
    Tool *t = tools().get(tool.id);
    if (!t) return SK_ERROR_INVALID_HANDLE;
    Motion motion;
    sk_result result = to_motion(move, motion);
    if (result != SK_OK) return result;
    if (axis > SK_AXIS_Z || !std::isfinite(u) || !std::isfinite(v)) return SK_ERROR_INVALID_ARGUMENT;
    SweptVolume(t->cutting, motion).intersect(axis, u, v, spans);
    return SK_OK;
}

} // namespace

SK_API sk_result SK_CALL sk_sweep_ray(sk_tool_handle tool, const sk_move *move, uint32_t axis, double u, double v,
    sk_interval *out_intervals, uint32_t *interval_count) {
    return guarded([&]() -> sk_result {
        if (!interval_count) return SK_ERROR_INVALID_ARGUMENT;
        uint32_t capacity = *interval_count;
        std::vector<Span> spans;
        sk_result result = sweep_ray(tool, move, axis, u, v, spans);
        if (result != SK_OK) return result;
        *interval_count = uint32_t(spans.size());
        if (spans.size() > capacity || (!spans.empty() && !out_intervals)) return SK_ERROR_LIMIT;
        for (size_t k = 0; k < spans.size(); ++k) {
            Interval interval;
            interval.lo = spans[k].lo;
            interval.hi = spans[k].hi;
            for (int c = 0; c < 3; ++c) {
                interval.lo_normal[c] = spans[k].lo_normal[c];
                interval.hi_normal[c] = spans[k].hi_normal[c];
            }
            interval.lo_source = interval.hi_source = move->source;
            to_interval(interval, out_intervals[k]);
        }
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_create_box(const sk_lattice *lattice, const sk_box *box,
    sk_stock_handle *out_stock) {
    return guarded([&]() -> sk_result {
        if (!out_stock) return SK_ERROR_INVALID_ARGUMENT;
        out_stock->id = 0;
        Lattice l;
        sk_result result = to_lattice(lattice, l);
        if (result != SK_OK) return result;
        if (!box || box->struct_size < sizeof(sk_box) || !finite(box->min, 3) || !finite(box->max, 3))
            return SK_ERROR_INVALID_ARGUMENT;
        for (int k = 0; k < 3; ++k)
            if (!(box->max[k] > box->min[k])) return SK_ERROR_INVALID_ARGUMENT;
        auto stock = std::make_unique<Stock>(l);
        Bounds source{};
        std::copy_n(box->min, 3, source.min);
        std::copy_n(box->max, 3, source.max);
        stock->source_box(source);
        for (uint32_t axis = 0; axis < 3; ++axis) {
            DexelGrid *grid = stock->grid(axis);
            if (!grid) continue;
            const uint32_t u = grid->grid().u_axis(), v = grid->grid().v_axis();
            std::vector<Interval> ray(1);
            ray[0].lo = box->min[axis];
            ray[0].hi = box->max[axis];
            float down[3] = {0, 0, 0}, up[3] = {0, 0, 0};
            down[axis] = -1;
            up[axis] = 1;
            std::copy_n(down, 3, ray[0].lo_normal);
            std::copy_n(up, 3, ray[0].hi_normal);
            ray[0].lo_source = ray[0].hi_source = kSourceStock;
            // Rays on the box's sides are inside it: the box is closed.
            for (uint32_t j = 0; j < grid->grid().count[1]; ++j)
                for (uint32_t i = 0; i < grid->grid().count[0]; ++i) {
                    double a = grid->ray_u(i), b = grid->ray_v(j);
                    if (a >= box->min[u] && a <= box->max[u] && b >= box->min[v] && b <= box->max[v])
                        grid->write(i, j, ray);
                }
        }
        stock->pack();
        uint32_t id = stocks().add(std::move(stock));
        if (id == 0) return SK_ERROR_LIMIT;
        out_stock->id = id;
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_create_empty(const sk_lattice *lattice, sk_stock_handle *out_stock) {
    return guarded([&]() -> sk_result {
        if (!out_stock) return SK_ERROR_INVALID_ARGUMENT;
        out_stock->id = 0;
        Lattice l;
        sk_result result = to_lattice(lattice, l);
        if (result != SK_OK) return result;
        uint32_t id = stocks().add(std::make_unique<Stock>(l));
        if (id == 0) return SK_ERROR_LIMIT;
        out_stock->id = id;
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_create_mesh(const sk_lattice *lattice, const double *positions,
    uint32_t position_count, const uint32_t *indices, uint32_t index_count, sk_stock_handle *out_stock) {
    return guarded([&]() -> sk_result {
        if (!out_stock) return SK_ERROR_INVALID_ARGUMENT;
        out_stock->id = 0;
        Lattice l;
        sk_result result = to_lattice(lattice, l);
        if (result != SK_OK) return result;
        if ((position_count > 0 && !positions) || (index_count > 0 && !indices)) return SK_ERROR_INVALID_ARGUMENT;
        auto stock = std::make_unique<Stock>(l);
        std::string error;
        for (uint32_t axis = 0; axis < 3; ++axis) {
            DexelGrid *grid = stock->grid(axis);
            if (grid && !cast_mesh(*grid, positions, position_count, indices, index_count, error))
                return SK_ERROR_INVALID_ARGUMENT;
        }
        stock->source_mesh(positions, position_count, indices, index_count);
        stock->pack();
        uint32_t id = stocks().add(std::move(stock));
        if (id == 0) return SK_ERROR_LIMIT;
        out_stock->id = id;
        return SK_OK;
    });
}

SK_API void SK_CALL sk_stock_destroy(sk_stock_handle stock) {
    guarded([&]() -> sk_result {
        stocks().remove(stock.id);
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_get_info(sk_stock_handle stock, sk_stock_info *out_info) {
    return guarded([&]() -> sk_result {
        if (!out_info) return SK_ERROR_INVALID_ARGUMENT;
        Stock *s = stocks().get(stock.id);
        if (!s) return SK_ERROR_INVALID_HANDLE;
        *out_info = sk_stock_info{};
        out_info->struct_size = sizeof(sk_stock_info);
        from_lattice(s->lattice(), out_info->lattice);
        out_info->bytes = s->bytes();
        const CutStats &stats = s->stats();
        out_info->rays_tested = stats.rays_tested;
        out_info->rays_changed = stats.rays_changed;
        out_info->tiles_skipped = stats.tiles_skipped;
        out_info->threads = s->threads();
        s->share(3, 1, [&](unsigned, uint32_t axis) {
            sk_grid_info &info = out_info->grids[axis];
            info.struct_size = sizeof(sk_grid_info);
            const DexelGrid *grid = s->grid(axis);
            if (!grid) return;
            info.present = 1;
            info.count[0] = grid->grid().count[0];
            info.count[1] = grid->grid().count[1];
            info.tiles[0] = grid->tiles_across();
            info.tiles[1] = grid->tiles_down();
            info.interval_count = grid->interval_count();
            info.volume = grid->volume();
        });
        out_info->volume = out_info->grids[2].volume;
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_mass_properties(sk_stock_handle stock, double density,
        sk_mass_properties *out_properties) {
    return guarded([&]() -> sk_result {
        if (!out_properties) return SK_ERROR_INVALID_ARGUMENT;
        *out_properties = sk_mass_properties{};
        out_properties->struct_size = sizeof(sk_mass_properties);
        if (!std::isfinite(density) || density <= 0) return SK_ERROR_INVALID_ARGUMENT;
        const auto *s = stocks().get(stock.id);
        if (!s) return SK_ERROR_INVALID_HANDLE;
        MassProperties result;
        if (!s->mass_properties(density, result)) return SK_ERROR_LIMIT;
        out_properties->volume = result.volume;
        out_properties->mass = result.mass;
        std::copy_n(result.center, 3, out_properties->center);
        std::copy_n(result.inertia, 9, out_properties->inertia);
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_material_boxes(sk_stock_handle stock,
        double axial_expansion, uint32_t max_boxes, uint32_t max_work, uint32_t *out_work,
        double *out_axial_margin, double *out_grid_margin, sk_material_box *out_boxes, uint32_t *box_count) {
    return guarded([&]() -> sk_result {
        if (!out_work || !out_axial_margin || !out_grid_margin || !box_count) return SK_ERROR_INVALID_ARGUMENT;
        const auto capacity = *box_count;
        *box_count = 0;
        *out_work = 0;
        *out_axial_margin = 0;
        *out_grid_margin = 0;
        if (!std::isfinite(axial_expansion) || axial_expansion < 0 || max_boxes == 0 || max_work == 0)
            return SK_ERROR_INVALID_ARGUMENT;
        const auto *s = stocks().get(stock.id);
        if (!s) return SK_ERROR_INVALID_HANDLE;
        std::vector<MaterialBox> boxes;
        *out_grid_margin = s->lattice().spacing / std::sqrt(2.0);
        if (!material_boxes(*s, axial_expansion, max_boxes, max_work, *out_work, *out_axial_margin, boxes))
            return SK_ERROR_LIMIT;
        *box_count = uint32_t(boxes.size());
        if (boxes.size() > capacity || (!boxes.empty() && !out_boxes)) return SK_ERROR_LIMIT;
        for (size_t n = 0; n < boxes.size(); ++n) {
            out_boxes[n] = sk_material_box{};
            out_boxes[n].struct_size = sizeof(sk_material_box);
            std::copy_n(boxes[n].min, 3, out_boxes[n].min);
            std::copy_n(boxes[n].max, 3, out_boxes[n].max);
        }
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_material_prisms(sk_stock_handle stock,
        double axial_expansion, uint32_t max_prisms, uint32_t max_work, uint32_t *out_work,
        double *out_axial_margin, double *out_grid_margin, sk_material_prism *out_prisms, uint32_t *prism_count) {
    return guarded([&]() -> sk_result {
        if (!out_work || !out_axial_margin || !out_grid_margin || !prism_count) return SK_ERROR_INVALID_ARGUMENT;
        const auto capacity = *prism_count;
        *prism_count = 0;
        *out_work = 0;
        *out_axial_margin = 0;
        *out_grid_margin = 0;
        if (!std::isfinite(axial_expansion) || axial_expansion < 0 || max_prisms == 0 || max_work == 0)
            return SK_ERROR_INVALID_ARGUMENT;
        const auto *s = stocks().get(stock.id);
        if (!s) return SK_ERROR_INVALID_HANDLE;
        std::vector<MaterialPrism> prisms;
        *out_grid_margin = s->lattice().spacing / std::sqrt(2.0);
        if (!material_prisms(*s, axial_expansion, max_prisms, max_work, *out_work, *out_axial_margin, prisms))
            return SK_ERROR_LIMIT;
        *prism_count = uint32_t(prisms.size());
        if (prisms.size() > capacity || (!prisms.empty() && !out_prisms)) return SK_ERROR_LIMIT;
        for (size_t n = 0; n < prisms.size(); ++n) {
            out_prisms[n] = sk_material_prism{};
            out_prisms[n].struct_size = sizeof(sk_material_prism);
            out_prisms[n].min_x = prisms[n].min_x;
            out_prisms[n].max_x = prisms[n].max_x;
            out_prisms[n].min_y = prisms[n].min_y;
            out_prisms[n].max_y = prisms[n].max_y;
            std::copy_n(prisms[n].lo_z, 4, out_prisms[n].lo_z);
            std::copy_n(prisms[n].hi_z, 4, out_prisms[n].hi_z);
        }
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_read_revisions(sk_stock_handle stock, uint32_t axis, uint64_t *out_revisions,
    uint32_t revision_capacity) {
    return guarded([&]() -> sk_result {
        Stock *s = stocks().get(stock.id);
        if (!s) return SK_ERROR_INVALID_HANDLE;
        const DexelGrid *grid = s->grid(axis);
        if (!grid) return SK_ERROR_INVALID_ARGUMENT;
        const std::vector<uint64_t> &revisions = grid->revisions();
        if (revision_capacity < revisions.size() || (revision_capacity > 0 && !out_revisions))
            return SK_ERROR_INVALID_ARGUMENT;
        std::copy(revisions.begin(), revisions.end(), out_revisions);
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_snapshot(sk_stock_handle stock, sk_snapshot_handle *out_snapshot) {
    return guarded([&]() -> sk_result {
        if (!out_snapshot) return SK_ERROR_INVALID_ARGUMENT;
        out_snapshot->id = 0;
        Stock *s = stocks().get(stock.id);
        if (!s) return SK_ERROR_INVALID_HANDLE;
        uint32_t id = snapshots().add(s->snapshot());
        if (id == 0) return SK_ERROR_LIMIT;
        out_snapshot->id = id;
        return SK_OK;
    });
}

SK_API void SK_CALL sk_snapshot_destroy(sk_snapshot_handle snapshot) {
    guarded([&]() -> sk_result {
        snapshots().remove(snapshot.id);
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_restore(sk_stock_handle stock, sk_snapshot_handle snapshot) {
    return guarded([&]() -> sk_result {
        Stock *s = stocks().get(stock.id);
        Stock::Snapshot *shot = snapshots().get(snapshot.id);
        if (!s || !shot) return SK_ERROR_INVALID_HANDLE;
        return s->restore(*shot) ? SK_OK : SK_ERROR_INVALID_ARGUMENT;
    });
}

SK_API sk_result SK_CALL sk_stock_set_threads(sk_stock_handle stock, uint32_t threads) {
    return guarded([&]() -> sk_result {
        Stock *s = stocks().get(stock.id);
        if (!s) return SK_ERROR_INVALID_HANDLE;
        if (threads > 1024) return SK_ERROR_INVALID_ARGUMENT;
        s->set_threads(threads);
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_cut(sk_stock_handle stock, sk_tool_handle tool, const sk_move *moves,
    uint32_t move_count, sk_move_result *out_results, sk_cut_summary *out_summary) {
    return guarded([&]() -> sk_result {
        if ((move_count > 0 && (!moves || !out_results)) || !out_summary) return SK_ERROR_INVALID_ARGUMENT;
        *out_summary = sk_cut_summary{};
        out_summary->struct_size = sizeof(sk_cut_summary);
        Stock *s = stocks().get(stock.id);
        Tool *t = tools().get(tool.id);
        if (!s || !t) return SK_ERROR_INVALID_HANDLE;
        // Validate everything first so a bad move leaves the stock untouched.
        std::vector<Motion> motions(move_count);
        for (uint32_t k = 0; k < move_count; ++k) {
            sk_result result = to_motion(&moves[k], motions[k]);
            if (result != SK_OK) return result;
        }
        std::vector<MoveSweep> sweeps;
        sweeps.reserve(move_count);
        for (uint32_t k = 0; k < move_count; ++k) sweeps.emplace_back(*t, motions[k], moves[k].source);
        std::vector<MoveResult> results(move_count);
        CutStats stats;
        s->cut(sweeps, results.data(), &stats);
        out_summary->moves = move_count;
        out_summary->rays_tested = stats.rays_tested;
        out_summary->rays_changed = stats.rays_changed;
        out_summary->tiles_skipped = stats.tiles_skipped;
        for (uint32_t k = 0; k < move_count; ++k) {
            out_results[k] = sk_move_result{};
            out_results[k].struct_size = sizeof(sk_move_result);
            out_results[k].removed = results[k].removed;
            out_summary->removed += results[k].removed;
            for (uint32_t z = 0; z < SK_ZONE_COUNT; ++z) {
                out_results[k].contact[z] = results[k].contact[z];
                out_summary->contact[z] += results[k].contact[z];
            }
        }
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_add(sk_stock_handle stock, sk_tool_handle tool, const sk_move *moves,
    uint32_t move_count, double *out_added, sk_add_summary *out_summary) {
    return guarded([&]() -> sk_result {
        if ((move_count > 0 && (!moves || !out_added)) || !out_summary) return SK_ERROR_INVALID_ARGUMENT;
        *out_summary = sk_add_summary{};
        out_summary->struct_size = sizeof(sk_add_summary);
        Stock *s = stocks().get(stock.id);
        Tool *t = tools().get(tool.id);
        if (!s || !t) return SK_ERROR_INVALID_HANDLE;
        // Validate everything first so a bad move leaves the stock untouched.
        std::vector<Motion> motions(move_count);
        for (uint32_t k = 0; k < move_count; ++k) {
            sk_result result = to_motion(&moves[k], motions[k]);
            if (result != SK_OK) return result;
        }
        std::vector<MoveSweep> sweeps;
        sweeps.reserve(move_count);
        for (uint32_t k = 0; k < move_count; ++k) sweeps.emplace_back(*t, motions[k], moves[k].source);
        std::vector<MoveResult> results(move_count);
        CutStats stats;
        s->add(sweeps, results.data(), &stats);
        out_summary->moves = move_count;
        out_summary->rays_tested = stats.rays_tested;
        out_summary->rays_changed = stats.rays_changed;
        for (uint32_t k = 0; k < move_count; ++k) {
            out_added[k] = results[k].removed;
            out_summary->added += results[k].removed;
        }
        return SK_OK;
    });
}

namespace {

/** The grid along `axis`, if the block lies in it. */
sk_result block_grid(Stock *s, uint32_t axis, uint32_t i0, uint32_t j0, uint32_t ni, uint32_t nj,
    const DexelGrid *&out) {
    if (!s) return SK_ERROR_INVALID_HANDLE;
    out = s->grid(axis);
    if (!out) return SK_ERROR_INVALID_ARGUMENT;
    const Grid &g = out->grid();
    if (uint64_t(i0) + ni > g.count[0] || uint64_t(j0) + nj > g.count[1]) return SK_ERROR_INVALID_ARGUMENT;
    return SK_OK;
}

} // namespace

SK_API sk_result SK_CALL sk_stock_components(sk_stock_handle stock,
    sk_component *out, uint32_t *count) {
    return guarded([&]() -> sk_result {
        Stock *s = stocks().get(stock.id);
        if (!s) return SK_ERROR_INVALID_HANDLE;
        if (!count) return SK_ERROR_INVALID_ARGUMENT;
        if (s->lattice().axes != 7) return SK_ERROR_UNSUPPORTED;
        auto graph = s->components();
        uint32_t capacity = *count;
        *count = uint32_t(graph->pieces.size());
        if (capacity < *count || (*count && !out)) return SK_ERROR_LIMIT;
        for (uint32_t i = 0; i < *count; ++i) {
            out[i] = sk_component{};
            out[i].struct_size = sizeof(sk_component);
            out[i].id = i;
            out[i].volume = graph->pieces[i].volume;
            std::copy(graph->pieces[i].bounds.min, graph->pieces[i].bounds.min + 3, out[i].min);
            std::copy(graph->pieces[i].bounds.max, graph->pieces[i].bounds.max + 3, out[i].max);
        }
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_component_groups(sk_stock_handle stock,
    uint32_t max_work, uint32_t *out_work, uint32_t *out_groups, uint32_t *count) {
    return guarded([&]() -> sk_result {
        if (!count || !out_work) return SK_ERROR_INVALID_ARGUMENT;
        uint32_t capacity = *count;
        *count = 0;
        *out_work = 0;
        Stock *s = stocks().get(stock.id);
        if (!s) return SK_ERROR_INVALID_HANDLE;
        if (s->lattice().axes != 7 || !s->material_source()) return SK_ERROR_UNSUPPORTED;
        auto graph = s->components();
        uint32_t needed = uint32_t(graph->pieces.size());
        if (capacity < needed || (needed && !out_groups)) { *count = needed; return SK_ERROR_LIMIT; }
        WitnessBudget budget{max_work};
        std::vector<uint32_t> groups;
        try { graph->groups(budget, groups); }
        catch (const WitnessLimit &) { *out_work = budget.used; return SK_ERROR_LIMIT; }
        *out_work = budget.used;
        *count = needed;
        std::copy(groups.begin(), groups.end(), out_groups);
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_material_segment(sk_stock_handle stock,
    uint32_t axis, double x, double y, double z, double end, uint32_t max_work, uint32_t *out_work, uint32_t *out_proved) {
    return guarded([&]() -> sk_result {
        if (!out_work || !out_proved) return SK_ERROR_INVALID_ARGUMENT;
        *out_work = 0;
        *out_proved = 0;
        Stock *s = stocks().get(stock.id);
        if (!s) return SK_ERROR_INVALID_HANDLE;
        double point[3] = {x, y, z};
        if (axis > 2 || !finite(point, 3) || !std::isfinite(end)) return SK_ERROR_INVALID_ARGUMENT;
        if (s->lattice().axes != 7 || !s->material_source()) return SK_ERROR_UNSUPPORTED;
        WitnessBudget budget{max_work};
        try { MaterialWitness witness(*s, budget); *out_proved = witness.segment(axis, point, end) ? 1 : 0; }
        catch (const WitnessLimit &) { *out_work = budget.used; return SK_ERROR_LIMIT; }
        *out_work = budget.used;
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_retain_component(sk_stock_handle stock,
    uint32_t component, double *out_removed) {
    return guarded([&]() -> sk_result {
        Stock *s = stocks().get(stock.id);
        if (!s) return SK_ERROR_INVALID_HANDLE;
        if (!out_removed) return SK_ERROR_INVALID_ARGUMENT;
        if (s->lattice().axes != 7) return SK_ERROR_UNSUPPORTED;
        auto graph = s->components();
        if (component >= graph->pieces.size()) return SK_ERROR_INVALID_ARGUMENT;
        *out_removed = graph->retain(*s, component);
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_retain_components(sk_stock_handle stock,
    const uint32_t *components, uint32_t component_count, double *out_removed) {
    return guarded([&]() -> sk_result {
        Stock *s = stocks().get(stock.id);
        if (!s) return SK_ERROR_INVALID_HANDLE;
        if (!out_removed || (component_count && !components)) return SK_ERROR_INVALID_ARGUMENT;
        if (s->lattice().axes != 7) return SK_ERROR_UNSUPPORTED;
        auto graph = s->components();
        std::vector<uint8_t> selected(graph->pieces.size(), 0);
        for (uint32_t i = 0; i < component_count; ++i) {
            if (components[i] >= selected.size()) return SK_ERROR_INVALID_ARGUMENT;
            selected[components[i]] = 1;
        }
        *out_removed = graph->retain_set(*s, selected);
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_retain_point(sk_stock_handle stock,
    double x, double y, double z, double *out_removed) {
    return guarded([&]() -> sk_result {
        Stock *s = stocks().get(stock.id);
        if (!s) return SK_ERROR_INVALID_HANDLE;
        double point[3] = {x, y, z};
        if (!out_removed || !finite(point, 3)) return SK_ERROR_INVALID_ARGUMENT;
        if (s->lattice().axes != 7) return SK_ERROR_UNSUPPORTED;
        auto graph = s->components();
        uint32_t component;
        if (!graph->at(point, component)) return SK_ERROR_INVALID_ARGUMENT;
        *out_removed = graph->retain(*s, component);
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_read_rays(sk_stock_handle stock, uint32_t axis, uint32_t i0, uint32_t j0,
    uint32_t ni, uint32_t nj, uint32_t *out_counts, uint32_t count_capacity, sk_interval *out_intervals,
    uint32_t *interval_count) {
    return guarded([&]() -> sk_result {
        if (!interval_count) return SK_ERROR_INVALID_ARGUMENT;
        const uint32_t capacity = *interval_count;
        *interval_count = 0;
        const DexelGrid *grid = nullptr;
        sk_result result = block_grid(stocks().get(stock.id), axis, i0, j0, ni, nj, grid);
        if (result != SK_OK) return result;
        if (count_capacity < uint64_t(ni) * nj || (count_capacity > 0 && !out_counts)) return SK_ERROR_INVALID_ARGUMENT;
        uint64_t total = 0;
        for (uint32_t j = 0; j < nj; ++j)
            for (uint32_t i = 0; i < ni; ++i) {
                uint32_t n = grid->count(i0 + i, j0 + j);
                out_counts[size_t(j) * ni + i] = n;
                total += n;
            }
        if (total > 0xFFFFFFFFu) return SK_ERROR_LIMIT;
        *interval_count = uint32_t(total);
        if (total > capacity || (total > 0 && !out_intervals)) return SK_ERROR_LIMIT;
        std::vector<Interval> ray;
        size_t at = 0;
        for (uint32_t j = 0; j < nj; ++j)
            for (uint32_t i = 0; i < ni; ++i) {
                grid->read(i0 + i, j0 + j, ray);
                for (const Interval &interval : ray) to_interval(interval, out_intervals[at++]);
            }
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_segment_exposure(sk_stock_handle stock,
    double ax, double ay, double az, double bx, double by, double bz, double radius, uint32_t max_work,
    uint32_t *out_axis, uint32_t *out_work, double *out_grid_margin,
    sk_fraction_interval *out_intervals, uint32_t *interval_count) {
    return sk_stock_segment_exposure_after_wire(stock, nullptr, 0, ax, ay, az, bx, by, bz, radius, max_work,
        out_axis, out_work, out_grid_margin, out_intervals, interval_count);
}

SK_API sk_result SK_CALL sk_stock_segment_exposure_after_wire(sk_stock_handle stock, const sk_move *moves, uint32_t move_count,
    double ax, double ay, double az, double bx, double by, double bz, double radius, uint32_t max_work,
    uint32_t *out_axis, uint32_t *out_work, double *out_grid_margin,
    sk_fraction_interval *out_intervals, uint32_t *interval_count) {
    return guarded([&]() -> sk_result {
        if (!interval_count || !out_axis || !out_work || !out_grid_margin) return SK_ERROR_INVALID_ARGUMENT;
        const auto capacity = *interval_count;
        *interval_count = 0;
        *out_axis = 2;
        *out_work = 0;
        *out_grid_margin = 0;
        const double a[3] = {ax, ay, az}, b[3] = {bx, by, bz};
        const double length = std::hypot(std::hypot(bx - ax, by - ay), bz - az);
        if (!finite(a, 3) || !finite(b, 3) || !std::isfinite(radius) || radius < 0 ||
            !std::isfinite(length) || length <= 0 || max_work == 0) return SK_ERROR_INVALID_ARGUMENT;
        const auto *s = stocks().get(stock.id);
        if (!s) return SK_ERROR_INVALID_HANDLE;
        if (move_count && !moves) return SK_ERROR_INVALID_ARGUMENT;
        if (move_count > max_work) return SK_ERROR_LIMIT;
        Profile wire_profile;
        std::vector<PendingWire> pending;
        uint32_t preparation_work = 0;
        for (uint32_t i = 0; i < move_count; ++i) {
            if (moves[i].kind != SK_MOVE_WIRE) return SK_ERROR_INVALID_ARGUMENT;
            Motion motion;
            const auto status = to_motion(&moves[i], motion);
            if (status != SK_OK) return status;
            const auto cost = 1 + 2 * uint32_t(wire_piece_count(motion));
            if (cost > max_work - preparation_work) { *out_work = preparation_work; return SK_ERROR_LIMIT; }
            preparation_work += cost;
            pending.emplace_back(wire_profile, motion);
        }
        std::vector<FractionInterval> spans;
        if (!segment_exposure(*s, a, b, radius, max_work, *out_axis, *out_work, *out_grid_margin, spans, pending, preparation_work))
            return SK_ERROR_LIMIT;
        if (spans.size() > UINT32_MAX) return SK_ERROR_LIMIT;
        *interval_count = uint32_t(spans.size());
        if (spans.size() > capacity || (!spans.empty() && !out_intervals)) return SK_ERROR_LIMIT;
        for (size_t i = 0; i < spans.size(); ++i) out_intervals[i] = {spans[i].from, spans[i].to};
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_compare(sk_stock_handle stock, sk_stock_handle target, uint32_t axis, uint32_t i0,
    uint32_t j0, uint32_t ni, uint32_t nj, sk_ray_comparison *out_comparisons, uint32_t comparison_capacity) {
    return guarded([&]() -> sk_result {
        Stock *s = stocks().get(stock.id);
        Stock *t = stocks().get(target.id);
        if (!t) return SK_ERROR_INVALID_HANDLE;
        const DexelGrid *grid = nullptr;
        sk_result result = block_grid(s, axis, i0, j0, ni, nj, grid);
        if (result != SK_OK) return result;
        const Lattice &a = s->lattice(), &b = t->lattice();
        if (!t->grid(axis) || a.spacing != b.spacing || !std::equal(a.origin, a.origin + 3, b.origin) ||
            !std::equal(a.count, a.count + 3, b.count))
            return SK_ERROR_INVALID_ARGUMENT;
        const DexelGrid &target_grid = *t->grid(axis);
        if (comparison_capacity < uint64_t(ni) * nj || (comparison_capacity > 0 && !out_comparisons))
            return SK_ERROR_INVALID_ARGUMENT;
        std::vector<Interval> x, y;
        for (uint32_t j = 0; j < nj; ++j)
            for (uint32_t i = 0; i < ni; ++i) {
                grid->read(i0 + i, j0 + j, x);
                target_grid.read(i0 + i, j0 + j, y);
                RayComparison c = compare_ray(x, y);
                sk_ray_comparison &out = out_comparisons[size_t(j) * ni + i];
                out = sk_ray_comparison{};
                out.struct_size = sizeof(sk_ray_comparison);
                out.gouge_source = c.gouge_source;
                out.leftover = c.leftover;
                out.gouge = c.gouge;
                out.largest_leftover = c.largest_leftover;
                out.largest_gouge = c.largest_gouge;
            }
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_compare_packed(sk_stock_handle stock, sk_stock_handle target, uint32_t axis,
    uint32_t i0, uint32_t j0, uint32_t ni, uint32_t nj, uint8_t *output, uint32_t *byte_capacity) {
    return guarded([&]() -> sk_result {
        if (!byte_capacity) return SK_ERROR_INVALID_ARGUMENT;
        Stock *s = stocks().get(stock.id);
        Stock *t = stocks().get(target.id);
        if (!t) return SK_ERROR_INVALID_HANDLE;
        const DexelGrid *grid = nullptr;
        sk_result result = block_grid(s, axis, i0, j0, ni, nj, grid);
        if (result != SK_OK) return result;
        const Lattice &a = s->lattice(), &b = t->lattice();
        if (!t->grid(axis) || a.spacing != b.spacing || !std::equal(a.origin, a.origin + 3, b.origin) ||
            !std::equal(a.count, a.count + 3, b.count))
            return SK_ERROR_INVALID_ARGUMENT;
        constexpr uint64_t stride = 36;
        const uint64_t count = uint64_t(ni) * nj;
        if (count > 0xFFFFFFFFu / stride) return SK_ERROR_LIMIT;
        const uint32_t required = uint32_t(count * stride);
        const uint32_t capacity = *byte_capacity;
        *byte_capacity = required;
        if (capacity < required || (required != 0 && !output)) return SK_ERROR_LIMIT;
        if (required == 0) return SK_OK;
        const DexelGrid &target_grid = *t->grid(axis);
        std::vector<Interval> x, y;
        uint8_t *dst = output;
        for (uint32_t j = 0; j < nj; ++j)
            for (uint32_t i = 0; i < ni; ++i) {
                grid->read(i0 + i, j0 + j, x);
                target_grid.read(i0 + i, j0 + j, y);
                RayComparison c = compare_ray(x, y);
                std::memcpy(dst, &c.leftover, 8);
                std::memcpy(dst + 8, &c.gouge, 8);
                std::memcpy(dst + 16, &c.largest_leftover, 8);
                std::memcpy(dst + 24, &c.largest_gouge, 8);
                std::memcpy(dst + 32, &c.gouge_source, 4);
                dst += stride;
            }
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_stock_mesh(sk_stock_handle stock, uint32_t tile_x, uint32_t tile_y, uint32_t tiles_x,
    uint32_t tiles_y, uint32_t flags, sk_mesh_handle *out_mesh) {
    return guarded([&]() -> sk_result {
        if (!out_mesh) return SK_ERROR_INVALID_ARGUMENT;
        out_mesh->id = 0;
        Stock *s = stocks().get(stock.id);
        if (!s) return SK_ERROR_INVALID_HANDLE;
        if (flags & ~uint32_t(SK_MESH_BOTTOMS | SK_MESH_MERGE | SK_MESH_CONTOUR)) return SK_ERROR_INVALID_ARGUMENT;
        if ((flags & SK_MESH_CONTOUR) && flags != SK_MESH_CONTOUR) return SK_ERROR_INVALID_ARGUMENT;
        const DexelGrid &z = s->z();
        if (uint64_t(tile_x) + tiles_x > z.tiles_across() || uint64_t(tile_y) + tiles_y > z.tiles_down())
            return SK_ERROR_INVALID_ARGUMENT;
        auto entry = std::make_unique<MeshEntry>();
        if (flags & SK_MESH_CONTOUR) {
            if (!s->grid(0) || !s->grid(1)) return SK_ERROR_UNSUPPORTED;
            ContourStats stats;
            build_contour(*s, tile_x, tile_y, tiles_x, tiles_y, entry->mesh, &stats);
            entry->unmatched = stats.unmatched;
        } else {
            PreviewOptions options;
            options.bottoms = flags & SK_MESH_BOTTOMS;
            options.merge = flags & SK_MESH_MERGE;
            build_preview(z, tile_x, tile_y, tiles_x, tiles_y, options, entry->mesh);
        }
        entry->mesh.colors.assign(entry->mesh.vertex_count(), 0xFFFFFFFFu);
        entry->stock = stock.id;
        for (uint32_t axis = 0; axis < 3; ++axis)
            if (const DexelGrid *g = s->grid(axis)) entry->rays[axis] = uint64_t(g->grid().count[0]) * g->grid().count[1];
        uint32_t id = meshes().add(std::move(entry));
        if (id == 0) return SK_ERROR_LIMIT;
        out_mesh->id = id;
        return SK_OK;
    });
}

SK_API void SK_CALL sk_mesh_destroy(sk_mesh_handle mesh) {
    guarded([&]() -> sk_result {
        meshes().remove(mesh.id);
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_mesh_get_info(sk_mesh_handle mesh, sk_mesh_info *out_info) {
    return guarded([&]() -> sk_result {
        if (!out_info) return SK_ERROR_INVALID_ARGUMENT;
        MeshEntry *m = meshes().get(mesh.id);
        if (!m) return SK_ERROR_INVALID_HANDLE;
        *out_info = sk_mesh_info{};
        out_info->struct_size = sizeof(sk_mesh_info);
        out_info->vertex_count = m->mesh.vertex_count();
        out_info->triangle_count = m->mesh.triangle_count();
        out_info->merged = m->mesh.merged ? 1 : 0;
        out_info->unmatched_edges = uint32_t(std::min<uint64_t>(m->unmatched, 0xFFFFFFFFu));
        return SK_OK;
    });
}

#define SK_MESH_COPY(name, field)                                                                  \
    SK_API sk_result SK_CALL name(sk_mesh_handle mesh, uint8_t *output, uint32_t *byte_capacity) { \
        return guarded([&]() -> sk_result {                                                       \
            MeshEntry *m = meshes().get(mesh.id);                                                  \
            if (!m) return SK_ERROR_INVALID_HANDLE;                                                \
            return copy_bytes(m->mesh.field, output, byte_capacity);                               \
        });                                                                                        \
    }

SK_MESH_COPY(sk_mesh_copy_positions, positions)
SK_MESH_COPY(sk_mesh_copy_normals, normals)
SK_MESH_COPY(sk_mesh_copy_indices, indices)
SK_MESH_COPY(sk_mesh_copy_colors, colors)
SK_MESH_COPY(sk_mesh_copy_triangle_sources, triangle_sources)
#undef SK_MESH_COPY

namespace {

/** 0xRRGGBBAA to the bytes R, G, B, A in memory order. */
uint32_t rgba_bytes(uint32_t rgba) {
    uint8_t bytes[4] = {uint8_t(rgba >> 24), uint8_t(rgba >> 16), uint8_t(rgba >> 8), uint8_t(rgba)};
    uint32_t packed;
    std::memcpy(&packed, bytes, 4);
    return packed;
}

} // namespace

SK_API sk_result SK_CALL sk_mesh_color_by_source(sk_mesh_handle mesh, const uint32_t *palette, uint32_t palette_count,
    uint32_t original, uint32_t fallback) {
    return guarded([&]() -> sk_result {
        MeshEntry *m = meshes().get(mesh.id);
        if (!m) return SK_ERROR_INVALID_HANDLE;
        if (palette_count > 0 && !palette) return SK_ERROR_INVALID_ARGUMENT;
        PreviewMesh &p = m->mesh;
        for (size_t k = 0; k < p.vertex_sources.size(); ++k) {
            uint32_t source = p.vertex_sources[k];
            uint32_t color = source == SK_SOURCE_STOCK ? original : source < palette_count ? palette[source] : fallback;
            p.colors[k] = rgba_bytes(color);
        }
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_mesh_color_by_ray(sk_mesh_handle mesh, uint32_t axis, const uint32_t *ray_colors,
    uint32_t ray_count) {
    return guarded([&]() -> sk_result {
        MeshEntry *m = meshes().get(mesh.id);
        if (!m) return SK_ERROR_INVALID_HANDLE;
        if (m->mesh.merged) return SK_ERROR_UNSUPPORTED;
        if (axis > 2 || ray_count < m->rays[axis] || (ray_count > 0 && !ray_colors)) return SK_ERROR_INVALID_ARGUMENT;
        PreviewMesh &p = m->mesh;
        for (size_t k = 0; k < p.vertex_rays.size(); ++k)
            if (p.vertex_axes[k] == axis) p.colors[k] = rgba_bytes(ray_colors[p.vertex_rays[k]]);
        return SK_OK;
    });
}

SK_API sk_result SK_CALL sk_mesh_color_by_deviation(sk_mesh_handle mesh, sk_stock_handle target, double tolerance,
    uint32_t on_target, uint32_t leftover, uint32_t gouge) {
    return guarded([&]() -> sk_result {
        MeshEntry *m = meshes().get(mesh.id);
        if (!m) return SK_ERROR_INVALID_HANDLE;
        Stock *s = stocks().get(m->stock), *t = stocks().get(target.id);
        if (!s || !t) return SK_ERROR_INVALID_HANDLE;
        if (m->mesh.quad_depths.size() * 4 != m->mesh.vertex_count()) return SK_ERROR_UNSUPPORTED;
        if (!std::isfinite(tolerance) || tolerance < 0) return SK_ERROR_INVALID_ARGUMENT;
        const uint32_t colors[3] = {rgba_bytes(on_target), rgba_bytes(leftover), rgba_bytes(gouge)};
        if (!color_by_deviation(m->mesh, *s, *t, tolerance, colors)) return SK_ERROR_INVALID_ARGUMENT;
        return SK_OK;
    });
}

} // extern "C"

