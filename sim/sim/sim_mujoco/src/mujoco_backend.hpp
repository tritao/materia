#pragma once

#include "nativekit_sim_mujoco.h"

#include "KinematicCarrier.hpp"
#include "PhysicsBackend.hpp"
#include "contact_reach.hpp"
#include "internal.hpp"
#include "model_cache.hpp"
#include "servo_feedforward.hpp"

#include <mujoco/mujoco.h>

#include <array>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <limits>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

namespace nksim_mujoco {

constexpr double velocity_response_rate = 50.0;

/** Every mj_geomDistance call this process has made, for tests of the proximity filter. */
inline std::atomic<std::uint64_t> distance_call_count{0};

/** Every model this process has had MuJoCo compile rather than reused, for tests. */
inline std::atomic<std::uint64_t> compile_count{0};

using Vec3 = std::array<double, 3>;
using Quat = std::array<double, 4>;

struct BodyRecord {
    nksim::BackendBodyDesc desc{};
    nksim::BackendBodyState state{};
    std::string name;
    double free_mass = 0.0;
    std::array<double, 3> free_inertia{};
    std::array<double, 3> free_center{};
    std::array<double, 4> free_rotation{};
    bool free_inertia_saved = false;
    nksim::KinematicCarrier carrier;
    /** This body's index in the compiled model, -1 while it is not in it. */
    int model_id = -1;
};

// A held free body may become dynamic again without another rebuild, so it keeps its contacts with static bodies.
inline bool can_be_dynamic(const BodyRecord &body) {
    return body.desc.motion_type == NKSIM_MOTION_DYNAMIC ||
        (body.desc.motion_type == NKSIM_MOTION_KINEMATIC && body.free_inertia_saved);
}

constexpr double kTwoPi = 6.28318530717958647692;

struct JointRecord {
    nksim::BackendJointDesc desc{};
    nksim::BackendJointState state{};
    std::string name;
    std::uint32_t target_mode = 0;
    double target = 0.0;
    double target_max_force = 0.0;
    // NKSIM_JOINT_TARGET_SERVO terms.
    double target_velocity = 0.0;
    double target_stiffness = 0.0;
    double target_damping = 0.0;
    double target_feedforward = 0.0;
    double gravity_compensation = 0.0;
    double end_position = 0.0;
    double end_velocity = 0.0;
    double reference_duration = 0.0;
    double reference_epoch = 0.0;
    std::optional<nksim::BrakeState> brake;
    /** NKSIM_JOINT_HELICAL: the advance coordinate, kept across recompilation like `state`. */
    double advance = 0.0;
    double advance_velocity = 0.0;
    /** This joint's indices in the compiled model, -1 for whatever it has none of. */
    int model_id = -1;
    int model_advance = -1;
    int model_servo = -1;
    int model_motor = -1;
};

inline double dot(const Vec3 &a, const Vec3 &b) {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

inline Vec3 cross(const Vec3 &a, const Vec3 &b) {
    return {a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0]};
}

inline Vec3 subtract(const Vec3 &a, const Vec3 &b) {
    return {a[0] - b[0], a[1] - b[1], a[2] - b[2]};
}

inline Vec3 add(const Vec3 &a, const Vec3 &b) {
    return {a[0] + b[0], a[1] + b[1], a[2] + b[2]};
}

inline Vec3 normalize(Vec3 value, const Vec3 &fallback = {1.0, 0.0, 0.0}) {
    const auto length = std::sqrt(dot(value, value));
    if (!std::isfinite(length) || length < 1e-12)
        return fallback;
    for (auto &component : value)
        component /= length;
    return value;
}

inline Quat normalize(Quat value) {
    const auto length = std::sqrt(value[0] * value[0] + value[1] * value[1] +
                                   value[2] * value[2] + value[3] * value[3]);
    if (!std::isfinite(length) || length < 1e-12)
        return {0.0, 0.0, 0.0, 1.0};
    for (auto &component : value)
        component /= length;
    return value;
}

inline Quat rotation_from_z(Vec3 normal) {
    normal = normalize(normal, {0.0, 0.0, 1.0});
    const auto scalar = 1.0 + normal[2];
    if (scalar < 1e-12)
        return {1.0, 0.0, 0.0, 0.0};
    return normalize({-normal[1], normal[0], 0.0, scalar});
}

inline Quat conjugate(const Quat &value) {
    return {-value[0], -value[1], -value[2], value[3]};
}

inline Quat multiply(const Quat &a, const Quat &b) {
    return {
        a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1],
        a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0],
        a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3],
        a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2],
    };
}

