include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/MateriaWarnings.cmake")

if(NK_SIM_MUJOCO_USE_VENDORED)
    if(NOT EXISTS "${NK_MUJOCO_SOURCE_DIR}/CMakeLists.txt")
        message(FATAL_ERROR
            "Vendored MuJoCo is missing at '${NK_MUJOCO_SOURCE_DIR}'; "
            "run git submodule update --init vendor/mujoco or set "
            "NK_SIM_MUJOCO_USE_VENDORED=OFF")
    endif()

    # NativeKit consumes only the core MuJoCo target. Keep the optional MuJoCo
    # applications and test suites out of the NativeKit build by default.
    set(MUJOCO_BUILD_EXAMPLES OFF CACHE BOOL
        "Build samples for MuJoCo")
    set(MUJOCO_BUILD_SIMULATE OFF CACHE BOOL
        "Build simulate library for MuJoCo")
    set(MUJOCO_BUILD_STUDIO OFF CACHE BOOL
        "Build studio library for MuJoCo")
    set(MUJOCO_BUILD_TESTS OFF CACHE BOOL
        "Build tests for MuJoCo")
    set(MUJOCO_TEST_PYTHON_UTIL OFF CACHE BOOL
        "Build and test utility libraries for Python bindings")
    set(MUJOCO_WITH_USD OFF CACHE BOOL
        "Build with OpenUSD")
    set(MUJOCO_USE_FILAMENT OFF CACHE BOOL
        "Use filament rendering")
    set(MUJOCO_BUILD_SHARED OFF CACHE BOOL
        "Embed a PIC static MuJoCo runtime in the NativeKit backend" FORCE)

    include("${CMAKE_CURRENT_LIST_DIR}/VendoredMujocoDependencies.cmake")
    add_subdirectory("${NK_MUJOCO_SOURCE_DIR}"
        "${CMAKE_BINARY_DIR}/vendor/mujoco" EXCLUDE_FROM_ALL)
    set(NK_MUJOCO_TARGET mujoco::mujoco)
    materia_mark_vendor_target_system(${NK_MUJOCO_TARGET})
else()
    find_package(mujoco CONFIG REQUIRED)

    set(NK_MUJOCO_TARGET "mujoco::mujoco" CACHE STRING
        "MuJoCo CMake target consumed by NativeKit::sim_mujoco")
endif()

if(NOT TARGET ${NK_MUJOCO_TARGET})
    message(FATAL_ERROR
        "MuJoCo was found, but target '${NK_MUJOCO_TARGET}' is not available")
endif()

add_library(nativekit_sim_mujoco ${NK_LIBRARY_TYPE}
    src/mujoco_backend.cpp
    src/mujoco_dynamics.cpp
    src/mujoco_model.cpp)
# Large structs belong on the heap: worker threads may have only 512 KiB of stack (macOS) and the browser 1 MiB.
materia_target_warnings(nativekit_sim_mujoco)
add_library(NativeKit::sim_mujoco ALIAS nativekit_sim_mujoco)

target_compile_features(nativekit_sim_mujoco PRIVATE cxx_std_20)
target_compile_definitions(nativekit_sim_mujoco PRIVATE NKSIMMUJOCO_BUILDING_LIBRARY)
if(NK_SIM_MUJOCO_USE_VENDORED)
    target_compile_definitions(nativekit_sim_mujoco PRIVATE MJ_STATIC)
endif()
target_include_directories(nativekit_sim_mujoco
    PUBLIC
        $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>
        $<INSTALL_INTERFACE:${CMAKE_INSTALL_INCLUDEDIR}>
    PRIVATE
        ${CMAKE_CURRENT_SOURCE_DIR}/../sim_core/src)
target_link_libraries(nativekit_sim_mujoco
    PUBLIC NativeKit::sim_core
    PRIVATE ${NK_MUJOCO_TARGET})
if(UNIX AND NOT APPLE AND NOT NK_LIBRARY_TYPE STREQUAL "STATIC")
    # The vendored MuJoCo archive is implementation detail of this plugin.
    # Localize its public C API and reject unresolved backend dependencies.
    target_link_options(nativekit_sim_mujoco PRIVATE
        "LINKER:--exclude-libs,ALL"
        "LINKER:-z,defs")
    if(NK_SIM_MUJOCO_USE_VENDORED AND CMAKE_READELF)
        add_custom_command(TARGET nativekit_sim_mujoco POST_BUILD
            COMMAND "${CMAKE_COMMAND}"
                "-DPLUGIN=$<TARGET_FILE:nativekit_sim_mujoco>"
                "-DREADELF=${CMAKE_READELF}"
                -P "${CMAKE_CURRENT_SOURCE_DIR}/cmake/verify_embedded_mujoco.cmake"
            VERBATIM)
    endif()
endif()
set_target_properties(nativekit_sim_mujoco PROPERTIES
    EXPORT_NAME sim_mujoco
    CXX_VISIBILITY_PRESET hidden
    VISIBILITY_INLINES_HIDDEN YES
    VERSION ${PROJECT_VERSION}
    SOVERSION 0)

