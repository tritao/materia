#pragma once

#include "nativekit_gpu.h"
#include <algorithm>
#include <cstdint>
#include <cstring>
#include <iterator>
#include <type_traits>
#include <map>
#include <memory>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace nkscene {

// NativeKit backs persistent writes with whole-buffer uploads. Stage all edits
// before a pass and flush each dirty page once. Keep high-churn instances apart.
class BufferPages {
    struct Page {
        nkgpu_renderer renderer{};
        nkgpu_buffer buffer{};
        std::vector<std::uint8_t> bytes;
        std::map<std::uint32_t, std::uint32_t> holes;
        bool dirty = true;
        /** The bytes written since the last flush: all of them until the buffer exists. */
        std::uint32_t dirty_begin = 0, dirty_end = 0;

        explicit Page(std::uint32_t capacity) : bytes(capacity), holes{{0, capacity}} {}
        ~Page() {
            if (buffer.id) (void)nkgpu_buffer_destroy(renderer, buffer);
        }

        bool take(std::uint32_t size, std::uint32_t &offset) {
            for (auto it = holes.begin(); it != holes.end(); ++it) {
                if (it->second < size) continue;
                offset = it->first;
                const auto rest = it->second - size;
                holes.erase(it);
                if (rest) holes.emplace(offset + size, rest);
                return true;
            }
            return false;
        }

        void release(std::uint32_t offset, std::uint32_t size) {
            auto next = holes.lower_bound(offset);
            if (next != holes.end() && offset + size == next->first) {
                size += next->second;
                next = holes.erase(next);
            }
            if (next != holes.begin()) {
                auto prev = std::prev(next);
                if (prev->first + prev->second == offset) {
                    prev->second += size;
                    return;
                }
            }
            holes.emplace_hint(next, offset, size);
        }

        void touch(std::uint32_t offset, std::uint32_t size) {
            dirty_begin = dirty_end ? std::min(dirty_begin, offset) : offset;
            dirty_end = std::max(dirty_end, offset + size);
            dirty = true;
        }

        nkgpu_result flush(nkgpu_renderer owner, nkgpu_buffer_usage usage, bool ranges) {
            const auto size = static_cast<std::uint32_t>(bytes.size());
            nkgpu_result result;
            if (buffer.id) {
                const auto begin = ranges ? dirty_begin : 0;
                result = nkgpu_buffer_update(owner, buffer, begin, bytes.data() + begin,
                                             ranges ? dirty_end - begin : size);
            } else {
                nkgpu_buffer_desc desc{};
                desc.struct_size = sizeof(desc);
                desc.size = desc.data_size = size;
                desc.usage = usage;
                desc.data = bytes.data();
                desc.dynamic_update = 1;
                renderer = owner;
                result = nkgpu_buffer_create_desc(owner, &desc, &buffer);
            }
            if (result == NKGPU_OK) {
                dirty = false;
                dirty_begin = dirty_end = 0;
            }
            return result;
        }
    };

    struct Range {
        std::shared_ptr<Page> page;
        std::uint32_t offset, size;
        Range(std::shared_ptr<Page> p, std::uint32_t start, std::uint32_t length)
            : page(std::move(p)), offset(start), size(length) {}
        ~Range() { page->release(offset, size); }
    };

public:
    class Slice {
        friend class BufferPages;
        std::shared_ptr<Range> range;
    public:
        explicit operator bool() const { return bool(range); }
        nkgpu_buffer handle() const { return range ? range->page->buffer : nkgpu_buffer{}; }
        std::uint32_t offset() const { return range ? range->offset : 0; }
    };

    BufferPages(nkgpu_buffer_usage usage, std::uint32_t capacity, bool share)
        : usage_(usage), capacity_(capacity), share_(share) {}

    // Draws merge only within a page, so merging wants few of them. Each new page
    // is as large as all before it, from `first` up to `limit`: many scenes are
    // small, and a page is held here, in NativeKit and on the GPU. Uploading a
    // large page whole for one edit would cost too much: send what changed.
    void use_growing_pages(std::uint32_t first, std::uint32_t limit) {
        capacity_ = first;
        limit_ = limit;
    }

