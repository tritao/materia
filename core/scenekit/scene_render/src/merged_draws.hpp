#pragma once

#include "nativekit_gpu.h"
#include <algorithm>
#include <bit>
#include <cstddef>
#include <cstdint>
#include <span>
#include <vector>

namespace nkscene {

/* One command of nkgpu_multi_draw_indexed_indirect(). */
struct DrawCommand {
    std::uint32_t index_count = 0, instance_count = 0, first_index = 0;
    std::int32_t base_vertex = 0;
    std::uint32_t base_instance = 0;

    friend bool operator==(const DrawCommand &, const DrawCommand &) = default;
};
static_assert(sizeof(DrawCommand) == 20);

/*
 * One pass's draws in their order, with neighbours that share every binding joined into runs: a GPU call each.
 * Only neighbours join, because the order of draws decides coincident faces and overlapping lines.
 */
template <class Draw> class MergedDraws {
  public:
    struct Run {
        std::uint32_t first = 0, count = 0;
        /** False for a draw no command can express, which the pass draws itself. */
        bool merged = false;
    };

    void clear() {
        draws_.clear();
        runs_.clear();
        commands_.clear();
    }

    /* `same_bindings(previous, draw)` tells whether two draws differ only in their ranges. */
    template <class SameBindings>
    void add(const Draw &draw, const DrawCommand *command, const SameBindings &same_bindings) {
        if (command && !runs_.empty() && runs_.back().merged && same_bindings(draws_.back(), draw))
            ++runs_.back().count;
        else
            runs_.push_back({static_cast<std::uint32_t>(draws_.size()), 1, command != nullptr});
        draws_.push_back(draw);
        commands_.push_back(command ? *command : DrawCommand{});
    }

    /* Call before the frame begins: no pass allows uploads. On failure nothing here can be drawn. */
    bool upload(nkgpu_renderer renderer) {
        // A camera at rest keeps the commands of the last frame.
        if (commands_.empty() || commands_ == uploaded_) return true;
        uploaded_.clear();
        if (commands_.size() > capacity_) {
            release(renderer);
            const auto capacity = std::bit_ceil(std::max<std::size_t>(commands_.size(), 256));
            nkgpu_buffer_desc desc{};
            desc.struct_size = sizeof(desc);
            desc.size = static_cast<std::uint32_t>(capacity * sizeof(DrawCommand));
            desc.usage = NKGPU_BUFFER_STORAGE;
            desc.dynamic_update = 1;
            if (nkgpu_buffer_create_desc(renderer, &desc, &buffer_) != NKGPU_OK) return false;
            capacity_ = capacity;
        }
        if (nkgpu_buffer_update(renderer, buffer_, 0, reinterpret_cast<const std::uint8_t *>(commands_.data()),
                                static_cast<std::uint32_t>(commands_.size() * sizeof(DrawCommand))) != NKGPU_OK)
            return false;
        uploaded_ = commands_;
        return true;
    }

    std::span<const Run> runs() const { return runs_; }
    std::span<const Draw> draws(const Run &run) const { return std::span(draws_).subspan(run.first, run.count); }

    /* Draws a merged run with the pipeline and whole buffers its draws share already bound. */
    nkgpu_result submit(nkgpu_renderer renderer, const Run &run) const {
        return nkgpu_multi_draw_indexed_indirect(renderer, buffer_,
            run.first * static_cast<std::uint32_t>(sizeof(DrawCommand)), run.count, 0);
    }

    void release(nkgpu_renderer renderer) {
        if (renderer.id && buffer_.id) (void)nkgpu_buffer_destroy(renderer, buffer_);
        buffer_ = {};
        capacity_ = 0;
        uploaded_.clear();
    }

  private:
    std::vector<Draw> draws_;
    std::vector<Run> runs_;
    std::vector<DrawCommand> commands_, uploaded_;
    nkgpu_buffer buffer_{};
    std::size_t capacity_ = 0;
};

} // namespace nkscene
