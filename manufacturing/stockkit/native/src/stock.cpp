#include "stock.hpp"
#include "components.hpp"

#include <algorithm>
#include <cmath>
#include <cstring>

#ifndef SK_UNIFORM_TILES
#define SK_UNIFORM_TILES 1
#endif

namespace stockkit {

DexelGrid::DexelGrid(const Grid &grid) : grid_(grid) {
    uniform_storage_ = SK_UNIFORM_TILES != 0;
    if (grid_.tile == 0) grid_.tile = 16;
    tiles_i_ = (grid_.count[0] + grid_.tile - 1) / grid_.tile;
    tiles_j_ = (grid_.count[1] + grid_.tile - 1) / grid_.tile;
    tiles_.resize(static_cast<size_t>(tiles_i_) * tiles_j_);
    revisions_.assign(tiles_.size(), 0);
    for (uint32_t tj = 0; tj < tiles_j_; ++tj)
        for (uint32_t ti = 0; ti < tiles_i_; ++ti) {
            auto &slot = tiles_[static_cast<size_t>(tj) * tiles_i_ + ti];
            slot = std::make_shared<Tile>();
            Tile &tile = *slot;
            tile.i0 = ti * grid_.tile;
            tile.j0 = tj * grid_.tile;
            tile.ni = std::min(grid_.tile, grid_.count[0] - tile.i0);
            tile.nj = std::min(grid_.tile, grid_.count[1] - tile.j0);
            if (!uniform_storage_) tile.materialise();
        }
}

uint32_t DexelGrid::tile_index(uint32_t i, uint32_t j, uint32_t &local) const {
    uint32_t ti = i / grid_.tile, tj = j / grid_.tile;
    uint32_t index = tj * tiles_i_ + ti;
    const Tile &tile = *tiles_[index];
    local = (j - tile.j0) * tile.ni + (i - tile.i0);
    return index;
}

DexelGrid::Tile &DexelGrid::mutable_tile(uint32_t index, bool dense) {
    std::shared_ptr<Tile> &slot = tiles_[index];
    if (slot.use_count() > 1) slot = std::make_shared<Tile>(*slot);
    ++revisions_[index];
    generation_.fetch_add(1, std::memory_order_relaxed);
    if (dense) slot->materialise();
    return *slot;
}

std::unique_ptr<DexelGrid::Snapshot> DexelGrid::snapshot() const {
    auto snapshot = std::make_unique<Snapshot>();
    snapshot->grid = grid_;
    snapshot->tiles = tiles_;
    return snapshot;
}

bool DexelGrid::restore(const Snapshot &snapshot, std::vector<uint8_t> *changed) {
    const Grid &g = snapshot.grid;
    if (g.axis != grid_.axis || g.origin[0] != grid_.origin[0] || g.origin[1] != grid_.origin[1] ||
        g.spacing != grid_.spacing || g.count[0] != grid_.count[0] || g.count[1] != grid_.count[1] ||
        g.tile != grid_.tile)
        return false;
    bool any_changed = false;
    for (size_t k = 0; k < tiles_.size(); ++k)
        if (tiles_[k] != snapshot.tiles[k]) {
            tiles_[k] = snapshot.tiles[k];
            ++revisions_[k];
            any_changed = true;
            if (changed) (*changed)[k] = 1;
        }
    if (any_changed) generation_.fetch_add(1, std::memory_order_relaxed);
    return true;
}

bool DexelGrid::Tile::matches(const Interval *values, uint32_t n) const {
    if (!uniform || n != used) return false;
    for (uint32_t k = 0; k < n; ++k)
        if (std::memcmp(&lo[k], &values[k].lo, sizeof(double)) || std::memcmp(&hi[k], &values[k].hi, sizeof(double)) ||
            std::memcmp(&lo_normal[3 * size_t(k)], values[k].lo_normal, 3 * sizeof(float)) ||
            std::memcmp(&hi_normal[3 * size_t(k)], values[k].hi_normal, 3 * sizeof(float)) ||
            lo_source[k] != values[k].lo_source || hi_source[k] != values[k].hi_source) return false;
    return true;
}

void DexelGrid::Tile::assign_uniform(const Interval *values, uint32_t n) {
    uniform = true;
    std::vector<uint32_t>().swap(first); std::vector<uint32_t>().swap(count); std::vector<uint32_t>().swap(capacity);
    std::vector<uint8_t>().swap(present);
    used = 0; grow(n); used = n;
    for (uint32_t k = 0; k < n; ++k) {
        lo[k] = values[k].lo; hi[k] = values[k].hi;
        std::copy_n(values[k].lo_normal, 3, &lo_normal[3 * size_t(k)]);
        std::copy_n(values[k].hi_normal, 3, &hi_normal[3 * size_t(k)]);
        lo_source[k] = values[k].lo_source; hi_source[k] = values[k].hi_source;
    }
    lo.shrink_to_fit(); hi.shrink_to_fit(); lo_normal.shrink_to_fit(); hi_normal.shrink_to_fit();
    lo_source.shrink_to_fit(); hi_source.shrink_to_fit();
    live = uint64_t(ni) * nj * n;
    refresh_bounds();
}

bool DexelGrid::Tile::write_uniform(uint32_t local, const Interval *values, uint32_t n) {
    if (!uniform) return false;
    const uint32_t rays = ni * nj;
    if (!used && n) {
        assign_uniform(values, n);
        if (rays > 1) { present.assign(rays, 0); present[local] = 1; live = n; }
        return true;
    }
    if (!n) {
        if (!used || !ray_count(local)) return true;
        if (present.empty()) present.assign(rays, 1);
        present[local] = 0; live -= used;
        if (!live) assign_uniform(nullptr, 0);
        return true;
    }
    if (!matches(values, n)) return false;
    if (!present.empty() && !present[local]) {
        present[local] = 1; live += n;
        if (live == uint64_t(rays) * n) std::vector<uint8_t>().swap(present);
    }
    return true;
}

void DexelGrid::Tile::materialise() {
    if (!uniform) return;
    const Tile original = *this;
    const uint32_t rays = ni * nj;
    uniform = false; first.resize(rays); count.resize(rays); capacity.resize(rays);
    used = 0; grow(static_cast<uint32_t>(live));
    for (uint32_t r = 0; r < rays; ++r) {
        const uint32_t n = original.ray_count(r);
        first[r] = used; count[r] = capacity[r] = n;
        for (uint32_t k = 0; k < n; ++k) {
            lo[used + k] = original.lo[k]; hi[used + k] = original.hi[k];
            std::copy_n(&original.lo_normal[3 * size_t(k)], 3, &lo_normal[3 * size_t(used + k)]);
            std::copy_n(&original.hi_normal[3 * size_t(k)], 3, &hi_normal[3 * size_t(used + k)]);
            lo_source[used + k] = original.lo_source[k]; hi_source[used + k] = original.hi_source[k];
        }
        used += n;
    }
    std::vector<uint8_t>().swap(present);
}

void DexelGrid::Tile::compress() {
    if (uniform) return;
    const uint32_t rays = ni * nj;
    uint32_t seed = 0; while (seed < rays && !count[seed]) ++seed;
    if (seed == rays) { assign_uniform(nullptr, 0); return; }
    const uint32_t n = count[seed], start = first[seed];
    std::vector<uint8_t> mask(rays, 0); uint32_t occupied = 0;
    for (uint32_t r = 0; r < rays; ++r) {
        if (!count[r]) continue;
        if (count[r] != n) return;
        const uint32_t at = first[r];
        if (std::memcmp(&lo[start], &lo[at], n * sizeof(double)) || std::memcmp(&hi[start], &hi[at], n * sizeof(double)) ||
            std::memcmp(&lo_normal[3 * size_t(start)], &lo_normal[3 * size_t(at)], 3 * n * sizeof(float)) ||
            std::memcmp(&hi_normal[3 * size_t(start)], &hi_normal[3 * size_t(at)], 3 * n * sizeof(float)) ||
            std::memcmp(&lo_source[start], &lo_source[at], n * sizeof(uint32_t)) ||
            std::memcmp(&hi_source[start], &hi_source[at], n * sizeof(uint32_t))) return;
        mask[r] = 1; ++occupied;
    }
    std::vector<Interval> values(n);
    for (uint32_t k = 0; k < n; ++k) {
        values[k].lo = lo[start + k]; values[k].hi = hi[start + k];
        std::copy_n(&lo_normal[3 * size_t(start + k)], 3, values[k].lo_normal);
        std::copy_n(&hi_normal[3 * size_t(start + k)], 3, values[k].hi_normal);
        values[k].lo_source = lo_source[start + k]; values[k].hi_source = hi_source[start + k];
    }
    assign_uniform(values.data(), n);
    if (occupied != rays) { present = std::move(mask); live = uint64_t(occupied) * n; }
}

void DexelGrid::Tile::grow(uint32_t slots) {
    size_t size = static_cast<size_t>(used) + slots;
    lo.resize(size);
    hi.resize(size);
    lo_normal.resize(size * 3);
    hi_normal.resize(size * 3);
    lo_source.resize(size);
    hi_source.resize(size);
}

/** Packs every ray's intervals to the front, dropping abandoned slots. */
void DexelGrid::Tile::compact() {
    if (uniform) return;
    Tile packed;
    packed.first.resize(first.size());
    packed.capacity.resize(first.size());
    uint64_t total = 0;
    for (uint32_t c : count) total += c;
    packed.used = 0;
    packed.grow(static_cast<uint32_t>(total));
    for (size_t r = 0; r < first.size(); ++r) {
        uint32_t from = first[r], n = count[r], to = packed.used;
        std::copy_n(lo.begin() + from, n, packed.lo.begin() + to);
        std::copy_n(hi.begin() + from, n, packed.hi.begin() + to);
        std::copy_n(lo_normal.begin() + 3 * size_t(from), 3 * n, packed.lo_normal.begin() + 3 * size_t(to));
        std::copy_n(hi_normal.begin() + 3 * size_t(from), 3 * n, packed.hi_normal.begin() + 3 * size_t(to));
        std::copy_n(lo_source.begin() + from, n, packed.lo_source.begin() + to);
        std::copy_n(hi_source.begin() + from, n, packed.hi_source.begin() + to);
        packed.first[r] = to;
        packed.capacity[r] = n;
        packed.used += n;
    }
    first.swap(packed.first);
    capacity.swap(packed.capacity);
    lo.swap(packed.lo);
    hi.swap(packed.hi);
    lo_normal.swap(packed.lo_normal);
    hi_normal.swap(packed.hi_normal);
    lo_source.swap(packed.lo_source);
    hi_source.swap(packed.hi_source);
    used = packed.used;
}

void DexelGrid::Tile::refresh_bounds() {
    top = -std::numeric_limits<double>::infinity();
    bottom = std::numeric_limits<double>::infinity();
    bounds_dirty = false;
    if (uniform) {
        if (live) { bottom = lo[0]; top = hi[used - 1]; }
        return;
    }
    for (size_t r = 0; r < count.size(); ++r) {
        if (count[r] == 0) continue;
        bottom = std::min(bottom, lo[first[r]]);
        top = std::max(top, hi[first[r] + count[r] - 1]);
    }
}

uint32_t DexelGrid::count(uint32_t i, uint32_t j) const {
    uint32_t local;
    return tiles_[tile_index(i, j, local)]->ray_count(local);
}

void DexelGrid::read(uint32_t i, uint32_t j, std::vector<Interval> &out) const {
    uint32_t local;
    const Tile &tile = *tiles_[tile_index(i, j, local)];
    out.resize(tile.ray_count(local));
    for (uint32_t k = 0; k < tile.ray_count(local); ++k) {
        uint32_t at = tile.ray_first(local) + k;
        Interval &v = out[k];
        v.lo = tile.lo[at];
        v.hi = tile.hi[at];
        std::copy_n(&tile.lo_normal[3 * size_t(at)], 3, v.lo_normal);
        std::copy_n(&tile.hi_normal[3 * size_t(at)], 3, v.hi_normal);
        v.lo_source = tile.lo_source[at];
        v.hi_source = tile.hi_source[at];
    }
}

RayView DexelGrid::view(uint32_t i, uint32_t j) const {
    uint32_t local;
    const Tile &tile = *tiles_[tile_index(i, j, local)];
    RayView view;
    view.count = tile.ray_count(local);
    if (view.count == 0) return view;
    const uint32_t at = tile.ray_first(local);
    view.lo = &tile.lo[at];
    view.hi = &tile.hi[at];
    view.lo_normal = &tile.lo_normal[3 * size_t(at)];
    view.hi_normal = &tile.hi_normal[3 * size_t(at)];
    view.lo_source = &tile.lo_source[at];
    view.hi_source = &tile.hi_source[at];
    return view;
}

void DexelGrid::write_local(Tile &tile, uint32_t local, const Interval *intervals, uint32_t n) {
    tile.bounds_dirty = true;
    tile.live -= tile.ray_count(local);
    tile.live += n;
    if (n > tile.capacity[local]) {
        // Abandon the old slots; compact once half of the tile is abandoned.
        if (tile.used > tile.live && tile.used - tile.live > tile.live + 64) tile.compact();
        tile.first[local] = tile.used;
        tile.capacity[local] = n + 1;
        tile.grow(n + 1);
        tile.used += n + 1;
    }
    uint32_t at = tile.ray_first(local);
    for (uint32_t k = 0; k < n; ++k, ++at) {
        tile.lo[at] = intervals[k].lo;
        tile.hi[at] = intervals[k].hi;
        std::copy_n(intervals[k].lo_normal, 3, &tile.lo_normal[3 * size_t(at)]);
        std::copy_n(intervals[k].hi_normal, 3, &tile.hi_normal[3 * size_t(at)]);
        tile.lo_source[at] = intervals[k].lo_source;
        tile.hi_source[at] = intervals[k].hi_source;
    }
    tile.count[local] = n;
}

void DexelGrid::write(uint32_t i, uint32_t j, const std::vector<Interval> &intervals) {
    uint32_t local;
    Tile &tile = mutable_tile(tile_index(i, j, local), false);
    const uint32_t n = static_cast<uint32_t>(intervals.size());
    if (uniform_storage_ && tile.write_uniform(local, intervals.data(), n)) return;
    tile.materialise();
    write_local(tile, local, intervals.data(), n);
}

MoveSweep::MoveSweep(const Tool &tool, const Motion &motion, uint32_t source)
    : cutting(tool.cutting, motion), motion(motion), source(source) {
    if (!motion.wire) for (const Band &band : tool.bands) bands.push_back({band.zone, SweptVolume(band.profile, motion)});
    reach = cutting.bounds();
    for (const auto &band : bands)
        for (int k = 0; k < 3; ++k) {
            reach.min[k] = std::min(reach.min[k], band.second.bounds().min[k]);
            reach.max[k] = std::max(reach.max[k], band.second.bounds().max[k]);
        }
}

bool DexelGrid::ray_range(const Bounds &b, RayRange &out) const {
    const double s = grid_.spacing;
    // Rays strictly inside the bounds across them; the bounds are closed but a
    // ray on them only grazes the tool.
    auto first_index = [&](double lo, double origin, uint32_t n) -> int64_t {
        double k = std::ceil((lo - origin) / s);
        return static_cast<int64_t>(std::max(0.0, std::min(k, double(n))));
    };
    auto last_index = [&](double hi, double origin, uint32_t n) -> int64_t {
        double k = std::floor((hi - origin) / s);
        return static_cast<int64_t>(std::max(-1.0, std::min(k, double(n) - 1)));
    };
    const uint32_t u = grid_.u_axis(), v = grid_.v_axis();
    out.i0 = first_index(b.min[u], grid_.origin[0], grid_.count[0]);
    out.i1 = last_index(b.max[u], grid_.origin[0], grid_.count[0]);
    out.j0 = first_index(b.min[v], grid_.origin[1], grid_.count[1]);
    out.j1 = last_index(b.max[v], grid_.origin[1], grid_.count[1]);
    return out.i0 <= out.i1 && out.j0 <= out.j1;
}

void DexelGrid::cut_owned(const MoveSweep &move, uint32_t index, uint32_t owner, uint32_t owners, bool measure,
    CutWorker &worker, bool adding) {
    if (grid_.count[0] == 0 || grid_.count[1] == 0) return;
    RayRange all;
    if (!ray_range(move.reach, all)) return;
    RayRange cutting;
    bool cuts = ray_range(move.cutting.bounds(), cutting);
    for (uint32_t tj = uint32_t(all.j0) / grid_.tile; tj <= uint32_t(all.j1) / grid_.tile; ++tj)
        for (uint32_t ti = uint32_t(all.i0) / grid_.tile; ti <= uint32_t(all.i1) / grid_.tile; ++ti) {
            // Diagonal ownership: moves along x or y alternate between owners.
            if ((ti + tj) % owners != owner) continue;
            const uint32_t tile_index = tj * tiles_i_ + ti;
            const Tile &tile = *tiles_[tile_index];
            const uint32_t w = grid_.axis;
            // Material to cut has to be in reach; a sweep that adds lands in empty tiles as well.
            if (!adding && (!(tile.top > move.reach.min[w]) || !(tile.bottom < move.reach.max[w]))) {
                ++worker.stats.tiles_skipped;
                continue;
            }
            MoveResult result;
            bool touched = false;
            if (cuts && (adding ? add_tile(tile_index, move.cutting, cutting, move.source, worker, result.removed)
                                : cut_tile(tile_index, move.cutting, cutting, move.source, worker, result.removed)))
                touched = true;
            // Bands measure the stock this move leaves behind.
            for (const auto &band : move.bands) {
                if (!measure || adding) break;
                RayRange range;
                if (!ray_range(band.second.bounds(), range)) continue;
                // The cut may have replaced a shared tile with a private copy.
                double contact = touch_tile(*tiles_[tile_index], band.second, range, worker);
                if (contact > 0) {
                    result.contact[band.first] += contact;
                    touched = true;
                }
            }
            if (touched && measure) worker.records.push_back({index, tile_index, result});
        }
}

bool DexelGrid::cut_tile(uint32_t index, const SweptVolume &sweep, const RayRange &range, uint32_t source,
    CutWorker &worker, double &removed_volume) {
    // Read through the shared tile; take a private copy only at the first write.
    Tile *writable = nullptr;
    const Tile *view = tiles_[index].get();
    CutStats &stats = worker.stats;
    std::vector<Span> &spans = worker.spans;
    std::vector<Interval> &scratch = worker.scratch;
    const double area = grid_.spacing * grid_.spacing;
    const uint32_t axis = grid_.axis;
    const double sweep_low = sweep.bounds().min[axis];
    const double sweep_high = sweep.bounds().max[axis];
    if (!(view->top > sweep_low) || !(view->bottom < sweep_high)) return false;
    uint32_t ia = std::max<uint32_t>(uint32_t(std::max<int64_t>(range.i0, 0)), view->i0);
    uint32_t ja = std::max<uint32_t>(uint32_t(std::max<int64_t>(range.j0, 0)), view->j0);
    if (range.i1 < int64_t(view->i0) || range.j1 < int64_t(view->j0)) return false;
    uint32_t ib = std::min<uint32_t>(uint32_t(range.i1), view->i0 + view->ni - 1);
    uint32_t jb = std::min<uint32_t>(uint32_t(range.j1), view->j0 + view->nj - 1);
    bool changed = false;
    double tile_lo = std::numeric_limits<double>::infinity(), tile_hi = -tile_lo;
    for (uint32_t j = ja; j <= jb; ++j)
        for (uint32_t i = ia; i <= ib; ++i) {
            uint32_t local = (j - view->j0) * view->ni + (i - view->i0);
            uint32_t n = view->ray_count(local);
            if (n == 0) continue;
            uint32_t first = view->ray_first(local);
            if (!(view->hi[first + n - 1] > sweep_low) || !(view->lo[first] < sweep_high)) continue;
            ++stats.rays_tested;
            if (axis == 2 && !(view->hi[first + n - 1] > sweep.floor_bound(ray_u(i), ray_v(j)))) continue;
            sweep.intersect(axis, ray_u(i), ray_v(j), spans);
            if (spans.empty()) continue;
            // Subtract every span from the ray.
            scratch.clear();
            RayCutChange change;
            for (uint32_t k = 0; k < n; ++k) {
                uint32_t at = first + k;
                Interval piece;
                piece.lo = view->lo[at];
                piece.hi = view->hi[at];
                std::copy_n(&view->lo_normal[3 * size_t(at)], 3, piece.lo_normal);
                std::copy_n(&view->hi_normal[3 * size_t(at)], 3, piece.hi_normal);
                piece.lo_source = view->lo_source[at];
                piece.hi_source = view->hi_source[at];
                subtract_spans(piece, spans, source, scratch, change, [] { return true; });
            }
            if (change.removed <= 0) continue;
            if (!writable) {
                writable = &mutable_tile(index);
                view = writable;
            }
            write_local(*writable, local, scratch.data(), static_cast<uint32_t>(scratch.size()));
            removed_volume += change.removed * area;
            tile_lo = std::min(tile_lo, change.low);
            tile_hi = std::max(tile_hi, change.high);
            ++stats.rays_changed;
            changed = true;
        }
    if (changed) { if (uniform_storage_) writable->compact(); writable->refresh_bounds(); if (uniform_storage_) writable->compress(); }
    if (changed && axis != 2 && !worker.marks.dirty.empty()) worker.marks.mark(axis, view->i0, tile_lo, tile_hi);
    return changed;
}

bool DexelGrid::add_tile(uint32_t index, const SweptVolume &sweep, const RayRange &range, uint32_t source,
    CutWorker &worker, double &added_volume) {
    Tile *writable = nullptr;
    const Tile *view = tiles_[index].get();
    CutStats &stats = worker.stats;
    std::vector<Span> &spans = worker.spans;
    std::vector<Interval> &scratch = worker.scratch;
    const double area = grid_.spacing * grid_.spacing;
    const uint32_t axis = grid_.axis;
    if (range.i1 < int64_t(view->i0) || range.j1 < int64_t(view->j0)) return false;
    uint32_t ia = std::max<uint32_t>(uint32_t(std::max<int64_t>(range.i0, 0)), view->i0);
    uint32_t ja = std::max<uint32_t>(uint32_t(std::max<int64_t>(range.j0, 0)), view->j0);
    uint32_t ib = std::min<uint32_t>(uint32_t(range.i1), view->i0 + view->ni - 1);
    uint32_t jb = std::min<uint32_t>(uint32_t(range.j1), view->j0 + view->nj - 1);
    bool changed = false;
    double tile_lo = std::numeric_limits<double>::infinity(), tile_hi = -tile_lo;
    for (uint32_t j = ja; j <= jb; ++j)
        for (uint32_t i = ia; i <= ib; ++i) {
            const uint32_t local = (j - view->j0) * view->ni + (i - view->i0);
            const uint32_t n = view->ray_count(local);
            const uint32_t first = view->ray_first(local);
            ++stats.rays_tested;
            sweep.intersect(axis, ray_u(i), ray_v(j), spans);
            if (spans.empty()) continue;
            // Merge the ray's intervals and the sweep's spans in order of their lower ends. A span's normals point
            // into the swept solid; the material it adds faces out of it.
            scratch.clear();
            double before = 0, after = 0, changed_lo = std::numeric_limits<double>::infinity(), changed_hi = -changed_lo;
            Interval open;
            bool have = false;
            auto take = [&](const Interval &next) {
                if (!have) { open = next; have = true; return; }
                if (next.lo <= open.hi) {
                    if (next.hi > open.hi) {
                        open.hi = next.hi;
                        std::copy_n(next.hi_normal, 3, open.hi_normal);
                        open.hi_source = next.hi_source;
                    }
                } else {
                    scratch.push_back(open);
                    open = next;
                }
            };
            uint32_t k = 0;
            size_t s = 0;
            while (k < n || s < spans.size()) {
                if (s >= spans.size() || (k < n && view->lo[first + k] <= spans[s].lo)) {
                    const uint32_t at = first + k++;
                    Interval piece;
                    piece.lo = view->lo[at];
                    piece.hi = view->hi[at];
                    std::copy_n(&view->lo_normal[3 * size_t(at)], 3, piece.lo_normal);
                    std::copy_n(&view->hi_normal[3 * size_t(at)], 3, piece.hi_normal);
                    piece.lo_source = view->lo_source[at];
                    piece.hi_source = view->hi_source[at];
                    before += piece.hi - piece.lo;
                    take(piece);
                } else {
                    const Span &span = spans[s++];
                    Interval piece;
                    piece.lo = span.lo;
                    piece.hi = span.hi;
                    for (int c = 0; c < 3; ++c) {
                        piece.lo_normal[c] = -span.lo_normal[c];
                        piece.hi_normal[c] = -span.hi_normal[c];
                    }
                    piece.lo_source = piece.hi_source = source;
                    changed_lo = std::min(changed_lo, span.lo);
                    changed_hi = std::max(changed_hi, span.hi);
                    take(piece);
                }
            }
            if (have) scratch.push_back(open);
            for (const Interval &piece : scratch) after += piece.hi - piece.lo;
            // A sweep inside the material already there changes nothing.
            if (!(after > before)) continue;
            if (!writable) {
                writable = &mutable_tile(index);
                view = writable;
            }
            write_local(*writable, local, scratch.data(), static_cast<uint32_t>(scratch.size()));
            added_volume += (after - before) * area;
            tile_lo = std::min(tile_lo, changed_lo);
            tile_hi = std::max(tile_hi, changed_hi);
            ++stats.rays_changed;
            changed = true;
        }
    if (changed) { if (uniform_storage_) writable->compact(); writable->refresh_bounds(); if (uniform_storage_) writable->compress(); }
    if (changed && axis != 2 && !worker.marks.dirty.empty()) worker.marks.mark(axis, view->i0, tile_lo, tile_hi);
    return changed;
}

double DexelGrid::touch_tile(const Tile &tile, const SweptVolume &sweep, const RayRange &range,
    CutWorker &worker) const {
    const uint32_t axis = grid_.axis;
    const double sweep_low = sweep.bounds().min[axis];
    const double sweep_high = sweep.bounds().max[axis];
    if (!(tile.top > sweep_low) || !(tile.bottom < sweep_high)) return 0;
    if (range.i1 < int64_t(tile.i0) || range.j1 < int64_t(tile.j0)) return 0;
    uint32_t ia = std::max<uint32_t>(uint32_t(std::max<int64_t>(range.i0, 0)), tile.i0);
    uint32_t ja = std::max<uint32_t>(uint32_t(std::max<int64_t>(range.j0, 0)), tile.j0);
    uint32_t ib = std::min<uint32_t>(uint32_t(range.i1), tile.i0 + tile.ni - 1);
    uint32_t jb = std::min<uint32_t>(uint32_t(range.j1), tile.j0 + tile.nj - 1);
    std::vector<Span> &spans = worker.spans;
    double overlap = 0;
    for (uint32_t j = ja; j <= jb; ++j)
        for (uint32_t i = ia; i <= ib; ++i) {
            uint32_t local = (j - tile.j0) * tile.ni + (i - tile.i0);
            uint32_t n = tile.ray_count(local);
            if (n == 0) continue;
            uint32_t first = tile.ray_first(local);
            if (!(tile.hi[first + n - 1] > sweep_low) || !(tile.lo[first] < sweep_high)) continue;
            if (axis == 2 && !(tile.hi[first + n - 1] > sweep.floor_bound(ray_u(i), ray_v(j)))) continue;
            sweep.intersect(axis, ray_u(i), ray_v(j), spans);
            for (const Span &span : spans)
                for (uint32_t k = 0; k < n; ++k) {
                    double lo = std::max(span.lo, tile.lo[first + k]);
                    double hi = std::min(span.hi, tile.hi[first + k]);
                    if (hi > lo) overlap += hi - lo;
                }
        }
    return overlap * grid_.spacing * grid_.spacing;
}

namespace {

constexpr uint32_t kSourceNone = 0xFFFFFFFEu;

} // namespace

RayComparison compare_ray(const std::vector<Interval> &stock, const std::vector<Interval> &target) {
    RayComparison result;
    result.gouge_source = kSourceNone;
    difference(stock, target, [&](double lo, double hi, const Interval *, const Interval *) {
        result.leftover += hi - lo;
        result.largest_leftover = std::max(result.largest_leftover, hi - lo);
    });
    difference(target, stock, [&](double lo, double hi, const Interval *below, const Interval *above) {
        result.gouge += hi - lo;
        if (hi - lo <= result.largest_gouge) return;
        result.largest_gouge = hi - lo;
        // The stock surface bounding the gouge was cut there; prefer the one
        // below it (a floor cut too deep), then the one above (a ceiling).
        if (below) result.gouge_source = below->hi_source;
        else if (above) result.gouge_source = above->lo_source;
        else result.gouge_source = kSourceNone;
    });
    return result;
}

void DexelGrid::pack() {
    for (uint32_t k = 0; k < tiles_.size(); ++k) {
        // Packing a tile without abandoned slots cannot change its layout.
        // In particular, don't detach an already packed snapshot tile just
        // because another component is being extracted from the same stock.
        const Tile &current = *tiles_[k];
        if (!current.bounds_dirty && (current.uniform || current.used == current.live)) continue;
        Tile &tile = mutable_tile(k, false);
        if (tile.used != tile.live) tile.compact();
        if (uniform_storage_) tile.compress();
        tile.refresh_bounds();
    }
}

uint64_t DexelGrid::interval_count() const {
    uint64_t total = 0;
    for (const auto &tile : tiles_) total += tile->live;
    return total;
}

double DexelGrid::volume() const {
    double total = 0;
    for (const auto &slot : tiles_) {
        const Tile &tile = *slot;
        // Keep the dense accumulation order, including its floating rounding.
        for (uint32_t r = 0; r < tile.ni * tile.nj; ++r)
            for (uint32_t k = 0; k < tile.ray_count(r); ++k)
                total += tile.hi[tile.ray_first(r) + k] - tile.lo[tile.ray_first(r) + k];
    }
    return total * grid_.spacing * grid_.spacing;
}

uint64_t DexelGrid::bytes() const {
    // Tiles shared with snapshots are counted in full here too.
    uint64_t total = sizeof(*this) + revisions_.capacity() * sizeof(uint64_t) + tiles_.capacity() * (sizeof(Tile) + sizeof(std::shared_ptr<Tile>));
    for (const auto &slot : tiles_) {
        const Tile &tile = *slot;
        total += tile.present.capacity();
        total += (tile.first.capacity() + tile.count.capacity() + tile.capacity.capacity()) * 4;
        total += (tile.lo.capacity() + tile.hi.capacity()) * 8;
        total += (tile.lo_normal.capacity() + tile.hi_normal.capacity()) * 4;
        total += (tile.lo_source.capacity() + tile.hi_source.capacity()) * 4;
    }
    return total;
}

void SurfaceMarks::reset(const Lattice &l) {
    lattice = l;
    tiles_x = (l.count[0] + l.tile - 1) / l.tile;
    tiles_y = (l.count[1] + l.tile - 1) / l.tile;
    dirty.assign(size_t(tiles_x) * tiles_y, 0);
}

void SurfaceMarks::mark(uint32_t axis, uint32_t i, double lo, double hi) {
    const double s = lattice.spacing, origin = lattice.origin[axis];
    const uint32_t n = lattice.count[axis];
    // One node of margin each way: a contoured edge looks for its crossing a
    // little past its ends.
    double first = std::floor((lo - origin) / s) - 1, last = std::ceil((hi - origin) / s) + 1;
    first = std::max(0.0, std::min(first, double(n) - 1));
    last = std::max(0.0, std::min(last, double(n) - 1));
    const uint32_t t0 = uint32_t(first) / lattice.tile, t1 = uint32_t(last) / lattice.tile;
    const uint32_t across = i / lattice.tile; // X rays: y index; Y rays: x index
    for (uint32_t t = t0; t <= t1; ++t)
        dirty[axis == 0 ? size_t(across) * tiles_x + t : size_t(t) * tiles_x + across] = 1;
}

Stock::Stock(const Lattice &lattice) : lattice_(lattice) {
    lattice_.axes |= 1u << 2;
    if (lattice_.tile == 0) lattice_.tile = 16;
    for (uint32_t axis = 0; axis < 3; ++axis)
        if (lattice_.has(axis)) grids_[axis] = std::make_unique<DexelGrid>(lattice_.grid(axis));
}

void Stock::cut(const std::vector<MoveSweep> &moves, MoveResult *results, CutStats *summary) {
    cached_components_.reset();
    record_cuts(moves);
    run(moves, results, summary, false);
}

void Stock::add(const std::vector<MoveSweep> &moves, MoveResult *results, CutStats *summary) {
    cached_components_.reset();
    if (!moves.empty()) { material_source_.reset(); material_trace_.reset(); }
    run(moves, results, summary, true);
}

bool Stock::mass_properties(double density, MassProperties &result) const {
    result = MassProperties{};
    const long double spacing = lattice_.spacing, area = spacing * spacing;
    // Coordinates relative to the lattice origin avoid subtracting moments
    // about a distant world origin. Two passes then accumulate the tensor
    // directly about the centroid, retaining small off-diagonal entries.
    auto columns = [&](auto visit) {
        const auto &rays = z();
        const auto &grid = rays.grid();
        for (uint32_t j = 0; j < grid.count[1]; ++j)
            for (uint32_t i = 0; i < grid.count[0]; ++i) {
                const auto ray = rays.view(i, j);
                for (uint32_t n = 0; n < ray.count; ++n) {
                    const long double lo = static_cast<long double>(ray.lo[n]) - lattice_.origin[2];
                    const long double height = static_cast<long double>(ray.hi[n]) - ray.lo[n];
                    visit(i * spacing, j * spacing, lo + height / 2, height);
                }
            }
    };
    // Every sum adds its columns in the same order on one thread, so how the
    // sums are split among threads leaves their rounding alone.
    long double weight = 0, first[3] = {};
    share(2, 1, [&](unsigned, uint32_t part) {
        long double one = 0, other = 0;
        if (part == 0)
            columns([&](long double x, long double y, long double, long double height) {
                one += height * x;
                other += height * y;
            });
        else
            columns([&](long double, long double, long double z, long double height) {
                one += height;
                other += height * z;
            });
        (part == 0 ? first[0] : weight) = one;
        first[part == 0 ? 1 : 2] = other;
    });
    if (weight == 0) return true;
    long double center[3];
    for (int k = 0; k < 3; ++k) center[k] = first[k] / weight;
    long double tensor[6] = {};
    share(3, 1, [&](unsigned, uint32_t part) {
        const auto transverse = spacing * spacing / 12;
        long double one = 0, other = 0;
        if (part == 0)
            columns([&](long double x, long double y, long double z, long double height) {
                const auto dx = x - center[0], dy = y - center[1], dz = z - center[2];
                const auto axial = height * height / 12;
                one += height * (dy * dy + dz * dz + transverse + axial);
                other += height * (dx * dx + dz * dz + transverse + axial);
            });
        else if (part == 1)
            columns([&](long double x, long double y, long double, long double height) {
                const auto dx = x - center[0], dy = y - center[1];
                one += height * (dx * dx + dy * dy + 2 * transverse);
                other -= height * dx * dy;
            });
        else
            columns([&](long double x, long double y, long double z, long double height) {
                const auto dx = x - center[0], dy = y - center[1], dz = z - center[2];
                one -= height * dx * dz;
                other -= height * dy * dz;
            });
        tensor[2 * part] = one;
        tensor[2 * part + 1] = other;
    });
    result.volume = double(weight * area);
    result.mass = double(weight * area * density);
    for (int k = 0; k < 3; ++k) result.center[k] = double(lattice_.origin[k] + center[k]);
    const int entries[6] = {0, 4, 8, 1, 2, 5};
    for (int k = 0; k < 6; ++k) result.inertia[entries[k]] = double(tensor[k] * area * density);
    result.inertia[3] = result.inertia[1];
    result.inertia[6] = result.inertia[2];
    result.inertia[7] = result.inertia[5];
    if (!std::isfinite(result.volume) || !std::isfinite(result.mass) || result.volume <= 0 || result.mass <= 0) return false;
    for (double value : result.center) if (!std::isfinite(value)) return false;
    for (double value : result.inertia) if (!std::isfinite(value)) return false;
    return result.inertia[0] > 0 && result.inertia[4] > 0 && result.inertia[8] > 0;
}

void Stock::run(const std::vector<MoveSweep> &moves, MoveResult *results, CutStats *summary, bool adding) {
    uint32_t tiles = 0;
    for (const auto &grid : grids_)
        if (grid) tiles += grid->tile_count();
    uint32_t owners = threads_ == 0 ? Pool::hardware() : threads_;
    owners = std::max<uint32_t>(1, std::min<uint32_t>({owners, tiles, uint32_t(moves.size())}));
    // Few moves are not worth waking threads for.
    if (moves.size() < 4) owners = 1;
    pool_.resize(std::max(pool_.size(), owners));
    owners = std::min(owners, pool_.size());
    workers_.resize(owners);
    const bool sides = grids_[0] || grids_[1];
    for (CutWorker &worker : workers_) {
        worker.stats = CutStats{};
        worker.records.clear();
        if (sides) worker.marks.reset(lattice_);
    }
    pool_.run(owners, [&](unsigned owner) {
        CutWorker &worker = workers_[owner];
        for (size_t k = 0; k < moves.size(); ++k)
            for (uint32_t axis = 0; axis < 3; ++axis)
                if (grids_[axis]) grids_[axis]->cut_owned(moves[k], uint32_t(k), owner, owners, axis == 2, worker, adding);
    });
    // Per-tile results of the Z grid, summed per move in tile order whatever the thread count.
    std::vector<CutWorker::Record> all;
    CutStats totals;
    for (CutWorker &worker : workers_) {
        all.insert(all.end(), worker.records.begin(), worker.records.end());
        totals.add(worker.stats);
    }
    stats_.add(totals);
    if (summary) *summary = totals;
    if (sides) touch_marked();
    std::sort(all.begin(), all.end(), [](const CutWorker::Record &a, const CutWorker::Record &b) {
        return a.move < b.move || (a.move == b.move && a.tile < b.tile);
    });
    std::fill(results, results + moves.size(), MoveResult{});
    for (const CutWorker::Record &r : all) {
        results[r.move].removed += r.result.removed;
        for (uint32_t z = 0; z < kZoneCount; ++z) results[r.move].contact[z] += r.result.contact[z];
    }
}

std::unique_ptr<Stock::Snapshot> Stock::snapshot() const {
    auto snapshot = std::make_unique<Snapshot>();
    snapshot->lattice = lattice_;
    snapshot->material_source = material_source_;
    snapshot->material_trace = material_trace_;
    for (uint32_t axis = 0; axis < 3; ++axis)
        if (grids_[axis]) snapshot->grids[axis] = grids_[axis]->snapshot();
    return snapshot;
}

bool Stock::restore(const Snapshot &snapshot) {
    if (!(snapshot.lattice == lattice_)) return false;
    cached_components_.reset();
    // A failed partial restore must never grant the target's stronger source
    // certificate to grids that have not all reached that snapshot yet.
    material_source_.reset();
    material_trace_.reset();
    SurfaceMarks marks;
    marks.reset(lattice_);
    for (uint32_t axis = 0; axis < 3; ++axis) {
        if (!grids_[axis]) continue;
        std::vector<uint8_t> changed(grids_[axis]->tile_count(), 0);
        if (!grids_[axis]->restore(*snapshot.grids[axis], &changed)) return false;
        if (axis == 2) continue;
        // A replaced X or Y tile may differ anywhere along its rays.
        const uint32_t across = grids_[axis]->tiles_across();
        for (uint32_t k = 0; k < changed.size(); ++k) {
            if (!changed[k]) continue;
            const uint32_t tu = k % across;
            if (axis == 0)
                for (uint32_t tx = 0; tx < marks.tiles_x; ++tx) marks.dirty[size_t(tu) * marks.tiles_x + tx] = 1;
            else
                for (uint32_t ty = 0; ty < marks.tiles_y; ++ty) marks.dirty[size_t(ty) * marks.tiles_x + tu] = 1;
        }
    }
    for (uint32_t k = 0; k < marks.dirty.size(); ++k)
        if (marks.dirty[k]) grids_[2]->touch(k);
    material_source_ = snapshot.material_source;
    material_trace_ = snapshot.material_trace;
    return true;
}

void Stock::touch_marked() {
    DexelGrid &z = *grids_[2];
    for (uint32_t k = 0; k < z.tile_count(); ++k)
        for (const CutWorker &worker : workers_)
            if (worker.marks.dirty[k]) {
                z.touch(k);
                break;
            }
}

void Stock::pack() {
    cached_components_.reset();
    for (const auto &grid : grids_)
        if (grid) grid->pack();
}

unsigned Stock::sharers() const {
    // Reading intervals is bound by memory, which a few threads already fill, and a small stock is done before they wake.
    constexpr unsigned most = 8;
    constexpr uint64_t least_intervals = 1 << 16;
    uint64_t intervals = 0;
    for (const auto &grid : grids_)
        if (grid) intervals += grid->interval_count();
    if (intervals < least_intervals) return 1;
    return std::min(most, threads_ == 0 ? Pool::hardware() : threads_);
}

void Stock::share(uint32_t rows, uint32_t grain, const std::function<void(unsigned, uint32_t)> &job) const {
    const unsigned workers = std::min(sharers(), (rows + grain - 1) / grain);
    pool_.resize(std::max(pool_.size(), workers));
    std::atomic<uint32_t> next{0};
    pool_.run(workers, [&](unsigned worker) {
        for (uint32_t begin; (begin = next.fetch_add(grain, std::memory_order_relaxed)) < rows;)
            for (uint32_t row = begin; row < std::min(begin + grain, rows); ++row) job(worker, row);
    });
}

std::shared_ptr<const Components> Stock::components() const {
    std::array<uint64_t, 3> gen = {
        grids_[0] ? grids_[0]->generation() : 0,
        grids_[1] ? grids_[1]->generation() : 0,
        grids_[2] ? grids_[2]->generation() : 0
    };
    if (!cached_components_ || cached_components_gen_ != gen) {
        cached_components_ = std::make_shared<Components>(*this);
        cached_components_gen_ = gen;
    }
    return cached_components_;
}

uint64_t Stock::bytes() const {
    uint64_t total = sizeof(Stock) + domain_bytes();
    for (const auto &grid : grids_)
        if (grid) total += grid->bytes();
    return total;
}

} // namespace stockkit
