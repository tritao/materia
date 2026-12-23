#ifndef MOTIONKIT_PATH_CLOCK_FILTER_HPP
#define MOTIONKIT_PATH_CLOCK_FILTER_HPP

#include <array>
#include <cmath>
#include <cstdint>
#include <limits>
#include <stdexcept>
#include <vector>

namespace motionkit {

// Integrate relative source-clock advances without converting an absolute ns
// counter to floating point. In particular, sub-ns progress must survive on a
// long-running device just as it does at source time zero.
class PathClockCursor {
    std::uint64_t whole_;
    long double fraction_=0;
public:
    explicit PathClockCursor(std::uint64_t origin_ns=0) noexcept:whole_(origin_ns) {}
    std::uint64_t wholeNs() const noexcept {return whole_;}
    long double fractionNs() const noexcept {return fraction_;}
    bool advance(long double relative_ns) noexcept {
        if(!std::isfinite(relative_ns) || relative_ns<0)return false;
        const auto sum=relative_ns+fraction_;
        if(!std::isfinite(sum))return false;
        const auto integral=std::floor(sum);
        // The strict power-of-two bound is safe also when long double is double.
        if(integral>=std::ldexp(1.L,64))return false;
        const auto increment=static_cast<std::uint64_t>(integral);
        if(increment>UINT64_MAX-whole_)return false;
        whole_+=increment;
        fraction_=sum-integral;
        return true;
    }
};

struct PathClockRateJet {
    long double rate, first, second, third;
};

// One owner period of k, in a positive cubic Bernstein basis. The corresponding
// source-clock advance is a quartic. Evaluate the existing path polynomial at
// that clock; never expand their composition into a high-degree monomial.
struct PathClockRateCurve {
    std::array<long double,4> rate;
    std::int64_t periodNs;
    template<std::size_t N>
    static long double value(std::array<long double,N> controls,long double u) noexcept {
        for(std::size_t n=N;n>1;--n)
            for(std::size_t i=0;i+1<n;++i)controls[i]=(1-u)*controls[i]+u*controls[i+1];
        return controls[0];
    }
    bool evaluate(long double fraction,PathClockRateJet& jet,long double& sourceNs) const noexcept {
        if(!std::isfinite(fraction) || fraction<0 || fraction>1 || periodNs<=0)return false;
        for(auto control:rate)if(!std::isfinite(control) || control<0 || control>1)return false;
        const auto seconds=periodNs*1e-9L;
        std::array<long double,3> first;
        std::array<long double,2> second;
        std::array<long double,5> integral{};
        for(unsigned i=0;i<3;++i)first[i]=3*(rate[i+1]-rate[i])/seconds;
        for(unsigned i=0;i<2;++i)second[i]=2*(first[i+1]-first[i])/seconds;
        for(unsigned i=0;i<4;++i)integral[i+1]=integral[i]+rate[i]/4;
        jet={value(rate,fraction),value(first,fraction),value(second,fraction),
            (second[1]-second[0])/seconds};
        sourceNs=value(integral,fraction)*periodNs;
        return true;
    }
};

// Three causal boxes filter the owner-dispatched rate request. Their positive
// kernel keeps the rate in [0,1] under arbitrary retargeting, without clipping.
// The rate is C2 and reaches a constant request exactly after three box widths.
// This certifies the filter only: publication must separately certify joint and
// motor jets, including Q'' k² + Q' k' and Q''' k³ + 3 Q'' k k' + Q' k''.
class PathClockRateFilter {
    // This bound also keeps the integer cubic/quartic weights below int64 and
    // their denominators below 2^53, including on double-only device targets.
    static constexpr std::uint32_t maximum_width_periods=8192;
    std::uint32_t width_, remaining_=0;
    std::uint64_t generation_=0;
    std::int64_t period_ns_;
    long double seconds_;
    double requested_;
    std::size_t head_=0;
    std::vector<double> history_;
    std::vector<std::uint32_t> sample_weights_, mean_weights_;
    std::uint64_t sample_denominator_, mean_denominator_;

