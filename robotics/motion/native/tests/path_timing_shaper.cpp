#include "motionkit.h"
#include "trajectory_core.hpp"
#include "path_timing_test_limits.hpp"
#include "../src/path_shaping_envelope.hpp"
#include "../src/path_time_shaper.hpp"
#include "../src/path_jerk_probes.hpp"
#include "../src/scurve_profile.hpp"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <memory>
#include <stdexcept>
#include <vector>

static unsigned checks=0;
static void require_at(bool value,int line) {
    ++checks;
    if(!value) {
        std::fprintf(stderr,"Streamed scalar shaping check %u at line %d failed\n",checks,line);
        throw std::runtime_error("Streamed scalar shaping invariant failed");
    }
}
#define require(value) require_at((value),__LINE__)

static void near(double a,double b,double tolerance) {
    if(std::abs(a-b)>tolerance)std::fprintf(stderr,"stream shaping %.17g != %.17g tolerance %.3g\n",a,b,tolerance);
    require(std::abs(a-b)<=tolerance);
}
struct Window {
    mk_path_timing_preview_handle preview{};
    mk_time_law_handle law{};
    mk_trajectory_handle trajectory{};
    int64_t begin=0,duration=0;
    ~Window() {mk_path_timing_preview_destroy(preview);mk_time_law_destroy(law);mk_trajectory_destroy(trajectory);}
};
struct Stream {
    mk_path_timing_stream_handle value{};
    ~Stream(){mk_path_timing_stream_destroy(value);}
};
static mk_path_source_block generating_at(mk_time_law_handle law,double distance) {
    mk_path_source_info info{};info.struct_size=sizeof(info);
    require(mk_time_law_source_info(law,&info)==MK_OK);
    for(uint32_t index=0;index<info.block_count;++index) {
        mk_path_source_block block{};block.struct_size=sizeof(block);
        require(mk_time_law_source_block(law,index,&block)==MK_OK);
        if(block.begin_s<=distance && distance<block.end_s)return block;
    }
    throw std::runtime_error("Generating interval missing at retained path state");
}
static void interior_jerk_witnesses() {
    // Both signs of a narrow interior physical violation. Endpoints and the
    // midpoint obey the cap; the analytic stationary point does not.
    for(long double sign:{-1.L,1.L})for(long double center:{.13L,.359L,.87L}) {
        unsigned calls=0;
        auto peak=[&](long double x,long double headroom) {
            ++calls;
            const auto delta=x-center;
            return motionkit::PathJerkJet{sign*(1+headroom-.01L*delta*delta),sign*(-.02L*delta)};
        };
        for(long double x:{0.L,.5L,1.L})require(std::abs(peak(x,5e-6L).value)<1);
        calls=0;
        require(!motionkit::pathJerkProbesFit(1,[&](long double x){return peak(x,5e-6L);}));
        require(calls<=67);
        calls=0;
        require(motionkit::pathJerkProbesFit(1,[&](long double x){return peak(x,-5e-6L);}));
        require(calls<=67);
    }
    require(motionkit::pathJerkProbesFit(1,[](long double){return motionkit::PathJerkJet{1,0};}));
    require(!motionkit::pathJerkProbesFit(1,[](long double){
        return motionkit::PathJerkJet{std::numeric_limits<long double>::infinity(),0};}));
}
static void clock_endpoint_velocity_extremum() {
    mk_time_stage stage{};stage.struct_size=sizeof(stage);stage.duration_ns=20'000'000;
    stage.jerk=1;
    const auto check=[&](double minimum_time,double depth,mk_result expected) {
        stage.acceleration=-minimum_time;stage.speed=.5*minimum_time*minimum_time-depth;
        mk_time_law_handle law{};
        require(mk_time_law_create(&stage,1,&law)==expected);
        if(expected==MK_OK)mk_time_law_destroy(law);
        else require(law.id==0);
    };
    // A root just inside the rounded stopping endpoint owns its existing
    // one-tick allocation. Interior reversals remain strictly refused.
    check(.02-.25e-9,1e-16,MK_OK);
    check(.01,1e-9,MK_ERROR_INVALID_ARGUMENT);
    check(.02-.25e-9,1e-6,MK_ERROR_INVALID_ARGUMENT);
}
static void clock_join_uncertainty() {
    mk_time_stage stages[2]{};
    for(int i=0;i<2;++i) {
        auto& stage=stages[i];stage.struct_size=sizeof(stage);stage.start_ns=i*100'000'000;
        stage.duration_ns=100'000'000;stage.start_s=i*.11;stage.speed=1+i*.2;stage.acceleration=2;
    }
    auto check=[&](double position_jump,double velocity_jump,mk_result expected) {
        stages[1].start_s=.11+position_jump;stages[1].speed=1.2+velocity_jump;
        mk_time_law_handle law{};require(mk_time_law_create(stages,2,&law)==expected);
        if(expected==MK_OK)mk_time_law_destroy(law);else require(law.id==0);
    };
    check(1e-9,0,MK_OK);check(0,1e-9,MK_OK);
    check(1e-8,0,MK_ERROR_INVALID_ARGUMENT);check(0,1e-8,MK_ERROR_INVALID_ARGUMENT);
    // A velocity jump with zero acceleration has no clock uncertainty.
    stages[0].acceleration=stages[1].acceleration=0;
    stages[1].start_s=.1;stages[1].speed=1+5e-10;
    mk_time_law_handle refused{};require(mk_time_law_create(stages,2,&refused)==MK_ERROR_INVALID_ARGUMENT);
    require(!refused.id);
}
static mk_path_handle line(const std::vector<double>& distances) {
    std::vector<mk_path_sample> samples(distances.size());
    for(size_t i=0;i<samples.size();++i) {
        auto& p=samples[i];p.struct_size=sizeof(p);p.joint_count=1;
        p.s=p.position[0]=distances[i];p.first[0]=1;
    }
    mk_path_handle result{};require(mk_path_create(samples.data(),samples.size(),&result)==MK_OK);return result;
}
static void create(Stream& stream,const std::vector<double>& distances,const std::vector<double>& caps={},
        double start=0,double end=0,uint32_t method=MK_PATH_TIMING_AFFINE_JERK,
        mk_path_handle* retained_geometry=nullptr) {
    auto path=line(distances);double v=2,a=1,j=5,tolerance=1e-8;
    require(mk_path_timing_stream_create(path,TimingTestLimits(&v,&a,1,&j,1),method,
        caps.empty()?nullptr:caps.data(),caps.size(),start,end,&tolerance,1,0,1,nullptr,&stream.value)==MK_OK);
    if(retained_geometry)require(mk_path_retain(path,retained_geometry)==MK_OK);
    mk_path_destroy(path);
}
static std::vector<std::unique_ptr<Window>> collect(const std::vector<double>& delays,const std::vector<double>& weights) {
    Stream stream;create(stream,{0,100});
    const bool shaped=!delays.empty();
    if(shaped)require(mk_path_timing_stream_set_shaper(stream.value,delays.data(),weights.data(),delays.size(),8192,8)==MK_OK);
    std::vector<std::unique_ptr<Window>> windows;
    int64_t elapsed=0;uint32_t stage=0;double position=0,speed=0,acceleration=0;
    for(unsigned iteration=0;iteration<30;++iteration) {
        auto next=std::make_unique<Window>();mk_path_timing_stream_progress progress{};
        mk_timing_report timing{};
        const auto status=mk_path_timing_stream_step(stream.value,&progress,&next->preview,&timing,&next->law,&next->trajectory);
        if(status!=MK_OK)std::fprintf(stderr,"shaper step status %d at window %zu value %.17g limit %.17g\n",status,windows.size(),timing.value,timing.limit);
        require(status==MK_OK);
        if(progress.state==MK_TIMING_STREAM_DONE)break;
        require(progress.state==MK_TIMING_STREAM_READY);
        if(shaped && windows.empty()) {
            // A second preview invalidates the first without advancing history.
            Window stale;std::swap(stale.preview,next->preview);std::swap(stale.law,next->law);std::swap(stale.trajectory,next->trajectory);
            int64_t before=0;require(mk_trajectory_duration_ns(stale.trajectory,&before)==MK_OK);
            require(mk_path_timing_stream_step(stream.value,&progress,&next->preview,&timing,&next->law,&next->trajectory)==MK_OK);
            int64_t after=0;require(mk_trajectory_duration_ns(next->trajectory,&after)==MK_OK);require(before==after);
            require(mk_path_timing_stream_commit(stream.value,stale.preview)==MK_ERROR_INVALID_ARGUMENT);
        }
        require(progress.first_stage==stage);
        uint32_t count=0;require(mk_time_law_binding_count(next->law,&count)==MK_OK);stage+=count;
        require(mk_trajectory_duration_ns(next->trajectory,&next->duration)==MK_OK);
        require(next->duration>0 && next->duration<=10'000'000'000LL);
        mk_trajectory_state first{},last{};first.struct_size=last.struct_size=sizeof(first);
        require(mk_trajectory_evaluate(next->trajectory,0,&first)==MK_OK);
        require(mk_trajectory_evaluate(next->trajectory,next->duration,&last)==MK_OK);
        near(first.position[0],position,2e-11);near(first.velocity[0],speed,2e-11);near(first.acceleration[0],acceleration,2e-10);
        near(first.position[0],progress.start_s,2e-11);near(last.position[0],progress.end_s,2e-11);
        if(!windows.empty())require(first.velocity[0]>0); // artificial windows are moving, never stopped extensions
        mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=1;limits.derivative_claimed[0]=7;
        limits.max_velocity[0]=2;limits.max_acceleration[0]=1;limits.max_jerk[0]=5;
        limits.max_continuity_jump[0]=1e-10;limits.max_continuity_jump[1]=1e-9;limits.max_continuity_jump[2]=1e-8;
        mk_validation_report report{};report.struct_size=sizeof(report);
        require(mk_validate(next->trajectory,&limits,&report)==MK_OK);
        for(int check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK,MK_CHECK_CONTINUITY})require(report.checks[check].status==MK_CHECK_PASSED);
        require(mk_path_timing_stream_commit(stream.value,next->preview)==MK_OK);
        require(mk_path_timing_stream_commit(stream.value,next->preview)==MK_ERROR_INVALID_ARGUMENT);
        double zero=0,one=1;
        require(mk_path_timing_stream_set_shaper(stream.value,&zero,&one,1,8192,8)==MK_ERROR_INVALID_ARGUMENT);
        next->begin=elapsed;elapsed+=next->duration;
        position=last.position[0];speed=last.velocity[0];acceleration=last.acceleration[0];windows.push_back(std::move(next));
    }
    require(windows.size()>5 && windows.size()<30);near(position,100,2e-10);near(speed,0,2e-11);near(acceleration,0,2e-10);
    // The retained law owns preparation and raw delayed history, independently
    // of the original path, preview, stream and original law handle.
    mk_path_timing_stream_destroy(stream.value);stream.value={};
    for(size_t w=0;w<windows.size();++w) {
        auto& window=*windows[w];mk_time_law_handle retained{};
        require(mk_time_law_retain(window.law,&retained)==MK_OK);
        mk_time_law_destroy(window.law);window.law=retained;
        mk_path_source_info info{};info.struct_size=sizeof(info);
        require(mk_time_law_source_info(window.law,&info)==MK_OK);
        require(info.output_epoch_ns==window.begin && info.block_count>0 && info.raw_stage_count>0);
        require(info.impulse_count==delays.size());
        require(info.raw_begin_ns<=window.begin && info.raw_end_ns>=window.begin);
        std::vector<mk_time_stage> raw(info.raw_stage_count);
        int64_t end=info.raw_begin_ns;
        for(uint32_t i=0;i<info.raw_stage_count;++i) {
            raw[i].struct_size=sizeof(mk_time_stage);
            require(mk_time_law_source_stage(window.law,i,&raw[i])==MK_OK);
            require(raw[i].start_ns==end && raw[i].duration_ns>0);
            end+=raw[i].duration_ns;
        }
        require(end==info.raw_end_ns);
        mk_time_stage outside{};outside.struct_size=sizeof(outside);
        require(mk_time_law_source_stage(window.law,info.raw_stage_count,&outside)==MK_ERROR_INVALID_ARGUMENT);
        double boundary=0;
        for(uint32_t i=0;i<info.block_count;++i) {
            mk_path_source_block block{};block.struct_size=sizeof(block);
            require(mk_time_law_source_block(window.law,i,&block)==MK_OK);
            near(block.begin_s,boundary,1e-12);require(block.end_s>block.begin_s);
            require(block.max_velocity>0 && block.max_acceleration>0 && block.max_jerk>0);
            require(block.generating_velocity>0 && block.generating_acceleration>0 && block.generating_jerk>0);
            boundary=block.end_s;
        }
        near(boundary,100,1e-12);
        if(shaped) {
            std::vector<motionkit::PathTimeImpulse> kernel;
            long double weight_sum=0;
            for(uint32_t i=0;i<info.impulse_count;++i) {
                mk_path_source_impulse impulse{};impulse.struct_size=sizeof(impulse);
                require(mk_time_law_source_impulse(window.law,i,&impulse)==MK_OK);
                require(impulse.delay_ns==static_cast<int64_t>(std::llround(delays[i]*1e9)));
                kernel.push_back({impulse.delay_ns,impulse.amplitude});weight_sum+=impulse.amplitude;
            }
            near(weight_sum,1,1e-15);
            motionkit::PathTimeShaper replay(kernel,0);
            const auto stages=replay.filter(raw,window.begin,window.begin+window.duration,w+1==windows.size(),8192);
            mk_time_law_handle replayed{};
            require(mk_time_law_create(stages.data(),stages.size(),&replayed)==MK_OK);
            for(int sample=0;sample<=100;++sample) {
                const auto tick=static_cast<int64_t>(window.duration*(sample/100.L));
                const double time=tick*1e-9;double expected=0,actual=0;
                require(mk_path_times_to_distances(replayed,&time,1,&expected)==MK_OK);
                require(mk_path_times_to_distances(window.law,&time,1,&actual)==MK_OK);
                near(actual,expected,2e-11);
            }
            mk_time_law_destroy(replayed);
        }
        mk_path_source_impulse outside_impulse{};outside_impulse.struct_size=sizeof(outside_impulse);
        require(mk_time_law_source_impulse(window.law,info.impulse_count,&outside_impulse)==MK_ERROR_INVALID_ARGUMENT);
    }
    return windows;
}
static mk_trajectory_state evaluate(const std::vector<std::unique_ptr<Window>>& windows,int64_t time) {
    mk_trajectory_state result{};result.struct_size=sizeof(result);
    const auto end=windows.back()->begin+windows.back()->duration;
    if(time<0)return result;
    if(time>=end) {result.position[0]=100;return result;}
    for(const auto& window:windows)if(time<window->begin+window->duration) {
        require(mk_trajectory_evaluate(window->trajectory,time-window->begin,&result)==MK_OK);return result;
    }
    throw std::runtime_error("Missing source window");
}
static void stops_from_retained_publications() {
    for(int shaping=0;shaping<3;++shaping) {
        Stream stream;mk_path_handle geometry{};
        create(stream,{0,100},{},0,0,MK_PATH_TIMING_AFFINE_JERK,&geometry);
        const double delays[]{0,.02,.04},weights[]{1,shaping==1?1.0:2.0,1};
        if(shaping)require(mk_path_timing_stream_set_shaper(stream.value,delays,weights,shaping==1?2:3,8192,8)==MK_OK);
        std::vector<std::unique_ptr<Window>> windows;
        for(int i=0;i<30;++i) {
            auto next=std::make_unique<Window>();mk_path_timing_stream_progress progress{};
            require(mk_path_timing_stream_step(stream.value,&progress,&next->preview,nullptr,&next->law,&next->trajectory)==MK_OK);
            if(progress.state==MK_TIMING_STREAM_DONE)break;
            require(progress.state==MK_TIMING_STREAM_READY);
            require(mk_trajectory_duration_ns(next->trajectory,&next->duration)==MK_OK);
            require(mk_path_timing_stream_commit(stream.value,next->preview)==MK_OK);
            windows.push_back(std::move(next));
        }
        require(windows.size()>5);mk_path_timing_stream_destroy(stream.value);stream.value={};
        mk_path_handle retained{};
        require(mk_time_law_retain_geometry(windows[0]->law,&retained)==MK_OK);
        require(retained.id!=geometry.id);mk_path_destroy(geometry);geometry=retained;

        for(size_t w=0;w<windows.size();++w) {
            const auto& window=*windows[w];
            std::vector<int64_t> anchors{1'000'000,std::min<int64_t>(100'000'000,window.duration/4),window.duration/2};
            if(shaping && w+1==windows.size())anchors.push_back(window.duration-1'000'000);
            for(auto anchor:anchors) {
                mk_time_law_handle stopped{};mk_trajectory_handle executed{};
                const auto status=mk_path_stop(geometry,window.law,anchor,2,8192,&stopped,&executed);
                if(status!=MK_OK)std::fprintf(stderr,"Retained stop failed shape=%d window=%zu anchor=%lld status=%d\n",
                    shaping,w,static_cast<long long>(anchor),status);
                require(status==MK_OK);
                mk_trajectory_state before{},after{},rest{};before.struct_size=after.struct_size=rest.struct_size=sizeof(before);
                require(mk_trajectory_evaluate(window.trajectory,anchor,&before)==MK_OK);
                require(mk_trajectory_evaluate(executed,0,&after)==MK_OK);
                near(before.position[0],after.position[0],2e-10);
                near(before.velocity[0],after.velocity[0],2e-10);
                near(before.acceleration[0],after.acceleration[0],2e-9);
                int64_t duration=0;require(mk_trajectory_duration_ns(executed,&duration)==MK_OK);
                require(duration>0);require(mk_trajectory_evaluate(executed,duration,&rest)==MK_OK);
                near(rest.velocity[0],0,1e-8);near(rest.acceleration[0],0,1e-8);
                require(rest.position[0]>=after.position[0] && rest.position[0]<=100+1e-10);
                mk_limits limits=TimingTestLimits(std::vector<double>{2}.data(),std::vector<double>{1}.data(),1,std::vector<double>{5}.data(),1);
                limits.max_continuity_jump[0]=1e-10;limits.max_continuity_jump[1]=1e-9;limits.max_continuity_jump[2]=1e-8;
                mk_validation_report report{};report.struct_size=sizeof(report);
                require(mk_validate(executed,&limits,&report)==MK_OK);
                for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK,MK_CHECK_CONTINUITY})
                    require(report.checks[check].status==MK_CHECK_PASSED);
                mk_path_source_info info{};info.struct_size=sizeof(info);
                require(mk_time_law_source_info(stopped,&info)==MK_OK);
                require(info.impulse_count==(shaping?shaping==1?2u:3u:0u));
                mk_time_law_destroy(stopped);mk_trajectory_destroy(executed);
            }
        }
        mk_time_law_handle refused{};mk_trajectory_handle missing{};
        auto unrelated=line({0,100});
        require(mk_path_stop(unrelated,windows[0]->law,100'000'000,2,8192,&refused,&missing)==MK_ERROR_INVALID_ARGUMENT);
        require(!refused.id && !missing.id);mk_path_destroy(unrelated);mk_path_destroy(geometry);
    }
}

