#pragma once

#include <cstdint>
#include <optional>

#if defined(_MSC_VER) && defined(_M_X64) && !defined(_M_ARM64EC)
#include <intrin.h>
#endif

namespace robotkit {

struct MulDivU64 {
    std::uint64_t quotient;
    std::uint64_t remainder;
};

// The same contract as mul_div_rem_u64 in portable 64-bit arithmetic, for targets with no 128-bit type or intrinsic
// (MSVC ARM64, 32-bit and Wasm). Always compiled, so tests can hold the fast paths against it.
inline std::optional<MulDivU64> mul_div_rem_u64_portable(
    std::uint64_t a, std::uint64_t b, std::uint64_t d, std::uint64_t add = 0) noexcept {
    if (d == 0) return std::nullopt;
    // 64x64 -> 128 multiply from 32-bit limbs.
    const std::uint64_t a0 = a & 0xffffffffu, a1 = a >> 32;
    const std::uint64_t b0 = b & 0xffffffffu, b1 = b >> 32;
    const std::uint64_t p00 = a0 * b0, p01 = a0 * b1, p10 = a1 * b0, p11 = a1 * b1;
    const std::uint64_t mid = (p00 >> 32) + (p01 & 0xffffffffu) + (p10 & 0xffffffffu);
    std::uint64_t lo = (mid << 32) | (p00 & 0xffffffffu);
    std::uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
    // Cannot overflow 128 bits: (2^64-1)^2 + (2^64-1) = 2^128 - 2^64.
    lo += add;
    if (lo < add) ++hi;
    if (hi >= d) return std::nullopt;  // The quotient needs more than 64 bits.
    // Shift-subtract division of hi:lo by d. rem < d throughout; `top` is the 65th bit of the shifted remainder.
    std::uint64_t rem = hi, q = 0;
    for (int bit = 63; bit >= 0; --bit) {
        const bool top = (rem >> 63) != 0;
        rem = (rem << 1) | ((lo >> bit) & 1u);
        q <<= 1;
        if (top || rem >= d) {
            rem -= d;
            q |= 1u;
        }
    }
    return MulDivU64{q, rem};
}

// Computes (a * b + add) / d and remainder, returning std::nullopt if d == 0 or quotient > UINT64_MAX.
inline std::optional<MulDivU64> mul_div_rem_u64(
    std::uint64_t a, std::uint64_t b, std::uint64_t d, std::uint64_t add = 0) noexcept {
    if (d == 0) return std::nullopt;
#if defined(__SIZEOF_INT128__)
    const unsigned __int128 num = static_cast<unsigned __int128>(a) * b + add;
    const unsigned __int128 q = num / d;
    if (q > UINT64_MAX) return std::nullopt;
    return MulDivU64{static_cast<std::uint64_t>(q), static_cast<std::uint64_t>(num % d)};
#elif defined(_MSC_VER) && defined(_M_X64) && !defined(_M_ARM64EC)
    std::uint64_t hi = 0;
    std::uint64_t lo = _umul128(a, b, &hi);
    // ++hi cannot overflow: (2^64-1)^2 + (2^64-1) = 2^128 - 2^64.
    lo += add;
    if (lo < add) ++hi;
    if (hi >= d) return std::nullopt;
    std::uint64_t rem = 0;
    const std::uint64_t q = _udiv128(hi, lo, d, &rem);
    return MulDivU64{q, rem};
#else
    return mul_div_rem_u64_portable(a, b, d, add);
#endif
}

}  // namespace robotkit
