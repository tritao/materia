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

/** Swivel-head housing. Reference row is Assumed; dimensions are simplified envelopes. */
class SwivelHousing extends MachineComponent {
  public static function parameters():Array<ComponentParameter> return EngineeringMetadata.parameters().concat([
    P.quantity("outside", 220, "mm"),
    P.quantity("bore", 100, "mm"),
    P.quantity("height", 25, "mm")
  ]);
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.hobbing.swivel-housing",
      parameters(),
      v -> SwivelHousing(v)).numbered(_ -> "SWIVEL-HOUSING").procured(_ -> Make("CNC machining")).requiringInputs([
        "outside",
        "bore",
        "height"
      ]));
  }
  public static function catalog():machinekit.catalog.Catalog<ComponentValues> return EngineeringMetadata.assumedCatalog("Swivel-head housing",
    "SWIVEL-HOUSING",
    parameters(),
    "machines/flexspline-hobber/docs/PLAN.md (assumed reference design)");
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    super("SWIVEL-HOUSING", "Swivel-head housing (reference envelope)", "cast iron", false, v);
    if (v.get("material") != null) setMaterial(v.token("material"));
    ComponentEnvelopes.validateAnnular(v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Mount, AssemblyFrames.axial(0, 0, parameterNumber("height")));
    addFacet(EngineeringMetadata(v));
    addFacet(PrecisionErrors.fromValues(v, []));

  }
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature>
    return b.label(b.cutAll(ComponentEnvelopes.recordAnnular(b, values()), [
      b.cylinderZ(90, 5, 15),
      b.cylinderZ(100, 15, 25.1)
    ], [
      "Seat",
      "Upper seat"
    ]),
      "Seats");
  override public function componentType():Null<ComponentType> return recipeType();

}
