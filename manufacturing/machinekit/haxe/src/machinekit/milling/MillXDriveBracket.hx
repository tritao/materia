package machinekit.milling;

import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.component.*;
import machinekit.component.ComponentRecipeSupport as P;

/** Fabricated brackets of the guided cross-slide's X drive (`MillGuidedXDrive`), in a frame on the screw axis with +X
 * along the screw towards the motor and +Z up:
 * - motor: an end plate at X 0 carrying the servo face on its +X side, and two cheeks running back -X to the saddle's
 *   end face at `reach`, down to `drop` below the axis where they bolt on;
 * - nut: a plate from X 0 to +`thickness` with a screw bore, carrying the nut flange on its -X face, rising to the
 *   table deck `rise` above the axis.
 * Holes are nominal; plate strength is not qualified.
 */
class MillXDriveBracket extends MachineComponent {
  static var recipe:Null<ComponentType>;
  public final role:String;

  public static function parameters():Array<ComponentParameter>
    return [
      P.choice("role", ["motor", "nut"], "motor"),
      P.length("thickness", 20),
      P.length("width", 150),
      P.length("rise", 60),
      P.length("drop", 60),
      P.length("reach", 120),
      P.length("bore", 40),
      P.length("pilot", 110),
      P.length("pitch", 102.5),
      P.length("hole", 8.5)
    ];

  public static function recipeType():ComponentType {
    if (recipe == null) recipe = new ComponentType("machinekit.milling.x-drive-bracket", parameters(),
      v -> new MillXDriveBracket(v))
      .numbered(v -> PartNumbers.bounded('MILL-DRIVE-${v.token("role").toUpperCase()}-${Dimension.format(v.number("width"))}x${Dimension.format(v.number("rise"))}-${Dimension.format(v.number("reach"))}'));
    return recipe;
  }

  public function new(?values:ComponentValues) {
    var v = P.resolve(parameters(), values);
    role = v.token("role");
    if (v.number("bore") >= v.number("width") - 20 || v.number("rise") <= 0 || v.number("drop") <= 0)
      throw "X drive bracket leaves no material around its bore";
    super("MILL-X-DRIVE-" + role.toUpperCase() + "-BRACKET",
      role == "motor" ? "Fabricated X servo bracket" : "Fabricated X nut bracket",
      "steel", false, v);
    addConnector("mount", Mount, materia.assembly.AssemblyFrames.axial(0, 0, 0));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function hasGeometry():Bool return true;

  override public function geometry(detail:ComponentDetail = Preview):Part {
    var t = parameterNumber("thickness"),
      w = parameterNumber("width"),
      rise = parameterNumber("rise"),
      drop = parameterNumber("drop");
    if (role == "nut") {
      var plate = Solids.named(Part.box(t, w, rise + drop).translated(new Vector(t / 2, 0, -drop)), "plate");
      var tools = [
        Solids.named(Part.cylinderAlong(parameterNumber("bore") / 2, new Vector(-1, 0, 0), Vector.X(), t + 2), "bore")
      ];
      for (i in 0...6) {
        var a = (30 + 60 * i) * Math.PI / 180, r = parameterNumber("pitch") / 2;
        tools.push(Solids.named(Part.cylinderAlong(parameterNumber("hole") / 2,
          new Vector(-1, r * Math.cos(a), r * Math.sin(a)), Vector.X(), t + 2), 'bolt-$i'));
      }
      return Solids.cut(plate, tools);
    }
    var reach = parameterNumber("reach"), height = rise + drop;
    var pieces = [Solids.named(Part.box(t, w, height).translated(new Vector(-t / 2, 0, -drop)), "plate")];
    for (side in [-1, 1]) pieces.push(Solids.named(Part.box(reach, 15,
      height).translated(new Vector(-reach / 2, side * (w / 2 - 7.5), -drop)),
      side < 0 ? "cheek-left" : "cheek-right"));
    var tools = [
      Solids.named(Part.cylinderAlong(parameterNumber("pilot") / 2 + 0.2, new Vector(-t - 1, 0, 0), Vector.X(), t + 2),
        "pilot")
    ];
    var i = 0;
    for (y in [-1, 1]) for (z in [-1, 1]) tools.push(Solids.named(Part.cylinderAlong(parameterNumber("hole") / 2,
      new Vector(-t - 1, y * parameterNumber("pitch") / 2,
      z * parameterNumber("pitch") / 2), Vector.X(), t + 2), 'bolt-${i++}'));
    return Solids.cut(Solids.union(pieces), tools);
  }
}
