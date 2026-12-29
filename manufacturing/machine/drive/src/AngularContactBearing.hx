package materia.machine.motion;

import materia.assembly.AssemblyFrames;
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

/** Angular-contact precision bearing. Reference row is Assumed: its outside, bore and height are not a product's. */
class AngularContactBearing extends MachineComponent {
  public static function parameters():Array<ComponentParameter> return EngineeringMetadata.parameters().concat([
    P.quantity("outside", 62, "mm"),
    P.quantity("bore", 25, "mm"),
    P.quantity("height", 17, "mm"),
    P.text("precisionClass", "P4"),
    P.quantity("contactAngle", 25 * Math.PI / 180, "rad"),
    P.quantity("radialRunout", 0.002, "mm"),
    P.quantity("axialRunout", 0.002, "mm"),
    P.quantity("momentStiffness", 150000, "N m/rad")
  ]);
  static final recipe = Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.angular-contact-bearing",
      parameters(),
      v -> AngularContactBearing(v))
      .numbered(v -> 'AC-BEARING-ASSUMED-${Dimension.format(v.number("bore"))}x${Dimension.format(v.number("outside"))}x${Dimension.format(v.number("height"))}-${v.token("precisionClass")}')
      .procured(_ -> Buy(null, null, null)).requiring(v -> [
        materia.machine.component.Procurement.ProcurementCodec.requirement("bore", "mm", null, null, v.number("bore")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("outside", "mm", null, null,
          v.number("outside")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("height", "mm", null, null,
          v.number("height")),
        materia.machine.component.Procurement.ProcurementCodec.choice("precisionClass", v.token("precisionClass")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("contactAngle", "rad", null, null,
          v.number("contactAngle")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("radialRunout", "um", null,
          v.number("radialRunout") * 1000),
        materia.machine.component.Procurement.ProcurementCodec.requirement("axialRunout", "um", null,
          v.number("axialRunout") * 1000),
        materia.machine.component.Procurement.ProcurementCodec.requirement("momentStiffness", "N m/rad",
          v.number("momentStiffness"))
      ]));
  }
  public static function catalog():materia.machine
    .catalog.Catalog<ComponentValues> return EngineeringMetadata.assumedCatalog("Angular-contact precision bearing",
    "AC-BEARING-25-62-17",
    parameters(),
    "machines/flexspline-hobber/docs/PLAN.md (assumed reference design)");
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    super("AC-BEARING-25-62-17", "Angular-contact precision bearing (reference envelope)", "bearing steel", false, v);
    if (v.get("material") != null) setMaterial(v.token("material"));
    ComponentEnvelopes.validateAnnular(v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Mount, AssemblyFrames.axial(0, 0, parameterNumber("height")));
    addFacet(EngineeringMetadata(v));
    addFacet(PrecisionErrors.fromValues(v, [{name: "radialRunout", unit: "mm"}, {name: "axialRunout", unit: "mm"}]));
    if (parameterNumber("contactAngle") <= 0 || parameterNumber("contactAngle") >= Math.PI / 2
      || parameterNumber("momentStiffness") <= 0) {
      throw "invalid bearing ratings";
    }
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
  /** Chamfered rings and shields (`RingParts.bearing`). Envelope detail is the annulus, which also sets the mass. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final outside = parameterNumber("outside");
    final bore = parameterNumber("bore");
    final height = parameterNumber("height");
    return detail == Envelope ? RingParts.annulus(b, outside, bore, height) : RingParts.bearing(b, outside, bore,
      height);
  }
  override public function massGeometry():Null<materia.cad.modeling.Part>
    return materia.machine.component.PartRecordings.evaluate(b -> RingParts.annulus(b, parameterNumber("outside"),
      parameterNumber("bore"), parameterNumber("height")));
}
