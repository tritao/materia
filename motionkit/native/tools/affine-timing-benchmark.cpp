#include "motionkit.h"
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <stdexcept>
#include <vector>

// Run each method in its own process under /usr/bin/time for comparable peak RSS.
// The jerk argument is an explicit experimental input, not a machine rating.
static void check(mk_result result) {
    if (result != MK_OK) throw std::runtime_error("Timing benchmark API failure");
}
#include "jerk-feasible-reference.hpp"
int main(int argc, char** argv) {
    if ((argc != 4 && argc != 5 && argc != 6) || (std::strcmp(argv[1],"affine") && std::strcmp(argv[1],"toppra") && std::strcmp(argv[1],"reference")) ||
        (std::strcmp(argv[2],"arc") && std::strcmp(argv[2],"printer-corner"))) {
        std::fprintf(stderr,"usage: %s affine|toppra|reference arc|printer-corner jerk_x[,jerk_y]_m_per_s3 [repetitions] [reference_grid]\n",argv[0]);
        return 2;
    }
    char* end=nullptr;
    const double jerkValue=std::strtod(argv[3],&end);
    const double jerkY=*end==',' ? std::strtod(end+1,&end) : jerkValue;
    if (*end || !std::isfinite(jerkValue) || jerkValue<=0 || !std::isfinite(jerkY) || jerkY<=0) return 2;
    const bool printer=!std::strcmp(argv[2],"printer-corner");
    const double radius=printer ? 5e-5 : .02;
    const double sweep=std::acos(-1.)*(printer ? .75 : .5);
    const int spans=printer ? 10 : 16;
    std::vector<mk_path_sample> samples(spans+1);
    std::vector<double> feed(spans,printer ? .06 : .1);
    for (int index=0;index<=spans;++index) {
        auto& q=samples[index]; const double theta=sweep*index/spans;
        q.struct_size=sizeof(q);q.joint_count=2;q.piece_id=1;q.angular_rate=1/radius;
        q.s=radius*theta;
        q.position[0]=radius*std::sin(theta);q.position[1]=radius*(1-std::cos(theta));
        q.first[0]=std::cos(theta);q.first[1]=std::sin(theta);
        q.second[0]=q.second_before[0]=-std::sin(theta)/radius;
        q.second[1]=q.second_before[1]=std::cos(theta)/radius;
    }
    const double velocity[]={printer ? .25 : .5,printer ? .25 : .5};
    const double acceleration[]={printer ? 12.5 : 2,printer ? 12.5 : 2};
    const double jerk[]={jerkValue,jerkY};
    const uint32_t method=!std::strcmp(argv[1],"affine") ? MK_PATH_TIMING_AFFINE_JERK : MK_PATH_TIMING_TOPPRA;
    const int repeats=argc>=5 ? std::atoi(argv[4]) : 1;
    if(repeats<1) return 2;
    for(int repeat=0;repeat<repeats;++repeat) {
    const auto start=std::chrono::steady_clock::now();const auto cpuStart=std::clock();
    mk_path_handle path{};check(mk_path_create(samples.data(),samples.size(),&path));
    if(!std::strcmp(argv[1],"reference")) {
        JerkReference reference{radius,sweep,feed[0],velocity[0],acceleration[0],{jerkValue,jerkY}};
        const int grid=argc==6 ? std::atoi(argv[5]) : 256;
        if(grid<32) return 2;
        reference.search(grid);
        const auto searchScale=reference.bestScale;
        mk_time_law_handle law{};mk_trajectory_handle trajectory{};reference.lower(path,law,trajectory);
        int64_t duration=0;uint32_t count=0;
        check(mk_trajectory_duration_ns(trajectory,&duration));check(mk_trajectory_segment_count(trajectory,&count));
        std::printf("method=reference fixture=%s jerk=%s cycle_s=%.12g search_s=%.12g certificate_scale=%.12g grid=%d verification_grid=%d shapes=%u cpu_s=%.9g quintics=%u\n",
            argv[2],argv[3],duration*1e-9,reference.bestTime,reference.bestScale/searchScale,grid,grid*16,reference.evaluations,double(std::clock()-cpuStart)/CLOCKS_PER_SEC,count);
        mk_time_law_destroy(law);mk_trajectory_destroy(trajectory);mk_path_destroy(path);continue;
    }
    mk_limits timing_limits{};timing_limits.struct_size=sizeof(timing_limits);timing_limits.joint_count=2;
    for(unsigned joint=0;joint<2;++joint) {
        timing_limits.derivative_claimed[joint]=7;timing_limits.max_velocity[joint]=velocity[joint];
        timing_limits.max_acceleration[joint]=acceleration[joint];timing_limits.max_jerk[joint]=jerk[joint];
    }
    mk_path_timing_stream_handle stream{};
    check(mk_path_timing_stream_create(path,&timing_limits,method,
        feed.data(),feed.size(),0,0,std::vector<double>(2,1e-9).data(),2,1,1,nullptr,&stream));
    mk_path_destroy(path);
    uint32_t windows=0,segments=0;int64_t duration=0;double worstWindow=0;
    for (;;) {
        const auto windowStart=std::chrono::steady_clock::now();
        mk_path_timing_stream_progress progress{};mk_path_timing_preview_handle preview{};
        mk_timing_report timing{};mk_time_law_handle law{};mk_trajectory_handle trajectory{};
        check(mk_path_timing_stream_step(stream,&progress,&preview,&timing,&law,&trajectory));
        int64_t ns=0;uint32_t count=0;
        check(mk_trajectory_duration_ns(trajectory,&ns));check(mk_trajectory_segment_count(trajectory,&count));
        mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=2;
        for(int joint=0;joint<2;++joint) {
            limits.derivative_claimed[joint]=method==MK_PATH_TIMING_AFFINE_JERK ? 7 : 3;
            limits.max_velocity[joint]=velocity[joint];limits.max_acceleration[joint]=acceleration[joint];
            limits.max_jerk[joint]=jerk[joint];
        }
        mk_validation_report report{};report.struct_size=sizeof(report);check(mk_validate(trajectory,&limits,&report));
        for(int derivative=0;derivative<3;++derivative)
            if(report.checks[MK_CHECK_VELOCITY+derivative].status==MK_CHECK_FAILED)
                throw std::runtime_error("Timing benchmark derivative certification failed");
        check(mk_path_timing_stream_commit(stream,preview));
        mk_path_timing_preview_destroy(preview);mk_time_law_destroy(law);mk_trajectory_destroy(trajectory);
        ++windows;segments+=count;duration+=ns;
        worstWindow=std::fmax(worstWindow,std::chrono::duration<double>(std::chrono::steady_clock::now()-windowStart).count());
        if(progress.final_window)break;
    }
    mk_path_timing_stream_destroy(stream);
    std::printf("method=%s fixture=%s jerk=%s cycle_s=%.12g cpu_s=%.9g wall_s=%.9g worst_window_s=%.9g windows=%u quintics=%u\n",
        argv[1],argv[2],argv[3],duration*1e-9,double(std::clock()-cpuStart)/CLOCKS_PER_SEC,
        std::chrono::duration<double>(std::chrono::steady_clock::now()-start).count(),worstWindow,windows,segments);
    }
}
