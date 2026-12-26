#include <functional>
#include "nativekit.h"
#include "nativekit_scene_render.hpp"
#include "nativekit_window.h"
#include "render_thread.h"

#include "scene_internal.hpp"
#include "buffer_pages.hpp"
#include "display_detail.hpp"
#include "merged_draws.hpp"
#include "stroke_occlusion.hpp"
#include "surface_lod.hpp"

#include <algorithm>
#include <array>
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstring>
#include <cstdlib>
#include <deque>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <memory>
#include <thread>
#include <vector>

namespace {

using nkscene::ChangeSet;
using nkscene::Scene;
using nkscene::Transaction;

bool wait_for_surface(nk_surface surface) {
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
    while (std::chrono::steady_clock::now() < deadline) {
        nk_event event{};
        event.struct_size = sizeof(event);
        if (nk_poll_event(&event) != NK_OK)
            return false;
        const bool ready = event.kind == NK_EVENT_SURFACE_READY && event.source == surface;
        nk_event_release(&event);
        if (ready)
            return true;
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    return false;
}

void surface_lod_regression(nkgpu_renderer renderer, bool cad) {
    constexpr unsigned settling_images = nkscene::render_internal::surface_lod_settle_frames;
    constexpr unsigned changing_images = settling_images * 2;
    const auto path = std::filesystem::temp_directory_path() /
        ("scene-lod-" + std::to_string(std::chrono::steady_clock::now().time_since_epoch().count()) + ".jsonl");
    const auto *previous = std::getenv("NK_SCENE_GPU_TIMINGS");
    const std::string saved = previous ? previous : "";
    const auto *previous_interval = std::getenv("NK_SCENE_GPU_TIMING_INTERVAL");
    const std::string saved_interval = previous_interval ? previous_interval : "";
    setenv("NK_SCENE_GPU_TIMINGS", path.c_str(), 1);
    setenv("NK_SCENE_GPU_TIMING_INTERVAL", "1", 1);
    auto scene = std::make_shared<Scene>();
    const auto geometry = scene->reserve_geometry_id();
    auto &mesh = scene->geometry_store().create(geometry);
    auto &payload = mesh.edit_payload();
    mesh.bounds = {{-0.8f,-0.8f,0}, {0.8f,0.8f,0}, true};
    const unsigned side = cad ? 20 : 96;
    for (unsigned y=0; y<=side; ++y) for (unsigned x=0; x<=side; ++x)
        payload.vertices.push_back({{{float(x)/side*1.6f-0.8f, float(y)/side*1.6f-0.8f, 0}}});
    for (unsigned y=0; y<side; ++y) for (unsigned x=0; x<side; ++x) {
        const auto a=y*(side+1)+x, b=a+1, c=a+side+1, d=c+1;
        payload.indices.insert(payload.indices.end(), {a,b,d,a,d,c});
    }
    if (cad)
        payload.stroke_segments.push_back({payload.vertices.front().position, payload.vertices[side].position, 7});
    const auto original_indices = payload.indices;
    const auto original_vertices = payload.vertices;
    const unsigned face_size = cad ? 2 : 1;
    for (unsigned i = 0; i < original_indices.size()/3; i+=face_size)
        mesh.edit_subelements().ranges.push_back({i,face_size,i+1});
    const auto material = scene->reserve_material_id();
    scene->material_store().create(material).edit_state().base_color = {0.3f,0.6f,0.2f,1};
    const auto node = scene->reserve_node_id();
    Transaction create(scene);
    create.add_create(node); create.add_geometry(node,geometry); create.add_material(node,material);
    ChangeSet changes;
    assert(scene->commit(create,changes) == NKS_OK); create.close();
    nkscene::SceneView view;
    auto plan = nkscene::compile(scene->snapshot(),view);
    nkgpu_renderer_stats lifetime_before{}; lifetime_before.struct_size=sizeof(lifetime_before);
    assert(nkgpu_renderer_get_stats(renderer,&lifetime_before) == NKGPU_OK);
    {
        nkscene::NativeKitGpuExecutor executor(renderer);
        const auto capture = [&]() {
            std::vector<std::uint8_t> pixels;
            assert(executor.capture_rgba8(plan,scene->snapshot(),64,64,{0,0,0,0},pixels) == NKGPU_OK);
            return pixels;
        };
        const auto automatic = capture();
        nkgpu_renderer_stats before{}, after{}; before.struct_size=sizeof(before); after.struct_size=sizeof(after);
        assert(nkgpu_renderer_get_stats(renderer,&before) == NKGPU_OK);
        assert(capture() == automatic);
        assert(nkgpu_renderer_get_stats(renderer,&after) == NKGPU_OK);
        assert(before.upload_bytes == after.upload_bytes && before.resource_creations == after.resource_creations);
        if (cad) {
            nk_graphics_image image{};
            const auto render = [&](unsigned width) {
                return executor.render_image(plan, scene->snapshot(), width, 64, {}, image);
            };
            assert(render(64) == NKGPU_OK && image.id);
            const auto original = image;
            assert(nk_graphics_image_retain(original) == NK_OK);
            assert(render(64) == NKGPU_OK && image.id == original.id);
            assert(render(32) == NKGPU_OK && image.id && image.id != original.id);
            assert(nk_graphics_image_release(original) == NK_OK);
            assert(render(0) == NKGPU_ERROR_INVALID_ARGUMENT && !image.id);
            std::vector<std::uint8_t> legacy{1};
            assert(executor.capture_rgba8(plan, scene->snapshot(), 64, 64, {}, legacy, {}, &image) == NKGPU_OK);
            assert(legacy.empty() && image.id);
            assert(capture() == automatic);

            // Each pair shares two corners in the face-based visibility pass.
            // Picking must still return both triangle IDs. Splitting all faces
            // disables sharing, and then restoring them must rebuild it.
            std::vector<std::uint32_t> ids, triangles;
            std::vector<float> depths;
            const auto read = [&] {
                assert(executor.capture_pick_ids(plan,scene->snapshot(),64,64,ids,&triangles) == NKGPU_OK);
                assert(executor.capture_depth(plan,scene->snapshot(),64,64,depths) == NKGPU_OK);
            };
            read();
            const auto expected_ids = ids, expected_triangles = triangles;
            const auto expected_depths = depths;
            for (unsigned i=1; i<=original_indices.size()/3; ++i)
                assert(std::find(triangles.begin(),triangles.end(),i) != triangles.end());
            for (unsigned size : {1u,2u}) {
                auto &ranges = mesh.edit_subelements().ranges;
                ranges.clear();
                for (unsigned i=0; i<original_indices.size()/3; i+=size)
                    ranges.push_back({i,size,i+1});
                scene->publish();
                nkscene::refresh(plan,scene->snapshot(),view);
                assert(capture() == automatic);
                read();
                assert(ids == expected_ids && triangles == expected_triangles && depths == expected_depths);
            }
        }
        view.full_detail = true;
        nkscene::refresh(plan,scene->snapshot(),view);
        assert(plan.full_detail() && capture() == automatic);
        view.full_detail = false;
        view.set_selection_material_override(node,material);
        nkscene::refresh(plan,scene->snapshot(),view);
        assert(plan.full_detail() && capture() == automatic);
        nkscene::PickResult pick;
        assert(executor.pick_pixel(plan,scene->snapshot(),64,64,32,32,&pick) == NKGPU_OK);
        assert(pick.node == node);
        assert(scene->snapshot().find_geometry(geometry)->payload->indices == original_indices);
        view.clear_selection_material_overrides();
        view.set_hover_material_override(node,material);
        nkscene::refresh(plan,scene->snapshot(),view);
        assert(plan.full_detail() && capture() == automatic);
        view.clear_hover_material_overrides();
        // Expand into an unindexed soup. The GPU can compact the surface
        // while picking must still resolve the original triangle.
        auto &soup = mesh.edit_payload();
        soup.vertices.clear();
        for (auto index : original_indices) soup.vertices.push_back(original_vertices[index]);
        soup.indices.clear();
        scene->publish();
        nkscene::refresh(plan,scene->snapshot(),view);
        assert(capture() == automatic);
        nkscene::PickResult expanded;
        assert(executor.pick_pixel(plan,scene->snapshot(),64,64,32,32,&expanded) == NKGPU_OK);
        assert(expanded.node == node && pick.subelement.value != 0 &&
               expanded.subelement.value == pick.subelement.value);
        assert(scene->snapshot().find_geometry(geometry)->payload->indices.empty());
        // The exporter also supplies one explicit index per vertex. Use a
        // non-identity order to catch accidental use of the remap as indices.
        auto &explicit_soup = mesh.edit_payload();
        std::reverse(explicit_soup.vertices.begin(), explicit_soup.vertices.end());
        for (auto i = explicit_soup.vertices.size(); i > 0; --i)
            explicit_soup.indices.push_back(static_cast<unsigned>(i-1));
        scene->publish();
        nkscene::refresh(plan,scene->snapshot(),view);
        assert(capture() == automatic);
        assert(executor.pick_pixel(plan,scene->snapshot(),64,64,32,32,&expanded) == NKGPU_OK);
        assert(expanded.node == node && expanded.subelement.value == pick.subelement.value);
        auto &small = mesh.edit_payload();
        small.vertices = original_vertices;
        small.indices.assign(original_indices.begin(), original_indices.begin()+6);
        scene->publish();
        nkscene::refresh(plan,scene->snapshot(),view);
        assert(!plan.full_detail());
        assert(capture() != automatic); // Edited geometry must discard cached LODs.
        auto &curved = mesh.edit_payload();
        curved.indices = original_indices;
        for (auto &vertex : curved.vertices) {
            const auto x=vertex.position[0], y=vertex.position[1];
            vertex.position[2] = (cad ? 0.01f : 0.1f)*(x*x+y*y);
        }
        mesh.bounds.maximum[2] = 0.128f;
        scene->publish();
        nkscene::refresh(plan,scene->snapshot(),view);
        // Geometry that keeps changing is not simplified, and is once it has stayed as it is for a while. The small
        // curved surface permits LOD at this target size. The timings below record what each of these images drew.
        for (unsigned frame = 0; frame < changing_images; ++frame) {
            mesh.edit_payload().vertices.front().position[2] = 0.128f - 0.0001f * float(frame % 2);
            scene->publish();
            nkscene::refresh(plan,scene->snapshot(),view);
            capture();
        }
        for (unsigned frame = 0; frame < settling_images; ++frame) capture();
        view.camera.enabled = true;
        view.camera.view_projection[0] = view.camera.view_projection[5] = 1000000;
        nkscene::refresh(plan,scene->snapshot(),view);
        capture(); // Large projected errors must restore original triangles.
    }
    nkgpu_renderer_stats lifetime_after{}; lifetime_after.struct_size=sizeof(lifetime_after);
    assert(nkgpu_renderer_get_stats(renderer,&lifetime_after) == NKGPU_OK);
    assert(lifetime_before.buffers_live == lifetime_after.buffers_live);
    if (previous) setenv("NK_SCENE_GPU_TIMINGS",saved.c_str(),1); else unsetenv("NK_SCENE_GPU_TIMINGS");
    if (previous_interval) setenv("NK_SCENE_GPU_TIMING_INTERVAL",saved_interval.c_str(),1);
    else unsetenv("NK_SCENE_GPU_TIMING_INTERVAL");
    std::ifstream input(path);
    std::string line;
    unsigned lod=0, full=0, direct=0;
    std::vector<bool> selected_lod;
    while (std::getline(input,line)) {
        assert(line.find("\"readbackMilliseconds\":") != std::string::npos);
        if (line.find("\"graphicsImageId\":0,") != std::string::npos) {
            assert(line.find("\"readbackBytes\":16384,") != std::string::npos);
        } else {
            assert(line.find("\"graphicsImageId\":") != std::string::npos);
            assert(line.find("\"readbackBytes\":0,") != std::string::npos);
            ++direct;
        }
        lod += line.find("\"lodDrawCalls\":1") != std::string::npos;
        full += line.find("\"lodDrawCalls\":0") != std::string::npos;
        selected_lod.push_back(line.find("\"lodDrawCalls\":1") != std::string::npos);
    }
    assert(direct == (cad ? 4 : 0));
    assert(lod >= 2 && full >= 2);
    assert(selected_lod.size() >= 8 + changing_images + settling_images);
    assert(selected_lod[selected_lod.size()-2] && !selected_lod.back());
    const auto settling = selected_lod.end() - 1 - settling_images;
    assert(std::none_of(settling - changing_images, settling, [](bool lod) { return lod; }));
    std::filesystem::remove(path);
    std::filesystem::remove(path.string()+".inventory.tsv");
}

// Real pixel coverage: selection/hover must preserve custom alpha, then update in place.
void highlight_alpha_regression(nkgpu_renderer renderer) {
    auto scene = std::make_shared<Scene>();
    const auto geometry = scene->reserve_geometry_id();
    auto &mesh = scene->geometry_store().create(geometry);
    mesh.edit_payload().vertices = {
        {{{-0.8f, -0.8f, 0}}}, {{{0.8f, -0.8f, 0}}}, {{{0, 0.8f, 0}}}};
    const auto glass = scene->reserve_material_id();
    auto &surface = scene->material_store().create(glass);
    surface.edit_state().base_color = {0.3f, 0.4f, 0.5f, 0.8f};
    surface.edit_state().opacity = 0.3f;
    surface.edit_state().alpha_mode = nkscene::AlphaMode::Blend;
    surface.edit_state().flags = 0;
    const auto yellow = scene->reserve_material_id();
    scene->material_store().create(yellow).edit_state().base_color = {1, 1, 0, 1};
    const auto blue = scene->reserve_material_id();
    scene->material_store().create(blue).edit_state().base_color = {0, 0, 1, 1};
    const auto group = scene->reserve_node_id(), node = scene->reserve_node_id();
    Transaction create(scene);
    create.add_create(group); create.add_create(node);
    ChangeSet changes;
    assert(scene->commit(create, changes) == NKS_OK); create.close();
    Transaction configure(scene);
    configure.add_geometry(node, geometry); configure.add_material(node, glass);
    configure.add_parent(node, group);
    assert(scene->commit(configure, changes) == NKS_OK); configure.close();
    nkscene::SceneView view;
    auto plan = nkscene::compile(scene->snapshot(), view);
    nkscene::NativeKitGpuExecutor executor(renderer);
    auto pixel = [&]() {
        std::vector<std::uint8_t> pixels;
        assert(executor.capture_rgba8(plan, scene->snapshot(), 64, 64,
                   {0, 0, 0, 0}, pixels) == NKGPU_OK);
        const auto at = (32 * 64 + 32) * 4;
        return std::array<int, 4>{pixels[at], pixels[at+1], pixels[at+2], pixels[at+3]};
    };
    const auto normal = pixel();
    assert(std::abs(normal[3] - 61) <= 2); // 0.8 base alpha * 0.3 opacity
    view.set_diagnostic_material_override(group, blue);
    auto diagnostic_update = nkscene::refresh(plan, scene->snapshot(), view);
    assert(!diagnostic_update.plan_rebuilt && diagnostic_update.rebuilt_batches == 0);
    const auto diagnostic = pixel();
    assert(diagnostic[3] == normal[3] && diagnostic[2] > diagnostic[0]);
    view.set_selection_material_override(group, yellow);
    auto update = nkscene::refresh(plan, scene->snapshot(), view);
    assert(!update.plan_rebuilt && update.rebuilt_batches == 0);
    const auto selected = pixel();
    assert(selected[3] == normal[3] && selected != normal);
    assert(selected[0] > selected[2]);
    view.set_hover_material_override(node, blue);
    nkscene::refresh(plan, scene->snapshot(), view);
    const auto hovered = pixel();
    assert(hovered[3] == normal[3] && hovered[2] > hovered[0]);
    surface.edit_state().opacity = 0.6f;
    scene->publish();
    nkscene::refresh(plan, scene->snapshot(), view);
    const auto edited = pixel();
    assert(std::abs(edited[3] - 122) <= 2);
    view.clear_hover_material_overrides(); view.clear_selection_material_overrides();
    nkscene::refresh(plan, scene->snapshot(), view);
    const auto fallback = pixel();
    assert(fallback[3] == edited[3] && fallback[2] > fallback[0]);
    view.clear_diagnostic_material_overrides();
    nkscene::refresh(plan, scene->snapshot(), view);
    const auto cleared = pixel();
    assert(cleared[3] == edited[3] && cleared != edited);
    // Fully invisible and alpha-masked surfaces remain invisible when highlighted.
    view.set_diagnostic_material_override(group, yellow);
    surface.edit_state().opacity = 0;
    scene->publish(); nkscene::refresh(plan, scene->snapshot(), view);
    assert(pixel()[3] == 0);
    surface.edit_state().opacity = 1;
    surface.edit_state().base_color[3] = 0.1f;
    surface.edit_state().alpha_mode = nkscene::AlphaMode::Mask;
    scene->publish(); nkscene::refresh(plan, scene->snapshot(), view);
    assert(pixel()[3] == 0);
    // Texture alpha remains in the shader's alpha equation and mask discard.
    const auto image = scene->reserve_image_id();
    auto &image_data = scene->image_store().create(image);
    image_data.width = 1; image_data.height = 1;
    image_data.format = nkscene::ImageFormat::RGBA8;
    image_data.data = {std::byte{255}, std::byte{255}, std::byte{255}, std::byte{64}};
    const auto texture = scene->reserve_texture_id();
    scene->texture_store().create(texture).image = image;
    surface.edit_state().base_color[3] = 1;
    surface.edit_state().base_color_texture = texture;
    scene->publish(); nkscene::refresh(plan, scene->snapshot(), view);
    assert(pixel()[3] == 0); // texture alpha is below the mask cutoff
    surface.edit_state().alpha_mode = nkscene::AlphaMode::Blend;
    scene->publish(); nkscene::refresh(plan, scene->snapshot(), view);
    assert(std::abs(pixel()[3] - 64) <= 2);
}

// Touching opposite faces must resolve by sidedness, not submission order or depth bias.
// Mirrored transforms and explicit two-sided sheets use the same rules for color and picking.
void mixed_surface_pass_regression(nkgpu_renderer renderer) {
    auto scene = std::make_shared<Scene>();
    std::array<nkscene::NodeId,4> nodes;
    Transaction create(scene);
    for (unsigned i = 0; i < nodes.size(); ++i) {
        const auto geometry = scene->reserve_geometry_id();
        auto &mesh = scene->geometry_store().create(geometry);
        mesh.edit_payload().vertices = {{{{-0.14f,-0.4f,0}}}, {{{0.14f,-0.4f,0}}}, {{{0,0.4f,0}}}};
        if (i % 2 == 0) mesh.edit_payload().indices = {0,1,2};
        const auto material = scene->reserve_material_id();
        auto &surface = scene->material_store().create(material).edit_state();
        surface.base_color = {0.15f + i*0.2f, 0.6f, 0.3f, 1};
        if (i == 3) { surface.alpha_mode = nkscene::AlphaMode::Blend; surface.opacity = 0.55f; }
        nodes[i] = scene->reserve_node_id();
        create.add_create(nodes[i]); create.add_geometry(nodes[i], geometry); create.add_material(nodes[i], material);
        nkscene::LocalTransform transform; transform.matrix[12] = -0.6f + i*0.4f;
        create.add_transform(nodes[i], transform);
    }
    ChangeSet changes;
    assert(scene->commit(create, changes) == NKS_OK); create.close();
    nkscene::NativeKitGpuExecutor executor(renderer);
    constexpr unsigned side = 96;
    for (const auto samples : {1u,4u}) for (const float shift : {0.0f,0.1f}) for (bool clip : {false,true}) {
        nkscene::SceneView view;
        view.camera.enabled = true; view.camera.view_projection[12] = shift;
        if (clip) view.clip_planes.push_back({{{0,1,0}},0,true});
        executor.set_sample_count(samples);
        const auto capture = [&]() {
            auto plan = nkscene::compile(scene->snapshot(), view);
            std::vector<std::uint8_t> image;
            assert(executor.capture_rgba8(plan, scene->snapshot(), side, side, {0,0,0,0}, image) == NKGPU_OK);
            return image;
        };
        const auto together = capture();
        std::vector<unsigned> reference(together.size(),0);
        // The nonoverlapping triangles rendered one at a time are independent
        // of the indexed/nonindexed/opaque/blended pipeline order in one pass.
        for (const auto selected : nodes) {
            for (const auto node : nodes) view.set_visibility_override(node, node == selected);
            const auto alone = capture();
            for (std::size_t i = 0; i < alone.size(); ++i) reference[i] += alone[i];
        }
        for (std::size_t i = 0; i < together.size(); ++i)
            assert(reference[i] == together[i]);
    }
}

void round_stroke_caps_regression(nkgpu_renderer renderer) {
    auto scene = std::make_shared<Scene>();
    const auto geometry = scene->reserve_geometry_id();
    auto &mesh = scene->geometry_store().create(geometry);
    const auto material = scene->reserve_material_id();
    scene->material_store().create(material);
    const auto node = scene->reserve_node_id();
    Transaction create(scene);
    create.add_create(node); create.add_geometry(node, geometry); create.add_material(node, material);
    ChangeSet changes;
    assert(scene->commit(create, changes) == NKS_OK); create.close();
    nkscene::SceneView view;
    view.studio_lighting.edges_on_light = view.studio_lighting.edges_on_dark = {0,0,0};
    nkscene::NativeKitGpuExecutor executor(renderer);
    // On narrow targets a 2x2 visibility footprint can extend past both
    // borders. Background must still show the stroke with or without face IDs.
    for (unsigned width : {1u, 2u, 3u}) {
        std::vector<std::uint8_t> reference;
        for (bool faces : {false, true}) {
            auto &segments = mesh.edit_payload().stroke_segments;
            segments = {{{0, -0.8f, 0}, {0, 0.8f, 0}, 1}};
            if (faces) segments.front().faces = {1, 2};
            scene->publish();
            auto plan = nkscene::compile(scene->snapshot(), view);
            std::vector<std::uint8_t> pixels;
            assert(executor.capture_rgba8(plan, scene->snapshot(), width, 16, {}, pixels) == NKGPU_OK);
            assert(std::any_of(pixels.begin(), pixels.end(), [](auto value) { return value != 0; }));
            if (faces) assert(pixels == reference);
            else reference = pixels;
        }
    }
    constexpr int side = 96;
    for (const auto samples : {1u, 4u}) {
        executor.set_sample_count(samples);
        for (const float length : {0.04f, 0.8f}) for (int angle = 0; angle < 24; ++angle) {
            const float radians = angle * 3.14159265359f / 12;
            const std::array<float,3> a{-std::cos(radians)*length/2 + 0.003f,
                                       -std::sin(radians)*length/2 + 0.007f, -0.2f};
            const std::array<float,3> b{std::cos(radians)*length/2 + 0.003f,
                                       std::sin(radians)*length/2 + 0.007f, 0.2f};
            const auto capture = [&](bool reverse) {
                mesh.edit_payload().stroke_segments = {{reverse ? b : a, reverse ? a : b, 1}};
                scene->publish();
                auto plan = nkscene::compile(scene->snapshot(), view);
                std::vector<std::uint8_t> image;
                assert(executor.capture_rgba8(plan, scene->snapshot(), side, side, {0,0,0,0}, image) == NKGPU_OK);
                return image;
            };
            const auto forward = capture(false), reverse = capture(true);
            for (std::size_t i = 0; i < forward.size(); ++i)
                assert(std::abs(int(forward[i])-int(reverse[i])) <= 2);
            // Readback y may be flipped by the backend. Test both reflected
            // screen directions; a cap must contribute beyond each endpoint.
            bool endpoints_visible = false;
            for (int y_sign : {-1, 1}) {
                bool both = true;
                for (int end : {0, 1}) {
                    const auto &p = end ? b : a;
                    const float px = (p[0]+1)*side/2, py = (y_sign*p[1]+1)*side/2;
                    const float dx = std::cos(radians)*(end ? 1 : -1);
                    const float dy = y_sign*std::sin(radians)*(end ? 1 : -1);
                    unsigned cap_alpha = 0;
                    for (int y = int(py)-3; y <= int(py)+3; ++y)
                        for (int x = int(px)-3; x <= int(px)+3; ++x)
                            if (x >= 0 && y >= 0 && x < side && y < side &&
                                (x+0.5f-px)*dx+(y+0.5f-py)*dy > 0.0f)
                                cap_alpha += forward[(y*side+x)*4+3];
                    both = both && cap_alpha > 0;
                }
                endpoints_visible = endpoints_visible || both;
            }
            assert(endpoints_visible);
        }
    }
}

void equivalent_material_batch_regression(nkgpu_renderer renderer) {
    auto scene = std::make_shared<Scene>();
    const auto geometry = scene->reserve_geometry_id();
    auto &mesh = scene->geometry_store().create(geometry);
    mesh.edit_payload().vertices = {{{{-0.3f, -0.3f, 0}}}, {{{0.3f, -0.3f, 0}}}, {{{0, 0.3f, 0}}}};
    const auto first_material = scene->reserve_material_id();
    auto &a = scene->material_store().create(first_material);
    a.edit_state().base_color = {0.2f, 0.6f, 0.3f, 1};
    const auto second_material = scene->reserve_material_id();
    auto &b = scene->material_store().create(second_material);
    b.edit_state() = *a.state;
    const auto first = scene->reserve_node_id(), second = scene->reserve_node_id();
    Transaction create(scene);
    for (const auto node : {first, second}) {
        create.add_create(node); create.add_geometry(node, geometry);
        create.add_material(node, first_material);
        nkscene::LocalTransform transform;
        transform.matrix[12] = node == first ? -0.5f : 0.5f;
        create.add_transform(node, transform);
    }
    ChangeSet changes;
    assert(scene->commit(create, changes) == NKS_OK); create.close();
    nkscene::SceneView view;
    auto plan = nkscene::compile(scene->snapshot(), view);
    nkscene::NativeKitGpuExecutor executor(renderer);
    const auto pixels = [&]() {
        std::vector<std::uint8_t> image;
        assert(executor.capture_rgba8(plan, scene->snapshot(), 64, 64, {0,0,0,0}, image) == NKGPU_OK);
        return image;
    };
    const auto shared_pixels = pixels();
    Transaction separate(scene); separate.add_material(second, second_material);
    assert(scene->commit(separate, changes) == NKS_OK); separate.close();
    nkscene::update(plan, scene->snapshot(), changes, view);
    assert(plan.items()[plan.item_index(second)].material == second_material);
    assert(executor.execute(plan, scene->snapshot()).draw_calls == 1);
    assert(pixels() == shared_pixels);
    // Material-only edits also work without refreshing the caller's retained plan.
    const auto verify_draws = [&](std::size_t draws) {
        scene->publish();
        const auto stats = executor.execute(plan, scene->snapshot());
        assert(stats.result == NKGPU_OK && stats.draw_calls == draws);
    };
    b.edit_state().roughness = 0.2f; verify_draws(2);
    b.edit_state().roughness = 1.0f; verify_draws(1);
    assert(pixels() == shared_pixels);
    b.edit_state().opacity = 0.5f; verify_draws(2);
    b.edit_state().opacity = 1.0f; verify_draws(1);
    b.edit_state().normal_texture = {991}; verify_draws(2);
    b.edit_state().normal_texture = {}; verify_draws(1);
    b.edit_state().sampler = {992}; verify_draws(2);
    b.edit_state().sampler = {}; verify_draws(1);
    b.edit_state().flags |= static_cast<std::uint32_t>(nkscene::MaterialFlags::DoubleSided);
    verify_draws(2);
    b.edit_state().flags &= ~static_cast<std::uint32_t>(nkscene::MaterialFlags::DoubleSided);
    verify_draws(1);
    b.edit_state().base_color = {0.8f, 0.1f, 0.3f, 1}; verify_draws(2);
    const auto edited_pixels = pixels();
    assert(edited_pixels != shared_pixels);
    for (std::size_t y = 0; y < 64; ++y) for (std::size_t x = 0; x < 32; ++x)
        for (std::size_t channel = 0; channel < 4; ++channel)
            assert(edited_pixels[(y*64+x)*4+channel] == shared_pixels[(y*64+x)*4+channel]);
    b.edit_state().base_color = a.state->base_color; verify_draws(1);
    nkscene::PickResult pick;
    assert(executor.pick_pixel(plan, scene->snapshot(), 64, 64, 48, 32, &pick) == NKGPU_OK);
    assert(pick.node == second);
}

void sidedness_regression(nkgpu_renderer renderer) {
    auto scene = std::make_shared<Scene>();
    const auto geometry = scene->reserve_geometry_id();
    auto &mesh = scene->geometry_store().create(geometry);
    mesh.edit_payload().vertices = {
        {{{-0.8f, -0.8f, 0}}}, {{{0.8f, -0.8f, 0}}}, {{{0, 0.8f, 0}}}};
    mesh.bounds.valid = true;
    mesh.bounds.minimum = {-0.8f,-0.8f,0}; mesh.bounds.maximum = {0.8f,0.8f,0};
    mesh.edit_payload().indices = {0, 1, 2};
    const auto material = scene->reserve_material_id();
    auto &surface = scene->material_store().create(material);
    surface.edit_state().base_color = {0.2f, 0.7f, 0.3f, 1};
    const auto node = scene->reserve_node_id();
    Transaction create(scene); create.add_create(node); ChangeSet changes;
    assert(scene->commit(create, changes) == NKS_OK); create.close();
    Transaction configure(scene); configure.add_geometry(node, geometry); configure.add_material(node, material);
    assert(scene->commit(configure, changes) == NKS_OK); configure.close();
    nkscene::SceneView view;
    auto plan = nkscene::compile(scene->snapshot(), view);
    nkscene::NativeKitGpuExecutor executor(renderer);
    auto verify = [&](bool visible, int alpha) {
        scene->publish(); nkscene::refresh(plan, scene->snapshot(), view);
        for (auto samples : {1u, 4u}) {
            executor.set_sample_count(samples);
            std::vector<std::uint8_t> pixels;
            assert(executor.capture_rgba8(plan, scene->snapshot(), 64, 64, {0,0,0,0}, pixels) == NKGPU_OK);
            assert(std::abs(int(pixels[(32*64+32)*4+3]) - alpha) <= 2);
        }
        nkscene::PickResult pick;
        assert(executor.pick_pixel(plan, scene->snapshot(), 64,64,32,32,&pick) == NKGPU_OK);
        assert((pick.node == node) == visible);
        nkscene::SceneSpatialIndex spatial(scene->snapshot(), &view);
        const auto cpu_pick=spatial.pick_ray({{0,0,1},{0,0,-1}});
        assert((cpu_pick.node == node) == visible);
    };
    verify(true,255);
    mesh.edit_payload().indices = {0,2,1}; verify(false,0);
    surface.edit_state().flags |= static_cast<std::uint32_t>(nkscene::MaterialFlags::DoubleSided);
    verify(true,255);
    surface.edit_state().flags = 0;
    surface.edit_state().alpha_mode = nkscene::AlphaMode::Blend;
    surface.edit_state().base_color[3] = 0.4f;
    verify(false,0);
    surface.edit_state().flags = static_cast<std::uint32_t>(nkscene::MaterialFlags::DoubleSided);
    verify(true,102);
    surface.edit_state().flags = 0;
    mesh.edit_payload().indices = {0,1,2};
    nkscene::LocalTransform mirrored; mirrored.matrix[0] = -1;
    Transaction mirror(scene); mirror.add_transform(node,mirrored);
    assert(scene->commit(mirror,changes)==NKS_OK); mirror.close();
    verify(true,102);
    mesh.edit_payload().indices = {0,2,1}; verify(false,0);
    // An exact shared contact plane: only the front face contributes.
    const auto front = scene->reserve_geometry_id();
    auto &front_mesh = scene->geometry_store().create(front);
    front_mesh.edit_payload().vertices = mesh.edit_payload().vertices;
    front_mesh.edit_payload().indices = {0,1,2};
    front_mesh.bounds = mesh.bounds;
    const auto front_node = scene->reserve_node_id();
    Transaction contact(scene);contact.add_create(front_node);contact.add_geometry(front_node,front);
    contact.add_material(front_node,material);assert(scene->commit(contact,changes)==NKS_OK);contact.close();
    // Restore the rear instance to identity, with its opposite winding.
    Transaction identity(scene); identity.add_transform(node, nkscene::LocalTransform{});
    assert(scene->commit(identity,changes)==NKS_OK);identity.close();
    scene->publish();nkscene::refresh(plan,scene->snapshot(),view);
    std::vector<std::uint8_t> pixels;
    assert(executor.capture_rgba8(plan,scene->snapshot(),64,64,{0,0,0,0},pixels)==NKGPU_OK);
    assert(std::abs(int(pixels[(32*64+32)*4+3])-102)<=2);
    nkscene::PickResult pick;
    assert(executor.pick_pixel(plan,scene->snapshot(),64,64,32,32,&pick)==NKGPU_OK);
    assert(pick.node==front_node);
    // Compare every pixel against the front face alone, including shared-plane edges.
    view.set_visibility_override(node,false);
    nkscene::refresh(plan,scene->snapshot(),view);
    std::vector<std::uint8_t> front_only;
    assert(executor.capture_rgba8(plan,scene->snapshot(),64,64,{0,0,0,0},front_only)==NKGPU_OK);
    assert(pixels==front_only);
    // A section plane clips both rendering and the two picking paths.
    view.clip_planes.push_back({{{1,0,0}},-0.1f,true});
    nkscene::refresh(plan,scene->snapshot(),view);
    assert(executor.capture_rgba8(plan,scene->snapshot(),64,64,{0,0,0,0},pixels)==NKGPU_OK);
    assert(pixels[(32*64+32)*4+3]==0);
    assert(executor.pick_pixel(plan,scene->snapshot(),64,64,32,32,&pick)==NKGPU_OK);
    assert(!pick.node.valid());
    nkscene::SceneSpatialIndex spatial(scene->snapshot(),&view);
    assert(!spatial.pick_ray({{0,0,1},{0,0,-1}}).node.valid());
}

} // namespace

// A step edge draws in proportion to its height over one pixel (app/plans/EDGE_SIGNIFICANCE.md):
// a corner (step 0) and a step of several pixels draw fully, a step of 1/100 px all but vanishes.
void step_edge_coverage_regression(nkgpu_renderer renderer) {
    auto scene = std::make_shared<Scene>();
    const auto plane = scene->reserve_geometry_id();
    auto &mesh = scene->geometry_store().create(plane);
    const std::array<float,3> a{-0.8f,0,0}, b{0.8f,0,0};
    mesh.edit_payload().vertices = {{{-0.9f,-0.9f,0}},{{0.9f,-0.9f,0}},{{0.9f,0.9f,0}},{{-0.9f,0.9f,0}}};
    mesh.edit_payload().indices = {0,1,2,0,2,3};
    const auto material = scene->reserve_material_id();
    auto &state = scene->material_store().create(material).edit_state();
    state.base_color = {1,1,1,1}; state.emissive = {1,1,1};
    state.flags = static_cast<unsigned>(nkscene::MaterialFlags::Opaque);
    const auto node = scene->reserve_node_id();
    Transaction create(scene);create.add_create(node);create.add_geometry(node,plane);create.add_material(node,material);
    ChangeSet changes;assert(scene->commit(create,changes)==NKS_OK);create.close();
    nkscene::NativeKitGpuExecutor executor(renderer);
    nkscene::SceneView view;
    // Darkness the stroke adds along its centre row: the identity projection makes a pixel 2/64 units.
    auto darkness = [&](float step) {
        mesh.edit_payload().stroke_segments.clear();
        scene->publish();auto plan = nkscene::compile(scene->snapshot(),view);
        std::vector<std::uint8_t> plain, edged;
        assert(executor.capture_rgba8(plan,scene->snapshot(),64,64,{1,1,1,1},plain)==NKGPU_OK);
        nkscene::GeometryPayload::StrokeSegment segment{a,b,1};segment.step=step;
        mesh.edit_payload().stroke_segments = {segment};
        scene->publish();plan = nkscene::compile(scene->snapshot(),view);
        assert(executor.capture_rgba8(plan,scene->snapshot(),64,64,{1,1,1,1},edged)==NKGPU_OK);
        int total = 0;
        for (int y=30;y<34;++y)for(int x=16;x<48;++x)total += plain[(y*64+x)*4]-edged[(y*64+x)*4];
        return total;
    };
    const auto corner = darkness(0.0f), wide = darkness(0.2f), tiny = darkness(0.0003f);
    assert(corner > 0 && "a corner stroke draws");
    assert(wide == corner && "a step of several pixels draws fully");
    assert(tiny * 20 < corner && "a 1/100 px step all but vanishes");
    std::puts("step edge coverage passed");
}

// A wall meets a bed along a slanted screen-space seam. Both surfaces
// approach the eye away from that seam, hiding a centerline-depth ribbon.
void contact_edge_regression(nkgpu_renderer renderer) {
    auto scene = std::make_shared<Scene>();
    const auto wall = scene->reserve_geometry_id(), bed = scene->reserve_geometry_id();
    auto &mesh = scene->geometry_store().create(wall);
    const std::array<float,3> a{-0.8f,-0.3f,0}, b{0.8f,0.3f,0};
    mesh.edit_payload().vertices = {{a},{b},{{0.8f,0.9f,-0.5f}},{{-0.8f,0.3f,-0.5f}}};
    mesh.edit_payload().indices = {0,1,2,0,2,3};
    auto &floor = scene->geometry_store().create(bed);
    floor.edit_payload().vertices = {{a},{{-0.8f,-0.9f,-0.25f}},{{0.8f,-0.3f,-0.25f}},{b}};
    floor.edit_payload().indices = {0,1,2,0,2,3};
    const auto material = scene->reserve_material_id();
    auto &state = scene->material_store().create(material).edit_state();
    state.base_color = {1,1,1,1}; state.emissive = {1,1,1};
    state.flags = static_cast<unsigned>(nkscene::MaterialFlags::Opaque);
    const auto wall_node = scene->reserve_node_id(), bed_node = scene->reserve_node_id();
    Transaction create(scene);create.add_create(wall_node);create.add_create(bed_node);
    create.add_geometry(wall_node,wall);create.add_geometry(bed_node,bed);
    create.add_material(wall_node,material);create.add_material(bed_node,material);
    ChangeSet changes;assert(scene->commit(create,changes)==NKS_OK);create.close();
    nkscene::NativeKitGpuExecutor executor(renderer);
    nkscene::SceneView view;
    auto capture = [&] {
        scene->publish();auto plan = nkscene::compile(scene->snapshot(),view);
        std::vector<std::uint8_t> pixels;
        assert(executor.capture_rgba8(plan,scene->snapshot(),256,192,{1,1,1,1},pixels)==NKGPU_OK);
        return pixels;
    };
    // A separate, closely spaced foreground sheet must hide the supported
    // stroke too. Extend it beyond the edge endpoints and across the seam.
    const auto blocker = scene->reserve_geometry_id();
    auto &foreground = scene->geometry_store().create(blocker);
    for (const auto xy : {std::array<float,2>{-1,-0.575f}, {1,0.175f}, {1,1.275f}, {-1,0.525f}})
        foreground.edit_payload().vertices.push_back({{xy[0],xy[1],-(xy[1]-xy[0]*0.375f)/1.2f-0.0001f}});
    foreground.edit_payload().indices = {0,1,2,0,2,3};
    const auto blocker_node = scene->reserve_node_id();
    Transaction block(scene);block.add_create(blocker_node);block.add_geometry(blocker_node,blocker);
    block.add_material(blocker_node,material);assert(scene->commit(block,changes)==NKS_OK);block.close();
    view.set_visibility_override(blocker_node,false);
    for (bool sequential : {false,true}) {
        if (sequential) {
            const auto original=mesh.edit_payload().vertices;
            mesh.edit_payload().vertices.clear();
            for(auto index : {0,1,2,0,2,3})mesh.edit_payload().vertices.push_back(original[index]);
            mesh.edit_payload().indices.clear();
        }
        for (bool reflected : {false,true}) {
            nkscene::LocalTransform transform;transform.matrix[0]=reflected?-1:1;
            transform.matrix[5]=0.8f; // nonuniform scaling preserves incidence
            Transaction move(scene);
            for(auto node : {wall_node,bed_node,blocker_node})move.add_transform(node,transform);
            assert(scene->commit(move,changes)==NKS_OK);move.close();
            for(bool perspective : {false,true}) {
                view.camera.enabled=true;view.camera.view_projection[11]=perspective?0.2f:0;
                for (unsigned samples : {1u,4u}) {
                    executor.set_sample_count(samples);
                    mesh.edit_payload().stroke_segments.clear();const auto plain = capture();
                    mesh.edit_payload().stroke_segments = {{a,b,1}};const auto edged = capture();
                    for (int x=40;x<216;++x) {
                        const float ndc_x=(x+0.5f)/128-1;
                        const int center=static_cast<int>((1-ndc_x*0.375f*0.8f*(reflected?-1:1))*96);
                        bool dark=false;
                        for(int y=center-2;y<=center+2;++y)
                            dark |= edged[(y*256+x)*4]+20 < plain[(y*256+x)*4];
                        assert(dark && "contact edge must have continuous coverage");
                    }
                    view.set_visibility_override(blocker_node,true);
                    mesh.edit_payload().stroke_segments.clear();const auto hidden_plain=capture();
                    mesh.edit_payload().stroke_segments={{a,b,1}};
                    const auto hidden_edged=capture();
                    // Ignore the old ribbon's round caps outside the wall/bed
                    // silhouettes: this thin sloping sheet does not cover those.
                    for(unsigned y=0;y<192;++y)for(unsigned x=40;x<216;++x)
                        for(unsigned channel=0;channel<4;++channel)
                            assert(hidden_edged[(y*256+x)*4+channel]==hidden_plain[(y*256+x)*4+channel]);
                    view.set_visibility_override(blocker_node,false);
                    view.clip_planes.assign(1, nkscene::ClipPlane{{1,0,0},0,true});
                    mesh.edit_payload().stroke_segments.clear();const auto cut_plain=capture();
                    mesh.edit_payload().stroke_segments={{a,b,1}};const auto cut_edged=capture();
                    for(unsigned y=0;y<192;++y)for(unsigned x=0;x<128;++x)
                        for(unsigned channel=0;channel<4;++channel)
                            assert(cut_edged[(y*256+x)*4+channel]==cut_plain[(y*256+x)*4+channel]);
                    view.clip_planes.clear();
                }
            }
        }
    }

}

// Whether the stroke-visibility regressions give their edges the faces they bound (visibility by face identity) or none
// (visibility by depth). Each regression runs under both.
static bool test_stroke_faces = false;

using FacesOf = std::function<std::array<std::int32_t, 2>(const nkscene::GeometryPayload::StrokeSegment &)>;

static std::vector<nkscene::GeometryPayload::StrokeSegment> with_test_faces(std::vector<nkscene::GeometryPayload::StrokeSegment> segments,
    const FacesOf &faces) {
    for (auto &segment : segments) segment.faces = test_stroke_faces ? faces(segment) : std::array<std::int32_t, 2>{-1, -1};
    return segments;
}

// A box made by these tests has its triangles in this order, two per side: -z, +z, -y, +y, -x, +x, one subelement each.
static void add_box_faces(nkscene::GeometryResource &resource) {
    for (std::uint32_t side = 0; side < 6; ++side) resource.edit_subelements().ranges.push_back({side * 2, 2, side});
}

// The two sides of a box (as add_box_faces numbers them) an edge of it lies on.
static FacesOf box_edge_faces(std::array<float, 3> lo, std::array<float, 3> hi) {
    return [lo, hi](const nkscene::GeometryPayload::StrokeSegment &segment) {
        std::array<std::int32_t, 2> faces{-1, -1};
        int found = 0;
        for (int axis : {2, 1, 0}) for (int high = 0; high < 2; ++high) {
            const float plane = high ? hi[axis] : lo[axis];
            if (found < 2 && std::abs(segment.start[axis] - plane) < 1e-6f && std::abs(segment.end[axis] - plane) < 1e-6f)
                faces[found++] = (2 - axis) * 2 + high;
        }
        return faces;
    };
}

// Stroke visibility from the visible-surface buffer (app/plans/STROKE_VISIBILITY.md) at the editor's projection
// (0.63 m, 50 degrees, about 1 mm per pixel). An edge 0.2 mm under another part's oblique wall stays hidden, which the
// depth test alone did not manage; a block's contact edges on a plate and its own outline stay drawn, and its own back
// edges stay hidden.
void stroke_visibility_regression(nkgpu_renderer renderer) {
    using Point = std::array<float,3>;
    const int width=1167, height=828;
    const float fov=50.0f*3.14159265f/180.0f, aspect=float(width)/height, n=0.0017f, f=2.18f;
    const Point eye{0.25f,0.30f,0.50f};
    auto normalize=[](Point v){float l=std::sqrt(v[0]*v[0]+v[1]*v[1]+v[2]*v[2]);return Point{v[0]/l,v[1]/l,v[2]/l};};
    auto cross=[](Point x,Point y){return Point{x[1]*y[2]-x[2]*y[1],x[2]*y[0]-x[0]*y[2],x[0]*y[1]-x[1]*y[0]};};
    auto dot=[](Point x,Point y){return x[0]*y[0]+x[1]*y[1]+x[2]*y[2];};
    const auto forward=normalize({-eye[0],-eye[1],-eye[2]}), side=normalize(cross(forward,{0,1,0})), up=cross(side,forward);
    const std::array<float,16> view_matrix{side[0],up[0],-forward[0],0, side[1],up[1],-forward[1],0,
        side[2],up[2],-forward[2],0, -dot(side,eye),-dot(up,eye),dot(forward,eye),1};
    const float t=1.0f/std::tan(fov/2);
    const std::array<float,16> projection{t/aspect,0,0,0, 0,t,0,0, 0,0,(f+n)/(n-f),-1, 0,0,2*f*n/(n-f),0};
    nkscene::SceneView view;view.camera.enabled=true;
    for(int c=0;c<4;++c)for(int r=0;r<4;++r){float v=0;for(int k=0;k<4;++k)v+=projection[k*4+r]*view_matrix[c*4+k];view.camera.view_projection[c*4+r]=v;}
    view.studio_lighting.enabled=true;
    view.studio_lighting.edges_on_light=view.studio_lighting.edges_on_dark={0,0,0};
    const std::array<float,4> with_prepass{0.005f,0.05f,0.0f,0.0f};
    const auto &vp=view.camera.view_projection;
    auto pixel=[&](Point p){
        float clip[4];
        for(int r=0;r<4;++r)clip[r]=vp[r]*p[0]+vp[4+r]*p[1]+vp[8+r]*p[2]+vp[12+r];
        return std::array<int,2>{int((clip[0]/clip[3]+1)*0.5f*width),int((1-clip[1]/clip[3])*0.5f*height)};
    };
    auto material_in=[](const std::shared_ptr<Scene> &scene){
        const auto material=scene->reserve_material_id();
        auto &state=scene->material_store().create(material).edit_state();
        state.base_color={1,1,1,1};state.emissive={0.6f,0.6f,0.6f};
        state.flags=static_cast<unsigned>(nkscene::MaterialFlags::Opaque);
        return material;
    };
    auto add_box=[](const std::shared_ptr<Scene> &scene,auto material,Point lo,Point hi){
        const auto id=scene->reserve_geometry_id();
        auto &payload=scene->geometry_store().create(id).edit_payload();
        for(int i=0;i<8;++i)payload.vertices.push_back({{i&1?hi[0]:lo[0],i&2?hi[1]:lo[1],i&4?hi[2]:lo[2]}});
        payload.indices={0,2,1, 1,2,3, 4,5,6, 5,7,6, 0,1,4, 1,5,4, 2,6,3, 3,6,7, 0,4,2, 2,4,6, 1,3,5, 3,7,5};
        add_box_faces(*scene->geometry_store().find(id));
        const auto node=scene->reserve_node_id();
        Transaction create(scene);
        create.add_create(node);create.add_geometry(node,id);create.add_material(node,material);
        ChangeSet changes;assert(scene->commit(create,changes)==NKS_OK);create.close();
        return id;
    };
    unsigned samples=1;
    auto capture=[&](nkscene::NativeKitGpuExecutor &executor,const std::shared_ptr<Scene> &scene){
        executor.set_sample_count(samples);
        scene->publish();auto plan=nkscene::compile(scene->snapshot(),view);
        std::vector<std::uint8_t> pixels;
        assert(executor.capture_rgba8(plan,scene->snapshot(),width,height,{1,1,1,1},pixels)==NKGPU_OK);
        return pixels;
    };
    // How much the strokes darken the frame within `radius` pixels of p.
    auto darkening=[&](const std::vector<std::uint8_t> &edged,const std::vector<std::uint8_t> &plain,Point p,int radius){
        const auto c=pixel(p);int best=0;
        for(int y=c[1]-radius;y<=c[1]+radius;++y)for(int x=c[0]-radius;x<=c[0]+radius;++x){
            assert(x>=0&&y>=0&&x<width&&y<height);
            const auto i=std::size_t(y*width+x)*4;int d=0;
            for(int k=0;k<3;++k)d+=std::max(0,int(plain[i+k])-int(edged[i+k]));
            best=std::max(best,d);
        }
        return best;
    };
    for(unsigned count:{1u,4u}) {
        samples=count;
        {   // A collar's corner edge 0.2 mm under another part's oblique wall (the hobber's bellows skins).
            auto scene=std::make_shared<Scene>();const auto white=material_in(scene);const float wall=0.0002f;
            add_box(scene,white,{-0.05f,-0.05f,-wall},{0.05f,0.05f,0});
            const Point collar_lo{-0.04f,-0.05f,-wall-0.002f},collar_hi{0.04f,0.0f,-wall};
            const auto collar=add_box(scene,white,collar_lo,collar_hi);
            // edit_payload() marks the geometry changed; each edit goes through it.
            auto set_segments=[&](std::vector<nkscene::GeometryPayload::StrokeSegment> next){
                scene->geometry_store().find(collar)->edit_payload().stroke_segments=with_test_faces(std::move(next),box_edge_faces(collar_lo,collar_hi));};
            // With studio ambient occlusion and without: either way strokes are decided by the visible-surface
            // buffer (the depth test alone leaked 91 / 132 pixels here at 1x / 4x).
            for(const bool ambient_occlusion:{false,true}){
                view.studio_lighting.surface_detail=ambient_occlusion?with_prepass:std::array<float,4>{};
                nkscene::NativeKitGpuExecutor executor(renderer);
                set_segments({{{-0.04f,0,-wall},{0.04f,0,-wall},1}});
                const auto edged=capture(executor,scene);
                set_segments({});
                const auto plain=capture(executor,scene);
                // Pixels the hidden edge darkens anywhere in the frame.
                int leaked=0;
                for(std::size_t i=0;i<edged.size();i+=4){
                    leaked+=int(plain[i])-int(edged[i])>8;
                }
                assert(leaked==0&&"an edge under another part's thin wall stays hidden");
            }
        }
        {   // An edge far behind a cylinder whose silhouette lies off the view axis (the hobber's BiSS master half a metre
            // behind the work table). Away from the centre, a surface seen almost edge-on toward the centre faces the
            // camera while its depth along the view axis grows; a normal oriented by that depth flipped, and edges
            // behind passed as in front.
            auto scene=std::make_shared<Scene>();const auto white=material_in(scene);
            const auto grey=scene->reserve_material_id();
            {
                auto &state=scene->material_store().create(grey).edit_state();
                state.base_color={1,1,1,1};state.emissive={0.3f,0.3f,0.3f};
                state.flags=static_cast<unsigned>(nkscene::MaterialFlags::Opaque);
            }
            // A wide cylinder close by (radius 0.1 m, 0.3 m away) whose silhouette nearer the centre lies about 18 degrees
            // off the axis, so many pixels see it nearly edge-on.
            const float off=37.5f*3.14159265f/180.0f, edge_angle=18.0f*3.14159265f/180.0f;
            const Point toward=normalize({forward[0]*std::cos(off)+side[0]*std::sin(off),forward[1]*std::cos(off)+side[1]*std::sin(off),
                forward[2]*std::cos(off)+side[2]*std::sin(off)});
            const Point centre{eye[0]+0.3f*toward[0],eye[1]+0.3f*toward[1],eye[2]+0.3f*toward[2]};
            const float radius=0.1f;const int sides=192;
            const auto cylinder=scene->reserve_geometry_id();
            {
                auto &payload=scene->geometry_store().create(cylinder).edit_payload();
                for(int k=0;k<sides;++k){
                    const float a=2*3.14159265f*k/sides;
                    payload.vertices.push_back({{centre[0]+radius*std::cos(a),centre[1]-0.05f,centre[2]+radius*std::sin(a)}});
                    payload.vertices.push_back({{centre[0]+radius*std::cos(a),centre[1]+0.05f,centre[2]+radius*std::sin(a)}});
                }
                for(int k=0;k<sides;++k){
                    const std::uint32_t a=2*k,b=2*k+1,c=2*((k+1)%sides),d=2*((k+1)%sides)+1;
                    payload.indices.insert(payload.indices.end(),{a,b,c, c,b,d, a,c,b, c,d,b});
                }
                const auto node=scene->reserve_node_id();
                Transaction create(scene);
                create.add_create(node);create.add_geometry(node,cylinder);create.add_material(node,grey);
                ChangeSet changes;assert(scene->commit(create,changes)==NKS_OK);create.close();
            }
            const Point silhouette=normalize({forward[0]*std::cos(edge_angle)+side[0]*std::sin(edge_angle),
                forward[1]*std::cos(edge_angle)+side[1]*std::sin(edge_angle),forward[2]*std::cos(edge_angle)+side[2]*std::sin(edge_angle)});
            const Point behind{eye[0]+0.85f*silhouette[0],eye[1]+0.85f*silhouette[1],eye[2]+0.85f*silhouette[2]};
            // The far part: a panel square to the line of sight there, its edges drawn on it.
            const auto far=scene->reserve_geometry_id();
            {
                auto &payload=scene->geometry_store().create(far).edit_payload();
                for(const float u:{-0.3f,0.3f})for(const float v:{-0.3f,0.3f})
                    payload.vertices.push_back({{behind[0]+u*side[0]+v*up[0],behind[1]+u*side[1]+v*up[1],behind[2]+u*side[2]+v*up[2]}});
                payload.indices={0,1,2, 2,1,3, 0,2,1, 2,3,1};
                scene->geometry_store().find(far)->edit_subelements().ranges.push_back({0, 4, 0});
                const auto node=scene->reserve_node_id();
                Transaction create(scene);
                create.add_create(node);create.add_geometry(node,far);create.add_material(node,white);
                ChangeSet changes;assert(scene->commit(create,changes)==NKS_OK);create.close();
            }
            nkscene::NativeKitGpuExecutor executor(renderer);
            for(const bool ambient_occlusion:{false,true}){
                view.studio_lighting.surface_detail=ambient_occlusion?with_prepass:std::array<float,4>{};
                // The cylinder's pixels: those that change with its colour alone, two pixels in from its outline (a line may
                // run a pixel under an occluder's edge, and its ribbon reaches another pixel past the point it is decided at).
                const auto grey_frame=capture(executor,scene);
                scene->material_store().find(grey)->edit_state().emissive={0.9f,0.1f,0.1f};
                const auto red_frame=capture(executor,scene);
                scene->material_store().find(grey)->edit_state().emissive={0.3f,0.3f,0.3f};
                std::vector<bool> changed(std::size_t(width)*height),inside(std::size_t(width)*height);
                for(std::size_t i=0;i<changed.size();++i)changed[i]=std::abs(int(grey_frame[i*4])-int(red_frame[i*4]))>20;
                for(int y=2;y<height-2;++y)for(int x=2;x<width-2;++x){
                    const auto i=std::size_t(y*width+x);
                    bool all=true;
                    for(int dy=-2;dy<=2;++dy)for(int dx=-2;dx<=2;++dx)all=all&&changed[i+dy*width+dx];
                    inside[i]=all;
                }
                int leaked=0,crossed=0;
                for(int row=-25;row<=25;++row){
                    const float h=row*0.002f;
                    const Point a{behind[0]-0.15f*side[0]+h*up[0],behind[1]-0.15f*side[1]+h*up[1],behind[2]-0.15f*side[2]+h*up[2]};
                    const Point b{behind[0]+0.15f*side[0]+h*up[0],behind[1]+0.15f*side[1]+h*up[1],behind[2]+0.15f*side[2]+h*up[2]};
                    scene->geometry_store().find(far)->edit_payload().stroke_segments=with_test_faces({{a,b,1}},
                        [](const auto &){return std::array<std::int32_t,2>{0,-1};});
                    const auto edged=capture(executor,scene);
                    scene->geometry_store().find(far)->edit_payload().stroke_segments.clear();
                    const auto plain=capture(executor,scene);
                    for(std::size_t i=0;i<edged.size();i+=4)
                        if(int(plain[i])-int(edged[i])>8){if(inside[i/4])leaked++;else crossed++;}
                }
                assert(crossed>0&&"the far edge draws where nothing hides it");
                assert(leaked==0&&"an edge far behind a part stays hidden along an off-axis silhouette");
            }
        }
        {   // A block standing on a plate: its contact edges and outline stay drawn, its own back edge stays hidden.
            view.studio_lighting.surface_detail=with_prepass;
            auto scene=std::make_shared<Scene>();const auto white=material_in(scene);
            add_box(scene,white,{-0.05f,-0.05f,-0.01f},{0.05f,0.05f,0});
            const Point block_lo{-0.01f,-0.01f,0},block_hi{0.01f,0.01f,0.02f};
            const auto block=add_box(scene,white,block_lo,block_hi);
            auto set_segments=[&](std::vector<nkscene::GeometryPayload::StrokeSegment> next){
                scene->geometry_store().find(block)->edit_payload().stroke_segments=with_test_faces(std::move(next),box_edge_faces(block_lo,block_hi));};
            nkscene::NativeKitGpuExecutor executor(renderer);
            const std::vector<nkscene::GeometryPayload::StrokeSegment> edges{
                {{-0.01f,0.01f,0},{0.01f,0.01f,0},1},         // contact with the plate, facing the camera
                {{0.01f,-0.01f,0},{0.01f,0.01f,0},1},         // contact, the other visible side
                {{-0.01f,0.01f,0.02f},{0.01f,0.01f,0.02f},1}, // top edge
                {{-0.01f,-0.01f,0},{0.01f,-0.01f,0},1}};      // bottom back edge, behind the block itself
            set_segments(edges);
            const auto edged=capture(executor,scene);
            set_segments({});
            const auto plain=capture(executor,scene);
            assert(darkening(edged,plain,{0,0.01f,0},2)>100&&"a contact edge with another part stays drawn");
            assert(darkening(edged,plain,{0.01f,0,0},2)>100&&"the other contact edge stays drawn");
            assert(darkening(edged,plain,{0,0.01f,0.02f},2)>100&&"the block's own outline stays drawn");
            assert(darkening(edged,plain,{-0.002f,-0.01f,0},1)<30&&"the block's own back edge stays hidden");
        }
    }
    if(test_stroke_faces) {
        // An edge between two strips a seventh of a pixel wide, slightly tilted on screen (the layers of a wall seen from
        // above). Few pixel centres land on the strips, so asking one point at a time drew the edge as dots.
        const float tilt=0.3f;
        auto on_plate=[&](float u,float v){
            const float s=u*std::cos(tilt)-v*std::sin(tilt),t=u*std::sin(tilt)+v*std::cos(tilt);
            return Point{s*side[0]+t*up[0],s*side[1]+t*up[1],s*side[2]+t*up[2]};};
        const std::array<float,5> bounds{-0.05f,-0.0001f,0.0f,0.0001f,0.05f};
        for(unsigned count:{1u,4u}) {
            samples=count;
            auto scene=std::make_shared<Scene>();const auto white=material_in(scene);
            scene->material_store().find(white)->edit_state().flags|=static_cast<unsigned>(nkscene::MaterialFlags::DoubleSided);
            const auto id=scene->reserve_geometry_id();
            {   auto &payload=scene->geometry_store().create(id).edit_payload();
                for(const float v:bounds)for(const float u:{-0.05f,0.05f})payload.vertices.push_back({on_plate(u,v)});
                for(std::uint32_t k=0;k<4;++k)
                    payload.indices.insert(payload.indices.end(),{2*k,2*k+1,2*k+2, 2*k+2,2*k+1,2*k+3});
                for(std::uint32_t k=0;k<4;++k)
                    scene->geometry_store().find(id)->edit_subelements().ranges.push_back({k*2,2,k});
                const auto node=scene->reserve_node_id();
                Transaction create(scene);create.add_create(node);create.add_geometry(node,id);create.add_material(node,white);
                ChangeSet changes;assert(scene->commit(create,changes)==NKS_OK);create.close();
            }
            nkscene::NativeKitGpuExecutor executor(renderer);
            const Point low=on_plate(-0.03f,0),high=on_plate(0.03f,0);
            nkscene::GeometryPayload::StrokeSegment edge{low,high,1};edge.faces={1,2};
            scene->geometry_store().find(id)->edit_payload().stroke_segments={edge};
            const auto edged=capture(executor,scene);
            scene->geometry_store().find(id)->edit_payload().stroke_segments.clear();
            const auto plain=capture(executor,scene);
            const auto a=pixel(low),b=pixel(high);std::vector<int> columns;
            for(int x=a[0]+4;x<=b[0]-4;++x){
                const int cy=int(std::lround(a[1]+double(x-a[0])/double(b[0]-a[0])*(b[1]-a[1])));int column=0;
                for(int y=cy-3;y<=cy+3;++y){const auto i=std::size_t(y*width+x)*4;column+=std::max(0,int(plain[i])-int(edged[i]));}
                columns.push_back(column);
            }
            std::sort(columns.begin(),columns.end());
            const int median=columns[columns.size()/2];
            std::printf("stroke visibility: edge between hairline faces, %ux: darkening per column least %d, median %d, most %d\n",
                count,columns.front(),median,columns.back());
            std::fflush(stdout);
            assert(median>30&&"an edge between faces narrower than a pixel is drawn");
            assert(columns.front()*3>median&&columns.back()<median*2&&"and without the gaps that read as dots");
        }
    }
    if(test_stroke_faces) {
        // An edge half a pixel under another part's border, like the wall of a groove a panel sits in: only a sliver of the
        // edge's face shows beside the panel, and pixel centres land on it here and there. The edge drew as ticks along the
        // panel's border.
        // A parallel view, at the same scale, has no clip-space w to tell distances by.
        const auto perspective_view=view.camera.view_projection;
        for(const bool parallel:{false,true})for(const float tilt:{0.3f,1.3f}) {
            if(parallel) {
                const float half=std::sqrt(dot(eye,eye))*std::tan(fov/2);
                const std::array<float,16> box{1/(half*aspect),0,0,0, 0,1/half,0,0, 0,0,-2/(f-n),0, 0,0,-(f+n)/(f-n),1};
                for(int c=0;c<4;++c)for(int r=0;r<4;++r){float v=0;for(int k=0;k<4;++k)v+=box[k*4+r]*view_matrix[c*4+k];view.camera.view_projection[c*4+r]=v;}
            }
            auto at=[&](float u,float v,float nearer){
                const float s=u*std::cos(tilt)-v*std::sin(tilt),t=u*std::sin(tilt)+v*std::cos(tilt);
                return Point{s*side[0]+t*up[0]-nearer*forward[0],s*side[1]+t*up[1]-nearer*forward[1],
                    s*side[2]+t*up[2]-nearer*forward[2]};};
            for(unsigned count:{1u,4u}) {
                samples=count;
                auto scene=std::make_shared<Scene>();const auto white=material_in(scene);
                scene->material_store().find(white)->edit_state().flags|=static_cast<unsigned>(nkscene::MaterialFlags::DoubleSided);
                auto add_strips=[&](const std::vector<float> &bounds,float nearer){
                    const auto id=scene->reserve_geometry_id();
                    auto &payload=scene->geometry_store().create(id).edit_payload();
                    for(const float v:bounds)for(const float u:{-0.05f,0.05f})payload.vertices.push_back({at(u,v,nearer)});
                    for(std::uint32_t k=0;k+1<bounds.size();++k){
                        payload.indices.insert(payload.indices.end(),{2*k,2*k+1,2*k+2, 2*k+2,2*k+1,2*k+3});
                        scene->geometry_store().find(id)->edit_subelements().ranges.push_back({k*2,2,k});}
                    const auto node=scene->reserve_node_id();
                    Transaction create(scene);create.add_create(node);create.add_geometry(node,id);create.add_material(node,white);
                    ChangeSet changes;assert(scene->commit(create,changes)==NKS_OK);create.close();
                    return id;};
                const auto groove=add_strips({-0.05f,-0.0009f,0.0f,0.05f},0);
                add_strips({-0.0005f,0.05f},0.007f);
                nkscene::NativeKitGpuExecutor executor(renderer);
                nkscene::GeometryPayload::StrokeSegment edge{at(-0.03f,0,0),at(0.03f,0,0),1};edge.faces={1,2};
                scene->geometry_store().find(groove)->edit_payload().stroke_segments={edge};
                const auto edged=capture(executor,scene);
                scene->geometry_store().find(groove)->edit_payload().stroke_segments.clear();
                const auto plain=capture(executor,scene);
                int drawn=0;
                for(std::size_t i=0;i<plain.size();i+=4)drawn+=int(plain[i])-int(edged[i])>10;
                std::printf("stroke visibility: edge under another part's border, %s view, tilt %.1f, %ux: %d pixels drawn\n",
                    parallel?"parallel":"perspective",tilt,count,drawn);
                std::fflush(stdout);
                assert(drawn<=2&&"an edge under another part's border does not show as ticks along it");
            }
        }
        view.camera.view_projection=perspective_view;
        // The far edge of a wall's top seen almost level: the top is one pixel row deep, so its only neighbours lie along the
        // edge and say nothing of how fast it recedes. The edge drew as dashes over the floor behind it.
        // Then an edge behind a plate that fills the frame, half a pixel from the frame's border, which stays hidden.
        for(unsigned count:{1u,4u}) {
            samples=count;
            const float tilt=0.05f;
            auto at=[&](float u,float v,float nearer){
                const float s=u*std::cos(tilt)-v*std::sin(tilt),t=u*std::sin(tilt)+v*std::cos(tilt);
                return Point{s*side[0]+t*up[0]-nearer*forward[0],s*side[1]+t*up[1]-nearer*forward[1],
                    s*side[2]+t*up[2]-nearer*forward[2]};};
            auto scene=std::make_shared<Scene>();const auto white=material_in(scene);
            scene->material_store().find(white)->edit_state().flags|=static_cast<unsigned>(nkscene::MaterialFlags::DoubleSided);
            auto add_strips=[&](const std::vector<std::array<float,2>> &rows,float reach){
                const auto id=scene->reserve_geometry_id();
                auto &payload=scene->geometry_store().create(id).edit_payload();
                for(const auto &row:rows)for(const float u:{-reach,reach})payload.vertices.push_back({at(u,row[0],row[1])});
                for(std::uint32_t k=0;k+1<rows.size();++k){
                    payload.indices.insert(payload.indices.end(),{2*k,2*k+1,2*k+2, 2*k+2,2*k+1,2*k+3});
                    scene->geometry_store().find(id)->edit_subelements().ranges.push_back({k*2,2,k});}
                const auto node=scene->reserve_node_id();
                Transaction create(scene);create.add_create(node);create.add_geometry(node,id);create.add_material(node,white);
                ChangeSet changes;assert(scene->commit(create,changes)==NKS_OK);create.close();
                return id;};
            const auto wall=add_strips({{-0.05f,0.0f},{0.0f,0.0f},{0.001f,-0.002f}},0.05f);
            add_strips({{-0.6f,-0.1f},{0.6f,-0.1f}},0.6f);
            nkscene::NativeKitGpuExecutor executor(renderer);
            auto draw=[&](std::vector<nkscene::GeometryPayload::StrokeSegment> edges){
                scene->geometry_store().find(wall)->edit_payload().stroke_segments=std::move(edges);
                return capture(executor,scene);};
            const Point low=at(-0.04f,0.001f,-0.002f),high=at(0.04f,0.001f,-0.002f);
            nkscene::GeometryPayload::StrokeSegment edge{low,high,1};edge.faces={1,2};
            const auto edged=draw({edge}),plain=draw({});
            const auto a=pixel(low),b=pixel(high);std::vector<int> columns;
            for(int x=a[0]+4;x<=b[0]-4;++x){
                const int cy=int(std::lround(a[1]+double(x-a[0])/double(b[0]-a[0])*(b[1]-a[1])));int column=0;
                for(int y=cy-3;y<=cy+3;++y){const auto i=std::size_t(y*width+x)*4;column+=std::max(0,int(plain[i])-int(edged[i]));}
                columns.push_back(column);
            }
            std::sort(columns.begin(),columns.end());
            const int median=columns[columns.size()/2];
            std::printf("stroke visibility: far edge of a one-pixel top, %ux: darkening per column least %d, median %d\n",
                count,columns.front(),median);
            std::fflush(stdout);
            assert(median>100&&columns.front()*2>median&&"the far edge of a one-pixel top draws whole");

            add_strips({{-0.6f,0.02f},{0.6f,0.02f}},0.6f);
            const float border=std::sqrt(dot(eye,eye))*std::tan(fov/2),pixel_size=2*border/height;
            auto screen=[&](float s,float t){return Point{s*side[0]+t*up[0],s*side[1]+t*up[1],s*side[2]+t*up[2]};};
            nkscene::GeometryPayload::StrokeSegment bottom{screen(-0.2f,0.5f*pixel_size-border),screen(0.2f,0.5f*pixel_size-border),1};
            bottom.faces={0,1};
            const auto covered=draw({bottom}),bare=draw({});
            int drawn=0;
            for(std::size_t i=0;i<bare.size();i+=4)drawn+=int(bare[i])-int(covered[i])>10;
            std::printf("stroke visibility: covered edge at the frame's border, %ux: %d pixels drawn\n",count,drawn);
            std::fflush(stdout);
            assert(drawn==0&&"the frame's border uncovers nothing");
        }
        // The rim of a layered wall: its outline over the empty background, and joints about two pixels apart inside it.
        // The density limit fades the joints and leaves the outline as dark as it is alone.
        const float layer=0.0016f;const std::uint32_t layers=8;
        auto on_plate=[&](float u,float v){return Point{u*side[0]+v*up[0],u*side[1]+v*up[1],u*side[2]+v*up[2]};};
        for(unsigned count:{1u,4u}) {
            samples=count;
            auto scene=std::make_shared<Scene>();const auto white=material_in(scene);
            scene->material_store().find(white)->edit_state().flags|=static_cast<unsigned>(nkscene::MaterialFlags::DoubleSided);
            const auto id=scene->reserve_geometry_id();
            {   auto &payload=scene->geometry_store().create(id).edit_payload();
                for(std::uint32_t k=0;k<=layers;++k)for(const float u:{-0.05f,0.05f})
                    payload.vertices.push_back({on_plate(u,k==layers?-0.05f:-layer*float(k))});
                for(std::uint32_t k=0;k<layers;++k)
                    payload.indices.insert(payload.indices.end(),{2*k,2*k+1,2*k+2, 2*k+2,2*k+1,2*k+3});
                for(std::uint32_t k=0;k<layers;++k)
                    scene->geometry_store().find(id)->edit_subelements().ranges.push_back({k*2,2,k});
                const auto node=scene->reserve_node_id();
                Transaction create(scene);create.add_create(node);create.add_geometry(node,id);create.add_material(node,white);
                ChangeSet changes;assert(scene->commit(create,changes)==NKS_OK);create.close();
            }
            nkscene::NativeKitGpuExecutor executor(renderer);
            auto draw=[&](std::uint32_t first,std::uint32_t last){
                std::vector<nkscene::GeometryPayload::StrokeSegment> edges;
                for(std::uint32_t k=first;k<last;++k){
                    nkscene::GeometryPayload::StrokeSegment edge{on_plate(-0.05f,-layer*float(k)),on_plate(0.05f,-layer*float(k)),k};
                    edge.faces={std::int32_t(k),std::int32_t(k)-1};edges.push_back(edge);}
                scene->geometry_store().find(id)->edit_payload().stroke_segments=std::move(edges);
                return capture(executor,scene);};
            const auto plain=draw(0,0),alone=draw(0,1),crowded=draw(0,layers);
            const int outline_alone=darkening(alone,plain,on_plate(0,0),1),outline=darkening(crowded,plain,on_plate(0,0),1),
                joint=darkening(crowded,plain,on_plate(0,-3*layer),1);
            std::printf("stroke density: outline alone %d, beside joints %d, joint %d (%ux)\n",outline_alone,outline,joint,count);
            std::fflush(stdout);
            assert(outline_alone>100&&outline*10>=outline_alone*9&&"an outline keeps its weight where joints crowd it");
            assert(joint>5&&joint*10<outline*7&&"the joints beside it fade, but stay");
        }
    }
    {   // A slab like a carriage plate: a big face toward the camera and a narrow side face seen at a grazing 12
        // degrees. The side face's outer silhouette must carry as much line as the fold between the two faces; the
        // depth test alone lost the half of the ribbon lying over the grazing face itself.
        samples=1;
        const Point toward{-forward[0],-forward[1],0};
        const auto across=normalize(cross(forward,{0,0,1}));
        const auto facing=normalize({toward[0],toward[1],0});
        const float grazing=4.0f*3.14159265f/180.0f;
        const Point e1=normalize({across[0]*std::cos(grazing)+facing[0]*std::sin(grazing),
                                  across[1]*std::cos(grazing)+facing[1]*std::sin(grazing),0});
        Point e2{-e1[1],e1[0],0};
        if(e2[0]*toward[0]+e2[1]*toward[1]<0)e2={-e2[0],-e2[1],0};
        const float h1=0.01f,h2=0.1f,h3=0.06f;
        auto corner=[&](float s1,float s2,float s3){return Point{s1*h1*e1[0]+s2*h2*e2[0],s1*h1*e1[1]+s2*h2*e2[1],s3*h3};};
        auto scene=std::make_shared<Scene>();const auto white=material_in(scene);
        // The frame may be left-handed after turning e2 toward the camera; draw both sides.
        scene->material_store().find(white)->edit_state().flags|=static_cast<unsigned>(nkscene::MaterialFlags::DoubleSided);
        const auto id=scene->reserve_geometry_id();
        {   auto &payload=scene->geometry_store().create(id).edit_payload();
            for(int i=0;i<8;++i)payload.vertices.push_back({corner(i&1?1.f:-1.f,i&2?1.f:-1.f,i&4?1.f:-1.f)});
            payload.indices={0,2,1, 1,2,3, 4,5,6, 5,7,6, 0,1,4, 1,5,4, 2,6,3, 3,6,7, 0,4,2, 2,4,6, 1,3,5, 3,7,5};
            add_box_faces(*scene->geometry_store().find(id));
            const auto node=scene->reserve_node_id();
            Transaction create(scene);create.add_create(node);create.add_geometry(node,id);create.add_material(node,white);
            ChangeSet changes;assert(scene->commit(create,changes)==NKS_OK);create.close();
        }
        const Point fold_low=corner(1,1,-1),fold_high=corner(1,1,1),outline_low=corner(1,-1,-1),outline_high=corner(1,-1,1);
        // In the box's face order the slab's +e1 side is "+x" (5), its +e2 side "+y" (3) and its -e2 side "-y" (2).
        const FacesOf slab_faces=[&](const nkscene::GeometryPayload::StrokeSegment &segment){
            return segment.start==fold_low ? std::array<std::int32_t,2>{5,3} : std::array<std::int32_t,2>{5,2};};
        auto set_segments=[&](std::vector<nkscene::GeometryPayload::StrokeSegment> next){
            scene->geometry_store().find(id)->edit_payload().stroke_segments=with_test_faces(std::move(next),slab_faces);};
        // Per row around a line's middle, its coverage summed across it (relative darkening, so a line over white
        // background and one over a grey face compare).
        auto line_rows=[&](const std::vector<std::uint8_t> &edged,const std::vector<std::uint8_t> &plain,Point low,Point high){
            const auto a=pixel(low),b=pixel(high);std::vector<double> rows;
            for(int y=std::min(a[1],b[1])+8;y<=std::max(a[1],b[1])-8;++y){
                const double t=double(y-a[1])/double(b[1]-a[1]);const int cx=int(a[0]+t*(b[0]-a[0]));double row=0;
                for(int x=cx-3;x<=cx+3;++x){const auto i=std::size_t(y*width+x)*4;
                    row+=std::max(0.0,1.0-double(edged[i])/std::max(1.0,double(plain[i])));}
                rows.push_back(row);
            }
            std::sort(rows.begin(),rows.end());
            return rows;
        };
        view.studio_lighting.surface_detail=with_prepass;
        nkscene::NativeKitGpuExecutor executor(renderer);
        set_segments({{fold_low,fold_high,1},{outline_low,outline_high,1}});
        const auto edged=capture(executor,scene);
        set_segments({});
        const auto plain=capture(executor,scene);
        const auto fold=line_rows(edged,plain,fold_low,fold_high),outline=line_rows(edged,plain,outline_low,outline_high);
        assert(fold.size()>20&&outline.size()>20);
        const double fold_median=fold[fold.size()/2],outline_median=outline[outline.size()/2];
        std::printf("stroke visibility: grazing face, coverage per row: fold %.2f (least %.2f), silhouette %.2f (least %.2f)\n",
            fold_median,fold.front(),outline_median,outline.front());
        std::fflush(stdout);
        assert(outline.front()>0.75*outline_median&&fold.front()>0.75*fold_median&&"both lines are whole along their length");
        assert(outline_median>0.8*fold_median&&outline_median<1.25*fold_median&&"a silhouette carries a fold's weight");
    }
    std::puts("stroke visibility passed");
}

// Replacing a geometry's data with the same bytes renders as creating it did (both go through one validation and
// payload builder; replacement used to parse streams separately and kept the position stream out of the payload).
void geometry_replacement_regression(nkgpu_renderer renderer) {
    nkscene_scene scene{};
    assert(nkscene_scene_create(&scene)==NKS_OK);
    const float positions[]={-0.8f,-0.8f,0, 0.8f,-0.8f,0, 0.8f,0.8f,0, -0.8f,0.8f,0};
    const float normals[]={0,0,1, 0,0,1, 0,0,1, 0,0,1};
    const std::uint32_t indices[]={0,1,2,0,2,3};
    nkscene_vertex_stream streams[2]{};
    for(auto &stream:streams){stream.struct_size=sizeof(stream);stream.format=NKS_VERTEX_FORMAT_FLOAT32X3;stream.count=4;}
    streams[0].semantic=NKS_VERTEX_SEMANTIC_POSITION;streams[0].data=positions;
    streams[1].semantic=NKS_VERTEX_SEMANTIC_NORMAL;streams[1].data=normals;
    nkscene_geometry_data data{};
    data.struct_size=sizeof(data);data.primitive_type=NKS_PRIMITIVE_TRIANGLES;
    data.streams=streams;data.stream_count=2;data.indices=indices;data.index_count=6;
    data.bounds.valid=1;data.bounds.minimum[0]=data.bounds.minimum[1]=-0.8f;data.bounds.maximum[0]=data.bounds.maximum[1]=0.8f;
    nkscene_geometry_id geometry{};
    assert(nkscene_geometry_create_batch(scene,&data,1,&geometry)==NKS_OK);
    nkscene_material_id material{};
    assert(nkscene_material_create(scene,&material)==NKS_OK);
    nkscene_material_data white{};
    white.struct_size=sizeof(white);white.base_color[0]=white.base_color[1]=white.base_color[2]=white.base_color[3]=1;
    white.opacity=1;white.roughness=1;white.flags=NKS_MATERIAL_OPAQUE;
    assert(nkscene_material_set_data(scene,material,&white)==NKS_OK);
    nkscene_transaction transaction{};
    assert(nkscene_transaction_begin(scene,&transaction)==NKS_OK);
    nkscene_node_id node{};
    assert(nkscene_tx_create_node(transaction,&node)==NKS_OK);
    assert(nkscene_tx_set_geometry(transaction,node,geometry)==NKS_OK);
    assert(nkscene_tx_set_material(transaction,node,material)==NKS_OK);
    assert(nkscene_transaction_commit(transaction)==NKS_OK);
    // Lit from the front, no ambient: only the normals light the quad.
    nkscene_render_view view{};
    view.struct_size=sizeof(view);
    view.camera.enabled=1;
    for(int axis=0;axis<4;++axis)view.camera.view_projection.matrix[axis*5]=1;
    view.camera_view_pose_enabled=1;view.camera_world_position[2]=2;view.camera_view_direction[2]=1;
    view.studio_lighting_enabled=1;view.studio_light_directions[2]=1;view.studio_light_directions[3]=1;
    view.studio_light_colors[0]=view.studio_light_colors[1]=view.studio_light_colors[2]=1;
    const auto live_resources=[&]{
        nkgpu_renderer_stats stats{};
        stats.struct_size=sizeof(stats);
        assert(nkgpu_renderer_get_stats(renderer,&stats)==NKGPU_OK);
        return std::array<std::uint64_t,5>{stats.buffers_live,stats.images_live,stats.samplers_live,
            stats.shaders_live,stats.pipelines_live};
    };
    const auto live_before=live_resources();
    nkscene_render_executor executor=0;
    assert(nkscene_render_executor_create(renderer,&executor)==NKS_OK);
    auto capture=[&]{
        nkscene_snapshot snapshot{};nkscene_render_plan plan{};
        assert(nkscene_scene_snapshot(scene,&snapshot)==NKS_OK);
        assert(nkscene_render_plan_compile(snapshot,&view,&plan)==NKS_OK);
        std::vector<std::uint8_t> pixels(16*16*4);
        assert(nkscene_render_executor_capture_rgba8(executor,plan,snapshot,16,16,0,0,0,1,pixels.data(),pixels.size())==NKS_OK);
        nkscene_render_plan_destroy(plan);nkscene_snapshot_destroy(snapshot);
        return pixels;
    };
    const auto created=capture();
    assert(created[(8*16+8)*4]>100&&"the lit quad is bright");
    assert(nkscene_geometry_set_data(scene,geometry,&data)==NKS_OK);
    assert(capture()==created&&"replaced data renders as created");
    assert(live_resources()!=live_before);
    // This thread owns the renderer, so its context has to free them: another thread's would leave this one with a
    // deleted shader program bound.
    nkscene_render_executor_destroy(executor);
    assert(live_resources()==live_before&&"destroying an executor frees its GPU resources on its owner's thread");
    nkscene_scene_destroy(scene);
    std::puts("geometry replacement passed");
}

// With the visible-surface buffer active, a part's own outline stroke stays whole at every angle: its centre follows
// the true edge and every column (or row, for a steep line) carries the same amount of line. Shallow, diagonal, steep
// and near-vertical outlines step at different rhythms.
void stroke_outline_regression(nkgpu_renderer renderer) {
    const int side=128;
    for (const double slope : {1.0/7.0, 0.45, 1.0, 2.6, 7.0, 15.0}) {
        // The plate covers everything below y = height + slope x (clip space), so its outline has that slope.
        auto scene = std::make_shared<Scene>();
        const auto material = scene->reserve_material_id();
        auto &state = scene->material_store().create(material).edit_state();
        state.base_color = {1,1,1,1}; state.emissive = {1,1,1};
        state.flags = static_cast<unsigned>(nkscene::MaterialFlags::Opaque)|static_cast<unsigned>(nkscene::MaterialFlags::DoubleSided);
        const auto geometry = scene->reserve_geometry_id();
        auto &payload = scene->geometry_store().create(geometry).edit_payload();
        const double height = 0.031;
        // A large triangle whose top side is the outline; the other corners lie far outside the view.
        const double far = 40.0;
        payload.vertices = {{{float(-far),float(height-slope*far),0}},{{float(far),float(height+slope*far),0}},
            {{0.0f,float(-far*(1.0+std::abs(slope))),0}}};
        payload.indices = {0,2,1};
        payload.stroke_segments = {{{float(-far),float(height-slope*far),0},{float(far),float(height+slope*far),0},1}};
        const auto node = scene->reserve_node_id();
        Transaction create(scene);create.add_create(node);create.add_geometry(node,geometry);create.add_material(node,material);
        ChangeSet changes;assert(scene->commit(create,changes)==NKS_OK);create.close();
        nkscene::SceneView view;view.camera.enabled=true;
        for(int axis=0;axis<4;++axis)view.camera.view_projection[axis*5]=1;
        view.studio_lighting.enabled=true;view.studio_lighting.surface_detail={0.01f,0.05f,0,0};
        view.studio_lighting.edges_on_light=view.studio_lighting.edges_on_dark={0,0,0};
        for(unsigned samples:{1u,4u}) {
            nkscene::NativeKitGpuExecutor executor(renderer);executor.set_sample_count(samples);
            scene->publish();auto plan=nkscene::compile(scene->snapshot(),view);
            std::vector<std::uint8_t> pixels;
            assert(executor.capture_rgba8(plan,scene->snapshot(),side,side,{1,1,1,1},pixels)==NKGPU_OK);
            auto dark=[&](int x,int y){return 255.0-pixels[std::size_t(y*side+x)*4];};
            // Pixel coordinates of the outline: py(px) for a shallow line, px(py) for a steep one.
            const bool steep=std::abs(slope)>1.0;
            auto across=[&](double along){
                if(!steep){const double cx=along/side*2.0-1.0;return (1.0-(height+slope*cx))*0.5*side;}
                const double cy=1.0-along/side*2.0;return ((cy-height)/slope+1.0)*0.5*side;
            };
            std::vector<double> positions, centres, totals;
            for(int along=20;along<side-20;++along){
                const double expected=across(along+0.5);
                if(expected<8||expected>side-8)continue;
                double total=0,moment=0;
                for(int k=int(expected)-4;k<=int(expected)+4;++k){
                    const double d=steep?dark(k,along):dark(along,k);
                    total+=d;moment+=d*(k+0.5);
                }
                assert(total>0&&"the outline stroke is whole");
                positions.push_back(along);centres.push_back(moment/total);totals.push_back(total);
            }
            assert(positions.size()>40);
            // The centres' deviation from a straight-line fit: about 0.1-0.18 px for strokes, the sampled coverage ramp;
            // a pixel staircase deviates by 0.3-0.4 px.
            double n=double(positions.size()),sx=0,sy=0,sxx=0,sxy=0;
            for(std::size_t i=0;i<positions.size();++i){sx+=positions[i];sy+=centres[i];sxx+=positions[i]*positions[i];sxy+=positions[i]*centres[i];}
            const double fb=(n*sxy-sx*sy)/(n*sxx-sx*sx),fa=(sy-fb*sx)/n;
            double worst=0,low=1e9,high=0;
            for(std::size_t i=0;i<positions.size();++i){
                worst=std::max(worst,std::abs(centres[i]-(fa+fb*positions[i])));
                low=std::min(low,totals[i]);high=std::max(high,totals[i]);
            }
            std::printf("stroke outline, slope %.3f (%u samples): worst centre deviation %.3f px, totals %.0f..%.0f\n",
                slope,samples,worst,low,high);
            std::fflush(stdout);
            assert(worst<0.25&&"the outline stroke follows the edge");
            assert(low>0.8*high&&"every column carries about the same amount of line");
        }
    }
    std::puts("stroke outline passed");
}

static void stroke_occlusion_regression(nkgpu_renderer renderer) {
    auto scene = std::make_shared<Scene>();
    const auto cover = scene->reserve_geometry_id();
    auto &wall = scene->geometry_store().create(cover);
    wall.bounds = {{-1,-1,0}, {1,1,0}, true};
    wall.edit_payload().vertices = {{{{-1,-1,0}}}, {{{1,-1,0}}}, {{{0,1,0}}}};
    nkscene::SceneView view;
    view.camera.enabled = view.camera.orthographic = true;
    const auto identity = view.camera.view_projection;
    nkscene::render_internal::StrokeOcclusion coverage(identity, 128, 128);
    coverage.add(identity, *wall.payload);
    const nkscene::Bounds behind{{-.1f,-.1f,.5f}, {.1f,.1f,.5f}, true};
    assert(coverage.hidden(identity, behind));
    auto move = identity;
    move[14] = -.5f;
    assert(!coverage.hidden(move, behind)); // coplanar
    move[14] = -1;
    assert(!coverage.hidden(move, behind)); // in front
    move = identity;
    move[12] = .36f;
    assert(!coverage.hidden(move, behind)); // silhouette
    move[0] = -1;
    nkscene::render_internal::StrokeOcclusion mirrored(identity, 128, 128);
    mirrored.add(move, *wall.payload);
    assert(mirrored.empty());

    const auto part = scene->reserve_geometry_id();
    auto &mesh = scene->geometry_store().create(part);
    mesh.bounds = behind;
    auto &payload = mesh.edit_payload();
    payload.vertices = {{{{-.1f,-.1f,.5f}}}, {{{.1f,-.1f,.5f}}}, {{{0,.1f,.5f}}}};
    for (unsigned i = 0; i < 12; ++i) {
        const float x = -.1f + i / 60.f;
        payload.stroke_segments.push_back({{x,-.1f,.5f}, {x + 1/60.f,-.1f,.5f}, 1, 0, {0,1}});
    }
    const auto material = scene->reserve_material_id();
    scene->material_store().create(material);
    nkscene::NodeId middle{};
    Transaction tx(scene);
    for (int i = 0; i < 4; ++i) {
        const auto node = scene->reserve_node_id();
        if (i == 2) middle = node;
        tx.add_create(node);
        tx.add_geometry(node, i == 0 ? cover : part);
        tx.add_material(node, material);
        nkscene::LocalTransform transform;
        transform.matrix[12] = i == 2 ? .75f : 0;
        tx.add_transform(node, transform);
    }
    ChangeSet changes;
    assert(scene->commit(tx, changes) == NKS_OK);
    tx.close();
    nkscene::NativeKitGpuExecutor executor(renderer);
    const auto capture = [&](bool full) {
        view.full_detail = full;
        const auto snapshot = scene->snapshot();
        auto plan = nkscene::compile(snapshot, view);
        std::vector<std::uint8_t> pixels;
        assert(executor.capture_rgba8(plan, snapshot, 128, 128, {}, pixels) == NKGPU_OK);
        return pixels;
    };
    // Trimming the hidden ends must preserve the offset of the visible middle copy.
    const auto original = capture(true);
    assert(capture(false) == original);
    assert(capture(true) == original);

    Transaction hide(scene);
    hide.add_transform(middle, nkscene::LocalTransform{});
    assert(scene->commit(hide, changes) == NKS_OK);
    hide.close();
    const auto draws = [&] {
        nkgpu_renderer_stats stats{};
        stats.struct_size = sizeof(stats);
        assert(nkgpu_renderer_get_stats(renderer, &stats) == NKGPU_OK);
        return stats.draw_calls;
    };
    const auto before = draws();
    const auto covered = capture(true);
    const auto after = draws();
    assert(capture(false) == covered);
    assert(draws() - after < after - before);
    view.clip_planes.push_back({{{1,0,0}}, 1, true});
    assert(capture(false) == capture(true));
}

static void display_detail_regression(nkgpu_renderer renderer) {
    // At 65x65 the triangle covers the centre sample but is under one pixel.
    // Zoom, full detail and explicit picking must all recover the source mesh.
    auto scene = std::make_shared<Scene>();
    const auto id = scene->reserve_geometry_id();
    auto &mesh = scene->geometry_store().create(id);
    mesh.bounds = {{-.004f, -.004f, 0}, {.004f, .004f, 0}, true};
    auto &payload = mesh.edit_payload();
    payload.vertices = {{{{-.004f,-.004f,0}}}, {{{.004f,-.004f,0}}}, {{{0,.004f,0}}}};
    const auto material = scene->reserve_material_id();
    scene->material_store().create(material).edit_state().base_color = {1, 0, 0, 1};
    const auto node = scene->reserve_node_id();
    Transaction create(scene);
    create.add_create(node);
    create.add_geometry(node, id);
    create.add_material(node, material);
    ChangeSet changes;
    assert(scene->commit(create, changes) == NKS_OK);
    create.close();
    nkscene::SceneView view;
    view.camera.enabled = view.camera.orthographic = true;
    const auto snapshot = scene->snapshot();
    auto plan = nkscene::compile(snapshot, view);
    nkscene::NativeKitGpuExecutor executor(renderer);
    executor.set_sample_count(1);
    auto centre = [&] {
        nkscene::refresh(plan, snapshot, view);
        std::vector<std::uint8_t> pixels;
        assert(executor.capture_rgba8(plan, snapshot, 65, 65, {0,0,0,0}, pixels) == NKGPU_OK);
        return pixels[(32*65+32)*4+3];
    };
    assert(centre() == 0);
    nkscene::PickResult pick;
    assert(executor.pick_pixel(plan, snapshot, 65, 65, 32, 32, &pick) == NKGPU_OK);
    assert(pick.node == node);
    view.full_detail = true;
    assert(centre() == 255);
    view.full_detail = false;
    view.set_selection_material_override(node, material);
    assert(centre() == 255);
    view.clear_selection_material_overrides();
    assert(centre() == 0);
    view.set_hover_material_override(node, material);
    assert(centre() == 255);
    view.clear_hover_material_overrides();
    view.clip_planes.push_back({{{1,0,0}}, 1, true});
    assert(centre() == 255);
    view.clip_planes.clear();
    view.camera.view_projection[0] = view.camera.view_projection[5] = 100;
    assert(centre() == 255);

    // A second, larger instance must keep the entire shared batch visible.
    view.camera.view_projection[0] = view.camera.view_projection[5] = 1;
    const auto other = scene->reserve_node_id();
    Transaction place(scene);
    place.add_create(other);
    place.add_geometry(other, id);
    place.add_material(other, material);
    nkscene::LocalTransform transform;
    transform.matrix[0] = -50;
    transform.matrix[5] = 50;
    transform.matrix[12] = .5f;
    place.add_transform(other, transform);
    assert(scene->commit(place, changes) == NKS_OK);
    place.close();
    const auto mixed = scene->snapshot();
    auto mixed_plan = nkscene::compile(mixed, view);
    std::vector<std::uint8_t> pixels;
    assert(executor.capture_rgba8(mixed_plan, mixed, 65, 65, {0,0,0,0}, pixels) == NKGPU_OK);
    assert(pixels[(32*65+32)*4+3] == 255 && pixels[(32*65+48)*4+3] == 255);

    // Keep a long curve whose individual tessellation chords are tiny.
    nkscene::GeometryPayload strokes;
    strokes.stroke_segments.push_back({{0,0,0},{.001f,0,0}, 3});
    for (unsigned i = 0; i < 100; ++i)
        strokes.stroke_segments.push_back({{i*.01f,0,0},{(i+1)*.01f,0,0}, 4});
    std::vector<nkscene::render_internal::EdgeRange> ranges;
    const auto order = nkscene::render_internal::order_edges(strokes, ranges);
    assert(order.back() == 0 && ranges.size() == 2);
    assert(ranges[0].end_segment == 100 && ranges[0].diameter == 1);
    assert(ranges[1].end_segment == 101 && ranges[1].diameter < .002);
    std::puts("display detail passed");
}

static void zoom_instance_regression(nkgpu_renderer renderer, bool merged) {
    auto scene = std::make_shared<Scene>();
    const auto id = scene->reserve_geometry_id();
    auto &mesh = scene->geometry_store().create(id);
    mesh.bounds = {{-.1f,-.1f,0}, {.1f,.1f,0}, true};
    mesh.edit_payload().vertices = {{{{-.1f,-.1f,0}}}, {{{.1f,-.1f,0}}}, {{{0,.1f,0}}}};
    const auto material = scene->reserve_material_id();
    scene->material_store().create(material).edit_state().base_color = {1,0,0,1};
    std::array<nkscene::NodeId,3> nodes;
    Transaction create(scene);
    for (unsigned i=0; i<nodes.size(); ++i) {
        const auto node = nodes[i] = scene->reserve_node_id();
        create.add_create(node);
        create.add_geometry(node,id);
        create.add_material(node,material);
        nkscene::LocalTransform transform;
        transform.matrix[12] = (float(i)-1)*.7f;
        create.add_transform(node,transform);
    }
    ChangeSet changes;
    assert(scene->commit(create,changes) == NKS_OK);
    create.close();
    nkscene::SceneView view;
    view.camera.enabled = view.camera.orthographic = true;
    const auto snapshot = scene->snapshot();
    auto plan = nkscene::compile(snapshot,view);
    nkscene::NativeKitGpuExecutor executor(renderer);
    executor.set_sample_count(1);
    executor.set_surface_multi_draw(merged);
    auto pick = [&](unsigned x, unsigned index) {
        nkscene::PickResult result;
        assert(executor.pick_pixel(plan,snapshot,101,101,x,50,&result) == NKGPU_OK);
        assert(result.node == nodes[index]);
    };
    pick(15,0);
    pick(50,1);
    pick(85,2);
    nkgpu_renderer_stats before{}, after{};
    before.struct_size = after.struct_size = sizeof(before);
    assert(nkgpu_renderer_get_stats(renderer,&before) == NKGPU_OK);
    view.camera.view_projection[0] = 2;
    nkscene::refresh(plan,snapshot,view);
    assert(plan.visible_items() == 1);
    pick(50,1);
    assert(nkgpu_renderer_get_stats(renderer,&after) == NKGPU_OK);
    // The instances stay where they are. A merged draw names its range in a command, which is all that changes.
    const auto command = merged && nkgpu_supports_multi_draw_indexed_indirect(renderer) ? sizeof(nkscene::DrawCommand) : 0;
    assert(after.upload_bytes - before.upload_bytes == command);
    view.camera.view_projection[0] = 1;
    nkscene::refresh(plan,snapshot,view);
    assert(plan.visible_items() == 3);
    pick(15,0);
    pick(85,2);
}

// Which of two coinciding faces shows depends on the order they are drawn in. It must not depend on where the camera
// has been: parts leave and re-enter the view on the way.
static void draw_order_regression(nkgpu_renderer renderer, bool merged) {
    auto scene = std::make_shared<Scene>();
    Transaction create(scene);
    constexpr unsigned places = 8, colors = 3;
    std::array<nkscene::MaterialId, colors> materials;
    for (unsigned i = 0; i < colors; ++i) {
        materials[i] = scene->reserve_material_id();
        auto &state = scene->material_store().create(materials[i]).edit_state();
        state.base_color = {i == 0 ? 1.f : 0.f, i == 1 ? 1.f : 0.f, i == 2 ? 1.f : 0.f, 1};
    }
    for (unsigned place = 0; place < places; ++place)
        for (unsigned color = 0; color < colors; ++color) {
            const auto id = scene->reserve_geometry_id();
            auto &mesh = scene->geometry_store().create(id);
            mesh.bounds = {{-.1f, -.1f, 0}, {.1f, .1f, 0}, true};
            // Coinciding, and different enough not to share a buffer range.
            mesh.edit_payload().vertices = {{{{-.1f, -.1f, 0}}}, {{{.1f, -.1f, 0}}},
                                            {{{0, .1f - .001f * float(place * colors + color), 0}}}};
            const auto node = scene->reserve_node_id();
            create.add_create(node);
            create.add_geometry(node, id);
            create.add_material(node, materials[(place + color) % colors]);
            nkscene::LocalTransform transform;
            transform.matrix[12] = (float(place) - 3.5f) * .25f;
            create.add_transform(node, transform);
        }
    ChangeSet changes;
    assert(scene->commit(create, changes) == NKS_OK);
    create.close();
    nkscene::SceneView view;
    view.camera.enabled = view.camera.orthographic = true;
    const auto snapshot = scene->snapshot();
    auto plan = nkscene::compile(snapshot, view);
    nkscene::NativeKitGpuExecutor executor(renderer);
    executor.set_sample_count(1);
    executor.set_surface_multi_draw(merged);
    struct Images {
        std::vector<std::uint8_t> color;
        std::vector<std::uint32_t> ids;
        bool operator==(const Images &) const = default;
    };
    const auto capture = [&](auto &from) {
        Images images;
        assert(from.capture_rgba8(plan, snapshot, 201, 51, {0,0,0,0}, images.color) == NKGPU_OK);
        assert(from.capture_pick_ids(plan, snapshot, 201, 51, images.ids) == NKGPU_OK);
        return images;
    };
    const auto look = [&](float zoom, float shift) {
        view.camera.view_projection[0] = zoom;
        view.camera.view_projection[12] = shift;
        nkscene::refresh(plan, snapshot, view);
    };
    const auto first = capture(executor);
    for (const auto &[zoom, shift] : {std::pair{4.f, 3.f}, {4.f, -3.f}, {8.f, 0.f}, {1.f, 5.f}}) {
        look(zoom, shift);
        const auto there = capture(executor);
        nkscene::NativeKitGpuExecutor fresh(renderer);
        fresh.set_sample_count(1);
        fresh.set_surface_multi_draw(merged);
        assert(there == capture(fresh));
        look(1, 0);
        assert(plan.visible_items() == places * colors);
        assert(capture(executor) == first);
    }
}

static void buffer_page_regression(nkgpu_renderer renderer) {
    using nkscene::BufferPages;
    BufferPages geometry(NKGPU_BUFFER_VERTEX, 64, true);
    std::vector<std::uint32_t> data(4, 1);
    auto a = geometry.store(data);
    auto alias = geometry.store(data);
    auto b = geometry.store(std::vector<std::uint32_t>(4, 2));
    auto c = geometry.store(std::vector<std::uint32_t>(4, 3));
    assert(geometry.flush(renderer) == NKGPU_OK && geometry.peak == 1);
    assert(a.handle().id == alias.handle().id && a.offset() == alias.offset() && geometry.hits == 1);
    assert(geometry.patch(a, 0, data.data(), 16) == NKGPU_ERROR_INVALID_ARGUMENT);
    a = {};
    b = {};
    auto other = geometry.store(std::vector<std::uint32_t>(4, 4));
    assert(other.offset() != alias.offset());
    other = {};
    alias = {};
    auto merged = geometry.store(std::vector<std::uint32_t>(8, 5));
    assert(merged.offset() == 0 && merged.handle().id == c.handle().id);
    auto large = geometry.store(std::vector<std::uint32_t>(32, 6));
    assert(geometry.flush(renderer) == NKGPU_OK && geometry.peak == 2);
    assert(large.handle().id != c.handle().id);
    geometry.evict();
    assert(!large.handle().id && !c.handle().id);
    assert(geometry.flush(renderer) == NKGPU_OK && large.handle().id && c.handle().id);

    // Pages that grow: 64 bytes, another 64, then as much as both together, and no more than the limit.
    BufferPages growing(NKGPU_BUFFER_VERTEX, 16, false);
    growing.use_growing_pages(64, 128);
    std::vector<BufferPages::Slice> slices;
    for (unsigned i = 0; i < 24; ++i) slices.push_back(growing.store(std::vector<std::uint32_t>(4, i)));
    assert(growing.flush(renderer) == NKGPU_OK && growing.peak == 4);
    const std::array<unsigned, 5> page_starts{0, 4, 8, 16, 24};
    for (unsigned page = 0; page < 4; ++page)
        for (unsigned i = page_starts[page]; i < page_starts[page + 1]; ++i) {
            assert(slices[i].handle().id == slices[page_starts[page]].handle().id);
            assert(slices[i].offset() == (i - page_starts[page]) * 16);
        }
    assert(slices[8].handle().id != slices[16].handle().id);
    slices.clear();

    BufferPages transforms(NKGPU_BUFFER_VERTEX, 64, false);
    auto first = transforms.store(data);
    auto second = transforms.store(data);
    assert(first.offset() != second.offset());
    assert(transforms.flush(renderer) == NKGPU_OK);
    assert(transforms.patch(first, 4, data.data(), 16) == NKGPU_ERROR_INVALID_ARGUMENT);
    for (unsigned i = 0; i < 100; ++i) {
        data.front() = i;
        assert(transforms.patch(first, 0, data.data(), 16) == NKGPU_OK);
        assert(transforms.patch(second, 0, data.data(), 16) == NKGPU_OK);
    }
    assert(transforms.flush(renderer) == NKGPU_OK);
    assert(transforms.flush(renderer) == NKGPU_OK && transforms.uploads == 2);
    const auto offset = first.offset();
    const auto original = first.handle().id;
    assert(!transforms.retain(first, 12, data.data(), 8)); // overrun
    assert(!transforms.retain(first, 4, data.data(), 8)); // different contents
    assert(!geometry.retain(c, 0, data.data(), 8)); // immutable
    auto another = first;
    assert(!transforms.retain(first, 4, data.data()+1, 8)); // aliased
    another = {};
    assert(transforms.retain(first, 4, data.data()+1, 8));
    assert(first.handle().id == original && first.offset() == offset+4);
    assert(transforms.flush(renderer) == NKGPU_OK && transforms.uploads == 2);
    assert(transforms.patch(first, 0, data.data(), 12) == NKGPU_ERROR_INVALID_ARGUMENT);
    auto left = transforms.store(std::vector<unsigned>{1});
    auto right = transforms.store(std::vector<unsigned>{2});
    assert(left.offset() == offset && right.offset() == offset+12);
    assert(transforms.patch(first, 0, data.data(), 8) == NKGPU_OK);
    assert(transforms.flush(renderer) == NKGPU_OK && transforms.uploads == 3);
}

// Distinct ids must remain pickable even when their packed mesh is identical.
// Four handles per mesh would exhaust a default NativeKit pool on this scene.
static void paged_geometry_regression(nkgpu_renderer renderer) {
    const auto live = [&] {
        nkgpu_renderer_stats stats{};
        stats.struct_size = sizeof(stats);
        assert(nkgpu_renderer_get_stats(renderer, &stats) == NKGPU_OK);
        return stats.buffers_live;
    };
    const auto baseline = live();
    {
        auto scene = std::make_shared<Scene>();
        const auto material = scene->reserve_material_id();
        scene->material_store().create(material).edit_state().base_color = {1, 0, 0, 1};
        Transaction create(scene);
        std::vector<nkscene::NodeId> nodes;
        for (int i = 0; i < 2048; ++i) {
            const auto geometry = scene->reserve_geometry_id();
            auto &mesh = scene->geometry_store().create(geometry);
            mesh.bounds = {{-.012f, -.024f, 0}, {.012f, .024f, 0}, true};
            auto &payload = mesh.edit_payload();
            payload.vertices = {{{{-.012f,-.024f,0}}}, {{{.012f,-.024f,0}}}, {{{0,.024f,0}}}};
            payload.indices = {0, 1, 2};
            auto node = scene->reserve_node_id();
            nodes.push_back(node);
            create.add_create(node);
            create.add_geometry(node, geometry);
            create.add_material(node, material);
            nkscene::LocalTransform transform;
            transform.matrix[12] = (i % 64 + .5f) / 32 - 1;
            transform.matrix[13] = 1 - (i / 64 + .5f) / 16;
            create.add_transform(node, transform);
        }
        ChangeSet changes;
        assert(scene->commit(create, changes) == NKS_OK);
        create.close();
        nkscene::SceneView view;
        auto plan = nkscene::compile(scene->snapshot(), view);
        nkscene::NativeKitGpuExecutor executor(renderer);
        std::vector<std::uint8_t> pixels;
        assert(executor.capture_rgba8(plan, scene->snapshot(), 512, 256, {0,0,0,0}, pixels) == NKGPU_OK);
        for (int i : {0, 2047}) {
            nkscene::PickResult pick;
            assert(executor.pick_pixel(plan, scene->snapshot(), 512, 256,
                                       i % 64 * 8 + 4, i / 64 * 8 + 4, &pick) == NKGPU_OK);
            assert(pick.node == nodes[i]);
        }
        assert(live() - baseline < 32);
        std::printf("2048 separate mesh ids used %u GPU buffers\n", unsigned(live() - baseline));
    }
    assert(live() == baseline);
}

int main() {
    nk_init_options init{};
    init.struct_size = sizeof(init);
    init.api_version = NK_API_VERSION;
    init.render_thread = nkscene_test_render_thread();
    if (nk_init(&init) != NK_OK)
        return 1;

    nk_window window{};
    nk_surface surface{};
    nkgpu_renderer renderer{};
    int result = 0;
    bool window_created = false;
    bool surface_created = false;

    nk_window_options options{};
    options.struct_size = sizeof(options);
    options.width = 128;
    options.height = 96;
    options.title = "NativeKit scene render GPU test";
    if (nk_window_create(&options, &window) != NK_OK) {
        result = 2;
        goto cleanup;
    }
    window_created = true;
    if (nkgpu_surface_create(window, options.width, options.height, &surface) != NKGPU_OK) {
        result = 2;
        goto cleanup;
    }
    surface_created = true;
    if (!wait_for_surface(surface) || nkgpu_renderer_create(surface, &renderer) != NKGPU_OK) {
        result = 3;
        goto cleanup;
    }

    stroke_occlusion_regression(renderer);
    display_detail_regression(renderer);
    buffer_page_regression(renderer);
    for (const bool merged : {false, true}) {
        zoom_instance_regression(renderer, merged);
        draw_order_regression(renderer, merged);
    }
    paged_geometry_regression(renderer);
    highlight_alpha_regression(renderer);
    surface_lod_regression(renderer, false);
    surface_lod_regression(renderer, true);
    mixed_surface_pass_regression(renderer);
    round_stroke_caps_regression(renderer);
    step_edge_coverage_regression(renderer);
    equivalent_material_batch_regression(renderer);
    sidedness_regression(renderer);
    contact_edge_regression(renderer);
    for (const bool faces : {false, true}) {
        test_stroke_faces = faces;
        stroke_visibility_regression(renderer);
        stroke_outline_regression(renderer);
    }
    test_stroke_faces = false;
    geometry_replacement_regression(renderer);

    {
        auto scene = std::make_shared<Scene>();
        const auto geometry = scene->reserve_geometry_id();
        auto &geometry_resource = scene->geometry_store().create(geometry);
        geometry_resource.edit_payload().vertices = {
            {{{-0.6f, -0.6f, 0.0f}}},
            {{{0.6f, -0.6f, 0.0f}}},
            {{{0.0f, 0.6f, 0.0f}}}};
        const std::array<float, 9> normals = {
            0.0f, 0.0f, 1.0f,
            0.0f, 0.0f, 1.0f,
            0.0f, 0.0f, 1.0f};
        nkscene::GeometryVertexStream normal_stream;
        normal_stream.semantic = nkscene::VertexSemantic::Normal;
        normal_stream.format = nkscene::VertexFormat::Float32x3;
        normal_stream.stride = sizeof(float) * 3;
        normal_stream.count = 3;
        normal_stream.data.resize(sizeof(normals));
        std::memcpy(normal_stream.data.data(), normals.data(), sizeof(normals));
        const std::array<float, 6> texcoords = {
            0.0f, 0.0f,
            1.0f, 0.0f,
            0.5f, 1.0f};
        nkscene::GeometryVertexStream texcoord_stream;
        texcoord_stream.semantic = nkscene::VertexSemantic::Texcoord0;
        texcoord_stream.format = nkscene::VertexFormat::Float32x2;
        texcoord_stream.stride = sizeof(float) * 2;
        texcoord_stream.count = 3;
        texcoord_stream.data.resize(sizeof(texcoords));
        std::memcpy(texcoord_stream.data.data(), texcoords.data(), sizeof(texcoords));
        geometry_resource.edit_payload().streams = {normal_stream, texcoord_stream};
        geometry_resource.edit_payload().indices = {0, 1, 2};
        geometry_resource.edit_subelements().ranges.push_back({0, 1, 42});
        const auto image = scene->reserve_image_id();
        auto &image_resource = scene->image_store().create(image);
        image_resource.width = 1;
        image_resource.height = 1;
        image_resource.format = nkscene::ImageFormat::RGBA8;
        image_resource.data = {std::byte{255}, std::byte{128}, std::byte{64}, std::byte{255}};
        const auto texture = scene->reserve_texture_id();
        auto &texture_resource = scene->texture_store().create(texture);
        texture_resource.image = image;
        const auto sampler = scene->reserve_sampler_id();
        auto &sampler_resource = scene->sampler_store().create(sampler);
        sampler_resource.min_filter = nkscene::SamplerFilter::Nearest;
        sampler_resource.mag_filter = nkscene::SamplerFilter::Nearest;
        sampler_resource.wrap_u = nkscene::SamplerWrap::ClampToEdge;
        sampler_resource.wrap_v = nkscene::SamplerWrap::ClampToEdge;
        const auto light = scene->reserve_light_id();
        auto &light_resource = scene->light_store().create(light);
        light_resource.type = nkscene::LightType::Directional;
        light_resource.intensity = 1.25f;
        const auto material = scene->reserve_material_id();
        auto &material_resource = scene->material_store().create(material);
        material_resource.edit_state().base_color = {0.2f, 0.7f, 1.0f, 1.0f};
        material_resource.edit_state().roughness = 0.0f;
        material_resource.edit_state().base_color_texture = texture;
        material_resource.edit_state().sampler = sampler;

        Transaction create(scene);
        const auto node = scene->reserve_node_id();
        const auto second_node = scene->reserve_node_id();
        const auto light_node = scene->reserve_node_id();
        create.add_create(node);
        create.add_create(second_node);
        create.add_create(light_node);
        ChangeSet changes;
        assert(scene->commit(create, changes) == NKS_OK);
        create.close();
        Transaction configure(scene);
        configure.add_geometry(node, geometry);
        configure.add_material(node, material);
        configure.add_geometry(second_node, geometry);
        configure.add_material(second_node, material);
        configure.add_source_entity(node, nkscene::EntityId{42});
        configure.add_source_entity(second_node, nkscene::EntityId{84});
        configure.add_light(light_node, light);
        nkscene::LocalTransform first_transform;
        first_transform.matrix[12] = -0.8f;
        configure.add_transform(node, first_transform);
        nkscene::LocalTransform second_transform;
        second_transform.matrix[12] = 0.8f;
        configure.add_transform(second_node, second_transform);
        assert(scene->commit(configure, changes) == NKS_OK);
        configure.close();

        nkscene::SceneView view;
        auto plan = nkscene::compile(scene->snapshot(), view);
        nkscene::NativeKitGpuExecutor executor(renderer);
        auto stats = executor.execute(plan, scene->snapshot());
        assert(stats.result == NKGPU_OK);
        assert(stats.geometry_resources_created == 1);
        assert(stats.instance_buffers_created == 1);
        assert(stats.draw_calls == 1);
        std::vector<std::uint8_t> color_pixels;
        assert(executor.capture_rgba8(plan, scene->snapshot(), options.width, options.height,
                   {0.0f, 0.0f, 0.0f, 1.0f}, color_pixels) == NKGPU_OK);
        assert(color_pixels.size() ==
               static_cast<std::size_t>(options.width * options.height * 4));
        bool found_color = false;
        for (std::size_t index = 0; index + 3 < color_pixels.size(); index += 4) {
            if (color_pixels[index] != 0 || color_pixels[index + 1] != 0 ||
                color_pixels[index + 2] != 0) {
                found_color = true;
                break;
            }
        }
        assert(found_color);

        // Padded float streams must produce the same image as tightly packed attributes.
        auto padded_normal = normal_stream;
        padded_normal.stride = 20;
        padded_normal.data.assign(52, std::byte{0x7f});
        for (std::size_t index = 0; index < 3; ++index)
            std::memcpy(padded_normal.data.data() + index * 20,
                        normals.data() + index * 3, 12);
        geometry_resource.edit_payload().streams = {padded_normal, texcoord_stream};
        scene->publish();
        std::vector<std::uint8_t> padded_pixels;
        assert(executor.capture_rgba8(plan, scene->snapshot(), options.width, options.height,
                   {0.0f, 0.0f, 0.0f, 1.0f}, padded_pixels) == NKGPU_OK);
        assert(padded_pixels == color_pixels);
        // A truncated last attribute must fail before any upload, and a corrected revision retries.
        padded_normal.data.pop_back();
        geometry_resource.edit_payload().streams = {padded_normal, texcoord_stream};
        scene->publish();
        assert(executor.execute(plan, scene->snapshot()).result == NKGPU_ERROR_INVALID_ARGUMENT);
        geometry_resource.edit_payload().streams = {normal_stream, texcoord_stream};
        scene->publish();
        assert(executor.execute(plan, scene->snapshot()).result == NKGPU_OK);

        // View lighting changes the image without changing scene resources or picking.
        // Plans are about 2 kB each; the views below keep theirs off the stack frame.
        std::deque<nkscene::RenderPlan> view_plans;
        const auto compile_view = [&](const nkscene::SceneView &source) -> nkscene::RenderPlan & {
            return view_plans.emplace_back(nkscene::compile(scene->snapshot(), source));
        };
        nkscene::SceneView studio_view = view;
        studio_view.studio_lighting.enabled = true;
        studio_view.studio_lighting.directions = {{{0.0f, 0.0f, 1.0f, 0.0f},
                                                   {1.0f, 0.0f, 0.0f, 0.0f},
                                                   {0.0f, 1.0f, 0.0f, 0.0f}}};
        studio_view.studio_lighting.ambient_sky = {0.9f, 0.9f, 0.9f, 0.0f};
        studio_view.studio_lighting.ambient_ground = {0.9f, 0.9f, 0.9f, 0.0f};
        auto &studio_plan = compile_view(studio_view);
        assert(studio_plan.view_signature() != plan.view_signature());
        std::vector<std::uint8_t> studio_pixels;
        assert(executor.capture_rgba8(studio_plan, scene->snapshot(), options.width,
                   options.height, {0.0f, 0.0f, 0.0f, 1.0f}, studio_pixels) == NKGPU_OK);
        assert(studio_pixels != color_pixels);
        studio_view.studio_lighting.directions[2] = {0.0f, 0.0f, 1.0f, 0.5f};
        studio_view.studio_lighting.colors[2] = {1.0f, 0.0f, 0.0f, 0.0f};
        studio_plan = nkscene::compile(scene->snapshot(), studio_view);
        std::vector<std::uint8_t> rim_pixels;
        assert(executor.capture_rgba8(studio_plan, scene->snapshot(), options.width,
                   options.height, {0.0f, 0.0f, 0.0f, 1.0f}, rim_pixels) == NKGPU_OK);
        assert(rim_pixels != studio_pixels);

        // Roughness changes highlight width, and metallic changes the energy split.
        nkscene::SceneView pbr_view = studio_view;
        pbr_view.camera.enabled = true;
        pbr_view.camera.view_projection[10] = -1.0f;
        pbr_view.camera.has_view_pose = true;
        pbr_view.camera.position = {0.0f, 0.0f, 2.0f};
        pbr_view.camera.view_direction = {0.0f, 0.0f, 1.0f};
        pbr_view.studio_lighting.ambient_sky = {0.0f, 0.0f, 0.0f, 0.0f};
        pbr_view.studio_lighting.ambient_ground = {0.0f, 0.0f, 0.0f, 0.0f};
        const auto &pbr_plan = compile_view(pbr_view);
        const auto capture_pbr = [&] {
            std::vector<std::uint8_t> pixels;
            assert(executor.capture_rgba8(pbr_plan, scene->snapshot(), options.width,
                       options.height, {0.0f, 0.0f, 0.0f, 1.0f}, pixels) == NKGPU_OK);
            return pixels;
        };
        material_resource.edit_state().roughness = 0.25f;
        scene->publish();
        const auto smooth_pixels = capture_pbr();
        auto shifted_view = pbr_view;
        shifted_view.camera.position[0] = 1.0f;
        const auto &shifted_plan = compile_view(shifted_view);
        assert(shifted_plan.view_signature() != pbr_plan.view_signature());
        std::vector<std::uint8_t> shifted_pixels;
        assert(executor.capture_rgba8(shifted_plan, scene->snapshot(), options.width,
                   options.height, {0.0f, 0.0f, 0.0f, 1.0f}, shifted_pixels) == NKGPU_OK);
        assert(shifted_pixels != smooth_pixels);
        auto orthographic_view = pbr_view;
        orthographic_view.camera.orthographic = true;
        const auto &ortho_plan = compile_view(orthographic_view);
        std::vector<std::uint8_t> ortho_pixels;
        assert(executor.capture_rgba8(ortho_plan, scene->snapshot(), options.width,
                   options.height, {0.0f, 0.0f, 0.0f, 1.0f}, ortho_pixels) == NKGPU_OK);
        orthographic_view.camera.position[0] = 1.0f;
        const auto &shifted_ortho_plan = compile_view(orthographic_view);
        std::vector<std::uint8_t> shifted_ortho_pixels;
        assert(executor.capture_rgba8(shifted_ortho_plan, scene->snapshot(), options.width,
                   options.height, {0.0f, 0.0f, 0.0f, 1.0f}, shifted_ortho_pixels) == NKGPU_OK);
        assert(shifted_ortho_pixels == ortho_pixels);
        material_resource.edit_state().roughness = 0.9f;
        scene->publish();
        const auto rough_pixels = capture_pbr();
        assert(smooth_pixels != rough_pixels);
        material_resource.edit_state().metallic = 1.0f;
        scene->publish();
        assert(capture_pbr() != rough_pixels);
        material_resource.edit_state().metallic = 0.0f;
        material_resource.edit_state().roughness = 0.0f;
        scene->publish();

        nkscene::SceneView reflection_view = pbr_view;
        reflection_view.studio_lighting.directions[2][3] = 0.0f;
        reflection_view.studio_lighting.ambient_sky = {0.4f, 0.4f, 0.4f, 0.0f};
        reflection_view.studio_lighting.ambient_ground = {0.05f, 0.05f, 0.05f, 0.0f};
        const auto &reflection_plan = compile_view(reflection_view);
        material_resource.edit_state().metallic = 1.0f;
        material_resource.edit_state().roughness = 0.2f;
        scene->publish();
        std::vector<std::uint8_t> reflected_pixels;
        assert(executor.capture_rgba8(reflection_plan, scene->snapshot(), options.width,
                   options.height, {0.0f, 0.0f, 0.0f, 1.0f}, reflected_pixels) == NKGPU_OK);
        bool has_reflection = false;
        for (std::size_t index = 0; index < reflected_pixels.size(); index += 4)
            has_reflection = has_reflection || reflected_pixels[index] != 0 ||
                             reflected_pixels[index + 1] != 0 || reflected_pixels[index + 2] != 0;
        assert(has_reflection);
        material_resource.edit_state().roughness = 0.9f;
        scene->publish();
        std::vector<std::uint8_t> rough_reflected_pixels;
        assert(executor.capture_rgba8(reflection_plan, scene->snapshot(), options.width,
                   options.height, {0.0f, 0.0f, 0.0f, 1.0f}, rough_reflected_pixels) == NKGPU_OK);
        assert(rough_reflected_pixels != reflected_pixels);

        // A studio light with a panel is reflected by metal (and the view signature sees it); exposure
        // tone-maps the result, and zero exposure leaves the clamped image as it was.
        const auto brightness = [](const std::vector<std::uint8_t> &pixels) {
            std::uint64_t sum = 0;
            for (std::size_t index = 0; index < pixels.size(); index += 4)
                sum += pixels[index] + pixels[index + 1] + pixels[index + 2];
            return sum;
        };
        auto panel_view = reflection_view;
        panel_view.studio_lighting.directions[0] = {0.0f, 0.0f, 1.0f, 0.8f};
        panel_view.studio_lighting.environment = true;
        panel_view.studio_lighting.light_radii = {0.5f, 0.0f, 0.0f};
        const auto &panel_plan = compile_view(panel_view);
        assert(panel_plan.view_signature() != reflection_plan.view_signature());
        std::vector<std::uint8_t> panel_pixels;
        assert(executor.capture_rgba8(panel_plan, scene->snapshot(), options.width,
                   options.height, {0.0f, 0.0f, 0.0f, 1.0f}, panel_pixels) == NKGPU_OK);
        auto point_view = panel_view;
        point_view.studio_lighting.light_radii = {0.0f, 0.0f, 0.0f};
        const auto &point_plan = compile_view(point_view);
        std::vector<std::uint8_t> point_pixels;
        assert(executor.capture_rgba8(point_plan, scene->snapshot(), options.width,
                   options.height, {0.0f, 0.0f, 0.0f, 1.0f}, point_pixels) == NKGPU_OK);
        assert(brightness(panel_pixels) > brightness(point_pixels));
        auto exposed_view = panel_view;
        exposed_view.studio_lighting.exposure = 0.5f;
        const auto &exposed_plan = compile_view(exposed_view);
        assert(exposed_plan.view_signature() != panel_plan.view_signature());
        std::vector<std::uint8_t> exposed_pixels;
        assert(executor.capture_rgba8(exposed_plan, scene->snapshot(), options.width,
                   options.height, {0.0f, 0.0f, 0.0f, 1.0f}, exposed_pixels) == NKGPU_OK);
        assert(brightness(exposed_pixels) < brightness(panel_pixels));
        material_resource.edit_state().metallic = 0.0f;
        material_resource.edit_state().roughness = 0.0f;
        scene->publish();

        const auto make_map = [&](std::array<std::byte, 4> rgba) {
            const auto map_image = scene->reserve_image_id();
            auto &map_resource = scene->image_store().create(map_image);
            map_resource.width = map_resource.height = 1;
            map_resource.format = nkscene::ImageFormat::RGBA8;
            map_resource.data.assign(rgba.begin(), rgba.end());
            const auto map_texture = scene->reserve_texture_id();
            scene->texture_store().create(map_texture).image = map_image;
            return map_texture;
        };
        const auto metal_rough_map = make_map({std::byte{255}, std::byte{48},
                                                std::byte{255}, std::byte{255}});
        const auto normal_map = make_map({std::byte{255}, std::byte{128},
                                          std::byte{128}, std::byte{255}});
        const auto occlusion_map = make_map({std::byte{24}, std::byte{24},
                                             std::byte{24}, std::byte{255}});
        const auto emissive_map = make_map({std::byte{0}, std::byte{255},
                                            std::byte{0}, std::byte{255}});
        material_resource.edit_state().roughness = 0.7f;
        material_resource.edit_state().metallic = 0.3f;
        material_resource.edit_state().emissive = {0.25f, 0.25f, 0.25f};
        scene->publish();
        const auto capture_maps = [&] {
            std::vector<std::uint8_t> pixels;
            assert(executor.capture_rgba8(studio_plan, scene->snapshot(), options.width,
                       options.height, {0.0f, 0.0f, 0.0f, 1.0f}, pixels) == NKGPU_OK);
            return pixels;
        };
        auto previous_map_pixels = capture_maps();
        const auto check_map = [&](nkscene::TextureId map, nkscene::TextureId nkscene::MaterialState::*slot) {
            material_resource.edit_state().*slot = map;
            scene->publish();
            const auto pixels = capture_maps();
            assert(pixels != previous_map_pixels);
            previous_map_pixels = pixels;
        };
        check_map(metal_rough_map, &nkscene::MaterialState::metallic_roughness_texture);
        check_map(normal_map, &nkscene::MaterialState::normal_texture);
        check_map(occlusion_map, &nkscene::MaterialState::occlusion_texture);
        check_map(emissive_map, &nkscene::MaterialState::emissive_texture);
        const auto occlusion_image = scene->texture_store().find(occlusion_map)->image;
        scene->image_store().create(occlusion_image).data = {
            std::byte{255}, std::byte{255}, std::byte{255}, std::byte{255}};
        scene->publish();
        assert(capture_maps() != previous_map_pixels);

        // Emissive color and RGBA8 texels are decoded before multiplication.
        const auto half_red_map = make_map({std::byte{128}, std::byte{0},
                                             std::byte{0}, std::byte{255}});
        auto dark_view = reflection_view;
        dark_view.studio_lighting.ambient_sky = {0.0f, 0.0f, 0.0f, 0.0f};
        dark_view.studio_lighting.ambient_ground = {0.0f, 0.0f, 0.0f, 0.0f};
        const auto &dark_plan = compile_view(dark_view);
        material_resource.edit_state().base_color = {0.0f, 0.0f, 0.0f, 1.0f};
        material_resource.edit_state().emissive = {0.5f, 0.0f, 0.0f};
        material_resource.edit_state().emissive_texture = half_red_map;
        scene->publish();
        std::vector<std::uint8_t> linear_pixels;
        assert(executor.capture_rgba8(dark_plan, scene->snapshot(), options.width,
                   options.height, {0.0f, 0.0f, 0.0f, 1.0f}, linear_pixels) == NKGPU_OK);
        const auto srgb_decode = [](float value) {
            return value <= 0.04045f ? value / 12.92f
                                     : std::pow((value + 0.055f) / 1.055f, 2.4f);
        };
        const auto srgb_encode = [](float value) {
            return value <= 0.0031308f ? value * 12.92f
                                       : 1.055f * std::pow(value, 1.0f / 2.4f) - 0.055f;
        };
        const auto expected_red = static_cast<int>(std::round(
            srgb_encode(srgb_decode(0.5f) * srgb_decode(128.0f / 255.0f)) * 255.0f));
        const auto red_pixel = linear_pixels[(48 * options.width + 24) * 4];
        assert(std::abs(static_cast<int>(red_pixel) - expected_red) <= 2);
        material_resource.edit_state().metallic_roughness_texture = {};
        material_resource.edit_state().normal_texture = {};
        material_resource.edit_state().occlusion_texture = {};
        material_resource.edit_state().emissive_texture = {};
        material_resource.edit_state().metallic = 0.0f;
        material_resource.edit_state().roughness = 0.0f;
        material_resource.edit_state().emissive = {};
        material_resource.edit_state().base_color = {0.2f, 0.7f, 1.0f, 1.0f};
        scene->publish();

        nkscene::PickResult picked;
        assert(executor.pick_pixel(plan, scene->snapshot(), options.width, options.height,
                                  16, options.height / 2, &picked) == NKGPU_OK);
        assert(picked.node == node);
        assert(picked.source == nkscene::EntityId{42});
        assert(picked.subelement.value == 42);
        assert(executor.pick_pixel(plan, scene->snapshot(), options.width, options.height,
                                  112, options.height / 2, &picked) == NKGPU_OK);
        assert(picked.node == second_node);
        assert(picked.source == nkscene::EntityId{84});
        assert(picked.subelement.value == 42);
        nkscene::PickResult miss;
        assert(executor.pick_pixel(plan, scene->snapshot(), options.width, options.height, 0, 0,
                                  &miss) == NKGPU_OK);
        assert(!miss.node.valid());

        std::shared_ptr<nkscene::GpuPickRequest> stale_request;
        assert(executor.begin_pick_pixel(plan, scene->snapshot(), options.width, options.height,
                                         16, options.height / 2, stale_request) == NKGPU_OK);
        nkscene::SceneView changed_view;
        changed_view.include_invisible = true;
        const auto changed_plan = nkscene::compile(scene->snapshot(), changed_view);
        nkscene::PickResult stale_result;
        nkgpu_result stale_error = NKGPU_OK;
        const auto stale_state = executor.poll_pick_pixel(
            *stale_request, changed_plan, scene->snapshot(), &stale_result, &stale_error);
        assert(stale_state == NKS_RENDER_PICK_STALE);
        assert(stale_error == NKGPU_OK);

        std::shared_ptr<nkscene::GpuPickRequest> async_request;
        assert(executor.begin_pick_pixel(plan, scene->snapshot(), options.width, options.height,
                                         16, options.height / 2, async_request) == NKGPU_OK);
        nkscene::PickResult async_picked;
        nkgpu_result async_error = NKGPU_OK;
        std::uint32_t async_state = NKS_RENDER_PICK_PENDING;
        for (int attempt = 0; attempt < 100 && async_state == NKS_RENDER_PICK_PENDING;
             ++attempt) {
            async_state = executor.poll_pick_pixel(
                *async_request, plan, scene->snapshot(), &async_picked, &async_error);
            if (async_state == NKS_RENDER_PICK_PENDING)
                std::this_thread::yield();
        }
        assert(async_state == NKS_RENDER_PICK_READY);
        assert(async_error == NKGPU_OK);
        assert(async_picked.node == node);
        assert(async_picked.source == nkscene::EntityId{42});
        assert(async_picked.subelement.value == 42);
        assert(std::abs(async_picked.worldPosition.x + 0.7421875f) < 0.05f);
        assert(std::abs(async_picked.worldPosition.z) < 0.001f);
        assert(std::abs(async_picked.depth - 0.5f) < 0.01f);

        nkscene::LocalTransform transform;
        transform.matrix[12] = 0.25f;
        Transaction move(scene);
        move.add_transform(node, transform);
        assert(scene->commit(move, changes) == NKS_OK);
        move.close();
        const auto moved_snapshot = scene->snapshot();
        const auto update = nkscene::update(plan, moved_snapshot, changes, view);
        assert(!update.plan_rebuilt);

        std::shared_ptr<nkscene::GpuPickRequest> moved_request;
        assert(executor.begin_pick_pixel(plan, moved_snapshot, options.width, options.height, 80,
                                         options.height / 2, moved_request) == NKGPU_OK);
        nkscene::PickResult moved_picked;
        nkgpu_result moved_error = NKGPU_OK;
        std::uint32_t moved_state = NKS_RENDER_PICK_PENDING;
        for (int attempt = 0; attempt < 100 && moved_state == NKS_RENDER_PICK_PENDING;
             ++attempt) {
            moved_state = executor.poll_pick_pixel(*moved_request, plan, moved_snapshot,
                                                    &moved_picked, &moved_error);
            if (moved_state == NKS_RENDER_PICK_PENDING)
                std::this_thread::yield();
        }
        assert(moved_state == NKS_RENDER_PICK_READY);
        assert(moved_error == NKGPU_OK);
        assert(moved_picked.node == node);
        assert(moved_picked.source == nkscene::EntityId{42});

        stats = executor.execute(plan, scene->snapshot());
        assert(stats.result == NKGPU_OK);
        assert(stats.geometry_resources_created == 0);
        assert(stats.geometry_resources_updated == 0);
        assert(stats.instance_records_updated == 0);
        assert(stats.draw_calls == 1);

        Transaction change_source(scene);
        change_source.add_source_entity(second_node, nkscene::EntityId{142});
        assert(scene->commit(change_source, changes) == NKS_OK);
        change_source.close();
        const auto source_snapshot = scene->snapshot();
        const auto source_update = nkscene::update(plan, source_snapshot, changes, view);
        assert(!source_update.plan_rebuilt);
        assert(source_update.patched_instances == 0);
        stats = executor.execute(plan, source_snapshot);
        assert(stats.result == NKGPU_OK);
        assert(stats.geometry_resources_created == 0);
        assert(stats.geometry_resources_updated == 0);
        assert(stats.instance_records_updated == 0);
        assert(executor.pick_pixel(plan, source_snapshot, options.width, options.height,
                                  112, options.height / 2, &picked) == NKGPU_OK);
        assert(picked.node == second_node);
        assert(picked.source == nkscene::EntityId{142});

        Transaction hide_second(scene);
        hide_second.add_visibility(second_node, false);
        assert(scene->commit(hide_second, changes) == NKS_OK);
        hide_second.close();
        const auto hidden_snapshot = scene->snapshot();
        const auto hidden_update = nkscene::update(plan, hidden_snapshot, changes, view);
        assert(!hidden_update.plan_rebuilt);
        stats = executor.execute(plan, hidden_snapshot);
        assert(stats.result == NKGPU_OK);
        assert(stats.full_rebuilds == 0);
        assert(stats.batches_inspected == 1);
        assert(stats.batch_instances_inspected == 1);
        assert(stats.commands_patched == 1);
        assert(stats.commands == 1);

        Transaction show_second(scene);
        show_second.add_visibility(second_node, true);
        assert(scene->commit(show_second, changes) == NKS_OK);
        show_second.close();
        const auto restored_snapshot = scene->snapshot();
        const auto restored_update = nkscene::update(plan, restored_snapshot, changes, view);
        assert(!restored_update.plan_rebuilt);
        stats = executor.execute(plan, restored_snapshot);
        assert(stats.result == NKGPU_OK);
        assert(stats.full_rebuilds == 0);
        assert(stats.batches_inspected == 1);
        assert(stats.batch_instances_inspected == 2);
        assert(stats.commands_patched == 1);
        assert(stats.commands == 2);

        // Both visible instances share one batch and must use a single persistent upload.
        Transaction move_pair(scene);
        nkscene::LocalTransform pair_transform;
        pair_transform.matrix[12] = 0.1f;
        move_pair.add_transform(node, pair_transform);
        pair_transform.matrix[12] = -0.1f;
        move_pair.add_transform(second_node, pair_transform);
        assert(scene->commit(move_pair, changes) == NKS_OK);
        move_pair.close();
        const auto pair_snapshot = scene->snapshot();
        nkscene::update(plan, pair_snapshot, changes, view);
        stats = executor.execute(plan, pair_snapshot);
        assert(stats.result == NKGPU_OK);
        assert(stats.instance_records_updated == 2);
        assert(stats.instance_buffer_updates == 1);
        stats = executor.execute(plan, pair_snapshot);
        assert(stats.instance_records_updated == 0 && stats.instance_buffer_updates == 0);

        const auto alternate_material = scene->reserve_material_id();
        scene->material_store().create(alternate_material);
        Transaction change_instance_material(scene);
        change_instance_material.add_material(node, alternate_material);
        assert(scene->commit(change_instance_material, changes) == NKS_OK);
        change_instance_material.close();
        const auto rematerialized_snapshot = scene->snapshot();
        const auto rematerialized_update =
            nkscene::update(plan, rematerialized_snapshot, changes, view);
        assert(!rematerialized_update.plan_rebuilt);
        stats = executor.execute(plan, rematerialized_snapshot);
        assert(stats.result == NKGPU_OK);
        assert(stats.full_rebuilds == 0);
        assert(stats.batches_inspected == 2);
        assert(stats.batch_instances_inspected == 2);
        assert(stats.commands_patched == 1);
        assert(stats.commands == 2);

        Transaction restore_instance_material(scene);
        restore_instance_material.add_material(node, material);
        assert(scene->commit(restore_instance_material, changes) == NKS_OK);
        restore_instance_material.close();
        const auto restored_material_snapshot = scene->snapshot();
        const auto restored_material_update =
            nkscene::update(plan, restored_material_snapshot, changes, view);
        assert(!restored_material_update.plan_rebuilt);
        stats = executor.execute(plan, restored_material_snapshot);
        assert(stats.result == NKGPU_OK);
        assert(stats.full_rebuilds == 0);
        assert(stats.batches_inspected == 2);
        assert(stats.batch_instances_inspected == 2);
        assert(stats.commands_patched == 1);
        assert(stats.commands == 2);

        auto &updated_material = scene->material_store().create(material);
        updated_material.edit_state().base_color = {1.0f, 0.3f, 0.2f, 1.0f};
        scene->publish();
        stats = executor.execute(plan, scene->snapshot());
        assert(stats.result == NKGPU_OK);
        assert(stats.material_resources_updated == 1);

        auto &non_indexed_geometry = scene->geometry_store().create(geometry);
        non_indexed_geometry.edit_payload().indices.clear();
        scene->publish();
        stats = executor.execute(plan, scene->snapshot());
        assert(stats.result == NKGPU_OK);
        assert(stats.geometry_resources_created == 0);
        assert(stats.geometry_resources_updated == 1);
        assert(stats.draw_calls == 1);

        auto &indexed_geometry = scene->geometry_store().create(geometry);
        indexed_geometry.edit_payload().indices = {0, 1, 2};
        scene->publish();
        stats = executor.execute(plan, scene->snapshot());
        assert(stats.result == NKGPU_OK);
        assert(stats.geometry_resources_created == 0);
        assert(stats.geometry_resources_updated == 1);
        assert(stats.draw_calls == 1);

        const auto vertices = indexed_geometry.payload->vertices;
        const auto unused_geometry = scene->reserve_geometry_id();
        auto &unused_resource = scene->geometry_store().create(unused_geometry);
        unused_resource.edit_payload().vertices = vertices;
        unused_resource.edit_payload().indices = {0, 1, 2};
        scene->publish();
        stats = executor.execute(plan, scene->snapshot());
        assert(stats.result == NKGPU_OK);
        assert(stats.geometry_resources_created == 1);
        assert(stats.geometry_resources_updated == 0);
        assert(stats.draw_calls == 1);

        assert(scene->geometry_store().destroy(unused_geometry));
        scene->publish();
        stats = executor.execute(plan, scene->snapshot());
        assert(stats.result == NKGPU_OK);
        assert(stats.geometry_resources_created == 0);
        assert(stats.geometry_resources_updated == 0);
        assert(stats.draw_calls == 1);

        auto &recreated_geometry = scene->geometry_store().create(unused_geometry);
        recreated_geometry.edit_payload().vertices = vertices;
        recreated_geometry.edit_payload().indices.clear();
        scene->publish();
        stats = executor.execute(plan, scene->snapshot());
        assert(stats.result == NKGPU_OK);
        assert(stats.geometry_resources_created == 1);
        assert(stats.geometry_resources_updated == 0);
        assert(stats.draw_calls == 1);

        // A fresh plan reconciles all resources, including unchanged meshes.
        // Their prepared surface/picking buffers must survive this cache hit.
        const auto unchanged_snapshot = scene->snapshot();
        auto recompiled_plan = nkscene::compile(unchanged_snapshot, view);
        stats = executor.execute(recompiled_plan, unchanged_snapshot);
        assert(stats.result == NKGPU_OK);
        assert(stats.full_rebuilds == 1);
        assert(stats.geometry_resources_created == 0);
        assert(stats.geometry_resources_updated == 0);
        assert(stats.draw_calls == 1);
        std::vector<std::uint8_t> cached_pixels;
        assert(executor.capture_rgba8(recompiled_plan, unchanged_snapshot,
                                     options.width, options.height,
                                     {0.0f, 0.0f, 0.0f, 1.0f}, cached_pixels) == NKGPU_OK);
        assert(cached_pixels.size() == static_cast<std::size_t>(options.width) * options.height * 4);
        nkscene::PickResult cached_pick;
        assert(executor.pick_pixel(recompiled_plan, unchanged_snapshot,
                                   options.width, options.height, 80, options.height / 2,
                                   &cached_pick) == NKGPU_OK);
        assert(cached_pick.node == node);
        assert(cached_pick.source == nkscene::EntityId{42});
        assert(cached_pick.subelement.value == 42);
        // Restore the original plan before checking its bounded delta history.
        stats = executor.execute(plan, unchanged_snapshot);
        assert(stats.result == NKGPU_OK);

        for (std::size_t iteration = 0; iteration < 70; ++iteration) {
            nkscene::LocalTransform lagged_transform;
            lagged_transform.matrix[12] = 0.25f + static_cast<float>(iteration) * 0.01f;
            Transaction lagged_move(scene);
            lagged_move.add_transform(node, lagged_transform);
            lagged_transform.matrix[12] = -lagged_transform.matrix[12];
            lagged_move.add_transform(second_node, lagged_transform);
            assert(scene->commit(lagged_move, changes) == NKS_OK);
            lagged_move.close();
            const auto lagged_update = nkscene::update(plan, scene->snapshot(), changes, view);
            assert(!lagged_update.plan_rebuilt);
        }
        stats = executor.execute(plan, scene->snapshot());
        assert(stats.result == NKGPU_OK);
        assert(stats.full_rebuilds == 1);
        assert(stats.instance_records_updated == 2);
        assert(stats.instance_buffer_updates == 1);
        assert(stats.draw_calls == 1);
    }

    {
        auto scene = std::make_shared<Scene>();
        const auto geometry = scene->reserve_geometry_id();
        auto &geometry_resource = scene->geometry_store().create(geometry);
        geometry_resource.edit_payload().vertices = {
            {{{-0.6f, -0.6f, 0.0f}}},
            {{{0.6f, -0.6f, 0.0f}}},
            {{{0.0f, 0.6f, 0.0f}}}};
        geometry_resource.edit_payload().indices = {0, 1, 2};
        geometry_resource.edit_subelements().ranges.push_back({0, 1, 7});
        const auto material = scene->reserve_material_id();
        auto &material_resource = scene->material_store().create(material);
        material_resource.edit_state().base_color = {0.8f, 0.8f, 0.8f, 1.0f};

        Transaction create(scene);
        const auto node = scene->reserve_node_id();
        create.add_create(node);
        ChangeSet changes;
        assert(scene->commit(create, changes) == NKS_OK);
        create.close();
        Transaction configure(scene);
        configure.add_geometry(node, geometry);
        configure.add_material(node, material);
        assert(scene->commit(configure, changes) == NKS_OK);
        configure.close();

        nkscene::SceneView view;
        view.clip_planes.push_back({{{1.0f, 0.0f, 0.0f}}, 0.0f, true});
        auto plan = nkscene::compile(scene->snapshot(), view);
        assert(plan.clip_planes().size() == 1);
        assert(plan.visible_items() == 1);
        assert(plan.culled_items() == 0);

        nkscene::NativeKitGpuExecutor executor(renderer);
        const auto stats = executor.execute(plan, scene->snapshot());
        assert(stats.result == NKGPU_OK);
        assert(stats.draw_calls == 1);

        nkscene::PickResult clipped;
        assert(executor.pick_pixel(plan, scene->snapshot(), options.width, options.height,
                                  48, options.height / 2, &clipped) == NKGPU_OK);
        assert(!clipped.node.valid());

        nkscene::PickResult visible;
        assert(executor.pick_pixel(plan, scene->snapshot(), options.width, options.height,
                                  80, options.height / 2, &visible) == NKGPU_OK);
        assert(visible.node == node);
        assert(visible.subelement.value == 7);

        // An existing pick buffer must refresh after display-only geometry updates.
        auto &moving_geometry = scene->geometry_store().create(geometry);
        const auto original_vertices = moving_geometry.payload->vertices;
        moving_geometry.edit_payload().indices = {0, 0, 0};
        scene->publish();
        assert(executor.execute(plan, scene->snapshot()).result == NKGPU_OK);
        std::vector<std::uint8_t> degenerate_pixels;
        assert(executor.capture_rgba8(plan, scene->snapshot(), options.width, options.height,
                                     {0.0f, 0.0f, 0.0f, 1.0f}, degenerate_pixels) == NKGPU_OK);
        const auto center_pixel = (options.height / 2 * options.width + 80) * 4;
        assert(degenerate_pixels[center_pixel] == 0 && degenerate_pixels[center_pixel + 1] == 0 &&
               degenerate_pixels[center_pixel + 2] == 0);
        moving_geometry.edit_payload().indices = {0, 1, 2};
        for (auto &vertex : moving_geometry.edit_payload().vertices)
            vertex.position[0] += 3.0f;
        scene->publish();
        assert(executor.execute(plan, scene->snapshot()).result == NKGPU_OK);
        assert(executor.pick_pixel(plan, scene->snapshot(), options.width, options.height,
                                  80, options.height / 2, &visible) == NKGPU_OK);
        assert(!visible.node.valid());
        moving_geometry.edit_payload().vertices = original_vertices;
        moving_geometry.edit_payload().indices.clear();
        scene->publish();
        assert(executor.execute(plan, scene->snapshot()).result == NKGPU_OK);
        assert(executor.pick_pixel(plan, scene->snapshot(), options.width, options.height,
                                  80, options.height / 2, &visible) == NKGPU_OK);
        assert(visible.node == node);
    }

    {
        auto scene = std::make_shared<Scene>();
        const auto geometry = scene->reserve_geometry_id();
        auto &mesh = scene->geometry_store().create(geometry);
        mesh.edit_payload().vertices = {{{-0.65f, -0.65f, 0.0f}},
                                        {{0.65f, -0.65f, 0.0f}},
                                        {{0.0f, 0.65f, 0.0f}}};
        mesh.bounds = {{-0.65f, -0.65f, -0.01f}, {0.65f, 0.65f, 0.01f}, true};
        const auto material = scene->reserve_material_id();
        scene->material_store().create(material);
        const auto mesh_node = scene->reserve_node_id();
        Transaction create(scene);
        create.add_create(mesh_node);
        ChangeSet changes;
        assert(scene->commit(create, changes) == NKS_OK);
        create.close();
        Transaction configure(scene);
        configure.add_geometry(mesh_node, geometry);
        configure.add_material(mesh_node, material);
        assert(scene->commit(configure, changes) == NKS_OK);
        configure.close();

        nkscene::NativeKitGpuExecutor executor(renderer);
        nkscene::SceneView authored_view;
        const auto capture = [&](const nkscene::SceneView &view) {
            auto plan = nkscene::compile(scene->snapshot(), view);
            std::vector<std::uint8_t> pixels;
            assert(executor.capture_rgba8(plan, scene->snapshot(), options.width, options.height,
                       {0.0f, 0.0f, 0.0f, 1.0f}, pixels) == NKGPU_OK);
            return pixels;
        };
        const auto attach_light = [&](nkscene::LightType type, std::array<float, 3> color,
                                      float intensity, float range,
                                      nkscene::LocalTransform transform) {
            const auto id = scene->reserve_light_id();
            auto &light = scene->light_store().create(id);
            light.type = type;
            light.color = color;
            light.intensity = intensity;
            light.range = range;
            scene->publish();
            const auto node = scene->reserve_node_id();
            Transaction add(scene);
            add.add_create(node);
            assert(scene->commit(add, changes) == NKS_OK);
            add.close();
            Transaction set(scene);
            set.add_light(node, id);
            set.add_transform(node, transform);
            assert(scene->commit(set, changes) == NKS_OK);
            set.close();
            return std::pair{id, node};
        };
        nkscene::LocalTransform toward_surface;
        toward_surface.matrix[0] = 0.0f;
        toward_surface.matrix[2] = -1.0f;
        toward_surface.matrix[8] = 1.0f;
        toward_surface.matrix[10] = 0.0f;
        const auto red = attach_light(nkscene::LightType::Directional, {1.0f, 0.0f, 0.0f},
                                      0.4f, 10.0f, toward_surface);
        const auto red_pixels = capture(authored_view);
        const auto green = attach_light(nkscene::LightType::Directional, {0.0f, 1.0f, 0.0f},
                                        0.4f, 10.0f, toward_surface);
        const auto two_directional_pixels = capture(authored_view);
        assert(two_directional_pixels != red_pixels);
        (void)red;
        (void)green;

        nkscene::SceneView studio_view;
        studio_view.studio_lighting.enabled = true;
        studio_view.studio_lighting.directions = {{{0.0f, 0.0f, 1.0f, 0.5f},
                                                   {1.0f, 0.0f, 0.0f, 0.0f},
                                                   {0.0f, 1.0f, 0.0f, 0.0f}}};
        const auto studio_before = capture(studio_view);

        nkscene::LocalTransform point_transform;
        point_transform.matrix[14] = 2.0f;
        const auto [point_id, point_node] =
            attach_light(nkscene::LightType::Point, {0.0f, 0.0f, 1.0f},
                         0.8f, 0.5f, point_transform);
        assert(capture(authored_view) == two_directional_pixels);
        scene->light_store().create(point_id).range = 4.0f;
        scene->publish();
        const auto point_pixels = capture(authored_view);
        assert(point_pixels != two_directional_pixels);
        (void)point_node;

        nkscene::LocalTransform spot_transform;
        spot_transform.matrix[0] = 0.0f;
        spot_transform.matrix[2] = 1.0f;
        spot_transform.matrix[8] = -1.0f;
        spot_transform.matrix[10] = 0.0f;
        spot_transform.matrix[14] = 2.0f;
        const auto [spot_id, spot_node] =
            attach_light(nkscene::LightType::Spot, {1.0f, 1.0f, 1.0f},
                         0.8f, 4.0f, spot_transform);
        scene->light_store().create(spot_id).inner_cone_angle = 0.1f;
        scene->light_store().find(spot_id)->outer_cone_angle = 0.5f;
        scene->publish();
        const auto spot_pixels = capture(authored_view);
        assert(spot_pixels != point_pixels);
        spot_transform.matrix[12] = 4.0f;
        Transaction move_spot(scene);
        move_spot.add_transform(spot_node, spot_transform);
        assert(scene->commit(move_spot, changes) == NKS_OK);
        move_spot.close();
        assert(capture(authored_view) == point_pixels);
        assert(capture(studio_view) == studio_before);
    }

    {
        // A receding edge behind a thin face must stay hidden even when its
        // screen-space ribbon has a steep depth slope. Compare whole captures
        // so a few leaking pixels near either endpoint cannot go unnoticed.
        auto scene = std::make_shared<Scene>();
        const auto geometry = scene->reserve_geometry_id();
        auto &resource = scene->geometry_store().create(geometry);
        resource.edit_payload().vertices = {
            {{{-0.8f, -0.8f, 0.0f}}}, {{{0.8f, -0.8f, 0.0f}}},
            {{{0.8f, 0.8f, 0.0f}}}, {{{-0.8f, 0.8f, 0.0f}}}};
        resource.edit_payload().indices = {0, 1, 2, 0, 2, 3};
        const auto material = scene->reserve_material_id();
        auto &state = scene->material_store().create(material).edit_state();
        state.base_color = {1.0f, 1.0f, 1.0f, 1.0f};
        state.emissive = {1.0f, 1.0f, 1.0f};
        const auto node = scene->reserve_node_id();
        Transaction create(scene);
        create.add_create(node);
        ChangeSet changes;
        assert(scene->commit(create, changes) == NKS_OK);
        create.close();
        Transaction configure(scene);
        configure.add_geometry(node, geometry);
        configure.add_material(node, material);
        assert(scene->commit(configure, changes) == NKS_OK);
        configure.close();
        nkscene::NativeKitGpuExecutor executor(renderer);
        const auto capture = [&] {
            scene->publish();
            auto plan = nkscene::compile(scene->snapshot(), nkscene::SceneView{});
            std::vector<std::uint8_t> pixels;
            assert(executor.capture_rgba8(plan, scene->snapshot(), options.width,
                options.height, {0.0f, 0.0f, 0.0f, 1.0f}, pixels) == NKGPU_OK);
            return pixels;
        };
        for (const auto samples : {1u, 4u}) {
            executor.set_sample_count(samples);
            resource.edit_payload().stroke_segments.clear();
            const auto face_only = capture();
            for (const auto length : {0.8f, 0.2f}) {
                resource.edit_payload().stroke_segments = {
                    {{-0.25f, -length / 2, 0.0001f}, {-0.25f, length / 2, 0.3f}, 1},
                    {{0.25f, -length / 2, 0.3f}, {0.25f, length / 2, 0.0001f}, 1}};
                assert(capture() == face_only);
            }
            // Coplanar authored edges still render.
            resource.edit_payload().stroke_segments = {
                {{-0.25f, -0.4f, 0.0f}, {-0.25f, 0.4f, 0.0f}, 1}};
            assert(capture() != face_only);
            // Parallel edges a few pixels behind a sloping face of their own part stay hidden. (Within a pixel's
            // depth change of its own surface an edge counts as on it: app/plans/STROKE_VISIBILITY.md.)
            for (auto &vertex : resource.edit_payload().vertices)
                vertex.position[2] = vertex.position[1] * 0.3f;
            resource.edit_payload().stroke_segments.clear();
            const auto sloped_face = capture();
            for (const auto length : {0.8f, 0.2f}) {
                const auto y = length / 2;
                resource.edit_payload().stroke_segments = {
                    {{-0.25f, -y, -y * 0.3f + 0.05f},
                     {-0.25f, y, y * 0.3f + 0.05f}, 1},
                    {{0.25f, y, y * 0.3f + 0.05f},
                     {0.25f, -y, -y * 0.3f + 0.05f}, 1}};
                assert(capture() == sloped_face);
            }
            resource.edit_payload().stroke_segments = {
                {{0.0f, -0.4f, -0.12f}, {0.0f, 0.4f, 0.12f}, 1}};
            const auto visible_edge = capture();
            // Every interior row of the receding coplanar edge must remain
            // visible, rather than fading out over part of the surface.
            for (std::uint32_t y = 32; y < 64; ++y) {
                bool darkened = false;
                for (std::uint32_t x = 62; x < 66; ++x) {
                    const auto offset = (y * options.width + x) * 4;
                    darkened |= visible_edge[offset] + 10 < sloped_face[offset];
                }
                assert(darkened);
            }
            for (auto &vertex : resource.edit_payload().vertices)
                vertex.position[2] = 0.0f;
        }
    }

    {
        // Transparency: zero opacity draws nothing, partial opacity blends with what lies
        // behind, opaque surfaces still hide translucent ones, and translucent surfaces
        // blend far to near whatever order they were created in.
        struct Quad {
            std::array<float, 3> emissive;
            float alpha;
            float z;
            bool opaque_surface;
            /* Turns the quad about its center, so its edges are not pixel-aligned. */
            float angle = 0.0f;
        };
        struct Capture {
            std::vector<std::uint8_t> pixels;
            /* Whether picking the middle pixel found the first quad created. */
            bool picked_first = false;
        };
        // Renders the quads once for each sample count in `samples`, all through one executor.
        const auto render_samples = [&](const std::vector<Quad> &quads, bool reverse_creation,
                                        std::array<float, 4> clear,
                                        const std::vector<std::uint32_t> &samples, bool outlines = true,
                                        bool grid = false,
                                        const nkscene::RgbaPostProcess &post = {}) -> std::vector<Capture> {
            auto scene = std::make_shared<Scene>();
            const auto geometry = scene->reserve_geometry_id();
            auto &geometry_resource = scene->geometry_store().create(geometry);
            geometry_resource.edit_payload().vertices = {
                {{{-0.5f, -0.5f, 0.0f}}}, {{{0.5f, -0.5f, 0.0f}}},
                {{{0.5f, 0.5f, 0.0f}}}, {{{-0.5f, 0.5f, 0.0f}}}};
            std::array<float, 12> normals{};
            for (std::size_t vertex = 0; vertex < 4; ++vertex)
                normals[vertex * 3 + 2] = 1.0f;
            nkscene::GeometryVertexStream normal_stream;
            normal_stream.semantic = nkscene::VertexSemantic::Normal;
            normal_stream.format = nkscene::VertexFormat::Float32x3;
            normal_stream.stride = sizeof(float) * 3;
            normal_stream.count = 4;
            normal_stream.data.resize(sizeof(normals));
            std::memcpy(normal_stream.data.data(), normals.data(), sizeof(normals));
            geometry_resource.edit_payload().streams = {normal_stream};
            geometry_resource.edit_payload().indices = {0, 1, 2, 0, 2, 3};
            // Outline the quad, so a test can tell whether its edges were drawn.
            const std::array<std::array<float, 3>, 4> corners{
                {{-0.5f, -0.5f, 0.0f}, {0.5f, -0.5f, 0.0f}, {0.5f, 0.5f, 0.0f}, {-0.5f, 0.5f, 0.0f}}};
            for (std::size_t corner = 0; outlines && corner < 4; ++corner)
                geometry_resource.edit_payload().stroke_segments.push_back(
                    {corners[corner], corners[(corner + 1) % 4], 1});

            std::vector<nkscene::NodeId> nodes;
            std::vector<std::size_t> order;
            for (std::size_t index = 0; index < quads.size(); ++index)
                order.push_back(reverse_creation ? quads.size() - 1 - index : index);
            for (const auto index : order) {
                const auto &quad = quads[index];
                const auto material = scene->reserve_material_id();
                auto &resource = scene->material_store().create(material);
                // Emissive only, so lighting cannot change the expected color.
                resource.edit_state().base_color = {0.0f, 0.0f, 0.0f, quad.alpha};
                resource.edit_state().emissive = quad.emissive;
                if (!quad.opaque_surface)
                    resource.edit_state().flags &=
                        ~static_cast<std::uint32_t>(nkscene::MaterialFlags::Opaque);
                Transaction create(scene);
                const auto node = scene->reserve_node_id();
                nodes.push_back(node);
                create.add_create(node);
                ChangeSet changes;
                assert(scene->commit(create, changes) == NKS_OK);
                create.close();
                Transaction configure(scene);
                configure.add_geometry(node, geometry);
                configure.add_material(node, material);
                nkscene::LocalTransform placement;
                placement.matrix[14] = quad.z;
                if (quad.angle != 0.0f) {
                    placement.matrix[0] = std::cos(quad.angle);
                    placement.matrix[1] = std::sin(quad.angle);
                    placement.matrix[4] = -std::sin(quad.angle);
                    placement.matrix[5] = std::cos(quad.angle);
                }
                configure.add_transform(node, placement);
                assert(scene->commit(configure, changes) == NKS_OK);
                configure.close();
            }
            nkscene::SceneView view;
            if (grid) {
                view.workplane_grid.enabled = true;
                view.workplane_grid.eye_spacing = {0.0f, 0.0f, 3.0f, 0.25f};
                view.workplane_grid.forward = {0.0f, 0.0f, -1.0f, 3.0f};
                view.workplane_grid.right = {1.0f, 0.0f, 0.0f, 0.0f};
                view.workplane_grid.up = {0.0f, 1.0f, 0.0f, 0.0f};
            }
            auto plan = nkscene::compile(scene->snapshot(), view);
            nkscene::NativeKitGpuExecutor executor(renderer);
            std::vector<Capture> captures;
            for (const auto count : samples) {
                executor.set_sample_count(count);
                Capture capture;
                assert(executor.capture_rgba8(plan, scene->snapshot(), options.width, options.height,
                           clear, capture.pixels, post) == NKGPU_OK);
                nkscene::PickResult picked;
                capture.picked_first = !nodes.empty() &&
                    executor.pick_pixel(plan, scene->snapshot(), options.width, options.height,
                                        options.width / 2, options.height / 2, &picked) == NKGPU_OK &&
                    picked.node == nodes[0];
                captures.push_back(std::move(capture));
            }
            return captures;
        };
        const auto render_pixels = [&](const std::vector<Quad> &quads, bool reverse_creation,
                                       std::array<float, 4> clear) {
            return render_samples(quads, reverse_creation, clear, {1})[0].pixels;
        };
        const auto render = [&](const std::vector<Quad> &quads,
                                bool reverse_creation) -> std::array<std::uint8_t, 4> {
            const auto pixels = render_pixels(quads, reverse_creation, {0.0f, 0.0f, 0.0f, 1.0f});
            const auto at = (static_cast<std::size_t>(options.height / 2) * options.width +
                             options.width / 2) * 4;
            return {pixels[at], pixels[at + 1], pixels[at + 2], pixels[at + 3]};
        };
        const std::array<float, 3> red{1.0f, 0.0f, 0.0f}, green{0.0f, 1.0f, 0.0f},
            blue{0.0f, 0.0f, 1.0f};

        // Lighting leaves a floor of about 70 in the other channels, so compare against that.
        // Depth convention: the smaller clip z is nearer, so an opaque surface at -0.3 wins.
        const auto near_green = render({{green, 1.0f, -0.3f, true}, {red, 1.0f, 0.3f, true}}, false);
        assert(near_green[1] > 200 && near_green[0] < 100);

        const auto opaque_only = render({{green, 1.0f, 0.3f, true}}, false);
        assert(opaque_only[1] > 200 && opaque_only[0] < 100);
        // A surface with no opacity is invisible, and does not hide what is behind it.
        const auto ghost = render({{green, 1.0f, 0.3f, true}, {red, 0.0f, -0.3f, false}}, false);
        assert(ghost == opaque_only);
        // Half opacity in front blends with what lies behind.
        const auto half = render({{green, 1.0f, 0.3f, true}, {red, 0.5f, -0.3f, false}}, false);
        assert(half[0] > 110 && half[0] < 220 && half[1] > 110 && half[1] < opaque_only[1]);
        // Translucent color over the empty background fades toward the clear color.
        const auto over_black = render({{red, 0.5f, 0.0f, false}}, false);
        assert(over_black[0] > 90 && over_black[0] < 200 && over_black[1] < 60);
        // An opaque surface in front hides a translucent one behind it.
        const auto hidden = render({{green, 1.0f, -0.3f, true}, {red, 0.5f, 0.3f, false}}, false);
        assert(hidden[1] > 200 && hidden[0] < 100);

        // Two translucent surfaces blend far to near, whatever order they were created in.
        const std::vector<Quad> red_in_front{{red, 0.5f, -0.3f, false}, {blue, 0.5f, 0.3f, false}};
        const std::vector<Quad> blue_in_front{{red, 0.5f, 0.3f, false}, {blue, 0.5f, -0.3f, false}};
        const auto red_front = render(red_in_front, false);
        const auto blue_front = render(blue_in_front, false);
        assert(red_front[0] > red_front[2] && blue_front[2] > blue_front[0]);
        assert(render(red_in_front, true) == red_front);
        assert(render(blue_in_front, true) == blue_front);

        // A surface with no alpha shows nothing, its edge strokes included: on a light
        // background the image matches an empty scene, while a visible quad differs.
        const std::array<float, 4> light{0.9f, 0.9f, 0.9f, 1.0f};
        const auto empty_scene = render_pixels({}, false, light);
        assert(render_pixels({{red, 0.0f, 0.0f, false}}, false, light) == empty_scene);
        assert(render_pixels({{red, 1.0f, 0.0f, true}}, false, light) != empty_scene);

        // A surface drawn from an index buffer does not stop its own outline from drawing: the
        // outline's pipeline is not indexed, and a stale index buffer left bound would make the
        // GPU layer reject it.
        assert(render_pixels({{red, 1.0f, 0.0f, true}}, false, light) !=
               render_samples({{red, 1.0f, 0.0f, true}}, false, light, {1}, false)[0].pixels);

        // Multisampling. A capture is single-sample until a count is asked for, and the count
        // is clamped to what the GPU can render and resolve.
        nkscene::NativeKitGpuExecutor probe(renderer);
        const auto max_samples = probe.max_sample_count();
        assert(max_samples >= 1 && probe.sample_count() == 1);
        assert(probe.set_sample_count(1) == 1 && probe.set_sample_count(0) == 1);
        if (max_samples >= 2) {
            for (const std::uint32_t asked : {2u, 3u, 4u, 5u, 1000u}) {
                const auto got = probe.set_sample_count(asked);
                assert(got >= 2 && got <= asked && got <= max_samples && (got & (got - 1)) == 0);
            }
            const auto partial = [](const std::vector<std::uint8_t> &pixels) {
                std::size_t count = 0;
                for (std::size_t at = 3; at < pixels.size(); at += 4)
                    if (pixels[at] > 8 && pixels[at] < 247)
                        ++count;
                return count;
            };
            const auto middle = [&](const std::vector<std::uint8_t> &pixels) {
                const auto at = (static_cast<std::size_t>(options.height / 2) * options.width +
                                 options.width / 2) * 4;
                return std::array<std::uint8_t, 4>{pixels[at], pixels[at + 1], pixels[at + 2],
                                                   pixels[at + 3]};
            };
            // A tilted opaque quad on a transparent background, with its outline off so the only
            // edges are the geometry's own. Changing the count while running rebuilds the
            // targets and pipelines, and returning to one sample reproduces the first image.
            const std::array<float, 4> transparent{0.0f, 0.0f, 0.0f, 0.0f};
            const std::vector<Quad> tilted{{red, 1.0f, 0.0f, true, 0.35f}};
            const auto runs = render_samples(tilted, false, transparent, {1, 4, 1, 2, 4}, false);
            assert(partial(runs[0].pixels) == 0);
            assert(partial(runs[1].pixels) > 8);
            assert(runs[2].pixels == runs[0].pixels);
            assert(partial(runs[3].pixels) > 4);
            assert(runs[4].pixels == runs[1].pixels);
            // The interior is untouched, and an edge pixel never has a channel above its alpha
            // because the resolve of a transparent background is premultiplied.
            assert(middle(runs[1].pixels) == middle(runs[0].pixels));
            for (std::size_t at = 0; at + 3 < runs[1].pixels.size(); at += 4)
                assert(runs[1].pixels[at] <= runs[1].pixels[at + 3] + 2 &&
                       runs[1].pixels[at + 1] <= runs[1].pixels[at + 3] + 2 &&
                       runs[1].pixels[at + 2] <= runs[1].pixels[at + 3] + 2);
            // Picking is exact with multisampling on, since it never resolves.
            assert(runs[0].picked_first && runs[1].picked_first && runs[3].picked_first);

            // A translucent surface over an opaque one blends the same in its interior.
            const std::vector<Quad> layered{{green, 1.0f, 0.3f, true, 0.35f},
                                            {red, 0.5f, -0.3f, false, 0.35f}};
            const auto blended = render_samples(layered, false, transparent, {1, 4}, false);
            const auto plain = middle(blended[0].pixels), smooth = middle(blended[1].pixels);
            for (std::size_t channel = 0; channel < 4; ++channel)
                assert(std::abs(int(plain[channel]) - int(smooth[channel])) <= 2);

            // The workplane grid and the outlines share the multisampled pass, and post-processing
            // reads the resolved image.
            render_samples(tilted, false, light, {4}, true, true);
            nkscene::RgbaPostProcess dim;
            dim.gain = 0.5f;
            const auto undimmed = render_samples(tilted, false, light, {4}, true)[0];
            const auto dimmed = render_samples(tilted, false, light, {4}, true, false, dim)[0];
            assert(middle(dimmed.pixels)[0] + 20 < middle(undimmed.pixels)[0]);
        }
    }

cleanup:
    if (renderer.id)
        nkgpu_renderer_destroy(renderer);
    if (surface_created)
        nkgpu_surface_destroy(surface);
    if (window_created)
        nk_window_destroy(window);
    nk_shutdown();
    return result;
}
