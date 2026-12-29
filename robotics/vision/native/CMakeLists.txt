cmake_minimum_required(VERSION 3.21)
project(visionkit_core VERSION 0.1.0 LANGUAGES C CXX)

include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/MateriaWarnings.cmake")

# The repository root; a parent project may have set it.
if(NOT DEFINED MATERIA_ROOT)
    get_filename_component(MATERIA_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../.." ABSOLUTE)
endif()

option(VK_BUILD_TESTS "Build VisionKit native tests" ON)
option(VK_BUILD_CALIBRATE "Build the calibration CLI when stb is available" ON)
set(VK_OPENCV_THREADS 1 CACHE STRING "Maximum OpenCV worker threads")
if(NOT VK_OPENCV_THREADS MATCHES "^[1-9][0-9]*$")
    message(FATAL_ERROR "VK_OPENCV_THREADS must be a positive integer")
endif()
if(MSVC)
    find_package(ZLIB QUIET)
else()
    find_package(ZLIB REQUIRED)
endif()
include(cmake/OpenCV.cmake)
if(TARGET ZLIB::ZLIB)
    set(VK_ZLIB_LIBRARY ZLIB::ZLIB)
elseif(TARGET VisionKit::opencv_zlib)
    set(VK_ZLIB_LIBRARY VisionKit::opencv_zlib)
else()
    set(VK_ZLIB_LIBRARY "")
endif()

add_library(visionkit_core SHARED src/visionkit.cpp src/fiducial.cpp src/calibration.cpp)
add_library(VisionKit::core ALIAS visionkit_core)
target_compile_features(visionkit_core PUBLIC cxx_std_17)
target_include_directories(visionkit_core PUBLIC
    $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>
    $<INSTALL_INTERFACE:include>)
target_compile_definitions(visionkit_core PRIVATE VK_BUILDING_LIBRARY
    VK_OPENCV_THREADS=${VK_OPENCV_THREADS})
target_link_libraries(visionkit_core PRIVATE ${VK_OPENCV_LIBRARIES} ${VK_ZLIB_LIBRARY})
materia_target_warnings(visionkit_core)
set_target_properties(visionkit_core PROPERTIES
    CXX_VISIBILITY_PRESET hidden VISIBILITY_INLINES_HIDDEN YES
    VERSION ${PROJECT_VERSION} SOVERSION 0)

if(VK_BUILD_CALIBRATE AND EXISTS "${MATERIA_ROOT}/haxeon/packages/animation/native/vendor/stb/stb_image.h")
    add_executable(visionkit_calibrate tools/calibrate/main.cpp)
    target_compile_features(visionkit_calibrate PRIVATE cxx_std_17)
    target_include_directories(visionkit_calibrate SYSTEM PRIVATE
        "${MATERIA_ROOT}/haxeon/packages/animation/native/vendor/stb")
    target_link_libraries(visionkit_calibrate PRIVATE VisionKit::core)
    materia_target_warnings(visionkit_calibrate)
elseif(VK_BUILD_CALIBRATE)
    message(WARNING "stb_image submodule absent; visionkit_calibrate target unavailable")
endif()

if(VK_BUILD_TESTS)
    enable_testing()
    add_executable(visionkit_smoke tests/smoke.cpp)
    target_link_libraries(visionkit_smoke PRIVATE VisionKit::core)
    add_test(NAME visionkit_smoke COMMAND visionkit_smoke)
    add_executable(visionkit_exit_with_live_handles tests/exit_with_live_handles.cpp)
    target_link_libraries(visionkit_exit_with_live_handles PRIVATE VisionKit::core)
    add_test(NAME visionkit_exit_with_live_handles COMMAND visionkit_exit_with_live_handles)
    add_executable(visionkit_camera_tests tests/camera.cpp)
    target_link_libraries(visionkit_camera_tests PRIVATE VisionKit::core)
    add_test(NAME visionkit_camera COMMAND visionkit_camera_tests)
    add_executable(visionkit_fiducial_tests tests/fiducial.cpp)
    target_compile_definitions(visionkit_fiducial_tests PRIVATE VK_OPENCV_THREADS=${VK_OPENCV_THREADS})
    target_link_libraries(visionkit_fiducial_tests PRIVATE VisionKit::core
        ${VK_OPENCV_LIBRARIES} ${VK_ZLIB_LIBRARY})
    add_test(NAME visionkit_fiducial COMMAND visionkit_fiducial_tests)
    add_executable(visionkit_hand_eye_tests tests/hand_eye.cpp)
    target_link_libraries(visionkit_hand_eye_tests PRIVATE VisionKit::core ${VK_OPENCV_LIBRARIES} ${VK_ZLIB_LIBRARY})
    add_test(NAME visionkit_hand_eye COMMAND visionkit_hand_eye_tests)
    add_executable(visionkit_calibration_tests tests/calibration.cpp)
    target_compile_definitions(visionkit_calibration_tests PRIVATE VK_OPENCV_THREADS=${VK_OPENCV_THREADS})
    target_link_libraries(visionkit_calibration_tests PRIVATE VisionKit::core
        ${VK_OPENCV_LIBRARIES} ${VK_ZLIB_LIBRARY})
    if(TARGET visionkit_calibrate)
        target_include_directories(visionkit_calibration_tests SYSTEM PRIVATE
            "${MATERIA_ROOT}/haxeon/packages/animation/native/vendor/stb")
        target_compile_definitions(visionkit_calibration_tests PRIVATE VK_HAVE_STB=1)
        add_test(NAME visionkit_calibration COMMAND visionkit_calibration_tests $<TARGET_FILE:visionkit_calibrate>)
    else()
        add_test(NAME visionkit_calibration COMMAND visionkit_calibration_tests)
    endif()
    foreach(_vk_test_target IN ITEMS
            visionkit_smoke
            visionkit_exit_with_live_handles
            visionkit_calibration_tests
            visionkit_camera_tests
            visionkit_fiducial_tests
            visionkit_hand_eye_tests)
        materia_target_warnings(${_vk_test_target} FRAME_LIMIT 0)
    endforeach()
    foreach(_vk_assert_target IN ITEMS
            visionkit_exit_with_live_handles
            visionkit_calibration_tests
            visionkit_camera_tests
            visionkit_fiducial_tests
            visionkit_hand_eye_tests)
        if(MSVC)
            target_compile_options(${_vk_assert_target} PRIVATE /UNDEBUG)
        else()
            target_compile_options(${_vk_assert_target} PRIVATE -UNDEBUG)
        endif()
    endforeach()
endif()

# Haxeon's CMake provider loads this library from its requested output directory only when built top-level.
if(DEFINED HAXEON_NATIVE_OUTPUT_DIR AND CMAKE_SOURCE_DIR STREQUAL CMAKE_CURRENT_SOURCE_DIR)
    set_target_properties(visionkit_core PROPERTIES
        LIBRARY_OUTPUT_DIRECTORY "${HAXEON_NATIVE_OUTPUT_DIR}"
        RUNTIME_OUTPUT_DIRECTORY "${HAXEON_NATIVE_OUTPUT_DIR}"
        ARCHIVE_OUTPUT_DIRECTORY "${HAXEON_NATIVE_OUTPUT_DIR}")
endif()
