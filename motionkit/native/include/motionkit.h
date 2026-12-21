#ifndef MOTIONKIT_H
#define MOTIONKIT_H

/* ------------------------------------------------------------------------- */
/* Dependencies                                                              */
/* ------------------------------------------------------------------------- */

#include "trajectory_core.h"

/* ------------------------------------------------------------------------- */
/* Symbol export                                                             */
/* ------------------------------------------------------------------------- */

#if defined(__clang__)
#define MK_NULLABLE _Nullable
#else
#define MK_NULLABLE
#endif

#if defined(_WIN32)
#if defined(MK_STATIC)
#define MK_API
#elif defined(MK_BUILDING_LIBRARY)
#define MK_API __declspec(dllexport)
#else
#define MK_API __declspec(dllimport)
#endif
#define MK_CALL __cdecl
#else
#define MK_API __attribute__((visibility("default")))
#define MK_CALL
#endif

/* ------------------------------------------------------------------------- */
/* C linkage                                                                 */
/* ------------------------------------------------------------------------- */

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Public C API conventions: functions returning mk_result report MK_OK on
 * success and an MK_ERROR_* code on failure. Initialize every structure's
 * struct_size field to sizeof that structure before passing it in. Counts and
 * capacities are element counts unless a parameter says otherwise. Outputs
 * marked MK_OWNED transfer a handle to the caller; release it with the
 * matching destroy function (or mk_trajectory_destroy for trajectories).
 * Numeric units follow the caller's joint and path units; durations and speeds
 * use seconds, while fields ending in _ns use nanoseconds.
 */

/* ------------------------------------------------------------------------- */
/* Runtime handles                                                           */
/* ------------------------------------------------------------------------- */

/** Owned immutable joint path; release with mk_path_destroy. */
typedef struct mk_path_handle { uint32_t id; } mk_path_handle
    MK_HANDLE MK_HANDLE_DESTROY(mk_path_destroy);
/** Owned polynomial path-distance law; release with mk_time_law_destroy. */
typedef struct mk_time_law_handle { uint32_t id; } mk_time_law_handle
    MK_HANDLE MK_HANDLE_DESTROY(mk_time_law_destroy);
/** Owned snapshot for repeated timing queries; release with mk_path_timing_session_destroy. */
typedef struct mk_path_timing_session_handle { uint32_t id; } mk_path_timing_session_handle
    MK_HANDLE MK_HANDLE_DESTROY(mk_path_timing_session_destroy);
/** Owned windowed timing state; release with mk_path_timing_stream_destroy. */
typedef struct mk_path_timing_stream_handle { uint32_t id; } mk_path_timing_stream_handle
    MK_HANDLE MK_HANDLE_DESTROY(mk_path_timing_stream_destroy);
/** Owned guard token for a stream preview; release even after commit. */
typedef struct mk_path_timing_preview_handle { uint32_t id; } mk_path_timing_preview_handle
    MK_HANDLE MK_HANDLE_DESTROY(mk_path_timing_preview_destroy);

/** Immutable compact candidate layer, generated once and then copied out. */
typedef struct mk_candidate_batch_handle { uint32_t id; } mk_candidate_batch_handle
    MK_HANDLE MK_HANDLE_DESTROY(mk_candidate_batch_destroy);

/* ------------------------------------------------------------------------- */
/* Kinematics models and solutions                                           */
/* ------------------------------------------------------------------------- */

/** Compiled 6R zero-pose axes H, link displacements P and terminal rotation. */
typedef struct mk_eaik_model {
    uint32_t struct_size MK_STRUCT_SIZE;
    double axes[18]; /**< Six column vectors. */
    double displacements[21]; /**< Seven column vectors. */
    double terminal_rotation[9]; /**< Column-major. */
} mk_eaik_model;
/** Physical configuration reference extracted from the same compiled chain. */
typedef struct mk_eaik_configuration {
    uint32_t struct_size MK_STRUCT_SIZE;
    uint32_t spherical;
    double reference[6];
    double signs[6];
    double base_position[3];
    double base_rotation[9];
    double shoulder_offset;
    double elbow_offset;
} mk_eaik_configuration;
/** Owned compiled 6R solver; release with mk_eaik_destroy. */
typedef struct mk_eaik_handle { uint32_t id; } mk_eaik_handle
    MK_HANDLE MK_HANDLE_DESTROY(mk_eaik_destroy);

/** Rigid target or FK pose shared by the analytic families. */

typedef struct mk_analytic_pose {
    uint32_t struct_size MK_STRUCT_SIZE;
    double position[3];
    double quaternion[4]; /**< x, y, z, w. */
} mk_analytic_pose;

/** Cartesian chain represented by its zero-pose space screws and TCP pose.
 * The three translation axes are columns of translation_axes. Optional C/A
 * axes and origins are in the same reference frame, in chain order. */
typedef struct mk_analytic_cartesian_model {
    uint32_t struct_size MK_STRUCT_SIZE;
    uint32_t joint_count; /**< 3 (XYZ), 4 (XYZ+C), or 5 (XYZ+C+A). */
    double translation_axes[9];
    double rotary_axes[6];
    double rotary_origins[6];
    double home_position[3];
    double home_quaternion[4];
} mk_analytic_cartesian_model;

/** One analytic branch, including its branch identifier and singularity flags. */
typedef struct mk_analytic_solution {
    uint32_t struct_size MK_STRUCT_SIZE;
    double joints[6];
    uint32_t branch;
    uint32_t singular; /**< Family-specific flags; Cartesian C axis or EAIK wrist/elbow. */
} mk_analytic_solution;

/* ------------------------------------------------------------------------- */
/* Candidate and path planning types                                         */
/* ------------------------------------------------------------------------- */

/** Deterministic orientation lattice in the target TCP frame. */
typedef struct mk_orientation_lattice {
    uint32_t struct_size MK_STRUCT_SIZE;
    uint32_t mode; /**< 0 fixed, 1 free TCP spin, 2 cone plus free spin. */
    uint32_t roll_count;
    uint32_t tilt_rings; /**< Cone rings excluding its centre. */
    uint32_t azimuth_count;
    double half_angle; /**< Cone half-angle in radians, [0, pi]. */
} mk_orientation_lattice;

/** Sampled target pose and its roll, tilt and azimuth lattice coordinates. */
typedef struct mk_orientation_sample {
    uint32_t struct_size MK_STRUCT_SIZE;
    double position[3];
    double quaternion[4]; /**< x, y, z, w. */
    uint32_t roll_index;
    uint32_t tilt_index; /**< 0 is the cone centre. */
    uint32_t azimuth_index;
} mk_orientation_sample;

/** Finite planning limits used for complete periodic-lift enumeration. */
typedef struct mk_joint_lift_request {
    uint32_t struct_size MK_STRUCT_SIZE;
    uint32_t joint_count;
    double lower[MK_MAX_JOINTS];
    double upper[MK_MAX_JOINTS];
    uint8_t periodic[MK_MAX_JOINTS];
} mk_joint_lift_request;

/** Joint values after a legal periodic lift and each joint's wrap count. */
typedef struct mk_joint_lift {
    uint32_t struct_size MK_STRUCT_SIZE;
    double joints[MK_MAX_JOINTS];
    int32_t wraps[MK_MAX_JOINTS];
} mk_joint_lift;

