// Regression test: exiting with a live ONNX Runtime policy handle must not crash
// during static-destruction teardown (Ort::Env must not be torn down before live sessions).
#include "robotkit_policy.h"

#include <cassert>
#include <cstring>
#include <memory>

int main() {
    rk_policy policy = RK_INVALID_POLICY;
    assert(rk_policy_create(RK_POLICY_FIXTURES "/affine_state.onnx", &policy) == RK_OK);
    assert(policy != RK_INVALID_POLICY);

    auto io = std::make_unique<rk_policy_io>();
    std::memset(io.get(), 0, sizeof(rk_policy_io));
    io->struct_size = sizeof(rk_policy_io);
    io->inputs[0] = 1.0;
    io->inputs[1] = 2.0;
    io->inputs[2] = -1.0;
    assert(rk_policy_run(policy, io.get()) == RK_OK);

    // Intentionally leave `policy` alive at process exit.
    return 0;
}
