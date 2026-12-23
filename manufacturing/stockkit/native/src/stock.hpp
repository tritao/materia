#pragma once

#include "pool.hpp"
#include "sweep.hpp"
#include "tool.hpp"

#include <algorithm>
#include <array>
#include <atomic>
#include <cstdint>
#include <limits>
#include <memory>
#include <vector>

namespace stockkit {

struct MaterialSource;
struct MaterialTrace;
struct WitnessProofs;
class Components;

constexpr uint32_t kSourceStock = 0xFFFFFFFFu;

/**
 * One grid of rays along `axis`. Ray (i, j) passes through (u, v) =
 * (origin[0] + i * spacing, origin[1] + j * spacing), where u and v are the
 * other two world axes in increasing order: (x, y) for Z rays, (y, z) for X
 * rays and (x, z) for Y rays.
 */
struct Grid {
    uint32_t axis = 2;
    double origin[2] = {0, 0};
    double spacing = 0;
    uint32_t count[2] = {0, 0};
    uint32_t tile = 16;

    uint32_t u_axis() const { return axis == 0 ? 1 : 0; }
    uint32_t v_axis() const { return axis == 2 ? 1 : 2; }
};

/**
 * A cell-centred lattice: node (i, j, k) sits at origin + (i, j, k) *
 * spacing, and each axis in `axes` (bit 1 << axis) has a grid of rays
 * through the nodes. The Z grid is always present.
 */
struct Lattice {
    uint32_t axes = 4;
    double origin[3] = {0, 0, 0};
    double spacing = 0;
    uint32_t count[3] = {0, 0, 0};
    uint32_t tile = 16;

    bool has(uint32_t axis) const { return (axes >> axis) & 1; }
    Grid grid(uint32_t axis) const {
        Grid g;
        g.axis = axis;
        g.origin[0] = origin[g.u_axis()];
        g.origin[1] = origin[g.v_axis()];
        g.spacing = spacing;
        g.count[0] = count[g.u_axis()];
        g.count[1] = count[g.v_axis()];
        g.tile = tile;
        return g;
    }
    bool operator==(const Lattice &o) const {
        return axes == o.axes && spacing == o.spacing && tile == o.tile && std::equal(origin, origin + 3, o.origin) &&
            std::equal(count, count + 3, o.count);
    }
};

/** One material interval with its end data, used when reading or rewriting a ray. */
struct Interval {
    double lo, hi;
    float lo_normal[3], hi_normal[3];
    uint32_t lo_source, hi_source;
};

/** Subtract sorted sweep spans using the same boundary arithmetic for cutting
    and read-only pending-cut queries. consume bounds interval/span work for
    queries; cutting uses an always-true callback. */
struct RayCutChange {
    double removed = 0;
    double low = std::numeric_limits<double>::infinity(), high = -low;
};
template <typename Consume>
inline bool subtract_spans(Interval piece, const std::vector<Span> &spans,
        uint32_t source, std::vector<Interval> &result, RayCutChange &change, Consume consume) {
    if (!consume()) return false;
    for (const Span &span : spans) {
        if (!consume()) return false;
        if (span.hi <= piece.lo) continue;
        if (span.lo >= piece.hi) break;
        if (span.lo > piece.lo) {
            Interval below = piece;
            below.hi = span.lo;
            std::copy_n(span.lo_normal, 3, below.hi_normal);
            below.hi_source = source;
            result.push_back(below);
        }
        change.removed += std::min(span.hi, piece.hi) - std::max(span.lo, piece.lo);
        change.low = std::min(change.low, std::max(span.lo, piece.lo));
        change.high = std::max(change.high, std::min(span.hi, piece.hi));
        if (span.hi >= piece.hi) { piece.lo = piece.hi; break; }
        piece.lo = span.hi;
        std::copy_n(span.hi_normal, 3, piece.lo_normal);
        piece.lo_source = source;
    }
    if (piece.hi > piece.lo) result.push_back(piece);
    return true;
}

struct MassProperties {
    double volume = 0, mass = 0, center[3] = {}, inertia[9] = {};
};

/** Everything one move sweeps: the cutting solid removes material, the bands only touch it. */
struct MoveSweep {
    MoveSweep(const Tool &tool, const Motion &motion, uint32_t source);

