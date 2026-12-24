find_package(Python3 COMPONENTS Interpreter REQUIRED)

set(NKSCENE_RENDER_SHADER_INPUTS
    shaders/scene_vertex.glsl
    shaders/scene_fragment.glsl
    shaders/pick_vertex.glsl
    shaders/pick_fragment.glsl
    shaders/postprocess_vertex.glsl
    shaders/postprocess_fragment.glsl
    shaders/stroke_vertex.glsl
    shaders/stroke_fragment.glsl
    shaders/lines_vertex.glsl
    shaders/lines_fragment.glsl
    shaders/workplane_vertex.glsl
    shaders/workplane_fragment.glsl
    tools/generate-shaders.py)
add_custom_target(nativekit_scene_render_shaders_check
    COMMAND ${Python3_EXECUTABLE} "${CMAKE_CURRENT_SOURCE_DIR}/tools/generate-shaders.py"
        --check
    DEPENDS ${NKSCENE_RENDER_SHADER_INPUTS}
    VERBATIM)

set(NKSCENE_SURFACE_LOD_SOURCES
    src/surface_lod.cpp
    third_party/meshoptimizer/simplifier.cpp
    third_party/meshoptimizer/indexgenerator.cpp
    third_party/meshoptimizer/allocator.cpp)

add_library(nativekit_scene_render ${NK_LIBRARY_TYPE}
    ${NKSCENE_SURFACE_LOD_SOURCES}
    src/gpu_executor.cpp
    src/gpu_executor_pipelines.cpp
    src/gpu_executor_resources.cpp
    src/gpu_executor_passes.cpp
    src/instance_batches.cpp
    src/picking.cpp
    src/render_compiler.cpp
    src/render_c_api.cpp
    src/render_items.cpp
    src/render_plan.cpp
    src/resource_cache.cpp
    src/spatial_index.cpp)
option(NKSCENE_REPEAT_BENCHMARK "Benchmark repeated copies of the first loaded desktop scene" OFF)
if(NKSCENE_REPEAT_BENCHMARK)
    target_compile_definitions(nativekit_scene_render PRIVATE NKSCENE_REPEAT_BENCHMARK=1)
endif()
add_library(NativeKit::scene_render ALIAS nativekit_scene_render)
target_compile_features(nativekit_scene_render PRIVATE cxx_std_20)
if(NOT MSVC)
    target_compile_options(nativekit_scene_render PRIVATE -Wall -Wextra -Wframe-larger-than=32768)
endif()
target_compile_definitions(nativekit_scene_render PRIVATE NKSRENDER_BUILDING_LIBRARY)
target_include_directories(nativekit_scene_render
    PUBLIC
        $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>
        $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/../scene/include>
        $<INSTALL_INTERFACE:${CMAKE_INSTALL_INCLUDEDIR}>
    PRIVATE
        src
        "${CMAKE_CURRENT_SOURCE_DIR}/../scene/src")
target_link_libraries(nativekit_scene_render PUBLIC NativeKit::scene NativeKit::gpu)
set_target_properties(nativekit_scene_render PROPERTIES
    EXPORT_NAME scene_render
    CXX_VISIBILITY_PRESET hidden
    VISIBILITY_INLINES_HIDDEN YES
    VERSION ${PROJECT_VERSION}
    SOVERSION 0)

