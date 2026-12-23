// Merged surface, edge and picking draws against separate ones: the same pixels, ids and depths from fewer GPU calls.
#include "nativekit.h"
#include "nativekit_scene_render.hpp"
#include "nativekit_window.h"
#include "scene_internal.hpp"

#include <array>
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <memory>
#include <thread>
#include <vector>

using namespace nkscene;

namespace {

constexpr unsigned columns = 12, rows = 8, side = 192;

struct Images {
    std::vector<std::uint8_t> color;
    std::vector<std::uint32_t> ids, faces;
    std::vector<float> depth;

    bool operator==(const Images &) const = default;
};

struct Rig {
    std::shared_ptr<Scene> scene = std::make_shared<Scene>();
    std::vector<GeometryId> geometries;
    std::vector<MaterialId> materials;
    std::vector<NodeId> nodes;
    SceneView view;

    // A curved patch with edges: enough triangles for a coarser level, and a different shape for every seed.
    // `soup` leaves out the indices, as exporters do for small parts.
    void shape(GeometryResource &mesh, unsigned seed, unsigned cells, bool soup = false) {
        auto &payload = mesh.edit_payload();
        payload.vertices.clear();
        payload.indices.clear();
        const float bend = 0.002f * static_cast<float>(seed % 7);
        for (unsigned y = 0; y <= cells; ++y)
            for (unsigned x = 0; x <= cells; ++x) {
                const float u = 0.2f * x / cells - 0.1f, v = 0.2f * y / cells - 0.1f;
                payload.vertices.push_back({{{u, v, bend * (u * u + v * v) + 0.0001f * seed}}});
            }
        for (unsigned y = 0; y < cells; ++y)
            for (unsigned x = 0; x < cells; ++x) {
                const auto a = y * (cells + 1) + x, b = a + 1, c = a + cells + 1, d = c + 1;
                payload.indices.insert(payload.indices.end(), {a, b, d, a, d, c});
            }
        const auto corner = [&](unsigned x, unsigned y) { return payload.vertices[y * (cells + 1) + x].position; };
        // Without a face an edge asks the depth shown; with one, which face a pixel shows.
        const std::array<std::int32_t, 2> faces{seed % 4 ? 0 : -1, -1};
        payload.stroke_segments.clear();
        for (unsigned i = 0; i < cells; ++i) {
            payload.stroke_segments.push_back({corner(i, 0), corner(i + 1, 0), 0, 0, faces});
            payload.stroke_segments.push_back({corner(0, i), corner(0, i + 1), 0, 0, faces});
        }
        payload.stroke_segments.push_back({corner(0, 0), corner(cells, cells), 0, 0, faces});
        const auto triangles = static_cast<std::uint32_t>(payload.indices.size() / 3);
        mesh.edit_subelements().ranges = {{0, triangles / 2, 0}, {triangles / 2, triangles - triangles / 2, 1}};
        if (soup) {
            std::vector<GeometryVertex> vertices;
            for (const auto index : payload.indices) vertices.push_back(payload.vertices[index]);
            payload.vertices = std::move(vertices);
            payload.indices.clear();
        }
        mesh.bounds = {{-0.1f, -0.1f, 0}, {0.1f, 0.1f, 0.1f}, true};
    }

    void add(Transaction &create, GeometryId geometry, MaterialId material, float x, float y, float z, bool mirrored,
             bool turned = false) {
        const auto node = scene->reserve_node_id();
        create.add_create(node);
        create.add_geometry(node, geometry);
        create.add_material(node, material);
        LocalTransform transform;
        if (mirrored) transform.matrix[0] = -1;
        // Turned away, only a double-sided material shows it.
        if (turned) transform.matrix[0] = transform.matrix[10] = -1;
        transform.matrix[12] = x;
        transform.matrix[13] = y;
        transform.matrix[14] = z;
        create.add_transform(node, transform);
        nodes.push_back(node);
    }

