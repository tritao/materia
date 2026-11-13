package machinekit.motion;

import materia.assembly.AssemblyFrames;
import cadkit.modeling.Part;
import machinekit.component.ComponentDetail;
import machinekit.component.ConnectorRole;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyDefinition.AssemblyEncoder;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;

/**
 * A linear scale laid along a rail, read by a head on the carriage: `countsPerMillimetre` counts a
 * millimetre of the carriage's travel, with a reference mark at the joint's zero when it has an index.
 * It is a load-side encoder: it sees where the carriage is, whatever the drive stretches or lost.
 * The strip is 10 mm by 2 mm, an assumption. CAD frame: along +Z from z=0 to `length`, like a linear
 * rail. Connectors: `axis` and `mount` at the start of the strip.
 */
class LinearScale extends MachineComponent implements EncoderPart {
  public final countsPerMillimetre:Float;
  public final length:Float;
  public final absolute:Bool;
  public final hasIndex:Bool;
  static inline var WIDTH = 10.0;
  static inline var THICKNESS = 2.0;

  public function new(length:Float, countsPerMillimetre:Float, absolute:Bool = false, hasIndex:Bool = true) {
    if (!(length > 0) || !Math.isFinite(length)) throw "Linear scale needs a positive length";
    if (!(countsPerMillimetre > 0)
      || !Math.isFinite(countsPerMillimetre)) throw "Linear scale needs a positive resolution";
    super(
      'SCALE-${Dimension.format(countsPerMillimetre)}${absolute ? "A" : "I"}${hasIndex ? "Z" : ""}-${Dimension.format(length)}',
      'Linear scale, ${Dimension.format(countsPerMillimetre)} counts per mm, ${Dimension.format(length)} mm, ${absolute ? "absolute" : "incremental"}'
      + (hasIndex ? " with reference mark" : ""),
      "aluminium 6061"
    );
    if (Std.isExactType(this, LinearScale)) addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    this.length = length;
    this.countsPerMillimetre = countsPerMillimetre;
    this.absolute = absolute;
    this.hasIndex = hasIndex;
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
  }

  static final recipeTypeCache = new machinekit.cache.Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> new ComponentType(
      "machinekit.motion.linear-scale",
      [
        ComponentRecipeSupport.length("length", 300),
        ComponentRecipeSupport.scalar("countsPerMillimetre", 200),
        ComponentRecipeSupport.flag("absolute", false),
        ComponentRecipeSupport.flag("index", true)
      ],
      v -> new LinearScale(
        v.number("length"),
        v.number("countsPerMillimetre"),
        v.boolean("absolute"),
        v.boolean("index")
      ),
      true
    ).procured(_ -> Buy(null, null, null)).requiring(v -> [
      machinekit.component.Procurement.ProcurementCodec.requirement("length", "mm", null, null, v.number("length")),
      machinekit.component.Procurement.ProcurementCodec.requirement("resolution", "count/mm", v.number("countsPerMillimetre")),
      machinekit.component.Procurement.ProcurementCodec.choice("absolute", v.boolean("absolute") ? "true" : "false"),
      machinekit.component.Procurement.ProcurementCodec.choice("index", v.boolean("index") ? "true" : "false")
    ]));
  }

  override public function componentType():Null<ComponentType> return Std.isExactType(this,
    LinearScale) ? recipeType() : null;

  override public function values():machinekit
    .component.ComponentValues return new machinekit.component.ComponentValues().setNumber(
      "length",
      length
    ).setNumber(
      "countsPerMillimetre",
      countsPerMillimetre
    ).setBoolean(
      "absolute",
      absolute
    ).setBoolean(
      "index",
      hasIndex
    ).setToken(
      "material",
      materialSpec()
    );

  public function encoder(id:String, joint:String):AssemblyEncoder {
    var result:AssemblyEncoder = {
      id: id,
      joint: joint,
      kind: absolute ? "absolute" : "incremental",
      counts : countsPerMillimetre
    };
    if (hasIndex) result.index = true;
    return result;
  }

  override public function hasGeometry():Bool return true;

  /** The tape: chamfered top edges and a 4 mm graduation track recessed 0.1 mm along its middle. Envelope detail is its box, which also sets the mass. */
  /** The strip's section along +Z: chamfered edges and the shallow reading track in the top face; the envelope is the plain strip. */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder, detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    machinekit.component.PartRecordings.recipeInputs(this, b);
    if (detail == Envelope) return strip(b);
    var half = WIDTH / 2, thick = THICKNESS / 2, c = 0.4, track = 2.0, depth = 0.1;
    return b.label(new cadkit.parametric.recording.Outline(-half, -thick).line(half, -thick).line(half, thick - c).line(half - c, thick)
      .line(track, thick).line(track, thick - depth).to("track", -track, thick - depth).line(-track, thick).line(-half + c, thick).line(-half, thick - c)
      .close().extruded(b, ProfileRailShapes.sectionAt(0), length), "Strip");
  }
  override public function massGeometry():Null<Part> return machinekit.component.PartRecordings.evaluate(strip);

  function strip(b:cadkit.parametric.recording.DocumentBuilder):cadkit.parametric.Feature {
    var half = WIDTH / 2, thick = THICKNESS / 2;
    return b.label(b.boxBetween(-half, half, -thick, thick, 0, length), "Strip");
  }
}
