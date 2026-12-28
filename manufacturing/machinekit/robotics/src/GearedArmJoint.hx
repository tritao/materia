package machinekit.robotics;

import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.motion.ServoMotor;
import materia.assembly.AssemblyFrames;

/** An arm housing machined for a separate gearbox member. The pocket is a physical dimension;
 * its clearance does not contribute mass a second time when the gearhead is installed.
 */
class GearedArmJoint extends ArmJoint {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();

  public function new(diameter:Float,
      length:Float,
      public final pocketDiameter:Float,
      public final pocketLength:Float,
      ?flange:RobotFlange,
      ?servo:ServoMotor) {
    if (!Math.isFinite(pocketDiameter)
      || !Math.isFinite(pocketLength) || !(pocketDiameter > 0) || !(pocketDiameter < diameter)
      || !(pocketLength > 1) || !(pocketLength < length)) {
      throw "A geared arm joint needs a pocket inside its housing";
    }
    super(diameter,
      length,
      flange,
      servo,
      {diameter: pocketDiameter, length: pocketLength});
    addFacet(machinekit.component.GearboxPocketFacet(pocketDiameter, pocketLength));
    if (isExactly(GearedArmJoint)) {
      addFacet(machinekit.component.EngineeringMetadata(ComponentValues()
        .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    }
    addConnector("gearbox", Mount, AssemblyFrames.axial(0, 0, 0.5));
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.robotics.geared-arm-joint",
      [
        ComponentRecipeSupport.length("diameter", 100),
        ComponentRecipeSupport.length("length", 70),
        ComponentRecipeSupport.length("pocketDiameter", 61),
        ComponentRecipeSupport.length("pocketLength", 36),
        ComponentRecipeSupport.scalar("flangePitchCircle", 0),
        ComponentRecipeSupport.choice("servo",
          ["none"].concat([for (rating in ServoMotor.ratings()) rating.designation]),
          "GENERIC-SERVO-200W"),
        ComponentRecipeSupport.choice("servoBasis", ["derived", "catalog", "stated", "assumed", "measured"], "assumed")
      ],
      fromRecipe).numbered(v -> fromRecipe(v).designation)
      .procured(_ -> Make("CNC machining")));
  }
  static function fromRecipe(v:ComponentValues):GearedArmJoint {
    return GearedArmJoint(v.number("diameter"),
      v.number("length"),
      v.number("pocketDiameter"),
      v.number("pocketLength"),
      v.number("flangePitchCircle") == 0 ? null : RobotFlange(v.number("flangePitchCircle")),
      v.token("servo") == "none" ? null : ServoMotor.model(v.token("servo"),
      ServoMotor.basisFromToken(v.token("servoBasis"))));
  }
  override public function componentType():Null<ComponentType> return isExactly(GearedArmJoint) ? recipeType() : null;
  override public function values():ComponentValues return super.values().setNumber("pocketDiameter",
    pocketDiameter).setNumber("pocketLength",
    pocketLength);
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    final base = super.record(b, detail);
    if (base == null) return null;
    return b.label(b.cutAll(base, [b.cylinderZ(pocketDiameter / 2, -1, pocketLength)], ["Pocket"]),
      "Gearbox pocket");
  }
}
