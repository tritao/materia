#pragma once
#include "stock.hpp"
#include <stdexcept>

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
/** Read-only source-minus-cuts-minus-discarded-columns oracle. Its true
 * result proves a closed axis-aligned segment is strictly inside material.
 * False is deliberately inconclusive. Preparation and all query loops charge
 * the same budget; exhaustion throws before any grouping is published. */
class MaterialWitness {
public:
    MaterialWitness(const Stock &stock,WitnessBudget &budget);
    bool segment(uint32_t axis,const double point[3],double end);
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
    uint32_t build(uint32_t begin,uint32_t end);
    SweptVolume &solid_of(Sweep &sweep);
    bool refine_hit(const Sweep &sweep,uint32_t axis,const double low[3],const double high[3]);
    bool cut_hits(uint32_t node,uint32_t axis,const double low[3],const double high[3]);
    bool mask_hits(const DexelGrid &grid,const double low[3],const double high[3]);
};
}
