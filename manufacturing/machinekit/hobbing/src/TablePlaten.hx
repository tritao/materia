package machinekit.hobbing;

import machinekit.component.ComponentDetail;
import machinekit.component.ComponentEnvelopes;
import machinekit.component.ComponentParameter;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.EngineeringMetadata;
import machinekit.component.MachineComponent;
import machinekit.motion.PrecisionErrors;
import materia.assembly.AssemblyFrames;

/** Rotary table platen. Reference row is Assumed; dimensions are simplified envelopes. */
class TablePlaten extends MachineComponent {
  public static function parameters():Array<ComponentParameter> return EngineeringMetadata.parameters().concat([
    P.quantity("outside", 160, "mm"),
    P.length("faceBoltPcd", 0),
    P.quantity("bore", 30, "mm"),
    P.quantity("height", 20, "mm"),
    P.quantity("stemDiameter", 0, "mm"),
    P.quantity("stemBore", 0, "mm"),
    P.quantity("stemHeight", 0, "mm")
  ]);
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.hobbing.table-platen",
      parameters(),
      v -> TablePlaten(v)).numbered(_ -> "HOBBER-TABLE-PLATEN").procured(_ -> Make("CNC machining"))
      .requiringInputs(["outside", "bore", "height", "faceBoltPcd"]));
  }
  public static function catalog():machinekit.catalog.Catalog<ComponentValues> return EngineeringMetadata.assumedCatalog("Rotary table platen",
    "TABLE-PLATEN-160",
    parameters(),
    "machines/flexspline-hobber/docs/PLAN.md (assumed reference design)");
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    super("TABLE-PLATEN-160", "Rotary table platen (reference envelope)", "steel", false, v);
    if (v.get("material") != null) setMaterial(v.token("material"));
    ComponentEnvelopes.validateAnnular(v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Mount, AssemblyFrames.axial(0, 0, parameterNumber("height")));
    addFacet(EngineeringMetadata(v));
    addFacet(PrecisionErrors.fromValues(v, []));

  }
  override public function componentType():Null<ComponentType> return recipeType();

  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    final disk = ComponentEnvelopes.recordAnnular(b, values());
    if (parameterNumber("stemHeight") == 0) return disk;
    final outer = parameterNumber("stemDiameter");
    final inner = parameterNumber("stemBore");
    final height = parameterNumber("stemHeight");
    if (inner <= parameterNumber("bore")
      || outer <= inner || outer > parameterNumber("outside") || height <= 0) {
      throw "Invalid integral table hub";
    }
    final hub = b.label(b.cutAll(b.label(b.cylinderZ(outer / 2, -height, 0), "Hub"),
      [b.cylinderZ(inner / 2, -height - 0.1, 0.1)], ["Hub bore"]), "Bored hub");
    return b.label(b.unionAll([disk, hub]), "Platen");
  }
}