    Rig() {
        for (unsigned i = 0; i < 5; ++i) {
            materials.push_back(scene->reserve_material_id());
            auto &state = scene->material_store().create(materials.back()).edit_state();
            state.base_color = {0.2f + 0.15f * i, 0.9f - 0.15f * i, 0.3f, 1};
            // Dark enough for the other edge colour.
            if (i == 2) state.base_color = {0.1f, 0.05f, 0.1f, 1};
            if (i == 3) state.flags |= static_cast<std::uint32_t>(MaterialFlags::DoubleSided);
            if (i == 4) { state.alpha_mode = AlphaMode::Blend; state.opacity = 0.5f; }
        }
        Transaction create(scene);
        for (unsigned i = 0; i < columns * rows; ++i) {
            geometries.push_back(scene->reserve_geometry_id());
            shape(scene->geometry_store().create(geometries.back()), i, i % 4 == 1 ? 1 : i % 3 ? 4 + i % 5 : 20,
                  i % 8 == 1);
            const float x = -0.9f + 1.8f * (i % columns) / (columns - 1), y = -0.85f + 1.7f * (i / columns) / (rows - 1);
            // Runs of one material, broken now and then by another.
            const auto material = materials[i % 17 == 16 ? 4 : i / 20 % 4];
            add(create, geometries.back(), material, x, y, 0.01f * (i % 3), i % 5 == 4, i % 6 == 2);
            // The same shape in the same place in another material: only draw order decides which one shows.
            if (i % 9 == 0) add(create, geometries.back(), materials[(i / 20 + 1) % 4], x, y, 0.01f * (i % 3), false);
            // Another instance of a shape already drawn.
            if (i % 7 == 0) add(create, geometries.front(), material, x + 0.03f, y - 0.05f, 0.1f, false);
        }
        ChangeSet changes;
        assert(scene->commit(create, changes) == NKS_OK);
        create.close();
        view.camera.enabled = true;
        view.studio_lighting.edges_on_dark = {0.9f, 0.9f, 0.8f};
        view.studio_lighting.edge_contrast_luminance = 0.05f;
    }
};

std::uint64_t draw_calls(nkgpu_renderer renderer) {
    nkgpu_renderer_stats stats{};
    stats.struct_size = sizeof(stats);
    assert(nkgpu_renderer_get_stats(renderer, &stats) == NKGPU_OK);
    return stats.draw_calls;
}

void check(nkgpu_renderer renderer, bool supported) {
    Rig rig;
    NativeKitGpuExecutor separate(renderer), merged(renderer);
    separate.set_surface_multi_draw(false);
    merged.set_surface_multi_draw(true);
    // Both follow one plan through its edits, as a viewport does.
    auto plan = compile(rig.scene->snapshot(), rig.view);
    struct Calls { std::uint64_t color = 0, picks = 0; } separate_calls, merged_calls;
    const auto capture = [&](NativeKitGpuExecutor &executor, Calls &calls) {
        Images images;
        const auto &snapshot = rig.scene->snapshot();
        const auto before = draw_calls(renderer);
        assert(executor.capture_rgba8(plan, snapshot, side, side, {0, 0, 0, 0}, images.color) == NKGPU_OK);
        const auto between = draw_calls(renderer);
        assert(executor.capture_pick_ids(plan, snapshot, side, side, images.ids, &images.faces) == NKGPU_OK);
        calls = {between - before, draw_calls(renderer) - between};
        assert(executor.capture_depth(plan, snapshot, side, side, images.depth) == NKGPU_OK);
        return images;
    };
    Images last;
    const auto compare = [&](const char *what) {
        refresh(plan, rig.scene->snapshot(), rig.view);
        const auto expected = capture(separate, separate_calls);
        const auto actual = capture(merged, merged_calls);
        if (actual != expected)
            std::fprintf(stderr, "merged draws differ: %s:%s%s%s\n", what, actual.color != expected.color ? " color" : "",
                         actual.ids != expected.ids || actual.faces != expected.faces ? " picks" : "",
                         actual.depth != expected.depth ? " depth" : "");
        assert(actual == expected);
        const bool fewer = supported ? merged_calls.color < separate_calls.color && merged_calls.picks < separate_calls.picks
                                     : merged_calls.color == separate_calls.color && merged_calls.picks == separate_calls.picks;
        if (!fewer)
            std::fprintf(stderr, "%s: color %llu to %llu calls, picks %llu to %llu\n", what,
                         static_cast<unsigned long long>(separate_calls.color),
                         static_cast<unsigned long long>(merged_calls.color),
                         static_cast<unsigned long long>(separate_calls.picks),
                         static_cast<unsigned long long>(merged_calls.picks));
        assert(fewer);
        const bool changed = expected.color != last.color;
        last = expected;
        return changed;
    };

    for (const auto samples : {1u, 4u}) {
        separate.set_sample_count(samples);
        merged.set_sample_count(samples);
        assert(compare("first frame"));
        assert(!compare("same frame again"));
        for (int step = 1; step < 12; ++step) {
            // Turning and zooming change the culled set and the coarser levels in use.
            const float angle = 0.13f * step, zoom = 0.5f + 0.25f * step;
            auto &m = rig.view.camera.view_projection;
            m = {};
            m[0] = zoom * std::cos(angle); m[1] = zoom * std::sin(angle);
            m[4] = -m[1]; m[5] = m[0]; m[10] = 0.5f; m[15] = 1;
            m[12] = 0.1f * step;
            assert(compare("camera"));
        }
        rig.view.camera.view_projection = {1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0.5f, 0, 0, 0, 0, 1};
        compare("camera reset");
    }

    Transaction edit(rig.scene);
    LocalTransform moved;
    moved.matrix[12] = 0.4f;
    moved.matrix[14] = -0.3f;
    edit.add_transform(rig.nodes[20], moved);
    edit.add_material(rig.nodes[31], rig.materials[2]);
    ChangeSet changes;
    assert(rig.scene->commit(edit, changes) == NKS_OK);
    edit.close();
    assert(compare("moved node and new material"));

    rig.shape(*rig.scene->geometry_store().find(rig.geometries[30]), 90, 9);
    rig.scene->publish();
    compare("edited geometry");

    rig.scene->material_store().find(rig.materials[1])->edit_state().base_color = {0.9f, 0.1f, 0.1f, 1};
    rig.scene->publish();
    assert(compare("edited material"));

    for (unsigned i = 0; i < rig.nodes.size(); i += 3) rig.view.set_visibility_override(rig.nodes[i], false);
    assert(compare("hidden nodes"));
    for (unsigned i = 0; i < rig.nodes.size(); i += 3) rig.view.set_visibility_override(rig.nodes[i], true);
    assert(compare("shown nodes"));

    rig.view.clip_planes.push_back({{{1, 0, 0}}, 0.1f, true});
    assert(compare("section"));
    rig.view.clip_planes.clear();
    assert(compare("section removed"));

    rig.view.full_detail = true;
    compare("full detail");
    rig.view.full_detail = false;

    // Ambient occlusion reads the visible-surface buffer everywhere, not only under edges.
    rig.view.studio_lighting.enabled = true;
    rig.view.studio_lighting.surface_detail = {0.2f, 1.0f, 0.02f, 0};
    assert(compare("ambient occlusion"));
    rig.view.studio_lighting.enabled = false;

    // A wall in front hides the first instance of a shape drawn twice, so its edges start at the second.
    Transaction cover(rig.scene);
    const auto wall = rig.scene->reserve_geometry_id();
    auto &wall_mesh = rig.scene->geometry_store().create(wall);
    wall_mesh.edit_payload().vertices = {{{{-3, -1.5f, 0}}}, {{{0.5f, -1.5f, 0}}}, {{{0.5f, 2, 0}}}};
    wall_mesh.bounds = {{-3, -1.5f, 0}, {0.5f, 2, 0}, true};
    rig.add(cover, wall, rig.materials[1], 0, 0, -1, false);
    rig.add(cover, rig.geometries[3], rig.materials[0], 0.75f, -0.3f, -0.5f, false);
    assert(rig.scene->commit(cover, changes) == NKS_OK);
    cover.close();
    assert(compare("hidden leading instance"));

    // Turned on late, it works with the buffers that are already there.
    separate.set_surface_multi_draw(true);
    refresh(plan, rig.scene->snapshot(), rig.view);
    Calls late_calls;
    assert(capture(separate, late_calls) == capture(merged, merged_calls));
    assert(!supported || late_calls.color < separate_calls.color);
    separate.set_surface_multi_draw(false);
    compare("turned off again");
}

} // namespace

