package materia.process.screwdriving.skill;

import materia.robot.core.RobotSnapshot;
import materia.robot.skill.ResumableSkill;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillLifecycle;
import materia.robot.skill.SkillResult;
import materia.robot.skill.SkillStatus;
import materia.robot.tool.ScrewdriverContract;
import materia.process.screwdriving.ScrewdrivingRunner;
import materia.process.screwdriving.FasteningRunReport;
import materia.process.screwdriving.FasteningRunReport.FasteningPass;

/** The cell binds an attempt's body, program and motion before its skill starts. */
typedef ScrewAttempt = {
  var screw:String;
  var skill:Skill;
  var runner:ScrewdrivingRunner;
}

/** Try an identified screw, recover a NOK, then use one identified replacement before reporting and moving on. */
class DriveFastening implements FasteningExecution implements ResumableSkill {
  public final report:FasteningRunReport;
  final lifecycle = SkillLifecycle();
  var index = 0;
  var recovering = false;
  var active:Null<Skill> = null;
  var runner:Null<ScrewdrivingRunner> = null;
  var screw:String = "";
  public function new(fastening:String,
      final attempt:(Int) -> ScrewAttempt,
      final recover:(ScrewdrivingRunner) -> Skill,
      final attemptLimit:Int = 2,
      pass:FasteningPass = SinglePass) {
    if (attempt == null || recover == null) throw "Fastening execution needs identified attempts and a recovery skill";
    if (attemptLimit < 1 || attemptLimit > 2) throw "Fastening execution allows one or two identified attempts";
    report = FasteningRunReport(fastening, pass);
  }
  public function canResume():Bool return (switch lifecycle.status() {
    case Cancelled:
      true;
    case _:
      false;
  }) && !recovering && active is ResumableSkill && active.canResume();
  public function start():Void {
    if (canResume()) {
      lifecycle.begin();
      report.resumeAfterStop();
      final selected = active;
      if (selected == null) {
        fail("Fastening resume lost its active skill");
        return;
      }
      try selected.start() catch (error:Exception) fail('$error');
      return;
    }
    lifecycle.begin();
    report.reset();
    index = 0;
    recovering = false;
    active = null;
    runner = null;
    beginAttempt();
  }
  function beginAttempt():Void {
    try {
      final selected = attempt(index);
      if (selected == null || selected.skill == null || selected.runner == null
        || selected.screw == null || selected.screw == "") {
        throw "Fastening attempt has no skill or runner";
      }
      for (previous in report.attempts) {
        if (previous.screw
          == selected.screw) {
          throw "Replacement reuses an attempted screw";
        }
      }
      screw = selected.screw;
      active = selected.skill;
      runner = selected.runner;
      recovering = false;
      selected.skill.start();
    } catch (error:Exception) fail('$error');
  }
  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    try {
      final skill = active;
      final drive = runner;
      if (skill == null || drive == null) throw "Fastening execution lost its active attempt";
      switch skill.update(snapshot, durationSeconds) {
        case Succeeded:
          if (recovering) {
            report.recovered();
            if (index + 1 < attemptLimit) {
              index++;
              beginAttempt();
            } else {
              report.finish();
              lifecycle.succeed(attemptLimit
                == 2 ? "fastening failed after one replacement" : "fastening failed with no replacement remaining");
            }
          } else {
            final result = drive.tighteningResult;
            if (result == null
              || result.outcome != ScrewdriverContract.OK) {
              throw "Successful screw skill has no measured OK result";
            }
            report.record(index, screw, result);
            report.finish();
            lifecycle.succeed("fastening tightened");
          }
        case Failed(message):
          if (recovering) {
            fail('recovery: $message');
          }
          else {
            final result = drive.tighteningResult;
            if (result == null) {
              fail(message);
            }
            else {
              report.record(index, screw, result);
              if (result.outcome == ScrewdriverContract.OK) {
                fail(message);
                return lifecycle.status();
              }
              recovering = true;
              final recovery = recover(drive);
              if (recovery == null) throw "Fastening has no recovery skill";
              active = recovery;
              recovery.start();
            }
          }
        case Cancelled:
          report.stop("cancelled");
          lifecycle.cancel();
        case _:
          {}
      }
    } catch (error:Exception) fail('$error');
    return lifecycle.status();
  }
  public function cancel():Void {
    if (!lifecycle.isRunning()) return;
    final skill = active;
    skill?.cancel();
    report.stop("cancelled");
    lifecycle.cancel();
  }
  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();
  public function runReport():FasteningRunReport return report;
  function fail(message:String):Void {
    final skill = active;
    if (skill != null) {
      try skill.cancel() catch (_:Exception) {}
    }
    report.stop(message);
    lifecycle.fail(message);
  }
}
