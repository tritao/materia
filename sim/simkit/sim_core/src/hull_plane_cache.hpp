#pragma once

#include "convex_overlap.hpp"

#include <array>
#include <cstddef>
#include <list>
#include <mutex>
#include <string>
#include <string_view>
#include <unordered_map>
#include <utility>
#include <vector>

namespace nksim::geometry {

/**
 * The support planes of the hulls used last, by the exact bytes of their coordinates: a fastener repeated through an
 * assembly, or a world built again (Play after Stop), finds its planes once. Shared by every session of the process,
 * from any thread.
 */
class HullPlaneCache {
public:
    using Planes = std::vector<std::array<double, 4>>;

    static HullPlaneCache &shared() {
        // Never destroyed: a session may still be in use by another static's destructor, or a thread, at process exit.
        static auto *const cache = new HullPlaneCache();
        return *cache;
    }

    /** What `hull_planes` gives for `coordinates`. */
    Planes planes(const std::vector<double> &coordinates) {
        const std::string_view key(reinterpret_cast<const char *>(coordinates.data()),
                                   coordinates.size() * sizeof(double));
        {
            const std::lock_guard lock(mutex);
            if (const auto found = index.find(key); found != index.end()) {
                entries.splice(entries.begin(), entries, found->second);
                return found->second->planes;
            }
        }
        // Computed unlocked, so another thread may find the same hull meanwhile; both get the same planes.
        auto computed = hull_planes(coordinates);
        const auto size = key.size() + computed.size() * sizeof(Planes::value_type);
        if (size > most_bytes) return computed;
        const std::lock_guard lock(mutex);
        if (index.find(key) != index.end()) return computed;
        entries.push_front({std::string(key), computed, size});
        index.emplace(entries.front().key, entries.begin());
        total += size;
        while (entries.size() > most_hulls || total > most_bytes) {
            total -= entries.back().size;
            index.erase(entries.back().key);
            entries.pop_back();
        }
        return computed;
    }

    std::size_t size() const {
        const std::lock_guard lock(mutex);
        return entries.size();
    }

    static constexpr std::size_t most_hulls = 4096;
    static constexpr std::size_t most_bytes = std::size_t{16} << 20;

private:
    struct Entry {
        std::string key;
        Planes planes;
        std::size_t size;
    };
    mutable std::mutex mutex;
    std::list<Entry> entries; // the one used last first
    std::unordered_map<std::string_view, std::list<Entry>::iterator> index; // keyed by each entry's own key
    std::size_t total = 0;
};

} // namespace nksim::geometry
