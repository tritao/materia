import materia.process.screwdriving.FasteningRunReport;
import materia.process.screwdriving.ScrewEntrySearch;
import materia.process.screwdriving.ScrewPlan;
import materia.process.screwdriving.ScrewdriverOutputs;
import materia.process.screwdriving.ScrewdriverReading;
import materia.process.screwdriving.ScrewdriverSensor;
import materia.process.screwdriving.ScrewdrivingMotion;
import materia.process.screwdriving.ScrewdrivingRunner;
import materia.process.screwdriving.FasteningRunReport.FasteningPass;
import materia.process.screwdriving.FasteningRunReport.ScrewDisposition;
import materia.process.screwdriving.skill.DriveFastening;
import materia.robot.core.RobotSnapshot;
import materia.robot.skill.ResumableSkill;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillLifecycle;
import materia.robot.skill.SkillResult;
import materia.robot.skill.SkillStatus;
import materia.robot.tool.ScrewdriverContract;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

private class RecoveryOutputs implements ScrewdriverOutputs {
  public var startOn = false;
  public var reverseOn = false;
  public var vacuumOn = false;
  public function new() {}
  public function selectProgram(slot:Int):Void {}
  public function start(on:Bool):Void startOn = on;
  public function reverse(on:Bool):Void reverseOn = on;
  public function vacuum(on:Bool):Void vacuumOn = on;
}
private class RecoveryMotion implements ScrewdrivingMotion {
  public final targets:Array<Transform3> = [];
  public final contacts:Array<Bool> = [];
  public var problem:Null<String> = null;
  var done = false;
  var idle = true;
  var stopping = false;
  public var stopWait = 0;
  public var stopRequests = 0;
  public var synchronizations = 0;
  public function new() {}
  public function move(target:Transform3, contact:Bool):Void {
    targets.push(target);
    contacts.push(contact);
    done = false;
    idle = false;
  }
  public function update(dt:Float):Void {
    if (stopping) {
      if (stopWait-- <= 0) {
        stopping = false;
        idle = true;
      }
    } else {
      done = true;
      idle = true;
    }
  }
  public function completed():Bool return done;
  public function failure():Null<String> return problem;
  public function synchronize():Void synchronizations++;
  public function stop():Void {
    stopRequests++;
    stopping = true;
    done = false;
    idle = false;
  }
  public function stopped():Bool return idle && problem == null;
  public function resetAfterSafety():Void {
    done = false;
    idle = true;
  }
  public function abort():Void {
    done = false;
    idle = false;
  }
}
private class FailedEntrySearch implements ScrewEntrySearch {
  public var problem:Null<String> = null;
  var active = false;
  public function new() {}
  public function start():Void active = true;
  public function update(screwHeld:Bool):Void {
    active = false;
    problem = screwHeld ? "registered spiral exhausted" : "screwdriver lost the held screw during force search";
  }
  public function running():Bool return active;
  public function isComplete():Bool return false;
  public function failureReason():Null<String> return problem;
  public function entryPose():Null<Transform3> return null;
  public function cancel():Void active = false;
}

private class AttemptSkillFixture implements Skill {
  final runner:ScrewdrivingRunner;
  public function new(runner:ScrewdrivingRunner) this.runner = runner;
  public function start():Void {}
  public function update(snapshot:RobotSnapshot, dt:Float):SkillStatus return status();
  public function cancel():Void runner.abort();
  public function status():SkillStatus {
    final failure = runner.failure();
    return if (failure != null) Failed(failure) else if (runner.completed()) Succeeded else Running;
  }
  public function result():Null<SkillResult> return null;
}
private class ResumableAttemptFixture implements ResumableSkill {
  final runner:ScrewdrivingRunner;
  final lifecycle = SkillLifecycle();
  public function new(runner:ScrewdrivingRunner) this.runner = runner;
  public function canResume():Bool return (switch lifecycle.status() {
    case Cancelled:
      true;
    case _:
      false;
  }) && runner.canResume();
  public function start():Void {
    if (canResume()) runner.resume();
    lifecycle.begin();
  }
  public function update(snapshot:RobotSnapshot, dt:Float):SkillStatus {
    final failure = runner.failure();
    if (runner.completed()) lifecycle.succeed("tightened");
    else if (failure != null) lifecycle.fail(failure);
    return status();
  }
  public function cancel():Void {
    runner.abort();
    lifecycle.cancel();
  }
  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();
}
private class RecoverySkillFixture implements Skill {
  var angle = 0.3;
  public function new(final runner:ScrewdrivingRunner, final outputs:RecoveryOutputs) {}
  public function start():Void runner.recover(Transform3.from(Vec3(0.4, 0.1, 0.3), Quat.identity()));
  public function update(snapshot:RobotSnapshot, dt:Float):SkillStatus {
    if (outputs.reverseOn) angle = Math.max(0, angle - 0.1);
    final baseFeedback = ScrewdriverSensor.idle();
    final feedback:ScrewdriverReading = baseFeedback with {angle: angle, strokeMm: 8, vacuum: outputs.vacuumOn};
    runner.update(dt, feedback);
    return status();
  }
  public function cancel():Void runner.abort();
  public function status():SkillStatus {
    final failure = runner.failure();
    return if (failure != null) Failed(failure) else if (runner.recoveryCompleted()) Succeeded else Running;
  }
  public function result():Null<SkillResult> return null;
}

