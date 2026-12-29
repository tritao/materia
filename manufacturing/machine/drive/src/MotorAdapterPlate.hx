package materia.machine.motion;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.machine.catalog.HzMotionCatalog;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/**
 * A purchased adapter plate between a motor flange and a linear module or mount (HZMotion KK86-80EP): a square
 * plate, a locating spigot towards the module, the motor's pilot recess and tapped bolts on its pitch circle. Frame:
 * plate from z = 0 (motor side) to its thickness, centred on the shaft at the origin.
 */
class MotorAdapterPlate extends MachineComponent {
  public static function models():Array<String> return [for (model in HzMotionCatalog.models())
    if (HzMotionCatalog.get(model).kind == "adapter") model];

  public final face:Float;
  public final thickness:Float;
  public final pilot:Float;
  public final pcd:Float;
  public final thread:String;

  public function new(public final model:String = "KK86-80EP-adapter") {
    if (!models().contains(model)) throw 'Unknown motor adapter plate $model';
    final s = HzMotionCatalog.get(model);
    super('HZMOTION-$model', 'HZMotion $model motor adapter plate', "aluminium 6061");
    face = s.face;
    thickness = s.flange;
    pilot = s.pilot;
    pcd = s.pcd;
    thread = s.thread;
    addConnector("motor", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("shaftAxis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("body", Mount, AssemblyFrames.axial(0, 0, s.length));
    final half = pcd / (2 * Math.sqrt(2));
    var index = 1;
    for (x in [-half, half]) {
      for (y in [-half, half]) {
        addConnector('motorBolt${index++}', Face,
          AssemblyFrames.axial(x, y, 0));
      }
    }
  }

  /** Whether `flange` fits the plate's motor face nominally; empty when it does. */
  public function findings(flange:Null<MotorFlange>):Array<String> {
    final half = pcd / (2 * Math.sqrt(2));
    final spec = HzMotionCatalog.get(model);
    final out = MotorFlanges.findings({
      pilot: pilot,
      pilotDepth: spec.pilotDepth,
      bolts: [for (x in [-half, half]) for (y in [
        -half,
        half
      ]) {
        x: x, y: y
      }],
      thread: thread,
      threadDepth: spec.threadDepth
    }, flange);
    // Its drawing's M5 screws pass 6.5 mm servo holes: the joint is not qualified by the interface match.
    out.push("M5 motor fasteners in 6.5 mm motor holes need washer, bearing-stress and joint qualification");
    return out;
  }

  override public function hasGeometry():Bool return true;

  /**
   * Undimensioned recess depth is a visual approximation from the drawing.
   * The square plate with its spigot; the preview bores it, recesses the motor's pilot and taps the four bolts as one holes step.
   */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final body = b.label(b.unionAll([
      b.label(b.boxBetween(-face / 2, face / 2, -face / 2, face / 2, 0, thickness), "Plate"),
      b.label(b.cylinderAlong(Vector(0, 0, 0), Vector.Z(), 25, 0, thickness + 3.5), "Spigot")
    ]), "Plate and spigot");
    if (detail == Envelope) return body;
    final half = pcd / (2 * Math.sqrt(2));
    final holes = [
      materia.machine.component.MountingHoles.bore("bore", 46, thickness + 3.5),
      materia.machine.component.MountingHoles.bore("pilot", pilot, 6, false)
    ].concat(materia.machine.component.MountingHoles.tapped([for (x in [
      -half,
      half
    ])
      for (y in [-half, half]) {x: x, y: y}], thread, thickness));
    return b.label(b.holes(body, holes), "Bore, pilot and bolts");
  }

  static final recipe = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.motor-adapter-plate",
      [P.choice("model", models(), "KK86-80EP-adapter")],
      v -> MotorAdapterPlate(v.token("model")),
      true).numbered(v -> 'HZMOTION-${v.token("model").toUpperCase()}'));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function values():ComponentValues return ComponentValues().setToken("model",
    model).setToken("material",
    materialSpec());
}