if(NK_BUILD_TESTS)
    if(NKSCENE_REPEAT_BENCHMARK)
        add_executable(nativekit_scene_render_prepass_tests tests/prepass.cpp)
        target_compile_features(nativekit_scene_render_prepass_tests PRIVATE cxx_std_20)
        target_compile_definitions(nativekit_scene_render_prepass_tests PRIVATE NKSCENE_REPEAT_BENCHMARK=1)
        target_include_directories(nativekit_scene_render_prepass_tests PRIVATE
            src "${CMAKE_CURRENT_SOURCE_DIR}/../scene/src")
        target_link_libraries(nativekit_scene_render_prepass_tests PRIVATE NativeKit::scene_render)
        add_test(NAME scene_render_prepass COMMAND nativekit_scene_render_prepass_tests)
    endif()
    add_executable(nativekit_scene_render_lod_tests tests/surface_lod.cpp ${NKSCENE_SURFACE_LOD_SOURCES})
    target_compile_features(nativekit_scene_render_lod_tests PRIVATE cxx_std_20)
    target_include_directories(nativekit_scene_render_lod_tests PRIVATE src)
    target_link_libraries(nativekit_scene_render_lod_tests PRIVATE NativeKit::scene)
    add_test(NAME scene_render_surface_lod COMMAND nativekit_scene_render_lod_tests)
    set_tests_properties(scene_render_surface_lod PROPERTIES LABELS "scene;render" TIMEOUT 30)
    add_executable(nativekit_scene_render_benchmark bench/benchmark.cpp)
    target_compile_features(nativekit_scene_render_benchmark PRIVATE cxx_std_20)
    target_include_directories(nativekit_scene_render_benchmark PRIVATE
        src "${CMAKE_CURRENT_SOURCE_DIR}/../scene/src")
    target_link_libraries(nativekit_scene_render_benchmark PRIVATE NativeKit::scene_render
        NativeKit::scene)
    add_test(NAME scene_render_benchmark COMMAND nativekit_scene_render_benchmark)
    set_tests_properties(scene_render_benchmark PROPERTIES LABELS "scene;render;benchmark"
        TIMEOUT 30)

    add_executable(nativekit_scene_render_dynamic_benchmark bench/dynamic_scene_benchmark.cpp)
    target_compile_features(nativekit_scene_render_dynamic_benchmark PRIVATE cxx_std_20)
    target_include_directories(nativekit_scene_render_dynamic_benchmark PRIVATE
        src "${CMAKE_CURRENT_SOURCE_DIR}/../scene/src")
    target_link_libraries(nativekit_scene_render_dynamic_benchmark PRIVATE
        NativeKit::scene_render NativeKit::scene)

    add_executable(nativekit_scene_render_tests tests/compiler.cpp)
    target_compile_features(nativekit_scene_render_tests PRIVATE cxx_std_20)
    target_include_directories(nativekit_scene_render_tests PRIVATE
        src "${CMAKE_CURRENT_SOURCE_DIR}/../scene/src")
    target_link_libraries(nativekit_scene_render_tests PRIVATE NativeKit::scene_render
        NativeKit::scene)
    add_test(NAME scene_render_compiler COMMAND nativekit_scene_render_tests)
    set_tests_properties(scene_render_compiler PROPERTIES LABELS "scene;render" TIMEOUT 30)

    add_executable(nativekit_scene_render_c_api_tests tests/c_api.c)
    set_target_properties(nativekit_scene_render_c_api_tests PROPERTIES LINKER_LANGUAGE CXX)
    target_include_directories(nativekit_scene_render_c_api_tests PRIVATE
        "${CMAKE_CURRENT_SOURCE_DIR}/../scene/include" include)
    target_link_libraries(nativekit_scene_render_c_api_tests PRIVATE NativeKit::scene_render
        NativeKit::scene)
    add_test(NAME scene_render_c_api COMMAND nativekit_scene_render_c_api_tests)
    set_tests_properties(scene_render_c_api PROPERTIES LABELS "scene;render;abi" TIMEOUT 30)

    # NO_AT_BRIDGE keeps GTK from loading its accessibility bridge, which leaks and which no test uses.
    if(UNIX AND NOT APPLE AND NOT ANDROID AND NOT EMSCRIPTEN)
        find_program(NKSRENDER_XVFB_RUN xvfb-run)
        if(NKSRENDER_XVFB_RUN)
            add_executable(nativekit_scene_render_gpu_tests tests/gpu.cpp)
            target_compile_features(nativekit_scene_render_gpu_tests PRIVATE cxx_std_20)
            target_include_directories(nativekit_scene_render_gpu_tests PRIVATE
                src "${CMAKE_CURRENT_SOURCE_DIR}/../scene/src")
            target_link_libraries(nativekit_scene_render_gpu_tests PRIVATE NativeKit::scene_render
                NativeKit::scene NativeKit::gpu NativeKit::nativekit)
            add_test(NAME scene_render_gpu
                COMMAND ${NKSRENDER_XVFB_RUN} -a $<TARGET_FILE:nativekit_scene_render_gpu_tests>)
            # It rasterizes hundreds of megapixel frames in software: about two CPU minutes, far longer on a busy machine.
            set_tests_properties(scene_render_gpu PROPERTIES
                LABELS "scene;render;graphics;gpu"
                TIMEOUT 120
                ENVIRONMENT "LIBGL_ALWAYS_SOFTWARE=1;NO_AT_BRIDGE=1")

            add_executable(nativekit_scene_render_section_tests tests/section_caps.cpp)
            target_compile_features(nativekit_scene_render_section_tests PRIVATE cxx_std_20)
            target_include_directories(nativekit_scene_render_section_tests PRIVATE src "${CMAKE_CURRENT_SOURCE_DIR}/../scene/src")
            target_link_libraries(nativekit_scene_render_section_tests PRIVATE NativeKit::scene_render NativeKit::scene NativeKit::gpu NativeKit::nativekit)
            add_test(NAME scene_render_sections COMMAND ${NKSRENDER_XVFB_RUN} -a $<TARGET_FILE:nativekit_scene_render_section_tests>)
            set_tests_properties(scene_render_sections PROPERTIES LABELS "scene;render;graphics;gpu" TIMEOUT 60 ENVIRONMENT "LIBGL_ALWAYS_SOFTWARE=1;NO_AT_BRIDGE=1")

            add_executable(nativekit_scene_render_contour_tests tests/section_contours.cpp)
            target_compile_features(nativekit_scene_render_contour_tests PRIVATE cxx_std_20)
            target_include_directories(nativekit_scene_render_contour_tests PRIVATE src "${CMAKE_CURRENT_SOURCE_DIR}/../scene/src")
            target_link_libraries(nativekit_scene_render_contour_tests PRIVATE NativeKit::scene_render NativeKit::scene NativeKit::gpu NativeKit::nativekit)
            add_test(NAME scene_render_contours COMMAND ${NKSRENDER_XVFB_RUN} -a $<TARGET_FILE:nativekit_scene_render_contour_tests>)
            set_tests_properties(scene_render_contours PROPERTIES LABELS "scene;render;graphics;gpu" TIMEOUT 60 ENVIRONMENT "LIBGL_ALWAYS_SOFTWARE=1;NO_AT_BRIDGE=1")

            add_executable(nativekit_scene_render_multi_draw_tests tests/surface_multi_draw.cpp)
            target_compile_features(nativekit_scene_render_multi_draw_tests PRIVATE cxx_std_20)
            target_include_directories(nativekit_scene_render_multi_draw_tests PRIVATE src "${CMAKE_CURRENT_SOURCE_DIR}/../scene/src")
            target_link_libraries(nativekit_scene_render_multi_draw_tests PRIVATE NativeKit::scene_render NativeKit::scene NativeKit::gpu NativeKit::nativekit)
            add_test(NAME scene_render_surface_multi_draw COMMAND ${NKSRENDER_XVFB_RUN} -a $<TARGET_FILE:nativekit_scene_render_multi_draw_tests>)
            set_tests_properties(scene_render_surface_multi_draw PROPERTIES LABELS "scene;render;graphics;gpu" TIMEOUT 60 ENVIRONMENT "LIBGL_ALWAYS_SOFTWARE=1")

            add_executable(nativekit_scene_render_skip_hidden_tests tests/skip_hidden.cpp)
            target_compile_features(nativekit_scene_render_skip_hidden_tests PRIVATE cxx_std_20)
            target_include_directories(nativekit_scene_render_skip_hidden_tests PRIVATE src "${CMAKE_CURRENT_SOURCE_DIR}/../scene/src")
            target_link_libraries(nativekit_scene_render_skip_hidden_tests PRIVATE NativeKit::scene_render NativeKit::scene NativeKit::gpu NativeKit::nativekit)
            add_test(NAME scene_render_skip_hidden COMMAND ${NKSRENDER_XVFB_RUN} -a $<TARGET_FILE:nativekit_scene_render_skip_hidden_tests>)
            set_tests_properties(scene_render_skip_hidden PROPERTIES LABELS "scene;render;graphics;gpu" TIMEOUT 60 ENVIRONMENT "LIBGL_ALWAYS_SOFTWARE=1")

            add_executable(nativekit_scene_render_specular_tests tests/specular_aa.cpp)
            target_compile_features(nativekit_scene_render_specular_tests PRIVATE cxx_std_20)
            target_include_directories(nativekit_scene_render_specular_tests PRIVATE src "${CMAKE_CURRENT_SOURCE_DIR}/../scene/src")
            target_link_libraries(nativekit_scene_render_specular_tests PRIVATE NativeKit::scene_render NativeKit::scene NativeKit::gpu NativeKit::nativekit)
            add_test(NAME scene_render_specular_aa COMMAND ${NKSRENDER_XVFB_RUN} -a $<TARGET_FILE:nativekit_scene_render_specular_tests>)
            set_tests_properties(scene_render_specular_aa PROPERTIES LABELS "scene;render;graphics;gpu" TIMEOUT 90 ENVIRONMENT "LIBGL_ALWAYS_SOFTWARE=1;NO_AT_BRIDGE=1")

            add_executable(nativekit_scene_render_normal_tests tests/normal_mapping.cpp)
            target_compile_features(nativekit_scene_render_normal_tests PRIVATE cxx_std_20)
            target_include_directories(nativekit_scene_render_normal_tests PRIVATE src "${CMAKE_CURRENT_SOURCE_DIR}/../scene/src")
            target_link_libraries(nativekit_scene_render_normal_tests PRIVATE NativeKit::scene_render NativeKit::scene NativeKit::gpu NativeKit::nativekit)
            add_test(NAME scene_render_normal_mapping COMMAND ${NKSRENDER_XVFB_RUN} -a $<TARGET_FILE:nativekit_scene_render_normal_tests>)
            set_tests_properties(scene_render_normal_mapping PROPERTIES LABELS "scene;render;graphics;gpu" TIMEOUT 30 ENVIRONMENT "LIBGL_ALWAYS_SOFTWARE=1;NO_AT_BRIDGE=1")

            add_executable(nativekit_scene_render_ao_tests tests/ambient_occlusion.cpp)
            target_compile_features(nativekit_scene_render_ao_tests PRIVATE cxx_std_20)
            target_include_directories(nativekit_scene_render_ao_tests PRIVATE src "${CMAKE_CURRENT_SOURCE_DIR}/../scene/src")
            target_link_libraries(nativekit_scene_render_ao_tests PRIVATE NativeKit::scene_render NativeKit::scene NativeKit::gpu NativeKit::nativekit)
            add_test(NAME scene_render_ambient_occlusion COMMAND ${NKSRENDER_XVFB_RUN} -a $<TARGET_FILE:nativekit_scene_render_ao_tests>)
            set_tests_properties(scene_render_ambient_occlusion PROPERTIES LABELS "scene;render;graphics;gpu" TIMEOUT 30 ENVIRONMENT "LIBGL_ALWAYS_SOFTWARE=1;NO_AT_BRIDGE=1")

            add_executable(nativekit_scene_render_gpu_benchmark tests/gpu_benchmark.cpp)

            target_compile_features(nativekit_scene_render_gpu_benchmark PRIVATE cxx_std_20)
            target_include_directories(nativekit_scene_render_gpu_benchmark PRIVATE
                src "${CMAKE_CURRENT_SOURCE_DIR}/../scene/src")
            target_link_libraries(nativekit_scene_render_gpu_benchmark PRIVATE NativeKit::scene_render
                NativeKit::scene NativeKit::gpu NativeKit::nativekit)
            add_test(NAME scene_render_gpu_benchmark
                COMMAND ${NKSRENDER_XVFB_RUN} -a $<TARGET_FILE:nativekit_scene_render_gpu_benchmark>)
            set_tests_properties(scene_render_gpu_benchmark PROPERTIES
                LABELS "scene;render;graphics;gpu;benchmark"
                TIMEOUT 60
                ENVIRONMENT "LIBGL_ALWAYS_SOFTWARE=1;NO_AT_BRIDGE=1")

            add_executable(nativekit_scene_render_lighting_gallery tests/lighting_gallery.cpp)
            target_compile_features(nativekit_scene_render_lighting_gallery PRIVATE cxx_std_20)
            target_include_directories(nativekit_scene_render_lighting_gallery PRIVATE
                src "${CMAKE_CURRENT_SOURCE_DIR}/../scene/src")
            target_link_libraries(nativekit_scene_render_lighting_gallery PRIVATE
                NativeKit::scene_render NativeKit::scene NativeKit::gpu NativeKit::nativekit)
            add_test(NAME scene_render_lighting_regression
                COMMAND ${Python3_EXECUTABLE}
                    "${CMAKE_CURRENT_SOURCE_DIR}/tests/lighting_regression.py"
                    --gallery $<TARGET_FILE:nativekit_scene_render_lighting_gallery>
                    --xvfb ${NKSRENDER_XVFB_RUN}
                    --reference "${CMAKE_CURRENT_SOURCE_DIR}/tests/lighting_reference.json")
            set_tests_properties(scene_render_lighting_regression PROPERTIES
                LABELS "scene;render;graphics;lighting" TIMEOUT 120
                ENVIRONMENT "NO_AT_BRIDGE=1")
        endif()
    endif()
endif()

install(TARGETS nativekit_scene_render EXPORT NativeKitTargets
    RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR}
    LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}
    ARCHIVE DESTINATION ${CMAKE_INSTALL_LIBDIR})
install(DIRECTORY include/ DESTINATION ${CMAKE_INSTALL_INCLUDEDIR})
