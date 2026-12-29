// mul_div_rem_u64 against its contract, and every case against the portable fallback.
#include "u128_math.hpp"

#include <cstdint>
#include <cstdio>
#include <optional>

namespace {

using robotkit::MulDivU64;

constexpr std::uint64_t MAX = UINT64_MAX;
int failures = 0;

bool same(const std::optional<MulDivU64> &x, const std::optional<MulDivU64> &y) {
    if (!x || !y) return !x && !y;
    return x->quotient == y->quotient && x->remainder == y->remainder;
}

void check(int line, std::uint64_t a, std::uint64_t b, std::uint64_t d, std::uint64_t add,
           const std::optional<MulDivU64> &expected) {
    if (same(robotkit::mul_div_rem_u64(a, b, d, add), expected) &&
        same(robotkit::mul_div_rem_u64_portable(a, b, d, add), expected))
        return;
    std::fprintf(stderr, "u128_math.cpp:%d: wrong result\n", line);
    ++failures;
}

#define CHECK_VALUE(a, b, d, add, q, r) check(__LINE__, a, b, d, add, MulDivU64{q, r})
#define CHECK_NONE(a, b, d, add) check(__LINE__, a, b, d, add, std::nullopt)

// splitmix64, so the sweep is the same on every platform.
std::uint64_t next(std::uint64_t &state) {
    std::uint64_t z = (state += 0x9e3779b97f4a7c15u);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9u;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebu;
    return z ^ (z >> 31);
}

}  // namespace

int main() {
    constexpr std::uint64_t HALF = std::uint64_t{1} << 63;

    CHECK_NONE(1, 1, 0, 0);
    CHECK_NONE(0, 0, 0, 0);
    CHECK_NONE(MAX, MAX, 0, MAX);

    CHECK_VALUE(0, MAX, 7, 0, 0u, 0u);
    CHECK_VALUE(MAX, 0, 7, 0, 0u, 0u);
    CHECK_VALUE(0, 0, 7, 20, 2u, 6u);
    CHECK_VALUE(6, 7, 5, 0, 8u, 2u);

    // The largest quotient, with the smallest and the largest remainder.
    CHECK_VALUE(MAX, 5, 5, 0, MAX, 0u);
    CHECK_VALUE(MAX, 5, 5, 4, MAX, 4u);
    CHECK_VALUE(MAX, MAX, MAX, MAX - 1, MAX, MAX - 1);

    // One past it: the high word equals the divisor.
    CHECK_NONE(MAX, 5, 5, 5);
    CHECK_NONE(HALF, 2, 1, 0);

    // The addition carries into the high word, ending at d - 1 and at d.
    // MAX * 2 is {hi 1, lo MAX - 1}, so adding 2 makes it {hi 2, lo 0}.
    CHECK_VALUE(MAX, 2, 3, 2, 0xaaaaaaaaaaaaaaaau, 2u);
    CHECK_NONE(MAX, 2, 2, 2);
    CHECK_VALUE(1, MAX, 2, 1, HALF, 0u);
    CHECK_NONE(1, MAX, 1, 1);

    CHECK_NONE(MAX, MAX, MAX, MAX);        // q = 2^64
    CHECK_VALUE(MAX, MAX, MAX, 0, MAX, 0u);  // q = 2^64 - 1
    // A divisor with the top bit set, where the shifted remainder needs 65 bits.
    CHECK_VALUE(HALF, MAX, HALF + 1, 0, MAX - 2, 3u);

    std::uint64_t state = 47;
    int quotients = 0;
    for (int i = 0; i < 10000; ++i) {
        // Vary the magnitudes, so the sweep reaches both representable and overflowing quotients.
        const std::uint64_t a = next(state) >> (next(state) % 64);
        const std::uint64_t b = next(state) >> (next(state) % 64);
        const std::uint64_t d = next(state) >> (next(state) % 64);
        const std::uint64_t add = next(state) >> (next(state) % 64);
        const auto fast = robotkit::mul_div_rem_u64(a, b, d, add);
        const auto portable = robotkit::mul_div_rem_u64_portable(a, b, d, add);
        if (!same(fast, portable)) {
            std::fprintf(stderr, "paths differ at triple %d\n", i);
            ++failures;
        }
        if (fast) {
            ++quotients;
            // q * d + r reproduces a * b + add in 64-bit wrapping arithmetic.
            if (fast->remainder >= d || fast->quotient * d + fast->remainder != a * b + add) {
                std::fprintf(stderr, "identity fails at triple %d\n", i);
                ++failures;
            }
        }
    }
    if (quotients < 1000 || quotients > 9000) {
        std::fprintf(stderr, "sweep is lopsided: %d quotients\n", quotients);
        ++failures;
    }
    if (failures) return 1;
    std::printf("u128_math: ok (%d of 10000 quotients representable)\n", quotients);
    return 0;
}