inline Vec3 rotate(const Quat &rotation, const Vec3 &value) {
    const Quat vector{value[0], value[1], value[2], 0.0};
    const auto rotated = multiply(multiply(rotation, vector), conjugate(rotation));
    return {rotated[0], rotated[1], rotated[2]};
}

// Nominal mass/inertia given to a KINEMATIC root's free joint (see
// configure_body). Chosen well above any plausible dynamic payload so a
// contact impulse against it approximates what an immovable obstacle
// moving at the same velocity would give; the body's own qpos/qvel are
// re-pinned to the prescribed trajectory every substep regardless (see
// step()), so these values never affect this body's own motion.
constexpr double kKinematicBodyMass = 1000.0;

// The incremental rotation a body with constant LOCAL-frame angular
// velocity `local_angular_velocity` accumulates over `dt`, matching
// mju_quatIntegrate's own convention exactly (vendored MuJoCo,
// engine_util_spatial.c: "quat = quat * qrot(vel*dt)", i.e. a right
// multiply by an axis-angle quaternion built from the LOCAL angular
// velocity) — mj_integratePosInd (engine_support.c) applies a free
// joint's qpos update the same way, so placing this body's qpos with the
// identical formula keeps step()'s per-substep placement consistent with
// what MuJoCo's own integrator would produce.
inline Quat axis_angle(const Vec3 &local_angular_velocity, double dt) {
    const auto length = std::sqrt(dot(local_angular_velocity, local_angular_velocity));
    if (!std::isfinite(length) || length < 1e-12)
        return {0.0, 0.0, 0.0, 1.0};
    const auto angle = length * dt;
    const auto axis = normalize(local_angular_velocity);
    const auto half = angle * 0.5;
    return {axis[0] * std::sin(half), axis[1] * std::sin(half), axis[2] * std::sin(half),
            std::cos(half)};
}

/**
 * One simulated world in MuJoCo. Its members are defined by topic: mujoco_backend.cpp holds the world's records and
 * the interface over them, mujoco_model.cpp compiles those records into a MuJoCo model, and mujoco_dynamics.cpp steps it.
 */
class MujocoBackend final : public nksim::PhysicsBackend {
public:
    ~MujocoBackend() override;
    nksim_result initialize(const nksim_world_desc &desc) override;
    nksim_result begin_topology_update() override;
    nksim_result end_topology_update() override;
    nksim_result body_create(const nksim::BackendBodyDesc &desc,
                             std::uint64_t *out_body) override;
    nksim_result body_destroy(std::uint64_t id) override;
    nksim_result body_set_state(std::uint64_t id,
                                const nksim::BackendBodyState &state) override;
    nksim_result body_reset_state(std::uint64_t id,
                                  const nksim::BackendBodyState &state) override;
    nksim_result set_body_state_impl(std::uint64_t id,
                                    const nksim::BackendBodyState &state, bool resetting);
    nksim_result body_reconfigure(std::uint64_t id, const nksim::BackendBodyDesc &desc) override;
    nksim_result body_set_mass(std::uint64_t id, double mass) override;
    nksim_result body_exclude_pair(std::uint64_t first, std::uint64_t second) override;
    nksim_result body_set_motion_type(std::uint64_t id, std::uint32_t motion_type,
                                      double) override;
    nksim_result body_set_carrier(std::uint64_t id, const nksim::BackendBodyCarrier &relation) override;
    void update_body_collision_masks();

    /** Tells the contact filter whether a body's geoms belong to a body that is, or can become, dynamic. */
    void mark_geoms(std::uint64_t body_id);
    nksim_result apply_forces(const nksim::BackendBodyForce *forces,
                              std::uint32_t count) override;
    nksim_result joint_create(const nksim::BackendJointDesc &desc,
                              std::uint64_t *out_joint) override;
    nksim_result joint_destroy(std::uint64_t id) override;
    nksim_result joint_configure_brake(std::uint64_t id, nksim::BrakeParameters parameters) override;
    nksim_result joint_set_brake_release(std::uint64_t id, bool energized) override;

