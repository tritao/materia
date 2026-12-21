#include <vector>
#include "motionkit.h"
#include "path_timing_test_limits.hpp"
#include "../src/scurve_profile.hpp"
#include "../src/composition_remainder.hpp"
#include "../src/hermite_composition_error.hpp"
#include <boost/multiprecision/cpp_bin_float.hpp>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <stdexcept>

static unsigned checks=0;
static void require_at(bool ok,int line) {++checks;if(!ok){std::fprintf(stderr,"Polynomial time-law check %u at line %d failed\n",checks,line);throw std::runtime_error("Polynomial time-law invariant failed");}}
#define require(ok) require_at((ok),__LINE__)
static void near(double a,double b,double tolerance=1e-10) {if(std::abs(a-b)>tolerance)std::fprintf(stderr,"Polynomial near %.17g vs %.17g tolerance %.17g\n",a,b,tolerance);require(std::abs(a-b)<=tolerance);}
static mk_time_stage stage() {
    mk_time_stage result{};result.struct_size=sizeof(result);result.duration_ns=1'000'000'000;
    return result;
}
static void independent_distance_coefficients() {
    auto first=stage();first.start_s=10000;first.jerk=60;first.snap=-360;first.crackle=720;
    auto second=first;second.start_ns=1'000'000'000;second.start_s=10001;
    auto stopped=stage();stopped.start_ns=2'000'000'000;stopped.start_s=10002;
    const mk_time_stage stages[]={first,second,stopped};
    mk_time_law_handle law{};require(mk_time_law_create(stages,3,&law)==MK_OK);
    mk_trajectory_handle copied{};
    require(mk_time_law_copy_trajectory(law,&copied)==MK_OK);
    uint32_t count=0;require(mk_trajectory_segment_count(copied,&count)==MK_OK);require(count==3);
    std::vector<double> times,expected;
    for(int i=0;i<=300;++i)times.push_back(i/100.0);
    expected.resize(times.size());
    require(mk_path_times_to_distances(law,times.data(),times.size(),expected.data())==MK_OK);
    // Mutating an independently owned snapshot cannot change the law.
    mk_segment tail{};tail.struct_size=sizeof(tail);tail.joint_count=1;tail.degree=0;
    tail.t0_ns=3'000'000'000;tail.duration_ns=1'000'000'000;tail.coefficients[0].value[0]=10002;
    require(mk_trajectory_append_segment(copied,&tail)==MK_OK);
    double original_end=0,three=3;
    require(mk_path_times_to_distances(law,&three,1,&original_end)==MK_OK);near(original_end,10002);
    mk_time_law_destroy(law);
    for(size_t i=0;i<times.size();++i) {
        mk_trajectory_state value{};value.struct_size=sizeof(value);
        require(mk_trajectory_evaluate(copied,static_cast<int64_t>(i)*10'000'000,&value)==MK_OK);
        near(value.position[0],expected[i],4e-12);
        const double u=times[i]>=2?0:times[i]-std::floor(times[i]);
        near(value.velocity[0],30*u*u*(1-u)*(1-u),2e-13);
        near(value.acceleration[0],60*u-180*u*u+120*u*u*u,2e-12);
    }
    mk_trajectory_destroy(copied);
    copied.id=123;
    require(mk_time_law_copy_trajectory(law,&copied)==MK_ERROR_INVALID_HANDLE);require(copied.id==0);
    require(mk_time_law_copy_trajectory(law,nullptr)==MK_ERROR_INVALID_ARGUMENT);
}
static void inverse_cubic(double distance) {
    auto cubic=stage();cubic.jerk=6*distance;
    mk_time_law_handle law{};
    require(mk_time_law_create(&cubic,1,&law)==MK_OK);
    for(double t:{0.0,0.01,0.125,0.5,0.9,1.0}) {
        const double position=distance*t*t*t;
        double inverse=-1;
        require(mk_path_distance_to_time(law,position,&inverse)==MK_OK);
        near(inverse,t,2e-12);
        double actual=-1;
        require(mk_path_times_to_distances(law,&t,1,&actual)==MK_OK);
        near(actual,position,1e-14*distance);
    }
    mk_time_law_destroy(law);
}
// A translated kilometre-scale straight at high speed must bypass the path
// Hermite fit and retain the exact degree-five composition in one segment.
static void long_affine_straight() {
    auto timing=stage();timing.crackle=120*10000;
    mk_time_law_handle law{};
    require(mk_time_law_create(&timing,1,&law)==MK_OK);
    constexpr int spans=1000;mk_path_sample samples[spans+1]{};
    for(auto& sample:samples) {
        sample.struct_size=sizeof(sample);sample.joint_count=1;sample.first[0]=1.25;
    }
    for(int index=0;index<=spans;++index) {
        samples[index].s=10000.0*index/spans;
        samples[index].position[0]=1e6+1.25*samples[index].s;
    }
    mk_path_handle path{};mk_trajectory_handle trajectory{};
    require(mk_path_create(samples,spans+1,&path)==MK_OK);
    require(mk_path_lower(path,law,1e-9,&trajectory)==MK_OK);
    uint32_t count=0;require(mk_trajectory_segment_count(trajectory,&count)==MK_OK);require(count==1);
    for(int i=0;i<=100;++i) {
        mk_trajectory_state value{};value.struct_size=sizeof(value);
        require(mk_trajectory_evaluate(trajectory,i*10'000'000LL,&value)==MK_OK);
        near(value.position[0],1e6+12500*std::pow(i/100.0,5),3e-10);
        near(value.velocity[0],62500*std::pow(i/100.0,4),2e-10);
    }
    mk_trajectory_destroy(trajectory);mk_path_destroy(path);mk_time_law_destroy(law);
}
static void tiny_translated_arc() {
    constexpr double radius=1e-6,angle=0.1,length=radius*angle;
    auto timing=stage();timing.duration_ns=1'000'000;
    timing.crackle=120*length/std::pow(0.001,5);
    mk_time_law_handle law{};require(mk_time_law_create(&timing,1,&law)==MK_OK);
    mk_path_sample samples[2]{};
    for(int i=0;i<2;++i) {
        auto& sample=samples[i];const double theta=i*angle;
        sample.struct_size=sizeof(sample);sample.joint_count=2;sample.s=i*length;
        sample.position[0]=1+radius*std::cos(theta);sample.position[1]=-1+radius*std::sin(theta);
        sample.first[0]=-std::sin(theta);sample.first[1]=std::cos(theta);
        sample.second[0]=sample.second_before[0]=-std::cos(theta)/radius;
        sample.second[1]=sample.second_before[1]=-std::sin(theta)/radius;
    }
    mk_path_handle path{};mk_trajectory_handle trajectory{};
    require(mk_path_create(samples,2,&path)==MK_OK);
    require(mk_path_lower(path,law,1e-13,&trajectory)==MK_OK);
    uint32_t count=0;require(mk_trajectory_segment_count(trajectory,&count)==MK_OK);
    require(count>0 && count<1000);
    for(int i=0;i<=100;++i) {
        mk_trajectory_state value{};value.struct_size=sizeof(value);
        require(mk_trajectory_evaluate(trajectory,i*10'000LL,&value)==MK_OK);
        const double theta=angle*std::pow(i/100.0,5);
        near(value.position[0],1+radius*std::cos(theta),1.01e-13);
        near(value.position[1],-1+radius*std::sin(theta),1.01e-13);
    }
    std::printf("Tiny translated arc: %u quintic segments\n",count);
    mk_trajectory_destroy(trajectory);mk_path_destroy(path);mk_time_law_destroy(law);
}
static void small_nonzero_curvature() {
    constexpr double scale=1e-14;
    auto timing=stage();timing.crackle=120;
    mk_time_law_handle law{};require(mk_time_law_create(&timing,1,&law)==MK_OK);
    mk_path_sample samples[2]{};
    for(auto& sample:samples) {
        sample.struct_size=sizeof(sample);sample.joint_count=1;
        sample.second[0]=sample.second_before[0]=2*scale;
    }
    samples[1].s=1;samples[1].position[0]=scale;samples[1].first[0]=2*scale;
    mk_path_handle path{};mk_trajectory_handle trajectory{};
    require(mk_path_create(samples,2,&path)==MK_OK);
    require(mk_path_lower(path,law,1e-20,&trajectory)==MK_OK);
    for(int i=0;i<=100;++i) {
        mk_trajectory_state value{};value.struct_size=sizeof(value);
        require(mk_trajectory_evaluate(trajectory,i*10'000'000LL,&value)==MK_OK);
        near(value.position[0],scale*std::pow(i/100.0,10),1.001e-20);
    }
    mk_trajectory_destroy(trajectory);mk_path_destroy(path);mk_time_law_destroy(law);
}
static void clock_profile_pipeline(double distance) {
    const auto clock=motionkit::makeRestSCurveOnClock(distance,{2,3,20});
    std::vector<mk_time_stage> stages;
    for(const auto& phase:clock.segments) {
        mk_time_stage value{};value.struct_size=sizeof(value);
        value.start_ns=phase.start_ns;value.duration_ns=phase.duration_ns;
        value.start_s=static_cast<double>(phase.state.position);
        value.speed=static_cast<double>(phase.state.velocity);
        value.acceleration=static_cast<double>(phase.state.acceleration);
        value.jerk=static_cast<double>(phase.jerk);stages.push_back(value);
    }
    mk_time_law_handle law{};
    require(mk_time_law_create(stages.data(),stages.size(),&law)==MK_OK);
    mk_path_sample samples[2]{};
    for(auto& sample:samples) {sample.struct_size=sizeof(sample);sample.joint_count=1;sample.first[0]=1;}
    samples[1].s=samples[1].position[0]=distance;
    mk_path_handle path{};mk_trajectory_handle trajectory{};
    require(mk_path_create(samples,2,&path)==MK_OK);
    require(mk_path_lower(path,law,1e-12,&trajectory)==MK_OK);
    mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=1;
    limits.derivative_claimed[0]=7;limits.max_velocity[0]=2;limits.max_acceleration[0]=3;limits.max_jerk[0]=20;
    mk_validation_report report{};report.struct_size=sizeof(report);
    require(mk_validate(trajectory,&limits,&report)==MK_OK);
    for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK})
        require(report.checks[check].status==MK_CHECK_PASSED);
    mk_trajectory_state end{};end.struct_size=sizeof(end);
    require(mk_trajectory_evaluate(trajectory,clock.duration_ns,&end)==MK_OK);
    near(end.position[0],distance,1e-11*std::max(distance,1e-9));
    near(end.velocity[0],0,1e-12);near(end.acceleration[0],0,1e-12);
    mk_trajectory_destroy(trajectory);mk_path_destroy(path);mk_time_law_destroy(law);
}
static void translated_nearly_stationary_curve() {
    // A large offset and femtometre-scale travel must not manufacture large
    // acceleration when an endpoint Hermite fit subtracts absolute positions.
    const double ds=0.00016840841074822199;
    const double q[]={2.0667756892077342,-4.3580672009470653e-15,0,
        -9.9243894427377359e-15,1.9381065330157451e-14,-8.6513223652731485e-15};
    mk_path_sample samples[2]{};
    for(unsigned i=0;i<2;++i) {
        auto& p=samples[i];p.struct_size=sizeof(p);p.joint_count=1;p.s=i*ds;
        p.position[0]=q[0];
        for(unsigned k=1;k<6;++k) {
            if(i)p.position[0]+=q[k];
            if(i || k==1)p.first[0]+=k*q[k]/ds;
            if(k>=2 && (i || k==2))p.second[0]+=k*(k-1)*q[k]/(ds*ds);
        }
        p.second_before[0]=p.second[0];
    }
    mk_time_stage law_stages[3]{};
    const int64_t durations[]={637020,159255,2388825};
    int64_t start=0;
    for(unsigned i=0;i<3;++i) {
        auto& row=law_stages[i];row.struct_size=sizeof(row);
        row.start_ns=start;row.duration_ns=durations[i];
        row.speed=ds/(3185100e-9);row.start_s=row.speed*(start*1e-9);
        start+=durations[i];
    }
    mk_path_handle path{};mk_time_law_handle law{};mk_trajectory_handle trajectory{};
    require(mk_path_create(samples,2,&path)==MK_OK);
    require(mk_time_law_create(law_stages,3,&law)==MK_OK);
    require(mk_path_lower(path,law,1e-12,&trajectory)==MK_OK);
    for(unsigned i=0;i<=100;++i) {
        mk_trajectory_state state{};state.struct_size=sizeof(state);
        require(mk_trajectory_evaluate(trajectory,637020+159255LL*i/100,&state)==MK_OK);
        require(std::abs(state.acceleration[0])<1e-8);
    }
    mk_trajectory_destroy(trajectory);mk_time_law_destroy(law);mk_path_destroy(path);
}
static void nanosecond_ramp_at_nonzero_distance() {
    const double origin=0.0078216981938171899,jolt=8094.0375433114723;
    const int64_t duration=7'870'000;
    const double seconds=duration*1e-9,ds=jolt*seconds*seconds*seconds/6;
    const double q[]={1.7352139750360891,0.10338301880684861,0.00032260113782975254,
        0.00061085786418672437,-0.00028329766766151425,2.1402582397003463e-05};
    mk_path_sample samples[2]{};
    for(int i=0;i<2;++i) {
        auto& p=samples[i];p.struct_size=sizeof(p);p.joint_count=1;p.s=origin+i*ds;
        p.position[0]=q[0];
        for(int k=1;k<6;++k) {
            if(i)p.position[0]+=q[k];
            if(i || k==1)p.first[0]+=k*q[k]/ds;
            if(k>=2 && (i || k==2))p.second[0]+=k*(k-1)*q[k]/(ds*ds);
        }
        p.second_before[0]=p.second[0];
    }
    mk_time_stage timing[2]={stage(),stage()};
    timing[0].duration_ns=1;timing[0].start_s=origin;timing[0].jerk=jolt;
    timing[1].start_ns=1;timing[1].duration_ns=duration-1;timing[1].start_s=origin;
    timing[1].speed=jolt*1e-18/2;timing[1].acceleration=jolt*1e-9;timing[1].jerk=jolt;
    require(origin+jolt*1e-27/6==origin);
    mk_path_handle path{};mk_time_law_handle law{};mk_trajectory_handle trajectory{};
    require(mk_path_create(samples,2,&path)==MK_OK);
    require(mk_time_law_create(timing,2,&law)==MK_OK);
    require(mk_path_lower(path,law,1e-6,&trajectory)==MK_OK);
    mk_trajectory_state state{};state.struct_size=sizeof(state);
    require(mk_trajectory_evaluate(trajectory,0,&state)==MK_OK);
    near(state.jerk[0],q[1]/ds*jolt,1e-6);
    mk_trajectory_destroy(trajectory);mk_time_law_destroy(law);mk_path_destroy(path);
}
static void geometry_cut_stays_in_its_stage() {
    // The interior sample is within floating-point epsilon of the final path
    // distance. A global event inverse maps it to the later rest tail; using
    // that time as this stage's geometry knot used to overlap the next stage.
    mk_path_sample samples[3]{};
    const double positions[]={0,1-1e-15,1};
    for(unsigned i=0;i<3;++i) {
        auto &p=samples[i];p.struct_size=sizeof(p);p.joint_count=1;p.s=positions[i];
        p.position[0]=p.s*p.s;p.first[0]=2*p.s;
        p.second[0]=p.second_before[0]=2;
    }
    mk_time_stage stages[2]{};
    for(auto &s:stages)s.struct_size=sizeof(s);
    stages[0].duration_ns=1'000'000'000;stages[0].speed=2;stages[0].acceleration=-2;
    stages[1].start_ns=1'000'000'000;stages[1].duration_ns=1;stages[1].start_s=1;
    mk_path_handle path{};mk_time_law_handle law{};mk_trajectory_handle trajectory{};
    require(mk_path_create(samples,3,&path)==MK_OK);
    require(mk_time_law_create(stages,2,&law)==MK_OK);
    require(mk_path_lower(path,law,1e-10,&trajectory)==MK_OK);
    int64_t duration=0;require(mk_trajectory_duration_ns(trajectory,&duration)==MK_OK);
    require(duration==1'000'000'001);
    for(int i=0;i<=100;++i) {
        mk_trajectory_state state{};state.struct_size=sizeof(state);
        require(mk_trajectory_evaluate(trajectory,10'000'000LL*i,&state)==MK_OK);
        const double t=i/100.0,s=2*t-t*t;
        near(state.position[0],s*s,1.01e-10);
    }
    mk_trajectory_destroy(trajectory);mk_path_destroy(path);mk_time_law_destroy(law);
}
static void subtick_scurve_boundary() {
    const long double from=0.04L,to=0.039999999999992451L;
    const motionkit::SCurveLimits caps{from,3,15823.54269882685L};
    const long double distances[]={from*(1+0.9725e-9L),
        motionkit::speedTransitionDistance(from,to,caps),0.01L};
    const long double speeds[]={from,from,to,0};
    motionkit::SCurveClockCursor cursor;
    std::vector<mk_time_stage> stages;
    for(size_t i=0;i<3;++i)for(const auto& phase:cursor.append(distances[i],speeds[i],speeds[i+1],caps,i==2)) {
        mk_time_stage value{};value.struct_size=sizeof(value);
        value.start_ns=phase.start_ns;value.duration_ns=phase.duration_ns;
        value.start_s=static_cast<double>(phase.state.position);
        value.speed=static_cast<double>(phase.state.velocity);
        value.acceleration=static_cast<double>(phase.state.acceleration);
        value.jerk=static_cast<double>(phase.jerk);stages.push_back(value);
    }
    mk_time_law_handle law{};mk_path_handle path{};mk_trajectory_handle trajectory{};
    require(mk_time_law_create(stages.data(),stages.size(),&law)==MK_OK);
    mk_path_sample samples[2]{};
    for(auto& sample:samples){sample.struct_size=sizeof(sample);sample.joint_count=1;sample.first[0]=1;}
    samples[1].s=samples[1].position[0]=static_cast<double>(distances[0]+distances[1]+distances[2]);
    require(mk_path_create(samples,2,&path)==MK_OK);
    require(mk_path_lower(path,law,1e-12,&trajectory)==MK_OK);
    mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=1;
    limits.derivative_claimed[0]=7;limits.max_velocity[0]=0.04;
    limits.max_acceleration[0]=3;limits.max_jerk[0]=static_cast<double>(caps.jerk);
    mk_validation_report report{};report.struct_size=sizeof(report);
    require(mk_validate(trajectory,&limits,&report)==MK_OK);
    for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK})
        require(report.checks[check].status==MK_CHECK_PASSED);
    mk_trajectory_destroy(trajectory);mk_path_destroy(path);mk_time_law_destroy(law);
}
static void lookahead_clock_pipeline() {
    std::vector<motionkit::SCurveBlock> blocks;
    for(int i=0;i<30;++i) blocks.push_back({0.01L,{i==17 ? 0.05L : 2.0L,3,20}});
    const auto speeds=motionkit::jerkLimitedJunctionSpeeds(blocks,0,0);
    motionkit::SCurveClockCursor cursor;
    std::vector<mk_time_stage> stages;
    std::vector<int64_t> boundaries{0};
    for(size_t i=0;i<blocks.size();++i) {
        const auto phases=cursor.append(blocks[i].distance,speeds[i],speeds[i+1],blocks[i].limits,i+1==blocks.size());
        for(const auto& phase:phases) {
            mk_time_stage value{};value.struct_size=sizeof(value);
            value.start_ns=phase.start_ns;value.duration_ns=phase.duration_ns;
            value.start_s=static_cast<double>(phase.state.position);
            value.speed=static_cast<double>(phase.state.velocity);
            value.acceleration=static_cast<double>(phase.state.acceleration);
            value.jerk=static_cast<double>(phase.jerk);stages.push_back(value);
        }
        boundaries.push_back(cursor.endNs());
    }
    mk_time_law_handle law{};
    require(mk_time_law_create(stages.data(),stages.size(),&law)==MK_OK);
    mk_path_sample samples[2]{};
    for(auto& sample:samples) {sample.struct_size=sizeof(sample);sample.joint_count=1;sample.first[0]=1;}
    samples[1].s=samples[1].position[0]=0.3;
    mk_path_handle path{};mk_trajectory_handle trajectory{};
    require(mk_path_create(samples,2,&path)==MK_OK);
    require(mk_path_lower(path,law,1e-12,&trajectory)==MK_OK);
    for(size_t i=0;i<blocks.size();++i) {
        mk_trajectory_handle section{};
        require(mk_trajectory_slice(trajectory,boundaries[i],boundaries[i+1],&section)==MK_OK);
        mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=1;
        limits.derivative_claimed[0]=7;limits.max_velocity[0]=blocks[i].limits.velocity;
        limits.max_acceleration[0]=3;limits.max_jerk[0]=20;
        mk_validation_report report{};report.struct_size=sizeof(report);
        require(mk_validate(section,&limits,&report)==MK_OK);
        for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK})
            require(report.checks[check].status==MK_CHECK_PASSED);
        mk_trajectory_destroy(section);
    }
    mk_validation_report report{};report.struct_size=sizeof(report);
    mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=1;limits.derivative_claimed[0]=7;
    limits.max_velocity[0]=2;limits.max_acceleration[0]=3;limits.max_jerk[0]=20;
    require(mk_validate(trajectory,&limits,&report)==MK_OK);
    if(report.checks[MK_CHECK_JERK].status!=MK_CHECK_PASSED) {
        const auto& check=report.checks[MK_CHECK_JERK];
        std::fprintf(stderr,"Look-ahead jerk: status %u value %.17g limit %.17g tolerance %.17g at %.17g derivative %u\n",
            check.status,check.value,check.limit,check.tolerance,check.time_seconds,check.derivative_order);
    }
    require(report.checks[MK_CHECK_JERK].status==MK_CHECK_PASSED);
    const long double rounding=cursor.endNs()*1e-9L-cursor.referenceDuration();
    require(rounding>=-1e-15L && rounding<=1.001e-9L);
    mk_trajectory_destroy(trajectory);mk_path_destroy(path);mk_time_law_destroy(law);
}
static void affine_stream_pipeline(double distance,double from=0,double to=0) {
    mk_path_sample samples[2]{};
    for(auto& sample:samples) {sample.struct_size=sizeof(sample);sample.joint_count=2;
        sample.first[0]=1;sample.first[1]=2;}
    samples[1].s=distance;samples[1].position[0]=distance;samples[1].position[1]=2*distance;
    mk_path_handle path{};require(mk_path_create(samples,2,&path)==MK_OK);
    const double velocity[]={1,0.333},acceleration[]={2,1},jerk[]={30,20};
    mk_path_timing_stream_handle stream{};
    require(mk_path_timing_stream_create(path,TimingTestLimits(velocity,acceleration,2,jerk,2,nullptr,nullptr,0),MK_PATH_TIMING_AFFINE_JERK,
        nullptr,0,from,to,std::vector<double>(2,1e-12).data(),2,1,1,nullptr,&stream)==MK_OK);
    mk_path_destroy(path);
    mk_path_timing_stream_progress progress{};mk_path_timing_preview_handle preview{};
    mk_time_law_handle law{};mk_trajectory_handle trajectory{};mk_timing_report timing{};
    require(mk_path_timing_stream_step(stream,&progress,&preview,&timing,&law,&trajectory)==MK_OK);
    require(progress.state==MK_TIMING_STREAM_READY && progress.span_count==1);
    mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=2;
    for(int joint=0;joint<2;++joint) {limits.derivative_claimed[joint]=7;limits.max_velocity[joint]=velocity[joint];
        limits.max_acceleration[joint]=acceleration[joint];limits.max_jerk[joint]=jerk[joint];}
    mk_validation_report report{};report.struct_size=sizeof(report);
    require(mk_validate(trajectory,&limits,&report)==MK_OK);
    for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK})
        require(report.checks[check].status==MK_CHECK_PASSED);
    double seconds=0;require(mk_path_distance_to_time(law,distance,&seconds)==MK_OK);
    mk_trajectory_state end{};end.struct_size=sizeof(end);
    require(mk_trajectory_evaluate(trajectory,std::llround(seconds*1e9),&end)==MK_OK);
    near(end.position[0],distance,1e-10*std::max(1.0,distance));near(end.velocity[0],to,1e-9);
    require(mk_path_timing_stream_commit(stream,preview)==MK_OK);
    mk_path_timing_preview_destroy(preview);mk_time_law_destroy(law);mk_trajectory_destroy(trajectory);
    require(mk_path_timing_stream_step(stream,&progress,&preview,&timing,&law,&trajectory)==MK_OK);
    require(progress.state==MK_TIMING_STREAM_DONE);
    mk_path_timing_stream_destroy(stream);
}
static void affine_stream_feed_lookahead() {
    mk_path_sample samples[31]{};double caps[30];
    for(int index=0;index<=30;++index) {
        auto& sample=samples[index];sample.struct_size=sizeof(sample);sample.joint_count=1;
        sample.s=sample.position[0]=index*0.01;sample.first[0]=1;
        if(index<30)caps[index]=index==17 ? 0.05 : 2;
    }
    mk_path_handle path{};require(mk_path_create(samples,31,&path)==MK_OK);
    const double velocity=2,acceleration=3,jerk=20;
    mk_path_timing_stream_handle stream{};
    require(mk_path_timing_stream_create(path,TimingTestLimits(&velocity,&acceleration,1,&jerk,1,nullptr,nullptr,0),MK_PATH_TIMING_AFFINE_JERK,
        caps,30,0,0,std::vector<double>(1,1e-12).data(),1,1,1,nullptr,&stream)==MK_OK);
    mk_path_destroy(path);
    mk_path_timing_stream_progress progress{};mk_path_timing_preview_handle preview{};
    mk_time_law_handle law{};mk_trajectory_handle trajectory{};mk_timing_report timing{};
    require(mk_path_timing_stream_step(stream,&progress,&preview,&timing,&law,&trajectory)==MK_OK);
    require(progress.span_count==30);
    double t0=0;
    for(int span=0;span<30;++span) {
        double t1=0;require(mk_path_distance_to_time(law,samples[span+1].s,&t1)==MK_OK);
        mk_trajectory_handle section{};
        require(mk_trajectory_slice(trajectory,std::llround(t0*1e9),std::llround(t1*1e9),&section)==MK_OK);
        mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=1;
        limits.derivative_claimed[0]=7;limits.max_velocity[0]=caps[span];limits.max_acceleration[0]=3;limits.max_jerk[0]=20;
        mk_validation_report report{};report.struct_size=sizeof(report);
        require(mk_validate(section,&limits,&report)==MK_OK);
        for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK})
            require(report.checks[check].status==MK_CHECK_PASSED);
        mk_trajectory_destroy(section);t0=t1;
    }
    auto speed=[&](double distance) {
        double time=0;require(mk_path_distance_to_time(law,distance,&time)==MK_OK);
        mk_trajectory_state value{};value.struct_size=sizeof(value);
        require(mk_trajectory_evaluate(trajectory,std::llround(time*1e9),&value)==MK_OK);
        return value.velocity[0];
    };
    require(speed(0.14)<speed(0.10));require(speed(0.17)<=0.05+1e-8);
    mk_path_timing_preview_destroy(preview);mk_time_law_destroy(law);mk_trajectory_destroy(trajectory);
    mk_path_timing_stream_destroy(stream);
}
static double affine_arc_pipeline(int spans) {
    const double radius=0.02,angle=std::acos(-1.0)/2;
    std::vector<mk_path_sample> samples(spans+1);std::vector<double> caps(spans);
    for(int index=0;index<=spans;++index) {
        auto& sample=samples[index];const double theta=angle*index/spans;
        sample.struct_size=sizeof(sample);sample.joint_count=2;sample.piece_id=1;sample.angular_rate=1/radius;sample.s=radius*theta;
        sample.position[0]=radius*std::cos(theta);sample.position[1]=radius*std::sin(theta);
        sample.first[0]=-std::sin(theta);sample.first[1]=std::cos(theta);
        sample.second[0]=sample.second_before[0]=-std::cos(theta)/radius;
        sample.second[1]=sample.second_before[1]=-std::sin(theta)/radius;
        if(index<spans)caps[index]=0.1;
    }
    mk_path_handle path{};require(mk_path_create(samples.data(),spans+1,&path)==MK_OK);
    const double velocity[]={0.5,0.5},acceleration[]={2,2},jerk[]={20,20};
    mk_path_timing_stream_handle stream{};
    require(mk_path_timing_stream_create(path,TimingTestLimits(velocity,acceleration,2,jerk,2,nullptr,nullptr,0),MK_PATH_TIMING_AFFINE_JERK,
        caps.data(),spans,0,0,std::vector<double>(2,1e-9).data(),2,1,1,nullptr,&stream)==MK_OK);
    mk_time_law_handle referenceLaw{};mk_trajectory_handle referenceTrajectory{};
    require(mk_time_path_reference(path,velocity,acceleration,2,caps.data(),spans,0,0,1e-9,0,nullptr,
        &referenceLaw,&referenceTrajectory)==MK_OK);
    int64_t referenceNs=0;require(mk_trajectory_duration_ns(referenceTrajectory,&referenceNs)==MK_OK);
    mk_time_law_destroy(referenceLaw);mk_trajectory_destroy(referenceTrajectory);mk_path_destroy(path);
    mk_path_timing_stream_progress progress{};mk_path_timing_preview_handle preview{};
    mk_time_law_handle law{};mk_trajectory_handle trajectory{};mk_timing_report timing{};
    require(mk_path_timing_stream_step(stream,&progress,&preview,&timing,&law,&trajectory)==MK_OK);
    mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=2;
    for(int joint=0;joint<2;++joint) {limits.derivative_claimed[joint]=7;limits.max_velocity[joint]=0.5;
        limits.max_acceleration[joint]=2;limits.max_jerk[joint]=20;}
    mk_validation_report report{};report.struct_size=sizeof(report);
    require(mk_validate(trajectory,&limits,&report)==MK_OK);
    for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK})
        require(report.checks[check].status==MK_CHECK_PASSED);
    for(int index=0;index<=100;++index) {
        const double theta=angle*index/100;
        double time=0;require(mk_path_distance_to_time(law,radius*theta,&time)==MK_OK);
        mk_trajectory_state value{};value.struct_size=sizeof(value);
        require(mk_trajectory_evaluate(trajectory,std::llround(time*1e9),&value)==MK_OK);
        near(value.position[0],radius*std::cos(theta),2e-9);
        near(value.position[1],radius*std::sin(theta),2e-9);
    }
    int64_t jerkNs=0;require(mk_trajectory_duration_ns(trajectory,&jerkNs)==MK_OK);
    std::printf("Quarter-circle timing (%d spans): affine jerk %.9f s, TOPP-RA %.9f s, added %.9f s\n",
        spans,jerkNs*1e-9,referenceNs*1e-9,(jerkNs-referenceNs)*1e-9);
    mk_path_timing_preview_destroy(preview);mk_time_law_destroy(law);mk_trajectory_destroy(trajectory);
    mk_path_timing_stream_destroy(stream);return jerkNs*1e-9;
}
static void affine_bounded_windows() {
    mk_path_sample samples[4]{};const double positions[]={0,19,19.1,40},caps[]={2,0.1,2};
    for(int index=0;index<4;++index) {
        auto& sample=samples[index];sample.struct_size=sizeof(sample);sample.joint_count=1;
        sample.s=sample.position[0]=positions[index];sample.first[0]=1;
    }
    mk_path_handle path{};require(mk_path_create(samples,4,&path)==MK_OK);
    const double velocity=2,acceleration=3,jerk=20;
    mk_path_timing_stream_handle stream{};
    require(mk_path_timing_stream_create(path,TimingTestLimits(&velocity,&acceleration,1,&jerk,1,nullptr,nullptr,0),MK_PATH_TIMING_AFFINE_JERK,
        caps,3,0,0,std::vector<double>(1,1e-12).data(),1,1,1,nullptr,&stream)==MK_OK);mk_path_destroy(path);
    mk_trajectory_handle joined{};require(mk_trajectory_create(1,&joined)==MK_OK);
    uint32_t windows=0;bool final=false;double distance=0;uint32_t firstStage=0;
    for(int step=0;step<20;++step) {
        mk_path_timing_stream_progress progress{};mk_path_timing_preview_handle preview{};
        mk_time_law_handle law{};mk_trajectory_handle trajectory{};mk_timing_report timing{};
        require(mk_path_timing_stream_step(stream,&progress,&preview,&timing,&law,&trajectory)==MK_OK);
        if(progress.state==MK_TIMING_STREAM_DONE) {require(final);break;}
        require(progress.state==MK_TIMING_STREAM_READY && !final);
        require(progress.first_stage==firstStage);uint32_t stages=0;
        require(mk_time_law_binding_count(law,&stages)==MK_OK);require(stages<=8192);firstStage+=stages;
        int64_t duration=0;require(mk_trajectory_duration_ns(trajectory,&duration)==MK_OK);
        require(duration>0 && duration<=10'000'000'000LL);
        near(progress.start_s,distance,1e-10);distance=progress.end_s;
        if(windows==0) {
            require(progress.total_windows==0 && progress.final_window==0);
            require(progress.end_s<19 && progress.end_speed>0 && progress.end_speed<1);
        }
        if(progress.start_s<19.05 && progress.end_s>19.05) {
            double seconds=0;require(mk_path_distance_to_time(law,19.05,&seconds)==MK_OK);
            mk_trajectory_state value{};value.struct_size=sizeof(value);
            require(mk_trajectory_evaluate(trajectory,std::llround(seconds*1e9),&value)==MK_OK);
            require(std::abs(value.velocity[0])<=0.1+1e-9);
        }
        require(mk_trajectory_append_copy(joined,trajectory)==MK_OK);
        require(mk_path_timing_stream_commit(stream,preview)==MK_OK);
        final=progress.final_window!=0;++windows;
        if(final) require(progress.total_windows==windows);
        mk_path_timing_preview_destroy(preview);mk_time_law_destroy(law);mk_trajectory_destroy(trajectory);
    }
    require(final && windows>=3);near(distance,40,1e-10);
    mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=1;limits.derivative_claimed[0]=7;
    limits.max_velocity[0]=2;limits.max_acceleration[0]=3;limits.max_jerk[0]=20;
    mk_validation_report report{};report.struct_size=sizeof(report);
    require(mk_validate(joined,&limits,&report)==MK_OK);
    for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK})
        require(report.checks[check].status==MK_CHECK_PASSED);
    std::printf("Affine bounded look-ahead: %u windows, braking for the next window's slow spot\n",windows);
    mk_trajectory_destroy(joined);mk_path_timing_stream_destroy(stream);
    require(mk_path_create(samples,4,&path)==MK_OK);
    require(mk_path_timing_stream_create(path,TimingTestLimits(&velocity,&acceleration,1,&jerk,1,nullptr,nullptr,0),MK_PATH_TIMING_AFFINE_JERK,
        caps,3,0,0.2,std::vector<double>(1,1e-12).data(),1,1,1,nullptr,&stream)==MK_ERROR_LIMIT);
    mk_path_destroy(path);
}
// A simulated home may leave a tiny nonzero Z coordinate. Degree-five
// truncation must retain C2 at scalar jerk-phase boundaries even when all
// of that coordinate's derivatives are far below a position tolerance.
static void subprecision_axis_phase_join() {
    mk_path_sample samples[2]{};
    for(auto& sample:samples) {sample.struct_size=sizeof(sample);sample.joint_count=2;sample.piece_id=1;sample.first[0]=1;}
    samples[0].position[1]=2.3716922523394662e-20;
    samples[1].s=.01;samples[1].position[0]=.01;
    mk_path_handle path{};require(mk_path_create(samples,2,&path)==MK_OK);
    const double velocity[]={.1,.1},acceleration[]={.4,.1909859317102744},jerk[]={20,9.5492965855137211};
    const double cap=.01;mk_path_timing_stream_handle stream{};
    require(mk_path_timing_stream_create(path,TimingTestLimits(velocity,acceleration,2,jerk,2,nullptr,nullptr,0),MK_PATH_TIMING_AFFINE_JERK,
        &cap,1,0,0,std::vector<double>(2,1e-6).data(),2,1,1,nullptr,&stream)==MK_OK);
    mk_path_destroy(path);
    mk_path_timing_stream_progress progress{};mk_path_timing_preview_handle preview{};
    mk_timing_report timing{};mk_time_law_handle law{};mk_trajectory_handle trajectory{};
    require(mk_path_timing_stream_step(stream,&progress,&preview,&timing,&law,&trajectory)==MK_OK);
    mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=2;
    for(int joint=0;joint<2;++joint) {
        limits.derivative_claimed[joint]=7;limits.max_velocity[joint]=velocity[joint];
        limits.max_acceleration[joint]=acceleration[joint];limits.max_jerk[joint]=jerk[joint];
    }
    mk_validation_report report{};report.struct_size=sizeof(report);
    require(mk_validate(trajectory,&limits,&report)==MK_OK);
    require(report.checks[MK_CHECK_JERK].status==MK_CHECK_PASSED);
    mk_path_timing_preview_destroy(preview);mk_time_law_destroy(law);mk_trajectory_destroy(trajectory);
    mk_path_timing_stream_destroy(stream);
}
static void shared_composition_remainder() {
    using Exact=long double;
    for(int fixture=0;fixture<48;++fixture) {
        double u[6]{},q[6]{};
        const double scale=std::ldexp(1.0,30*(fixture%3-1));
        for(int k=0;k<6;++k) {
            u[k]=(fixture%4==0 && k%2 ? 0 : ((fixture*7+k*13)%7-3)/8.0);
            q[k]=scale*((fixture*11+k*3)%7-3)/8.0;
        }
        motionkit::CompositionRemainder remainder(u);
        const auto bound=remainder.bound(q,6);
        // Test-only degree-25 expansion, independent of the production jet.
        // Dyadic inputs have <=18 fractional bits after composition. The
        // integer numerators (including binomial factors) fit in 53 bits, so
        // the coefficient arithmetic is exact even when long double==double.
        std::array<Exact,26> polynomial{},power{};power[0]=1;
        for(int degree=0;degree<6;++degree) {
            for(int k=0;k<=25;++k) polynomial[k]+=Exact(q[degree])*power[k];
            std::array<Exact,26> product{};
            for(int i=0;i<=25;++i) for(int j=0;j<6 && i+j<=25;++j)
                product[i+j]+=power[i]*Exact(u[j]);
            power=product;
        }
        // The absolute coefficient norm bounds f^(6)/6! over the entire
        // cell, independently of any sampling or evaluation roundoff.
        Exact norm=0;
        for(int degree=6;degree<=25;++degree) {
            unsigned choose=1;
            for(int k=1;k<=6;++k) choose=choose*(degree-k+1)/k;
            norm+=std::abs(polynomial[degree])*choose;
        }
        require(norm<=Exact(bound));
        for(int sample=0;sample<=100;++sample) {
            Exact actual=0,x=Exact(sample)/100;
            for(int degree=25;degree>=6;--degree) {
                unsigned choose=1;
                for(int k=1;k<=6;++k) choose=choose*(degree-k+1)/k;
                actual=actual*x+polynomial[degree]*choose;
            }
            require(std::abs(actual)<=Exact(bound));
        }
    }
    double linear[6]={1,2,0,0,0,0},q[6]={4,3,2,1,2,3};
    require(motionkit::CompositionRemainder(linear).bound(q,6)==0);
    double monomial[6]={0,0,0,0,0,1};
    const auto exact=motionkit::CompositionRemainder(monomial).bound(monomial,6);
    require(exact>=177100 && exact<177100*(1+1e-12));
}
static void hermite_composition_error() {
    {
        const double inner[]{0,1,0,0,0,0},q[]{1e12,0,0,1},candidate[]{1e12,0,0,0,0,0};
        const motionkit::HermiteCompositionError restricted(inner,1,0,1e-6L);
        const auto bound=restricted.bound(q,4,candidate,0);
        require(bound>=1e-18 && bound<3e-18);
    }
    using Exact=boost::multiprecision::number<boost::multiprecision::cpp_bin_float<256>>;
    using Value=motionkit::hermite_error_detail::Value;
    for(auto a:{1e-300L,-1e-30L,1.L,1e30L,1e300L})for(auto b:{-1e-300L,1e-30L,-1.L,1e30L,1e300L}) {
        const auto sum=Value{a,0}+Value{b,0},product=Value{a,0}*Value{b,0};
        require(abs(Exact(a)+Exact(b)-Exact(sum.center))<=Exact(sum.radius));
        require(abs(Exact(a)*Exact(b)-Exact(product.center))<=Exact(product.radius));
    }
    const auto tiny=std::numeric_limits<long double>::min();
    for(auto a:{tiny,tiny/2,1024*tiny})for(auto b:{tiny,.5L,1e-10L}) {
        const auto product=Value{a,0}*Value{b,0};
        require(abs(Exact(a)*Exact(b)-Exact(product.center))<=Exact(product.radius));
    }
    for(int fixture=0;fixture<96;++fixture) {
        double u[6]{},q[6]{};
        const auto scale=std::ldexp(1.,90*(fixture%3-1));
        for(int k=0;k<6;++k) {
            u[k]=((fixture*7+k*13)%7-3)/8.;
            q[k]=scale*((fixture*11+k*3)%7-3)/8.;
        }
        if(fixture%2)q[0]=std::ldexp(1.,80);
        std::array<Exact,26> polynomial{},power{};power[0]=1;
        for(int degree=0;degree<6;++degree) {
            for(int k=0;k<=25;++k)polynomial[k]+=Exact(q[degree])*power[k];
            std::array<Exact,26> next{};
            for(int i=0;i<=25;++i)for(int j=0;j<6 && i+j<=25;++j)next[i+j]+=power[i]*Exact(u[j]);
            power=next;
        }
        Exact p0=polynomial[0],v0=polynomial[1],a0=2*polynomial[2],p1=0,v1=0,a1=0;
        for(int k=0;k<=25;++k) {
            p1+=polynomial[k];if(k)v1+=k*polynomial[k];if(k>=2)a1+=k*(k-1)*polynomial[k];
        }
        const Exact d=p1-p0-v0-a0/2,e=v1-v0-a0,f=a1-a0;
        std::array<Exact,6> normalized{p0,v0,a0/2,10*d-4*e+f/2,-15*d+7*e-f,6*d-3*e+f/2};
        if(fixture%8==0)normalized[3]+=Exact(scale)/32; // An imperfect endpoint fit must also be enclosed.
        const double seconds=fixture%4==0?1e-9:fixture%4==1?1e-3:fixture%4==2?1:1e3;
        double physical[6]{};Exact timePower=1;
        for(int k=0;k<6;++k) {physical[k]=(normalized[k]/timePower).convert_to<double>();timePower*=Exact(seconds);}
        const auto sixth=motionkit::CompositionRemainder(u).bound(q,6);
        const auto bound=motionkit::HermiteCompositionError(u,seconds).bound(q,6,physical,sixth);
        require(std::isfinite(bound));
        auto error=polynomial;timePower=1;
        for(int k=0;k<6;++k) {error[k]-=Exact(physical[k])*timePower;timePower*=Exact(seconds);}
        for(int sample=0;sample<=128;++sample) {
            const Exact x=Exact(sample)/128;Exact residual=0;
            for(int k=25;k>=0;--k)residual=residual*x+error[k];
            require(abs(residual)<=Exact(bound));
        }
        for(auto domain:{std::pair{0.L,1e-6L},std::pair{1.L-1e-6L,1e-6L},std::pair{.125L,.375L}}) {
            const auto restricted=motionkit::HermiteCompositionError(u,seconds,domain.first,domain.second)
                .bound(q,6,physical,sixth);
            require(std::isfinite(restricted));
            for(int sample=0;sample<=32;++sample) {
                const Exact x=Exact(domain.first)+Exact(domain.second)*sample/32;
                Exact residual=0;
                for(int k=25;k>=0;--k)residual=residual*x+error[k];
                require(abs(residual)<=Exact(restricted));
            }
        }
    }
    double inner[6]={0,0,0,1},outer[6]={0,0,1},fit[6]={0,0,0,1,-3,3};
    const auto bound=motionkit::HermiteCompositionError(inner,1).bound(outer,3,fit,
        motionkit::CompositionRemainder(inner).bound(outer,3));
    require(bound>=1./64 && bound<1.01/64);
}
static void affine_cartesian_lowering_pipeline() {
    constexpr double gain=10000,length=.02,turn=.05;
    mk_path_sample samples[2]{};
    for(int i=0;i<2;++i) {
        auto& q=samples[i];q.struct_size=sizeof(q);q.joint_count=3;q.s=i*length;
        const double f=(i-turn)*(1-i),df=1+turn-2*i;
        q.position[0]=q.s;q.position[1]=gain*.01*f*f;q.position[2]=.01*f*f;
        q.first[0]=1;q.first[1]=gain*f*df;q.first[2]=f*df;
        q.second[1]=q.second_before[1]=gain*50*(df*df-2*f);
        q.second[2]=q.second_before[2]=50*(df*df-2*f);
    }
    mk_path_handle path{};require(mk_path_create(samples,2,&path)==MK_OK);
    const double inverse[]={1,0,0,0,gain,0,0,1,0},forward[]={1,0,0,0,0,0,0,1,0};
    double cartesian[3]{};
    require(mk_affine_lowering_budgets(inverse,forward,9,1e-6,1e-6,cartesian,3)==MK_OK);
    require(cartesian[1]>.001);require(cartesian[0]<1e-6 && cartesian[2]<1e-6);
    require(mk_affine_lowering_budgets(inverse,forward,8,1e-6,1e-6,cartesian,3)==MK_ERROR_INVALID_ARGUMENT);
    require(mk_affine_lowering_budgets(inverse,forward,9,0,1e-6,cartesian,3)==MK_ERROR_INVALID_ARGUMENT);
    require(mk_affine_lowering_budgets(inverse,forward,9,1e-6,1e-6,nullptr,3)==MK_ERROR_INVALID_ARGUMENT);
    const double velocity[]={.2,1e9,1e5},acceleration[]={2,1e12,1e8},jerk[]={20,1e15,1e11};
    uint32_t counts[3]{};int64_t durations[3]{};
    bool unboundedPositionFailure=false;
    for(int policy=0;policy<3;++policy) {
        double tolerance[3];for(int j=0;j<3;++j)tolerance[j]=policy ? cartesian[j] : 1e-6;
        mk_path_timing_stream_handle stream{};
        require(mk_path_timing_stream_create(path,TimingTestLimits(velocity,acceleration,3,jerk,3,nullptr,nullptr,0),MK_PATH_TIMING_AFFINE_JERK,
            nullptr,0,0,0,tolerance,2,1,1,nullptr,&stream)==MK_ERROR_INVALID_ARGUMENT);
        require(!stream.id);
        const double lower[]={0,0,0},upper[]={length,100,1};
        require(mk_path_timing_stream_create(path,TimingTestLimits(velocity,acceleration,3,jerk,3,policy==2 ? lower : nullptr,policy==2 ? upper : nullptr,policy==2 ? 3 : 0),MK_PATH_TIMING_AFFINE_JERK,
            nullptr,0,0,0,tolerance,3,1,1,nullptr,&stream)==MK_OK);
        for(auto& value:tolerance)value=std::numeric_limits<double>::quiet_NaN(); // Stream owns its budgets.
        for(unsigned attempt=0;;++attempt) {
            require(attempt<10);
            mk_path_timing_stream_progress progress{};mk_path_timing_preview_handle preview{};
            mk_time_law_handle law{};mk_trajectory_handle trajectory{};
            require(mk_path_timing_stream_step(stream,&progress,&preview,nullptr,&law,&trajectory)==MK_OK);
            if(progress.state==MK_TIMING_STREAM_DONE)break;
            if(progress.state==MK_TIMING_STREAM_WAITING)continue;
            require(progress.state==MK_TIMING_STREAM_READY);
            uint32_t count=0;require(mk_trajectory_segment_count(trajectory,&count)==MK_OK);counts[policy]+=count;
            int64_t duration=0;require(mk_trajectory_duration_ns(trajectory,&duration)==MK_OK);durations[policy]+=duration;
            for(int k=0;k<=1000;++k) {
                const int64_t tick=duration*k/1000;const double seconds=tick*1e-9;
                double s=0;require(mk_path_times_to_distances(law,&seconds,1,&s)==MK_OK);
                mk_trajectory_state state{};state.struct_size=sizeof(state);
                require(mk_trajectory_evaluate(trajectory,tick,&state)==MK_OK);
                const double u=s/length,expectedY=.01*(u-turn)*(u-turn)*(1-u)*(1-u);
                require(std::hypot(state.position[0]-s,state.position[2]-expectedY)<=1e-6);
                require(std::abs(state.position[1]-gain*expectedY)<=(policy ? cartesian[1] : 1e-6));
            }
            mk_limits physical{};physical.struct_size=sizeof(physical);physical.joint_count=3;
            // The curve touches its position minimum inside a cubic time-law
            // phase. A position-accurate quintic can still cross that hard bound.
            for(int joint=0;joint<3;++joint) {
                physical.position_claimed[joint]=1;physical.position_lower[joint]=lower[joint];
                physical.position_upper[joint]=upper[joint];physical.derivative_claimed[joint]=7;
                physical.max_velocity[joint]=velocity[joint];physical.max_acceleration[joint]=acceleration[joint];
                physical.max_jerk[joint]=jerk[joint];
            }
            mk_validation_report report{};report.struct_size=sizeof(report);
            require(mk_validate(trajectory,&physical,&report)==MK_OK);
            if(policy==1) {
                unboundedPositionFailure=report.checks[MK_CHECK_POSITION].status==MK_CHECK_FAILED;
                double turn_time=0;require(mk_path_distance_to_time(law,turn*length,&turn_time)==MK_OK);
                mk_trajectory_state turning{};turning.struct_size=sizeof(turning);
                require(mk_trajectory_evaluate(trajectory,std::llround(turn_time*1e9),&turning)==MK_OK);
                std::fprintf(stderr,"Position turning fixture count=%u actual_y=%.17g status=%u value=%.17g tolerance=%.17g\n",
                    count,turning.position[2],report.checks[MK_CHECK_POSITION].status,
                    report.checks[MK_CHECK_POSITION].value,report.checks[MK_CHECK_POSITION].tolerance);
            }
            if(policy==2)for(auto check:{MK_CHECK_POSITION,MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK})
                require(report.checks[check].status==MK_CHECK_PASSED);
            require(mk_path_timing_stream_commit(stream,preview)==MK_OK);
            mk_path_timing_preview_destroy(preview);mk_time_law_destroy(law);mk_trajectory_destroy(trajectory);
        }
        mk_path_timing_stream_destroy(stream);
    }
    require(durations[0]==durations[1] && durations[1]==durations[2]);require(counts[1]<counts[0]);
    require(unboundedPositionFailure);require(counts[2]>counts[1]);
    std::printf("Affine Cartesian budget: %u -> %u segments, hard-position refinement %u, unchanged %lld ns\n",counts[0],counts[1],counts[2],
        static_cast<long long>(durations[0]));
    mk_path_destroy(path);
}
// The preserved minimum-distance stop has a finite clock-rounding seam.
// Certify the same polynomials twice: the old 1e-8 numerical C2 claim fails,
// while an explicit 1 nm full-router-mode step allocation passes. V/A/J and
// geometry remain identical, and the independent finite-jerk join check stays
// active. This is an admission policy, not a changed drive limit or time law.
static void stopped_clock_physical_admission() {
    const motionkit::SCurveLimits caps{1,3,100};motionkit::SCurveClockCursor cursor;
    const auto distance=motionkit::speedTransitionDistance(1,0,caps);
    const auto phases=cursor.append(distance,1,0,caps,true);
    std::vector<mk_time_stage> stages;
    for(const auto& phase:phases) {
        mk_time_stage value{};value.struct_size=sizeof(value);
        value.start_ns=phase.start_ns;value.duration_ns=phase.duration_ns;
        value.start_s=static_cast<double>(phase.state.position);
        value.speed=static_cast<double>(phase.state.velocity);
        value.acceleration=static_cast<double>(phase.state.acceleration);
        value.jerk=static_cast<double>(phase.jerk);stages.push_back(value);
    }
    mk_time_law_handle law{};mk_path_handle path{};mk_trajectory_handle trajectory{};
    require(mk_time_law_create(stages.data(),stages.size(),&law)==MK_OK);
    mk_path_sample points[2]{};
    for(auto& point:points) {point.struct_size=sizeof(point);point.joint_count=1;point.first[0]=1;}
    points[1].s=points[1].position[0]=static_cast<double>(distance);
    require(mk_path_create(points,2,&path)==MK_OK);
    require(mk_path_lower(path,law,1e-12,&trajectory)==MK_OK);
    mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=1;
    limits.derivative_claimed[0]=7;limits.max_velocity[0]=1;
    limits.max_acceleration[0]=3;limits.max_jerk[0]=100;
    limits.max_continuity_jump[0]=1e-10;limits.max_continuity_jump[1]=1e-9;
    limits.max_continuity_jump[2]=1e-8;
    mk_validation_report strict{};strict.struct_size=sizeof(strict);
    require(mk_validate(trajectory,&limits,&strict)==MK_OK);
    require(strict.checks[MK_CHECK_CONTINUITY].status==MK_CHECK_FAILED);
    require(strict.checks[MK_CHECK_CONTINUITY].value>3e-8);
    // 2600 mm frozen bed, all 40 modes, -15% frequency, factor-two step
    // overshoot and simultaneous XY: 1e-9/(2*(Gx+Gy)), documented in plan.
    constexpr double physicalStep=6.493482876893869e-6;
    limits.max_continuity_jump[2]=physicalStep;
    limits.acceleration_step_allocation[0]=physicalStep;limits.jerk_clock_step_window_ns=4;
    mk_validation_report physical{};physical.struct_size=sizeof(physical);
    require(mk_validate(trajectory,&limits,&physical)==MK_OK);
    for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK,MK_CHECK_CONTINUITY})
        require(physical.checks[check].status==MK_CHECK_PASSED);
    require(physical.checks[MK_CHECK_CONTINUITY].value<=physicalStep);
    std::printf("Stopped-clock admission: strict %.12g m/s2 refused; explicit %.12g m/s2 physical allocation passed\n",
        strict.checks[MK_CHECK_CONTINUITY].value,physicalStep);
    mk_trajectory_destroy(trajectory);mk_path_destroy(path);mk_time_law_destroy(law);
}

