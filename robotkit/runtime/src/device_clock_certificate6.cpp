#include "device_clock_certificate6.hpp"
#include "clock_step_admission.hpp"
#include "trajectory_core.hpp"
#include <algorithm>
#include <cmath>
#include <limits>
#include <memory>

namespace robotkit {
DeviceClockCertificate6 certify_device_clock6(std::span<const DeviceSegment6> segments,
        const rk_robot_runtime_blueprint &blueprint,std::uint64_t tick_hz,
        std::uint64_t step_hz,const DeviceClockControls6 &controls,
        std::span<const DeviceActuator6> layout) {
    DeviceClockCertificate6 result;
    const auto reject=[&](DeviceCompileFailure6 failure,const char *error) {
        result.failure=failure;result.error=error;return result;
    };
    if(segments.empty() || !tick_hz || !step_hz || !blueprint.joint_count ||
        blueprint.joint_count>device_wire6::MAX_ACTUATORS ||
        !controls.width_periods || controls.width_periods>device_wire6::MAX_PATH_CLOCK_WIDTH_PERIODS ||
        !controls.owner_period_ticks || !std::isfinite(controls.derivative_margin) ||
        controls.derivative_margin<=0 || controls.derivative_margin>=1 ||
        !std::isfinite(controls.maximum_tick_rate_hz) || controls.maximum_tick_rate_hz<=0)
        return reject(DeviceCompileFailure6::InvalidInput,"invalid or unknown device clock envelope");
    const auto step_period=tick_hz/step_hz+(tick_hz%step_hz!=0);
    if(controls.owner_period_ticks<step_period)
        return reject(DeviceCompileFailure6::Clock,"owner period is shorter than the execution cadence");
    const auto period_numerator=std::uint64_t(controls.owner_period_ticks)*1'000'000'000ULL;
    if(period_numerator%tick_hz || ! (period_numerator/tick_hz) || period_numerator/tick_hz>1'000'000'000ULL)
        return reject(DeviceCompileFailure6::Clock,"device owner period has no exact nanosecond representation");
    const auto count=layout.empty()?blueprint.joint_count:layout.size();
    if(!count || count>device_wire6::MAX_ACTUATORS)
        return reject(DeviceCompileFailure6::InvalidInput,"invalid actuator count");
    for(const auto &a:layout)
        if(a.joint>=blueprint.joint_count || !std::isfinite(a.ratio) || a.ratio==0 ||
            !std::isfinite(a.steps_per_unit) || a.steps_per_unit<=0 || !a.min_step_ticks)
            return reject(DeviceCompileFailure6::InvalidInput,"invalid actuator mapping");
    DeviceFeedbackProjection6 projection;
    if(!projection.configure(blueprint,layout))
        return reject(DeviceCompileFailure6::Coupling,"device joint projection is not observable");
    motionkit::PathClockRateFilter filter(controls.width_periods,period_numerator/tick_hz);
    using Bounds=std::array<long double,3>;
    std::vector<Bounds> motor(count);
    std::vector<double> first_constant(count);
    std::vector<bool> constant_source(count,true);
    bool first_piece=true;
    auto joint_ptr = std::make_unique<std::vector<Bounds>>(blueprint.joint_count);
    auto &joint = *joint_ptr;
    struct Scratch {
        std::vector<std::array<double,6>> coefficients;
        std::vector<std::array<double,6>> errors;
        std::array<double,RK_MAX_JOINTS> values{};
        std::array<long double,RK_MAX_JOINTS> magnitude{};
        std::vector<double> column;
    };
    auto scratch = std::make_unique<Scratch>();
    scratch->coefficients.resize(blueprint.joint_count);
    scratch->errors.resize(blueprint.joint_count);
    scratch->column.resize(count);
    const auto infinity=std::numeric_limits<long double>::infinity();
    const auto up=[&](long double x) {return x==0?0:std::nextafter(x,infinity);};
    // Covers the projection's sums/products, including intermediate cancellation.
    // magnitude below follows its absolute operation graph, not just the final matrix.
    const auto operations=8.L*(blueprint.joint_count+blueprint.coupling_count+count)+64;
    const auto error=up(operations*std::numeric_limits<double>::epsilon());
    const auto gamma=up(error/std::nextafter(1-error,0.L));
    std::uint64_t expected=segments.front().header.t0_ticks;
    for(const auto &segment:segments) {
        const auto &header=segment.header;
        if(!header.plan_id || !header.duration_ticks || header.degree>5 ||
            header.t0_ticks!=expected || header.duration_ticks>UINT64_MAX-expected ||
            header.actuator_count!=count || header.ends_at_rest>1 || segment.coefficients.size()!=count)
            return reject(DeviceCompileFailure6::InvalidInput,"invalid converted source span");
        expected+=header.duration_ticks;
        // The executor forms a relative binary64 time, then clamps it at this
        // duration. Enclose its division result without rounding the span to ns.
        const auto duration=static_cast<long double>(std::nextafter(
            static_cast<double>(header.duration_ticks)/static_cast<double>(tick_hz),
            std::numeric_limits<double>::infinity()));
        auto &coefficients = scratch->coefficients;
        auto &errors = scratch->errors;
        auto &column = scratch->column;
        auto &values = scratch->values;
        auto &magnitude = scratch->magnitude;
        for(std::uint32_t j=0;j<blueprint.joint_count;++j) {
            coefficients[j].fill(0.0);
            errors[j].fill(0.0);
        }
        for(std::uint32_t order=0;order<=header.degree;++order) {
            for(std::size_t a=0;a<count;++a) {
                const auto &c=segment.coefficients[a];
                const double coeffs[]{c.c0,c.c1,c.c2,c.c3,c.c4,c.c5};
                if(c.actuator!=a || !std::isfinite(coeffs[order]))
                    return reject(DeviceCompileFailure6::InvalidInput,"invalid converted coefficient");
                column[a]=order?coeffs[order]:0; // Offsets do not enter derivatives.
            }
            values.fill(0.0);
            magnitude.fill(0.0L);
            if(!projection.derivative_row(column,values,magnitude))
                return reject(DeviceCompileFailure6::Coupling,"converted joint projection failed");
            for(std::uint32_t j=0;j<blueprint.joint_count;++j) {
                coefficients[j][order]=values[j];
                const auto bound=up(gamma*magnitude[j]);
                auto rounded=static_cast<double>(bound);
                if(static_cast<long double>(rounded)<bound)rounded=std::nextafter(rounded,std::numeric_limits<double>::infinity());
                errors[j][order]=rounded;
            }
        }
        for(std::uint32_t j=0;j<blueprint.joint_count;++j) {
            Bounds center{},roundoff{};
            if(!motionkit::bound_polynomial_derivatives(coefficients[j].data(),header.degree,duration,center) ||
               !motionkit::bound_polynomial_derivatives(errors[j].data(),header.degree,duration,roundoff))
                return reject(DeviceCompileFailure6::Limits,"unbounded converted joint derivatives");
            for(unsigned d=0;d<3;++d)joint[j][d]=std::max(joint[j][d],up(center[d]+roundoff[d]));
        }
        for(std::size_t a=0;a<count;++a) {
            const auto &c=segment.coefficients[a];
            const double values[]{0,c.c1,c.c2,c.c3,c.c4,c.c5};
            Bounds bounds{};
            if(!motionkit::bound_polynomial_derivatives(values,header.degree,duration,bounds))
                return reject(DeviceCompileFailure6::Limits,"unbounded converted actuator derivatives");
            for(unsigned d=0;d<3;++d)motor[a][d]=std::max(motor[a][d],bounds[d]);
            DeviceActuator6 default_mapping{};
            default_mapping.joint=static_cast<std::uint8_t>(a);
            const auto mapping=layout.empty()?default_mapping:layout[a];
            const double position=static_cast<double>(c.base_steps)/mapping.steps_per_unit+c.c0;
            if(first_piece)first_constant[a]=position;
            else if(std::abs(position-first_constant[a])>motionkit::endpoint_roundoff(position,first_constant[a]))
                constant_source[a]=false;
        }
        first_piece=false;
    }
    for(std::size_t a=0;a<count;++a)
        if(motor[a][0]==0 && motor[a][1]==0 && motor[a][2]==0 && !constant_source[a])
            return reject(DeviceCompileFailure6::Limits,"piecewise constant actuator source jumps");
    const auto scale=up(static_cast<long double>(controls.maximum_tick_rate_hz)/tick_hz);
    const long double powers[]{scale,up(scale*scale),up(up(scale*scale)*scale)};
    const auto certify=[&](bool actuator,std::uint32_t index,const Bounds &source,
            const motionkit::PathClockRowBounds &physical) {
        motionkit::PathClockRowBounds nominal{physical.velocity/powers[0],
            physical.acceleration/powers[1],physical.jerk/powers[2]};
        // Lower the nominal limits outwards; upward division would grant a limit.
        for(auto *value:{&nominal.velocity,&nominal.acceleration,&nominal.jerk})
            if(*value>0)*value=std::nextafter(*value,0.L);
        const motionkit::PathClockRowReserve reserve{
            up(nominal.acceleration*controls.derivative_margin),up(nominal.jerk*controls.derivative_margin)};
        auto checked=motionkit::certifyPathClockRow({source[0],source[1],source[2]},nominal,filter,reserve);
        checked.physical=physical;
        checked.mapped={up(checked.mapped.velocity*powers[0]),up(checked.mapped.acceleration*powers[1]),up(checked.mapped.jerk*powers[2])};
        checked.reserve={up(reserve.acceleration*powers[1]),up(reserve.jerk*powers[2])};
        if(checked.accepted()) {
            if(checked.mapped.velocity>physical.velocity)checked.refusal=motionkit::PathClockRowRefusal::Velocity;
            else if(up(checked.mapped.acceleration+checked.reserve.acceleration)>physical.acceleration)
                checked.refusal=motionkit::PathClockRowRefusal::Acceleration;
            else if(up(checked.mapped.jerk+checked.reserve.jerk)>physical.jerk)
                checked.refusal=motionkit::PathClockRowRefusal::Jerk;
        }
        result.rows.push_back({actuator,index,checked});
        return checked.accepted();
    };
    const auto moving=[](const Bounds &b) {return b[0]!=0 || b[1]!=0 || b[2]!=0;};
    const auto known=[](const rk_robot_runtime_joint &j) {
        return (j.limit_flags&(RK_LIMIT_VELOCITY|RK_LIMIT_ACCELERATION|RK_LIMIT_JERK))==
            (RK_LIMIT_VELOCITY|RK_LIMIT_ACCELERATION|RK_LIMIT_JERK);
    };
    for(std::uint32_t j=0;j<blueprint.joint_count;++j) {
        if(!moving(joint[j]))continue;
        const auto &limits=blueprint.joints[j];
        if(!known(limits))return reject(DeviceCompileFailure6::Limits,"moving joint has unknown physical V/A/J");
        if(!certify(false,j,joint[j],{limits.max_velocity,limits.max_acceleration,limits.max_jerk}))
            return reject(DeviceCompileFailure6::Limits,"converted joint exceeds clock-transform limits");
    }
    for(std::uint32_t a=0;a<count;++a) {
        if(!moving(motor[a]))continue;
        DeviceActuator6 default_mapping{};
        default_mapping.joint=static_cast<std::uint8_t>(a);
        const auto mapping=layout.empty()?default_mapping:layout[a];
        const auto &limits=blueprint.joints[mapping.joint];
        if(!known(limits))return reject(DeviceCompileFailure6::Limits,"moving actuator has unknown physical V/A/J");
        const auto gain=std::abs(static_cast<long double>(mapping.ratio));
        const auto steps=mapping.steps_per_unit;
        if(!std::isfinite(steps) || steps<=0)return reject(DeviceCompileFailure6::InvalidInput,"invalid wire step scale");
        // Step spacing is in device ticks: compare in the same clock units.
        const auto down=[](long double value) {return value==0?0:std::nextafter(value,0.L);};
        const auto step_limit=down(static_cast<long double>(step_hz)/up(mapping.min_step_ticks*static_cast<long double>(steps)));
        const auto velocity=std::min(down(limits.max_velocity*gain),down(step_limit*powers[0]));
        const auto wire_acceleration=static_cast<float>(std::abs(mapping.ratio)*limits.max_acceleration);
        if(!std::isfinite(wire_acceleration) || wire_acceleration<=0)
            return reject(DeviceCompileFailure6::InvalidInput,"invalid wire acceleration envelope");
        const auto acceleration=std::min(down(limits.max_acceleration*gain),static_cast<long double>(wire_acceleration));
        if(!certify(true,a,motor[a],{velocity,acceleration,down(limits.max_jerk*gain)}))
            return reject(DeviceCompileFailure6::Limits,"converted actuator exceeds clock-transform limits");
    }
    // A rest flag cannot waive stop support unless the transmitted source
    // actually joins its constant hold. Reuse the common jerk/continuity check.
    // Pure certificate unit change: one device tick is one certificate ns.
    // This preserves exact integer spans even for fractional-ns device clocks;
    // neither the transmitted law nor its physical V/A/J ratings change.
    result.certified_final_rest=segments.back().header.ends_at_rest!=0;
    const auto &last=segments.back();
    struct RestScratch {
        mk_validation_report report{};
        mk_segment terminal{};
        mk_segment held{};
        mk_trajectory_state endpoint{};
        mk_limits limits{};
    };
    auto rest_scratch=result.certified_final_rest?std::make_unique<RestScratch>():nullptr;
    for(std::uint32_t a=0;result.certified_final_rest && a<count;++a) {
        if(!moving(motor[a]))continue; // Proven stationary over the whole source.
        if(last.header.duration_ticks>=static_cast<std::uint64_t>(INT64_MAX)) {
            result.certified_final_rest=false;break;
        }
        DeviceActuator6 default_mapping{};
        default_mapping.joint=static_cast<std::uint8_t>(a);
        const auto mapping=layout.empty()?default_mapping:layout[a];
        const auto &rating=blueprint.joints[mapping.joint];
        const auto &row=last.coefficients[a];
        const double values[]{row.c0,row.c1,row.c2,row.c3,row.c4,row.c5};
        auto &terminal=rest_scratch->terminal;terminal={};
        terminal.struct_size=sizeof(terminal);terminal.joint_count=1;
        terminal.degree=last.header.degree;terminal.duration_ns=last.header.duration_ticks;
        long double factor=1;
        for(std::uint32_t k=0;k<=terminal.degree;++k) {
            terminal.coefficients[0].value[k]=static_cast<double>(values[k]*factor);
            factor*=1e9L/tick_hz;
        }
        auto &endpoint=rest_scratch->endpoint;endpoint={};
        motionkit::evaluate_segment(terminal,static_cast<double>(terminal.duration_ns)*1e-9,endpoint);
        auto &held=rest_scratch->held;held={};
        held.struct_size=sizeof(held);held.joint_count=1;held.duration_ns=1;
        held.t0_ns=terminal.duration_ns;held.coefficients[0].value[0]=endpoint.position[0];
        auto &limits=rest_scratch->limits;limits={};
        limits.struct_size=sizeof(limits);limits.joint_count=1;
        limits.executor_time_resolution_ns=1;
        limits.derivative_claimed[0]=4;
        const long double physical_unit=1e9L/controls.maximum_tick_rate_hz;
        limits.max_jerk[0]=static_cast<double>(rating.max_jerk*std::abs(mapping.ratio)*
            physical_unit*physical_unit*physical_unit);
        if(!internal::apply_clock_step_actuator(blueprint,mapping.joint,limits,
                std::abs(mapping.ratio),physical_unit)) {
            result.certified_final_rest=false;break;
        }
        mk_trajectory_handle trajectory{};
        if(mk_trajectory_create(1,&trajectory)!=MK_OK) {
            result.certified_final_rest=false;break;
        }
        auto &rest_report=rest_scratch->report;
        rest_report.struct_size=sizeof(rest_report);
        const bool checked=mk_trajectory_append_segment(trajectory,&terminal)==MK_OK &&
            mk_trajectory_append_segment(trajectory,&held)==MK_OK && mk_validate(trajectory,&limits,&rest_report)==MK_OK;
        mk_trajectory_destroy(trajectory);
        if(!checked || rest_report.checks[MK_CHECK_JERK].status==MK_CHECK_FAILED)
            result.certified_final_rest=false;
    }
    result.ok=true;result.failure=DeviceCompileFailure6::None;
    return result;
}
} // namespace robotkit
