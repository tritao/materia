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
import robotkit.spatial.Transform3;

typedef SeatingContactObservation = {
  timeSeconds:Float, available:Bool, supportForceN:Float, positionErrorM:Float, angleErrorRad:Float,
  /** Mount frames in HandlingPlanRunner.FRAME, from the same capture as the load. */
  ?actualMount:Transform3, ?targetMount:Transform3,
  /** Diagnostic solver-applied interval loads; never substituted for release feedback. */
  ?appliedMeanSupportForceN:Float, ?appliedPeakPairLoadN:Float, ?appliedIntervalSeconds:Float, ?appliedSubstepCount:Int
};
typedef SeatingRecoveryAttempt = {attempt:Int, timeSeconds:Float, positionErrorM:Float, angleErrorRad:Float, goal:Pose3};
typedef SeatingForceEvidence = {targetForceN:Float, measuredForceN:Float, stableSeconds:Float, observationCount:Int,
  lowerM:Float, upperM:Float, entry:Pose3, goal:Pose3};
typedef SeatingForceProgress = {timeSeconds:Float, measuredForceN:Null<Float>,stableSeconds:Float,observationCount:Int,
  actualTool:Pose3,referenceTool:Pose3,failure:Null<String>,?actualMount:Transform3,
  ?appliedMeanSupportForceN:Float, ?appliedPeakPairLoadN:Float, ?appliedIntervalSeconds:Float, ?appliedSubstepCount:Int};
private enum ContactPlacePhase {Idle; Searching; Braking; Retracting; Recovering; Regulating; ForceHandoff; Releasing; Complete; Failed;}

/** Planned transport and a slow final search; measured support owns release, never a path event at nominal depth. */
class ContactPlaceRunner implements robotkit.skill.HandlingRunner {
  public final base:HandlingPlanRunner;
  final observe:Void->SeatingContactObservation;
  final now:Void->Float;
  final parameters:ContactSeatParameters;
  final makeForce:Null<SeatingForceWindow->AxialForceRunner>;
  var force:Null<AxialForceRunner>;
  var forceWindow:Null<SeatingForceWindow>;
  var forceEvidence:Null<SeatingForceEvidence>;
  var forceProgressRecord:Null<SeatingForceProgress>;
  public var forceProgress(get,never):Null<SeatingForceProgress>;
  function get_forceProgress():Null<SeatingForceProgress> return forceProgressRecord == null ? null : {
    timeSeconds:forceProgressRecord.timeSeconds,measuredForceN:forceProgressRecord.measuredForceN,
    stableSeconds:forceProgressRecord.stableSeconds,observationCount:forceProgressRecord.observationCount,
    actualTool:forceProgressRecord.actualTool,referenceTool:forceProgressRecord.referenceTool,failure:forceProgressRecord.failure,
    actualMount:forceProgressRecord.actualMount,
    appliedMeanSupportForceN:forceProgressRecord.appliedMeanSupportForceN,
    appliedPeakPairLoadN:forceProgressRecord.appliedPeakPairLoadN,appliedIntervalSeconds:forceProgressRecord.appliedIntervalSeconds,appliedSubstepCount:forceProgressRecord.appliedSubstepCount};
  public var regulatedSeat(get,never):Null<SeatingForceEvidence>;
  function get_regulatedSeat():Null<SeatingForceEvidence> return forceEvidence == null ? null : {
    targetForceN:forceEvidence.targetForceN, measuredForceN:forceEvidence.measuredForceN,
    stableSeconds:forceEvidence.stableSeconds, observationCount:forceEvidence.observationCount,
    lowerM:forceEvidence.lowerM, upperM:forceEvidence.upperM, entry:forceEvidence.entry, goal:forceEvidence.goal};
  var phase:ContactPlacePhase = Idle;
  var error:Null<String>;
  var above:Null<Pose3>;
  var stoppedAt:Int64 = Int64.ofInt(0);
  var stoppingFailure:Null<String> = null;
  var searchExhausted:Bool = false;
  var contactDeadline:Null<Float>;
  /** Continuations after transient support unloaded during the measured stop. */
  public var searchResumptions(default, null):Int = 0;
  var original:Null<Pose3>;
  var goal:Null<Pose3>;
  var lift:Vec3 = new Vec3(0, 0, 1);
  var reapproach:Null<SeatingReapproach>;
  final recoveryRecords:Array<SeatingRecoveryAttempt> = [];
  public var recoveries(get, never):Array<SeatingRecoveryAttempt>;
  function get_recoveries():Array<SeatingRecoveryAttempt> return [for (record in recoveryRecords)
    {attempt: record.attempt, timeSeconds: record.timeSeconds, positionErrorM: record.positionErrorM,
      angleErrorRad: record.angleErrorRad, goal: record.goal}];
  public var measuredSeat(default, null):Null<SeatingContactObservation>;

