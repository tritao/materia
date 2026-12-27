package machinekit.motion;

import cadkit.modeling.Part;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ConnectorRole;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import machinekit.motion.RoundHousing.HousingStep;
import materia.assembly.AssemblyDefinition.AssemblyEncoder;
import materia.assembly.AssemblyFrames;

/**
 * A rotary encoder that rides a shaft end, such as a stepper's back shaft: the housing a standard
 * optical encoder gives, reading `countsPerRevolution` quadrature counts a turn, optionally with an
 * index pulse once a turn. On a motor's own joint it is a motor-side encoder, which sees lost steps.
 * Sizes are those of a typical 38 mm housing, assumptions rather than a catalogue part.
 * CAD frame: mounting face at z=0, housing toward +Z, shaft axis along Z. Connectors: `mount` (the
 * face to put against the motor's back) and `axis`.
 */
class ShaftEncoder extends MachineComponent implements EncoderPart {
  public final countsPerRevolution:Float;
  public final absolute:Bool;
  public final hasIndex:Bool;
  public final bodyDiameter:Float;
  public final bodyLength:Float;
  /** Diameter of the hollow bore the shaft passes through (0.16 of the body unless given). */
  public final boreDiameter:Float;

  public function new(countsPerRevolution:Float,
      absolute:Bool = false,
      hasIndex:Bool = true,
      bodyDiameter:Float = 38.0,
      bodyLength:Float = 22.0,
      boreDiameter:Float = 0.0) {
    if (!(countsPerRevolution > 0)
      || !Math.isFinite(countsPerRevolution)) {
      throw "Shaft encoder needs a positive count per revolution";
    }
    if (!(bodyDiameter > 0) || !(bodyLength > 0)) throw "Shaft encoder needs a positive body size";
    var bore = boreDiameter > 0 ? boreDiameter : bodyDiameter * 0.16;
    if (!(bore < bodyDiameter * 0.8)) throw "Shaft encoder bore must leave a wall";
    var size = '${Dimension.format(bodyDiameter)}x${Dimension.format(bodyLength)}'
      + (boreDiameter > 0 ? '-B${Dimension.format(boreDiameter)}' : "");
    super('ENCODER-${Dimension.format(countsPerRevolution)}${absolute ? "A" : "I"}${hasIndex ? "Z" : ""}-$size',
      'Shaft encoder, ${Dimension.format(countsPerRevolution)} counts per revolution, ${absolute ? "absolute" : "incremental"}'
      + (hasIndex ? " with index" : ""),
      "aluminium 6061");
    this.countsPerRevolution = countsPerRevolution;
    this.absolute = absolute;
    this.hasIndex = hasIndex;
    this.bodyDiameter = bodyDiameter;
    this.bodyLength = bodyLength;
    this.boreDiameter = bore;
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
  }

  static final recipeTypeCache = new machinekit.cache.Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> new ComponentType("machinekit.motion.shaft-encoder",
      [
        ComponentRecipeSupport.scalar("countsPerRevolution", 4096),
        ComponentRecipeSupport.flag("absolute", false),
        ComponentRecipeSupport.flag("index", true),
        ComponentRecipeSupport.length("bodyDiameter", 38),
        ComponentRecipeSupport.length("bodyLength", 22),
        ComponentRecipeSupport.length("boreDiameter", 0.16 * 38)
      ],
      v -> new ShaftEncoder(v.number("countsPerRevolution"),
      v.boolean("absolute"),
      v.boolean("index"),
      v.number("bodyDiameter"),
      v.number("bodyLength"),
      Math.abs(v.number("boreDiameter") - 0.16 * v.number("bodyDiameter")) < 1e-9 ? 0.0 : v.number("boreDiameter")),
      true).procured(_ -> Buy(null, null, null)).requiring(v -> [
        machinekit.component.Procurement.ProcurementCodec.requirement("resolution", "count/rev",
          v.number("countsPerRevolution")),
        machinekit.component.Procurement.ProcurementCodec.choice("absolute", v.boolean("absolute") ? "true" : "false"),
        machinekit.component.Procurement.ProcurementCodec.choice("index", v.boolean("index") ? "true" : "false"),
        machinekit.component.Procurement.ProcurementCodec.requirement("bodyDiameter", "mm", null, null,
          v.number("bodyDiameter")),
        machinekit.component.Procurement.ProcurementCodec.requirement("bodyLength", "mm", null, null,
          v.number("bodyLength")),
        machinekit.component.Procurement.ProcurementCodec.requirement("boreDiameter", "mm", null, null,
          v.number("boreDiameter"))
      ]));
  }

  override public function componentType():Null<ComponentType> return isExactly(ShaftEncoder) ? recipeType() : null;

  override public function values():machinekit.component.ComponentValues return new machinekit.component.ComponentValues()
    .setNumber("countsPerRevolution",
    countsPerRevolution).setBoolean("absolute",
    absolute).setBoolean("index",
    hasIndex).setNumber("bodyDiameter",
    bodyDiameter).setNumber("bodyLength",
    bodyLength).setNumber("boreDiameter",
    boreDiameter).setToken("material",
    materialSpec());

  public function encoder(id:String, joint:String):AssemblyEncoder {
    var kind = absolute ? "absolute" : "incremental";
    return hasIndex ? {
      id: id,
      joint: joint,
      kind: kind,
      counts: countsPerRevolution,
      index: true
    } : {
      id: id,
      joint: joint,
      kind: kind,
      counts: countsPerRevolution
    };
  }

  override public function hasGeometry():Bool return true;

  /**
   * The envelope is the housing cylinder. The preview has a clamping flange at the mount, the housing, a rear
   * cover and the hollow bore it rides the shaft on.
   */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    var d = bodyDiameter, l = bodyLength, flange = Math.min(2.5, l * 0.15), cover = Math.min(3, l * 0.15);
    if (detail == Envelope) return RingParts.annulus(b, d, 0, l);
    return RoundHousing.record(b, [
      new HousingStep(z0: 0, z1: flange, diameter: d),
      new HousingStep(z0: flange, z1: l - cover, diameter: d * 0.94),
      new HousingStep(z0: l - cover, z1: l, diameter: d * 0.88)
    ], boreDiameter, 0, 3, d * 0.82, Math.max(2, d * 0.07));
  }

  /** Its mass is that of the plain housing cylinder (the drawn flange, cover and bore do not set it). */
  override public function massGeometry():Null<Part>
    return machinekit.component.PartRecordings.evaluate(b -> RingParts.annulus(b, bodyDiameter, 0, bodyLength));
}
