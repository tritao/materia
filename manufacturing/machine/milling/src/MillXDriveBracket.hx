package materia.machine.milling;

import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.component.PartNumbers;
import std.thread.Once;

/** Fabricated brackets of the guided cross-slide's X drive (`MillGuidedXDrive`), in a frame on the screw axis with +X
 * along the screw towards the motor and +Z up:
 * - motor: an end plate at X 0 carrying the servo face on its +X side, and two cheeks running back -X to the saddle's
 *   end face at `reach`, down to `drop` below the axis where they bolt on;
 * - nut: a plate from X 0 to +`thickness` with a screw bore, carrying the nut flange on its -X face, rising to the
 *   table deck `rise` above the axis.
 * Holes are nominal; plate strength is not qualified.
 */
class MillXDriveBracket extends MachineComponent {
  static final recipe = Once<ComponentType>();
  public final role:String;

  public static function parameters():Array<ComponentParameter>
    return [
      P.choice("role", ["motor", "nut"], "motor"),
      P.length("thickness", 20),
      P.length("width", 150),
      P.length("rise", 60),
      P.length("drop", 60),
      P.length("reach", 120),
      P.length("bore", 40),
      P.length("pilot", 110),
      P.length("pitch", 102.5),
      P.length("hole", 8.5)
    ];

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.x-drive-bracket", parameters(),
      v -> MillXDriveBracket(v))
      .numbered(v -> PartNumbers.bounded('MILL-DRIVE-${v.token("role").toUpperCase()}-${Dimension.format(v.number("width"))}x${Dimension.format(v.number("rise"))}-${Dimension.format(v.number("reach"))}')));
  }

  public function new(?values:ComponentValues) {
    final v = P.resolve(parameters(), values);
    role = v.token("role");
    if (v.number("bore") >= v.number("width") - 20 || v.number("rise") <= 0 || v.number("drop") <= 0)
      throw "X drive bracket leaves no material around its bore";
    super("MILL-X-DRIVE-" + role.toUpperCase() + "-BRACKET",
      role == "motor" ? "Fabricated X servo bracket" : "Fabricated X nut bracket",
      "steel", false, v);
    addConnector("mount", Mount, materia.assembly.AssemblyFrames.axial(0, 0, 0));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final t = parameterNumber("thickness");
    final half = parameterNumber("width") / 2;
    final rise = parameterNumber("rise");
    final drop = parameterNumber("drop");
    final pitch = parameterNumber("pitch");
    final hole = parameterNumber("hole") / 2;
    /** A hole along the screw through the plate from x0 to x1. */
    function through(radius:Float, x0:Float, x1:Float, y:Float, z:Float):Feature
      return b.cylinderAlong(Vector(0, y, z), Vector.X(), radius, x0 - 1, x1 + 1);
    if (role == "nut") {
      final tools = [b.label(through(parameterNumber("bore") / 2, 0, t, 0, 0), "Screw bore")];
      for (i in 0...6) {
        final a = (30 + 60 * i) * Math.PI / 180;
        tools.push(b.label(through(hole, 0, t, pitch / 2 * Math.cos(a), pitch / 2 * Math.sin(a)),
          'Nut bolt ${i + 1}'));
      }
      return b.label(b.cutAll(b.label(b.boxBetween(0, t, -half, half, -drop, rise), "Plate"), tools),
        "Bore and bolts");
    }
    final reach = parameterNumber("reach");
    final body = b.unionAll([
      b.label(b.boxBetween(-t, 0, -half, half, -drop, rise), "End plate"),
      b.label(b.boxBetween(-reach, 0, -half, -half + 15, -drop, rise), "Left cheek"),
      b.label(b.boxBetween(-reach, 0, half - 15, half, -drop, rise), "Right cheek")
    ]);
    final tools = [b.label(through(parameterNumber("pilot") / 2 + 0.2, -t, 0, 0, 0), "Motor pilot")];
    for (y in [-1, 1]) {
      for (z in [-1, 1])
        tools.push(b.label(through(hole, -t, 0, y * pitch / 2, z * pitch / 2), 'Motor bolt ${tools.length}'));
    }
    return b.label(b.cutAll(b.label(body, "Weldment"), tools), "Pilot and bolts");
  }
}
