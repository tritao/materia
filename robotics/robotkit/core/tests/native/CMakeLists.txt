cmake_minimum_required(VERSION 3.21)
project(robotkit_core_package_consumer LANGUAGES C CXX)

# The repository root; a parent project may have set it.
if(NOT DEFINED MATERIA_ROOT)
    get_filename_component(MATERIA_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../../.." ABSOLUTE)
endif()
set(RK_BUILD_SIMKIT OFF CACHE BOOL "Core consumer has no simulation" FORCE)
set(RK_BUILD_POLICY OFF CACHE BOOL "Core consumer has no policy runtime" FORCE)
set(RK_BUILD_INFERENCE OFF CACHE BOOL "Core consumer has no image inference" FORCE)
set(RK_BUILD_VISIONKIT OFF CACHE BOOL "Core consumer has no vision stack" FORCE)
set(RK_BUILD_TESTS OFF CACHE BOOL "Build only this consumer" FORCE)
add_subdirectory("${CMAKE_CURRENT_SOURCE_DIR}/../../.." robotkit)

# The haxeon-platform package robotkit-core depends on loads NativeKit (its monotonic clock).
set(NK_BUILD_SHARED ON CACHE BOOL "Build NativeKit as a shared library" FORCE)
set(NK_BUILD_TESTS OFF CACHE BOOL "Core consumer has no NativeKit tests" FORCE)
set(NK_BUILD_EXAMPLES OFF CACHE BOOL "Core consumer has no NativeKit examples" FORCE)
add_subdirectory("${MATERIA_ROOT}/haxeon/vendor/nativekit" nativekit)
# Only robotkit_runtime belongs in this package's HAXEON_NATIVE_OUTPUT_DIR; trajectorykit and
# haxeon-nativekit already own and publish libtrajectory_core and libnativekit.
if(DEFINED HAXEON_NATIVE_OUTPUT_DIR AND CMAKE_SOURCE_DIR STREQUAL CMAKE_CURRENT_SOURCE_DIR)
    if(TARGET trajectory_core)
        set_target_properties(trajectory_core PROPERTIES
            LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/robotkit/trajectory"
            RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/robotkit/trajectory"
            ARCHIVE_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/robotkit/trajectory")
    endif()
    set_target_properties(nativekit PROPERTIES
        LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/nativekit"
        RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/nativekit"
        ARCHIVE_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/nativekit")
    set_target_properties(robotkit_runtime PROPERTIES
        LIBRARY_OUTPUT_DIRECTORY "${HAXEON_NATIVE_OUTPUT_DIR}"
        RUNTIME_OUTPUT_DIRECTORY "${HAXEON_NATIVE_OUTPUT_DIR}"
        ARCHIVE_OUTPUT_DIRECTORY "${HAXEON_NATIVE_OUTPUT_DIR}")
endif()
add_custom_target(robotkit_core_consumer_native DEPENDS robotkit_runtime nativekit)
