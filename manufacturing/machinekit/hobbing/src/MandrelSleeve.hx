package machinekit.hobbing;

import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentParameter;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.EngineeringMetadata;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;
/** Separate replaceable sleeve envelope; pressure deformation is NOT solved. */
class MandrelSleeve extends MachineComponent {
  public static function parameters():Array<ComponentParameter> return EngineeringMetadata.parameters().concat([
    P.quantity("outside", 59, "mm"),
    P.quantity("wall", 1.5, "mm"),
    P.quantity("height", 16, "mm")
  ]);
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.hobbing.mandrel-sleeve",
      parameters(),
      v -> MandrelSleeve(v)).numbered(_ -> "MANDREL-SLEEVE").procured(_ -> NotSupplied).requiringInputs([
        "outside",
        "wall",
        "height"
      ]));
  }
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    super("MANDREL-SLEEVE", "Hydraulic mandrel sleeve (assumed)", "steel", false, v);
    if (parameterNumber("wall") <= 0 || parameterNumber("outside") <= 2 * parameterNumber("wall")
      || parameterNumber("height") <= 0) {
      throw "invalid mandrel sleeve";
    }
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addFacet(EngineeringMetadata(v));
    addFacet(machinekit.motion.PrecisionErrors.fromValues(v, []));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final r = parameterNumber("outside") / 2;
    final h = parameterNumber("height");
    return b.label(b.cutAll(b.label(b.cylinderZ(r, 0, h), "Sleeve"),
      [b.cylinderZ(r - parameterNumber("wall"), -0.1, h + 0.1)], ["Bore"]), "Bored sleeve");
  }
}
