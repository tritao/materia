#pragma once

#include <cstdint>
#include <optional>

#ifdef _MSC_VER
#include <intrin.h>
#endif

namespace robotkit {

struct MulDivU64 {
    std::uint64_t quotient;
    std::uint64_t remainder;
};

// Computes (a * b + add) / d and remainder, returning std::nullopt if d == 0 or quotient > UINT64_MAX.
inline std::optional<MulDivU64> mul_div_rem_u64(
    std::uint64_t a, std::uint64_t b, std::uint64_t d, std::uint64_t add = 0) noexcept {
    if (d == 0) return std::nullopt;
#if defined(__SIZEOF_INT128__)
    const unsigned __int128 num = static_cast<unsigned __int128>(a) * b + add;
    const unsigned __int128 q = num / d;
    if (q > UINT64_MAX) return std::nullopt;
    return MulDivU64{static_cast<std::uint64_t>(q), static_cast<std::uint64_t>(num % d)};
#elif defined(_MSC_VER) && defined(_M_X64)
    std::uint64_t hi = 0;
    std::uint64_t lo = _umul128(a, b, &hi);
    if (add != 0) {
        const std::uint64_t prev = lo;
        lo += add;
        if (lo < prev) {
            if (hi == UINT64_MAX) return std::nullopt;
            ++hi;
        }
    }
    if (hi >= d) return std::nullopt;
    std::uint64_t rem = 0;
    const std::uint64_t q = _udiv128(hi, lo, d, &rem);
    return MulDivU64{q, rem};
#else
#error "Unsupported platform for 128-bit mul_div_rem_u64"
#endif
}

}  // namespace robotkit
