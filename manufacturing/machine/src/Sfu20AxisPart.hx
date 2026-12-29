package materia.machine.assembly;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentNumberKey;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.component.MountingHoles;
import materia.machine.component.PartNumbers;
import std.thread.Once;

/** Fabricated base, risers, carriage and motor bracket for a standard purchased SFU20 stack. */
class Sfu20AxisPart extends MachineComponent {
  public final layout:Sfu20AxisLayout;
  static final recipe = Once<ComponentType>();
  public static function kinds():Array<String> return ["base", "riserLeft", "riserRight", "carriage", "motorBracket"];
  public function new(public final kind:String = "base", ?layout:Sfu20AxisLayout) {
    if (layout == null) layout = Sfu20AxisLayout();
    if (!kinds().contains(kind)) throw "Unknown SFU20 fabrication";
    super(numberFor(kind, layout),
      "SFU20 axis " + kind,
      "aluminium 6061");
    this.layout = layout;
    addFacet(EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }
  static function numberFor(kind:String, layout:Sfu20AxisLayout):String {
    final key = "v1:" + ComponentNumberKey.encode(layout.screwLength) + ":"
      + ComponentNumberKey.encode(layout.railLength) + ":" + ComponentNumberKey.encode(layout.railSpacing);
    return PartNumbers.geometry("SFU20-AXIS", kind, key);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final l = layout;
    function box(w:Float, h:Float, len:Float, x:Float, y:Float, z:Float, label:String):materia.cad.parametric.Feature
      return b.label(b.boxBetween(x - w / 2, x + w / 2, y - h / 2, y + h / 2, z, z + len), label);
    var body:materia.cad.parametric.Feature;
    final tools:Array<materia.cad.parametric.Feature> = [];
    final labels:Array<String> = [];
    final holes:Array<materia.cad.parametric.HoleSpec> = [];
    function bore(radius:Float, y0:Float, y1:Float, x:Float, z:Float, label:String):Void {
      tools.push(b.cylinderAlong(Vector(x, 0, z), Vector.Y(), radius, y0, y1));
      labels.push(label);
    }
    function tap(size:String, depth:Float, x:Float, y:Float, z:Float, normal:Vector):Void
      holes.push(MountingHoles.tappedAt('tap${holes.length + 1}', size, depth, x, y, z, normal));
    switch kind {
      case "base":
        body = box(l.width(), 16, l.baseLength(), 0, -8, 6, "Base");
        for (z in [l.fixedCentreZ() - 7.5, l.fixedCentreZ() + 7.5, l.floatingCentreZ()]) {
          for (x in [-27.0, 27])
            tap("M6", 14, x, 0, z, Vector.Y());
        }
        for (x in [-38.0, 38]) tap("M6", 14, x, 0, 30, Vector.Y());
        for (side in [-1, 1]) {
          for (z in [150.0, 140 + l.railLength - 10]) {
            tap("M6", 14, side * (l.railSpacing / 2 + 16),
              0, z, Vector.Y());
          }
        }
      case "riserLeft", "riserRight":
        body = box(48, 20, l.railLength, 0, 10, 0, "Riser");
        final x = kind == "riserLeft" ? -16.0 : 16.0;
        for (k => z in [10.0, l.railLength - 10]) {
          bore(3.3, -0.1, 20.1, x, z, 'Riser bolt ${k + 1}');
          bore(5.5, 13.5, 20.1, x, z, 'Riser counterbore ${k + 1}');
        }
        for (z in l.railHoles()) tap("M5", 12, 0, 20, z, Vector.Y());
      case "carriage":
        body = box(l.width(), 14, 100, 0, 7, -50, "Carriage");
        for (x in [-24.0, 24]) {
          for (z in [-12.0, 12]) bore(3.3, -0.1, 14.1, x, z, 'Bracket bolt ${labels.length + 1}');
        }
        for (side in [-1, 1]) {
          for (x in [-16.0, 16]) {
            for (z in [-18.0, 18]) {
              bore(2.75, -0.1, 14.1, side * l.railSpacing / 2 + x, z, 'Block bolt ${labels.length + 1}');
              bore(4.75, 6, 14.1, side * l.railSpacing / 2 + x, z, 'Block counterbore ${labels.length + 1}');
            }
          }
        }
      case "motorBracket":
        body = b.label(b.unionAll([box(84, 65, 6, 0, 32.5, 0, "Plate"), box(100, 8, 40, 0, 4, 6, "Flange")]),
          "Bracket");
        tools.push(b.cylinderZ(19.1, -0.1, 6.1, 0, 28));
        labels.push("Motor pilot");
        for (x in [-23.57, 23.57]) {
          for (y in [-23.57, 23.57]) tap("M4", 6, x, 28 + y, 0, Vector.Z().scale(-1));
        }
        for (x in [-38.0, 38]) bore(3.3, -0.1, 8.1, x, 30, 'Flange bolt ${labels.length}');
      default:
        throw "Unknown SFU20 fabrication";
    }
    final result = tools.length == 0 ? body : b.label(b.cutAll(body, tools, labels), "Bores");
    return holes.length == 0 ? result : b.label(b.holes(result, holes), "Tapped holes");
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.assembly.sfu20-axis-part",
      [
        P.choice("kind", kinds(), "base"),
        P.length("travel", 300),
        P.length("screwLength", 600),
        P.length("railLength", 450),
        P.length("railSpacing", 180)
      ],
      v -> Sfu20AxisPart(v.token("kind"),
      Sfu20AxisLayout(v.number("travel"),
      v.number("screwLength"),
      v.number("railLength"),
      v.number("railSpacing"))),
      true,
      {bomExcludedInputs: ["travel"]}).numbered(v -> numberFor(v.token("kind"), Sfu20AxisLayout(v.number("travel"),
      v.number("screwLength"), v.number("railLength"), v.number("railSpacing"))))
      .procured(_ -> Make("CNC machining")));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setToken("kind",
    kind).setNumber("travel",
    layout.travel).setNumber("screwLength",
    layout.screwLength).setNumber("railLength",
    layout.railLength).setNumber("railSpacing",
    layout.railSpacing).setToken("material",
    materialSpec());
}
