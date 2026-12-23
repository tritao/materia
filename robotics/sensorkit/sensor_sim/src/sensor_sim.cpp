#include "nativekit_sensor_sim.hpp"

#include <algorithm>
#include <cmath>
#include <utility>
#include <vector>

namespace nksensor::sim {
namespace {

bool find_body(nksim_snapshot snapshot, nksim_body wanted, nksim_body_state &out_state) noexcept {
    std::uint64_t body_count = 0;
    if (nksim_snapshot_get_body_count(snapshot, &body_count) != NKSIM_OK)
        return false;

    for (std::uint64_t index = 0; index < body_count; ++index) {
        nksim_body_state state{};
        state.struct_size = sizeof(state);
        if (nksim_snapshot_get_body(snapshot, index, &state) != NKSIM_OK)
            return false;
        if (state.body == wanted) {
            out_state = state;
            return true;
        }
    }
    return false;
}

Vec3 vector_from_array(const double value[3]) noexcept {
    return {value[0], value[1], value[2]};
}

double quaternion_norm(Quaternion value) noexcept {
    return std::sqrt(value.x * value.x + value.y * value.y + value.z * value.z +
                     value.w * value.w);
}

Vec3 rotate(Quaternion orientation, Vec3 value) noexcept {
    const auto norm = quaternion_norm(orientation);
    if (!(norm > 0.0) || !std::isfinite(norm))
        return value;
    const auto x = orientation.x / norm;
    const auto y = orientation.y / norm;
    const auto z = orientation.z / norm;
    const auto w = orientation.w / norm;
    const auto tx = 2.0 * (y * value.z - z * value.y);
    const auto ty = 2.0 * (z * value.x - x * value.z);
    const auto tz = 2.0 * (x * value.y - y * value.x);
    return {
        value.x + w * tx + (y * tz - z * ty),
        value.y + w * ty + (z * tx - x * tz),
        value.z + w * tz + (x * ty - y * tx)};
}

Vec3 rotate_inverse(Quaternion orientation, Vec3 value) noexcept {
    return rotate({-orientation.x, -orientation.y, -orientation.z, orientation.w}, value);
}

} // namespace

ImuTruthAdapter::ImuTruthAdapter(nksim_body body, Vec3 gravity) noexcept
    : body_(body), gravity_(gravity) {}

std::optional<ImuTruth> ImuTruthAdapter::read(nksim_snapshot snapshot) noexcept {
    if (snapshot == NKSIM_INVALID_SNAPSHOT) {
        last_result_ = NKSIM_ERROR_INVALID_HANDLE;
        return std::nullopt;
    }

    nksim_clock clock{};
    clock.struct_size = sizeof(clock);
    last_result_ = nksim_snapshot_get_clock(snapshot, &clock);
    if (last_result_ != NKSIM_OK)
        return std::nullopt;

    nksim_body_state state{};
    state.struct_size = sizeof(state);
    if (!find_body(snapshot, body_, state)) {
        last_result_ = NKSIM_ERROR_STALE_ID;
        return std::nullopt;
    }

    ImuTruth truth;
    truth.time = clock.time;
    truth.pose.position = vector_from_array(state.position);
    truth.pose.orientation = {
        state.rotation[0], state.rotation[1], state.rotation[2], state.rotation[3]};
    truth.linear_velocity = vector_from_array(state.linear_velocity);
    truth.angular_velocity = vector_from_array(state.angular_velocity);
    truth.gravity = gravity_;

    const auto delta_time = truth.time - previous_time_;
    if (has_previous_ && delta_time > 0.0 && std::isfinite(delta_time)) {
        truth.linear_acceleration =
            (truth.linear_velocity - previous_linear_velocity_) * (1.0 / delta_time);
    }

    previous_linear_velocity_ = truth.linear_velocity;
    previous_time_ = truth.time;
    has_previous_ = true;
    last_result_ = NKSIM_OK;
    return truth;
}

void ImuTruthAdapter::reset() noexcept {
    previous_linear_velocity_ = {};
    previous_time_ = 0.0;
    has_previous_ = false;
    last_result_ = NKSIM_OK;
}

SceneLidarAdapter::~SceneLidarAdapter() {
    reset();
}

SceneLidarAdapter::SceneLidarAdapter(SceneLidarAdapter &&other) noexcept
    : index_(other.index_) {
    other.index_ = 0;
}

SceneLidarAdapter &SceneLidarAdapter::operator=(SceneLidarAdapter &&other) noexcept {
    if (this == &other)
        return *this;
    reset();
    index_ = other.index_;
    other.index_ = 0;
    return *this;
}

nkscene_result SceneLidarAdapter::build(nkscene_snapshot snapshot) noexcept {
    nkscene_render_spatial_index candidate = 0;
    const auto result = nkscene_render_spatial_index_create(snapshot, &candidate);
    if (result != NKS_OK)
        return result;
    reset();
    index_ = candidate;
    return NKS_OK;
}

void SceneLidarAdapter::reset() noexcept {
    if (index_ != 0) {
        nkscene_render_spatial_index_destroy(index_);
        index_ = 0;
    }
}

nkscene_result SceneLidarAdapter::scan(LidarSensor &sensor, const SensorTick &tick,
                                        const Pose &sensor_pose,
                                        std::optional<LidarScan> &out_scan) const {
    out_scan.reset();
    /* A dropped sensor tick produces no measurement and must not spend time
     * traversing the scene. This also matches the camera adapters. */
    if (tick.dropped)
        return NKS_OK;
    if (!ready())
        return NKS_ERROR_INVALID_STATE;

    const auto local_rays = sensor.rays();
    std::vector<nkscene_render_ray> world_rays;
    world_rays.reserve(local_rays.size());
    for (const auto &local_ray : local_rays) {
        const auto world_origin = sensor_pose.position +
                                  rotate(sensor_pose.orientation, local_ray.origin);
        const auto world_direction = rotate(sensor_pose.orientation, local_ray.direction);
        world_rays.push_back({
            {static_cast<float>(world_origin.x), static_cast<float>(world_origin.y),
             static_cast<float>(world_origin.z)},
            {static_cast<float>(world_direction.x), static_cast<float>(world_direction.y),
             static_cast<float>(world_direction.z)}});
    }

    std::vector<nkscene_render_pick_result> results(local_rays.size());
    const auto result = nkscene_render_spatial_index_pick_rays(
        index_, world_rays.data(), world_rays.size(), results.data());
    if (result != NKS_OK)
        return result;

    std::vector<LidarHit> hits(local_rays.size());
    for (std::size_t index = 0; index < local_rays.size(); ++index) {
        const auto &pick = results[index];
        if (!pick.node.value)
            continue;
        const Vec3 world_point{
            pick.world_position[0], pick.world_position[1], pick.world_position[2]};
        const auto local_point = rotate_inverse(
            sensor_pose.orientation, world_point - sensor_pose.position);
        hits[index].hit = true;
        hits[index].range = pick.depth;
        hits[index].point = local_point;
    }

    out_scan = sensor.sample(tick, hits);
    return NKS_OK;
}

SceneRayCameraAdapter::~SceneRayCameraAdapter() {
    reset();
}

SceneRayCameraAdapter::SceneRayCameraAdapter(SceneRayCameraAdapter &&other) noexcept
    : index_(other.index_) {
    other.index_ = 0;
}

SceneRayCameraAdapter &SceneRayCameraAdapter::operator=(SceneRayCameraAdapter &&other) noexcept {
    if (this == &other)
        return *this;
    reset();
    index_ = other.index_;
    other.index_ = 0;
    return *this;
}

nkscene_result SceneRayCameraAdapter::build(nkscene_snapshot snapshot, const nkscene_render_view *view) noexcept {
    nkscene_render_spatial_index candidate = 0;
    const auto result = view ? nkscene_render_spatial_index_create_with_view(snapshot, view, &candidate)
                             : nkscene_render_spatial_index_create(snapshot, &candidate);
    if (result != NKS_OK)
        return result;
    reset();
    index_ = candidate;
    return NKS_OK;
}

void SceneRayCameraAdapter::reset() noexcept {
    if (index_ != 0) {
        nkscene_render_spatial_index_destroy(index_);
        index_ = 0;
    }
}

nkscene_result SceneRayCameraAdapter::trace(const PinholeConfig &projection, const Pose &camera_pose,
                                            std::vector<nkscene_render_surface_sample> &samples,
                                            std::vector<double> &forward_scale) const {
    if (!ready())
        return NKS_ERROR_INVALID_STATE;
    const auto k = pinhole_intrinsics(projection);
    const auto count = static_cast<std::size_t>(projection.width) * projection.height;
    std::vector<nkscene_render_ray> rays(count);
    forward_scale.assign(count, 1.0);
    const auto origin = camera_pose.position;
    // Optical centres may lie on their housing face. Float scene transforms
    // can place that face a few ulps ahead; start 10 micrometres outside it.
    constexpr double surface_bias = 1e-5;
    for (std::uint32_t y = 0; y < projection.height; ++y) {
        for (std::uint32_t x = 0; x < projection.width; ++x) {
            // Image right is camera -Y and image down is camera -Z.
            const Vec3 local{1.0, -(x - k.cx) / k.fx, -(y - k.cy) / k.fy};
            const auto length = std::sqrt(local.x * local.x + local.y * local.y + local.z * local.z);
            const auto direction = rotate(camera_pose.orientation, local);
            const auto index = static_cast<std::size_t>(y) * projection.width + x;
            // A unit ray's distance times this is the camera-forward distance.
            forward_scale[index] = 1.0 / length;
            rays[index] = {{static_cast<float>(origin.x + surface_bias * direction.x / length),
                            static_cast<float>(origin.y + surface_bias * direction.y / length),
                            static_cast<float>(origin.z + surface_bias * direction.z / length)},
                           {static_cast<float>(direction.x / length), static_cast<float>(direction.y / length),
                            static_cast<float>(direction.z / length)}};
        }
    }
    samples.assign(count, {});
    const auto status = nkscene_render_spatial_index_sample_rays(index_, rays.data(), rays.size(), samples.data());
    if (status == NKS_OK)
        for (auto &sample : samples)
            if (sample.hit) sample.depth += surface_bias;
    return status;
}

nkscene_result SceneRayCameraAdapter::capture(CameraSensor &sensor, const SensorTick &tick,
                                              const Pose &camera_pose,
                                              std::optional<CameraFrame> &out_frame) const {
    out_frame.reset();
    if (tick.dropped)
        return NKS_OK;
    const auto &config = sensor.camera_config();
    std::vector<nkscene_render_surface_sample> samples;
    std::vector<double> forward_scale;
    const auto count = static_cast<std::size_t>(config.projection.width) * config.projection.height;
    std::vector<std::array<float, 4>> integrated(count);
    // A colour pixel integrates its footprint. Point sampling aliases small
    // printed markers and biases the subpixel corners used for calibration.
    constexpr int side = 4;
    const auto intrinsics = pinhole_intrinsics(config.projection);
    for (int row = 0; row < side; ++row) for (int column = 0; column < side; ++column) {
        auto projection = config.projection;
        auto shifted = intrinsics;
        shifted.cx -= (column + 0.5) / side - 0.5;
        shifted.cy -= (row + 0.5) / side - 0.5;
        projection.intrinsics = shifted;
        const auto result = trace(projection, camera_pose, samples, forward_scale);
        if (result != NKS_OK) return result;
        for (std::size_t index = 0; index < samples.size(); ++index) {
            const auto &sample = samples[index];
            auto &pixel = integrated[index];
            if (!sample.hit || sample.depth * forward_scale[index] > config.projection.far_plane) {
                for (std::size_t channel = 0; channel < 4; ++channel)
                    pixel[channel] += config.clear_color[channel];
                continue;
            }
            const auto &position = sample.world_position;
            const Vec3 back{camera_pose.position.x - position[0], camera_pose.position.y - position[1],
                            camera_pose.position.z - position[2]};
            const auto distance = std::sqrt(back.x * back.x + back.y * back.y + back.z * back.z);
            const auto incidence = distance > 0.0
                ? std::max(0.0, (back.x * sample.normal[0] + back.y * sample.normal[1] + back.z * sample.normal[2]) / distance)
                : 1.0;
            const auto light = ambient + (1.0f - ambient) * static_cast<float>(incidence);
            for (std::size_t channel = 0; channel < 3; ++channel)
                pixel[channel] += sample.albedo[channel] * light;
            pixel[3] += 1.0f;
        }
    }
    std::vector<std::uint8_t> rgba(count * 4);
    for (std::size_t index = 0; index < count; ++index)
        for (std::size_t channel = 0; channel < 4; ++channel)
            rgba[index * 4 + channel] = static_cast<std::uint8_t>(std::lround(
                std::clamp(integrated[index][channel] / (side * side), 0.0f, 1.0f) * 255.0f));
    sensor.apply_post_process_cpu(rgba, tick.header.sequence);
    out_frame = sensor.sample(tick, rgba);
    return out_frame ? NKS_OK : NKS_ERROR_INVALID_ARGUMENT;
}

nkscene_result SceneRayCameraAdapter::capture_depth(DepthSensor &sensor, const SensorTick &tick,
                                                    const Pose &camera_pose,
                                                    std::optional<DepthFrame> &out_frame) const {
    out_frame.reset();
    if (tick.dropped)
        return NKS_OK;
    const auto &projection = sensor.depth_config().projection;
    std::vector<nkscene_render_surface_sample> samples;
    std::vector<double> forward_scale;
    const auto result = trace(projection, camera_pose, samples, forward_scale);
    if (result != NKS_OK)
        return result;
    std::vector<float> meters(samples.size(), projection.far_plane);
    for (std::size_t index = 0; index < samples.size(); ++index)
        if (samples[index].hit)
            meters[index] = static_cast<float>(std::clamp(samples[index].depth * forward_scale[index],
                static_cast<double>(projection.near_plane), static_cast<double>(projection.far_plane)));
    sensor.apply_noise_cpu(meters, tick.header.sequence);
    out_frame = sensor.sample(tick, meters);
    return out_frame ? NKS_OK : NKS_ERROR_INVALID_ARGUMENT;
}

} // namespace nksensor::sim