// The driven rows are already part of q(s). Resume must never regenerate their
// ramps or lower a newly fitted curve: compare every emitted sample to the
// original polynomial at the retained scalar distance, across native windows.
// Rounded constant-deceleration/release joins must use the same executor
// clock uncertainty in scalar-law admission as in full joint certification.
// Include the source splice and the following stationary hold in that proof.
static void stops_during_constant_deceleration() {
    auto geometry=line({0,1});Stream stream;
    const double v=1./3,a=3,j=387.0988066925914,tolerance=1e-8;
    require(mk_path_timing_stream_create(geometry,TimingTestLimits(&v,&a,1,&j,1),MK_PATH_TIMING_AFFINE_JERK,
        nullptr,0,0,0,&tolerance,1,0,1,nullptr,&stream.value)==MK_OK);
    const double delays[]={0,.02},weights[]={1,1};
    require(mk_path_timing_stream_set_shaper(stream.value,delays,weights,2,8192,8)==MK_OK);
    Window source;mk_path_timing_stream_progress progress{};
    require(mk_path_timing_stream_step(stream.value,&progress,&source.preview,nullptr,&source.law,&source.trajectory)==MK_OK);
    require(progress.final_window);
    mk_path_source_info info{};info.struct_size=sizeof(info);
    require(mk_time_law_source_info(source.law,&info)==MK_OK);
    unsigned tried=0;
    for(uint32_t index=0;index<info.raw_stage_count;++index) {
        mk_time_stage stage{};stage.struct_size=sizeof(stage);
        require(mk_time_law_source_stage(source.law,index,&stage)==MK_OK);
        if(stage.jerk!=0 || stage.acceleration> -2.9 || stage.duration_ns<10'000'000)continue;
        for(int fraction=1;fraction<10;++fraction) {
            const auto anchor=stage.start_ns+stage.duration_ns*fraction/10-info.output_epoch_ns;
            Window stopped;require(mk_path_stop(geometry,source.law,anchor,1,8192,&stopped.law,&stopped.trajectory)==MK_OK);
            require(mk_trajectory_duration_ns(stopped.trajectory,&stopped.duration)==MK_OK);
            mk_trajectory_state initial{},before{},rest{};
            initial.struct_size=before.struct_size=rest.struct_size=sizeof(rest);
            require(mk_trajectory_evaluate(source.trajectory,anchor,&before)==MK_OK);
            require(mk_trajectory_evaluate(stopped.trajectory,0,&initial)==MK_OK);
            require(mk_trajectory_evaluate(stopped.trajectory,stopped.duration,&rest)==MK_OK);
            near(initial.position[0],before.position[0],1e-12);
            near(initial.velocity[0],before.velocity[0],1e-12);
            near(initial.acceleration[0],before.acceleration[0],1e-12);
            near(rest.velocity[0],0,1e-9);near(rest.acceleration[0],0,1e-9*j);
            Window joined;
            require(mk_trajectory_slice(source.trajectory,0,anchor,&joined.trajectory)==MK_OK);
            require(mk_trajectory_append_copy(joined.trajectory,stopped.trajectory)==MK_OK);
            mk_segment wait{};wait.struct_size=sizeof(wait);wait.joint_count=1;
            wait.t0_ns=anchor+stopped.duration;wait.duration_ns=1'000'000;
            wait.coefficients[0].value[0]=rest.position[0];
            require(mk_trajectory_append_segment(joined.trajectory,&wait)==MK_OK);
            auto limits=TimingTestLimits(&v,&a,1,&j,1);
            // Explicit one-tick executor allocation, in P/V/A units.
            // A fixed 1e-8 acceleration claim is finer than J*1 ns here.
            limits.max_continuity_jump[0]=v*1e-9;limits.max_continuity_jump[1]=a*1e-9;
            limits.max_continuity_jump[2]=j*1e-9;
            mk_validation_report report{};report.struct_size=sizeof(report);
            require(mk_validate(joined.trajectory,&limits,&report)==MK_OK);
            for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK,MK_CHECK_CONTINUITY}) {
                if(report.checks[check].status!=MK_CHECK_PASSED) {
                    const auto& item=report.checks[check];
                    std::fprintf(stderr,"Clocked stop fraction=%d check=%d derivative=%u value=%.17g limit=%.17g tolerance=%.17g time=%.17g\n",
                        fraction,check,item.derivative_order,item.value,item.limit,item.tolerance,item.time_seconds);
                }
                require(report.checks[check].status==MK_CHECK_PASSED);
            }
            ++tried;
        }
    }
    require(tried==9);mk_path_destroy(geometry);
}

