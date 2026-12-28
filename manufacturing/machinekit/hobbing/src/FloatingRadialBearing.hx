package machinekit.hobbing;

import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentEnvelopes;
import machinekit.component.ComponentParameter;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.EngineeringMetadata;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;
/** Assumed precision needle/roller radial support. No flanges or axial locating
    stiffness: the inner race slides +/- axialFloat on the arbor journal. */
class FloatingRadialBearing extends MachineComponent {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public static function parameters():Array<ComponentParameter> return EngineeringMetadata.parameters().concat([
    P.length("outside", 32),
    P.length("bore", 15),
    P.length("height", 9),
    P.length("axialFloat", 1),
    P.quantity("radialStiffness", 100000, "N/mm"),
    P.quantity("radialClearance", 0, "mm")
  ]);
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.hobbing.floating-radial-bearing",
      parameters(),
      v -> FloatingRadialBearing(v))
      .numbered(v -> 'FLOAT-BRG-ASSUMED-${Dimension.format(v.number("bore"))}x${Dimension.format(v.number("outside"))}x${Dimension.format(v.number("height"))}')
      .procured(_ -> Buy(null, null, null)).requiringInputs(["bore", "outside", "height", "axialFloat"],
      ["radialStiffness"]));
  }
  public function new(?values:ComponentValues) {
    final v = P.resolve(parameters(), values);
    super("FLOATING-RADIAL-15-32",
      "Assumed preloaded radial roller support; axially floating +/-1 mm, not a second thrust locator",
      "bearing steel",
      false,
      v);
    ComponentEnvelopes.validateAnnular(v);
    if (v.number("axialFloat") <= 0
      || v.number("radialStiffness") <= 0 || v.number("radialClearance") < 0) {
      throw "invalid floating radial support";
    }
    addFacet(EngineeringMetadata(v));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return ComponentEnvelopes.recordAnnular(b, values());
}
