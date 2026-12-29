package materia.robot.model;

import materia.hardware.ActuatorDriveSpec;
import materia.hardware.CylinderDriveSpec;
import materia.hardware.CylinderDriveSpec.CylinderControlSpec;

/**
 * What powers an actuator, and what it can deliver. Steppers and servos fail
 * differently: a stepper that is asked for more torque than its pull-out curve gives loses steps,
 * a servo that is asked for more than its peak torque falls behind or trips. Drive-level
 * behaviour only; current loops and thermal mass are left out.
 */
class ActuatorDrive {
  /** Inertia of the rotor, kg m². */
  public final rotorInertia:Float;
  /** Torque against speed, in the actuator's coordinate units: the limit the plan check works to. */
  public final curve:TorqueSpeedCurve;

  function new(rotorInertia:Float, curve:TorqueSpeedCurve) {
    if (!Math.isFinite(rotorInertia) || rotorInertia < 0.0) throw "Rotor inertia must be finite and non-negative";
    if (curve == null) throw "A drive needs a torque-speed curve";
    this.rotorInertia = rotorInertia;
    this.curve = curve;
  }

  /** The name saved with the drive. */
  public function kind():String throw "ActuatorDrive is abstract";

  /** The largest torque the drive can give at any speed. */
  public function peakTorque():Float return curve.peakTorque();

  public function maxSpeed():Float return curve.maxSpeed();

  /** Stepper fields when this drive has steps; null for other drives. */
  public function stepper():Null<StepperDrive> return null;

  /** Fluid cylinder fields when this drive belongs to a process joint. */
  public function cylinder():Null<CylinderDrive> return null;

  /** Hydraulic phase fields when this drive uses flow control. */
  public function hydraulic():Null<HydraulicDrive> return null;

  /** Pressure-effort pneumatic fields; null for other drives. */
  public function pneumatic():Null<PneumaticDrive> return null;

  /** Servo fields when this drive has a position loop; null for other drives. */
  public function servo():Null<ServoDrive> return null;

  /** Canonical @:wire representation of this drive in SI units. */
  public function toSpec():ActuatorDriveSpec throw "ActuatorDrive is abstract";

  public static function fromSpec(spec:ActuatorDriveSpec):ActuatorDrive return switch spec {
    case Stepper(s):
      StepperDrive(s.fullStepsPerRevolution, s.rotorInertia, s.holdingTorque, TorqueSpeedCurve.unflatten(s.curve));
    case Servo(s):
      ServoDrive(s.ratedTorque,
        s.peakTorque,
        s.ratedSpeed,
        s.maxSpeed,
        s.rotorInertia,
        s.encoderCounts,
        TorqueSpeedCurve.unflatten(s.curve));
    case Cylinder(c, retractedPosition):
      fromCylinderSpec(c, 1.0, retractedPosition);
  };

  /** Build a typed SI cylinder drive from a canonical CylinderDriveSpec, scaling linear quantities by `scale`. */
  public static function fromCylinderSpec(spec:CylinderDriveSpec,
      scale:Float = 1.0, ?retractedPosition:Float):CylinderDrive return switch spec.control {
        case Pneumatic(ratedSpeed, normallyToA, loadHolding):
          PneumaticDrive({
            bore: spec.bore * scale,
            rod: spec.rod * scale,
            stroke: spec.stroke * scale
          },
            ratedSpeed * scale,
            spec.pressurePa,
            {
              supply: spec.supply,
              channelA: spec.channelA,
              channelB: spec.channelB,
              normallyToA: normallyToA,
              extendSign: spec.extendSign
            },
            loadHolding == true);
        case Hydraulic(approachSpeed, workingSpeed, returnSpeed, changePoint):
          final channelB = spec.channelB;
          if (channelB == null) throw "Hydraulic cylinder drive has no return coil";
          HydraulicDrive({
            bore: spec.bore * scale,
            rod: spec.rod * scale,
            stroke: spec.stroke * scale
          },
            spec.pressurePa,
            {
              approachSpeed: approachSpeed * scale,
              workingSpeed: workingSpeed * scale,
              returnSpeed: returnSpeed * scale,
              changePoint: changePoint * scale
            },
            {
              supply: spec.supply,
              channelA: spec.channelA,
              channelB: channelB,
              extendSign: spec.extendSign
            },
            retractedPosition ?? 0.0);
      };
}

