import ReferenceHousing.HousingFeature;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import cadkit.parametric.recording.Outline;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentParameter;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import materialkit.ValueBasis;
import toolpathkit.tool.CutterProfile;
import toolpathkit.tool.CutterSegment;
import toolpathkit.tool.CutterZone;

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
  public final basis:ValueBasis;
  public final source:String;

  public function new(id:String, label:String, cutter:DrillTapCutter, diameter:Float, holder:String,
      holderDiameter:Float, length:Float,
      stickout:Float, basis:ValueBasis, source:String) {
    if (!(diameter > 0) || !(holderDiameter > 0) || !(stickout > 0) || !(length > stickout))
      throw 'Tool $id needs a positive cutter inside its gauge length';
    this.id = id;
    this.label = label;
    this.cutter = cutter;
    this.diameter = diameter;
    this.holder = holder;
    this.holderDiameter = holderDiameter;
    this.length = length;
    this.stickout = stickout;
    this.basis = basis;
    this.source = source;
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
    var m = 0.001, r = diameter / 2 * m, top = stickout * m, h = holderDiameter / 2 * m;
    function cone(radius:Float, angle:Float):Float return radius / Math.tan(angle / 2 * Math.PI / 180);
    var segments:Array<CutterSegment> = switch cutter {
      case EndMill, BoringBar, Probe: [Line(0, 0, r, 0, Cutting), Line(r, 0, r, top, Cutting)];
      case Ball: [Arc(0, r, 0, 0, r, r, Cutting), Line(r, r, r, top, Cutting)];
      case Spot(angle): [Line(0, 0, r, cone(r, angle), Cutting), Line(r, cone(r, angle), r, top, Cutting)];
      case Drill(point): [Line(0, 0, r, cone(r, point), Cutting), Line(r, cone(r, point), r, top, Cutting)];
      case CountersinkDrill(point, sink, from):
        var s = sink / 2 * m, start = from * m;
        [
          Line(0, 0, r, cone(r, point), Cutting),
          Line(r, cone(r, point), r, start, Cutting),
          Line(r, start, s, start + (s - r), Cutting),
          Line(s, start + (s - r), s, top, Cutting)
        ];
      case FormTap(_, core):
        var c = core / 2 * m;
        [Line(0, 0, c, 0, Cutting), Line(c, 0, c, top, Cutting)];
    };
    var edge = switch segments[segments.length - 1] {
      case Line(_, _, r1, _, _): r1;
      case Arc(_, _, _, _, r1, _, _): r1;
    };
    if (Math.abs(edge - h) > 1e-12) segments.push(Line(edge, top, h, top, Holder));
    segments.push(Line(h, top, h, length * m, Holder));
    return new CutterProfile(segments);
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
      tool("T01", "Ø50 face mill", EndMill, 50, "BT30-FMB22-45 arbor", 50, 85, 40),
      tool("T02", "Ø16 roughing end mill, long", EndMill, 16, "BT30-SF16-70 shrink", 32, 140, 70),
      // The finisher takes every bore wall the rougher leaves, the bearing shoulder 60 mm down included: a longer holder.
      tool("T03", "Ø16 finishing end mill", EndMill, 16, "BT30-SF16-85 shrink", 32, 140, 55),
      tool("T04", "Ø8 finishing end mill", EndMill, 8, "BT30-SF08-70 shrink", 21, 100, 30),
      // Long neck: the holder stays above the socket face while the ball works the drum–stem junction from the socket index.
      tool("T05", "Ø6 ball end mill, 50 mm neck", Ball, 6, "BT30-SF06-70 shrink", 21, 120, 50),
      tool("T06", "Ø6 90° spot and chamfer", Spot(90), 6, "BT30-ER16-70 collet", 28, 95, 25),
      tool("T07", "Ø2.8 drill, M3 form-tap size", Drill(118), 2.8, "BT30-ER16-70 collet", 28, 100, 30),
      tool("T08", "Ø3.3 drill", Drill(118), 3.3, "BT30-ER16-70 collet", 28, 100, 30),
      tool("T09", "Ø3.4 drill with 90° countersink", CountersinkDrill(118, 6.6, 7), 3.4, "BT30-ER16-70 collet", 28, 100,
        30),
      tool("T10", "Ø5.8 counterbore", EndMill, 5.8, "BT30-ER16-70 collet", 28, 95, 25),
      tool("T11", "M3 form tap, rigid", FormTap(0.5, 2.8), 3, "BT30-ER16-70 synchronised tapping", 28, 105, 35),
      // One preset bar per precision bore: a tended cell cannot reset a boring head between bores.
      tool("T12", "Fine-boring bar Ø66, preset", BoringBar, 66, "BT30 fine-boring shank and head", 50, 150, 65),
      tool("T13", "Spindle probe", Probe, 6, "BT30 probe shank", 40, 125, 50),
      tool("T14", "Fine-boring bar Ø58, preset", BoringBar, 58, "BT30 fine-boring shank and head", 50, 150, 65),
      tool("T15", "Fine-boring bar Ø50, preset", BoringBar, 50, "BT30 fine-boring shank and head", 50, 150, 65),
      tool("T16", "Fine-boring bar Ø42, preset", BoringBar, 42, "BT30 fine-boring shank and head", 50, 150, 65)
    ];
  }

  static function tool(id:String, label:String, cutter:DrillTapCutter, diameter:Float, holder:String,
      holderDiameter:Float, length:Float,
      stickout:Float):DrillTapTool
    return new DrillTapTool(id, label, cutter, diameter, holder, holderDiameter, length, stickout, Assumed, HOLDERS);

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
    var ids = switch feature.kind {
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
      recipe = new ComponentType("machinekit.example.drill-tap-tool", parameters(),
        v -> new DrillTapToolPart(v))
        .numbered(v -> "DRILL-TAP-TOOL-" + v.token("tool"));
    }
    return recipe;
  }

  public static function of(tool:DrillTapTool):DrillTapToolPart
    return new DrillTapToolPart(new ComponentValues().setToken("tool", tool.id).setNumber("diameter", tool.diameter)
      .setNumber("holderDiameter", tool.holderDiameter).setNumber("length", tool.length).setNumber("stickout",
      tool.stickout));

  public function new(?overrides:ComponentValues) {
    var v = P.resolve(parameters(), overrides);
    super("DRILL-TAP-TOOL-" + v.token("tool"), "BT30 tool assembly " + v.token("tool") + " — catalogue-class envelope",
      "steel", false, v);
    addConnector("gauge", Mount, materia.assembly.AssemblyFrames.identity());
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var length = parameterNumber("length"), nose = length - parameterNumber("stickout");
    var taper = new Outline(0, 0).to("gauge-face", TAPER_RADIUS, 0).to("taper", 10.042, 40).to("small-end", 0, 40)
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
