#ifndef NATIVEKIT_SCENE_RENDER_TESTS_GPU_CHECK_HPP
#define NATIVEKIT_SCENE_RENDER_TESTS_GPU_CHECK_HPP

#include "nativekit_gpu.h"

#include <cstdio>
#include <cstdlib>

/* Whether a GPU call succeeded; a failure says which call, its nkgpu_result and NativeKit GPU's message, so a CI log
   names the cause. */
inline bool gpu_succeeded(nkgpu_result result, const char *call, const char *file, int line) {
    if (result == NKGPU_OK)
        return true;
    std::fprintf(stderr, "%s:%d: %s returned nkgpu_result %d: %s\n", file, line, call,
                 static_cast<int>(result), nkgpu_last_error());
    std::fflush(stderr);
    return false;
}

#define GPU_SUCCEEDED(...) gpu_succeeded((__VA_ARGS__), #__VA_ARGS__, __FILE__, __LINE__)
/* Aborts unless the call succeeded, whether or not assert() is compiled in. */
#define CHECK_GPU(...) (GPU_SUCCEEDED(__VA_ARGS__) ? static_cast<void>(0) : std::abort())

#endif
