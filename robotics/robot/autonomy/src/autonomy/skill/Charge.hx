package materia.robot.autonomy.skill;

import materia.robot.core.RobotSnapshot;
import materia.robot.navigation.Navigator;
import materia.robot.perception.DockingTarget;
import materia.robot.perception.PerceptionSnapshot;
import materia.robot.power.Power;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillLifecycle;
import materia.robot.skill.SkillResult;
import materia.robot.skill.SkillStatus;

private enum ChargeStage {
  Docking;
  WaitingForCharge;
}

/** Docks at a detected charging target and waits for the requested battery charge. */
class Charge implements Skill {
  public final dock:Dock;
  final lifecycle:SkillLifecycle = SkillLifecycle();
  var stage:ChargeStage = Docking;

  public function new(navigator:Navigator,
      target:DockingTarget,
      public final power:Power,
      public final targetChargeFraction:Float,
      observePerception:(RobotSnapshot) -> PerceptionSnapshot,
      minimumConfidence:Float = 0.5,
      blockedTimeoutSeconds:Float = 10.0) {
    if (navigator == null || target == null || power == null || observePerception == null
      || !Math.isFinite(targetChargeFraction) || targetChargeFraction <= 0.0 || targetChargeFraction
      > 1.0) {
      throw "Charge requires navigation, docking target, power, and a valid charge fraction";
    }
    dock = Dock(navigator,
      target,
      observePerception,
      minimumConfidence,
      Dock.DEFAULT_POSITION_TOLERANCE,
      Dock.DEFAULT_HEADING_TOLERANCE,
      blockedTimeoutSeconds);
  }

  public function start():Void {
    lifecycle.begin();
    stage = Docking;
    dock.start();
    switch dock.status() {
      case Failed(message):
        lifecycle.fail(message);
      case _:
        // The docking subskill advances on update.
    }
  }

  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    if (switch stage {
      case Docking:
        true;
      case _:
        false;
    }) {
      switch dock.update(snapshot, durationSeconds) {
        case Succeeded:
          stage = WaitingForCharge;
        case Cancelled:
          lifecycle.cancel();
        case Failed(message):
          lifecycle.fail(message);
        case Running:
        case Idle:
          lifecycle.fail("docking subskill returned to idle");
      }
    }
    if (stage == WaitingForCharge && lifecycle.isRunning()) {
      final battery = power.batteryState();
      if (battery != null
        && battery.chargeFraction >= targetChargeFraction) {
        lifecycle.succeed("target battery charge reached");
      }
    }
    return lifecycle.status();
  }

  public function cancel():Void {
    if (!lifecycle.isRunning()) return;
    dock.cancel();
    lifecycle.cancel();
  }

  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();
}