if(NK_BUILD_TESTS)
    add_executable(nativekit_sim_mujoco_tests
        tests/mujoco.cpp
        tests/mujoco_contacts.cpp
        tests/mujoco_drives.cpp
        tests/mujoco_transmissions.cpp)
    target_compile_features(nativekit_sim_mujoco_tests PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_tests PRIVATE NativeKit::sim_mujoco)
    # In parts that run side by side: with ASan+UBSan the whole takes minutes.
    set(_mujoco_parts 8)
    math(EXPR _last_mujoco_part "${_mujoco_parts} - 1")
    foreach(_part RANGE ${_last_mujoco_part})
        add_test(NAME sim_mujoco_part_${_part} COMMAND nativekit_sim_mujoco_tests ${_part} ${_mujoco_parts})
        set_tests_properties(sim_mujoco_part_${_part} PROPERTIES LABELS "sim;mujoco" TIMEOUT 240)
    endforeach()

    add_executable(nativekit_sim_mujoco_contact_patch_tests tests/contact_patch.cpp)
    target_compile_features(nativekit_sim_mujoco_contact_patch_tests PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_contact_patch_tests PRIVATE ${NK_MUJOCO_TARGET})
    add_test(NAME sim_mujoco_contact_patch COMMAND nativekit_sim_mujoco_contact_patch_tests)
    set_tests_properties(sim_mujoco_contact_patch PROPERTIES LABELS "sim;mujoco" TIMEOUT 30)

    add_executable(nativekit_sim_mujoco_contact_reach_tests tests/contact_reach.cpp)
    target_compile_features(nativekit_sim_mujoco_contact_reach_tests PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_contact_reach_tests PRIVATE ${NK_MUJOCO_TARGET})
    add_test(NAME sim_mujoco_contact_reach COMMAND nativekit_sim_mujoco_contact_reach_tests)
    set_tests_properties(sim_mujoco_contact_reach PROPERTIES LABELS "sim;mujoco" TIMEOUT 30)

    # Compiles the backend in, to look at the models it makes: the library exports only the C interface.
    add_executable(nativekit_sim_mujoco_model_reuse_tests
        tests/model_reuse.cpp
        src/mujoco_backend.cpp
        src/mujoco_dynamics.cpp
        src/mujoco_model.cpp)
    target_compile_features(nativekit_sim_mujoco_model_reuse_tests PRIVATE cxx_std_20)
    target_compile_definitions(nativekit_sim_mujoco_model_reuse_tests PRIVATE NKSIMMUJOCO_BUILDING_LIBRARY)
    target_include_directories(nativekit_sim_mujoco_model_reuse_tests PRIVATE
        include src "${CMAKE_CURRENT_SOURCE_DIR}/../sim_core/src")
    target_link_libraries(nativekit_sim_mujoco_model_reuse_tests PRIVATE NativeKit::sim_core ${NK_MUJOCO_TARGET})
    add_test(NAME sim_mujoco_model_reuse COMMAND nativekit_sim_mujoco_model_reuse_tests)
    set_tests_properties(sim_mujoco_model_reuse PROPERTIES LABELS "sim;mujoco" TIMEOUT 60)

    add_executable(nativekit_sim_mujoco_session_tests tests/session.cpp)
    target_compile_features(nativekit_sim_mujoco_session_tests PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_session_tests PRIVATE NativeKit::sim_mujoco)
    add_test(NAME sim_mujoco_session COMMAND nativekit_sim_mujoco_session_tests)
    set_tests_properties(sim_mujoco_session PROPERTIES LABELS "sim;mujoco" TIMEOUT 30)

    add_executable(nativekit_sim_mujoco_exit_tests tests/exit_with_live_session.cpp)
    target_compile_features(nativekit_sim_mujoco_exit_tests PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_exit_tests PRIVATE NativeKit::sim_mujoco)
    add_test(NAME sim_mujoco_exit COMMAND nativekit_sim_mujoco_exit_tests)
    set_tests_properties(sim_mujoco_exit PROPERTIES LABELS "sim;mujoco" TIMEOUT 30)
endif()

if(NK_BUILD_EXAMPLES)
    add_executable(nativekit_sim_mujoco_falling_hinge examples/falling_hinge.cpp)
    target_compile_features(nativekit_sim_mujoco_falling_hinge PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_falling_hinge PRIVATE NativeKit::sim_mujoco)

    add_executable(nativekit_sim_mujoco_stacked_boxes examples/stacked_boxes.cpp)
    target_compile_features(nativekit_sim_mujoco_stacked_boxes PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_stacked_boxes PRIVATE NativeKit::sim_mujoco)
endif()

if(NK_BUILD_TESTS)
    add_executable(nativekit_sim_mujoco_benchmark bench/benchmark.cpp)
    target_compile_features(nativekit_sim_mujoco_benchmark PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_benchmark PRIVATE NativeKit::sim_mujoco)
endif()

# A static backend would export the vendored MuJoCo archive it links, which is not installed; the browser host
# links it statically and installs nothing, so only a shared backend installs.
if(NOT NK_LIBRARY_TYPE STREQUAL "STATIC")
    install(TARGETS nativekit_sim_mujoco EXPORT NativeKitTargets
        RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR}
        LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}
        ARCHIVE DESTINATION ${CMAKE_INSTALL_LIBDIR})
    install(DIRECTORY include/ DESTINATION ${CMAKE_INSTALL_INCLUDEDIR})
endif()

# These tests use assert for setup calls as well as checks. Keep them active in Release.
get_property(_assert_test_targets DIRECTORY PROPERTY BUILDSYSTEM_TARGETS)
foreach(_assert_test_target IN LISTS _assert_test_targets)
    if(_assert_test_target MATCHES "_tests$")
        if(MSVC)
            target_compile_options(${_assert_test_target} PRIVATE /UNDEBUG)
        else()
            target_compile_options(${_assert_test_target} PRIVATE -UNDEBUG)
        endif()
    endif()
    get_target_property(_target_type ${_assert_test_target} TYPE)
    if(_target_type STREQUAL "EXECUTABLE")
        materia_target_warnings(${_assert_test_target})
    endif()
endforeach()