/** External-axis Cartesian product. A rule is a one-point equal-bound range. */
typedef struct mk_external_lattice {
    uint32_t struct_size MK_STRUCT_SIZE;
    uint32_t joint_count;
    uint32_t axis_count;
    uint32_t joint_indices[MK_MAX_JOINTS];
    uint32_t point_counts[MK_MAX_JOINTS];
    double lower[MK_MAX_JOINTS];
    double upper[MK_MAX_JOINTS];
} mk_external_lattice;

/** One external-axis lattice point in full joint-vector coordinates. */
typedef struct mk_external_cell {
    uint32_t struct_size MK_STRUCT_SIZE;
    double joints[MK_MAX_JOINTS];
    uint32_t coordinates[MK_MAX_JOINTS]; /**< In external-axis descriptor order. */
} mk_external_cell;

/** Space screws of external joints, in a common root frame at q=0.
 * Entries follow each chain's root-to-tip order. Scope 0 moves the arm base,
 * scope 1 moves the work frame, scope 2 moves both. Kind 0 is prismatic, kind 1 is revolute. */
typedef struct mk_serial_cell_model {
    uint32_t struct_size MK_STRUCT_SIZE;
    uint32_t joint_count;
    uint32_t external_count;
    uint32_t arm_joint_count; /**< 3–5 Cartesian joints or 6 serial-arm joints. */
    uint32_t arm_joint_indices[6];
    uint32_t external_joint_indices[MK_MAX_JOINTS];
    uint32_t external_scopes[MK_MAX_JOINTS];
    uint32_t external_kinds[MK_MAX_JOINTS];
    double external_axes[3*MK_MAX_JOINTS];
    double external_origins[3*MK_MAX_JOINTS];
    double base_position[3];
    double base_quaternion[4];
    double work_position[3];
    double work_quaternion[4];
    double tool_position[3];
    double tool_quaternion[4];
} mk_serial_cell_model;

/** Structured ladder costs and lattice dimensions. External axes use their
 * process weights in weights[]; speeds normalize travel costs. */
typedef struct mk_ladder_request {
    uint32_t struct_size MK_STRUCT_SIZE;
    uint32_t joint_count;
    uint32_t external_count;
    uint32_t roll_count;
    uint32_t tilt_count;
    uint32_t azimuth_count;
    double max_jump[MK_MAX_JOINTS];
    double weights[MK_MAX_JOINTS];
    double velocity[MK_MAX_JOINTS];
    double start_joints[MK_MAX_JOINTS];
    double roll_weight;
    uint32_t coarse_sample_stride; /**< 0 disables corridor optimization. */
    uint32_t coarse_lattice_stride;
    uint32_t corridor_radius;
    uint32_t corridor_widenings;
    /** Lattice cells a same-branch edge may move per sample: one entry per
     * external coordinate, then roll, tilt and azimuth. Each is at least one.
     * Callers derive them from the joint jumps, so the lattice never excludes
     * a pair the exact joint-jump check would accept. */
    uint32_t external_radius[MK_MAX_JOINTS];
    uint32_t roll_radius;
    uint32_t tilt_radius;
    uint32_t azimuth_radius;
} mk_ladder_request;

/** A blocked transition into sample, using local candidate indices. */
typedef struct mk_ladder_edge {
    uint32_t struct_size MK_STRUCT_SIZE;
    uint32_t sample;
    uint32_t from_candidate;
    uint32_t to_candidate;
} mk_ladder_edge;

/** Search status, failure location, path cost and selected search backend. */
typedef struct mk_ladder_result {
    uint32_t struct_size MK_STRUCT_SIZE;
    uint32_t failed_sample; /**< UINT32_MAX on success. */
    uint32_t failure_kind; /**< 0 success, 1 empty candidates, 2 no legal edges. */
    double failed_distance;
    double cost;
    uint64_t tested_edges;
    uint32_t backend; /**< 1 structured, 2 coarse corridor. */
} mk_ladder_result;

/** Differential path solve: J q' = task_velocity and
 * J q'' = task_acceleration - J' q'. Known redundant rates are held exact. */
typedef struct mk_differential_request {
    uint32_t struct_size MK_STRUCT_SIZE;
    uint32_t joint_count;
    uint8_t known[MK_MAX_JOINTS];
    double known_first[MK_MAX_JOINTS];
    double known_second[MK_MAX_JOINTS];
    double task_velocity[6];
    double task_acceleration[6];
    double rank_tolerance;
    double linear_tolerance;
    double angular_tolerance;
} mk_differential_request;
/** Numerical rank, singularity and residual errors of a differential solve. */
typedef struct mk_differential_report {
    uint32_t struct_size MK_STRUCT_SIZE;
    uint32_t rank;
    uint32_t singular;
    double velocity_error;
    double acceleration_error;
} mk_differential_report;

/** Candidate-array slice for one path distance; offsets are global indices. */
typedef struct mk_configuration_sample {
    uint32_t struct_size MK_STRUCT_SIZE;
    double distance;
    uint32_t first_candidate;
    uint32_t candidate_count;
} mk_configuration_sample;

/**
 * Joint path derivatives are with respect to path parameter s. `second` is the
 * second derivative leaving the sample and `second_before` the one arriving at
 * it; they differ where the path's curvature jumps, such as where a line meets
 * an arc, and are equal elsewhere.
 */
typedef struct mk_path_sample {
    uint32_t struct_size MK_STRUCT_SIZE;
    double s;
    uint32_t joint_count;
    uint32_t piece_id; /**< Piece leaving this sample; zero means no authored grouping. */
    double position[MK_MAX_JOINTS];
    double first[MK_MAX_JOINTS];
    double second[MK_MAX_JOINTS];
    double second_before[MK_MAX_JOINTS];
    double angular_rate; /**< Authored circular angle per metre; zero for other pieces. */
} mk_path_sample;

/* ------------------------------------------------------------------------- */
/* Redundancy refinement                                                     */
/* ------------------------------------------------------------------------- */

/** One knot of a redundancy curve. Units are joint units and metres of path
 * distance. feed and feed_gradient are conservative span caps; they matter
 * only for coordinates with finite rate limits. */
typedef struct mk_refinement_sample {
    uint32_t struct_size MK_STRUCT_SIZE;
    double s;
    double feed;
    double feed_gradient;
    double lower[MK_MAX_JOINTS];
    double upper[MK_MAX_JOINTS];
} mk_refinement_sample;
/** Per-coordinate drive limits; a coordinate whose velocity and acceleration
 * are both infinite has free rates. The objective is the costs plus the
 * curvature energy, so costs must make it bounded. */
typedef struct mk_refinement_limits {
    uint32_t struct_size MK_STRUCT_SIZE;
    uint32_t coordinate_count;
    double max_velocity[MK_MAX_JOINTS];
    double max_acceleration[MK_MAX_JOINTS];
    double curvature_weight;
} mk_refinement_limits;
/** Local linearized arm bound on value (0), first (1), or second (2).
 * Coefficients multiply the redundant coordinates at one knot. */
