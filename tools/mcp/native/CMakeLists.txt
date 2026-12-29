cmake_minimum_required(VERSION 3.24)
project(materia_mcp_native LANGUAGES C CXX)

# The simulation core and its scene, which the simulation commands step. CadKit brings its own library.
if(NOT DEFINED MATERIA_ROOT)
    get_filename_component(MATERIA_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../.." ABSOLUTE)
endif()
if(NOT DEFINED HAXEON_NATIVE_OUTPUT_DIR OR HAXEON_NATIVE_OUTPUT_DIR STREQUAL "")
    set(HAXEON_NATIVE_OUTPUT_DIR "${CMAKE_BINARY_DIR}/native")
endif()
file(MAKE_DIRECTORY "${HAXEON_NATIVE_OUTPUT_DIR}")

set(BUILD_TESTING OFF CACHE BOOL "" FORCE)
set(NK_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(NK_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(NKSIM_BUILD_MUJOCO OFF CACHE BOOL "" FORCE)
add_subdirectory("${MATERIA_ROOT}/sim/simkit" simkit)

set(MATERIA_MCP_RUNTIME_TARGETS nativekit nativekit_gpu nativekit_scene nativekit_scene_render nativekit_sim_core)
foreach(target_name IN LISTS MATERIA_MCP_RUNTIME_TARGETS)
    set_target_properties("${target_name}" PROPERTIES
        LIBRARY_OUTPUT_DIRECTORY "${HAXEON_NATIVE_OUTPUT_DIR}"
        RUNTIME_OUTPUT_DIRECTORY "${HAXEON_NATIVE_OUTPUT_DIR}")
endforeach()
add_custom_target(materia_mcp_native DEPENDS ${MATERIA_MCP_RUNTIME_TARGETS})
