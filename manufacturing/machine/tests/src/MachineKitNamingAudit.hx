import CadKit;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.ElementNames;
import materia.cad.Shape;
import materia.cad.parametric.GeometricConnectors;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.MachineComponent;
import materia.machine.testing.PickingStationPartsFixture.PickingStationRecipesFixture;
import std.collections.ReadonlyArray;

/** A point and unit axis, in the component's frame, that the component declares something on. */
private typedef ContractAxis = {
  final point:{x:Float, y:Float, z:Float};
  final axis:{x:Float, y:Float, z:Float};
}

/** The names one component's default geometry fails on, apart from the ones nothing refers to. */
private typedef NamingFindings = {
  final contractFaces:Int;
  final contract:Array<String>;
  final other:Array<String>;
}

/**
  Every contract face of a MachineKit component's default geometry has a strong, unique name: a face with a weak or
  repeated name can only be found again by its shape, so a reference to it does not survive edits
  (cad/plans/TOPOLOGICAL_NAMING.md, N1). A contract face is one the component declares something on:

  - a planar face holding the origin of a connector, mounting face, bolted face or pinned face, square to its axis
    (a connector's +Y, a face frame's +Z);
  - a cylinder, cone, torus or sphere centred on one of those axes, on the axis of one of their holes, or on the
    spin axis;
  - a face carrying a thread or a surface detail.

  The other faces are not gated; `MACHINEKIT_NAMING_AUDIT=all` (or `print`) lists their weak names too. A supplier's
  model is its STEP as shipped, with no feature history to name faces by. The audit covers the built-in recipes and,
  deliberately, the example applications' recipes, in a registry of its own so that nothing a test registered before
  it changes what it checks.
 */
class MachineKitNamingAudit {
  static inline final DISTANCE_TOLERANCE:Float = 1e-6;
  static inline final PARALLEL_TOLERANCE:Float = 1e-9;

  /**
   * Recipes with no default part: each is built from the identity of a source part, so `create()` without it is
   * rejected. Their faces are named where the sources build them.
   */
  static final NEEDS_SOURCE:ReadonlyArray<String> = [
    "machinekit.structural.cast-in-steel-insert",
    "machinekit.structural.linear-mount-nut-cassette",
    "machinekit.tooling.source-casting"
  ];

  public static function run():Void {
    final mode = std.process.Environment.variable("MACHINEKIT_NAMING_AUDIT");
    final report = mode == "all" || mode == "print";
    final failures:Array<String> = [];
    var components = 0;
    var contractFaces = 0;
    var others = 0;
    final registry = PickingStationRecipesFixture.registry();
    for (type in registry.all()) {
      if (NEEDS_SOURCE.contains(type.id)) continue;
      final found = audit(registry, type.id);
      if (found == null) continue;
      components++;
      contractFaces += found.contractFaces;
      others += found.other.length;
      if (report && found.other.length > 0) {
        println('naming audit ${type.id}: ${found.other.length} weak or repeated off the contract:\n    '
          + found.other.join("\n    "));
      }
      if (found.contract.length > 0) failures.push('${type.id}: ${found.contract.slice(0, 6).join(", ")}');
    }
    println('MachineKitNamingAudit: $components components, $contractFaces contract faces, '
      + '${failures.length} components failing, $others weak or repeated faces off the contract');
    if (contractFaces == 0) throw "MachineKitNamingAudit found no contract faces";
    if (failures.length > 0) throw "MachineKitNamingAudit:\n  " + failures.join("\n  ");
  }

  /** What `id`'s default geometry fails on, or null when it has none to audit. */
  static function audit(registry:ComponentRegistry, id:String):Null<NamingFindings> {
    final component = registry.byId(id).create();
    if (!component.hasGeometry()
      || component.geometryFidelity() == materia.machine.component.GeometryFidelity.Supplier) {
      return null;
    }
    final part = component.geometry();
    defer part.close();
    final shape = part.shape;
    final names = shape.elementNames(CadKit.ShapeKind.Face);
    final uses:Map<String, Int> = [];
    for (name in names) uses.set(name, (uses.get(name) ?? 0) + 1);
    final decorated:Map<String, Bool> = [];
    for (face in shape.threadedFaces()) decorated.set(face.faceName, true);
    for (face in shape.surfaceDetails()) decorated.set(face.faceName, true);
    final axes = contractAxes(component);
    var contractFaces = 0;
    final contract:Array<String> = [];
    final other:Array<String> = [];
    for (index in 0...names.length) {
      final name = names[index];
      final referred = decorated.exists(name) || declaredOn(shape, index, axes);
      if (referred) contractFaces++;
      if (ElementNames.isStrong(name) && uses.get(name) == 1) continue;
      (referred ? contract : other).push(name);
    }
    return {contractFaces: contractFaces, contract: contract, other: other};
  }