static void moving_curved_revisions() {
    const double angle=std::acos(-1.)/2;
    std::vector<mk_path_sample> points(17);
    for(size_t i=0;i<points.size();++i) {
        const double theta=angle*i/(points.size()-1);auto& point=points[i];
        point.struct_size=sizeof(point);point.joint_count=2;point.piece_id=1;point.angular_rate=1;
        point.s=theta;point.position[0]=std::sin(theta);point.position[1]=1-std::cos(theta);
        point.first[0]=std::cos(theta);point.first[1]=std::sin(theta);
        point.second[0]=point.second_before[0]=-std::sin(theta);
        point.second[1]=point.second_before[1]=std::cos(theta);
    }
    mk_path_handle path{};require(mk_path_create(points.data(),points.size(),&path)==MK_OK);
    const double v[]={2,2},a[]={1,1},j[]={5,5},tolerances[]={1e-8,1e-8};
    const std::vector<double> caps(points.size()-1,1);
    for(int shaping=1;shaping<=2;++shaping) {
        Stream original;
        require(mk_path_timing_stream_create(path,TimingTestLimits(v,a,2,j,2),MK_PATH_TIMING_AFFINE_JERK,
            caps.data(),caps.size(),0,0,tolerances,2,0,1,nullptr,&original.value)==MK_OK);
        const double delays[]={0,.02,.04},weights[]={1,2,1};
        require(mk_path_timing_stream_set_shaper(original.value,delays,weights,shaping+1,8192,8)==MK_OK);
        Window first;mk_path_timing_stream_progress progress{};
        require(mk_path_timing_stream_step(original.value,&progress,&first.preview,nullptr,&first.law,&first.trajectory)==MK_OK);
        // At 700 ms the faster ZV revision has a 0.939 ms initial filter
        // cell. Its published interpolation residual must not be squeezed
        // into that cell (or into smaller derivative-refinement cells).
        for(int64_t anchor:{100'000'000LL,700'000'000LL,2'000'000'000LL})for(double ratio:{.75,1.25}) {
            Stream revised;
            auto status=mk_path_retime_stream(path,first.law,anchor,ratio,256,1,8192,&revised.value);
            if(status!=MK_OK)std::fprintf(stderr,"Curved moving prepare shape=%d anchor=%lld ratio=%.2f status=%d\n",
                shaping,static_cast<long long>(anchor),ratio,status);
            require(status==MK_OK);
            Window result;
            require(mk_path_timing_stream_step(revised.value,&progress,&result.preview,nullptr,&result.law,&result.trajectory)==MK_OK);
            require(progress.final_window);
            require(mk_trajectory_duration_ns(result.trajectory,&result.duration)==MK_OK);
            mk_limits limits=TimingTestLimits(v,a,2,j,2);
            limits.max_continuity_jump[0]=1e-10;limits.max_continuity_jump[1]=1e-9;limits.max_continuity_jump[2]=1e-8;
            mk_validation_report report{};report.struct_size=sizeof(report);
            require(mk_validate(result.trajectory,&limits,&report)==MK_OK);
            for(int check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK,MK_CHECK_CONTINUITY})
                require(report.checks[check].status==MK_CHECK_PASSED);
            mk_trajectory_state prior{},initial{},last{};
            prior.struct_size=initial.struct_size=last.struct_size=sizeof(last);
            require(mk_trajectory_evaluate(first.trajectory,anchor,&prior)==MK_OK);
            require(mk_trajectory_evaluate(result.trajectory,0,&initial)==MK_OK);
            require(mk_trajectory_evaluate(result.trajectory,result.duration,&last)==MK_OK);
            for(int joint=0;joint<2;++joint)
                std::fprintf(stderr,"Curved moving initial shape=%d anchor=%lld ratio=%.2f joint=%d dp=%.17g dv=%.17g da=%.17g\n",
                    shaping,static_cast<long long>(anchor),ratio,joint,initial.position[joint]-prior.position[joint],
                    initial.velocity[joint]-prior.velocity[joint],initial.acceleration[joint]-prior.acceleration[joint]);
            Window joined;
            require(mk_trajectory_slice(first.trajectory,0,anchor,&joined.trajectory)==MK_OK);
            require(mk_trajectory_append_copy(joined.trajectory,result.trajectory)==MK_OK);
            mk_validation_report joined_report{};joined_report.struct_size=sizeof(joined_report);
            require(mk_validate(joined.trajectory,&limits,&joined_report)==MK_OK);
            const auto& handover=joined_report.checks[MK_CHECK_JERK];
            std::fprintf(stderr,"Curved moving joined jerk status=%u joint=%u derivative=%u value=%.17g time=%.17g tolerance=%.17g\n",
                handover.status,handover.joint,handover.derivative_order,handover.value,handover.time_seconds,handover.tolerance);
            require(handover.status==MK_CHECK_PASSED);
            for(int joint=0;joint<2;++joint) {
                near(initial.position[joint],prior.position[joint],1e-12);
                near(initial.velocity[joint],prior.velocity[joint],1e-12);
                near(initial.acceleration[joint],prior.acceleration[joint],1e-12);
                near(last.position[joint],1,2e-8);near(last.velocity[joint],0,1e-9);near(last.acceleration[joint],0,1e-8);
            }
            for(int sample=0;sample<=100;++sample) {
                const double time=result.duration*1e-9*sample/100;double distance=0;
                require(mk_path_times_to_distances(result.law,&time,1,&distance)==MK_OK);
                mk_trajectory_state state{};state.struct_size=sizeof(state);
                require(mk_trajectory_evaluate(result.trajectory,static_cast<int64_t>(result.duration*(sample/100.L)),&state)==MK_OK);
                near(state.position[0],std::sin(distance),2e-8);near(state.position[1],1-std::cos(distance),2e-8);
            }
        }
    }
    mk_path_destroy(path);
}