// C2-authored geometry with a quarter-tick knot. This records the current
// strict numerical refusal and its explicit physical admission, independently
// of the discarded endpoint-ownership prototypes. Geometry is unchanged.
static void rounded_curvature_crossing(double knot,double curvature=1000,bool physicalAdmission=true) {
    mk_path_sample points[3]{};
    for(int i=0;i<3;++i) {
        auto& point=points[i];point.struct_size=sizeof(point);point.joint_count=2;
        point.s=i==0 ? 0 : i==1 ? knot : 1;
        point.position[0]=point.s;point.first[0]=1;
        const double x=std::max(0.0,point.s-knot);
        point.position[1]=curvature*x*x*x;point.first[1]=3*curvature*x*x;
        point.second[1]=point.second_before[1]=6*curvature*x;
    }
    mk_path_handle path{};mk_time_law_handle law{};mk_trajectory_handle trajectory{};
    require(mk_path_create(points,3,&path)==MK_OK);
    auto timing=stage();timing.speed=1;
    require(mk_time_law_create(&timing,1,&law)==MK_OK);
    require(mk_path_lower(path,law,1e-9,&trajectory)==MK_OK);
    mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=2;
    limits.max_continuity_jump[0]=1e-9;limits.max_continuity_jump[1]=1e-9;limits.max_continuity_jump[2]=1e-8;
    mk_validation_report report{};report.struct_size=sizeof(report);
    require(mk_validate(trajectory,&limits,&report)==MK_OK);
    // Preserve the strict counterexample and separately exercise the derived
    // physical C2 claim through the same validator and unchanged polynomials.
    require(report.checks[MK_CHECK_CONTINUITY].status==MK_CHECK_FAILED);
    require(report.checks[MK_CHECK_CONTINUITY].value>1e-8);
    const auto strictJump=report.checks[MK_CHECK_CONTINUITY].value;
    limits.max_continuity_jump[2]=6.493482876893869e-6;
    limits.jerk_clock_step_window_ns=4;
    for(unsigned joint=0;joint<2;++joint)
        limits.acceleration_step_allocation[joint]=limits.max_continuity_jump[2];
    require(mk_validate(trajectory,&limits,&report)==MK_OK);
    require(report.checks[MK_CHECK_CONTINUITY].status==
        (physicalAdmission ? MK_CHECK_PASSED : MK_CHECK_FAILED));
    if(!physicalAdmission)require(report.checks[MK_CHECK_CONTINUITY].value>limits.max_continuity_jump[2]);
    std::printf("Quarter-tick crossing: strict %.12g refused; explicit %.12g physical C2 allocation %s\n",
        strictJump,limits.max_continuity_jump[2],physicalAdmission ? "passed" : "refused");
    for(int i=0;i<=100;++i) {
        mk_trajectory_state value{};value.struct_size=sizeof(value);
        require(mk_trajectory_evaluate(trajectory,i*10'000'000LL,&value)==MK_OK);
        const double x=std::max(0.0,i/100.0-knot);
        near(value.position[1],curvature*x*x*x,1.01e-9);
    }
    mk_trajectory_destroy(trajectory);mk_time_law_destroy(law);mk_path_destroy(path);
}