/**
 * A stepper: full steps in one turn, holding torque and a pull-out curve of the torque it keeps
 * while stepping at each speed. Microstepping is a property of the driver wiring, so the
 * deployment adds it.
 */
class StepperDrive extends ActuatorDrive {

  public function new(public final fullStepsPerRevolution:Float, rotorInertia:Float, public final holdingTorque:Float,
      pullOut:TorqueSpeedCurve) {
    super(rotorInertia, pullOut);
    if (!Math.isFinite(fullStepsPerRevolution)
      || fullStepsPerRevolution <= 0.0) {
      throw "A stepper needs a positive number of full steps per revolution";
    }
    if (!Math.isFinite(holdingTorque) || holdingTorque < 0.0) throw "Holding torque must be finite and non-negative";
  }

  /** A stepper with a stated step count and no torque ratings. */
  public static function stepsOnly(fullStepsPerRevolution:Float):StepperDrive return StepperDrive(fullStepsPerRevolution,
    0.0,
    0.0,
    TorqueSpeedCurve.flat(0.0, 1.0));

  /** Whether this drive knows its torque, or only its steps. */
  public function hasTorqueData():Bool return holdingTorque > 0.0;

  override public function kind():String return "stepper";
  override public function stepper():Null<StepperDrive> return this;
  override public function toSpec():ActuatorDriveSpec return ActuatorDriveSpec.Stepper({
    fullStepsPerRevolution: fullStepsPerRevolution,
    rotorInertia: rotorInertia,
    holdingTorque: holdingTorque,
    curve: curve.flatten()
  });
}

/**
 * A servo: rated (continuous) and peak torque, rated and maximum speed, rotor inertia, encoder
 * counts per revolution and its torque-speed envelope. Its gains, when authored, are the
 * actuator's `servoStiffness` and `servoDamping`.
 */
class ServoDrive extends ActuatorDrive {
  public final peakTorqueValue:Float;
  public final maxSpeedValue:Float;

  public function new(public final ratedTorque:Float,
      peakTorque:Float,
      public final ratedSpeed:Float,
      maxSpeed:Float,
      rotorInertia:Float,
      public final encoderCounts:Float,
      ?envelope:TorqueSpeedCurve) {
    super(rotorInertia,
      envelope ?? ServoDrive.defaultEnvelope(ratedTorque, peakTorque, ratedSpeed, maxSpeed));
    if (!(ratedTorque > 0.0) || !(peakTorque >= ratedTorque)
      || !(ratedSpeed > 0.0) || !(maxSpeed >= ratedSpeed) || !Math.isFinite(peakTorque) || !Math.isFinite(maxSpeed)) {
      throw "A servo needs 0 < rated torque <= peak torque and 0 < rated speed <= max speed";
    }
    if (!Math.isFinite(encoderCounts) || encoderCounts < 0.0) throw "Encoder counts must be finite and non-negative";
    this.peakTorqueValue = peakTorque;
    this.maxSpeedValue = maxSpeed;
  }

  /**
   * Peak torque up to the rated speed, falling in a straight line to the rated torque at the
   * maximum speed: the usual shape of a servo's intermittent-duty envelope.
   */
  public static function defaultEnvelope(ratedTorque:Float,
      peakTorque:Float, ratedSpeed:Float, maxSpeed:Float):TorqueSpeedCurve {
    if (maxSpeed <= ratedSpeed) return TorqueSpeedCurve.flat(peakTorque, maxSpeed);
    return TorqueSpeedCurve([0.0, ratedSpeed, maxSpeed], [peakTorque, peakTorque, ratedTorque]);
  }

