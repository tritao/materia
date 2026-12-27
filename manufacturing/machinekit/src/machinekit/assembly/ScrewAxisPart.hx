package machinekit.assembly;

import cadkit.modeling.Vector;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentNumberKey;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.EngineeringMetadata;
import machinekit.component.MachineComponent;
import machinekit.component.MountingHoles;
import machinekit.component.PartNumbers;
import machinekit.standard.SocketHeadCapScrew;
import materia.assembly.AssemblyFrames as F;

/** Saveable fabrication for a checked ScrewAxisLayout. Legacy example recipes remain separate. */
class ScrewAxisPart extends MachineComponent {
  public static inline final RISER_BOLT_OFFSET:Float = 14;
  public static function riserBoltSeat():Float return 37 - SocketHeadCapScrew.catalog().get("M6").counterboreDepth;
  public final kind:String;
  public final revision:String;
  public final layout:ScrewAxisLayout;
  static final recipe = new machinekit.cache.Once<ComponentType>();
  public static function kinds():Array<String> return ["base", "riserLeft", "riserRight", "nutBracket", "carriage"];
  public function new(kind:String = "base", revision:String = "v2-tapped", ?layout:ScrewAxisLayout) {
    if (layout == null) layout = new ScrewAxisLayout();
    if (!kinds().contains(kind)) throw "Unknown axis fabrication part";
    if (revision != "v2-tapped") throw "Unknown fabrication revision";
    super(numberFor(kind, revision, layout),
      "Twin rail screw axis " + kind,
      "aluminium 6061");
    this.kind = kind;
    this.revision = revision;
    this.layout = layout;
    addFacet(new EngineeringMetadata(new ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("base", Mount, F.identity());
    switch kind {
      case "base":
        addConnector("rbk", Mount, F.identity());
        addConnector("floating", Mount, F.translation(0, 0, layout.floatingZ()));
        addConnector("riserLeft", Mount, F.translation(-layout.halfSpacing(), 0, 100));
        addConnector("riserRight", Mount, F.translation(layout.halfSpacing(), 0, 100));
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
        addConnector("guideLeft", Mount, F.translation(-layout.halfSpacing(), 0, 0));
        addConnector("guideRight", Mount, F.translation(layout.halfSpacing(), 0, 0));
      default:
    }
  }
  static function numberFor(kind:String, revision:String, layout:ScrewAxisLayout):String {
    var key = revision + ":" + ComponentNumberKey.encode(layout.screwLength) + ":"
      + ComponentNumberKey.encode(layout.railLength) + ":" + ComponentNumberKey.encode(layout.railSpacing);
    return PartNumbers.geometry("TWIN-RAIL-SCREW", kind, key);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    function box(w:Float, h:Float, l:Float, x:Float, y:Float, z:Float, label:String):cadkit.parametric.Feature
      return b.label(b.boxBetween(x - w / 2, x + w / 2, y - h / 2, y + h / 2, z, z + l), label);
    var body:cadkit.parametric.Feature,
      tools:Array<cadkit.parametric.Feature> = [],
      labels:Array<String> = [],
      holes:Array<cadkit.parametric.HoleSpec> = [];
    function bore(radius:Float, y0:Float, y1:Float, x:Float, z:Float, label:String):Void {
      tools.push(b.cylinderAlong(new Vector(x, 0, z), Vector.Y(), radius, y0, y1));
      labels.push(label);
    }
    function tapped(size:String, depth:Float, x:Float, y:Float, z:Float, alongY:Bool = true):Void
      holes.push(MountingHoles.tappedAt('tap${holes.length + 1}', size, depth, x, y, z,
        alongY ? Vector.Y() : Vector.Z()));
    switch kind {
      case "base":
        body = box(layout.baseWidth(), 12, layout.screwLength + 42, 0, -6, 13, "Base");
        for (z in [40.0, 70, 83]) {
          for (x in [-23.0, 23]) tapped("M6", 12, x, 0, z);
        }
        for (x in [-23.0, 23]) tapped("M6", 12, x, 0, layout.floatingZ());
        var outer = layout.halfSpacing() + RISER_BOLT_OFFSET;
        for (x in [-outer, outer]) {
          for (z in layout.riserBolts()) tapped("M6", 12, x, 0, z);
        }
      case "riserLeft", "riserRight":
        body = box(44, 37, layout.railLength, 0, 18.5, 0, "Riser");
        var x = kind == "riserLeft" ? -RISER_BOLT_OFFSET : RISER_BOLT_OFFSET;
        for (k => z in [10.0, layout.railLength - 10]) {
          bore(3.3, -0.1, 37.1, x, z, 'Riser bolt ${k + 1}');
          bore(SocketHeadCapScrew.catalog().get("M6").counterboreDiameter / 2, riserBoltSeat(), 37.1, x, z,
            'Riser counterbore ${k + 1}');
        }
        for (z in layout.railHoles) tapped("M4", 12, 0, 37, z);
      case "nutBracket":
        body = b.label(b.unionAll([box(84, 64, 10, 0, 33, 10, "Plate"), box(84, 10, 40, 0, 60, -20, "Flange")]),
          "Bracket");
        tools.push(b.cylinderZ(14.1, 9.9, 20.1, 0, 25));
        labels.push("Nut seat");
        for (a in [45, 90, 135, 225, 270, 315]) {
          tapped("M5", 10, 19 * Math.cos(a * Math.PI / 180),
            25 + 19 * Math.sin(a * Math.PI / 180), 20, false);
        }
        for (x in [-30.0, 30]) {
          for (z in [-10.0, 10]) tapped("M6", 10, x, 65, z);
        }
      case "carriage":
        body = box(layout.carriageWidth(), 10, 80, 0, 5, -40, "Carriage");
        for (x in [-30.0, 30]) {
          for (z in [-10.0, 10]) bore(3.3, -0.1, 10.1, x, z, 'Bracket bolt ${labels.length + 1}');
        }
        for (rail in [-layout.halfSpacing(), layout.halfSpacing()]) {
          for (x in [-13.0, 13]) {
            for (z in [-13.0, 13]) {
              bore(2.25, -0.1, 10.1, rail + x, z, 'Block bolt ${labels.length + 1}');
              bore(3.75, 7.5, 10.1, rail + x, z, 'Block counterbore ${labels.length + 1}');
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
    return recipe.get(() -> new ComponentType("machinekit.assembly.twin-rail-screw-part",
      [
        P.choice("kind", kinds(), "base"),
        P.choice("revision", ["v2-tapped"], "v2-tapped"),
        P.length("screwLength", 400),
        P.length("railLength", 300),
        P.length("railSpacing", 134),
        P.length("travel", 200)
      ],
      v -> new ScrewAxisPart(v.token("kind"),
      v.token("revision"),
      new ScrewAxisLayout(v.number("travel"),
      v.number("screwLength"),
      v.number("railLength"),
      v.number("railSpacing"))),
      true).numbered(v -> numberFor(v.token("kind"), v.token("revision"), new ScrewAxisLayout(v.number("travel"),
      v.number("screwLength"), v.number("railLength"), v.number("railSpacing"))))
      .procured(_ -> Make("CNC machining")));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return new ComponentValues().setToken("kind",
    kind).setToken("revision",
    revision).setToken("material",
    materialSpec()).setNumber("screwLength",
    layout.screwLength).setNumber("railLength",
    layout.railLength).setNumber("railSpacing",
    layout.railSpacing).setNumber("travel",
    layout.travel);
}
