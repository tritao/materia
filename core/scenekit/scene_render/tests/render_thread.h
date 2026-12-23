#ifndef NATIVEKIT_SCENE_RENDER_TESTS_RENDER_THREAD_H
#define NATIVEKIT_SCENE_RENDER_TESTS_RENDER_THREAD_H

#include "nativekit.h"

/* For tests that draw to the window outside surface frames, on the thread that called nk_init. With a dedicated render
 * thread, GTK's frame target names a framebuffer of that thread's GL context. Framebuffers are not shared between
 * contexts, so a window pass begun on the UI thread would bind an unrelated or empty one. These tests therefore ask GTK
 * to render on its UI thread; the other backends render only on their default thread. */
static inline nk_render_thread nkscene_test_render_thread(void) {
#if defined(__linux__) && !defined(__ANDROID__)
    return NK_RENDER_THREAD_UI;
#else
    return NK_RENDER_THREAD_DEFAULT;
#endif
}

#endif
