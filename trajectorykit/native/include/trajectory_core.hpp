#ifndef TRAJECTORY_CORE_HPP
#define TRAJECTORY_CORE_HPP

#include "trajectory_core.h"

#include <array>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>
#include <stdexcept>
#include <vector>

namespace motionkit {

/** Arithmetic part of endpoint continuity; clock quantization is accounted separately. */
inline double endpoint_roundoff(double left,double right=0.0) noexcept {
    return 64 * std::numeric_limits<double>::epsilon() *
        std::max({1e-12,std::abs(left),std::abs(right)});
}

/** Bound a linear polynomial identity on normalized time [0,1]. Raw monomial
 * coefficients have different units and can be huge on short intervals.
 */
struct PolynomialIdentityRoundoff {
    long double residual=0,condition=0;
    std::array<long double,3> state_residual{},input_state{};
    void coefficient(unsigned degree,long double actual,long double expected,long double input_magnitude,long double time_power) noexcept {
        const long double difference=std::abs(actual-expected)*time_power;
        residual+=difference;
        condition+=(input_magnitude+std::abs(actual))*time_power;
        long double factor=1;
        for(unsigned order=1;order<=3;++order) {
            if(order>degree)break;
            factor*=degree-order+1;
            input_state[order-1]+=factor*input_magnitude*time_power;
            if(order<=2)state_residual[order-1]+=factor*difference;
        }
    }
    /** Additional physical velocity/acceleration identity checks. The next
     * derivative bounds one clock tick of source-state uncertainty; a static
     * leader cannot justify an arbitrarily large follower acceleration merely
     * because its short-span position error is below a floating-point ULP.
     */
    bool stateHolds(long double seconds,long double tolerance,long double clock_seconds) const noexcept {
        long double power=seconds;
        for(unsigned order=1;order<=2;++order) {
            const long double observed=state_residual[order-1]/power;
            const long double source=input_state[order-1]/power;
            const long double next=input_state[order]/(power*seconds);
            if(!std::isfinite(observed) || !std::isfinite(source) || !std::isfinite(next) ||
                observed>tolerance+64*std::numeric_limits<double>::epsilon()*source+clock_seconds*next)
                return false;
            power*=seconds;
        }
        return true;
    }
    bool holds() const noexcept {
        return std::isfinite(residual) && std::isfinite(condition) &&
            residual<=64*std::numeric_limits<double>::epsilon()*std::max(1e-12L,condition);
    }
};

/** Shared polynomial evaluator for the planner, validator and RobotKit runtime. */
inline void evaluate_coefficients(const mk_joint_coefficients *coefficients, uint32_t degree_count,
                                  uint32_t joints, double seconds, mk_trajectory_state &state) noexcept {
    state.joint_count = joints;
    for (uint32_t joint = 0; joint < joints; ++joint) {
        const auto *c = coefficients[joint].value;
        double position = 0.0;
        double velocity = 0.0;
        double acceleration = 0.0;
        double jerk = 0.0;
        for (int degree = static_cast<int>(degree_count); degree >= 0; --degree) {
            jerk = jerk * seconds + 3.0 * acceleration;
            acceleration = acceleration * seconds + 2.0 * velocity;
            velocity = velocity * seconds + position;
            position = position * seconds + c[degree];
        }
        state.position[joint] = position;
        state.velocity[joint] = velocity;
        state.acceleration[joint] = acceleration;
        state.jerk[joint] = jerk;
    }
}

inline void evaluate_segment(const mk_segment &segment, double seconds,
                             mk_trajectory_state &state) noexcept {
    evaluate_coefficients(segment.coefficients, segment.degree, segment.joint_count, seconds, state);
}

/** One derivative source for runtime STOP and host-side hold lead. */
inline bool estimate_path_derivatives(const std::vector<mk_segment> &segments,
                                      int64_t time_ns, uint64_t window_ns,
                                      mk_path_derivative_estimate &out) noexcept {
    if (segments.empty()) return false;
    out = {};
    out.struct_size = sizeof(out);
    out.joint_count = segments.front().joint_count;
    const auto last_end = segments.back().t0_ns + segments.back().duration_ns;
    auto selected = [&](int64_t time) -> std::size_t {
        for (std::size_t index = 0; index < segments.size(); ++index)
            if (time < segments[index].t0_ns + segments[index].duration_ns)
                return index;
        return segments.size() - 1;
    };
    const auto current = selected(time_ns);
    const auto &segment = segments[current];
    if (segment.degree != 1) {
        const auto elapsed = std::clamp(time_ns - segment.t0_ns,
            int64_t{0}, segment.duration_ns);
        mk_trajectory_state state{};
        evaluate_segment(segment, static_cast<double>(elapsed) * 1e-9, state);
        std::copy_n(state.velocity, out.joint_count, out.velocity);
        std::copy_n(state.acceleration, out.joint_count, out.acceleration);
        std::copy_n(state.acceleration, out.joint_count, out.recent_acceleration);
        out.has_forward_acceleration = 1;
        out.has_recent_acceleration = 1;
        return true;
    }
    if (time_ns >= last_end) return true;
    for (uint32_t joint = 0; joint < out.joint_count; ++joint)
        out.velocity[joint] = segment.coefficients[joint].value[1];
    if (window_ns == 0) return true;
    const auto current_midpoint = 0.5 * (static_cast<double>(segment.t0_ns) +
        static_cast<double>(segment.t0_ns + segment.duration_ns));
    const auto ahead_time = static_cast<int64_t>(std::min(
        static_cast<uint64_t>(last_end - 1),
        static_cast<uint64_t>(time_ns) + window_ns));
    const auto ahead_index = selected(ahead_time);
    if (ahead_index != current) {
        const auto &ahead = segments[ahead_index];
        const double ahead_midpoint = 0.5 * (static_cast<double>(ahead.t0_ns) +
            static_cast<double>(ahead.t0_ns + ahead.duration_ns));
        const double spacing = (ahead_midpoint - current_midpoint) * 1e-9;
        if (spacing > 0.0) {
            mk_trajectory_state ahead_state{};
            const auto ahead_elapsed = std::clamp(ahead_time - ahead.t0_ns,
                int64_t{0}, ahead.duration_ns);
            evaluate_segment(ahead, static_cast<double>(ahead_elapsed) * 1e-9, ahead_state);
            for (uint32_t joint = 0; joint < out.joint_count; ++joint)
                out.acceleration[joint] =
                    (ahead_state.velocity[joint] - out.velocity[joint]) / spacing;
            out.has_forward_acceleration = 1;
        }
    }
    const auto behind_time = time_ns >= static_cast<int64_t>(window_ns)
        ? time_ns - static_cast<int64_t>(window_ns) : int64_t{0};
    const auto behind_index = selected(behind_time);
    if (behind_index != current) {
        const auto &behind = segments[behind_index];
        const double behind_midpoint = 0.5 * (static_cast<double>(behind.t0_ns) +
            static_cast<double>(behind.t0_ns + behind.duration_ns));
        const double spacing = (current_midpoint - behind_midpoint) * 1e-9;
        if (spacing > 0.0) {
            mk_trajectory_state behind_state{};
            const auto behind_elapsed = std::clamp(behind_time - behind.t0_ns,
                int64_t{0}, behind.duration_ns);
            evaluate_segment(behind, static_cast<double>(behind_elapsed) * 1e-9, behind_state);
            for (uint32_t joint = 0; joint < out.joint_count; ++joint)
                out.recent_acceleration[joint] =
                    (out.velocity[joint] - behind_state.velocity[joint]) / spacing;
            out.has_recent_acceleration = 1;
        }
    }
    return true;
}

/**
 * A timed polynomial path. The segments are kept compact (a header and `joint_count` sets of coefficients each): an
 * `mk_segment` carries room for 64 joints, 3 KB, which a machine of eight joints and a print of a million segments
 * would waste in gigabytes. `segment(index)` builds the full record on demand.
 */
class Trajectory {
public:
    explicit Trajectory(uint32_t joint_count) : joint_count_(joint_count) {
        if (!joint_count || joint_count>MK_MAX_JOINTS) throw std::invalid_argument("Invalid trajectory joint count");
    }

