cmake_minimum_required(VERSION 3.21)
project(stockkit_core VERSION 0.1.0 LANGUAGES C CXX)

include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/MateriaWarnings.cmake")

# Tests and the benchmark build only when StockKit core is the top-level project.
if(CMAKE_SOURCE_DIR STREQUAL CMAKE_CURRENT_SOURCE_DIR)
    include(CTest)
endif()
option(SK_UNIFORM_TILES "Store equal tile rays once (disable for dense regression reference)" ON)
option(SK_BUILD_SHARED "Build StockKit core as a shared library" ON)
if(CMAKE_SOURCE_DIR STREQUAL CMAKE_CURRENT_SOURCE_DIR AND NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE Release)
endif()

if(SK_BUILD_SHARED)
    set(SK_LIBRARY_TYPE SHARED)
else()
    set(SK_LIBRARY_TYPE STATIC)
endif()

add_library(stockkit_core ${SK_LIBRARY_TYPE}
    src/api.cpp
    src/ring/api_ring.cpp
    src/ring/rake.cpp
    src/ring/ring.cpp
    src/contour.cpp
    src/mesh.cpp
    src/pool.cpp
    src/preview.cpp
    src/profile.cpp
    src/stock.cpp
    src/sweep.cpp
    src/wire.cpp
    src/components.cpp
    src/material_domain.cpp
    src/tool.cpp
)
target_compile_definitions(stockkit_core PRIVATE SK_UNIFORM_TILES=$<BOOL:${SK_UNIFORM_TILES}>)
target_compile_features(stockkit_core PUBLIC c_std_11 PRIVATE cxx_std_20)
target_include_directories(stockkit_core PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}/include)
target_include_directories(stockkit_core PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/src)
find_package(Threads REQUIRED)
target_link_libraries(stockkit_core PRIVATE Threads::Threads)
set_target_properties(stockkit_core PROPERTIES
    C_VISIBILITY_PRESET hidden
    CXX_VISIBILITY_PRESET hidden
    VISIBILITY_INLINES_HIDDEN ON
    POSITION_INDEPENDENT_CODE ON)
if(SK_BUILD_SHARED)
    target_compile_definitions(stockkit_core PRIVATE SK_BUILDING_LIBRARY=1)
else()
    target_compile_definitions(stockkit_core PUBLIC SK_STATIC=1)
endif()
materia_target_warnings(stockkit_core)
if(NOT MSVC)
    # fma must stay a real fused multiply-add for the exact predicates, and
    # plain operations must not be contracted into one.
    target_compile_options(stockkit_core PRIVATE -ffp-contract=off)
endif()
add_library(stockkit::core ALIAS stockkit_core)

if(CMAKE_SOURCE_DIR STREQUAL CMAKE_CURRENT_SOURCE_DIR AND BUILD_TESTING)
    add_executable(stockkit_rake_tests tests/rake_tests.cpp)
    target_link_libraries(stockkit_rake_tests PRIVATE stockkit_core)
    target_compile_features(stockkit_rake_tests PRIVATE cxx_std_17)
    add_test(NAME stockkit_rake_tests COMMAND stockkit_rake_tests)

    add_executable(stockkit_ring_tests tests/ring_tests.cpp)
    target_link_libraries(stockkit_ring_tests PRIVATE stockkit_core)
    target_compile_features(stockkit_ring_tests PRIVATE cxx_std_17)
    add_test(NAME stockkit_ring_tests COMMAND stockkit_ring_tests)

    add_executable(stockkit_sweep_tests tests/sweep_tests.cpp)
    target_link_libraries(stockkit_sweep_tests PRIVATE stockkit_core)
    target_compile_features(stockkit_sweep_tests PRIVATE cxx_std_17)
    add_test(NAME stockkit_sweep_tests COMMAND stockkit_sweep_tests)

    add_executable(stockkit_mesh_tests tests/mesh_tests.cpp)
    target_link_libraries(stockkit_mesh_tests PRIVATE stockkit_core)
    target_compile_features(stockkit_mesh_tests PRIVATE cxx_std_17)
    add_test(NAME stockkit_mesh_tests COMMAND stockkit_mesh_tests)

    add_executable(stockkit_stock_tests tests/stock_tests.cpp)
    target_link_libraries(stockkit_stock_tests PRIVATE stockkit_core)
    target_compile_features(stockkit_stock_tests PRIVATE cxx_std_17)
    add_test(NAME stockkit_stock_tests COMMAND stockkit_stock_tests)

    add_executable(stockkit_sheet_tests tests/sheet_tests.cpp)
    target_link_libraries(stockkit_sheet_tests PRIVATE stockkit_core)
    target_compile_features(stockkit_sheet_tests PRIVATE cxx_std_17)
    if(SK_UNIFORM_TILES)
        add_test(NAME stockkit_sheet_tests COMMAND stockkit_sheet_tests)
    else()
        add_test(NAME stockkit_sheet_tests COMMAND stockkit_sheet_tests --small)
    endif()

    add_executable(stockkit_wire_tests tests/wire_tests.cpp)
    target_link_libraries(stockkit_wire_tests PRIVATE stockkit_core)
    target_compile_features(stockkit_wire_tests PRIVATE cxx_std_17)
    if(NOT MSVC)
        # Match stockkit_core's IEEE-754 non-contracted arithmetic in exact-equality
        # reference checks (e.g. scalar_components on FMA-capable targets / GCC 15 / ARM64).
        target_compile_options(stockkit_wire_tests PRIVATE -ffp-contract=off)
    endif()
    add_test(NAME stockkit_wire_tests COMMAND stockkit_wire_tests)

    add_executable(stockkit_component_memory_tests tests/component_memory_tests.cpp)
    target_link_libraries(stockkit_component_memory_tests PRIVATE stockkit_core)
    target_compile_features(stockkit_component_memory_tests PRIVATE cxx_std_17)
    add_test(NAME stockkit_component_memory_tests COMMAND stockkit_component_memory_tests)

    add_executable(stockkit_exit_with_live_handles tests/exit_with_live_handles.cpp)
    target_link_libraries(stockkit_exit_with_live_handles PRIVATE stockkit_core)
    target_compile_features(stockkit_exit_with_live_handles PRIVATE cxx_std_17)
    if(MSVC)
        target_compile_options(stockkit_exit_with_live_handles PRIVATE /UNDEBUG)
    else()
        target_compile_options(stockkit_exit_with_live_handles PRIVATE -UNDEBUG)
    endif()
    add_test(NAME stockkit_exit_with_live_handles COMMAND stockkit_exit_with_live_handles)

    add_executable(stockkit_wire_bench tests/wire_bench.cpp)
    target_link_libraries(stockkit_wire_bench PRIVATE stockkit_core)
    target_compile_features(stockkit_wire_bench PRIVATE cxx_std_17)

    add_executable(stockkit_core_bench tests/bench.cpp)
    target_link_libraries(stockkit_core_bench PRIVATE stockkit_core)
    target_compile_features(stockkit_core_bench PRIVATE cxx_std_17)

    foreach(test_target IN ITEMS stockkit_rake_tests stockkit_ring_tests stockkit_sweep_tests
            stockkit_mesh_tests stockkit_stock_tests stockkit_sheet_tests stockkit_wire_tests
            stockkit_component_memory_tests stockkit_exit_with_live_handles
            stockkit_wire_bench stockkit_core_bench)
        materia_target_warnings(${test_target})
    endforeach()
endif()
