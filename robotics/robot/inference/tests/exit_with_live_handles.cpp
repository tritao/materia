// Regression test: exiting with a live ONNX Runtime inference session (and its
// background worker thread) must not crash during static-destruction teardown.
#include "robotkit_inference.h"

#include <cassert>
#include <cstdint>
#include <vector>

int main() {
    rk_inference_options options{};
    options.struct_size = sizeof(options);
    options.intra_op_threads = 1;

    rk_inference_session session = 0;
    assert(rk_inference_create(RK_INFERENCE_FIXTURE, &options, &session) == RK_OK);
    assert(session != 0);

    float zeros[48]{};
    std::vector<uint8_t> output(48);
    uint32_t size = static_cast<uint32_t>(output.size());
    assert(rk_inference_run(session, reinterpret_cast<const uint8_t*>(zeros), sizeof(zeros),
                            output.data(), &size) == RK_OK);
    assert(size == 48);

    // Intentionally leave `session` (and its worker thread) alive at process exit.
    return 0;
}
