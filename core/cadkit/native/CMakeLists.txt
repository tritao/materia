cmake_minimum_required(VERSION 3.21)

project(cadkit_native LANGUAGES C CXX)

# The shared CadKit core that the Haxe bindings load. It needs a prebuilt OCCT install of the pinned source, which
# cadkit/CMakeLists.txt finds in the shared cache or through CADKIT_OCCT_DIR (see cadkit/scripts/build-occt-prefix.sh).
set(CADKIT_BUILD_TESTS OFF CACHE BOOL "Disable CadKit tests in the Haxeon build" FORCE)
set(CADKIT_BUILD_SHARED ON CACHE BOOL "Build the CadKit core as a shared library" FORCE)
set(BUILD_LIBRARY_TYPE Shared CACHE STRING "Build OCCT as shared libraries" FORCE)
add_subdirectory("${CMAKE_CURRENT_SOURCE_DIR}/.." cadkit)

# Haxeon's per-package build names where the library goes; an app's one native graph puts every library in the app's directory.
if(DEFINED HAXEON_NATIVE_OUTPUT_DIR AND NOT HAXEON_NATIVE_OUTPUT_DIR STREQUAL "")
    set_target_properties(cadkit-core PROPERTIES
        LIBRARY_OUTPUT_DIRECTORY "${HAXEON_NATIVE_OUTPUT_DIR}"
        RUNTIME_OUTPUT_DIRECTORY "${HAXEON_NATIVE_OUTPUT_DIR}"
        ARCHIVE_OUTPUT_DIRECTORY "${HAXEON_NATIVE_OUTPUT_DIR}")
endif()
if(UNIX AND NOT APPLE)
    target_link_options(cadkit-core PRIVATE "LINKER:-z,defs")
endif()