// The source is already braking for a downstream feed drop. Requiring its
// current speed to be viable with zero acceleration discards that certified
// braking history even for an unchanged feed request.
static void moving_decelerating_entry() {
    Stream original;mk_path_handle geometry{};
    create(original,{0,3,3.05,8},{1,.4,1},0,0,MK_PATH_TIMING_AFFINE_JERK,&geometry);
    Window source;mk_path_timing_stream_progress progress{};
    require(mk_path_timing_stream_step(original.value,&progress,&source.preview,nullptr,&source.law,&source.trajectory)==MK_OK);
    require(mk_trajectory_duration_ns(source.trajectory,&source.duration)==MK_OK);
    int64_t anchor=0;mk_trajectory_state initial{};initial.struct_size=sizeof(initial);
    for(int64_t tick=1'000'000;tick<source.duration;tick+=1'000'000) {
        require(mk_trajectory_evaluate(source.trajectory,tick,&initial)==MK_OK);
        if(initial.position[0]>=3)break;
        if(initial.acceleration[0]<-.1 && initial.velocity[0]>.4 &&
                motionkit::speedTransitionDistance(initial.velocity[0],.4,{1,1,5})>3-initial.position[0]+1e-6) {
            anchor=tick;break;
        }
    }
    require(anchor>0);
    Stream revised;
    const auto status=mk_path_retime_stream(geometry,source.law,anchor,1,16,1,8192,&revised.value);
    std::fprintf(stderr,"Decelerating revision anchor=%.9f s=%.17g v=%.17g a=%.17g status=%d\n",
        anchor*1e-9,initial.position[0],initial.velocity[0],initial.acceleration[0],status);
    require(status==MK_OK);
    mk_trajectory_state prior=initial;
    bool final=false;
    for(int iteration=0;iteration<16 && !final;++iteration) {
        Window window;
        require(mk_path_timing_stream_step(revised.value,&progress,&window.preview,nullptr,&window.law,&window.trajectory)==MK_OK);
        require(progress.state==MK_TIMING_STREAM_READY);
        require(mk_trajectory_duration_ns(window.trajectory,&window.duration)==MK_OK);
        mk_trajectory_state first{};first.struct_size=sizeof(first);
        require(mk_trajectory_evaluate(window.trajectory,0,&first)==MK_OK);
        near(first.position[0],prior.position[0],1e-9);near(first.velocity[0],prior.velocity[0],1e-8);
        near(first.acceleration[0],prior.acceleration[0],1e-7);
        mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=1;limits.derivative_claimed[0]=7;
        limits.max_velocity[0]=2;limits.max_acceleration[0]=1;limits.max_jerk[0]=5;
        limits.max_continuity_jump[0]=1e-9;limits.max_continuity_jump[1]=1e-8;limits.max_continuity_jump[2]=1e-7;
        mk_validation_report report{};report.struct_size=sizeof(report);
        require(mk_validate(window.trajectory,&limits,&report)==MK_OK);
        for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK,MK_CHECK_CONTINUITY})
            require(report.checks[check].status==MK_CHECK_PASSED);
        require(mk_trajectory_evaluate(window.trajectory,window.duration,&prior)==MK_OK);
        final=progress.final_window!=0;
        require(mk_path_timing_stream_commit(revised.value,window.preview)==MK_OK);
    }
    require(final);near(prior.position[0],8,1e-9);near(prior.velocity[0],0,1e-9);near(prior.acceleration[0],0,1e-8);
    mk_path_destroy(geometry);
}

// Reduced native input capture from the router's rapid/line/G2/arc/line.
// The existing curve entry already obeys a 75% feed revision. Regenerating a
// saturated scalar-jerk transition across that G2 join violates axis jerk.
static void retained_curved_feed_prefix(double jerk_x,double jerk_y,bool compare_retained_clock,bool deep_release=false) {
    const double data[][11]={
        {0,-0.28999999999999998,0,1,0,0,0,0,0,1,0},
        {0.29999999999999999,0.01,0,1,0,0,0,0,0,2,0},
        {0.57935736076506616,0.28935736076506624,0,1,0,0,0,0,0,3,0},
        {0.58064262763843322,0.29064219699212318,2.0642153760198553e-05,0.99793578462398014,0.064219699212321277,-6.4219699212321277,99.793578462398017,-6.4219699212321277,99.793578462398017,4,100},
        {0.58304640843811351,0.29299951682066167,0.00046045604640516935,0.95395439535948301,0.29995168206616757,-29.995168206616757,95.395439535948299,-29.995168206616757,95.395439535948299,4,100},
        {0.58545018923779368,0.29518435264288551,0.0014488312100505354,0.85511687899494648,0.51843526428855335,-51.843526428855334,85.511687899494646,-51.843526428855334,85.511687899494646,4,100},
        {0.58785397003747397,0.29707106781186543,0.0029289321881345153,0.70710678118654846,0.70710678118654657,-70.710678118654656,70.71067811865484,-70.710678118654656,70.71067811865484,4,100},
        {0.59025775083715415,0.29855116878994936,0.0048156473571143504,0.51843526428856501,0.85511687899493938,-85.511687899493936,51.843526428856499,-85.511687899493936,51.843526428856499,4,100},
        {0.59266153163683444,0.29953954395359478,0.0070004831793382995,0.29995168206617007,0.95395439535948223,-95.395439535948228,29.995168206617006,-95.395439535948228,29.995168206617006,4,100},
        {0.59506531243651473,0.2999793578462398,0.0093578030078767232,0.064219699212327647,0.9979357846239798,-99.793578462397974,6.4219699212327646,-99.793578462397974,6.4219699212327646,5,0},
        {0.596350579309882,0.29999999999999999,0.01064263923493378,0,1,-0,0,-0,0,6,0},
        {0.75506530084001444,0.29999999999999999,0.16935736076506624,0,1,-0,0,-0,0,7,0}
    };
    std::vector<mk_path_sample> points;
    for(const auto& row:data) {
        mk_path_sample p{};p.struct_size=sizeof(p);p.joint_count=2;p.s=row[0];
        for(int joint=0;joint<2;++joint) {
            p.position[joint]=row[1+joint];p.first[joint]=row[3+joint];
            p.second[joint]=row[5+joint];p.second_before[joint]=row[7+joint];
        }
        p.piece_id=static_cast<uint32_t>(row[9]);p.angular_rate=row[10];points.push_back(p);
    }
    mk_path_handle path{};require(mk_path_create(points.data(),points.size(),&path)==MK_OK);
    const double v[]={40./60,40./60},a[]={3,3},j[]={jerk_x,jerk_y},
        tolerance[]={1e-6/std::sqrt(3.),1e-6/std::sqrt(3.)};
    TimingTestLimits limits(v,a,2,j,2);
    limits.max_continuity_jump[0]=1e-10;limits.max_continuity_jump[1]=1e-9;
    limits.max_continuity_jump[2]=6.493482876893869e-6; // router's documented 1 nm clock-step allocation
    if(deep_release) {
        limits.max_continuity_jump[2]=7.63581998126254e-6; // 3150 computed-mode simultaneous XY allocation
        limits.executor_time_resolution_ns=1;limits.jerk_clock_step_window_ns=4;
        for(unsigned joint=0;joint<2;++joint)
            limits.acceleration_step_allocation[joint]=limits.max_continuity_jump[2];
    }
    std::vector<double> caps(points.size()-1,20./60);caps.front()=40./60;
    Stream original;
    require(mk_path_timing_stream_create(path,limits,MK_PATH_TIMING_AFFINE_JERK,caps.data(),caps.size(),
        0,0,tolerance,2,1,1,nullptr,&original.value)==MK_OK);
    Window source;mk_path_timing_stream_progress progress{};
    require(mk_path_timing_stream_step(original.value,&progress,&source.preview,nullptr,&source.law,&source.trajectory)==MK_OK);
    Stream revised;const int64_t anchor=1'500'000'000;
    const auto status=mk_path_retime_stream(path,source.law,anchor,.75,256,1,8192,&revised.value);
    if(status!=MK_OK)std::fprintf(stderr,"Retained curved prefix status=%d\n",status);
    require(status==MK_OK);
    Window changed;
    require(mk_path_timing_stream_step(revised.value,&progress,&changed.preview,nullptr,&changed.law,&changed.trajectory)==MK_OK);
    require(progress.state==MK_TIMING_STREAM_READY);
    mk_validation_report report{};report.struct_size=sizeof(report);
    require(mk_validate(changed.trajectory,&limits,&report)==MK_OK);
    for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK,MK_CHECK_CONTINUITY})
        require(report.checks[check].status==MK_CHECK_PASSED);
    // Compare the retained scalar clock through the curvature transition,
    // independently of the lowerer's bounded polynomial-fit error.
    for(int sample=0;compare_retained_clock && sample<=30;++sample) {
        const double local=sample*.001,old_time=1.5+local;double old_s=0,new_s=0;
        require(mk_path_times_to_distances(source.law,&old_time,1,&old_s)==MK_OK);
        require(mk_path_times_to_distances(changed.law,&local,1,&new_s)==MK_OK);
        near(old_s,new_s,1e-10);
        // Retaining the same phases also retains their generating controls.
        // A merged bridge's broader admission ceiling is not their provenance;
        // later holds, including a cruise phase, must recover the old interval.
        const auto old_controls=generating_at(source.law,old_s),
            new_controls=generating_at(changed.law,new_s);
        near(old_controls.generating_velocity,new_controls.generating_velocity,1e-12);
        near(old_controls.generating_acceleration,new_controls.generating_acceleration,1e-12);
        near(old_controls.generating_jerk,new_controls.generating_jerk,1e-12);
    }
    Window stopped;
    require(mk_path_stop(path,source.law,anchor,256,8192,&stopped.law,&stopped.trajectory)==MK_OK);
    report={};report.struct_size=sizeof(report);
    require(mk_validate(stopped.trajectory,&limits,&report)==MK_OK);
    for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK,MK_CHECK_CONTINUITY})
        require(report.checks[check].status==MK_CHECK_PASSED);
    mk_path_source_info info{};info.struct_size=sizeof(info);
    require(mk_time_law_source_info(stopped.law,&info)==MK_OK);
    mk_time_stage first_raw{};first_raw.struct_size=sizeof(first_raw);
    require(mk_time_law_source_stage(stopped.law,0,&first_raw)==MK_OK);
    mk_path_source_info original_info{};original_info.struct_size=sizeof(original_info);
    require(mk_time_law_source_info(source.law,&original_info)==MK_OK);
    double planned_scalar_jerk=0;
    for(uint32_t index=0;index<original_info.block_count;++index) {
        mk_path_source_block block{};block.struct_size=sizeof(block);
        require(mk_time_law_source_block(source.law,index,&block)==MK_OK);
        if(first_raw.start_s>=block.begin_s && first_raw.start_s<block.end_s)
            planned_scalar_jerk=block.generating_jerk;
    }
    require(planned_scalar_jerk>0);
    near(first_raw.jerk,-planned_scalar_jerk,1e-10); // preserve the actual plan's scalar jerk
    double release_jerk=0;mk_time_stage last_raw{};
    for(uint32_t index=0;index<info.raw_stage_count;++index) {
        mk_time_stage stage{};stage.struct_size=sizeof(stage);
        require(mk_time_law_source_stage(stopped.law,index,&stage)==MK_OK);
        release_jerk=std::max(release_jerk,stage.jerk);last_raw=stage;
    }
    require(release_jerk>0 && release_jerk<=planned_scalar_jerk*(1+1e-12));
    // The original 2600 case specifically needs the gentler split release;
    // the 3150 state has a different scalar binding and admits a symmetric stop.
    if(compare_retained_clock)require(release_jerk<planned_scalar_jerk*.999);
    require(mk_trajectory_duration_ns(stopped.trajectory,&stopped.duration)==MK_OK);
    if(compare_retained_clock)require(stopped.duration>23'000'000 && stopped.duration<30'000'000);
    else require(stopped.duration>0);
    mk_trajectory_state old_state{},new_state{};old_state.struct_size=new_state.struct_size=sizeof(old_state);
    require(mk_trajectory_evaluate(source.trajectory,anchor,&old_state)==MK_OK);
    require(mk_trajectory_evaluate(stopped.trajectory,0,&new_state)==MK_OK);
    for(int joint=0;joint<2;++joint) {
        near(old_state.position[joint],new_state.position[joint],1e-10);
        near(old_state.velocity[joint],new_state.velocity[joint],1e-9);
        near(old_state.acceleration[joint],new_state.acceleration[joint],limits.max_continuity_jump[2]);
    }
    require(mk_trajectory_evaluate(stopped.trajectory,stopped.duration,&new_state)==MK_OK);
    const double raw_seconds=last_raw.duration_ns*1e-9;
    std::fprintf(stderr,"Split stop rest raw start=%lld duration=%lld s=%.17g v=%.17g a=%.17g j=%.17g end_v=%.17g end_a=%.17g executed_v=[%.17g,%.17g] executed_a=[%.17g,%.17g]\n",
        static_cast<long long>(last_raw.start_ns),static_cast<long long>(last_raw.duration_ns),
        last_raw.start_s,last_raw.speed,last_raw.acceleration,last_raw.jerk,
        last_raw.speed+raw_seconds*(last_raw.acceleration+raw_seconds*last_raw.jerk/2),
        last_raw.acceleration+raw_seconds*last_raw.jerk,
        new_state.velocity[0],new_state.velocity[1],new_state.acceleration[0],new_state.acceleration[1]);
    for(int joint=0;joint<2;++joint) {
        near(new_state.velocity[joint],0,1e-9);
        near(new_state.acceleration[joint],0,limits.max_continuity_jump[2]);
    }
    if(deep_release) {
        // Captured positive-a hold after a fresh 50% moving revision. Its
        // initial full-jerk braking is viable under the original scalar cap,
        // but curvature requires a release below the former arbitrary 1/8 floor.
        Stream half_feed;
        require(mk_path_retime_stream(path,source.law,1'646'000'000,.5,256,1,8192,&half_feed.value)==MK_OK);
        Window half;
        require(mk_path_timing_stream_step(half_feed.value,&progress,&half.preview,nullptr,&half.law,&half.trajectory)==MK_OK);
        constexpr int64_t hold_ns=17'000'000;
        double time=hold_ns*1e-9,distance=0;
        require(mk_path_times_to_distances(half.law,&time,1,&distance)==MK_OK);
        const auto generating=generating_at(half.law,distance);
        mk_path_source_info half_info{};half_info.struct_size=sizeof(half_info);
        require(mk_time_law_source_info(half.law,&half_info)==MK_OK);
        double scalar_v=0,scalar_a=0;
        for(uint32_t index=0;index<half_info.raw_stage_count;++index) {
            mk_time_stage stage{};stage.struct_size=sizeof(stage);
            require(mk_time_law_source_stage(half.law,index,&stage)==MK_OK);
            const auto clock=half_info.output_epoch_ns+hold_ns;
            if(clock<stage.start_ns || clock>=stage.start_ns+stage.duration_ns)continue;
            const double t=(clock-stage.start_ns)*1e-9;
            scalar_v=stage.speed+t*(stage.acceleration+t*stage.jerk/2);
            scalar_a=stage.acceleration+t*stage.jerk;
        }
        require(scalar_a>0);
        // The moving revision may still be above its new feed target. The
        // certified transition retains the admitted cap while reaching it.
        require(scalar_v+scalar_a*scalar_a/(2*generating.generating_jerk)<=generating.max_velocity+1e-9);
        Window held;
        require(mk_path_stop(path,half.law,hold_ns,256,8192,&held.law,&held.trajectory)==MK_OK);
        report={};report.struct_size=sizeof(report);
        require(mk_validate(held.trajectory,&limits,&report)==MK_OK);
        for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK,MK_CHECK_CONTINUITY})
            require(report.checks[check].status==MK_CHECK_PASSED);
        mk_path_source_info held_info{};held_info.struct_size=sizeof(held_info);
        require(mk_time_law_source_info(held.law,&held_info)==MK_OK);
        double down=0,up=0;
        for(uint32_t index=0;index<held_info.raw_stage_count;++index) {
            mk_time_stage stage{};stage.struct_size=sizeof(stage);
            require(mk_time_law_source_stage(held.law,index,&stage)==MK_OK);
            down=std::max(down,-stage.jerk);
            if(stage.duration_ns>1'000'000)up=std::max(up,stage.jerk);
        }
        near(down,generating.generating_jerk,1e-9);
        require(up>0 && up<down*.125);
    }
    mk_path_destroy(path);
}

