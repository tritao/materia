#pragma once

#include <cstdint>
#include <string>

// Handle layout shared by every handle table in the core: the top three bits say what the
// handle is, then a 13-bit generation, then a 16-bit slot. Zero is never valid.
namespace cadkit_handles {

enum class HandleKind : std::uint32_t {
    Shape = 1,
    Mesh = 2,
    Operation = 3,
    Sketch = 4,
    FeatureBatch = 5,
    ManifoldCache = 6
};

constexpr std::uint32_t kSlotMask = 0xffffu;
constexpr std::uint32_t kGenerationShift = 16u;
constexpr std::uint32_t kGenerationMask = 0x1fffu;
constexpr std::uint32_t kHandleKindShift = 29u;

inline std::uint32_t encode_handle(HandleKind kind, std::uint16_t slot, std::uint16_t generation) {
    return (static_cast<std::uint32_t>(kind) << kHandleKindShift) |
        (static_cast<std::uint32_t>(generation) << kGenerationShift) | slot;
}

inline bool decode_handle(
    std::uint32_t handle,
    HandleKind expected_kind,
    std::uint16_t& slot,
    std::uint16_t& generation) {
    slot = static_cast<std::uint16_t>(handle & kSlotMask);
    generation = static_cast<std::uint16_t>((handle >> kGenerationShift) & kGenerationMask);
    const auto kind = handle >> kHandleKindShift;
    return kind == static_cast<std::uint32_t>(expected_kind) && slot != 0 && generation != 0;
}

// A slot retires, rather than wrapping, when its generation reaches the limit.
inline bool advance_generation(std::uint16_t& generation) {
    if (generation >= kGenerationMask) {
        return false;
    }
    ++generation;
    return true;
}

// Sets the message cad_last_error reports on this thread (defined in cadkit.cpp).
void set_last_error(const std::string& message);

} // namespace cadkit_handles