static void certified_braking_velocity_hump() {
    const motionkit::SCurveLimits caps{1,2,10};motionkit::SCurveClockCursor cursor;
    auto phases=cursor.append(2,0,0,caps,true);
    std::vector<mk_time_stage> stages;
    for(const auto& phase:phases) {
        mk_time_stage value{};value.struct_size=sizeof(value);
        value.start_ns=phase.start_ns;value.duration_ns=phase.duration_ns;
        value.start_s=phase.state.position;value.speed=phase.state.velocity;
        value.acceleration=phase.state.acceleration;value.jerk=phase.jerk;stages.push_back(value);
    }
    mk_time_law_handle law{};require(mk_time_law_create(stages.data(),stages.size(),&law)==MK_OK);
    mk_path_sample samples[2]{};
    for(auto& point:samples) {point.struct_size=sizeof(point);point.joint_count=1;point.first[0]=1;}
    samples[1].s=samples[1].position[0]=2;
    mk_path_handle path{};mk_trajectory_handle original{};
    require(mk_path_create(samples,2,&path)==MK_OK);
    auto path_source=path;require(mk_path_retain(path_source,&path)==MK_OK);
    require(path.id!=path_source.id);mk_path_destroy(path_source);
    auto law_source=law;require(mk_time_law_retain(law_source,&law)==MK_OK);
    require(law.id!=law_source.id);mk_time_law_destroy(law_source);
    require(mk_path_lower(path,law,1e-10,&original)==MK_OK);
    mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=1;
    limits.derivative_claimed[0]=7;limits.max_velocity[0]=1;
    limits.max_acceleration[0]=2;limits.max_jerk[0]=10;
    limits.max_continuity_jump[0]=1e-9;limits.max_continuity_jump[1]=1e-8;
    limits.max_continuity_jump[2]=1e-6;
    mk_plan_spec spec{};spec.struct_size=sizeof(spec);spec.plan_id=1;
    spec.required_capabilities=MK_CAP_TIMED_TRAJECTORY;spec.planning_authority=MK_AUTHORITY_MATERIA;
    spec.start_state.struct_size=sizeof(spec.start_state);spec.start_state.joint_count=1;
    spec.start_state.position_tolerance[0]=1e-9;spec.start_state.velocity_tolerance[0]=1e-8;
    spec.start_state.acceleration_tolerance[0]=1e-6;
    mk_plan_handle certified{};mk_validation_report source_report{};source_report.struct_size=sizeof(source_report);
    require(mk_plan_create(original,&spec,&limits,&certified,&source_report)==MK_OK);
    auto source_plan=certified;require(mk_plan_retain(source_plan,&certified)==MK_OK);
    require(certified.id!=source_plan.id);mk_plan_destroy(source_plan);
    int cases=0;
    for(const auto& stage:stages) {
        const int64_t anchor=stage.start_ns+stage.duration_ns/2;
        mk_trajectory_state state{};state.struct_size=sizeof(state);
        require(mk_plan_evaluate(certified,anchor,&state)==MK_OK);
        const double a=state.acceleration[0],v=state.velocity[0];
        if(a<=0)continue;
        const double peak=v+a*a/(2*caps.jerk);
        require(peak<=caps.velocity+1e-8);
        ++cases;
    }
    require(cases>=2);
    mk_plan_destroy(certified);mk_trajectory_destroy(original);
    mk_path_destroy(path);mk_time_law_destroy(law);
    std::printf("Certified source: %d positive-acceleration anchors respect v+a^2/(2J)\n",cases);
}

