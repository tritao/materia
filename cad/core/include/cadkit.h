#pragma once

#include <stdint.h>

/* Haxeon reads these Clang annotations when importing this header. Other
 * compilers see an empty ABI-neutral definition. */
#if defined(__clang__)
#  define CADKIT_HXI_ANNOTATE(name) __attribute__((annotate(name)))
#  define CADKIT_HXI_HANDLE __attribute__((annotate("hxi:handle")))
#  define CADKIT_HXI_HANDLE_DESTROY(symbol) __attribute__((annotate("hxi:handle_destroy")))
#  define CADKIT_HXI_OUT __attribute__((annotate("hxi:out")))
#  define CADKIT_HXI_OUT_ARRAY(count) __attribute__((annotate("hxi:out_array")))
#  define CADKIT_HXI_IN_ARRAY(count) __attribute__((annotate("hxi:in_array")))
#  define CADKIT_HXI_OUT_BUFFER(size) __attribute__((annotate("hxi:out_buffer=" #size)))
#  define CADKIT_HXI_INOUT __attribute__((annotate("hxi:inout")))
#  define CADKIT_HXI_OWNED __attribute__((annotate("hxi:owned")))
#  define CADKIT_HXI_UTF8 __attribute__((annotate("hxi:utf8")))
#  define CADKIT_HXI_RETURNS_BORROWED_UTF8 \
    __attribute__((annotate("hxi:returns_borrowed_utf8")))
#else
#  define CADKIT_HXI_HANDLE
#  define CADKIT_HXI_HANDLE_DESTROY(symbol)
#  define CADKIT_HXI_OUT
#  define CADKIT_HXI_OUT_ARRAY(count)
#  define CADKIT_HXI_IN_ARRAY(count)
#  define CADKIT_HXI_OUT_BUFFER(size)
#  define CADKIT_HXI_INOUT
#  define CADKIT_HXI_OWNED
#  define CADKIT_HXI_UTF8
#  define CADKIT_HXI_RETURNS_BORROWED_UTF8
#endif

#if defined(_WIN32) && defined(CADKIT_SHARED)
#  if defined(cadkit_core_EXPORTS)
#    define CADKIT_API __declspec(dllexport)
#  else
#    define CADKIT_API __declspec(dllimport)
#  endif
#else
#  define CADKIT_API
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef enum cad_result {
    CAD_OK = 0,
    CAD_ERROR_INVALID_HANDLE,
    CAD_ERROR_INVALID_ARGUMENT,
    CAD_ERROR_OPERATION_FAILED,
    CAD_ERROR_OUT_OF_MEMORY,
    CAD_ERROR_BUFFER_TOO_SMALL,
    CAD_ERROR_UNSUPPORTED
} cad_result;

typedef struct cad_vec3 {
    double x;
    double y;
    double z;
} cad_vec3;

typedef struct cad_bounds {
    cad_vec3 min;
    cad_vec3 max;
} cad_bounds;

/* A positive-separation closest-point solution. count is zero for contact or
   overlap; otherwise solution_index selects one of count equally close pairs. */
typedef struct cad_distance_witness {
    double distance;
    cad_vec3 first;
    cad_vec3 second;
    uint32_t count;
} cad_distance_witness;

typedef struct cad_mass_properties {
    double volume;
    double surface_area;
    cad_vec3 center_of_mass;
} cad_mass_properties;

/* A surface's or curve's own frame: a point on its axis, the axis's unit
 * direction, the geometry's unit reference direction across the axis (its
 * parametrisation's x, perpendicular to the axis) and the radius about the
 * axis (zero for a plane). */
typedef struct cad_axis {
    cad_vec3 origin;
    cad_vec3 direction;
    cad_vec3 reference;
    double radius;
} cad_axis;

/* Symmetric inertia matrix about the center of mass, for unit density.
 * Values have length^5 units because volume supplies the mass measure.
 */
typedef struct cad_inertia_tensor {
    double xx;
    double xy;
    double xz;
    double yy;
    double yz;
    double zz;
} cad_inertia_tensor;

/* Kept separate from cad_mass_properties to preserve the existing C ABI. */
typedef struct cad_physical_properties {
    double volume;
    double surface_area;
    cad_vec3 center_of_mass;
    cad_inertia_tensor inertia;
} cad_physical_properties;

/* Zero is invalid. Handles are opaque, process-local values with kind and generation checks. */
typedef uint32_t cad_shape CADKIT_HXI_HANDLE CADKIT_HXI_HANDLE_DESTROY(cad_shape_destroy);
typedef uint32_t cad_mesh CADKIT_HXI_HANDLE CADKIT_HXI_HANDLE_DESTROY(cad_mesh_destroy);
typedef uint32_t cad_operation CADKIT_HXI_HANDLE CADKIT_HXI_HANDLE_DESTROY(cad_operation_destroy);
typedef uint32_t cad_sketch CADKIT_HXI_HANDLE CADKIT_HXI_HANDLE_DESTROY(cad_sketch_destroy);
typedef uint32_t cad_feature_batch CADKIT_HXI_HANDLE CADKIT_HXI_HANDLE_DESTROY(cad_feature_batch_destroy);
typedef uint32_t cad_manifold_cache CADKIT_HXI_HANDLE CADKIT_HXI_HANDLE_DESTROY(cad_manifold_cache_destroy);

/* Haxeon projects counted input arrays of fixed-layout structures. Keeping
 * the handle in a one-field record preserves a bulk edge-list ABI while
 * making the list available to generated language bindings. */
typedef struct cad_shape_ref {
    cad_shape shape;
} cad_shape_ref;

typedef enum cad_shape_kind {
    CAD_SHAPE_UNKNOWN = 0,
    CAD_SHAPE_COMPOUND,
    CAD_SHAPE_COMPSOLID,
    CAD_SHAPE_SOLID,
    CAD_SHAPE_SHELL,
    CAD_SHAPE_FACE,
    CAD_SHAPE_WIRE,
    CAD_SHAPE_EDGE,
    CAD_SHAPE_VERTEX
} cad_shape_kind;

typedef enum cad_surface_kind {
    CAD_SURFACE_UNKNOWN = 0,
    CAD_SURFACE_PLANE,
    CAD_SURFACE_CYLINDER,
    CAD_SURFACE_CONE,
    CAD_SURFACE_SPHERE,
    CAD_SURFACE_TORUS,
    CAD_SURFACE_BEZIER,
    CAD_SURFACE_BSPLINE
} cad_surface_kind;

typedef enum cad_curve_kind {
    CAD_CURVE_UNKNOWN = 0,
    CAD_CURVE_LINE,
    CAD_CURVE_CIRCLE,
    CAD_CURVE_ELLIPSE,
    CAD_CURVE_HYPERBOLA,
    CAD_CURVE_PARABOLA,
    CAD_CURVE_BEZIER,
    CAD_CURVE_BSPLINE,
    CAD_CURVE_OFFSET
} cad_curve_kind;

typedef enum cad_history_relation {
    CAD_HISTORY_GENERATED = 0,
    CAD_HISTORY_MODIFIED,
    CAD_HISTORY_DELETED
} cad_history_relation;

typedef struct cad_mesh_options {
    double linear_deflection;
    double angular_deflection;
} cad_mesh_options;

/* Index range for one CAD face in the mesh index stream. face_index uses the
 * same zero-based ordering as cad_shape_subshape_at(..., CAD_SHAPE_FACE, ...).
 */
typedef struct cad_mesh_face_range {
    uint32_t face_index;
    uint32_t first_index;
    uint32_t index_count;
} cad_mesh_face_range;

/* Current live native handle counts; these are resource diagnostics, not byte sizes. */
typedef struct cad_resource_counts {
    uint32_t shape_count;
    uint32_t mesh_count;
    uint32_t operation_count;
    uint32_t manifold_cache_count;
} cad_resource_counts;

/* Modeling constructors. Points are world coordinates; angles use radians.
 * Counted arrays are borrowed for the call. All shape outputs are owned.
 * Failures zero the output handle. Wires must be connected; faces planar.
 */
CADKIT_API cad_result cad_line(cad_vec3 start, cad_vec3 end,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);
CADKIT_API cad_result cad_arc(cad_vec3 start, cad_vec3 middle, cad_vec3 end,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);
CADKIT_API cad_result cad_circle(cad_vec3 center, cad_vec3 normal, double radius,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);
/* An ellipse (or, with full = 0, the part of it from start_angle to end_angle counterclockwise about the normal) with its
 * major semi-axis along major_direction (perpendicular to the normal); angles are eccentric: the point at t is
 * center + major cos(t) u + minor sin(t) v, where u is major_direction and v the normal crossed with it. major >= minor. */
CADKIT_API cad_result cad_ellipse(cad_vec3 center, cad_vec3 normal, cad_vec3 major_direction, double major_radius,
    double minor_radius, double start_angle, double end_angle, uint8_t full,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);
/* A clamped uniform B-spline (unit weights, parameter 0..1) with the given control points, or the part of it between parameters
 * start and end (start < end, within 0..1). */
CADKIT_API cad_result cad_bspline(const cad_vec3* poles CADKIT_HXI_IN_ARRAY(pole_count), uint32_t pole_count,
    uint32_t degree, double start, double end, cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);
/* The rational quadratic Bezier from start to end whose control point is apex with weight `weight` (a conic arc: a circular arc for the
 * right weight), or the part of it between parameters t0 < t1 in 0..1. */
CADKIT_API cad_result cad_conic(cad_vec3 start, cad_vec3 apex, cad_vec3 end, double weight, double t0, double t1,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);
CADKIT_API cad_result cad_spline(
    const cad_vec3* points CADKIT_HXI_IN_ARRAY(point_count), uint32_t point_count,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);
CADKIT_API cad_result cad_polyline(
    const cad_vec3* points CADKIT_HXI_IN_ARRAY(point_count), uint32_t point_count,
    uint8_t closed, cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);
CADKIT_API cad_result cad_wire(
    const cad_shape_ref* edges CADKIT_HXI_IN_ARRAY(edge_count), uint32_t edge_count,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);
/* Closed coplanar boundaries; hole orientation is normalized automatically. */
CADKIT_API cad_result cad_planar_face(cad_shape outer,
    const cad_shape_ref* holes CADKIT_HXI_IN_ARRAY(hole_count), uint32_t hole_count,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);
CADKIT_API cad_result cad_compound(
    const cad_shape_ref* shapes CADKIT_HXI_IN_ARRAY(shape_count), uint32_t shape_count,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);
/* Rigid placement: x and z must be nonzero perpendicular directions. */
CADKIT_API cad_result cad_shape_place(cad_shape shape, cad_vec3 origin,
    cad_vec3 x_direction, cad_vec3 z_direction,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);
