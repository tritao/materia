#pragma once
#include "stock.hpp"

namespace stockkit {
struct WitnessBudget;
struct MaterialSource;
struct MaterialTrace;
/** Interval graph: nodes are complete material intervals; edges exist only
 * where intervals on perpendicular rays contain the same lattice node.
 * Sub-cell fringes can also join sampled neighbours sharing both boundary
 * planes. Occupied nodes across a gap are never neighbours.
 * Other features missed by perpendicular rays remain separate components. */
class Components {
public:
    explicit Components(const Stock &stock);
    struct Piece { double volume=0; Bounds bounds{}; };
    std::vector<Piece> pieces;
    bool at(const double point[3], uint32_t &component) const;
    double retain(Stock &stock, uint32_t component) const;
    /** Keeps the union of selected raw components, including zero-Z fringes. */
    double retain_set(Stock &stock, const std::vector<uint8_t> &selected) const;
    /** Asked again before the stock changes, it repeats its answer and charges
     * the same work, so the work of one call stays an exact budget for the next. */
    void groups(WitnessBudget &budget,std::vector<uint32_t> &out) const;
private:
    struct Grouping {
        std::shared_ptr<const MaterialSource> source;
        std::shared_ptr<const MaterialTrace> trace;
        std::vector<uint32_t> groups;
        uint32_t work=0;
    };
    const Stock &stock_;
    mutable Grouping grouped_;
    std::array<std::vector<uint32_t>,3> offsets_;
    std::vector<uint32_t> parent_, labels_;
    uint32_t find(uint32_t id);
    void join(uint32_t a,uint32_t b);
};
}
