#include "device_compiler6.hpp"
#include "clock_step_admission.hpp"
#include "device_clock_fit6.hpp"
#include "device_feedback_projection6.hpp"
#include "device_clock_certificate6.hpp"
#include "device_publication6.hpp"
#include <cstring>
#include "../../../trajectorykit/native/tests/merge_cases.hpp"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <vector>

int main() {
    merge_cases([](const std::vector<mk_segment> &segments, const motionkit::MergeOptions &options) {
        std::vector<robotkit::TrajectorySegment> host;
        for (const auto &s : segments) {
            robotkit::TrajectorySegment out{};
            out.time_from_start_ns = s.t0_ns; out.duration_ns = s.duration_ns;
            out.degree = s.degree; out.joint_count = s.joint_count;
            for (uint32_t j = 0; j < s.joint_count; ++j)
                std::copy_n(s.coefficients[j].value, s.degree + 1, out.coefficients[j].value);
            host.push_back(out);
        }
        motionkit::PolynomialSource source{host.data(), static_cast<uint32_t>(host.size()), 1,
            [](const void *context, uint32_t i) {
                const auto &s = static_cast<const robotkit::TrajectorySegment *>(context)[i];
                return motionkit::PolynomialSegmentView{static_cast<int64_t>(s.time_from_start_ns),
                    static_cast<int64_t>(s.duration_ns), s.degree, s.joint_count,
                    s.coefficients, sizeof(robotkit::SegmentCoefficients)};
            }};
        std::vector<mk_segment> out;
        assert(motionkit::merge_polynomials(source, options, {&out,
            [](void *context, const mk_segment &s, uint32_t, uint32_t) -> mk_result {
                static_cast<std::vector<mk_segment> *>(context)->push_back(s); return MK_OK;
            }}) == MK_OK);
        return out;
    });
    // The common row enclosure accepts the actual (fractional-ns) device
    // duration, without refitting coefficients or introducing an absolute time.
    {
        const double coefficients[]{1e100,0,0,.125};
        const long double duration=3'000'001.L/3'000'000.L;
        std::array<long double,3> bound{};
        assert(motionkit::bound_polynomial_derivatives(coefficients,3,duration,bound));
        assert(bound[0]>=.375L*duration*duration && bound[1]>=.75L*duration && bound[2]>=.75L);
        const auto before=bound;
        assert(!motionkit::bound_polynomial_derivatives(nullptr,3,duration,bound) && bound==before);
        assert(!motionkit::bound_polynomial_derivatives(coefficients,3,-1,bound) && bound==before);
    }
    // 100 bytes at 1 Mbaud is 1 ms on the wire; the stated 500 Hz segment service is limiting.
    const robotkit::DeviceLink6 link{100, 1000000, 128, 500, 0};
    const auto window = robotkit::device_merge_window6(link);
    assert(window.below_ns == 2015749 && window.up_to_ns == 4031498);
    auto slow_link = link; slow_link.baud /= 4;
    assert(robotkit::device_merge_window6(slow_link).below_ns > window.below_ns);
    auto shallow_link = link; shallow_link.queue_capacity = 2;
    assert(robotkit::device_merge_window6(shallow_link).below_ns == 4000000);
    assert(robotkit::device_merge_window6({}).below_ns == 0);

    robotkit::ClockEstimator6 clock(1'000'000, 500'000);
    for (int i = 0; i < 8; ++i) {
        const auto host = 1'000'000'000ULL + i * 100'000'000ULL;
        const auto ticks = 50'000ULL + host / 1'000;
        clock.observe(host, host + 200'000, ticks + 100, ticks + 100);
    }
    assert(clock.may_commit());
    robotkit::ClockEstimator6 unsynced(1000000, 500000);

    rk_robot_runtime_blueprint blueprint{};
    blueprint.struct_size = sizeof(blueprint);
    blueprint.joint_count = 1;
    blueprint.joints[0].lower_limit = -10;
    blueprint.joints[0].upper_limit = 10;
    blueprint.joints[0].max_velocity = (blueprint.joints[0].limit_flags |= RK_LIMIT_VELOCITY, 10);
    blueprint.joints[0].max_acceleration = (blueprint.joints[0].limit_flags |= RK_LIMIT_ACCELERATION, 10);
    {
        auto model=std::make_unique<rk_robot_runtime_blueprint>(blueprint);
        model->joints[0].limit_flags|=RK_LIMIT_JERK;model->joints[0].max_jerk=10;
        std::vector<robotkit::TrajectorySegment> source(2);
        for(unsigned i=0;i<2;++i) {
            source[i].time_from_start_ns=i*1'000'000'000ULL;
            source[i].duration_ns=1'000'000'000;source[i].degree=2;source[i].joint_count=1;
        }
        source[1].coefficients[0].value[2]=.0625;
        auto compile=[&](bool unchecked,unsigned degree) {
            return robotkit::compile_device_segments6(source,900,false,2'000'000'000,
                clock,*model,1'000'000,40'000,degree,1e-5,{},std::nullopt,false,nullptr,{},std::nullopt,{},unchecked);
        };
        assert(!compile(false,2).ok);
        const auto piecewise=compile(true,2);
        if(!piecewise.ok)std::fprintf(stderr,"jerk-unchecked device fixture: %s\n",piecewise.error.c_str());
        assert(piecewise.ok);
        source[1].degree=3;source[1].coefficients[0].value[3]=1;
        model->joints[0].max_jerk=1;
        assert(compile(true,3).ok); // Explicitly unchecked, including polynomial interiors.
        assert(!compile(false,3).ok);
        source[1].duration_ns=1'000'000'001;
        const auto unchecked_full=compile(true,5);
        assert(unchecked_full.ok);
        assert(unchecked_full.segments.back().header.degree==3); // No checked C2 refit.
        model->joints[0].max_velocity=1;
        assert(!compile(true,3).ok); // Unchecked jerk cannot waive velocity.
        model->joints[0].max_velocity=10;model->joints[0].max_acceleration=1;
        assert(!compile(true,3).ok); // Nor acceleration.
        model->joints[0].max_acceleration=10;
        // TOPP-RA may end with a one-nanosecond acceleration phase. Main
        // scales it onto a device tick; a C2 merge with its one-second flat
        // neighbour would bow outside the geometry budget and must not run.
        source[1].duration_ns=1;source[1].degree=2;
        source[1].coefficients[0].value[3]=0;
        const auto unchecked_tick=compile(true,5);
        if(!unchecked_tick.ok)std::fprintf(stderr,"unchecked sub-tick fixture: %s\n",unchecked_tick.error.c_str());
        assert(unchecked_tick.ok && unchecked_tick.segments.size()==2);
        assert(unchecked_tick.segments.back().header.degree==2);
    }
    {
        // Captured published rapid: ceil(1.145673 ms) to 1.146 ms with
        // position/V/A pinned produced 88.795 m/s^3 against a 20 m/s^3 drive.
        // Publication lowering may relocate an interior boundary only within
        // the original continuous source budget, never relax that drive cap.
        auto model=std::make_unique<rk_robot_runtime_blueprint>(blueprint);
        model->joints[0].limit_flags|=RK_LIMIT_JERK;model->joints[0].max_jerk=20;
        std::vector<robotkit::TrajectorySegment> source;
        {auto &s=source.emplace_back();s.time_from_start_ns=0;s.duration_ns=1145673;
         s.degree=5;s.joint_count=1;const double values[]{2.500000054041773e-05,0.0,0.0,3.277521196143887,4.1181160611491416e-10,-2.2575153113624365e-07};
         std::copy_n(values,6,s.coefficients[0].value);}
        {auto &s=source.emplace_back();s.time_from_start_ns=1145673;s.duration_ns=234400628;
         s.degree=5;s.joint_count=1;const double values[]{2.500492918548269e-05,1.290589478400293e-05,0.011264902624049116,-2.174919581441012e-06,3.2880632615246975e-05,-0.0001779635396663185};
         std::copy_n(values,6,s.coefficients[0].value);}
        {auto &s=source.emplace_back();s.time_from_start_ns=235546301;s.duration_ns=1145673;
         s.degree=5;s.joint_count=1;const double values[]{0.0006469103167906515,0.005292555569236828,0.011251293092622097,-3.276754687752272,0.013131769509447094,0.059030513660353806};
         std::copy_n(values,6,s.coefficients[0].value);}
        {auto &s=source.emplace_back();s.time_from_start_ns=236691974;s.duration_ns=763308026;
         s.degree=5;s.joint_count=1;const double values[]{0.0006529836954094335,0.005305433377652681,-1.0870721902963498e-05,-2.416825272950048e-05,2.600627501760973e-05,-6.313434609922154e-06};
         std::copy_n(values,6,s.coefficients[0].value);}
        const auto fitted=robotkit::compile_device_segments6(source,901,false,2'000'000'000,
            clock,*model,1'000'000,40'000,5,2e-6);
        assert(fitted.ok && fitted.worst_position_error<=2e-6);
        assert(fitted.segments.front().header.t0_ticks==clock.map_host_ns(2'000'000'000));
        const robotkit::DeviceClockControls6 controls{60,10'000,.001,1'000'000};
        assert(robotkit::certify_device_clock6(fitted.segments,*model,1'000'000,40'000,controls).ok);
        // The source duration and terminal source position/V/A remain owned
        // by the original law. Only rounding to device ticks adds time.
        const auto &last=fitted.segments.back();
        assert(last.host_time_from_start_ns+last.host_duration_ns==1'000'000'000);
        assert(last.header.t0_ticks+last.header.duration_ticks-fitted.segments.front().header.t0_ticks>=1'000'000);
        // The same source with a motor shaft measured in radians. Its error
        // allocation follows the transmission; a numeric micrometre budget is
        // not silently interpreted as microradians on an unactuated follower.
        auto coupled=std::make_unique<rk_robot_runtime_blueprint>(*model);
        coupled->joint_count=2;coupled->joints[1]=coupled->joints[0];
        coupled->joints[1].lower_limit=-1e6;coupled->joints[1].upper_limit=1e6;
        coupled->joints[1].max_velocity=200;coupled->joints[1].max_acceleration=3000;
        coupled->joints[1].max_jerk=20000;
        coupled->coupling_count=1;coupled->couplings[0]={0,1,157.07963267948966,0};
        auto shaft_source=source;
        for(auto &row:shaft_source) {
            row.joint_count=2;
            for(unsigned k=0;k<=row.degree;++k)
                row.coefficients[1].value[k]=row.coefficients[0].value[k]*coupled->couplings[0].ratio;
        }
        const robotkit::DeviceActuator6 shaft[]{ {0,157.07963267948966,0,509.2958068847656} };
        const auto shaft_fit=robotkit::compile_device_segments6(shaft_source,903,false,2'000'000'000,
            clock,*coupled,1'000'000,40'000,5,2e-6,shaft);
        assert(shaft_fit.ok && shaft_fit.worst_position_error<=2e-6);
        assert(robotkit::certify_device_clock6(shaft_fit.segments,*coupled,1'000'000,40'000,controls,shaft).ok);
        // An authored jerk violation cannot be laundered through a smooth fit.
        auto invalid=source;invalid[0].coefficients[0].value[3]=10;
        assert(!robotkit::compile_device_segments6(invalid,902,false,2'000'000'000,
            clock,*model,1'000'000,40'000,5,2e-6).ok);
    }
    {
        // An axis that ramps to a cruise of exactly one step per device tick. Fitting its sub-tick phases to the
        // tick grid bows the speed past that rate, so the boundary moves until the wire keeps the strict cap.
        const double steps_per_unit=static_cast<double>(static_cast<float>(3200/6.283185307179586));
        const double ratio=1256.6370614359173,cruise=40'000/(ratio*steps_per_unit);
        auto model=std::make_unique<rk_robot_runtime_blueprint>(blueprint);
        model->joints[0].limit_flags|=RK_LIMIT_JERK;model->joints[0].max_velocity=cruise*(1+2e-8);
        model->joints[0].max_acceleration=5;model->joints[0].max_jerk=6540;
        const robotkit::DeviceActuator6 motor[]{ {0,ratio,0,steps_per_unit} };
        const auto ramp_to=[&](double speed) {
            const std::uint64_t durations[]{216'631,750'985'308,216'631,50'000'000};
            const double acceleration=speed/((durations[0]+durations[1])*1e-9);
            const double jerk=acceleration/(durations[0]*1e-9);
            const double accelerations[]{0,acceleration,acceleration,0},jerks[]{jerk,0,-jerk,0};
            std::vector<robotkit::TrajectorySegment> rows(4);
            double position=0,velocity=0;std::uint64_t start=0;
            for(unsigned i=0;i<4;++i) {
                auto &row=rows[i];auto &c=row.coefficients[0].value;const double seconds=durations[i]*1e-9;
                if(i==3)velocity=speed;
                row.time_from_start_ns=start;row.duration_ns=durations[i];row.joint_count=1;row.degree=3;
                c[0]=position;c[1]=velocity;c[2]=accelerations[i]/2;c[3]=jerks[i]/6;
                position+=((c[3]*seconds+c[2])*seconds+c[1])*seconds;
                velocity+=(jerks[i]*seconds/2+accelerations[i])*seconds;
                start+=durations[i];
            }
            return robotkit::compile_device_segments6(rows,904,false,2'000'000'000,
                clock,*model,1'000'000,40'000,5,2e-6,motor);
        };
        const auto cruising=ramp_to(cruise);
        if(!cruising.ok)std::fprintf(stderr,"step-rate cruise fixture: %s\n",cruising.error.c_str());
        assert(cruising.ok && cruising.worst_position_error<=2e-6);
        assert(!ramp_to(cruise*(1+1e-5)).ok); // A source over the step rate is never refitted into it.
    }
    // The same projection as endpoint feedback reconstructs Cartesian rows
    // from actual CoreXY motor coefficients, while preserving measured shafts.
    {
        auto corexy=std::make_unique<rk_robot_runtime_blueprint>(blueprint);
        corexy->joint_count=4;corexy->coupling_count=4;
        corexy->couplings[0]={0,2,1,0};corexy->couplings[1]={1,2,1,0};
        corexy->couplings[2]={0,3,1,0};corexy->couplings[3]={1,3,-1,0};
        const robotkit::DeviceActuator6 motors[]={{2,1},{3,1}};
        robotkit::DeviceFeedbackProjection6 projection;
        assert(projection.configure(*corexy,motors));
        const double actual[]={static_cast<double>(.3f),static_cast<double>(-.1f)};
        std::array<double,RK_MAX_JOINTS> rows{};
        std::array<long double,RK_MAX_JOINTS> magnitude{};
        assert(projection.derivative_row(actual,rows,magnitude));
        assert(std::abs(rows[0]-.5*(actual[0]+actual[1]))<1e-14);
        assert(std::abs(rows[1]-.5*(actual[0]-actual[1]))<1e-14);
        assert(rows[2]==actual[0] && rows[3]==actual[1]);
        for(unsigned j=0;j<4;++j)assert(magnitude[j]>=std::abs(rows[j]));
    }
    {
        auto model=std::make_unique<rk_robot_runtime_blueprint>(blueprint);
        model->joints[0].limit_flags|=RK_LIMIT_JERK;model->joints[0].max_jerk=79;
        auto& policy=model->clock_step_admission;
        policy.source_resolution_ns=1;policy.window_ns=4;
        policy.acceleration_step[0]=1e-6;policy.coefficient_acceleration_resolution[0]=2e-7;
        mk_limits claims{};claims.struct_size=sizeof(claims);claims.joint_count=1;
        assert(robotkit::internal::apply_clock_step_admission(*model,claims,1000));
        assert(claims.executor_time_resolution_ns==1000 && claims.jerk_clock_step_window_ns==4000);
        assert(claims.acceleration_step_allocation[0]==1e-6);
        assert(robotkit::internal::apply_clock_step_actuator(*model,0,claims,2,5));
        assert(std::abs(claims.acceleration_step_allocation[0]-5e-5)<1e-19 &&
            claims.acceleration_step_allocation[0]<=5e-5 && claims.jerk_clock_step_window_ns==4);
        std::vector<robotkit::TrajectorySegment> source(2);
        for(unsigned i=0;i<2;++i) {
            source[i].time_from_start_ns=i*100'000'000;
            source[i].duration_ns=100'000'000;source[i].joint_count=1;source[i].degree=2;
        }
        source[1].coefficients[0].value[2]=1e-7; // delta a=2e-7, within the allocated1e-6
        auto within=robotkit::compile_device_segments6(source,910,false,2'000'000'000,
            clock,*model,1'000'000,40'000,5,1e-6);
        assert(within.ok);
        source[1].coefficients[0].value[2]=1e-5; // below the coarse J*tick allowance, over physical allocation
        auto over=robotkit::compile_device_segments6(source,911,false,2'000'000'000,
            clock,*model,1'000'000,40'000,5,1e-6);
        assert(!over.ok && over.failure==robotkit::DeviceCompileFailure6::Limits);
        const robotkit::DeviceClockControls6 controls{60,10'000,.001,1'000'000};
        for(double terminal_acceleration:{2e-7,2e-5}) {
            robotkit::TrajectorySegment terminal{};terminal.joint_count=1;terminal.degree=2;
            terminal.duration_ns=1'000'000;
            terminal.coefficients[0].value[1]=-terminal_acceleration*.001;
            terminal.coefficients[0].value[2]=terminal_acceleration/2;
            const auto wire=robotkit::compile_device_segments6(std::span(&terminal,1),912,true,
                2'000'000'000,clock,*model,1'000'000,40'000,5,1e-6);
            assert(wire.ok);
            const auto certificate=robotkit::certify_device_clock6(wire.segments,*model,
                1'000'000,40'000,controls);
            assert(certificate.ok);
            assert(certificate.certified_final_rest==(terminal_acceleration<1e-6));
        }
    }
    robotkit::TrajectorySegment segment{};
    segment.time_from_start_ns = 0;
    segment.duration_ns = 1'000'000'000;
    segment.degree = 1;
    segment.joint_count = 1;
    segment.coefficients[0].value[1] = 1.0 / 3.0;
    auto accepted = robotkit::compile_device_segments6(
        std::span(&segment, 1), 7, true, 1'000'000'000ULL,
        clock, blueprint, 1'000'000, 40'000, 5, 1e-6);
    assert(accepted.ok && accepted.segments.size() == 1);
    assert(accepted.segments[0].header.t0_ticks == 1'050'000);
    assert(accepted.segments[0].header.duration_ticks == 1'000'000);
    {
        // A Held restart really starts at source clock zero. Missing and zero
        // are distinct, and changing the origin must not retime the source.
        const auto compile_at=[&](std::uint64_t origin) {
            return robotkit::compile_device_segments6(std::span(&segment,1),7,true,
                1'000'000'000ULL,clock,blueprint,1'000'000,40'000,5,1e-6,{},origin);
        };
        for(std::uint64_t origin : {std::uint64_t(0),(std::uint64_t(1)<<63)+1000}) {
            const auto shifted=compile_at(origin);
            assert(shifted.ok && shifted.segments.size()==accepted.segments.size());
            assert(shifted.segments[0].header.t0_ticks==origin);
            assert(shifted.segments[0].header.duration_ticks==accepted.segments[0].header.duration_ticks);
            const auto &a=shifted.segments[0].coefficients[0],&b=accepted.segments[0].coefficients[0];
            assert(a.base_steps==b.base_steps && a.c0==b.c0 && a.c1==b.c1 &&
                a.c2==b.c2 && a.c3==b.c3 && a.c4==b.c4 && a.c5==b.c5);
        }
        const auto overflow=compile_at(UINT64_MAX-500'000);
        assert(!overflow.ok && overflow.failure==robotkit::DeviceCompileFailure6::Overflow);
    }
    {
        // Prepared data must outlive changing caller buffers and the live
        // synchronization fit while an acknowledgment is in flight.
        auto model=std::make_unique<rk_robot_runtime_blueprint>(blueprint);
        model->channel_count=1;std::strcpy(model->channels[0].id,"test");model->channels[0].kind=RK_EVENT_DIGITAL;
        model->channels[0].safe_value.kind=RK_EVENT_DIGITAL;
        model->joints[0].limit_flags|=RK_LIMIT_JERK;model->joints[0].max_jerk=1000;
        robotkit::PlanRequest candidate{};candidate.plan_id=77;candidate.path_clock={60,0,900'000'000,.01};
        auto source=segment;source.degree=3;source.coefficients[0].value[1]=0;source.coefficients[0].value[3]=.01;
        candidate.segments.segments.push_back(source);
        rk_timed_event event{};event.time_ns=500'000'000;std::strcpy(event.channel,"test");
        event.value.kind=RK_EVENT_DIGITAL;event.value.digital=1;event.hold_policy=RK_EVENT_RESTORE_ON_RESUME;
        candidate.events.push_back(event);
        auto live_clock=clock;
        robotkit::DevicePublicationSettings6 snapshot(live_clock);
        snapshot.device.device_tick_hz=1'000'000;snapshot.device.step_tick_hz=40'000;
        snapshot.device.max_degree=5;snapshot.device.event_capacity=1;
        snapshot.host_epoch_ns=1'000'000'000;snapshot.owner_period_ns=1'000'000;
        snapshot.maximum_tick_rate_hz=1'000'000;
        snapshot.anchor_ticks=0;snapshot.target_error=1e-6;snapshot.baud=2'000'000;
        auto work=robotkit::prepare_device_publication6(candidate,*model,snapshot);
        assert(work.status==RK_OK && work.compiled.segments.front().header.t0_ticks==0);
        auto unchecked=candidate;unchecked.flags|=RK_PLAN_JERK_UNCHECKED;
        assert(robotkit::prepare_device_publication6(unchecked,*model,snapshot).status==RK_ERROR_INVALID_ARGUMENT);
        assert(work.events.size()==1 && work.events[0].path_ticks==500'000 && work.events[0].digital==1);
        assert(work.clock_window && work.clock_window->primary_until_ticks==900'000);
        const auto coefficient=work.compiled.segments[0].coefficients[0].c3;
        candidate.segments.segments[0].coefficients[0].value[3]=.02;
        candidate.events[0].value.digital=0;
        live_clock=robotkit::ClockEstimator6(1'000'000,500'000); // Live session no longer has a qualified fit.
        assert(!live_clock.may_commit() && snapshot.clock.may_commit());
        assert(work.compiled.segments[0].coefficients[0].c3==coefficient && work.events[0].digital==1);
        auto next=robotkit::prepare_device_publication6(candidate,*model,snapshot);
        assert(next.status==RK_OK && next.compiled.segments[0].coefficients[0].c3!=coefficient);
        assert(next.events[0].digital==0 && next.events[0].path_ticks==500'000);
        candidate.events[0].time_ns=1'000'000'001;
        assert(robotkit::prepare_device_publication6(candidate,*model,snapshot).status==RK_ERROR_INVALID_ARGUMENT);
    }
    {
        auto known=std::make_unique<rk_robot_runtime_blueprint>(blueprint);
        known->joints[0].limit_flags|=RK_LIMIT_JERK;known->joints[0].max_jerk=1000;
        const robotkit::DeviceClockControls6 controls{60,1000,.001,1'000'000};
        auto checked=robotkit::certify_device_clock6(accepted.segments,*known,1'000'000,40'000,controls);
        assert(checked.ok && checked.rows.size()==2);
        assert(!checked.certified_final_rest); // Authored flag on a moving line is insufficient.
        for(const auto &row:checked.rows) {
            const auto &c=row.certificate;
            assert(c.mapped.velocity<=c.physical.velocity);
            assert(c.mapped.acceleration+c.reserve.acceleration<=c.physical.acceleration);
            assert(c.mapped.jerk+c.reserve.jerk<=c.physical.jerk);
        }
        assert(!robotkit::certify_device_clock6(accepted.segments,blueprint,1'000'000,40'000,controls).ok);
        auto unknown_clock=controls;unknown_clock.maximum_tick_rate_hz=0;
        assert(!robotkit::certify_device_clock6(accepted.segments,*known,1'000'000,40'000,unknown_clock).ok);
        auto fast_clock=controls;fast_clock.maximum_tick_rate_hz=2'000'000;
        assert(!robotkit::certify_device_clock6(accepted.segments,*known,1'000'000,40'000,fast_clock).ok);
        auto missed_owner=controls;missed_owner.owner_period_ticks=1;
        auto refused=robotkit::certify_device_clock6(accepted.segments,*known,1'000'000,40'000,missed_owner);
        assert(!refused.ok && refused.failure==robotkit::DeviceCompileFailure6::Clock);
        auto static_rows=accepted.segments;
        for(auto &row:static_rows[0].coefficients)row.c1=0;
        const auto stationary=robotkit::certify_device_clock6(static_rows,blueprint,1'000'000,40'000,controls);
        assert(stationary.ok && stationary.certified_final_rest);
        auto jumping=static_rows;auto jump=jumping.back();
        jump.header.t0_ticks+=jump.header.duration_ticks;jump.coefficients[0].c0=.001f;
        jumping.push_back(jump);
        assert(!robotkit::certify_device_clock6(jumping,blueprint,1'000'000,40'000,controls).ok);
        auto genuine_rest=accepted.segments;genuine_rest[0].header.degree=5;
        genuine_rest[0].coefficients[0].c1=0;genuine_rest[0].coefficients[0].c3=1;
        genuine_rest[0].coefficients[0].c4=-1.5f;genuine_rest[0].coefficients[0].c5=.6f;
        assert(robotkit::certify_device_clock6(genuine_rest,*known,1'000'000,40'000,controls).certified_final_rest);
        auto malformed=accepted.segments;malformed[0].coefficients[0].c1=std::numeric_limits<float>::infinity();
        assert(!robotkit::certify_device_clock6(malformed,*known,1'000'000,40'000,controls).ok);
        // Both motor rows are checked, including a slower second drive.
        const robotkit::DeviceActuator6 drives[]={{0,1,0,1000},{0,1,0,1000,1000}};
        auto duplicate=accepted.segments;auto second=duplicate[0].coefficients[0];second.actuator=1;
        duplicate[0].coefficients.push_back(second);duplicate[0].header.actuator_count=2;
        refused=robotkit::certify_device_clock6(duplicate,*known,1'000'000,40'000,controls,drives);
        assert(!refused.ok && refused.rows.back().actuator && refused.rows.back().index==1);
    }
    {
        // CoreXY rounding can pass a check of the rounded Cartesian source
        // yet fail the actual X reconstructed from transmitted motor rows.
        auto model=std::make_unique<rk_robot_runtime_blueprint>(blueprint);
        model->joint_count=4;model->coupling_count=4;
        model->couplings[0]={0,2,1,0};model->couplings[1]={1,2,1,0};
        model->couplings[2]={0,3,1,0};model->couplings[3]={1,3,-1,0};
        for(unsigned j=0;j<4;++j) {
            model->joints[j]=blueprint.joints[0];
            model->joints[j].limit_flags|=RK_LIMIT_JERK;
            model->joints[j].max_acceleration=100;model->joints[j].max_jerk=1000;
        }
        auto source=segment;source.joint_count=4;
        source.coefficients[0].value[1]=.1;source.coefficients[1].value[1]=.2;
        source.coefficients[2].value[1]=.1+.2;source.coefficients[3].value[1]=.1-.2;
        const robotkit::DeviceActuator6 motors[]={{2,1,0,1000},{3,1,0,1000}};
        motionkit::PathClockRateFilter filter(60,1'000'000);
        const double naive=static_cast<double>(.1f);
        const double actual=.5*(static_cast<double>(.3f)+static_cast<double>(-.1f));
        model->joints[0].max_jerk=static_cast<double>(filter.derivativeBounds().second*(naive+actual)/2/.999L);
        assert(motionkit::certifyPathClockRow({naive,0,0},{10,100,model->joints[0].max_jerk},filter,
            {.1L,model->joints[0].max_jerk*.001L}).accepted());
        auto compiled=robotkit::compile_device_segments6(std::span(&source,1),7,false,
            1'000'000'000ULL,clock,*model,1'000'000,40'000,5,1e-6,motors);
        assert(compiled.ok);
        const robotkit::DeviceClockControls6 controls{60,1000,.001,1'000'000};
        const auto checked=robotkit::certify_device_clock6(compiled.segments,*model,1'000'000,40'000,controls,motors);
        assert(!checked.ok && !checked.rows.empty() && !checked.rows.back().actuator && checked.rows.back().index==0);
        assert(checked.rows.back().certificate.refusal==motionkit::PathClockRowRefusal::Jerk);
    }

    // Session calibration must preserve the same scale as integer-base
    // compilation, including long rotary coordinates and non-binary32 ratios.
    {
        auto model=std::make_unique<rk_robot_runtime_blueprint>(blueprint);
        model->joints[0].lower_limit=-2e6;model->joints[0].upper_limit=2e6;
        auto stationary=segment;stationary.degree=0;
        stationary.coefficients[0].value[0]=1e6+.000123456789;
        const double steps=3200/(2*std::acos(-1.0));
        const double ratio=std::acos(-1.0)/3;
        const robotkit::DeviceActuator6 rotary{0,1,0,steps};
        auto compiled=robotkit::compile_device_segments6(std::span(&stationary,1),7,true,
            1'000'000'000ULL,clock,*model,1'000'000,40'000,5,1e-8,std::span(&rotary,1));
        assert(compiled.ok);
        robotkit::device_wire6::SessionBegin6 session{};
        session.steps_per_unit[0]=steps;session.actuator_ratio[0]=ratio;
        std::vector<std::uint8_t> bytes(session.SIZE);
        assert(robotkit::device_wire6::encode(session,bytes));
        robotkit::device_wire6::SessionBegin6 decoded{};
        assert(robotkit::device_wire6::decode(bytes,decoded));
        const auto actual=robotkit::wire_position(compiled.segments[0].coefficients[0],0,0,
            decoded.steps_per_unit[0]);
        std::fprintf(stderr,"DEVICE_CALIBRATION origin=%.17g scale=%.17g wireScale=%.17g discrepancy=%.17g\n",
            stationary.coefficients[0].value[0],steps,static_cast<double>(decoded.steps_per_unit[0]),
            actual-stationary.coefficients[0].value[0]);
        assert(std::abs(actual-stationary.coefficients[0].value[0])<1e-8);
        assert(decoded.steps_per_unit[0]==steps && decoded.actuator_ratio[0]==ratio);
    }
    // A known drive jerk rating survives coefficient/device-clock compilation.
    auto jerk_segment=segment;
    jerk_segment.degree=3;
    jerk_segment.coefficients[0].value[1]=0;
    jerk_segment.coefficients[0].value[3]=.125; // constant jerk .75
    auto jerk_blueprint=blueprint;
    jerk_blueprint.joints[0].limit_flags|=RK_LIMIT_JERK;
    jerk_blueprint.joints[0].max_jerk=.5;
    auto jerk_refused=robotkit::compile_device_segments6(std::span(&jerk_segment,1),
        7,false,1'000'000'000ULL,clock,jerk_blueprint,1'000'000,40'000,5,1e-6);
    assert(!jerk_refused.ok && jerk_refused.failure==robotkit::DeviceCompileFailure6::Limits);
    jerk_blueprint.joints[0].max_jerk=1;
    auto jerk_accepted=robotkit::compile_device_segments6(std::span(&jerk_segment,1),
        7,false,1'000'000'000ULL,clock,jerk_blueprint,1'000'000,40'000,5,1e-6);
    assert(jerk_accepted.ok);
    // Captured serial restart: integer-ns source reconstruction differs from
    // the executed fractional-tick rest by 7.7 pm. Preserve that reference,
    // prove the correction against the original source, and keep V/A at rest.
    {
        auto rest_start=jerk_segment;
        rest_start.duration_ns=500'000'000;
        rest_start.coefficients[0].value[0]=0.009033848906540478;
        rest_start.coefficients[0].value[3]=0.006467616651207209;
        const double held[]{0.009033848914268878};
        const robotkit::DeviceActuator6 motor{0,1,0,1e6};
        auto compile=[&](double allowance) {
            return robotkit::compile_device_segments6(std::span(&rest_start,1),
                81,false,1'000'000'000ULL,clock,jerk_blueprint,1'000'000,40'000,5,
                allowance,std::span(&motor,1),std::nullopt,false,nullptr,{},1.0,held);
        };
        auto restart=compile(1e-7);
        assert(restart.ok && restart.segments.size()==1);
        const auto &row=restart.segments[0].coefficients[0];
        const auto q=static_cast<double>(row.base_steps)/motor.steps_per_unit+row.c0;
        assert(std::abs(q-held[0])<1e-14 && row.c1==0 && row.c2==0);
        const float c[]{row.c0,row.c1,row.c2,row.c3,row.c4,row.c5};
        assert(robotkit::internal::clock_wire_error6(rest_start.coefficients[0].value,3,
            c,5,.5,.5,static_cast<double>(row.base_steps)/motor.steps_per_unit,1,0)<=1e-7);
        assert(!compile(0).ok); // No extra geometry allowance for the correction.
    }
    // A retained CoreXY motor reference reconstructs leaders and preserves
    // both transmitted motor starts through the same bounded correction.
    {
        auto corexy=std::make_unique<rk_robot_runtime_blueprint>(blueprint);
        corexy->joint_count=4;corexy->coupling_count=4;
        corexy->couplings[0]={0,2,1,0};corexy->couplings[1]={1,2,1,0};
        corexy->couplings[2]={0,3,1,0};corexy->couplings[3]={1,3,-1,0};
        for(unsigned j=0;j<4;++j) {
            corexy->joints[j]=blueprint.joints[0];
            corexy->joints[j].limit_flags|=RK_LIMIT_JERK;
            corexy->joints[j].max_jerk=1;
        }
        const robotkit::DeviceActuator6 motors[]={{2,1,0,1e6},{3,1,0,1e6}};
        robotkit::TrajectorySegment start{};
        start.joint_count=4;start.degree=3;start.duration_ns=500'000'000;
        const double origin[]{.009,.002,.011,.007},third[]{.01,.015,.025,-.005};
        for(unsigned j=0;j<4;++j) {
            start.coefficients[j].value[0]=origin[j];start.coefficients[j].value[3]=third[j];
        }
        double held[]{0,0,.011+7.7e-12,.007-3.1e-12};
        const double motor_origins[]{held[2],held[3]};
        robotkit::DeviceFeedbackProjection6 projection;
        assert(projection.configure(*corexy,motors));
        double velocity[RK_MAX_JOINTS]{};
        projection.apply(held,velocity);
        auto restart=robotkit::compile_device_segments6(std::span(&start,1),82,false,
            1'000'000'000ULL,clock,*corexy,1'000'000,40'000,5,1e-7,motors,
            std::nullopt,false,nullptr,{},1.0,held);
        assert(restart.ok && restart.segments.size()==1);
        for(unsigned a=0;a<2;++a) {
            const auto &row=restart.segments[0].coefficients[a];
            const auto q=static_cast<double>(row.base_steps)/motors[a].steps_per_unit+row.c0;
            assert(std::abs(q-motor_origins[a])<2e-15 && row.c1==0 && row.c2==0);
        }
    }
    // Separate sub-tick moving phases cannot form an executable publication.
    // Never invent one device tick for EACH of those source phases.
    auto tiny = segment;
    tiny.duration_ns = 100;
    tiny.coefficients[0].value[1] = 0.025;
    auto next_tiny = tiny;
    next_tiny.time_from_start_ns = tiny.duration_ns;
    next_tiny.coefficients[0].value[0] = 0.025 * tiny.duration_ns / 1e9;
    const robotkit::TrajectorySegment sub_ticks[] = {tiny, next_tiny};
    auto sub_tick_plan = robotkit::compile_device_segments6(
        sub_ticks, 8, false, 1'000'000'000ULL,
        clock, blueprint, 1'000'000, 40'000, 5, 1e-6);
    assert(!sub_tick_plan.ok && sub_tick_plan.failure==robotkit::DeviceCompileFailure6::Clock);
    {
        // Production final-window reproducer: a one-nanosecond coast before
        // jerk-limited braking. Stretching that coast alone to one microsecond
        // creates a 0.00999 m/s velocity jump. Coalesce it before tick rounding,
        // continuously certifying the same source and original drive limits.
        robotkit::TrajectorySegment stop[4]{};
        const uint64_t widths[]{1,52'382'273,119'359'759,52'382'273};
        const double rows[][4]{
            {.03891187846528016,.0099999999975,0,0},
            {.03891187847528016,.0099999999975,0,-.18526262479668848},
            {.039409073065141714,.008474972245793171,-.02911343216639011,0},
            {.04000587185999251,.001525027751706828,-.02911343216639011,.18526262479668848}};
        uint64_t start=0;
        for(unsigned i=0;i<4;++i) {
            stop[i].time_from_start_ns=start;stop[i].duration_ns=widths[i];start+=widths[i];
            stop[i].joint_count=1;stop[i].degree=i==0?1:3;
            std::copy_n(rows[i],4,stop[i].coefficients[0].value);
        }
        auto claims=jerk_blueprint;claims.joints[0].lower_limit=-1;claims.joints[0].upper_limit=1;
        claims.joints[0].max_velocity=.1;claims.joints[0].max_acceleration=.4;claims.joints[0].max_jerk=10;
        const auto compiled=robotkit::compile_device_segments6(stop,81,true,1'000'000'000ULL,
            clock,claims,1'000'000,40'000,5,1e-6);
        if(!compiled.ok)std::fprintf(stderr,"SUBTICK_STOP refusal=%s\n",compiled.error.c_str());
        assert(compiled.ok && compiled.segments.size()==3);
        uint64_t covered=0;
        for(const auto &row:compiled.segments) {
            assert(row.header.degree<=5 && row.host_duration_ns>=1000);
            covered+=row.host_duration_ns;
        }
        assert(covered==start && compiled.worst_position_error<=1e-6);
        const auto exact=robotkit::compile_device_segments6(stop,83,true,1'000'000'000ULL,
            clock,claims,1'000'000,40'000,5,0);
        assert(!exact.ok && exact.failure==robotkit::DeviceCompileFailure6::Precision);
        // A declared stationary row needs no manufactured positive drive cap
        // merely because another joint's sub-tick phase needs coalescing.
        claims.joint_count=2;claims.joints[1]=claims.joints[0];
        claims.joints[1].max_velocity=claims.joints[1].max_acceleration=claims.joints[1].max_jerk=0;
        for(auto &row:stop) {row.joint_count=2;row.coefficients[1].value[0]=.125;}
        const auto fixed=robotkit::compile_device_segments6(stop,82,true,1'000'000'000ULL,
            clock,claims,1'000'000,40'000,5,1e-6);
        assert(fixed.ok && fixed.segments.size()==3);
        for(const auto &row:fixed.segments) {
            assert(row.coefficients[1].c0==.125f);
            assert(row.coefficients[1].c1==0 && row.coefficients[1].c2==0 && row.coefficients[1].c3==0 &&
                row.coefficients[1].c4==0 && row.coefficients[1].c5==0);
        }
        auto constant=stop[0],neighbour=stop[1];
        constant.joint_count=neighbour.joint_count=1;constant.degree=neighbour.degree=0;
        constant.coefficients[0].value[0]=neighbour.coefficients[0].value[0]=.125;
        const robotkit::TrajectorySegment holds[]{constant,neighbour};
        claims.joint_count=1;claims.joints[0]=claims.joints[1];
        const auto exact_hold=robotkit::compile_device_segments6(holds,84,true,1'000'000'000ULL,
            clock,claims,1'000'000,40'000,5,0);
        assert(exact_hold.ok && exact_hold.segments.size()==1 && exact_hold.worst_position_error==0);
    }

    // Captured CoreXY motor row: ceil adds 893 ns to a phase and produces
    // >10 microradians of real deviation. The nearest tick adds only -107 ns.
    // Synthetic test ceilings retain the original 10-microradian allocation.
    {
        constexpr double coefficients[][4]{
            {4.71238898038469,0,0,-14898.202728582606},
            {4.353114452114654,-37.306413520607144,-1291.2767090517054,14898.202728582606},
            {2.556741809400423,-74.61282713564137,0,0},
            {2.155647201436725,-74.61282713564135,-1.6607455740406637e-5,14898.202728582606},
            {.359274543496265,-37.306414574649786,1291.2767256591605,-14898.202728582606}
        };
        std::vector<robotkit::TrajectorySegment> source;
        uint64_t time=0;
        for(unsigned i=0;i<5;++i) {
            robotkit::TrajectorySegment row{};row.time_from_start_ns=time;
            row.duration_ns=i==2?5'375'679:28'891'107;row.degree=3;row.joint_count=1;
            std::copy_n(coefficients[i],4,row.coefficients[0].value);
            source.push_back(row);time+=row.duration_ns;
        }
        auto claims=blueprint;claims.joints[0].max_velocity=80;
        claims.joints[0].max_acceleration=3000;claims.joints[0].max_jerk=90000;
        claims.joints[0].limit_flags|=RK_LIMIT_JERK;
        robotkit::DeviceActuator6 motor;motor.steps_per_unit=509.29580688476562;
        const auto compiled=robotkit::compile_device_segments6(source,85,true,1'000'000'000ULL,
            clock,claims,1'000'000,40'000,5,1e-5,std::span(&motor,1),{},false,nullptr,{},1.0);
        assert(compiled.ok && compiled.segments.size()==5 && compiled.worst_position_error<=1e-5);
        assert(compiled.segments.front().header.duration_ticks==28'891);
        auto invalid=claims;invalid.joints[0].max_velocity=70;
        const auto refused=robotkit::compile_device_segments6(source,86,true,1'000'000'000ULL,
            clock,invalid,1'000'000,40'000,5,1e-5,std::span(&motor,1),{},false,nullptr,{},1.0);
        assert(!refused.ok);
    }

    // A cancellation-heavy real CoreXY conversion must be judged against a
    // continuous bound of the actual binary32 evaluator, not a loose root hull.
    {
        const double source[]{.25295693456740925,37.30641195513851,1833.9991818633748,-30053.392361620736,0,0};
        const float wire[]{-.0003339785907883197f,37.30641174316406f,1833.9991455078125f,
            -30089.89453125f,2644.13232421875f,-51060.703125f};
        const double base=.253290913170993,h=.020341566,T=.020342;
        const auto bound=robotkit::internal::clock_wire_error6(source,3,wire,5,h,T,base,1,0);
        assert(bound<1e-5);
        for(unsigned i=0;i<=100000;++i) {
            const auto tau=static_cast<float>(T*i/100000);float actual=wire[5];
            for(int k=4;k>=0;--k)actual=actual*tau+wire[k];
            const long double host=static_cast<long double>(h)*i/100000;
            const auto reference=((source[3]*host+source[2])*host+source[1])*host+source[0];
            assert(std::abs(base+static_cast<double>(actual)-reference)<=bound);
        }
        // Exercise the executor's integer-to-float conversions and division,
        // including elapsed counters and clock rates above float's exact range.
        for(std::uint64_t hz:{1'000'000ULL,2'000'000'001ULL}) {
            const double coefficients[]{0,0,0,0,0,1};const float values[]{0,0,0,0,0,1};
            const std::uint64_t ticks=hz+hz/3+17;
            const double duration=static_cast<double>(ticks)/hz;
            const auto enclosure=robotkit::internal::clock_wire_error6(coefficients,5,values,5,
                duration,duration,0,1,0);
            for(unsigned i=0;i<=10000;++i) {
                const auto elapsed=ticks*i/10000;
                const float tau=static_cast<float>(elapsed)/static_cast<float>(hz);
                float actual=values[5];for(int k=4;k>=0;--k)actual=actual*tau+values[k];
                const long double time=static_cast<long double>(elapsed)/hz;
                assert(std::abs(static_cast<long double>(actual)-std::pow(time,5))<=enclosure);
            }
        }
        // A small final value cannot hide overflow in a Horner intermediate.
        const double zero[6]{};const float overflow[]{0,0,0,0,3e38f,3e38f};
        assert(!std::isfinite(robotkit::internal::clock_wire_error6(zero,5,overflow,5,.5,.5,0,1,0)));
    }

    // Different tick-rounded durations must retain one C2 seam. Independent
    // duration scaling used to refuse even this exactly straight source when
    // jerk is claimed. Clock drift must not change endpoint derivative owners.
    {
        auto claims=blueprint;auto &joint=claims.joints[0];
        joint.limit_flags|=RK_LIMIT_JERK;joint.max_jerk=10;
        for(int drift:{0,2000,-2000}) {
            robotkit::ClockEstimator6 fitted(1'000'000,500'000);
            for(unsigned i=0;i<8;++i) {
                const auto host=1'000'000'000ULL+i*100'000'000ULL;
                const auto ticks=50'000ULL+static_cast<std::uint64_t>(std::llround(
                    (host+100'000)*.001*(1+drift*1e-6)));
                fitted.observe(host,host+200'000,ticks,ticks);
            }
            assert(fitted.may_commit());
            for(unsigned duration:{20'000'000U,20'001'400U,19'999'400U}) {
                robotkit::TrajectorySegment rows[2]{};
                for(unsigned i=0;i<2;++i) {
                    rows[i].degree=2;rows[i].joint_count=1;
                    rows[i].time_from_start_ns=static_cast<std::uint64_t>(duration)*i;
                    rows[i].duration_ns=i?20'000'400:duration;
                    rows[i].coefficients[0].value[0]=.01*duration*1e-9*i;
                    rows[i].coefficients[0].value[1]=.01;
                }
                const auto result=robotkit::compile_device_segments6(rows,85,false,2'000'000'000ULL,
                    fitted,claims,1'000'000,40'000,5,1e-6);
                assert(result.ok && result.segments.size()==2);
                assert(result.worst_position_error<=1e-6);
                for(const auto &row:result.segments)assert(std::abs(row.coefficients[0].c1-.01/(1+std::max(0,drift)*1e-6))<1e-9);
                assert(result.segments[1].header.t0_ticks==result.segments[0].header.t0_ticks+
                    result.segments[0].header.duration_ticks);
                if(drift==2000) {
                    // No extra approximation or jerk allowance is granted.
                    const auto exact=robotkit::compile_device_segments6(rows,85,false,2'000'000'000ULL,
                        fitted,claims,1'000'000,40'000,5,0);
                    assert(!exact.ok);
                    auto strict=claims;strict.joints[0].max_jerk=1e-6;
                    const auto limited=robotkit::compile_device_segments6(rows,85,false,2'000'000'000ULL,
                        fitted,strict,1'000'000,40'000,5,1e-6);
                    assert(!limited.ok && limited.failure==robotkit::DeviceCompileFailure6::Limits);
                    // A later synchronization fit cannot retime an already
                    // admitted continuous source's derivatives or durations.
                    const auto retained=robotkit::compile_device_segments6(rows,85,false,2'000'000'000ULL,
                        fitted,claims,1'000'000,40'000,5,1e-6,{},std::nullopt,false,nullptr,{},1.0);
                    assert(retained.ok);
                    assert(retained.segments[0].header.duration_ticks==(duration+999)/1000);
                    assert(std::abs(retained.segments[0].coefficients[0].c1-.01)<1e-9);
                }
            }
        }
    }

    // A non-integral duration must round up, including continuations, so a
    // trajectory at the speed ceiling cannot be accelerated by tick rounding.
    auto ceiling_blueprint = blueprint;
    ceiling_blueprint.joints[0].max_velocity = 0.025;
    auto ceiling_segment = segment;
    ceiling_segment.duration_ns = 20'000'400;
    ceiling_segment.coefficients[0].value[1] = 0.025;
    auto continuation = ceiling_segment;
    continuation.time_from_start_ns = ceiling_segment.duration_ns;
    continuation.coefficients[0].value[0] = 0.025 * ceiling_segment.duration_ns / 1e9;
    const robotkit::TrajectorySegment ceiling_segments[] = {ceiling_segment, continuation};
    auto ceiling_plan = robotkit::compile_device_segments6(
        ceiling_segments, 8, false, 1'000'000'000ULL,
        clock, ceiling_blueprint, 1'000'000, 40'000, 5, 1e-6);
    assert(ceiling_plan.ok && ceiling_plan.segments.size() == 2);
    assert(ceiling_plan.segments[0].header.duration_ticks == 20'001);
    assert(ceiling_plan.segments[1].header.t0_ticks ==
        ceiling_plan.segments[0].header.t0_ticks + ceiling_plan.segments[0].header.duration_ticks);
    assert(ceiling_plan.segments[1].coefficients[0].c1 <= 0.025);
    auto minimal_line = robotkit::compile_device_segments6(
        std::span(&segment, 1), 7, true, 1'000'000'000ULL,
        clock, blueprint, 1'000'000, 40'000, 1, 1e-6);
    assert(minimal_line.ok && minimal_line.segments.size() == 10);
    assert(minimal_line.segments[0].header.duration_ticks == 100'000);
    assert(!minimal_line.segments[0].header.ends_at_rest);
    assert(minimal_line.segments.back().header.ends_at_rest);
    auto rejected = robotkit::compile_device_segments6(
        std::span(&segment, 1), 7, true, 1'000'000'000ULL,
        clock, blueprint, 1'000'000, 40'000, 5, 0.0);
    assert(!rejected.ok);
    // The switch is inside physical guide room beyond the normal soft limit.
    auto home_segment = segment;
    home_segment.coefficients[0].value[0] = 10.05;
    home_segment.coefficients[0].value[1] = 0.0;
    blueprint.joint_overtravel[0] = 0.1;
    auto ordinary_overtravel = robotkit::compile_device_segments6(
        std::span(&home_segment, 1), 8, true, 1'000'000'000ULL,
        clock, blueprint, 1'000'000, 40'000, 5, 1e-6);
    assert(!ordinary_overtravel.ok);
    auto home_overtravel = robotkit::compile_device_segments6(
        std::span(&home_segment, 1), 8, true, 1'000'000'000ULL,
        clock, blueprint, 1'000'000, 40'000, 5, 1e-6, {}, std::nullopt, true);
    assert(home_overtravel.ok);
    home_segment.coefficients[0].value[0] = 10.15;
    auto beyond_stop = robotkit::compile_device_segments6(
        std::span(&home_segment, 1), 8, true, 1'000'000'000ULL,
        clock, blueprint, 1'000'000, 40'000, 5, 1e-6, {}, std::nullopt, true);
    assert(!beyond_stop.ok);
    blueprint.joint_overtravel[0] = 0.0;
    // A stepper homed onto its limit rests just beyond it: a plan may start there within its start
    // tolerance, with the bound reaching the start and no further.
    auto resting = segment;
    resting.coefficients[0].value[0] = 10.002;
    resting.coefficients[0].value[1] = 0.0;
    auto strict = robotkit::compile_device_segments6(
        std::span(&resting, 1), 9, true, 1'000'000'000ULL,
        clock, blueprint, 1'000'000, 40'000, 5, 1e-6);
    assert(!strict.ok);
    const double start_tolerance[robotkit::device_wire6::MAX_ACTUATORS] = {0.005};
    auto admitted = robotkit::compile_device_segments6(
        std::span(&resting, 1), 9, true, 1'000'000'000ULL,
        clock, blueprint, 1'000'000, 40'000, 5, 1e-6, {}, std::nullopt, false, start_tolerance);
    assert(admitted.ok);
    resting.coefficients[0].value[0] = 10.02;
    auto too_far = robotkit::compile_device_segments6(
        std::span(&resting, 1), 9, true, 1'000'000'000ULL,
        clock, blueprint, 1'000'000, 40'000, 5, 1e-6, {}, std::nullopt, false, start_tolerance);
    assert(!too_far.ok);
    segment.degree = 6;
    auto degree = robotkit::compile_device_segments6(
        std::span(&segment, 1), 7, true, 1'000'000'000ULL,
        clock, blueprint, 1'000'000, 40'000, 5, 1e-6);
    assert(!degree.ok);
    segment.degree = 1;
    segment.coefficients[0].value[0] = 0.01;
    segment.coefficients[0].value[1] = 0.002;
    robotkit::DeviceActuator6 first{0, 2.0, 0.005, 400'000.0};
    robotkit::DeviceActuator6 second{0, 4.0, 0.005, 400'000.0};
    const robotkit::DeviceActuator6 layout[] = {first, second};
    auto transmitted = robotkit::compile_device_segments6(
        std::span(&segment, 1), 8, true, 1'000'000'000ULL,
        clock, blueprint, 1'000'000, 40'000, 5, 1e-6, layout);
    assert(transmitted.ok && transmitted.segments[0].coefficients.size() == 2);
    // The whole steps go as an integer base: 0.01 m at 400,000 steps a metre is 4,000 steps, and the float keeps the rest.
    assert(transmitted.segments[0].coefficients[0].base_steps == 4'000 &&
        std::abs(transmitted.segments[0].coefficients[0].c0) < 1e-7f);
    assert(std::abs(robotkit::wire_position(transmitted.segments[0].coefficients[0], 1, 0.0f, 400'000.0) - 0.01) < 1e-12);
    assert(std::abs(robotkit::wire_position(transmitted.segments[0].coefficients[1], 1, 0.0f, 400'000.0) - 0.02) < 1e-12);
    assert(std::abs(transmitted.segments[0].coefficients[1].c1 - 0.008f) < 1e-7);
    second.min_step_ticks = 1'000;
    const robotkit::DeviceActuator6 slow[] = {first, second};
    auto rate_rejected = robotkit::compile_device_segments6(
        std::span(&segment, 1), 8, true, 1'000'000'000ULL,
        clock, blueprint, 1'000'000, 40'000, 5, 1e-6, slow);
    assert(!rate_rejected.ok);
    blueprint.joint_count = 2;
    blueprint.joints[1].lower_limit = -10;
    blueprint.joints[1].upper_limit = 10;
    blueprint.joints[1].max_velocity = (blueprint.joints[1].limit_flags |= RK_LIMIT_VELOCITY, 10);
    blueprint.joints[1].max_acceleration = (blueprint.joints[1].limit_flags |= RK_LIMIT_ACCELERATION, 10);
    blueprint.coupling_count = 1;
    blueprint.couplings[0] = {0, 1, 2.0, 0.1};
    segment.joint_count = 2;
    segment.coefficients[1].value[0] = 0.12;
    segment.coefficients[1].value[1] = 0.004;
    auto coupled = robotkit::compile_device_segments6(
        std::span(&segment, 1), 9, true, 1'000'000'000ULL,
        clock, blueprint, 1'000'000, 40'000, 5, 1e-6);
    assert(coupled.ok);
    segment.coefficients[1].value[0] = 0.1200005;
    auto derived = robotkit::compile_device_segments6(
        std::span(&segment, 1), 9, true, 1'000'000'000ULL,
        clock, blueprint, 1'000'000, 40'000, 5, 1e-6);
    assert(derived.ok);
    assert(derived.segments[0].coefficients[1].c0 ==
        coupled.segments[0].coefficients[1].c0);
    // Coefficients have degree-dependent units: a large fifth coefficient on
    // a short segment can be negligible, while a small one on a long span is not.
    auto short_coupled = segment;
    short_coupled.duration_ns = 1'000'000;
    short_coupled.degree = 5;
    short_coupled.coefficients[1].value[0] = 0.12;
    short_coupled.coefficients[1].value[5] = 1e-4;
    auto short_identity = robotkit::compile_device_segments6(
        std::span(&short_coupled, 1), 9, true, 1'000'000'000ULL,
        clock, blueprint, 1'000'000, 40'000, 5, 1e-6);
    assert(short_identity.ok);
    auto long_coupled = short_coupled;
    long_coupled.duration_ns = 10'000'000'000ULL;
    long_coupled.coefficients[1].value[5] = 1e-8;
    auto long_identity = robotkit::compile_device_segments6(
        std::span(&long_coupled, 1), 9, true, 1'000'000'000ULL,
        clock, blueprint, 1'000'000, 40'000, 5, 1e-6);
    assert(!long_identity.ok && long_identity.failure == robotkit::DeviceCompileFailure6::Coupling);
    auto fast_coupled = short_coupled;
    fast_coupled.duration_ns = 1;
    fast_coupled.coefficients[1].value[5] = 1e30;
    auto fast_identity = robotkit::compile_device_segments6(
        std::span(&fast_coupled, 1), 9, true, 1'000'000'000ULL,
        clock, blueprint, 1'000'000, 40'000, 5, 1e-6);
    assert(!fast_identity.ok && fast_identity.failure == robotkit::DeviceCompileFailure6::Coupling);
    segment.coefficients[1].value[0] = 0.13;
    auto inconsistent = robotkit::compile_device_segments6(
        std::span(&segment, 1), 9, true, 1'000'000'000ULL,
        clock, blueprint, 1'000'000, 40'000, 5, 1e-6);
    assert(!inconsistent.ok && inconsistent.error == "coupled follower trajectory mismatch");
    assert(inconsistent.failure == robotkit::DeviceCompileFailure6::Coupling && !inconsistent.retried_without_merge);
    // A follower with two leaders: 2 a - 3 b + 0.1 + 0.05.
    blueprint.joint_count = 3;
    blueprint.joints[2] = blueprint.joints[1];
    blueprint.coupling_count = 2;
    blueprint.couplings[0] = {0, 2, 2.0, 0.1};
    blueprint.couplings[1] = {1, 2, -3.0, 0.05};
    segment.joint_count = 3;
    segment.coefficients[1].value[0] = -0.02;
    segment.coefficients[1].value[1] = 0.001;
    segment.coefficients[2].value[0] = 2.0 * 0.01 + 0.1 + -3.0 * -0.02 + 0.05;
    segment.coefficients[2].value[1] = 2.0 * 0.002 + -3.0 * 0.001;
    auto summed = robotkit::compile_device_segments6(
        std::span(&segment, 1), 10, true, 1'000'000'000ULL,
        clock, blueprint, 1'000'000, 40'000, 5, 1e-6);
    assert(summed.ok);
    segment.coefficients[2].value[1] += 0.001;
    auto unsummed = robotkit::compile_device_segments6(
        std::span(&segment, 1), 10, true, 1'000'000'000ULL,
        clock, blueprint, 1'000'000, 40'000, 5, 1e-6);
    assert(!unsummed.ok && unsummed.error == "coupled follower trajectory mismatch");
    blueprint.coupling_count = 0;
    blueprint.joint_count = 1;
    blueprint.owner_period_ns = 10'000'000;
    robotkit::TrajectorySegment curved{};
    curved.duration_ns = 100'000'000;
    curved.degree = 2;
    curved.joint_count = 1;
    curved.coefficients[0].value[2] = 0.5;
    auto lowered = robotkit::compile_device_segments6(std::span(&curved, 1), 9, true,
        1'000'000'000ULL, clock, blueprint, 1'000'000, 40'000, 1, 1e-4);
    assert(lowered.ok && lowered.segments.size() == 10);
    for (const auto &piece : lowered.segments) assert(piece.header.degree == 1);
    // Float coefficients can separate a continuous motor seam by over 1 microradian,
    // while both pieces remain within the deployment's declared conversion error.
    blueprint.joints[0].lower_limit = -30;
    blueprint.joints[0].upper_limit = 30;
    robotkit::TrajectorySegment joined[2]{};
    for (auto &piece : joined) {
        piece.joint_count = 1; piece.degree = 1; piece.duration_ns = 1'000'000'000;
        piece.coefficients[0].value[1] = 0.1;
    }
    joined[0].coefficients[0].value[0] = 20.000001;
    joined[1].time_from_start_ns = 1'000'000'000;
    joined[1].coefficients[0].value[0] = 20.100001;
    const double rounded_gap = std::abs(static_cast<double>(static_cast<float>(20.000001)) +
        static_cast<float>(0.1) - static_cast<float>(20.100001));
    assert(rounded_gap > 1e-6 && rounded_gap < 2e-5);
    auto rounded = robotkit::compile_device_segments6(joined, 11, false,
        1'000'000'000ULL, clock, blueprint, 1'000'000, 40'000, 5, 1e-5);
    assert(rounded.ok && rounded.worst_position_error <= 1e-5);
    auto too_precise = robotkit::compile_device_segments6(joined, 11, false,
        1'000'000'000ULL, clock, blueprint, 1'000'000, 40'000, 5, 1e-7);
    assert(!too_precise.ok);

    // A sliced curve plans to hundreds of segments a second, more than a serial link can refill: runs of them that one
    // quintic follows to a tenth of a step go as one. A ramp of 400 pieces of 0.1 ms (constant acceleration, exact in a
    // quadratic each) becomes a few segments no longer than 4 ms, the same motion to the step.
    blueprint.joint_count = 1;
    blueprint.owner_period_ns = 10'000'000;
    blueprint.joints[0].max_velocity = 1.0;
    blueprint.joints[0].max_acceleration = 100.0;
    robotkit::DeviceActuator6 motor{0, 1.0, 0.0, 10'000.0, 1};
    const robotkit::DeviceActuator6 motors[] = {motor};
    std::vector<robotkit::TrajectorySegment> ramp(400);
    double position = 0.0, speed = 0.0;
    for (std::size_t i = 0; i < ramp.size(); ++i) {
        // Accelerate at 10 m/s^2 for the first half, brake for the second.
        const double acceleration = i < 200 ? 10.0 : -10.0, dt = 1e-4;
        ramp[i].time_from_start_ns = i * 100'000ULL; ramp[i].duration_ns = 100'000; ramp[i].degree = 2; ramp[i].joint_count = 1;
        ramp[i].coefficients[0].value[0] = position;
        ramp[i].coefficients[0].value[1] = speed;
        ramp[i].coefficients[0].value[2] = 0.5 * acceleration;
        position += speed * dt + 0.5 * acceleration * dt * dt;
        speed += acceleration * dt;
    }
    auto many = robotkit::compile_device_segments6(ramp, 12, true, 1'000'000'000ULL, clock, blueprint, 1'000'000, 40'000,
        5, 1e-5, motors, std::nullopt, false, nullptr, link);
    auto no_clock = robotkit::compile_device_segments6(ramp, 12, true, 1000000000, unsynced, blueprint,
        1000000, 40000, 5, 1e-5, motors, std::nullopt, false, nullptr, link);
    assert(!no_clock.ok && no_clock.failure == robotkit::DeviceCompileFailure6::Clock && !no_clock.retried_without_merge);
    assert(many.ok);
    assert(many.segments.size() <= 14);
    std::uint64_t covered = 0;
    for (const auto &piece : many.segments) {
        assert(piece.host_duration_ns <= window.up_to_ns);
        assert(piece.host_time_from_start_ns == covered);
        covered += piece.host_duration_ns;
    }
    assert(covered == 40'000'000);
    assert(many.segments.back().header.ends_at_rest);
    // The pieces meet where the motion does: the last one ends where the ramp does (position 0.4 m... 2 x 0.5 x 10 x 0.02^2).
    const auto &last = many.segments.back();
    const double tau = static_cast<double>(last.header.duration_ticks) / 1e6;
    const double end = static_cast<double>(last.coefficients[0].base_steps) / 10'000.0 +
        last.coefficients[0].c0 + last.coefficients[0].c1 * tau + last.coefficients[0].c2 * tau * tau +
        last.coefficients[0].c3 * tau * tau * tau + last.coefficients[0].c4 * std::pow(tau, 4) + last.coefficients[0].c5 * std::pow(tau, 5);
    assert(std::abs(end - position) < 1e-6);
    // A limit violation in an untouched long segment is unrelated to earlier successful merges.
    {
        auto invalid = ramp;
        robotkit::TrajectorySegment outside{};
        outside.time_from_start_ns = 40000000; outside.duration_ns = 20000000000;
        outside.joint_count = 1; outside.degree = 1; outside.coefficients[0].value[0] = position;
        outside.coefficients[0].value[1] = 2;
        invalid.push_back(outside);
        auto refused = robotkit::compile_device_segments6(invalid, 15, true, 1000000000, clock, blueprint,
            1000000, 40000, 5, 1e-5, motors, std::nullopt, false, nullptr, link);
        assert(!refused.ok && refused.failure == robotkit::DeviceCompileFailure6::Limits);
        assert(!refused.retried_without_merge);
    }
    // Coupled quintics retain the follower check despite high inverse-duration coefficients.
    // Validate original evidence first so an inconsistent short piece cannot disappear in a merged run.
    {
        auto coupled_limits = blueprint;
        coupled_limits.joint_count = 2; coupled_limits.joints[1] = blueprint.joints[0];
        coupled_limits.coupling_count = 1; coupled_limits.couplings[0] = {0, 1, 2, .1};
        auto coupled_ramp = ramp;
        for (auto &s : coupled_ramp) {
            s.joint_count = 2;
            for (unsigned k = 0; k <= s.degree; ++k)
                s.coefficients[1].value[k] = 2 * s.coefficients[0].value[k] + (k == 0 ? .1 : 0);
        }
        auto valid = robotkit::compile_device_segments6(coupled_ramp, 16, true, 1000000000, clock, coupled_limits,
            1000000, 40000, 5, 1e-5, motors, std::nullopt, false, nullptr, link);
        assert(valid.ok && valid.segments.size() < coupled_ramp.size());
        coupled_ramp[17].coefficients[1].value[0] += .01;
        auto bad = robotkit::compile_device_segments6(coupled_ramp, 17, true, 1000000000, clock, coupled_limits,
            1000000, 40000, 5, 1e-5, motors, std::nullopt, false, nullptr, link);
        assert(!bad.ok && bad.failure == robotkit::DeviceCompileFailure6::Coupling && !bad.retried_without_merge);
    }
    // A path that turns inside a piece is not merged across the turn: a speed reversal every 0.1 ms.
    for (std::size_t i = 0; i < ramp.size(); ++i) {
        ramp[i].degree = 1; ramp[i].coefficients[0].value[0] = (i % 2 == 0 ? 0.0 : 0.0005);
        ramp[i].coefficients[0].value[1] = (i % 2 == 0 ? 5.0 : -5.0); ramp[i].coefficients[0].value[2] = 0.0;
    }
    auto zigzag = robotkit::compile_device_segments6(ramp, 13, true, 1'000'000'000ULL, clock, blueprint, 1'000'000, 40'000,
        5, 1e-5, motors, std::nullopt, false, nullptr, link);
    assert(!zigzag.ok || zigzag.segments.size() == ramp.size());
    // A narrow excursion between the old fit samples is now retained by the
    // continuous merge-error bound, before the wire check needs to retry.
    {
        auto limits = blueprint;
        limits.joints[0].max_velocity = 1; limits.joints[0].max_acceleration = 100;
        std::vector<robotkit::TrajectorySegment> pulse(40);
        for (std::size_t i = 0; i < pulse.size(); ++i) {
            pulse[i].time_from_start_ns = i * 100000; pulse[i].duration_ns = 100000;
            pulse[i].joint_count = 1; pulse[i].degree = 5;
        }
        // u^3 (1-u)^2 peaks at u=.6. Its start position, velocity and acceleration are zero.
        const double amplitude = 2e-9 / .03456, dt = 1e-4;
        pulse[17].coefficients[0].value[3] = amplitude / std::pow(dt, 3);
        pulse[17].coefficients[0].value[4] = -2 * amplitude / std::pow(dt, 4);
        pulse[17].coefficients[0].value[5] = amplitude / std::pow(dt, 5);
        const robotkit::DeviceActuator6 fine_motor{0, 1, 0, 1e8, 1};
        auto preserved = robotkit::compile_device_segments6(pulse, 14, true, 1000000000, clock, limits,
            1000000, 40000, 5, 1e-12, std::span(&fine_motor, 1), std::nullopt, false, nullptr, link);
        assert(preserved.ok && !preserved.retried_without_merge);
        assert(preserved.segments.size() < pulse.size());
        assert(preserved.worst_position_error <= 1e-12);
        bool retained = false;
        for (const auto &piece : preserved.segments)
            if (piece.host_time_from_start_ns == pulse[17].time_from_start_ns && piece.host_duration_ns == pulse[17].duration_ns)
                retained = true;
        assert(retained);
    }
    // The f64 merge is an exact cubic, but casting its starting velocity to
    // float lifts the interior speed peak above 1. Short local cubics limit that
    // rounding's effect, so only the merged conversion fails and must retry.
    {
        auto limits = blueprint;
        limits.joints[0].max_velocity = 1; limits.joints[0].max_acceleration = 1;
        constexpr double mid = 0.002, bend = 0.02;
        std::vector<robotkit::TrajectorySegment> crest(400);
        for (std::size_t i = 0; i < crest.size(); ++i) {
            auto &s = crest[i];
            s.time_from_start_ns = i*10000; s.duration_ns = 10000;
            s.joint_count = 1; s.degree = 3;
            const double t = s.time_from_start_ns*1e-9;
            // v(t)=1-bend*(t-mid)^2, peaking exactly at the velocity limit.
            s.coefficients[0].value[0] = (1-bend*mid*mid)*t + bend*mid*t*t-bend*t*t*t/3;
            s.coefficients[0].value[1] = 1-bend*(t-mid)*(t-mid);
            s.coefficients[0].value[2] = -bend*(t-mid);
            s.coefficients[0].value[3] = -bend/3;
        }
        const robotkit::DeviceActuator6 crest_motor{0,1,0,40000,1};
        auto retried = robotkit::compile_device_segments6(crest, 18, false, 1000000000, clock, limits,
            1000000,40000,5,1e-8,std::span(&crest_motor,1),std::nullopt,false,nullptr,link);
        assert(retried.ok && retried.retried_without_merge);
        assert(retried.merge_cause == robotkit::DeviceCompileFailure6::Limits);
        assert(retried.segments.size() == crest.size());
    }
    // An extruder that has fed 50 m of filament has turned some 40,000 rad: past 4,096 rad half a float's step (2.4e-4 rad
    // there, 2.4e-3 at 40,000) is more than a tenth of a step of the motor (1.95e-4 rad at 512 steps a radian), so a
    // position held as one float is refused or jitters. The wire carries the whole steps as an integer base.
    {
        auto extruder_blueprint = blueprint;
        extruder_blueprint.joint_count = 1;
        extruder_blueprint.coupling_count = 0;
        extruder_blueprint.owner_period_ns = 10'000'000;
        extruder_blueprint.joints[0].lower_limit = -1.0e6;
        extruder_blueprint.joints[0].upper_limit = 1.0e6;
        extruder_blueprint.joints[0].max_velocity = (extruder_blueprint.joints[0].limit_flags |= RK_LIMIT_VELOCITY, 100.0);
        extruder_blueprint.joints[0].max_acceleration = (extruder_blueprint.joints[0].limit_flags |= RK_LIMIT_ACCELERATION, 1000.0);
        const robotkit::DeviceActuator6 extruder_motor{0, 1.0, 0.0, 512.0, 1};
        const robotkit::DeviceActuator6 extruder[] = {extruder_motor};
        // 40,000 rad to 40,010 rad in ten 100 ms quintics: a smooth rise and fall of speed, rest to rest.
        std::vector<robotkit::TrajectorySegment> feed(10);
        const double start = 40'000.0;
        for (std::size_t i = 0; i < feed.size(); ++i) {
            auto &f = feed[i];
            f.time_from_start_ns = i * 100'000'000ULL; f.duration_ns = 100'000'000; f.degree = 5; f.joint_count = 1;
            // Position from s(u) = 10 (10u^3 - 15u^4 + 6u^5) over u in [0, 1] of the second, in each tenth's own time.
            const double u0 = i / 10.0, T = 0.1;
            auto s = [](double u) { return 10.0 * (10 * u * u * u - 15 * u * u * u * u + 6 * u * u * u * u * u); };
            auto ds = [](double u) { return 10.0 * (30 * u * u - 60 * u * u * u + 30 * u * u * u * u); };
            auto d2s = [](double u) { return 10.0 * (60 * u - 180 * u * u + 120 * u * u * u); };
            auto d3s = [](double u) { return 10.0 * (60 - 360 * u + 360 * u * u); };
            auto d4s = [](double u) { return 10.0 * (-360 + 720 * u); };
            auto d5s = [](double) { return 10.0 * 720.0; };
            f.coefficients[0].value[0] = start + s(u0);
            f.coefficients[0].value[1] = ds(u0);
            f.coefficients[0].value[2] = d2s(u0) / 2;
            f.coefficients[0].value[3] = d3s(u0) / 6;
            f.coefficients[0].value[4] = d4s(u0) / 24;
            f.coefficients[0].value[5] = d5s(u0) / 120;
            (void)T;
        }
        auto fed = robotkit::compile_device_segments6(feed, 20, true, 1'000'000'000ULL, clock, extruder_blueprint,
            1'000'000, 40'000, 5, 1e-6, extruder);
        assert(fed.ok);
        // The device's own arithmetic replays the plan to a tenth of a step (1.95e-4 rad) everywhere.
        for (const auto &piece : fed.segments) {
            const double seconds = static_cast<double>(piece.header.duration_ticks) / 1e6;
            for (int k = 0; k <= 20; ++k) {
                const double tau = seconds * k / 20.0;
                const double got = robotkit::wire_position(piece.coefficients[0], piece.header.degree,
                    static_cast<float>(tau), 512.0);
                const double at = static_cast<double>(piece.host_time_from_start_ns) * 1e-9 + tau;
                const double u = at;
                const double want = start + 10.0 * (10 * u * u * u - 15 * u * u * u * u + 6 * u * u * u * u * u);
                assert(std::abs(got - want) < 0.1 / 512.0);
            }
        }
    }
    // The start rule's tolerance is the drive's resolution (one step of the finest motor on the joint), not the planner's
    // start mismatch: a plan may start half a step past the joint's limit, three steps past it is refused, whatever
    // start tolerance the plan carries.
    {
        auto limited = blueprint;
        limited.joint_count = 1;
        limited.coupling_count = 0;
        limited.joints[0].lower_limit = -10.0;
        limited.joints[0].upper_limit = 10.0;
        const robotkit::DeviceActuator6 stepper{0, 1.0, 0.0, 10'000.0, 1};
        const robotkit::DeviceActuator6 stepper_layout[] = {stepper};
        const double loose[robotkit::device_wire6::MAX_ACTUATORS] = {1e-3};
        auto start_at = [&](double position) {
            robotkit::TrajectorySegment rest{};
            rest.duration_ns = 100'000'000; rest.degree = 1; rest.joint_count = 1;
            rest.coefficients[0].value[0] = position;
            return robotkit::compile_device_segments6(std::span(&rest, 1), 30, true, 1'000'000'000ULL, clock, limited,
                1'000'000, 40'000, 5, 1e-6, stepper_layout, std::nullopt, false, loose);
        };
        assert(start_at(10.00005).ok);
        assert(!start_at(10.0003).ok);
    }
}
