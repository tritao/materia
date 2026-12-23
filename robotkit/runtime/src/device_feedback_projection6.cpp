#include "device_feedback_projection6.hpp"
#include "device_compiler6.hpp"
#include "coupling_terms.hpp"
#include <algorithm>
#include <cmath>
#include <limits>

namespace robotkit {
bool DeviceFeedbackProjection6::configure(const rk_robot_runtime_blueprint &blueprint,
        std::span<const DeviceActuator6> layout) {
    *this = {};
    joint_count_ = blueprint.joint_count;
    if (!joint_count_ || joint_count_ > RK_MAX_JOINTS || layout.size()>device_wire6::MAX_ACTUATORS ||
        blueprint.coupling_count > RK_MAX_JOINT_COUPLINGS) return false;
    for (std::uint32_t c=0;c<blueprint.coupling_count;++c)
        if (!std::isfinite(blueprint.couplings[c].ratio) || !std::isfinite(blueprint.couplings[c].offset)) return false;
    feedback_couplings_.assign(blueprint.couplings, blueprint.couplings + blueprint.coupling_count);
    std::array<std::uint32_t, RK_MAX_JOINTS> order{};
    std::uint32_t count = 0;
    if (!internal::order_followers(blueprint.couplings, blueprint.coupling_count,
            joint_count_, nullptr, order.data(), count)) return false;
    feedback_followers_.assign(order.begin(), order.begin() + count);
    std::vector<bool> follower(joint_count_, false), measured(joint_count_, false);
    for (auto joint : feedback_followers_) follower[joint] = true;
    for (std::size_t i = 0; i < (layout.empty() ? joint_count_ : layout.size()); ++i) {
        const auto joint = layout.empty() ? i : layout[i].measured_joint();
        DeviceActuator6 default_mapping{};
        default_mapping.joint = static_cast<std::uint8_t>(i);
        const auto mapping = layout.empty() ? default_mapping : layout[i];
        if (joint >= joint_count_ || !std::isfinite(mapping.measured_ratio()) || mapping.measured_ratio()==0) return false;
        mappings_.push_back({static_cast<std::uint32_t>(joint),mapping.measured_ratio()});
        // Explicit shaft mappings must not silently overwrite another motor measurement.
        if (measured[joint] && !layout.empty() && layout[i].feedback_joint != 255) return false;
        if (!measured[joint]) feedback_joints_.push_back(joint);
        measured[joint] = true;
    }
    const auto n = joint_count_;
    std::vector<double> jacobian(n * n, 0.0), offsets(n, 0.0);
    for (std::size_t joint = 0; joint < n; ++joint)
        if (!follower[joint]) jacobian[joint * n + joint] = 1.0;
    for (auto joint : feedback_followers_)
        for (const auto &term : feedback_couplings_) if (term.follower == joint) {
            offsets[joint] += term.offset + term.ratio * offsets[term.leader];
            for (std::size_t root = 0; root < n; ++root)
                jacobian[joint * n + root] += term.ratio * jacobian[term.leader * n + root];
        }
    for (std::size_t root = 0; root < n; ++root) if (!follower[root]) {
        bool observed = false;
        for (auto joint : feedback_joints_) observed |= jacobian[joint * n + root] != 0;
        if (observed) feedback_roots_.push_back(root);
    }
    const auto roots = feedback_roots_.size(), rows = feedback_joints_.size();
    std::vector<double> scale(roots, 0.0), a(rows * roots), inverse(roots * roots, 0.0);
    for (std::size_t k = 0; k < roots; ++k) {
        for (auto joint : feedback_joints_)
            scale[k] = std::hypot(scale[k], jacobian[joint * n + feedback_roots_[k]]);
        for (std::size_t row = 0; row < rows; ++row)
            a[row * roots + k] = jacobian[feedback_joints_[row] * n + feedback_roots_[k]] / scale[k];
        inverse[k * roots + k] = 1.0;
    }
    std::vector<double> normal(roots * roots, 0.0);
    for (std::size_t i = 0; i < roots; ++i)
        for (std::size_t j = 0; j < roots; ++j)
            for (std::size_t row = 0; row < rows; ++row)
                normal[i * roots + j] += a[row * roots + i] * a[row * roots + j];
    for (std::size_t k = 0; k < roots; ++k) {
        auto pivot = k;
        for (std::size_t i = k + 1; i < roots; ++i)
            if (std::abs(normal[i * roots + k]) > std::abs(normal[pivot * roots + k])) pivot = i;
        // An unobservable combination of leaders cannot be reconstructed from this wiring.
        if (std::abs(normal[pivot * roots + k]) < 1e-12) return false;
        for (std::size_t j = 0; j < roots; ++j) {
            std::swap(normal[k * roots + j], normal[pivot * roots + j]);
            std::swap(inverse[k * roots + j], inverse[pivot * roots + j]);
        }
        const auto diagonal = normal[k * roots + k];
        for (std::size_t j = 0; j < roots; ++j) {
            normal[k * roots + j] /= diagonal;
            inverse[k * roots + j] /= diagonal;
        }
        for (std::size_t i = 0; i < roots; ++i) if (i != k) {
            const auto factor = normal[i * roots + k];
            for (std::size_t j = 0; j < roots; ++j) {
                normal[i * roots + j] -= factor * normal[k * roots + j];
                inverse[i * roots + j] -= factor * inverse[k * roots + j];
            }
        }
    }
    feedback_inverse_.assign(roots * rows, 0.0);
    for (std::size_t i = 0; i < roots; ++i)
        for (std::size_t row = 0; row < rows; ++row)
            for (std::size_t j = 0; j < roots; ++j)
                feedback_inverse_[i * rows + row] += inverse[i * roots + j] * a[row * roots + j] / scale[i];
    for (auto joint : feedback_joints_) feedback_offsets_.push_back(offsets[joint]);
    valid_ = true;
    return true;
}
void DeviceFeedbackProjection6::apply(double *position,double *velocity) const {
    const auto rows = feedback_joints_.size();
    std::array<double, RK_MAX_JOINTS> observed_positions{}, observed_velocities{};
    for (std::size_t row = 0; row < rows; ++row) {
        observed_positions[row] = position[feedback_joints_[row]] - feedback_offsets_[row];
        observed_velocities[row] = velocity[feedback_joints_[row]];
    }
    for (std::size_t i = 0; i < feedback_roots_.size(); ++i) {
        const auto root = feedback_roots_[i];
        position[root] = velocity[root] = 0.0;
        for (std::size_t row = 0; row < rows; ++row) {
            position[root] += feedback_inverse_[i * rows + row] * observed_positions[row];
            velocity[root] += feedback_inverse_[i * rows + row] * observed_velocities[row];
        }
    }
    for (auto joint : feedback_followers_) {
        if (std::find(feedback_joints_.begin(), feedback_joints_.end(), joint) != feedback_joints_.end()) continue;
        position[joint] = internal::coupled_follower_value(feedback_couplings_.data(),
            feedback_couplings_.size(), joint, position, true);
        velocity[joint] = internal::coupled_follower_value(feedback_couplings_.data(),
            feedback_couplings_.size(), joint, velocity, false);
    }

}

bool DeviceFeedbackProjection6::derivative_row(std::span<const double> actuator,
        std::array<double,RK_MAX_JOINTS> &joint,
        std::array<long double,RK_MAX_JOINTS> &magnitude) const {
    if (!valid_ || actuator.size()!=mappings_.size()) return false;
    std::array<double,RK_MAX_JOINTS> position{}, velocity{};
    std::array<long double,RK_MAX_JOINTS> absolute{};
    const auto infinity=std::numeric_limits<long double>::infinity();
    const auto add=[&](long double a,long double b) {return b==0?a:std::nextafter(a+b,infinity);};
    const auto multiply=[&](long double a,long double b) {return a==0 || b==0?0.L:std::nextafter(a*b,infinity);};
    for(std::size_t a=0;a<actuator.size();++a) {
        if(!std::isfinite(actuator[a]))return false;
        const auto &mapping=mappings_[a];
        velocity[mapping.joint]=actuator[a]/mapping.ratio;
        absolute[mapping.joint]=actuator[a]==0?0:
            std::nextafter(std::abs(static_cast<long double>(actuator[a])/mapping.ratio),infinity);
    }
    apply(position.data(),velocity.data());
    std::array<long double,RK_MAX_JOINTS> measured{};
    for(std::size_t row=0;row<feedback_joints_.size();++row) measured[row]=absolute[feedback_joints_[row]];
    for(std::size_t i=0;i<feedback_roots_.size();++i) {
        long double value=0;
        for(std::size_t row=0;row<feedback_joints_.size();++row)
            value=add(value,multiply(std::abs(feedback_inverse_[i*feedback_joints_.size()+row]),measured[row]));
        absolute[feedback_roots_[i]]=value;
    }
    for(auto follower:feedback_followers_) {
        if(std::find(feedback_joints_.begin(),feedback_joints_.end(),follower)!=feedback_joints_.end())continue;
        long double value=0;
        for(const auto &term:feedback_couplings_) if(term.follower==follower)
            value=add(value,multiply(std::abs(term.ratio),absolute[term.leader]));
        absolute[follower]=value;
    }
    for(std::uint32_t j=0;j<joint_count_;++j)
        if(!std::isfinite(velocity[j]) || !std::isfinite(absolute[j]))return false;
    joint=velocity;magnitude=absolute;
    return true;
}
} // namespace robotkit
