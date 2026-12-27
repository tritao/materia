// A view in motion may leave out parts the last images did not show: the same picture without them, a part coming
// into view at most a few images late, and nothing left out at rest or where the answer is uncertain.
#include "nativekit.h"
#include "nativekit_scene_render.hpp"
#include "nativekit_window.h"
#include "render_thread.h"
#include "scene_internal.hpp"

#include <cassert>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <memory>
#include <thread>
#include <vector>

using namespace nkscene;

namespace {

constexpr unsigned side = 80, hidden_parts = 40;
// Images until parts never seen are left out, and until ones that were are.
constexpr unsigned answered = 4, forgotten = 20;

struct Rig {
    std::shared_ptr<Scene> scene = std::make_shared<Scene>();
    MaterialId solid, other, glass;
    GeometryId wall, part;
    std::vector<NodeId> nodes;
    SceneView view;

    /* A square of `cells` by `cells` quads. */
    GeometryId grid(float half, unsigned cells) {
        const auto id = scene->reserve_geometry_id();
        auto &mesh = scene->geometry_store().create(id);
        auto &payload = mesh.edit_payload();
        for (unsigned y = 0; y <= cells; ++y)
            for (unsigned x = 0; x <= cells; ++x)
                payload.vertices.push_back({{{half * (2.f * x / cells - 1), half * (2.f * y / cells - 1), 0}}});
        for (unsigned y = 0; y < cells; ++y)
            for (unsigned x = 0; x < cells; ++x) {
                const auto a = y * (cells + 1) + x, b = a + cells + 1;
                payload.indices.insert(payload.indices.end(), {a, a + 1, b + 1, a, b + 1, b});
            }
        mesh.edit_subelements().ranges = {{0, 2 * cells * cells, 0}};
        mesh.bounds = {{-half, -half, 0}, {half, half, 0}, true};
        return id;
    }

    GeometryId square(float half) {
        const auto id = scene->reserve_geometry_id();
        auto &mesh = scene->geometry_store().create(id);
        auto &payload = mesh.edit_payload();
        payload.vertices = {{{{-half, -half, 0}}}, {{{half, -half, 0}}}, {{{half, half, 0}}}, {{{-half, half, 0}}}};
        payload.indices = {0, 1, 2, 0, 2, 3};
        for (unsigned i = 0; i < 4; ++i)
            payload.stroke_segments.push_back({payload.vertices[i].position, payload.vertices[(i + 1) % 4].position, 0, 0, {0, -1}});
        mesh.edit_subelements().ranges = {{0, 2, 0}};
        mesh.bounds = {{-half, -half, 0}, {half, half, 0}, true};
        return id;
    }

    NodeId add(Transaction &edit, GeometryId geometry, MaterialId material, float x, float y, float z) {
        const auto node = scene->reserve_node_id();
        edit.add_create(node);
        edit.add_geometry(node, geometry);
        edit.add_material(node, material);
        LocalTransform transform;
        transform.matrix[12] = x;
        transform.matrix[13] = y;
        transform.matrix[14] = z;
        edit.add_transform(node, transform);
        nodes.push_back(node);
        return node;
    }

    void commit(Transaction &edit) {
        ChangeSet changes;
        assert(scene->commit(edit, changes) == NKS_OK);
        edit.close();
    }

