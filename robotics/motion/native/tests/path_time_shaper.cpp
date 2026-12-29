#include "../src/path_time_shaper.hpp"
#include "../src/scurve_profile.hpp"
#include <cstdio>
#include <functional>

using namespace motionkit;
static unsigned checks=0;
static void require_at(bool value,int line) {
    ++checks;
    if(!value) {
        std::fprintf(stderr,"Scalar path shaping check %u at line %d failed\n",checks,line);
        throw std::runtime_error("Scalar path shaping invariant failed");
    }
}
#define require(value) require_at((value),__LINE__)

static void near(long double a,long double b,long double tolerance) {
    if(std::abs(a-b)>tolerance)std::fprintf(stderr,"Path shaper %.21Lg != %.21Lg (%.3Lg)\n",a,b,tolerance);
    require(std::abs(a-b)<=tolerance);
}
static void refused(const std::function<void()>& action) {
    bool rejected=false;
    try {action();}catch(const std::exception&){rejected=true;}
    require(rejected);
}
static std::vector<mk_time_stage> source(long double distance=.3L) {
    auto profile=makeRestSCurveOnClock(distance,{1,3,20});
    std::vector<mk_time_stage> result;
    for(const auto& phase:profile.segments) {
        mk_time_stage s{};s.struct_size=sizeof(s);s.start_ns=phase.start_ns;
        s.duration_ns=phase.duration_ns;s.start_s=phase.state.position;
        s.speed=phase.state.velocity;s.acceleration=phase.state.acceleration;s.jerk=phase.jerk;
        result.push_back(s);
    }
    return result;
}
// Independent sum-of-powers oracle, rather than the implementation's Horner jet.
static long double evaluate(const std::vector<mk_time_stage>& stages,int64_t time,int order) {
    const auto end=stages.back().start_ns+stages.back().duration_ns;
    if(time<0)return order==0?stages.front().start_s:0;
    if(time>=end && order>0)return 0;
    const mk_time_stage* selected=&stages.front();
    for(const auto& stage:stages)if(stage.start_ns<=time)selected=&stage;
    const auto& s=*selected;
    const long double t=(std::min(time,end)-s.start_ns)*1e-9L;
    const long double values[]{s.start_s,s.speed,s.acceleration/2.L,s.jerk/6.L,s.snap/24.L,s.crackle/120.L};
    long double value=0;
    for(int k=order;k<6;++k) {
        long double factor=1;for(int j=0;j<order;++j)factor*=k-j;
        value+=values[k]*factor*std::pow(t,k-order);
    }
    return value;
}
static void convolution_and_context(const std::vector<PathTimeImpulse>& impulses,bool quintic=false) {
    auto original=source();
    if(quintic) {
        // Independent minimum-jerk rest-to-rest law: s=.3*(10t^3-15t^4+6t^5).
        // Nonzero snap/crackle exercise transforms beyond cubic S-curve input.
        mk_time_stage stage{};stage.struct_size=sizeof(stage);stage.duration_ns=1'000'000'000;
        stage.jerk=18;stage.snap=-108;stage.crackle=216;
        original={stage};
    }
    const auto original_end=original.back().start_ns+original.back().duration_ns;
    const PathTimeShaper shaper(impulses,0);
    const auto end=original_end+shaper.tailNs();
    const auto full=shaper.filter(original,0,end,true,8192);
    int64_t cursor=0;
    for(const auto& stage:full) {
        require(stage.start_ns==cursor && stage.duration_ns>=1);cursor+=stage.duration_ns;
    }
    require(cursor==end);
    long double sum=0;for(auto impulse:impulses)sum+=impulse.amplitude;
    for(int i=0;i<=1000;++i) {
        const auto time=static_cast<int64_t>(end*(i/1000.L));
        for(int order=0;order<6;++order) {
            long double expected=0;
            for(auto impulse:impulses)expected+=impulse.amplitude/sum*evaluate(original,time-impulse.delay_ns,order);
            near(evaluate(full,time,order),expected,order==0?2e-15L:2e-11L);
        }
    }
    // Slice the source context at genuine phase boundaries and publish many
    // moving windows. The result must equal one convolution, with one final
    // tail, even though no intermediate window ends at rest.
    for(int64_t begin=0;begin<end;) {
        const auto finish=std::min<int64_t>(end,begin+73'000'003);
        const auto earliest=std::max<int64_t>(0,begin-shaper.tailNs());
        std::vector<mk_time_stage> context;
        for(const auto& stage:original)if(stage.start_ns+stage.duration_ns>earliest &&
                stage.start_ns<std::min(finish,original_end))context.push_back(stage);
        const bool final=context.back().start_ns+context.back().duration_ns==original_end;
        const auto window=shaper.filter(context,begin,finish,final,8192);
        for(int i=0;i<10;++i) {
            const auto local=static_cast<int64_t>((finish-begin)*(i/10.L));
            for(int order=0;order<4;++order)
                near(evaluate(window,local,order),evaluate(full,begin+local,order),2e-11L);
        }
        begin=finish;
    }
    mk_time_law_handle source_law{},law{};
    require(mk_time_law_create(original.data(),original.size(),&source_law)==MK_OK);
    std::vector<double> delays,weights;
    for(auto impulse:impulses) {
        delays.push_back(impulse.delay_ns*1e-9);weights.push_back(impulse.amplitude);
    }
    require(mk_shape_time_law(source_law,delays.data(),weights.data(),impulses.size(),8192,&law)==MK_OK);
    mk_time_law_destroy(source_law);
    // Re-enter the existing lowerer on q=(s,s^2), with its continuous
    // geometry proof and final axis derivative/continuity certificates.
    mk_path_sample points[2]{};
    for(int i=0;i<2;++i) {
        auto& p=points[i];p.struct_size=sizeof(p);p.joint_count=2;p.s=.3*i;
        p.position[0]=p.s;p.first[0]=1;
        p.position[1]=p.s*p.s;p.first[1]=2*p.s;p.second[1]=p.second_before[1]=2;
    }
    mk_path_handle path{};mk_trajectory_handle trajectory{};
    require(mk_path_create(points,2,&path)==MK_OK);
    require(mk_path_lower(path,law,1e-9,&trajectory)==MK_OK);
    mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=2;
    for(int j=0;j<2;++j) {
        limits.derivative_claimed[j]=7;limits.max_velocity[j]=1;
        limits.max_acceleration[j]=j==0?3:4;limits.max_jerk[j]=j==0?20:40;
    }
    limits.max_continuity_jump[0]=1e-10;limits.max_continuity_jump[1]=1e-9;limits.max_continuity_jump[2]=1e-8;
    mk_validation_report report{};report.struct_size=sizeof(report);
    require(mk_validate(trajectory,&limits,&report)==MK_OK);
    for(int check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK,MK_CHECK_CONTINUITY})
        require(report.checks[check].status==MK_CHECK_PASSED);
    for(int i=0;i<=1000;++i) {
        mk_trajectory_state state{};state.struct_size=sizeof(state);
        require(mk_trajectory_evaluate(trajectory,static_cast<int64_t>(end*(i/1000.L)),&state)==MK_OK);
        near(state.position[1],state.position[0]*state.position[0],1.01e-9L);
    }
    mk_trajectory_destroy(trajectory);mk_path_destroy(path);mk_time_law_destroy(law);
}
static void splice_generated_stop() {
    const auto original=source(3);
    const int64_t anchor=1'500'000'000;
    PathTimeShaper shaper({{0,.25L},{20'000'000,.5L},{40'000'000,.25L}},0);
    const auto original_end=original.back().start_ns+original.back().duration_ns;
    const auto before=shaper.filter(original,0,original_end+shaper.tailNs(),true,8192);
    // Use Ruckig's scalar phases directly. A geometry-lowered trajectory is
    // allowed to have degree five even for this line; it is not a raw phase API.
    mk_state_to_state_request request{};request.struct_size=sizeof(request);request.joint_count=1;
    request.control_mode=MK_CONTROL_VELOCITY;request.synchronization=MK_SYNCHRONIZATION_TIME;
    request.current_position[0]=evaluate(original,anchor,0);
    request.current_velocity[0]=evaluate(original,anchor,1);
    request.current_acceleration[0]=evaluate(original,anchor,2);
    request.max_velocity[0]=1;request.max_acceleration[0]=3;request.max_jerk[0]=20;
    mk_trajectory_handle raw{};int32_t generated=0;
    require(mk_generate_state_to_state(&request,&raw,&generated)==MK_OK);
    uint32_t count=0;require(mk_trajectory_segment_count(raw,&count)==MK_OK);
    std::vector<mk_time_stage> replacement;
    for(uint32_t i=0;i<count;++i) {
        mk_segment segment{};segment.struct_size=sizeof(segment);
        require(mk_trajectory_get_segment(raw,i,&segment)==MK_OK);require(segment.degree<=3);
        mk_time_stage stage{};stage.struct_size=sizeof(stage);
        stage.start_ns=anchor+segment.t0_ns;stage.duration_ns=segment.duration_ns;
        const auto& q=segment.coefficients[0].value;
        stage.start_s=q[0];stage.speed=q[1];stage.acceleration=2*q[2];stage.jerk=6*q[3];
        replacement.push_back(stage);
    }
    const auto result=shaper.splice(original,replacement,anchor,8192,8192,true);
    require(result.output_epoch_ns==anchor && result.source.front().start_ns==anchor-shaper.tailNs());
    const auto end=result.output.back().start_ns+result.output.back().duration_ns;
    require(anchor+end<original_end+shaper.tailNs());
    for(int order=0;order<=2;++order)
        near(evaluate(result.output,0,order),evaluate(before,anchor,order),1e-12L);
    for(int sample=0;sample<=1000;++sample) {
        const auto time=static_cast<int64_t>(end*(sample/1000.L));
        require(evaluate(result.output,time,1)>=-1e-12L);
        require(evaluate(result.output,time,1)<=1+1e-12L);
        require(std::abs(evaluate(result.output,time,2))<=3+1e-8L);
        require(std::abs(evaluate(result.output,time,3))<=20+1e-10L);
    }
    near(evaluate(result.output,end,1),0,1e-12L);near(evaluate(result.output,end,2),0,1e-12L);
    require(evaluate(result.output,end,0)<3);
    // Re-enter ordinary geometry lowering and continuous V/A/J certification.
    // The scalar geometry is exactly the original line restricted to the stop.
    mk_path_sample restricted[2]{};
    for(int i=0;i<2;++i) {
        auto& p=restricted[i];p.struct_size=sizeof(p);p.joint_count=1;
        p.s=p.position[0]=i?evaluate(result.output,end,0):result.output.front().start_s;p.first[0]=1;
    }
    mk_path_handle subpath{};mk_time_law_handle filtered{};mk_trajectory_handle executed{};
    require(mk_path_create(restricted,2,&subpath)==MK_OK);
    require(mk_time_law_create(result.output.data(),result.output.size(),&filtered)==MK_OK);
    require(mk_path_lower(subpath,filtered,1e-10,&executed)==MK_OK);
    mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=1;
    limits.derivative_claimed[0]=7;limits.max_velocity[0]=1;limits.max_acceleration[0]=3;limits.max_jerk[0]=20;
    limits.max_continuity_jump[0]=1e-10;limits.max_continuity_jump[1]=1e-10;
    // Two independently rounded endpoints: 2 * J * 1 ns = 4e-8 m/s².
    // This C2 allowance leaves all pointwise physical limits unchanged.
    limits.max_continuity_jump[2]=2*20*1e-9;
    mk_validation_report report{};report.struct_size=sizeof(report);
    require(mk_validate(executed,&limits,&report)==MK_OK);
    for(int check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK,MK_CHECK_CONTINUITY})
        require(report.checks[check].status==MK_CHECK_PASSED);
    mk_trajectory_destroy(executed);mk_time_law_destroy(filtered);mk_path_destroy(subpath);

    refused([&]{shaper.splice(original,replacement,anchor,1,8192,true);});
    refused([&]{shaper.splice(original,replacement,anchor,8192,1,true);});
    auto wrong=replacement;wrong.front().speed+=.01;
    refused([&]{shaper.splice(original,wrong,anchor,8192,8192,true);});
    refused([&]{shaper.splice(replacement,replacement,anchor,8192,8192,true);});
    mk_trajectory_destroy(raw);
}