/** Recovery follows measured reverse feedback and never promotes a rejected tightening to OK. */
class ScrewRecoveryTests {
  static var count = 0;
  static function check(value:Bool, message:String):Void {
    count++;
    if (!value) throw message;
  }
  static function refuses(run:() -> Void):Void {
    var refused = false;
    try run() catch (_:Exception) refused = true;
    check(refused, "Invalid screw recovery must be refused");
  }
  static function emptySnapshot():RobotSnapshot
    return RobotSnapshot("recovery", std.Int64.ofInt(0), std.Int64.ofInt(0), {
      positions: [],
      velocities: [],
      efforts: []
    }, 0, 0);

  static function plan():ScrewPlan return ScrewPlan({
    fastening: "recovery-probe",
    slot: 1,
    program: ScrewdriverProcessTests.program(),
    pickup: Transform3.from(Vec3(0.1, 0, 0.2), Quat.identity()),
    entry: Transform3.from(Vec3(0.2, 0, 0.2), Quat.identity()),
    leadMm: 1,
    runDownMm: 2
  });
  static function patchReading(r:ScrewdriverReading, ?torqueNm:Float, ?angle:Float, ?speed:Float,
      ?strokeMm:Float, ?result:Int,
      ?vacuum:Bool):ScrewdriverReading return ScrewdriverReading(torqueNm: torqueNm ?? r.torqueNm,
    angle: angle ?? r.angle,
    speed: speed ?? r.speed,
    strokeMm: strokeMm ?? r.strokeMm,
    phase: r.phase,
    result: result ?? r.result,
    vacuum: vacuum ?? r.vacuum);
  static function failed(motion:RecoveryMotion, outputs:RecoveryOutputs):ScrewdrivingRunner {
    final runner = ScrewdrivingRunner(motion, outputs, () -> true);
    final request = plan();
    runner.run(request);
    var feedback = patchReading(ScrewdriverSensor.idle(), null, null, null, request.strokeMm);
    for (_ in 0...20) {
      if (!outputs.startOn) {
        feedback = patchReading(feedback, null, null, null, null, null, outputs.vacuumOn);
        runner.update(0.01, feedback);
      }
    }
    feedback = patchReading(feedback, 1, 0.3, null, null, ScrewdriverContract.CROSS_THREAD, true);
    runner.update(0.01, feedback);
    runner.update(0.01, feedback);
    return runner;
  }
  static function reading(angle:Float):ScrewdriverReading return patchReading(ScrewdriverSensor.idle(), null, angle,
    null, plan().strokeMm, ScrewdriverContract.CROSS_THREAD, true);
  static function runInterruptedAttempt():Void {
    final motion = RecoveryMotion();
    final outputs = RecoveryOutputs();
    final drive = ScrewdrivingRunner(motion, outputs, () -> true);
    final request = plan();
    var created = 0;
    final skill = DriveFastening(request.fastening, (_) -> {
      created++;
      drive.run(request);
      return {screw: "original", runner: drive, skill: ResumableAttemptFixture(drive)};
    }, (_) -> {
      throw "An interrupted unfinished drive must not invoke NOK recovery";
    });
    skill.start();
    var feedback = patchReading(ScrewdriverSensor.idle(), null, null, null, request.strokeMm);
    for (_ in 0...20) {
      if (!outputs.startOn) {
        feedback = patchReading(feedback, null, null, null, null, null, outputs.vacuumOn);
        drive.update(0.01, feedback);
      }
    }
    feedback = patchReading(feedback, null, 0.4);
    drive.update(0.01, feedback);
    skill.cancel();
    check(skill.canResume() && skill.report.fault == "cancelled" && skill.report.attempts.length == 0,
      "Cancellation retains an unfinished attempt without inventing a measured failure result");
    skill.start();
    check(created == 1 && skill.report.fault == null && !skill.report.failed,
      "Resume reuses its exact attempt without configuring a new screw or replacement");
    drive.update(0.01, feedback);
    drive.update(0.01, feedback);
    feedback = patchReading(feedback, null, 0.8, null, null, ScrewdriverContract.OK);
    for (_ in 0...10) {
      feedback = patchReading(feedback, null, null, null, null, null, outputs.vacuumOn);
      drive.update(0.01, feedback);
    }
    skill.update(emptySnapshot(), 0.01);
    check(skill.report.finished && skill.report.installed() == "original"
      && skill.report.attempts.length == 1 && skill.report.attempts[0].result.angle == 0.8,
      "Resumed fastening reports one exact installed screw and its cumulative angle");
  }
  static function runInterruptedDrive():Void {
    final motion = RecoveryMotion();
    final outputs = RecoveryOutputs();
    final runner = ScrewdrivingRunner(motion, outputs, () -> true);
    final request = plan();
    refuses(() -> runner.resume());
    runner.run(request);
    var feedback = patchReading(ScrewdriverSensor.idle(), null, null, null, request.strokeMm);
    for (_ in 0...20) {
      if (!outputs.startOn) {
        feedback = patchReading(feedback, null, null, null, null, null, outputs.vacuumOn);
        runner.update(0.01, feedback);
      }
    }
    check(outputs.startOn, "Interruption probe reaches actual driving");
    feedback = patchReading(feedback, null, 0.4, null, feedback.strokeMm - 1);
    runner.update(0.01, feedback);
    final depth = motion.targets[motion.targets.length - 1].translation().z;
    runner.abort();
    check(runner.canResume() && outputs.vacuumOn && !outputs.startOn && !outputs.reverseOn,
      "Interrupted driving retains its screw with spindle stopped");
    final before = motion.targets.length;
    runner.resume();
    feedback = patchReading(feedback, null, null, null, null, null, false);
    runner.update(0.01, feedback);
    check(motion.targets.length == before && !outputs.startOn,
      "Resume waits for measured vacuum before moving at work");
    feedback = patchReading(feedback, null, null, null, null, null, true);
    runner.update(0.01, feedback);
    check(motion.targets.length == before + 1 && motion.contacts[motion.contacts.length - 1]
      && Math.abs(motion.targets[motion.targets.length - 1].translation().z - depth) < 1e-12,
      "Resume restores measured feed depth at work instead of returning to pickup");
    check(!outputs.startOn && outputs.vacuumOn && !runner.canResume(),
      "Resume restores feed before restarting the spindle");
    feedback = patchReading(feedback, null, null, null, request.strokeMm);
    runner.update(0.01, feedback);
    check(outputs.startOn, "Spindle resumes after contact motion completes");
    feedback = patchReading(feedback, null, 0.8, 0, null, ScrewdriverContract.OK);
    for (_ in 0...10) {
      feedback = patchReading(feedback, null, null, null, null, null, outputs.vacuumOn);
      runner.update(0.01, feedback);
    }
    check(runner.completed() && runner.tighteningResult != null && runner.tighteningResult.angle == 0.8,
      "Resumed driving reports the original accumulated shaft angle");
    refuses(() -> runner.resume());
    final failedRunner = failed(RecoveryMotion(), RecoveryOutputs());
    failedRunner.abort();
    check(!failedRunner.canResume(), "A process NOK cannot masquerade as an interrupted drive");
  }
  public static function run():Void {
    count = 0;
    runInterruptedDrive();
    runInterruptedAttempt();
    runEntrySearchFailure();
    final motion = RecoveryMotion();
    final outputs = RecoveryOutputs();
    final runner = failed(motion, outputs);
    final reject = Transform3.from(Vec3(0.4, 0.1, 0.3), Quat.identity());
    check(runner.failure() != null && outputs.vacuumOn && !outputs.startOn,
      "Failed tightening retains its screw with spindle stopped");
    refuses(() -> runner.recover(null));
    runner.recover(reject);
    var feedback = patchReading(reading(0.3), null, null, 1);
    runner.update(0.01, feedback);
    check(!outputs.startOn && !outputs.reverseOn && outputs.vacuumOn,
      "Recovery waits for measured spindle stop before reversing");
    feedback = patchReading(feedback, null, 0.31, 0);
    runner.update(0.01, feedback);
    check(outputs.startOn && outputs.reverseOn && outputs.vacuumOn, "Recovery reverses the same held screw after stop");
    feedback = patchReading(feedback, null, 0.305);
    runner.update(0.01, feedback);
    check(runner.failure() == null && (@:privateAccess runner.previousReverseAngle) == 0.305,
      "Reversal starts from the fresh stopped angle while retaining the original NOK result");
    feedback = patchReading(feedback, null, 0.2, null, feedback.strokeMm + 1);
    runner.update(0.01, feedback);
    check(Math.abs(motion.targets[motion.targets.length
      - 1].translation().z - (plan().entry.translation().z + (plan().strokeMm - 1) / 1000)) < 1e-9,
      "Reverse withdrawal follows measured compression backwards");
    feedback = patchReading(feedback, null, 0, -1);
    runner.update(0.01, feedback);
    check(!outputs.startOn && !outputs.reverseOn && outputs.vacuumOn,
      "Measured zero ends reverse without releasing the screw");
    final beforeStop = motion.targets.length;
    runner.update(0.01, feedback);
    check(motion.targets.length == beforeStop, "Withdrawal waits for actual reverse spindle stop");
    feedback = patchReading(feedback, null, null, 0);
    runner.update(0.01, feedback);
    check(Math.abs(motion.targets[motion.targets.length - 1].translation().z
      - (plan().entry.translation().z - plan().approach))
      < 1e-9,
      "A backed-out screw retracts on the qualified work axis");
    runner.update(0.01, feedback);
    check(motion.targets[motion.targets.length - 1] == reject && outputs.vacuumOn,
      "The actual held screw travels to the qualified reject pose");
    runner.update(0.01, feedback);
    check(!outputs.vacuumOn && !runner.recoveryCompleted(), "Vacuum releases only after reaching the reject bin");
    feedback = patchReading(feedback, null, null, null, null, null, false);
    runner.update(0.01, feedback);
    runner.update(0.01, feedback);
    final original = runner.tighteningResult;
    check(runner.recoveryCompleted() && !runner.completed()
      && original != null && original.outcome == ScrewdriverContract.CROSS_THREAD && original.angle == 0.3,
      "Recovery preserves the original NOK and measured driven angle rather than claiming a tightened screw");
    refuses(() -> runner.recover(reject));
    final risingOutputs = RecoveryOutputs();
    final rising = failed(RecoveryMotion(), risingOutputs);
    rising.recover(reject);
    rising.update(0.01, reading(0.3));
    rising.update(0.01, reading(0.4));
    check(rising.failure() != null && !risingOutputs.startOn && risingOutputs.vacuumOn,
      "An increasing reverse angle stops recovery and retains vacuum");
    final lostOutputs = RecoveryOutputs();
    final lost = failed(RecoveryMotion(), lostOutputs);
    lost.recover(reject);
    lost.update(0.01, reading(0.3));
    final noVacuum = patchReading(reading(0.2), null, null, null, null, null, false);
    lost.update(0.01, noVacuum);
    check(lost.failure() != null && !lostOutputs.startOn, "Losing vacuum while reversing is a recovery fault");
    final stuckOutputs = RecoveryOutputs();
    final stuck = failed(RecoveryMotion(), stuckOutputs);
    stuck.recover(reject);
    stuck.update(0.01, reading(0.3));
    stuck.update(6, reading(0.3));
    check(stuck.failure() != null && !stuckOutputs.startOn,
      "Reverse has a watchdog based on the measured driven angle");
    final faultMotion = RecoveryMotion();
    final faulted = failed(faultMotion, RecoveryOutputs());
    faultMotion.problem = "Arm planner fault";
    refuses(() -> faulted.recover(reject));
    final emptyOutputs = RecoveryOutputs();
    final emptyMotion = RecoveryMotion();
    final empty = ScrewdrivingRunner(emptyMotion, emptyOutputs, () -> false);
    empty.run(plan());
    for (_ in 0...10) {
      if (empty.running()) empty.update(0.01, ScrewdriverSensor.idle());
    }
    empty.recover(reject);
    empty.update(0.01, ScrewdriverSensor.idle());
    empty.update(0.01, ScrewdriverSensor.idle());
    check(empty.recoveryCompleted() && !emptyOutputs.startOn && emptyMotion.targets.length == 3,
      "An empty nest retracts without reversing or inventing a rejected body");
    runTransportLoss(true);
    runTransportLoss(false);
    runReplacementSkill(false);
    runReplacementSkill(true);
    runOrchestrationFaults();

    println('Screw recovery: $count checks passed');
    runRemainingBudget();
  }
  static function runEntrySearchFailure():Void {
    final motion = RecoveryMotion();
    final outputs = RecoveryOutputs();
    final search = FailedEntrySearch();
    final request = plan();
    final runner = ScrewdrivingRunner(motion, outputs, () -> true, (_) -> search);
    runner.run(request);
    var feedback = patchReading(ScrewdriverSensor.idle(), null, null, null, request.strokeMm);
    for (_ in 0...12) {
      if (search.problem == null) {
        feedback = patchReading(feedback, null, null, null, null, null, outputs.vacuumOn);
        runner.update(0.01, feedback);
      }
    }
    check(search.problem == "registered spiral exhausted"
      && runner.running() && outputs.vacuumOn && !outputs.startOn && runner.tighteningResult == null,
      "A failed force search stops tightening while retaining its measured screw");
    feedback = patchReading(feedback, null, null, null, null, null, true);
    runner.update(0.01, feedback);
    final safe = ScrewPlan.along(request.entry, -request.approach);
    final retreat = motion.targets[motion.targets.length - 1];
    final result = runner.tighteningResult;
    final failure = runner.failure();
    check(failure != null
      && failure.contains("registered spiral exhausted") && motion.synchronizations == 1
      && retreat.translation().x == safe.translation().x && retreat.translation().z == safe.translation().z
      && !motion.contacts[motion.contacts.length - 1] && outputs.vacuumOn && !outputs.startOn && result != null
      && result.outcome == ScrewdriverContract.NO_START && result.diagnostic == "registered spiral exhausted",
      "A stopped force-search failure retracts safely and records a diagnostic no-start result");
    final reject = Transform3.from(Vec3(0.4, 0.1, 0.3), Quat.identity());
    runner.recover(reject);
    feedback = patchReading(feedback, null, 0, 0);
    runner.update(0.01, feedback);
    final recoveryApproach = motion.targets[motion.targets.length - 1];
    check(!outputs.startOn && !outputs.reverseOn && outputs.vacuumOn
      && recoveryApproach.translation().x == safe.translation().x
      && recoveryApproach.translation().z == safe.translation().z,
      "No-start recovery skips spindle reversal and returns to its safe approach");
    runner.update(0.01, feedback);
    check(motion.targets[motion.targets.length - 1] == reject && outputs.vacuumOn,
      "The held screw travels to the reject bin only after safe retraction");
    runner.update(0.01, feedback);
    check(!outputs.vacuumOn && !runner.recoveryCompleted(), "No-start recovery releases vacuum only at the reject bin");
    feedback = patchReading(feedback, null, null, null, null, null, false);
    runner.update(0.01, feedback);
    runner.update(0.01, feedback);
    final finalResult = runner.tighteningResult;
    check(runner.recoveryCompleted() && !runner.completed() && finalResult != null
      && finalResult.outcome == ScrewdriverContract.NO_START && finalResult.diagnostic == "registered spiral exhausted",
      "Recovered no-start remains an identified failed attempt and never reports a tightened screw");
    final report = FasteningRunReport(request.fastening);
    report.record(0, "force-search-screw", result ?? throw Exception("Missing screwdriving result"));
    report.recovered();
    report.finish();
    check(report.failed && report.attempts[0].disposition == Rejected
      && report.attempts[0].result.diagnostic == "registered spiral exhausted",
      "Fastening accounting retains the force-search diagnostic and rejected screw identity");
  }
  static function runRemainingBudget():Void {
    count = 0;
    var created = 0;
    final outputs = RecoveryOutputs();
    final attempt:(Int) -> materia.process.screwdriving.skill.DriveFastening.ScrewAttempt = (index) -> {
      if (index != 0
        || created != 0) {
        throw "Final pass requested a supply after exhausting its shared budget";
      }
      created++;
      final drive = failed(RecoveryMotion(), outputs);
      return {screw: "installed-reserve", runner: drive, skill: AttemptSkillFixture(drive)};
    };
    final recover:(ScrewdrivingRunner) -> Skill = (drive) -> RecoverySkillFixture(drive, outputs);
    refuses(() -> {
      DriveFastening("recovery-probe", attempt, recover, 0);
    });
    refuses(() -> {
      DriveFastening("recovery-probe", attempt, recover, 3);
    });
    final execution = DriveFastening("recovery-probe", attempt, recover, 1);
    execution.start();
    for (_ in 0...100) {
      execution.update(emptySnapshot(), 0.01);
    }
    check((switch (execution.status()) {
      case Succeeded: true;
      default: false;
    }) && created == 1 && execution.report.finished && execution.report.failed,
      "An exhausted supply budget recovers the installed body's NOK and continues without another attempt");
    check(execution.report.attempts.length == 1 && execution.report.attempts[0].screw == "installed-reserve"
      && execution.report.attempts[0].result.outcome == ScrewdriverContract.CROSS_THREAD
      && execution.report.attempts[0].disposition == Rejected,
      "A one-attempt final run retains its exact rejected body and measured failure");
    check(execution.report.installed() == null, "Exhausted final recovery does not fabricate an installed body");
    println('Screw remaining supply budget: $count checks passed');
    runSkippedFinal();
  }
  static function runSkippedFinal():Void {
    count = 0;
    final snug = FasteningRunReport("recovery-probe", SnugPass);
    final result:materia.process.screwdriving.ScrewdrivingRunner.TighteningResult = {
      fastening: "recovery-probe",
      torqueNm: 1.0,
      angle: 0.3,
      outcome: ScrewdriverContract.CROSS_THREAD,
      diagnostic: null
    };
    snug.record(0, "original", result);
    snug.recovered();
    snug.record(1, "reserve", result);
    snug.recovered();
    snug.finish();
    final finalPass = materia.process.screwdriving.skill.SkippedFinalFastening(snug);
    finalPass.start();
    check((switch (finalPass.update(emptySnapshot(), 0.01)) {
      case Succeeded: true;
      default: false;
    }) && finalPass.runReport().finished && finalPass.runReport().failed
      && finalPass.runReport().pass == FinalPass && finalPass.runReport().skipped != null,
      "Failed snug explicitly skips final and lets the mission continue with its reason");
    check(finalPass.runReport().attempts.length == 0
      && finalPass.runReport().installed() == null && snug.attempts.length == 2,
      "Skipping final fabricates no torque, angle, installed body or third supply");
    final pending = FasteningRunReport("recovery-probe", SnugPass);
    refuses(() -> {
      materia.process.screwdriving.skill.SkippedFinalFastening(pending);
    });
    snug.stop("controller fault");
    refuses(() -> {
      materia.process.screwdriving.skill.SkippedFinalFastening(snug);
    });
    final single = FasteningRunReport("recovery-probe");
    single.record(0, "original", result);
    single.recovered();
    single.finish();
    refuses(() -> {
      materia.process.screwdriving.skill.SkippedFinalFastening(single);
    });
    println('Screw skipped final: $count checks passed');
  }
  static function runTransportLoss(pickup:Bool):Void {
    final motion = RecoveryMotion();
    final outputs = RecoveryOutputs();
    final runner = ScrewdrivingRunner(motion, outputs, () -> true);
    final requested = plan();
    runner.run(requested);
    var feedback = patchReading(ScrewdriverSensor.idle(), null, null, null, requested.strokeMm);
    final targetCount = pickup ? 3 : 4;
    for (_ in 0...10) {
      if (motion.targets.length < targetCount) {
        feedback = patchReading(feedback, null, null, null, null, null, outputs.vacuumOn);
        runner.update(0.01, feedback);
      }
    }
    motion.stopWait = 3;
    feedback = patchReading(feedback, null, null, null, null, null, false);
    runner.update(0.01, feedback);
    check(motion.stopRequests == 1 && runner.running() && runner.failure() == null,
      "Transport loss requests a controlled arm stop before finishing the failed attempt");
    refuses(() -> runner.recover(Transform3.identity()));
    for (_ in 0...3) runner.update(0.01, feedback);
    check(runner.running() && runner.failure() == null && motion.targets.length == targetCount,
      "A stop request cannot stand in for measured rest or start a recovery move");
    runner.update(0.01, feedback);
    check(!runner.running() && runner.failure() != null && motion.failure() == null && !motion.completed(),
      "Confirmed rest finishes the lost-screw attempt without fabricating an arm fault or a completed program");
    runner.recover(Transform3.identity());
    runner.update(0.01, feedback);
    final from = pickup ? requested.pickupPose() : requested.entry;
    final retreat = motion.targets[motion.targets.length - 1];
    check(retreat.translation().x == from.translation().x
      && retreat.translation().z == from.translation().z - requested.approach
      && !motion.contacts[motion.contacts.length - 1] && !outputs.reverseOn,
      "Lost-body recovery uses checked travel to the qualified retreat, without reversing an absent screw");
    runner.update(0.01, feedback);
    final result = runner.tighteningResult;
    check(runner.recoveryCompleted()
      && motion.targets.length == targetCount + 1 && result != null && result.outcome == ScrewdriverContract.SCREW_LOST,
      "Lost-screw recovery retains the measured failure without inventing a body delivered to the bin");
    final faultyMotion = RecoveryMotion();
    final faultyOutputs = RecoveryOutputs();
    final faulty = ScrewdrivingRunner(faultyMotion, faultyOutputs, () -> true);
    faulty.run(requested);
    for (_ in 0...10) {
      if (faultyMotion.targets.length < targetCount) {
        feedback = patchReading(feedback, null, null, null, null, null, faultyOutputs.vacuumOn);
        faulty.update(0.01, feedback);
      }
    }
    faultyMotion.stopWait = 3;
    feedback = patchReading(feedback, null, null, null, null, null, false);
    faulty.update(0.01, feedback);
    faultyMotion.problem = "Runtime stop rejection";
    faulty.update(0.01, feedback);
    check(faulty.failure() != null && faultyMotion.failure() == "Runtime stop rejection",
      "A real fault while stopping remains an arm fault and cannot be acknowledged as recovered");
    refuses(() -> faulty.recover(Transform3.identity()));
  }
  static function runReplacementSkill(exhausted:Bool):Void {
    var created = 0;
    final devices:Array<{runner:ScrewdrivingRunner, outputs:RecoveryOutputs}> = [];
    final skill = DriveFastening("recovery-probe", (index) -> {
      check(index == created && created < 2,
        "The retry factory receives exactly one replacement index");
      created++;
      final device = RecoveryOutputs(), motion = RecoveryMotion();
      var drive:ScrewdrivingRunner;
      if (index == 0 || exhausted) {
        drive = failed(motion, device);
      }
      else {
        drive = ScrewdrivingRunner(motion, device, () -> true);
        drive.run(plan());
        var feedback = patchReading(reading(0), null, null, null, null, ScrewdriverContract.NONE);
        for (_ in 0...20) {
          if (!device.startOn) {
            feedback = patchReading(feedback, null, null, null, null, null, device.vacuumOn);
            drive.update(0.01, feedback);
          }
        }
        feedback = patchReading(feedback, 9.9, 4 * Math.PI + 0.5, null, null, ScrewdriverContract.OK);
        for (_ in 0...10) {
          if (drive.running()) {
            feedback = patchReading(feedback, null, null, null, null, null, device.vacuumOn);
            drive.update(0.01, feedback);
          }
        }
      }
      devices.push({runner: drive, outputs: device});
      return {screw: index == 0 ? "original" : "replacement", runner: drive, skill: AttemptSkillFixture(drive)};
    }, (drive) -> {
      final selected = [for (device in devices) if (device.runner == drive) device.outputs];
      if (selected.length != 1) throw "Recovery lost its exact attempt outputs";
      return RecoverySkillFixture(drive, selected[0]);
    });
    skill.start();
    for (_ in 0...100) {
      skill.update(emptySnapshot(), 0.01);
    }
    check((switch (skill.status()) {
      case Succeeded: true;
      default: false;
    }) && skill.report.finished && skill.report.failed == exhausted && created == 2,
      "A recovered attempt retries once and reports either OK or exhausted fastening failure without stopping the mission");
    check(skill.report.attempts.length == 2
      && skill.report.attempts[0].result.outcome == ScrewdriverContract.CROSS_THREAD
      && skill.report.attempts[0].result.angle == 0.3,
      "The run report preserves the original measured failed attempt");
    check(skill.report.attempts[0].screw == "original" && skill.report.attempts[1].screw == "replacement"
      && (exhausted ? skill.report.installed() == null : skill.report.installed() == "replacement"),
      "Reports retain both supply identities and name only the body that was installed");
    final last = skill.report.attempts[1];
    check(last.result.outcome == (exhausted ? ScrewdriverContract.CROSS_THREAD : ScrewdriverContract.OK)
      && (exhausted ? last.result.angle == 0.3 : last.result.torqueNm == 9.9),
      "Replacement results remain measured rather than promoted to OK");
  }