    std::uint32_t default_fidelity() const noexcept override { return NKSIM_FIDELITY_PHYSICAL; }
    bool supports_fidelity(std::uint32_t value) const noexcept override {
        return value == NKSIM_FIDELITY_PHYSICAL || value == NKSIM_FIDELITY_IDEAL;
    }
    std::uint32_t features() const noexcept override {
        return ideal ? 0 : NKSIM_WORLD_FEATURE_COMPLIANT_COUPLINGS;
    }
    double position_precision() const noexcept override {
        // qpos is mjtNum. Preserve the runtime's sixteen representation roundoffs at the coordinate scale, not opt.tolerance:
        // the latter is a dimensionless optimization stopping criterion. Soft limits still require model overtravel.
        return 16.0 * std::numeric_limits<mjtNum>::epsilon();
    }
    nksim_result joint_couple(const nksim::BackendJointCoupling &coupling) override;
    nksim_result set_coupling_law(std::uint64_t leader, std::uint64_t follower,
                                  std::vector<nksim::BackendComplianceSpring> springs) override;
    nksim_result closure_create(const nksim::BackendClosure &closure) override;
    nksim_result contact_pair_create(const nksim::BackendContactPair &pair) override;
    nksim_result exclusions_set(const std::vector<std::uint64_t> &set,
                                const std::vector<std::pair<std::uint64_t, std::uint64_t>> &pairs) override;
    nksim_result set_joint_targets(const nksim::BackendJointTarget *targets,
                                   std::uint32_t count) override;

    // A KINEMATIC root's target for this whole outer step was already
    // written into its free joint's qpos/qvel by body_set_state (called by
    // World::refresh_kinematic_bodies before World's own call into
    // backend->step()), via the same set_free_body_state() path a DYNAMIC
    // free body uses. Left there for the whole step, the body would sit
    // still through every substep — the exact "teleport" bug this backend
    // used to have. kinematic_drives() below instead re-derives, for a
    // given substep, the pose that lies `remaining` seconds before that
    // known end pose along the constant twist the caller supplied
    // (position extrapolates linearly; rotation undoes axis_angle(), the
    // exact inverse of the forward integration MuJoCo's own free joint
    // uses — see axis_angle()'s comment), so placing it before every
    // mj_step() call makes the body move smoothly across the step and lets
    // the contact solver see its true instantaneous velocity.
    struct KinematicDrive {
        int qpos_adr = 0;
        int qvel_adr = 0;
        Vec3 position{};
        Quat rotation{0.0, 0.0, 0.0, 1.0};
        Vec3 linear_velocity{};
        Vec3 local_angular_velocity{};
    };
    nksim::BackendBodyState actual_body_state(std::uint64_t id) const;

    /** Follow current articulated carriers, including nested held rigid trees. */
    nksim_result place_carriers(double phase, double dt);
    std::vector<KinematicDrive> kinematic_drives() const;
    void place_kinematic_drives(const std::vector<KinematicDrive> &drives, double remaining);
    nksim_result configure_integration(std::uint32_t integrator) override;

    static constexpr double holding_cost_tolerance = 1e-12;
    void resolve_noslip_tolerance();

    bool uses_stiction_bias() const { return model->opt.noslip_iterations > 0 && splits_step(); }

    /** Whether mj_step1 and mj_step2 make the whole step; RK4 keeps its own intermediate evaluations. */
    bool splits_step() const { return model->opt.integrator != mjINT_RK4; }

    bool discrete() const { return model->opt.integrator == mjINT_DISCRETE; }

    /**
     * Gives the no-slip pass the response of the bodies as the belts and leads couple them. MuJoCo assembles it from
     * the part of the discrete metric its factor covers, B, which keeps a tendon's own diagonal but not its coupling
     * between joints, E. The pass would then hold a brake or a grip against an acceleration the step does not take, and
     * what it holds would creep. With H = B + E the missing part of J inv(H) J' is -J inv(H) E inv(B) J'.
     */
    void couple_noslip_response();
    void multiply_jacobian(const std::vector<mjtNum> &velocity, mjtNum *rows) const;