int main() {
    nk_init_options init{};
    init.struct_size = sizeof(init);
    init.api_version = NK_API_VERSION;
    assert(nk_init(&init) == NK_OK);
    nk_window_options options{};
    options.struct_size = sizeof(options);
    options.width = options.height = side;
    options.title = "Merged draws";
    nk_window window{};
    nk_surface surface{};
    nkgpu_renderer renderer{};
    assert(nk_window_create(&options, &window) == NK_OK);
    assert(nkgpu_surface_create(window, side, side, &surface) == NKGPU_OK);
    bool ready = false;
    for (int i = 0; i < 5000 && !ready; ++i) {
        nk_event event{};
        event.struct_size = sizeof(event);
        assert(nk_poll_event(&event) == NK_OK);
        ready = event.kind == NK_EVENT_SURFACE_READY && event.source == surface;
        nk_event_release(&event);
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    assert(ready && nkgpu_renderer_create(surface, &renderer) == NKGPU_OK);
    nkgpu_renderer_stats before{}, after{};
    before.struct_size = after.struct_size = sizeof(before);
    assert(nkgpu_renderer_get_stats(renderer, &before) == NKGPU_OK);
    const bool supported = nkgpu_supports_multi_draw_indexed_indirect(renderer);
    std::printf("multi-draw %s\n", supported ? "supported" : "unsupported: checking the fallback");
    check(renderer, supported);
    assert(nkgpu_renderer_get_stats(renderer, &after) == NKGPU_OK);
    assert(before.buffers_live == after.buffers_live);
    assert(nkgpu_renderer_destroy(renderer) == NKGPU_OK);
    assert(nkgpu_surface_destroy(surface) == NKGPU_OK);
    assert(nk_window_destroy(window) == NK_OK);
    nk_shutdown();
}