CADKIT_API cad_result cad_shape_place_operation(cad_shape shape, cad_vec3 origin,
    cad_vec3 x_direction, cad_vec3 z_direction,
    cad_operation* out_operation CADKIT_HXI_OUT CADKIT_HXI_OWNED);
CADKIT_API cad_result cad_shape_valid(cad_shape shape,
    uint8_t* out_valid CADKIT_HXI_OUT);
CADKIT_API cad_result cad_loft(
    const cad_shape_ref* wires CADKIT_HXI_IN_ARRAY(wire_count), uint32_t wire_count,
    uint8_t solid, uint8_t ruled,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);
CADKIT_API cad_result cad_loft_operation(
    const cad_shape_ref* wires CADKIT_HXI_IN_ARRAY(wire_count), uint32_t wire_count,
    uint8_t solid, uint8_t ruled,
    cad_operation* out_operation CADKIT_HXI_OUT CADKIT_HXI_OWNED);
/* A solid of two or more closed wires carried along the smooth curve through `spine`, which starts on the first wire's
 * plane and ends on the last one's. Wires in parallel planes stay parallel on the way; others turn with the curve. */
CADKIT_API cad_result cad_loft_along_operation(
    const cad_shape_ref* wires CADKIT_HXI_IN_ARRAY(wire_count), uint32_t wire_count,
    const cad_vec3* spine CADKIT_HXI_IN_ARRAY(spine_count), uint32_t spine_count,
    cad_operation* out_operation CADKIT_HXI_OUT CADKIT_HXI_OWNED);
/* Profile is a face or wire; spine is a connected wire. */
CADKIT_API cad_result cad_sweep(cad_shape profile, cad_shape spine,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);
CADKIT_API cad_result cad_sweep_operation(cad_shape profile, cad_shape spine,
    cad_operation* out_operation CADKIT_HXI_OUT CADKIT_HXI_OWNED);
/* Offset a planar wire with round joins. May return several wires. */
CADKIT_API cad_result cad_wire_offset(cad_shape profile, double distance,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);
CADKIT_API cad_result cad_wire_offset_operation(cad_shape profile, double distance,
    cad_operation* out_operation CADKIT_HXI_OUT CADKIT_HXI_OWNED);
/* Remove selected faces and offset remaining skin. Negative thickness goes inward. */
CADKIT_API cad_result cad_shell(cad_shape solid,
    const cad_shape_ref* faces CADKIT_HXI_IN_ARRAY(face_count), uint32_t face_count,
    double thickness, cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);
CADKIT_API cad_result cad_shell_operation(cad_shape solid,
    const cad_shape_ref* faces CADKIT_HXI_IN_ARRAY(face_count), uint32_t face_count,
    double thickness, cad_operation* out_operation CADKIT_HXI_OUT CADKIT_HXI_OWNED);
/* Taper a planar face about a neutral plane normal to pull, at a signed offset from the origin.
 * A positive angle (radians) removes material on the positive side of the plane. */
CADKIT_API cad_result cad_draft_operation(cad_shape solid, cad_shape face, cad_vec3 pull,
    double offset, double angle, cad_operation* out_operation CADKIT_HXI_OUT CADKIT_HXI_OWNED);
