#ifndef ROBOTKIT_SIMKIT_H
#define ROBOTKIT_SIMKIT_H

/**
 * @file robotkit_simkit.h
 * @brief Shared-physics simulation API for RobotKit.
 *
 * A rk_simulation is the set of robots taking part in one SimKit session
 * (nativekit_sim_session.h), which owns the shared world, clock, and the
 * environment. Robot runtimes returned by rk_simulation_add_robot() are
 * bindings into that session; they do not own a physics world and they must
 * not be advanced independently. Every session tick follows this order:
 *
 * 1. drain every attached runtime mailbox;
 * 2. apply every robot command (all or none);
 * 3. advance the common physics host exactly once; and
 * 4. publish one snapshot for every runtime.
 *
 * rk_simulation_create_in_session() attaches robots to a session the caller
 * owns, steps, starts, stops, and resets, and whose environment (objects and
 * actors) the caller edits directly through the session API. Robot topology
 * must be complete before the session's first start or step, because the
 * first tick seals the world layout.
 */

#include "robotkit_runtime.h"
#include "nativekit_sim_session.h"

#if defined(__clang__)
#define RK_NULLABLE _Nullable
#else
#define RK_NULLABLE
#endif

#ifdef __cplusplus
extern "C" {
#endif

/** Opaque handle for one shared simulation universe and clock. */
typedef uint32_t rk_simulation RK_HANDLE RK_HANDLE_DESTROY(rk_simulation_destroy);
#define RK_INVALID_SIMULATION ((rk_simulation)0)

/**
 * Read-only clock values published by a Simulation tick.
 *
 * step_index counts successfully completed physics advances. simulation_time
 * is the corresponding fixed-step time in seconds.
 */
typedef struct rk_simulation_clock {
    uint32_t struct_size RK_STRUCT_SIZE;
    uint64_t step_index;
    double simulation_time;
    uint64_t reserved[2];
} rk_simulation_clock;

typedef struct rk_simulation_pose {
    uint32_t struct_size RK_STRUCT_SIZE;
    uint32_t reserved0;
    double position[3];
    double rotation[4];
} rk_simulation_pose;

/** One physical mount observation, with both poses taken from the same physics snapshot. */
typedef struct rk_simulation_robot_mount_observation {
    uint32_t struct_size RK_STRUCT_SIZE;
    uint32_t mounted RK_BOOL32;
    /** UINT32_MAX for an environment parent or an unmounted tool. */
    uint32_t parent_robot_index;
    uint32_t child_root_link_index;
    nksim_joint joint;
    nksim_body parent_body;
    rk_simulation_pose parent_pose;
    rk_simulation_pose root_pose;
    double simulation_time;
    uint64_t step_index;
} rk_simulation_robot_mount_observation;

typedef struct rk_simulation_closure_desc {
    uint32_t parent_link;
    uint32_t child_link;
    uint32_t type; /**< RK_RUNTIME_JOINT_FIXED or RK_RUNTIME_JOINT_REVOLUTE. */
    uint32_t reserved0;
    double anchor_parent[3];
    double axis_parent[3];
} rk_simulation_closure_desc;

/** Kinds of primitive link collision shape. Sizes are in metres. */
typedef uint32_t rk_simulation_link_shape_type;
enum {
    RK_LINK_SHAPE_BOX = 1,      /**< size: half extents. */
    RK_LINK_SHAPE_SPHERE = 2,   /**< size[0]: radius. */
    /** size[0]: radius; size[1]: half-length of the straight part, along local Z. */
    RK_LINK_SHAPE_CAPSULE = 3,
    /** size[0]: radius; size[1]: half-length along local Z. */
    RK_LINK_SHAPE_CYLINDER = 4,
    RK_LINK_SHAPE_CONVEX = 5 /**< vertices: XYZ triples, 4..64 points. */
};

// Covers the former 256 primitives plus 512 per-part hulls.
enum { RK_MAX_LINK_SHAPES = 768 };
enum { RK_MAX_LINK_HULLS = 512 };

/**
 * One convex hull of a link built from several rigid parts, as XYZ vertices in
 * the link frame; 4..64 vertices.
 */
typedef struct rk_simulation_link_hull {
    uint32_t link;
    uint32_t vertex_count;
    double vertices[64 * 3];
    /** Contact surface for this physical part; zero fields keep the backend default. */
    double friction[3];
    double contact_time_constant;
    double contact_damping_ratio;
    uint32_t friction_dimensions;
    uint32_t contact_filter;
} rk_simulation_link_hull;

/** One primitive collision shape attached to a robot link, posed in the link frame. */
typedef struct rk_simulation_link_shape {
    uint32_t link;
    uint32_t type; /**< rk_simulation_link_shape_type. */
    double size[3];
    double position[3];
    double rotation[4]; /**< Unit quaternion in x, y, z, w order. */
    /**
     * Contact surface; zero fields keep the backend default. friction is
     * sliding, torsional and rolling; friction_dimensions is 1, 3, 4 or 6;
     * contact_time_constant (s) and contact_damping_ratio set soft-contact
     * stiffness and damping.
     */
    double friction[3];
    double contact_time_constant;
    double contact_damping_ratio;
    uint32_t friction_dimensions;
    /**
     * NKSIM_CONTACT_* from nativekit_sim.h: 0 collides by layers like other
     * links; 1 only through contact pairs; 2 through pairs and with every
     * environment object, using this shape's surface as
     * NKSIM_CONTACT_PAIRS_AND_ENVIRONMENT describes.
     */
    uint32_t contact_filter;
    uint32_t vertex_count;
    double vertices[64 * 3];
} rk_simulation_link_shape;

enum { RK_MAX_CONTACT_PAIRS = 128 };

/**
 * An explicit contact between two of a robot's link shapes, given as indices
 * into rk_simulation_robot_desc.link_shapes, with its own surface (see
 * rk_simulation_link_shape; zero fields keep the backend default).
 */
typedef struct rk_simulation_contact_pair {
    uint32_t shape_a;
    uint32_t shape_b;
    double friction[3];
    double contact_time_constant;
    double contact_damping_ratio;
    uint32_t friction_dimensions;
    uint32_t reserved0;
} rk_simulation_contact_pair;

/** The control law of a process-owned fluid cylinder. */
enum rk_cylinder_control {
    RK_CYLINDER_PRESSURE_EFFORT = 0,
    RK_CYLINDER_FLOW_LIMITED = 1,
    /** Cross-piloted 3:1 checks; retained pressure supplies finite force, never a joint lock. */
    RK_CYLINDER_PRESSURE_HELD = 2
};

/** A simulation-owned cylinder and valve acting on one process joint. SI units. */
typedef struct rk_simulation_cylinder_drive {
    uint32_t joint;
    uint32_t channel_a;
    uint32_t channel_b; /**< UINT32_MAX for a single-coil, spring-return valve. */
    uint32_t normally_to_a;
    uint32_t control;
    uint32_t reserved0;
    double extension_force;
    double retraction_force;
    double extend_sign;
    double rated_speed;
    double stroke;
    double approach_speed;
    double working_speed;
    double return_speed;
    double change_point;
    double retracted_position;
} rk_simulation_cylinder_drive;

/** Simulation-owned spring-applied friction brake; all values are SI units. */
typedef struct rk_simulation_brake {
    uint32_t joint;
    uint32_t reserved;
    double holding_effort;
    double release_delay;
    double application_delay;
} rk_simulation_brake;

/** A simulation-owned continuous joint whose speed is set by analog process channels. */
typedef struct rk_simulation_velocity_drive {
    uint32_t joint;
    uint32_t speed_channel;
    uint32_t direction_channel;
    uint32_t reserved0;
    double radians_per_speed_unit;
    double max_effort;
    double max_rate;
} rk_simulation_velocity_drive;

/**
 * Optional settings for one robot added to a Simulation. An initial_pose whose
 * struct_size is zero keeps the default placement.
 */
/** rk_simulation_robot_desc.flags bits. */
enum {
    /**
     * Joints hold the robot's designed pose from the start, as servos enabled at power-on do, until
     * a command targets them; a reset holds them there again. Coupled followers follow their leader.
     */
    RK_SIMULATION_ROBOT_HOLD_AT_REST = 1,
    /**
     * The robot's links exclude exactly link_excludes from colliding with
     * each other, instead of SimKit's own rule (parent and child, or
     * overlapping at rest): a collision description's allowed pairs, so the
     * simulation and clearance checks agree (collisionkit COLLISION.md CL3b).
     */
    RK_SIMULATION_ROBOT_EXPLICIT_EXCLUDES = 2,
    /** The physics endpoint consumes analytic position references through each controller tick. */
    RK_SIMULATION_ROBOT_INTERPOLATE_POSITION = 4
};

enum { RK_MAX_LINK_EXCLUDES = 4096 };

typedef struct rk_simulation_robot_desc {
    uint32_t struct_size RK_STRUCT_SIZE;
    uint32_t flags;
    rk_simulation_pose initial_pose;
    uint64_t rest_contact_group; /**< Mounted assembly identity across controllers; zero keeps articulations separate. */
    uint64_t reserved[1];
    /* 0 keeps the direct simulation endpoint; 1 runs RKD6 through the virtual device. */
    uint32_t virtual_device_enabled;
    uint32_t virtual_device_step_tick_hz;
    uint64_t virtual_device_tick_hz;
    uint64_t virtual_device_offset_ticks;
    int32_t virtual_device_drift_ppm;
    uint32_t virtual_device_baud;
    uint64_t virtual_device_latency_ns;
    uint64_t virtual_device_jitter_ns;
    double virtual_device_drop_rate;
    double virtual_device_corruption_rate;
    uint64_t virtual_device_seed;
    double virtual_device_steps_per_unit[64];
    uint8_t virtual_device_controller[16];
    double virtual_device_target_error;
    uint64_t virtual_device_clock_bound_ns;
    uint64_t virtual_device_link_loss_timeout_ns;
    /* Optional RKD6 actuator layout tail. Zero count keeps the v1 identity map. */
    uint32_t virtual_device_actuator_count;
    uint8_t virtual_device_actuator_joint[64];
    double virtual_device_actuator_ratio[64];
    double virtual_device_actuator_offset[64];
    double virtual_device_actuator_steps_per_unit[64];
    uint32_t virtual_device_actuator_min_step_ticks[64]; /**< Least whole step-tick periods between steps, at least one. */
    uint16_t virtual_device_actuator_direction_setup_ticks[64];
    double virtual_device_actuator_skew_bound[64];
    uint8_t virtual_device_actuator_ids[4096]; /**< 64 NUL-terminated ASCII IDs, 64 bytes each. */
    /** Optional origin-centred link boxes; zero extents preserve legacy shape policy. */
    double collision_half_extents[RK_MAX_LINKS * 3];
    /** Optional physical-part convex hulls; 4..64 local XYZ vertices per link. */
    uint32_t collision_hull_count[RK_MAX_LINKS];
    double collision_hull_vertices[RK_MAX_LINKS * 64 * 3];
    uint32_t closure_count;
    rk_simulation_closure_desc closures[64];
    uint32_t virtual_device_profile; /**< 1 full, 2 minimal; zero defaults to full. */
    /** Optional tool collision geoms, expressed in the flange link frame. */
    uint32_t tool_link_index;
    double tool_margin;
    /**
     * Optional primitive collision shapes. A link that has any collides
     * through them together with its hull or box above, if given, and its
     * tool pieces; otherwise the link keeps the legacy shape policy.
     */
    uint32_t link_shape_count;
    rk_simulation_link_shape link_shapes[RK_MAX_LINK_SHAPES];
    /** Optional explicit contacts between link shapes. */
    uint32_t contact_pair_count;
    rk_simulation_contact_pair contact_pairs[RK_MAX_CONTACT_PAIRS];
    /**
     * Optional convex hulls of links built from several rigid parts, one per
     * part. A link collides through a compound of its hull or box above, these
     * hulls, its primitives and its tool pieces.
     */
    uint32_t link_hull_count;
    rk_simulation_link_hull link_hulls[RK_MAX_LINK_HULLS];
    /** Appended v28 tail: physical cylinders are simulation models, not runtime targets. */
    uint32_t cylinder_drive_count;
    rk_simulation_cylinder_drive cylinder_drives[RK_MAX_JOINTS];
    /** Appended v29 tail: spindle speed is a typed analog process drive. */
    uint32_t velocity_drive_count;
    rk_simulation_velocity_drive velocity_drives[RK_MAX_JOINTS];
    /** Optional board-defined peripheral profile; zero disables it. */
    uint32_t virtual_peripheral_kind;
    uint32_t virtual_peripheral_parameter_count;
    uint32_t virtual_external_sensor_mask;
    double virtual_peripheral_parameters[64];
    /** Optional physical virtual-device switch wiring and step thresholds. */
    uint32_t virtual_device_input_count;
    uint8_t virtual_device_input_actuator[64];
    uint8_t virtual_device_input_active_high[64];
    uint8_t virtual_device_input_active_above[64];
    int64_t virtual_device_input_threshold_steps[64];
    uint8_t virtual_device_input_switch_ids[4096];
    /** Optional original shaft feedback mappings; count zero keeps legacy mappings. */
    uint32_t virtual_device_feedback_count;
    uint8_t virtual_device_feedback_joint[64];
    double virtual_device_feedback_ratio[64];
    double virtual_device_feedback_offset[64];
    uint32_t brake_count;
    rk_simulation_brake brakes[RK_MAX_JOINTS];
    /** Appended tail: link index pairs that never collide, used with RK_SIMULATION_ROBOT_EXPLICIT_EXCLUDES. */
    uint32_t link_exclude_count;
    uint32_t link_excludes[RK_MAX_LINK_EXCLUDES * 2];
    /** General tool shapes, in flange coordinates; supersedes convex-only pieces. */
    uint32_t tool_shape_count;
    rk_simulation_link_shape tool_shapes[16];
    double tool_shape_gap[16];
    /**
     * Appended tail: how stiffly a virtual-device actuator holds the joint it measures, in that joint's coordinate
     * (N/m or N m/rad) with its damping. A stepper that drives a compliant coupling holds its pulley as a spring of its
     * torque-angle stiffness; zero keeps the simulation's default position loop.
     */
    double virtual_device_actuator_hold_stiffness[64];
    double virtual_device_actuator_hold_damping[64];
} rk_simulation_robot_desc;

/** Latest numeric device observation, independent of the authored sensor layout. */
typedef struct rk_simulation_device_sensor {
    rk_sensor_sample sample;
    double values[RK_MAX_SENSOR_VALUES];
} rk_simulation_device_sensor;

/** Whether the virtual device has an observation and a qualified plan clock. */
RK_API rk_result RK_CALL rk_simulation_virtual_device_ready(
    rk_simulation simulation, uint32_t robot_index, uint32_t *out_ready RK_OUT);

/** Deliver STOP6 before freezing the simulated board's clock. */
RK_API rk_result RK_CALL rk_simulation_stop_virtual_device(rk_simulation simulation, uint32_t robot_index);
RK_API rk_result RK_CALL rk_simulation_set_virtual_device_input(
    rk_simulation simulation, uint32_t robot_index, uint32_t kind, uint32_t input, double value);
RK_API rk_result RK_CALL rk_simulation_get_virtual_device_sensor(
    rk_simulation simulation, uint32_t robot_index, uint32_t slot,
    rk_simulation_device_sensor *out_sensor RK_INOUT);

/** One joint from the immutable physics snapshot; its clock is the simulation clock,
 * independently of a robot controller's last received STATE6 observation. */
typedef struct rk_simulation_joint_sample {
    uint64_t step_index;
    double simulation_time;
    double position;
    double velocity;
    double effort;
} rk_simulation_joint_sample;
RK_API rk_result RK_CALL rk_simulation_get_joint_sample(
    rk_simulation simulation, uint32_t robot_index, uint32_t joint,
    rk_simulation_joint_sample *out_sample RK_INOUT);

/** Actual virtual-board GPIO/analog output, not the host's requested channel value. */
RK_API rk_result RK_CALL rk_simulation_get_virtual_device_channel(
    rk_simulation simulation, uint32_t robot_index, uint32_t channel, double *out_value RK_OUT);

/** rk_simulation_differential_drive_desc.reversed_wheels bits. */
enum { RK_DRIVE_REVERSED_LEFT = 1, RK_DRIVE_REVERSED_RIGHT = 2 };

/**
 * Ideal rolling differential-drive coupling for one robot's kinematic base.
 *
 * The wheel joints are robot joint indices of actuated wheel joints. Lengths
 * are metres and must be positive; track_width is the distance between the
 * wheel contact points. A wheel whose joint turns about the base's -Y axis
 * rolls backward on a positive rate; set its bit in reversed_wheels
 * (RK_DRIVE_REVERSED_LEFT, RK_DRIVE_REVERSED_RIGHT) so the plant reads it the
 * right way. No other bits may be set.
 */
typedef struct rk_simulation_differential_drive_desc {
    uint32_t struct_size RK_STRUCT_SIZE;
    uint32_t left_wheel_joint;
    uint32_t right_wheel_joint;
    uint32_t reversed_wheels;
    double wheel_radius;
    double track_width;
    uint64_t reserved[2];
} rk_simulation_differential_drive_desc;

/**
 * Differential-drive plant state after the latest completed tick.
 *
 * x, y, and height are the base position written to the kinematic base in
 * metres; yaw is its heading in radians (the direction of the base's x axis
 * projected on the floor), unwrapped so it stays continuous across turns. The
 * base's rotation is the yaw about world Z composed with the roll and pitch it
 * had when the plant was seeded. The wheel rates are the velocity targets, in rad/s, the robot
 * applied for that tick after runtime clamping: zero after a stop, a reset, or
 * while a wheel is idle or held by a non-velocity target.
 */
typedef struct rk_simulation_differential_drive_state {
    uint32_t struct_size RK_STRUCT_SIZE;
    uint32_t enabled; /**< Nonzero while the coupling is active. */
    double x;
    double y;
    double yaw;
    double height;
    double left_wheel_rate;
    double right_wheel_rate;
    uint64_t reserved[2];
} rk_simulation_differential_drive_state;

/**
 * Ideal rolling omni-wheel coupling for one robot's kinematic base.
 *
 * Three omni wheels, each at mount angle wheel_angles[i] (radians about +Z
 * from the base's x axis) and base_radius metres from the base centre, roll
 * tangentially: for a body twist (vx, vy, omega) in the base frame, wheel i's
 * rim speed is -sin(a_i) vx + cos(a_i) vy + base_radius omega, and its joint
 * rate is that speed over wheel_radius. A kiwi drive uses angles
 * pi/2 + i * 2pi/3. The wheel joints are robot joint indices of actuated
 * wheel joints; the wheels must span every planar motion.
 */
typedef struct rk_simulation_omni_drive_desc {
    uint32_t struct_size RK_STRUCT_SIZE;
    uint32_t wheel_joints[3];
    double wheel_angles[3];
    double wheel_radius;
    double base_radius;
    uint64_t reserved[2];
} rk_simulation_omni_drive_desc;

/**
 * Omni-wheel plant state after the latest completed tick, with the same
 * x, y, yaw, and height meaning as rk_simulation_differential_drive_state.
 * The wheel rates are the velocity targets, in rad/s, the robot applied for
 * that tick after runtime clamping.
 */
typedef struct rk_simulation_omni_drive_state {
    uint32_t struct_size RK_STRUCT_SIZE;
    uint32_t enabled; /**< Nonzero while the coupling is active. */
    double x;
    double y;
    double yaw;
    double height;
    double wheel_rates[3];
    uint64_t reserved[2];
} rk_simulation_omni_drive_state;

/** Immutable copied presentation snapshot captured under one simulation lock. */
typedef uint32_t rk_simulation_presentation RK_HANDLE RK_HANDLE_DESTROY(rk_simulation_presentation_destroy);
#define RK_INVALID_SIMULATION_PRESENTATION ((rk_simulation_presentation)0)
typedef struct rk_simulation_presentation_info {
    uint32_t struct_size RK_STRUCT_SIZE;
    uint64_t step_index;
    double simulation_time;
    uint32_t pose_count;
    uint32_t reserved[3];
} rk_simulation_presentation_info;
typedef enum rk_simulation_presentation_pose_kind {
    RK_SIMULATION_PRESENTATION_ROBOT_BASE = 1,
    RK_SIMULATION_PRESENTATION_ROBOT_LINK = 2
} rk_simulation_presentation_pose_kind;
typedef struct rk_simulation_presentation_pose {
    uint32_t struct_size RK_STRUCT_SIZE;
    uint32_t kind;
    uint32_t robot_index;
    uint32_t link_index;
    uint32_t reserved[4];
    double position[3];
    double rotation[4];
} rk_simulation_presentation_pose;

/**
 * Attaches a new, empty set of robots to a session the caller owns.
 *
 * The session must be stopped and must outlive the returned handle.
 * Destroying the handle while the session is stopped removes its robots from
 * the world.
 *
 * @param session A stopped SimKit session.
 * @param out_simulation Receives an owned simulation handle.
 * @return RK_OK on success, or an invalid-state/handle/backend error.
 */
RK_API rk_result RK_CALL rk_simulation_create_in_session(
    nksim_session session, rk_simulation *out_simulation RK_OUT RK_OWNED);
/**
 * Destroys a simulation and releases every runtime handle it created.
 *
 * Callers should stop a realtime simulation first. Destroying an invalid or
 * already-destroyed handle is harmless. Runtime handles returned by this
 * simulation become invalid after this call.
 */
RK_API void RK_CALL rk_simulation_destroy(rk_simulation simulation);
/**
 * Adds one robot binding before the simulation is started or stepped.
 *
 * The blueprint becomes immutable simulation topology. The returned runtime
 * accepts commands and publishes snapshots, but it cannot be started or
 * ticked as an independent runtime; advance the session instead. All robots
 * should be added before the session's first step or start.
 *
 * Joins a topology update the caller has open on the session's world, which
 * then compiles the robot when it ends. Until then its joint state cannot be
 * set, and a failed add leaves its partial bodies in that update.
 *
 * @param simulation Shared simulation owner.
 * @param blueprint Compiled robot topology and joint metadata.
 * @param robot_desc Optional versioned initial-pose descriptor. A null pointer
 * uses the existing default pose `(robot_index, 0, 0)` with identity yaw.
 * @param out_runtime Receives an owned runtime handle bound to this simulation.
 * @return RK_OK on success, or an invalid-state/argument/backend error.
 */
RK_API rk_result RK_CALL rk_simulation_add_robot(
    rk_simulation simulation, const rk_robot_runtime_blueprint *blueprint,
    const rk_simulation_robot_desc *RK_NULLABLE robot_desc,
    rk_robot_runtime *out_runtime RK_OUT RK_OWNED);
/**
 * Like rk_simulation_add_robot(), with an unbounded array of additional per-part
 * convex link hulls beyond robot_desc->link_hulls.
 */
RK_API rk_result RK_CALL rk_simulation_add_robot_with_hulls(
    rk_simulation simulation, const rk_robot_runtime_blueprint *blueprint,
    const rk_simulation_robot_desc *RK_NULLABLE robot_desc,
    const rk_simulation_link_hull *extra_hulls RK_IN_ARRAY(extra_hull_count),
    uint32_t extra_hull_count,
    rk_robot_runtime *out_runtime RK_OUT RK_OWNED);
/** Disconnects or reconnects one virtual RKD6 device in a simulation. */
RK_API rk_result RK_CALL rk_simulation_cut_virtual_device_link(
    rk_simulation simulation, uint32_t robot_index, uint32_t cut);
/**
 * Reads the shared simulation clock.
 *
 * The values are synchronized with completed ticks. This function reports
 * fixed-step simulation time, not wall-clock time and not the observation
 * timestamp supplied by the caller.
 */
RK_API rk_result RK_CALL rk_simulation_get_clock(
    rk_simulation simulation, rk_simulation_clock *out_clock RK_INOUT);
/**
 * Reads the RobotKit error behind the latest failed tick, such as
 * RK_ERROR_LIMIT for a command beyond a joint's limits, or RK_OK. The session
 * that stepped reports only that a participant failed.
 */
RK_API rk_result RK_CALL rk_simulation_get_rejection(
    rk_simulation simulation, rk_result *out_result RK_OUT);
/** Restores one attached robot's bodies and clears its runtime state. */
RK_API rk_result RK_CALL rk_simulation_reset_robot(rk_simulation simulation,
                                                    uint32_t robot_index);
/**
 * Puts one robot joint `offset` (joint units) behind its commanded position from the next command
 * on, as a stepper motor that lost steps is. The joint's coupled joints must be given the matching
 * offsets. Accepted while the session runs; reset clears it.
 */
RK_API rk_result RK_CALL rk_simulation_set_joint_slip(
    rk_simulation simulation, uint32_t robot_index, uint32_t joint, double offset);
/**
 * Scales one cylinder drive's forces by its live supply pressure over the rated pressure they were derived at
 * (`drive` indexes rk_simulation_robot_desc.cylinder_drives): zero for a supply that lost its air or oil, one
 * for the rated supply. Accepted while the session runs. The supply is outside the robot, so resets keep it.
 */
RK_API rk_result RK_CALL rk_simulation_set_cylinder_pressure_ratio(
    rk_simulation simulation, uint32_t robot_index, uint32_t drive, double ratio);
/** Hold an actuated, nonpassive shaft at a physical SI position during squaring.
 * active must be 0 or 1. Release preserves accumulated follower slip; reset clears it.
 * The caller owns homing authorization and must release holds on cancellation or fault. */
RK_API rk_result RK_CALL rk_simulation_set_squaring_hold(
    rk_simulation simulation, uint32_t robot_index, uint32_t joint, uint32_t active, double position);
/** Physical constitutive law; this metadata belongs to simulation, not the device timing blueprint.
 * Coordinates are physical robot joint indices, independent of calibrated counters and stepper slip. */
typedef struct rk_simulation_coupling_law_desc {
    uint32_t struct_size NK_STRUCT_SIZE;
    uint32_t leader;
    uint32_t follower;
    uint32_t spring_count;
    double compliance[NKSIM_MAX_COMPLIANCE_SPRINGS];
    uint32_t coordinate_count[NKSIM_MAX_COMPLIANCE_SPRINGS];
    uint32_t coordinate_joint[NKSIM_MAX_COMPLIANCE_SPRINGS * NKSIM_MAX_COMPLIANCE_COORDINATES];
    double gradient[NKSIM_MAX_COMPLIANCE_SPRINGS * NKSIM_MAX_COMPLIANCE_COORDINATES];
} rk_simulation_coupling_law_desc;
RK_API rk_result RK_CALL rk_simulation_set_coupling_law(rk_simulation simulation, uint32_t robot_index,
    const rk_simulation_coupling_law_desc *desc);

/** Place a cold/reset robot at a coupling-consistent physical offset while keeping its counter origin.
 * Full joint vector in SI units; accepted only in a stopped world before the first runtime sample. */
RK_API rk_result RK_CALL rk_simulation_set_power_up_offsets(rk_simulation simulation,
    uint32_t robot_index, const double *offsets RK_IN_ARRAY(count), uint32_t count);
/** Cold startup placement with explicit independently displaced motor followers.
 * All other joints must retain coupling-consistent displacement. Reset clears the placement. */
RK_API rk_result RK_CALL rk_simulation_set_power_up_sides(rk_simulation simulation,
    uint32_t robot_index, const double *offsets RK_IN_ARRAY(count), uint32_t count,
    const uint32_t *side_drives RK_IN_ARRAY(side_count), uint32_t side_count);
/** Teleports one attached robot's base while the simulation is stopped.
 * This does not change the pose restored by reset or resetRobot. */
RK_API rk_result RK_CALL rk_simulation_teleport_robot(
    rk_simulation simulation, uint32_t robot_index,
    const rk_simulation_pose *pose);
/**
 * Drives one attached robot's kinematic base to a pose for the next tick.
 *
 * Unlike rk_simulation_teleport_robot(), this is accepted while the shared
 * clock is running or stepped externally: it does not stop the owner, reset
 * sensors, or change the pose restored by reset. The pose becomes the base
 * body's physics state by the end of the next completed tick, and the base's
 * velocity over that tick is the motion from the pose it held at the end of
 * the previous tick, differenced in double precision, so derivative sensors
 * such as the IMU measure consecutive drives as continuous motion without
 * single-precision scene rounding, however far from the origin. A tick with no
 * drive holds the base at rest. Use rk_simulation_place_robot_base() for a
 * jump that must not read as motion. A floating base moves only under
 * physics, so driving one returns RK_ERROR_INVALID_STATE.
 *
 * @param simulation Shared simulation owner.
 * @param robot_index Index of the robot in attachment order.
 * @param pose Target base pose with a unit quaternion rotation.
 * @return RK_OK, or an invalid-argument/invalid-state/backend error.
 */
RK_API rk_result RK_CALL rk_simulation_drive_robot_base(
    rk_simulation simulation, uint32_t robot_index,
    const rk_simulation_pose *pose);
/**
 * Jumps one attached robot's base to a pose for the next tick.
 *
 * Like rk_simulation_drive_robot_base(), this is accepted while the shared
 * clock is running or stepped externally, and it does not reset sensors or
 * change the pose restored by reset. Unlike a drive, the jump is a teleport:
 * the base keeps its body-frame velocity through it instead of the pose change
 * reading as motion, so derivative sensors such as the IMU see no spike. A
 * differential-drive plant continues from the new pose.
 *
 * @param simulation Shared simulation owner.
 * @param robot_index Index of the robot in attachment order.
 * @param pose Target base pose with a unit quaternion rotation.
 * @return RK_OK, or an invalid-argument/backend error.
 */
RK_API rk_result RK_CALL rk_simulation_place_robot_base(
    rk_simulation simulation, uint32_t robot_index,
    const rk_simulation_pose *pose);
/**
 * Couples one robot's wheel velocity targets to its kinematic base.
 *
 * Every tick, after the robot applies its commands and before physics
 * advances, the base rolls along a constant-curvature arc by the wheel targets
 * the robot applied for that tick (rate-clamped by the runtime, zero after a
 * normal or emergency stop). The plant starts from the base's current pose.
 * The wheels roll on a level floor: the base translates in the world XY plane
 * at its current height and turns about world Z, and keeps the roll and pitch
 * it had when seeded (they turn with the heading), so a tilted chassis stays
 * tilted. The base's velocity is the plant's exact double-precision twist.
 * Whatever submits the targets, the base follows with no added latency.
 * Replaces any previous coupling for the robot; accepted while running.
 *
 * @param simulation Shared simulation owner.
 * @param robot_index Index of the robot in attachment order.
 * @param desc Wheel joints and geometry.
 * @return RK_OK, or RK_ERROR_INVALID_ARGUMENT for an unknown robot, a fixed or
 * missing wheel joint, identical wheels, or non-positive geometry, or
 * RK_ERROR_INVALID_STATE for a floating-base robot.
 */
RK_API rk_result RK_CALL rk_simulation_set_differential_drive(
    rk_simulation simulation, uint32_t robot_index,
    const rk_simulation_differential_drive_desc *desc);
/** Removes a robot's differential-drive coupling, if it has one; its base stays where it is. */
RK_API rk_result RK_CALL rk_simulation_clear_differential_drive(
    rk_simulation simulation, uint32_t robot_index);
/** Reads one robot's differential-drive plant state. */
RK_API rk_result RK_CALL rk_simulation_get_differential_drive_state(
    rk_simulation simulation, uint32_t robot_index,
    rk_simulation_differential_drive_state *out_state RK_INOUT);
/**
 * Couples one robot's three omni-wheel velocity targets to its kinematic base.
 *
 * Behaves like rk_simulation_set_differential_drive, including its floor,
 * tilt, and zero-latency rules, but the body twist decoded from the applied
 * wheel rates may include a lateral component, so the base can strafe. A
 * robot has one drive coupling: this replaces a differential one and vice
 * versa.
 *
 * @return RK_OK, or RK_ERROR_INVALID_ARGUMENT for an unknown robot, a fixed,
 * missing, or repeated wheel joint, non-positive or non-finite geometry, or
 * wheel angles that cannot span every planar motion, or
 * RK_ERROR_INVALID_STATE for a floating-base robot.
 */
RK_API rk_result RK_CALL rk_simulation_set_omni_drive(
    rk_simulation simulation, uint32_t robot_index,
    const rk_simulation_omni_drive_desc *desc);
/** Removes a robot's omni-wheel coupling, if it has one; its base stays where it is. */
RK_API rk_result RK_CALL rk_simulation_clear_omni_drive(
    rk_simulation simulation, uint32_t robot_index);
/** Reads one robot's omni-wheel plant state. */
RK_API rk_result RK_CALL rk_simulation_get_omni_drive_state(
    rk_simulation simulation, uint32_t robot_index,
    rk_simulation_omni_drive_state *out_state RK_INOUT);
/**
 * Places one attached robot's joints, including passive/coupled followers,
 * at positions in joint order as a pose
 * to start from, such as a humanoid's standing keyframe. Velocities become
 * zero. Accepted only while the simulation is stopped, like
 * rk_simulation_teleport_robot(); reset returns joints to zero. Fixed joints
 * must be given 0.
 */
RK_API rk_result RK_CALL rk_simulation_set_joint_positions(
    rk_simulation simulation, uint32_t robot_index,
    const double *positions RK_IN_ARRAY(count), uint32_t count);
/** Drives one process-owned tool joint without changing other joints or their commands.
 * Called between physics ticks. Only prismatic and rotary tool coordinates are admitted. `max_effort` is the
 * controller's force or torque limit for this command, positive and within the joint's rating; zero applies the
 * rating itself.
 */
/** Simulation controller bias added to position/trajectory servo targets, within the joint effort rating. */
RK_API rk_result RK_CALL rk_simulation_set_servo_feedforward(
    rk_simulation simulation, uint32_t robot_index, uint32_t joint, double effort);
RK_API rk_result RK_CALL rk_simulation_drive_process_joint(
    rk_simulation simulation, uint32_t robot_index, uint32_t joint,
    double position, double velocity, double max_effort);
/** Makes one process-owned tool joint a passive spring: it rests at `rest_position` with `stiffness`
 * (N/m or N m/rad) and `damping` (N s/m or N m s/rad), its force capped by the joint's effort limit. A compliant
 * feed slide is this, mechanically. Called between physics ticks.
 */
RK_API rk_result RK_CALL rk_simulation_spring_process_joint(
    rk_simulation simulation, uint32_t robot_index, uint32_t joint,
    double rest_position, double stiffness, double damping);
/** Reads one robot base pose from the latest physics state. */
RK_API rk_result RK_CALL rk_simulation_get_robot_pose(
    rk_simulation simulation, uint32_t robot_index,
    rk_simulation_pose *out_pose RK_INOUT);
/** World-frame twist of one body: metres per second and radians per second. */
typedef struct rk_simulation_twist {
    uint32_t struct_size RK_STRUCT_SIZE;
    uint32_t reserved0;
    double linear[3];
    double angular[3];
} rk_simulation_twist;
/**
 * Reads one robot base's world-frame twist from the latest physics state.
 * A floating base (rk_robot_runtime_blueprint.floating_base) reports its free
 * motion; a kinematic base reports the twist it was driven with.
 */
RK_API rk_result RK_CALL rk_simulation_get_robot_base_velocity(
    rk_simulation simulation, uint32_t robot_index,
    rk_simulation_twist *out_twist RK_INOUT);
/** A force (N) and torque (N m), world frame, at a body's centre of mass. */
typedef struct rk_simulation_wrench {
    uint32_t struct_size RK_STRUCT_SIZE;
    double force[3];
    double torque[3];
} rk_simulation_wrench;
/**
 * Pushes one robot's base for the next tick, on top of any already applied for
 * that tick. Repeat every tick to push for longer. A kinematic base ignores
 * it, as it ignores every force.
 */
RK_API rk_result RK_CALL rk_simulation_apply_robot_force(
    rk_simulation simulation, uint32_t robot_index, const rk_simulation_wrench *wrench);
/** Reads one robot link pose from the latest physics state. */
RK_API rk_result RK_CALL rk_simulation_get_link_pose(
    rk_simulation simulation, uint32_t robot_index, uint32_t link_index,
    rk_simulation_pose *out_pose RK_INOUT);
/**
 * The physics body that carries one robot link. Pass it to nksim_session_hold_object() as the
 * carrier to attach a session object to that link, for instance a workpiece held by a suction cup.
 */
RK_API rk_result RK_CALL rk_simulation_get_link_body(
    rk_simulation simulation, uint32_t robot_index, uint32_t link_index,
    nksim_body *out_body RK_OUT);
/** Records that a session object is physically carried by one robot link for contact-wrench attribution. */
RK_API rk_result RK_CALL rk_simulation_bind_object_to_link(
    rk_simulation simulation, nksim_object object, uint32_t robot_index, uint32_t link_index);
/** Removes a session object's carried-link contact attribution; repeated removal is allowed. */
RK_API rk_result RK_CALL rk_simulation_unbind_object(
    rk_simulation simulation, nksim_object object);
/**
 * A dynamic screw threaded into its member: a helical joint from the member's body, turned by one robot revolute
 * joint through a socket. The socket couples only rotation, so the thread's axial reaction stays between the
 * screw and the member.
 */
typedef struct rk_simulation_object_screw_desc {
    uint32_t struct_size RK_STRUCT_SIZE;
    uint32_t robot_index;
    /** The revolute joint whose rotation the socket passes to the screw. */
    uint32_t spindle_joint_index;
    /** The threaded member's body: a session object's or a robot link's. */
    nksim_body member_body;
    nksim_body screw_body;
    double axis_point[3]; /**< A world point on the thread axis, at the measured boundary. */
    double axis[3]; /**< World unit direction the screw advances in. */
    /** Metres of advance per positive turn about `axis`; negative for a left-hand thread. */
    double lead;
    /** The screw's turn range from its pose now, in radians. */
    double lower_limit;
    double upper_limit;
    /** Screw turn per spindle radian: +1 or -1 with the spindle axis along or against `axis`. */
    double socket_ratio;
    /**
     * The thread flank as a spring along the axis: stiffness (N/m) and damping ratio. A solver constraint on a
     * light screw is only as stiff as that screw's mass allows; a stated stiffness is not.
     */
    double thread_stiffness;
    double thread_damping_ratio;
    /** Inertia (kg) on the advance, so a stiff thread on a light screw stays resolved by the step. */
    double advance_armature;
    uint64_t reserved[2];
} rk_simulation_object_screw_desc;
/**
 * Threads a dynamic screw into its member at its current measured pose and couples its turn to a robot spindle.
 * The session must be between ticks with its physics host stopped. The screw's contacts are its member's, not
 * the robot's: the spindle carries only the socket torque.
 */
RK_API rk_result RK_CALL rk_simulation_create_object_screw_joint(
    rk_simulation simulation, const rk_simulation_object_screw_desc *desc,
    nksim_joint *out_joint RK_OUT);
/**
 * Attaches a dynamic session body to a robot link with a removable fixed joint.
 * Its current measured relative pose is captured without snapping. The session
 * must be between ticks with its physics host stopped.
 */
RK_API rk_result RK_CALL rk_simulation_create_object_fixed_follower(
    rk_simulation simulation, uint32_t robot_index, uint32_t parent_link_index,
    nksim_body follower_body, nksim_joint *out_joint RK_OUT);
/** Removes an object follower created by this simulation while the host is stopped. */
RK_API rk_result RK_CALL rk_simulation_destroy_object_joint(
    rk_simulation simulation, nksim_joint joint);
/**
 * Attaches the floating root of one articulated robot to a link on another
 * robot with a removable fixed joint. Its measured relative pose is captured
 * without snapping. The child robot may have only one mount; mounts cannot
 * form cycles. The session must be between ticks with its physics host stopped.
 */
RK_API rk_result RK_CALL rk_simulation_create_robot_fixed_follower(
    rk_simulation simulation, uint32_t parent_robot_index, uint32_t parent_link_index,
    uint32_t child_robot_index, uint32_t child_root_link_index,
    nksim_joint *out_joint RK_OUT);
/** Attaches a floating articulated robot root to a session body, such as a fixed tool dock, without snapping.
 * The session must be between ticks with its physics host stopped. */
RK_API rk_result RK_CALL rk_simulation_create_robot_body_fixed_follower(
    rk_simulation simulation, nksim_body parent_body, uint32_t child_robot_index,
    uint32_t child_root_link_index, nksim_joint *out_joint RK_OUT);
/** Removes an articulated robot mount created by this simulation while the host is stopped. */
RK_API rk_result RK_CALL rk_simulation_destroy_robot_joint(
    rk_simulation simulation, nksim_joint joint);

/** Reports a mount only when its joint exists in the sampled physics state, never from a request alone. */
RK_API rk_result RK_CALL rk_simulation_observe_robot_mount(
    rk_simulation simulation, uint32_t child_robot_index,
    rk_simulation_robot_mount_observation *out_observation RK_INOUT);
/**
 * Contact involving one robot link. Physically coupled object followers are attributed to their carrier link.
 * tool_piece_index is -1 for link geometry.
 * other_object is nonzero only for Object contacts. RobotLink contacts carry
 * zero-based other_robot/other_link; World covers unowned geometry.
 */
typedef enum rk_contact_other_kind {
    RK_CONTACT_OTHER_WORLD = 0,
    RK_CONTACT_OTHER_OBJECT = 1,
    RK_CONTACT_OTHER_ROBOT_LINK = 2
} rk_contact_other_kind;
typedef struct rk_robot_contact {
    uint32_t struct_size RK_STRUCT_SIZE;
    uint32_t link_index;
    int32_t tool_piece_index;
    nksim_object other_object;
    double distance;
    double position[3];
    double normal[3];
    uint32_t active;
    uint32_t reserved;
    rk_contact_other_kind other_kind;
    uint32_t other_robot;
    uint32_t other_link;
    /** Zero-based compound part on the contacted body, or -1 for unpartitioned geometry. */
    int32_t other_piece_index;
    uint32_t wrench_valid RK_BOOL32;
    /** Wrench acting on the robot link, in world axes, about position; SI units. */
    double force_on_link[3];
    double torque_on_link[3];
    /** The held session object whose contact loads this link, or 0 when the link's own geometry touches. */
    nksim_object carried_object;
} rk_robot_contact;
typedef uint32_t rk_robot_contact_list RK_HANDLE RK_HANDLE_DESTROY(rk_robot_contact_list_destroy);
#define RK_INVALID_ROBOT_CONTACT_LIST ((rk_robot_contact_list)0)
RK_API rk_result RK_CALL rk_simulation_capture_robot_contacts(
    rk_simulation simulation, rk_robot_runtime runtime,
    rk_robot_contact_list *out_list RK_OUT RK_OWNED);
RK_API rk_result RK_CALL rk_robot_contact_list_count(
    rk_robot_contact_list list, uint32_t *out_count RK_OUT);
RK_API rk_result RK_CALL rk_robot_contact_list_get(
    rk_robot_contact_list list, uint32_t index, rk_robot_contact *out_contact RK_INOUT);
RK_API rk_result RK_CALL rk_robot_contact_list_step_index(
    rk_robot_contact_list list, uint64_t *out_step_index RK_OUT);
RK_API void RK_CALL rk_robot_contact_list_destroy(rk_robot_contact_list list);
/** A zero out[0].struct_size uses sizeof(rk_robot_contact). Otherwise it
 * supplies the stride and copied prefix size for each output entry. */
RK_API rk_result RK_CALL rk_simulation_get_robot_contacts(
    rk_simulation simulation, rk_robot_runtime runtime, rk_robot_contact *out,
    uint32_t capacity, uint32_t *out_count RK_OUT);
RK_API rk_result RK_CALL rk_simulation_get_robot_contact(
    rk_simulation simulation, rk_robot_runtime runtime, uint32_t index,
    rk_robot_contact *out_contact RK_INOUT);
/** Copies the complete clock and every presentation pose under one simulation lock. */
RK_API rk_result RK_CALL rk_simulation_capture_presentation(
    rk_simulation simulation,
    rk_simulation_presentation *out_presentation RK_OUT RK_OWNED);
/**
 * Copies every robot pose from a frame captured from its session, so robots
 * and the session's other participants drawn from one frame agree. Read an
 * environment object's pose directly from the frame (nksim_frame_get_object_pose).
 */
RK_API rk_result RK_CALL rk_simulation_present_frame(
    rk_simulation simulation, nksim_frame frame,
    rk_simulation_presentation *out_presentation RK_OUT RK_OWNED);
/** Reads immutable metadata from a captured presentation snapshot. */
RK_API rk_result RK_CALL rk_simulation_presentation_get_info(
    rk_simulation_presentation presentation,
    rk_simulation_presentation_info *out_info RK_INOUT);
/** Reads one pose from the immutable presentation snapshot, without locking the simulation. */
RK_API rk_result RK_CALL rk_simulation_presentation_get_pose(
    rk_simulation_presentation presentation, uint32_t index,
    rk_simulation_presentation_pose *out_pose RK_INOUT);
/** Destroys a captured presentation snapshot. */
RK_API void RK_CALL rk_simulation_presentation_destroy(
    rk_simulation_presentation presentation);

#ifdef __cplusplus
}
#endif

#endif