    static std::int64_t cube(std::int64_t n) {return n*n*n;}
    static std::int64_t fourth(std::int64_t n) {const auto square=n*n;return square*square;}
    std::int64_t cumulative(std::int64_t m) const {
        const std::int64_t n=width_;
        if(m<=0)return 0;
        if(m>=3*n)return 6*cube(n);
        if(m<=n)return cube(m);
        if(m<=2*n)return cube(m)-3*cube(m-n);
        return 6*cube(n)-cube(3*n-m);
    }
    std::int64_t primitive(std::int64_t m) const {
        const std::int64_t n=width_;
        if(m<=0)return 0;
        if(m<=n)return fourth(m);
        if(m<=2*n)return fourth(m)-3*fourth(m-n);
        if(m<=3*n)return fourth(m)-3*fourth(m-n)+3*fourth(m-2*n);
        return 24*cube(n)*m-36*fourth(n);
    }
    std::int64_t density(std::int64_t m) const {
        const std::int64_t n=width_;
        if(m<=0 || m>=3*n)return 0;
        if(m<=n)return m*m;
        if(m<=2*n)return -2*m*m+6*n*m-3*n*n;
        return (3*n-m)*(3*n-m);
    }
    std::int64_t density_derivative(std::int64_t m) const {
        const std::int64_t n=width_;
        if(m<=n)return m;
        if(m<=2*n)return 3*n-2*m;
        return m-3*n;
    }
    double past(std::size_t periods) const noexcept {
        return history_[(head_+history_.size()-periods)%history_.size()];
    }
    static std::uint32_t weight(std::int64_t value) {
        if(value<0 || static_cast<std::uint64_t>(value)>UINT32_MAX)
            throw std::logic_error("Path clock filter weight exceeds its representation");
        return static_cast<std::uint32_t>(value);
    }
    std::array<std::int64_t,4> curve_weights(std::int64_t m) const noexcept {
        const auto left=cumulative(m)-cumulative(m-1);
        const auto right=cumulative(m+1)-cumulative(m);
        return {left,left+density(m)-density(m-1),
            right-density(m+1)+density(m),right};
    }

public:
    // A world tick can consume one owner interval. Save only the overwritten
    // ring cell and scalar state; prediction and rollback allocate nothing.
    class Checkpoint {
        friend class PathClockRateFilter;
        const PathClockRateFilter* owner_;
        std::uint64_t generation_;
        std::size_t head_;
        std::uint32_t remaining_;
        double target_,overwritten_;
        Checkpoint(const PathClockRateFilter* owner,std::uint64_t generation,
            std::size_t head,std::uint32_t remaining,double target,double overwritten) noexcept
            :owner_(owner),generation_(generation),head_(head),remaining_(remaining),
             target_(target),overwritten_(overwritten) {}
    };
    Checkpoint checkpoint() const noexcept {
        return Checkpoint(this,generation_,head_,remaining_,requested_,history_[head_]);
    }
    bool restore(const Checkpoint& saved) noexcept {
        if(saved.owner_!=this || generation_-saved.generation_>1)return false;
        history_[saved.head_]=saved.overwritten_;
        generation_=saved.generation_;head_=saved.head_;remaining_=saved.remaining_;
        requested_=saved.target_;
        return true;
    }
    PathClockRateFilter(std::uint32_t width_periods,std::int64_t owner_period_ns,double initial_rate=1)
        :width_(width_periods),period_ns_(owner_period_ns),requested_(initial_rate) {
        if(!width_ || width_>maximum_width_periods || period_ns_<=0 ||
                period_ns_>INT64_MAX/(3*static_cast<std::int64_t>(width_)) ||
                !std::isfinite(initial_rate) || initial_rate<0 || initial_rate>1)
            throw std::invalid_argument("Path clock filter needs bounded width, owner period and rate");
        seconds_=width_*static_cast<long double>(period_ns_)*1e-9L;
        const auto count=3*width_;
        history_.assign(count,initial_rate);
        sample_weights_.reserve(count);mean_weights_.reserve(count+1);
        sample_denominator_=6*cube(width_);mean_denominator_=24*cube(width_);
        std::uint64_t sample_sum=0,mean_sum=0;
        for(std::uint32_t m=0;m<count;++m) {
            const auto value=weight(cumulative(m+1)-cumulative(m));
            sample_weights_.push_back(value);sample_sum+=value;
        }
        for(std::uint32_t m=0;m<=count;++m) {
            const auto value=weight(primitive(m+1)+primitive(static_cast<std::int64_t>(m)-1)-2*primitive(m));
            mean_weights_.push_back(value);mean_sum+=value;
        }
        if(sample_sum!=sample_denominator_ || mean_sum!=mean_denominator_)
            throw std::logic_error("Path clock filter weights do not preserve a constant rate");
        std::array<std::uint64_t,4> curve_sums{};
        for(std::uint32_t m=0;m<=count;++m) {
            const auto weights=curve_weights(m);
            for(unsigned i=0;i<4;++i)curve_sums[i]+=weight(weights[i]);
        }
        for(auto sum:curve_sums)if(sum!=sample_denominator_)
            throw std::logic_error("Path clock interval does not preserve a constant rate");
    }

