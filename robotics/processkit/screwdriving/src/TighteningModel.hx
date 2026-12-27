package processkit.screwdriving;

import robotkit.tool.ScrewdriverContract;

/** Geometry and joint response are explicit simulation inputs, never inferred from a torque table. */
typedef TighteningJoint = {
  var leadMm:Float;
  var runDownMm:Float;
  var leadInMm:Float;
  var maximumAxisAngle:Float;
  var springRate:Float;
  var prevailingTorque:Float;
  var stiffnessNmPerRad:Float;
  var stripTorque:Float;
};
/** One sampled screw/axis state. Angle is unwrapped tightening rotation from cycle start. */
struct TighteningInput {
  public final screwPresent:Bool;
  public final vacuum:Bool;
  public final start:Bool;
  public final angle:Float;
  public final strokeMm:Float;
  public final radialErrorMm:Float;
  public final axialErrorMm:Float;
  public final axisAngle:Float;
  /** A damaged lead-in blocks advancement; its measured torque rises with rotation. */
  public final damagedLeadIn:Bool;
}

/** Deterministic torque/angle process, independent of the arm and physics backend. */
class TighteningModel {
  public final program:TighteningProgram;
  public final joint:TighteningJoint;
  public private(set) var reading:ScrewdriverReading = ScrewdriverSensor.idle();
  public private(set) var advanceMm:Float = 0;
  var snugAngle = 0.0;
  var contactRunDownMm = 0.0;
  var engaged = false;
  var hadScrew = false;
  var started = false;
  var lastAngle = 0.0;
  var recontact = false;
  var torqueNm = 0.0;
  var angle = 0.0;
  var shaftSpeed = 0.0;
  var strokeMm = 0.0;
  var phase:Int = ScrewdriverContract.IDLE;
  var result:Int = ScrewdriverContract.NONE;
  var vacuum = false;

  public function new(program:TighteningProgram, joint:TighteningJoint) {
    if (program == null || joint == null) throw "Tightening model needs a program and joint";
    for (value in [
      joint.leadMm,
      joint.leadInMm,
      joint.maximumAxisAngle,
      joint.springRate,
      joint.stiffnessNmPerRad,
      joint.stripTorque
    ]) {
      if (!Math.isFinite(value) || value <= 0) throw "Tightening joint needs finite positive geometry and response";
    }
    if (!Math.isFinite(joint.runDownMm) || joint.runDownMm < 0 || !Math.isFinite(joint.prevailingTorque)
      || joint.prevailingTorque < 0) {
      throw "Tightening joint has invalid run-down or prevailing torque";
    }
    this.program = program;
    this.joint = {
      leadMm: joint.leadMm,
      runDownMm: joint.runDownMm,
      leadInMm: joint.leadInMm,
      maximumAxisAngle: joint.maximumAxisAngle,
      springRate: joint.springRate,
      prevailingTorque: joint.prevailingTorque,
      stiffnessNmPerRad: joint.stiffnessNmPerRad,
      stripTorque: joint.stripTorque
    };
    reset();
  }
  public function reset():Void {
    contactRunDownMm = joint.runDownMm;
    advanceMm = 0;
    snugAngle = 0;
    lastAngle = 0;
    engaged = false;
    hadScrew = false;
    started = false;
    recontact = false;
    torqueNm = 0;
    angle = 0;
    shaftSpeed = 0;
    strokeMm = 0;
    phase = ScrewdriverContract.IDLE;
    result = ScrewdriverContract.NONE;
    vacuum = false;
    reading = snapshot();
  }
  /** Continue a successfully seated joint without losing its calibrated travel or elastic rotation. */
  public function retighten(next:TighteningProgram, qualified:TighteningJoint):TighteningModel {
    if (result != ScrewdriverContract.OK
      || !engaged || !started || advanceMm != contactRunDownMm) {
      throw "Retightening needs a successfully seated screw";
    }
    var resumed = new TighteningModel(next, qualified);
    var other = resumed.joint;
    if (joint.leadMm != other.leadMm || joint.runDownMm != other.runDownMm
      || joint.leadInMm != other.leadInMm || joint.maximumAxisAngle != other.maximumAxisAngle
      || joint.springRate != other.springRate || joint.prevailingTorque != other.prevailingTorque
      || joint.stiffnessNmPerRad != other.stiffnessNmPerRad || joint.stripTorque
      != other.stripTorque) {
      throw "Retightening cannot change the engaged joint's geometry or response";
    }
    if (next.stopAtSeat) throw "Retightening needs a final program, not another head-seat stop";
    if (next.settings.targetTorque <= torqueNm || next.settings.maximumRunDownAngle
      < snugAngle) {
      throw "Retightening needs a higher target and the original run-down allowance";
    }
    resumed.contactRunDownMm = contactRunDownMm;
    resumed.advanceMm = advanceMm;
    resumed.snugAngle = snugAngle;
    resumed.lastAngle = angle;
    resumed.engaged = true;
    resumed.hadScrew = true;
    resumed.started = true;
    resumed.recontact = true;
    resumed.torqueNm = torqueNm;
    resumed.angle = angle;
    resumed.shaftSpeed = 0;
    resumed.strokeMm = 0;
    resumed.phase = ScrewdriverContract.FINAL;
    resumed.result = ScrewdriverContract.NONE;
    resumed.vacuum = false;
    resumed.reading = resumed.snapshot();
    return resumed;
  }
  /**
   * The head bears at `angle` and stops the run-down short of the nominal seat: the parts under it stand where they
   * settled, not at their drawn height. The seat may sit off nominal by as much as the thread's start may, so within the
   * lead-in this measured seat replaces it. A run-down stopped further out is jammed and ends in early high torque.
   */
  public function bearAt(angle:Float):Void {
    if (!Math.isFinite(angle) || angle < lastAngle) throw "A bearing head needs its measured, monotonic angle";
    if (result != ScrewdriverContract.NONE || !engaged || angle >= snugAngle) return;
    var engagementAngle = snugAngle - runDownAngle();
    var travelled = Math.max(0, (angle - engagementAngle) * joint.leadMm / (2 * Math.PI));
    if (contactRunDownMm - travelled > joint.leadInMm) {
      this.angle = angle;
      lastAngle = angle;
      advanceMm = travelled;
      torqueNm = Math.max(joint.prevailingTorque, program.settings.runDownTorqueLimit);
      _ = finish(ScrewdriverContract.EARLY_HIGH_TORQUE);
      return;
    }
    contactRunDownMm = travelled;
    snugAngle = angle;
  }
  public function speed():Float return (result != ScrewdriverContract.NONE
    || !started) ? 0 : (phase == ScrewdriverContract.FINAL
    || phase == ScrewdriverContract.SNUG) ? program.settings.finalSpeed : program.settings.runDownSpeed;

