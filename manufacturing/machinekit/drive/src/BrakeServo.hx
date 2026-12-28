package machinekit.motion;

import cadkit.modeling.Part;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.AssumedCatalogComponent;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentParameter;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.PartRecordings;
import materia.assembly.AssemblyFrames;

/** Assumed catalogue-class AC servo with spring-applied holding brake. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class BrakeServo extends AssumedCatalogComponent {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.choice("power", ["400", "750"], "400"),
    P.quantity("brakeTorque", 2.5, "N m"),
    P.length("brakeLength", 35),
    P.quantity("releaseDelay", 0.05, "s"),
    P.quantity("applicationDelay", 0.03, "s")
  ];
  public function new(?v:ComponentValues) {
    super("brake-servo", "AC servo with spring-applied holding brake", "aluminium 6061", inputs(), v);
    final resolved = P.resolve(inputs(), v);
    motor = AxisServoMotor("GENERIC-HV-SERVO-" + resolved.token("power") + "W");
    positive(["brakeTorque", "brakeLength", "releaseDelay", "applicationDelay"]);
    require(n("brakeTorque") >= motor.rating.ratedTorque, "holding brake below motor rated torque");
    addConnector("mountFace", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("shaftAxis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("shaftEnd", Axis, AssemblyFrames.axial(0, 0, motor.rating.shaftLength));
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.brake-servo", inputs(), v -> BrakeServo(v))
      .numbered(v -> 'SERVO-BRAKE-ASSUMED-${v.token("power")}W-'
      + '${Dimension.format(v.number("brakeTorque"))}NM-${Dimension.format(v.number("brakeLength"))}MM')
      .procured(_ -> Buy(null, null, null)).requiring(v -> {
        final req = machinekit.component.Procurement.ProcurementCodec.requirement;
        return [
          req("power", "W", Float.parse(v.token("power").trim()).unwrapOr(Float.NaN)),
          req("brakeLength", "mm", null, null, v.number("brakeLength")),
          req("brakeTorque", "N m", v.number("brakeTorque")),
          req("releaseDelay", "s", null, v.number("releaseDelay")),
          req("applicationDelay", "s", null, v.number("applicationDelay"))
        ];
      }));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  /** The motor with the brake behind its body. */
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final body = motor.record(b, detail);
    if (body == null) throw "Brake servo lost its motor";
    return withBrake(b, body);
  }

  /** Mass of the motor's mass body with the brake, as before the body was drawn in detail. */
  override public function massGeometry():Null<Part> return PartRecordings.evaluate(b -> withBrake(b,
    motor.massBody(b)));

  function withBrake(b:DocumentBuilder, body:Feature):Feature {
    final back = -motor.rating.bodyLength;
    return b.label(b.unionAll([
      body,
      b.label(b.cylinderZ(motor.rating.bodyDiameter / 2, back - n("brakeLength"), back), "Brake")
    ]),
      "Motor and brake");
  }
  public final motor:ServoMotor;
  override public function axisMotor():Null<AxisMotor> {
    final face = AxisMotor.of(motor);
    return AxisMotor(this, face.flange, face.shaftDiameter, face.shaftLength, depth -> face.mountingHoles(depth),
      face.tappedHostHoles());
  }
  override public function motorDrive():Null<MotorDrive> return motor;
  override public function motorBrakeSpec():Null<MotorBrakeSpec> return BrakeServoSpec(this);
}
private class BrakeServoSpec implements MotorBrakeSpec {
  final part:BrakeServo;
  public function new(part:BrakeServo) this.part = part;
  public function holdingTorque():Float return part.n("brakeTorque");
  public function releaseDelaySeconds():Float return part.n("releaseDelay");
  public function applicationDelaySeconds():Float return part.n("applicationDelay");

}