typedef struct mk_refinement_bound {
    uint32_t struct_size MK_STRUCT_SIZE;
    uint32_t sample;
    uint32_t derivative;
    double coefficients[MK_MAX_JOINTS];
    double lower;
    double upper;
} mk_refinement_bound;
/** Refined redundant coordinates and their first and second path derivatives. */
typedef struct mk_refinement_solution {
    uint32_t struct_size MK_STRUCT_SIZE;
    double value[MK_MAX_JOINTS];
    double first[MK_MAX_JOINTS];
    double second[MK_MAX_JOINTS];
} mk_refinement_solution;
/** Which departures of a refinement cost's linear form from its target are penalized. */
enum { MK_COST_BOTH_SIDES = 0, MK_COST_BELOW_TARGET = 1, MK_COST_ABOVE_TARGET = 2 };
/** Squared linear form at one knot on value (0) or first (1):
 * weight * (coefficients . x - target)^2, integrated over the knot's share of
 * the path. Linearized arm joint rates make it a joint-motion objective;
 * unit coefficients and a target value make it a pull towards that value.
 * A one-sided cost penalizes only the departure on its side, exactly: a
 * clearance from a limit costs nothing once it is met. */
typedef struct mk_refinement_cost {
    uint32_t struct_size MK_STRUCT_SIZE;
    uint32_t sample;
    uint32_t derivative;
    uint32_t side;
    double coefficients[MK_MAX_JOINTS];
    double target;
    double weight;
} mk_refinement_cost;
/** Deterministic sparse banded C2 cubic smoothing QP. Every span is bounded
 * using its Bernstein control polygons, including between authored knots. */
MK_API mk_result MK_CALL mk_refine_redundancy(
    const mk_refinement_limits *limits,
    const mk_refinement_sample *samples MK_IN_ARRAY(sample_count), uint32_t sample_count,
    const mk_refinement_bound *bounds MK_IN_ARRAY(bound_count), uint32_t bound_count,
    const mk_refinement_cost *costs MK_IN_ARRAY(cost_count), uint32_t cost_count,
    mk_refinement_solution *out_solutions MK_OUT_ARRAY(sample_count));

/* ------------------------------------------------------------------------- */
/* Time law types                                                            */
/* ------------------------------------------------------------------------- */

/** Distance Taylor polynomial through degree five; endpoint derivatives at tau=0, seconds. */
typedef struct mk_time_stage {
    uint32_t struct_size MK_STRUCT_SIZE;
    int64_t start_ns;
    int64_t duration_ns;
    double start_s;
    double speed;
    double acceleration;
    double jerk;
    double snap;
    double crackle;
} mk_time_stage;

/** Retained affine preparation, owned by its publication law. Raw stages use
 * the original global source clock; the output law is local to output_epoch_ns.
 * These values are provenance, not a new execution certificate. Blocks name
 * generating-control intervals: a retained moving bridge can contain several
 * original intervals despite being one block in its new look-ahead planner.
 */
typedef struct mk_path_source_info {
    uint32_t struct_size MK_STRUCT_SIZE;
    int64_t output_epoch_ns;
    int64_t raw_begin_ns;
    int64_t raw_end_ns;
    uint32_t raw_stage_count;
    uint32_t block_count;
    uint32_t impulse_count;
} mk_path_source_info;
typedef struct mk_path_source_block {
    uint32_t struct_size MK_STRUCT_SIZE;
    double begin_s;
    double end_s;
    double max_velocity;
    double max_acceleration;
    double max_jerk;
    double generating_velocity;
    double generating_acceleration;
    double generating_jerk;
} mk_path_source_block;
typedef struct mk_path_source_impulse {
    uint32_t struct_size MK_STRUCT_SIZE;
    int64_t delay_ns;
    double amplitude;
} mk_path_source_impulse;

/** Constraint kinds recorded when a time-law stage meets a limiting cap. */
enum { MK_TIMING_BINDING_JOINT_VELOCITY = 1,
    MK_TIMING_BINDING_JOINT_ACCELERATION = 2,
    MK_TIMING_BINDING_FEED_CAP = 3, MK_TIMING_BINDING_JOINT_JERK = 4 };
/** Limiting constraint for one stage; joint is UINT32_MAX for a feed cap. */
typedef struct mk_timing_binding {
    uint32_t struct_size MK_STRUCT_SIZE;
    uint32_t stage_index;
    uint32_t kind;
    uint32_t joint; /**< UINT32_MAX for a feed cap. */
    double limit;
} mk_timing_binding;

/* ------------------------------------------------------------------------- */
/* Kinematics                                                                */
/* ------------------------------------------------------------------------- */

/** Construct only known exact decompositions of a compiled 6R chain. */
MK_API mk_result MK_CALL mk_eaik_create(const mk_eaik_model *model,
    mk_eaik_handle *out_solver MK_OUT MK_OWNED);
/** Release an EAIK solver handle. */
MK_API void MK_CALL mk_eaik_destroy(mk_eaik_handle solver);
/** Evaluate the compiled 6R chain at the supplied six joint values. */
MK_API mk_result MK_CALL mk_eaik_forward(mk_eaik_handle solver,
    const double *joints MK_IN_ARRAY(joint_count), uint32_t joint_count,
    mk_analytic_pose *out_pose MK_OUT);
/** Return all exact inverse solutions for the target pose, with branch and
 * singularity metadata. Least-squares approximations are rejected; out_count
 * reports the number of returned solutions. */
MK_API mk_result MK_CALL mk_eaik_inverse(mk_eaik_handle solver,
    const mk_analytic_pose *target,
    mk_analytic_solution *out_solutions MK_OUT_ARRAY(solution_capacity),
    uint32_t solution_capacity, uint32_t *out_count MK_OUT);

/** Return exact inverse solutions for one physical configuration. The seed
 * chooses equivalent joint angles; out_count reports the returned solutions. */
MK_API mk_result MK_CALL mk_eaik_inverse_labelled(mk_eaik_handle solver,
    const mk_eaik_configuration *configuration, const mk_analytic_pose *target,
    const double *seed MK_IN_ARRAY(joint_count), uint32_t joint_count,
    mk_analytic_solution *out_solutions MK_OUT_ARRAY(solution_capacity),
    uint32_t solution_capacity, uint32_t *out_count MK_OUT);

/** Evaluate the Cartesian chain and return its TCP pose. */
MK_API mk_result MK_CALL mk_analytic_cartesian_forward(const mk_analytic_cartesian_model *model,
    const double *joints MK_IN_ARRAY(joint_count), uint32_t joint_count, mk_analytic_pose *out_pose MK_OUT);
/** All geometric branches, before limits/wrap enumeration by the sampler.
 * axis_only frees TCP spin; fixed orientation filters branches by full rotation.
 * The seed selects C at its explicit axis singularity. */
MK_API mk_result MK_CALL mk_analytic_cartesian_inverse(const mk_analytic_cartesian_model *model,
    const mk_analytic_pose *target, uint32_t axis_only, double singular_c_seed,
    mk_analytic_solution *out_solutions MK_OUT_ARRAY(solution_capacity), uint32_t solution_capacity,
    uint32_t *out_count MK_OUT);

/* ------------------------------------------------------------------------- */
/* Candidate generation                                                      */
/* ------------------------------------------------------------------------- */

/** Count first, then allocate exactly enough output. Invalid requests fail before writing. */
MK_API mk_result MK_CALL mk_orientation_lattice_count(const mk_orientation_lattice *lattice,
    uint32_t *out_count MK_OUT);
/** Sample target poses in deterministic lattice order. sample_capacity is the
 * number of output records; out_count reports the generated count. */
MK_API mk_result MK_CALL mk_sample_orientations(const mk_orientation_lattice *lattice,
    const mk_analytic_pose *target, mk_orientation_sample *out_samples MK_OUT_ARRAY(sample_capacity),
    uint32_t sample_capacity, uint32_t *out_count MK_OUT);