/* Directional projection of an edge/wire onto a target shape. */
CADKIT_API cad_result cad_project(cad_shape curve, cad_shape target, cad_vec3 direction,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* Planar regions, for slicing. A region is a planar face or a compound of them, with holes and islands.
 * An empty result is a valid compound without faces. */

/* The part of `solid` on the plane through `origin` with `normal`: the planar faces inside the solid, holes kept.
 * Choose a plane that does not coincide with one of the solid's faces. */
CADKIT_API cad_result cad_shape_section(cad_shape solid, cad_vec3 origin, cad_vec3 normal,
    cad_shape* out_faces CADKIT_HXI_OUT CADKIT_HXI_OWNED);
/* Every face of `faces` grown by `distance` in its plane (negative shrinks it, so holes grow). Rounded convex
 * corners when growing. A face that vanishes is dropped, a face that pinches off becomes several. */
CADKIT_API cad_result cad_planar_offset(cad_shape faces, double distance,
    cad_shape* out_faces CADKIT_HXI_OUT CADKIT_HXI_OWNED);
/* Booleans between coplanar regions; coplanar faces that meet are merged. */
CADKIT_API cad_result cad_planar_cut(cad_shape first, cad_shape second,
    cad_shape* out_faces CADKIT_HXI_OUT CADKIT_HXI_OWNED);
CADKIT_API cad_result cad_planar_common(cad_shape first, cad_shape second,
    cad_shape* out_faces CADKIT_HXI_OUT CADKIT_HXI_OWNED);
CADKIT_API cad_result cad_planar_fuse(cad_shape first, cad_shape second,
    cad_shape* out_faces CADKIT_HXI_OUT CADKIT_HXI_OWNED);
/* The boundaries of the faces of a region lying in a horizontal plane (normal along z), exact: lines and circular
 * arcs stay lines and arcs, other curves are cut into lines within `chord_tolerance`. 14 doubles per segment, in
 * the order of the wire:
 *   face index, wire index within the face, 1 for the outer wire else 0, 0 line or 1 arc,
 *   x0, y0, z, x1, y1, centre x, centre y, radius, start angle, sweep (signed, about +z; 0 for a line).
 * Wires run as the B-rep has them, not necessarily counter-clockwise: the reader orients them. */
CADKIT_API cad_result cad_planar_copy_boundary_bytes(cad_shape faces, double chord_tolerance,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

CADKIT_API cad_result cad_box(
    double width,
    double depth,
    double height,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_cylinder(
    double radius,
    double height,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_sphere(
    double radius,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* STEP import/export transfers geometry without application metadata or
 * assembly/document semantics. Text and paths are UTF-8 caller-owned strings. */
CADKIT_API cad_result cad_step_import(
    const char* path CADKIT_HXI_UTF8,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_step_import_text(
    const char* text CADKIT_HXI_UTF8,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_step_export(
    cad_shape shape,
    const char* path CADKIT_HXI_UTF8);

/* Native OCCT ASCII B-Rep (.brep) import/export and STL (.stl) mesh-to-solid import. */
CADKIT_API cad_result cad_brep_import(
    const char* path CADKIT_HXI_UTF8,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_brep_export(
    cad_shape shape,
    const char* path CADKIT_HXI_UTF8);

/* Imports a binary or ASCII STL file and sews closed watertight triangle shells into valid solids. */
CADKIT_API cad_result cad_stl_import(
    const char* path CADKIT_HXI_UTF8,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* A shape as bytes, for a cache on disk: the B-rep (OCCT binary, without triangulations, so a restored shape meshes
 * the way a fresh one does) together with the shape's element names and aliases, which CadKit keeps outside the B-rep.
 * The bytes carry a format version, the OCCT version and a checksum. The byte capacity is both the query result and
 * the input capacity in bytes. Writing the same shape twice gives the same bytes. The bytes are the shape's canonical
 * form: OCCT's reader rebuilds locations and surface placements (last bits, signed zeros), so the writer repeats
 * write-and-read until the B-rep bytes stop changing and hands out that fixed point. A shape read from these bytes writes
 * exactly them again, and meshes the same as any other read of them; it can differ from the shape that was written in the
 * last bits of rotated placements and in the sign of zeros. Take the bytes before meshing. */
CADKIT_API cad_result cad_shape_write_bytes(
    cad_shape shape,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

/* A shape from bytes written by cad_shape_write_bytes. Truncated, damaged, foreign or other-version bytes fail with
 * CAD_ERROR_INVALID_ARGUMENT and a message; nothing is read from them before the checksum has been verified. */
CADKIT_API cad_result cad_shape_read_bytes(
    const uint8_t* data CADKIT_HXI_IN_ARRAY(byte_count), uint32_t byte_count,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* Transform functions return a new shape and leave the input shape unchanged. */
CADKIT_API cad_result cad_shape_translate(
    cad_shape shape,
    cad_vec3 delta,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* Rotate around an axis through the origin. Angle is expressed in radians. */
CADKIT_API cad_result cad_shape_rotate(
    cad_shape shape,
    cad_vec3 axis,
    double angle,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_shape_mirror(
    cad_shape shape,
    cad_vec3 plane_origin,
    cad_vec3 plane_normal,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* Uniform isotropic scaling about the origin by positive finite factor. */
CADKIT_API cad_result cad_shape_scale(
    cad_shape shape,
    double factor,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* Creates an independent owning handle for the same OCCT topology. */
CADKIT_API cad_result cad_shape_clone(
    cad_shape shape,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* The same topology carrying no names: for a solid that only feeds a mesh, a measurement or further booleans. Booleans,
   cut_many and placements whose inputs are all unnamed skip OCCT history and naming and make unnamed results; clones and
   shape bytes keep the state. Asking an unnamed shape for its names gives weak index names. */
CADKIT_API cad_result cad_shape_without_names(
    cad_shape shape,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);
/* Whether `shape` carries no names (cad_shape_without_names, or an operation whose shape inputs carry none). */
CADKIT_API cad_result cad_shape_is_unnamed(cad_shape shape, uint8_t* out_unnamed CADKIT_HXI_OUT);

/* Explicit finalization: merge same-domain faces/edges, preserving naming aliases
 * through OCCT history. Does not heal invalid input or join separate solids.
 * Rejects changes to validity, solid count, bounds, area or volume. */
CADKIT_API cad_result cad_shape_refine_operation(
    cad_shape shape,
    cad_operation* out_operation CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* Sweep a profile by a finite translation vector. */
CADKIT_API cad_result cad_shape_extrude(
    cad_shape profile,
    cad_vec3 delta,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* Revolve a profile around an axis through axis_origin by angle radians. */
CADKIT_API cad_result cad_shape_revolve(
    cad_shape profile,
    cad_vec3 axis_origin,
    cad_vec3 axis_direction,
    double angle,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* Apply a constant fillet or chamfer to every edge of a solid. */
CADKIT_API cad_result cad_shape_fillet(
    cad_shape shape,
    double radius,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_shape_chamfer(
    cad_shape shape,
    double distance,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* Apply a constant fillet or chamfer only to the listed edges. Every edge
 * handle must be a distinct edge belonging to shape. */
CADKIT_API cad_result cad_shape_fillet_edges(
    cad_shape shape,
    const cad_shape_ref* edges CADKIT_HXI_IN_ARRAY(edge_count),
    uint32_t edge_count,
    double radius,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_shape_chamfer_edges(
    cad_shape shape,
    const cad_shape_ref* edges CADKIT_HXI_IN_ARRAY(edge_count),
    uint32_t edge_count,
    double distance,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* Operation variants retain OCCT's topology history alongside the result. */
CADKIT_API cad_result cad_shape_translate_operation(
    cad_shape shape,
    cad_vec3 delta,
    cad_operation* out_operation CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_shape_rotate_operation(
    cad_shape shape,
    cad_vec3 axis,
    double angle,
    cad_operation* out_operation CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_shape_mirror_operation(
    cad_shape shape,
    cad_vec3 plane_origin,
    cad_vec3 plane_normal,
    cad_operation* out_operation CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_shape_extrude_operation(
    cad_shape profile,
    cad_vec3 delta,
    cad_operation* out_operation CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* Map one exact planar XY developed bend region onto its radial thickness.
 * Cylinder pcurves remain analytic; 3D edge curves use OCCT's 1e-8 tolerance.
 * At zero inner radius, the input is a hole-free Y-monotone radial sector. */
CADKIT_API cad_result cad_sheet_bend_region_operation(
    cad_shape profile,
    double thickness,
    double angle,
    double allowance,
    double inner_radius,
    cad_operation* out_operation CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_shape_revolve_operation(
    cad_shape profile,
    cad_vec3 axis_origin,
    cad_vec3 axis_direction,
    double angle,
    cad_operation* out_operation CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_shape_fillet_operation(
    cad_shape shape,
    double radius,
    cad_operation* out_operation CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_shape_chamfer_operation(
    cad_shape shape,
    double distance,
    cad_operation* out_operation CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_shape_fillet_edges_operation(
    cad_shape shape,
    const cad_shape_ref* edges CADKIT_HXI_IN_ARRAY(edge_count),
    uint32_t edge_count,
    double radius,
    cad_operation* out_operation CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_shape_chamfer_edges_operation(
    cad_shape shape,
    const cad_shape_ref* edges CADKIT_HXI_IN_ARRAY(edge_count),
    uint32_t edge_count,
    double distance,
    cad_operation* out_operation CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_fuse(
    cad_shape first,
    cad_shape second,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_cut(
    cad_shape first,
    cad_shape second,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);
/* `first` minus every tool in one operation; the tools may overlap each other. */
CADKIT_API cad_result cad_cut_many(
    cad_shape first,
    const cad_shape_ref* tools CADKIT_HXI_IN_ARRAY(tool_count), uint32_t tool_count,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);
/* `first` fused with every other shape in one general-fuse operation: OCCT intersects all of them in one pass instead of
   fusing pairs into ever larger results. The shapes may overlap each other. */
CADKIT_API cad_result cad_fuse_many(
    cad_shape first,
    const cad_shape_ref* tools CADKIT_HXI_IN_ARRAY(tool_count), uint32_t tool_count,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_common(
    cad_shape first,
    cad_shape second,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_fuse_operation(
    cad_shape first,
    cad_shape second,
    cad_operation* out_operation CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_cut_operation(
    cad_shape first,
    cad_shape second,
    cad_operation* out_operation CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_common_operation(
    cad_shape first,
    cad_shape second,
    cad_operation* out_operation CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_shape_bounds(
    cad_shape shape,
    cad_bounds* out_bounds CADKIT_HXI_OUT);

CADKIT_API cad_result cad_shape_area(
    cad_shape shape,
    double* out_area CADKIT_HXI_OUT);

CADKIT_API cad_result cad_shape_volume(
    cad_shape shape,
    double* out_volume CADKIT_HXI_OUT);

/* Adaptive integration for curved trimmed faces; tolerance is relative, in [1e-12, 1e-3]. */
CADKIT_API cad_result cad_shape_volume_with_tolerance(
    cad_shape shape,
    double relative_tolerance,
    double* out_volume CADKIT_HXI_OUT);

/* Volumetric properties for solid shapes; coordinates and measures use kernel units. */
CADKIT_API cad_result cad_shape_mass_properties(
    cad_shape shape,
    cad_mass_properties* out_properties CADKIT_HXI_OUT);
CADKIT_API cad_result cad_shape_physical_properties(
    cad_shape shape,
    cad_physical_properties* out_properties CADKIT_HXI_OUT);

CADKIT_API cad_result cad_shape_kind_get(
    cad_shape shape,
    cad_shape_kind* out_kind CADKIT_HXI_OUT);

CADKIT_API cad_result cad_shape_subshape_count(
    cad_shape shape,
    cad_shape_kind kind,
    uint32_t* out_count CADKIT_HXI_OUT);

/* Haxeon-friendly indexed access; cad_shape_subshapes remains the bulk C API. */
CADKIT_API cad_result cad_shape_subshape_at(
    cad_shape shape,
    cad_shape_kind kind,
    uint32_t index,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_shape_subshapes(
    cad_shape shape,
    cad_shape_kind kind,
    cad_shape* output,
    uint32_t capacity);

/* Unique ancestors of a member subshape, ignoring its orientation. Ancestor kind
 * must strictly contain the subshape kind. Returned handles retain source names. */
CADKIT_API cad_result cad_shape_ancestor_count(
    cad_shape shape,
    cad_shape sub,
    cad_shape_kind kind,
    uint32_t* out_count CADKIT_HXI_OUT);
CADKIT_API cad_result cad_shape_ancestor_at(
    cad_shape shape,
    cad_shape sub,
    cad_shape_kind kind,
    uint32_t index,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);
CADKIT_API cad_result cad_shape_ancestors(
    cad_shape shape,
    cad_shape sub,
    cad_shape_kind kind,
    cad_shape* output,
    uint32_t capacity);

/* Topological identity ignores orientation, matching OCCT IsSame(). */
CADKIT_API cad_result cad_shape_is_same(
    cad_shape first,
    cad_shape second,
    uint8_t* out_same CADKIT_HXI_OUT);

/* The least distance between the two shapes (OCCT BRepExtrema_DistShapeShape). Solids count as volumes: zero where
   they touch, overlap or one holds the other. */
CADKIT_API cad_result cad_shape_distance(
    cad_shape first,
    cad_shape second,
    double* out_distance CADKIT_HXI_OUT);

CADKIT_API cad_result cad_shape_distance_witness(
    cad_shape first,
    cad_shape second,
    uint32_t solution_index,
    cad_distance_witness* out_witness CADKIT_HXI_OUT);

/* Exact volume of the solid intersection of `first` and `second`, without
   history or topological naming. Zero when the shapes share no solid volume. */
CADKIT_API cad_result cad_common_volume(
    cad_shape first,
    cad_shape second,
    double* out_volume CADKIT_HXI_OUT);

/* Batch closest-point witness segments between candidate face pairs
   (pair_indices[2*k], pair_indices[2*k+1]) that lie strictly inside `container`,
   outside every solid in `obstacles`, and have zero-length contact with every
   face in `faces`. Writes packed 64-byte little-endian records:
     uint32 left, uint32 right, double distance,
     double x1, double y1, double z1, double x2, double y2, double z2. */
CADKIT_API cad_result cad_wall_witness_pairs(
    const cad_shape_ref* faces CADKIT_HXI_IN_ARRAY(face_count), uint32_t face_count,
    const uint32_t* pair_indices CADKIT_HXI_IN_ARRAY(pair_index_count), uint32_t pair_index_count,
    cad_shape container,
    const cad_shape_ref* obstacles CADKIT_HXI_IN_ARRAY(obstacle_count), uint32_t obstacle_count,
    double max_distance, double eps,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

/* Exact BREP volumes of `shape` clipped below each ascending height in `heights`
   (z <= heights[i]), computed via exact binary-split slab integration.
   Writes height_count little-endian f64 values (8 * height_count bytes). */
CADKIT_API cad_result cad_z_slab_volumes(
    cad_shape shape,
    const double* heights CADKIT_HXI_IN_ARRAY(height_count), uint32_t height_count,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

/* Exact BREP air-escape screen above each ascending height in `heights`:
   writes height_count bytes: 1 when `shape ∩ [heights[i], ∞)` has either 0
   positive-volume solids or exactly 1 positive-volume solid whose intersection
   area with `open_shape` exceeds `eps` (provably vented, zero trapped pockets);
   0 otherwise (caller runs full component extraction and pocket attribution). */
CADKIT_API cad_result cad_z_vented_above(
    cad_shape shape,
    cad_shape open_shape,
    const double* heights CADKIT_HXI_IN_ARRAY(height_count), uint32_t height_count,
    double eps,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

/* Batch exact solid intersection volumes for pairs (pair_indices[2*k], pair_indices[2*k+1])
   into `shapes`. Writes pair_count little-endian f64 values (8 * pair_count bytes). */
CADKIT_API cad_result cad_common_volume_batch(
    const cad_shape_ref* shapes CADKIT_HXI_IN_ARRAY(shape_count), uint32_t shape_count,
    const uint32_t* pair_indices CADKIT_HXI_IN_ARRAY(pair_index_count), uint32_t pair_index_count,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

/* Batch exact minimum distances for pairs (pair_indices[2*k], pair_indices[2*k+1])
   into `shapes`. Writes pair_count little-endian f64 values (8 * pair_count bytes). */
CADKIT_API cad_result cad_shape_distance_batch(
    const cad_shape_ref* shapes CADKIT_HXI_IN_ARRAY(shape_count), uint32_t shape_count,
    const uint32_t* pair_indices CADKIT_HXI_IN_ARRAY(pair_index_count), uint32_t pair_index_count,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

CADKIT_API cad_result cad_face_surface_kind(
    cad_shape face,
    cad_surface_kind* out_kind CADKIT_HXI_OUT);

CADKIT_API cad_result cad_face_center(
    cad_shape face,
    cad_vec3* out_center CADKIT_HXI_OUT);

CADKIT_API cad_result cad_face_area(
    cad_shape face,
    double* out_area CADKIT_HXI_OUT);

/* Returns a representative unit normal evaluated at the midpoint of the
 * face's parametric bounds. */
CADKIT_API cad_result cad_face_normal(
    cad_shape face,
    cad_vec3* out_normal CADKIT_HXI_OUT);

/* The frame of a planar, cylindrical, conical, spherical or toroidal face,
 * or the axis of a revolved one (whose reference is then any direction
 * across it). A plane reports its location and normal; cylinders and tori
 * their radius, spheres theirs with the axis through the center, cones
 * their reference radius. Fails for other surfaces. Directions follow the
 * surface, not the face orientation. */
CADKIT_API cad_result cad_face_axis(
    cad_shape face,
    cad_axis* out_axis CADKIT_HXI_OUT);

CADKIT_API cad_result cad_edge_curve_kind(
    cad_shape edge,
    cad_curve_kind* out_kind CADKIT_HXI_OUT);

CADKIT_API cad_result cad_edge_length(
    cad_shape edge,
    double* out_length CADKIT_HXI_OUT);

/* Returns a unit tangent at normalized edge parameter t in [0, 1]. */
/* The center, normal and radius of a circular edge (an ellipse reports its
 * major radius). Fails for other curves. */
CADKIT_API cad_result cad_edge_axis(
    cad_shape edge,
    cad_axis* out_axis CADKIT_HXI_OUT);

CADKIT_API cad_result cad_edge_tangent_at(
    cad_shape edge,
    double parameter,
    cad_vec3* out_tangent CADKIT_HXI_OUT);

/* Returns the position at normalized edge parameter t in [0, 1]. */
CADKIT_API cad_result cad_edge_position_at(
    cad_shape edge,
    double parameter,
    cad_vec3* out_position CADKIT_HXI_OUT);

CADKIT_API cad_result cad_vertex_position(
    cad_shape vertex,
    cad_vec3* out_position CADKIT_HXI_OUT);

CADKIT_API cad_result cad_operation_result_shape(
    cad_operation operation,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_operation_history_count(
    cad_operation operation,
    cad_history_relation relation,
    uint32_t* out_count CADKIT_HXI_OUT);

CADKIT_API cad_result cad_operation_history_source_at(
    cad_operation operation,
    cad_history_relation relation,
    uint32_t index,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* Generated and modified relations have one target per entry. Deleted
 * relations intentionally have no target and must not be queried here. */
CADKIT_API cad_result cad_operation_history_target_at(
    cad_operation operation,
    cad_history_relation relation,
    uint32_t index,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_shape_tessellate(
    cad_shape shape,
    const cad_mesh_options* options,
    cad_mesh* out_mesh CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_mesh_vertex_count(
    cad_mesh mesh,
    uint32_t* out_count CADKIT_HXI_OUT);

CADKIT_API cad_result cad_mesh_index_count(
    cad_mesh mesh,
    uint32_t* out_count CADKIT_HXI_OUT);

CADKIT_API cad_result cad_mesh_face_range_count(
    cad_mesh mesh,
    uint32_t* out_count CADKIT_HXI_OUT);

CADKIT_API cad_result cad_resource_counts_get(
    cad_resource_counts* out_counts CADKIT_HXI_OUT);

CADKIT_API cad_result cad_mesh_face_range_at(
    cad_mesh mesh,
    uint32_t index,
    cad_mesh_face_range* out_range CADKIT_HXI_OUT);

CADKIT_API cad_result cad_mesh_copy_face_ranges(
    cad_mesh mesh,
    cad_mesh_face_range* output,
    uint32_t capacity);

/* Copy arrays require capacity in elements, not bytes. */
CADKIT_API cad_result cad_mesh_copy_vertices(
    cad_mesh mesh,
    cad_vec3* output,
    uint32_t capacity);

CADKIT_API cad_result cad_mesh_copy_normals(
    cad_mesh mesh,
    cad_vec3* output,
    uint32_t capacity);

CADKIT_API cad_result cad_mesh_copy_indices(
    cad_mesh mesh,
    uint32_t* output,
    uint32_t capacity);

/* Topological names (plans/TOPOLOGICAL_NAMING.md). Every face, edge and
 * vertex of a shape has a name that survives parametric edits. Lists of names
 * are newline-separated UTF-8, one per subshape in cad_shape_subshape_at
 * order; faces, edges, vertices and solids have names. Names are opaque text; the scheme version changes whenever a rule
 * change would rename an element. */
CADKIT_API cad_result cad_naming_scheme_version(uint32_t* out_version CADKIT_HXI_OUT);

/* The names of the shape's faces, edges or vertices. The byte capacity is
 * both the query result and the input capacity in bytes. */
CADKIT_API cad_result cad_shape_copy_element_names_bytes(
    cad_shape shape,
    cad_shape_kind kind,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

/* A copy of the shape whose faces, edges or vertices are named by `names`,
 * one line per subshape (an empty line keeps the current name). Each line is
 * an identifier, escaped into a name. An edge or vertex name holds where the
 * faces cannot name it: boundary and wire edges, and their vertices. */
CADKIT_API cad_result cad_shape_seed_names(
    cad_shape shape,
    cad_shape_kind kind,
    const char* names CADKIT_HXI_UTF8,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* A copy of the shape whose names that no input has are prefixed by `tag:`:
 * the elements created from the inputs, as opposed to carried through. */
CADKIT_API cad_result cad_shape_stamp_names(
    cad_shape shape,
    const char* tag CADKIT_HXI_UTF8,
    const cad_shape_ref* inputs CADKIT_HXI_IN_ARRAY(input_count), uint32_t input_count,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* How well a stored name matches a candidate name. A relative is the same
 * name once split pieces, ordinals and input slots are set aside. */
typedef enum cad_name_match_grade {
    CAD_NAME_MATCH_NONE = 0,
    CAD_NAME_MATCH_RELATIVE = 1,
    CAD_NAME_MATCH_WEAK = 2,     /* equal, but the name is weak: only geometry can confirm it */
    CAD_NAME_MATCH_EXACT = 3
} cad_name_match_grade;

/* How the stored name `reference` matches each of `candidates`
 * (newline-separated), as one 16-byte little-endian record per candidate:
 * uint32 grade (cad_name_match_grade), uint32 reserved (0), double overlap
 * (for relatives: the Jaccard index of their split pieces, 1 when neither is
 * split). Text only, so it works on names without their shape. */
CADKIT_API cad_result cad_element_name_match_bytes(
    const char* reference CADKIT_HXI_UTF8,
    const char* candidates CADKIT_HXI_UTF8,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

/* The tag that created the named element (the feature `f7` in
 * `f7:fillet(...)`), or empty when the name has none. */
CADKIT_API cad_result cad_element_name_tag_bytes(
    const char* name CADKIT_HXI_UTF8,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

/* Other names of merged faces or solids, as lines "index<TAB>alias": a
 * reference to any of them finds the merged element. */
CADKIT_API cad_result cad_shape_copy_element_aliases_bytes(
    cad_shape shape,
    cad_shape_kind kind,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

/* A name in words for people ("f3 › edge between top and right"), with
 * tags kept before a "›". For display only: never store or parse it. */
CADKIT_API cad_result cad_element_name_label_bytes(
    const char* name CADKIT_HXI_UTF8,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

/* Haxeon-facing byte copies keep each mesh stream bulk-oriented. The byte
 * capacity is both the query result and the input capacity in bytes. */
CADKIT_API cad_result cad_mesh_copy_vertices_bytes(
    cad_mesh mesh,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

CADKIT_API cad_result cad_mesh_copy_normals_bytes(
    cad_mesh mesh,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

CADKIT_API cad_result cad_mesh_copy_indices_bytes(
    cad_mesh mesh,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

/* Pairs of cad_vec3 endpoints in mesh coordinates, from OCCT edge polygons
 * on the same triangulation used for the face stream. */
CADKIT_API cad_result cad_mesh_copy_edge_segments_bytes(
    cad_mesh mesh,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

/* One zero-based BRep edge index per edge segment. */
CADKIT_API cad_result cad_mesh_copy_edge_ids_bytes(
    cad_mesh mesh,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

/* Sketch geometry: the solved two-dimensional curves of one sketch, in sketch
 * units, uploaded once and queried in bulk. Curves are numbered in upload order
 * and every answer names curves by that index. The handle is immutable: a
 * changed sketch is uploaded again. Parameters t run from 0 at a curve's start
 * to 1 at its end (a circle starts at angle 0 and runs counterclockwise). */
typedef enum cad_sketch_curve_kind {
    CAD_SKETCH_LINE = 1,
    CAD_SKETCH_CIRCLE,
    CAD_SKETCH_ARC,
    CAD_SKETCH_ELLIPSE,
    CAD_SKETCH_ELLIPSE_ARC,
    CAD_SKETCH_SPLINE,
    CAD_SKETCH_CONIC
} cad_sketch_curve_kind;

/* Flag bits of cad_sketch_curve.flags. */
#define CAD_SKETCH_CONSTRUCTION 1u /* construction geometry: queried like any other, marked for the caller */
#define CAD_SKETCH_CLOCKWISE 2u    /* arcs: runs from start to end clockwise instead of counterclockwise */

/* line:   a,b = start x,y; c,d = end x,y.
 * circle: a,b = center x,y; c = radius.
 * arc:    a,b = center x,y; c = radius; d = start angle; e = end angle (radians).
 * ellipse: a,b = center x,y; c = semi-axis along the direction e (radians from +x), d = the semi-axis across it. Either may be the longer.
 * ellipse arc: as an ellipse, and f = start, g = end, as eccentric angles t of the point (c cos t, d sin t) in that frame (radians).
 * spline: a clamped uniform B-spline with unit weights (parameter 0..1, as in the sketch's own evaluation): a = index of its first control
 * point in the `poles` of cad_sketch_create_with_splines, b = how many control points, c = degree (at least 1, and fewer than b). */
typedef struct cad_sketch_curve {
    uint32_t kind;
    uint32_t flags;
    double a;
    double b;
    double c;
    double d;
    double e;
    double f;
    double g;
} cad_sketch_curve;

typedef struct cad_vec2 {
    double x;
    double y;
} cad_vec2;

/* Where curve `first` meets curve `second` (first < second). Curves that
 * overlap along a stretch give the stretch's two ends with overlap set; two
 * identical circles give one hit with overlap set. */
typedef struct cad_sketch_hit {
    uint32_t first;
    uint32_t second;
    double x;
    double y;
    double first_t;
    double second_t;
    uint32_t overlap;
    uint32_t reserved;
} cad_sketch_hit;

/* The point of a curve nearest a query point. found is 0 when no curve is within max_distance. */
typedef struct cad_sketch_nearest {
    uint32_t found;
    uint32_t curve;
    double x;
    double y;
    double t;
    double distance;
} cad_sketch_nearest;

/* Points first_point .. first_point + point_count of a polyline buffer. */
typedef struct cad_sketch_polyline_range {
    uint32_t first_point;
    uint32_t point_count;
} cad_sketch_polyline_range;

/* One piece of a region's boundary: part of a sketch curve between two meeting points (or a whole circle).
 * Pieces of a loop are in walking order, and the walk keeps the region on its left for the outer boundary (counterclockwise)
 * and on its right for a hole (clockwise). */
typedef struct cad_sketch_region_piece {
    uint32_t curve;    /* upload index of the curve the piece lies on */
    uint32_t kind;     /* cad_sketch_curve_kind: a line, an arc, or a whole circle; likewise for an ellipse; a spline */
    uint32_t loop;     /* 0 for the outer boundary, 1 and up for holes */
    uint32_t reserved;
    double start_x;
    double start_y;
    double mid_x;      /* a point halfway along the piece */
    double mid_y;
    double end_x;
    double end_y;
    double t;          /* where the piece's middle lies along its curve, 0..1 */
    double t_start;    /* where the piece starts and ends along its curve (the curve's parameter; start > end when the walk runs against the curve) */
    double t_end;
} cad_sketch_region_piece;

/* A bounded region of the plane enclosed by the sketch's curves (construction curves are left out), with its
 * boundary in `piece_count` pieces from `first_piece`. `crossings` is how many curves a ray from `inside` to
 * infinity crosses: odd for the regions an even-odd fill would fill. */
typedef struct cad_sketch_region {
    uint32_t first_piece;
    uint32_t piece_count;
    uint32_t crossings;
    uint32_t reserved;
    double area;
    double inside_x; /* a point strictly inside the region */
    double inside_y;
} cad_sketch_region;

/* tolerance is the length below which points count as coincident; zero or
 * less picks 1e-9 times the sketch's extent. Lines must have length, circles
 * and arcs a positive radius and arcs a sweep. */
CADKIT_API cad_result cad_sketch_create(
    const cad_sketch_curve* curves CADKIT_HXI_IN_ARRAY(curve_count), uint32_t curve_count,
    double tolerance, cad_sketch* out_sketch CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* As cad_sketch_create, with the control points of the spline curves (see cad_sketch_curve). */
CADKIT_API cad_result cad_sketch_create_with_splines(
    const cad_sketch_curve* curves CADKIT_HXI_IN_ARRAY(curve_count), uint32_t curve_count,
    const cad_vec2* poles CADKIT_HXI_IN_ARRAY(pole_count), uint32_t pole_count,
    double tolerance, cad_sketch* out_sketch CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_sketch_intersection_count(cad_sketch sketch,
    uint32_t* out_count CADKIT_HXI_OUT);

/* Hits ordered by (first, second). Capacity is in elements. */
CADKIT_API cad_result cad_sketch_copy_intersections(cad_sketch sketch,
    cad_sketch_hit* output, uint32_t capacity);

CADKIT_API cad_result cad_sketch_nearest_curve(cad_sketch sketch, double x, double y,
    double max_distance, cad_sketch_nearest* out_nearest CADKIT_HXI_OUT);

/* Polylines that keep within deflection of every curve. A circle's polyline
 * is closed (its last point repeats its first). */
CADKIT_API cad_result cad_sketch_polyline_point_count(cad_sketch sketch, double deflection,
    uint32_t* out_count CADKIT_HXI_OUT);

CADKIT_API cad_result cad_sketch_copy_polylines(cad_sketch sketch, double deflection,
    cad_sketch_polyline_range* ranges, uint32_t range_capacity,
    cad_vec2* points, uint32_t point_capacity);

/* The regions the curves enclose, found once and kept with the handle. Curves that overlap or cross split
 * each other; curves that enclose nothing are ignored. */
CADKIT_API cad_result cad_sketch_region_count(cad_sketch sketch,
    uint32_t* out_regions CADKIT_HXI_OUT, uint32_t* out_pieces CADKIT_HXI_OUT);

CADKIT_API cad_result cad_sketch_copy_regions_bytes(cad_sketch sketch,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

CADKIT_API cad_result cad_sketch_copy_region_pieces_bytes(cad_sketch sketch,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

/* Offsets the chain of curves `curves` (upload indices) by |distance| on the side of the point (side_x, side_y), as OCCT's
 * wire offset does: the offset curves are joined with arcs and trimmed where they cross. The result, lines, circles and arcs
 * in cad_sketch_curve form, is kept with the handle (until the next offset) and copied out with cad_sketch_copy_offset_bytes. */
CADKIT_API cad_result cad_sketch_offset(cad_sketch sketch,
    const uint32_t* curves CADKIT_HXI_IN_ARRAY(curve_count), uint32_t curve_count,
    double distance, double side_x, double side_y, uint32_t* out_count CADKIT_HXI_OUT);

CADKIT_API cad_result cad_sketch_copy_offset_bytes(cad_sketch sketch,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

/* Byte-buffer forms of the copies above, for bindings (as cad_mesh_copy_*_bytes):
 * byte_capacity is the buffer's size on input and the size needed on output. */
CADKIT_API cad_result cad_sketch_copy_intersections_bytes(cad_sketch sketch,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

CADKIT_API cad_result cad_sketch_copy_polyline_ranges_bytes(cad_sketch sketch, double deflection,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

CADKIT_API cad_result cad_sketch_copy_polyline_points_bytes(cad_sketch sketch, double deflection,
    uint8_t* output CADKIT_HXI_OUT_BUFFER(byte_capacity),
    uint32_t* byte_capacity CADKIT_HXI_INOUT);

/* Unified FeatureGraph batch executor (flat POD command buffer).
 * Evaluates an entire FeatureGraph in one native call while keeping every
 * intermediate B-Rep shape RAII-owned inside C++ (zero intermediate handles). */
typedef enum cad_feature_opcode {
    CAD_FEATURE_OP_NONE = 0,
    /* Axis-aligned box [a.x, a.x + b.x] x [a.y, a.y + b.y] x [a.z, a.z + b.z]. */
    CAD_FEATURE_OP_BOX = 1,
    /* Cylinder along nonzero axis b passing through origin a, station p0..p1 (p1 > p0), radius p2 > 0. */
    CAD_FEATURE_OP_CYLINDER = 2,
    /* Cylindrical, counterbored, or countersunk hole cut from target along nonzero axis b
     * passing through origin a, station p0..p1 (p1 > p0), bore radius p2 > 0.
     * - Plain (flags == CAD_FEATURE_HOLE_FLAG_NONE): cylinder of radius p2 from p0 to p1.
     * - Counterbore (flags == CAD_FEATURE_HOLE_FLAG_COUNTERBORE): stepped recess of radius
     *   p3 > p2 and depth c.x > 0 (plus optional entry clearance margin c.y >= 0, with
     *   c.y + c.x < p1 - p0) from p0 to p0 + c.y + c.x, transitioning to bore radius p2.
     * - Countersink (flags == CAD_FEATURE_HOLE_FLAG_COUNTERSINK): conical mouth of radius
     *   p3 > p2 and included angle c.x in (0, 180) degrees (plus optional entry margin c.y >= 0,
     *   with c.y + (p3 - p2) / tan(c.x / 2) < p1 - p0) tapering to bore radius p2. */
    CAD_FEATURE_OP_HOLE = 3,
    /* Boolean union of target and tool (consumes both). */
    CAD_FEATURE_OP_FUSE = 4,
    /* Boolean subtraction target \ tool (consumes both). */
    CAD_FEATURE_OP_CUT = 5,
    /* Boolean intersection target ∩ tool (consumes both). */
    CAD_FEATURE_OP_COMMON = 6,
    /* Rigid translation of target by delta a (consumes target). */
    CAD_FEATURE_OP_TRANSLATE = 7,
    /* Rigid placement of target into frame (origin a, x_dir b, z_dir c; consumes target). */
    CAD_FEATURE_OP_TRANSFORM = 8,
    /* Sphere centered at a with radius p0 > 0. */
    CAD_FEATURE_OP_SPHERE = 9,
    /* Fillet of edges of target with radius p0 > 0 (consumes target).
     * When flags == CAD_FEATURE_EDGE_SELECT_ALL (0), fillets every edge.
     * Otherwise flags is a bitmask of CAD_FEATURE_EDGE_SELECT_TOP/BOTTOM/VERTICAL/FEATURE_TAG:
     *   - TOP/BOTTOM/VERTICAL filter geometrically relative to up-axis `a` (default (0,0,1) when zero).
     *   - FEATURE_TAG intersects with edges/adjacent faces whose ElementMap lineage matches the
     *     feature tag of non-consuming op index `tool` in [0, i).
     * With CAD_FEATURE_FILLET_FLAG_VARIABLE, p0 = 0 and the one profile loop holds the radius law: (u, radius) points
     * with u rising from 0 to 1 by length along each tangent chain of selected edges, from the end with the smaller x
     * (then y, then z). The radius changes linearly between points.
     * With CAD_FEATURE_FILLET_FLAG_FULL_ROUND and no other flag, p0 = 0 and the target's planar face named by the op's
     * first tag field is replaced by the cylinder tangent to it and to a planar face on either side: the ones named by
     * two more fields, or else the closest parallel-running pair next to it. */
    CAD_FEATURE_OP_FILLET = 10,
    /* Constant-distance chamfer of edges of target with distance p0 > 0 (consumes target).
     * Supports the exact same selective edge flags, up-axis `a`, and tag-lookup `tool` as FILLET. */
    CAD_FEATURE_OP_CHAMFER = 11,
    /* Extrude a 2D polygon profile (outer CCW loop + optional CW inner hole loops)
     * placed in local right-handed frame (origin a, x_dir b, z_dir c) along +z_dir
     * by nonzero height p0. Optional draft taper angle p1 in (-85, 85) degrees
     * (default 0): positive p1 tapers walls inward toward the extruded end face
     * (signed offset = -|p0| * tan(p1) along each loop's right-hand material-outward
     * normal, shrinking the outer loop and expanding inner hole loops cleanly).
     * Profile loops live at [profile_loop_offset,
     * profile_loop_offset + profile_loop_count) in the side-table. */
    CAD_FEATURE_OP_EXTRUDE = 12,
    /* Revolve a 2D (r >= 0, z) polygon profile (outer CCW loop + optional CW hole loops)
     * around axis (origin a, direction b), with optional meridian radial direction c
     * (zero vector selects canonical frame), by angle p0 degrees in (0, 360] and optional
     * per-op circular segments p1 (0 uses batch default). */
    CAD_FEATURE_OP_REVOLVE = 13,
    /* Linear 1D/2D pattern of `target` (consumes target).
     * Repeats `target` count1 = p0 times (exact integer in [1, 256]) along step1 = a,
     * and count2 = (p1 == 0 ? 1 : p1) times (exact integer in [1, 256], count1*count2 <= 256)
     * along step2 = b, shifted by optional base offset c:
     * instance (i, j) is translated by c + a * i + b * j. */
    CAD_FEATURE_OP_LINEAR_PATTERN = 14,
    /* Circular pattern of `target` (consumes target) around axis (origin a, nonzero direction b).
     * Repeats `target` count = p0 times (exact integer in [1, 256]) across total sweep
     * angle_deg = p1 in (0, 360] starting at start_angle_deg = p2 (full 360 deg uses
     * step = 360 / count; partial < 360 uses step = angle_deg / (count - 1) when count > 1).
     * Optional orbital radius p3 >= 0 offsets each instance along the rotated radial axis c
     * (zero c selects canonical perpendicular). By default each instance rotates around the
     * axis; set CAD_FEATURE_OP_FLAG_CIRCULAR_NO_ORIENT in op.flags to translate without rotating. */
    CAD_FEATURE_OP_CIRCULAR_PATTERN = 15,
    /* Injects a pre-tessellated watertight triangle mesh (supplied via `input_mesh_xyz` and
     * `input_mesh_indices` side-tables) as a Manifold solid for O(1) prefix-cached live-drag
     * evaluation downstream of arbitrary B-Rep operations (fillets, chamfers, shells, lofts). */
    CAD_FEATURE_OP_MESH_INPUT = 16,
    /* Multi-section solid loft through `profile_loop_count` (>= 2, <= 64) closed 2D polygon
     * sections stored at [profile_loop_offset, profile_loop_offset + profile_loop_count) in the
     * `profile_xy`/`profile_loops` side-table, placed in local right-handed frame
     * (origin `a`, x_dir `b`, z_dir `c`).
     * Station heights along +z_dir are supplied per section in `profile_loops[k].station_z`
     * (strictly monotonic, arbitrary uniform or non-uniform spacing for any 2..64 sections).
     * Set CAD_FEATURE_OP_FLAG_LOFT_RULED for ruled linear loft between consecutive sections.
     * Set CAD_FEATURE_OP_FLAG_LOFT_SPINE (not with RULED) to carry the sections along a smooth curve through the
     * `path_xyz` points [p0, p0 + p1), p1 in [2, 1024]. The curve crosses the plane of every section, and the solid's
     * cross-sections stay parallel to them. */
    CAD_FEATURE_OP_LOFT = 17,
    /* Sweep a 2D closed profile (outer CCW loop + optional CW inner hole loops at
     * [profile_loop_offset, profile_loop_offset + profile_loop_count)) along a 3D polyline spine
     * path stored in `path_xyz` at 3D point range [p0, p0 + p1) (`p0` = integer start point index,
     * `p1` = integer point count in [2, 1024], or [3, 1024] when CAD_FEATURE_OP_FLAG_SWEEP_CLOSED
     * is set). Optional initial profile X-axis hint in `a` (zero vector selects canonical
     * perpendicular to initial spine tangent). When CAD_FEATURE_OP_FLAG_SWEEP_LOCK_AXIS is set,
     * cross-sections lock to the axial meridian frame around axis line (origin `c`, nonzero
     * direction `b`) so helical/thread profiles stay strictly radial/axial with zero torsion twist. */
    CAD_FEATURE_OP_SWEEP = 18,
    /* Hollow `target` solid with wall thickness `p0 > 0` (inward by default; set
     * CAD_FEATURE_OP_FLAG_SHELL_OUTWARD in `flags` for outward shell).
     * `flags` low bits select faces to open via CAD_FEATURE_FACE_SELECT_* relative to
     * reference frame built from z_ref = nonzero `a` (default (0,0,1)) and optional x_ref = nonzero `b`.
     * When CAD_FEATURE_FACE_SELECT_FEATURE_TAG is set, `tool` is a non-consuming metadata reference
     * to op index in [0, i) whose ElementMap feature tag filters candidate open faces. */
    CAD_FEATURE_OP_SHELL = 19,
    /* Mirror `target` solid across plane passing through origin `a` with nonzero normal `b`
     * (consumes `target`). Set CAD_FEATURE_OP_FLAG_MIRROR_KEEP_ORIGINAL in `flags` to retain
     * and fuse/combine the original solid with the mirrored copy in one operation. */
    CAD_FEATURE_OP_MIRROR = 20,
    /* Apply exact B-Rep mold/cast draft angle `p0` degrees (`-85 < p0 < 85`, `p0 != 0`) to side
     * faces of `target` solid (consumes `target`) relative to neutral plane `(origin = a,
     * pull_direction = nonzero b)`. Positive `p0` removes material on the `+pull` side of the
     * neutral plane. By default (`flags == 0`), selects all faces perpendicular to `pull`
     * (`|dot(n, unit_pull)| <= 0.05`); set CAD_FEATURE_FACE_SELECT_FEATURE_TAG with non-consuming
     * `tool` op index in `[0, i)` to draft only side faces tagged by that feature. */
    CAD_FEATURE_OP_DRAFT = 21,
    /* Structural rib / gusset in local right-handed frame (origin `a`, nonzero perpendicular
     * x_dir `b`, z_dir `c`). Supports two modes via `flags`:
     *   - Closed planar gusset (`(flags & CAD_FEATURE_RIB_FLAG_OPEN_WEB) == 0`):
     *     closed 2D profile (outer CCW loop + optional CW holes at
     *     [profile_loop_offset, profile_loop_offset + profile_loop_count)) extruded along `z_dir`
     *     by thickness `p0 > 0` (midplane symmetric by default, `+z_dir` with SIDE_POSITIVE,
     *     `-z_dir` with SIDE_NEGATIVE; `p1 == 0`; optional draft `p2` in (-85, 85) deg).
     *   - Open 2D stiffening web (`(flags & CAD_FEATURE_RIB_FLAG_OPEN_WEB) != 0`):
     *     open 2D polyline (`profile_loop_count == 1`, vertex_count >= 2) in `(x_dir, y_dir)`
     *     thickened in-plane by `thickness = p0 > 0` (midplane symmetric by default, left `+normal`
     *     with SIDE_POSITIVE, right `-normal` with SIDE_NEGATIVE) into a mitered square-capped
     *     closed strip, then extruded along `z_dir` by nonzero `depth = p1` with optional draft
     *     taper `p2` in (-85, 85) degrees.
     * When `target >= 0`, consumes `target` and fuses the rib solid into `target`; when
     * `target == CAD_FEATURE_OP_NO_INPUT`, produces a standalone rib solid. */
    CAD_FEATURE_OP_RIB = 22,
    /* Split/trim `target` solid by a datum plane passing through origin `a` with nonzero unit
     * normal `b` (consumes `target`). By default (`flags == CAD_FEATURE_SPLIT_FLAG_KEEP_POSITIVE`),
     * keeps the half-space `(P - a) · b >= 0`; set `CAD_FEATURE_SPLIT_FLAG_KEEP_NEGATIVE` to keep
     * `(P - a) · b <= 0`. Fails cleanly with CAD_ERROR_OPERATION_FAILED if the plane removes the
     * entire solid. */
    CAD_FEATURE_OP_SPLIT = 23,
    /* Injects an imported solid into the FeatureGraph, scales uniformly by `p1 > 0` (default 1.0),
     * and places it in the rigid frame `(origin = a, optional x_axis = b, optional z_axis = c)`:
     *   - On OCCT executors (`cad_feature_graph_execute*_with_inputs`), `p0` is a 0-based index
     *     into `import_shapes` (borrowed `cad_shape_ref` handles; `p2 = p3 = 0`,
     *     `profile_loop_offset = profile_loop_count = 0`).
     *   - On Manifold mesh executors (`cad_feature_graph_execute_manifold_mesh_with_inputs`),
     *     `p0` = xyz_offset (integer, divisible by 3), `profile_loop_offset` = vertex_count (>= 4),
     *     `p2` = index_offset (integer), `profile_loop_count` = index_count (>= 12, divisible by 3)
     *     referencing `input_mesh_xyz` / `input_mesh_indices`. */
    CAD_FEATURE_OP_IMPORT_MESH = 24,
    /* Remove faces of `target` (consumed) and extend the faces around them to close the solid. The faces are those the
     * op's tag fields pick, or else those of the one CAD_FEATURE_FACE_SELECT_* flag, except FEATURE_TAG:
     *   - TOP..RIGHT: the planar faces furthest along +z, -z, -y, +y, -x or +x that face that way.
     *   - HOLE: full concave cylinders and cones, with the steps and bottoms between them.
     *   - BOSS: full convex cylinders and cones, with the ends between them.
     *   - FILLET: curved faces that run tangent into a neighbour on two or more edges.
     * Nonzero p0 limits HOLE and BOSS to cylinders, and FILLET to blends, of that radius. Fails when the solid cannot be
     * closed. */
    CAD_FEATURE_OP_DELETE_FACE = 25,
    /* Move faces of `target` (consumed) by nonzero distance p0 along their outward normals (negative cuts into the
     * solid); the faces around them are extended or trimmed to follow. Faces are chosen as for DELETE_FACE, with p1 as
     * the radius; HOLE and BOSS take the round walls only. Fails when a face would vanish or the solid turn inside out. */
    CAD_FEATURE_OP_OFFSET_FACE = 26
} cad_feature_opcode;

#define CAD_FEATURE_GRAPH_FLAG_NONE 0u
#define CAD_FEATURE_GRAPH_FLAG_UNNAMED 1u
/* Strict mode for mesh/fast-preview backends: fail with CAD_ERROR_UNSUPPORTED when a Fillet,
 * Chamfer, Shell, Draft, DeleteFace, OffsetFace or spine Loft op needs geometry the mesh backend cannot do, instead of
 * leaving it out. */
#define CAD_FEATURE_GRAPH_FLAG_STRICT_BREP_OPS 2u
/* Mesh backends, when circular_segments is 0: 20 segments per circle while dragging, or 48 for a
 * finer preview, instead of the default 64. Mutually exclusive; an explicit count wins. */
#define CAD_FEATURE_GRAPH_FLAG_LOD_PREVIEW 4u
#define CAD_FEATURE_GRAPH_FLAG_LOD_QUALITY 8u
/* Mesh backends: cad_mesh_face_range.face_index is the index of the op that made the face, instead
 * of the face's own number. Ranges keep their order, so range i is still face i. */
#define CAD_FEATURE_GRAPH_FLAG_FACE_OP_IDS 16u
/* Per-op flags for CAD_FEATURE_OP_HOLE. */
#define CAD_FEATURE_HOLE_FLAG_NONE 0u
#define CAD_FEATURE_HOLE_FLAG_COUNTERBORE 1u
#define CAD_FEATURE_HOLE_FLAG_COUNTERSINK 2u
/* Per-op flag for CAD_FEATURE_OP_CIRCULAR_PATTERN: translate instances around the
 * orbital circle without rotating each instance's orientation. */
#define CAD_FEATURE_OP_FLAG_CIRCULAR_NO_ORIENT 1u
/* Per-op flag for CAD_FEATURE_OP_LOFT: ruled linear loft between consecutive sections. */
#define CAD_FEATURE_OP_FLAG_LOFT_RULED 1u
/* Per-op flag for CAD_FEATURE_OP_LOFT: carry the sections along a spine curve. */
#define CAD_FEATURE_OP_FLAG_LOFT_SPINE 2u
/* Per-op flag for CAD_FEATURE_OP_SWEEP: close the 3D spine path into a seamless loop. */
#define CAD_FEATURE_OP_FLAG_SWEEP_CLOSED 1u
/* Per-op flag for CAD_FEATURE_OP_SWEEP: lock cross-section frame to radial/axial meridian plane
 * around axis line (origin `c`, nonzero direction `b`) with zero Bishop torsion twist. */
#define CAD_FEATURE_OP_FLAG_SWEEP_LOCK_AXIS 2u
/* Per-op flag for CAD_FEATURE_OP_MIRROR: retain and fuse/combine original solid with mirrored copy. */
#define CAD_FEATURE_OP_FLAG_MIRROR_KEEP_ORIGINAL 1u
/* The imported shape keeps the names it has, as when a run continues from an earlier checkpoint. */
#define CAD_FEATURE_OP_FLAG_IMPORT_KEEP_NAMES 1u
/* Per-op flags for CAD_FEATURE_OP_RIB. */
#define CAD_FEATURE_RIB_FLAG_NONE 0u
#define CAD_FEATURE_RIB_FLAG_OPEN_WEB 1u
#define CAD_FEATURE_RIB_FLAG_SIDE_POSITIVE 2u
#define CAD_FEATURE_RIB_FLAG_SIDE_NEGATIVE 4u
/* Per-op flags for CAD_FEATURE_OP_SPLIT. */
#define CAD_FEATURE_SPLIT_FLAG_KEEP_POSITIVE 0u
#define CAD_FEATURE_SPLIT_FLAG_KEEP_NEGATIVE 1u
/* Per-op edge selector bitflags for CAD_FEATURE_OP_FILLET / CAD_FEATURE_OP_CHAMFER. */
#define CAD_FEATURE_EDGE_SELECT_ALL 0u
#define CAD_FEATURE_EDGE_SELECT_TOP 1u
#define CAD_FEATURE_EDGE_SELECT_BOTTOM 2u
#define CAD_FEATURE_EDGE_SELECT_VERTICAL 4u
#define CAD_FEATURE_EDGE_SELECT_FEATURE_TAG 8u
/* Per-op flags for CAD_FEATURE_OP_FILLET, beside the edge selector. */
#define CAD_FEATURE_FILLET_FLAG_VARIABLE 16u
#define CAD_FEATURE_FILLET_FLAG_FULL_ROUND 32u
/* Per-op face selector and direction bitflags for CAD_FEATURE_OP_SHELL, _DELETE_FACE and _OFFSET_FACE. */
#define CAD_FEATURE_FACE_SELECT_NONE 0u
#define CAD_FEATURE_FACE_SELECT_TOP 1u
#define CAD_FEATURE_FACE_SELECT_BOTTOM 2u
#define CAD_FEATURE_FACE_SELECT_FRONT 4u
#define CAD_FEATURE_FACE_SELECT_BACK 8u
#define CAD_FEATURE_FACE_SELECT_LEFT 16u
#define CAD_FEATURE_FACE_SELECT_RIGHT 32u
#define CAD_FEATURE_FACE_SELECT_FEATURE_TAG 64u
#define CAD_FEATURE_OP_FLAG_SHELL_OUTWARD 128u
/* Face selectors for CAD_FEATURE_OP_DELETE_FACE and _OFFSET_FACE only. */
#define CAD_FEATURE_FACE_SELECT_HOLE 256u
#define CAD_FEATURE_FACE_SELECT_BOSS 512u
#define CAD_FEATURE_FACE_SELECT_FILLET 1024u
#define CAD_FEATURE_OP_NO_INPUT (-1)

/* One 2D profile loop or open polyline descriptor (fixed 16-byte zero-padding POD).
 * `vertex_count` (>= 3 for closed loops, >= 2 for open CAD_FEATURE_OP_RIB polylines) is the
 * number of 2D (x, y) pairs consumed from `profile_xy`;
 * `station_z` is the per-section height along +z_dir (used by CAD_FEATURE_OP_LOFT; 0 otherwise). */
typedef struct cad_feature_profile_loop {
    uint32_t vertex_count;
    uint32_t reserved;
    double station_z;
} cad_feature_profile_loop;

typedef struct cad_feature_op {
    uint32_t opcode;
    uint32_t flags;
    int32_t target;
    int32_t tool;
    cad_vec3 a;
    cad_vec3 b;
    cad_vec3 c;
    double p0;
    double p1;
    double p2;
    double p3;
    uint32_t profile_loop_offset;
    uint32_t profile_loop_count;
} cad_feature_op;

/* Evaluates a flat FeatureGraph op array in one native call and returns the final
 * owned shape handle (with its bounding box pre-populated in the shape cache).
 * All intermediate solids remain RAII-owned inside C++ (zero intermediate handles).
 * `feature_tags` is a newline-separated UTF-8 string (empty or one tag per op). A tag `a:b` names part `b` of
 * feature `a`. Tab-separated fields may follow it:
 * - for CAD_FEATURE_OP_REVOLVE, and CAD_FEATURE_OP_EXTRUDE without draft, names of the profile: the tag of its sketch,
 *   its face, then the curve each profile edge lies on, loop after loop. A run of edges on one curve is built as the
 *   exact arc or circle through its points;
 * - for CAD_FEATURE_OP_FILLET, _CHAMFER and _SHELL, the indices of the target's edges to finish or faces to open, in
 *   place of the selector in `flags`;
 * - for CAD_FEATURE_OP_DELETE_FACE and _OFFSET_FACE, and for a full-round fillet, faces of the target: each field is the
 *   index of a face, its persistent name, or a feature tag followed by `:` for every face that feature made.
 * `output_op_index` selects a specific op when >= 0, or auto-selects the single
 * unconsumed solid / compound of unconsumed solids when < 0. */
CADKIT_API cad_result cad_feature_graph_execute(
    const cad_feature_op* ops CADKIT_HXI_IN_ARRAY(op_count),
    uint32_t op_count,
    const char* feature_tags CADKIT_HXI_UTF8,
    int32_t output_op_index,
    uint32_t flags,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* Same as cad_feature_graph_execute, plus flat POD 2D profile and 3D spine path side-tables
 * for CAD_FEATURE_OP_EXTRUDE, CAD_FEATURE_OP_REVOLVE, CAD_FEATURE_OP_LOFT, and CAD_FEATURE_OP_SWEEP.
 * `profile_xy` holds flat [x0, y0, x1, y1, ...] pairs (even count);
 * `profile_loops` holds per-loop vertex counts (>= 3) and loft station heights;
 * `path_xyz` holds flat [x0, y0, z0, ...] 3D spine waypoints (count divisible by 3). */
CADKIT_API cad_result cad_feature_graph_execute_with_profiles(
    const cad_feature_op* ops CADKIT_HXI_IN_ARRAY(op_count),
    uint32_t op_count,
    const double* profile_xy CADKIT_HXI_IN_ARRAY(profile_xy_count),
    uint32_t profile_xy_count,
    const cad_feature_profile_loop* profile_loops CADKIT_HXI_IN_ARRAY(profile_loop_count),
    uint32_t profile_loop_count,
    const double* path_xyz CADKIT_HXI_IN_ARRAY(path_xyz_count),
    uint32_t path_xyz_count,
    const char* feature_tags CADKIT_HXI_UTF8,
    int32_t output_op_index,
    uint32_t flags,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* Same as cad_feature_graph_execute_with_profiles, plus an array of borrowed OCCT shape handles
 * (`import_shapes`) consumed by CAD_FEATURE_OP_IMPORT_MESH (`p0` = 0-based shape index,
 * `p1` = positive uniform scale, `a` = origin, `b` = optional x_axis, `c` = optional z_axis). */
CADKIT_API cad_result cad_feature_graph_execute_with_inputs(
    const cad_feature_op* ops CADKIT_HXI_IN_ARRAY(op_count),
    uint32_t op_count,
    const double* profile_xy CADKIT_HXI_IN_ARRAY(profile_xy_count),
    uint32_t profile_xy_count,
    const cad_feature_profile_loop* profile_loops CADKIT_HXI_IN_ARRAY(profile_loop_count),
    uint32_t profile_loop_count,
    const double* path_xyz CADKIT_HXI_IN_ARRAY(path_xyz_count),
    uint32_t path_xyz_count,
    const cad_shape_ref* import_shapes CADKIT_HXI_IN_ARRAY(import_shape_count),
    uint32_t import_shape_count,
    const char* feature_tags CADKIT_HXI_UTF8,
    int32_t output_op_index,
    uint32_t flags,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* Evaluates a FeatureGraph op array in one native call and retains ONLY the
 * final result, its bounding box, and the explicitly requested `export_indices`
 * feature shapes (for TopologyAnchor port resolution) inside a `cad_feature_batch`. */
CADKIT_API cad_result cad_feature_graph_execute_batch(
    const cad_feature_op* ops CADKIT_HXI_IN_ARRAY(op_count),
    uint32_t op_count,
    const char* feature_tags CADKIT_HXI_UTF8,
    int32_t output_op_index,
    uint32_t flags,
    const uint32_t* export_indices CADKIT_HXI_IN_ARRAY(export_count),
    uint32_t export_count,
    cad_feature_batch* out_batch CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* Same as cad_feature_graph_execute_batch, plus flat POD 2D profile and 3D spine path side-tables. */
CADKIT_API cad_result cad_feature_graph_execute_batch_with_profiles(
    const cad_feature_op* ops CADKIT_HXI_IN_ARRAY(op_count),
    uint32_t op_count,
    const double* profile_xy CADKIT_HXI_IN_ARRAY(profile_xy_count),
    uint32_t profile_xy_count,
    const cad_feature_profile_loop* profile_loops CADKIT_HXI_IN_ARRAY(profile_loop_count),
    uint32_t profile_loop_count,
    const double* path_xyz CADKIT_HXI_IN_ARRAY(path_xyz_count),
    uint32_t path_xyz_count,
    const char* feature_tags CADKIT_HXI_UTF8,
    int32_t output_op_index,
    uint32_t flags,
    const uint32_t* export_indices CADKIT_HXI_IN_ARRAY(export_count),
    uint32_t export_count,
    cad_feature_batch* out_batch CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* Same as cad_feature_graph_execute_batch_with_profiles, plus an array of borrowed OCCT shape
 * handles (`import_shapes`) consumed by CAD_FEATURE_OP_IMPORT_MESH. */
CADKIT_API cad_result cad_feature_graph_execute_batch_with_inputs(
    const cad_feature_op* ops CADKIT_HXI_IN_ARRAY(op_count),
    uint32_t op_count,
    const double* profile_xy CADKIT_HXI_IN_ARRAY(profile_xy_count),
    uint32_t profile_xy_count,
    const cad_feature_profile_loop* profile_loops CADKIT_HXI_IN_ARRAY(profile_loop_count),
    uint32_t profile_loop_count,
    const double* path_xyz CADKIT_HXI_IN_ARRAY(path_xyz_count),
    uint32_t path_xyz_count,
    const cad_shape_ref* import_shapes CADKIT_HXI_IN_ARRAY(import_shape_count),
    uint32_t import_shape_count,
    const char* feature_tags CADKIT_HXI_UTF8,
    int32_t output_op_index,
    uint32_t flags,
    const uint32_t* export_indices CADKIT_HXI_IN_ARRAY(export_count),
    uint32_t export_count,
    cad_feature_batch* out_batch CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* Options for OCCT FeatureGraph execution (fixed 16-byte zero-padding POD). */
typedef struct cad_feature_exec_options {
    int32_t output_op_index;
    uint32_t flags;
    uint32_t reserved0;
    uint32_t reserved1;
} cad_feature_exec_options;

/* Evaluates a FeatureGraph op array in one native call and returns BOTH the final solid
 * (`*out_shape`) and optional retained `cad_shape` handles at requested op indices
 * (`checkpoint_ops[k] >= 0`; negative entries write handle 0). Each returned shape carries
 * the persistent ElementMap produced by that op. On any error, `*out_shape` and every entry of
 * `out_checkpoints` are zeroed with zero leaked handles. */
CADKIT_API cad_result cad_feature_graph_execute_checkpointed(
    const cad_feature_op* ops CADKIT_HXI_IN_ARRAY(op_count),
    uint32_t op_count,
    const double* profile_xy CADKIT_HXI_IN_ARRAY(profile_xy_count),
    uint32_t profile_xy_count,
    const cad_feature_profile_loop* profile_loops CADKIT_HXI_IN_ARRAY(profile_loop_count),
    uint32_t profile_loop_count,
    const double* path_xyz CADKIT_HXI_IN_ARRAY(path_xyz_count),
    uint32_t path_xyz_count,
    const cad_shape_ref* import_shapes CADKIT_HXI_IN_ARRAY(import_shape_count),
    uint32_t import_shape_count,
    const char* feature_tags CADKIT_HXI_UTF8,
    const cad_feature_exec_options* options,
    const int32_t* checkpoint_ops CADKIT_HXI_IN_ARRAY(checkpoint_count),
    uint32_t checkpoint_count,
    cad_shape_ref* out_checkpoints CADKIT_HXI_OUT_ARRAY(checkpoint_count),
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_feature_batch_result_shape(
    cad_feature_batch batch,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API cad_result cad_feature_batch_bounds(
    cad_feature_batch batch,
    cad_bounds* out_bounds CADKIT_HXI_OUT);

CADKIT_API cad_result cad_feature_batch_export_count(
    cad_feature_batch batch,
    uint32_t* out_count CADKIT_HXI_OUT);

CADKIT_API cad_result cad_feature_batch_export_shape_at(
    cad_feature_batch batch,
    uint32_t index,
    cad_shape* out_shape CADKIT_HXI_OUT CADKIT_HXI_OWNED);

CADKIT_API void cad_feature_batch_destroy(cad_feature_batch batch);

/* Options for mesh-based FeatureGraph execution (fixed 16-byte zero-padding POD). */
typedef struct cad_feature_mesh_options {
    int32_t output_op_index;
    uint32_t flags;
    uint32_t circular_segments;
    uint32_t reserved;
} cad_feature_mesh_options;

/* Summary produced by mesh-based FeatureGraph executors (e.g. Manifold). */
typedef struct cad_feature_mesh_summary {
    cad_bounds bounds;
    double volume;
    uint32_t triangle_count;
    uint32_t skipped_brep_ops;
    uint32_t watertight;
    uint32_t reserved;
} cad_feature_mesh_summary;

/* Evaluates a flat FeatureGraph op array through the Manifold fast-preview mesh
 * backend in one native call, allocating zero OCCT shapes and zero intermediate
 * handles. Returns an owned `cad_mesh` handle (compatible with all `cad_mesh_*`
 * copy/query functions and `cad_mesh_destroy`) and mesh summary.
 * `circular_segments`: segments for cylinders/holes/spheres (0 uses default 64).
 * Face ranges group the triangles by CAD face, never across two ops, and edge segments
 * follow the sharp edges between faces, as on a mesh of a B-Rep shape.
 * Shell and Draft run on solids whose faces can be offset exactly, Fillet and Chamfer on
 * edges of planar faces. Without CAD_FEATURE_GRAPH_FLAG_STRICT_BREP_OPS, an op that cannot
 * be applied in full increments `summary.skipped_brep_ops`: Shell, Draft, DeleteFace and OffsetFace then leave the
 * solid unchanged, Fillet and Chamfer finish the edges they can. With the flag set it
 * fails with CAD_ERROR_UNSUPPORTED. */
CADKIT_API cad_result cad_feature_graph_execute_manifold_mesh(
    const cad_feature_op* ops CADKIT_HXI_IN_ARRAY(op_count),
    uint32_t op_count,
    int32_t output_op_index,
    uint32_t flags,
    uint32_t circular_segments,
    cad_mesh* out_mesh CADKIT_HXI_OUT CADKIT_HXI_OWNED,
    cad_feature_mesh_summary* out_summary CADKIT_HXI_OUT);

/* Same as cad_feature_graph_execute_manifold_mesh, plus flat POD 2D profile and 3D spine path side-tables. */
CADKIT_API cad_result cad_feature_graph_execute_manifold_mesh_with_profiles(
    const cad_feature_op* ops CADKIT_HXI_IN_ARRAY(op_count),
    uint32_t op_count,
    const double* profile_xy CADKIT_HXI_IN_ARRAY(profile_xy_count),
    uint32_t profile_xy_count,
    const cad_feature_profile_loop* profile_loops CADKIT_HXI_IN_ARRAY(profile_loop_count),
    uint32_t profile_loop_count,
    const double* path_xyz CADKIT_HXI_IN_ARRAY(path_xyz_count),
    uint32_t path_xyz_count,
    int32_t output_op_index,
    uint32_t flags,
    uint32_t circular_segments,
    cad_mesh* out_mesh CADKIT_HXI_OUT CADKIT_HXI_OWNED,
    cad_feature_mesh_summary* out_summary CADKIT_HXI_OUT);

/* Same as cad_feature_graph_execute_manifold_mesh_with_profiles, plus flat POD watertight
 * triangle mesh buffers (`input_mesh_xyz` = [x0,y0,z0,...], `input_mesh_indices` = [i0,i1,i2,...])
 * consumed by CAD_FEATURE_OP_MESH_INPUT and multi-mesh CAD_FEATURE_OP_IMPORT_MESH. */
CADKIT_API cad_result cad_feature_graph_execute_manifold_mesh_with_inputs(
    const cad_feature_op* ops CADKIT_HXI_IN_ARRAY(op_count),
    uint32_t op_count,
    const double* profile_xy CADKIT_HXI_IN_ARRAY(profile_xy_count),
    uint32_t profile_xy_count,
    const cad_feature_profile_loop* profile_loops CADKIT_HXI_IN_ARRAY(profile_loop_count),
    uint32_t profile_loop_count,
    const double* path_xyz CADKIT_HXI_IN_ARRAY(path_xyz_count),
    uint32_t path_xyz_count,
    const double* input_mesh_xyz CADKIT_HXI_IN_ARRAY(input_mesh_xyz_count),
    uint32_t input_mesh_xyz_count,
    const uint32_t* input_mesh_indices CADKIT_HXI_IN_ARRAY(input_mesh_index_count),
    uint32_t input_mesh_index_count,
    const cad_feature_mesh_options* options,
    cad_mesh* out_mesh CADKIT_HXI_OUT CADKIT_HXI_OWNED,
    cad_feature_mesh_summary* out_summary CADKIT_HXI_OUT);

/* How much of a cached run came from the cache (fixed 16-byte zero-padding POD). */
typedef struct cad_manifold_cache_stats {
    uint32_t reused_ops;
    uint32_t executed_ops;
    uint32_t cache_hit; /* 1 when reused_ops > 0 */
    uint32_t reserved;
} cad_manifold_cache_stats;

/* What a cached run gives besides its mesh. One struct, as Haxeon calls take at most 16 arguments. */
typedef struct cad_manifold_cached_result {
    cad_feature_mesh_summary summary;
    cad_manifold_cache_stats stats;
} cad_manifold_cached_result;

/* A cache of the op results of one FeatureGraph run on the Manifold backend, for running the same
 * graph again and again while one of its later ops changes. It holds memory, not results that can go
 * stale: ops are compared byte for byte, with the profile, path and mesh data they read. */
CADKIT_API cad_result cad_manifold_cache_create(
    cad_manifold_cache* out_cache CADKIT_HXI_OUT CADKIT_HXI_OWNED);

/* Drops everything the cache holds. The handle stays valid. */
CADKIT_API cad_result cad_manifold_cache_clear(cad_manifold_cache cache);

/* Same as cad_feature_graph_execute_manifold_mesh_with_inputs, and gives bit for bit the same mesh and
 * summary, but takes from `cache` the results of the longest run of leading ops that are unchanged since
 * the last successful call, and executes only the ops after them. Other flags or circular_segments
 * reuse nothing; another output_op_index reuses every op. A failed call leaves the cache as it was.
 * Calls on the same cache from several threads run one after another. */
CADKIT_API cad_result cad_feature_graph_execute_manifold_cached(
    cad_manifold_cache cache,
    const cad_feature_op* ops CADKIT_HXI_IN_ARRAY(op_count),
    uint32_t op_count,
    const double* profile_xy CADKIT_HXI_IN_ARRAY(profile_xy_count),
    uint32_t profile_xy_count,
    const cad_feature_profile_loop* profile_loops CADKIT_HXI_IN_ARRAY(profile_loop_count),
    uint32_t profile_loop_count,
    const double* path_xyz CADKIT_HXI_IN_ARRAY(path_xyz_count),
    uint32_t path_xyz_count,
    const double* input_mesh_xyz CADKIT_HXI_IN_ARRAY(input_mesh_xyz_count),
    uint32_t input_mesh_xyz_count,
    const uint32_t* input_mesh_indices CADKIT_HXI_IN_ARRAY(input_mesh_index_count),
    uint32_t input_mesh_index_count,
    const cad_feature_mesh_options* options,
    cad_mesh* out_mesh CADKIT_HXI_OUT CADKIT_HXI_OWNED,
    cad_manifold_cached_result* out_result CADKIT_HXI_OUT);

CADKIT_API void cad_manifold_cache_destroy(cad_manifold_cache cache);

CADKIT_API void cad_shape_destroy(cad_shape shape);

CADKIT_API void cad_mesh_destroy(cad_mesh mesh);

CADKIT_API void cad_operation_destroy(cad_operation operation);

CADKIT_API void cad_sketch_destroy(cad_sketch sketch);

CADKIT_API const char* cad_last_error(void) CADKIT_HXI_RETURNS_BORROWED_UTF8;

/* The version text of the OCCT this library was built against; the same text shape bytes carry. Never null. */
CADKIT_API const char* cad_occt_version(void) CADKIT_HXI_RETURNS_BORROWED_UTF8;

#ifdef __cplusplus
}
#endif
