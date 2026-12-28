package machinekit.motion;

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

/** Crossed-roller precision bearing. Reference row is Assumed: its outside, bore and height are not a product's. */
class CrossedRollerBearing extends MachineComponent {
  public static function parameters():Array<ComponentParameter> return EngineeringMetadata.parameters().concat([
    P.quantity("outside", 120, "mm"),
    P.quantity("bore", 80, "mm"),
    P.quantity("height", 16, "mm"),
    P.text("precisionClass", "P4"),
    P.quantity("radialRunout", 0.002, "mm"),
    P.quantity("axialRunout", 0.002, "mm"),
    P.quantity("momentStiffness", 1000000, "N m/rad")
  ]);
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.crossed-roller-bearing",
      parameters(),
      v -> CrossedRollerBearing(v))
      .numbered(v -> 'CR-BEARING-ASSUMED-${Dimension.format(v.number("bore"))}x${Dimension.format(v.number("outside"))}x${Dimension.format(v.number("height"))}-${v.token("precisionClass")}')
      .procured(_ -> Buy(null, null, null)).requiring(v -> [
        machinekit.component.Procurement.ProcurementCodec.requirement("bore", "mm", null, null, v.number("bore")),
        machinekit.component.Procurement.ProcurementCodec.requirement("outside", "mm", null, null, v.number("outside")),
        machinekit.component.Procurement.ProcurementCodec.requirement("height", "mm", null, null, v.number("height")),
        machinekit.component.Procurement.ProcurementCodec.choice("precisionClass", v.token("precisionClass")),
        machinekit.component.Procurement.ProcurementCodec.requirement("radialRunout", "um", null,
          v.number("radialRunout") * 1000),
        machinekit.component.Procurement.ProcurementCodec.requirement("axialRunout", "um", null,
          v.number("axialRunout") * 1000),
        machinekit.component.Procurement.ProcurementCodec.requirement("momentStiffness", "N m/rad",
          v.number("momentStiffness"))
      ]));
  }
  public static function catalog():machinekit.catalog.Catalog<ComponentValues> return EngineeringMetadata.assumedCatalog("Crossed-roller precision bearing",
    "CROSSED-ROLLER-80-120-16",
    parameters(),
    "machines/flexspline-hobber/docs/PLAN.md (assumed reference design)");
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    super("CROSSED-ROLLER-" + Dimension.format(v.number("bore")) + "-"
      + Dimension.format(v.number("outside")) + "-"
      + Dimension.format(v.number("height")),
      "Crossed-roller precision bearing (reference envelope)",
      "bearing steel",
      false,
      v);
    if (v.get("material") != null) setMaterial(v.token("material"));
    ComponentEnvelopes.validateAnnular(v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Mount, AssemblyFrames.axial(0, 0, parameterNumber("height")));
    addFacet(EngineeringMetadata(v));
    addFacet(PrecisionErrors.fromValues(v, [{name: "radialRunout", unit: "mm"}, {name: "axialRunout", unit: "mm"}]));
    if (parameterNumber("momentStiffness") <= 0) throw "bearing stiffness must be positive";
  }
  override public function componentType():Null<ComponentType> return recipeType();
  public var radialRunout:Float {
    get return parameterNumber("radialRunout");
  }
  public var axialRunout:Float {
    get return parameterNumber("axialRunout");
  }
  public var momentStiffness:Float {
    get return parameterNumber("momentStiffness");
  }

  override public function hasGeometry():Bool return true;
  /** Chamfered rings and shields with eight mounting holes through each ring, as RU-type units (`RingParts.bearing`). Envelope detail is the annulus, which also sets the mass. */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    final outside = parameterNumber("outside");
    final bore = parameterNumber("bore");
    final height = parameterNumber("height");
    return detail == Envelope ? RingParts.annulus(b, outside, bore, height) : RingParts.bearing(b, outside, bore,
      height, 8);
  }
  override public function massGeometry():Null<cadkit.modeling.Part>
    return machinekit.component.PartRecordings.evaluate(b -> RingParts.annulus(b, parameterNumber("outside"),
      parameterNumber("bore"), parameterNumber("height")));
}