    uint32_t joint_count() const noexcept { return joint_count_; }
    uint32_t segment_count() const noexcept { return static_cast<uint32_t>(records_.size()); }
    uint64_t revision() const noexcept { return revision_; }
    /** Reuse owned capacity for another trajectory with the same joint count. */
    void clear() noexcept {
        records_.clear();
        coefficients_.clear();
        ++revision_;
    }
    mk_segment segment(uint32_t index) const {
        const Record &record = records_.at(index);
        mk_segment result{};
        result.struct_size = sizeof(mk_segment);
        result.t0_ns = record.t0_ns;
        result.duration_ns = record.duration_ns;
        result.degree = record.degree;
        result.joint_count = joint_count_;
        std::copy_n(coefficients_.data() + static_cast<size_t>(index) * joint_count_, joint_count_,
            result.coefficients);
        return result;
    }
    // Borrowed compact storage for shared polynomial algorithms.
    const mk_joint_coefficients *segment_coefficients(uint32_t index) const {
        return coefficients_.data() + static_cast<size_t>(index) * joint_count_;
    }
    int64_t segment_start(uint32_t index) const { return records_.at(index).t0_ns; }
    int64_t segment_duration(uint32_t index) const { return records_.at(index).duration_ns; }
    uint32_t segment_degree(uint32_t index) const { return records_.at(index).degree; }
    int64_t duration_ns() const noexcept {
        if (records_.empty()) return 0;
        return records_.back().t0_ns + records_.back().duration_ns - records_.front().t0_ns;
    }