  /** `speed` is the requested rate; the simulation sensor replaces it with measured shaft speed. */
  public function step(input:TighteningInput):ScrewdriverReading {
    if (input == null) throw "Tightening model needs a sampled screw state";
    for (value in [input.angle, input.strokeMm, input.radialErrorMm,
      input.axialErrorMm, input.axisAngle]) {
      if (!Math.isFinite(value)) throw "Tightening sample must be finite";
    }
    if (input.strokeMm < 0
      || input.radialErrorMm < 0 || input.axisAngle < 0) {
      throw "Tightening sample has negative geometry";
    }
    strokeMm = input.strokeMm;
    vacuum = input.vacuum;
    shaftSpeed = 0;
    if (result != ScrewdriverContract.NONE) return commit();
    if (!input.start) return commit();
    if (input.angle < lastAngle) throw "Tightening angle must be monotonic; reverse is a separate operation";
    var delta = input.angle - lastAngle;
    lastAngle = input.angle;
    angle = input.angle;
    if (!started) {
      started = true;
      if (!input.screwPresent) return finish(ScrewdriverContract.NO_SCREW);
      hadScrew = true;
      phase = ScrewdriverContract.ENGAGE;
    }
    if (hadScrew && (!input.screwPresent || !input.vacuum)) return finish(ScrewdriverContract.SCREW_LOST);
    var settings = program.settings;
    var expectedRunDownAngle = runDownAngle();
    var force = joint.springRate * input.strokeMm;
    var minimumForce = joint.springRate * settings.minimumStroke;
    var maximumForce = joint.springRate * settings.maximumStroke;
    if (engaged
      && (force < minimumForce - 1e-9 || force > maximumForce + 1e-9)) {
      return finish(ScrewdriverContract.NO_START);
    }
    if (recontact) {
      if (input.radialErrorMm > joint.leadInMm
        || input.axisAngle > joint.maximumAxisAngle) {
        return finish(ScrewdriverContract.NO_START);
      }
      recontact = false;
    }
    if (!engaged) {
      if (input.radialErrorMm > joint.leadInMm || Math.abs(input.axialErrorMm) > joint.leadInMm
        || input.axisAngle > joint.maximumAxisAngle || force < minimumForce - 1e-9 || force > maximumForce + 1e-9) {
        torqueNm = 0;
        if (input.angle >= settings.maximumRunDownAngle) {
          angle = settings.maximumRunDownAngle;
          return finish(ScrewdriverContract.NO_START);
        }
        shaftSpeed = settings.runDownSpeed;
        return commit();
      }
      if (input.damagedLeadIn) {
        var crossAngle = Math.max(0, (settings.runDownTorqueLimit - joint.prevailingTorque) / joint.stiffnessNmPerRad);
        if (crossAngle <= settings.maximumRunDownAngle && input.angle >= crossAngle) {
          angle = crossAngle;
          torqueNm = Math.max(joint.prevailingTorque, settings.runDownTorqueLimit);
          return finish(crossAngle
            < expectedRunDownAngle ? ScrewdriverContract.CROSS_THREAD : ScrewdriverContract.NO_START);
        }
        angle = Math.min(input.angle, settings.maximumRunDownAngle);
        torqueNm = joint.prevailingTorque + angle * joint.stiffnessNmPerRad;
        if (input.angle >= settings.maximumRunDownAngle) return finish(ScrewdriverContract.NO_START);
        shaftSpeed = settings.runDownSpeed;
        return commit();
      }
      // A screw caught within the lead-in can start above or below the nominal
      // entry. Its seat stays fixed; that measured offset changes the travel to it.
      contactRunDownMm = Math.max(0, joint.runDownMm - input.axialErrorMm);
      engaged = true;
      expectedRunDownAngle = runDownAngle();
      // Rotation spent slipping before engagement cannot advance the screw.
      snugAngle = input.angle - delta + expectedRunDownAngle;
    }
    phase = ScrewdriverContract.RUN_DOWN;
    torqueNm = joint.prevailingTorque;
    if (torqueNm > settings.runDownTorqueLimit) {
      angle = snugAngle - expectedRunDownAngle;
      return finish(ScrewdriverContract.EARLY_HIGH_TORQUE);
    }
    var stopAngle = Math.min(input.angle, Math.min(snugAngle, settings.maximumRunDownAngle));
    advanceMm = stopAngle >= snugAngle ? contactRunDownMm : Math.max(0,
      (stopAngle - (snugAngle - expectedRunDownAngle)) * joint.leadMm / (2 * Math.PI));
    if (snugAngle > settings.maximumRunDownAngle && input.angle >= settings.maximumRunDownAngle) {
      angle = settings.maximumRunDownAngle;
      return finish(ScrewdriverContract.RUN_DOWN_TOO_LONG);
    }
    if (input.angle < snugAngle) {
      shaftSpeed = settings.runDownSpeed;
      return commit();
    }
    if (program.stopAtSeat) {
      angle = snugAngle;
      phase = ScrewdriverContract.SNUG;
      if (joint.stripTorque <= joint.prevailingTorque) {
        torqueNm = 0;
        return finish(ScrewdriverContract.STRIPPED);
      }
      return finish(ScrewdriverContract.OK);
    }
    var finalAngle = Math.max(0, input.angle - snugAngle);
    phase = finalAngle == 0 ? ScrewdriverContract.SNUG : ScrewdriverContract.FINAL;
    var targetAngle = (settings.targetTorque - joint.prevailingTorque) / joint.stiffnessNmPerRad;
    var stripAngle = Math.max(0, (joint.stripTorque - joint.prevailingTorque) / joint.stiffnessNmPerRad);
    // Resolve the first threshold crossed, so a large sample cannot skip a window or a stop.
    if (stripAngle <= targetAngle && stripAngle <= settings.maximumAngle && finalAngle >= stripAngle) {
      angle = snugAngle + stripAngle;
      torqueNm = 0;
      return finish(ScrewdriverContract.STRIPPED);
    }
    if (targetAngle <= settings.maximumAngle && finalAngle >= targetAngle) {
      angle = snugAngle + targetAngle;
      torqueNm = settings.targetTorque;
      return finish(targetAngle
        < settings.minimumAngle ? ScrewdriverContract.ANGLE_OUT_OF_WINDOW : ScrewdriverContract.OK);
    }
    if (finalAngle >= settings.maximumAngle) {
      angle = snugAngle + settings.maximumAngle;
      torqueNm = joint.prevailingTorque + settings.maximumAngle * joint.stiffnessNmPerRad;
      return finish(ScrewdriverContract.ANGLE_OUT_OF_WINDOW);
    }
    torqueNm = joint.prevailingTorque + finalAngle * joint.stiffnessNmPerRad;
    shaftSpeed = settings.finalSpeed;
    return commit();
  }
  /** Reversing first unloads the final elastic angle, then backs out by the thread lead. */
  public function advanceAtAngle(angle:Float):Float {
    if (!Math.isFinite(angle) || angle < 0) throw "Screw reversal needs a finite nonnegative angle";
    if (!engaged) return 0;
    var engagementAngle = snugAngle - runDownAngle();
    return Math.min(advanceMm, Math.max(0, (angle - engagementAngle) * joint.leadMm / (2 * Math.PI)));
  }
  function runDownAngle():Float return contactRunDownMm * 2 * Math.PI / joint.leadMm;
  function finish(outcome:Int):ScrewdriverReading {
    result = outcome;
    phase = ScrewdriverContract.COMPLETE;
    shaftSpeed = 0;
    return commit();
  }
  function snapshot():ScrewdriverReading return new ScrewdriverReading(torqueNm:,
    angle:,
    speed: shaftSpeed,
    strokeMm:,
    phase:,
    result:,
    vacuum:);
  function commit():ScrewdriverReading {
    reading = snapshot();
    return snapshot();
  }
}
