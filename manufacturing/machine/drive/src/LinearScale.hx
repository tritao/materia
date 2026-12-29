package materia.machine.motion;

import materia.assembly.AssemblyDefinition.AssemblyEncoder;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ConnectorRole;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/**
 * A linear scale laid along a rail, read by a head on the carriage: `countsPerMillimetre` counts a
 * millimetre of the carriage's travel, with a reference mark at the joint's zero when it has an index.
 * It is a load-side encoder: it sees where the carriage is, whatever the drive stretches or lost.
 * The strip is 10 mm by 2 mm, an assumption. CAD frame: along +Z from z=0 to `length`, like a linear
 * rail. Connectors: `axis` and `mount` at the start of the strip.
 */
class LinearScale extends MachineComponent implements EncoderPart {
  static inline final WIDTH = 10.0;
  static inline final THICKNESS = 2.0;

  public function new(public final length:Float, public final countsPerMillimetre:Float,
      public final absolute:Bool = false, public final hasIndex:Bool = true) {
    if (!(length > 0) || !Math.isFinite(length)) throw "Linear scale needs a positive length";
    if (!(countsPerMillimetre > 0)
      || !Math.isFinite(countsPerMillimetre)) {
      throw "Linear scale needs a positive resolution";
    }
    super('SCALE-${Dimension.format(countsPerMillimetre)}${absolute ? "A" : "I"}${hasIndex ? "Z" : ""}-${Dimension.format(length)}',
      'Linear scale, ${Dimension.format(countsPerMillimetre)} counts per mm, ${Dimension.format(length)} mm, ${absolute ? "absolute" : "incremental"}'
      + (hasIndex ? " with reference mark" : ""),
      "aluminium 6061");
    if (isExactly(LinearScale))
      addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
  }

  static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.motion.linear-scale",
      [
        ComponentRecipeSupport.length("length", 300),
        ComponentRecipeSupport.scalar("countsPerMillimetre", 200),
        ComponentRecipeSupport.flag("absolute", false),
        ComponentRecipeSupport.flag("index", true)
      ],
      v -> LinearScale(v.number("length"),
      v.number("countsPerMillimetre"),
      v.boolean("absolute"),
      v.boolean("index")),
      true).procured(_ -> Buy(null, null, null)).requiring(v -> [
        materia.machine.component.Procurement.ProcurementCodec.requirement("length", "mm", null, null,
          v.number("length")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("resolution", "count/mm",
          v.number("countsPerMillimetre")),
        materia.machine.component.Procurement.ProcurementCodec.choice("absolute",
          v.boolean("absolute") ? "true" : "false"),
        materia.machine.component.Procurement.ProcurementCodec.choice("index", v.boolean("index") ? "true" : "false")
      ]));
  }

  override public function componentType():Null<ComponentType> return isExactly(LinearScale) ? recipeType() : null;

  override public function values():materia.machine.component.ComponentValues return materia.machine
    .component.ComponentValues()
    .setNumber("length",
    length).setNumber("countsPerMillimetre",
    countsPerMillimetre).setBoolean("absolute",
    absolute).setBoolean("index",
    hasIndex).setToken("material",
    materialSpec());

  public function encoder(id:String, joint:String):AssemblyEncoder {
    final kind = absolute ? "absolute" : "incremental";
    return hasIndex ? {
      id: id,
      joint: joint,
      kind: kind,
      counts: countsPerMillimetre,
      index: true
    } : {
      id: id,
      joint: joint,
      kind: kind,
      counts: countsPerMillimetre
    };
  }

  override public function hasGeometry():Bool return true;

  /**
   * The tape: chamfered top edges and a 4 mm graduation track recessed 0.1 mm along its middle. Envelope detail is its box, which also sets the mass.
   * The strip's section along +Z: chamfered edges and the shallow reading track in the top face; the envelope is the plain strip.
   */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    if (detail == Envelope) return strip(b);
    final half = WIDTH / 2;
    final thick = THICKNESS / 2;
    final c = 0.4;
    final track = 2.0;
    final depth = 0.1;
    return b.label(materia.cad.parametric.recording.Outline(-half, -thick).line(half, -thick).line(half,
      thick - c).line(half - c, thick)
      .line(track, thick).line(track, thick - depth).to("track", -track, thick - depth).line(-track,
      thick).line(-half + c, thick).line(-half, thick - c)
      .close().extruded(b, ProfileRailShapes.sectionAt(0), length), "Strip");
  }
  override public function massGeometry():Null<Part> return materia.machine.component.PartRecordings.evaluate(strip);

  function strip(b:materia.cad.parametric.recording.DocumentBuilder):materia.cad.parametric.Feature {
    final half = WIDTH / 2;
    final thick = THICKNESS / 2;
    return b.label(b.boxBetween(-half, half, -thick, thick, 0, length), "Strip");
  }
}
