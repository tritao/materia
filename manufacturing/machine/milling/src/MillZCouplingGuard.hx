package materia.machine.milling;

import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** Two-bolt removable cover across the front of the open motor stand. */
class MillZCouplingGuard extends MachineComponent {
  static final recipe = Once<ComponentType>();
  public static function parameters():Array<ComponentParameter> return [
    P.length("width", 100),
    P.length("height", 16.5)
  ];
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.z-coupling-guard",
      parameters(),
      v -> MillZCouplingGuard(v)).numbered(_ -> "MILL-Z-COUPLING-GUARD"));
  }
  public function new(?values:ComponentValues) {
    final v = P.resolve(parameters(), values);
    if (v.number("width") < 50 || v.number("height") < 12) throw "Coupling guard needs mounting edge clearance";
    super("MILL-Z-COUPLING-GUARD", "Removable Z coupling guard", "painted steel", false, v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final w = parameterNumber("width");
    final x = (w - 12) / 2;
    final bolts:Array<materia.cad.parametric.Feature> = [for (side in [-1, 1])
      b.cylinderAlong(materia.cad.modeling.Vector(side * x, 0, 8), materia.cad.modeling.Vector.Y(), 2.25, -2, 2)];
    return b.label(b.cutAll(b.label(b.boxBetween(-w / 2, w / 2, -1, 1, 0, parameterNumber("height")), "Guard"), bolts, [
      "bolt 1",
      "bolt 2"
    ]),
      "Bolt holes");
  }
}