/** All legal lifts, in lexicographic wrap order; zero count means limits reject the branch.
 * Infinite planning ranges or a count/index overflow return INVALID_ARGUMENT. */
MK_API mk_result MK_CALL mk_joint_lift_count(const mk_joint_lift_request *request,
    const double *joints MK_IN_ARRAY(joint_count), uint32_t joint_count, uint32_t *out_count MK_OUT);
/** Write every in-range periodic lift and its wrap counts in lexicographic
 * wrap order. lift_capacity counts records, and out_count reports the result. */
MK_API mk_result MK_CALL mk_enumerate_joint_lifts(const mk_joint_lift_request *request,
    const double *joints MK_IN_ARRAY(joint_count), uint32_t joint_count,
    mk_joint_lift *out_lifts MK_OUT_ARRAY(lift_capacity), uint32_t lift_capacity, uint32_t *out_count MK_OUT);
/** Count the Cartesian product of the external-axis points. */
MK_API mk_result MK_CALL mk_external_lattice_count(const mk_external_lattice *lattice,
    uint32_t *out_count MK_OUT);
/** Axis endpoints are included; the last external coordinate varies fastest.
 * Non-external joints are copied from the seed. Zero external axes yields one cell. */
MK_API mk_result MK_CALL mk_sample_external_cells(const mk_external_lattice *lattice,
    const double *seed MK_IN_ARRAY(joint_count), uint32_t joint_count,
    mk_external_cell *out_cells MK_OUT_ARRAY(cell_capacity), uint32_t cell_capacity, uint32_t *out_count MK_OUT);

/** Generate all legal EAIK cells, branches and lifts once, without truncation
 * or pruning. out_count is the number retained in the owned batch; destroy
 * that batch after its last read. */
MK_API mk_result MK_CALL mk_create_eaik_candidate_batch(mk_eaik_handle solver,
    const mk_eaik_configuration *configuration, const mk_serial_cell_model *model,
    const mk_external_lattice *external, const mk_orientation_lattice *orientation,
    const mk_joint_lift_request *limits, const mk_analytic_pose *target,
    const double *seed MK_IN_ARRAY(joint_count), uint32_t joint_count,
    mk_candidate_batch_handle *out_batch MK_OUT MK_OWNED, uint32_t *out_count MK_OUT);
/** Generate and retain every legal Cartesian candidate for later compact
 * reads. out_count reports the batch size; the caller owns out_batch.
 * Free-spin/cone cells solve the tool-axis constraint; repeated geometric
 * configurations retain their first lattice coordinates. parameters includes
 * the TCP, so model.tool must be identity and XYZ joints must be nonperiodic. */
MK_API mk_result MK_CALL mk_create_cartesian_candidate_batch(const mk_analytic_cartesian_model *parameters,
    const mk_serial_cell_model *model, const mk_external_lattice *external,
    const mk_orientation_lattice *orientation, const mk_joint_lift_request *limits,
    const mk_analytic_pose *target, const double *seed MK_IN_ARRAY(joint_count), uint32_t joint_count,
    mk_candidate_batch_handle *out_batch MK_OUT MK_OWNED, uint32_t *out_count MK_OUT);
/** Release a retained candidate batch. */
MK_API void MK_CALL mk_candidate_batch_destroy(mk_candidate_batch_handle batch);
/** Copy a batch into candidate-major arrays, preserving full-record order.
 * Each joint and wrap row has joint_count entries. Coordinate rows contain
 * external cells, roll, tilt, azimuth, branch and singular metadata. The two
 * supplied array lengths must exactly match the batch dimensions. The batch
 * remains reusable, and concurrent reads are safe. */
MK_API mk_result MK_CALL mk_read_candidate_batch(mk_candidate_batch_handle batch,
    double *out_joints MK_OUT_ARRAY(joint_value_count),
    int32_t *out_wraps MK_OUT_ARRAY(joint_value_count), uint32_t joint_value_count,
    uint32_t *out_coordinates MK_OUT_ARRAY(coordinate_count), uint32_t coordinate_count,
    uint32_t *out_count MK_OUT);

/* ------------------------------------------------------------------------- */
/* Path differential                                                         */
/* ------------------------------------------------------------------------- */

/** Solve J q' = task velocity and J q'' = task acceleration - J' q'.
 * Jacobians are 6 x joint_count, row-major; J' is dJ/ds. A disconnected
 * solve returns MK_ERROR_GENERATION with a sample-distance diagnostic in
 * out_report. */
MK_API mk_result MK_CALL mk_path_differential(const mk_differential_request *request,
    const double *jacobian MK_IN_ARRAY(jacobian_count),
    const double *jacobian_prime MK_IN_ARRAY(jacobian_count), uint32_t jacobian_count,
    uint32_t joint_count, double *out_first MK_OUT_ARRAY(joint_count),
    double *out_second MK_OUT_ARRAY(joint_count), mk_differential_report *out_report MK_OUT);

/* ------------------------------------------------------------------------- */
/* Ladder and configuration search                                           */
/* ------------------------------------------------------------------------- */

/** Compact equivalent of filtered ladder search. Joints are candidate-major,
 * with joint_count values per candidate. Coordinates are candidate-major:
 * external_count external cells, then roll, tilt, azimuth and branch.
 * Wrap and singular metadata stay with the caller; search uses physical joints.
 * Array lengths must exactly match these dimensions. */
MK_API mk_result MK_CALL mk_search_ladder_compact_filtered(const mk_ladder_request *request,
    const mk_configuration_sample *samples MK_IN_ARRAY(sample_count), uint32_t sample_count,
    const double *joints MK_IN_ARRAY(joint_value_count), uint32_t joint_value_count,
    const uint32_t *coordinates MK_IN_ARRAY(coordinate_count), uint32_t coordinate_count,
    const double *state_costs MK_IN_ARRAY(candidate_count), uint32_t candidate_count,
    const mk_ladder_edge *blocked_edges MK_IN_ARRAY(blocked_edge_count), uint32_t blocked_edge_count,
    uint32_t *out_indices MK_OUT_ARRAY(sample_count), mk_ladder_result *out_result MK_OUT);

/* ------------------------------------------------------------------------- */
/* Paths and time laws                                                       */
/* ------------------------------------------------------------------------- */

/** Continuous 3-D position-deviation bound between two quintic Bernstein curves.
 * Controls are three axis-major rows of six ordinates (control_count must be 18).
 * The reference parameter is piecewise affine in distance: knot k maps to k/(knot_count-1).
 * Actual controls span [from,to]. Uses the same de Casteljau cell restrictions and
 * 512-epsilon arithmetic reserve as the Cartesian merge-budget proof.
 */
MK_API mk_result MK_CALL mk_quintic_path_deviation(
    const double* actual MK_IN_ARRAY(control_count), const double* reference MK_IN_ARRAY(control_count),
    uint32_t control_count, const double* distances MK_IN_ARRAY(knot_count), uint32_t knot_count,
    double from, double to, double* out_bound MK_OUT);

/** Copy ordered joint path samples into an owned path handle. The caller may
 * release or reuse the input array after this call. */
MK_API mk_result MK_CALL mk_path_create(const mk_path_sample *samples MK_IN_ARRAY(sample_count),
    uint32_t sample_count, mk_path_handle *out_path MK_OUT MK_OWNED);
/** Independent owned handle to the same immutable values; no geometry/law copy. */
MK_API mk_result MK_CALL mk_path_retain(mk_path_handle source,
    mk_path_handle *out_retained MK_OUT MK_OWNED);
