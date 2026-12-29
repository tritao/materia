#pragma once
#include "stock.hpp"
#include <algorithm>
#include <cmath>
#include <limits>
#include <set>
#include <tuple>
#include <vector>

namespace stockkit {

struct MaterialPrism {
    double min_x, max_x, min_y, max_y;
    // Bottom face Z at (min_x,min_y), (max_x,min_y), (min_x,max_y), (max_x,max_y).
    double lo_z[4];
    // Top face Z at (min_x,min_y), (max_x,min_y), (min_x,max_y), (max_x,max_y).
    double hi_z[4];
};

/** Enclosing 8-vertex vertical convex prism partition of the Z-column model.
    Each prism covers an axis-aligned rectangle [min_x,max_x] x [min_y,max_y]
    with exact planar bottom and top faces. Every stored column ray interval
    in the rectangle is strictly enclosed at its ray center; outward axial
    growth at every ray center never exceeds `expansion` or one quarter of any
    adjacent axial gap in the same ray, and prism corners stay within the
    stock's axial extent plus `expansion`. Flat patches emit exact axis-aligned
    boxes (constant lo_z and hi_z). No transverse hole is ever filled. */
inline bool material_prisms(const Stock &stock, double expansion, uint32_t max_prisms,
        uint32_t budget, uint32_t &work, double &axial_margin,
        std::vector<MaterialPrism> &result) {
    work = 0;
    axial_margin = 0;
    result.clear();
    auto consume = [&]() {
        if (work == budget) return false;
        ++work;
        return true;
    };
    auto allowance = [](double value, double amount, bool upper) {
        double bound = upper ? value + amount : value - amount;
        if (!std::isfinite(bound)) return value;
        auto error = [&]() { return upper ? bound - value : value - bound; };
        if (error() > amount) bound = std::nextafter(bound, value);
        return error() >= 0 && error() <= amount ? bound : value;
    };

    struct Cell {
        double lo, hi, lo_floor, hi_ceiling;
        uint32_t interval;
    };
    auto make_cell = [&](const RayView &ray, uint32_t n) -> Cell {
        double below = n > 0 ? std::min(expansion, (ray.lo[n] - ray.hi[n - 1]) / 4.0) : expansion;
        double above = n + 1 < ray.count ? std::min(expansion, (ray.lo[n + 1] - ray.hi[n]) / 4.0) : expansion;
        return Cell{
            ray.lo[n], ray.hi[n],
            allowance(ray.lo[n], below, false),
            allowance(ray.hi[n], above, true),
            n
        };
    };

    const auto &rays = stock.z();
    const auto &grid = rays.grid();
    const uint32_t nx = grid.count[0], ny = grid.count[1];
    if (nx == 0 || ny == 0) return true;
    if (uint64_t(nx) * uint64_t(ny) > uint64_t(budget)) {
        work = budget;
        return false;
    }

    double stock_min_z = std::numeric_limits<double>::infinity();
    double stock_max_z = -std::numeric_limits<double>::infinity();
    for (uint32_t j = 0; j < ny; ++j) {
        for (uint32_t i = 0; i < nx; ++i) {
            const auto ray = rays.view(i, j);
            if (ray.count == 0) continue;
            if (ray.lo[0] < stock_min_z) stock_min_z = ray.lo[0];
            if (ray.hi[ray.count - 1] > stock_max_z) stock_max_z = ray.hi[ray.count - 1];
        }
    }
    if (!std::isfinite(stock_min_z) || !std::isfinite(stock_max_z)) return true;
    const double corner_min_z = allowance(stock_min_z, expansion, false);
    const double corner_max_z = allowance(stock_max_z, expansion, true);

    std::vector<uint8_t> used_small(size_t(nx) * size_t(ny), 0);
    std::set<std::tuple<uint32_t, uint32_t, uint32_t>> used_large;
    auto is_used = [&](uint32_t i, uint32_t j, uint32_t n) -> bool {
        if (n < 8) return (used_small[size_t(j) * nx + i] & (uint8_t(1) << n)) != 0;
        return used_large.find({i, j, n}) != used_large.end();
    };
    auto mark_used = [&](uint32_t i, uint32_t j, uint32_t n) {
        if (n < 8) used_small[size_t(j) * nx + i] |= uint8_t(1) << n;
        else used_large.insert({i, j, n});
    };

    auto match_neighbor = [&](uint32_t i, uint32_t j, double ref_lo, double ref_hi,
                              Cell &out, bool &exhausted) -> bool {
        if (!consume()) {
            exhausted = true;
            return false;
        }
        const auto ray = rays.view(i, j);
        if (ray.count == 0) return false;
        uint32_t m = 0;
        if (ray.count > 4) {
            const double *it = std::upper_bound(ray.hi, ray.hi + ray.count, ref_lo);
            m = uint32_t(it - ray.hi);
        }
        bool found = false;
        double best_overlap = 0.0;
        uint32_t best_m = 0;
        for (; m < ray.count; ++m) {
            if (ray.lo[m] >= ref_hi) break;
            if (ray.hi[m] <= ref_lo) continue;
            if (is_used(i, j, m)) continue;
            double overlap = std::min(ray.hi[m], ref_hi) - std::max(ray.lo[m], ref_lo);
            if (!found || overlap > best_overlap) {
                found = true;
                best_overlap = overlap;
                best_m = m;
            }
        }
        if (!found) return false;
        out = make_cell(ray, best_m);
        return true;
    };

    struct Sums {
        double dlo = 0, i_dlo = 0, j_dlo = 0;
        double dhi = 0, i_dhi = 0, j_dhi = 0;
        double min_lo = std::numeric_limits<double>::infinity();
        double max_lo = -std::numeric_limits<double>::infinity();
        double min_hi = std::numeric_limits<double>::infinity();
        double max_hi = -std::numeric_limits<double>::infinity();
        double max_lo_floor = -std::numeric_limits<double>::infinity();
        double min_hi_ceiling = std::numeric_limits<double>::infinity();
    };
    auto add_cell_to_sums = [](Sums &s, uint32_t di, uint32_t dj, const Cell &c,
                               double lo0, double hi0) {
        double dlo = c.lo - lo0, dhi = c.hi - hi0;
        double x = double(di), y = double(dj);
        s.dlo += dlo;
        s.i_dlo += x * dlo;
        s.j_dlo += y * dlo;
        s.dhi += dhi;
        s.i_dhi += x * dhi;
        s.j_dhi += y * dhi;
        if (c.lo < s.min_lo) s.min_lo = c.lo;
        if (c.lo > s.max_lo) s.max_lo = c.lo;
        if (c.hi < s.min_hi) s.min_hi = c.hi;
        if (c.hi > s.max_hi) s.max_hi = c.hi;
        if (c.lo_floor > s.max_lo_floor) s.max_lo_floor = c.lo_floor;
        if (c.hi_ceiling < s.min_hi_ceiling) s.min_hi_ceiling = c.hi_ceiling;
    };

    struct PlaneFit {
        double a_lo = 0, b_lo = 0, c_lo = 0;
        double a_hi = 0, b_hi = 0, c_hi = 0;
        double growth = 0;
    };

    std::vector<Cell> cells, strip, next_cells;

    // Fit and strictly certify an enclosing prism over nw x nh cells.
    // `cells` holds the existing w x h subrectangle; `strip` holds the new
    // cells (either right strip dx x h if grow_x, or top strip w x dy).
    auto try_fit = [&](const Sums &s, uint32_t w, uint32_t h,
                       bool grow_x, uint32_t delta, PlaneFit &fit) -> bool {
        const uint32_t nw = grow_x ? w + delta : w;
        const uint32_t nh = grow_x ? h : h + delta;
        // Fast path: flat axis-aligned box already fits within allowance.
        if (s.min_lo >= s.max_lo_floor && s.max_hi <= s.min_hi_ceiling &&
            s.max_lo < s.min_hi) {
            fit.a_lo = 0; fit.b_lo = 0; fit.c_lo = s.min_lo;
            fit.a_hi = 0; fit.b_hi = 0; fit.c_hi = s.max_hi;
            fit.growth = std::max(s.max_lo - s.min_lo, s.max_hi - s.min_hi);
            return true;
        }
        if (expansion <= 0.0) return false;

        const double cx = 0.5 * double(nw - 1);
        const double cy = 0.5 * double(nh - 1);
        double a_lo = 0, b_lo = 0, a_hi = 0, b_hi = 0;
        const bool flat_lo = (s.max_lo - s.min_lo) <= 1e-12;
        const bool flat_hi = (s.max_hi - s.min_hi) <= 1e-12;
        if (nw > 1) {
            const double sum_uu = double(nh) * double(nw) * (double(nw) * double(nw) - 1.0) / 12.0;
            if (!flat_lo) a_lo = (s.i_dlo - cx * s.dlo) / sum_uu;
            if (!flat_hi) a_hi = (s.i_dhi - cx * s.dhi) / sum_uu;
        }
        if (nh > 1) {
            const double sum_vv = double(nw) * double(nh) * (double(nh) * double(nh) - 1.0) / 12.0;
            if (!flat_lo) b_lo = (s.j_dlo - cy * s.dlo) / sum_vv;
            if (!flat_hi) b_hi = (s.j_dhi - cy * s.dhi) / sum_vv;
        }

        const double half_lo = 0.5 * (std::abs(a_lo) + std::abs(b_lo));
        const double half_hi = 0.5 * (std::abs(a_hi) + std::abs(b_hi));
        // Cap per-cell corner extrapolation at 2*spacing (slopes up to ~76 deg)
        // so steep planar faces coalesce cleanly while near-vertical edges do
        // not overshoot adjacent kerf gaps.
        const double max_half = 2.0 * grid.spacing;
        if (half_lo > max_half || half_hi > max_half) return false;

        auto cell_at = [&](uint32_t di, uint32_t dj) -> const Cell & {
            if (grow_x) {
                return di < w ? cells[size_t(dj) * w + di]
                              : strip[size_t(dj) * delta + (di - w)];
            }
            return dj < h ? cells[size_t(dj) * w + di]
                          : strip[size_t(dj - h) * w + di];
        };

        double c_lo = std::numeric_limits<double>::infinity();
        double c_hi = -std::numeric_limits<double>::infinity();
        for (uint32_t dj = 0; dj < nh; ++dj) {
            const double v = double(dj) - cy;
            for (uint32_t di = 0; di < nw; ++di) {
                const double u = double(di) - cx;
                const Cell &c = cell_at(di, dj);
                const double need_lo = c.lo - (a_lo * u + b_lo * v);
                if (need_lo < c_lo) c_lo = need_lo;
                const double need_hi = c.hi - (a_hi * u + b_hi * v);
                if (need_hi > c_hi) c_hi = need_hi;
            }
        }
        if (!std::isfinite(c_lo) || !std::isfinite(c_hi)) return false;

        const double hx = 0.5 * double(nw), hy = 0.5 * double(nh);
        const double eps = std::numeric_limits<double>::epsilon();
        // Nudge outward by a few ULPs of the corner magnitude so bilinear
        // evaluation from the 4 prism corners strictly encloses every ray.
        const double lo_scale = std::max(1.0, std::abs(c_lo) + std::abs(a_lo) * hx + std::abs(b_lo) * hy);
        const double hi_scale = std::max(1.0, std::abs(c_hi) + std::abs(a_hi) * hx + std::abs(b_hi) * hy);
        if (a_lo != 0.0 || b_lo != 0.0) c_lo -= 8.0 * eps * lo_scale;
        if (a_hi != 0.0 || b_hi != 0.0) c_hi += 8.0 * eps * hi_scale;

        double corner_lo[4], corner_hi[4];
        const double cxs[4] = {-hx, +hx, -hx, +hx};
        const double cys[4] = {-hy, -hy, +hy, +hy};
        for (int k = 0; k < 4; ++k) {
            corner_lo[k] = a_lo * cxs[k] + b_lo * cys[k] + c_lo;
            corner_hi[k] = a_hi * cxs[k] + b_hi * cys[k] + c_hi;
            if (!(corner_hi[k] - corner_lo[k] > 1e-5) ||
                !std::isfinite(corner_lo[k]) || !std::isfinite(corner_hi[k]))
                return false;
            if (corner_lo[k] < corner_min_z || corner_hi[k] > corner_max_z)
                return false;
        }

        const bool tilted_lo = (a_lo != 0.0 || b_lo != 0.0);
        const bool tilted_hi = (a_hi != 0.0 || b_hi != 0.0);
        double max_growth = 0.0;
        for (uint32_t dj = 0; dj < nh; ++dj) {
            const double fv = (double(dj) + 0.5) / double(nh);
            const double v = double(dj) - cy;
            for (uint32_t di = 0; di < nw; ++di) {
                const double fu = (double(di) + 0.5) / double(nw);
                const double u = double(di) - cx;
                const Cell &c = cell_at(di, dj);
                const double zlo_lin = a_lo * u + b_lo * v + c_lo;
                const double zhi_lin = a_hi * u + b_hi * v + c_hi;
                const double zlo = tilted_lo
                    ? ((1.0 - fu) * (1.0 - fv) * corner_lo[0]
                        + fu * (1.0 - fv) * corner_lo[1]
                        + (1.0 - fu) * fv * corner_lo[2]
                        + fu * fv * corner_lo[3])
                    : zlo_lin;
                const double zhi = tilted_hi
                    ? ((1.0 - fu) * (1.0 - fv) * corner_hi[0]
                        + fu * (1.0 - fv) * corner_hi[1]
                        + (1.0 - fu) * fv * corner_hi[2]
                        + fu * fv * corner_hi[3])
                    : zhi_lin;
                if (zlo > c.lo || zlo_lin > c.lo || zlo < c.lo_floor || zlo_lin < c.lo_floor) return false;
                if (zhi < c.hi || zhi_lin < c.hi || zhi > c.hi_ceiling || zhi_lin > c.hi_ceiling) return false;
                const double glo = c.lo - std::min(zlo, zlo_lin);
                const double ghi = std::max(zhi, zhi_lin) - c.hi;
                if (glo > max_growth) max_growth = glo;
                if (ghi > max_growth) max_growth = ghi;
            }
        }
        fit.a_lo = a_lo; fit.b_lo = b_lo; fit.c_lo = c_lo;
        fit.a_hi = a_hi; fit.b_hi = b_hi; fit.c_hi = c_hi;
        fit.growth = max_growth;
        return true;
    };

    for (uint32_t j0 = 0; j0 < ny; ++j0) {
        if (!consume()) return false;
        for (uint32_t i0 = 0; i0 < nx; ++i0) {
            if (!consume()) return false;
            const auto ray = rays.view(i0, j0);
            for (uint32_t n = 0; n < ray.count; ++n) {
                if (is_used(i0, j0, n)) continue;
                if (!consume()) return false;
                if (result.size() == max_prisms) return false;

                Cell seed = make_cell(ray, n);
                const double lo0 = seed.lo, hi0 = seed.hi;
                uint32_t w = 1, h = 1;
                cells.clear();
                cells.push_back(seed);
                Sums sums{};
                add_cell_to_sums(sums, 0, 0, seed, lo0, hi0);
                PlaneFit fit{};
                fit.c_lo = seed.lo;
                fit.c_hi = seed.hi;
                fit.growth = 0.0;

                bool can_x = (i0 + 1 < nx), can_y = (j0 + 1 < ny);
                uint32_t step_x = 1, step_y = 1;
                bool prefer_x = false;

                while (can_x || can_y) {
                    bool try_x;
                    if (can_x && can_y) {
                        try_x = prefer_x;
                        prefer_x = !prefer_x;
                    } else {
                        try_x = can_x;
                    }
                    bool exhausted = false;
                    if (try_x) {
                        const uint32_t dx = std::min(step_x, nx - (i0 + w));
                        strip.resize(size_t(h) * dx);
                        Sums cand_sums = sums;
                        bool ok = true;
                        for (uint32_t dj = 0; dj < h && ok; ++dj) {
                            double ref_lo = cells[size_t(dj) * w + (w - 1)].lo;
                            double ref_hi = cells[size_t(dj) * w + (w - 1)].hi;
                            for (uint32_t k = 0; k < dx; ++k) {
                                Cell c{};
                                if (!match_neighbor(i0 + w + k, j0 + dj, ref_lo, ref_hi, c, exhausted)) {
                                    ok = false;
                                    break;
                                }
                                strip[size_t(dj) * dx + k] = c;
                                add_cell_to_sums(cand_sums, w + k, dj, c, lo0, hi0);
                                ref_lo = c.lo;
                                ref_hi = c.hi;
                            }
                        }
                        if (exhausted) return false;
                        PlaneFit cand_fit{};
                        if (ok && try_fit(cand_sums, w, h, true, dx, cand_fit)) {
                            const uint32_t nw = w + dx;
                            next_cells.resize(size_t(h) * nw);
                            for (uint32_t dj = 0; dj < h; ++dj) {
                                std::copy_n(&cells[size_t(dj) * w], w, &next_cells[size_t(dj) * nw]);
                                std::copy_n(&strip[size_t(dj) * dx], dx, &next_cells[size_t(dj) * nw + w]);
                            }
                            cells.swap(next_cells);
                            w = nw;
                            sums = cand_sums;
                            fit = cand_fit;
                            if (i0 + w == nx) can_x = false;
                            else step_x = std::min(step_x * 2, nx - (i0 + w));
                        } else {
                            if (step_x == 1) can_x = false;
                            else step_x /= 2;
                        }
                    } else {
                        const uint32_t dy = std::min(step_y, ny - (j0 + h));
                        strip.resize(size_t(dy) * w);
                        Sums cand_sums = sums;
                        bool ok = true;
                        for (uint32_t di = 0; di < w && ok; ++di) {
                            double ref_lo = cells[size_t(h - 1) * w + di].lo;
                            double ref_hi = cells[size_t(h - 1) * w + di].hi;
                            for (uint32_t k = 0; k < dy; ++k) {
                                Cell c{};
                                if (!match_neighbor(i0 + di, j0 + h + k, ref_lo, ref_hi, c, exhausted)) {
                                    ok = false;
                                    break;
                                }
                                strip[size_t(k) * w + di] = c;
                                add_cell_to_sums(cand_sums, di, h + k, c, lo0, hi0);
                                ref_lo = c.lo;
                                ref_hi = c.hi;
                            }
                        }
                        if (exhausted) return false;
                        PlaneFit cand_fit{};
                        if (ok && try_fit(cand_sums, w, h, false, dy, cand_fit)) {
                            cells.insert(cells.end(), strip.begin(), strip.end());
                            h += dy;
                            sums = cand_sums;
                            fit = cand_fit;
                            if (j0 + h == ny) can_y = false;
                            else step_y = std::min(step_y * 2, ny - (j0 + h));
                        } else {
                            if (step_y == 1) can_y = false;
                            else step_y /= 2;
                        }
                    }
                }

                for (uint32_t dj = 0; dj < h; ++dj) {
                    for (uint32_t di = 0; di < w; ++di) {
                        mark_used(i0 + di, j0 + dj, cells[size_t(dj) * w + di].interval);
                    }
                }

                MaterialPrism out{};
                out.min_x = grid.origin[0] + (double(i0) - 0.5) * grid.spacing;
                out.max_x = grid.origin[0] + (double(i0 + w) - 0.5) * grid.spacing;
                out.min_y = grid.origin[1] + (double(j0) - 0.5) * grid.spacing;
                out.max_y = grid.origin[1] + (double(j0 + h) - 0.5) * grid.spacing;
                const double hx = 0.5 * double(w), hy = 0.5 * double(h);
                const double xs[4] = {-hx, +hx, -hx, +hx};
                const double ys[4] = {-hy, -hy, +hy, +hy};
                for (int k = 0; k < 4; ++k) {
                    out.lo_z[k] = fit.a_lo * xs[k] + fit.b_lo * ys[k] + fit.c_lo;
                    out.hi_z[k] = fit.a_hi * xs[k] + fit.b_hi * ys[k] + fit.c_hi;
                }
                axial_margin = std::max(axial_margin, fit.growth);
                result.push_back(out);
            }
        }
    }
    return true;
}

} // namespace stockkit
