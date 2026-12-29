#include "nativekit_sensor_sim.h"
#include "nativekit_sensor_sim.hpp"

#include <cmath>
#include <cstring>
#include <memory>
#include <mutex>
#include <new>
#include <unordered_map>

namespace {

struct RayCamera {
    std::unique_ptr<nksensor::CameraSensor> camera;
    std::unique_ptr<nksensor::DepthSensor> depth;
};

struct CameraTable {
    std::mutex mutex;
    std::unordered_map<std::uint32_t, std::shared_ptr<RayCamera>> cameras;
    std::uint32_t next = 1;
};

// Immortal handle table prevents static-destruction order hazards if the host
// process exits with live ray-camera handles across shared libraries.
CameraTable &camera_table() noexcept {
    static auto *const instance = new CameraTable();
    return *instance;
}

bool finite_positive(double value) { return std::isfinite(value) && value > 0.0; }

bool valid(const nksensor_ray_camera_desc *d) {
    if (!d || d->struct_size < sizeof(*d) || d->width == 0 || d->height == 0 || d->width > 16384 ||
        d->height > 16384 || !finite_positive(d->fx) || !finite_positive(d->fy) || !std::isfinite(d->cx) ||
        !std::isfinite(d->cy) || !finite_positive(d->near_plane) || !(d->far_plane > d->near_plane) ||
        !std::isfinite(d->far_plane))
        return false;
    for (float value : {d->clear_color[0], d->clear_color[1], d->clear_color[2], d->clear_color[3],
                        d->exposure_stops, d->gain, d->noise_stddev, d->quantization, d->dropout_probability})
        if (!std::isfinite(value))
            return false;
    for (double value : {d->depth_stddev_constant, d->depth_stddev_quadratic, d->depth_quantization,
                         d->depth_dropout_probability})
        if (!std::isfinite(value) || value < 0.0)
            return false;
    return d->gain >= 0.0f && d->noise_stddev >= 0.0f && d->quantization >= 0.0f && d->dropout_probability >= 0.0f &&
        d->dropout_probability <= 1.0f && d->depth_dropout_probability <= 1.0;
}

std::shared_ptr<RayCamera> find(nksensor_ray_camera handle) {
    auto &table = camera_table();
    std::lock_guard lock(table.mutex);
    const auto found = table.cameras.find(handle);
    return found == table.cameras.end() ? nullptr : found->second;
}

} // namespace

extern "C" NKSENSOR_SIM_C_API nksensor_result NK_CALL nksensor_ray_camera_create(
    const nksensor_ray_camera_desc *desc, nksensor_ray_camera *out_camera) {
    if (!out_camera)
        return NKSENSOR_ERROR_INVALID_ARGUMENT;
    *out_camera = 0;
    if (!valid(desc))
        return NKSENSOR_ERROR_INVALID_ARGUMENT;
    try {
        nksensor::PinholeConfig projection;
        projection.width = desc->width;
        projection.height = desc->height;
        projection.near_plane = static_cast<float>(desc->near_plane);
        projection.far_plane = static_cast<float>(desc->far_plane);
        projection.intrinsics = nksensor::PinholeIntrinsics{desc->fx, desc->fy, desc->cx, desc->cy};
        nksensor::SensorConfig config;
        config.seed = desc->seed;
        nksensor::CameraConfig camera;
        camera.projection = projection;
        std::memcpy(camera.clear_color.data(), desc->clear_color, sizeof(desc->clear_color));
        camera.post_process = {desc->exposure_stops, desc->gain, desc->noise_stddev, desc->quantization, 0.0f, 0.0f,
                               desc->dropout_probability};
        nksensor::DepthConfig depth;
        depth.projection = projection;
        depth.noise = {desc->depth_stddev_constant, desc->depth_stddev_quadratic, desc->depth_quantization,
                       desc->depth_dropout_probability};
        auto created = std::make_shared<RayCamera>();
        created->camera = std::make_unique<nksensor::CameraSensor>(config, camera);
        created->depth = std::make_unique<nksensor::DepthSensor>(config, depth);
        auto &table = camera_table();
        std::lock_guard lock(table.mutex);
        while (table.next == 0 || table.cameras.count(table.next) != 0)
            ++table.next;
        const auto handle = table.next++;
        table.cameras.emplace(handle, std::move(created));
        *out_camera = handle;
        return NKSENSOR_OK;
    } catch (const std::bad_alloc &) {
        return NKSENSOR_ERROR_OUT_OF_MEMORY;
    } catch (...) {
        return NKSENSOR_ERROR_SCENE;
    }
}

