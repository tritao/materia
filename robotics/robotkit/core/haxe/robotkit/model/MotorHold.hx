package robotkit.model;

import robotkit.model.Transmission;

/**
 * How a motor holds the joint its transmission turns (its shaft): a spring of `stiffness` to where the drive puts the shaft,
 * with `damping`, carrying `inertia`, all in the shaft joint's coordinate (N m/rad, N m s/rad and kg m² for a turning shaft).
 *
 * - A stepper holds with its torque-angle stiffness: the torque it keeps at holding current times the rotor's teeth (a
 *   quarter of its full steps) per radian of rotor, `holdingTorque x fullSteps / 4`, through the transmission's ratio
 *   squared. Its damping is the critical damping of that spring on the inertia it carries, an assumption: a current-
 *   controlled stepper's damping comes from its driver and back EMF, which no datasheet the model reads states. A stepper
 *   runs open loop, so nothing feeds a load forward: a steady load shows as the angle `load / stiffness` it lags by.
 * - A servo holds with authored positive `servoStiffness` and `servoDamping`, through the ratio squared,
 *   or an explicitly declared bandwidth/damping-ratio model: K = J*w², C = 2*zeta*J*w, w = 2*pi*f.
 *   J is the rotor plus the full reflected load for low-frequency loop tuning; no drive default selects this policy.
 *   A compliant load still has its own spring: integration uses the shaft inertia, not the tuning inertia.
 *   Sampling frequency (`positionLoopRate`) is distinct from closed-loop bandwidth.
 *   A reducer is rigid unless its output stiffness is declared, in which case its spring acts in series.
 *   Drive defaults alone are not a model of a specific servo mechanism; without authored gains the joint
 *   keeps its generic position law.
 * - A collapsed transmission's declared output stiffness acts in series with that reflected motor spring. Explicit
 *   downstream elastic couplings keep their own springs; they are not included again in this equivalent hold.
 *   Authored motor damping uses the low-frequency series equivalent.
 * - A servo drive carries its modeled gravity/static load (integral action or bias feedforward). With motor-side
 *   feedback the equivalent spring receives K_eff/K_motor of that bias, leaving exactly torque/K_reducer sag.
 *   Output-side feedback receives the full bias. An open-loop stepper receives neither compensation.
 *
 * A motor with no model (a stepper known only by its steps, a hydraulic or pneumatic drive, a process spindle, a bare
 * effort) has no hold: the simulation keeps its generic position law for that joint.
 */
class MotorHold {
  public final kind:String;
  public final stiffness:Float;
  public final damping:Float;
  public final inertia:Float;
  /** Full reflected inertia used by an explicit bandwidth policy; null for authored gains and steppers. */
  public final tuningInertia:Null<Float>;
  /** Fraction of static joint load compensated at the equivalent spring: motor feedback leaves reducer sag. */
  public final gravityCompensation:Float;
  /** Whether the shaft drives its load through a spring (a belt, a screw's stretch): then it carries only itself and its rotor. */
  public final compliantLoad:Bool;

  function new(kind:String,
      stiffness:Float,
      damping:Float,
      inertia:Float,
      compliantLoad:Bool,
      gravityCompensation:Float = 0.0,
      ?tuningInertia:Float) {
    this.kind = kind;
    this.stiffness = stiffness;
    this.damping = damping;
    this.inertia = inertia;
    this.tuningInertia = tuningInertia;
    this.gravityCompensation = gravityCompensation;
    this.compliantLoad = compliantLoad;
  }

  /** Resolve the reflected-load spring mode, seconds. A backend with separately
   * solved transmission impulses must also resolve its faster shaft/constraint
   * modes; MuJoCo derives that limit from the native shaft inertia and damping. */
  public function interval():Float return 0.5 * Math.sqrt(inertia / stiffness);

