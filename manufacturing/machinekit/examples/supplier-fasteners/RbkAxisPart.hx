import cadkit.modeling.Vector;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import machinekit.motion.BallScrew;
import machinekit.motion.SfuNut;
import machinekit.standard.SocketHeadCapScrew;
import materia.assembly.AssemblyFrames as F;

/** Fabricated parts for the worked 200 mm axis. X across, Y up, Z travel. */
class RbkAxisPart extends MachineComponent {
  public static inline final RISER_BOLT_OFFSET:Float = 14;
  public static function riserBoltSeat():Float return 37 - SocketHeadCapScrew.catalog().get("M6").counterboreDepth;
  public final kind:String;
  public final revision:String;
  static var recipe:Null<ComponentType>;
  public static function kinds():Array<String> return ["base", "riserLeft", "riserRight", "nutBracket", "carriage"];
  public function new(kind:String = "base", revision:String = "v2-tapped") {
    if (!kinds().contains(kind)) throw "Unknown axis fabrication part";
    if (revision != "v1-clearance" && revision != "v2-tapped") throw "Unknown fabrication revision";
    super("RBK-SFU1605-STUDY-" + kind + (revision == "v1-clearance" ? "" : "-v2-tapped"),
      "Worked axis " + kind,
      "aluminium 6061");
    this.kind = kind;
    this.revision = revision;
    addFacet(new machinekit.component.ProcurementIntent(Make("CNC machining")));
    addConnector("base", Mount, F.identity());
    switch kind {
      case "base":
        addConnector("rbk", Mount, F.identity());
        addConnector("floating", Mount, F.translation(0, 0, 433.5));
        addConnector("riserLeft", Mount, F.translation(-67, 0, 100));
        addConnector("riserRight", Mount, F.translation(67, 0, 100));
        // Reference CAD spacer end; standard 54 mm screw end remains unchanged.
        addConnector("screwSeat", Axis, F.axial(0, 25, 94.5));
        addConnector("travel", Axis, F.axial(0, 0, 140));
      case "riserLeft", "riserRight":
        addConnector("rail", Mount, F.translation(0, 37, 0));
      case "nutBracket":
        addConnector("slide", Axis, F.axial(0, 0, 0));
        addConnector("nut", Mount, F.axial(0, 25, 10));
        addConnector("plate", Mount, F.translation(0, 65, 0));
      case "carriage":
        addConnector("guideLeft", Mount, F.translation(-67, 0, 0));
        addConnector("guideRight", Mount, F.translation(67, 0, 0));
      default:
    }
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    function box(w:Float, h:Float, l:Float, x:Float, y:Float, z:Float, label:String):cadkit.parametric.Feature
      return b.label(b.boxBetween(x - w / 2, x + w / 2, y - h / 2, y + h / 2, z, z + l), label);
    var tappedRevision = revision == "v2-tapped";
    var body:cadkit.parametric.Feature;
    var tools:Array<cadkit.parametric.Feature> = [],
      labels:Array<String> = [],
      holes:Array<cadkit.parametric.HoleSpec> = [];
    function bore(radius:Float, y0:Float, y1:Float, x:Float, z:Float, label:String):Void {
      tools.push(b.cylinderAlong(new Vector(x, 0, z), Vector.Y(), radius, y0, y1));
      labels.push(label);
    }
    function tapped(size:String, depth:Float, x:Float, y:Float, z:Float, alongY:Bool = true):Void
      holes.push(machinekit.component.MountingHoles.tappedAt('tap${holes.length + 1}', size, depth, x, y, z,
        alongY ? Vector.Y() : Vector.Z()));
    switch kind {
      case "base":
        body = box(200, 12, 442, 0, -6, 13, "Base");
        for (z in [40.0, 70, 83]) for (x in [-23.0, 23]) if (tappedRevision) tapped("M6", 12, x, 0, z) else bore(3.35,
          -12.1, 0.1, x, z, 'Bearing bolt ${labels.length + 1}');
        for (x in [-23.0, 23]) if (tappedRevision) tapped("M6", 12, x, 0, 433.5) else bore(3.15, -12.1, 0.1, x, 433.5,
          'Floating bolt ${labels.length + 1}');
        var outer = 67 + (tappedRevision ? RISER_BOLT_OFFSET : 16);
        for (x in [-outer, outer]) for (z in [110.0, 390]) if (tappedRevision) tapped("M6", 12, x, 0, z) else bore(3.3,
          -12.1, 0.1, x, z, 'Riser bolt ${labels.length + 1}');
      case "riserLeft", "riserRight":
        body = box(44, 37, 300, 0, 18.5, 0, "Riser");
        var offset = tappedRevision ? RISER_BOLT_OFFSET : 16.0;
        var x = kind == "riserLeft" ? -offset : offset;
        for (k => z in [10.0, 290]) {
          bore(3.3, -0.1, 37.1, x, z, 'Riser bolt ${k + 1}');
          if (tappedRevision) {
            bore(SocketHeadCapScrew.catalog().get("M6").counterboreDiameter / 2, riserBoltSeat(),
              37.1, x, z, 'Riser counterbore ${k + 1}');
          }
        }
        for (z in [20.0, 80, 140, 200, 260]) if (tappedRevision) tapped("M4", 12, 0, 37, z) else bore(1.65, 25, 37.1, 0,
          z, 'Rail hole ${labels.length + 1}');
      case "nutBracket":
        body = b.label(b.unionAll([box(84, 64, 10, 0, 33, 10, "Plate"), box(84, 10, 40, 0, 60, -20, "Flange")]),
          "Bracket");
        tools.push(b.cylinderZ(14.1, 9.9, 20.1, 0, 25));
        labels.push("Nut seat");
        for (p in new SfuNut("SFU1605", BallScrew.RACE_ROOT_DIAMETER).boltPattern()) if (tappedRevision) tapped("M5",
          10, p.x, 25 + p.y, 20, false) else {
          tools.push(b.cylinderZ(2.75, 9.9, 20.1, p.x, 25 + p.y));
          labels.push('Nut bolt ${labels.length}');
        }
        for (x in [-30.0, 30]) for (z in [-10.0, 10]) if (tappedRevision) tapped("M6", 10, x, 65, z) else bore(3.3,
          54.9, 65.1, x, z, 'Flange bolt ${labels.length + 1}');
      case "carriage":
        body = box(180, 10, 80, 0, 5, -40, "Carriage");
        for (x in [-30.0, 30]) {
          for (z in [-10.0, 10]) bore(3.3, -0.1, 10.1, x, z, 'Bracket bolt ${labels.length + 1}');
        }
        for (rail in [-67.0, 67]) {
          for (x in [-13.0, 13]) {
            for (z in [-13.0, 13]) {
              bore(2.25, -0.1, 10.1, rail + x, z, 'Block bolt ${labels.length + 1}');
              if (tappedRevision) bore(3.75, 7.5, 10.1, rail + x, z, 'Block counterbore ${labels.length + 1}');
            }
          }
        }
      default:
        throw "Unknown fabrication part";
    }
    var result = tools.length == 0 ? body : b.label(b.cutAll(body, tools, labels), "Bores");
    return holes.length == 0 ? result : b.label(b.holes(result, holes), "Tapped holes");
  }
  public static function recipeType():ComponentType {
    if (recipe == null) {
      recipe = new ComponentType("example.rbk-axis.fabricated-part",
        [P.choice("kind", kinds(), "base"), P.choice("revision", ["v1-clearance", "v2-tapped"], "v1-clearance")],
        v -> new RbkAxisPart(v.token("kind"), v.token("revision")),
        true);
    }
    return recipe;
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return new ComponentValues().setToken("kind",
    kind).setToken("revision",
    revision).setToken("material",
    materialSpec());
}