/** Release a path handle. */
MK_API void MK_CALL mk_path_destroy(mk_path_handle path);
/** Copy ordered polynomial time stages into an owned time-law handle. The
 * caller may release or reuse the input array after this call. */
MK_API mk_result MK_CALL mk_time_law_create(const mk_time_stage *stages MK_IN_ARRAY(stage_count),
    uint32_t stage_count, mk_time_law_handle *out_law MK_OUT MK_OWNED);
/** Independent owned handle to the same immutable values; no geometry/law copy. */
MK_API mk_result MK_CALL mk_time_law_retain(mk_time_law_handle source,
    mk_time_law_handle *out_retained MK_OUT MK_OWNED);
/** Release a time-law handle. */
MK_API void MK_CALL mk_time_law_destroy(mk_time_law_handle law);
/** Independently mutable scalar polynomial snapshot. Contains distance values
 * only, without geometry, shaping history, limits or certification claims.
 */
MK_API mk_result MK_CALL mk_time_law_copy_trajectory(mk_time_law_handle law,
    mk_trajectory_handle *out_trajectory MK_OUT MK_OWNED);
/** Independent geometry owner from an affine source law, even after its
 * original timing stream/path handles retire. Unsupported without provenance.
 */
MK_API mk_result MK_CALL mk_time_law_retain_geometry(mk_time_law_handle law,
    mk_path_handle *out_path MK_OUT MK_OWNED);

/** Unsupported for laws not emitted by affine jerk timing. All getters preserve
 * immutable preparation/history after the stream or original law retires.
 */
MK_API mk_result MK_CALL mk_time_law_source_info(mk_time_law_handle law,
    mk_path_source_info *out_info MK_OUT);
MK_API mk_result MK_CALL mk_time_law_source_stage(mk_time_law_handle law,
    uint32_t index, mk_time_stage *out_stage MK_OUT);
MK_API mk_result MK_CALL mk_time_law_source_block(mk_time_law_handle law,
    uint32_t index, mk_path_source_block *out_block MK_OUT);
MK_API mk_result MK_CALL mk_time_law_source_impulse(mk_time_law_handle law,
    uint32_t index, mk_path_source_impulse *out_impulse MK_OUT);

/** Returns seconds from the time-law epoch; exact at stage boundaries. */
MK_API mk_result MK_CALL mk_path_distance_to_time(mk_time_law_handle law,
    double s, double *out_seconds MK_OUT);
/**
 * Returns the path distance reached at each of `count` times, in seconds from the time-law
 * epoch: the inverse of mk_path_distance_to_time, evaluated in closed form per stage. Times
 * outside the law clamp to its first and last distance. Non-finite times are rejected.
 * One call replaces a bisection of mk_path_distance_to_time per sample.
 */
MK_API mk_result MK_CALL mk_path_times_to_distances(mk_time_law_handle law,
    const double *seconds MK_IN_ARRAY(count), uint32_t count,
    double *out_distances MK_OUT_ARRAY(count));
/** Return the number of recorded limiting constraints on a time law. */
MK_API mk_result MK_CALL mk_time_law_binding_count(mk_time_law_handle law,
    uint32_t *out_count MK_OUT);
/** Read one recorded binding by zero-based index. Use
 * mk_time_law_binding_count to obtain the valid index range. */
MK_API mk_result MK_CALL mk_time_law_get_binding(mk_time_law_handle law,
    uint32_t index, mk_timing_binding *out_binding);
/** Lower a path and time law to a new owned trajectory using quintic Hermite
 * pieces. Adaptive knots and exact polynomial-deviation extrema enforce the
 * requested tolerance. */
MK_API mk_result MK_CALL mk_path_lower(mk_path_handle path, mk_time_law_handle law,
    double tolerance, mk_trajectory_handle *out_trajectory MK_OUT MK_OWNED);
/** Lower materialized trajectory coefficients under a monotonic cubic clock.
 * Clock distance is seconds in the source trajectory; subranges are permitted.
 * Retains shaping and uses the common bounded degree-five lowerer. The caller
 * must certify physical limits, events, geometry tolerance and revision ownership.
 */
MK_API mk_result MK_CALL mk_trajectory_retime(mk_trajectory_handle source,mk_time_law_handle clock,
    double tolerance,mk_trajectory_handle *out_trajectory MK_OUT MK_OWNED);
/** Stop from a retained affine publication's raw source state, using its
 * generating controls. Preserves scalar shaping history, original feed caps,
 * physical rows and interpolation budgets. Returns an unpublished certified
 * lowering; the compiler still performs its ordinary task/plan/device checks.
 * Source law/path must share the same retained preparation. Budgets bound the
 * touched geometry spans and raw/filtered stages. Empty/unsafe tails refuse.
 */
MK_API mk_result MK_CALL mk_path_stop(mk_path_handle path, mk_time_law_handle law,
    int64_t anchor_ns, uint32_t max_path_spans, uint32_t max_stage_count,
    mk_time_law_handle *out_law MK_OUT MK_OWNED,
    mk_trajectory_handle *out_trajectory MK_OUT MK_OWNED);

/* ------------------------------------------------------------------------- */
/* Path timing                                                               */
/* ------------------------------------------------------------------------- */

/** Validation metadata for a time law. Strict process mode reports a binding
 * joint and sustainable speed scale instead of retrying or stretching. */
typedef struct mk_timing_report {
    uint32_t struct_size MK_STRUCT_SIZE;
    uint32_t adjustments;
    uint32_t joint;
    uint32_t derivative; /**< 1 velocity, 2 acceleration; zero on acceptance. */
    double value;
    double limit;
    double sustainable_scale;
    /** How many windows the path was timed in (one for a path that is not cut). */
    uint32_t windows;
    /** Retained for ABI compatibility. Exact controllable/reachable window sweeps always report zero. */
    uint32_t boundary_lowerings;
} mk_timing_report;
/** Reachability-based TOPP-RA timing and its validated lowered trajectory.
 * require_feasible_path=1 forbids smoothing retries and uniform stretch. */
MK_API mk_result MK_CALL mk_time_path(mk_path_handle path,
    const double *max_velocity MK_IN_ARRAY(joint_count),
    const double *max_acceleration MK_IN_ARRAY(joint_count), uint32_t joint_count,
    const double *speed_caps MK_IN_ARRAY(speed_cap_count), uint32_t speed_cap_count,
    double start_speed, double end_speed, double lowering_tolerance, uint32_t require_feasible_path,
    mk_timing_report *out_report MK_OUT,
    mk_time_law_handle *out_law MK_OUT MK_OWNED,
    mk_trajectory_handle *out_trajectory MK_OUT MK_OWNED);

/* ------------------------------------------------------------------------- */
/* Reusable timing sessions                                                  */
/* ------------------------------------------------------------------------- */

/** Snapshot one immutable path/limits/cap table for repeated endpoint timing.
 * The source path may be destroyed after creation. Session calls are serialized;
 * session timing uses one serial solver workspace, independent of helper settings.
 * Endpoints are speeds (not squared speeds). Switching between stopped and moving
 * endpoints rebuilds the endpoint-dependent grid/constraints. A failed call drops
 * retained backward state. Every successful law/trajectory is independently owned
 * and survives later calls or session destruction. Removing a session handle does
 * not cancel an already active call; subsequent calls reject the removed handle.
 */
