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
import machinekit.motion.PrecisionErrors;
import materia.assembly.AssemblyFrames;

/** Static rotary clamp. Reference row is Assumed; dimensions are simplified envelopes. */
class RotaryClamp extends MachineComponent implements machinekit.motion.MotorBrakeSpec {
  override public function carriesJournal():Bool return true;

  public static function parameters():Array<ComponentParameter> return EngineeringMetadata.parameters().concat([
    P.quantity("outside", 150, "mm"),
    P.quantity("bore", 120, "mm"),
    P.quantity("height", 10, "mm"),
    P.quantity("holdingTorque", 100, "N m"),
    P.quantity("releaseTime", 0.1, "s")
  ]);
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.hobbing.rotary-clamp",
      parameters(),
      v -> RotaryClamp(v))
      .numbered(v -> 'CLAMP-ASSUMED-${Dimension.format(v.number("holdingTorque"))}NM-${Dimension.format(v.number("bore"))}x${Dimension.format(v.number("outside"))}')
      .procured(_ -> NotSupplied).requiringInputs(["outside", "bore", "height"], ["holdingTorque"], ["releaseTime"]));
  }
  public static function catalog():machinekit.catalog.Catalog<ComponentValues> return EngineeringMetadata.assumedCatalog("Static rotary clamp",
    "ROTARY-CLAMP-100NM",
    parameters(),
    "machines/flexspline-hobber/docs/PLAN.md (assumed reference design)");
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    super("ROTARY-CLAMP-100NM", "Static rotary clamp (reference envelope)", "steel", false, v);
    if (v.get("material") != null) setMaterial(v.token("material"));
    ComponentEnvelopes.validateAnnular(v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Mount, AssemblyFrames.axial(0, 0, parameterNumber("height")));
    addFacet(EngineeringMetadata(v));
    addFacet(PrecisionErrors.fromValues(v, []));
    if (parameterNumber("holdingTorque") <= 0) throw "clamp needs holding torque";
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function motorBrakeSpec():Null<machinekit.motion.MotorBrakeSpec> return this;
  public function holdingTorque():Float return parameterNumber("holdingTorque");
  public function releaseDelaySeconds():Float return parameterNumber("releaseTime");
  public function applicationDelaySeconds():Float return parameterNumber("releaseTime");

  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return ComponentEnvelopes.recordAnnular(b, values());
}
