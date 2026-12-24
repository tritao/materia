#pragma once
#include "stock.hpp"
#include <bit>
#include <stdexcept>
#include <unordered_map>

namespace stockkit {
struct MaterialSource {
    bool mesh=false;
    Bounds box{};
    std::vector<double> positions;
    std::vector<uint32_t> indices;
};
// Immutable after publication. Grids own only discarded intervals, never a
// Stock/domain snapshot, so retaining a piece cannot create an ownership cycle.
struct MaterialTrace {
    std::shared_ptr<MaterialTrace> previous;
    std::vector<Motion> cuts;
    std::array<std::shared_ptr<const DexelGrid>,3> discarded;
    uint64_t bytes=0;
    ~MaterialTrace();
};
struct WitnessLimit {};
struct WitnessBudget {
    uint32_t limit,used=0;
    void take(uint64_t n=1) {
        if(n>uint64_t(limit-used)) {used=limit;throw WitnessLimit{};}
        used+=uint32_t(n);
    }
};
/** Segments one witness decided, and the source, history and margin it decided
 * them against. History only ever removes material, so a segment once refused
 * stays refused, and a proved one can only fail against what came later. */
struct WitnessProofs {
    struct Segment {
        uint32_t axis;
        std::array<double,4> at; // The point, then the end along the axis.
        bool operator==(const Segment &) const=default;
    };
    struct Hash {
        size_t operator()(const Segment &segment) const {
            uint64_t hash=segment.axis;
            // Adding zero gives both signed zeros, which compare equal, one hash.
            for(double value:segment.at) hash=(hash^std::bit_cast<uint64_t>(value+0.0))*0x9E3779B97F4A7C15ull,hash^=hash>>32;
            return size_t(hash);
        }
    };
    std::shared_ptr<const MaterialSource> source;
    std::shared_ptr<const MaterialTrace> trace;
    double margin=0;
    std::unordered_map<Segment,bool,Hash> segments;
};
/** Read-only source-minus-cuts-minus-discarded-columns oracle. Its true
 * result proves a closed axis-aligned segment is strictly inside material.
 * False is deliberately inconclusive. Preparation and all query loops charge
 * the same budget; exhaustion throws before any grouping is published. */
class MaterialWitness {
public:
    MaterialWitness(const Stock &stock,WitnessBudget &budget);
    bool segment(uint32_t axis,const double point[3],double end);
    /** `segment`, starting from the proofs of the stock's last grouping where
     * they still apply: a reused proof charges only its lookup and the check
     * against later history. Charging the work it once took would add up over
     * a program's groupings and exhaust a budget that a fresh grouping meets.
     * `publish` leaves this witness's own proofs to the next. */
    bool remembered_segment(uint32_t axis,const double point[3],double end);
    void publish();
    /** Whether the closed straight segment between two points, in any direction, is strictly inside material. False is
     * inconclusive, as for `segment`. A thin edge left between two cuts runs along the wire, so on a slant that no short
     * axis-aligned path follows. */
    bool chord(const double from[3],const double to[3]);
    /** Returns the positive inflation/deviation skin bound (> 0) only when
     * `point` lies inside the source, outside all discard masks, outside every
     * cut's exact triangulated sweep, and strictly inside one or more cuts'
     * conservatively inflated witness sweeps. Returns 0 otherwise. */
    double chordal_ghost_margin(const double point[3],uint32_t axis=2);
private:
    const Stock &stock_;
    WitnessBudget &budget_;
    Profile profile_; // Must outlive the wire sweeps' profile references.
    struct Sweep {
        std::unique_ptr<SweptVolume> solid;
        Motion motion;
        Bounds bounds;
        uint64_t strips;
        double inflated;
        double twist_norm;
        double deviation;
    };
    struct Node {Bounds bounds{};uint32_t begin=0,end=0,left=0,right=0;};
    std::vector<Sweep> sweeps_;
    std::vector<uint32_t> order_;
    std::vector<Node> nodes_;
    std::vector<const DexelGrid *> masks_;
    double margin_=0;
    // What chord distances may be wrong by, metres: far more than the rounding of the coordinates, far less than any
    // clearance that matters. It always counts against the proof.
    double slack_=0;
    // Proofs of an earlier point in this same history, and the sweeps and
    // masks added since, which come first in their arrays.
    std::shared_ptr<const WitnessProofs> known_;
    uint32_t later_sweeps_=0,later_masks_=0;
    Bounds later_bounds_{};
    std::shared_ptr<WitnessProofs> proofs_=std::make_shared<WitnessProofs>();
    uint32_t build(uint32_t begin,uint32_t end);
    SweptVolume &solid_of(Sweep &sweep);
    bool refine_hit(const Sweep &sweep,uint32_t axis,const double low[3],const double high[3]);
    bool sweep_hits(Sweep &sweep,uint32_t axis,const double low[3],const double high[3],std::vector<Span> &spans);
    bool later_hits(uint32_t axis,const double low[3],const double high[3]);
    bool cut_hits(uint32_t node,uint32_t axis,const double low[3],const double high[3]);
    bool mask_hits(const DexelGrid &grid,const double low[3],const double high[3]);
    bool chord_cut(uint32_t node,const double from[3],const double to[3],const double low[3],const double high[3]);
    bool sweep_reaches(const Sweep &sweep,const double from[3],const double to[3],const double low[3],const double high[3]);
    bool mask_reaches(const DexelGrid &mask,const double from[3],const double to[3]);
};
}
