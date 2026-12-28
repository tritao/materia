package machinekit.milling;

import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentParameter;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;

/** Fabricated Z drive chair for a separate fixed support and servo (`MillSupportedScrewDrive`). Origin on the column's
 * pad plane, centre X, at the bar's lower edge; the plates lie in front of the pads (-Y).
 * - bar: across the column above the rails, anchored into the pads;
 * - stem: down between the rails, carrying the fixed support on its rear face;
 * - upright and shelf: up past the column top to the servo's mounting face, which is the shelf's top;
 * - feet: under the shelf, standing on the column top either side of the drive channel.
 * Hole sizes are nominal; plate strength and anchors are not qualified.
 */
class MillZMotorChair extends MachineComponent {
  public static inline final BAR:Float = 40;
  public static inline final SHELF:Float = 20;
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();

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
    return recipe.get(() -> ComponentType("machinekit.milling.z-motor-chair", parameters(),
      v -> MillZMotorChair(v))
      .numbered(_ -> "MILL-Z-MOTOR-CHAIR"));
  }

  public function new(?values:ComponentValues) {
    final v = P.resolve(parameters(), values);
    if (v.number("width") <= v.number("spacing") + 24 || v.number("stemWidth") >= v.number("spacing") - 30
      || v.number("height") <= v.number("columnTop") + SHELF || v.number("shelfWidth") <= v.number("footSpacing") + 30
      || v.number("stemDown") <= 0 || v.number("supportZ") >= 0 || v.number("supportZ") < -v.number("stemDown")) {
      throw "Z motor chair leaves its plates, feet or support seat without material";
    }
    super("MILL-Z-MOTOR-CHAIR", "Fabricated Z drive chair for a separate support and servo", "steel", false, v);
    addConnector("mount", Mount, materia.assembly.AssemblyFrames.axial(0, 0, 0));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final t = parameterNumber("thickness");
    final h = parameterNumber("height");
    final axis = parameterNumber("axis");
    final depth = parameterNumber("shelfDepth");
    final shelfBottom = h - SHELF;
    /** A plate centred on X. */
    function plate(width:Float, y0:Float, y1:Float, z0:Float, z1:Float, label:String):Feature
      return b.label(b.boxBetween(-width / 2, width / 2, y0, y1, z0, z1), label);
    final stem = parameterNumber("stemWidth");
    final pieces = [
      plate(parameterNumber("width"), -t, 0, 0, BAR, "Bar"),
      plate(stem, -t, 0, -parameterNumber("stemDown"), 0, "Stem"),
      plate(stem, -t, 0, BAR, shelfBottom, "Upright"),
      plate(parameterNumber("shelfWidth"), -t, depth, shelfBottom, h, "Shelf")
    ];
    for (side in [-1, 1]) {
      final x = side * parameterNumber("footSpacing") / 2;
      pieces.push(b.label(b.boxBetween(x - 20, x + 20, 5, depth - 5, parameterNumber("columnTop"), shelfBottom),
        side < 0 ? "Left foot" : "Right foot"));
    }
    final tools:Array<Feature> = [
      b.label(b.cylinderZ(parameterNumber("pilot") / 2 + 0.2, shelfBottom - 1, h + 1, 0, axis), "Motor pilot")
    ];
    final motorPitch = parameterNumber("motorPitch") / 2;
    final motorHole = parameterNumber("motorHole") / 2;
    var i = 0;
    for (x in [-1, 1]) {
      for (y in [-1, 1]) {
        tools.push(b.label(b.cylinderZ(motorHole, shelfBottom - 1, h + 1, x * motorPitch, axis + y * motorPitch),
          'Motor bolt ${++i}'));
      }
    }
    /** A hole through the plates that lie against the column. */
    function anchor(radius:Float, x:Float, z:Float, label:String):Feature
      return b.label(b.cylinderAlong(Vector(x, 0, z), Vector.Y(), radius, -t - 1, 1), label);
    i = 0;
    for (x in [-1, 1]) {
      for (z in [-1, 1]) {
        tools.push(anchor(parameterNumber("supportHole") / 2,
          x * parameterNumber("supportPitch") / 2,
          parameterNumber("supportZ") + z * parameterNumber("supportRowPitch") / 2, 'Support bolt ${++i}'));
      }
    }
    for (side in [-1, 1]) {
      tools.push(anchor(5.5, side * parameterNumber("spacing") / 2, BAR / 2,
        side < 0 ? "Left bar bolt" : "Right bar bolt"));
    }
    return b.label(b.cutAll(b.label(b.unionAll(pieces), "Weldment"), tools), "Pilot and bolts");
  }
}
