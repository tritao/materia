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

/** Rotary ring encoder. Reference row is Assumed: its outside, bore and height are not a product's. */
class RotaryEncoderRing extends MachineComponent implements machinekit.motion.EncoderPart {
  public static function parameters():Array<ComponentParameter> return EngineeringMetadata.parameters().concat([
    P.quantity("outside", 130, "mm"),
    P.quantity("bore", 100, "mm"),
    P.quantity("height", 8, "mm"),
    P.count("countsPerRevolution", 8388608),
    P.quantity("angularAccuracy", 2 * Math.PI / (180 * 3600), "rad"),
    P.quantity("eccentricity", 0.001, "mm")
  ]);
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.rotary-encoder-ring",
      parameters(),
      v -> RotaryEncoderRing(v))
      .numbered(v -> 'ENCODER-ASSUMED-${v.integer("countsPerRevolution")}CPR-${Dimension.format(v.number("bore"))}B')
      .procured(_ -> Buy(null, null, null)).requiring(v -> [
        machinekit.component.Procurement.ProcurementCodec.requirement("bore", "mm", null, null, v.number("bore")),
        machinekit.component.Procurement.ProcurementCodec.requirement("outside", "mm", null, null, v.number("outside")),
        machinekit.component.Procurement.ProcurementCodec.requirement("height", "mm", null, null, v.number("height")),
        machinekit.component.Procurement.ProcurementCodec.requirement("resolution", "count/rev",
          v.integer("countsPerRevolution")),
        machinekit.component.Procurement.ProcurementCodec.requirement("angularAccuracy", "arcsec", null,
          v.number("angularAccuracy") * 180 * 3600 / Math.PI),
        machinekit.component.Procurement.ProcurementCodec.requirement("eccentricity", "um", null,
          v.number("eccentricity") * 1000)
      ]));
  }
  public static function catalog():machinekit.catalog.Catalog<ComponentValues> return EngineeringMetadata.assumedCatalog("Rotary ring encoder",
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
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    final outside = parameterNumber("outside");
    final bore = parameterNumber("bore");
    final height = parameterNumber("height");
    return detail == Envelope ? RingParts.annulus(b, outside, bore, height) : RingParts.encoder(b, outside, bore,
      height);
  }
  override public function massGeometry():Null<cadkit.modeling.Part>
    return machinekit.component.PartRecordings.evaluate(b -> RingParts.annulus(b, parameterNumber("outside"),
      parameterNumber("bore"), parameterNumber("height")));
}
