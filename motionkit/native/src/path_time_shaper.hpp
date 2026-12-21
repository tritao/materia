#ifndef MOTIONKIT_PATH_TIME_SHAPER_HPP
#define MOTIONKIT_PATH_TIME_SHAPER_HPP

#include "motionkit.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <limits>
#include <iterator>
#include <set>
#include <stdexcept>
#include <utility>
#include <vector>

namespace motionkit {

struct PathTimeImpulse {
    int64_t delay_ns;
    long double amplitude;
};

struct ShapedPathSplice {
    std::vector<mk_time_stage> source;
    std::vector<mk_time_stage> output;
    int64_t output_epoch_ns;
};

// Positive convolution of the scalar distance law, never of joint positions.
// Inputs use global clock times. Outputs are normalized to output_begin_ns.
// A streaming caller retains the delayed source halo; an artificial context
// edge must never be interpreted as a stopped endpoint.
// Authored stop barriers delimit separate shaping domains; convolution must
// not silently remove a stop at a non-C2 geometric join.
class PathTimeShaper {
    using Jet=std::array<long double,6>;
    std::vector<PathTimeImpulse> impulses_;
    double initial_distance_;

    static Jet jet(const mk_time_stage& stage,int64_t time,double origin) {
        const long double t=(time-stage.start_ns)*1e-9L;
        const Jet coefficients{static_cast<long double>(stage.start_s)-origin,
            stage.speed,stage.acceleration/2.L,stage.jerk/6.L,
            stage.snap/24.L,stage.crackle/120.L};
        Jet result{};
        for(int order=0;order<6;++order)
            for(int power=5;power>=order;--power) {
                long double factor=1;
                for(int k=0;k<order;++k)factor*=power-k;
                result[order]=result[order]*t+coefficients[power]*factor;
            }
        return result;
    }

    static bool atRest(const mk_time_stage& stage,int64_t time,bool clocked_target=false) {
        const auto value=jet(stage,time,stage.start_s);
        const long double t=std::abs((time-stage.start_ns)*1e-9L);
        const Jet coefficients{0,stage.speed,stage.acceleration/2.L,
            stage.jerk/6.L,stage.snap/24.L,stage.crackle/120.L};
        for(int order:{1,2}) {
            long double magnitude=0;
            for(int power=5;power>=order;--power) {
                long double factor=1;
                for(int k=0;k<order;++k)factor*=power-k;
                magnitude=magnitude*t+std::abs(coefficients[power]*factor);
            }
            long double rounding=64*std::numeric_limits<double>::epsilon()*magnitude+
                64*std::numeric_limits<double>::denorm_min();
            if(clocked_target) {
                // An analytically zero derivative at a target rounded to the
                // nearest 1 ns clock may differ by at most half a tick of its
                // Taylor jet. This is a target-clock witness, not an arbitrary
                // derivative allowance; no coefficients inside motion change.
                constexpr long double half_tick=0.5e-9L;
                long double factor=1;
                for(int power=order+1;power<6;++power) {
                    factor*=half_tick/(power-order);
                    rounding+=std::abs(value[power])*factor;
                }
            }
            if(std::abs(value[order])>rounding)return false;
        }
        return true;
    }

    static long double magnitude(const mk_time_stage& stage,int64_t time,int order) {
        const long double t=std::abs((time-stage.start_ns)*1e-9L);
        const Jet coefficients{stage.start_s,stage.speed,stage.acceleration/2.L,
            stage.jerk/6.L,stage.snap/24.L,stage.crackle/120.L};
        long double result=0;
        for(int power=5;power>=order;--power) {
            long double factor=1;for(int k=0;k<order;++k)factor*=power-k;
            result=result*t+std::abs(coefficients[power]*factor);
        }
        return result;
    }

public:
    PathTimeShaper(std::vector<PathTimeImpulse> impulses,double initial_distance)
        :impulses_(std::move(impulses)),initial_distance_(initial_distance) {
        if(impulses_.empty() || impulses_.size()>MK_MAX_SHAPER_IMPULSES || !std::isfinite(initial_distance))
            throw std::invalid_argument("Path shaper needs a finite origin and a bounded impulse sequence");
        long double sum=0;int64_t previous=0;
        for(const auto& impulse:impulses_) {
            if(impulse.delay_ns<previous || impulse.delay_ns<0 ||
                    !std::isfinite(impulse.amplitude) || !(impulse.amplitude>0))
                throw std::invalid_argument("Path shaper needs ordered nonnegative delays and positive weights");
            sum+=impulse.amplitude;previous=impulse.delay_ns;
        }
        if(!std::isfinite(sum))throw std::invalid_argument("Path shaper weights overflow");
        for(auto& impulse:impulses_)impulse.amplitude/=sum;
    }