static void materialized_fractional_crossing() {
    // A rounded source crossing overlaps the next cubic/quintic for < 1 ns.
    // Checking that neighbour over the whole preceding 23 ms manufactures a
    // geometric error and a descending staircase of otherwise exact cubics.
    mk_trajectory_handle source{};
    require(mk_trajectory_create(1,&source)==MK_OK);
    mk_segment first{};first.struct_size=sizeof(first);first.joint_count=1;first.degree=3;
    first.duration_ns=23'495'452;
    first.coefficients[0].value[0]=.03722079364177656;
    first.coefficients[0].value[1]=.010618056981941088;
    first.coefficients[0].value[3]=-.007078704654627393;
    require(mk_trajectory_append_segment(source,&first)==MK_OK);
    mk_trajectory_state seam{};seam.struct_size=sizeof(seam);
    require(mk_trajectory_evaluate(source,first.duration_ns,&seam)==MK_OK);
    mk_segment second{};second.struct_size=sizeof(second);second.joint_count=1;second.degree=5;
    second.t0_ns=first.duration_ns;second.duration_ns=126'110'605;
    second.coefficients[0].value[0]=seam.position[0];
    second.coefficients[0].value[1]=seam.velocity[0];
    second.coefficients[0].value[2]=seam.acceleration[0]/2;
    second.coefficients[0].value[3]=-.03815379084293621;
    second.coefficients[0].value[4]=.004537193676025839;
    second.coefficients[0].value[5]=.059918987264791654;
    require(mk_trajectory_append_segment(source,&second)==MK_OK);
    for(double speed:{.9,.91})for(double clock_jerk:{0.,-4.}) {
        auto linear=stage();linear.speed=speed;linear.jerk=clock_jerk;
        linear.duration_ns=static_cast<int64_t>(std::floor((first.duration_ns+second.duration_ns)/speed));
        mk_time_law_handle clock{};require(mk_time_law_create(&linear,1,&clock)==MK_OK);
        mk_trajectory_handle warped{};require(mk_trajectory_retime(source,clock,1e-10,&warped)==MK_OK);
        uint32_t count=0;require(mk_trajectory_segment_count(warped,&count)==MK_OK);
        std::printf("Materialized fractional crossing %.2f / jerk %.1f: %u segments\n",speed,clock_jerk,count);
        if(clock_jerk==0)require(count<=3);
        mk_segment prefix{};prefix.struct_size=sizeof(prefix);
        require(mk_trajectory_get_segment(warped,0,&prefix)==MK_OK);
        require(prefix.duration_ns>20'000'000);
        for(int64_t t=0;t<linear.duration_ns;t+=100'003) {
            mk_trajectory_state actual{};actual.struct_size=sizeof(actual);
            require(mk_trajectory_evaluate(warped,t,&actual)==MK_OK);
            // Evaluate the independent source polynomial at fractional source
            // time; rounding a source sample to ns would hide the regression.
            const long double t_seconds=t*1e-9L;
            const long double s=t_seconds*(speed+clock_jerk*t_seconds*t_seconds/6);
            const auto& row=s<first.duration_ns*1e-9L?first:second;
            const long double local=s-row.t0_ns*1e-9L;
            long double q=row.coefficients[0].value[row.degree];
            for(int k=static_cast<int>(row.degree)-1;k>=0;--k)q=q*local+row.coefficients[0].value[k];
            near(actual.position[0],static_cast<double>(q),1.001e-10);
        }
        mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=1;
        limits.derivative_claimed[0]=7;limits.max_velocity[0]=.04;
        limits.max_acceleration[0]=1;limits.max_jerk[0]=10;
        mk_validation_report report{};report.struct_size=sizeof(report);
        require(mk_validate(warped,&limits,&report)==MK_OK);
        for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK})
            require(report.checks[check].status==MK_CHECK_PASSED);
        mk_trajectory_destroy(warped);mk_time_law_destroy(clock);
    }
    mk_trajectory_destroy(source);
}