MK_API mk_result MK_CALL mk_path_timing_session_create(mk_path_handle path,
    const double *max_velocity MK_IN_ARRAY(joint_count),
    const double *max_acceleration MK_IN_ARRAY(joint_count), uint32_t joint_count,
    const double *speed_caps MK_IN_ARRAY(speed_cap_count), uint32_t speed_cap_count,
    double lowering_tolerance, uint32_t require_feasible_path,
    mk_path_timing_session_handle *out_session MK_OUT MK_OWNED);
/** Release a reusable timing session; previously returned laws and trajectories remain owned by the caller. */
MK_API void MK_CALL mk_path_timing_session_destroy(mk_path_timing_session_handle session);
/** Time the session snapshot for fixed entry and exit speeds, returning independent owned results. */
MK_API mk_result MK_CALL mk_path_timing_session_time(mk_path_timing_session_handle session,
    double start_speed, double end_speed, mk_timing_report *out_report MK_OUT,
    mk_time_law_handle *out_law MK_OUT MK_OWNED,
    mk_trajectory_handle *out_trajectory MK_OUT MK_OWNED);
/** Fastest timing to any speed in the requested terminal interval. Unlike a
 * fixed endpoint, its upper bound need not be attainable. out_reached_speed is
 * the actual reached endpoint, which the next window must use as its entry.
 * All speeds are unsquared SI path speeds. Failure clears every result output.
 */
MK_API mk_result MK_CALL mk_path_timing_session_time_to_interval(mk_path_timing_session_handle session,
    double start_speed, double end_lower_speed, double end_upper_speed,
    double *out_reached_speed MK_OUT, mk_timing_report *out_report MK_OUT,
    mk_time_law_handle *out_law MK_OUT MK_OWNED,
    mk_trajectory_handle *out_trajectory MK_OUT MK_OWNED);
/** Complete feasible entry-speed interval for a requested terminal interval.
 * This performs a backward pass only, reusing retained state when possible.
 * entry_may_move=1 uses the conservative moving-boundary grid/constraints when
 * entry speed is not yet known; 0 restricts the returned interval to rest and
 * refuses a terminal request that cannot be reached from rest. A later
 * fully stopped timing call may rebuild the less conservative stopped problem.
 * Returned bounds are values, independent of later session updates/disposal.
 */
MK_API mk_result MK_CALL mk_path_timing_session_entry_interval(mk_path_timing_session_handle session,
    double end_lower_speed, double end_upper_speed, uint32_t entry_may_move,
    double *out_lower_speed MK_OUT, double *out_upper_speed MK_OUT);
/* ------------------------------------------------------------------------- */
/* Windowed timing streams                                                   */
/* ------------------------------------------------------------------------- */

/** Timing method selector for windowed path timing streams. */
enum { MK_PATH_TIMING_TOPPRA = 0, MK_PATH_TIMING_AFFINE_JERK = 1 };
/** Stream step state: awaiting a stable preview, ready to inspect, or complete. */
enum { MK_TIMING_STREAM_WAITING = 0, MK_TIMING_STREAM_READY = 1, MK_TIMING_STREAM_DONE = 2 };
/** Window and boundary metadata returned by mk_path_timing_stream_step. */
typedef struct mk_path_timing_stream_progress {
    uint32_t struct_size MK_STRUCT_SIZE;
    uint32_t state;
    uint32_t window_index;
    uint32_t total_windows;
    uint32_t first_span;
    uint32_t span_count;
    uint32_t first_stage;
    uint32_t final_window; /**< Explicit finality; total_windows may be unknown (zero). */
    double start_s;
    double end_s;
    double start_speed;
    double end_speed;
} mk_path_timing_stream_progress;
/** Derive per-joint lowering tolerances from the exact affine solver maps.
 * Both arrays contain three coefficients per joint (x,y,z), in joint order.
 * forward is actual FK for independent joint errors, with each nonzero
 * coefficient accurate to one double ULP; an arbitrary inverse is insufficient.
 * The Euclidean Cartesian error bound is relative to the admitted joint path.
 * Unmapped rows retain their separate auxiliary joint-space accuracy cap.
 */
MK_API mk_result MK_CALL mk_affine_lowering_budgets(
    const double *inverse MK_IN_ARRAY(coefficient_count),
    const double *forward MK_IN_ARRAY(coefficient_count), uint32_t coefficient_count,
    double cartesian_tolerance, double auxiliary_tolerance,
    double *out_tolerances MK_OUT_ARRAY(joint_count), uint32_t joint_count);

/** Physical derivative claims for a controlled source, separate from its
 * operating V/A/J requests. first/second bound the clock's first two rate
 * derivatives, including any normal rest-start clock reserved by the caller.
 * Geometry and all existing admission/lowering remain unchanged. */
typedef struct mk_path_clock_reserve {
    uint32_t struct_size MK_STRUCT_SIZE;
    double first, second, margin;
    mk_limits physical;
} mk_path_clock_reserve;

/** Immutable whole-path snapshot with guarded, validated window previews.
 * All windows use the same global grid, normalization and reserve policy.
 * lowering_tolerances must contain one positive interpolation error budget
 * per joint, in that joint's own units, before any geometry is prepared.
 * limits supplies positive claimed velocity/acceleration for every joint;
 * affine timing also requires positive claimed jerk. Position claims constrain
 * representation refinement as well as the final continuous certificate.
 * Start-at-limit tolerance is admitted once at the true whole-path start.
 * Other mk_limits policies remain the execution certificate's responsibility.
 * max_pending_windows is a hard count budget. A moving final speed requires
 * the complete horizon before the first preview, and therefore that budget
 * must cover every window. Ordinary stopped-final paths may retire a proven
 * stable prefix earlier. No preview is published to execution by this API.
 */
MK_API mk_result MK_CALL mk_path_timing_stream_create(mk_path_handle path,
    const mk_limits *limits, uint32_t method,
    const double *speed_caps MK_IN_ARRAY(speed_cap_count), uint32_t speed_cap_count,
    double start_speed, double end_speed,
    const double *lowering_tolerances MK_IN_ARRAY(tolerance_count), uint32_t tolerance_count,
    uint32_t require_feasible_path, uint32_t max_pending_windows,
    const mk_path_clock_reserve *MK_NULLABLE clock_reserve,
    mk_path_timing_stream_handle *out_stream MK_OUT MK_OWNED);
/** Configure positive scalar shaping once before the first step of an affine jerk
 * stream. This stream must contain one rest-to-rest domain with no internal
 * stop junctions: authored barriers must be separate domains, never convolved
 * away. Delays round to integer nanoseconds and must span less than one 10 s
 * window. max_stage_count bounds retained source context and each output window
 * (at most 8192). History advances only when the preview revision retires.
 * Each candidate re-enters normal path lowering and continuous joint admission;
 * Joint and feed bounds are pulled back over the actual impulse transport with
 * max_refinement_passes (1..64) bounds preflight; failure leaves the original
 * stream unconfigured. Only scalar windows and O(path knots) envelopes
 * are retained during preflight; no future trajectories are stored. Final feed
 * caps are checked at crossings and velocity extrema. Unsafe candidates
 * are refused, never silently stretched or published. Task/device compilation
 * and execution certification remain the caller's responsibility.
 */
