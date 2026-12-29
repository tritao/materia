#pragma once

#include <limits>
#include <algorithm>
#include "robotkit_runtime.hpp"
#include "device_wire6.hpp"
#include "clock_estimator6.hpp"
#include "device_compiler6.hpp"
#include "device_publication6.hpp"
#include "device_feedback_projection6.hpp"
#include <array>
#include <cstdint>
#include <deque>
#include <memory>
#include <optional>
#include <span>
#include <string_view>
#include <utility>
#include <vector>

namespace robotkit {

/** Conservative serial refill schedule, with a fully prefetched initial device queue. */
class BufferedLinkQualification6 {
public:
    BufferedLinkQualification6(unsigned baud, std::uint8_t actuators, std::uint16_t capacity,
        std::uint64_t processing_ns, std::uint64_t guard_ns, std::uint64_t owner_period_ns = 0);
    bool append(std::uint64_t duration_ns);
    long double prefill_ns(std::size_t count) const { return latency_ns_ + count * service_ns_; }
    void reserve_guard(std::uint64_t guard_ns) { guard_ns_ = std::max(guard_ns_, guard_ns); }
private:
    std::uint16_t capacity_;
    std::uint64_t guard_ns_;
    std::uint64_t latency_ns_;
    long double service_ns_;
    long double elapsed_ns_ = 0;
    long double delivered_ns_ = 0;
    std::deque<long double> ends_;
};

/** Explicit physical timebase evidence, independent of time-sync uncertainty. */
struct DeviceTimebaseBound6 {
    double maximum_tick_rate_hz = 0;
    std::string_view provenance;
};

/** Complete-frame transport. The virtual link and serial adapter implement this. */
class RK_API Rkd6Transport {
public:
    virtual ~Rkd6Transport() = default;
    virtual bool send(std::span<const std::uint8_t> frame) = 0;
    virtual bool receive(std::vector<std::uint8_t> &frame) = 0;
    virtual unsigned baud() const noexcept = 0;
    /** Unknown by default. A sync fit is not an oscillator frequency rating. */
    virtual std::optional<DeviceTimebaseBound6> timebase_bound() const noexcept { return std::nullopt; }
    virtual std::uint64_t received_at_ns() const noexcept { return 0; }
    /** Bytes handed to the transport and not yet on the line, when it can tell. */
    virtual std::optional<std::size_t> queued_output_bytes() const noexcept { return std::nullopt; }
    /** True once the transport has observed a fatal disconnect or I/O error (EOF, EIO, ENXIO). */
    virtual bool failed() const noexcept { return false; }
};

struct DeviceInputObservation6 {
    bool active = false;
    std::uint64_t timestamp_ticks = 0;
    device_wire6::InputState6 capture{};
};

class Rkd6Endpoint;
/** Snapshot owns deployment, layout, clock and source. No link or live endpoint
 * is consulted during prepare(); its result is consumed exactly once.
 */
class DeviceRestartPreparation6 final : public DevicePlanPreparation {
public:
    rk_result prepare() override;
private:
    friend class Rkd6Endpoint;
    DeviceRestartPreparation6(const Rkd6Endpoint *,std::shared_ptr<const PlanRequest>,
        const rk_robot_runtime_blueprint &,DevicePublicationSettings6,device_wire6::HeldRestart6);
    const Rkd6Endpoint *owner_;
    std::shared_ptr<const PlanRequest> source_;
    std::unique_ptr<const rk_robot_runtime_blueprint> blueprint_;
    std::vector<DeviceActuator6> layout_;
    DevicePublicationSettings6 settings_;
    device_wire6::HeldRestart6 request_;
    PreparedDevicePublication6 publication_;
    bool attempted_=false,consumed_=false;
};

/** Ordinary publication owns the same immutable conversion inputs as a
 * restart. Owner admission checks its captured queue/command generation. */
class DevicePublicationPreparation6 final : public DevicePlanPreparation {
public:
    rk_result prepare() override;
private:
    friend class Rkd6Endpoint;
    DevicePublicationPreparation6(const Rkd6Endpoint *,std::shared_ptr<const PlanRequest>,
        const rk_robot_runtime_blueprint &,DevicePublicationSettings6);
    const Rkd6Endpoint *owner_;
    std::shared_ptr<const PlanRequest> source_;
    std::unique_ptr<const rk_robot_runtime_blueprint> blueprint_;
    std::vector<DeviceActuator6> layout_;
    DevicePublicationSettings6 settings_;
    PreparedDevicePublication6 publication_;
    std::uint64_t generation_=0,revision_=0,replace_ticks_=0,revision_ticks_=0;
    std::uint64_t captured_host_epoch_=0,device_epoch_=0;
    bool captured_epoch_set_=false,reset_source_=false;
    std::optional<DeviceSegment6> head_;
    bool append_=false,attempted_=false,consumed_=false;
};

class RK_API Rkd6Endpoint final : public RobotEndpoint {
public:
    static std::uint64_t minimum_baud(std::uint8_t actuator_count,
        std::uint64_t minimum_segment_ns);
    static std::uint16_t minimum_queue_depth(unsigned baud, std::uint8_t actuator_count,
        std::uint64_t minimum_segment_ns, std::uint64_t link_latency_ns,
        std::uint64_t clock_uncertainty_ns, std::uint64_t processing_allowance_ns);
    static std::shared_ptr<Rkd6Endpoint> attach(std::unique_ptr<Rkd6Transport> transport,
        const rk_robot_runtime_blueprint &blueprint, std::array<std::uint8_t, 16> expected_controller,
        std::uint64_t session, double target_error, std::uint64_t clock_bound_ns,
        std::uint64_t link_latency_ns, std::uint32_t step_tick_hz = 40'000,
        std::uint64_t link_loss_timeout_ns = 500'000'000,
        std::span<const DeviceActuator6> layout = {}, rk_result *error = nullptr, std::span<const DeviceInput6> inputs = {});

