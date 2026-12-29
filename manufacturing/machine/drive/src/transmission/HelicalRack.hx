package materia.machine.motion.transmission;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.AssumedCatalogComponent;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import std.thread.Once;

/** Assumed catalogue-class normal-module helical rack. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class HelicalRack extends AssumedCatalogComponent {
  /** Lies along its length (+Z) with its teeth (+Y) up. */
  override public function presentationView():Null<materia.machine.component.ComponentView> return materia.machine
    .component.ComponentView
    .lengthAlongZ();

  static final recipe = Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.length("normalModule", 1.5),
    P.count("teeth", 20),
    P.length("faceWidth", 20),
    P.quantity("helixAngle", Math.acos(3 * Math.PI / 10), "rad"),
    P.quantity("pressureAngle", 0.3490658504, "rad"),
    P.choice("hand", ["right", "left"], "left"),
    P.length("barHeight", 12),
    P.length("backlash", 0.02),
    P.quantity("meshStiffness", 50000, "N/mm"),
    P.scalar("efficiency", 0.95, 0, 1)
  ];
  public function new(?v:ComponentValues) {
    super("helical-rack", "normal-module helical rack", "steel", inputs(), v);
    positive(["normalModule", "faceWidth", "helixAngle", "pressureAngle", "barHeight", "meshStiffness", "efficiency"]);
    require(parameterCount("teeth") >= 1 && n("helixAngle") < Math.PI / 4
      && SpurGear.validPressureAngle(n("pressureAngle")),
      "unsupported tooth count/angles");
    require(n("backlash") < Math.PI * transverseModule() / 4, "backlash leaves insufficient tooth material");
    addConnector("pitch", Pitch, AssemblyFrames.axial(n("faceWidth") / 2, 0, 0));
    addConnector("end", Mount, AssemblyFrames.axial(n("faceWidth") / 2, 0, length()));
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.transmission.helical-rack",
      inputs(),
      v -> HelicalRack(v))
      .numbered(v -> 'RACK-ASSUMED-M${Dimension.format(v.number("normalModule"))}-${v.integer("teeth")}T-'
      + 'W${Dimension.format(v.number("faceWidth"))}-H${Dimension.format(v.number("helixAngle"))}-'
      + (v.token("hand") == "" ? "" : v.token("hand")
      .slice(v.token("hand").startIndex(), v.token("hand").indexAfter(v.token("hand").startIndex()))
      .toUpperCase())).procured(_ -> Buy(null, null, null)).requiringInputs([
        "normalModule",
        "teeth",
        "faceWidth",
        "helixAngle",
        "pressureAngle",
        "hand",
        "barHeight"
      ], ["meshStiffness"], ["backlash"]));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(recordBar(b), "Rack");

  /** The whole rack recorded in `b`, for a part drawn over it. */
  public function recordBar(b:DocumentBuilder):Feature {
    // Bound OCCT wire validation cost at full-sheet lengths. Whole-pitch pieces
    // meet on square faces with identical tooth phase; their volumes do not overlap.
    final total = parameterCount("teeth");
    final pitch = Math.PI * transverseModule();
    if (total <= SPAN) return recordTeeth(b, total);
    final pieces:Array<Feature> = [];
    var offset = 0;
    while (offset < total) {
      // Each span is lofted on its own rather than copied from the first, so that its faces have names of their own.
      final count = Math.min(SPAN, total - offset).toInt();
      pieces.push(b.label(b.translate(recordTeeth(b, count), 0, 0, offset * pitch), 'Span ${pieces.length + 1}'));
      offset += count;
    }
    // One bar: the whole-pitch pieces meet on square faces, so fusing them is cheap and leaves a single solid.
    return b.unionAll(pieces);
  }

  /** The most teeth lofted as one piece. */
  static inline final SPAN:Int = 80;

  /** `count` teeth from z = 0: a transverse rack profile skewed across the face, its ends trimmed square for whole-pitch joints. */
  function recordTeeth(b:DocumentBuilder, count:Int):Feature {
    final p = Math.PI * transverseModule();
    final add = n("normalModule");
    final ded = 1.25 * add;
    final bottom = -ded - n("barHeight");
    final slope = Math.tan(transversePressureAngle());
    final extra = Math.ceil(n("faceWidth") * Math.tan(n("helixAngle")) / p) + 1;
    final sections:Array<Feature> = [for (side in 0...2) {
      final x = side * n("faceWidth");
      final shift = (parameterToken("hand") == "right" ? 1 : -1) * x * Math.tan(n("helixAngle"));
      // In the plane across the rack at `x`: up the teeth (y), then along the rack (z).
      final points = [Vector(bottom, -extra * p + shift), Vector(-ded, -extra * p + shift)];
      for (k in -extra...count + extra) {
        final center = (k + 0.5) * p + shift;
        final half = p / 4 - n("backlash") / 2;
        points.push(Vector(-ded, center - half - ded * slope));
        points.push(Vector(add, center - half + add * slope));
        points.push(Vector(add, center + half - add * slope));
        points.push(Vector(-ded, center + half + ded * slope));
      }
      points.push(Vector(-ded, (count + extra) * p + shift));
      points.push(Vector(bottom, (count + extra) * p + shift));
      b.polygon(points, Plane(Vector(x, 0, 0), Vector.Y(), Vector.X()));
    }];
    final trim = b.boxBetween(0, n("faceWidth"), bottom, add, 0, count * p);
    return b.label(b.intersect(b.label(b.loft(sections, true), "Skewed teeth"), trim), "Square-ended teeth");
  }
  public function transverseModule():Float return n("normalModule") / Math.cos(n("helixAngle"));
  public function transversePressureAngle():Float return Math.atan(Math.tan(n("pressureAngle"))
    / Math.cos(n("helixAngle")));
  public function length():Float return parameterCount("teeth") * Math.PI * transverseModule();
  /** rad/mm for pinion rotation driven by rack travel, matching Rack.relation. */
  public function relation(pinion:HelicalPinion, alignment:Float = 1):TransmissionRelation {
    for (field in ["normalModule", "helixAngle", "pressureAngle"]) {
      require(Math.abs(n(field) - pinion.n(field)) < 1e-10,
        "rack and pinion differ in " + field);
    }
    require(parameterToken("hand") != pinion.parameterToken("hand"), "rack and pinion need opposite hands");
    require(Math.isFinite(alignment) && Math.abs(Math.abs(alignment) - 1) < 1e-10, "alignment must be +1 or -1");
    final result = TransmissionRelation(alignment * 2 / pinion.pitchDiameter(),
      n("efficiency"),
      n("meshStiffness"),
      n("backlash") + pinion.n("backlash"));
    for (field in ["efficiency", "stiffness", "backlash"]) {
      result.setBasis(field,
        Assumed,
        "unverified helical rack " + field);
    }
    return result;
  }

}
