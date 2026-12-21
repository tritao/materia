#pragma once

#include "device_wire6.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <span>
#include <vector>

namespace robotkit::device_frame6 {

inline constexpr std::size_t HEADER_SIZE = 8;
inline constexpr std::size_t CRC_SIZE = 4;
inline constexpr std::size_t MAX_PAYLOAD_SIZE = device_wire6::SessionBegin6::SIZE;
inline constexpr std::size_t MAX_FRAME_SIZE = HEADER_SIZE + MAX_PAYLOAD_SIZE + CRC_SIZE;

inline std::uint32_t crc32(std::span<const std::uint8_t> bytes) {
    std::uint32_t value = 0xffffffffu;
    for (auto byte : bytes) {
        value ^= byte;
        for (int i = 0; i < 8; ++i)
            value = (value >> 1) ^ (0xedb88320u & (0u - (value & 1)));
    }
    return ~value;
}

struct Frame {
    std::uint8_t kind{};
    std::span<const std::uint8_t> payload{};
};

inline bool decode(std::span<const std::uint8_t> bytes, Frame &frame) {
    if (bytes.size() < HEADER_SIZE + CRC_SIZE || bytes.size() > MAX_FRAME_SIZE ||
        bytes[0] != 'R' || bytes[1] != 'K' || bytes[2] != 'D' || bytes[3] != '6' ||
        bytes[5] != 0 || bytes[4] == 0 || bytes[4] > 24 ||
        (bytes[4] >= 19 && bytes[4] <= 20)) return false;
    const auto length = std::size_t(bytes[6]) | (std::size_t(bytes[7]) << 8);
    if (length > MAX_PAYLOAD_SIZE || bytes.size() != HEADER_SIZE + length + CRC_SIZE) return false;
    const auto expected = std::uint32_t(bytes[8 + length]) |
        (std::uint32_t(bytes[9 + length]) << 8) |
        (std::uint32_t(bytes[10 + length]) << 16) |
        (std::uint32_t(bytes[11 + length]) << 24);
    if (crc32(bytes.first(HEADER_SIZE + length)) != expected) return false;
    if ((bytes[4] >= 8 && bytes[4] <= 13 && length != 0) ||
        (bytes[4] == 2 && length != device_wire6::SessionAck6::SIZE) ||
        (bytes[4] == 3 && length != device_wire6::TimeSyncRequest::SIZE) ||
        (bytes[4] == 4 && length != device_wire6::TimeSyncReply::SIZE) ||
        (bytes[4] == 5 && length != device_wire6::QueueBegin6::SIZE) ||
        (bytes[4] == 7 && length != device_wire6::Commit6::SIZE) ||
        (bytes[4] == 14 && length != device_wire6::QueueStatus6::SIZE) ||
        (bytes[4] == 16 && length != device_wire6::Event6::SIZE) ||
        (bytes[4] == 18 && length != device_wire6::ControllerOutput6::SIZE) ||
        (bytes[4] == 21 && length != device_wire6::HomingScope6::SIZE) ||
        (bytes[4] == 22 && length != device_wire6::HomingSide6::SIZE) ||
        (bytes[4] == 23 && length != device_wire6::HomingControlAck6::SIZE) ||
        (bytes[4] == 24 && length != device_wire6::HomingCounterBatch6::SIZE)) return false;
    if (bytes[4] == 18) {
        device_wire6::ControllerOutput6 output{};
        if (!device_wire6::decode(bytes.subspan(HEADER_SIZE, output.SIZE), output) ||
            !output.session || !output.sequence || output.channel >= 32 ||
            output.kind < 1 || output.kind > 2 || output.digital > 1 || !std::isfinite(output.analog) ||
            (output.kind == 1 && output.analog != 0.0f) || (output.kind == 2 && output.digital != 0)) return false;
    }
    if (bytes[4] == 21) {
        device_wire6::HomingScope6 command{};
        if (!device_wire6::decode(bytes.subspan(HEADER_SIZE, command.SIZE), command) ||
            !command.session || !command.sequence || !command.scope || command.action > 2 ||
            command.first >= 64 || command.second >= 64 || command.first == command.second ||
            !std::isfinite(command.skew_bound) || command.skew_bound <= 0) return false;
    }
    if (bytes[4] == 22) {
        device_wire6::HomingSide6 command{};
        if (!device_wire6::decode(bytes.subspan(HEADER_SIZE, command.SIZE), command) ||
            !command.session || !command.sequence || !command.scope || command.actuator >= 64 || command.hold > 1) return false;
    }
    if (bytes[4] == 24) {
        device_wire6::HomingCounterBatch6 batch{};
        if (!device_wire6::decode(bytes.subspan(HEADER_SIZE, batch.SIZE), batch) ||
            !batch.session || !batch.sequence || !batch.scope || batch.first >= 64 ||
            batch.second >= 64 || batch.first == batch.second ||
            !std::isfinite(batch.first_delta) || !std::isfinite(batch.second_delta)) return false;
    }
    if (bytes[4] == 23) {
        device_wire6::HomingControlAck6 ack{};
        if (!device_wire6::decode(bytes.subspan(HEADER_SIZE, ack.SIZE), ack) ||
            !ack.session || !ack.sequence || !ack.scope || ack.accepted > 1) return false;
    }
    if (bytes[4] == 6) {
        if (length < device_wire6::Segment6Header::SIZE) return false;
        device_wire6::Segment6Header header{};
        if (!device_wire6::decode(bytes.subspan(HEADER_SIZE, device_wire6::Segment6Header::SIZE), header) ||
            header.degree > 5 || header.actuator_count == 0 ||
            header.actuator_count > device_wire6::MAX_ACTUATORS || header.ends_at_rest > 1 ||
            header.purpose > 2 || header.duration_ticks == 0 ||
            length != device_wire6::Segment6Header::SIZE +
                header.actuator_count * device_wire6::Segment6Coefficients::SIZE) return false;
    }
    if (bytes[4] == 1) {
        if (length != device_wire6::SessionBegin6::SIZE) return false;
        device_wire6::SessionBegin6 header{};
        if (!device_wire6::decode(bytes.subspan(HEADER_SIZE, header.SIZE), header) ||
            header.protocol_version != device_wire6::PROTOCOL_VERSION || header.actuator_count == 0 ||
            header.actuator_count > device_wire6::MAX_ACTUATORS ||
            !std::isfinite(header.max_acceleration) || header.max_acceleration <= 0 ||
            header.link_loss_timeout_ns == 0 || header.channel_count > 32 || header.input_count > 64)
            return false;
        for (std::size_t i = 0; i < header.actuator_count; ++i) {
            const auto limit = header.actuator_max_acceleration[i];
            if (!std::isfinite(limit) || limit <= 0 ||
                limit > header.max_acceleration ||
                !std::isfinite(header.actuator_max_velocity[i]) || header.actuator_max_velocity[i] <= 0 ||
                !std::isfinite(header.actuator_lower_limit[i]) || !std::isfinite(header.actuator_upper_limit[i]) ||
                !(header.actuator_lower_limit[i] < header.actuator_upper_limit[i]) ||
                !std::isfinite(header.actuator_overtravel[i]) || header.actuator_overtravel[i] < 0 ||
                !std::isfinite(header.steps_per_unit[i]) || header.steps_per_unit[i] <= 0 ||
                header.min_step_ticks[i] == 0 ||
                header.actuator_joint[i] >= device_wire6::MAX_ACTUATORS ||
                !std::isfinite(header.actuator_ratio[i]) || header.actuator_ratio[i] == 0 ||
                !std::isfinite(header.dual_drive_skew_bound[i]) ||
                header.dual_drive_skew_bound[i] < 0) return false;
        }
        for (std::size_t i = 0; i < header.input_count; ++i)
            if (header.input_actuator[i] >= header.actuator_count) return false;
        for (std::size_t i = 0; i < header.channel_count; ++i) {
            const auto *id = header.channel_id.data() + i * 48;
            if (header.channel_kind[i] < 1 || header.channel_kind[i] > 3 || id[0] == 0 ||
                std::find(id, id + 48, 0) == id + 48 ||
                header.safe_digital[i] > 1 || header.channel_stop_policy[i] > 1 ||
                !std::isfinite(header.safe_analog[i]) ||
                !std::isfinite(header.safe_argument[i])) return false;
        }
    }
    if (bytes[4] == 15) {
        if (length < device_wire6::State6Header::SIZE) return false;
        device_wire6::State6Header header{};
        if (!device_wire6::decode(bytes.subspan(HEADER_SIZE, device_wire6::State6Header::SIZE), header) ||
            header.actuator_count > device_wire6::MAX_ACTUATORS || header.input_count > 64 || header.reserved != 0 ||
            length != device_wire6::State6Header::SIZE +
                header.actuator_count * device_wire6::ActuatorState6::SIZE +
                header.input_count * device_wire6::InputState6::SIZE) return false;
    }
    if (bytes[4] == 17) {
        device_wire6::Sensor6Header header{};
        if (length < header.SIZE ||
            !device_wire6::decode(bytes.subspan(HEADER_SIZE, header.SIZE), header) ||
            header.session == 0 || header.sequence == 0 || header.slot >= 8 ||
            header.value_count == 0 || header.value_count > 360 ||
            length != header.SIZE + header.value_count * device_wire6::Sensor6Value::SIZE) return false;
        for (std::size_t i = 0; i < header.value_count; ++i) {
            device_wire6::Sensor6Value value{};
            if (!device_wire6::decode(bytes.subspan(HEADER_SIZE + header.SIZE +
                i * value.SIZE, value.SIZE), value) || !std::isfinite(value.value)) return false;
        }
    }
    if (bytes[4] == 16) {
        device_wire6::Event6 event{};
        if (!device_wire6::decode(bytes.subspan(HEADER_SIZE, event.SIZE), event) ||
            event.queue_revision == 0 || event.plan_id == 0 || event.channel >= 32 ||
            event.kind < 1 || event.kind > 3 || event.hold_policy > 2 ||
            event.digital > 1 || !std::isfinite(event.analog) ||
            !std::isfinite(event.argument)) return false;
    }
    frame = {bytes[4], bytes.subspan(HEADER_SIZE, length)};
    return true;
}

inline bool encode(std::uint8_t kind, std::span<const std::uint8_t> payload,
                   std::vector<std::uint8_t> &out) {
    if (kind == 0 || kind > 24 || payload.size() > MAX_PAYLOAD_SIZE) return false;
    out.resize(HEADER_SIZE + payload.size() + CRC_SIZE);
    out[0] = 'R'; out[1] = 'K'; out[2] = 'D'; out[3] = '6';
    out[4] = kind; out[5] = 0;
    out[6] = static_cast<std::uint8_t>(payload.size());
    out[7] = static_cast<std::uint8_t>(payload.size() >> 8);
    for (std::size_t i = 0; i < payload.size(); ++i) out[HEADER_SIZE + i] = payload[i];
    const auto crc = crc32(std::span<const std::uint8_t>(out.data(), HEADER_SIZE + payload.size()));
    for (int i = 0; i < 4; ++i)
        out[HEADER_SIZE + payload.size() + i] = static_cast<std::uint8_t>(crc >> (8 * i));
    Frame check{};
    return decode(out, check);
}

} // namespace robotkit::device_frame6
