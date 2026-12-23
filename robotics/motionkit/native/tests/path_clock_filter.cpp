#include "trajectory_path_clock_filter.hpp"
#include "trajectory_path_clock_certificate.hpp"
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <limits>
#include <new>

static unsigned long allocations=0,assertions=0;
void* operator new(std::size_t size) {
    ++allocations;
    if(auto* memory=std::malloc(size?size:1))return memory;
    throw std::bad_alloc();
}
void operator delete(void* memory) noexcept {std::free(memory);}
void operator delete(void* memory,std::size_t) noexcept {std::free(memory);}
static void require(bool value,int line) {
    ++assertions;
    if(!value) {std::fprintf(stderr,"Path clock filter assertion %lu failed at %d\n",assertions,line);std::abort();}
}
#define CHECK(value) require(value,__LINE__)
static void near(long double value,long double expected,long double tolerance=1e-12L) {
    CHECK(std::abs(value-expected)<=tolerance);
}
using motionkit::PathClockRateFilter;

static void rational_step() {
    PathClockRateFilter filter(1,1'000'000'000);
    CHECK(filter.request(0));
    auto state=filter.state();near(state.rate,1);near(state.first,0);near(state.second,0);near(state.third,-1);
    near(filter.advance()/1e9L,23.L/24);
    state=filter.state();near(state.rate,5.L/6);near(state.first,-.5);near(state.second,-1);near(state.third,2);
    near(filter.advance()/1e9L,.5);
    state=filter.state();near(state.rate,1.L/6);near(state.first,-.5);near(state.second,1);near(state.third,-1);
    near(filter.advance()/1e9L,1.L/24);
    state=filter.state();near(state.rate,0,0);near(state.first,0,0);near(state.second,0,0);near(state.third,0,0);
    CHECK(filter.settled());CHECK(filter.advance()==0);CHECK(filter.stopSupportNs()==1'500'000'000);
}

static void finite_history() {
    for(auto width:{1u,2u,3u,16u,101u}) {
        PathClockRateFilter filter(width,1'000'000);
        CHECK(filter.request(.375));
        const auto bounds=filter.derivativeBounds();
        long double total=0;
        for(unsigned tick=0;tick<filter.settlingPeriods();++tick) {
            CHECK(!filter.settled());
            const auto state=filter.state();
            CHECK(state.rate>=.375L && state.rate<=1);
            CHECK(std::abs(state.first)<=bounds.first*(1+1e-12L));
            CHECK(std::abs(state.second)<=bounds.second*(1+1e-12L));
            CHECK(std::abs(state.third)<=bounds.third*(1+1e-12L));
            const long double dt=.001L;
            const auto exact=(state.rate+dt*(state.first/2+dt*(state.second/6+dt*state.third/24)))*1e6L;
            const auto advanced=filter.advance();
            CHECK(advanced>=0 && advanced<=1e6L);
            near(advanced,exact,1e-7L);total+=advanced;
        }
        near(total,1.5L*width*1e6L*1.375L,1e-6L);
        const auto state=filter.state();CHECK(filter.settled());
        near(state.rate,.375,0);near(state.first,0,0);near(state.second,0,0);near(state.third,0,0);
    }
}

static void retargets() {
    for(auto width:{1u,2u,3u,17u,64u,511u}) {
        PathClockRateFilter filter(width,1'000'000);
        const auto before=allocations;
        const auto bounds=filter.derivativeBounds();
        unsigned seed=0x84731u;
        for(unsigned tick=0;tick<10000;++tick) {
            seed=1664525u*seed+1013904223u;
            const double rate=tick%7==0?0:tick%7==1?1:static_cast<double>(seed)/UINT32_MAX;
            CHECK(filter.request(rate));
            const auto state=filter.state();
            CHECK(state.rate>=0 && state.rate<=1);
            CHECK(std::abs(state.first)<=bounds.first*(1+1e-12L));
            CHECK(std::abs(state.second)<=bounds.second*(1+1e-12L));
            CHECK(std::abs(state.third)<=bounds.third*(1+1e-12L));
            const auto advance=filter.advance();CHECK(advance>=0 && advance<=1e6L);
        }
        CHECK(filter.request(0));long double travel=0;
        for(unsigned tick=0;tick<filter.settlingPeriods();++tick)travel+=filter.advance();
        CHECK(filter.settled());CHECK(filter.state().rate==0);CHECK(filter.advance()==0);
        CHECK(travel<=filter.stopSupportNs()+1e-6L);
        CHECK(allocations==before);
    }
}

static void long_run_and_bounds() {
    PathClockRateFilter nominal(17,1'000'000);
    const auto count=allocations;
    for(unsigned tick=0;tick<1'000'000;++tick)CHECK(nominal.advance()==1e6L);
    CHECK(allocations==count);CHECK(nominal.state().rate==1);
    PathClockRateFilter maximum(8192,1'000'000);
    CHECK(maximum.request(0));CHECK(maximum.advance()>0);
    CHECK(maximum.state().rate>=0 && maximum.state().rate<=1);
    CHECK(!maximum.request(-.1));CHECK(!maximum.request(1.1));
    CHECK(!maximum.request(std::numeric_limits<double>::quiet_NaN()));
    CHECK(!maximum.request(std::numeric_limits<double>::infinity()));
    CHECK(maximum.requestedRate()==0);
    PathClockRateFilter coalesced(17,1'000'000);
    CHECK(coalesced.request(0));CHECK(coalesced.request(.5));CHECK(coalesced.request(.75));
    near(coalesced.state().rate,1,0);near(coalesced.state().first,0,0);near(coalesced.state().second,0,0);
    for(auto width:{0u,8193u}) {
        bool refused=false;try {PathClockRateFilter invalid(width,1'000'000);}catch(const std::invalid_argument&) {refused=true;}
        CHECK(refused);
    }
    bool refused=false;try {PathClockRateFilter invalid(1,INT64_MAX);}catch(const std::invalid_argument&) {refused=true;}
    CHECK(refused);
}

static void complete_clock_certificate() {
    using motionkit::certifyPathClockRow;
    using motionkit::PathClockRowRefusal;
    PathClockRateFilter fast(1,1'000'000);
    // Both sources pass constant-k V/A/J scaling. Changing k adds physical
    // jerk even on a straight constant-speed source, and on an accelerating row.
    auto rejected=certifyPathClockRow({1,0,0},{2,1000,1e6L},fast);
    CHECK(rejected.refusal==PathClockRowRefusal::Jerk);
    rejected=certifyPathClockRow({0,1,0},{0,2,1000},fast);
    CHECK(rejected.refusal==PathClockRowRefusal::Jerk);
    rejected=certifyPathClockRow({1,1,0},{2,100,1e9L},fast);
    CHECK(rejected.refusal==PathClockRowRefusal::Acceleration);

    PathClockRateFilter slow(1000,1'000'000);
    for(auto single_precision:{false,true}) {
        const auto certificate=single_precision?
            certifyPathClockRow<float>({1,2,3},{2,4,12},slow,{.5,1}):
            certifyPathClockRow<double>({1,2,3},{2,4,12},slow,{.5,1});
        CHECK(certificate.accepted());
        CHECK(certificate.mapped.acceleration>=2.75L && certificate.mapped.jerk>=9.5L);
        CHECK(certificate.physical.velocity==2 && certificate.physical.acceleration==4 && certificate.physical.jerk==12);
        CHECK(certificate.reserve.acceleration==.5L && certificate.reserve.jerk==1);
    }
    CHECK(certifyPathClockRow({1,2,3},{2,4,9.75L},slow).accepted());
    CHECK(!certifyPathClockRow({1,2,3},{2,4,9.75L},slow,{0,.5}).accepted());
    CHECK(certifyPathClockRow({.6L,1,1},{1,5,20},slow).accepted());
    // The two joint rows fit, but their CoreXY sum row does not.
    CHECK(certifyPathClockRow({1.2L,2,2},{1,10,40},slow).refusal==PathClockRowRefusal::Velocity);
    CHECK(certifyPathClockRow({0,0,0},{0,0,0},slow).accepted());
    CHECK(!certifyPathClockRow({-1,0,0},{1,1,1},slow).accepted());
    CHECK(!certifyPathClockRow({1,0,0},{1,1,1},slow,{2,0}).accepted());
    CHECK(!certifyPathClockRow({1,0,0},{1,1,std::numeric_limits<long double>::infinity()},slow).accepted());

    PathClockRateFilter filter(100,1'000'000);
    const auto certificate=certifyPathClockRow({2.5L,2,1},{3,60,1000},filter,{1,1});
    CHECK(certificate.accepted());
    long double tau=0;
    for(unsigned tick=0;tick<500;++tick) {
        CHECK(filter.request(tick%3==0?0:tick%3==1?1:.375));
        const auto state=filter.state();
        const auto v=1+tau+tau*tau/2,a=1+tau;
        const auto velocity=v*state.rate;
        const auto acceleration=a*state.rate*state.rate+v*state.first;
        const auto jerk=state.rate*state.rate*state.rate+3*a*state.rate*state.first+v*state.second;
        CHECK(std::abs(velocity)<=certificate.mapped.velocity);
        CHECK(std::abs(acceleration)<=certificate.mapped.acceleration);
        CHECK(std::abs(jerk)<=certificate.mapped.jerk);
        tau+=filter.advance()*1e-9L;
    }
    using motionkit::PathClockSourceEnd;
    using motionkit::PathClockGuardRefusal;
    const auto support=filter.stopSupportNs();
    const auto short_guard=motionkit::certifyPathClockGuard(0,1'000'000'000,
        1'000'000'000+support,PathClockSourceEnd::Moving,filter);
    CHECK(short_guard.refusal==PathClockGuardRefusal::InsufficientSupport);
    const auto guarded=motionkit::certifyPathClockGuard(0,1'000'000'000,
        1'000'000'000+support+filter.ownerPeriodNs(),PathClockSourceEnd::Moving,filter);
    CHECK(guarded.accepted() && !guarded.usesFinalRest);
    const auto final=motionkit::certifyPathClockGuard(0,1'000'000'000,
        1'000'000'000,PathClockSourceEnd::CertifiedRest,filter);
    CHECK(final.accepted() && final.usesFinalRest);
    CHECK(!motionkit::certifyPathClockGuard(0,1'000'000'000,
        999'999'999,PathClockSourceEnd::CertifiedRest,filter).accepted());
    CHECK(!motionkit::certifyPathClockGuard(1'000'000'000,1'000'000'000,
        2'000'000'000,PathClockSourceEnd::Moving,filter).accepted());
}

static void relative_source_clock() {
    constexpr std::uint64_t origin=std::uint64_t(1)<<62;
    motionkit::PathClockCursor zero,late(origin);
    PathClockRateFilter filter(16,1'000'000);
    for(unsigned tick=0;tick<10000;++tick) {
        CHECK(filter.request(tick%7==0?0:tick%7==1?1:.375));
        const auto advance=filter.advance();
        CHECK(zero.advance(advance));CHECK(late.advance(advance));
        CHECK(late.wholeNs()-origin==zero.wholeNs());
        CHECK(late.fractionNs()==zero.fractionNs());
    }
    motionkit::PathClockCursor tiny(origin);
    for(unsigned i=0;i<8;++i)CHECK(tiny.advance(.125L));
    CHECK(tiny.wholeNs()==origin+1 && tiny.fractionNs()==0);
    motionkit::PathClockCursor end(UINT64_MAX);
    CHECK(end.advance(.5L));
    for(auto invalid:{-.5L, .5L, std::ldexp(1.L,64),
            std::numeric_limits<long double>::infinity(),
            std::numeric_limits<long double>::quiet_NaN()}) {
        CHECK(!end.advance(invalid));
        CHECK(end.wholeNs()==UINT64_MAX && end.fractionNs()==.5L);
    }
}

static void between_owner_ticks() {
    for(auto width:{1u,2u,16u,101u}) {
        PathClockRateFilter filter(width,1'000'000);
        const auto bound=filter.derivativeBounds();
        for(unsigned tick=0;tick<700;++tick) {
            CHECK(filter.request(tick%7==0?0:tick%7==1?1:.375));
            const auto before=filter.state();
            const auto allocation_before=allocations;
            const auto curve=filter.interval();
            CHECK(allocations==allocation_before);
            long double previous=0;
            for(unsigned subdivision=0;subdivision<=16;++subdivision) {
                motionkit::PathClockRateJet jet{};
                long double source=-1;
                CHECK(curve.evaluate(subdivision/16.L,jet,source));
                CHECK(jet.rate>=0 && jet.rate<=1);
                CHECK(std::abs(jet.first)<=bound.first);
                CHECK(std::abs(jet.second)<=bound.second);
                CHECK(std::abs(jet.third)<=bound.third);
                CHECK(source>=previous && source<=filter.ownerPeriodNs());
                previous=source;
                if(subdivision==0) {
                    near(jet.rate,before.rate);
                    near(jet.first,before.first,1e-11L*bound.first);
                    near(jet.second,before.second,1e-11L*bound.second);
                }
            }
            near(previous,filter.advance(),1e-9L);
            const auto after=filter.state();
            motionkit::PathClockRateJet endpoint{};
            long double source=0;
            CHECK(curve.evaluate(1,endpoint,source));
            near(endpoint.rate,after.rate);
            near(endpoint.first,after.first,1e-11L*bound.first);
            near(endpoint.second,after.second,1e-11L*bound.second);
        }
    }
    PathClockRateFilter stop(1,1'000'000'000);
    CHECK(stop.request(0));stop.advance();stop.advance();
    motionkit::PathClockRateJet jet{};
    long double source=0;
    CHECK(stop.interval().evaluate(1-1e-9L,jet,source));
    CHECK(jet.rate>0 && jet.rate<1e-25L); // no cancellation at the tiny tail
    const auto curve=stop.interval();
    const auto saved=jet;
    CHECK(!curve.evaluate(-.1L,jet,source));CHECK(jet.rate==saved.rate);
}

static void owner_tick_rollback() {
    PathClockRateFilter filter(16,1'000'000),foreign(16,1'000'000);
    for(unsigned tick=0;tick<400;++tick) {
        const auto before=filter.state();
        const auto target=filter.requestedRate();
        const auto tick_start=filter.checkpoint();
        const auto allocations_before=allocations;
        CHECK(filter.request(tick%3==0?0:tick%3==1?1:.375));
        const auto first_advance=filter.advance();
        const auto owner_sample=filter.state();
        const auto predicted_start=filter.checkpoint();
        const auto second_advance=filter.advance();
        CHECK(filter.restore(predicted_start));
        CHECK(filter.state().rate==owner_sample.rate);
        CHECK(filter.state().first==owner_sample.first);
        CHECK(filter.advance()==second_advance);
        CHECK(filter.restore(predicted_start));
        CHECK(filter.restore(tick_start));
        CHECK(filter.requestedRate()==target);
        CHECK(filter.state().rate==before.rate);
        CHECK(filter.state().first==before.first);
        CHECK(filter.state().second==before.second);
        CHECK(filter.state().third==before.third);
        CHECK(!filter.restore(predicted_start)); // future checkpoint
        CHECK(!foreign.restore(tick_start));
        CHECK(filter.request(tick%3==0?0:tick%3==1?1:.375));
        CHECK(filter.advance()==first_advance);
        CHECK(filter.state().rate==owner_sample.rate);
        CHECK(filter.state().first==owner_sample.first);
        CHECK(filter.state().second==owner_sample.second);
        CHECK(allocations==allocations_before);
    }
    const auto stale=filter.checkpoint();filter.advance();filter.advance();
    const auto after=filter.state();
    CHECK(!filter.restore(stale));
    CHECK(filter.state().rate==after.rate && filter.state().first==after.first);
    const auto before_reset=filter.checkpoint();
    CHECK(filter.resetAtRest(.375));
    CHECK(!filter.restore(before_reset));
    const auto reset=filter.state();
    CHECK(reset.rate==.375L && reset.first==0 && reset.second==0 && reset.third==0);
    CHECK(filter.advance()==375'000);
}

// Synthetic source Q(tau)=(u,.05*u^2), u=.2+.6*tau+.1*tau^2.
// Exercise the production rate filter and full chain rule on the curved source;
// HOLD changes only its clock, never its geometry or retained polynomial.
static void curved_source_hold_and_override() {
    PathClockRateFilter filter(100,1'000'000);
    const auto x=motionkit::certifyPathClockRow({.8L,.2L,0},{1,20,1000},filter,{.1L,1});
    const auto y=motionkit::certifyPathClockRow({.072L,.082L,.048L},{1,20,1000},filter,{.1L,1});
    CHECK(x.accepted() && y.accepted());
    long double tau=0,last_u=.2L;
    for(unsigned tick=0;tick<500;++tick) {
        if(tick==30)CHECK(filter.request(.4));
        if(tick==90)CHECK(filter.request(0));
        const auto interval=filter.interval();
        for(unsigned sample=0;sample<=16;++sample) {
            motionkit::PathClockRateJet rate{};long double source_ns=0;
            CHECK(interval.evaluate(sample/16.L,rate,source_ns));
            const auto t=tau+source_ns*1e-9L;
            CHECK(t>=0 && t<=1);
            const auto u=.2L+.6L*t+.1L*t*t,du=.6L+.2L*t;
            const long double q[2]={u,.05L*u*u};
            const long double v[2]={du,.1L*u*du};
            const long double a[2]={.2L,.1L*(du*du+.2L*u)};
            const long double j[2]={0,.06L*du};
            near(q[1],.05L*q[0]*q[0]);
            CHECK(q[0]>=last_u-1e-15L);last_u=q[0];
            for(unsigned axis=0;axis<2;++axis) {
                const auto& proof=axis==0?x:y;
                CHECK(std::abs(v[axis]*rate.rate)<=proof.mapped.velocity);
                CHECK(std::abs(a[axis]*rate.rate*rate.rate+v[axis]*rate.first)<=proof.mapped.acceleration);
                CHECK(std::abs(j[axis]*rate.rate*rate.rate*rate.rate+
                    3*a[axis]*rate.rate*rate.first+v[axis]*rate.second)<=proof.mapped.jerk);
            }
        }
        tau+=filter.advance()*1e-9L;
    }
    const auto stopped=filter.state();
    CHECK(stopped.rate==0 && stopped.first==0 && stopped.second==0);
    const auto held=tau;
    for(unsigned tick=0;tick<100;++tick)tau+=filter.advance()*1e-9L;
    CHECK(tau==held);
}

int main() {
    curved_source_hold_and_override();rational_step();finite_history();retargets();long_run_and_bounds();complete_clock_certificate();relative_source_clock();between_owner_ticks();owner_tick_rollback();
    std::printf("Path clock rate filter tests passed (%lu assertions)\n",assertions);
}