MK_API mk_result MK_CALL mk_path_timing_stream_set_shaper(mk_path_timing_stream_handle stream,
    const double *delays_seconds MK_IN_ARRAY(impulse_count),
    const double *amplitudes MK_IN_ARRAY(impulse_count), uint32_t impulse_count,
    uint32_t max_stage_count, uint32_t max_refinement_passes);
/** Prepare a bounded rest-to-rest suffix from a generated path stop. The caller
 * must confirm physical rest (including shaping tails) before publication. Feed
 * ratio scales retained feed caps; drive/position bounds stay unchanged. Timing
 * uses restricted derivative jets, but lowering always uses the original path.
 * Does not publish motion or retire any previous execution revision.
 */
MK_API mk_result MK_CALL mk_path_resume_stream(mk_path_handle path, mk_time_law_handle stopped_law,
    double feed_ratio, uint32_t max_path_spans, uint32_t max_pending_windows,
    uint32_t max_stage_count, uint32_t max_refinement_passes,
    mk_path_timing_stream_handle *out_stream MK_OUT MK_OWNED);
/** Moving feed revision from the retained raw state at an output-law clock.
 * First-block position solve and the look-ahead suffix share original geometry,
 * physical rows and shaping history. Lowered feed is attained through the
 * transition, never by clipping the initial state. Preview/commit ownership and
 * normal compiler/device certification remain required. Nonlinear shaped
 * geometry is admitted only after the complete filtered future and stopping
 * tail have passed their transport and physical certificates. */
MK_API mk_result MK_CALL mk_path_retime_stream(mk_path_handle path, mk_time_law_handle law,
    int64_t anchor_ns, double feed_ratio, uint32_t max_path_spans, uint32_t max_pending_windows,
    uint32_t max_stage_count, mk_path_timing_stream_handle* out_stream MK_OUT MK_OWNED);
/** Release a timing stream; previously returned laws and trajectories remain owned by the caller. */
MK_API void MK_CALL mk_path_timing_stream_destroy(mk_path_timing_stream_handle stream);
/** Advances by at most one input window, then offers a candidate if proven.
 * WAITING/DONE return empty owned handles. READY returns independently owned
 * law/trajectory data and a guard token. Another step supersedes older tokens.
 * Progress distances/speeds are the actual clock-boundary states in the original
 * path coordinate. Numerical solver interfaces need not fall on integer ticks:
 * an owned fractional tail continues into the next preview. Span/stage metadata
 * describes the nominal solver window, whose binding indices remain local.
 * Feed/process caps and transformation context still require external certification.
 * Laws/trajectories survive source/stream/token disposal. Calls are serialized.
 */
MK_API mk_result MK_CALL mk_path_timing_stream_step(mk_path_timing_stream_handle stream,
    mk_path_timing_stream_progress *out_progress MK_OUT,
    mk_path_timing_preview_handle *out_preview MK_OUT MK_OWNED,
    mk_timing_report *out_report MK_OUT,
    mk_time_law_handle *out_law MK_OUT MK_OWNED,
    mk_trajectory_handle *out_trajectory MK_OUT MK_OWNED);
/** Retire stable raw timing into unpublished transform context. This is not execution
 * publication: transformed output still requires task/clearance/drive/seam/event certification.
 * Tokens remain caller-owned and must be destroyed, including after commit.
 */
MK_API mk_result MK_CALL mk_path_timing_stream_commit(mk_path_timing_stream_handle stream,
    mk_path_timing_preview_handle preview);
/** Release a preview token, including after a successful stream commit. */
MK_API void MK_CALL mk_path_timing_preview_destroy(mk_path_timing_preview_handle preview);

/* ------------------------------------------------------------------------- */
/* Reference timing                                                          */
/* ------------------------------------------------------------------------- */

/**
 * The same timing on the grid the adaptive one replaces: 32 TOPP-RA stages a span and the whole path in one window,
 * whatever its length. It is the reference the adaptive grid and the windows are tested against (their timing within a
 * fraction of a percent of this one), and costs a grid of every span's 32 stages: for tests and tools, not for planning.
 */
MK_API mk_result MK_CALL mk_time_path_reference(mk_path_handle path,
    const double *max_velocity MK_IN_ARRAY(joint_count),
    const double *max_acceleration MK_IN_ARRAY(joint_count), uint32_t joint_count,
    const double *speed_caps MK_IN_ARRAY(speed_cap_count), uint32_t speed_cap_count,
    double start_speed, double end_speed, double lowering_tolerance, uint32_t require_feasible_path,
    mk_timing_report *out_report MK_OUT,
    mk_time_law_handle *out_law MK_OUT MK_OWNED,
    mk_trajectory_handle *out_trajectory MK_OUT MK_OWNED);

/* ------------------------------------------------------------------------- */
/* Trajectory transforms                                                     */
/* ------------------------------------------------------------------------- */

/**
 * A copy of `trajectory` whose coupled joints are exactly the sum of their terms: for each term in order,
 * follower += ratio * leader (every degree), plus offset in the constant term. A follower's terms must come
 * together and after the terms of any joint they lead, as the compiled coupling graph orders them; the
 * followers' own coefficients are replaced, not added to. A row already satisfying the whole
 * normalized-time polynomial identity within arithmetic roundoff is retained, avoiding a
 * second ill-conditioned projection of analytically composed stationary rows.
 */
MK_API mk_result MK_CALL mk_project_couplings(mk_trajectory_handle trajectory,
    const uint32_t *followers MK_IN_ARRAY(term_count), const uint32_t *leaders MK_IN_ARRAY(term_count),
    const double *ratios MK_IN_ARRAY(term_count), const double *offsets MK_IN_ARRAY(term_count),
    uint32_t term_count, mk_trajectory_handle *out_trajectory MK_OUT MK_OWNED);
/**
 * A copy of `trajectory` with runs of its segments replaced by one quintic each, so a path lowered to hundreds of short
 * segments a second does not fill a robot's queue or a device's link. A run is merged when the quintic through its
 * start state and end state stays within the per-joint tolerances of the segments it replaces, in position, velocity and
 * acceleration, at their joins and across the run, takes no joint past its velocity or acceleration limit where the
 * segments it replaces keep to it (and no further than they are where they are past it themselves, as a path timed
 * to cruise at a limit is), stays within the position bounds `position_lower` and `position_upper` in the same way
 * (a path held at a bound stays on it), and is no longer than `max_duration_seconds`. Segments of degree 1 (chords) are
 * never merged. Runs are found longest first by doubling and then bisecting.
 */
MK_API mk_result MK_CALL mk_merge_segments(mk_trajectory_handle trajectory,
                                           const double *position_tolerance MK_IN_ARRAY(joint_count),
                                           const double *velocity_tolerance MK_IN_ARRAY(joint_count),
                                           const double *acceleration_tolerance MK_IN_ARRAY(joint_count),
                                           const double *velocity_limit MK_IN_ARRAY(joint_count),
                                           const double *acceleration_limit MK_IN_ARRAY(joint_count),
                                           const double *position_lower MK_IN_ARRAY(joint_count),
                                           const double *position_upper MK_IN_ARRAY(joint_count),
                                           uint32_t joint_count, double max_duration_seconds,
                                           mk_trajectory_handle *out_trajectory MK_OUT MK_OWNED);

/** As mk_merge_segments, with continuous position-error allowances and derivative bounds
 * 2*position_tolerance/T and 8*position_tolerance/T^2 for each candidate's actual duration T.
 * Physical velocity, acceleration, jerk and position bounds apply to every candidate.
 * Positive infinity in jerk_limit denotes an unclaimed jerk bound.
 * Zero position allowance requires exact preservation.
 */
