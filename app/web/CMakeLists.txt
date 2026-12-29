cmake_minimum_required(VERSION 3.21)

# Emscripten host for the browser build of the reference editor: Haxeon's SDK web host
# (haxeon/cmake/sdk/HaxeonWebHost.cmake), linking the native kits the guest imports. The editor
# itself is a separate Haxeon guest module (see build.sh); the host writes host/host.js and
# host/host.wasm, whose memory the guest shares through the Haxeon memory contract.
project(materia_web_host VERSION 0.1.0 LANGUAGES C CXX)

if(NOT EMSCRIPTEN)
    message(FATAL_ERROR "app/web is the Emscripten host; configure it with emcmake")
endif()

set(MATERIA_WEB_GUEST_WASM "" CACHE FILEPATH "Haxeon guest module the host exports functions to")
set(MATERIA_WEB_EXPORTS_FILE "" CACHE FILEPATH
    "JSON list of the C functions the host exports: those the guest imports from linked libraries")
if(NOT EXISTS "${MATERIA_WEB_GUEST_WASM}" OR NOT EXISTS "${MATERIA_WEB_EXPORTS_FILE}")
    message(FATAL_ERROR "Build the browser editor with app/web/build.sh, which compiles the guest first")
endif()

if(NOT DEFINED MATERIA_ROOT)
    get_filename_component(MATERIA_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../.." ABSOLUTE)
endif()

# C++ exceptions and C setjmp/longjmp (qhull's error exits) are native Wasm exceptions throughout: MuJoCo's model
# compiler throws and catches its own errors, and without catching every throw aborts the page. Every object and the
# link must agree, so this precedes all libraries.
string(APPEND CMAKE_CXX_FLAGS " -fwasm-exceptions")
string(APPEND CMAKE_C_FLAGS " -fwasm-exceptions")

set(NK_BUILD_SHARED OFF CACHE BOOL "Emscripten links one static host" FORCE)
set(NK_BUILD_GPU ON CACHE BOOL "The editor viewport renders through NativeKit GPU" FORCE)
set(NK_BUILD_CANVAS ON CACHE BOOL "UIKit draws through NativeKit Canvas" FORCE)
set(NK_BUILD_IMAGE ON CACHE BOOL "Build NativeKit Image" FORCE)
set(NKCANVAS_EXPORT_INTERNALS OFF CACHE BOOL "Emscripten links one static host" FORCE)
set(NK_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(NK_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(NK_SOKOL_BACKEND gles3 CACHE STRING "WebGL2" FORCE)
add_subdirectory("${MATERIA_ROOT}/haxeon/vendor/nativekit" nativekit)
set(NKUI_NATIVEKIT_DIR "${MATERIA_ROOT}/haxeon/vendor/nativekit" CACHE PATH "NativeKit source for the UI package" FORCE)
add_subdirectory("${MATERIA_ROOT}/haxeon/packages/ui/native" uikit)

set(NKSCENE_NATIVEKIT_DIR "${MATERIA_ROOT}/haxeon/vendor/nativekit")
set(NK_LIBRARY_TYPE STATIC)
add_subdirectory("${MATERIA_ROOT}/core/scene/scene" scene)
add_subdirectory("${MATERIA_ROOT}/core/scene/scene_render" scene_render)

# Simulation: SimKit's core and its MuJoCo backend. The editor steps sessions itself, so neither starts a thread;
# embedded MuJoCo builds single-threaded and without its JavaScript bindings. Its dependencies come through
# FetchContent (see build.sh for offline sources).
set(NKSIM_SCENEKIT_DIR "${MATERIA_ROOT}/core/scene")
set(NK_SIM_MUJOCO_USE_VENDORED ON CACHE BOOL "" FORCE)
set(NK_MUJOCO_SOURCE_DIR "${MATERIA_ROOT}/sim/sim/vendor/mujoco" CACHE PATH "" FORCE)
# Emscripten provides libm through its standard libraries. libCCD's older
# find_library check expects a physical archive; preserve its portable -lm link.
set(LIBM_LIBRARY m)
add_subdirectory("${MATERIA_ROOT}/sim/sim/sim_core" sim_core)
add_subdirectory("${MATERIA_ROOT}/sim/sim/sim_mujoco" sim_mujoco)

# RobotKit's runtime and its SimKit simulation, without the serial and simulated-board devices (no ports or cargo
# here). Its trajectory core is shared with MotionKit.
set(RK_BUILD_SHARED OFF CACHE BOOL "" FORCE)
set(RK_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(RK_BUILD_SIMKIT ON CACHE BOOL "" FORCE)
add_subdirectory("${MATERIA_ROOT}/robotics/robot" robotkit)

# Mission planning runs the same native motion and kinematics kernels as desktop.
set(BUILD_TESTING OFF CACHE BOOL "" FORCE)
set(MK_BUILD_SHARED OFF CACHE BOOL "" FORCE)
add_subdirectory("${MATERIA_ROOT}/robotics/motion/native" motionkit)
set(KK_BUILD_SHARED OFF CACHE BOOL "" FORCE)
add_subdirectory("${MATERIA_ROOT}/core/kinematics/native" kinematicskit)

# AnimKit (ozz-animation, glTF import) and StockKit (stock removal). StockKit's worker pool runs every job on the
# calling thread in a build without threads.
set(BUILD_TESTING OFF CACHE BOOL "" FORCE)
set(AK_BUILD_SHARED OFF CACHE BOOL "" FORCE)
add_subdirectory("${MATERIA_ROOT}/haxeon/packages/animation/native" haxeon-animation)
set(SK_BUILD_SHARED OFF CACHE BOOL "" FORCE)
add_subdirectory("${MATERIA_ROOT}/manufacturing/stock/native" stockkit)

# CollisionKit: the collision world on coal and convex decomposition (V-HACD, single-threaded here), which
# process planning's clearance checks use (core/collision/plans/COLLISION.md CL-D2, CL8).
set(CK_BUILD_SHARED OFF CACHE BOOL "" FORCE)
add_subdirectory("${MATERIA_ROOT}/core/collision/native" collisionkit)

# SensorKit's simulated cameras, which see the simulation's bodies.
add_subdirectory("${MATERIA_ROOT}/robotics/sensor/sensor_core" sensor_core)
add_subdirectory("${MATERIA_ROOT}/robotics/sensor/sensor_sim" sensor_sim)

# CadKit, when given an Emscripten install of the pinned OCCT source (static, built with -fwasm-exceptions like
# everything here). Without one CadKit stays unavailable and the guest's calls throw runtime.wasm.HostError.
set(MATERIA_WEB_OCCT_DIR "" CACHE PATH "Prefix of an Emscripten install of CadKit's pinned OCCT")
if(MATERIA_WEB_OCCT_DIR)
    # Emscripten confines find_package to its sysroot, so name the package directory itself.
    set(OpenCASCADE_DIR "${MATERIA_WEB_OCCT_DIR}/lib/cmake/opencascade" CACHE PATH "" FORCE)
    set(CADKIT_OCCT_DIR "${MATERIA_WEB_OCCT_DIR}" CACHE PATH "" FORCE)
    set(CADKIT_BUILD_SHARED OFF CACHE BOOL "" FORCE)
    set(CADKIT_BUILD_TESTS OFF CACHE BOOL "" FORCE)
    add_subdirectory("${MATERIA_ROOT}/cad" cadkit)
endif()

# The SDK host: the memory contract's exports and the module's entry, linked with the kits.
# For wasm-gc (HAXEON_WEB_MEMORY_MODE=host-managed, contract v2), Emscripten's own native allocator manages
# growable linear memory without NativeKit::wasm_host_allocator. For wasm32 (partitioned, contract v1), the host
# heap ends at NK_WASM_HOST_HEAP_LIMIT and the guest's managed heap fills the rest of the fixed memory
# (HAXEON_WEB_MEMORY_SIZE). build.sh derives the matching contract for the selected guest target.
set(HAXEON_WEB_MEMORY_MODE "host-managed" CACHE STRING
    "Web host linear memory mode: host-managed (v2, wasm-gc) or partitioned (v1, wasm32)")
include("${MATERIA_ROOT}/haxeon/cmake/sdk/HaxeonWebHost.cmake")
set(materia_web_libraries
    NativeKit::nativekit NativeKit::gpu NativeKit::canvas NativeKit::image NativeKit::ui NativeKit::scene NativeKit::scene_render
    NativeKit::sim_core NativeKit::sim_mujoco NativeKit::sensor_sim RobotKit::runtime motionkit_core kinematicskit_core animkit_core stockkit::core
    collisionkit::core)
if(MATERIA_WEB_OCCT_DIR)
    list(APPEND materia_web_libraries cadkit::core)
endif()
haxeon_add_web_host(materia_web EXPORTS "${MATERIA_WEB_EXPORTS_FILE}" NATIVE_TARGETS ${materia_web_libraries})
target_link_options(materia_web PRIVATE
    # The page puts downloaded native assets into Emscripten's filesystem (materia.js) and the guest's native callbacks
    # go into the function table. The FS object itself is no use to the page: a release link renames its methods.
    "-sEXPORTED_RUNTIME_METHODS=addFunction,removeFunction,FS_createPath,FS_createDataFile,FS_unlink"
    "-fwasm-exceptions"
    # Emscripten defaults to 64 KiB; 1 MiB matches the smallest desktop main thread (Windows). The cookie check
    # turns an overflow into an abort instead of silent corruption of static data.
    "-sSTACK_SIZE=1MB"
    "-sSTACK_OVERFLOW_CHECK=1")
# Files the kits open by path, embedded into the in-memory filesystem where desktop builds find them relative to the
# working directory (the filesystem root here): AnimKit's default worker model.
foreach(asset sim/anim/assets/quaternius/worker-ual.glb sim/anim/assets/quaternius/worker.glb)
    target_link_options(materia_web PRIVATE "--embed-file=${MATERIA_ROOT}/${asset}@/${asset}")
    set_property(TARGET materia_web APPEND PROPERTY LINK_DEPENDS "${MATERIA_ROOT}/${asset}")
endforeach()