static void materialized_clock_lowering() {
    mk_trajectory_handle source{};
    require(mk_trajectory_create(2,&source)==MK_OK);
    mk_segment row{};row.struct_size=sizeof(row);row.joint_count=2;row.degree=5;
    row.duration_ns=1'000'000'000;
    const double coefficients[2][6]={{10000.2,.6,.1,0,0,0},{.002,.012,.02,.006,.0005,.0003}};
    for(unsigned joint=0;joint<2;++joint)for(unsigned k=0;k<6;++k)
        row.coefficients[joint].value[k]=coefficients[joint][k];
    require(mk_trajectory_append_segment(source,&row)==MK_OK);
    mk_trajectory_handle halves[2]{},joined{};
    require(mk_trajectory_slice(source,0,500'000'000,&halves[0])==MK_OK);
    require(mk_trajectory_slice(source,500'000'000,1'000'000'000,&halves[1])==MK_OK);
    require(mk_trajectory_create(2,&joined)==MK_OK);
    for(auto half:halves) {
        require(mk_trajectory_append_copy(joined,half)==MK_OK);mk_trajectory_destroy(half);
    }
    mk_trajectory_destroy(source);source=joined;
    for(double begin:{0.,.25}) {
        auto cubic=stage();cubic.start_s=begin;cubic.jerk=6*(1-2*begin);
        mk_time_law_handle clock{};require(mk_time_law_create(&cubic,1,&clock)==MK_OK);
        mk_trajectory_handle warped{};require(mk_trajectory_retime(source,clock,1e-9,&warped)==MK_OK);
        uint32_t count=0;require(mk_trajectory_segment_count(warped,&count)==MK_OK);require(count>0);
        for(uint32_t i=0;i<count;++i) {
            mk_segment piece{};piece.struct_size=sizeof(piece);
            require(mk_trajectory_get_segment(warped,i,&piece)==MK_OK);require(piece.degree<=5);
        }
        for(unsigned i=0;i<=1000;++i) {
            const double t=i/1000.,tau=begin+(1-2*begin)*t*t*t;
            mk_trajectory_state actual{};actual.struct_size=sizeof(actual);
            require(mk_trajectory_evaluate(warped,i*1'000'000LL,&actual)==MK_OK);
            for(unsigned joint=0;joint<2;++joint) {
                long double oracle=coefficients[joint][5];
                for(int k=4;k>=0;--k)oracle=oracle*tau+coefficients[joint][k];
                near(actual.position[joint],static_cast<double>(oracle),1.01e-9);
            }
        }
        mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=2;
        for(unsigned joint=0;joint<2;++joint) {
            limits.derivative_claimed[joint]=7;limits.max_velocity[joint]=5;
            limits.max_acceleration[joint]=50;limits.max_jerk[joint]=5000;
        }
        mk_validation_report report{};report.struct_size=sizeof(report);
        require(mk_validate(warped,&limits,&report)==MK_OK);
        for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK})
            require(report.checks[check].status==MK_CHECK_PASSED);
        std::printf("Materialized cubic clock: start %.2f, %u degree-five output pieces\n",begin,count);
        mk_trajectory_destroy(warped);mk_time_law_destroy(clock);
    }
    auto unsupported=stage();unsupported.crackle=120;
    mk_time_law_handle clock{};require(mk_time_law_create(&unsupported,1,&clock)==MK_OK);
    mk_trajectory_handle refused{123};require(mk_trajectory_retime(source,clock,1e-9,&refused)==MK_ERROR_UNSUPPORTED);
    require(!refused.id);mk_time_law_destroy(clock);mk_trajectory_destroy(source);
}

