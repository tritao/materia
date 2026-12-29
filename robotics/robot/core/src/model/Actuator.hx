package materia.robot.model;

import materia.robot.model.EngineeringAssumptions.QuantityAssumption;

import materia.robot.model.ActuatorDrive;
import materia.robot.model.Transmission;
import materia.robot.model.ActuatorDrive.ServoDrive;
import materia.robot.model.ActuatorDrive.StepperDrive;

class Actuator {
  public var assumptions:Array<QuantityAssumption> = [];
  /** Assumed engineering inputs carried from the model's source. */
  public var assumed:Array<String> = [];
  /** Driver settings and input ceiling, required for stepper actuators. */
  public var microsteps:Null<Int>;
  public var maxStepRate:Null<Float>;
  /** The bound controller, when its clock further limits the driver. */
  public var speedLimiter:String = "";
  /** Limits are in the actuator's effort and coordinate units, not joint units. */
  public var maxEffort:Null<Float>;
  /**
   * Default servo gains in actuator units, such as an MJCF position
   * actuator's kp and kv: effort per unit of position and velocity error.
   * Zero means none is authored.
   */
  public var servoStiffness:Float = 0.0;
  public var servoDamping:Float = 0.0;
  /** Stiffness of a collapsed transmission in the driven joint's SI coordinate; zero means none is declared.
   * Explicit joint-to-joint springs stay in couplings and are not repeated here. */
  public var transmissionStiffness:Float = 0.0;
  /** Position feedback closes on the motor rotor or the gearbox output. */
  public var servoEncoderPlacement:String = "motor";
  /** Explicit assumed closed-loop bandwidth (Hz) and damping ratio; zero keeps authored gains or the generic law.
   * This is not positionLoopRate, which is the driver sampling frequency. */
  public var servoBandwidthHz:Float = 0.0;
  public var servoDampingRatio:Float = 0.0;
  /** Position-loop frequency supplied by the driver, Hz; zero when unspecified. */
  public var positionLoopRate:Float = 0.0;
  /**
   * What kind of motor this is and what it can deliver, or null for a bare effort and rate. For a
   * stepper or a servo, `maxEffort` and `maxRate` are the torque and speed a planner may rely
   * on (a stepper's usable share of its holding torque, a servo's peak torque and maximum speed),
   * and the drive carries the rest: the torque-speed curve the plan check compares against.
   */
  public var drive:Null<ActuatorDrive> = null;
  /** Process velocity binding for a CNC spindle; setpoints come from analog channels, not trajectories. */
  public var processVelocity:Null<ProcessVelocityDrive> = null;
  /**
   * The id of the `Encoder` that reads this motor, or empty for none. A servo's feedback comes from it
   * (the drive also states its feedback resolution).
   */
  public var encoder:String = "";
  /**
   * Share of the motor's power its transmission delivers to the joint, such as a gearbox's 0.9; 1 is
   * lossless. The transmission's ratio is the gearbox ratio: the actuator turns `ratio` times for one turn
   * of the joint, so the joint gets the motor's torque times the ratio times this, at the motor's speed over
   * the ratio.
   */
  public var efficiency:Float = 1.0;
  /**
   * Full steps in one turn of a stepper motor's rotor, 0 when this is not a stepper. A stepper's
   * actuator coordinate is the rotor angle in radians; microstepping is a property of the driver
   * wiring, so the deployment adds it. Setting it makes the actuator a stepper known only by its
   * steps, unless it already is one.
   */
  public var fullStepsPerRevolution:Float {
    get {
      final current = drive;
      return current is StepperDrive ? current.fullStepsPerRevolution : 0.0;
    }
    set(value) {
      final current = drive;
      if (value > 0.0) {
        if (!(current is StepperDrive) || current.fullStepsPerRevolution != value) {
          drive = (current != null
            && (current is StepperDrive)) ? StepperDrive(value,
            current.rotorInertia,
            current.holdingTorque,
            current.curve) : StepperDrive.stepsOnly(value);
        }
      } else if (current != null && (current is StepperDrive)) drive = null;
      return value;
    }
  }

  /**
   * The torque a planner may rely on at any speed. A stepper's `maxEffort` is its usable share of
   * holding torque; a servo's is its peak torque, and the drive's peak when none is set.
   */
  public function planningEffort():Null<Float> {
    final current = drive;
    final effort = maxEffort;
    if (processVelocity != null || (current != null && current.cylinder() != null)) return null;
    if (current == null || !(current is ServoDrive)) return effort;
    return effort == null ? current.peakTorque() : Math.min(effort, current.peakTorque());
  }

  /** Missing motor speed stays missing until a stated drive or driver supplies a cap. */
  public function planningRate():Null<Float> {
    final current = drive;
    var rate = maxRate;
    if (processVelocity != null || (current != null && current.cylinder() != null)) return null;
    if (current != null && (current is ServoDrive)) {
      rate = rate == null ? current.maxSpeed() : Math.min(rate,
        current.maxSpeed());
    }
    final setting = microsteps;
    final inputRate = maxStepRate;
    if (fullStepsPerRevolution > 0 && setting != null && inputRate != null) {
      final ceiling = inputRate * 2 * Math.PI / (fullStepsPerRevolution * setting);
      rate = rate == null ? ceiling : Math.min(rate, ceiling);
    }
    return rate;
  }

  public function requireRate():Float {
    final value = planningRate();
    if (value == null) throw 'Actuator "$id" has no planning speed';
    return value;
  }

  public function requireEffort():Float {
    final value = planningEffort();
    if (value == null) throw 'Actuator "$id" has no planning effort';
    return value;
  }

  /** The hardware ceiling that is active at the motor's planning rate. */
  public function rateLimiter():String {
    if (speedLimiter != "") return speedLimiter;
    final input = maxStepRate;
    final setting = microsteps;
    if (input == null || setting == null || fullStepsPerRevolution <= 0) return "";
    final ceiling = input * 2 * Math.PI / (fullStepsPerRevolution * setting);
    final current = drive;
    var motorRate = maxRate;
    if (current != null && (current is ServoDrive)) {
      motorRate = motorRate == null
        ? current.maxSpeed() : Math.min(motorRate,
        current.maxSpeed());
    }
    return motorRate == null || ceiling <= motorRate ? "driver step input" : "";
  }

  /** The torque-speed curve the plan check holds this actuator to: its drive's, or flat at its effort and rate. */
  public function torqueCurve():TorqueSpeedCurve {
    final current = drive;
    if (current != null
      && (!(current is StepperDrive) || current.hasTorqueData())) {
      return current.curve;
    }
    return TorqueSpeedCurve.flat(requireEffort(), requireRate());
  }

  public function new(public final id:String, maxEffort:Null<Float>, public var maxRate:Null<Float>,
      public var transmission:Transmission) {
    if (id == null || id.trim() == "") throw "Actuator ID must be non-empty";
    if ((maxEffort != null && (!Math.isFinite(maxEffort) || maxEffort < 0.0)) || (maxRate != null
      && (!Math.isFinite(maxRate) || maxRate < 0.0))) {
      throw "Actuator limits must be finite and non-negative";
    }
    if (transmission == null) throw "Actuator transmission is required";
    switch transmission {
      case SimpleTransmission(jointId, ratio, offset):
        if (jointId == null || jointId.trim() == "" || !Math.isFinite(ratio) || ratio == 0.0
          || !Math.isFinite(offset)) {
          throw "Simple transmission needs a joint ID, nonzero finite ratio and finite offset";
        }
    }
    this.maxEffort = maxEffort;
  }
}