    bool append(const mk_segment &segment) {
        if (segment.struct_size < sizeof(mk_segment) ||
            segment.joint_count != joint_count_ || segment.degree > MK_MAX_DEGREE ||
            segment.duration_ns <= 0 ||
            segment.t0_ns > std::numeric_limits<int64_t>::max() - segment.duration_ns)
            return false;
        if (!records_.empty() && segment.t0_ns !=
                records_.back().t0_ns + records_.back().duration_ns)
            return false;
        const int64_t first = records_.empty() ? segment.t0_ns : records_.front().t0_ns;
        const int64_t end = segment.t0_ns + segment.duration_ns;
        if (static_cast<uint64_t>(end) - static_cast<uint64_t>(first) >
            static_cast<uint64_t>(std::numeric_limits<int64_t>::max()))
            return false;
        for (uint32_t joint = 0; joint < joint_count_; ++joint)
            for (uint32_t degree = 0; degree <= segment.degree; ++degree)
                if (!std::isfinite(segment.coefficients[joint].value[degree])) return false;
        reserve_segments(records_.size()+1);
        records_.push_back({segment.t0_ns, segment.duration_ns, segment.degree});
        for (uint32_t joint = 0; joint < joint_count_; ++joint) {
            mk_joint_coefficients kept{};
            for (uint32_t degree = 0; degree <= segment.degree; ++degree)
                kept.value[degree] = segment.coefficients[joint].value[degree];
            coefficients_.push_back(kept);
        }
        ++revision_;
        return true;
    }

    // Normalize the source's origin to the destination's end. All validation
    // and allocation precede mutation; source storage is never borrowed.
    bool append_copy(const Trajectory& source) {
        const size_t count=source.records_.size();
        if (!count || source.joint_count_!=joint_count_) return false;
        const int64_t length=source.duration_ns();
        const int64_t end=records_.empty() ? 0 : records_.back().t0_ns+records_.back().duration_ns;
        if (length>std::numeric_limits<int64_t>::max()-duration_ns() ||
                end>std::numeric_limits<int64_t>::max()-length) return false;
        reserve_segments(records_.size()+count);
        const int64_t origin=source.records_.front().t0_ns;
        for (size_t i=0;i<count;++i) {
            auto piece=source.segment(static_cast<uint32_t>(i));
            piece.t0_ns=end+(piece.t0_ns-origin);
            // These segments are already valid; capacity and timestamp bounds
            // were checked above, including when source aliases this object.
            if (!append(piece)) throw std::logic_error("Validated trajectory copy failed");
        }
        return true;
    }

