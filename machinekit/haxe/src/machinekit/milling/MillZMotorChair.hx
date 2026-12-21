package machinekit.milling;

import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.component.*;
import machinekit.component.ComponentRecipeSupport as P;

/** Fabricated Z drive chair for a separate fixed support and servo (`MillSupportedScrewDrive`). Origin on the column's
 * pad plane, centre X, at the bar's lower edge; the plates lie in front of the pads (-Y).
 * - bar: across the column above the rails, anchored into the pads;
 * - stem: down between the rails, carrying the fixed support on its rear face;
 * - upright and shelf: up past the column top to the servo's mounting face, which is the shelf's top;
 * - feet: under the shelf, standing on the column top either side of the drive channel.
 * Hole sizes are nominal; plate strength and anchors are not qualified.
 */
class MillZMotorChair extends MachineComponent {
  public static inline var BAR:Float = 40;
  public static inline var SHELF:Float = 20;
  static var recipe:Null<ComponentType>;

  public static function parameters():Array<ComponentParameter>
    return [
      P.length("width", 330),
      P.length("spacing", 300),
      P.length("thickness", 20),
      P.length("stemWidth", 140),
      P.length("stemDown", 120),
      P.length("height", 70),
      P.length("columnTop", 30),
      P.length("axis", 48),
      P.length("shelfDepth", 130),
      P.length("shelfWidth", 210),
      P.length("footSpacing", 162),
      P.length("supportPitch", 85),
      P.scalar("supportZ", -80),
      P.length("supportRowPitch", 22),
      P.length("supportHole", 8.5),
      P.length("pilot", 110),
      P.length("motorPitch", 145),
      P.length("motorHole", 8.5)
    ];

  public static function recipeType():ComponentType {
    if (recipe == null) recipe = new ComponentType("machinekit.milling.z-motor-chair", parameters(),
      v -> new MillZMotorChair(v))
      .numbered(_ -> "MILL-Z-MOTOR-CHAIR");
    return recipe;
  }

  public function new(?values:ComponentValues) {
    var v = P.resolve(parameters(), values);
    if (v.number("width") <= v.number("spacing") + 24 || v.number("stemWidth") >= v.number("spacing") - 30
      || v.number("height") <= v.number("columnTop") + SHELF || v.number("shelfWidth") <= v.number("footSpacing") + 30
      || v.number("stemDown") <= 0 || v.number("supportZ") >= 0 || v.number("supportZ") < -v.number("stemDown"))
      throw "Z motor chair leaves its plates, feet or support seat without material";
    super("MILL-Z-MOTOR-CHAIR", "Fabricated Z drive chair for a separate support and servo", "steel", false, v);
    addConnector("mount", Mount, materia.assembly.AssemblyFrames.axial(0, 0, 0));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function hasGeometry():Bool return true;

  override public function geometry(detail:ComponentDetail = Preview):Part {
    var t = parameterNumber("thickness"),
      h = parameterNumber("height"),
      top = parameterNumber("columnTop"),
      axis = parameterNumber("axis");
    var depth = parameterNumber("shelfDepth"), stem = parameterNumber("stemWidth"), down = parameterNumber("stemDown");
    var shelfBottom = h - SHELF, feet = parameterNumber("footSpacing") / 2;
    var pieces = [
      Solids.named(Part.box(parameterNumber("width"), t, BAR).translated(new Vector(0, -t / 2, 0)), "bar"),
      Solids.named(Part.box(stem, t, down).translated(new Vector(0, -t / 2, -down)), "stem"),
      Solids.named(Part.box(stem, t, shelfBottom - BAR).translated(new Vector(0, -t / 2, BAR)), "upright"),
      Solids.named(Part.box(parameterNumber("shelfWidth"), t + depth, SHELF).translated(new Vector(0, (depth - t) / 2,
        shelfBottom)), "shelf")
    ];
    for (side in [-1, 1]) pieces.push(Solids.named(Part.box(40, depth - 10,
      shelfBottom - top).translated(new Vector(side * feet, depth / 2, top)),
      side < 0 ? "foot-left" : "foot-right"));
    var tools = [
      Solids.named(Part.cylinderSpan(parameterNumber("pilot") / 2 + 0.2, shelfBottom - 1, h + 1, 0, axis), "pilot")
    ];
    var i = 0;
    for (x in [-1, 1]) for (y in [-1, 1])
      tools.push(Solids.named(Part.cylinderSpan(parameterNumber("motorHole") / 2, shelfBottom - 1, h + 1,
      x * parameterNumber("motorPitch") / 2,
      axis + y * parameterNumber("motorPitch") / 2), 'motor-hole-${i++}'));
    i = 0;
    for (x in [-1, 1]) for (z in [-1, 1]) tools.push(Solids.named(Part.cylinderAlongY(parameterNumber("supportHole")
      / 2, -t - 1, 1,
      x * parameterNumber("supportPitch") / 2,
      parameterNumber("supportZ") + z * parameterNumber("supportRowPitch") / 2), 'support-hole-${i++}'));
    for (side in [-1, 1]) tools.push(Solids.named(Part.cylinderAlongY(5.5, -t - 1, 1,
      side * parameterNumber("spacing") / 2, BAR / 2), side < 0 ? "bar-hole-left" : "bar-hole-right"));
    return Solids.cut(Solids.union(pieces), tools);
  }
}
