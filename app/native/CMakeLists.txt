cmake_minimum_required(VERSION 3.21)

project(materia_reference_editor_native VERSION 0.1.0 LANGUAGES C CXX)

# The editor's native runtime: SceneKit, SimKit, RobotKit and AnimKit, which link NativeKit's targets.
#
# In the app's runner every native package is one CMake graph (haxeon/docs/design/PROJECT_BUILDS.md): NativeKit, the UI,
# MotionKit and TrajectoryKit come from their own packages, added before this one, and are used here as they are. Built on
# its own (Haxeon's per-package native cache, which `hl` runs of build/host/main.hl load from), this project adds them itself.
set(NK_BUILD_SHARED ON CACHE BOOL "Build shared NativeKit libraries" FORCE)
set(NK_BUILD_GPU ON CACHE BOOL "Build NativeKit GPU" FORCE)
set(NK_BUILD_TESTS OFF CACHE BOOL "Disable dependency tests in the app build" FORCE)
set(NK_BUILD_EXAMPLES OFF CACHE BOOL "Disable dependency examples in the app build" FORCE)
set(NKUI_ENABLE_SECTION_GC ON CACHE BOOL "Keep UIKit section garbage collection enabled" FORCE)

# The HashLink profiler reads a thread's stack by following its frame-pointer chain. A thread stopped in native code can
# only be attributed to the Haxe function that called it if the native code keeps frame pointers, so build every library
# the editor loads with them (the cost is a register and a few instructions per call).
if(NOT MSVC)
    add_compile_options(-fno-omit-frame-pointer)
endif()

