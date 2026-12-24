cmake_minimum_required(VERSION 3.21)
project(scene_depth_tests_native LANGUAGES C CXX)
if(NOT DEFINED HAXEON_NATIVE_OUTPUT_DIR OR HAXEON_NATIVE_OUTPUT_DIR STREQUAL "")
    set(HAXEON_NATIVE_OUTPUT_DIR "${CMAKE_BINARY_DIR}/native")
endif()
file(MAKE_DIRECTORY "${HAXEON_NATIVE_OUTPUT_DIR}")
if(NOT DEFINED MATERIA_ROOT)
    get_filename_component(MATERIA_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../../../.." ABSOLUTE)
endif()
set(BUILD_TESTING OFF CACHE BOOL "" FORCE)
set(NK_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(NK_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
# The weld tracking tests drive a simulated robot. SimKit brings SceneKit and NativeKit with it.
set(NKSIM_BUILD_MUJOCO OFF CACHE BOOL "" FORCE)
set(RK_BUILD_SIMKIT ON CACHE BOOL "" FORCE)
set(RK_BUILD_TESTS OFF CACHE BOOL "" FORCE)
add_subdirectory("${MATERIA_ROOT}/sim/simkit" simkit)
add_subdirectory("${MATERIA_ROOT}/robotics/robotkit" robotkit)
set(DEPTH_RUNTIME_TARGETS nativekit nativekit_gpu nativekit_scene nativekit_scene_render
    nativekit_sim_core trajectory_core robotkit_runtime)
set_target_properties(${DEPTH_RUNTIME_TARGETS} PROPERTIES
    LIBRARY_OUTPUT_DIRECTORY "${HAXEON_NATIVE_OUTPUT_DIR}"
    RUNTIME_OUTPUT_DIRECTORY "${HAXEON_NATIVE_OUTPUT_DIR}")
add_custom_target(scene_depth_tests_native DEPENDS ${DEPTH_RUNTIME_TARGETS})
