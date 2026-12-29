#include "kinematicskit.h"

#include <Eigen/Dense>

#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <limits>
#include <vector>

namespace {

int g_checks = 0;

void check(bool condition, const char *message, int line) {
    ++g_checks;
    if (!condition) {
        std::fprintf(stderr, "FAIL [line %d]: %s\n", line, message);
        std::abort();
    }
}

#define CHECK(expr) check((expr), #expr, __LINE__)

constexpr double kInf = std::numeric_limits<double>::infinity();
constexpr double kNaN = std::numeric_limits<double>::quiet_NaN();

struct DeterministicRng {
    uint32_t state;
    explicit DeterministicRng(uint32_t seed) : state(seed) {}
    double signed_unit() {
        state = (state * 1103515245u + 12345u) & 0x7fffffffu;
        return (static_cast<double>(state) / 2147483647.0) * 2.0 - 1.0;
    }
};

struct PackedModel {
    std::vector<int32_t> ints;
    std::vector<double> reals;
};

void push_identity_pose(std::vector<double> &reals) {
    reals.insert(reals.end(), {0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0});
}

void push_translation_pose(std::vector<double> &reals, double x, double y, double z) {
    reals.insert(reals.end(), {x, y, z, 0.0, 0.0, 0.0, 1.0});
}

// 4 bodies (root, b0, b1, b2), 3 joints:
//   j0: revolute about Z at origin, dof 0
//   j1: prismatic along X at (0, 0, 0.5), dof 1
//   j2: revolute about Y at (0.3, 0, 0), summed coupling: 2.0*q0 - 0.5*q1 + 0.1
//   (also tests fixed-style offset and frame table size 1)
PackedModel make_coupled_arm() {
    PackedModel m;
    const int32_t bodies = 4, joints = 3, dofs = 2, frames = 1, terms = 4;
    // Header: [format=2, bodies, joints, dofs, frames, terms]
    m.ints = {KK_MODEL_FORMAT, bodies, joints, dofs, frames, terms};
    // body parent joint
    m.ints.insert(m.ints.end(), {-1, 0, 1, 2});
    // body order
    m.ints.insert(m.ints.end(), {0, 1, 2, 3});
    // joints: kind (0 fixed, 1 rev, 2 pris), parent, child, dof, source (-1 none, -2 sum)
    m.ints.insert(m.ints.end(), {1, 0, 1, 0, -1});
    m.ints.insert(m.ints.end(), {2, 1, 2, 1, -1});
    m.ints.insert(m.ints.end(), {1, 2, 3, -1, -2});
    // joint order, joint value order
    m.ints.insert(m.ints.end(), {0, 1, 2});
    m.ints.insert(m.ints.end(), {0, 1, 2});
    // frame body
    m.ints.push_back(3);
    // CSR term starts (joints + 1)
    m.ints.insert(m.ints.end(), {0, 1, 2, 4});
    // term DOFs
    m.ints.insert(m.ints.end(), {0, 1, 0, 1});

    // root poses (4 * 7)
    for (int i = 0; i < bodies; ++i) push_identity_pose(m.reals);
    // j0: parent_T_joint, joint_T_child, axis, ratio, offset, scale
    push_identity_pose(m.reals);
    push_identity_pose(m.reals);
    m.reals.insert(m.reals.end(), {0.0, 0.0, 1.0, 0.0, 0.0, 1.0});
    // j1
    push_translation_pose(m.reals, 0.0, 0.0, 0.5);
    push_identity_pose(m.reals);
    m.reals.insert(m.reals.end(), {1.0, 0.0, 0.0, 0.0, 0.0, 1.0});
    // j2 (summed coupling)
    push_translation_pose(m.reals, 0.3, 0.0, 0.0);
    push_translation_pose(m.reals, 0.25, 0.0, 0.1);
    m.reals.insert(m.reals.end(), {0.0, 1.0, 0.0, 0.0, 0.0, 1.0});
    // frame offset (1 * 7)
    push_translation_pose(m.reals, 0.1, 0.0, 0.0);
    // joint constants (joints)
    m.reals.insert(m.reals.end(), {0.0, 0.0, 0.1});
    // term scales (terms)
    m.reals.insert(m.reals.end(), {1.0, 1.0, 2.0, -0.5});
    return m;
}

// 7-DOF Z/Y alternating collaborative arm (same geometry as NativeKinematicsTests.hx).
PackedModel make_seven_dof_arm() {
    PackedModel m;
    const int32_t bodies = 8, joints = 7, dofs = 7, frames = 1, terms = 7;
    const double offsets[6] = {0.34, 0.0, 0.4, 0.0, 0.4, 0.0};
    m.ints = {KK_MODEL_FORMAT, bodies, joints, dofs, frames, terms};
    m.ints.push_back(-1);
    for (int32_t j = 0; j < joints; ++j) m.ints.push_back(j);
    for (int32_t b = 0; b < bodies; ++b) m.ints.push_back(b);
    for (int32_t j = 0; j < joints; ++j) {
        m.ints.insert(m.ints.end(), {1, j, j + 1, j, -1});
    }
    for (int32_t j = 0; j < joints; ++j) m.ints.push_back(j);
    for (int32_t j = 0; j < joints; ++j) m.ints.push_back(j);
    m.ints.push_back(7);
    for (int32_t j = 0; j <= joints; ++j) m.ints.push_back(j);
    for (int32_t j = 0; j < joints; ++j) m.ints.push_back(j);

    for (int32_t b = 0; b < bodies; ++b) push_identity_pose(m.reals);
    for (int32_t j = 0; j < joints; ++j) {
        push_translation_pose(m.reals, 0.0, 0.0, j == 0 ? 0.0 : offsets[j - 1]);
        push_identity_pose(m.reals);
        if (j % 2 == 0) m.reals.insert(m.reals.end(), {0.0, 0.0, 1.0, 0.0, 0.0, 1.0});
        else m.reals.insert(m.reals.end(), {0.0, 1.0, 0.0, 0.0, 0.0, 1.0});
    }
    push_translation_pose(m.reals, 0.0, 0.0, 0.126);
    for (int32_t j = 0; j < joints; ++j) m.reals.push_back(0.0);
    for (int32_t j = 0; j < joints; ++j) m.reals.push_back(1.0);
    return m;
}

Eigen::VectorXd exact_damped_step(const std::vector<double> &jac, uint32_t rows, uint32_t width,
                                  const std::vector<double> &res, double damping) {
    Eigen::Map<const Eigen::Matrix<double, Eigen::Dynamic, Eigen::Dynamic, Eigen::RowMajor>> J(jac.data(), rows, width);
    Eigen::Map<const Eigen::VectorXd> e(res.data(), rows);
    Eigen::MatrixXd H = J.transpose() * J;
    H.diagonal().array() += damping * damping;
    Eigen::VectorXd g = J.transpose() * e;
    return H.ldlt().solve(g);
}

void test_api_version_and_model_lifecycle() {
    CHECK(kk_api_version() == KK_API_VERSION);

    auto packed = make_coupled_arm();
    kk_model_handle model{999};
    CHECK(kk_model_create(packed.ints.data(), uint32_t(packed.ints.size()),
                          packed.reals.data(), uint32_t(packed.reals.size()), nullptr)
          == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_model_create(nullptr, 0, packed.reals.data(), uint32_t(packed.reals.size()), &model)
          == KK_ERROR_INVALID_ARGUMENT);
    CHECK(model.id == 0);
    CHECK(kk_model_create(packed.ints.data(), 3, packed.reals.data(), uint32_t(packed.reals.size()), &model)
          == KK_ERROR_INVALID_ARGUMENT);

    // Unknown format version.
    auto bad_ints = packed.ints;
    bad_ints[0] = 99;
    CHECK(kk_model_create(bad_ints.data(), uint32_t(bad_ints.size()),
                          packed.reals.data(), uint32_t(packed.reals.size()), &model)
          == KK_ERROR_INVALID_ARGUMENT);

    // Bad CSR end.
    bad_ints = packed.ints;
    const size_t csr_start = 6 + 2 * 4 + 7 * 3 + 1;
    bad_ints[csr_start + 3] += 1;
    CHECK(kk_model_create(bad_ints.data(), uint32_t(bad_ints.size()),
                          packed.reals.data(), uint32_t(packed.reals.size()), &model)
          == KK_ERROR_INVALID_ARGUMENT);

    // Out-of-range term DOF.
    bad_ints = packed.ints;
    bad_ints.back() = 2;
    CHECK(kk_model_create(bad_ints.data(), uint32_t(bad_ints.size()),
                          packed.reals.data(), uint32_t(packed.reals.size()), &model)
          == KK_ERROR_INVALID_ARGUMENT);

    // Non-finite real.
    auto bad_reals = packed.reals;
    bad_reals[0] = kNaN;
    CHECK(kk_model_create(packed.ints.data(), uint32_t(packed.ints.size()),
                          bad_reals.data(), uint32_t(bad_reals.size()), &model)
          == KK_ERROR_INVALID_ARGUMENT);

    // Valid creation, destroy, double-destroy, and generation-checked handle reuse.
    CHECK(kk_model_create(packed.ints.data(), uint32_t(packed.ints.size()),
                          packed.reals.data(), uint32_t(packed.reals.size()), &model) == KK_OK);
    CHECK(model.id != 0);
    const kk_model_handle stale = model;
    kk_model_destroy(kk_model_handle{0});
    kk_model_destroy(model);
    kk_model_destroy(model); // idempotent double destroy

    double q[2] = {0.0, 0.0};
    double poses[28];
    CHECK(kk_forward(stale, q, 2, nullptr, 0, poses, 28) == KK_ERROR_INVALID_HANDLE);

    kk_model_handle model2{0};
    CHECK(kk_model_create(packed.ints.data(), uint32_t(packed.ints.size()),
                          packed.reals.data(), uint32_t(packed.reals.size()), &model2) == KK_OK);
    CHECK(model2.id != stale.id); // generation incremented
    CHECK(kk_forward(stale, q, 2, nullptr, 0, poses, 28) == KK_ERROR_INVALID_HANDLE);
    CHECK(kk_forward(model2, q, 2, nullptr, 0, poses, 28) == KK_OK);

    // Invalid argument checks on kk_forward.
    CHECK(kk_forward(model2, nullptr, 2, nullptr, 0, poses, 28) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_forward(model2, q, 1, nullptr, 0, poses, 28) == KK_ERROR_INVALID_ARGUMENT);
    double bad_q[2] = {kNaN, 0.0};
    CHECK(kk_forward(model2, bad_q, 2, nullptr, 0, poses, 28) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_forward(model2, q, 2, nullptr, 0, nullptr, 28) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_forward(model2, q, 2, nullptr, 0, poses, 21) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_forward(model2, q, 2, nullptr, 28, poses, 28) == KK_ERROR_INVALID_ARGUMENT);
    double bad_roots[28] = {};
    bad_roots[3] = kInf;
    CHECK(kk_forward(model2, q, 2, bad_roots, 28, poses, 28) == KK_ERROR_INVALID_ARGUMENT);

    // Root pose override applies to root body.
    double roots[28] = {};
    for (int b = 0; b < 4; ++b) roots[7 * b + 6] = 1.0;
    roots[0] = 1.5; roots[1] = -2.0; roots[2] = 0.25;
    CHECK(kk_forward(model2, q, 2, roots, 28, poses, 28) == KK_OK);
    CHECK(std::abs(poses[0] - 1.5) < 1e-12 && std::abs(poses[1] + 2.0) < 1e-12 &&
          std::abs(poses[2] - 0.25) < 1e-12);

    // Finite-difference Jacobian verification (including summed coupling and shuffled columns).
    const double q_test[2] = {0.4, -0.15};
    CHECK(kk_forward(model2, q_test, 2, nullptr, 0, poses, 28) == KK_OK);
    const double point[3] = {poses[21] + 0.12, poses[22] - 0.07, poses[23] + 0.21};
    const int32_t columns[2] = {1, 0};
    double jac[12];
    CHECK(kk_point_jacobian(stale, q_test, 2, 3, point, 3, columns, 2, jac, 12) == KK_ERROR_INVALID_HANDLE);
    CHECK(kk_point_jacobian(model2, q_test, 1, 3, point, 3, columns, 2, jac, 12) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_point_jacobian(model2, q_test, 2, 4, point, 3, columns, 2, jac, 12) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_point_jacobian(model2, q_test, 2, 3, nullptr, 3, columns, 2, jac, 12) == KK_ERROR_INVALID_ARGUMENT);
    const int32_t dup_cols[2] = {0, 0};
    CHECK(kk_point_jacobian(model2, q_test, 2, 3, point, 3, dup_cols, 2, jac, 12) == KK_ERROR_INVALID_ARGUMENT);
    const int32_t oob_cols[2] = {0, 2};
    CHECK(kk_point_jacobian(model2, q_test, 2, 3, point, 3, oob_cols, 2, jac, 12) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_point_jacobian(model2, q_test, 2, 3, point, 3, columns, 2, jac, 6) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_point_jacobian(model2, q_test, 2, 3, point, 3, columns, 2, jac, 12) == KK_OK);

    // Local point attached to body 3 corresponding to world `point`.
    Eigen::Quaterniond qb(poses[27], poses[24], poses[25], poses[26]);
    Eigen::Vector3d pb(poses[21], poses[22], poses[23]);
    Eigen::Vector3d local_pt = qb.conjugate() * (Eigen::Vector3d(point) - pb);
    const double eps = 1e-6;
    for (int col = 0; col < 2; ++col) {
        const int dof = columns[col];
        double qp_v[2] = {q_test[0], q_test[1]};
        double qm_v[2] = {q_test[0], q_test[1]};
        qp_v[dof] += eps;
        qm_v[dof] -= eps;
        double pp[28], pm[28];
        CHECK(kk_forward(model2, qp_v, 2, nullptr, 0, pp, 28) == KK_OK);
        CHECK(kk_forward(model2, qm_v, 2, nullptr, 0, pm, 28) == KK_OK);
        Eigen::Quaterniond q_plus(pp[27], pp[24], pp[25], pp[26]);
        Eigen::Quaterniond q_minus(pm[27], pm[24], pm[25], pm[26]);
        Eigen::Vector3d wp = Eigen::Vector3d(pp[21], pp[22], pp[23]) + q_plus * local_pt;
        Eigen::Vector3d wm = Eigen::Vector3d(pm[21], pm[22], pm[23]) + q_minus * local_pt;
        Eigen::Vector3d v_fd = (wp - wm) / (2.0 * eps);
        for (int r = 0; r < 3; ++r) {
            CHECK(std::abs(jac[r * 2 + col] - v_fd[r]) < 1e-6);
        }
    }

    kk_model_destroy(model2);
}

void test_zero_dof_model() {
    PackedModel m;
    // 1 root body, 0 joints, 0 dofs, 0 frames, 0 terms.
    m.ints = {KK_MODEL_FORMAT, 1, 0, 0, 0, 0, -1, 0, 0};
    push_translation_pose(m.reals, 1.0, 2.0, 3.0);
    kk_model_handle model{0};
    CHECK(kk_model_create(m.ints.data(), uint32_t(m.ints.size()),
                          m.reals.data(), uint32_t(m.reals.size()), &model) == KK_OK);
    double poses[7] = {};
    CHECK(kk_forward(model, nullptr, 0, nullptr, 0, poses, 7) == KK_OK);
    CHECK(poses[0] == 1.0 && poses[1] == 2.0 && poses[2] == 3.0 && poses[6] == 1.0);
    kk_model_destroy(model);
}

void test_qp_lifecycle_and_invalid_args() {
    kk_qp_handle qp{42};
    CHECK(kk_qp_create(4, nullptr) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_qp_create(0, &qp) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(qp.id == 0);
    CHECK(kk_qp_create(4097, &qp) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(qp.id == 0);

    CHECK(kk_qp_create(3, &qp) == KK_OK);
    CHECK(qp.id != 0);

    std::vector<double> J(6, 0.0), e(2, 0.0), lo(3, -1.0), hi(3, 1.0), step(3, 0.0);
    int32_t status = -1;
    uint32_t iters = 0;

    // Invalid handles.
    CHECK(kk_qp_solve(kk_qp_handle{0}, J.data(), 6, e.data(), 2, lo.data(), 3, hi.data(), 3,
                      0.05, 1e-9, 1000, step.data(), 3, &status, &iters) == KK_ERROR_INVALID_HANDLE);
    CHECK(kk_qp_set_rows(kk_qp_handle{0}, nullptr, 0, nullptr, 0, nullptr, 0) == KK_ERROR_INVALID_HANDLE);
    CHECK(kk_qp_relaxed(kk_qp_handle{0}, nullptr, 0) == KK_ERROR_INVALID_HANDLE);

    // Null outputs & dimension mismatches.
    CHECK(kk_qp_solve(qp, J.data(), 6, e.data(), 2, lo.data(), 3, hi.data(), 3,
                      0.05, 1e-9, 1000, nullptr, 3, &status, &iters) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_qp_solve(qp, J.data(), 6, e.data(), 2, lo.data(), 3, hi.data(), 3,
                      0.05, 1e-9, 1000, step.data(), 3, nullptr, &iters) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_qp_solve(qp, J.data(), 6, e.data(), 2, lo.data(), 3, hi.data(), 3,
                      0.05, 1e-9, 1000, step.data(), 3, &status, nullptr) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_qp_solve(qp, J.data(), 6, e.data(), 2, lo.data(), 3, hi.data(), 3,
                      0.05, 1e-9, 1000, step.data(), 2, &status, &iters) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_qp_solve(qp, J.data(), 6, e.data(), 2, lo.data(), 2, hi.data(), 3,
                      0.05, 1e-9, 1000, step.data(), 3, &status, &iters) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_qp_solve(qp, J.data(), 6, e.data(), 2, lo.data(), 3, hi.data(), 2,
                      0.05, 1e-9, 1000, step.data(), 3, &status, &iters) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_qp_solve(qp, nullptr, 6, e.data(), 2, lo.data(), 3, hi.data(), 3,
                      0.05, 1e-9, 1000, step.data(), 3, &status, &iters) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_qp_solve(qp, J.data(), 5, e.data(), 2, lo.data(), 3, hi.data(), 3,
                      0.05, 1e-9, 1000, step.data(), 3, &status, &iters) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_qp_solve(qp, J.data(), 6, nullptr, 2, lo.data(), 3, hi.data(), 3,
                      0.05, 1e-9, 1000, step.data(), 3, &status, &iters) == KK_ERROR_INVALID_ARGUMENT);

    // Invalid scalars & bounds.
    CHECK(kk_qp_solve(qp, J.data(), 6, e.data(), 2, lo.data(), 3, hi.data(), 3,
                      -0.01, 1e-9, 1000, step.data(), 3, &status, &iters) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_qp_solve(qp, J.data(), 6, e.data(), 2, lo.data(), 3, hi.data(), 3,
                      kNaN, 1e-9, 1000, step.data(), 3, &status, &iters) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_qp_solve(qp, J.data(), 6, e.data(), 2, lo.data(), 3, hi.data(), 3,
                      0.05, 0.0, 1000, step.data(), 3, &status, &iters) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_qp_solve(qp, J.data(), 6, e.data(), 2, lo.data(), 3, hi.data(), 3,
                      0.05, kInf, 1000, step.data(), 3, &status, &iters) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_qp_solve(qp, J.data(), 6, e.data(), 2, lo.data(), 3, hi.data(), 3,
                      0.05, 1e-9, 0, step.data(), 3, &status, &iters) == KK_ERROR_INVALID_ARGUMENT);
    auto bad_lo = lo; bad_lo[1] = kNaN;
    CHECK(kk_qp_solve(qp, J.data(), 6, e.data(), 2, bad_lo.data(), 3, hi.data(), 3,
                      0.05, 1e-9, 1000, step.data(), 3, &status, &iters) == KK_ERROR_INVALID_ARGUMENT);
    bad_lo[1] = kInf;
    CHECK(kk_qp_solve(qp, J.data(), 6, e.data(), 2, bad_lo.data(), 3, hi.data(), 3,
                      0.05, 1e-9, 1000, step.data(), 3, &status, &iters) == KK_ERROR_INVALID_ARGUMENT);
    auto bad_hi = hi; bad_hi[2] = -kInf;
    CHECK(kk_qp_solve(qp, J.data(), 6, e.data(), 2, lo.data(), 3, bad_hi.data(), 3,
                      0.05, 1e-9, 1000, step.data(), 3, &status, &iters) == KK_ERROR_INVALID_ARGUMENT);
    auto bad_j = J; bad_j[0] = kInf;
    CHECK(kk_qp_solve(qp, bad_j.data(), 6, e.data(), 2, lo.data(), 3, hi.data(), 3,
                      0.05, 1e-9, 1000, step.data(), 3, &status, &iters) == KK_ERROR_INVALID_ARGUMENT);
    auto bad_e = e; bad_e[0] = kNaN;
    CHECK(kk_qp_solve(qp, J.data(), 6, bad_e.data(), 2, lo.data(), 3, hi.data(), 3,
                      0.05, 1e-9, 1000, step.data(), 3, &status, &iters) == KK_ERROR_INVALID_ARGUMENT);

    // Invalid constraint rows.
    double C[3] = {1.0, 0.0, 0.0};
    double rl[1] = {-1.0}, ru[1] = {1.0};
    CHECK(kk_qp_set_rows(qp, C, 2, rl, 1, ru, 1) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_qp_set_rows(qp, C, 3, rl, 1, ru, 2) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_qp_set_rows(qp, nullptr, 3, rl, 1, ru, 1) == KK_ERROR_INVALID_ARGUMENT);
    double C_bad[3] = {1.0, kNaN, 0.0};
    CHECK(kk_qp_set_rows(qp, C_bad, 3, rl, 1, ru, 1) == KK_ERROR_INVALID_ARGUMENT);
    double rl_bad[1] = {2.0};
    CHECK(kk_qp_set_rows(qp, C, 3, rl_bad, 1, ru, 1) == KK_ERROR_INVALID_ARGUMENT);
    rl_bad[0] = kInf;
    CHECK(kk_qp_set_rows(qp, C, 3, rl_bad, 1, ru, 1) == KK_ERROR_INVALID_ARGUMENT);
    double ru_bad[1] = {-kInf};
    CHECK(kk_qp_set_rows(qp, C, 3, rl, 1, ru_bad, 1) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_qp_relaxed(qp, nullptr, 1) == KK_ERROR_INVALID_ARGUMENT);
    CHECK(kk_qp_relaxed(qp, nullptr, 0) == KK_OK);

    // Destroy & stale handle check.
    const kk_qp_handle stale = qp;
    kk_qp_destroy(kk_qp_handle{0});
    kk_qp_destroy(qp);
    kk_qp_destroy(qp);
    CHECK(kk_qp_solve(stale, J.data(), 6, e.data(), 2, lo.data(), 3, hi.data(), 3,
                      0.05, 1e-9, 1000, step.data(), 3, &status, &iters) == KK_ERROR_INVALID_HANDLE);
    CHECK(kk_qp_set_rows(stale, nullptr, 0, nullptr, 0, nullptr, 0) == KK_ERROR_INVALID_HANDLE);
    CHECK(kk_qp_relaxed(stale, nullptr, 0) == KK_ERROR_INVALID_HANDLE);
}

void test_unconstrained_and_damped_accuracy() {
    DeterministicRng rng(21);
    const uint32_t rows = 6, width = 7;
    kk_qp_handle qp{0};
    CHECK(kk_qp_create(width, &qp) == KK_OK);
    const std::vector<double> lo(width, -kInf), hi(width, kInf);
    std::vector<double> step(width, 0.0);
    double worst = 0.0;
    for (int trial = 0; trial < 20; ++trial) {
        std::vector<double> J(rows * width), e(rows);
        for (double &v : J) v = rng.signed_unit();
        for (double &v : e) v = rng.signed_unit() * 2.0;
        int32_t status = -1;
        uint32_t iters = 0;
        const double damping = 0.05;
        CHECK(kk_qp_solve(qp, J.data(), uint32_t(J.size()), e.data(), rows,
                          lo.data(), width, hi.data(), width, damping, 1e-9, 10000,
                          step.data(), width, &status, &iters) == KK_OK);
        CHECK(status == KK_QP_SOLVED);
        Eigen::VectorXd expected = exact_damped_step(J, rows, width, e, damping);
        for (uint32_t i = 0; i < width; ++i) {
            worst = std::max(worst, std::abs(step[i] - expected[i]));
        }
    }
    CHECK(worst < 1e-6);

    // Zero rows with null pointers (pure damping toward zero, and into an offset box).
    // With H = damping^2 * I = 0.01 * I and eps_abs = 1e-9, stationarity bounds |x| <= 1e-7.
    int32_t status = -1;
    uint32_t iters = 0;
    const std::vector<double> offset_lo = {0.1, -0.5, 0.0, 0.2, -1.0, -0.3, 0.4};
    const std::vector<double> offset_hi = {0.5, -0.2, 0.5, 0.8, -0.4, 0.3, 0.9};
    CHECK(kk_qp_solve(qp, nullptr, 0, nullptr, 0, lo.data(), width, hi.data(), width,
                      0.1, 1e-9, 1000, step.data(), width, &status, &iters) == KK_OK);
    CHECK(status == KK_QP_SOLVED);
    for (double v : step) CHECK(std::abs(v) < 1e-6);

    CHECK(kk_qp_solve(qp, nullptr, 0, nullptr, 0, offset_lo.data(), width, offset_hi.data(), width,
                      0.1, 1e-9, 1000, step.data(), width, &status, &iters) == KK_OK);
    CHECK(status == KK_QP_SOLVED);
    for (uint32_t i = 0; i < width; ++i) {
        const double expected = std::min(std::max(0.0, offset_lo[i]), offset_hi[i]);
        CHECK(std::abs(step[i] - expected) < 1e-6);
    }

    // Exact undamped square system.
    kk_qp_handle sq{0};
    CHECK(kk_qp_create(3, &sq) == KK_OK);
    const std::vector<double> Js = {3.0, 0.5, -0.2, 0.1, 2.0, 0.4, -0.3, 0.2, 4.0};
    const std::vector<double> es = {1.0, -0.5, 2.0};
    const std::vector<double> lo3(3, -kInf), hi3(3, kInf);
    std::vector<double> xs(3, 0.0);
    CHECK(kk_qp_solve(sq, Js.data(), 9, es.data(), 3, lo3.data(), 3, hi3.data(), 3,
                      0.0, 1e-10, 5000, xs.data(), 3, &status, &iters) == KK_OK);
    CHECK(status == KK_QP_SOLVED);
    Eigen::VectorXd ref_sq = exact_damped_step(Js, 3, 3, es, 0.0);
    for (int i = 0; i < 3; ++i) CHECK(std::abs(xs[i] - ref_sq[i]) < 1e-8);

    // Overdetermined system (6x3).
    const std::vector<double> Jo = {1.0, 0.2, -0.1,  0.3, 1.5, 0.4,  -0.2, 0.1, 1.8,
                                    0.7, -0.3, 0.5,  -0.6, 0.8, 0.2,  0.4, -0.5, 0.9};
    const std::vector<double> eo = {0.5, -0.3, 0.8, 0.1, -0.4, 0.2};
    CHECK(kk_qp_solve(sq, Jo.data(), 18, eo.data(), 6, lo3.data(), 3, hi3.data(), 3,
                      0.02, 1e-10, 5000, xs.data(), 3, &status, &iters) == KK_OK);
    CHECK(status == KK_QP_SOLVED);
    Eigen::VectorXd ref_ov = exact_damped_step(Jo, 6, 3, eo, 0.02);
    for (int i = 0; i < 3; ++i) CHECK(std::abs(xs[i] - ref_ov[i]) < 1e-7);

    kk_qp_destroy(sq);
    kk_qp_destroy(qp);
}

void test_box_bounds_limits_and_status() {
    DeterministicRng rng(22);
    const uint32_t rows = 6, width = 7;
    const double damping = 0.05;
    kk_qp_handle qp{0};
    CHECK(kk_qp_create(width, &qp) == KK_OK);
    int bounds_hit = 0;
    for (int trial = 0; trial < 20; ++trial) {
        std::vector<double> J(rows * width), e(rows), lo(width), hi(width), x(width);
        for (double &v : J) v = rng.signed_unit();
        for (double &v : e) v = rng.signed_unit() * 2.0;
        for (uint32_t i = 0; i < width; ++i) {
            lo[i] = -0.2 - 0.3 * (rng.signed_unit() + 1.0);
            hi[i] = 0.2 + 0.3 * (rng.signed_unit() + 1.0);
        }
        int32_t status = -1;
        uint32_t iters = 0;
        CHECK(kk_qp_solve(qp, J.data(), uint32_t(J.size()), e.data(), rows,
                          lo.data(), width, hi.data(), width, damping, 1e-9, 10000,
                          x.data(), width, &status, &iters) == KK_OK);
        CHECK(status == KK_QP_SOLVED);
        for (uint32_t i = 0; i < width; ++i) {
            CHECK(x[i] >= lo[i] && x[i] <= hi[i]);
            double grad = damping * damping * x[i];
            for (uint32_t r = 0; r < rows; ++r) {
                double jx = 0.0;
                for (uint32_t c = 0; c < width; ++c) jx += J[r * width + c] * x[c];
                grad += J[r * width + i] * (jx - e[r]);
            }
            if (x[i] <= lo[i] + 1e-5) {
                ++bounds_hit;
                CHECK(grad >= -1e-6);
            } else if (x[i] >= hi[i] - 1e-5) {
                ++bounds_hit;
                CHECK(grad <= 1e-6);
            } else {
                CHECK(std::abs(grad) <= 1e-6);
            }
        }
    }
    CHECK(bounds_hit > 10);

    // Offset box excluding zero, with changing task scales.
    kk_qp_handle qp2{0};
    CHECK(kk_qp_create(2, &qp2) == KK_OK);
    const double root = std::sqrt(0.75);
    for (double scale : {1.0, 1000.0, 0.01, 1.0}) {
        const double J[4] = {scale, 0.5 * scale, 0.0, root * scale};
        const double e[2] = {0.005 * scale, -0.0005 * scale / root};
        const double lo[2] = {0.0005, 0.0008};
        const double hi[2] = {0.0009, 0.0012};
        double x[2] = {};
        int32_t status = -1;
        uint32_t iters = 0;
        CHECK(kk_qp_solve(qp2, J, 4, e, 2, lo, 2, hi, 2, 0.0, 1e-9, 10000, x, 2, &status, &iters) == KK_OK);
        CHECK(status == KK_QP_SOLVED);
        CHECK(std::abs(x[0] - hi[0]) < 1e-8 && std::abs(x[1] - hi[1]) < 1e-8);
    }

    // Equal lower/upper bound pins variable; mixed finite/infinite bounds work.
    {
        const double J[4] = {1.0, 0.0, 0.0, 1.0};
        const double e[2] = {5.0, -5.0};
        const double lo[2] = {0.25, -kInf};
        const double hi[2] = {0.25, -0.5};
        double x[2] = {};
        int32_t status = -1;
        uint32_t iters = 0;
        CHECK(kk_qp_solve(qp2, J, 4, e, 2, lo, 2, hi, 2, 0.0, 1e-9, 10000, x, 2, &status, &iters) == KK_OK);
        CHECK(status == KK_QP_SOLVED);
        CHECK(x[0] == 0.25 && std::abs(x[1] - (-5.0)) < 1e-7);
    }

    // Infeasible box bounds (lower > upper) return KK_QP_INFEASIBLE.
    {
        const double J[4] = {1.0, 0.0, 0.0, 1.0};
        const double e[2] = {0.0, 0.0};
        const double lo[2] = {1.0, -1.0};
        const double hi[2] = {0.0, 1.0};
        double x[2] = {};
        int32_t status = -1;
        uint32_t iters = 0;
        CHECK(kk_qp_solve(qp2, J, 4, e, 2, lo, 2, hi, 2, 0.1, 1e-9, 5000, x, 2, &status, &iters) == KK_OK);
        CHECK(status == KK_QP_INFEASIBLE && iters == 0);
        CHECK(x[0] == 0.0 && x[1] == 0.0);
    }

    // Iteration budget exhaustion returns KK_QP_MAX_ITERATIONS and recovers on next solve.
    {
        DeterministicRng rng2(23);
        std::vector<double> J(rows * width), e(rows);
        for (double &v : J) v = rng2.signed_unit();
        for (double &v : e) v = rng2.signed_unit() * 2.0;
        const std::vector<double> lo(width, -0.3), hi(width, 0.3);
        std::vector<double> x(width);
        int32_t status = -1;
        uint32_t iters1 = 0, iters2 = 0, iters_limited = 0;
        CHECK(kk_qp_solve(qp, J.data(), uint32_t(J.size()), e.data(), rows,
                          lo.data(), width, hi.data(), width, 0.05, 1e-12, 1,
                          x.data(), width, &status, &iters_limited) == KK_OK);
        CHECK(status == KK_QP_MAX_ITERATIONS);
        for (uint32_t i = 0; i < width; ++i) CHECK(std::isfinite(x[i]) && x[i] >= lo[i] && x[i] <= hi[i]);

        // Fresh warm-start check.
        kk_qp_handle ws{0};
        CHECK(kk_qp_create(width, &ws) == KK_OK);
        CHECK(kk_qp_solve(ws, J.data(), uint32_t(J.size()), e.data(), rows,
                          lo.data(), width, hi.data(), width, 0.05, 1e-9, 10000,
                          x.data(), width, &status, &iters1) == KK_OK);
        CHECK(status == KK_QP_SOLVED);
        CHECK(kk_qp_solve(ws, J.data(), uint32_t(J.size()), e.data(), rows,
                          lo.data(), width, hi.data(), width, 0.05, 1e-9, 10000,
                          x.data(), width, &status, &iters2) == KK_OK);
        CHECK(status == KK_QP_SOLVED && iters2 <= iters1);
        kk_qp_destroy(ws);
    }

    kk_qp_destroy(qp2);
    kk_qp_destroy(qp);
}

void test_linear_inequality_rows_relaxation_and_rebuild() {
    kk_qp_handle qp{0};
    CHECK(kk_qp_create(2, &qp) == KK_OK);
    const double J[4] = {1.0, 0.0, 0.0, 1.0};
    const double e[2] = {2.0, 2.0};
    const double lo[2] = {-5.0, -5.0};
    const double hi[2] = {5.0, 5.0};
    double x[2] = {};
    int32_t status = -1;
    uint32_t iters = 0;

    // Upper-bounded inequality: x0 + x1 <= 1.0 -> optimal is (0.5, 0.5).
    {
        const double C[2] = {1.0, 1.0};
        const double rl[1] = {-kInf};
        const double ru[1] = {1.0};
        int32_t relaxed[1] = {-1};
        CHECK(kk_qp_set_rows(qp, C, 2, rl, 1, ru, 1) == KK_OK);
        CHECK(kk_qp_solve(qp, J, 4, e, 2, lo, 2, hi, 2, 0.0, 1e-9, 10000, x, 2, &status, &iters) == KK_OK);
        CHECK(status == KK_QP_SOLVED);
        CHECK(std::abs(x[0] - 0.5) < 1e-6 && std::abs(x[1] - 0.5) < 1e-6);
        CHECK(kk_qp_relaxed(qp, relaxed, 1) == KK_OK && relaxed[0] == 0);
    }

    // Two-sided band + second constraint (row count rebuild 1 -> 2):
    //   0.2 <= x0 - x1 <= 0.4,  -inf <= x0 + x1 <= 1.0
    // Optimal (unconstrained optimum (2,2) projected): x0 + x1 = 1.0, x0 - x1 = 0.2 -> (0.6, 0.4).
    {
        const double C[4] = {1.0, -1.0, 1.0, 1.0};
        const double rl[2] = {0.2, -kInf};
        const double ru[2] = {0.4, 1.0};
        int32_t relaxed[2] = {-1, -1};
        CHECK(kk_qp_set_rows(qp, C, 4, rl, 2, ru, 2) == KK_OK);
        CHECK(kk_qp_solve(qp, J, 4, e, 2, lo, 2, hi, 2, 0.0, 1e-9, 10000, x, 2, &status, &iters) == KK_OK);
        CHECK(status == KK_QP_SOLVED);
        CHECK(x[0] - x[1] >= 0.2 - 1e-6 && x[0] - x[1] <= 0.4 + 1e-6);
        CHECK(x[0] + x[1] <= 1.0 + 1e-6);
        CHECK(std::abs(x[0] - 0.6) < 1e-5 && std::abs(x[1] - 0.4) < 1e-5);
        CHECK(kk_qp_relaxed(qp, relaxed, 2) == KK_OK && relaxed[0] == 0 && relaxed[1] == 0);
    }

    // Equality-like narrow constraint (l == u): x0 + x1 == 0.8, x0 == x1 -> (0.4, 0.4).
    {
        const double C[4] = {1.0, 1.0, 1.0, -1.0};
        const double rl[2] = {0.8, 0.0};
        const double ru[2] = {0.8, 0.0};
        int32_t relaxed[2] = {-1, -1};
        CHECK(kk_qp_set_rows(qp, C, 4, rl, 2, ru, 2) == KK_OK);
        CHECK(kk_qp_solve(qp, J, 4, e, 2, lo, 2, hi, 2, 0.0, 1e-9, 10000, x, 2, &status, &iters) == KK_OK);
        CHECK(status == KK_QP_SOLVED);
        CHECK(std::abs(x[0] - 0.4) < 1e-6 && std::abs(x[1] - 0.4) < 1e-6);
        CHECK(kk_qp_relaxed(qp, relaxed, 2) == KK_OK && relaxed[0] == 0 && relaxed[1] == 0);
    }

    // Infeasible hard rows with box bounds: row 0 requires x0 >= 1.5 (impossible with x0 <= 1),
    // row 1 requires x1 <= 0.5 (easily feasible). Relaxation flags row 0 only.
    {
        const double box_lo[2] = {-1.0, -1.0};
        const double box_hi[2] = {1.0, 1.0};
        const double C[4] = {1.0, 0.0, 0.0, 1.0};
        const double rl[2] = {1.5, -kInf};
        const double ru[2] = {kInf, 0.5};
        int32_t relaxed[2] = {0, 0};
        CHECK(kk_qp_set_rows(qp, C, 4, rl, 2, ru, 2) == KK_OK);
        CHECK(kk_qp_solve(qp, J, 4, e, 2, box_lo, 2, box_hi, 2, 0.01, 1e-6, 1000, x, 2, &status, &iters) == KK_OK);
        CHECK(status == KK_QP_SOLVED);
        CHECK(x[0] >= box_lo[0] && x[0] <= box_hi[0] && x[1] >= box_lo[1] && x[1] <= box_hi[1]);
        CHECK(std::abs(x[0] - 1.0) < 1e-4); // pushed hard against upper bound to minimize slack
        CHECK(kk_qp_relaxed(qp, relaxed, 2) == KK_OK);
        CHECK(relaxed[0] == 1 && relaxed[1] == 0);
    }

    // Infeasible box bounds with active rows still report KK_QP_INFEASIBLE immediately.
    {
        const double box_lo[2] = {2.0, -1.0};
        const double box_hi[2] = {1.0, 1.0};
        const double C[2] = {1.0, 1.0};
        const double rl[1] = {-1.0}, ru[1] = {1.0};
        int32_t relaxed[1] = {1};
        CHECK(kk_qp_set_rows(qp, C, 2, rl, 1, ru, 1) == KK_OK);
        CHECK(kk_qp_solve(qp, J, 4, e, 2, box_lo, 2, box_hi, 2, 0.01, 1e-8, 5000, x, 2, &status, &iters) == KK_OK);
        CHECK(status == KK_QP_INFEASIBLE && iters == 0);
        CHECK(kk_qp_relaxed(qp, relaxed, 1) == KK_OK && relaxed[0] == 0);
    }

    // Repeated shape rebuilds: 2 -> 5 -> 0 -> 3 -> 0, then verify unconstrained solve restored.
    for (uint32_t m : {5u, 0u, 3u, 0u}) {
        std::vector<double> C(m * 2, 0.0), rl(m, -10.0), ru(m, 10.0);
        for (uint32_t r = 0; r < m; ++r) {
            C[r * 2 + (r % 2)] = 1.0;
        }
        CHECK(kk_qp_set_rows(qp, m ? C.data() : nullptr, m * 2,
                             m ? rl.data() : nullptr, m,
                             m ? ru.data() : nullptr, m) == KK_OK);
        CHECK(kk_qp_solve(qp, J, 4, e, 2, lo, 2, hi, 2, 0.0, 1e-9, 10000, x, 2, &status, &iters) == KK_OK);
        CHECK(status == KK_QP_SOLVED);
        CHECK(std::abs(x[0] - 2.0) < 1e-6 && std::abs(x[1] - 2.0) < 1e-6);
        std::vector<int32_t> relaxed(m, -1);
        CHECK(kk_qp_relaxed(qp, m ? relaxed.data() : nullptr, m) == KK_OK);
        for (int32_t flag : relaxed) CHECK(flag == 0);
    }

    kk_qp_destroy(qp);
}

void test_multi_dof_widths_and_ik_loop() {
    // Exercise buffer allocation/deallocation and repeated solves across multiple widths.
    DeterministicRng rng(99);
    for (uint32_t width : {1u, 3u, 7u, 14u, 32u}) {
        kk_qp_handle qp{0};
        CHECK(kk_qp_create(width, &qp) == KK_OK);
        const uint32_t rows = 6;
        std::vector<double> J(rows * width), e(rows), lo(width, -0.5), hi(width, 0.5), x(width);
        for (double &v : J) v = rng.signed_unit();
        for (double &v : e) v = rng.signed_unit();
        int32_t status = -1;
        uint32_t iters = 0;
        CHECK(kk_qp_solve(qp, J.data(), uint32_t(J.size()), e.data(), rows,
                          lo.data(), width, hi.data(), width, 0.05, 1e-8, 5000,
                          x.data(), width, &status, &iters) == KK_OK);
        CHECK(status == KK_QP_SOLVED);
        for (uint32_t i = 0; i < width; ++i) CHECK(std::isfinite(x[i]) && x[i] >= lo[i] && x[i] <= hi[i]);
        // Add a constraint row, solve, clear, destroy.
        std::vector<double> C(width, 1.0 / double(width));
        const double rl[1] = {-0.25}, ru[1] = {0.25};
        CHECK(kk_qp_set_rows(qp, C.data(), width, rl, 1, ru, 1) == KK_OK);
        CHECK(kk_qp_solve(qp, J.data(), uint32_t(J.size()), e.data(), rows,
                          lo.data(), width, hi.data(), width, 0.05, 1e-8, 5000,
                          x.data(), width, &status, &iters) == KK_OK);
        CHECK(status == KK_QP_SOLVED);
        int32_t relaxed[1] = {-1};
        CHECK(kk_qp_relaxed(qp, relaxed, 1) == KK_OK && relaxed[0] == 0);
        kk_qp_destroy(qp);
    }

    // End-to-end 7-DOF differential IK position loop: kk_forward -> kk_point_jacobian -> kk_qp_solve.
    auto packed = make_seven_dof_arm();
    kk_model_handle model{0};
    kk_qp_handle qp{0};
    CHECK(kk_model_create(packed.ints.data(), uint32_t(packed.ints.size()),
                          packed.reals.data(), uint32_t(packed.reals.size()), &model) == KK_OK);
    CHECK(kk_qp_create(7, &qp) == KK_OK);

    const double q_goal[7] = {0.4, 0.7, -0.3, -1.1, 0.5, 0.9, 0.2};
    double poses[8 * 7];
    CHECK(kk_forward(model, q_goal, 7, nullptr, 0, poses, 56) == KK_OK);
    const double target[3] = {poses[49], poses[50], poses[51]};

    double q[7] = {0.1, 0.3, 0.0, -0.6, 0.0, 0.4, 0.0};
    const int32_t cols[7] = {0, 1, 2, 3, 4, 5, 6};
    const double dt = 0.02, v_max = 1.5, q_lim = 2.9;
    double initial_err = 0.0, final_err = 0.0;
    for (int step_idx = 0; step_idx < 120; ++step_idx) {
        CHECK(kk_forward(model, q, 7, nullptr, 0, poses, 56) == KK_OK);
        const double cur[3] = {poses[49], poses[50], poses[51]};
        const double res[3] = {
            0.5 * (target[0] - cur[0]) / dt,
            0.5 * (target[1] - cur[1]) / dt,
            0.5 * (target[2] - cur[2]) / dt,
        };
        const double err = std::sqrt(
            (target[0] - cur[0]) * (target[0] - cur[0]) +
            (target[1] - cur[1]) * (target[1] - cur[1]) +
            (target[2] - cur[2]) * (target[2] - cur[2]));
        if (step_idx == 0) initial_err = err;
        final_err = err;

        double J6[6 * 7];
        CHECK(kk_point_jacobian(model, q, 7, 7, cur, 3, cols, 7, J6, 42) == KK_OK);
        double lo[7], hi[7], dq[7];
        for (int i = 0; i < 7; ++i) {
            lo[i] = std::max(-v_max, (-q_lim - q[i]) / dt);
            hi[i] = std::min(v_max, (q_lim - q[i]) / dt);
        }
        int32_t status = -1;
        uint32_t iters = 0;
        CHECK(kk_qp_solve(qp, J6, 21, res, 3, lo, 7, hi, 7, 0.02, 1e-8, 5000, dq, 7, &status, &iters) == KK_OK);
        CHECK(status == KK_QP_SOLVED);
        for (int i = 0; i < 7; ++i) {
            CHECK(dq[i] >= lo[i] && dq[i] <= hi[i]);
            q[i] += dq[i] * dt;
            CHECK(q[i] >= -q_lim - 1e-12 && q[i] <= q_lim + 1e-12);
        }
    }
    CHECK(initial_err > 0.1 && final_err < 1e-4);

    kk_qp_destroy(qp);
    kk_model_destroy(model);
}

} // namespace

int main() {
    test_api_version_and_model_lifecycle();
    test_zero_dof_model();
    test_qp_lifecycle_and_invalid_args();
    test_unconstrained_and_damped_accuracy();
    test_box_bounds_limits_and_status();
    test_linear_inequality_rows_relaxation_and_rebuild();
    test_multi_dof_widths_and_ik_loop();
    std::printf("kinematicskit_qp_ik_tests: %d checks passed\n", g_checks);
    return 0;
}
