package materia.machine.milling;

import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** Removable three-sided motor hood, open below and toward the coupling (+Y).
 * Mounting screw details depend on the selected motor cage; 2 mm sheet is assumed.
 */
class MillMotorCover extends MachineComponent {
  static final recipe = Once<ComponentType>();
  public static function parameters():Array<ComponentParameter> return [
    P.length("width", 118),
    P.length("depth", 220),
    P.length("height", 110)
  ];
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.motor-cover",
      parameters(),
      v -> MillMotorCover(v)).numbered(_ -> "MILL-MOTOR-HOOD"));
  }
  public function new(?values:ComponentValues) {
    final v = P.resolve(parameters(), values);
    if (Math.min(v.number("width"),
      Math.min(v.number("depth"), v.number("height"))) <= 4) {
      throw "Motor hood has no interior";
    }
    super("MILL-MOTOR-HOOD", "Removable motor hood, mounting detail pending", "painted steel", false, v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  /** A sheet cover 2 thick, open at the back and the bottom: the block it covers less its inside. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final w = parameterNumber("width");
    final d = parameterNumber("depth");
    final h = parameterNumber("height");
    return b.label(b.cutAll(b.label(b.boxBetween(-w / 2, w / 2, -d / 2, d / 2, 0, h), "Block"),
      [b.boxBetween(-w / 2 + 2, w / 2 - 2, -d / 2 + 2, d / 2 + 1, -1, h - 2)], ["inside"]), "Cover");
  }
}
