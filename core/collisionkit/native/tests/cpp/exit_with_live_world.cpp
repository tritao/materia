// Regression test: exiting with a live collision world and interned convex
// geometry must not crash during static-destruction teardown.
#include "collisionkit.h"

#include <cstdint>
#include <cstdio>

int main() {
    ck_world_handle world{0};
    if (ck_world_create(&world) != CK_OK || world.id == 0) {
        std::printf("FAILED: ck_world_create\n");
        return 1;
    }

    uint32_t body_a = 0;
    uint32_t body_b = 0;
    if (ck_add_body(world, 0, &body_a) != CK_OK || ck_add_body(world, 0, &body_b) != CK_OK) {
        std::printf("FAILED: ck_add_body\n");
        return 1;
    }

    const double identity[7] = {0, 0, 0, 0, 0, 0, 1};
    const double box_params[3] = {0.1, 0.1, 0.1};
    const double tetra[12] = {
        0.0, 0.0, 0.0,
        0.2, 0.0, 0.0,
        0.0, 0.2, 0.0,
        0.0, 0.0, 0.2,
    };

    uint32_t obj_a = 0;
    uint32_t obj_b = 0;
    if (ck_add_shape(world, int32_t(body_a), identity, 7, CK_SHAPE_BOX, box_params, 3, &obj_a) != CK_OK ||
        ck_add_convex(world, int32_t(body_b), identity, 7, tetra, 12, &obj_b) != CK_OK) {
        std::printf("FAILED: add geometry\n");
        return 1;
    }

    const double poses[14] = {
        0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0,
        0.5, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0,
    };
    int32_t pairs[8]{};
    uint32_t count = 0;
    if (ck_set_body_poses(world, 0, poses, 14) != CK_OK || ck_check(world, 0.0, pairs, 8, &count) != CK_OK ||
        count != 0) {
        std::printf("FAILED: ck_check\n");
        return 1;
    }

    // Intentionally leave `world` and its interned convex vertex backing alive at process exit.
    return 0;
}
