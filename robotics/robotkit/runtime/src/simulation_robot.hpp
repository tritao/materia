#ifndef ROBOTKIT_SIMULATION_ROBOT_HPP
#define ROBOTKIT_SIMULATION_ROBOT_HPP

#include <optional>
#include "robotkit_runtime.hpp"
#include "robotkit_simkit.h"
#include "nativekit_sim.h"
#include "process_channels.hpp"
#include "joint_feedback.hpp"

#include <algorithm>
#include <memory>
#include <mutex>
#include <limits>
#include <string>
#include <vector>

namespace robotkit {

class Simulation;

/** Internal mapping between one RobotRuntime and the shared Simulation. */
class SimulationRobot final : public RobotEndpoint {
public:
    rk_result apply(const rk_robot_command &command) override;
    bool interpolates_position_reference() const noexcept override { return interpolate_position_; }
    rk_result sample(uint64_t timestamp_ns, rk_robot_state &state) override;
    rk_result rebase_counters(const uint32_t *joints, const double *deltas, uint32_t count) override;
    bool reconstructs_motor_feedback() const noexcept override { return motor_feedback_enabled_; }
    /** Floating-point position roundoff; physical soft-stop penetration is not numerical precision. */
    double observed_position_precision() const noexcept override;
    double physical_position(uint32_t joint, double counter_position) const noexcept override {
        return counter_position + (joint < counter_origin_.size() ? counter_origin_[joint] : 0.0);
    }
    double physical_observation(uint32_t joint, double counter_position) const noexcept override {
        std::lock_guard lock(physical_mutex_);
        return joint < physical_positions_.size() ? physical_positions_[joint] : physical_position(joint, counter_position);
    }
    void discard_pending() noexcept override {
        pending_targets_.clear();
        if (staged_valid_)
            stopped_ = staged_stopped_;
        staged_valid_ = false;
    }
    void reset() noexcept {
        std::fill(slip_.begin(), slip_.end(), 0.0);
        std::fill(squaring_offset_.begin(), squaring_offset_.end(), 0.0);
        std::fill(counter_origin_.begin(), counter_origin_.end(), 0.0);
        std::fill(servo_feedforward_.begin(), servo_feedforward_.end(), 0.0);
        std::fill(squaring_hold_.begin(), squaring_hold_.end(), 0);
        pending_targets_.clear();
        staged_valid_ = false;
        staged_stopped_ = false;
        std::fill(commanded_.begin(), commanded_.end(), JointCommand{});
        std::fill(motor_position_.begin(), motor_position_.end(), 0.0);
        std::fill(motor_velocity_.begin(), motor_velocity_.end(), 0.0);
        std::fill(motor_modes_.begin(), motor_modes_.end(), JointCommand{});
        {
            std::lock_guard lock(physical_mutex_);
            std::fill(physical_positions_.begin(), physical_positions_.end(), 0.0);
        }
        stopped_ = false;
        // The supply pressure is the cell's, not the robot's: whoever set it restores it.
        for (auto &drive : cylinder_drives_) drive.to_a = drive.normally_to_a;
        reset_sensors();
        queue_rest_holds();
    }
    /** Holds `joints` (flags by robot joint) at the designed pose until commanded, and after resets. */
    void hold_at_rest(std::vector<uint8_t> joints) {
        held_at_rest_ = std::move(joints);
        queue_rest_holds();
    }
    void reset_sensors() noexcept {
        for (auto &sensor : sensors_) {
            sensor.sample = {};
            sensor.previous_time = -1.0;
            sensor.next_due = 0.0;
            sensor.random = sensor.config.noise_seed ? sensor.config.noise_seed : 1;
            sensor.active = false;
        }
    }

    /**
     * Velocity target the physics backend holds for one robot joint after the
     * latest completed apply/take cycle, in rad/s or m/s: the runtime's
     * rate-clamped velocity target, zero after any stop or reset, and zero when
     * the joint is idle or held by a position or effort target.
     */
    double applied_velocity(uint32_t joint) const noexcept {
        return joint < commanded_.size() &&
                commanded_[joint].mode == NKSIM_JOINT_TARGET_VELOCITY
            ? commanded_[joint].target : 0.0;
    }

private:
    friend class Simulation;
    explicit SimulationRobot(Simulation &simulation) : simulation_(simulation) {}
    /** Hands this tick's targets to the backend and commits what they command. */
    std::vector<nksim_joint_target> take_pending_targets();
    /** Resolves valve coils and queues simulation-owned cylinder effort for this physics tick. */
    std::optional<ProcessChannelFault> apply_cylinder_valves(const RobotRuntime &runtime,
                                     std::vector<nksim_joint_target> &targets, bool deenergized = false,
                                     const RobotRuntime::ProcessSnapshot *snapshot = nullptr);
    /** Resolves spindle setpoint channels and queues their velocity targets. */
    std::optional<ProcessChannelFault> apply_velocity_drives(const RobotRuntime &runtime,
                                    std::vector<nksim_joint_target> &targets, bool deenergized = false,
                                    const RobotRuntime::ProcessSnapshot *snapshot = nullptr);
    rk_result apply_brake_coils(const RobotRuntime &runtime,
        std::optional<ProcessChannelFault> &fault, bool deenergized = false,
        const RobotRuntime::ProcessSnapshot *snapshot = nullptr);
    /** Queues a zero-velocity hold for one actuated joint. */
    void queue_velocity_hold(std::size_t joint);
    /** Mutable copy of the committed joint commands for the apply in progress. */
    struct JointCommand {
        uint32_t mode = 0; /**< 0 idle, else the NKSIM_JOINT_TARGET_* mode. */
        double target = 0.0;
    };
    std::vector<JointCommand> &staged_commands();