    const std::vector<PathTimeImpulse>& impulses() const {return impulses_;}

    int64_t tailNs() const {return impulses_.back().delay_ns;}

    int64_t firstDelayNs() const {return impulses_.front().delay_ns;}

    /** Replace raw future motion at its exact source clock. Retain only the
     * kernel's required old halo, then convolve the combined source once. The
     * caller supplies a generated rest-target tail and still lowers/certifies
     * the result on its original geometry before any execution publication.
     */
    ShapedPathSplice splice(const std::vector<mk_time_stage>& history,
            const std::vector<mk_time_stage>& replacement,int64_t anchor_ns,
            size_t max_source_stages,size_t max_output_stages,bool clocked_final_rest=false) const {
        if(history.empty() || replacement.empty() || max_source_stages==0 || max_output_stages==0 ||
                anchor_ns<0 || replacement.front().start_ns!=anchor_ns)
            throw std::invalid_argument("Path splice needs bounded source history and an anchored replacement");
        int64_t expected=history.front().start_ns;
        for(const auto& stage:history) {
            if(stage.struct_size<sizeof(stage) || stage.start_ns<0 || stage.start_ns!=expected ||
                    stage.duration_ns<=0 || stage.start_ns>INT64_MAX-stage.duration_ns)
                throw std::invalid_argument("Path splice history must be contiguous integer-clock stages");
            for(double value:{stage.start_s,stage.speed,stage.acceleration,stage.jerk,stage.snap,stage.crackle})
                if(!std::isfinite(value))throw std::invalid_argument("Path splice history must be finite");
            expected+=stage.duration_ns;
        }
        const auto& last=history.back();
        if(last.duration_ns<=0 || last.start_ns>INT64_MAX-last.duration_ns ||
                anchor_ns<history.front().start_ns || anchor_ns>last.start_ns+last.duration_ns)
            throw std::invalid_argument("Path splice anchor lies outside retained raw history");
        const auto& final=replacement.back();
        if(final.duration_ns<=0 || final.start_ns>INT64_MAX-final.duration_ns ||
                final.start_ns+final.duration_ns>INT64_MAX-tailNs())
            throw std::overflow_error("Path splice tail exceeds the integer clock");
        const auto current=std::upper_bound(history.begin(),history.end(),anchor_ns,
            [](int64_t t,const mk_time_stage& s){return t<s.start_ns;});
        const auto& before=*std::prev(current);
        const auto left=jet(before,anchor_ns,initial_distance_);
        const auto right=jet(replacement.front(),anchor_ns,initial_distance_);
        for(int order=0;order<=2;++order) {
            const auto rounding=64*std::numeric_limits<double>::epsilon()*
                (magnitude(before,anchor_ns,order)+magnitude(replacement.front(),anchor_ns,order))+
                64*std::numeric_limits<double>::denorm_min();
            if(std::abs(left[order]-right[order])>rounding)
                throw std::invalid_argument("Path splice replacement does not own its raw source state");
        }
        const int64_t begin=std::max<int64_t>(0,anchor_ns-tailNs());
        if(history.front().start_ns>begin)
            throw std::invalid_argument("Path splice lacks delayed source history");
        ShapedPathSplice result;result.output_epoch_ns=anchor_ns;
        auto append=[&](mk_time_stage stage) {
            if(result.source.size()==max_source_stages)
                throw std::length_error("Path splice exceeds its raw source budget");
            result.source.push_back(stage);
        };
        for(const auto& original:history) {
            if(original.start_ns>=anchor_ns)break;
            const auto end=std::min(anchor_ns,original.start_ns+original.duration_ns);
            const auto start=std::max(begin,original.start_ns);
            if(start>=end)continue;
            auto stage=original;
            if(start!=original.start_ns) {
                const auto state=jet(original,start,initial_distance_);
                stage.start_ns=start;stage.start_s=initial_distance_+state[0];
                stage.speed=state[1];stage.acceleration=state[2];stage.jerk=state[3];
                stage.snap=state[4];stage.crackle=state[5];
            }
            stage.duration_ns=end-start;append(stage);
        }
        for(const auto& stage:replacement)append(stage);
        result.output=filter(result.source,anchor_ns,final.start_ns+final.duration_ns+tailNs(),
            true,max_output_stages,clocked_final_rest);
        return result;
    }