static void clocked_stop_endpoint() {
    PathTimeShaper shaper({{0,.5L},{40'000'000,.5L}},0);
    mk_time_stage last{};last.struct_size=sizeof(last);
    last.start_ns=1'000'000'000;last.duration_ns=1'000'000'000;
    last.start_s=.1;last.speed=.5-4e-10;last.acceleration=-1+4e-10;last.jerk=1;
    const std::vector<mk_time_stage> source{last};
    refused([&]{shaper.filter(source,1'040'000'000,2'040'000'001,true,32);});
    const auto output=shaper.filter(source,1'040'000'000,2'040'000'001,true,32,true);
    require(!output.empty());
    const auto& rest=output.back();
    require(rest.duration_ns==1 && rest.speed==0 && rest.acceleration==0 && rest.jerk==0);
    // The target witness changes only admission/extrapolation. It cannot edit
    // the supplied motion or accept a residual beyond half a clock tick.
    require(source[0].acceleration==last.acceleration && source[0].speed==last.speed);
    last.speed=.5-1e-6;last.acceleration=-1+1e-6;
    refused([&]{shaper.filter({last},1'040'000'000,2'040'000'001,true,32,true);});
    refused([&]{shaper.filter(source,1'040'000'000,2'000'000'000,false,32,true);});
}