    /** Reads a board's own controller id by opening a session no board accepts. */
    static rk_result identify(std::unique_ptr<Rkd6Transport> transport, std::uint64_t session,
        std::array<std::uint8_t, 16> &controller);

    std::optional<DeviceInputObservation6> input_observation(std::string_view switch_id) const;

    rk_result device_input(const char *, rk_device_input_observation &) const override;
    rk_result device_homing_control(const rk_device_homing_control &) override;
    rk_result rebase_counters(const uint32_t *, const double *, uint32_t) override;
    rk_result device_homing_status(uint64_t sequence) const override { return homing_control_status(sequence); }
    rk_result request_homing_scope(std::uint64_t sequence, std::uint64_t scope,
        std::uint8_t action, std::uint8_t first, std::uint8_t second, double skew_bound);
    rk_result request_homing_counter_batch(std::uint64_t sequence, std::uint64_t scope,
        std::uint8_t first, std::uint8_t second, double first_delta, double second_delta);
    rk_result request_homing_side(std::uint64_t sequence, std::uint64_t scope,
        std::uint8_t actuator, bool hold);
    /** STALE_STATE means waiting for acknowledgment; OK means device acceptance. */
    rk_result homing_control_status(std::uint64_t sequence) const;
    rk_result write_output(uint32_t channel, const rk_event_value &value) override;
    rk_result apply(const rk_robot_command &command) override;
    rk_result sample(std::uint64_t timestamp_ns, rk_robot_state &state) override;
    bool reports_safety_state() const noexcept override { return true; }
    /** STATE6 carries actuator positions as 32-bit floats. */
    double observed_position_precision() const noexcept override {
        return std::numeric_limits<float>::epsilon();
    }
    rk_safety_state initial_safety_state() const noexcept override { return RK_SAFETY_EMERGENCY_STOP; }
    bool executes_trajectory_queue() const noexcept override { return true; }
    int32_t diagnostic_code() const noexcept override {
        return queue_revision_mismatch_ ? RK_FAULT_QUEUE_REVISION_MISMATCH :
            clock_.clock_sync_lost() ? RK_FAULT_CLOCK_SYNC_LOST :
            status_.fault == 4 ? RK_FAULT_DUAL_DRIVE_SKEW : 0;
    }
    rk_result submit_device_plan(const PlanRequest &plan, std::uint64_t base_time_ns,
        std::uint64_t owner_now_ns, std::uint64_t committed_through_ns,
        const rk_robot_runtime_blueprint &blueprint) override;
    rk_result capture_device_plan(std::shared_ptr<const PlanRequest>,std::uint64_t base_time_ns,
        std::uint64_t owner_now_ns,const rk_robot_runtime_blueprint &,
        std::shared_ptr<DevicePlanPreparation> &) override;
    rk_result submit_prepared_device_plan(const std::shared_ptr<DevicePlanPreparation> &,
        std::uint64_t base_time_ns,std::uint64_t owner_now_ns,std::uint64_t committed_through_ns,
        const rk_robot_runtime_blueprint &) override;
    /** An immutable restart candidate is prepared once. QUEUE_FULL means only
     * the begin handshake is in flight; no candidate commit has been sent.
     * OK adopts host ownership; the next sample may dispatch its commit.
     */
    rk_result capture_device_restart(std::shared_ptr<const PlanRequest>,std::uint64_t owner_now_ns,
        const rk_robot_runtime_blueprint &,std::shared_ptr<DevicePlanPreparation> &) override;
    rk_result submit_device_restart(const std::shared_ptr<DevicePlanPreparation> &,
        std::uint64_t owner_now_ns, const rk_robot_runtime_blueprint &) override;
    std::optional<DeviceSourceClockObservation> device_source_clock() const noexcept override;
    std::optional<device_wire6::ClockState6> source_clock_observation() const noexcept {
        return observed_clock_;
    }
    const char *fault_reason() const noexcept {
        return queue_revision_mismatch_ ? "queue_revision_mismatch" :
            clock_.clock_sync_lost() ? clock_.fault_reason() :
            status_.fault == 2 ? "trajectory_underflow" :
            status_.fault == 3 ? "device_link_lost" :
            status_.fault == 4 ? "dual_drive_skew" :
            status_.fault != 0 ? "device_stopped" : nullptr;
    }
    std::uint64_t committed_until_ticks() const noexcept { return committed_until_ticks_; }
    std::pair<std::size_t, std::size_t> bookkeeping_counts() const noexcept {
        return {sent_.size(), chunk_timings_.size()};
    }

private:
    friend class VirtualDeviceEndpoint;
    Rkd6Endpoint(std::unique_ptr<Rkd6Transport>, device_wire6::SessionAck6,
        double target_error, std::uint64_t clock_bound_ns, std::uint64_t link_latency_ns,
        std::vector<DeviceActuator6> layout, std::uint32_t joint_count);
    bool configure_feedback(const rk_robot_runtime_blueprint &blueprint);
    void reconstruct_feedback(rk_robot_state &state) const;
    bool send_record(std::uint8_t kind, std::span<const std::uint8_t> payload);
    bool send_segment(const DeviceSegment6 &segment);
    bool send_commit(std::uint64_t through_ticks);
    bool clock_commit_ready(std::uint64_t through_ticks) const;
    void poll_frames(std::uint64_t owner_now_ns);
    void pump_queue();
    /** How long the line takes to send what it already holds. */
    std::uint64_t link_drain_ns() const noexcept;
    /**
      How long the host may stall, from a garbage collection or the scheduler, while
      the device keeps moving on what is committed. Path beyond it stays replaceable.
    **/
    static constexpr std::uint64_t kStallAllowanceNs = 500'000'000;
    /** How far ahead of the device's path clock a commit is sent. */
    std::uint64_t commit_margin_ns() const noexcept;
    /**
      The most the line may hold when segments are sent: a commit due then is
      seen up to an owner period late, waits for the line, and crosses the link
      within the margin it was due at.
    **/
    std::uint64_t segment_backlog_budget_ns() const noexcept;
    /** Whether `segment` can go now and the line still clear within the budget. */
    bool link_has_room(const DeviceSegment6 &segment) const noexcept;
    void send_due_commit();

