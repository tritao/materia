#ifndef NKSIM_CONVEX_BOX_HPP
#define NKSIM_CONVEX_BOX_HPP

#include <algorithm>
#include <array>
#include <cmath>
#include <optional>
#include <vector>

namespace nksim_mujoco {

struct ConvexBox {
    std::array<double, 3> center{}, half{};
};

// All eight extreme corners prove this convex hull is exactly its box;
// no tolerance, rounded bevel or enclosing-box approximation is admitted.
inline std::optional<ConvexBox> exact_convex_box(const std::vector<float> &vertices) {
    if (vertices.size() < 24 ||
        vertices.size() % 3 != 0) return std::nullopt;
    std::array<double, 3> low{}, high{};
    for (int axis = 0; axis < 3; ++axis) low[axis] = high[axis] = vertices[axis];
    for (std::size_t i = 0; i < vertices.size(); ++i) {
        const double value = vertices[i];
        if (!std::isfinite(value)) return std::nullopt;
        low[i % 3] = std::min(low[i % 3], value);
        high[i % 3] = std::max(high[i % 3], value);
    }
    ConvexBox box;
    for (int axis = 0; axis < 3; ++axis) {
        box.center[axis] = (low[axis] + high[axis]) * 0.5;
        box.half[axis] = (high[axis] - low[axis]) * 0.5;
        if (!(box.half[axis] > 0.0) || box.center[axis] - box.half[axis] != low[axis] ||
            box.center[axis] + box.half[axis] != high[axis]) return std::nullopt;
    }
    unsigned int corners = 0;
    for (std::size_t i = 0; i < vertices.size(); i += 3) {
        unsigned int corner = 0; bool extreme = true;
        for (int axis = 0; axis < 3; ++axis) {
            if (vertices[i + axis] == high[axis]) corner |= 1u << axis;
            else if (vertices[i + axis] != low[axis]) extreme = false;
        }
        if (extreme) corners |= 1u << corner;
    }
    return corners == 255 ? std::optional<ConvexBox>(box) : std::nullopt;
}

} // namespace nksim_mujoco

#endif