  /** The axes of the component's connectors, faces and their holes. */
  static function contractAxes(component:MachineComponent):Array<ContractAxis> {
    final axes:Array<ContractAxis> = [];
    function add(frame:AssemblyFrame, x:Float, y:Float, alongY:Bool):Void {
      axes.push({
        point: AssemblyFrames.transformPoint(frame, x, y, 0),
        axis: AssemblyFrames.transformVector(frame, 0, alongY ? 1 : 0, alongY ? 0 : 1)
      });
    }
    for (connector in component.connectors()) add(connector.frame, 0, 0, true);
    final spin = component.spinAxis();
    if (spin != null) add(spin, 0, 0, true);
    final mounting = component.mountingFace();
    if (mounting != null) {
      add(mounting.pose, 0, 0, false);
      for (hole in mounting.holes(10)) add(AssemblyFrames.compose(mounting.pose, hole.frame), hole.x, hole.y, false);
    }
    for (face in component.fasteningFaces()) {
      add(face.frame, 0, 0, false);
      for (hole in face.holes ?? []) add(face.frame, hole.x, hole.y, false);
    }
    for (face in component.pinnedFaces()) {
      add(face.frame, 0, 0, false);
      for (hole in face.holes) add(face.frame, hole.x, hole.y, false);
    }
    return axes;
  }

  /** Whether face `index` of `shape` lies on one of `axes` (see the class). */
  static function declaredOn(shape:Shape, index:Int, axes:Array<ContractAxis>):Bool {
    final face = shape.subshape(CadKit.ShapeKind.Face, index);
    defer face.close();
    final surface = face.surfaceKind();
    final planar = surface == CadKit.SurfaceKind.Plane;
    final round = surface == CadKit.SurfaceKind.Cylinder
      || surface == CadKit.SurfaceKind.Cone || surface == CadKit.SurfaceKind.Torus;
    final sphere = surface == CadKit.SurfaceKind.Sphere;
    if (!planar && !round && !sphere) return false;
    // A plane's centroid and normal (a flat B-spline face counts as a plane but has no axis), a round face's point on
    // its axis and the axis, a sphere's centre.
    var origin:{x:Float, y:Float, z:Float};
    var direction:{x:Float, y:Float, z:Float};
    if (planar) {
      final centre = face.center();
      final normal = face.faceNormal();
      origin = {x: centre.get_x(), y: centre.get_y(), z: centre.get_z()};
      direction = {x: normal.get_x(), y: normal.get_y(), z: normal.get_z()};
    } else {
      final frame = GeometricConnectors.frameOf(face);
      origin = AssemblyFrames.transformPoint(frame, 0, 0, 0);
      direction = AssemblyFrames.transformVector(frame, 0, 0, 1);
    }
    for (entry in axes) {
      final dx = origin.x - entry.point.x;
      final dy = origin.y - entry.point.y;
      final dz = origin.z - entry.point.z;
      final axis = entry.axis;
      final along = dx * axis.x + dy * axis.y + dz * axis.z;
      // Squared distance from the axis line, by the cross product: subtracting squares loses it to rounding.
      final cx = dy * axis.z - dz * axis.y;
      final cy = dz * axis.x - dx * axis.z;
      final cz = dx * axis.y - dy * axis.x;
      final offAxis = cx * cx + cy * cy + cz * cz;
      final parallel = Math.abs(direction.x * axis.x + direction.y * axis.y + direction.z * axis.z)
        > 1 - PARALLEL_TOLERANCE;
      final onAxis = offAxis < DISTANCE_TOLERANCE * DISTANCE_TOLERANCE;
      if (planar && parallel
        && Math.abs(along) < DISTANCE_TOLERANCE) {
        return true;
      }
      if (round && parallel && onAxis) return true;
      if (sphere && onAxis) return true;
    }
    return false;
  }
}