  public function new(base:HandlingPlanRunner, observe:Void->SeatingContactObservation, now:Void->Float,
      parameters:ContactSeatParameters, ?makeForce:SeatingForceWindow->AxialForceRunner) {
    if (base == null || observe == null || now == null || parameters == null ||
        parameters.searchDistance >= base.approachHeight || parameters.searchSpeed > base.contactSpeed ||
        (parameters.recovery != null && (parameters.recovery.clearance >= base.approachHeight ||
          parameters.recovery.maxTranslation >= base.approachHeight)))
      throw "Contact placement needs a bounded slow search inside its checked approach";
    if ((parameters.regulation == null) != (makeForce == null))
      throw "Contact placement force policy and exclusive servo factory must be supplied together";
    this.base = base; this.observe = observe; this.now = now;
    this.parameters = parameters;
    this.makeForce = makeForce;
  }
  public function run(contact:Vec3, hold:Bool, ?orientation:Quat, ?approach:Vec3):Void {
    if (contact == null || hold || orientation == null || running()) throw "Contact placement requires an idle runner and fixed release orientation";
    lift = approach == null ? new Vec3(0, 0, 1) : approach.normalized();
    function pose(point:Vec3):Pose3 return new Pose3(point.x, point.y, point.z, orientation.x, orientation.y, orientation.z, orientation.w);
    above = pose(contact.add(lift.scale(base.approachHeight)));
    original = pose(contact); goal = original;
    recoveryRecords.resize(0);
    searchExhausted = false; contactDeadline = null; searchResumptions = 0;
    error = null; measuredSeat = null; phase = Searching;
    reapproach = null; forceEvidence = null; forceWindow = null; forceProgressRecord = null;
    try base.motion.run(new MotionProgram([
      MoveL(above, HandlingPlanRunner.FRAME, base.travelSpeed, ExactStop, Interpolated),
      MoveL(pose(contact.add(lift.scale(parameters.searchDistance))), HandlingPlanRunner.FRAME, base.contactSpeed, ExactStop, Fixed),
      MoveL(raised(original, -parameters.overtravel), HandlingPlanRunner.FRAME, parameters.searchSpeed, ExactStop, Fixed)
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
    available: value.available, supportForceN: value.supportForceN, positionErrorM: value.positionErrorM, angleErrorRad: value.angleErrorRad,
    actualMount: value.actualMount, targetMount: value.targetMount,
    appliedMeanSupportForceN:value.appliedMeanSupportForceN,appliedPeakPairLoadN:value.appliedPeakPairLoadN,
    appliedIntervalSeconds:value.appliedIntervalSeconds,appliedSubstepCount:value.appliedSubstepCount};
  function brake(atBound:Bool = false):Void {
    searchExhausted = atBound;
    // A finite contact-acquisition window prevents endless touch/unload chatter.
    // Resuming never extends the authored absolute search endpoint or this window.
    if (contactDeadline == null) contactDeadline = now()+parameters.contactWindowSeconds;
    // Contact acquisition is a normal bounded stop along the existing search
    // path. Replacing all references with deflected measured joints here can
    // drive further into the fixture and abruptly change alignment.
    base.motion.abort();
    stoppingFailure = base.motion.failure;
    stoppedAt = base.motion.robot.snapshot().sourceTimestampNs; phase = Braking;
  }
  function continueSearch():Void {
    base.motion.reset();
    base.motion.run(new MotionProgram([
      MoveL(raised(goal, -parameters.overtravel), HandlingPlanRunner.FRAME, parameters.searchSpeed, ExactStop, Fixed)
    ], base.configuration));
    searchResumptions++;
    phase = Searching;
  }
  function raised(pose:Pose3, distance:Float):Pose3 return new Pose3(pose.x+lift.x*distance, pose.y+lift.y*distance,
    pose.z+lift.z*distance, pose.qx, pose.qy, pose.qz, pose.qw);
  function release(seat:SeatingContactObservation):Void {
    measuredSeat = retained(seat);
    base.motion.reset();
    base.motion.run(new MotionProgram([
      SetOutput(base.channel, Digital(false)), Dwell(base.dwell),
      MoveL(above, HandlingPlanRunner.FRAME, base.contactSpeed, ExactStop, Fixed)
    ], base.configuration));
    phase = Releasing;
  }
  /** Active cancellation holds measured joints without depending on another owner update. */
  function stopForce():Void {
    var active = force;
    if (active == null) return;
    // The child already completed its observed stop and owns its terminal
    // hold reference. Disposing that owner must not introduce a second,
    // discontinuous rebase to all measured joint positions.
    if (active.stopped) {
      active.servo.dispose(); force = null; return;
    }
    active.cancel();
    var snapshot = base.motion.robot.snapshot();
    try base.motion.robot.submit(JointTargets([for (i in base.motion.jointIndices)
      JointTarget.position(i,snapshot.positions.get(i))],null)) catch (failure:Dynamic) {
      active.servo.dispose(); force = null; throw failure;
    }
    active.servo.dispose(); force = null;
  }
  function recover(seat:SeatingContactObservation):Void {
    var policy = parameters.recovery;
    if (policy == null) throw "Seating search reached its bound without aligned fixture support";
    if (seat.positionErrorM <= parameters.positionTolerance && seat.angleErrorRad <= parameters.angleTolerance)
      throw "Seating support was absent at the aligned search bound";
    var snapshot = base.motion.robot.snapshot();
    var current = base.motion.compiler.solver.forward([for (i in base.motion.jointIndices) snapshot.positions.get(i)]);
    var correction = new SeatingReapproach(policy, recoveryRecords.length+1, original, current, seat.actualMount, seat.targetMount, lift);
    goal = correction.goal;
    contactDeadline = null; searchExhausted = false;
    reapproach = correction;
    recoveryRecords.push({attempt: recoveryRecords.length+1, timeSeconds: seat.timeSeconds,
      positionErrorM: seat.positionErrorM, angleErrorRad: seat.angleErrorRad, goal: goal});
    above = raised(goal, base.approachHeight);
    base.motion.reset();
    base.motion.run(new MotionProgram([
      MoveL(correction.retract, HandlingPlanRunner.FRAME, base.contactSpeed, ExactStop, Fixed)
    ], base.configuration));
    phase = Retracting;
  }
  public function update(dt:Float):Void {
    if (!running()) return;
    try {
      if (!Math.isFinite(dt) || dt <= 0) throw "Contact placement needs a finite positive update interval";
      if ((phase == Searching || phase == Braking || phase == Regulating || phase == ForceHandoff) && contactDeadline != null && now() > contactDeadline)
        throw "Seating contact acquisition did not settle within its bounded search window";
      switch phase {
        case Searching:
          var seat = measurement();
          if (seat.supportForceN >= parameters.minimumSupportForceN) {
            brake();
          } else {
            base.motion.update(dt);
            if (base.motion.failure != null) throw base.motion.failure;
            if (base.motion.completed) brake(true);
          }
        case Braking:
          // The trajectory owner must observe rest and drain its stopping
          // session before a release, reapproach or servo can take ownership.
          base.motion.update(dt);
          if (base.motion.failure != stoppingFailure && base.motion.failure != null)
            throw base.motion.failure;
          var snapshot = base.motion.robot.snapshot();
          if (snapshot.sourceTimestampNs <= stoppedAt) return;
          if (snapshot.sourceTimestampNs - stoppedAt > Int64.fromFloat(2e9)) throw "Seating contact stop did not settle within two seconds";
          if (snapshot.trajectoryActive) return;
          for (i in base.motion.jointIndices) if (Math.abs(snapshot.velocities.get(i)) > 1e-4) return;
          if (base.motion.sessionState() != SessionState.Idle) return;
          var seat = measurement();
          if (!seated(seat)) {
            if (!searchExhausted && seat.positionErrorM <= parameters.positionTolerance && seat.angleErrorRad <= parameters.angleTolerance)
              continueSearch();
            else recover(seat);
            return;
          }
          if (makeForce == null) release(seat);
          else {
            var current = base.motion.compiler.solver.forward([for (i in base.motion.jointIndices) snapshot.positions.get(i)]);
            forceWindow = new SeatingForceWindow(goal,current,lift.scale(-1),parameters.searchDistance,parameters.overtravel);
            var targetMount:Transform3 = cast seat.targetMount;
            if (targetMount == null || forceWindow.press.dot(targetMount.rotation.rotate(new Vec3(0,1,0))) > -Math.cos(parameters.angleTolerance))
              throw "Seating force regulation needs its press axis opposed to the measured fixture support normal";
            base.motion.reset();
            force = makeForce(forceWindow);
            if (force == null) throw "Seating force factory did not provide its exclusive servo owner";
            phase = Regulating;
          }
        case Regulating:
          var active:AxialForceRunner = cast force;
          var seat = measurement();
          if (seat.positionErrorM > parameters.positionTolerance || seat.angleErrorRad > parameters.angleTolerance)
            throw "Seating support alignment was lost during force regulation";
          active.update();
          var snapshot = base.motion.robot.snapshot();
          forceProgressRecord = {timeSeconds:now(),measuredForceN:active.lastForceN,stableSeconds:active.stableSeconds,
            observationCount:active.observationCount,failure:active.failure,
            actualMount:seat.actualMount,
            appliedMeanSupportForceN:seat.appliedMeanSupportForceN,appliedPeakPairLoadN:seat.appliedPeakPairLoadN,
            appliedIntervalSeconds:seat.appliedIntervalSeconds,appliedSubstepCount:seat.appliedSubstepCount,
            actualTool:base.motion.compiler.solver.forward([for (i in base.motion.jointIndices) snapshot.positions.get(i)]),
            referenceTool:base.motion.compiler.solver.forward([for (i in base.motion.jointIndices) snapshot.setpointPositions.get(i)])};
          if (!active.stopped) return;
          if (!active.completed()) throw active.failure == null ? "Seating force regulation stopped without acceptance" : active.failure;
          seat = measurement();
          if (!seated(seat)) throw "Seating support and alignment must remain valid after force regulation stops";
          var policy:SeatingForcePolicy = cast parameters.regulation, window:SeatingForceWindow = cast forceWindow;
          var load:Float = cast active.lastForceN;
          if (!Math.isFinite(load) || Math.abs(load-policy.targetForceN) > policy.toleranceN ||
              Math.abs(seat.supportForceN-policy.targetForceN) > policy.toleranceN)
            throw "Seating force regulation lost its load band before release";
          forceEvidence = {targetForceN:policy.targetForceN,measuredForceN:load,stableSeconds:active.stableSeconds,
            observationCount:active.observationCount,lowerM:window.lowerM,upperM:window.upperM,entry:window.entry,goal:window.goal};
          active.servo.dispose(); force = null;
          // The terminal servo update queued a position hold. A fresh owner
          // tick must apply it before the runtime can accept a planned program.
          stoppedAt = snapshot.sourceTimestampNs; phase = ForceHandoff;
        case ForceHandoff:
          var snapshot = base.motion.robot.snapshot();
          if (snapshot.sourceTimestampNs <= stoppedAt) return;
          if (snapshot.sourceTimestampNs-stoppedAt > Int64.fromFloat(2e9))
            throw "Seating force handoff did not settle within two seconds";
          if (snapshot.trajectoryActive) throw "Seating force handoff encountered unexpected planned motion";
          for (i in base.motion.jointIndices) if (Math.abs(snapshot.velocities.get(i)) > 1e-4) return;
          var seat = measurement(), policy:SeatingForcePolicy = cast parameters.regulation;
          if (!seated(seat) || policy == null || Math.abs(seat.supportForceN-policy.targetForceN) > policy.toleranceN)
            throw "Seating force handoff lost its supported alignment or load band before release";
          release(seat);
        case Retracting:
          base.motion.update(dt);
          if (base.motion.failure != null) throw base.motion.failure;
          if (base.motion.completed) {
            var correction:SeatingReapproach = cast reapproach;
            var policy:SeatingRecoveryPolicy = cast parameters.recovery;
            if (correction == null || policy == null) throw "Seating recovery lost its bounded correction";
            var snapshot = base.motion.robot.snapshot();
            if (snapshot.trajectoryActive) return;
            for (i in base.motion.jointIndices) if (Math.abs(snapshot.velocities.get(i)) > 1e-4) return;
            var current = base.motion.compiler.solver.forward([for (i in base.motion.jointIndices) snapshot.positions.get(i)]);
            if (new Vec3(current.x-correction.retract.x, current.y-correction.retract.y, current.z-correction.retract.z).dot(lift) < -parameters.positionTolerance)
              throw "Seating recovery did not reach its clearance";
            // Start the authored orientation path at the controller's actual planned configuration,
            // rather than an ideal Cartesian endpoint which IK may reach only within tolerance.
            var start = base.motion.compiler.solver.forward([for (i in base.motion.jointIndices) snapshot.setpointPositions.get(i)]);
            base.motion.reset();
            base.motion.run(new MotionProgram([
              correction.alignmentOp(base.contactSpeed, policy.maxAngularSpeed, parameters.positionTolerance, parameters.angleTolerance, start),
              MoveL(raised(goal, parameters.searchDistance), HandlingPlanRunner.FRAME, base.contactSpeed, ExactStop, Fixed)
            ], base.configuration));
            phase = Recovering;
          }
        case Recovering:
          base.motion.update(dt);
          if (base.motion.failure != null) throw base.motion.failure;
          if (base.motion.completed) {
            base.motion.reset();
            base.motion.run(new MotionProgram([
              MoveL(raised(goal, -parameters.overtravel), HandlingPlanRunner.FRAME, parameters.searchSpeed, ExactStop, Fixed)
            ], base.configuration));
            phase = Searching;
          }
        case Releasing:
          base.motion.update(dt);
          if (base.motion.failure != null) throw base.motion.failure;
          if (base.motion.completed) phase = Complete;
        case _:
      }
    } catch (failure:Dynamic) {
      var message = Std.string(failure);
      try stopForce() catch (stopError:Dynamic) message += '; force stop: ${Std.string(stopError)}';
      base.motion.abort(); error = message; phase = Failed;
    }
  }
  public function abort():Void {
    try stopForce() catch (stopError:Dynamic) {
      base.motion.abort(); phase = Failed; error = 'Contact placement aborted; force stop: ${Std.string(stopError)}'; throw stopError;
    }
    base.motion.abort(); phase = Failed; error = "Contact placement aborted";
  }
  public function running():Bool return phase == Searching || phase == Braking || phase == Retracting || phase == Recovering || phase == Regulating || phase == ForceHandoff || phase == Releasing;
  public function completed():Bool return phase == Complete;
  public function failure():Null<String> return error;
  public function phaseName():String return Std.string(phase);
}