  /**
   * Stiffness a simulation gives this servo when none is authored: its peak torque for a hundredth
   * of a radian of error, N m per rad. An assumption for a stiff positioning servo, not a datasheet value.
   */
  public function defaultStiffness():Float return peakTorqueValue / 0.01;

  /** Damping that goes with `stiffness` when none is authored: a 10 ms damping time, an assumption. */
  public static function defaultDamping(stiffness:Float):Float return stiffness * 0.01;

  override public function kind():String return "servo";
  override public function peakTorque():Float return peakTorqueValue;
  override public function maxSpeed():Float return maxSpeedValue;
  override public function servo():Null<ServoDrive> return this;
  override public function toSpec():ActuatorDriveSpec return ActuatorDriveSpec.Servo({
    ratedTorque: ratedTorque,
    peakTorque: peakTorqueValue,
    ratedSpeed: ratedSpeed,
    maxSpeed: maxSpeedValue,
    rotorInertia: rotorInertia,
    encoderCounts: encoderCounts,
    curve: curve.flatten()
  });
}

/** Double-acting cylinder bore, rod, and stroke dimensions in SI metres. */
typedef CylinderGeometry = {
  bore:Float,
  rod:Float,
  stroke:Float
}

/** Fluid supply, directional valve channels, and sign convention for a cylinder drive. */
typedef CylinderValve = {
  supply:String,
  channelA:String,
  ?channelB:String,
  ?normallyToA:Bool,
  extendSign:Float
}

/** Flow-limited approach, working, and return phase speeds plus change point for a hydraulic cylinder. */
typedef HydraulicPhases = {
  approachSpeed:Float,
  workingSpeed:Float,
  returnSpeed:Float,
  changePoint:Float
}

/** Shared double-acting cylinder dimensions, pressure forces and process channels in SI units. */
class CylinderDrive extends ActuatorDrive {
  public final bore:Float;
  public final rod:Float;
  public final stroke:Float;
  /** The occurrence of the fluid supply that feeds this cylinder's valve; its live pressure scales the forces. */
  public final supply:String;
  public final channelA:String;
  public final channelB:Null<String>;
  public final normallyToA:Bool;
  public final extendSign:Float;

  function new(geometry:CylinderGeometry,
      public final ratedSpeed:Float,
      public final pressurePa:Float,
      valve:CylinderValve) {
    super(0.0, TorqueSpeedCurve.flat(0.0, ratedSpeed));
    final bore = geometry.bore;
    final rod = geometry.rod;
    final stroke = geometry.stroke;
    final supply = valve.supply;
    final channelA = valve.channelA;
    final channelB = valve.channelB;
    final normallyToA = valve.normallyToA ?? false;
    final extendSign = valve.extendSign;
    if (!(bore > rod && rod > 0 && stroke > 0 && ratedSpeed > 0 && pressurePa >= 0) || !Math.isFinite(bore
      + rod + stroke + ratedSpeed + pressurePa) || supply == null || supply == "" || channelA == null
      || channelA == "" || (channelB != null && channelB == "")
      || (extendSign != 1.0 && extendSign != -1.0)) {
      throw "Invalid cylinder drive";
    }
    this.bore = bore;
    this.rod = rod;
    this.stroke = stroke;
    this.supply = supply;
    this.channelA = channelA;
    this.channelB = channelB;
    this.normallyToA = normallyToA;
    this.extendSign = extendSign;
    if (!Math.isFinite(extensionForce() + retractionForce())) throw "Cylinder pressure-area force overflows";
  }

  public function extensionForce():Float return pressurePa * Math.PI * bore * bore / 4.0;
  public function retractionForce():Float return pressurePa * Math.PI * (bore * bore - rod * rod) / 4.0;
  public function extensionSpeed(extension:Float):Float return ratedSpeed;
  public function returningSpeed():Float return ratedSpeed;
  override public function cylinder():Null<CylinderDrive> return this;
  override public function peakTorque():Float return extensionForce();
  override public function maxSpeed():Float return ratedSpeed;
}