    // Geometry is immutable. Equal packed data can share storage even when the
    // scene ids, materials or transforms differ. Always verify hash collisions.
    template<class T> Slice store(const std::vector<T> &values) {
        static_assert(sizeof(T) % 4 == 0 && std::is_trivially_copyable_v<T>);
        Slice slice;
        if (values.empty()) return slice;
        const auto size = static_cast<std::uint32_t>(values.size() * sizeof(T));
        std::size_t hash = 0;
        if (share_) {
            hash = std::hash<std::string_view>{}({reinterpret_cast<const char *>(values.data()), size});
            const auto [first, last] = shared_.equal_range(hash);
            for (auto it = first; it != last; ++it) {
                auto r = it->second.lock();
                if (r && r->size == size &&
                    !std::memcmp(r->page->bytes.data() + r->offset, values.data(), size)) {
                    slice.range = std::move(r);
                    ++hits;
                    return slice;
                }
            }
        }
        std::uint32_t offset = 0;
        // Instance membership changes during camera motion. Pack replacements
        // into pages already due for upload before dirtying another page.
        const auto allocate = [&](bool dirty_only) {
            for (auto &weak : pages_) {
                auto page = weak.lock();
                if (page && (!dirty_only || page->dirty) && page->take(size, offset)) {
                    slice.range = std::make_shared<Range>(page, offset, size);
                    return;
                }
            }
        };
        if (!share_ && dirty_) allocate(true);
        if (!slice) allocate(false);
        if (!slice) {
            auto page = std::make_shared<Page>(std::max(next_capacity(), size));
            pages_.push_back(page);
            page->take(size, offset);
            slice.range = std::make_shared<Range>(page, offset, size);
        }
        if (share_) shared_.emplace(hash, slice.range);
        std::memcpy(slice.range->page->bytes.data() + offset, values.data(), size);
        slice.range->page->touch(offset, size);
        dirty_ = true;
        return slice;
    }

    // Keep an unchanged contiguous window of a mutable allocation in place.
    // Releasing either end does not require touching the GPU buffer.
    bool retain(Slice &slice, std::uint32_t start, const void *data, std::uint32_t size) {
        auto &r = slice.range;
        if (share_ || !r || r.use_count() != 1 || !data || !size ||
            start > r->size || size > r->size - start ||
            std::memcmp(r->page->bytes.data() + r->offset + start, data, size)) return false;
        if (start) r->page->release(r->offset, start);
        if (const auto tail = r->size - start - size)
            r->page->release(r->offset + start + size, tail);
        r->offset += start;
        r->size = size;
        return true;
    }

    nkgpu_result patch(const Slice &slice, std::uint32_t start, const void *data, std::uint32_t size) {
        auto &r = slice.range;
        if (share_ || !r || start > r->size || size > r->size - start)
            return NKGPU_ERROR_INVALID_ARGUMENT;
        std::memcpy(r->page->bytes.data() + r->offset + start, data, size);
        r->page->touch(r->offset + start, size);
        dirty_ = true;
        return NKGPU_OK;
    }

    nkgpu_result flush(nkgpu_renderer owner) {
        if (!dirty_) return NKGPU_OK;
        std::erase_if(pages_, [](const auto &p) { return p.expired(); });
        std::erase_if(shared_, [](const auto &entry) { return entry.second.expired(); });
        for (auto &weak : pages_) {
            auto page = weak.lock();
            if (!page || !page->dirty) continue;
            const auto result = page->flush(owner, usage_, limit_ != 0);
            if (result != NKGPU_OK) return result;
            ++uploads;
        }
        dirty_ = false;
        peak = std::max(peak, pages_.size());
        return NKGPU_OK;
    }

    void evict() {
        for (auto &weak : pages_) {
            auto page = weak.lock();
            if (!page || !page->buffer.id) continue;
            (void)nkgpu_buffer_destroy(page->renderer, page->buffer);
            page->buffer = {};
            page->dirty = dirty_ = true;
        }
    }

    std::size_t peak = 0, hits = 0, uploads = 0;

private:
    std::uint32_t next_capacity() const {
        if (!limit_) return capacity_;
        std::size_t held = 0;
        for (const auto &weak : pages_)
            if (const auto page = weak.lock()) held += page->bytes.size();
        return static_cast<std::uint32_t>(std::clamp<std::size_t>(held, capacity_, limit_));
    }

    nkgpu_buffer_usage usage_;
    std::uint32_t capacity_;
    /** The largest page when pages grow, 0 when they do not. */
    std::uint32_t limit_ = 0;
    bool share_, dirty_ = false;
    std::vector<std::weak_ptr<Page>> pages_;
    std::unordered_multimap<std::size_t, std::weak_ptr<Range>> shared_;
};

} // namespace nkscene
