#ifndef NATIVEKIT_SENSOR_SIM_H
#define NATIVEKIT_SENSOR_SIM_H

#include <stdint.h>

#include "nativekit.h"
#include "nativekit_scene.h"
#include "nativekit_scene_render.h"

#if defined(_WIN32)
#if defined(NKSENSOR_SIM_STATIC)
#define NKSENSOR_SIM_C_API
#elif defined(NKSENSOR_SIM_BUILDING_LIBRARY)
#define NKSENSOR_SIM_C_API __declspec(dllexport)
#else
#define NKSENSOR_SIM_C_API __declspec(dllimport)
#endif
#else
#define NKSENSOR_SIM_C_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef enum nksensor_result {
    NKSENSOR_OK = 0,
    NKSENSOR_ERROR_INVALID_ARGUMENT = -1,
    NKSENSOR_ERROR_INVALID_HANDLE = -2,
    NKSENSOR_ERROR_OUT_OF_MEMORY = -3,
    NKSENSOR_ERROR_SCENE = -4
} nksensor_result;

/** Nonzero opaque camera handle; destroy it when finished. */
typedef uint32_t nksensor_ray_camera NK_HANDLE NK_HANDLE_DESTROY(nksensor_ray_camera_destroy);

/**
 * A ray-traced camera with RGB and depth (SensorKit `SceneRayCameraAdapter`). Intrinsics are pixels with pixel
 * centres at integer coordinates; the image noise follows `CameraPostProcess`, the depth noise
 * `DepthNoiseConfig`. Both frames share the projection.
 */
typedef struct nksensor_ray_camera_desc {
    uint32_t struct_size NK_STRUCT_SIZE;
    uint32_t width;
    uint32_t height;
    uint32_t reserved;
    double fx, fy, cx, cy;
    double near_plane, far_plane;
    float clear_color[4];
    float exposure_stops, gain, noise_stddev, quantization, dropout_probability;
    float reserved_float;
    double depth_stddev_constant, depth_stddev_quadratic, depth_quantization, depth_dropout_probability;
    uint64_t seed;
} nksensor_ray_camera_desc;

/** World pose of the camera: SceneKit camera convention, local +X forward and +Z up. Quaternion x, y, z, w. */
typedef struct nksensor_pose {
    double position[3];
    double orientation[4];
} nksensor_pose;

NKSENSOR_SIM_C_API nksensor_result NK_CALL nksensor_ray_camera_create(
    const nksensor_ray_camera_desc *desc, nksensor_ray_camera *out_camera NK_OUT NK_OWNED);
NKSENSOR_SIM_C_API void NK_CALL nksensor_ray_camera_destroy(nksensor_ray_camera camera);

/**
 * Traces one frame of `snapshot` from `pose`, with the node poses and visibility of `view` when it is given (a
 * presentation's live poses, say). `rgb8` receives width * height * 3 bytes, top row first;
 * `depth` receives width * height float32 camera-forward metres (no return reads as the far plane). Either
 * buffer may be null with size zero to skip it. `sequence` seeds the frame's noise.
 */
NKSENSOR_SIM_C_API nksensor_result NK_CALL nksensor_ray_camera_capture(
    nksensor_ray_camera camera, nkscene_snapshot snapshot, const nkscene_render_view *NK_NULLABLE view,
    const nksensor_pose *pose, uint64_t sequence,
    uint8_t *rgb8, uint64_t rgb8_size, uint8_t *depth, uint64_t depth_size);

#ifdef __cplusplus
}
#endif

#endif