int main() {
    clocked_stop_endpoint();
    splice_generated_stop();
    convolution_and_context({{0,1}});
    convolution_and_context({{3'000'000,1}});
    convolution_and_context({{0,1},{20'000'001,0.98L}});
    convolution_and_context({{0,1},{20'000'001,1.96L},{40'000'002,.9604L}});
    convolution_and_context({{0,1}},true);
    convolution_and_context({{0,1},{20'000'001,1.96L},{40'000'002,.9604L}},true);
    const auto original=source();const PathTimeShaper shaper({{0,1},{20'000'000,1}},0);
    refused([&]{PathTimeShaper({},0);});
    refused([&]{PathTimeShaper({{-1,1}},0);});
    refused([&]{PathTimeShaper({{1,1},{0,1}},0);});
    refused([&]{PathTimeShaper({{0,-1}},0);});
    refused([&]{shaper.filter(original,0,100'000'000,false,1);});
    auto missing=original;missing.erase(missing.begin());
    refused([&]{shaper.filter(missing,0,100'000'000,false,8192);});
    missing=original;missing.pop_back();
    const auto missing_end=missing.back().start_ns+missing.back().duration_ns;
    refused([&]{shaper.filter(missing,0,missing_end+1,false,8192);});
    refused([&]{shaper.filter(missing,0,missing_end,true,8192);});
    auto moving=original;moving.front().speed=1;
    refused([&]{shaper.filter(moving,0,100'000'000,false,8192);});
    mk_time_stage stationary{};stationary.struct_size=sizeof(stationary);
    stationary.duration_ns=1'000'000'000;stationary.start_s=1e12;
    const PathTimeShaper translated({{0,.3L},{1,.7L}},1e12);
    const auto constant=translated.filter({stationary},0,1'000'000'001,true,128);
    for(const auto& stage:constant) {
        require(stage.start_s==1e12);
        require(stage.speed==0 && stage.acceleration==0 && stage.jerk==0 && stage.snap==0 && stage.crackle==0);
    }
    mk_time_law_handle owner{},invalid{123};
    require(mk_time_law_create(original.data(),original.size(),&owner)==MK_OK);
    double negative=-1e-18,unit=1,zero=0;
    require(mk_shape_time_law(owner,&negative,&unit,1,128,&invalid)==MK_ERROR_INVALID_ARGUMENT);
    require(invalid.id==0);
    require(mk_shape_time_law(owner,&zero,&unit,1,0,&invalid)==MK_ERROR_INVALID_ARGUMENT);
    require(invalid.id==0);
    mk_time_law_destroy(owner);
    require(mk_shape_time_law(owner,&zero,&unit,1,128,&invalid)==MK_ERROR_INVALID_HANDLE);
    require(invalid.id==0);
    std::printf("Scalar path time shaping tests passed (%u assertions)\n",checks);
}
