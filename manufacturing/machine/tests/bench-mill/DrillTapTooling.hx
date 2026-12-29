import ReferenceHousing.HousingFeature;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.parametric.recording.Outline;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.material.ValueBasis;
import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.CutterSegment;
import materia.toolpath.tool.CutterZone;

/** What a tool's cutting end is, for its shape and how it cuts. Angles are included angles in degrees. */
enum DrillTapCutter {
  EndMill;
  Ball;
  Spot(angle:Float);
  Drill(pointAngle:Float);
  /** A drill whose countersink of `sinkDiameter` starts `sinkFromTip` mm up the body. */
  CountersinkDrill(pointAngle:Float, sinkDiameter:Float, sinkFromTip:Float);
  /** A form tap; it displaces rather than cuts, so its cutting shape is the hole it enters, `core` across. */
  FormTap(pitch:Float, core:Float);
  /** A preset single-point boring bar: its diameter is the bore it finishes. */
  BoringBar;
  Probe;
}

/** Geometric and catalogue specification of one BT30 tool assembly. */
typedef DrillTapToolSpec = {
  var id:String;
  var label:String;
  var cutter:DrillTapCutter;
  var diameter:Float;
  var holder:String;
  var holderDiameter:Float;
  var length:Float;
  var stickout:Float;
}

/** One BT30 tool assembly. `length` runs from the gauge line to the tip; the cutter stands `stickout` out of a holder
 * nose of `holderDiameter`, and above the nose the holder is treated as that cylinder up to the gauge line.
 */
class DrillTapTool {
  public final id:String;
  public final label:String;
  public final cutter:DrillTapCutter;
  public final diameter:Float;
  public final holder:String;
  public final holderDiameter:Float;
  public final length:Float;
  public final stickout:Float;

  public function new(spec:DrillTapToolSpec, public final basis:ValueBasis, public final source:String) {
    id = spec.id;
    label = spec.label;
    cutter = spec.cutter;
    diameter = spec.diameter;
    holder = spec.holder;
    holderDiameter = spec.holderDiameter;
    length = spec.length;
    stickout = spec.stickout;
    if (!(diameter > 0) || !(holderDiameter > 0) || !(stickout > 0) || !(length > stickout))
      throw 'Tool $id needs a positive cutter inside its gauge length';
  }

  /** The widest the cutting end reaches across, mm: its countersink, or a form tap's core. */
  public function cuttingDiameter():Float
    return switch cutter {
      case CountersinkDrill(_, sink, _): sink;
      case FormTap(_, core): core;
      case _: diameter;
    };

  /** Its shape from the tip, metres: the cutting end over the stickout, then the holder up to the gauge line. */
  public function profile():CutterProfile {
    final m = 0.001;
    final r = diameter / 2 * m;
    final top = stickout * m;
    final h = holderDiameter / 2 * m;
    function cone(radius:Float, angle:Float):Float return radius / Math.tan(angle / 2 * Math.PI / 180);
    final segments:Array<CutterSegment> = switch cutter {
      case EndMill, BoringBar, Probe: [Line(0, 0, r, 0, Cutting), Line(r, 0, r, top, Cutting)];
      case Ball: [Arc(0, r, 0, 0, r, r, Cutting), Line(r, r, r, top, Cutting)];
      case Spot(angle): [Line(0, 0, r, cone(r, angle), Cutting), Line(r, cone(r, angle), r, top, Cutting)];
      case Drill(point): [Line(0, 0, r, cone(r, point), Cutting), Line(r, cone(r, point), r, top, Cutting)];
      case CountersinkDrill(point, sink, from):
        final s = sink / 2 * m;
        final start = from * m;
        [
          Line(0, 0, r, cone(r, point), Cutting),
          Line(r, cone(r, point), r, start, Cutting),
          Line(r, start, s, start + (s - r), Cutting),
          Line(s, start + (s - r), s, top, Cutting)
        ];
      case FormTap(_, core):
        final c = core / 2 * m;
        [Line(0, 0, c, 0, Cutting), Line(c, 0, c, top, Cutting)];
    };
    final edge = switch segments[segments.length - 1] {
      case Line(_, _, r1, _, _): r1;
      case Arc(_, _, _, _, r1, _, _): r1;
    };
    if (Math.abs(edge - h) > 1e-12) segments.push(Line(edge, top, h, top, Holder));
    segments.push(Line(h, top, h, length * m, Holder));
    return CutterProfile(segments);
  }
}

/** The DT0 tool list as BT30 assemblies, and which tools cut each kind of housing feature (DRILL_TAP_PLAN.md DT2).
 * Holder gauge lengths are catalogue-class BT30 sizes; stickouts are the shortest that reach the DT0 depths.
 */
