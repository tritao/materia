include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/MateriaWarnings.cmake")

set(NKSIM_PHYSICS_BACKEND_SOURCES
    src/physics_backend.cpp
    src/physics_backend_kinematics.cpp
    src/physics_backend_contacts.cpp
    src/physics_backend_dynamics.cpp)

add_library(nativekit_sim_core ${NK_LIBRARY_TYPE}
    src/world.cpp
    src/world_entities.cpp
    src/clock.cpp
    src/body.cpp
    src/joint.cpp
    src/shape.cpp
    src/snapshot.cpp
    src/scene_sync.cpp
    ${NKSIM_PHYSICS_BACKEND_SOURCES}
    src/host.cpp
    src/session.cpp
    src/session_entities.cpp
    src/session_c_api.cpp)
# Large structs belong on the heap: worker threads may have only 512 KiB of stack (macOS) and the browser 1 MiB.
materia_target_warnings(nativekit_sim_core)
add_library(NativeKit::sim_core ALIAS nativekit_sim_core)

target_compile_features(nativekit_sim_core PRIVATE cxx_std_20)
target_compile_definitions(nativekit_sim_core PRIVATE NKSIM_BUILDING_LIBRARY)
if(NK_ENABLE_NO_EXCEPTIONS)
    target_compile_definitions(nativekit_sim_core PRIVATE NK_ENABLE_NO_EXCEPTIONS=1)
    if(MSVC)
        target_compile_options(nativekit_sim_core PRIVATE /EHs-c-)
    else()
        target_compile_options(nativekit_sim_core PRIVATE -fno-exceptions)
    endif()
endif()
target_include_directories(nativekit_sim_core
    PUBLIC
        $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>
        $<BUILD_INTERFACE:${NKSIM_SCENEKIT_DIR}/scene/include>
        $<INSTALL_INTERFACE:${CMAKE_INSTALL_INCLUDEDIR}>
    PRIVATE src)
target_link_libraries(nativekit_sim_core PUBLIC NativeKit::scene)
find_package(Threads REQUIRED)
target_link_libraries(nativekit_sim_core PRIVATE Threads::Threads)
set_target_properties(nativekit_sim_core PROPERTIES
    EXPORT_NAME sim_core
    CXX_VISIBILITY_PRESET hidden
    VISIBILITY_INLINES_HIDDEN YES
    VERSION ${PROJECT_VERSION}
    SOVERSION 0)

if(NK_BUILD_EXAMPLES)
    add_executable(nativekit_sim_core_falling_body examples/falling_body.cpp)
    target_compile_features(nativekit_sim_core_falling_body PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_core_falling_body PRIVATE NativeKit::sim_core)
endif()

if(NK_BUILD_TESTS)
    add_executable(nativekit_sim_convex_overlap_tests tests/convex_overlap.cpp)
    target_compile_features(nativekit_sim_convex_overlap_tests PRIVATE cxx_std_20)
    add_test(NAME sim_convex_overlap COMMAND nativekit_sim_convex_overlap_tests)
    set_tests_properties(sim_convex_overlap PROPERTIES LABELS "sim;geometry" TIMEOUT 30)

    add_executable(nativekit_sim_hull_planes_tests tests/hull_planes.cpp)
    target_compile_features(nativekit_sim_hull_planes_tests PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_hull_planes_tests PRIVATE Threads::Threads)
    add_test(NAME sim_hull_planes COMMAND nativekit_sim_hull_planes_tests)
    set_tests_properties(sim_hull_planes PROPERTIES LABELS "sim;geometry" TIMEOUT 30)

    add_executable(nativekit_sim_core_benchmark bench/benchmark.cpp)
    target_compile_features(nativekit_sim_core_benchmark PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_core_benchmark PRIVATE NativeKit::sim_core)
endif()