    SweptVolume cutting;
    Motion motion;
    std::vector<std::pair<uint32_t, SweptVolume>> bands; // zone, sweep
    uint32_t source;
    Bounds reach; // union of all the bounds
};

/** What one move did: material removed, and stock its shank and holder bands overlapped afterwards. */
struct MoveResult {
    double removed = 0;
    double contact[kZoneCount] = {0, 0, 0};
};

/** One ray of a stock compared with a target; see sk_ray_comparison. */
struct RayComparison {
    double leftover = 0, gouge = 0, largest_leftover = 0, largest_gouge = 0;
    uint32_t gouge_source;
};

/**
 * The parts of `a` outside `b`, calling `stretch(lo, hi, below, above)` for
 * each, where `below` and `above` are the `b` intervals touching it from
 * below and above (null when the stretch ends at an `a` endpoint instead).
 */
template <typename F>
inline void difference(const std::vector<Interval> &a, const std::vector<Interval> &b, F &&stretch) {
    size_t k = 0;
    for (const Interval &piece : a) {
        double lo = piece.lo;
        const Interval *below = nullptr;
        while (k < b.size() && b[k].hi <= lo) ++k;
        size_t m = k;
        while (lo < piece.hi) {
            if (m < b.size() && b[m].lo <= lo) {
                // Inside b: skip past it.
                below = &b[m];
                lo = std::max(lo, b[m].hi);
                ++m;
                continue;
            }
            double hi = piece.hi;
            const Interval *above = nullptr;
            if (m < b.size() && b[m].lo < piece.hi) {
                hi = b[m].lo;
                above = &b[m];
            }
            if (hi > lo) stretch(lo, hi, below && below->hi == lo ? below : nullptr, above);
            lo = hi;
        }
    }
}

/** Compares two sorted interval lists: `stock` against `target`. */
RayComparison compare_ray(const std::vector<Interval> &stock, const std::vector<Interval> &target);

struct CutStats {
    uint64_t rays_changed = 0;
    uint64_t rays_tested = 0;
    uint64_t tiles_skipped = 0;

    void add(const CutStats &o) {
        rays_changed += o.rays_changed;
        rays_tested += o.rays_tested;
        tiles_skipped += o.tiles_skipped;
    }
};

/**
 * Z-grid tiles whose footprint (in x and y) holds X or Y rays that changed.
 * A contoured mesh reads all three grids, so these tiles take a new revision
 * too: a finishing pass that moves a wall less than a spacing may change no
 * Z ray at all.
 */
struct SurfaceMarks {
    Lattice lattice;
    uint32_t tiles_x = 0, tiles_y = 0;
    std::vector<uint8_t> dirty; // one flag per Z tile, row by row

    void reset(const Lattice &l);
    /**
     * Rays of the grid along `axis` (0 or 1) with first index `i` changed
     * between `lo` and `hi` along them: flags the Z tiles holding the nodes
     * of the lattice edges that stretch touches, with a node to spare each
     * way. One call covers a whole X or Y tile, whose rays lie in one row
     * (or column) of Z tiles.
     */
    void mark(uint32_t axis, uint32_t i, double lo, double hi);
};

/** Per-thread scratch and results for one cut. */
struct CutWorker {
    std::vector<Span> spans;
    std::vector<Interval> scratch;
    CutStats stats;
    struct Record { uint32_t move, tile; MoveResult result; };
    std::vector<Record> records;
    SurfaceMarks marks;
};

/** One ray's intervals where the grid stores them; valid until the grid changes. */
struct RayView {
    const double *lo = nullptr, *hi = nullptr;
    const float *lo_normal = nullptr, *hi_normal = nullptr; // xyz per interval
    const uint32_t *lo_source = nullptr, *hi_source = nullptr;
    uint32_t count = 0;
};

/**
 * One tiled grid of dexels (see Grid). Each tile stores its intervals field
 * by field (depths, normals and sources in separate arrays); each ray owns a
 * slot range in its tile and is moved to the end of the tile's arrays when it
 * outgrows it. A tile keeps the furthest and nearest material along its rays,
 * so a move whose sweep lies wholly beyond either skips the tile.
 */
class DexelGrid {
public:
    explicit DexelGrid(const Grid &grid);

    const Grid &grid() const { return grid_; }
    double ray_u(uint32_t i) const { return grid_.origin[0] + grid_.spacing * i; }
    double ray_v(uint32_t j) const { return grid_.origin[1] + grid_.spacing * j; }

    void read(uint32_t i, uint32_t j, std::vector<Interval> &out) const;
    RayView view(uint32_t i, uint32_t j) const;
    uint32_t count(uint32_t i, uint32_t j) const;
    /** Replaces a ray's intervals; call `pack` after a series of writes. */
    void write(uint32_t i, uint32_t j, const std::vector<Interval> &intervals);
    /** Packs every tile to exactly the slots its rays use and refreshes its material bounds. */
    void pack();

