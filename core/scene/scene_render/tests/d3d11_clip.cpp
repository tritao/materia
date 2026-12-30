#include "nativekit_scene_render.hpp"
#include "scene_internal.hpp"
#include <cmath>
#include <cstdio>
#include <cstdlib>

using namespace nkscene;

namespace {
constexpr unsigned side = 96;

void check(bool ok, const char *message) {
    if (!ok) {
        std::fprintf(stderr, "D3D11 clip regression: %s\n", message);
        std::exit(EXIT_FAILURE);
    }
}

void gpu_check(nkgpu_result result, const char *operation) {
    if (result != NKGPU_OK) {
        std::fprintf(stderr, "%s failed (%d): %s\n", operation, int(result), nkgpu_last_error());
        std::exit(EXIT_FAILURE);
    }
}

void exercise(nkgpu_renderer renderer, bool perspective, unsigned samples) {
    std::fprintf(stderr, "D3D11 %s %ux\n", perspective ? "perspective" : "orthographic", samples);
    // Scene clip z is in [-w,w]. Both cameras look down -Z with near=1 and far=3.
    // The top quad has negative clip z but is INSIDE. Its reflection is before the
    // near plane. Keep both in one draw so CPU bounds culling can't decide the test.
    SceneView view;
    view.camera.enabled = true;
    view.camera.orthographic = !perspective;
    if (perspective)
        view.camera.view_projection = {1,0,0,0, 0,1,0,0, 0,0,-2,-1, 0,0,-3,0};
    else
        view.camera.view_projection = {1,0,0,0, 0,1,0,0, 0,0,-1,0, 0,0,-2,1};
    auto scene = std::make_shared<Scene>();
    const auto geometry = scene->reserve_geometry_id();
    const auto material = scene->reserve_material_id();
    const auto node = scene->reserve_node_id();
    auto &mesh = scene->geometry_store().create(geometry);
    mesh.bounds = {{{-1,-1,-2}}, {{1,1,-.9f}}, true};
    auto point = [perspective](float x, float y, float depth) {
        const float w = perspective ? depth : 1.f;
        return std::array<float,3>{x*w, y*w, -depth};
    };
    constexpr float depth = 1.25f;
    auto &payload = mesh.edit_payload();
    for (float sign : {1.f, -1.f}) {
        const float d = sign > 0 ? depth : .9f;
        const float y = sign * .5f;
        const auto a = point(-.75f,y-.3f,d), b = point(.75f,y-.3f,d);
        const auto c = point(.75f,y+.3f,d), e = point(-.75f,y+.3f,d);
        for (auto p : {a,b,c,a,c,e}) payload.vertices.push_back({p});
    }
    auto &state = scene->material_store().create(material).edit_state();
    state.flags |= static_cast<std::uint32_t>(MaterialFlags::DoubleSided);
    ChangeSet changes;
    Transaction create(scene);
    create.add_create(node);
    check(scene->commit(create, changes) == NKS_OK, "create node");
    create.close();
    Transaction attach(scene);
    attach.add_geometry(node, geometry);
    attach.add_material(node, material);
    check(scene->commit(attach, changes) == NKS_OK, "attach mesh");
    attach.close();

    NativeKitGpuExecutor gpu(renderer);
    check(gpu.set_sample_count(samples) == samples, "requested sample count unavailable");
    auto capture = [&](RgbaPostProcess post = {}) {
        scene->publish();
        const auto plan = compile(scene->snapshot(), view);
        std::vector<std::uint8_t> pixels;
        gpu_check(gpu.capture_rgba8(plan, scene->snapshot(), side, side, {0,0,0,0}, pixels, post), "capture");
        check(pixels.size() == side*side*4, "unexpected RGBA size");
        return pixels;
    };
    const auto plain = capture();
    check(plain[(24*side+48)*4+3] == 255, "negative clip-z surface missing");
    check(plain[(71*side+48)*4+3] == 0, "before-near surface visible");
    RgbaPostProcess post;
    post.gain = .75f;
    const auto processed = capture(post);
    check(processed[(24*side+48)*4+3] == 255 && processed[(71*side+48)*4+3] == 0,
          "postprocessing flipped the viewport");

    // The coplanar line at row 24 must show; row 32 lies behind the same surface.
    // An upside-down surface lookup reveals the latter, a flipped composite moves both.
    auto &edges = mesh.edit_payload().stroke_segments;
    edges.push_back({point(-.4f,.5f,depth), point(.4f,.5f,depth), 0});
    edges.push_back({point(-.4f,1.f/3,2), point(.4f,1.f/3,2), 0});
    const auto edged = capture();
    auto changed = [&](unsigned row) {
        for (unsigned y = row-2; y <= row+2; ++y)
            for (unsigned x = 36; x < 60; ++x)
                for (unsigned c = 0; c < 4; ++c) {
                    const auto i = (y*side+x)*4+c;
                    if (std::abs(int(plain[i])-int(edged[i])) > 8) return true;
                }
        return false;
    };
    check(changed(24), "coplanar stroke missing");
    check(!changed(32), "occluded stroke leaked through surface");
    check(!changed(72), "stroke mirrored across viewport");

    const auto plan = compile(scene->snapshot(), view);
    std::vector<float> depths;
    gpu_check(gpu.capture_depth(plan, scene->snapshot(), side, side, depths), "depth capture");
    const auto expected = perspective ? .3f : .125f;
    check(depths.size() == side*side && std::abs(depths[24*side+48] - expected) < 1e-4f &&
          depths[71*side+48] == 1.f, "depth readback disagrees with projection");
    PickResult hit;
    gpu_check(gpu.pick_pixel(plan, scene->snapshot(), side, side, 48, 24, &hit), "pick surface");
    check(hit.node == node && std::abs(hit.worldPosition.z + depth) < 1e-4f &&
          hit.worldPosition.y > 0, "pick does not match visible surface");
    gpu_check(gpu.pick_pixel(plan, scene->snapshot(), side, side, 48, 71, &hit), "pick background");
    check(!hit.node.valid(), "picked clipped surface");
}
} // namespace

int main() {
    nkgpu_renderer renderer{};
    gpu_check(nkgpu_renderer_create_headless_for_api(NK_GRAPHICS_D3D11, &renderer), "create headless renderer");
    for (bool perspective : {true, false})
        for (unsigned samples : {1u, 4u}) exercise(renderer, perspective, samples);
    gpu_check(nkgpu_renderer_destroy(renderer), "destroy renderer");
}
