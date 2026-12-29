package materia.machine.hobbing;

import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentEnvelopes;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.motion.PrecisionErrors;
import std.thread.Once;

/** Assumed steel carriage/support envelope; structural adequacy awaits Phase D. */
class HobberBracket extends MachineComponent {
  public static function parameters():Array<ComponentParameter> return EngineeringMetadata.parameters().concat([
    P.length("width", 160),
    P.length("depth", 50),
    P.length("height", 100),
    P.flag("cantilever", false)
  ]);
  static final recipe = Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.hobbing.hobber-bracket",
      parameters(),
      v -> HobberBracket(v)).numbered(_ -> "HOBBER-BRACKET").procured(_ -> Make("welding and machining")));
  }
  public function new(?values:ComponentValues) {
    final v = P.resolve(parameters(), values);
    super("HOBBER-BRACKET", "Steel hobber carriage/support envelope", "steel", false, v);
    if (v.get("material") != null) setMaterial(v.token("material"));
    ComponentEnvelopes.validateBlock(v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Mount, AssemblyFrames.axial(0, 0, parameterNumber("height")));
    addFacet(EngineeringMetadata(v));
    addFacet(PrecisionErrors.fromValues(v, []));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    if (!values().boolean("cantilever")) return ComponentEnvelopes.recordBlock(b, values());
    function box(w:Float, d:Float, h:Float, x:Float, y:Float, z:Float, label:String)
      return b.label(b.boxBetween(x - w / 2, x + w / 2, y - d / 2, y + d / 2, z, z + h), label);
    return b.label(b.unionAll([
      box(280, 60, 25, 100, 160, 120, "Arm"),
      box(40, 60, 140, 220, 160, 0, "Column"),
      box(40, 160, 40, 220, 80, 0, "Foot")
    ]), "Bracket");
  }
}
