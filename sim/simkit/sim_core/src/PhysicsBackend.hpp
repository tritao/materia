#pragma once

#include "nativekit_sim.h"
#include "BrakeState.hpp"

#include <array>
#include <cstdint>
#include <memory>
#include <limits>
#include <vector>

namespace nksim {

struct BackendShapePart {
    std::uint32_t type = 0;
    std::array<double, 4> parameters{};
    std::vector<float> vertices;
    std::array<double, 3> position{};
    std::array<double, 4> rotation{0.0, 0.0, 0.0, 1.0};
    double margin = 0.0;
    double gap = 0.0;
    /** Contact surface; zero fields keep the backend default (see nksim_surface). */
    std::uint32_t friction_dimensions = 0;
    std::array<double, 3> friction{};
    double contact_time_constant = 0.0;
    double contact_damping_ratio = 0.0;
    std::uint32_t contact_filter = NKSIM_CONTACT_LAYERS;
};

struct BackendContactPair {
    std::uint64_t body_a = 0;
    std::uint32_t part_a = 0;
    std::uint64_t body_b = 0;
    std::uint32_t part_b = 0;
    BackendShapePart surface; /**< Only its surface fields are read. */
};

struct BackendBodyDesc {
    std::uint32_t motion_type = NKSIM_MOTION_STATIC;
    double mass = 0.0;
    std::uint32_t shape_type = 0;
    std::array<double, 4> shape_parameters{};
    std::vector<float> shape_vertices;
    std::vector<BackendShapePart> shape_parts;
    std::array<double, 3> position{};
    std::array<double, 4> rotation{0.0, 0.0, 0.0, 1.0};
    std::uint32_t collision_layer = 0;
    std::uint32_t collision_mask = 0;
    std::uint64_t rest_contact_group = 0;
    bool has_inertial_properties = false;
    std::array<double, 3> center_of_mass{};
    std::array<double, 9> inertia_tensor{};
};

struct BackendBodyState {
    std::uint64_t backend_body = 0;
    std::array<double, 3> position{};
    std::array<double, 4> rotation{0.0, 0.0, 0.0, 1.0};
    std::array<double, 3> linear_velocity{};
    std::array<double, 3> angular_velocity{};
    std::uint32_t sleeping = 0;
};

/** A kinematic body's rigid relation to a carrier measured inside the physics step. */
struct BackendBodyCarrier {
    std::uint64_t carrier = 0;
    std::array<double, 3> position{};
    std::array<double, 4> rotation{0.0, 0.0, 0.0, 1.0};
};

struct BackendBodyForce {
    std::uint64_t backend_body = 0;
    std::array<double, 3> force{};
    std::array<double, 3> torque{};
};

struct BackendJointDesc {
    std::uint32_t type = 0;
    std::uint64_t body_a = 0;
    std::uint64_t body_b = 0;
    std::array<double, 3> anchor_a{};
    std::array<double, 3> anchor_b{};
    std::array<double, 3> axis_a{};
    double lower_limit = 0.0;
    double upper_limit = 0.0;
    double max_force = 0.0;
    /** Joint-frame orientation relative to body_a/body_b. */
    std::array<double, 4> rotation_a{0.0, 0.0, 0.0, 1.0};
    std::array<double, 4> rotation_b{0.0, 0.0, 0.0, 1.0};
    double armature = 0.0;
    double damping = 0.0;
    double friction_loss = 0.0;
    double limit_time_constant = 0.0;
    double limit_damping_ratio = 0.0;
    std::array<double, 5> limit_impedance{};
    /** NKSIM_JOINT_HELICAL: advance per revolution, and the helix's spring and advance armature. */
    double lead = 0.0;
    double lead_stiffness = 0.0;
    double lead_damping_ratio = 0.0;
    double lead_armature = 0.0;
    /** Constant effort along the coordinate that no controller commands (a counterbalance); zero is none. */
    double bias_force = 0.0;
};

struct BackendJointState {
    std::uint64_t backend_joint = 0;
    double position = 0.0;
    double velocity = 0.0;
    double effort = 0.0;
    bool brake_released = false;
};

struct BackendJointTarget {
    std::uint64_t backend_joint = 0;
    std::uint32_t mode = 0;
    double target = 0.0;
    double max_force = 0.0;
    /* NKSIM_JOINT_TARGET_SERVO terms. */
    double velocity = 0.0;
    double stiffness = 0.0;
    double damping = 0.0;
    double feedforward = 0.0;
    double end_position = 0.0;
    double end_velocity = 0.0;
    double reference_duration = 0.0;
    double gravity_compensation = 0.0;
};

struct BackendComplianceCoordinate { std::uint64_t joint; double gradient; };
struct BackendComplianceSpring { double compliance; std::vector<BackendComplianceCoordinate> coordinates; };

struct BackendJointCoupling {
    std::uint64_t leader = 0;
    std::uint64_t follower = 0;
    double ratio = 0.0;
    double offset = 0.0;
    double stiffness = 0.0;
    double damping_ratio = 0.0;
};

struct BackendClosure {
    std::uint32_t type = 0;
    std::uint64_t body_a = 0;
    std::uint64_t body_b = 0;
    std::array<double, 3> anchor_a{};
    std::array<double, 3> axis_a{};
};

struct BackendContact {
    std::uint64_t body_a = 0;
    std::uint64_t body_b = 0;
    std::int32_t part_a = -1;
    std::int32_t part_b = -1;
    std::array<double, 3> position{};
    /** Unit normal from body_a toward body_b. */
    std::array<double, 3> normal{};
    double distance = 0.0;
    bool active = false;
    /** Wrench acting on body_a, expressed in world axes at position. */
    std::array<double, 3> force_on_body_a{};
    std::array<double, 3> torque_on_body_a{};
    bool wrench_valid = false;
};

/** Internal backend contract. It is intentionally not part of the C ABI. */
class PhysicsBackend {
public:
    virtual ~PhysicsBackend() = default;

