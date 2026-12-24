#pragma once

#include "nativekit_gpu.h"
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <vector>

namespace nkscene {

/*
 * Which parts the visible-surface buffer showed in the last few images, so that a view in motion can leave the hidden
 * ones out of its surface and edge passes. The buffer itself always draws every part, so what comes into view is found
 * each frame; its picture arrives without waiting for the GPU, which makes the answer a frame or so old.
 *
 * Anything uncertain counts as visible: a part the latest picture did not test, such as one that was outside the view,
 * and every part until the first picture arrives. Parts are named by their pick ids, so `reset()` when those change.
 */
class VisibleParts {
  public:
    /* Forgets everything: every part counts as visible until a new picture arrives. */
    void reset(nkgpu_renderer renderer) {
        for (auto &test : tests_) {
            if (renderer.id && test.readback.id) (void)nkgpu_readback_destroy(renderer, test.readback);
            spare_.push_back(std::move(test.drawn));
        }
        tests_.clear();
        parts_.clear();
        frame_ = latest_ = 0;
    }

    /* Takes the pictures that have arrived. Call once per image, outside a GPU frame. */
    void collect(nkgpu_renderer renderer) {
        ++frame_;
        while (!tests_.empty()) {
            nkgpu_readback_info info{};
            info.struct_size = sizeof(info);
            const auto queried = nkgpu_readback_query(renderer, tests_.front().readback, &info);
            if (queried == NKGPU_OK && info.state == NKGPU_READBACK_PENDING) return;
            std::uint32_t size = 0;
            pixels_.resize(info.size);
            if (queried != NKGPU_OK || info.state != NKGPU_READBACK_READY || pixels_.empty() ||
                nkgpu_readback_read(renderer, tests_.front().readback, pixels_.data(), info.size, &size) != NKGPU_OK ||
                size != info.size)
                return reset(renderer);
            apply(tests_.front());
            (void)nkgpu_readback_destroy(renderer, tests_.front().readback);
            spare_.push_back(std::move(tests_.front().drawn));
            tests_.erase(tests_.begin());
        }
    }

    /* Asks for the picture of this image's parts. `each_tested(add)` calls `add(part)` for every part that is hidden if
       the picture does not show it. */
    template <class EachTested>
    void test(nkgpu_renderer renderer, nkgpu_image ids, std::uint32_t width, std::uint32_t height,
              const EachTested &each_tested) {
        if (tests_.size() == max_tests) return;
        nkgpu_image_readback_desc desc{};
        desc.struct_size = sizeof(desc);
        desc.image = ids;
        desc.width = width;
        desc.height = height;
        Test test{{}, frame_, {}};
        if (nkgpu_readback_begin_image(renderer, &desc, &test.readback) != NKGPU_OK) return;
        if (!spare_.empty()) {
            test.drawn = std::move(spare_.back());
            spare_.pop_back();
        }
        test.drawn.clear();
        each_tested([&](std::uint32_t part) { test.drawn.push_back(part); });
        tests_.push_back(std::move(test));
    }

    bool hidden(std::uint32_t part) const {
        if (!latest_ || frame_ - latest_ > max_age || part >= parts_.size()) return false;
        const auto &known = parts_[part];
        return known.tested == latest_ && (!known.seen || latest_ - known.seen > keep_frames);
    }

    /* Calls `draw(first, count)` for each group of neighbours among `count` parts from `first` that may be visible. */
    template <class Draw>
    void for_each_run(const std::vector<std::uint32_t> &parts, std::uint32_t first, std::uint32_t count,
                      const Draw &draw) const {
        const auto end = first + count;
        while (first < end) {
            while (first < end && hidden(parts[first])) ++first;
            auto last = first;
            while (last < end && !hidden(parts[last])) ++last;
            if (last > first) draw(first, last - first);
            first = last;
        }
    }

  private:
    /* A part stays this long after it was last seen, so slivers at a silhouette do not flicker. */
    static constexpr std::uint64_t keep_frames = 16;
    /* An answer older than this says too little about the image being drawn. */
    static constexpr std::uint64_t max_age = 6;
    static constexpr std::size_t max_tests = 3;

    struct Test {
        nkgpu_readback readback{};
        std::uint64_t frame = 0;
        std::vector<std::uint32_t> drawn;
    };
    /* The images in which a part was last tested and last seen; 0 for never. */
    struct Part {
        std::uint64_t tested = 0, seen = 0;
    };

    Part &part(std::uint32_t id) {
        if (id >= parts_.size()) parts_.resize(id + std::size_t{1});
        return parts_[id];
    }

    void apply(const Test &test) {
        latest_ = test.frame;
        for (const auto id : test.drawn) part(id).tested = latest_;
        const auto *pixels = pixels_.data();
        const auto count = pixels_.size() / 4;
        const auto see = [&](std::uint32_t pixel) {
            // Alpha is not part of the id, and section caps mark their pixels with ids no part has.
            const auto id = pixel & 0xffffffu;
            if (id < parts_.size()) parts_[id].seen = latest_;
        };
        // Most of the picture repeats the pixel before it, so blocks of repeats are passed over at once. A block with a
        // change notes all its pixels: testing each for one costs more.
        constexpr std::size_t block = 8;
        std::uint32_t previous = 0;
        std::size_t at = 0;
        for (; at + block <= count; at += block) {
            std::uint32_t words[block], changed = 0;
            std::memcpy(words, pixels + at * 4, sizeof(words));
            for (const auto word : words) changed |= word ^ previous;
            if (!changed) continue;
            for (const auto word : words) see(word);
            previous = words[block - 1];
        }
        for (; at < count; ++at) {
            std::uint32_t word;
            std::memcpy(&word, pixels + at * 4, sizeof(word));
            see(word);
        }
    }

    std::vector<Test> tests_;
    std::vector<std::vector<std::uint32_t>> spare_;
    std::vector<Part> parts_;
    std::vector<std::uint8_t> pixels_;
    std::uint64_t frame_ = 0, latest_ = 0;
};

} // namespace nkscene
