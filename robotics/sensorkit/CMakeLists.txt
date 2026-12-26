cmake_minimum_required(VERSION 3.21)

project(SensorKit VERSION 0.1.0 LANGUAGES CXX)

# The repository root; a parent project may have set it.
if(NOT DEFINED MATERIA_ROOT)
    get_filename_component(MATERIA_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../.." ABSOLUTE)
endif()

include(GNUInstallDirs)
include(CTest)
include("${CMAKE_CURRENT_LIST_DIR}/../../cmake/MateriaWarnings.cmake")

option(NK_BUILD_SHARED "Build SensorKit as a shared library" ON)
option(NK_BUILD_TESTS "Build SensorKit tests" ${BUILD_TESTING})
option(NKSENSOR_BUILD_SIM "Build the SimKit truth bridge" ON)
option(NKSENSOR_BUILD_RENDER "Build the SceneKit rendering bridge" ON)
set(NKSENSOR_SIMKIT_DIR "${MATERIA_ROOT}/sim/simkit" CACHE PATH
    "Path to the SimKit source checkout")
set(NKSENSOR_SCENEKIT_DIR "${MATERIA_ROOT}/core/scenekit" CACHE PATH
    "Path to the SceneKit source checkout")

set(NK_LIBRARY_TYPE STATIC)
if(NK_BUILD_SHARED AND NOT EMSCRIPTEN)
    set(NK_LIBRARY_TYPE SHARED)
endif()

add_subdirectory(sensor_core)
add_subdirectory(sensor_io)

if(NKSENSOR_BUILD_SIM)
    set(NKSENSOR_PARENT_BUILD_TESTS ${NK_BUILD_TESTS})
    set(NK_BUILD_EXAMPLES OFF CACHE BOOL "Build SimKit examples" FORCE)
    set(NK_BUILD_TESTS OFF CACHE BOOL "Build SimKit dependency tests" FORCE)
    set(NKSIM_BUILD_MUJOCO OFF CACHE BOOL "Build the MuJoCo backend" FORCE)
    add_subdirectory("${NKSENSOR_SIMKIT_DIR}" "${CMAKE_BINARY_DIR}/simkit")
    set(NK_BUILD_TESTS ${NKSENSOR_PARENT_BUILD_TESTS} CACHE BOOL
        "Build SensorKit tests" FORCE)
    set(NK_BUILD_TESTS ${NKSENSOR_PARENT_BUILD_TESTS})
    add_subdirectory(sensor_sim)
endif()

if(NKSENSOR_BUILD_RENDER)
    if(NOT TARGET NativeKit::scene_render)
        set(NKSENSOR_PARENT_BUILD_TESTS ${NK_BUILD_TESTS})
        set(NK_BUILD_TESTS OFF CACHE BOOL "Build SceneKit dependency tests" FORCE)
        add_subdirectory("${NKSENSOR_SCENEKIT_DIR}" "${CMAKE_BINARY_DIR}/scenekit")
        set(NK_BUILD_TESTS ${NKSENSOR_PARENT_BUILD_TESTS} CACHE BOOL
            "Build SensorKit tests" FORCE)
        set(NK_BUILD_TESTS ${NKSENSOR_PARENT_BUILD_TESTS})
    endif()
    add_subdirectory(sensor_render)
endif()

# Test setup uses assert expressions; Release must execute them as well as the checks.
foreach(test_target IN ITEMS nativekit_sensor_core_tests nativekit_sensor_wire_tests
        nativekit_sensor_stream_tests nativekit_sensor_sim_tests
        nativekit_sensor_sim_exit_with_live_handles nativekit_sensor_render_tests)
    if(TARGET ${test_target})
        materia_target_warnings(${test_target})
        if(MSVC)
            target_compile_options(${test_target} PRIVATE /UNDEBUG)
        else()
            target_compile_options(${test_target} PRIVATE -UNDEBUG)
        endif()
    endif()
endforeach()