MK_API mk_result MK_CALL mk_merge_segments_position_budget(mk_trajectory_handle trajectory,
    const double *position_tolerance MK_IN_ARRAY(joint_count),
    const double *velocity_limit MK_IN_ARRAY(joint_count),
    const double *acceleration_limit MK_IN_ARRAY(joint_count),
    const double *jerk_limit MK_IN_ARRAY(joint_count),
    const double *position_lower MK_IN_ARRAY(joint_count),
    const double *position_upper MK_IN_ARRAY(joint_count),
    uint32_t joint_count, double max_duration_seconds,
    mk_trajectory_handle *out_trajectory MK_OUT MK_OWNED);

/** The most impulses one joint's input shaper may have. */
/** Maximum number of input-shaper impulses for each joint. */
enum { MK_MAX_SHAPER_IMPULSES = 8 };
/**
 * A copy of `trajectory` convolved with an input shaper: joint `j` of the result is the sum over its impulses `i` of
 * `amplitudes[j * MK_MAX_SHAPER_IMPULSES + i]` times the joint's original motion delayed by `delays_seconds[j *
 * MK_MAX_SHAPER_IMPULSES + i]`. The trajectory is held at rest beyond either end (its first position before it starts,
 * its last position after it ends), so the result is as much longer as the longest delay: the shaper's tail, in which
 * the machine settles. Impulse counts are at most MK_MAX_SHAPER_IMPULSES; the amplitudes of a joint are positive and add
 * up to 1, which is why shaping never raises a joint's velocity or acceleration; delays are not negative. A joint
 * with one impulse of amplitude 1 is only delayed. The result is exact: each piece of it is the sum of the delayed
 * polynomials, and its segments are cut wherever any delayed copy changes segment. `table_size` is `joint_count *
 * MK_MAX_SHAPER_IMPULSES`. Joints that follow others are to be projected again after.
 */
MK_API mk_result MK_CALL mk_shape_trajectory(mk_trajectory_handle trajectory, const uint32_t *impulse_counts MK_IN_ARRAY(joint_count),
                                             const double *delays_seconds MK_IN_ARRAY(table_size),
                                             const double *amplitudes MK_IN_ARRAY(table_size), uint32_t joint_count,
                                             uint32_t table_size, mk_trajectory_handle *out_trajectory MK_OUT MK_OWNED);

/**
 * A copy of `trajectory` in which `joint` runs `lead_seconds` ahead of itself, the lead taken on its velocity averaged
 * over `window_seconds`: position + lead * (position(t + w/2) - position(t - w/2)) / w * taper(t). It is the
 * pressure-advance correction of an extruder: the filament is pushed ahead of the flow it will feed, and the window keeps
 * a trajectory whose acceleration steps from asking for more than the drive has. A trajectory is a plan that starts and
 * ends at rest, so the average never reaches past its ends (the joint is held at rest beyond them) and the lead tapers
 * to nothing over the window next to each end (`taper` is the product of a rise from the start and a fall to the end,
 * each 10x^3 - 15x^4 + 6x^5 of the distance from its end in windows and 1 beyond one window): the corrected joint starts and ends exactly at the plan's own position, velocity and
 * acceleration, where the plan before and the one after meet it. The result is cut at every segment boundary, each
 * boundary half a window either side and the taper's ends (where the correction changes form), and each piece of the
 * joint is the quintic through the corrected position, velocity and acceleration at its ends: exact away from the
 * tapers, continuous in all three everywhere. The other joints keep their motion. The caller follows with
 * `mk_project_couplings` for the joints that follow `joint`.
 */
MK_API mk_result MK_CALL mk_advance_joint(mk_trajectory_handle trajectory, uint32_t joint, double lead_seconds,
    double window_seconds, mk_trajectory_handle *out_trajectory MK_OUT MK_OWNED);
/** Pressure advance on a normalized context range from one continuous motion.
 * origin_ns is its elapsed offset from the true motion start; only final_context
 * applies the true end taper. Publish only where half a filter window of source
 * exists on each side, except at the true start/end. Artificial context edges
 * are not process stops. The result still needs drive/task/seam certification.
 */
MK_API mk_result MK_CALL mk_advance_joint_context(mk_trajectory_handle trajectory, uint32_t joint,
    double lead_seconds, double window_seconds, int64_t origin_ns, uint32_t final_context,
    mk_trajectory_handle *out_trajectory MK_OUT MK_OWNED);
/** Positive impulse convolution of one rest-to-rest scalar distance law.
 * Delays round to the nearest integer nanosecond; amplitudes are positive and
 * normalized before convolution. The result includes the final shaping tail.
 * max_stage_count is an explicit output resource budget. Authored stop barriers
 * delimit separate laws. This operation does not certify position-dependent
 * feed or joint limits: lower the result on the original path and retain the
 * normal continuous geometric, physical and execution-plan checks.
 */
MK_API mk_result MK_CALL mk_shape_time_law(mk_time_law_handle law,
    const double *delays_seconds MK_IN_ARRAY(impulse_count),
    const double *amplitudes MK_IN_ARRAY(impulse_count), uint32_t impulse_count,
    uint32_t max_stage_count, mk_time_law_handle *out_law MK_OUT MK_OWNED);

/* ------------------------------------------------------------------------- */
/* State-to-state motion                                                     */
/* ------------------------------------------------------------------------- */

/**
 * TIME: every joint takes the same duration. PHASE: every joint also follows
 * one profile scaled to its distance, so a rest-to-rest move is a straight
 * line in joint space (a planned edge, COLLISION.md CL-D7); Ruckig falls back
 * to time synchronization where phase is impossible.
 */
/** Ruckig synchronization policy for a state-to-state request. */
enum { MK_SYNCHRONIZATION_TIME = 0, MK_SYNCHRONIZATION_PHASE = 1 };
/** Position-target or velocity-target control mode for a state-to-state request. */
enum { MK_CONTROL_POSITION = 0, MK_CONTROL_VELOCITY = 1 };

/** Offline Ruckig request. Velocity mode ignores target position and velocity limits;
 * the caller certifies the resulting transient against physical V/A/J limits. */
typedef struct mk_state_to_state_request {
    uint32_t struct_size MK_STRUCT_SIZE;
    uint32_t joint_count;
    uint32_t synchronization; /**< MK_SYNCHRONIZATION_TIME or MK_SYNCHRONIZATION_PHASE. */
    uint32_t control_mode; /**< Position target or velocity target. */
    double current_position[MK_MAX_JOINTS];
    double current_velocity[MK_MAX_JOINTS];
    double current_acceleration[MK_MAX_JOINTS];
    double target_position[MK_MAX_JOINTS];
    double target_velocity[MK_MAX_JOINTS];
    double target_acceleration[MK_MAX_JOINTS];
    double max_velocity[MK_MAX_JOINTS];
    double max_acceleration[MK_MAX_JOINTS];
    double max_jerk[MK_MAX_JOINTS];
} mk_state_to_state_request;
/** Converts Ruckig Community's offline phases to degree-3 native segments. */
MK_API mk_result MK_CALL mk_generate_state_to_state(const mk_state_to_state_request *request,
    mk_trajectory_handle *out_trajectory MK_OUT MK_OWNED, int32_t *out_ruckig_result MK_OUT);

#ifdef __cplusplus
}
#endif
#endif
