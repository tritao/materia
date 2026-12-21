#pragma once

#include "robotkit_runtime.h"
#include <array>
#include <cstdint>
#include <span>
#include <vector>

namespace robotkit {
struct DeviceActuator6;

/** One immutable coupling projection shared by device feedback and publication
 * certification. Measured shafts remain measured; independent leaders and
 * unmeasured followers use the same configured linear reconstruction.
 */
class DeviceFeedbackProjection6 {
public:
    bool configure(const rk_robot_runtime_blueprint &, std::span<const DeviceActuator6>);
    void apply(double *position, double *velocity) const;
    /** Actual actuator polynomial coefficients into joint derivative rows.
     * magnitude follows the absolute operation graph, before cancellation, for
     * the certificate's arithmetic reserve. Offsets do not enter derivatives.
     */
    bool derivative_row(std::span<const double> actuator,
        std::array<double,RK_MAX_JOINTS> &joint,
        std::array<long double,RK_MAX_JOINTS> &magnitude) const;
    std::uint32_t joint_count() const noexcept { return joint_count_; }
    std::size_t actuator_count() const noexcept { return mappings_.size(); }
private:
    struct Mapping {std::uint32_t joint; double ratio;};
    bool valid_ = false;
    std::uint32_t joint_count_ = 0;
    std::vector<Mapping> mappings_;
    std::vector<std::uint32_t> feedback_roots_, feedback_joints_, feedback_followers_;
    std::vector<double> feedback_inverse_, feedback_offsets_;
    std::vector<rk_robot_joint_coupling> feedback_couplings_;
};
} // namespace robotkit
