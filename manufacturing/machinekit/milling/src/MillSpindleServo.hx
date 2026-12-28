package machinekit.milling;

import cadkit.modeling.Part;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.PartRecordings;
import machinekit.motion.ServoMotor;
import materia.assembly.AssemblyDefinition.AssemblyActuator;

/** Assumed catalogue-class hollow-shaft spindle servo for a direct-drive BT30 head (DRILL_TAP_PLAN.md DT4):
 * 3.7 kW S1 with constant power from its 1,500 rpm base speed to 12,000 rpm, a 180 mm square flange and a through
 * bore for the drawbar. No supplier is named yet; DT11 sources one. Shaft down, mounting face at Z=0.
 */
class MillSpindleServo extends ServoMotor {
  public static inline final POWER:Float = 3700;
  public static inline final BASE_RPM:Float = 1500;
  public static inline final MAX_RPM:Float = 12000;
  public static inline final FRAME:Float = 180;
  public static inline final FLANGE:Float = 16;
  /** Through bore for the drawbar. */
  public static inline final BORE:Float = 14;
  public static inline final HOLE_PITCH:Float = 141.4;

  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.spindle-servo-study", [],
      v -> MillSpindleServo())
      .numbered(_ -> "ASSUMED-SPINDLE-SERVO-3700W-12000-HOLLOW"));
  }

  public function new() {
    final base = BASE_RPM * Math.PI / 30;
    final torque = POWER / base;
    super({
      designation: "ASSUMED-SPINDLE-SERVO-3700W-12000-HOLLOW",
      ratedTorque: torque,
      peakTorque: 1.5 * torque,
      ratedSpeed: base,
      maxSpeed: MAX_RPM * Math.PI / 30,
      rotorInertia: 0.012,
      encoderCounts: 1 << 20,
      bodyDiameter: FRAME,
      bodyLength: 330,
      shaftDiameter: 32,
      shaftLength: 40,
      electrical: ServoMotor.acWinding(torque, base)
    }, Assumed);
  }

  /** Continuous power available at `rpm`: constant torque to base speed, constant power above it. */
  public function continuousPower(rpm:Float):Float return rpm <= BASE_RPM ? POWER * rpm / BASE_RPM : POWER;

  override public function componentType():Null<ComponentType> return recipeType();

  override public function values():ComponentValues return ComponentValues().setToken("material", materialSpec());

  override public function mounting():Null<machinekit.motion.MotorFlange> return {
    face: FRAME, flangeThickness: FLANGE, pilotDiameter: 114.3, pilotHeight: 4, holeDiameter: 13.5,
    holes: [for (x in [-1, 1]) for (y in [-1, 1]) {x: x * HOLE_PITCH / 2, y: y * HOLE_PITCH / 2}]
  };

  /** Constant power above base speed; the peak line keeps the same power ratio. */
  override public function actuator(id:String, joint:String, volts:Float, margin:Float,
      ?current:Float):AssemblyActuator {
    final row = super.actuator(id, joint, volts, margin, current);
    final top = rating.maxSpeed;
    final base = rating.ratedSpeed;
    return {
      id: row.id,
      joint: row.joint,
      maxEffort: row.maxEffort,
      maxRate: row.maxRate,
      rotorInertia: row.rotorInertia,
      fullStepsPerRevolution: row.fullStepsPerRevolution,
      drive: row.drive,
      torqueSpeed: [0, rating.peakTorque, base, rating.peakTorque, top, rating.peakTorque * base / top],
      holdingTorque: row.holdingTorque,
      ratedTorque: row.ratedTorque,
      peakTorque: row.peakTorque,
      ratedSpeed: row.ratedSpeed,
      maxSpeed: row.maxSpeed,
      encoderCounts: row.encoderCounts,
      servoStiffness: row.servoStiffness,
      servoDamping: row.servoDamping,
      encoder: row.encoder,
      gearRatio: row.gearRatio,
      gearEfficiency: row.gearEfficiency,
      assumed: row.assumed,
      microsteps: row.microsteps,
      maxStepRate: row.maxStepRate,
      assumptions: row.assumptions,
      positionLoopRate: row.positionLoopRate,
      processVelocity: row.processVelocity,
      brake: row.brake,
      cylinder: row.cylinder,
      gearStiffness: row.gearStiffness,
      servoEncoderPlacement: row.servoEncoderPlacement,
      servoBandwidthHz: row.servoBandwidthHz,
      servoDampingRatio: row.servoDampingRatio
    };
  }

  /** Body, flange, pilot and (optionally) shaft swept along the motor axis: what withdrawal and the Z stroke clear. */
  override public function axialEnvelope(minOffset:Float, maxOffset:Float, includeShaft:Bool = false):Part {
    if (!Math.isFinite(minOffset) || !Math.isFinite(maxOffset)
      || minOffset > maxOffset) {
      throw "Invalid motor axial envelope";
    }
    return PartRecordings.evaluate(b -> b.unionAll(members(b, minOffset, maxOffset, includeShaft)));
  }

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final flange = mounting();
    if (flange == null) throw "MillSpindleServo has no mounting flange";
    final tools:Array<Feature> = [for (k => p in flange.holes)
      b.label(b.cylinderZ(6.75, -FLANGE - 1, 1, p.x, p.y), 'Flange hole ${k + 1}')];
    tools.push(b.label(b.cylinderZ(BORE / 2, -rating.bodyLength - 1, rating.shaftLength + 1), "Through bore"));
    return b.label(b.cutAll(b.label(b.unionAll(members(b, 0, 0, true)), "Motor"), tools), "Drilled motor");
  }

  /** Body, flange, pilot and (with `includeShaft`) shaft, each swept from `minOffset` to `maxOffset` along the motor axis. */
  function members(b:DocumentBuilder, minOffset:Float, maxOffset:Float, includeShaft:Bool):Array<Feature> {
    final body = FRAME / 2 - 10;
    final face = FRAME / 2;
    final parts:Array<Feature> = [
      b.label(b.boxBetween(-body, body, -body, body, -rating.bodyLength + minOffset, -FLANGE + maxOffset), "Body"),
      b.label(b.boxBetween(-face, face, -face, face, -FLANGE + minOffset, maxOffset), "Flange"),
      b.label(b.cylinderZ(114.3 / 2, minOffset, 4 + maxOffset), "Pilot")
    ];
    if (includeShaft) {
      parts.push(b.label(b.cylinderZ(rating.shaftDiameter / 2, minOffset,
        rating.shaftLength + maxOffset), "Shaft"));
    }
    return parts;
  }
}
