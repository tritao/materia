include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/MateriaWarnings.cmake")

if(CADKIT_BUILD_SHARED)
    set(CADKIT_CORE_LIBRARY_TYPE SHARED)
else()
    set(CADKIT_CORE_LIBRARY_TYPE STATIC)
endif()

add_library(cadkit-core ${CADKIT_CORE_LIBRARY_TYPE}
    src/cadkit_core.cpp
    src/cadkit_io.cpp
    src/cadkit_features.cpp
    src/feature_graph_common.cpp
    src/cadkit_feature_graph.cpp
    src/cadkit_feature_graph_ops.cpp
    src/brep_edit_ops.cpp
    src/spine_loft.cpp
    src/manifold_feature_graph.cpp
    src/cadkit_booleans.cpp
    src/cadkit_modeling.cpp
    src/cadkit_queries.cpp
    src/cadkit_queries_spatial.cpp
    src/cadkit_queries_witness.cpp
    src/cadkit_geometry.cpp
    src/cadkit_mesh.cpp
    src/cadkit_planar.cpp
    src/cadkit_naming_api.cpp
    src/naming.cpp
    src/sketch2d.cpp
    src/sketch_offset.cpp
    src/sketch_regions.cpp
)

include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/MateriaWarnings.cmake")

if(CADKIT_BUILD_SHARED)
    target_compile_definitions(cadkit-core PRIVATE CADKIT_SHARED=1)
endif()

set_target_properties(cadkit-core PROPERTIES
    OUTPUT_NAME cadkit-core
)

target_compile_features(cadkit-core PUBLIC c_std_11 PRIVATE cxx_std_17)
materia_target_warnings(cadkit-core)

target_include_directories(cadkit-core
    PUBLIC
        ${CMAKE_CURRENT_SOURCE_DIR}/include
)
target_include_directories(cadkit-core SYSTEM
    PRIVATE
        ${CADKIT_OCCT_INCLUDE_DIR}
)

target_link_libraries(cadkit-core
    PRIVATE
        cadkit-manifold
        TKBO
        TKDE
        TKDESTEP
        TKFillet
        TKOffset
        TKShHealing
        TKMesh
        TKPrim
        TKTopAlgo
        TKBRep
        TKXSBase
)

if(WIN32 AND CADKIT_BUILD_SHARED)
    set_target_properties(cadkit-core PROPERTIES WINDOWS_EXPORT_ALL_SYMBOLS ON)
endif()

add_library(cadkit::core ALIAS cadkit-core)
