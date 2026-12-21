#ifndef MOTIONKIT_PATH_SHAPING_ENVELOPE_HPP
#define MOTIONKIT_PATH_SHAPING_ENVELOPE_HPP
#include "scurve_profile.hpp"
#include <algorithm>
#include <array>
#include <functional>
#include <queue>
#include <stdexcept>
#include <utility>
#include <vector>
namespace motionkit {
struct ShapingEnvelopeGrid {
    std::vector<double> knots;
    std::vector<SCurveLimits> bounds;
};
// Intersect physical scalar boxes on transported source-distance intervals.
// Inputs remain ordered because both distance laws are monotone. Retaining the
// union of previous transport intervals gives monotone refinement with O(N)
// storage; the sweep is O(N log N), independent of interval overlap density.
inline ShapingEnvelopeGrid shapingEnvelopeGrid(const std::vector<double>& knots,
        const std::vector<SCurveLimits>& boxes,const std::vector<double>& begin,
        const std::vector<double>& end) {
    if(knots.size()!=boxes.size()+1 || begin.size()!=boxes.size() || end.size()!=boxes.size() || boxes.empty())
        throw std::invalid_argument("Shaping envelopes need matching boxes and intervals");
    for(size_t i=0;i<knots.size();++i)
        if(!std::isfinite(knots[i]) || (i && knots[i]<=knots[i-1]))
            throw std::invalid_argument("Shaping envelopes need finite increasing distances");
    ShapingEnvelopeGrid result;result.knots=knots;
    for(size_t i=0;i<boxes.size();++i) {
        boxes[i].validate();
        if(!std::isfinite(begin[i]) || !std::isfinite(end[i]) || begin[i]>knots[i] || end[i]<knots[i+1] ||
                (i && (begin[i]<begin[i-1] || end[i]<end[i-1])))
            throw std::invalid_argument("Shaping transport must be ordered and cover each original span");
        result.knots.push_back(std::max(knots.front(),begin[i]));
        result.knots.push_back(std::min(knots.back(),end[i]));
    }
    std::sort(result.knots.begin(),result.knots.end());
    result.knots.erase(std::unique(result.knots.begin(),result.knots.end()),result.knots.end());
    using Item=std::pair<long double,size_t>;
    using Heap=std::priority_queue<Item,std::vector<Item>,std::greater<Item>>;
    std::array<Heap,3> active;size_t next=0;
    for(size_t span=0;span+1<result.knots.size();++span) {
        const auto position=result.knots[span];
        while(next<boxes.size() && begin[next]<=position) {
            active[0].push({boxes[next].velocity,next});active[1].push({boxes[next].acceleration,next});
            active[2].push({boxes[next].jerk,next});++next;
        }
        long double value[3];
        for(size_t order=0;order<3;++order) {
            auto& heap=active[order];
            while(!heap.empty() && end[heap.top().second]<=position)heap.pop();
            if(heap.empty())throw std::logic_error("Shaping transport has an uncovered source interval");
            value[order]=heap.top().first;
        }
        result.bounds.push_back({value[0],value[1],value[2]});
    }
    return result;
}
}
#endif
