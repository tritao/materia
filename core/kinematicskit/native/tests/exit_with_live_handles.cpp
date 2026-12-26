// Regression test: exiting with live KinematicsKit model and QP workspace
// handles must not crash during static-destruction teardown.
#include "kinematicskit.h"

#include <cassert>

int main() {
    assert(kk_api_version() == KK_API_VERSION);

    // 1. Live format-2 kinematic model (2 bodies, 1 revolute joint, 1 DOF).
    const int32_t ints[19] = {
        KK_MODEL_FORMAT, 2, 1, 1, 0, 0,
        -1, 0,          // per body: parent joint
        0, 1,           // body order
        1, 0, 1, 0, -1, // joint 0: revolute, parent=0, child=1, dof=0, no coupling
        0,              // joint order
        0,              // joint value order
        0, 0            // CSR term starts (joints + 1)
    };
    const double reals[35] = {
        // root poses (2 x 7)
        0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0,
        0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0,
        // joint 0: parent_T_joint (7), joint_T_child (7), unit axis (3), ratio, offset, Jacobian scale
        0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0,
        0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0,
        0.0, 0.0, 1.0,
        0.0, 0.0, 1.0,
        // joint constants (1)
        0.0
    };
    kk_model_handle model{0};
    assert(kk_model_create(ints, 19, reals, 35, &model) == KK_OK && model.id != 0);

    const double q[1] = {0.25};
    double poses[14]{};
    assert(kk_forward(model, q, 1, nullptr, 0, poses, 14) == KK_OK);

    // 2. Live QP workspace handle.
    kk_qp_handle qp{0};
    assert(kk_qp_create(2, &qp) == KK_OK && qp.id != 0);

    // Intentionally leave `model` and `qp` alive at process exit.
    return 0;
}