if(NOT DEFINED MATERIA_ROOT)
    get_filename_component(MATERIA_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../.." ABSOLUTE)
endif()
set(MATERIA_NATIVEKIT_DIR "${MATERIA_ROOT}/haxeon/vendor/nativekit")
set(MATERIA_UIKIT_DIR "${MATERIA_ROOT}/haxeon/packages/ui/native")

set(NK_USE_SYSTEM_CURL ON CACHE BOOL "Enable HTTP for Moonraker" FORCE)
if(CMAKE_SYSTEM_NAME STREQUAL "Linux")
    find_package(CURL REQUIRED)
endif()
if(NOT TARGET NativeKit::nativekit)
    add_subdirectory("${MATERIA_NATIVEKIT_DIR}" nativekit)
endif()

if(NOT TARGET nativekit_ui)
    set(NKUI_NATIVEKIT_DIR "${MATERIA_NATIVEKIT_DIR}" CACHE PATH "NativeKit source for the UI package" FORCE)
    add_subdirectory("${MATERIA_UIKIT_DIR}" uikit)
endif()

# Build the scene model and spatial queries used by the editor document.
set(NKSCENE_NATIVEKIT_DIR "${MATERIA_NATIVEKIT_DIR}")
set(NK_LIBRARY_TYPE SHARED)
add_subdirectory("${MATERIA_ROOT}/core/scene/scene" scene)
add_subdirectory("${MATERIA_ROOT}/core/scene/scene_render" scene_render)

# Sensor editing can atomically compile and rebuild the same RobotKit/SimKit
# runtime used by robotd. Reuse the already-created SceneKit targets instead of
# adding the complete dependency graph a second time.
set(RK_BUILD_SHARED ON CACHE BOOL "Build RobotKit as a shared library" FORCE)
set(RK_BUILD_TESTS OFF CACHE BOOL "Disable RobotKit tests in the app build" FORCE)
set(RK_BUILD_SIMKIT ON CACHE BOOL "Enable the SimKit-backed RobotKit runtime" FORCE)
# Cell cameras detect markers and boards and calibrate through VisionKit. Its OpenCV comes from the prefix in
# VISIONKIT_OPENCV_DIR when set, or is built once into this build tree.
set(RK_BUILD_VISIONKIT ON CACHE BOOL "Build VisionKit for camera perception" FORCE)
set(VK_BUILD_TESTS OFF CACHE BOOL "Disable VisionKit tests in the app build" FORCE)
set(VK_BUILD_CALIBRATE OFF CACHE BOOL "Disable the VisionKit calibration CLI in the app build" FORCE)
set(MATERIA_ENABLE_MUJOCO ON CACHE BOOL "Build the MuJoCo backend for application simulation" FORCE)
set(NKSIM_BUILD_MUJOCO ${MATERIA_ENABLE_MUJOCO} CACHE BOOL "Build selectable MuJoCo backend" FORCE)
set(NK_SIM_MUJOCO_USE_VENDORED ON CACHE BOOL "Use SimKit's pinned MuJoCo" FORCE)
set(NK_MUJOCO_SOURCE_DIR "${MATERIA_ROOT}/sim/sim/vendor/mujoco" CACHE PATH
    "Path to the pinned MuJoCo checkout" FORCE)
set(MUJOCO_ENABLE_LTO OFF CACHE BOOL "Keep MuJoCo compatible with the application linker" FORCE)
set(NK_LIBRARY_TYPE SHARED)
add_subdirectory("${MATERIA_ROOT}/sim/sim/sim_core" sim_core)
if(MATERIA_ENABLE_MUJOCO)
    add_subdirectory("${MATERIA_ROOT}/sim/sim/sim_mujoco" sim_mujoco)
endif()
add_subdirectory("${MATERIA_ROOT}/robotics/robot" robotkit)
if(NOT TARGET motionkit_core)
    set(MATERIA_MOTIONKIT_BUILD_TESTING ${BUILD_TESTING})
    set(BUILD_TESTING OFF)
    add_subdirectory("${MATERIA_ROOT}/robotics/motion/native" motionkit)
    set(BUILD_TESTING ${MATERIA_MOTIONKIT_BUILD_TESTING})
endif()

# SensorKit models the cell's cameras: a ray-traced camera over the simulation's SceneKit scene.
add_subdirectory("${MATERIA_ROOT}/robotics/sensor/sensor_core" sensor_core)
add_subdirectory("${MATERIA_ROOT}/robotics/sensor/sensor_sim" sensor_sim)

# CadKit is built by its own package (cad/haxeon.toml), not by this aggregate.

# AnimKit imports glTF characters and poses them with ozz-animation.
set(AK_BUILD_SHARED ON CACHE BOOL "Build AnimKit as a shared library" FORCE)
set(ozz_build_msvc_rt_dll ON CACHE BOOL "Use dynamic MSVC runtime for ozz-animation" FORCE)
set(MATERIA_OWN_BUILD_TESTING ${BUILD_TESTING})
set(BUILD_TESTING OFF)
add_subdirectory("${MATERIA_ROOT}/haxeon/packages/animation/native" haxeon-animation)
set(BUILD_TESTING ${MATERIA_OWN_BUILD_TESTING})

# StockKit simulates machining of the stock in CNC programs.
set(SK_BUILD_SHARED ON CACHE BOOL "Build StockKit core as a shared library" FORCE)

set(MATERIA_RUNTIME_TARGETS nativekit nativekit_gpu nativekit_ui nativekit_scene
    nativekit_scene_render nativekit_sim_core nativekit_sensor_core nativekit_sensor_sim visionkit_core
    trajectory_core motionkit_core robotkit_runtime animkit_core)
if(MATERIA_ENABLE_MUJOCO)
    list(APPEND MATERIA_RUNTIME_TARGETS nativekit_sim_mujoco)
endif()
foreach(target_name IN LISTS MATERIA_RUNTIME_TARGETS)
    if(NOT TARGET "${target_name}")
        message(FATAL_ERROR "Materia runtime package did not define ${target_name}")
    endif()
    # Haxeon's per-package build names where the libraries go; the app's graph puts them all in the app's directory.
    if(DEFINED HAXEON_NATIVE_OUTPUT_DIR AND NOT HAXEON_NATIVE_OUTPUT_DIR STREQUAL "")
        set_target_properties("${target_name}" PROPERTIES
            LIBRARY_OUTPUT_DIRECTORY "${HAXEON_NATIVE_OUTPUT_DIR}"
            RUNTIME_OUTPUT_DIRECTORY "${HAXEON_NATIVE_OUTPUT_DIR}"
            ARCHIVE_OUTPUT_DIRECTORY "${HAXEON_NATIVE_OUTPUT_DIR}")
    endif()
endforeach()

# Haxeon tracks the runtime libraries declared in app/haxeon.toml.
add_custom_target(haxeon_app_native
    DEPENDS ${MATERIA_RUNTIME_TARGETS}
    COMMENT "Building NativeKit, GPU, and UIKit native dependencies")