class DrillTapTooling {
  static inline final HOLDERS = "Catalogue-class BT30 holder gauge length; confirm with the selected holder supplier.";

  public final tools:Array<DrillTapTool>;

  public function new() {
    tools = [
      tool({
        id: "T01",
        label: "Ø50 face mill",
        cutter: EndMill,
        diameter: 50,
        holder: "BT30-FMB22-45 arbor",
        holderDiameter: 50,
        length: 85,
        stickout: 40
      }),
      tool({
        id: "T02",
        label: "Ø16 roughing end mill, long",
        cutter: EndMill,
        diameter: 16,
        holder: "BT30-SF16-70 shrink",
        holderDiameter: 32,
        length: 140,
        stickout: 70
      }),
      // The finisher takes every bore wall the rougher leaves, the bearing shoulder 60 mm down included: a longer holder.
      tool({
        id: "T03",
        label: "Ø16 finishing end mill",
        cutter: EndMill,
        diameter: 16,
        holder: "BT30-SF16-85 shrink",
        holderDiameter: 32,
        length: 140,
        stickout: 55
      }),
      tool({
        id: "T04",
        label: "Ø8 finishing end mill",
        cutter: EndMill,
        diameter: 8,
        holder: "BT30-SF08-70 shrink",
        holderDiameter: 21,
        length: 100,
        stickout: 30
      }),
      // Long neck: the holder stays above the socket face while the ball works the drum–stem junction from the socket index.
      tool({
        id: "T05",
        label: "Ø6 ball end mill, 50 mm neck",
        cutter: Ball,
        diameter: 6,
        holder: "BT30-SF06-70 shrink",
        holderDiameter: 21,
        length: 120,
        stickout: 50
      }),
      tool({
        id: "T06",
        label: "Ø6 90° spot and chamfer",
        cutter: Spot(90),
        diameter: 6,
        holder: "BT30-ER16-70 collet",
        holderDiameter: 28,
        length: 95,
        stickout: 25
      }),
      tool({
        id: "T07",
        label: "Ø2.8 drill, M3 form-tap size",
        cutter: Drill(118),
        diameter: 2.8,
        holder: "BT30-ER16-70 collet",
        holderDiameter: 28,
        length: 100,
        stickout: 30
      }),
      tool({
        id: "T08",
        label: "Ø3.3 drill",
        cutter: Drill(118),
        diameter: 3.3,
        holder: "BT30-ER16-70 collet",
        holderDiameter: 28,
        length: 100,
        stickout: 30
      }),
      tool({
        id: "T09",
        label: "Ø3.4 drill with 90° countersink",
        cutter: CountersinkDrill(118, 6.6, 7),
        diameter: 3.4,
        holder: "BT30-ER16-70 collet",
        holderDiameter: 28,
        length: 100,
        stickout: 30
      }),
      tool({
        id: "T10",
        label: "Ø5.8 counterbore",
        cutter: EndMill,
        diameter: 5.8,
        holder: "BT30-ER16-70 collet",
        holderDiameter: 28,
        length: 95,
        stickout: 25
      }),
      tool({
        id: "T11",
        label: "M3 form tap, rigid",
        cutter: FormTap(0.5, 2.8),
        diameter: 3,
        holder: "BT30-ER16-70 synchronised tapping",
        holderDiameter: 28,
        length: 105,
        stickout: 35
      }),
      // One preset bar per precision bore: a tended cell cannot reset a boring head between bores.
      tool({
        id: "T12",
        label: "Fine-boring bar Ø66, preset",
        cutter: BoringBar,
        diameter: 66,
        holder: "BT30 fine-boring shank and head",
        holderDiameter: 50,
        length: 150,
        stickout: 65
      }),
      tool({
        id: "T13",
        label: "Spindle probe",
        cutter: Probe,
        diameter: 6,
        holder: "BT30 probe shank",
        holderDiameter: 40,
        length: 125,
        stickout: 50
      }),
      tool({
        id: "T14",
        label: "Fine-boring bar Ø58, preset",
        cutter: BoringBar,
        diameter: 58,
        holder: "BT30 fine-boring shank and head",
        holderDiameter: 50,
        length: 150,
        stickout: 65
      }),
      tool({
        id: "T15",
        label: "Fine-boring bar Ø50, preset",
        cutter: BoringBar,
        diameter: 50,
        holder: "BT30 fine-boring shank and head",
        holderDiameter: 50,
        length: 150,
        stickout: 65
      }),
      tool({
        id: "T16",
        label: "Fine-boring bar Ø42, preset",
        cutter: BoringBar,
        diameter: 42,
        holder: "BT30 fine-boring shank and head",
        holderDiameter: 50,
        length: 150,
        stickout: 65
      })
    ];
  }