    std::unique_ptr<Rkd6Transport> transport_;
    device_wire6::SessionAck6 ack_{};
    std::vector<DeviceActuator6> layout_;
    std::uint32_t joint_count_ = 0;
    DeviceFeedbackProjection6 feedback_;
    ClockEstimator6 clock_;
    double target_error_;
    std::uint64_t link_latency_ns_;
    std::uint64_t owner_period_ns_ = 10'000'000;
    /** The owner time last seen, and when the line finishes sending what was given to it. */
    std::uint64_t now_ns_ = 0;
    std::uint64_t link_free_at_ns_ = 0;
    /** Bytes sent since the session began; the device's status reports how many arrived. */
    std::uint64_t sent_bytes_ = 0;
    /** When the last status arrived, and whether one has. */
    std::uint64_t status_at_ns_ = 0;
    bool has_status_ = false;
    std::uint64_t host_epoch_ns_ = 0;
    std::uint64_t device_epoch_ticks_ = 0;
    bool epoch_set_ = false;
    std::optional<device_wire6::ClockWindow6> clock_window_;
    std::optional<device_wire6::ClockState6> pending_clock_, observed_clock_;
    std::optional<device_wire6::HeldState6> held_state_;
    struct HeldRestartPublication {
        std::shared_ptr<DeviceRestartPreparation6> preparation;
        std::optional<bool> begin_accepted;
        std::uint64_t last_sent_ns=0;
        bool adopted=false, cancelled=false, commit_refused=false;
    };
    std::unique_ptr<HeldRestartPublication> held_restart_;
    DeviceLink6 publication_link(const rk_robot_runtime_blueprint &) const;
    bool restart_waiting_for_source() const noexcept;
    std::uint64_t queue_cursor_ticks() const noexcept;
    bool send_restart_begin();

