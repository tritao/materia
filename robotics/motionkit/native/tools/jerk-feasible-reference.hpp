#include <ruckig/ruckig.hpp>
#include <array>
#include <algorithm>
#include <limits>

// Offline comparison, independent of the affine jerk cap/envelope and look-ahead code.
// Search scalar Ruckig profile shapes. At a fine grid in each constant-jerk
// phase, pull back the actual position-dependent signed Cartesian V/A/J.
// Grid admission is provisional: the shared continuous certificate below is
// mandatory and may increase time. This is a feasible upper bound, not an
// assertion of global time optimality.
struct JerkReference {
    double radius,sweep,feed,axisVelocity,axisAcceleration;
    std::array<double,2> axisJerk;
    double bestV=.1,bestA=.1,bestScale=0,bestTime=std::numeric_limits<double>::infinity();
    unsigned evaluations=0;
    double assess(double v,double a,int grid,bool retain) {
        ruckig::InputParameter<1> input;
        input.target_position={1};input.max_velocity={v};input.min_velocity=std::array<double,1>{0};
        input.max_acceleration={a};input.max_jerk={1};
        ruckig::Trajectory<1> trajectory;ruckig::Ruckig<1> solver;
        const auto status=solver.calculate(input,trajectory);
        if(status!=ruckig::Result::Working && status!=ruckig::Result::Finished)
            return std::numeric_limits<double>::infinity();
        const auto profile=trajectory.get_profiles()[0][0];const double distance=radius*sweep;
        double scale=0;
        for(int phase=0;phase<7;++phase) if(profile.t[phase]>0)
            for(int step=0;step<=grid;++step) {
                const auto [p,velocity,acceleration]=ruckig::integrate(profile.t[phase]*step/grid,
                    profile.p[phase],profile.v[phase],profile.a[phase],profile.j[phase]);
                const double theta=sweep*p,sv=distance*velocity,sa=distance*acceleration,sj=distance*profile.j[phase];
                const double c=std::cos(theta),s=std::sin(theta);
                scale=std::max(scale,sv/feed);
                for(int axis=0;axis<2;++axis) {
                    const double q1=axis ? s : c,q2=(axis ? c : -s)/radius,q3=-q1/(radius*radius);
                    scale=std::max({scale,std::abs(q1*sv)/axisVelocity,
                        std::sqrt(std::abs(q1*sa+q2*sv*sv)/axisAcceleration),
                        std::cbrt(std::abs(q1*sj+3*q2*sv*sa+q3*sv*sv*sv)/axisJerk[axis])});
                }
            }
        ++evaluations;const auto time=trajectory.get_duration()*scale;
        if(retain && time<bestTime) {bestV=v;bestA=a;bestScale=scale;bestTime=time;}
        return time;
    }
    void search(int grid) {
        for(int v=0;v<=20;++v) for(int a=0;a<=20;++a)
            assess(std::exp(-3.5+v*.175),std::exp(-4.+a*.25),grid,true);
        double step=.1;
        for(int iteration=0;iteration<36;++iteration) {
            const auto old=bestTime,v=bestV,a=bestA;
            for(int dv=-1;dv<=1;++dv) for(int da=-1;da<=1;++da)
                if(dv || da) assess(v*std::exp(dv*step),a*std::exp(da*step),grid,true);
            if(bestTime>=old) step*=.5;
        }
        // Recheck the chosen shape at sixteen times the search density.
        const auto v=bestV,a=bestA;bestTime=std::numeric_limits<double>::infinity();
        assess(v,a,grid*16,true);
    }
    void lower(mk_path_handle path,mk_time_law_handle& law,mk_trajectory_handle& trajectory) {
        for(int attempt=0;attempt<8;++attempt) {
            const double distance=radius*sweep;
            mk_state_to_state_request request{};request.struct_size=sizeof(request);request.joint_count=1;
            request.target_position[0]=distance;request.max_velocity[0]=distance*bestV/bestScale;
            request.max_acceleration[0]=distance*bestA/(bestScale*bestScale);
            request.max_jerk[0]=distance/(bestScale*bestScale*bestScale);
            mk_trajectory_handle scalar{};int32_t status=0;check(mk_generate_state_to_state(&request,&scalar,&status));
            uint32_t count=0;check(mk_trajectory_segment_count(scalar,&count));
            std::vector<mk_time_stage> stages(count);
            for(uint32_t index=0;index<count;++index) {
                mk_segment segment{};segment.struct_size=sizeof(segment);check(mk_trajectory_get_segment(scalar,index,&segment));
                auto& stage=stages[index];stage.struct_size=sizeof(stage);stage.start_ns=segment.t0_ns;
                stage.duration_ns=segment.duration_ns;const auto& c=segment.coefficients[0].value;
                stage.start_s=c[0];stage.speed=c[1];stage.acceleration=2*c[2];stage.jerk=6*c[3];
            }
            mk_trajectory_destroy(scalar);check(mk_time_law_create(stages.data(),stages.size(),&law));
            check(mk_path_lower(path,law,1e-9,&trajectory));
            mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=2;
            for(int axis=0;axis<2;++axis) {
                limits.derivative_claimed[axis]=7;limits.max_velocity[axis]=axisVelocity;
                limits.max_acceleration[axis]=axisAcceleration;limits.max_jerk[axis]=axisJerk[axis];
            }
            mk_validation_report report{};report.struct_size=sizeof(report);check(mk_validate(trajectory,&limits,&report));
            double dilation=1;bool passed=true;
            for(int index=MK_CHECK_VELOCITY;index<=MK_CHECK_JERK;++index) {
                const auto& result=report.checks[index];passed=passed && result.status==MK_CHECK_PASSED;
                dilation=std::max(dilation,std::pow(result.value/result.limit,1./index));
            }
            if(report.checks[MK_CHECK_CONTINUITY].status==MK_CHECK_FAILED)
                throw std::runtime_error("Reference clock continuity failed");
            if(passed)return;
            mk_time_law_destroy(law);mk_trajectory_destroy(trajectory);law={};trajectory={};
            // Measured continuous violation plus one clock tick, not an empirical reserve.
            bestScale*=std::nextafter(dilation,std::numeric_limits<double>::infinity());
            bestScale+=1e-9*bestScale/bestTime;
        }
        throw std::runtime_error("Reference continuous derivative admission failed");
    }
};