if(NK_BUILD_TESTS)
    # Direct backend tests cover analytical dynamics independently of the C ABI.
    add_executable(nativekit_sim_effort_tests tests/effort.cpp ${NKSIM_PHYSICS_BACKEND_SOURCES})
    target_compile_features(nativekit_sim_effort_tests PRIVATE cxx_std_20)
    target_include_directories(nativekit_sim_effort_tests PRIVATE src include)
    target_link_libraries(nativekit_sim_effort_tests PRIVATE NativeKit::scene)
    add_test(NAME sim_effort COMMAND nativekit_sim_effort_tests)
    set_tests_properties(sim_effort PROPERTIES LABELS "sim;dynamics" TIMEOUT 30)

    add_executable(nativekit_sim_brake_state_tests tests/brake_state.cpp)
    target_compile_features(nativekit_sim_brake_state_tests PRIVATE cxx_std_20)
    add_test(NAME sim_brake_state COMMAND nativekit_sim_brake_state_tests)
    set_tests_properties(sim_brake_state PROPERTIES LABELS "sim;brake" TIMEOUT 30)

    add_executable(nativekit_sim_core_tests tests/sim_core.cpp)
    target_compile_features(nativekit_sim_core_tests PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_core_tests PRIVATE NativeKit::sim_core)
    add_test(NAME sim_core COMMAND nativekit_sim_core_tests)
    set_tests_properties(sim_core PROPERTIES LABELS "sim" TIMEOUT 30)

    add_executable(nativekit_sim_core_c_api_tests tests/c_api.c)
    set_target_properties(nativekit_sim_core_c_api_tests PROPERTIES LINKER_LANGUAGE CXX)
    target_include_directories(nativekit_sim_core_c_api_tests PRIVATE include)
    target_link_libraries(nativekit_sim_core_c_api_tests PRIVATE NativeKit::sim_core)
    add_test(NAME sim_core_c_api COMMAND nativekit_sim_core_c_api_tests)
    set_tests_properties(sim_core_c_api PROPERTIES LABELS "sim;abi" TIMEOUT 30)

    add_executable(nativekit_sim_core_host_tests tests/host.cpp)
    target_compile_features(nativekit_sim_core_host_tests PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_core_host_tests PRIVATE NativeKit::sim_core)
    add_test(NAME sim_core_host COMMAND nativekit_sim_core_host_tests)
    set_tests_properties(sim_core_host PROPERTIES LABELS "sim;threading" TIMEOUT 30)

    add_executable(nativekit_sim_core_session_tests tests/session.cpp)
    target_compile_features(nativekit_sim_core_session_tests PRIVATE cxx_std_20)
    target_link_libraries(nativekit_sim_core_session_tests PRIVATE NativeKit::sim_core)
    add_test(NAME sim_core_session COMMAND nativekit_sim_core_session_tests)
    set_tests_properties(sim_core_session PROPERTIES LABELS "sim;threading" TIMEOUT 30)

    add_executable(nativekit_sim_core_exit_with_live_handles tests/exit_with_live_handles.cpp)
    target_compile_features(nativekit_sim_core_exit_with_live_handles PRIVATE cxx_std_20)
    materia_target_warnings(nativekit_sim_core_exit_with_live_handles)
    target_link_libraries(nativekit_sim_core_exit_with_live_handles PRIVATE NativeKit::sim_core)
    add_test(NAME sim_core_exit_with_live_handles COMMAND nativekit_sim_core_exit_with_live_handles)
    set_tests_properties(sim_core_exit_with_live_handles PROPERTIES
        LABELS "sim;abi"
        TIMEOUT 30
        ENVIRONMENT "ASAN_OPTIONS=detect_leaks=0")
endif()

install(TARGETS nativekit_sim_core EXPORT NativeKitTargets
    RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR}
    LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}
    ARCHIVE DESTINATION ${CMAKE_INSTALL_LIBDIR})
install(DIRECTORY include/ DESTINATION ${CMAKE_INSTALL_INCLUDEDIR})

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
