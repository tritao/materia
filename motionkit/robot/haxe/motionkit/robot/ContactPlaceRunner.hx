package motionkit.robot;

import motionkit.kinematics.Pose3;
import motionkit.program.MotionProgram;
import motionkit.program.MotionOp;
import motionkit.program.Blend;
import motionkit.path.OrientationPolicy;
import motionkit.event.EventValue;
import robotkit.spatial.Vec3;
import robotkit.spatial.Quat;
import robotkit.core.RobotCommand;
import robotkit.core.JointTarget;
import haxe.Int64;

typedef SeatingContactObservation = {timeSeconds:Float, available:Bool, supportForceN:Float, positionErrorM:Float, angleErrorRad:Float};
private enum ContactPlacePhase {Idle; Searching; Braking; Releasing; Complete; Failed;}

/** Planned transport and a slow final search; measured support owns release, never a path event at nominal depth. */
class ContactPlaceRunner implements robotkit.skill.HandlingRunner {
  public final base:HandlingPlanRunner;
  final observe:Void->SeatingContactObservation;
  final now:Void->Float;
  final parameters:ContactSeatParameters;
  var phase:ContactPlacePhase = Idle;
  var error:Null<String>;
  var above:Null<Pose3>;
  var stoppedAt:Int64 = Int64.ofInt(0);
  public var measuredSeat(default, null):Null<SeatingContactObservation>;

  public function new(base:HandlingPlanRunner, observe:Void->SeatingContactObservation, now:Void->Float,
      parameters:ContactSeatParameters) {
    if (base == null || observe == null || now == null || parameters == null ||
        parameters.searchDistance >= base.approachHeight || parameters.searchSpeed > base.contactSpeed)
      throw "Contact placement needs a bounded slow search inside its checked approach";
    this.base = base; this.observe = observe; this.now = now;
    this.parameters = parameters;
  }
  public function run(contact:Vec3, hold:Bool, ?orientation:Quat, ?approach:Vec3):Void {
    if (contact == null || hold || orientation == null || running()) throw "Contact placement requires an idle runner and fixed release orientation";
    var lift = approach == null ? new Vec3(0, 0, 1) : approach.normalized();
    function pose(point:Vec3):Pose3 return new Pose3(point.x, point.y, point.z, orientation.x, orientation.y, orientation.z, orientation.w);
    above = pose(contact.add(lift.scale(base.approachHeight)));
    error = null; measuredSeat = null; phase = Searching;
    try base.motion.run(new MotionProgram([
      MoveL(above, HandlingPlanRunner.FRAME, base.travelSpeed, ExactStop, Interpolated),
      MoveL(pose(contact.add(lift.scale(parameters.searchDistance))), HandlingPlanRunner.FRAME, base.contactSpeed, ExactStop, Fixed),
      MoveL(pose(contact), HandlingPlanRunner.FRAME, parameters.searchSpeed, ExactStop, Fixed)
    ], base.configuration)) catch (failure:Dynamic) {
      try base.motion.abort() catch (_:Dynamic) {}
      error = Std.string(failure); phase = Failed; throw failure;
    }
  }
  function measurement():SeatingContactObservation {
    var value = observe(), time = now();
    if (value == null || !value.available || !Math.isFinite(value.timeSeconds) || !Math.isFinite(time) ||
        value.timeSeconds > time + 1e-9 || time - value.timeSeconds > parameters.maxObservationAgeSeconds + 1e-9)
      throw "Contact feedback: seating contact measurement is unavailable or stale";
    if (!Math.isFinite(value.supportForceN) || !Math.isFinite(value.positionErrorM) || !Math.isFinite(value.angleErrorRad) ||
        value.positionErrorM < 0 || value.angleErrorRad < 0) throw "Contact feedback: invalid seating measurements";
    return value;
  }
  function seated(value:SeatingContactObservation):Bool return value.supportForceN >= parameters.minimumSupportForceN &&
    value.positionErrorM <= parameters.positionTolerance && value.angleErrorRad <= parameters.angleTolerance;
  function retained(value:SeatingContactObservation):SeatingContactObservation return {timeSeconds: value.timeSeconds,
    available: value.available, supportForceN: value.supportForceN, positionErrorM: value.positionErrorM, angleErrorRad: value.angleErrorRad};
  public function update(dt:Float):Void {
    if (!running()) return;
    try {
      if (!Math.isFinite(dt) || dt <= 0) throw "Contact placement needs a finite positive update interval";
      switch phase {
        case Searching:
          var seat = measurement();
          if (seated(seat)) {
            measuredSeat = retained(seat);
            base.motion.abort();
            var snapshot = base.motion.robot.snapshot();
            base.motion.robot.submit(JointTargets([for (i in base.motion.jointIndices) JointTarget.position(i, snapshot.positions.get(i))], null));
            stoppedAt = snapshot.sourceTimestampNs; phase = Braking;
          } else {
            base.motion.update(dt);
            if (base.motion.failure != null) throw base.motion.failure;
            if (base.motion.completed) throw "Seating search reached its bound without aligned fixture support";
          }
        case Braking:
          var snapshot = base.motion.robot.snapshot();
          if (snapshot.sourceTimestampNs <= stoppedAt) return;
          if (snapshot.sourceTimestampNs - stoppedAt > Int64.fromFloat(2e9)) throw "Seating contact stop did not settle within two seconds";
          if (snapshot.trajectoryActive) return;
          for (i in base.motion.jointIndices) if (Math.abs(snapshot.velocities.get(i)) > 1e-4) return;
          var seat = measurement();
          if (!seated(seat)) throw "Seating support or alignment was lost before release";
          measuredSeat = retained(seat);
          base.motion.reset();
          base.motion.run(new MotionProgram([
            SetOutput(base.channel, Digital(false)), Dwell(base.dwell),
            MoveL(above, HandlingPlanRunner.FRAME, base.contactSpeed, ExactStop, Fixed)
          ], base.configuration));
          phase = Releasing;
        case Releasing:
          base.motion.update(dt);
          if (base.motion.failure != null) throw base.motion.failure;
          if (base.motion.completed) phase = Complete;
        case _:
      }
    } catch (failure:Dynamic) {base.motion.abort(); error = Std.string(failure); phase = Failed;}
  }
  public function abort():Void {base.motion.abort(); phase = Failed; error = "Contact placement aborted";}
  public function running():Bool return phase == Searching || phase == Braking || phase == Releasing;
  public function completed():Bool return phase == Complete;
  public function failure():Null<String> return error;
}