    /**
     * Finishes the forward pass after prepare_contact_step() with the contact references corrected. MuJoCo builds the
     * references from the position and velocity stages, except under the discrete integrator, where they need the
     * drives' share of the metric and so follow the actuation.
     */
    void solve_with_contact_bias();

    /** Solves the prepared contacts with their references corrected, and advances the state. */
    void advance_with_contact_bias();
    void grow_contact_arena(std::size_t required);
    void prepare_contact_step();
    void correct_stiction_acceleration_bias();
    void forward_with_contact_bias();
    /** Calls `visit(address, bytes)` for all that may change without a rebuild and that poses, contacts and forces before
     * the solve derive from. */
    template <typename Visit>
    void each_derivation_input(Visit &&visit) const;
    /** Whether the last forward pass derived exactly what a step from here would derive first. */
    bool derivation_current() const;
    void record_derivation();
    nksim_result step(double dt, std::uint32_t substeps) override;
    nksim_result read_body_states(nksim::BackendBodyState *states,
                                  std::uint32_t count) override;
    nksim_result joint_set_state(std::uint64_t id, double position, double velocity) override;
    nksim_result read_joint_states(nksim::BackendJointState *states,
                                   std::uint32_t count) override;
    bool failed_dynamics() const;
    nksim_result read_contacts(std::vector<nksim::BackendContact> &out) override;

    /** The model being stepped, for tests; null after a topology MuJoCo refused. */
    const mjModel *compiled_model() const { return model; }

private:
    void clear_topology_backup() noexcept;
    const JointRecord *parent_joint(std::uint64_t body_id) const;
    std::uint64_t parent_joint_id(std::uint64_t body_id) const;
    bool has_children(std::uint64_t body_id) const;
    bool has_articulated_descendants(std::uint64_t body_id) const;
    bool free_kinematic_root(std::uint64_t body_id) const;
    bool would_create_cycle(std::uint64_t parent, std::uint64_t child) const;
    nksim_result validate_topology() const;
    nksim_result rebuild(std::optional<double> preserved_clock = std::nullopt);

    struct ServoReference { double position, velocity, acceleration; };

    /** What a streamed target asks for now, or `ahead` seconds from now. */
    ServoReference servo_reference(const JointRecord &joint, double ahead = 0.0) const;
    void rebuild_drive_coordinates();
    void generic_coupled_accelerations(std::vector<mjtNum> &qacc_desired);
    void servo_inertia_feedforward(const std::vector<mjtNum> &bias_forces);
    void rebuild_brake_responses();

    /**
     * The damper to give a belt's tendon for it to damp as `damping` does. The discrete integrator takes the spring's
     * force at the end of the step, where it opposes the velocity as a damper of the step times the stiffness would.
     * Take that out of the belt's own damper: the metric keeps the stiffness, which is what holds the step stable.
     */
    double spring_damper(double stiffness, double damping) const {
        return discrete() ? damping - model->opt.timestep * stiffness : damping;
    }

    /**
     * The longest step the belts' springs allow, seconds. Taken explicitly a spring has to be stepped at the pace of
     * its light pulley, at the stiffest it can become. The discrete integrator is stable at any step, so it follows the
     * load the belt moves, at the stiffness the belt has now.
     */
    double belt_interval();
    bool update_position_stiffness();

    // Whether a coupling is a spring to simulate: any stiffness. Only a stiffness of zero is an ideal constraint; a damping
    // ratio of zero is an undamped spring.
    bool is_spring(const nksim::BackendJointCoupling &term) const { return !ideal && term.stiffness > 0.0; }
    double carried_inverse(std::uint64_t held) const;
    void rebuild_hold_interval();
    void rebuild_coupling_responses();
    /** Builds `spec` from the live records. */
    nksim_result build_spec();
    ModelKey model_key() const;
    bool meets_environment() const;
    /** Works out which pairs of bodies never collide. */
    void find_excludes();
    void install_excludes();
    int pair_signature(std::uint64_t first, std::uint64_t second) const;
    void drop_contact_pairs(const std::vector<int> &signatures);
    nksim_result update_excludes();
    nksim_result apply_excludes(const std::set<std::pair<std::uint64_t, std::uint64_t>> &previous);
    void find_proximity_candidates();
    /** Derives the restored pose, but solves no contact in it. */
    void derive_unsolved();
    nksim_result add_contact_pairs();
    nksim_result add_joint_actuators();
    nksim_result add_helix(mjsBody &body, const JointRecord &record, std::uint64_t joint_id, const mjsJoint &hinge);
    nksim_result add_body(std::uint64_t id, mjsBody *parent,
                          std::unordered_set<std::uint64_t> &added);
    nksim_result configure_body(mjsBody &body,
                                       std::uint64_t body_id,
                                       const nksim::BackendBodyDesc &desc,
                                       const JointRecord *incoming,
                                       bool kinematic_root);
    void restore_model_state();

