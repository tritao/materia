#pragma once

#include <mujoco/mujoco.h>

#include <array>
#include <cstddef>
#include <list>
#include <memory>
#include <mutex>
#include <string>
#include <type_traits>
#include <utility>
#include <vector>

namespace nksim_mujoco {

/** Everything a compiled model depends on, written out as bytes: two keys are equal only if the models are. */
class ModelKey {
public:
    template <typename T>
    ModelKey &add(const T &value) {
        static_assert(std::is_arithmetic_v<T>, "add a structure field by field: its padding is not part of its value");
        bytes.append(reinterpret_cast<const char *>(&value), sizeof(T));
        return *this;
    }
    template <typename T, std::size_t N>
    ModelKey &add(const std::array<T, N> &values) {
        for (const auto &value : values) add(value);
        return *this;
    }
    template <typename T>
    ModelKey &add(const std::vector<T> &values) {
        static_assert(std::is_arithmetic_v<T>);
        add(values.size());
        bytes.append(reinterpret_cast<const char *>(values.data()), values.size() * sizeof(T));
        return *this;
    }

    std::string bytes;
};

/**
 * The models compiled last, so that a world built again as it was (Play after Stop) copies its model rather than
 * having MuJoCo find every hull, bounding tree and inertia again. Shared by every world of the process, from any thread.
 * It hands out copies: a world edits its model as it runs.
 */
class ModelCache {
public:
    static ModelCache &shared() {
        // Never destroyed: a world may still be in use by another static's destructor, or a thread, at process exit.
        static auto *const cache = new ModelCache();
        return *cache;
    }

    /** A copy of the model compiled for `key`, which the caller owns, or null. */
    mjModel *copy(const ModelKey &key) {
        std::shared_ptr<const mjModel> found;
        {
            const std::lock_guard lock(mutex);
            for (auto entry = entries.begin(); entry != entries.end(); ++entry) {
                if (entry->key != key.bytes) continue;
                entries.splice(entries.begin(), entries, entry);
                found = entries.front().model;
                break;
            }
        }
        return found ? mj_copyModel(nullptr, found.get()) : nullptr;
    }

    /** Keeps a copy of `model`, as compiled and not yet edited. */
    void store(ModelKey key, const mjModel *model) {
        const auto size = static_cast<std::size_t>(mj_sizeModel(model)) + key.bytes.size();
        if (size > most_bytes) return;
        std::shared_ptr<const mjModel> kept(mj_copyModel(nullptr, model),
            [](const mjModel *value) { mj_deleteModel(const_cast<mjModel *>(value)); });
        const std::lock_guard lock(mutex);
        // Another thread may have compiled the same world meanwhile.
        for (const auto &entry : entries) if (entry.key == key.bytes) return;
        entries.push_front({std::move(key.bytes), std::move(kept), size});
        total += size;
        while (entries.size() > most_models || total > most_bytes) {
            total -= entries.back().size;
            entries.pop_back();
        }
    }

    static constexpr std::size_t most_models = 8;
    static constexpr std::size_t most_bytes = std::size_t{256} << 20;

private:
    struct Entry {
        std::string key;
        std::shared_ptr<const mjModel> model;
        std::size_t size;
    };
    std::mutex mutex;
    std::list<Entry> entries; // the one used last first
    std::size_t total = 0;
};

} // namespace nksim_mujoco
