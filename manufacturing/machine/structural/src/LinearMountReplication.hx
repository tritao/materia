package materia.machine.structural;

import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentNumberKey;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.InterfaceLayer;
import materia.machine.component.MachineComponent;
import materia.machine.component.PartNumbers;
import std.thread.Once;

/** Physical study layer. It cannot supply steel threads, a product selection,
 * thickness/creep qualification or machining accuracy evidence. */
class LinearMountReplication extends MachineComponent {
  static final recipe = Once<ComponentType>();
  public final width:Float;
  public final length:Float;
  public final thickness:Float;
  final holes:Array<materia.casting.InsertHole>;
  static function inputs():Array<ComponentParameter> return [
    P.length("width", 140),
    P.length("length", 540),
    P.length("thickness", 4),
    P.text("holes", InsertHoles.fromNeutral([])),
    P.text("reference", "Engineering sensitivity: E=4 GPa, density=1800 kg/m3; product/creep unqualified")
  ];
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.structural.linear-mount-replication",
      inputs(),
      v -> LinearMountReplication(v),
      false, {materialEditable: false}).numbered(numberFor).purchaseKeyed(purchaseKey)
      .procured(_ -> Make("casting replication compound"))
      .requiringInputs(["width", "length", "thickness"], [], []));
  }
  static function purchaseKey(v:ComponentValues):String {
    final rawHoles = InsertHoles.records(v.token("holes"));
    final holes:Array<materia.casting.InsertHole> = [for (i in 0...rawHoles.length) {
      final h = rawHoles[i];
      {
        id: '$i',
        frame: h.frame,
        diameter: h.diameter,
        depth: h.depth,
        extent: h.extent,
        thread: h.thread,
        tapDrill: h.tapDrill,
        threadDepth: h.threadDepth,
        clearanceDiameter: h.clearanceDiameter,
        counterbore: h.counterbore,
        relief: h.relief,
        limits: h.limits
      };
    }];
    return [
      ComponentNumberKey.encode(v.number("width")),
      ComponentNumberKey.encode(v.number("length")),
      ComponentNumberKey.encode(v.number("thickness")),
      InsertHoles.fromNeutral(holes),
      v.token("reference")
    ].join("|");
  }
  static function numberFor(v:ComponentValues):String return PartNumbers.geometry("LM", "REPLICATION", purchaseKey(v));
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(inputs(), overrides, false);
    width = v.number("width");
    length = v.number("length");
    thickness = v.number("thickness");
    for (n in [width, length, thickness]) {
      if (!Math.isFinite(n) || n <= 0) throw "Invalid replication study geometry";
    }
    if (v.token("reference").trim() == "") throw "Replication assumptions need provenance";
    holes = InsertHoles.records(v.token("holes"));
    for (hole in holes) {
      if (hole.thread != null || hole.extent != Through) throw "Replication is not a threaded clamp member";
      // This layer supplies neither steel threads nor steel insert ligament.
      // Its inherited clearance must remain inside the footprint, with the
      // declared one-mm compound edge wall (engineering assumption).
      final mouth = AssemblyFrames.transformPoint(hole.frame, 0, 0, 0);
      final axis = AssemblyFrames.transformVector(hole.frame, 0, 0, 1);
      final wall = hole.diameter / 2 + 1.0;
      if (Math.abs(axis.x) > 1e-9 || Math.abs(axis.y) > 1e-9 || Math.abs(axis.z) < 0.999999
        || Math.abs(mouth.x) + wall > width / 2 + 1e-9
        || Math.abs(mouth.y) + wall > length / 2 + 1e-9
        || Math.abs(mouth.z - thickness) > 1e-9 || axis.z > 0
        || Math.abs(hole.depth - thickness) > 1e-9) {
        throw "Replication clearance must cross the layer normally and retain one mm ASSUMED edge wall: " + hole.id;
      }
    }
    super(numberFor(v),
      "Unqualified replication study layer", "replication compound (assumed)", false, v);
    addFacet(EngineeringMetadata.assumed(""));
    lockManufacturingMaterial("replication compound (assumed)");
    addFacet(InterfaceLayer(thickness));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Mount, AssemblyFrames.axial(0, 0, thickness));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final layer = b.label(b.boxBetween(-width / 2, width / 2, -length / 2, length / 2, 0, thickness), "Layer");
    return InsertHoles.recordDrilled(b, layer, holes, width, length, thickness);
  }
}