    Rig() {
        for (auto *material : {&solid, &other, &glass}) {
            *material = scene->reserve_material_id();
            auto &state = scene->material_store().create(*material).edit_state();
            state.flags |= static_cast<std::uint32_t>(MaterialFlags::DoubleSided);
            state.base_color = material == &solid ? std::array{0.8f, 0.3f, 0.2f, 1.f} : std::array{0.2f, 0.5f, 0.8f, 1.f};
            if (material == &glass) { state.alpha_mode = AlphaMode::Blend; state.opacity = 0.5f; }
        }
        wall = square(0.5f);
        part = square(0.05f);
        Transaction create(scene);
        add(create, wall, solid, 0, 0, -1);
        // Instances of one shape, seen and hidden in turn, so a draw has gaps in the middle.
        for (unsigned i = 0; i < hidden_parts; ++i) {
            add(create, part, i % 2 ? solid : other, -0.4f + 0.02f * i, 0.3f - 0.015f * i, 0);
            if (i % 8 == 0) add(create, part, i % 16 ? solid : other, -0.8f + 0.04f * i, 0.8f, 0);
        }
        add(create, wall, glass, 0, -0.9f, -1);
        for (unsigned i = 0; i < 4; ++i) add(create, part, other, -0.3f + 0.2f * i, -0.8f, 0);
        // Reaches past the view's edge without covering a pixel yet.
        add(create, part, other, 1.045f, -0.3f, 0);
        // The same on the other side, but too detailed to draw on a guess.
        add(create, grid(0.05f, 20), other, -1.0495f, -0.3f, 0);
        // Outside the view until the camera turns to it.
        add(create, square(0.07f), other, 1.6f, 0.6f, 0);
        commit(create);
        view.camera.enabled = true;
        view.camera.view_projection = {1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0.5f, 0, 0, 0, 0, 1};
    }
};

void check(nkgpu_renderer renderer, bool merge, bool by_default) {
    Rig rig;
    NativeKitGpuExecutor full(renderer), few(renderer);
    for (auto *executor : {&full, &few}) executor->set_surface_multi_draw(merge);
    full.set_skip_hidden(false);
    if (!by_default) few.set_skip_hidden(true);
    auto plan = compile(rig.scene->snapshot(), rig.view);
    // The images until `few` shows what `full` does: 1 when the first one is right.
    const auto images_until_right = [&] {
        for (unsigned image = 1; image <= answered + 1; ++image) {
            refresh(plan, rig.scene->snapshot(), rig.view);
            std::vector<std::uint8_t> expected, actual;
            assert(full.capture_rgba8(plan, rig.scene->snapshot(), side, side, {0, 0, 0, 0}, expected) == NKGPU_OK);
            assert(few.capture_rgba8(plan, rig.scene->snapshot(), side, side, {0, 0, 0, 0}, actual) == NKGPU_OK);
            if (actual == expected) return image;
        }
        return answered + 2;
    };
    const auto settle = [&](unsigned images = answered) {
        for (unsigned i = 0; i < images; ++i) assert(images_until_right() == 1);
    };

    for (const auto samples : {1u, 4u}) {
        full.set_sample_count(samples);
        few.set_sample_count(samples);
        rig.view.camera_moving = true;
        settle();

        // Showing no pixel says nothing about a part that is partly outside the view.
        auto &m = rig.view.camera.view_projection;
        m[12] = -0.1f;
        assert(images_until_right() == 1);
        m[12] = 0;
        settle();

        m[12] = 0.1f;
        const auto strip = images_until_right();
        assert(strip > 1 && strip <= answered);
        m[12] = 0;
        settle();

        // The part outside the view was never tested, so it is there in the first image that reaches it.
        m[12] = -0.9f;
        assert(images_until_right() == 1);
        m[12] = 0;
        settle();

        // At rest every part is drawn, whatever was hidden before.
        rig.view.camera_moving = false;
        assert(images_until_right() == 1);
        rig.view.camera_moving = true;
        settle();

        // Pulling the wall aside shows what it hid, a few images late at most. Late at all means it was left out.
        const auto wall = rig.nodes.front();
        rig.view.set_visibility_override(wall, false);
        const auto late = images_until_right();
        std::printf("%s draws, %u samples: revealed in image %u\n", merge ? "merged" : "separate", samples, late);
        assert(late > 1 && late <= answered);
        // Hidden again, they are drawn for a while yet, then left out as before.
        rig.view.set_visibility_override(wall, true);
        settle(forgotten);
        rig.view.set_visibility_override(wall, false);
        assert(images_until_right() > 1);
        rig.view.set_visibility_override(wall, true);
        settle(forgotten);
        rig.view.set_visibility_override(wall, false);
        rig.view.camera_moving = false;
        assert(images_until_right() == 1);
        rig.view.set_visibility_override(wall, true);
        rig.view.camera_moving = true;
        settle();

        // A cut opens the wall in the same image.
        rig.view.clip_planes.push_back({{{0, 0, 1}}, 0.5f, true});
        assert(images_until_right() == 1);
        rig.view.clip_planes.clear();
        settle();

        // An edit can make a pick id name another part.
        Transaction edit(rig.scene);
        rig.add(edit, rig.part, rig.solid, 0.7f, 0.1f * samples, 0);
        rig.commit(edit);
        assert(images_until_right() == 1);
        settle();
    }
}

/* Moving the camera costs camera work alone: nothing uploads, and draws change only for parts that cross the view's
   edge. A picture that is right but rebuilt each frame looks the same, so only these counts show it. */
void check_camera_cost(nkgpu_renderer renderer) {
    Rig rig;
    NativeKitGpuExecutor executor(renderer);
    rig.view.camera_moving = true;
    const auto snapshot = rig.scene->snapshot();
    auto plan = compile(snapshot, rig.view);
    assert(executor.execute(plan, snapshot).result == NKGPU_OK);
    unsigned still = 0, crossings = 0;
    for (unsigned image = 0; image < 60; ++image) {
        // Over to the part that starts outside the view, and back.
        rig.view.camera.view_projection[12] = -0.02f * (image < 30 ? image : 60 - image);
        const auto update = refresh(plan, snapshot, rig.view);
        const auto stats = executor.execute(plan, snapshot);
        assert(stats.result == NKGPU_OK);
        assert(!update.plan_rebuilt && !update.geometry_rebuilt && !update.rebuilt_batches);
        assert(!stats.full_rebuilds && !stats.geometry_resources_created && !stats.geometry_resources_updated &&
               !stats.material_resources_created && !stats.material_resources_updated);
        assert(stats.batches_inspected <= update.patched_culling && stats.commands_patched <= update.patched_culling);
        if (!update.patched_culling)
            assert(!stats.instance_buffers_created && !stats.instance_records_updated &&
                   !stats.instance_buffer_updates && !stats.batch_instances_inspected);
        ++(update.patched_culling ? crossings : still);
    }
    std::printf("camera moved: %u images changed no draw, %u had parts cross the edge\n", still, crossings);
    assert(still && crossings);
}

} // namespace

int main() {
    nk_init_options init{};
    init.struct_size = sizeof(init);
    init.api_version = NK_API_VERSION;
    init.render_thread = nkscene_test_render_thread();
    assert(nk_init(&init) == NK_OK);
    nk_window_options options{};
    options.struct_size = sizeof(options);
    options.width = options.height = side;
    options.title = "Skip hidden parts";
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
    check_camera_cost(renderer);
    check(renderer, false, true);
    check(renderer, true, true);
    // What the application asks for goes before the environment.
    assert(setenv("NK_SCENE_SKIP_HIDDEN", "0", 1) == 0);
    check(renderer, false, false);
    assert(nkgpu_renderer_destroy(renderer) == NKGPU_OK);
    assert(nkgpu_surface_destroy(surface) == NKGPU_OK);
    assert(nk_window_destroy(window) == NK_OK);
    nk_shutdown();
}
