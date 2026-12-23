#pragma once

// Optional desktop benchmark. Only reads the published source snapshot.
// Captures read pixels back synchronously so the timer includes GPU completion.
#include "scene_internal.hpp"
#include "display_detail.hpp"
#include "indirect.hpp"
#include "navigation.hpp"
#include "resident.hpp"
#include "gather.hpp"
#include "visibility.hpp"
#include <atomic>
#include <chrono>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <iomanip>

namespace nkscene::bench {
using Clock = std::chrono::steady_clock;
constexpr unsigned width = 960, height = 720;
inline double ms(Clock::time_point start) {
    return std::chrono::duration<double, std::milli>(Clock::now() - start).count();
}

inline bool run(nkgpu_renderer renderer, const RenderPlan &source, const SceneSnapshot &snapshot,
                int copies, const std::filesystem::path &directory, std::ofstream &csv, bool tiles = false, bool indirect = false, bool occlusion = false) {
    const auto stats = [renderer] {
        nkgpu_renderer_stats s{};
        s.struct_size = sizeof(s);
        if (nkgpu_renderer_get_stats(renderer, &s) != NKGPU_OK) s.failed_allocations = UINT64_MAX;
        return s;
    };
    const auto baseline = stats();
    if (baseline.failed_allocations == UINT64_MAX) return false;
    auto start = Clock::now();
    auto scene = std::make_shared<Scene>();
    // Keep source resource ids, sharing immutable geometry across all placements.
    for (const auto &g : snapshot.geometries()) {
        auto &copy = scene->geometry_store().create(g.id);
        copy.bounds = g.bounds;
        copy.payload = g.payload;
        copy.subelements = g.subelements;
    }
    for (const auto &m : snapshot.materials())
        scene->material_store().create(m.id).state = m.state;
    for (const auto &i : snapshot.images()) scene->image_store().create(i.id) = i;
    for (const auto &t : snapshot.textures()) scene->texture_store().create(t.id) = t;
    for (const auto &s : snapshot.samplers()) scene->sampler_store().create(s.id) = s;

    std::vector<RenderItem> parts;
    Bounds bounds{};
    std::uint64_t triangles = 0;
    for (const auto &item : source.items()) {
        if (has_render_flag(item.flags, RenderFlags::Hidden)) continue;
        const auto *mesh = snapshot.find_geometry(item.geometry);
        if (!mesh || !mesh->payload->element_count()) continue;
        const auto box = render_internal::transformed_bounds(
            mesh->bounds, source.transforms()[item.transformIndex].transform);
        if (!box.valid) return false;
        if (!bounds.valid) bounds = box;
        for (int axis = 0; axis < 3; ++axis) {
            bounds.minimum[axis] = std::min(bounds.minimum[axis], box.minimum[axis]);
            bounds.maximum[axis] = std::max(bounds.maximum[axis], box.maximum[axis]);
        }
        triangles += mesh->payload->element_count() / 3;
        parts.push_back(item);
    }
    if (parts.empty()) return false;
    const int columns = copies == 10 ? 5 : copies == 100 ? 10 : 1;
    const int rows = copies / columns;
    const float dx = (bounds.maximum[0] - bounds.minimum[0]) * 1.25f;
    const float dy = (bounds.maximum[1] - bounds.minimum[1]) * 1.25f;
    const float dz = bounds.maximum[2] - bounds.minimum[2];
    if (!(dx > 0 && dy > 0)) return false;
    std::fprintf(stderr, "Repeat %d: %zu parts, %llu triangles per copy, pitch %.3f x %.3f, height %.3f\n",
                 copies, parts.size(), (unsigned long long)triangles, dx, dy, dz);
    const bool edit_route = std::getenv("NKSCENE_REPEAT_EDITS") && std::getenv("NKSCENE_REPEAT_NAVIGATION");
    float largest = -1.f;
    NodeId edited;
    LocalTransform rest;
    ChangeSet changes;
    {
        Transaction create(scene);
        for (int i = 0; i < copies; ++i) {
            for (const auto &item : parts) {
                auto pose = source.transforms()[item.transformIndex].transform;
                for (int axis = 0; axis < 3; ++axis)
                    pose.matrix[12 + axis] -= (bounds.maximum[axis] + bounds.minimum[axis]) * .5f;
                pose.matrix[12] += (i % columns - .5f * (columns - 1)) * dx;
                pose.matrix[13] += (i / columns - .5f * (rows - 1)) * dy;
                auto node = scene->reserve_node_id();
                create.add_create(node);
                create.add_geometry(node, item.geometry);
                create.add_material(node, item.material);
                create.add_transform(node, pose);
                if (!edited.valid()) { edited = node; rest = pose; }
                if (edit_route && i == 0) {
                    const auto box = render_internal::transformed_bounds(snapshot.find_geometry(item.geometry)->bounds, pose);
                    const auto area = (box.maximum[0]-box.minimum[0]) * (box.maximum[1]-box.minimum[1]);
                    if (area > largest) { largest = area; edited = node; rest = pose; }
                }
            }
        }
        if (scene->commit(create, changes) != NKS_OK) return false;
        create.close();
    }

    // Orthographic, Z up. Fit the full site, preserving scale on both axes.
    SceneView view;
    auto &camera = view.camera;
    camera.enabled = camera.orthographic = camera.has_view_pose = true;
    camera.view_direction = {0, -.6f, .8f};
    const float span = std::max(columns * dx, (rows * dy * .8f + dz * .6f) * width / height);
    const float x = 1.90f / span, y = x * width / height, z = 1.f / (rows * dy + dz);
    camera.position = {0, -span, span * 4 / 3};
    camera.view_projection = {x,0,0,0, 0,.8f*y,.6f*z,0, 0,.6f*y,-.8f*z,0, 0,0,0,1};
    auto published = scene->snapshot();
    auto plan = compile(published, view);
    if (plan.visible_items() != parts.size() * copies) return false;
    const double setup = ms(start);
    const bool profile = std::getenv("NKSCENE_REPEAT_PASSES") != nullptr;
    auto &profile_path = render_internal::CaptureProfiler::benchmark_path;
    if (profile) profile_path = (directory / (std::to_string(copies) + ".jsonl")).string();
    TileMask mask(renderer, width, height);
    Indirect compact(renderer);
    std::ofstream audit;
    if (indirect) {
        audit.open(directory / "indirect.csv", copies == 1 ? std::ios::trunc : std::ios::app);
        if (copies == 1) audit << "copies,instances,retained,triangles,retained_triangles\n";
    }
    if ((tiles && !mask.initialize()) || (indirect && (!audit || !compact.initialize()))) {
        profile_path.clear();
        std::fprintf(stderr, "Tile mask requires desktop OpenGL compute, storage buffers and GPU timers. %s\n",
                     nkgpu_last_error());
        return false;
    }
    Visibility hierarchy(renderer, width, height);
    Prepass prepass;
    const auto *mode = std::getenv("NKSCENE_REPEAT_OCCLUSION");
    const std::string_view selection = mode ? mode : "";
    Gather gather;
    Resident resident;
    const bool camera_trial = (selection == "camera" || selection == "frustum" || selection == "gather") && std::getenv("NKSCENE_REPEAT_NAVIGATION");
    if (camera_trial) {
        render_internal::reference_camera = !occlusion && selection != "gather";
        if (occlusion && selection == "gather") Gather::active = &gather;
        if (occlusion && selection == "camera") Resident::active = &resident;
    }
    const bool paired_depth = selection == "prepass" || selection == "prepass-surfaces" || camera_trial;
    if (paired_depth && std::getenv("NKSCENE_REPEAT_NAVIGATION")) {
        prepass.trial = occlusion || camera_trial;
        Prepass::active = &prepass;
    }
    const bool filter_draws = camera_trial || (paired_depth ? selection == "prepass-surfaces" : occlusion);
    if (filter_draws && std::getenv("NKSCENE_REPEAT_NAVIGATION") && !hierarchy.initialize(plan.items().size())) {
        profile_path.clear();
        return false;
    }
    NativeKitGpuExecutor executor(renderer);
    profile_path.clear();
    executor.set_sample_count(1);
    if (std::getenv("NKSCENE_REPEAT_NAVIGATION")) {
        const auto move_part = [&](int frame) {
            if (!edit_route || (frame != 3 && frame != 4 && frame != 18 && frame != 19)) return true;
            auto pose = rest;
            // Lift the largest horizontal part above its neighbours, then restore it.
            // On the orbit, bring the same offscreen part into the central house.
            if (frame == 3 || frame == 18) pose.matrix[14] += dz * .55f;
            if (frame == 18) {
                pose.matrix[12] += (columns / 2) * dx;
                pose.matrix[13] += (rows / 2) * dy;
            }
            Transaction move(scene);
            move.add_transform(edited, pose);
            if (scene->commit(move, changes) != NKS_OK) return false;
            move.close();
            published = scene->snapshot();
            const auto delta = update(plan, published, changes, view);
            return delta.patched_instances == 1 && !delta.plan_rebuilt;
        };
        return navigate(executor, plan, published, view, directory, dx, dy, span, 1/z, width, height,
                        move_part, [&] { return stats().buffer_bytes - baseline.buffer_bytes; });
    }
    std::vector<std::uint8_t> pixels;
    for (int frame = 0; frame < 13; ++frame) {
        const auto before = stats();
        start = Clock::now();
        const bool edit = frame >= 2 && frame % 2 == 0;
        if (edit) {
            auto pose = rest;
            if (frame % 4 == 2) pose.matrix[12] += dx * .01f;
            Transaction move(scene);
            move.add_transform(edited, pose);
            if (scene->commit(move, changes) != NKS_OK) return false;
            move.close();
            published = scene->snapshot();
            const auto update_stats = update(plan, published, changes, view);
            if (update_stats.patched_instances != 1 || update_stats.plan_rebuilt) return false;
        }
        const double edit_ms = edit ? ms(start) : 0;
        start = Clock::now();
        render_internal::cad_triangles_saved = 0;
        const auto result = executor.capture_rgba8(plan, published, width, height,
                                                    {.9f,.93f,.96f,1}, pixels);
        const auto render_ms = ms(start);
        const auto after = stats();
        if (render_ms > 2000)
            std::fprintf(stderr, "Repeat %d frame %d: %.1f ms including readback\n", copies, frame, render_ms);
        if (result != NKGPU_OK)
            std::fprintf(stderr, "Repeat frame %d failed with GPU result %d after %.1f ms\n",
                         frame, int(result), render_ms);
        if (result != NKGPU_OK || pixels.size() != width * height * 4 ||
            after.failed_allocations != baseline.failed_allocations || after.failed_allocations == UINT64_MAX)
            return false;
        if (!frame && indirect && !compact.audit(audit, copies)) return false;
        if (!frame || (profile && (frame == 2 || frame == 4))) {
            const auto suffix = frame == 2 ? "-edited.ppm" : frame == 4 ? "-restored.ppm" : ".ppm";
            std::ofstream image(directory / (std::to_string(copies) + suffix), std::ios::binary);
            image << "P6\n" << width << " " << height << "\n255\n";
            for (std::size_t p = 0; p < pixels.size(); p += 4)
                image.write(reinterpret_cast<const char *>(pixels.data() + p), 3);
            if (!image) return false;
        }
        csv << copies << ',' << plan.visible_items() << ',' << triangles * copies << ',' << frame << ','
            << (frame == 0 ? "cold" : edit ? "edit" : "redraw") << ',' << setup << ',' << edit_ms << ','
            << render_ms << ',' << after.draw_calls - before.draw_calls << ','
            << after.buffers_live - baseline.buffers_live << ',' << after.buffer_bytes - baseline.buffer_bytes
            << ',' << after.image_bytes - baseline.image_bytes << ',' << after.upload_bytes - before.upload_bytes << ',' << render_internal::cad_triangles_saved
            << std::endl;
        if (!csv) return false;
    }
    if (profile && copies == 1) {
        // Exercise the same executor and retained resources with a changing
        // camera, followed by matched studio frames isolating shader AO.
        std::ofstream motion(directory / "motion.csv");
        motion << "frame,phase,elapsed_ms,upload_bytes\n";
        for (unsigned i = 0; i < 36; ++i) {
            const auto before = stats();
            start = Clock::now();
            const auto phase = i < 12 ? "orbit" : i < 24 ? "zoom" : i%2 ? "ao" : "studio";
            const float angle = i < 12 ? (i+1)*0.07f : 0.84f;
            const float zoom = i < 12 ? 1.f : i < 24 ? 1.f+(i-11)*.08f : 1.96f;
            const float c = std::cos(angle), s = std::sin(angle);
            camera.view_direction = {.6f*s,-.6f*c,.8f};
            camera.position = {span*s,-span*c,span*4/3};
            camera.view_projection = {c*x*zoom,-s*.8f*y*zoom,-s*.6f*z,0,
                s*x*zoom,c*.8f*y*zoom,c*.6f*z,0, 0,.6f*y*zoom,-.8f*z,0, 0,0,0,1};
            view.studio_lighting.enabled = i >= 24;
            view.studio_lighting.surface_detail = {i >= 24 && i%2 ? .4f : 0.f, 1.f, .08f, 0};
            refresh(plan, published, view);
            if (executor.capture_rgba8(plan, published, width, height,
                    {.9f,.93f,.96f,1}, pixels) != NKGPU_OK) return false;
            motion << i+14 << ',' << phase << ',' << ms(start) << ','
                   << stats().upload_bytes-before.upload_bytes << '\n';
            if (i == 11 || i == 23 || i >= 34) {
                std::ofstream image(directory / (std::string(phase)+".ppm"), std::ios::binary);
                image << "P6\n" << width << " " << height << "\n255\n";
                for (std::size_t p=0; p<pixels.size(); p+=4)
                    image.write(reinterpret_cast<const char *>(pixels.data()+p),3);
                if (!image) return false;
            }
        }
        if (!motion) return false;
    }
    return true;
}

inline void repeat_scene(nkgpu_renderer renderer, const RenderPlan &source, const SceneSnapshot &snapshot) {
    static std::atomic_flag started{};
    const auto path = std::getenv("NKSCENE_REPEAT_DIR");
    if (!path || !*path || source.visible_items() < 100 || started.test_and_set()) return;
    const auto header = "copies,items,source_triangles,frame,phase,setup_ms,edit_ms,render_ms,"
                        "draws,buffers,buffer_bytes,image_bytes,upload_bytes,cad_triangles_saved\n";
    const auto reference = std::getenv("NKSCENE_REPEAT_REFERENCE_DIR");
    std::ofstream csv;
    if (std::getenv("NKSCENE_REPEAT_NAVIGATION")) {
        if ((reference && *reference) || std::getenv("NKSCENE_REPEAT_REFERENCE") ||
            !std::getenv("NKSCENE_REPEAT_PASSES")) {
            std::fprintf(stderr, "Navigation requires pass profiling and no reference directory.\n");
            return;
        }
        const bool compare = std::getenv("NKSCENE_REPEAT_OCCLUSION");
        const bool control_last = std::getenv("NKSCENE_REPEAT_REFERENCE_LAST");
        for (bool control : {!control_last, control_last}) {
            if (control && !compare) continue;
            auto directory = std::filesystem::path(path);
            if (control) {
                directory /= "control";
                std::filesystem::create_directories(directory);
            }
            if (!run(renderer, source, snapshot, 100, directory, csv, false, false, compare && !control)) {
                std::fprintf(stderr, "Navigation %s failed. %s\n",
                             control ? "control" : "benchmark", nkgpu_last_error());
                return;
            }
        }
        std::fprintf(stderr, "Navigation benchmark complete\n");
        return;
    }
    csv.open(std::filesystem::path(path) / "frames.csv");
    csv << header << std::fixed << std::setprecision(4);
    std::ofstream control;
    if (reference && *reference) {
        control.open(std::filesystem::path(reference) / "frames.csv");
        control << header << std::fixed << std::setprecision(4);
    }
    const auto mode = std::getenv("NKSCENE_REPEAT_REFERENCE");
    const bool indirect = mode && std::string_view(mode) == "indirect";
    const bool tiles = indirect || (mode && std::string_view(mode) == "tiles");
    if (tiles && (!reference || !*reference || !std::getenv("NKSCENE_REPEAT_PASSES"))) {
        std::fprintf(stderr, "Tile mask comparison needs a reference directory and pass timings.\n");
        return;
    }
    const bool reference_last = std::getenv("NKSCENE_REPEAT_REFERENCE_LAST") != nullptr;
    for (int copies : {1, 10, 100}) {
        for (bool baseline : {!reference_last, reference_last}) {
            if (!baseline) {
                if (!csv || !run(renderer, source, snapshot, copies, path, csv, tiles, indirect)) {
                    std::fprintf(stderr, "Repeat benchmark failed at %d: %s\n", copies, nkgpu_last_error());
                    return;
                }
                continue;
            }
            if (!reference || !*reference) continue;
            render_internal::reference_cad_lod = mode && std::string_view(mode) == "cad";
            render_internal::reference_vertices = mode && std::string_view(mode) == "vertices";
            render_internal::reference_lighting = mode && std::string_view(mode) == "lighting";
            render_internal::reference_visibility = mode && std::string_view(mode) == "visibility";
            render_internal::reference_edges = mode && std::string_view(mode) == "edges";
            render_internal::reference_occlusion = mode && std::string_view(mode) == "occlusion";
            render_internal::reference_display = !tiles && !render_internal::reference_cad_lod &&
                !render_internal::reference_occlusion &&
                !render_internal::reference_vertices && !render_internal::reference_edges &&
                !render_internal::reference_visibility && !render_internal::reference_lighting;
            const bool ok = control && run(renderer, source, snapshot, copies, reference, control);
            render_internal::reference_display = false;
            render_internal::reference_cad_lod = false;
            render_internal::reference_vertices = false;
            render_internal::reference_edges = false;
            render_internal::reference_occlusion = false;
            render_internal::reference_visibility = false;
            render_internal::reference_lighting = false;
            if (!ok) {
                std::fprintf(stderr, "Repeat reference failed at %d: %s\n", copies, nkgpu_last_error());
                return;
            }
        }
    }
    std::fprintf(stderr, "Repeat benchmark complete\n");
}
} // namespace nkscene::bench