    std::vector<mk_time_stage> filter(const std::vector<mk_time_stage>& source,
            int64_t output_begin_ns,int64_t output_end_ns,bool final_source,
            size_t max_segments,bool clocked_final_rest=false) const {
        if(source.empty() || output_begin_ns<0 || output_end_ns<=output_begin_ns || max_segments==0)
            throw std::invalid_argument("Path shaping needs source context and a positive clock interval/budget");
        int64_t source_end=source.front().start_ns;
        if(source_end<0)throw std::invalid_argument("Path source context has a negative clock origin");
        for(const auto& stage:source) {
            if(stage.struct_size<sizeof(stage) || stage.start_ns!=source_end || stage.duration_ns<=0 ||
                    stage.start_ns>INT64_MAX-stage.duration_ns)
                throw std::invalid_argument("Path source context must be contiguous integer-clock stages");
            for(double value:{stage.start_s,stage.speed,stage.acceleration,stage.jerk,stage.snap,stage.crackle})
                if(!std::isfinite(value))throw std::invalid_argument("Path source context must be finite");
            source_end+=stage.duration_ns;
        }
        if(source.front().start_ns==0 && (source.front().start_s!=initial_distance_ ||
                !atRest(source.front(),0)))
            throw std::invalid_argument("True path start must be at rest at its stated distance");
        if(clocked_final_rest && !final_source)
            throw std::invalid_argument("A clocked rest witness requires a true final source");
        if(final_source && !atRest(source.back(),source_end,clocked_final_rest))
            throw std::invalid_argument("True path end must be at rest before shaping its tail");
        const auto final_jet=jet(source.back(),source_end,initial_distance_);
        std::set<int64_t> knots{output_begin_ns,output_end_ns};
        auto add=[&](int64_t time,int64_t delay) {
            if(time>INT64_MAX-delay)throw std::overflow_error("Delayed path stage exceeds the clock");
            const auto shifted=time+delay;
            if(shifted>output_begin_ns && shifted<output_end_ns) {
                knots.insert(shifted);
                if(knots.size()-1>max_segments)throw std::length_error("Shaped path exceeds its stage budget");
            }
        };
        for(const auto& impulse:impulses_) {
            add(0,impulse.delay_ns);
            for(const auto& stage:source)add(stage.start_ns,impulse.delay_ns);
            add(source_end,impulse.delay_ns);
        }
        std::vector<mk_time_stage> result;result.reserve(knots.size()-1);
        for(auto begin=knots.begin(),end=std::next(begin);end!=knots.end();++begin,++end) {
            Jet total{};
            for(const auto& impulse:impulses_) {
                const int64_t query=*begin-impulse.delay_ns;
                Jet value{};
                if(query<0) {
                    // The true start is stationary; its displacement from
                    // initial_distance_ is zero, including during pure delay.
                } else if(query>=source_end) {
                    if(!final_source)throw std::invalid_argument("Shaper needs future source context");
                    value[0]=final_jet[0];
                } else {
                    auto at=std::upper_bound(source.begin(),source.end(),query,
                        [](int64_t time,const mk_time_stage& stage){return time<stage.start_ns;});
                    if(at==source.begin())throw std::invalid_argument("Shaper needs earlier source context");
                    value=jet(*std::prev(at),query,initial_distance_);
                }
                for(size_t order=0;order<6;++order)total[order]+=impulse.amplitude*value[order];
            }
            mk_time_stage stage{};stage.struct_size=sizeof(stage);
            stage.start_ns=*begin-output_begin_ns;stage.duration_ns=*end-*begin;
            stage.start_s=static_cast<double>(initial_distance_+total[0]);
            stage.speed=static_cast<double>(total[1]);stage.acceleration=static_cast<double>(total[2]);
            stage.jerk=static_cast<double>(total[3]);stage.snap=static_cast<double>(total[4]);
            stage.crackle=static_cast<double>(total[5]);result.push_back(stage);
        }
        return result;
    }
};

}
#endif