    /** Records each helix's live advance before the model is rebuilt. */
    void capture_advances();

    /** Brings derived quantities (positions, contacts, bias forces) up to date with queued state writes. */
    void refresh_derived();
    void set_free_body_state(int body_id, const nksim::BackendBodyState &state);

    bool ideal_source(const JointRecord &joint) const {
        const double limit = joint.target_max_force != 0.0 ? joint.target_max_force : joint.desc.max_force;
        return ideal && (joint.target_mode == NKSIM_JOINT_TARGET_POSITION ||
            joint.target_mode == NKSIM_JOINT_TARGET_SERVO) && limit >= 0.0;
    }
    void update_ideal_sources();
    void apply_joint_targets();

    int model_body_id(std::uint64_t id) const noexcept {
        const auto found = bodies.find(id);
        if (found == bodies.end() || !model)
            return -1;
        return found->second.model_id;
    }

    int model_joint_id(const JointRecord &joint) const noexcept {
        return model ? joint.model_id : -1;
    }

    /** A helical joint's advance: a slide on the same body, beside the hinge that is its coordinate. */
    int model_advance_id(const JointRecord &joint) const noexcept {
        return model ? joint.model_advance : -1;
    }

    /** Resolves every record's names in the model just compiled. Stepping reads these thousands of times a second. */
    void resolve_model_ids();