    Simulation &simulation_;
    bool interpolate_position_ = false;
    std::vector<rk_robot_joint_coupling> kinematic_couplings_;
    std::vector<nkscene_node_id> nodes_;
    std::vector<nksim_body> bodies_;
    uint32_t tool_link_ = UINT32_MAX;
    uint32_t tool_part_start_ = 0;
    uint32_t tool_part_count_ = 0;
    std::vector<nksim_joint> joints_;
    std::vector<uint8_t> actuated_joints_;
    /**
     * Distance, per joint, the simulated joint is behind its commanded position, as a stepper that
     * lost steps is: added to every position or servo target. Zero is none; reset clears it.
     */
    std::vector<double> slip_;
    /** Side alignment is retained separately from later simulated lost steps. */
    std::vector<double> squaring_offset_;
    std::vector<double> staged_squaring_offset_;
    std::vector<double> counter_origin_;
    /** Physical shaft holds during dual-drive squaring. */
    std::vector<uint8_t> squaring_hold_;
    std::vector<double> squaring_position_;
    /** Servo gains per joint: a joint with stiffness runs as a servo on its position targets. */
    std::vector<rk_robot_joint_servo> servo_;
    std::vector<double> servo_feedforward_;
    /** Open-loop pulse counters, in physical shaft coordinates before counter-origin rebasing. */
    std::vector<rk_robot_joint_stepper> stepper_;
    mutable std::mutex physical_mutex_;
    std::vector<double> physical_positions_;
    std::vector<double> motor_position_, motor_velocity_;
    std::vector<JointCommand> motor_modes_;
    JointFeedback motor_feedback_;
    bool motor_feedback_enabled_ = false;
    void advance_motor_counters(std::vector<nksim_joint_target> &targets);
    double quantized_motor_position(uint32_t joint, double position) const;
    /** Joints that only move through couplings to a servo joint: they get no targets of their own. */
    std::vector<uint8_t> passive_;
    // Joints a virtual device does not drive: the loads of a compliant coupling (a belt's carriage) move as the
    // physics lets them, not as the device's reconstructed state says.
    std::vector<uint8_t> device_free_;
    // Where the device said each driven joint was at the last tick: its servo's velocity is the change over a step.
    std::vector<std::optional<double>> device_previous_;
    // The device's holding stiffness and damping of the joints it measures, in the joint's coordinate; zero is the default loop.
    std::vector<double> device_hold_stiffness_, device_hold_damping_;
    /** Seconds between commands, to estimate a servo's velocity target from successive positions. */
    double step_ = 0.01;
    std::vector<nksim_joint_target> pending_targets_;
    std::vector<uint8_t> held_at_rest_;
    void queue_rest_holds() noexcept;
    // Last target mode/value the backend holds per robot joint. Commands
    // applied during a tick are staged and only committed when the tick hands
    // them to the backend, so discarded commands never count as applied.
    std::vector<JointCommand> commanded_;
    std::vector<JointCommand> staged_;
    bool staged_valid_ = false;
    bool staged_stopped_ = false;
    bool stopped_ = false;
    nksim_body base_body_ = 0;
    struct SensorState {
        rk_sensor_config config{};
        rk_sensor_sample sample{};
        /** The latest acquisition's values, held between acquisitions of a slower sensor. */
        double values[RK_SENSOR_VALUE_POOL]{};
        double previous_time = -1.0;
        double previous_velocity[3]{};
        double next_due = 0.0;
        uint32_t random = 1;
        uint32_t joint = UINT32_MAX;
        uint32_t speed_reference_joint = UINT32_MAX;
        double speed_reference_scale = 1.0;
        double window_lower = 0.0;
        double window_upper = 0.0;
        double hysteresis = 0.0;
        bool active = false;
    };
    std::vector<SensorState> sensors_;
    std::vector<nksim_body_state> body_scratch_;
    RobotRuntime::ProcessSnapshot process_scratch_{};
    struct CylinderDriveState {
        uint32_t joint = 0;
        uint32_t control = RK_CYLINDER_PRESSURE_EFFORT;
        std::string channel_a;
        std::string channel_b;
        bool has_channel_b = false;
        bool normally_to_a = true;
        bool to_a = true;
        double extension_force = 0.0;
        double retraction_force = 0.0;
        double extend_sign = 1.0;
        double approach_speed = 0.0;
        double working_speed = 0.0;
        double return_speed = 0.0;
        double change_point = 0.0;
        double retracted_position = 0.0;
        /** Live supply pressure over the rated pressure the forces were derived at. */
        double pressure_ratio = 1.0;
        /** Trapped gauge-pressure ratios for the declared pilot checks; ideal zero leakage at fixed volume. */
        double pressure_a = 0.0, pressure_b = 0.0;
    };
    std::vector<CylinderDriveState> cylinder_drives_;
    struct VelocityDriveState {
        uint32_t joint = 0;
        std::string speed_channel;
        std::string direction_channel;
        double radians_per_speed_unit = 0.0;
        double max_effort = 0.0;
        double max_rate = 0.0;
    };
    std::vector<VelocityDriveState> velocity_drives_;
    struct BrakeBinding {
        uint32_t joint;
        std::string release_channel;
    };
    std::vector<BrakeBinding> brakes_;
    std::vector<uint8_t> brake_group_;
    struct BrakeContact { bool configured = false; bool released = false; };
    std::vector<BrakeContact> joint_brake_state_;
};

} // namespace robotkit
#endif