    /** Every backend declares a concrete level. Test is diagnostic only; it
     * cannot satisfy engineering checks by numeric ordering of enum values. */
    virtual std::uint32_t default_fidelity() const noexcept = 0;
    virtual bool supports_fidelity(std::uint32_t fidelity) const noexcept {
        return fidelity != NKSIM_FIDELITY_BACKEND_DEFAULT && fidelity == default_fidelity();
    }
    virtual nksim_result initialize(const nksim_world_desc &desc) = 0;
    /** `NKSIM_WORLD_FEATURE_*` flags of what this backend simulates beyond rigid joints. */
    virtual std::uint32_t features() const noexcept { return 0; }
    /** Relative position roundoff allowance; excludes physical constraint compliance. Zero when exact. */
    virtual double position_precision() const noexcept { return 16.0 * std::numeric_limits<double>::epsilon(); }

    virtual nksim_result body_create(const BackendBodyDesc &desc,
                                     std::uint64_t *out_body) = 0;
    virtual nksim_result body_destroy(std::uint64_t body) = 0;
    virtual nksim_result body_set_state(std::uint64_t body,
                                        const BackendBodyState &state) = 0;
    /** Reset a constrained body's joint coordinate rather than independently teleporting it. */
    virtual nksim_result body_reset_state(std::uint64_t body, const BackendBodyState &state) {
        return body_set_state(body, state);
    }
    /** Atomically replace geometry/material properties without changing IDs,
        rest frames, joints, exclusions or live state. Not a staged operation. */
    virtual nksim_result body_reconfigure(std::uint64_t, const BackendBodyDesc &) {
        return NKSIM_ERROR_UNSUPPORTED;
    }
    virtual nksim_result body_set_carrier(std::uint64_t body,
                                          const BackendBodyCarrier &carrier) = 0;
    /** Changes the inertial mass of a free environment body, preserving its geometry and velocity. */
    virtual nksim_result body_set_mass(std::uint64_t, double) { return NKSIM_ERROR_UNSUPPORTED; }
    /** Excludes contacts between two bodies for this compiled world. */
    virtual nksim_result body_exclude_pair(std::uint64_t, std::uint64_t) { return NKSIM_ERROR_UNSUPPORTED; }
    /** Switch a free body's dynamics without changing the compiled topology. */
    virtual nksim_result body_set_motion_type(std::uint64_t, std::uint32_t, double) {
        return NKSIM_ERROR_UNSUPPORTED;
    }
    virtual nksim_result apply_forces(const BackendBodyForce *forces,
                                      std::uint32_t count) = 0;

    virtual nksim_result joint_create(const BackendJointDesc &desc,
                                      std::uint64_t *out_joint) = 0;
    virtual nksim_result joint_destroy(std::uint64_t joint) = 0;
    virtual nksim_result joint_configure_brake(std::uint64_t joint, BrakeParameters parameters) = 0;
    virtual nksim_result joint_set_brake_release(std::uint64_t joint, bool energized) = 0;
    virtual nksim_result set_coupling_law(std::uint64_t, std::uint64_t, std::vector<BackendComplianceSpring>) {
        return NKSIM_ERROR_UNSUPPORTED;
    }
    virtual nksim_result joint_couple(const BackendJointCoupling &coupling) = 0;
    virtual nksim_result closure_create(const BackendClosure &closure) = 0;
    /** Backends without explicit pairs keep their own contact rules. */
    virtual nksim_result contact_pair_create(const BackendContactPair &) { return NKSIM_OK; }
    /** Exactly these pairs of `bodies` never collide with each other (see nksim_world_set_exclusions). */
    virtual nksim_result exclusions_set(const std::vector<std::uint64_t> &,
                                        const std::vector<std::pair<std::uint64_t, std::uint64_t>> &) {
        return NKSIM_OK;
    }
    virtual nksim_result set_joint_targets(const BackendJointTarget *targets,
                                           std::uint32_t count) = 0;

    // Runtime owners can stage a connected topology and ask backends that
    // compile whole models (such as MuJoCo) to rebuild only once.
    virtual nksim_result begin_topology_update() { return NKSIM_OK; }
    virtual nksim_result end_topology_update() { return NKSIM_OK; }

    virtual nksim_result configure_integration(std::uint32_t) { return NKSIM_OK; }
    virtual nksim_result step(double dt, std::uint32_t substeps) = 0;
    virtual nksim_result read_body_states(BackendBodyState *states,
                                          std::uint32_t count) = 0;
    virtual nksim_result read_joint_states(BackendJointState *states,
                                           std::uint32_t count) = 0;
    virtual nksim_result joint_set_state(std::uint64_t, double, double) {
        return NKSIM_ERROR_UNSUPPORTED;
    }
    virtual nksim_result read_contacts(std::vector<BackendContact> &out) {
        out.clear();
        return NKSIM_OK;
    }
};

std::unique_ptr<PhysicsBackend> make_test_physics_backend();

} // namespace nksim