    mjSpec *spec = nullptr;
    mjModel *model = nullptr;
    mjData *data = nullptr;
    std::unordered_map<std::uint64_t, BodyRecord> bodies;
    std::map<int, std::uint64_t> body_ids;
    std::unordered_map<int, std::pair<std::uint64_t, std::int32_t>> geom_owner;
    struct ProximityCandidate { int first; int second; double detection; };
    std::vector<ProximityCandidate> proximity_candidates;
    std::set<std::pair<std::uint64_t, std::uint64_t>> real_excludes;
    std::set<std::pair<std::uint64_t, std::uint64_t>> manual_excludes;
    /** The storage behind mjModel::exclude_signature. */
    std::vector<int> exclude_signatures;
    std::vector<std::uint64_t> body_order;
    std::unordered_map<std::uint64_t, JointRecord> joints;
    std::vector<std::uint64_t> joint_order;
    /** True when the couplings, read as terms of their followers, depend on themselves. */
    bool couplings_cyclic() const;
    struct PositionCoordinate { int qpos; int dof; double gradient; };
    struct PositionCompliance { double compliance; std::vector<PositionCoordinate> coordinates; };
    struct PositionSpringTerm { double stiffness; double damping; std::vector<PositionCompliance> law; };
    struct PositionSpringResponse {
        int tendon = -1;
        int follower_qpos = -1;
        double offset = 0.0;
        double load_inverse = 0.0;
        bool variable = false;
        std::vector<std::pair<int, double>> leaders;
        std::vector<PositionSpringTerm> parts;
    };
    std::map<std::pair<std::uint64_t, std::uint64_t>, std::vector<nksim::BackendComplianceSpring>> coupling_laws;
    std::vector<PositionSpringResponse> position_springs;
    struct ConstantSpring { int tendon; double stiffness; double damping; double load_inverse; };
    std::vector<ConstantSpring> constant_springs;
    /** How far a belt's load may turn in its vibration in one implicit step: its frequency stays within a few percent. */
    static constexpr double kLoadRadiansPerStep = 0.3;
    std::vector<double> position_force, next_position_force;
    std::vector<nksim::BackendJointCoupling> couplings;
    // How the solver treats a rigid coupling's equality: MuJoCo's standard reference, a time constant and a damping
    // ratio, floored at two steps.
    struct CouplingResponse {
        int equality;
        double time_constant;
        double damping_ratio;
    };
    std::vector<CouplingResponse> coupling_responses;
    // The longest step the belts' springs are stable and resolved at, seconds; infinite without a belt.
    double coupling_interval = std::numeric_limits<double>::infinity();
    double hold_interval = std::numeric_limits<double>::infinity();
    std::unordered_set<std::uint64_t> hold_constraint_joints;
    struct BrakeSolverResponse {
        JointRecord *joint = nullptr;
        int dof = 0;
        std::array<mjtNum, mjNREF> reference{};
        std::array<mjtNum, mjNIMP> impedance{};
    };
    std::vector<BrakeSolverResponse> brake_responses;
    DriveCoordinateSpace drive_space;
    std::unique_ptr<DriveCoordinateMap> servo_coordinates;
    std::unique_ptr<DriveCoordinateMap> reference_coordinates;
    std::unique_ptr<DriveCoordinateMap> generic_coordinates, bias_coordinates;
    std::vector<mjtNum> bias_effort;
    std::vector<bool> generic_coupled, generic_actuated, generic_mapped, servo_mapped;
    std::vector<mjtNum> generic_lifted, generic_effort, generic_limits;
    bool drive_coordinates_dirty = true;
    std::vector<mjtNum> servo_accelerations, servo_qacc, servo_mass_effort, servo_effort, drive_limits;
    std::vector<mjtNum> generic_reference_accelerations, generic_reference_effort;
    ContactReach contact_reach;
    std::vector<mjtNum> stepped_from;
    /** The fewest steps that repay finding what is in reach. */
    static constexpr std::uint32_t least_reach_substeps = 8;
    /** The steps a reach is found for, and those without one after it was left too soon. */
    static constexpr std::uint32_t reach_horizon = 64;
    std::uint32_t reach_age = 0, reach_wait = 0;
    /** The inputs of the last forward pass, byte for byte; empty when it may not be stepped from. */
    std::vector<std::uint8_t> derived_from;
    // Reused by apply_joint_targets on every substep.
    std::vector<mjtNum> qacc_desired, bias_forces, m_qacc, contact_load;
    std::vector<bool> commanded;
    std::vector<mjtNum> stiction_position_jacobian, stiction_rotation_jacobian;
    std::vector<int> coupled_dofs;
    /** The first row that feels each coupled joint's force through the factor, and the one after the last. */
    std::vector<std::pair<int, int>> felt_rows;
    std::vector<mjtNum> coupled_metric, coupled_unit, coupled_response, full_rows, factor_rows;
    double base_noslip_tolerance = holding_cost_tolerance;
    std::vector<nksim::BackendClosure> closures;
    std::unordered_map<std::uint64_t, mjsBody *> rebuild_bodies;
    std::unordered_map<std::uint64_t, std::vector<mjsGeom *>> rebuild_geoms;
    std::map<std::vector<float>, std::string> rebuild_meshes;
    std::unordered_map<std::uint64_t, BodyRecord> saved_bodies;
    std::vector<std::uint64_t> saved_body_order;
    std::unordered_map<std::uint64_t, JointRecord> saved_joints;
    std::vector<std::uint64_t> saved_joint_order;
    std::vector<nksim::BackendJointCoupling> saved_couplings;
    std::map<std::pair<std::uint64_t, std::uint64_t>, std::vector<nksim::BackendComplianceSpring>> saved_coupling_laws;
    std::vector<nksim::BackendClosure> saved_closures;
    std::vector<nksim::BackendContactPair> contact_pairs;
    /** Declared exclusion sets: each body's set (its first body), and the excluded pairs. */
    std::map<std::uint64_t, std::uint64_t> explicit_bodies;
    std::set<std::pair<std::uint64_t, std::uint64_t>> explicit_excludes;
    std::vector<nksim::BackendContactPair> saved_contact_pairs;
    std::set<std::pair<std::uint64_t, std::uint64_t>> saved_manual_excludes;
    std::uint64_t next_body = 1;
    std::uint64_t next_joint = 1;
    std::uint64_t saved_next_body = 1;
    std::uint64_t saved_next_joint = 1;
    bool ideal = false;
    std::vector<std::pair<std::uint64_t, int>> ideal_sources;
    bool topology_update = false;
    bool derived_stale = false;
};

} // namespace nksim_mujoco