extern "C" NKSENSOR_SIM_C_API void NK_CALL nksensor_ray_camera_destroy(nksensor_ray_camera camera) {
    try {
        std::shared_ptr<RayCamera> doomed;
        auto &table = camera_table();
        std::lock_guard lock(table.mutex);
        const auto found = table.cameras.find(camera);
        if (found == table.cameras.end())
            return;
        doomed = std::move(found->second);
        table.cameras.erase(found);
    } catch (...) {
    }
}

extern "C" NKSENSOR_SIM_C_API nksensor_result NK_CALL nksensor_ray_camera_capture(
    nksensor_ray_camera handle, nkscene_snapshot snapshot, const nkscene_render_view *view,
    const nksensor_pose *pose, uint64_t sequence,
    uint8_t *rgb8, uint64_t rgb8_size, uint8_t *depth, uint64_t depth_size) {
    try {
        const auto camera = find(handle);
        if (!camera)
            return NKSENSOR_ERROR_INVALID_HANDLE;
        if (!pose)
            return NKSENSOR_ERROR_INVALID_ARGUMENT;
        const auto &projection = camera->camera->camera_config().projection;
        const auto pixels = static_cast<std::uint64_t>(projection.width) * projection.height;
        if ((rgb8 && rgb8_size != pixels * 3) || (!rgb8 && rgb8_size != 0) ||
            (depth && depth_size != pixels * sizeof(float)) || (!depth && depth_size != 0))
            return NKSENSOR_ERROR_INVALID_ARGUMENT;
        for (double value : {pose->position[0], pose->position[1], pose->position[2], pose->orientation[0],
                             pose->orientation[1], pose->orientation[2], pose->orientation[3]})
            if (!std::isfinite(value))
                return NKSENSOR_ERROR_INVALID_ARGUMENT;
        nksensor::sim::SceneRayCameraAdapter adapter;
        if (adapter.build(snapshot, view) != NKS_OK)
            return NKSENSOR_ERROR_SCENE;
        const nksensor::Pose camera_pose{{pose->position[0], pose->position[1], pose->position[2]},
                                         {pose->orientation[0], pose->orientation[1], pose->orientation[2],
                                          pose->orientation[3]}};
        nksensor::SensorTick tick;
        tick.header.sequence = sequence;
        if (rgb8) {
            std::optional<nksensor::CameraFrame> frame;
            if (adapter.capture(*camera->camera, tick, camera_pose, frame) != NKS_OK || !frame)
                return NKSENSOR_ERROR_SCENE;
            for (std::uint64_t index = 0; index < pixels; ++index)
                std::memcpy(rgb8 + index * 3, frame->rgba8.data() + index * 4, 3);
        }
        if (depth) {
            std::optional<nksensor::DepthFrame> frame;
            if (adapter.capture_depth(*camera->depth, tick, camera_pose, frame) != NKS_OK || !frame)
                return NKSENSOR_ERROR_SCENE;
            std::memcpy(depth, frame->meters.data(), depth_size);
        }
        return NKSENSOR_OK;
    } catch (const std::bad_alloc &) {
        return NKSENSOR_ERROR_OUT_OF_MEMORY;
    } catch (...) {
        return NKSENSOR_ERROR_SCENE;
    }
}
