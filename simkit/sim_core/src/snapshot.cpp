#include "internal.hpp"

#include <algorithm>

namespace {

template<class T>
nksim_result copy_value(const std::vector<T> &values, uint64_t index, T *out_value) {
    if (!out_value || !nksim::valid_struct_size(out_value->struct_size, sizeof(*out_value)))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    if (index >= values.size())
        return NKSIM_ERROR_INVALID_ARGUMENT;
    *out_value = values[static_cast<std::size_t>(index)];
    return NKSIM_OK;
}

} // namespace

extern "C" {

void NKSIM_CALL nksim_snapshot_destroy(nksim_snapshot snapshot) {
    auto &state = nksim::registry();
    std::lock_guard lock(state.mutex);
    state.snapshots.remove(snapshot);
}

nksim_result NKSIM_CALL nksim_snapshot_get_clock(nksim_snapshot snapshot,
                                                 nksim_clock *out_clock) {
    if (!out_clock || !nksim::valid_struct_size(out_clock->struct_size, sizeof(*out_clock)))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto value = nksim::resolve_snapshot(snapshot);
    if (!value)
        return NKSIM_ERROR_INVALID_HANDLE;
    value->clock.write(*out_clock);
    return NKSIM_OK;
}

nksim_result NKSIM_CALL nksim_snapshot_get_body_count(nksim_snapshot snapshot,
                                                      uint64_t *out_count) {
    if (!out_count)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto value = nksim::resolve_snapshot(snapshot);
    if (!value)
        return NKSIM_ERROR_INVALID_HANDLE;
    *out_count = value->bodies.size();
    return NKSIM_OK;
}

nksim_result NKSIM_CALL nksim_snapshot_get_features(nksim_snapshot snapshot, uint32_t *out_features) {
    if (!out_features) return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto value = nksim::resolve_snapshot(snapshot);
    if (!value) return NKSIM_ERROR_INVALID_HANDLE;
    *out_features = value->features;
    return NKSIM_OK;
}

nksim_result NKSIM_CALL nksim_snapshot_get_contact_count(nksim_snapshot snapshot,
                                                          uint64_t *out_count) {
    if (!out_count) return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto value = nksim::resolve_snapshot(snapshot);
    if (!value) return NKSIM_ERROR_INVALID_HANDLE;
    *out_count = value->contacts.size();
    return NKSIM_OK;
}

nksim_result NKSIM_CALL nksim_snapshot_get_contact(nksim_snapshot snapshot,
    uint64_t index, nksim_contact *out_contact) {
    const auto value = nksim::resolve_snapshot(snapshot);
    return value ? copy_value(value->contacts, index, out_contact) : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_CALL nksim_snapshot_get_contact_wrench(nksim_snapshot snapshot,
    uint64_t index, nksim_contact_wrench *out_wrench) {
    const auto value = nksim::resolve_snapshot(snapshot);
    return value ? copy_value(value->contact_wrenches, index, out_wrench) : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_CALL nksim_snapshot_get_contact_window(nksim_snapshot snapshot,
    nksim_body body, nksim_body counterpart, nksim_contact_window *out) {
    const auto value = nksim::resolve_snapshot(snapshot);
    if (!value) return NKSIM_ERROR_INVALID_HANDLE;
    if (!out || !nksim::valid_struct_size(out->struct_size,sizeof(*out)) || !body || !counterpart || body == counterpart)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto exists = [&](nksim_body handle) {
        return std::any_of(value->bodies.begin(),value->bodies.end(),[&](const auto& b) {return b.body == handle;});
    };
    if (!exists(body) || !exists(counterpart)) return NKSIM_ERROR_INVALID_HANDLE;
    nksim_contact_window result{}; result.struct_size = sizeof(result);
    result.body_a = counterpart; result.body_b = body;
    if (value->contact_window_available) {
        result.available = 1; result.start_time = value->clock.time-value->contact_window_duration;
        result.end_time = value->clock.time; result.substep_count = value->contact_window_substeps;
        for (const auto& pair : value->contact_windows) {
            if (!((pair.body_a == body && pair.body_b == counterpart) || (pair.body_b == body && pair.body_a == counterpart))) continue;
            result.peak_pair_load = pair.peak_pair_load;
            const double sign = pair.body_b == body ? 1 : -1;
            for (int axis = 0; axis < 3; ++axis) {
                result.impulse_on_b[axis] = sign*pair.impulse_on_b[axis];
                result.angular_impulse_world_on_b[axis] = sign*pair.angular_impulse_world_on_b[axis];
            }
            break;
        }
    }
    *out = result; return NKSIM_OK;
}

nksim_result NKSIM_CALL nksim_snapshot_get_body(nksim_snapshot snapshot, uint64_t index,
                                                nksim_body_state *out_state) {
    const auto value = nksim::resolve_snapshot(snapshot);
    return value ? copy_value(value->bodies, index, out_state) : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_CALL nksim_snapshot_get_body_page(nksim_snapshot snapshot,
                                                     uint64_t start_index,
                                                     nksim_snapshot_body_page *out_page) {
    if (!out_page || !nksim::valid_struct_size(out_page->struct_size, sizeof(*out_page)))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto value = nksim::resolve_snapshot(snapshot);
    if (!value)
        return NKSIM_ERROR_INVALID_HANDLE;
    out_page->start_index = start_index;
    out_page->count = 0;
    if (start_index >= value->bodies.size())
        return NKSIM_OK;
    const auto remaining = value->bodies.size() - static_cast<std::size_t>(start_index);
    const auto count = std::min<std::size_t>(remaining, NKSIM_SNAPSHOT_PAGE_CAPACITY);
    out_page->count = static_cast<uint32_t>(count);
    for (std::size_t index = 0; index < count; ++index)
        out_page->bodies[index] = value->bodies[static_cast<std::size_t>(start_index) + index];
    return NKSIM_OK;
}

nksim_result NKSIM_CALL nksim_snapshot_get_joint_count(nksim_snapshot snapshot,
                                                       uint64_t *out_count) {
    if (!out_count)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto value = nksim::resolve_snapshot(snapshot);
    if (!value)
        return NKSIM_ERROR_INVALID_HANDLE;
    *out_count = value->joints.size();
    return NKSIM_OK;
}

nksim_result NKSIM_CALL nksim_snapshot_get_joint(nksim_snapshot snapshot, uint64_t index,
                                                 nksim_joint_state *out_state) {
    const auto value = nksim::resolve_snapshot(snapshot);
    return value ? copy_value(value->joints, index, out_state) : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_CALL nksim_snapshot_get_joint_page(nksim_snapshot snapshot,
                                                      uint64_t start_index,
                                                      nksim_snapshot_joint_page *out_page) {
    if (!out_page || !nksim::valid_struct_size(out_page->struct_size, sizeof(*out_page)))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto value = nksim::resolve_snapshot(snapshot);
    if (!value)
        return NKSIM_ERROR_INVALID_HANDLE;
    out_page->start_index = start_index;
    out_page->count = 0;
    if (start_index >= value->joints.size())
        return NKSIM_OK;
    const auto remaining = value->joints.size() - static_cast<std::size_t>(start_index);
    const auto count = std::min<std::size_t>(remaining, NKSIM_SNAPSHOT_PAGE_CAPACITY);
    out_page->count = static_cast<uint32_t>(count);
    for (std::size_t index = 0; index < count; ++index)
        out_page->joints[index] = value->joints[static_cast<std::size_t>(start_index) + index];
    return NKSIM_OK;
}

} // extern "C"
