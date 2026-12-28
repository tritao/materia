include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/MateriaWarnings.cmake")

add_library(cadkit-c-header-compile OBJECT
    c_header_smoke.c
)

target_include_directories(cadkit-c-header-compile
    PRIVATE
        ${PROJECT_SOURCE_DIR}/core/include
)

add_executable(cadkit-core-smoke
    core_smoke.cpp
)

target_link_libraries(cadkit-core-smoke
    PRIVATE
        cadkit::core
)

add_test(NAME cadkit-core-smoke COMMAND cadkit-core-smoke)

add_executable(cadkit-modeling-smoke modeling_smoke.cpp)
target_link_libraries(cadkit-modeling-smoke PRIVATE cadkit::core)
add_test(NAME cadkit-modeling-smoke COMMAND cadkit-modeling-smoke)

add_executable(cadkit-sketch-smoke sketch_smoke.cpp)
target_link_libraries(cadkit-sketch-smoke PRIVATE cadkit::core)
add_test(NAME cadkit-sketch-smoke COMMAND cadkit-sketch-smoke)

add_executable(cadkit-planar-smoke planar_smoke.cpp)
target_link_libraries(cadkit-planar-smoke PRIVATE cadkit::core)
add_test(NAME cadkit-planar-smoke COMMAND cadkit-planar-smoke)

add_executable(cadkit-naming-smoke naming_smoke.cpp)
target_link_libraries(cadkit-naming-smoke PRIVATE cadkit::core)
add_test(NAME cadkit-naming-smoke COMMAND cadkit-naming-smoke)

# Not a test: `cadkit-naming-benchmark` times naming against OCCT (TN2's budget).
add_executable(cadkit-naming-benchmark ${PROJECT_SOURCE_DIR}/benchmarks/naming_benchmark.cpp ${PROJECT_SOURCE_DIR}/core/src/naming.cpp)
target_compile_features(cadkit-naming-benchmark PRIVATE cxx_std_17)
target_include_directories(cadkit-naming-benchmark SYSTEM PRIVATE ${CADKIT_OCCT_INCLUDE_DIR})
target_link_libraries(cadkit-naming-benchmark PRIVATE TKBO TKFillet TKPrim TKTopAlgo TKBRep)

add_executable(cadkit-shape-bytes-smoke shape_bytes_smoke.cpp)
target_link_libraries(cadkit-shape-bytes-smoke PRIVATE cadkit::core)
add_test(NAME cadkit-shape-bytes-smoke COMMAND cadkit-shape-bytes-smoke)

add_executable(cadkit-feature-graph-smoke feature_graph_smoke.cpp)
target_link_libraries(cadkit-feature-graph-smoke PRIVATE cadkit::core)
add_test(NAME cadkit-feature-graph-smoke COMMAND cadkit-feature-graph-smoke)

add_executable(cadkit-brep-edit-smoke brep_edit_smoke.cpp)
target_link_libraries(cadkit-brep-edit-smoke PRIVATE cadkit::core)
add_test(NAME cadkit-brep-edit-smoke COMMAND cadkit-brep-edit-smoke)

add_executable(cadkit-manifold-feature-graph-smoke manifold_feature_graph_smoke.cpp)
target_link_libraries(cadkit-manifold-feature-graph-smoke PRIVATE cadkit::core)
add_test(NAME cadkit-manifold-feature-graph-smoke COMMAND cadkit-manifold-feature-graph-smoke)

add_executable(cadkit-manifold-brep-ops-smoke manifold_brep_ops_smoke.cpp)
target_link_libraries(cadkit-manifold-brep-ops-smoke PRIVATE cadkit::core)
add_test(NAME cadkit-manifold-brep-ops-smoke COMMAND cadkit-manifold-brep-ops-smoke)

add_executable(cadkit-exit-with-live-handles exit_with_live_handles.cpp)
target_link_libraries(cadkit-exit-with-live-handles PRIVATE cadkit::core)
add_test(NAME cadkit-exit-with-live-handles COMMAND cadkit-exit-with-live-handles)

# Tests use assert for setup calls as well as checks; keep them active in Release.
foreach(_cadkit_test_target IN ITEMS
        cadkit-c-header-compile
        cadkit-core-smoke
        cadkit-modeling-smoke
        cadkit-sketch-smoke
        cadkit-planar-smoke
        cadkit-naming-smoke
        cadkit-naming-benchmark
        cadkit-shape-bytes-smoke
        cadkit-feature-graph-smoke
        cadkit-brep-edit-smoke
        cadkit-manifold-feature-graph-smoke
        cadkit-manifold-brep-ops-smoke
        cadkit-exit-with-live-handles)
    materia_target_warnings(${_cadkit_test_target})
    if(MSVC)
        target_compile_options(${_cadkit_test_target} PRIVATE /UNDEBUG)
    else()
        target_compile_options(${_cadkit_test_target} PRIVATE -UNDEBUG)
    endif()
endforeach()