    /**
     * Cuts one move from the tiles `owner` owns among `owners`: tile (ti,
     * tj) belongs to owner (ti + tj) % owners. With `measure`, records per
     * tile the volume removed and the stock the move's shank and holder
     * bands overlap after its cut, for the Z grid's accounting.
     */
    void cut_owned(const MoveSweep &move, uint32_t index, uint32_t owner, uint32_t owners, bool measure,
        CutWorker &worker, bool adding = false);
    uint32_t tile_count() const { return tiles_i_ * tiles_j_; }

    /**
     * Tiles, row by row, and their revisions: a tile's revision changes
     * whenever its rays change (a cut or a restore), so a preview remeshes
     * only tiles whose revision it has not seen. The stock also renews a Z
     * tile's revision when X or Y rays in its footprint change.
     */
    uint32_t tiles_across() const { return tiles_i_; }
    uint32_t tiles_down() const { return tiles_j_; }
    const std::vector<uint64_t> &revisions() const { return revisions_; }
    uint64_t generation() const { return generation_.load(std::memory_order_relaxed); }
    /** Gives a tile a new revision without changing it. */
    void touch(uint32_t index) { ++revisions_[index]; }

    /** An immutable copy of the stock that shares tiles until either side changes them. */
    struct Snapshot;
    std::unique_ptr<Snapshot> snapshot() const;
    /**
     * Returns the stock to `snapshot`, which must come from a stock with the
     * same grid. With `changed`, flags each tile that took the snapshot's.
     */
    bool restore(const Snapshot &snapshot, std::vector<uint8_t> *changed = nullptr);

    /** Material length along every ray, times spacing^2: the stock's volume as this grid sees it. */
    double volume() const;
    uint64_t interval_count() const;
    uint64_t bytes() const;

private:
    struct Tile {
        uint32_t i0 = 0, j0 = 0, ni = 0, nj = 0;
        std::vector<uint32_t> first, count, capacity;
        std::vector<double> lo, hi;
        std::vector<float> lo_normal, hi_normal; // xyz per interval
        std::vector<uint32_t> lo_source, hi_source;
        // Uniform rays share one interval list. A mask, when present, marks
        // empty rays; it also keeps mesh construction compact before a cut.
        bool uniform = true;
        std::vector<uint8_t> present;
        uint32_t ray_count(uint32_t local) const { return uniform ? (present.empty() || present[local] ? used : 0) : count[local]; }
        uint32_t ray_first(uint32_t local) const { return uniform ? 0 : first[local]; }
        bool matches(const Interval *intervals, uint32_t n) const;
        bool write_uniform(uint32_t local, const Interval *intervals, uint32_t n);
        void assign_uniform(const Interval *intervals, uint32_t n);
        void materialise();
        void compress();
        uint32_t used = 0;
        uint64_t live = 0;
        double top = -std::numeric_limits<double>::infinity();
        double bottom = std::numeric_limits<double>::infinity();
        bool bounds_dirty = false;

        void grow(uint32_t slots);
        void compact();
        void refresh_bounds();
    };

    struct RayRange { int64_t i0, i1, j0, j1; };

    bool ray_range(const Bounds &bounds, RayRange &out) const;
    bool cut_tile(uint32_t index, const SweptVolume &sweep, const RayRange &range, uint32_t source,
        CutWorker &worker, double &removed_volume);
    /** The union of `sweep` with the tile's rays, the new surfaces taking `source`; empty rays take it too. */
    bool add_tile(uint32_t index, const SweptVolume &sweep, const RayRange &range, uint32_t source,
        CutWorker &worker, double &added_volume);
    double touch_tile(const Tile &tile, const SweptVolume &sweep, const RayRange &range, CutWorker &worker) const;
    /** The tile for writing: a private copy if a snapshot still shares it; bumps its revision. */
    Tile &mutable_tile(uint32_t index, bool dense = true);
    uint32_t tile_index(uint32_t i, uint32_t j, uint32_t &local) const;
    void write_local(Tile &tile, uint32_t local, const Interval *intervals, uint32_t n);

    bool uniform_storage_ = true;
    Grid grid_;
    uint32_t tiles_i_ = 0, tiles_j_ = 0;
    std::vector<std::shared_ptr<Tile>> tiles_;
    std::vector<uint64_t> revisions_;
    std::atomic<uint64_t> generation_{0};

public:
    struct Snapshot {
        Grid grid;
        std::vector<std::shared_ptr<Tile>> tiles;
    };
};

/**
 * The stock: a lattice and a dexel grid per axis in it. Every move cuts
 * every grid; the Z grid accounts for the volume each move removes and the
 * contact of its shank and holder.
 */
class Stock {
public:
    explicit Stock(const Lattice &lattice);