    std::uint64_t publication_generation_ = 0;
    std::uint64_t revision_ = 0;
    std::uint64_t revision_boundary_ticks_ = 0;
    bool queue_revision_mismatch_ = false;
    bool clock_stop_pending_ = false;
    bool clock_source_final_rest_ = false;
    // Immutable derivative ownership for one continuous admitted source. Sync
    // refinements may move tick boundaries, never independently retime a seam.
    std::optional<double> clock_source_scale_;
    std::uint64_t committed_until_ticks_ = 0;
    device_wire6::QueueStatus6 status_{};
    device_wire6::State6Header state_header_{};
    std::array<device_wire6::ActuatorState6, device_wire6::MAX_ACTUATORS> actuators_{};
    std::array<device_wire6::InputState6, 64> inputs_{};
    std::vector<DeviceInput6> input_layout_;
    std::uint64_t output_sequence_ = 0;
    std::uint64_t control_sequence_ = 0;
    std::uint64_t control_scope_ = 0;
    std::uint64_t control_sent_ns_ = 0;
    std::uint64_t control_timeout_ns_ = 500'000'000;
    std::optional<bool> control_accepted_;
    std::optional<device_wire6::HomingCounterBatch6> counter_batch_;
    struct PendingRebase {
        std::array<std::uint32_t, 2> joints;
        std::array<double, 2> deltas;
        std::uint64_t sequence;
    };
    std::optional<PendingRebase> pending_rebase_;
    std::array<double, 64> counter_origins_{};
    std::uint64_t counter_state_sequence_ = 0;
    bool counter_state_pending_ = false;
    bool homing_stop_pending_ = false;
    bool stop_failed_ = false;
    bool has_state_ = false;
    std::uint64_t last_state_at_ns_ = 0;
    std::array<device_wire6::Sensor6Header, RK_MAX_SENSORS> sensor_headers_{};
    std::array<std::array<float, RK_MAX_SENSOR_VALUES>, RK_MAX_SENSORS> sensor_values_{};
    std::array<std::uint64_t, RK_MAX_SENSORS> sensor_received_ns_{};
    std::deque<DeviceSegment6> pending_;
    std::vector<DeviceSegment6> sent_;
    /** Last fully executed rest endpoint, in the board's polynomial float frame. */
    std::vector<double> drained_position_;
    std::size_t next_commit_ = 0;
    // Per-segment timing preserves conservative device duration rounding in
    // progress, captures, commits, events, and replacement boundaries.
    struct ChunkTiming {
        std::uint64_t host_path_start_ns;
        std::uint64_t device_start_ticks;
        std::uint64_t host_duration_ns;
        std::uint64_t device_duration_ticks;
    };
    std::deque<ChunkTiming> chunk_timings_;
    /** Events sent and not yet passed, to resend when a replacement reopens their stretch. */
    std::vector<device_wire6::Event6> sent_events_;
    /** Device ticks of the queued path at `path_ns`, or 0 when no chunk covers it. */
    std::optional<std::uint64_t> device_ticks_at(std::uint64_t path_ns) const noexcept;
    struct PlanTag {
        std::uint64_t plan_id;
        std::uint64_t start_ticks;
        std::uint64_t end_ticks;
        std::uint64_t duration_ns;
        std::uint64_t host_start_ns;
    };
    std::vector<PlanTag> plan_tags_;
    struct QualificationRow {
        std::uint64_t start_ticks;
        std::uint64_t duration_ticks;
        std::uint64_t duration_ns;
    };
    /** Retired rows fold into a bounded scheduler state; appends retain their refill debt. */
    std::optional<BufferedLinkQualification6> qualification_prefix_;
    std::deque<QualificationRow> qualification_rows_;
    std::uint64_t path_time_ns(std::uint64_t device_ticks) const noexcept;
};

} // namespace robotkit
