cmake_minimum_required(VERSION 3.24)

project(animation_viewer_native VERSION 0.1.0 LANGUAGES C CXX)

# Only what a window that draws an animated glTF needs: NativeKit with its GPU, Haxeon UI, the scene and its renderer,
# and Haxeon animation's importer and runtime.
set(NK_BUILD_SHARED ON CACHE BOOL "Build shared NativeKit libraries" FORCE)
set(NK_BUILD_GPU ON CACHE BOOL "Build NativeKit GPU" FORCE)
set(NK_BUILD_TESTS OFF CACHE BOOL "Disable dependency tests" FORCE)
set(NK_BUILD_EXAMPLES OFF CACHE BOOL "Disable dependency examples" FORCE)
set(NKUI_ENABLE_SECTION_GC ON CACHE BOOL "Keep UIKit section garbage collection enabled" FORCE)

get_filename_component(MATERIA_SOURCE_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../.." ABSOLUTE)
set(MATERIA_NATIVEKIT_DIR "${MATERIA_SOURCE_ROOT}/haxeon/vendor/nativekit")
set(MATERIA_UIKIT_DIR "${MATERIA_SOURCE_ROOT}/haxeon/packages/ui/native")

if(NOT TARGET NativeKit::nativekit)
    add_subdirectory("${MATERIA_NATIVEKIT_DIR}" nativekit)
endif()

if(NOT TARGET nativekit_ui)
    set(NKUI_NATIVEKIT_DIR "${MATERIA_NATIVEKIT_DIR}" CACHE PATH "NativeKit source for the UI package" FORCE)
    add_subdirectory("${MATERIA_UIKIT_DIR}" uikit)
endif()

set(NKSCENE_NATIVEKIT_DIR "${MATERIA_NATIVEKIT_DIR}")
set(NK_LIBRARY_TYPE SHARED)
add_subdirectory("${MATERIA_SOURCE_ROOT}/core/scenekit/scene" scene)
add_subdirectory("${MATERIA_SOURCE_ROOT}/core/scenekit/scene_render" scene_render)

set(AK_BUILD_SHARED ON CACHE BOOL "Build AnimKit as a shared library" FORCE)
set(VIEWER_OWN_BUILD_TESTING ${BUILD_TESTING})
set(BUILD_TESTING OFF)
add_subdirectory("${MATERIA_SOURCE_ROOT}/haxeon/packages/animation/native" haxeon-animation)
set(BUILD_TESTING ${VIEWER_OWN_BUILD_TESTING})

set(VIEWER_RUNTIME_TARGETS nativekit nativekit_gpu nativekit_ui nativekit_scene nativekit_scene_render animkit_core)
foreach(target_name IN LISTS VIEWER_RUNTIME_TARGETS)
    if(NOT TARGET "${target_name}")
        message(FATAL_ERROR "Animation viewer runtime did not define ${target_name}")
    endif()
    if(DEFINED HAXEON_NATIVE_OUTPUT_DIR AND NOT HAXEON_NATIVE_OUTPUT_DIR STREQUAL "")
        set_target_properties("${target_name}" PROPERTIES
            LIBRARY_OUTPUT_DIRECTORY "${HAXEON_NATIVE_OUTPUT_DIR}"
            RUNTIME_OUTPUT_DIRECTORY "${HAXEON_NATIVE_OUTPUT_DIR}"
            ARCHIVE_OUTPUT_DIRECTORY "${HAXEON_NATIVE_OUTPUT_DIR}")
    endif()
endforeach()

add_custom_target(haxeon_viewer_native
    DEPENDS ${VIEWER_RUNTIME_TARGETS}
    COMMENT "Building the animation viewer's native dependencies")
