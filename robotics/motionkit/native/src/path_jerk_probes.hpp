#ifndef MOTIONKIT_PATH_JERK_PROBES_HPP
#define MOTIONKIT_PATH_JERK_PROBES_HPP
#include <array>
#include <cstddef>
#include <cmath>

namespace motionkit {
struct PathJerkJet {
    long double value,derivative;
};

// Find inexpensive witnesses of a physical source-law violation before trying
// to approximate it. The derivative brackets locate narrow interior peaks that
// endpoint/midpoint probes miss. This bounded search is rejection only: multiple
// stationary points in one bracket can remain unresolved, and passing never
// replaces the ordinary continuous output certificate.
template<class Evaluate>
bool pathJerkProbesFit(long double limit,const Evaluate& evaluate) {
    if(!std::isfinite(limit) || limit<=0)return false;
    const std::array<long double,3> nodes{0,.5L,1};
    std::array<PathJerkJet,3> jets;
    for(std::size_t i=0;i<nodes.size();++i) {
        jets[i]=evaluate(nodes[i]);
        if(!std::isfinite(jets[i].value) || !std::isfinite(jets[i].derivative) ||
                std::abs(jets[i].value)>limit)return false;
    }
    for(std::size_t interval=0;interval+1<nodes.size();++interval) {
        auto lo=nodes[interval],hi=nodes[interval+1];
        auto left=jets[interval].derivative,right=jets[interval+1].derivative;
        if(left==0 || right==0 || std::signbit(left)==std::signbit(right))continue;
        for(unsigned iteration=0;iteration<32;++iteration) {
            const auto middle=(lo+hi)/2;
            const auto jet=evaluate(middle);
            if(!std::isfinite(jet.value) || !std::isfinite(jet.derivative) ||
                    std::abs(jet.value)>limit)return false;
            if(jet.derivative==0)break;
            if(std::signbit(jet.derivative)==std::signbit(left)) {
                lo=middle;left=jet.derivative;
            } else hi=middle;
        }
    }
    return true;
}
}
#endif