int main() {
    independent_distance_coefficients();
    materialized_fractional_crossing();
    materialized_clock_lowering();
    certified_braking_velocity_hump();
    stopped_clock_physical_admission();
    rounded_curvature_crossing(.50000000025,10000,false);
    rounded_curvature_crossing(0.50000000025);
    rounded_curvature_crossing(0.49999999975);
    affine_cartesian_lowering_pipeline();
    shared_composition_remainder();
    hermite_composition_error();
    subprecision_axis_phase_join();
    affine_bounded_windows();
    const auto arc8=affine_arc_pipeline(8),arc16=affine_arc_pipeline(16);
    require(std::abs(arc8/arc16-1)<0.002);
    affine_stream_feed_lookahead();
    for(double distance:{1e-9,0.001,0.3})affine_stream_pipeline(distance);
    affine_stream_pipeline(0.01,0.02,0.03);
    lookahead_clock_pipeline();
    subtick_scurve_boundary();
    geometry_cut_stays_in_its_stage();
    translated_nearly_stationary_curve();
    nanosecond_ramp_at_nonzero_distance();
    for(double distance:{1e-9,1e-6,0.001,0.1,1.0,10.0,10000.0})clock_profile_pipeline(distance);
    inverse_cubic(1);inverse_cubic(1e-9);long_affine_straight();tiny_translated_arc();small_nonzero_curvature();
    auto invalid=stage();invalid.speed=1;invalid.acceleration=-6;invalid.jerk=13.2;
    mk_time_law_handle rejected{};
    // Positive displacement and positive endpoint speeds, but interior reversal.
    require(mk_time_law_create(&invalid,1,&rejected)==MK_ERROR_INVALID_ARGUMENT);
    invalid.speed*=1e-9;invalid.acceleration*=1e-9;invalid.jerk*=1e-9;
    require(mk_time_law_create(&invalid,1,&rejected)==MK_ERROR_INVALID_ARGUMENT);
    invalid=stage();invalid.speed=1;invalid.snap=-60;invalid.crackle=240;
    require(mk_time_law_create(&invalid,1,&rejected)==MK_ERROR_INVALID_ARGUMENT);

    // q(s)=s^5, s(t)=t^5 is mathematically degree 25. Production lowering
    // bounds its sixth derivative and subdivides without expanding that polynomial.
    auto quintic=stage();quintic.crackle=120;
    mk_time_law_handle law{};
    require(mk_time_law_create(&quintic,1,&law)==MK_OK);
    // Only affine preparation owns geometry provenance. Manual/reference laws
    // must refuse without returning an apparent owner, including on bad handles.
    mk_path_handle unsupported_geometry{123};
    require(mk_time_law_retain_geometry(law,&unsupported_geometry)==MK_ERROR_UNSUPPORTED);
    require(unsupported_geometry.id==0);
    unsupported_geometry.id=123;
    require(mk_time_law_retain_geometry({},&unsupported_geometry)==MK_ERROR_INVALID_HANDLE);
    require(unsupported_geometry.id==0);
    require(mk_time_law_retain_geometry(law,nullptr)==MK_ERROR_INVALID_ARGUMENT);
    mk_path_sample samples[2]{};
    for(auto& sample:samples){sample.struct_size=sizeof(sample);sample.joint_count=1;}
    samples[1].s=1;samples[1].position[0]=1;samples[1].first[0]=5;
    samples[1].second[0]=samples[1].second_before[0]=20;
    mk_path_handle path{};
    require(mk_path_create(samples,2,&path)==MK_OK);
    mk_trajectory_handle trajectory{};
    require(mk_path_lower(path,law,1e-7,&trajectory)==MK_OK);
    for(int i=0;i<=100;++i) {
        mk_trajectory_state value{};value.struct_size=sizeof(value);
        require(mk_trajectory_evaluate(trajectory,10'000'000LL*i,&value)==MK_OK);
        near(value.position[0],std::pow(i/100.0,25),1.001e-7);
    }
    mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=1;
    limits.derivative_claimed[0]=7;limits.max_velocity[0]=26;limits.max_acceleration[0]=601;limits.max_jerk[0]=30000;
    mk_validation_report report{};report.struct_size=sizeof(report);
    require(mk_validate(trajectory,&limits,&report)==MK_OK);
    for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK})
        require(report.checks[check].status==MK_CHECK_PASSED);
    mk_trajectory_destroy(trajectory);mk_path_destroy(path);mk_time_law_destroy(law);
    std::printf("Polynomial time-law tests passed (%u assertions)\n",checks);
}
