package machinekit.motion;

import materia.assembly.AssemblyFrames;
import cadkit.modeling.Part;
import machinekit.component.*;
import machinekit.component.ComponentRecipeSupport as P;

/** Assumed catalogue-class AC servo with spring-applied holding brake. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class BrakeServo extends AssumedCatalogComponent {
  static final recipe = new machinekit.cache.Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.choice("power", ["400", "750"], "400"),
    P.quantity("brakeTorque", 2.5, "N m"),
    P.length("brakeLength", 35),
    P.quantity("releaseDelay", 0.05, "s"),
    P.quantity("applicationDelay", 0.03, "s")
  ];
  public function new(?v:ComponentValues) {
    super("brake-servo", "AC servo with spring-applied holding brake", "aluminium 6061", inputs(), v);
    positive(["brakeTorque", "brakeLength", "releaseDelay", "applicationDelay"]);
    motor = new AxisServoMotor("GENERIC-HV-SERVO-" + parameterToken("power") + "W");
    require(n("brakeTorque") >= motor.rating.ratedTorque, "holding brake below motor rated torque");
    addConnector("mountFace", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("shaftAxis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("shaftEnd", Axis, AssemblyFrames.axial(0, 0, motor.rating.shaftLength));
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.motion.brake-servo", inputs(), v -> new BrakeServo(v))
      .numbered(v -> 'SERVO-BRAKE-ASSUMED-${v.token("power")}W-'
          + '${Dimension.format(v.number("brakeTorque"))}NM-${Dimension.format(v.number("brakeLength"))}MM').procured(_ -> Buy(null, null, null)).requiring(v -> {
        var req = machinekit.component.Procurement.ProcurementCodec.requirement;
        return [req("power", "W", Std.parseFloat(v.token("power"))),
          req("brakeLength", "mm", null, null, v.number("brakeLength")),
          req("brakeTorque", "N m", v.number("brakeTorque")),
          req("releaseDelay", "s", null, v.number("releaseDelay")),
          req("applicationDelay", "s", null, v.number("applicationDelay"))];
      }));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function geometry(detail:ComponentDetail = Preview):Part return withBrake(motor.geometry(detail));

  /** Mass of the motor's body with the brake, as before the body was drawn in detail. */
  override public function massGeometry():Null<Part> return withBrake(motor.massGeometry());

  function withBrake(base:Part):Part {
    return Solids.union([
      Solids.named(base, "motor"),
      Solids.named(
        Part.cylinderSpan(
          motor.rating.bodyDiameter / 2,
          -motor.rating.bodyLength - n("brakeLength"),
          -motor.rating.bodyLength
        ),
        "brake"
      )
    ]);
  }
  public final motor:ServoMotor;
  override public function axisMotor():Null<AxisMotor> {
    var face = AxisMotor.of(motor);
    return new AxisMotor(this, face.flange, face.shaftDiameter, face.shaftLength, depth -> face.mountingHoles(depth), face.tappedHostHoles());
  }
  override public function motorDrive():Null<MotorDrive> return motor;
  override public function motorBrakeSpec():Null<MotorBrakeSpec> return new BrakeServoSpec(this);
}
private class BrakeServoSpec implements MotorBrakeSpec {
  final part:BrakeServo;
  public function new(part:BrakeServo) this.part = part;
  public function holdingTorque():Float return part.n("brakeTorque");
  public function releaseDelaySeconds():Float return part.n("releaseDelay");
  public function applicationDelaySeconds():Float return part.n("applicationDelay");

}
