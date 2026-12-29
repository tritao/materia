package materia.machine.milling;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** Steel U stand carries the stationary motor above the upper bearing plate.
 * Open sides allow access to the coupling and spring-applied shaft brake.
 * The caller supplies the selected motor hole pitch and pilot recess.
 */
class MillZMotorStand extends MachineComponent {
  static final recipe = Once<ComponentType>();
  public static function parameters():Array<ComponentParameter> return [
    P.flag("anchored", false),
    P.length("registerDiameter", 0),
    P.length("registerDepth", 2),
    P.length("width", 100),
    P.length("depth", 100),
    P.length("height", 32.5),
    P.length("plate", 8),
    P.length("leg", 12),
    P.length("shaftBore", 22),
    P.length("boltPitch", 40)
  ];
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.z-motor-stand",
      parameters(),
      v -> MillZMotorStand(v)).numbered(_ -> "MILL-Z-MOTOR-STAND"));
  }
  public function new(?values:ComponentValues) {
    final v = P.resolve(parameters(), values);
    if (v.number("height") <= v.number("plate") || v.number("plate") <= 0 || v.number("leg") <= 0
      || v.number("width") - 2 * v.number("leg") <= v.number("shaftBore")
      || v.number("boltPitch") + 12 >= Math.min(v.number("width"),
      v.number("depth")) || v.number("boltPitch")
      <= v.number("shaftBore") + 8) {
      throw "Motor stand cannot fit its shaft and mounting holes";
    }
    super("MILL-Z-MOTOR-STAND",
      "Open steel Z motor and brake stand",
      v.get("material") == null ? "steel" : v.token("material"),
      false,
      v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("motor", Mount, AssemblyFrames.axial(0, 0, v.number("height")));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final w = parameterNumber("width");
    final d = parameterNumber("depth");
    final h = parameterNumber("height");
    final t = parameterNumber("plate");
    final leg = parameterNumber("leg");
    final anchored = values().boolean("anchored");
    final up = Vector.Z();
    function post(r:Float, z0:Float, z1:Float, x:Float = 0, y:Float = 0):materia.cad.parametric.Feature
      return b.cylinderAlong(Vector(x, y, 0), up, r, z0, z1);
    final pieces:Array<materia.cad.parametric.Feature> = [b.label(b.boxBetween(-w / 2, w / 2, -d / 2, d / 2, h - t, h),
      "Plate")];
    for (k => side in [-1, 1]) {
      final x = side * (w - leg) / 2;
      pieces.push(b.label(b.boxBetween(x - leg / 2, x + leg / 2, -d / 2, d / 2, 0, h - t), 'Leg ${k + 1}'));
    }
    if (anchored) pieces.push(b.label(b.boxBetween(-80, 80, -45, -25, 0, 8), "Foot"));
    final tools = [post(parameterNumber("shaftBore") / 2, h - t - 1, h + 1)];
    final labels = ["shaft bore"];
    final pitch = parameterNumber("boltPitch") / 2;
    var bolt = 0;
    for (x in [-pitch, pitch]) {
      for (y in [-pitch, pitch]) {
        tools.push(post(3.3, h - t - 1, h + 1, x, y));
        labels.push('bolt ${++bolt}');
      }
    }
    if (anchored) {
      for (k => side in [-1, 1]) {
        tools.push(b.cylinderAlong(Vector(side * (w - leg) / 2, 0, 16), Vector.Y(), 1.65, -d / 2 - 1, -d / 2 + 10));
        labels.push('leg tap ${k + 1}');
      }
      for (k => x in [-70.0, 70.0]) {
        tools.push(post(3.3, -1, 9, x, -35));
        labels.push('anchor ${k + 1}');
      }
    }
    if (parameterNumber("registerDiameter") > 0) {
      tools.push(post(parameterNumber("registerDiameter") / 2, h - parameterNumber("registerDepth"), h + 1));
      labels.push("register");
    }
    return b.label(b.cutAll(b.label(b.unionAll(pieces), "Plate and legs"), tools, labels), "Bores and taps");
  }
}