static void moving_single_block_tail() {
    for(int shaping=0;shaping<3;++shaping) {
        Stream original;mk_path_handle geometry{};
        create(original,{0,1},{1},0,0,MK_PATH_TIMING_AFFINE_JERK,&geometry);
        const double delays[]={0,.02,.04},weights[]={1,2,1};
        if(shaping)require(mk_path_timing_stream_set_shaper(original.value,delays,weights,shaping+1,8192,8)==MK_OK);
        Window first;mk_path_timing_stream_progress progress{};
        require(mk_path_timing_stream_step(original.value,&progress,&first.preview,nullptr,&first.law,&first.trajectory)==MK_OK);
        Stream revised;
        require(mk_path_retime_stream(geometry,first.law,100'000'000,.75,16,1,8192,&revised.value)==MK_OK);
        Window last;
        const auto status=mk_path_timing_stream_step(revised.value,&progress,&last.preview,nullptr,&last.law,&last.trajectory);
        if(status!=MK_OK)std::fprintf(stderr,"Single-block moving tail shape=%d status=%d\n",shaping,status);
        require(status==MK_OK && progress.final_window);
        require(mk_trajectory_duration_ns(last.trajectory,&last.duration)==MK_OK);
        if(shaping) {
            Window held;
            const auto request=last.duration-static_cast<int64_t>(shaping)*10'000'000;
            require(mk_path_stop(geometry,last.law,request,16,8192,&held.law,&held.trajectory)==MK_OK);
            int64_t duration=0;require(mk_trajectory_duration_ns(held.trajectory,&duration)==MK_OK);
            mk_trajectory_state rest{};rest.struct_size=sizeof(rest);
            require(mk_trajectory_evaluate(held.trajectory,duration,&rest)==MK_OK);
            near(rest.position[0],1,1e-10);near(rest.velocity[0],0,1e-10);near(rest.acceleration[0],0,1e-8);
        }
        mk_path_destroy(geometry);
    }
}