  /** The hold of `actuator` on its shaft, or null for a motor without a model. */
  public static function of(robot:RobotModel, actuator:Actuator):Null<MotorHold> {
    var drive = actuator.drive;
    var derived = actuator.servoBandwidthHz != 0.0 || actuator.servoDampingRatio != 0.0;
    if (derived && (drive == null || drive.servo() == null || actuator.processVelocity != null
      || !(actuator.servoBandwidthHz > 0.0) || !Math.isFinite(actuator.servoBandwidthHz)
      || !(actuator.servoDampingRatio > 0.0) || !Math.isFinite(actuator.servoDampingRatio)
      || actuator.servoStiffness != 0.0 || actuator.servoDamping != 0.0)) {
      throw "Servo bandwidth tuning needs a positive finite bandwidth and damping ratio, without authored gains";
    }
    if (actuator.processVelocity != null || drive == null) return null;
    var shaft:String, ratio:Float;
    switch actuator.transmission {
      case SimpleTransmission(joint, value, _):
        shaft = joint;
        ratio = value;
    }
    var joint = [for (candidate in robot.joints) if (candidate.id == shaft) candidate];
    if (joint.length != 1) throw 'Actuator "${actuator.id}" turns missing joint "$shaft"';
    var stepper = drive.stepper(), servo = drive.servo();
    if (stepper != null && !stepper.hasTorqueData()) return null;
    if (stepper == null && servo == null) return null;
    if (servo != null && !derived && (!(actuator.servoStiffness > 0.0)
      || !(actuator.servoDamping > 0.0))) {
      return null;
    }
    var compliant = robot.followsSpring(shaft);
    var inertia = carried(robot, actuator, drive.rotorInertia, joint[0], ratio, compliant);
    var tuningInertia = derived ? carried(robot, actuator, drive.rotorInertia, joint[0], ratio, false) : inertia;
    if (derived && (!(inertia > 0.0) || !Math.isFinite(inertia) || !(tuningInertia > 0.0)
      || !Math.isFinite(tuningInertia))) {
      throw "Servo bandwidth tuning requires positive finite shaft and reflected load inertia";
    }
    if (stepper != null) {
      var stiffness = series(stepper.holdingTorque * stepper.fullStepsPerRevolution * 0.25 * ratio * ratio,
        actuator.transmissionStiffness);
      return new MotorHold("stepper", stiffness, 2.0 * Math.sqrt(stiffness * inertia), inertia, compliant);
    }
    var omega = 2.0 * Math.PI * actuator.servoBandwidthHz;
    var motorStiffness = derived ? tuningInertia * omega * omega : actuator.servoStiffness * ratio * ratio;
    var motorDamping = derived ? 2.0 * actuator.servoDampingRatio * tuningInertia * omega
      : actuator.servoDamping * ratio * ratio;
    var stiffness = series(motorStiffness, actuator.transmissionStiffness);
    // Low-frequency Kelvin-Voigt motor + elastic reducer: C_eff = C_motor (K_eff / K_motor)^2.
    var attenuation = stiffness / motorStiffness;
    var damping = motorDamping * attenuation * attenuation;
    if (actuator.servoEncoderPlacement != "motor" && actuator.servoEncoderPlacement != "output")
      throw "Servo encoder placement must be motor or output";
    var compensation = actuator.servoEncoderPlacement == "output" ? 1.0 : stiffness / motorStiffness;
    return new MotorHold("servo", stiffness, damping, inertia, compliant, compensation, derived ? tuningInertia : null);
  }

  static function series(motor:Float, transmission:Float):Float {
    if (!Math.isFinite(transmission) || transmission < 0.0)
      throw "Transmission stiffness must be finite and nonnegative";
    return transmission == 0.0 ? motor : 1.0 / (1.0 / motor + 1.0 / transmission);
  }

  /**
   * The inertia the shaft turns, in its coordinate. A compliant load (a belt, a screw's stretch) does not turn with the
   * shaft, so the shaft carries itself and the rotor however heavy the load. A rigid load does: the motor's share of its
   * axis's mass or inertia, reflected through the drive, and the rotor (`DriveLoads`).
   */
  static function carried(robot:RobotModel,
      actuator:Actuator, rotor:Float, shaft:Joint, ratio:Float, compliant:Bool):Float {
    var own = Math.max(robot.turningInertia(shaft), rotor * ratio * ratio);
    if (compliant) return own;
    for (load in DriveLoads.of(robot)) {
      for (motor in load.motors) {
        if (motor.actuator.id == actuator.id) {
          return load.axis == shaft.id ? load.mass : (motor.rotorInertia + motor.share * load.mass
            / (motor.ratio * motor.ratio)) * ratio * ratio;
        }
      }
    }
    return own;
  }
}
