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
        "${CMAKE_BINARY_DIR}/vendor/mujoco")
    set(NK_MUJOCO_TARGET mujoco::mujoco)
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
    src/mujoco_backend.cpp)
# Large structs belong on the heap: worker threads may have only 512 KiB of stack (macOS) and the browser 1 MiB.
if(NOT MSVC)
    target_compile_options(nativekit_sim_mujoco PRIVATE -Wframe-larger-than=65536)
endif()
add_library(NativeKit::sim_mujoco ALIAS nativekit_sim_mujoco)

target_compile_features(nativekit_sim_mujoco PRIVATE cxx_std_20)
target_compile_definitions(nativekit_sim_mujoco PRIVATE NKSIMMUJOCO_BUILDING_LIBRARY)
if(MUJOCO_BOUNDED_SERVOS)
    target_compile_definitions(nativekit_sim_mujoco PRIVATE NKSIM_MUJOCO_BOUNDED_SERVOS)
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
    add_executable(nativekit_sim_mujoco_actuator_stats_tests tests/actuator_stats.cpp)
    target_compile_features(nativekit_sim_mujoco_actuator_stats_tests PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_actuator_stats_tests PRIVATE NativeKit::sim_mujoco)
    if(MUJOCO_BOUNDED_SERVOS)
        target_compile_definitions(nativekit_sim_mujoco_actuator_stats_tests PRIVATE NKSIM_MUJOCO_BOUNDED_SERVOS)
    endif()
    add_test(NAME sim_mujoco_actuator_stats COMMAND nativekit_sim_mujoco_actuator_stats_tests)
    set_tests_properties(sim_mujoco_actuator_stats PROPERTIES LABELS "sim;mujoco" TIMEOUT 30)

    add_executable(nativekit_sim_mujoco_helix_friction_tests tests/helix_friction.cpp)
    target_compile_features(nativekit_sim_mujoco_helix_friction_tests PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_helix_friction_tests PRIVATE NativeKit::sim_mujoco)
    add_test(NAME sim_mujoco_helix_friction COMMAND nativekit_sim_mujoco_helix_friction_tests)
    add_test(NAME sim_mujoco_helix_friction_approximate COMMAND nativekit_sim_mujoco_helix_friction_tests --approximate)
    add_test(NAME sim_mujoco_helix_friction_half_mm COMMAND nativekit_sim_mujoco_helix_friction_tests
        --approximate --lead-mm=0.5 --contact-time-constant=0.0005
        --maximum-effort=0.02 --tightening-effort=0.012 --noslip=1)
    set_tests_properties(sim_mujoco_helix_friction PROPERTIES LABELS "sim;mujoco;fastening" TIMEOUT 60)
    set_tests_properties(sim_mujoco_helix_friction_approximate PROPERTIES LABELS "sim;mujoco;fastening" TIMEOUT 60)
    set_tests_properties(sim_mujoco_helix_friction_half_mm PROPERTIES LABELS "sim;mujoco;fastening" TIMEOUT 60)
    add_test(NAME sim_mujoco_helix_friction_retention_long COMMAND nativekit_sim_mujoco_helix_friction_tests
        --approximate --noslip=1 --retention-seconds=60)
    set_tests_properties(sim_mujoco_helix_friction_retention_long PROPERTIES LABELS "sim;mujoco;fastening" TIMEOUT 180)
    add_test(NAME sim_mujoco_helix_friction_sparse_retention_long COMMAND nativekit_sim_mujoco_helix_friction_tests
        --approximate --noslip=1 --jacobian=sparse --retention-seconds=60)
    set_tests_properties(sim_mujoco_helix_friction_sparse_retention_long PROPERTIES LABELS "sim;mujoco;fastening" TIMEOUT 180)
    add_test(NAME sim_mujoco_helix_friction_dense COMMAND nativekit_sim_mujoco_helix_friction_tests
        --approximate --noslip=1 --jacobian=dense)
    set_tests_properties(sim_mujoco_helix_friction_dense PROPERTIES LABELS "sim;mujoco;fastening" TIMEOUT 60)
    add_test(NAME sim_mujoco_helix_friction_sparse_half_mm COMMAND nativekit_sim_mujoco_helix_friction_tests
        --approximate --lead-mm=0.5 --contact-time-constant=0.0005 --maximum-effort=0.02 --tightening-effort=0.012
        --noslip=1 --jacobian=sparse)
    set_tests_properties(sim_mujoco_helix_friction_sparse_half_mm PROPERTIES LABELS "sim;mujoco;fastening" TIMEOUT 60)

    add_executable(nativekit_sim_mujoco_engine_error_tests tests/engine_errors.cpp)
    target_compile_features(nativekit_sim_mujoco_engine_error_tests PRIVATE cxx_std_20)
    target_include_directories(nativekit_sim_mujoco_engine_error_tests PRIVATE src)
    target_link_libraries(nativekit_sim_mujoco_engine_error_tests PRIVATE ${NK_MUJOCO_TARGET})
    add_test(NAME sim_mujoco_engine_errors COMMAND nativekit_sim_mujoco_engine_error_tests)
    set_tests_properties(sim_mujoco_engine_errors PROPERTIES LABELS "sim;mujoco;threading" TIMEOUT 30)

    add_executable(nativekit_sim_mujoco_solver_capacity_tests tests/solver_capacity.cpp)
    target_compile_features(nativekit_sim_mujoco_solver_capacity_tests PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_solver_capacity_tests PRIVATE NativeKit::sim_mujoco)
    add_test(NAME sim_mujoco_solver_capacity COMMAND nativekit_sim_mujoco_solver_capacity_tests)
    set_tests_properties(sim_mujoco_solver_capacity PROPERTIES LABELS "sim;mujoco" TIMEOUT 30)

    add_executable(nativekit_sim_mujoco_contact_window_tests tests/contact_window.cpp)
    target_compile_features(nativekit_sim_mujoco_contact_window_tests PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_contact_window_tests PRIVATE NativeKit::sim_mujoco)
    add_test(NAME sim_mujoco_contact_window COMMAND nativekit_sim_mujoco_contact_window_tests)
    set_tests_properties(sim_mujoco_contact_window PROPERTIES LABELS "sim;mujoco" TIMEOUT 30)

    add_executable(nativekit_sim_mujoco_grip_preload bench/grip_preload.cpp)
    target_compile_features(nativekit_sim_mujoco_grip_preload PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_grip_preload PRIVATE NativeKit::sim_mujoco)

    add_executable(nativekit_sim_mujoco_friction_profile_tests tests/friction_profile.cpp)
    target_compile_features(nativekit_sim_mujoco_friction_profile_tests PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_friction_profile_tests PRIVATE NativeKit::sim_mujoco)
    add_test(NAME sim_mujoco_friction_profile COMMAND nativekit_sim_mujoco_friction_profile_tests)
    set_tests_properties(sim_mujoco_friction_profile PROPERTIES LABELS "sim;mujoco" TIMEOUT 30)

    add_executable(nativekit_sim_mujoco_tests tests/mujoco.cpp)
    target_compile_features(nativekit_sim_mujoco_tests PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_tests PRIVATE NativeKit::sim_mujoco)
    add_test(NAME sim_mujoco COMMAND nativekit_sim_mujoco_tests)
    set_tests_properties(sim_mujoco PROPERTIES LABELS "sim;mujoco" TIMEOUT 30)

    add_executable(nativekit_sim_mujoco_session_tests tests/session.cpp)
    target_compile_features(nativekit_sim_mujoco_session_tests PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_session_tests PRIVATE NativeKit::sim_mujoco)
    add_test(NAME sim_mujoco_session COMMAND nativekit_sim_mujoco_session_tests)
    set_tests_properties(sim_mujoco_session PROPERTIES LABELS "sim;mujoco" TIMEOUT 30)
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
    # Explicit diagnostics; not production backend options or acceptance tests.
    add_executable(nativekit_sim_mujoco_servo_braking_probe bench/servo_braking.cpp)
    target_compile_features(nativekit_sim_mujoco_servo_braking_probe PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_servo_braking_probe PRIVATE ${NK_MUJOCO_TARGET})

    # Explicit diagnostic: the pinned engine is expected to fail this oracle.
    # Keep it outside CTest until an engine implementation is qualified.
    add_executable(nativekit_sim_mujoco_servo_coupled_probe bench/servo_coupled.cpp)
    target_compile_features(nativekit_sim_mujoco_servo_coupled_probe PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_servo_coupled_probe PRIVATE ${NK_MUJOCO_TARGET})

    add_executable(nativekit_sim_mujoco_servo_api_probe bench/servo_api.cpp)
    target_compile_features(nativekit_sim_mujoco_servo_api_probe PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_servo_api_probe PRIVATE ${NK_MUJOCO_TARGET})

    add_executable(nativekit_sim_mujoco_servo_damping_probe bench/servo_damping.cpp)
    target_compile_features(nativekit_sim_mujoco_servo_damping_probe PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_servo_damping_probe PRIVATE ${NK_MUJOCO_TARGET})

    add_executable(nativekit_sim_mujoco_servo_inverse_probe bench/servo_inverse.cpp)
    target_compile_features(nativekit_sim_mujoco_servo_inverse_probe PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_servo_inverse_probe PRIVATE ${NK_MUJOCO_TARGET})

    add_executable(nativekit_sim_mujoco_servo_control_slots_probe bench/servo_control_slots.cpp)
    target_compile_features(nativekit_sim_mujoco_servo_control_slots_probe PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_servo_control_slots_probe PRIVATE ${NK_MUJOCO_TARGET})

    add_executable(nativekit_sim_mujoco_native_servo_probe bench/native_servo.cpp)
    target_compile_features(nativekit_sim_mujoco_native_servo_probe PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_native_servo_probe PRIVATE NativeKit::sim_mujoco)
    if(MUJOCO_BOUNDED_SERVOS)
        add_test(NAME sim_mujoco_native_bounded_servo COMMAND nativekit_sim_mujoco_native_servo_probe)
        set_tests_properties(sim_mujoco_native_bounded_servo PROPERTIES LABELS "sim;mujoco;fastening" TIMEOUT 30)
    endif()

    add_executable(nativekit_sim_mujoco_noslip_probe bench/noslip_probe.cpp)
    target_compile_features(nativekit_sim_mujoco_noslip_probe PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_noslip_probe PRIVATE ${NK_MUJOCO_TARGET})

    add_executable(nativekit_sim_mujoco_dense_gram_benchmark bench/dense_gram.cpp)
    target_compile_features(nativekit_sim_mujoco_dense_gram_benchmark PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_dense_gram_benchmark PRIVATE ${NK_MUJOCO_TARGET})

    add_executable(nativekit_sim_mujoco_friction_tests tests/friction_impedance.cpp)
    target_compile_features(nativekit_sim_mujoco_friction_tests PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_friction_tests PRIVATE ${NK_MUJOCO_TARGET})
    add_test(NAME sim_mujoco_friction COMMAND nativekit_sim_mujoco_friction_tests)
    set_tests_properties(sim_mujoco_friction PROPERTIES LABELS "sim;mujoco" TIMEOUT 30)

    add_executable(nativekit_sim_mujoco_boundary_tests tests/compound_boundary.cpp)
    target_compile_features(nativekit_sim_mujoco_boundary_tests PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_boundary_tests PRIVATE ${NK_MUJOCO_TARGET})
    add_test(NAME sim_mujoco_boundary COMMAND nativekit_sim_mujoco_boundary_tests)
    set_tests_properties(sim_mujoco_boundary PROPERTIES LABELS "sim;mujoco" TIMEOUT 30)

    add_executable(nativekit_sim_mujoco_benchmark bench/benchmark.cpp)
    target_compile_features(nativekit_sim_mujoco_benchmark PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_benchmark PRIVATE NativeKit::sim_mujoco)

    add_executable(nativekit_sim_mujoco_drilled_sdf bench/drilled_sdf.cpp)
    target_compile_features(nativekit_sim_mujoco_drilled_sdf PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_drilled_sdf PRIVATE ${NK_MUJOCO_TARGET})

    add_executable(nativekit_sim_mujoco_fastening_fixture bench/fastening.cpp)
    target_compile_features(nativekit_sim_mujoco_fastening_fixture PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_mujoco_fastening_fixture PRIVATE ${NK_MUJOCO_TARGET})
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
endforeach()