    bool evaluate(int64_t time_ns, mk_trajectory_state &state) const noexcept {
        if (records_.empty()) return false;
        // Exact knots select the segment on the right. The final endpoint
        // selects the final segment evaluated at its duration.
        uint32_t low = 0;
        uint32_t high = static_cast<uint32_t>(records_.size());
        while (low + 1 < high) {
            const uint32_t middle = low + (high - low) / 2;
            if (records_[middle].t0_ns <= time_ns) low = middle;
            else high = middle;
        }
        const Record &record = records_[low];
        const int64_t clamped = time_ns <= record.t0_ns ? 0 :
            time_ns >= record.t0_ns + record.duration_ns ? record.duration_ns :
            time_ns - record.t0_ns;
        evaluate_coefficients(coefficients_.data() + static_cast<size_t>(low) * joint_count_, record.degree,
            joint_count_, static_cast<double>(clamped) / 1'000'000'000.0, state);
        return true;
    }

private:
    void reserve_segments(size_t count) {
        const size_t maximum=std::min<size_t>(UINT32_MAX,
            std::min(records_.max_size(),coefficients_.max_size()/joint_count_));
        if (count>maximum) throw std::length_error("Trajectory segment count is out of range");
        if (count<=records_.capacity() && count*joint_count_<=coefficients_.capacity()) return;
        const size_t capacity=records_.capacity();
        const size_t growth=std::min(maximum-capacity,std::max<size_t>(capacity/2,1));
        const size_t wanted=std::max(count,capacity+growth);
        records_.reserve(wanted);
        coefficients_.reserve(wanted*joint_count_);
    }
    struct Record {
        int64_t t0_ns;
        int64_t duration_ns;
        uint32_t degree;
    };
    uint32_t joint_count_;
    std::vector<Record> records_;
    std::vector<mk_joint_coefficients> coefficients_;
    uint64_t revision_ = 0;
};

/** Same continuous validator as mk_validate, for native owners of polynomial storage. */
TC_API mk_result position_bounds(const Trajectory &trajectory, int64_t start_ns, int64_t end_ns,
                                 mk_position_bounds &out);
TC_API mk_result validate(const Trajectory &trajectory, const mk_limits &limits,
                   mk_validation_report &report);

/** Continuous absolute V/A/J enclosures of one source segment, by joint and
 * derivative order minus one. Uses outward analytic extrema through degree two
 * and Bernstein hulls above it, with an arithmetic reserve. This bounds the
 * supplied polynomial, not its seams or an executor's
 * coefficient conversion; those retain their existing certification. Invalid or
 * unbounded input leaves `out` unchanged. Static rows remain exactly zero.
 */
using SegmentDerivativeBounds = std::array<std::array<long double,3>, MK_MAX_JOINTS>;
/** One local polynomial on [0,duration_seconds], including non-nanosecond
 * device periods. Same outward enclosures and unchanged-on-refusal contract.
 */
TC_API bool bound_polynomial_derivatives(const double *coefficients, std::uint32_t degree,
    long double duration_seconds, std::array<long double,3> &out) noexcept;
TC_API bool bound_segment_derivatives(const mk_segment &segment, SegmentDerivativeBounds &out) noexcept;

/** The bounds of a joint starting at `start`: see `mk_limits_admit_start`. */
void admit_start(const mk_limits &limits, uint32_t joint, double start, double tolerance,
                 double &lower, double &upper);

} // namespace motionkit

#endif
