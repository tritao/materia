# Minimal vendored build of elalish/manifold v3.5.5 (Apache-2.0).
# Pure C++17 core with MANIFOLD_PAR=-1 (no TBB) and no CrossSection (no Clipper2).

include(CheckCXXCompilerFlag)
include("${CMAKE_CURRENT_LIST_DIR}/../../../../cmake/MateriaWarnings.cmake")

add_library(cadkit-manifold STATIC
    src/boolean3.cpp
    src/boolean_result.cpp
    src/constructors.cpp
    src/csg_tree.cpp
    src/edge_op.cpp
    src/execution_impl.cpp
    src/face_op.cpp
    src/impl.cpp
    src/manifold.cpp
    src/minkowski.cpp
    src/polygon.cpp
    src/properties.cpp
    src/quickhull.cpp
    src/sdf.cpp
    src/smoothing.cpp
    src/sort.cpp
    src/subdivision.cpp
    src/tree2d.cpp
)

set_target_properties(cadkit-manifold PROPERTIES
    POSITION_INDEPENDENT_CODE ON
    CXX_VISIBILITY_PRESET hidden
    VISIBILITY_INLINES_HIDDEN ON
)

target_compile_features(cadkit-manifold PUBLIC cxx_std_17)

target_compile_definitions(cadkit-manifold
    PUBLIC
        MANIFOLD_PAR=-1
        MANIFOLD_NO_IOSTREAM
        MANIFOLD_NO_FILESYSTEM
)

target_include_directories(cadkit-manifold
    PUBLIC
        "${CMAKE_CURRENT_SOURCE_DIR}/include"
    PRIVATE
        "${CMAKE_CURRENT_SOURCE_DIR}/src"
)

if(MSVC)
    target_compile_options(cadkit-manifold PRIVATE /DNOMINMAX /bigobj /fp:precise /W0)
else()
    target_compile_options(cadkit-manifold PRIVATE -w)
    check_cxx_compiler_flag(-ffp-contract=off CADKIT_MANIFOLD_HAS_FP_CONTRACT)
    check_cxx_compiler_flag(-fexcess-precision=standard CADKIT_MANIFOLD_HAS_FP_PRECISION)
    if(CADKIT_MANIFOLD_HAS_FP_CONTRACT)
        target_compile_options(cadkit-manifold PRIVATE -ffp-contract=off)
    endif()
    if(CADKIT_MANIFOLD_HAS_FP_PRECISION)
        target_compile_options(cadkit-manifold PRIVATE -fexcess-precision=standard)
    endif()
endif()

materia_mark_vendor_target_system(cadkit-manifold)
