#pragma once

#include <atomic>
#include <memory>
#include <utility>

namespace nkscene {

#ifdef __cpp_lib_atomic_shared_ptr

template <class T> using AtomicSharedPtr = std::atomic<std::shared_ptr<T>>;

#else

/** What the scene uses of C++20's std::atomic<std::shared_ptr>, for libc++, which has only the free functions before it. */
template <class T> class AtomicSharedPtr {
  public:
    AtomicSharedPtr() = default;
    AtomicSharedPtr(std::shared_ptr<T> value) noexcept : value_(std::move(value)) {}
    AtomicSharedPtr(const AtomicSharedPtr &) = delete;
    AtomicSharedPtr &operator=(const AtomicSharedPtr &) = delete;

    std::shared_ptr<T> load(std::memory_order order) const noexcept {
        return std::atomic_load_explicit(&value_, order);
    }

    void store(std::shared_ptr<T> value, std::memory_order order) noexcept {
        std::atomic_store_explicit(&value_, std::move(value), order);
    }

    bool compare_exchange_strong(std::shared_ptr<T> &expected, std::shared_ptr<T> desired,
                                 std::memory_order success, std::memory_order failure) noexcept {
        return std::atomic_compare_exchange_strong_explicit(&value_, &expected, std::move(desired),
                                                            success, failure);
    }

  private:
    std::shared_ptr<T> value_;
};

#endif

} // namespace nkscene