  static function tool(spec:DrillTapToolSpec):DrillTapTool
    return DrillTapTool(spec, Assumed, HOLDERS);

  public function get(id:String):DrillTapTool {
    for (tool in tools) {
      if (tool.id == id) return tool;
    }
    throw 'Unknown drill-tap tool $id';
  }

  public function longest():DrillTapTool {
    var best = tools[0];
    for (tool in tools) {
      if (tool.length > best.length) best = tool;
    }
    return best;
  }

  public static function isBoringBar(tool:DrillTapTool):Bool
    return switch tool.cutter {
      case BoringBar: true;
      case _: false;
    };

  /** The preset boring bar that finishes `feature`'s bore. */
  public function boringBar(feature:HousingFeature):DrillTapTool {
    for (tool in tools) {
      if (isBoringBar(tool) && Math.abs(tool.diameter - feature.diameter()) < 1e-9) return tool;
    }
    throw 'No boring bar for ${feature.id} (Ø${feature.diameter()})';
  }

  /** Tools that cut `feature`, in cutting order. */
  public function toolsFor(feature:HousingFeature):Array<DrillTapTool> {
    final ids = switch feature.kind {
      case "face": ["T01"];
      // The rougher leaves an allowance; the finisher takes it off every wall it reaches, the boring head the H7/K6 sizes.
      case "bore", "pocket": ["T02", "T03"];
      case "precision-bore": ["T02", "T03", boringBar(feature).id];
      case "contour": ["T03"];
      // The finisher takes the tabs down; the ball finishes their blend into the drum, and the drum–stem junction.
      case "tab removal": ["T03", "T05"];
      case "blend": ["T05"];
      case "hole": ["T04"];
      case "form-tap M3": ["T06", "T07", "T11"];
      case "counterbored hole": ["T06", "T08", "T10"];
      case "countersunk hole": ["T06", "T09"];
      default: throw 'No tools for ${feature.kind}';
    };
    return [for (id in ids) get(id)];
  }
}

/** A BT30 tool assembly as one envelope, gauge line at Z=0: pull stud and taper above, V-flange just below, the holder
 * body down to its nose and the cutter to the tip (`DrillTapTool` dimensions). */
class DrillTapToolPart extends MachineComponent {
  /** BT30 taper at the gauge line, Ø31.75. */
  public static inline final TAPER_RADIUS:Float = 15.875;

  static var recipe:Null<ComponentType>;

  public static function parameters():Array<ComponentParameter> {
    return [
      P.text("tool", "T01"),
      P.length("diameter", 16),
      P.length("holderDiameter", 32),
      P.length("length", 125),
      P.length("stickout", 55)
    ];
  }

  public static function recipeType():ComponentType {
    if (recipe == null) {
      recipe = ComponentType("machinekit.example.drill-tap-tool", parameters(),
        v -> DrillTapToolPart(v))
        .numbered(v -> "DRILL-TAP-TOOL-" + v.token("tool"));
    }
    return recipe;
  }

  public static function of(tool:DrillTapTool):DrillTapToolPart
    return DrillTapToolPart(ComponentValues().setToken("tool", tool.id).setNumber("diameter", tool.diameter)
      .setNumber("holderDiameter", tool.holderDiameter).setNumber("length", tool.length).setNumber("stickout",
      tool.stickout));

  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    super("DRILL-TAP-TOOL-" + v.token("tool"), "BT30 tool assembly " + v.token("tool") + " — catalogue-class envelope",
      "steel", false, v);
    addConnector("gauge", Mount, materia.assembly.AssemblyFrames.identity());
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final length = parameterNumber("length");
    final nose = length - parameterNumber("stickout");
    final taper = Outline(0, 0).to("gauge-face", TAPER_RADIUS, 0).to("taper", 10.042, 40).to("small-end", 0, 40)
      .close("axis").turned(b);
    return b.label(b.unionAll([
      b.label(b.cylinderZ(5.4, 39, 55), "Pull stud"),
      b.label(taper, "Taper"),
      b.label(b.cylinderZ(23, -10, 0), "V-flange"),
      b.label(b.cylinderZ(parameterNumber("holderDiameter") / 2, -nose, -9), "Holder"),
      b.label(b.cylinderZ(parameterNumber("diameter") / 2, -length, -nose + 1), "Cutter")
    ]), "Tool assembly");
  }
}
