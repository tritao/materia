#include "device_publication6.hpp"
#include "device_clock_certificate6.hpp"
#include "device_frame6.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>

namespace robotkit {
PreparedDevicePublication6 prepare_device_publication6(const PlanRequest &plan,
        const rk_robot_runtime_blueprint &blueprint,const DevicePublicationSettings6 &settings) {
    PreparedDevicePublication6 result;
    const auto reject=[&](rk_result status,const std::string &error) {
        result.status=status;result.error=error;return result;
    };
    const bool controlled=plan.path_clock.width_periods!=0;
    if(controlled && (plan.flags&RK_PLAN_JERK_UNCHECKED))
        return reject(RK_ERROR_INVALID_ARGUMENT,"published path clock requires continuous jerk certification");
    if(!settings.device.device_tick_hz || !settings.baud ||
        settings.host_epoch_ns>UINT64_MAX-settings.base_time_ns)
        return reject(RK_ERROR_INVALID_ARGUMENT,"invalid publication clock/deployment snapshot");
    auto compiled = compile_device_segments6(
        std::span(plan.segments.segments), plan.plan_id,
        plan.ends_at_rest != 0, settings.host_epoch_ns + settings.base_time_ns, settings.clock, blueprint,
        settings.device.device_tick_hz, settings.device.step_tick_hz, settings.device.max_degree, settings.target_error, settings.layout,
        settings.anchor_ticks, (plan.flags & RK_PLAN_HOMING) != 0, plan.position_tolerance, settings.link, settings.endpoint_scale, settings.initial_positions,
        (plan.flags&RK_PLAN_JERK_UNCHECKED)!=0);
    if (!compiled.ok) {
        return reject(RK_ERROR_LIMIT,compiled.error);
    }
    std::optional<device_wire6::ClockWindow6> publication;
    std::uint64_t publication_wire_ns=0;
    if(controlled) {
        if(settings.owner_period_ns>UINT64_MAX/settings.device.device_tick_hz)return reject(RK_ERROR_LIMIT,"publication exceeds device limits");
        const auto numerator=settings.owner_period_ns*settings.device.device_tick_hz;
        const auto period=numerator/1'000'000'000ULL;
        if(numerator%1'000'000'000ULL || !period || period>UINT32_MAX ||
            plan.path_clock.width_periods>UINT16_MAX)return reject(RK_ERROR_UNSUPPORTED,"unsupported publication clock cadence");
        const DeviceClockControls6 controls {static_cast<std::uint16_t>(plan.path_clock.width_periods),
            static_cast<std::uint32_t>(period),plan.path_clock.derivative_margin,settings.maximum_tick_rate_hz};
        const auto certificate=certify_device_clock6(compiled.segments,blueprint,settings.device.device_tick_hz,
            settings.device.step_tick_hz,controls,settings.layout);
        if(!certificate.ok) {
            return reject(RK_ERROR_LIMIT,certificate.error);
        }
        if(plan.ends_at_rest && !certificate.certified_final_rest) {
            return reject(RK_ERROR_LIMIT,"transmitted source does not certify its final rest");
        }
        std::uint64_t primary=0;
        const auto requested=plan.path_clock.primary_duration_ns;
        if(!requested || plan.segments.segments.front().time_from_start_ns!=0)return reject(RK_ERROR_INVALID_ARGUMENT,"invalid publication timing or event");
        for(const auto &row:compiled.segments) {
            if(requested<row.host_time_from_start_ns || requested-row.host_time_from_start_ns>row.host_duration_ns)continue;
            const auto numerator=static_cast<unsigned __int128>(requested-row.host_time_from_start_ns)*row.header.duration_ticks;
            const auto offset=numerator/row.host_duration_ns;
            if(offset>UINT64_MAX-row.header.t0_ticks)return reject(RK_ERROR_LIMIT,"primary clock overflow");
            primary=row.header.t0_ticks+static_cast<std::uint64_t>(offset);break;
        }
        const auto end=compiled.segments.back().header.t0_ticks+compiled.segments.back().header.duration_ticks;
        const auto origin=compiled.segments.front().header.t0_ticks;
        if(primary<=origin || primary>end)return reject(RK_ERROR_INVALID_ARGUMENT,"invalid publication timing or event");
        const auto span=3ULL*controls.width_periods*controls.owner_period_ticks;
        const auto support=span/2+span%2+controls.owner_period_ticks;
        if(!plan.ends_at_rest && end-primary<support)return reject(RK_ERROR_LIMIT,"publication exceeds device limits");
        publication=device_wire6::ClockWindow6 {0,controls.width_periods,controls.owner_period_ticks,primary,end};
        publication_wire_ns=static_cast<std::uint64_t>(std::ceil(10.L*(device_frame6::HEADER_SIZE+
            device_frame6::CRC_SIZE+device_wire6::ClockWindow6::SIZE)*1e9L/settings.baud));
    }
    for (auto &segment : compiled.segments)
        segment.header.purpose = (plan.flags & RK_PLAN_HOMING) ? 2 : (plan.flags & RK_PLAN_JOG) ? 1 : 0;
    const auto event_count = static_cast<std::uint32_t>(plan.events.size());
    if (event_count > settings.device.event_capacity)
        return reject(RK_ERROR_LIMIT,"publication exceeds device limits");
    std::vector<device_wire6::Event6> wire_events;
    wire_events.reserve(event_count);
    for (std::uint32_t i = 0; i < event_count; ++i) {
        const auto &source = plan.events[i];
        const auto &last=compiled.segments.back();
        if(source.time_ns>last.host_time_from_start_ns+last.host_duration_ns)
            return reject(RK_ERROR_INVALID_ARGUMENT,"event lies beyond its source publication");
        if (settings.base_time_ns > UINT64_MAX - source.time_ns ||
            settings.host_epoch_ns > UINT64_MAX - settings.base_time_ns - source.time_ns ||
            !std::isfinite(source.value.analog) || !std::isfinite(source.value.argument) ||
            std::abs(source.value.analog) > std::numeric_limits<float>::max() ||
            std::abs(source.value.argument) > std::numeric_limits<float>::max())
            return reject(RK_ERROR_LIMIT,"publication exceeds device limits");
        std::uint32_t channel = blueprint.channel_count;
        for (std::uint32_t j = 0; j < blueprint.channel_count; ++j)
            if (std::strcmp(source.channel, blueprint.channels[j].id) == 0) {
                channel = j; break;
            }
        if (channel == blueprint.channel_count ||
            source.value.kind != blueprint.channels[channel].kind) return reject(RK_ERROR_INVALID_ARGUMENT,"invalid publication timing or event");
        device_wire6::Event6 event{};
        event.plan_id = plan.plan_id;
        const auto timing = std::find_if(compiled.segments.rbegin(), compiled.segments.rend(),
            [&](const auto &segment) { return source.time_ns >= segment.host_time_from_start_ns; });
        if (timing == compiled.segments.rend()) return reject(RK_ERROR_INVALID_ARGUMENT,"invalid publication timing or event");
        const auto numerator=static_cast<unsigned __int128>(source.time_ns-timing->host_time_from_start_ns)*
            timing->header.duration_ticks;
        const auto offset=(numerator+timing->host_duration_ns/2)/timing->host_duration_ns;
        if(offset>UINT64_MAX-timing->header.t0_ticks)return reject(RK_ERROR_LIMIT,"event clock overflow");
        event.path_ticks=timing->header.t0_ticks+static_cast<std::uint64_t>(offset);
        event.channel = static_cast<std::uint8_t>(channel);
        event.kind = static_cast<std::uint8_t>(source.value.kind);
        event.hold_policy = static_cast<std::uint8_t>(source.hold_policy);
        event.digital = static_cast<std::uint8_t>(source.value.digital);
        event.analog = static_cast<float>(source.value.analog);
        event.argument = static_cast<float>(source.value.argument);
        std::memcpy(event.command.data(), source.value.command, RK_PROCESS_COMMAND_BYTES);
        wire_events.push_back(event);
    }
    result.compiled=std::move(compiled);result.clock_window=publication;
    result.events=std::move(wire_events);result.declaration_wire_ns=publication_wire_ns;
    result.status=RK_OK;return result;
}
} // namespace robotkit