    // Owner-thread command coalescing: no allocation, generation or history
    // mutation on a request. Invalid requests leave the current target intact.
    bool request(double rate) noexcept {
        if(!std::isfinite(rate) || rate<0 || rate>1)return false;
        if(rate!=requested_) {requested_=rate;remaining_=3*width_;}
        return true;
    }
    double requestedRate() const noexcept {return requested_;}
    // Publication-only initialization at a separately certified physical rest.
    // Replacing all history invalidates outstanding one-tick checkpoints.
    bool resetAtRest(double rate) noexcept {
        if(!std::isfinite(rate) || rate<0 || rate>1)return false;
        for(auto& value:history_)value=rate;
        requested_=rate;remaining_=0;head_=0;generation_+=2;
        return true;
    }
    std::int64_t ownerPeriodNs() const noexcept {return period_ns_;}
    bool settled() const noexcept {return remaining_==0;}
    std::uint32_t settlingPeriods() const noexcept {return 3*width_;}
    std::int64_t stopSupportNs() const noexcept {
        const auto support=3*static_cast<std::int64_t>(width_)*period_ns_;
        return support/2+support%2;
    }
    PathClockRateJet derivativeBounds() const noexcept {
        const auto up=[](long double x) {return std::nextafter(x,std::numeric_limits<long double>::infinity());};
        const auto down=[](long double x) {return std::nextafter(x,0.L);};
        // Lower-bound T before division. The FIR's absolute term sums are
        // <=N/T, <=2N/T² and <=8/T³. A gamma bound covers differences,
        // accumulation and normalization, including double-only targets.
        const auto width_ns=static_cast<std::int64_t>(width_)*period_ns_;
        const auto t=down(down(static_cast<long double>(width_ns))/1e9L);
        const auto t2=down(t*t),t3=down(t2*t);
        // Publication on an extended-precision host must also cover the same
        // filter executed in binary64 on a device. Polynomial evaluation may
        // be binary32; its additional row reserve is certified separately.
        const auto error=up((8.L*history_.size()+64)*std::numeric_limits<double>::epsilon());
        const auto gamma=up(error/down(1-error));
        // Also cover differentiation of the four independently accumulated
        // Bernstein controls at the owner period, including binary64 devices.
        const auto n=static_cast<long double>(width_);
        const auto gn=up(gamma*n),gn2=up(gn*n),gn3=up(gn2*n);
        return {1,up(up(.75L+up(6*gn))/t),
            up(up(2+up(24*gn2))/t2),up(up(4+up(48*gn3))/t3)};
    }
    PathClockRateCurve interval() const noexcept {
        PathClockRateCurve result{{},period_ns_};
        if(settled()) {result.rate.fill(requested_);return result;}
        for(std::size_t m=0;m<=history_.size();++m) {
            const auto input=m==0?requested_:past(m);
            const auto weights=curve_weights(m);
            for(unsigned i=0;i<4;++i)result.rate[i]+=weights[i]*static_cast<long double>(input);
        }
        for(auto& value:result.rate)value/=sample_denominator_;
        return result;
    }
    PathClockRateJet state() const noexcept {
        if(settled())return {requested_,0,0,0};
        long double value=0,first=0,second=0;
        for(std::size_t m=0;m<history_.size();++m) {
            value+=static_cast<long double>(sample_weights_[m])*past(m+1);
            if(m+1<history_.size()) {
                const long double change=static_cast<long double>(past(m+1))-past(m+2);
                first+=change*density(m+1);second+=change*density_derivative(m+1);
            }
        }
        const long double third=static_cast<long double>(requested_)-3.L*past(width_)+
            3.L*past(2*width_)-past(3*width_);
        return {value/sample_denominator_,first/(2.L*width_*width_*seconds_),
            second/(width_*seconds_*seconds_),third/(seconds_*seconds_*seconds_)};
    }
    // Exact integral over one owner period, in source-clock nanoseconds. The
    // positive quartic-derived weights avoid subtracting nearly equal large
    // primitives at the end of a stop. No physical-time high-degree composition.
    long double advance() noexcept {
        ++generation_;
        if(settled())return static_cast<long double>(requested_)*period_ns_;
        long double integral=static_cast<long double>(mean_weights_[0])*requested_;
        for(std::size_t m=1;m<mean_weights_.size();++m)
            integral+=static_cast<long double>(mean_weights_[m])*past(m);
        history_[head_]=requested_;head_=(head_+1)%history_.size();--remaining_;
        return integral/mean_denominator_*period_ns_;
    }
};
}
#endif