  static function runOrchestrationFaults():Void {
    var recoveries = 0;
    final motionFault = DriveFastening("recovery-probe",
      (_) -> {
        final motion = RecoveryMotion(), outputs = RecoveryOutputs();
        final drive = ScrewdrivingRunner(motion, outputs, () -> true);
        drive.run(plan());
        motion.problem = "Arm planner fault";
        drive.update(0.01, ScrewdriverSensor.idle());
        return {screw: "original", runner: drive, skill: AttemptSkillFixture(drive)};
      }, (drive) -> {
      recoveries++;
      return AttemptSkillFixture(drive);
    });
    motionFault.start();
    motionFault.update(emptySnapshot(), 0.01);
    check(motionFault.report.fault == "Fastening \"recovery-probe\": Arm planner fault"
      && recoveries == 0 && motionFault.report.attempts.length == 0,
      "An arm fault stops the mission without inventing a result or attempting recovery");
    var created = 0;
    final recoveryFault = DriveFastening("recovery-probe", (_) -> {
      created++;
      final drive = failed(RecoveryMotion(), RecoveryOutputs());
      return {screw: "original", runner: drive, skill: AttemptSkillFixture(drive)};
    }, (drive) -> AttemptSkillFixture(drive));
    recoveryFault.start();
    recoveryFault.update(emptySnapshot(), 0.01);
    recoveryFault.update(emptySnapshot(), 0.01);
    final fault = recoveryFault.report.fault;
    check(fault != null && fault.indexOf("recovery:") == 0 && created == 1 && !recoveryFault.report.finished,
      "A recovery fault stops the mission before a replacement starts");
    check(recoveryFault.report.attempts[0].disposition == RecoveryFailed,
      "The report distinguishes failed recovery from a rejected screw");
    final cancelledOutputs = RecoveryOutputs();
    final cancelled = DriveFastening("recovery-probe", (_) -> {
      final drive = failed(RecoveryMotion(),
        cancelledOutputs);
      return {screw: "original", runner: drive, skill: AttemptSkillFixture(drive)};
    }, (drive) -> AttemptSkillFixture(drive));
    cancelled.start();
    cancelled.cancel();
    check((switch (cancelled.status()) {
      case Cancelled: true;
      default: false;
    }) && cancelledOutputs.vacuumOn && !cancelledOutputs.startOn,
      "Cancellation retains the held body and stops spindle outputs");
    final report = FasteningRunReport("recovery-probe");
    final result:materia.process.screwdriving.ScrewdrivingRunner.TighteningResult = {
      fastening: "recovery-probe",
      torqueNm: 1,
      angle: 0.3,
      outcome: ScrewdriverContract.CROSS_THREAD
    };
    report.record(0, "same-body", result);
    report.recovered();
    refuses(() -> report.record(1, "same-body", result));

  }

  static function main():Void run();
}
