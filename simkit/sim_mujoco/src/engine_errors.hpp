#pragma once

#include <mujoco/mujoco.h>
#include <cstdio>
#include <cstdlib>
#include <mutex>

namespace nksim_mujoco::engine_errors {
struct Failure {};
inline thread_local unsigned scope_depth = 0;
inline std::once_flag installed;
inline void (*previous_error)(const char*) = nullptr;

// The embedded engine's callback is global; interception belongs only to
// scoped calls on this thread. Preserve an existing foreign error handler.
inline void on_error(const char* message) {
    if (scope_depth) {
        std::fprintf(stderr,"NativeKit MuJoCo failure: %s\n",message ? message : "unknown engine error");
        throw Failure{};
    }
    if (previous_error) previous_error(message);
    std::fprintf(stderr,"MuJoCo error: %s\n",message ? message : "unknown engine error");
    std::exit(EXIT_FAILURE); // MuJoCo error callbacks must never return.
}

class Scope {
public:
    Scope() {
        std::call_once(installed,[] {previous_error = mju_user_error; mju_user_error = on_error;});
        ++scope_depth;
    }
    ~Scope() {--scope_depth;}
    Scope(const Scope&) = delete;
    Scope& operator=(const Scope&) = delete;
};
}