static void moving_feed_revisions() {
    for(int shaping=0;shaping<3;++shaping) {
        Stream original;mk_path_handle geometry{};
        create(original,{0,30,31,100},{1,.4,1},0,0,MK_PATH_TIMING_AFFINE_JERK,&geometry);
        const double delays[]={0,.02,.04},weights[]={1,2,1};
        if(shaping)require(mk_path_timing_stream_set_shaper(original.value,delays,weights,shaping+1,8192,8)==MK_OK);
        Window first;mk_path_timing_stream_progress progress{};
        require(mk_path_timing_stream_step(original.value,&progress,&first.preview,nullptr,&first.law,&first.trajectory)==MK_OK);
        if(shaping==1) {
            Stream bounded;bounded.value.id=123;
            require(mk_path_retime_stream(geometry,first.law,100'000'000,1.5,4,1,8192,&bounded.value)==MK_ERROR_LIMIT);
            require(!bounded.value.id); // expanded kernel-support knots count against the explicit budget
        }
        for(int64_t anchor:{100'000'000LL,700'000'000LL,2'000'000'000LL})for(double ratio:{.5,1.5}) {
            Stream changed;
            auto status=mk_path_retime_stream(geometry,first.law,anchor,ratio,16,1,8192,&changed.value);
            if(status!=MK_OK)std::fprintf(stderr,"Moving feed prepare shape=%d anchor=%lld ratio=%.1f status=%d\n",
                shaping,static_cast<long long>(anchor),ratio,status);
            require(status==MK_OK);
            mk_trajectory_state previous{};previous.struct_size=sizeof(previous);
            require(mk_trajectory_evaluate(first.trajectory,anchor,&previous)==MK_OK);
            bool final=false;int windows=0;int64_t elapsed=0;
            for(int iteration=0;iteration<40;++iteration) {
                Window window;
                mk_timing_report timing_report{};timing_report.struct_size=sizeof(timing_report);
                status=mk_path_timing_stream_step(changed.value,&progress,&window.preview,&timing_report,&window.law,&window.trajectory);
                if(status!=MK_OK)std::fprintf(stderr,"Moving feed window shape=%d anchor=%lld ratio=%.1f index=%d status=%d value=%.17g limit=%.17g derivative=%u\n",
                    shaping,static_cast<long long>(anchor),ratio,iteration,status,timing_report.value,timing_report.limit,timing_report.derivative);
                require(status==MK_OK);
                if(progress.state==MK_TIMING_STREAM_DONE){require(final);break;}
                require(progress.state==MK_TIMING_STREAM_READY && !final);
                require(mk_trajectory_duration_ns(window.trajectory,&window.duration)==MK_OK);
                require(window.duration>0 && window.duration<=10'000'000'000LL);
                mk_trajectory_state begin{};begin.struct_size=sizeof(begin);
                require(mk_trajectory_evaluate(window.trajectory,0,&begin)==MK_OK);
                near(begin.position[0],previous.position[0],1e-8);
                near(begin.velocity[0],previous.velocity[0],1e-8);
                near(begin.acceleration[0],previous.acceleration[0],1e-7);
                double v=2,a=1,j=5;
                mk_limits limits=TimingTestLimits(&v,&a,1,&j,1);
                limits.max_continuity_jump[0]=1e-9;limits.max_continuity_jump[1]=1e-8;limits.max_continuity_jump[2]=1e-7;
                mk_validation_report report{};report.struct_size=sizeof(report);
                require(mk_validate(window.trajectory,&limits,&report)==MK_OK);
                for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK,MK_CHECK_CONTINUITY})
                    require(report.checks[check].status==MK_CHECK_PASSED);
                for(int sample=0;sample<=100;++sample) {
                    const auto tick=static_cast<int64_t>(window.duration*(sample/100.L));
                    mk_trajectory_state actual{};actual.struct_size=sizeof(actual);
                    require(mk_trajectory_evaluate(window.trajectory,tick,&actual)==MK_OK);
                    if(tick>0 && (tick<window.duration || !progress.final_window))require(actual.velocity[0]>0);
                }
                require(mk_trajectory_evaluate(window.trajectory,window.duration,&previous)==MK_OK);
                if(windows==0) {
                    mk_path_source_block generating{};generating.struct_size=sizeof(generating);
                    require(mk_time_law_source_block(window.law,0,&generating)==MK_OK);
                    require(generating.generating_velocity<=ratio+1e-9);
                    require(generating.generating_jerk>=5-1e-9);
                }
                if(windows==0 && anchor==2'000'000'000LL) {
                    mk_trajectory_state effect{};effect.struct_size=sizeof(effect);
                    require(mk_trajectory_evaluate(window.trajectory,50'000'000,&effect)==MK_OK);
                    require((ratio-1)*(effect.velocity[0]-begin.velocity[0])>1e-5);
                    // A later absolute override must scale the authored new
                    // feed, not the retained transient admission ceiling.
                    if(shaping==0 && ratio==.5) {
                        Stream restored;Window restored_first;
                        require(mk_path_retime_stream(geometry,window.law,2'000'000'000,2,16,1,8192,&restored.value)==MK_OK);
                        mk_path_timing_stream_progress restored_progress{};
                        require(mk_path_timing_stream_step(restored.value,&restored_progress,&restored_first.preview,
                            nullptr,&restored_first.law,&restored_first.trajectory)==MK_OK);
                        mk_trajectory_state cruise{};cruise.struct_size=sizeof(cruise);
                        require(mk_trajectory_evaluate(restored_first.trajectory,3'000'000'000,&cruise)==MK_OK);
                        near(cruise.velocity[0],1,1e-8);
                    }
                }
                elapsed+=window.duration;++windows;final=progress.final_window!=0;
                require(mk_path_timing_stream_commit(changed.value,window.preview)==MK_OK);
            }
            require(final && windows>1);
            near(previous.position[0],100,1e-8);near(previous.velocity[0],0,1e-8);near(previous.acceleration[0],0,1e-7);
            std::printf("Moving feed shape=%d anchor=%.3f ratio=%.1f seconds=%.9f windows=%d\n",
                shaping,anchor*1e-9,ratio,elapsed*1e-9,windows);
        }
        mk_path_destroy(geometry);
    }
}

static void resume_stopped_suffix() {
    for(int shaping=0;shaping<3;++shaping) {
        const double knots[]={0,3,3.05,8},caps[]={1.5,.4,1};
        mk_path_sample points[4]{};
        for(int i=0;i<4;++i) {
            auto& p=points[i];p.struct_size=sizeof(p);p.joint_count=3;p.s=knots[i];
            const double s=p.s;
            p.position[0]=1234+2*s;p.first[0]=2;
            p.position[1]=s*s/100;p.first[1]=s/50;p.second[1]=p.second_before[1]=.02;
            p.position[2]=.13*s+.003*s*s*s;p.first[2]=.13+.009*s*s;
            p.second[2]=p.second_before[2]=.018*s;
        }
        mk_path_handle path{};require(mk_path_create(points,4,&path)==MK_OK);
        const double v[]={4,4,4},a[]={2,2,2},j[]={10,10,10},tolerance[]={1e-8,1e-8,1e-8};
        Stream initial;
        require(mk_path_timing_stream_create(path,TimingTestLimits(v,a,3,j,3),MK_PATH_TIMING_AFFINE_JERK,
            caps,3,0,0,tolerance,3,1,1,nullptr,&initial.value)==MK_OK);
        const double delays[]={0,.02,.04},weights[]={1,2,1};
        if(shaping)require(mk_path_timing_stream_set_shaper(initial.value,delays,weights,shaping+1,8192,8)==MK_OK);
        Window first;mk_path_timing_stream_progress progress{};
        require(mk_path_timing_stream_step(initial.value,&progress,&first.preview,nullptr,&first.law,&first.trajectory)==MK_OK);
        if(shaping) {
            Stream curved_revision;curved_revision.value.id=123;
            require(mk_path_retime_stream(path,first.law,1'000'000'000,.75,4,1,8192,&curved_revision.value)==MK_ERROR_LIMIT);
            require(!curved_revision.value.id); // transport knots exceed this deliberately tight budget
            const auto status=mk_path_retime_stream(path,first.law,1'000'000'000,.75,256,1,8192,&curved_revision.value);
            if(status!=MK_OK)std::fprintf(stderr,"Nonlinear revision shape=%d status=%d\n",shaping,status);
            require(status==MK_OK);
            require(curved_revision.value.id!=0); // the entire nonlinear shaped future is certified
        }
        Window stop;
        require(mk_path_stop(path,first.law,1'000'000'000,4,8192,&stop.law,&stop.trajectory)==MK_OK);
        int64_t stopped_duration=0;require(mk_trajectory_duration_ns(stop.trajectory,&stopped_duration)==MK_OK);
        mk_trajectory_state rest{};rest.struct_size=sizeof(rest);
        require(mk_trajectory_evaluate(stop.trajectory,stopped_duration,&rest)==MK_OK);
        const double begin=(rest.position[0]-1234)/2;
        double previous_time=0;
        for(double ratio:{.5,1.,1.5}) {
            Stream resumed;
            require(mk_path_resume_stream(path,stop.law,ratio,4,1,8192,8,&resumed.value)==MK_OK);
            bool final=false;int windows=0;int64_t elapsed=0;
            for(int iteration=0;iteration<30;++iteration) {
                Window window;
                require(mk_path_timing_stream_step(resumed.value,&progress,&window.preview,nullptr,&window.law,&window.trajectory)==MK_OK);
                if(progress.state==MK_TIMING_STREAM_DONE){require(final);break;}
                require(progress.state==MK_TIMING_STREAM_READY && !final);
                if(windows==0)near(progress.start_s,begin,1e-10);
                require(mk_trajectory_duration_ns(window.trajectory,&window.duration)==MK_OK);
                require(window.duration>0 && window.duration<=10'000'000'000LL);
                mk_limits limits=TimingTestLimits(v,a,3,j,3);
                limits.max_continuity_jump[0]=1e-9;limits.max_continuity_jump[1]=1e-8;limits.max_continuity_jump[2]=1e-7;
                mk_validation_report report{};report.struct_size=sizeof(report);
                require(mk_validate(window.trajectory,&limits,&report)==MK_OK);
                for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK,MK_CHECK_CONTINUITY})
                    require(report.checks[check].status==MK_CHECK_PASSED);
                for(int sample=0;sample<=100;++sample) {
                    const int64_t tick=static_cast<int64_t>(window.duration*(sample/100.L));
                    const double time=tick*1e-9;double distance=0;
                    require(mk_path_times_to_distances(window.law,&time,1,&distance)==MK_OK);
                    mk_trajectory_state actual{};actual.struct_size=sizeof(actual);
                    require(mk_trajectory_evaluate(window.trajectory,tick,&actual)==MK_OK);
                    near(actual.position[0],1234+2*distance,1.01e-8);
                    near(actual.position[1],distance*distance/100,1.01e-8);
                    near(actual.position[2],.13*distance+.003*distance*distance*distance,1.01e-8);
                    const size_t span=distance<3?0:distance<3.05?1:2;
                    double speed=0; // axis 0 is exactly twice the scalar velocity.
                    speed=actual.velocity[0]/2;
                    require(speed<=caps[span]*ratio+1e-8);
                }
                if(windows==0) {
                    mk_path_handle retained{};require(mk_time_law_retain_geometry(window.law,&retained)==MK_OK);
                    Window again;
                    require(mk_path_stop(path,window.law,100'000'000,4,8192,&again.law,&again.trajectory)==MK_OK);
                    mk_path_destroy(retained);
                }
                elapsed+=window.duration;++windows;final=progress.final_window!=0;
                require(mk_path_timing_stream_commit(resumed.value,window.preview)==MK_OK);
                if(final)near(progress.end_s,8,1e-9);
            }
            require(final && windows>0);
            if(previous_time>0)require(elapsed*1e-9<previous_time);
            previous_time=elapsed*1e-9;
            std::printf("Resume suffix shape=%d ratio=%.1f seconds=%.9f windows=%d\n",shaping,ratio,previous_time,windows);
        }
        Stream refused;refused.value.id=123;
        require(mk_path_resume_stream(path,first.law,1,4,1,8192,8,&refused.value)==MK_ERROR_INVALID_ARGUMENT);
        require(!refused.value.id);
        require(mk_path_resume_stream(path,stop.law,1,1,1,8192,8,&refused.value)==MK_ERROR_LIMIT);
        require(!refused.value.id);
        require(mk_path_resume_stream(path,stop.law,0,4,1,8192,8,&refused.value)==MK_ERROR_INVALID_ARGUMENT);
        require(!refused.value.id);
        mk_path_destroy(path);
    }
}

static void convolution() {
    const auto original=collect({},{});
    const auto shaped=collect({0,.020000001,.040000002},{1,1.96,.9604});
    const auto end=shaped.back()->begin+shaped.back()->duration;
    require(end==original.back()->begin+original.back()->duration+40'000'002);
    for(int i=0;i<=10000;++i) {
        const auto time=static_cast<int64_t>(end*(i/10000.L));const auto actual=evaluate(shaped,time);
        double p=0,v=0,a=0;
        for(int k=0;k<3;++k) {
            const auto state=evaluate(original,time-k*20'000'001LL);const double weight=(k==0?1:k==1?1.96:.9604)/3.9204;
            p+=weight*state.position[0];v+=weight*state.velocity[0];a+=weight*state.acceleration[0];
        }
        near(actual.position[0],p,2e-10);near(actual.velocity[0],v,2e-10);near(actual.acceleration[0],a,2e-9);
    }
}
static void refusal() {
    const double delays[]={0,.04},weights[]={1,1};
    Stream unshaped;create(unshaped,{0,1});
    require(mk_path_timing_stream_set_shaper(unshaped.value,delays,weights,UINT32_MAX,8192,8)==MK_ERROR_INVALID_ARGUMENT);
    require(mk_path_timing_stream_set_shaper(unshaped.value,delays,weights,2,1,8)==MK_ERROR_INVALID_ARGUMENT);
    double too_long=10;
    require(mk_path_timing_stream_set_shaper(unshaped.value,&too_long,weights,1,8192,8)==MK_ERROR_INVALID_ARGUMENT);
    Stream moving;create(moving,{0,1},{},0,.1);
    require(mk_path_timing_stream_set_shaper(moving.value,delays,weights,2,8192,8)==MK_ERROR_INVALID_ARGUMENT);
    Stream toppra;create(toppra,{0,1},{},0,0,MK_PATH_TIMING_TOPPRA);
    require(mk_path_timing_stream_set_shaper(toppra.value,delays,weights,2,8192,8)==MK_ERROR_INVALID_ARGUMENT);
    // A C1 line/parabola junction has a curvature step and must retain its
    // authored rest. It cannot be erased by convolving the whole domain.
    mk_path_sample corner[3]{};
    for(int i=0;i<3;++i) {
        auto& point=corner[i];point.struct_size=sizeof(point);point.joint_count=1;
        point.s=point.position[0]=i;point.first[0]=1;
    }
    corner[1].second[0]=1;corner[2].position[0]=2.5;corner[2].first[0]=2;
    corner[2].second[0]=corner[2].second_before[0]=1;
    mk_path_handle barrier{};require(mk_path_create(corner,3,&barrier)==MK_OK);
    Stream stopped;double v=2,a=1,j=5,tolerance=1e-8;
    require(mk_path_timing_stream_create(barrier,TimingTestLimits(&v,&a,1,&j,1),MK_PATH_TIMING_AFFINE_JERK,
        nullptr,0,0,0,&tolerance,1,0,1,nullptr,&stopped.value)==MK_OK);
    mk_path_destroy(barrier);
    require(mk_path_timing_stream_set_shaper(stopped.value,delays,weights,2,8192,8)==MK_ERROR_INVALID_ARGUMENT);

}
static void exhausted_history() {
    Stream stream;create(stream,{0,100});
    const double delays[]={0,9},weights[]={1,1};
    require(mk_path_timing_stream_set_shaper(stream.value,delays,weights,2,8,8)==MK_ERROR_LIMIT);
    // A failed preflight cannot install a partial plan or consume raw timing.
    Window result;mk_path_timing_stream_progress progress{};
    require(mk_path_timing_stream_step(stream.value,&progress,&result.preview,nullptr,&result.law,&result.trajectory)==MK_OK);
    require(progress.state==MK_TIMING_STREAM_READY && progress.start_s==0);
}

static void cap_anticipation() {
    Stream stream;create(stream,{0,10,12,22},{2,.2,2});
    const double delays[]={0,.04},weights[]={1,1};
    require(mk_path_timing_stream_set_shaper(stream.value,delays,weights,2,8192,8)==MK_OK);
    require(mk_path_timing_stream_set_shaper(stream.value,delays,weights,2,8192,8)==MK_ERROR_INVALID_ARGUMENT);
    double fast_before=0,fast_after=0,position=0;int64_t total=0;unsigned windows=0;
    for(unsigned i=0;i<30;++i) {
        Window result;mk_path_timing_stream_progress progress{};mk_timing_report report{};
        const auto status=mk_path_timing_stream_step(stream.value,&progress,&result.preview,&report,&result.law,&result.trajectory);
        if(status!=MK_OK)std::fprintf(stderr,"anticipated step status %d value %.17g limit %.17g\n",status,report.value,report.limit);
        require(status==MK_OK);
        if(progress.state==MK_TIMING_STREAM_DONE)break;
        require(progress.state==MK_TIMING_STREAM_READY);
        require(mk_trajectory_duration_ns(result.trajectory,&result.duration)==MK_OK);
        for(int sample=0;sample<=1000;++sample) {
            mk_trajectory_state state{};state.struct_size=sizeof(state);
            require(mk_trajectory_evaluate(result.trajectory,static_cast<int64_t>(result.duration*(sample/1000.L)),&state)==MK_OK);
            if(state.position[0]>=10 && state.position[0]<=12)require(state.velocity[0]<=.2+1e-12);
            if(state.position[0]<9)fast_before=std::max(fast_before,state.velocity[0]);
            if(state.position[0]>13)fast_after=std::max(fast_after,state.velocity[0]);
            position=state.position[0];
        }
        require(mk_path_timing_stream_commit(stream.value,result.preview)==MK_OK);
        total+=result.duration;++windows;
    }
    require(windows>1 && windows<30);near(position,22,2e-10);
    require(fast_before>1.99 && fast_after>1.99);
    Stream raw;create(raw,{0,10,12,22},{2,.2,2});int64_t baseline=0;
    for(unsigned i=0;i<30;++i) {
        Window result;mk_path_timing_stream_progress progress{};
        require(mk_path_timing_stream_step(raw.value,&progress,&result.preview,nullptr,&result.law,&result.trajectory)==MK_OK);
        if(progress.state==MK_TIMING_STREAM_DONE)break;
        require(progress.state==MK_TIMING_STREAM_READY);
        require(mk_trajectory_duration_ns(result.trajectory,&result.duration)==MK_OK);
        baseline+=result.duration;require(mk_path_timing_stream_commit(raw.value,result.preview)==MK_OK);
    }
    require(total>=baseline+40'000'000 && total<baseline+100'000'000);
    std::printf("Anticipated feed fixture: raw %.9f / shaped %.9f s, added %.9f s, %u windows, before/after %.12g / %.12g m/s\n",
        baseline*1e-9,total*1e-9,(total-baseline)*1e-9,windows,fast_before,fast_after);
}

static void cap_grid_oracle() {
    const std::vector<double> knots{-2,-1.7,-.1,0,.00001,3,8};
    const std::vector<motionkit::SCurveLimits> boxes{{2,3,4},{.7,8,2},{2,1,5},{.3,2,9},{2,3,4},{1.1,1.2,1.3}};
    for(double spread:{0.,.013,.5,10.}) {
        std::vector<double> begin,end;
        for(size_t i=0;i<boxes.size();++i) {begin.push_back(std::max(knots.front(),knots[i]-spread));end.push_back(std::min(knots.back(),knots[i+1]+spread));}
        const auto grid=motionkit::shapingEnvelopeGrid(knots,boxes,begin,end);
        for(size_t i=0;i<grid.bounds.size();++i)for(int k=1;k<10;++k) {
            const auto position=grid.knots[i]+(grid.knots[i+1]-grid.knots[i])*k/10;
            motionkit::SCurveLimits expected{1e30L,1e30L,1e30L};
            for(size_t j=0;j<boxes.size();++j)if(begin[j]<position && end[j]>position) {
                expected.velocity=std::min(expected.velocity,boxes[j].velocity);
                expected.acceleration=std::min(expected.acceleration,boxes[j].acceleration);
                expected.jerk=std::min(expected.jerk,boxes[j].jerk);
            }
            require(grid.bounds[i].velocity==expected.velocity);
            require(grid.bounds[i].acceleration==expected.acceleration);
            require(grid.bounds[i].jerk==expected.jerk);
        }
    }
}

static void nonlinear_shaping_admission(bool controlled=false) {
    // A localized C2 turn: the raw profile must be refined against actual
    // transported joint bounds, then pass the unchanged execution certificate.
    mk_path_sample points[4]{};
    const double coordinate[]={0,1,1.000001,2.000001};
    for(int i=0;i<4;++i) {
        auto& point=points[i];point.struct_size=sizeof(point);point.joint_count=2;point.s=coordinate[i];
        point.position[0]=i<2?coordinate[i]:1.0000005;
        point.position[1]=i<2?0:i==2?-.0000005:-1.0000005;
        point.first[i<2?0:1]=i<2?1:-1;
    }
    mk_path_handle path{};require(mk_path_create(points,4,&path)==MK_OK);
    const double v[]={2,2},a[]={1,1},j[]={5,5},tolerances[]={1e-8,1e-8};
    mk_path_clock_reserve reserve{};reserve.struct_size=sizeof(reserve);
    reserve.first=.2;reserve.second=.5;reserve.margin=.001;
    reserve.physical=TimingTestLimits(v,a,2,j,2);
    Stream stream;require(mk_path_timing_stream_create(path,TimingTestLimits(v,a,2,j,2),MK_PATH_TIMING_AFFINE_JERK,
        nullptr,0,0,0,tolerances,2,0,1,controlled?&reserve:nullptr,&stream.value)==MK_OK);mk_path_destroy(path);
    const double delays[]={0,.02,.04},weights[]={1,2,1};
    require(mk_path_timing_stream_set_shaper(stream.value,delays,weights,3,8192,0)==MK_ERROR_INVALID_ARGUMENT);
    if(!controlled)require(mk_path_timing_stream_set_shaper(stream.value,delays,weights,3,8192,1)==MK_ERROR_LIMIT);
    require(mk_path_timing_stream_set_shaper(stream.value,delays,weights,3,8192,8)==MK_OK);
    unsigned windows=0;double final_x=0,final_y=0;
    for(int iteration=0;iteration<30;++iteration) {
        Window result;mk_path_timing_stream_progress progress{};
        const auto status=mk_path_timing_stream_step(stream.value,&progress,&result.preview,nullptr,&result.law,&result.trajectory);
        if(status!=MK_OK)std::fprintf(stderr,"Nonlinear shaping status %d\n",status);
        require(status==MK_OK);
        if(progress.state==MK_TIMING_STREAM_DONE)break;
        require(progress.state==MK_TIMING_STREAM_READY);++windows;
        if(controlled) {
            uint32_t count=0;require(mk_trajectory_segment_count(result.trajectory,&count)==MK_OK);
            for(uint32_t index=0;index<count;++index) {
                mk_segment segment{};segment.struct_size=sizeof(segment);
                require(mk_trajectory_get_segment(result.trajectory,index,&segment)==MK_OK);
                motionkit::SegmentDerivativeBounds bounds;
                require(motionkit::bound_segment_derivatives(segment,bounds));
                for(unsigned joint=0;joint<2;++joint) {
                    const auto& b=bounds[joint];
                    require(b[1]+reserve.first*b[0]<=a[joint]*(1-reserve.margin));
                    require(b[2]+3*reserve.first*b[1]+reserve.second*b[0]<=j[joint]*(1-reserve.margin));
                }
            }
        }
        mk_limits limits=TimingTestLimits(v,a,2,j,2);limits.max_continuity_jump[0]=1e-10;
        limits.max_continuity_jump[1]=1e-9;limits.max_continuity_jump[2]=1e-8;
        mk_validation_report report{};report.struct_size=sizeof(report);
        require(mk_validate(result.trajectory,&limits,&report)==MK_OK);
        for(int check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK,MK_CHECK_CONTINUITY})require(report.checks[check].status==MK_CHECK_PASSED);
        require(mk_trajectory_duration_ns(result.trajectory,&result.duration)==MK_OK);
        for(int sample=0;sample<=1000;++sample) {
            const double time=result.duration*1e-9*sample/1000;double distance=0;
            require(mk_path_times_to_distances(result.law,&time,1,&distance)==MK_OK);
            const double u=std::clamp((distance-1)/1e-6,0.,1.);
            const double x=distance<1?distance:distance>1.000001?1.0000005:1+1e-6*(u-u*u*u+.5*u*u*u*u);
            const double y=distance<1?0:distance>1.000001?-0.0000005-(distance-1.000001):-1e-6*(u*u*u-.5*u*u*u*u);
            mk_trajectory_state state{};state.struct_size=sizeof(state);
            require(mk_trajectory_evaluate(result.trajectory,static_cast<int64_t>(result.duration*(sample/1000.L)),&state)==MK_OK);
            near(state.position[0],x,1.01e-8);near(state.position[1],y,1.01e-8);
            final_x=state.position[0];final_y=state.position[1];
        }
        require(mk_path_timing_stream_commit(stream.value,result.preview)==MK_OK);
    }
    require(windows>0 && windows<30);near(final_x,1.0000005,1e-10);near(final_y,-1.0000005,1e-10);
}

static void clock_moment_certificate() {
    const motionkit::SCurveLimits first{1,3,100},second{.5L,.1L,.2L};
    motionkit::SCurveClockCursor cursor;
    auto phases=cursor.append(motionkit::speedTransitionDistance(1,.5L,first),1,.5L,first,false);
    const auto next=cursor.append(motionkit::speedTransitionDistance(.5L,.001L,second),.5L,.001L,second,false);
    phases.insert(phases.end(),next.begin(),next.end());
    std::vector<mk_time_stage> stages;
    for(const auto& phase:phases) {
        mk_time_stage stage{};stage.struct_size=sizeof(stage);stage.start_ns=phase.start_ns;
        stage.duration_ns=phase.duration_ns;stage.start_s=phase.state.position;
        stage.speed=phase.state.velocity;stage.acceleration=phase.state.acceleration;stage.jerk=phase.jerk;
        stages.push_back(stage);
    }
    const auto& last=phases.back();
    const auto end=last.state.advance(last.duration_ns*1e-9L,last.jerk);
    auto path=line({0,static_cast<double>(end.position)});
    Window result;
    require(mk_time_law_create(stages.data(),stages.size(),&result.law)==MK_OK);
    require(mk_path_lower(path,result.law,1e-9,&result.trajectory)==MK_OK);mk_path_destroy(path);
    // These are the original constant physical drive limits, independently of
    // the different generating boxes used by the two adjacent source blocks.
    const double v=1,a=3,j=100;mk_limits limits=TimingTestLimits(&v,&a,1,&j,1);
    limits.max_continuity_jump[0]=1e-10;limits.max_continuity_jump[1]=1e-9;limits.max_continuity_jump[2]=1e-12;
    mk_validation_report report{};report.struct_size=sizeof(report);
    require(mk_validate(result.trajectory,&limits,&report)==MK_OK);
    for(int check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK,MK_CHECK_CONTINUITY})require(report.checks[check].status==MK_CHECK_PASSED);
}

static void translated_tiny_arc() {
    constexpr double radius=1e-5,offset=1e6;
    const double angle=std::acos(-1.)/2;
    std::vector<mk_path_sample> points(17);
    for(size_t i=0;i<points.size();++i) {
        const double theta=angle*i/(points.size()-1);auto& point=points[i];
        point.struct_size=sizeof(point);point.joint_count=2;point.piece_id=1;point.angular_rate=1/radius;
        point.s=radius*theta;point.position[0]=offset+radius*std::sin(theta);point.position[1]=-offset+radius*(1-std::cos(theta));
        point.first[0]=std::cos(theta);point.first[1]=std::sin(theta);
        point.second[0]=point.second_before[0]=-std::sin(theta)/radius;
        point.second[1]=point.second_before[1]=std::cos(theta)/radius;
    }
    mk_path_handle path{};require(mk_path_create(points.data(),points.size(),&path)==MK_OK);
    const double v[]={1,1},a[]={1,1},j[]={10,10},tolerances[]={1e-9,1e-9};
    Stream stream;require(mk_path_timing_stream_create(path,TimingTestLimits(v,a,2,j,2),MK_PATH_TIMING_AFFINE_JERK,
        nullptr,0,0,0,tolerances,2,0,1,nullptr,&stream.value)==MK_OK);mk_path_destroy(path);
    const double delays[]={0,.02,.04},weights[]={1,2,1};
    require(mk_path_timing_stream_set_shaper(stream.value,delays,weights,3,8192,8)==MK_OK);
    Window result;mk_path_timing_stream_progress progress{};
    require(mk_path_timing_stream_step(stream.value,&progress,&result.preview,nullptr,&result.law,&result.trajectory)==MK_OK);
    require(progress.state==MK_TIMING_STREAM_READY && progress.final_window);
    mk_limits limits=TimingTestLimits(v,a,2,j,2);
    limits.max_continuity_jump[0]=1e-9;limits.max_continuity_jump[1]=1e-9;limits.max_continuity_jump[2]=1e-8;
    mk_validation_report report{};report.struct_size=sizeof(report);
    require(mk_validate(result.trajectory,&limits,&report)==MK_OK);
    for(int check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK,MK_CHECK_CONTINUITY})require(report.checks[check].status==MK_CHECK_PASSED);
    uint32_t segments=0;require(mk_trajectory_segment_count(result.trajectory,&segments)==MK_OK);
    for(uint32_t i=0;i<segments;++i) {
        mk_segment segment{};segment.struct_size=sizeof(segment);
        require(mk_trajectory_get_segment(result.trajectory,i,&segment)==MK_OK);require(segment.degree<=5);
    }
    require(mk_trajectory_duration_ns(result.trajectory,&result.duration)==MK_OK);
    for(int i=0;i<=1000;++i) {
        const auto tick=static_cast<int64_t>(result.duration*(i/1000.L));const double time=tick*1e-9;double distance=0;
        require(mk_path_times_to_distances(result.law,&time,1,&distance)==MK_OK);
        mk_trajectory_state state{};state.struct_size=sizeof(state);require(mk_trajectory_evaluate(result.trajectory,tick,&state)==MK_OK);
        near(state.position[0],offset+radius*std::sin(distance/radius),1.1e-9);
        near(state.position[1],-offset+radius*(1-std::cos(distance/radius)),1.1e-9);
    }
}

int main() {interior_jerk_witnesses();clock_join_uncertainty();stops_during_constant_deceleration();retained_curved_feed_prefix(121.48947163890561,18.609925295895824,true);retained_curved_feed_prefix(168.39044982730388,18.38624993295633,false);retained_curved_feed_prefix(134.7123598618431,14.708999946365063,false,true);moving_decelerating_entry();clock_endpoint_velocity_extremum();moving_curved_revisions();moving_single_block_tail();moving_feed_revisions();resume_stopped_suffix();stops_from_retained_publications();convolution();refusal();exhausted_history();cap_anticipation();cap_grid_oracle();nonlinear_shaping_admission();nonlinear_shaping_admission(true);clock_moment_certificate();translated_tiny_arc();std::printf("Streamed scalar path shaping tests passed (%u assertions)\n",checks);}
