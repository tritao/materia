cmake_minimum_required(VERSION 3.21)

project(RobotKit VERSION 0.1.0 LANGUAGES C CXX)

# The repository root; a parent project may have set it.
if(NOT DEFINED MATERIA_ROOT)
    get_filename_component(MATERIA_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../.." ABSOLUTE)
endif()

include(GNUInstallDirs)
include(CTest)
include("${CMAKE_CURRENT_LIST_DIR}/../../cmake/MateriaWarnings.cmake")

# Header-only MCAP C++ implementation, pinned (as a submodule) for reproducible recordings.
set(mcap_SOURCE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/vendor/mcap")
if(NOT EXISTS "${mcap_SOURCE_DIR}/cpp/mcap/include")
    message(FATAL_ERROR "MCAP is missing at '${mcap_SOURCE_DIR}'; run git submodule update --init robot/vendor/mcap")
endif()
add_library(robotkit_mcap_headers INTERFACE)
target_include_directories(robotkit_mcap_headers SYSTEM INTERFACE
    $<BUILD_INTERFACE:${mcap_SOURCE_DIR}/cpp/mcap/include>
    $<INSTALL_INTERFACE:${CMAKE_INSTALL_INCLUDEDIR}>)

# MCAP's LZ4 support needs only four small C sources. A system installation can
# be selected explicitly for distribution builds; source builds stay pinned.
option(RK_USE_SYSTEM_LZ4 "Use a system LZ4 library" OFF)
if(RK_USE_SYSTEM_LZ4)
    find_path(RK_LZ4_INCLUDE_DIR lz4frame.h REQUIRED)
    find_library(RK_LZ4_LIBRARY NAMES lz4 REQUIRED)
    add_library(robotkit_lz4 INTERFACE)
    target_include_directories(robotkit_lz4 SYSTEM INTERFACE
        $<BUILD_INTERFACE:${RK_LZ4_INCLUDE_DIR}>
        $<INSTALL_INTERFACE:${CMAKE_INSTALL_INCLUDEDIR}>)
    target_link_libraries(robotkit_lz4 INTERFACE
        $<BUILD_INTERFACE:${RK_LZ4_LIBRARY}>
        $<INSTALL_INTERFACE:lz4>)
else()
    set(robotkit_lz4_source_SOURCE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/vendor/lz4")
    if(NOT EXISTS "${robotkit_lz4_source_SOURCE_DIR}/lib/lz4.c")
        message(FATAL_ERROR "LZ4 is missing at '${robotkit_lz4_source_SOURCE_DIR}'; run git submodule update --init robot/vendor/lz4")
    endif()
    add_library(robotkit_lz4 STATIC
        "${robotkit_lz4_source_SOURCE_DIR}/lib/lz4.c"
        "${robotkit_lz4_source_SOURCE_DIR}/lib/lz4frame.c"
        "${robotkit_lz4_source_SOURCE_DIR}/lib/lz4hc.c"
        "${robotkit_lz4_source_SOURCE_DIR}/lib/xxhash.c")
    target_include_directories(robotkit_lz4 SYSTEM PUBLIC
        $<BUILD_INTERFACE:${robotkit_lz4_source_SOURCE_DIR}/lib>
        $<INSTALL_INTERFACE:${CMAKE_INSTALL_INCLUDEDIR}>)
    set_target_properties(robotkit_lz4 PROPERTIES POSITION_INDEPENDENT_CODE ON)
    install(FILES "${robotkit_lz4_source_SOURCE_DIR}/lib/lz4.h"
        "${robotkit_lz4_source_SOURCE_DIR}/lib/lz4frame.h"
        "${robotkit_lz4_source_SOURCE_DIR}/lib/lz4hc.h"
        "${robotkit_lz4_source_SOURCE_DIR}/lib/xxhash.h"
        DESTINATION ${CMAKE_INSTALL_INCLUDEDIR})
endif()
install(TARGETS robotkit_mcap_headers robotkit_lz4 EXPORT RobotKitTargets)
install(DIRECTORY "${mcap_SOURCE_DIR}/cpp/mcap/include/" DESTINATION ${CMAKE_INSTALL_INCLUDEDIR})

option(RK_BUILD_SHARED "Build RobotKit libraries as shared libraries" ON)
option(RK_BUILD_TESTS "Build RobotKit tests" ${BUILD_TESTING})
option(RK_BUILD_SIMKIT "Build the SimKit-backed RobotKit simulation" OFF)
option(RK_BUILD_POLICY "Build the ONNX Runtime policy library (fetches a pinned prebuilt release)" OFF)
option(RK_BUILD_VISIONKIT "Build the optional VisionKit camera geometry library" OFF)
option(RK_BUILD_INFERENCE "Build the ONNX Runtime image inference library" OFF)
# The browser has neither serial ports nor a Rust toolchain for the virtual board.
set(_rk_device_default ON)
if(EMSCRIPTEN)
    set(_rk_device_default OFF)
endif()
set(_rk_serial_default ${_rk_device_default})
if(WIN32)
    set(_rk_serial_default OFF)
endif()
option(RK_BUILD_VIRTUAL_DEVICE "Build the simulated device board (needs cargo)" ${_rk_device_default})
option(RK_BUILD_SERIAL_DEVICE "Build the serial-port device endpoint" ${_rk_serial_default})

if(RK_BUILD_TESTS)
    find_package(Python3 COMPONENTS Interpreter REQUIRED)
    add_test(NAME robotkit_rkf1_lock
        COMMAND ${Python3_EXECUTABLE} -m tools.wire.rkf1 check
            --source ${CMAKE_CURRENT_SOURCE_DIR}/remote/src/protocol
            --lock ${CMAKE_CURRENT_SOURCE_DIR}/schema/rkf1.lock.json)
    set_tests_properties(robotkit_rkf1_lock PROPERTIES
        WORKING_DIRECTORY ${MATERIA_ROOT} LABELS "robot;wire")
endif()

set(RK_LIBRARY_TYPE STATIC)
if(RK_BUILD_SHARED AND NOT EMSCRIPTEN)
    set(RK_LIBRARY_TYPE SHARED)
endif()

if(NOT TARGET trajectory_core)
    set(TC_BUILD_SHARED ${RK_BUILD_SHARED} CACHE BOOL "Build the shared trajectory core" FORCE)
    add_subdirectory("${MATERIA_ROOT}/robotics/trajectory/native" trajectory)
endif()

if(RK_BUILD_VISIONKIT AND NOT TARGET visionkit_core)
    add_subdirectory("${MATERIA_ROOT}/robotics/vision/native" visionkit)
endif()

add_subdirectory(runtime)

if(RK_BUILD_POLICY)
    add_subdirectory(policy)
endif()
if(RK_BUILD_INFERENCE)
    add_subdirectory(inference)
endif()

if(RK_BUILD_SIMKIT)
    if(NOT TARGET NativeKit::sim_core)
        message(FATAL_ERROR
            "RK_BUILD_SIMKIT requires SimKit's NativeKit::sim_core target")
    endif()
    target_sources(robotkit_runtime PRIVATE
        runtime/src/simulation.cpp
        runtime/src/simulation_build.cpp
        runtime/src/simulation_drive.cpp
        runtime/src/simulation_attachments.cpp
        runtime/src/simulation_robot.cpp
        runtime/src/simulation_c_api.cpp)
    target_compile_definitions(robotkit_runtime PRIVATE RK_HAS_SIMKIT=1)
    target_link_libraries(robotkit_runtime PUBLIC NativeKit::sim_core)
    if(TARGET NativeKit::sim_mujoco)
        target_compile_definitions(robotkit_runtime PRIVATE RK_HAS_MUJOCO=1)
        target_link_libraries(robotkit_runtime PRIVATE NativeKit::sim_mujoco)
    endif()

    if(RK_BUILD_TESTS)
        add_executable(robotkit_simkit_tests runtime/tests/simkit.cpp)
        target_compile_features(robotkit_simkit_tests PRIVATE cxx_std_20)
        target_link_libraries(robotkit_simkit_tests PRIVATE RobotKit::runtime)
        add_test(NAME robotkit_simkit COMMAND robotkit_simkit_tests)
        set_tests_properties(robotkit_simkit PROPERTIES LABELS "robot;runtime;simkit"
            TIMEOUT 30)
        add_executable(robotkit_simkit_exit_tests runtime/tests/exit_with_live_simulation.cpp)
        target_compile_features(robotkit_simkit_exit_tests PRIVATE cxx_std_20)
        target_link_libraries(robotkit_simkit_exit_tests PRIVATE RobotKit::runtime)
        add_test(NAME robotkit_simkit_exit COMMAND robotkit_simkit_exit_tests)
        set_tests_properties(robotkit_simkit_exit PROPERTIES LABELS "robot;runtime;simkit"
            TIMEOUT 30)
        if(TARGET NativeKit::sim_mujoco)
            add_executable(robotkit_brake_simulation_tests runtime/tests/brake_simulation.cpp)
            target_compile_features(robotkit_brake_simulation_tests PRIVATE cxx_std_20)
            target_link_libraries(robotkit_brake_simulation_tests PRIVATE RobotKit::runtime NativeKit::sim_mujoco)
            if(MSVC)
                target_compile_options(robotkit_brake_simulation_tests PRIVATE /UNDEBUG)
            else()
                target_compile_options(robotkit_brake_simulation_tests PRIVATE -UNDEBUG)
            endif()
            add_test(NAME robotkit_brake_simulation COMMAND robotkit_brake_simulation_tests)
            set_tests_properties(robotkit_brake_simulation PROPERTIES LABELS "robot;runtime;mujoco;brake" TIMEOUT 60)
            add_executable(robotkit_mujoco_tests runtime/tests/mujoco.cpp)
            target_link_libraries(robotkit_mujoco_tests PRIVATE RobotKit::runtime NativeKit::sim_mujoco)
            add_test(NAME robotkit_mujoco COMMAND robotkit_mujoco_tests)
            set_tests_properties(robotkit_mujoco PROPERTIES LABELS "robot;sensors;mujoco" TIMEOUT 60)
            add_executable(robotkit_mixed_scene_tests runtime/tests/mixed_scene.cpp)
            target_compile_features(robotkit_mixed_scene_tests PRIVATE cxx_std_17)
            target_link_libraries(robotkit_mixed_scene_tests PRIVATE RobotKit::runtime NativeKit::sim_mujoco)
            add_test(NAME robotkit_mixed_scene COMMAND robotkit_mixed_scene_tests)
            set_tests_properties(robotkit_mixed_scene PROPERTIES LABELS "robot;mujoco;mixed" TIMEOUT 120)
            add_executable(robotkit_mujoco_backend_tests
                "${MATERIA_ROOT}/sim/sim/sim_mujoco/tests/mujoco.cpp"
                "${MATERIA_ROOT}/sim/sim/sim_mujoco/tests/mujoco_contacts.cpp"
                "${MATERIA_ROOT}/sim/sim/sim_mujoco/tests/mujoco_drives.cpp"
                "${MATERIA_ROOT}/sim/sim/sim_mujoco/tests/mujoco_transmissions.cpp")
            target_compile_features(robotkit_mujoco_backend_tests PRIVATE cxx_std_20)
            target_link_libraries(robotkit_mujoco_backend_tests PRIVATE NativeKit::sim_mujoco)
            add_test(NAME robotkit_mujoco_backend COMMAND robotkit_mujoco_backend_tests)
            set_tests_properties(robotkit_mujoco_backend PROPERTIES LABELS "sim;mujoco" TIMEOUT 60)
        endif()
    endif()

    # MJCF import compiles the file with MuJoCo itself (plans/HUMANOID.md, HU-D2).
    if(TARGET mujoco::mujoco)
        add_executable(robotkit_mjcf_import tools/mjcf_import/mjcf_import.cpp)
        # The conformance reference steps the same file in plain MuJoCo.
        add_executable(robotkit_mjcf_reference tools/mjcf_import/mjcf_reference.cpp)
        foreach(tool robotkit_mjcf_import robotkit_mjcf_reference)
            target_compile_features(${tool} PRIVATE cxx_std_17)
            if(MSVC)
                target_compile_definitions(${tool} PRIVATE _USE_MATH_DEFINES)
                target_link_options(${tool} PRIVATE /MANIFEST:NO)
            endif()
            if(NK_SIM_MUJOCO_USE_VENDORED)
                target_compile_definitions(${tool} PRIVATE MJ_STATIC)
            endif()
            materia_target_warnings(${tool})
            # Mesh decoders (STL, OBJ) register themselves from static
            # constructors that nothing references, so a static MuJoCo must
            # link whole.
            if(CMAKE_VERSION VERSION_GREATER_EQUAL 3.24)
                target_link_libraries(${tool} PRIVATE
                    "$<LINK_LIBRARY:WHOLE_ARCHIVE,mujoco::mujoco>")
            else()
                message(WARNING "CMake 3.24 or newer is needed to load MJCF files with mesh assets")
                target_link_libraries(${tool} PRIVATE mujoco::mujoco)
            endif()
        endforeach()
        if(RK_BUILD_TESTS)
            add_test(NAME robotkit_mjcf_import COMMAND "${CMAKE_COMMAND}"
                "-DIMPORTER=$<TARGET_FILE:robotkit_mjcf_import>"
                "-DMODEL=${CMAKE_CURRENT_SOURCE_DIR}/tests/fixtures/mjcf/walker.xml"
                "-DEXPECTED=${CMAKE_CURRENT_SOURCE_DIR}/tests/fixtures/mjcf/walker.robot.json"
                "-DOUTPUT=${CMAKE_CURRENT_BINARY_DIR}/mjcf-walker"
                -P "${CMAKE_CURRENT_SOURCE_DIR}/tools/mjcf_import/check_import.cmake")
            set_tests_properties(robotkit_mjcf_import PROPERTIES LABELS "robot;mujoco;import" TIMEOUT 60)
        endif()
    endif()
endif()

# These tests use assert for setup calls as well as checks. Keep them active in Release.
get_property(_assert_test_targets DIRECTORY PROPERTY BUILDSYSTEM_TARGETS)
foreach(_assert_test_target IN LISTS _assert_test_targets)
    if(_assert_test_target MATCHES "_tests$")
        # Fixtures keep whole blueprints and snapshots (~400 kB each) on the main thread's stack, so no frame limit.
        materia_target_warnings(${_assert_test_target} FRAME_LIMIT 0)
        if(MSVC)
            target_compile_options(${_assert_test_target} PRIVATE /UNDEBUG)
        else()
            target_compile_options(${_assert_test_target} PRIVATE -UNDEBUG)
        endif()
    endif()
endforeach()
