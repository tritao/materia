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

/** Y drive service hatch. Origin on its front plane; +Y points out of the machine.
 * Four holes land on dedicated steel anchors rather than the mineral casting.
 */
class MillDriveHatch extends MachineComponent {
  static final recipe = Once<ComponentType>();
  public static function parameters():Array<ComponentParameter> return [P.length("lowerZ",
    74), P.length("upperZ", 170)];
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.drive-service-hatch",
      parameters(),
      v -> MillDriveHatch(v)).numbered(_ -> "MILL-Y-DRIVE-HATCH"));
  }
  public function new(?values:ComponentValues) {
    final v = P.resolve(parameters(), values);
    if (v.number("lowerZ") < 10
      || v.number("upperZ") - v.number("lowerZ") < 40) {
      throw "Drive hatch has no flange or useful opening";
    }
    super("MILL-Y-DRIVE-HATCH", "Removable Y drive service hatch", "painted steel", false, v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final lower = parameterNumber("lowerZ");
    final upper = parameterNumber("upperZ");
    var bolt = 0;
    final holes:Array<materia.cad.parametric.Feature> = [];
    final labels:Array<String> = [];
    for (x in [-75.0, 75.0]) {
      for (z in [lower, upper]) {
        holes.push(b.cylinderAlong(Vector(x, 0, z), Vector.Y(), 2.25, -1, 3));
        labels.push('bolt ${++bolt}');
      }
    }
    return b.label(b.cutAll(b.label(b.boxBetween(-90, 90, 0, 2, lower - 10, upper + 10), "Hatch"), holes, labels),
      "Bolt holes");
  }
}
