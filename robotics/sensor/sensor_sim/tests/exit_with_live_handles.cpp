// Regression test: exiting with live SensorKit ray-camera and SceneKit handles
// across shared libraries must not crash during static-destruction teardown.
#include "nativekit_scene.h"
#include "nativekit_sensor_sim.h"

#include <cassert>
#include <cstdint>
#include <vector>

int main() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK && scene != 0);

    nkscene_snapshot snapshot = 0;
    assert(nkscene_scene_snapshot(scene, &snapshot) == NKS_OK && snapshot != 0);

    nksensor_ray_camera_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.width = 8;
    desc.height = 8;
    desc.fx = 8.0;
    desc.fy = 8.0;
    desc.cx = 3.5;
    desc.cy = 3.5;
    desc.near_plane = 0.05;
    desc.far_plane = 10.0;
    desc.clear_color[3] = 1.0f;
    desc.gain = 1.0f;

    nksensor_ray_camera camera = 0;
    assert(nksensor_ray_camera_create(&desc, &camera) == NKSENSOR_OK && camera != 0);

    std::vector<std::uint8_t> rgb(8 * 8 * 3);
    std::vector<std::uint8_t> depth(8 * 8 * sizeof(float));
    const nksensor_pose pose{{0.0, 0.0, 0.0}, {0.0, 0.0, 0.0, 1.0}};
    assert(nksensor_ray_camera_capture(camera, snapshot, nullptr, &pose, 1,
                                       rgb.data(), rgb.size(), depth.data(), depth.size()) == NKSENSOR_OK);

    // Intentionally leave `camera`, `snapshot`, and `scene` alive at process exit.
    return 0;
}