    const Lattice &lattice() const { return lattice_; }
    DexelGrid *grid(uint32_t axis) { return axis < 3 ? grids_[axis].get() : nullptr; }
    const DexelGrid *grid(uint32_t axis) const { return axis < 3 ? grids_[axis].get() : nullptr; }
    DexelGrid &z() { return *grids_[2]; }
    const DexelGrid &z() const { return *grids_[2]; }
    bool mass_properties(double density, MassProperties &result) const;

    // Intrinsic, immutable geometry evidence. Unknown after unsupported edits.
    void source_box(const Bounds &box);
    void source_mesh(const double *positions, uint32_t position_count, const uint32_t *indices, uint32_t index_count);
    const std::shared_ptr<const MaterialSource> &material_source() const { return material_source_; }
    const std::shared_ptr<MaterialTrace> &material_trace() const { return material_trace_; }
    void record_discarded(std::array<std::shared_ptr<const DexelGrid>, 3> grids);

    /**
     * Removes each move's cutting sweep in order from every grid, giving the
     * endpoints it creates the move's source, and measures on the Z grid the
     * volume each removes and how much of the stock left after its cut its
     * shank and holder bands overlap.
     *
     * Tiles of all grids are split among threads by a fixed ownership
     * pattern; each thread walks every move in order over the tiles it owns,
     * so a ray only ever sees its moves in program order. Results are summed
     * per tile, then over tiles in tile order, so they are bit-identical for
     * any thread count.
     *
     * Contact is measured after the move's own cut. A band that reaches stock
     * which the flutes remove later in the same move (only possible while the
     * tool climbs) is not seen.
     */
    void cut(const std::vector<MoveSweep> &moves, MoveResult *results, CutStats *summary = nullptr);
    /**
     * Adds each move's cutting sweep, in order, to every grid: the stock becomes its union with the sweep, from
     * empty stock if need be. The surfaces the sweep makes take the move's source and face outward; `removed` in
     * each result is the volume added. Threads, ordering and determinism are those of `cut`.
     */
    void add(const std::vector<MoveSweep> &moves, MoveResult *results, CutStats *summary = nullptr);
    /** Totals over every cut so far, over all grids. */
    const CutStats &stats() const { return stats_; }

    /** Threads used by `cut`; 0 means one per hardware thread. */
    void set_threads(uint32_t threads) { threads_ = threads; }
    uint32_t threads() const { return threads_; }

    struct Snapshot {
        Lattice lattice;
        std::array<std::unique_ptr<DexelGrid::Snapshot>, 3> grids;
        std::shared_ptr<const MaterialSource> material_source;
        std::shared_ptr<MaterialTrace> material_trace;
    };
    std::unique_ptr<Snapshot> snapshot() const;
    /** Returns the stock to `snapshot`, which must come from a stock with the same lattice. */
    bool restore(const Snapshot &snapshot);

    void pack();
    uint64_t bytes() const;
    std::shared_ptr<const Components> components() const;
    /** What the last grouping proved, for the next one to start from; it never affects the stock itself. */
    std::shared_ptr<const WitnessProofs> &proofs() const { return proofs_; }

    /** Threads `share` splits a stage among, the caller's included. */
    unsigned sharers() const;
    /**
     * Calls job(worker, row) once for each of `rows`, `grain` rows at a time on whichever of `sharers()` threads is
     * free, and returns when all are done. The result must not depend on which worker took a row.
     */
    void share(uint32_t rows, uint32_t grain, const std::function<void(unsigned, uint32_t)> &job) const;
    void share(uint32_t rows, const std::function<void(unsigned, uint32_t)> &job) const { share(rows, 16, job); }

private:
    void run(const std::vector<MoveSweep> &moves, MoveResult *results, CutStats *summary, bool adding);
    /** Renews the revision of every Z tile a worker marked during the last cut. */
    void touch_marked();

    Lattice lattice_;
    std::array<std::unique_ptr<DexelGrid>, 3> grids_;
    CutStats stats_;
    uint32_t threads_ = 0;
    mutable Pool pool_;
    std::vector<CutWorker> workers_;
    std::shared_ptr<const MaterialSource> material_source_;
    std::shared_ptr<MaterialTrace> material_trace_;
    mutable std::shared_ptr<const Components> cached_components_;
    mutable std::array<uint64_t, 3> cached_components_gen_ = {0, 0, 0};
    mutable std::shared_ptr<const WitnessProofs> proofs_;
    void record_cuts(const std::vector<MoveSweep> &moves);
    uint64_t domain_bytes() const;
};

} // namespace stockkit