/** Pressure effort with a spring-return or latched directional valve. */
class PneumaticDrive extends CylinderDrive {
  /** Declared cross-piloted load checks, not a rigid position lock. */
  public final loadHolding:Bool;

  public function new(geometry:CylinderGeometry,
      ratedSpeed:Float,
      pressurePa:Float,
      valve:CylinderValve,
      loadHolding:Bool = false) {
    super(geometry, ratedSpeed, pressurePa, valve);
    this.loadHolding = loadHolding;
  }
  /** A critically damped end stop: static deflection uses one quarter of the cushion's allowance. */
  public function limitTimeConstant(movingMass:Float, cushionCompression:Float):Float {
    if (!(movingMass > 0.0) || !(cushionCompression > 0.0) || !(extensionForce() > 0.0) || !Math.isFinite(movingMass
      + cushionCompression)) {
      throw "Pneumatic limit needs positive mass and cushion compression";
    }
    return Math.sqrt(movingMass * cushionCompression / extensionForce()) / 2.0;
  }
  override public function pneumatic():Null<PneumaticDrive> return this;
  override public function kind():String return "pneumatic";
  override public function toSpec():ActuatorDriveSpec return ActuatorDriveSpec.Cylinder({
    bore: bore,
    rod: rod,
    stroke: stroke,
    pressurePa: pressurePa,
    channelA: channelA,
    channelB: channelB,
    extendSign: extendSign,
    control: CylinderControlSpec.Pneumatic(ratedSpeed, normallyToA, loadHolding ? true : null),
    supply: supply
  }, null);
}

/** Flow-limited hydraulic cylinder. Coincident coil states close the valve centre. */
class HydraulicDrive extends CylinderDrive {
  public final approachSpeed:Float;
  public final workingSpeed:Float;
  public final returnSpeed:Float;
  public final changePoint:Float;
  /** Joint coordinate at which the cylinder is retracted, in metres. */
  public final retractedPosition:Float;

  public function new(geometry:CylinderGeometry,
      pressurePa:Float,
      phases:HydraulicPhases,
      valve:CylinderValve,
      retractedPosition:Float = 0.0) {
    final approachSpeed = phases.approachSpeed;
    final workingSpeed = phases.workingSpeed;
    final returnSpeed = phases.returnSpeed;
    final changePoint = phases.changePoint;
    super(geometry,
      Math.max(approachSpeed, Math.max(workingSpeed, returnSpeed)),
      pressurePa,
      {
        supply: valve.supply,
        channelA: valve.channelA,
        channelB: valve.channelB,
        normallyToA: false,
        extendSign: valve.extendSign
      });
    if (!(approachSpeed > 0.0 && workingSpeed > 0.0 && returnSpeed > 0.0) || changePoint < 0.0 || changePoint > stroke
      || channelB == null || channelA == channelB || !Math.isFinite(approachSpeed + workingSpeed + returnSpeed
      + changePoint + retractedPosition)) {
      throw "Invalid hydraulic phase speeds, change point or valve channels";
    }
    this.approachSpeed = approachSpeed;
    this.workingSpeed = workingSpeed;
    this.returnSpeed = returnSpeed;
    this.changePoint = changePoint;
    this.retractedPosition = retractedPosition;
  }
  override public function extensionSpeed(extension:Float):Float {
    if (!Math.isFinite(extension)) throw "Hydraulic extension must be finite";
    return extension < changePoint ? approachSpeed : workingSpeed;
  }
  override public function returningSpeed():Float return returnSpeed;
  override public function hydraulic():Null<HydraulicDrive> return this;
  override public function kind():String return "hydraulic";
  override public function toSpec():ActuatorDriveSpec return ActuatorDriveSpec.Cylinder({
    bore: bore,
    rod: rod,
    stroke: stroke,
    pressurePa: pressurePa,
    channelA: channelA,
    channelB: channelB,
    extendSign: extendSign,
    control: CylinderControlSpec.Hydraulic(approachSpeed, workingSpeed, returnSpeed, changePoint),
    supply: supply
  }, retractedPosition);
}
