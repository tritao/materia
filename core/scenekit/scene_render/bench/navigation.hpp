#pragma once

#include "visibility.hpp"
#include "prepass.hpp"
#include <cmath>
#include <filesystem>
#include <fstream>
#include <chrono>

namespace nkscene::bench {

// Repeated Pataias T2, in metres. The site is centred between four houses.
// Target the north-east one of those four. Keep all copies in the same plan.
template<class Edit, class Memory>
inline bool navigate(NativeKitGpuExecutor &executor, RenderPlan &plan, const SceneSnapshot &snapshot,
                     SceneView &view, const std::filesystem::path &directory, float dx, float dy,
                     float span, float depth, unsigned width, unsigned height, Edit edit, Memory memory) {
    std::ofstream out(directory / "navigation.csv");
    out << "frame,phase,step,total,visible,culled,candidates,patched,rebuilt_batches,plan_rebuilt,refresh_ms,capture_ms,hidden_strokes,empty_groups,hidden_surfaces,gpu_visibility,visibility_bytes,prepass_test,prepass_rejected,covered_tiles,prepass_cpu_ms,buffer_bytes\n";
    const auto total = plan.visible_items();
    const float cx = dx * .5f, cy = dy * .5f;
    const float aspect = float(width) / height;
    auto &camera = view.camera;
    std::vector<uint8_t> pixels;
    int frame = 0;
    const auto capture = [&](const char *phase, int step, bool save) {
        using Clock = std::chrono::steady_clock;
        const auto start = Clock::now();
        if (!edit(frame + 1)) return false;
        const auto update = refresh(plan, snapshot, view);
        const auto ready = Clock::now();
        if (!plan.visible_items() || plan.visible_items() + plan.culled_items() != total ||
            executor.capture_rgba8(plan, snapshot, width, height, {.9f,.93f,.96f,1}, pixels) != NKGPU_OK ||
            pixels.size() != width * height * 4) return false;
        const auto end = Clock::now();
        auto *visibility = Visibility::active;
        auto *prepass = Prepass::active;
        out << ++frame << ',' << phase << ',' << step << ',' << total << ',' << plan.visible_items() << ','
            << plan.culled_items() << ',' << update.culling_candidates << ',' << update.patched_culling << ','
            << update.rebuilt_batches << ',' << update.plan_rebuilt << ','
            << std::chrono::duration<double,std::milli>(ready-start).count() << ','
            << std::chrono::duration<double,std::milli>(end-ready).count() << ','
            << (visibility ? visibility->rejected : 0) << ',' << (visibility ? visibility->empty_groups : 0)
            << ',' << (visibility ? visibility->hidden_surfaces : 0) << ','
            << (visibility && visibility->gpu && visibility->enabled) << ','
            << (visibility && visibility->enabled && !visibility->gpu ? visibility->words.size()*sizeof(uint32_t) : 0)
            << ',' << (prepass && prepass->enabled) << ',' << (prepass ? prepass->rejected : 0)
            << ',' << (prepass ? prepass->covered : 0) << ',' << (prepass ? prepass->elapsed : 0)
            << ',' << memory() << std::endl;
        if (prepass && !view.camera.orthographic && !prepass->audit(directory, frame)) return false;
        if (std::getenv("NKSCENE_REPEAT_OCCLUSION")) {
            const auto name = std::to_string(frame) + ".rgba";
            std::ofstream raw(directory / name, std::ios::binary);
            raw.write(reinterpret_cast<const char *>(pixels.data()), pixels.size());
            if (!raw.flush()) return false;
        }
        if (save) {
            std::ofstream file(directory / (std::string(phase) + ".ppm"), std::ios::binary);
            file << "P6\n" << width << " " << height << "\n255\n";
            for (size_t i = 0; i < pixels.size(); i += 4)
                file.write(reinterpret_cast<const char *>(pixels.data()+i), 3);
            if (!file) return false;
        }
        return bool(out);
    };
    if (!capture("cold", 0, true)) return false;
    for (int i = 1; i <= 4; ++i)
        if (!capture("site", i, false)) return false;

    constexpr int steps = 12;
    const auto ortho = [&](float x, float y, float z, float w, float angle, float tilt, float range) {
        const float c = std::cos(angle), s = std::sin(angle);
        const float a = 2/w, b = aspect*a, f = 1/range;
        const float h = std::sqrt(1-tilt*tilt);
        camera.orthographic = true;
        camera.view_direction = {s*h,-c*h,tilt};
        camera.position = {x+s*h*range,y-c*h*range,z+tilt*range};
        camera.view_projection = {a*c,-b*s*tilt,-f*s*h,0, a*s,b*c*tilt,f*c*h,0, 0,b*h,-f*tilt,0,
            -a*(c*x+s*y), b*(tilt*(s*x-c*y)-h*z), f*(h*(s*x-c*y)+tilt*z),1};
    };
    for (int i = 1; i <= steps; ++i) {
        const float t = float(i)/steps;
        ortho(t*cx,t*cy,0,span/0.95f * std::pow(0.95f*dx/span,t),0,.8f,depth);
        if (!capture("zoom", i, i == steps)) return false;
    }
    for (int i = 1; i <= steps; ++i) {
        ortho(cx,cy,0,dx,i*.24f,.8f,depth);
        if (!capture("orbit", i, i == steps)) return false;
    }

    // Repeat the same eye-level pan with two far planes. The shorter range is
    // diagnostic only. It can remove geometry visible through an opening.
    std::vector<std::vector<uint8_t>> room(steps);
    std::ofstream differences(directory / "room_comparison.csv");
    differences << "step,pixels,changed_rgb,changed_over_8\n";
    for (bool local : {false,true}) {
        for (int i = 1; i <= steps; ++i) {
            const float angle = .86f + (i-6.5f)*.055f;
            const float c = std::cos(angle), s = std::sin(angle);
            const float x = cx-2.9f, y = cy-.25f, z = -.35f;
            const float near = .05f, far = local ? 9.f : depth;
            const float a = 1.65f/aspect, b = 1.65f;
            const float k = (far+near)/(far-near), d = s*x+c*y;
            camera.orthographic = false;
            camera.position = {x,y,z};
            camera.view_direction = {-s,-c,0};
            camera.view_projection = {a*c,0,k*s,s, -a*s,0,k*c,c, 0,b,0,0,
                -a*(c*x-s*y),-b*z,-k*d-2*near*far/(far-near),-d};
            if (!capture(local ? "room_short" : "room", i, i == steps)) return false;
            if (!local) {
                room[i-1] = pixels;
                continue;
            }
            size_t changed = 0, substantial = 0;
            for (size_t p = 0; p < pixels.size(); p += 4) {
                int delta = 0;
                for (int channel = 0; channel < 3; ++channel)
                    delta = std::max(delta, std::abs(int(pixels[p+channel])-room[i-1][p+channel]));
                changed += delta > 0;
                substantial += delta > 8;
            }
            differences << i << ',' << width*height << ',' << changed << ',' << substantial << '\n';
        }
    }
    if (!differences.flush()) return false;

    // Aim at a tall, narrow section of the 153 mm exterior core. Work from
    // world bounds because a fixed coordinate may land inside a window.
    float best = 1.f, target_x = 0, target_y = 0;
    for (const auto &node : snapshot.nodes()) {
        const auto &lo = node.bounds.minimum, &hi = node.bounds.maximum;
        if (!node.bounds.valid || hi[2]-lo[2] < 2.f ||
            hi[0]-lo[0] < .025f || hi[0]-lo[0] > .1f ||
            std::abs(hi[1]-lo[1]-.153f) > .012f) continue;
        const float x = (lo[0]+hi[0])*.5f, y = (lo[1]+hi[1])*.5f;
        const float distance = std::hypot(x-(cx-2.6f), y-(cy-3.f));
        if (distance < best) {
            best = distance;
            target_x = x;
            target_y = y;
        }
    }
    if (best == 1.f) {
        std::fprintf(stderr, "No south wall stud found in the navigation fixture.\n");
        return false;
    }
    for (int i = 1; i <= steps; ++i) {
        ortho(target_x,target_y,-.6f,1.5f-i*.095f,.3f,.94f,.22f);
        if (!capture("detail", i, i == steps)) return false;
    }
    return true;
}
} // namespace nkscene::bench
