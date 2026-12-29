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

/** Rotary ring encoder. Reference row is Assumed: its outside, bore and height are not a product's. */
class RotaryEncoderRing extends MachineComponent implements materia.machine.motion.EncoderPart {
  public static function parameters():Array<ComponentParameter> return EngineeringMetadata.parameters().concat([
    P.quantity("outside", 130, "mm"),
    P.quantity("bore", 100, "mm"),
    P.quantity("height", 8, "mm"),
    P.count("countsPerRevolution", 8388608),
    P.quantity("angularAccuracy", 2 * Math.PI / (180 * 3600), "rad"),
    P.quantity("eccentricity", 0.001, "mm")
  ]);
  static final recipe = Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.rotary-encoder-ring",
      parameters(),
      v -> RotaryEncoderRing(v))
      .numbered(v -> 'ENCODER-ASSUMED-${v.integer("countsPerRevolution")}CPR-${Dimension.format(v.number("bore"))}B')
      .procured(_ -> Buy(null, null, null)).requiring(v -> [
        materia.machine.component.Procurement.ProcurementCodec.requirement("bore", "mm", null, null, v.number("bore")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("outside", "mm", null, null,
          v.number("outside")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("height", "mm", null, null,
          v.number("height")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("resolution", "count/rev",
          v.integer("countsPerRevolution")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("angularAccuracy", "arcsec", null,
          v.number("angularAccuracy") * 180 * 3600 / Math.PI),
        materia.machine.component.Procurement.ProcurementCodec.requirement("eccentricity", "um", null,
          v.number("eccentricity") * 1000)
      ]));
  }
  public static function catalog():materia.machine
    .catalog.Catalog<ComponentValues> return EngineeringMetadata.assumedCatalog("Rotary ring encoder",
    "RING-ENCODER-23BIT",
    parameters(),
    "machines/flexspline-hobber/docs/PLAN.md (assumed reference design)");
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    super("RING-ENCODER-23BIT", "Rotary ring encoder (reference envelope)", "steel", false, v);
    if (v.get("material") != null) setMaterial(v.token("material"));
    ComponentEnvelopes.validateAnnular(v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Mount, AssemblyFrames.axial(0, 0, parameterNumber("height")));
    addFacet(EngineeringMetadata(v));
    addFacet(PrecisionErrors.fromValues(v,
      [{name: "angularAccuracy", unit: "rad"}, {name: "eccentricity", unit: "mm"}]));
    if (parameterCount("countsPerRevolution") < 1) throw "encoder needs positive counts";
  }
  override public function componentType():Null<ComponentType> return recipeType();
  public var angularAccuracy:Float {
    get return parameterNumber("angularAccuracy");
  }
  public var eccentricity:Float {
    get return parameterNumber("eccentricity");
  }
  public function encoder(id:String, joint:String):materia.assembly.AssemblyDefinition.AssemblyEncoder return {
    id: id,
    joint: joint,
    kind: "absolute",
    counts: parameterCount("countsPerRevolution")
  };
  public function quantum():Float return 2 * Math.PI / parameterCount("countsPerRevolution");
  override public function hasGeometry():Bool return true;
  /** Hub and graduated scale band (`RingParts.encoder`). Envelope detail is the annulus, which also sets the mass. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final outside = parameterNumber("outside");
    final bore = parameterNumber("bore");
    final height = parameterNumber("height");
    return detail == Envelope ? RingParts.annulus(b, outside, bore, height) : RingParts.encoder(b, outside, bore,
      height);
  }
  override public function massGeometry():Null<materia.cad.modeling.Part>
    return materia.machine.component.PartRecordings.evaluate(b -> RingParts.annulus(b, parameterNumber("outside"),
      parameterNumber("bore"), parameterNumber("height")));
}
