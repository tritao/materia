package machinekit.milling;

import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.component.*;
import machinekit.component.ComponentRecipeSupport as P;

/** One pneumatic counterbalance cylinder for a Z head (ISO 15552 class, assumed profile): the barrel hangs from the Z
 * drive's fixed mount through a foot bracket, and the rod pulls the carriage up from a lug on its front face. Air on
 * the rod side carries the head; the servo's brake holds the residual and a power loss. The barrel is the
 * `CounterbalanceSpec`: its "lift" connector points up its axis, the way the rod pulls the carriage.
 * - barrel: origin on its axis at its lower end, +Z up; the foot reaches +Y to the mount's front face at `footY`;
 * - rod: origin on its axis at the lug's lower face, +Z up; the lug reaches +Y to the carriage's front face at `lugY`.
 */
class MillZCounterbalance extends MachineComponent implements machinekit.fluid.CounterbalanceSpec {
  /** Square barrel profile over the bore, mm (ISO 15552 Ø50 class). */
  public static inline var WALL:Float = 7;
  public static inline var END_CAPS:Float = 60;
  public static inline var LUG:Float = 30;
  public static inline var PISTON:Float = 10;
  static var recipe:Null<ComponentType>;
  public final role:String;

  public static function parameters():Array<ComponentParameter>
    return [
      P.choice("role", ["barrel", "rod"], "barrel"),
      P.length("bore", 50),
      P.length("rod", 20),
      P.length("stroke", 500),
      P.length("footY", 60),
      P.scalar("footZ", 0),
      P.length("lugY", 40),
      P.length("gap", 15)
    ];

  public static function recipeType():ComponentType {
    if (recipe == null) recipe = new ComponentType("machinekit.milling.z-counterbalance", parameters(),
      v -> new MillZCounterbalance(v))
      .numbered(v -> 'Z-COUNTERBALANCE-D${Dimension.format(v.number("bore"))}-S${Dimension.format(v.number("stroke"))}-${v.token("role").toUpperCase()}');
    return recipe;
  }

  public function new(?values:ComponentValues) {
    var v = P.resolve(parameters(), values);
    role = v.token("role");
    if (v.number("rod") >= v.number("bore") - 10 || v.number("footY") <= v.number("bore") / 2 + WALL
      || v.number("lugY") <= v.number("rod") / 2)
      throw "Counterbalance rod, foot and lug must fit their cylinder";
    super("Z-COUNTERBALANCE-D" + v.number("bore") + "-S" + v.number("stroke") + "-" + role.toUpperCase(),
      role == "barrel"
      ? 'Pneumatic counterbalance cylinder Ø${v.number("bore")} × ${v.number("stroke")} — assumed class'
      : "Counterbalance rod and carriage lug — assumed", "aluminium 6061", false, v);
    addConnector("mount", Mount, materia.assembly.AssemblyFrames.axial(0, 0, 0));
    if (role == "barrel") {
      addConnector("lift", Axis, materia.assembly.AssemblyFrames.axial(0, 0, 0));
      addPort({name: "air", kind: Pneumatic, role: Consumer, iface: PushIn(6), required: true});
    }
  }

  /** Annular area the air acts on to pull the rod in, mm². */
  public function liftArea():Float return Math.PI / 4
    * (Math.pow(parameterNumber("bore"), 2) - Math.pow(parameterNumber("rod"), 2));

  public function liftAreaMm2():Float return liftArea();
  public function airPort():String return "air";
  public function liftConnector():String return "lift";
  override public function counterbalanceSpec():Null<machinekit.fluid.CounterbalanceSpec> return role == "barrel"
    ? this : null;

  public function barrelLength():Float return parameterNumber("stroke") + END_CAPS + PISTON;

  /** Rod from the lug's lower face to the piston, which sits at the barrel's top cap when the rod is fully in: the
	 * barrel stands `gap` above the lug's top at the carriage's top stop. */
  public function rodLength(gap:Float):Float return LUG + gap + barrelLength() - END_CAPS / 2;

  override public function componentType():Null<ComponentType> return recipeType();

  override public function hasGeometry():Bool return true;

  override public function geometry(detail:ComponentDetail = Preview):Part {
    var bore = parameterNumber("bore") / 2, side = parameterNumber("bore") + 2 * WALL;
    return if (role == "barrel") {
      var length = barrelLength(), footY = parameterNumber("footY"), footZ = parameterNumber("footZ");
      Solids.cut(Solids.union([
        Solids.named(Part.box(side, side, length), "barrel"),
        Solids.named(Part.box(side, footY - side / 2 + 1, 40).translated(new Vector(0, (footY + side / 2 - 1) / 2,
          footZ)), "foot")
      ]), [
        Solids.named(Part.cylinderSpan(bore, END_CAPS / 2, length - END_CAPS / 2), "bore"),
        Solids.named(Part.cylinderSpan(parameterNumber("rod") / 2 + 0.5, -1, END_CAPS / 2 + 1), "rod-bore")
      ]);
    } else {
      var lugY = parameterNumber("lugY"), length = rodLength(parameterNumber("gap"));
      Solids.union([
        Solids.named(Part.box(side, lugY + side / 2, LUG).translated(new Vector(0, (lugY - side / 2) / 2, 0)), "lug"),
        Solids.named(Part.cylinderSpan(parameterNumber("rod") / 2, LUG, length), "rod"),
        Solids.named(Part.cylinderSpan(bore - 0.5, length - PISTON, length), "piston")
      ]);
    };
  }
}
