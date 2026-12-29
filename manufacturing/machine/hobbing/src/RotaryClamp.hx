package materia.machine.hobbing;

import materia.assembly.AssemblyFrames;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentEnvelopes;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.motion.PrecisionErrors;
import std.thread.Once;

/** Static rotary clamp. Reference row is Assumed; dimensions are simplified envelopes. */
class RotaryClamp extends MachineComponent implements materia.machine.motion.MotorBrakeSpec {
  override public function carriesJournal():Bool return true;

  public static function parameters():Array<ComponentParameter> return EngineeringMetadata.parameters().concat([
    P.quantity("outside", 150, "mm"),
    P.quantity("bore", 120, "mm"),
    P.quantity("height", 10, "mm"),
    P.quantity("holdingTorque", 100, "N m"),
    P.quantity("releaseTime", 0.1, "s")
  ]);
  static final recipe = Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.hobbing.rotary-clamp",
      parameters(),
      v -> RotaryClamp(v))
      .numbered(v -> 'CLAMP-ASSUMED-${Dimension.format(v.number("holdingTorque"))}NM-${Dimension.format(v.number("bore"))}x${Dimension.format(v.number("outside"))}')
      .procured(_ -> NotSupplied).requiringInputs(["outside", "bore", "height"], ["holdingTorque"], ["releaseTime"]));
  }
  public static function catalog():materia.machine
    .catalog.Catalog<ComponentValues> return EngineeringMetadata.assumedCatalog("Static rotary clamp",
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
  override public function motorBrakeSpec():Null<materia.machine.motion.MotorBrakeSpec> return this;
  public function holdingTorque():Float return parameterNumber("holdingTorque");
  public function releaseDelaySeconds():Float return parameterNumber("releaseTime");
  public function applicationDelaySeconds():Float return parameterNumber("releaseTime");

  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return ComponentEnvelopes.recordAnnular(b, values());
}
