// Regression test: exiting with live undistort-map and marker-detector handles
// must not crash during static-destruction teardown.
#include "visionkit.h"

#include <cassert>

int main() {
    assert(vk_version() == 1);

    vk_camera_model model{};
    model.struct_size = sizeof(model);
    model.width = 64;
    model.height = 48;
    model.fx = 50.0;
    model.fy = 50.0;
    model.cx = 32.0;
    model.cy = 24.0;
    model.distortion_model = VK_DISTORTION_NONE;

    vk_undistort_map map = VK_INVALID_UNDISTORT_MAP;
    vk_camera_model rectified{};
    rectified.struct_size = sizeof(rectified);
    assert(vk_undistort_map_create(&model, VK_KEEP_ALL_PIXELS, &map, &rectified) == VK_OK);
    assert(map != VK_INVALID_UNDISTORT_MAP);

    vk_marker_detector detector = VK_INVALID_MARKER_DETECTOR;
    assert(vk_marker_detector_create(VK_ARUCO_4X4_50, nullptr, &detector) == VK_OK);
    assert(detector != VK_INVALID_MARKER_DETECTOR);

    // Intentionally leave `map` and `detector` alive at process exit.
    return 0;
}
