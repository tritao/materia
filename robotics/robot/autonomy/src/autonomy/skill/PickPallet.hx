package materia.robot.autonomy.skill;

import materia.robot.core.RobotSnapshot;
import materia.robot.material.Forks;
import materia.robot.material.LoadState;
import materia.robot.material.Payload;
import materia.robot.navigation.NavigationGoal;
import materia.robot.navigation.Navigator;
import materia.robot.perception.Pallet;
import materia.robot.perception.PerceptionSnapshot;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillLifecycle;
import materia.robot.skill.SkillResult;
import materia.robot.skill.SkillStatus;
import materia.spatial.Pose2;

private enum PickStage {
  Approach;
  WaitForLoadConfirmation;
}

/** Approach pose, fork targets, tolerances, and blocked timeout for PickPallet / PlacePallet. */
typedef PalletApproachSpec = {
  approachPose:Pose2,
  liftHeightMeters:Float,
  ?tiltRadians:Float,
  ?spreadMeters:Float,
  ?positionTolerance:Float,
  ?headingTolerance:Float,
  ?blockedTimeoutSeconds:Float
}

/** Plans to a pallet approach, positions forks, and waits for secured-load confirmation. */
class PickPallet implements Skill {
  public final approachPose:Pose2;
  public final liftHeightMeters:Float;
  public final tiltRadians:Null<Float>;
  public final spreadMeters:Null<Float>;
  public final positionTolerance:Float;
  public final headingTolerance:Float;
  /** Forwarded to the approach GoTo; see GoTo.blockedTimeoutSeconds. */
  public final blockedTimeoutSeconds:Float;

  final lifecycle:SkillLifecycle = SkillLifecycle();
  var stage:PickStage = Approach;
  var approach:Null<GoTo> = null;

  public function new(public final navigator:Navigator,
      public final observePerception:(RobotSnapshot) -> PerceptionSnapshot,
      public final forks:Forks,
      public final pallet:Pallet,
      public final payload:Payload,
      approachSpec:PalletApproachSpec) {
    final approachPose = approachSpec.approachPose;
    final liftHeightMeters = approachSpec.liftHeightMeters;
    final positionTolerance = approachSpec.positionTolerance ?? 0.08;
    final headingTolerance = approachSpec.headingTolerance ?? 0.08;
    final blockedTimeoutSeconds = approachSpec.blockedTimeoutSeconds ?? 10.0;
    if (navigator == null || observePerception == null || forks == null || pallet == null || payload == null
      || approachPose == null || !Math.isFinite(liftHeightMeters) || !Math.isFinite(positionTolerance)
      || positionTolerance <= 0.0 || !Math.isFinite(headingTolerance) || headingTolerance
      <= 0.0) {
      throw "PickPallet requires navigation, perception, forks, pallet, payload, and valid approach settings";
    }
    this.approachPose = Pose2(approachPose.x, approachPose.y, approachPose.yaw);
    this.liftHeightMeters = liftHeightMeters;
    this.tiltRadians = approachSpec.tiltRadians;
    this.spreadMeters = approachSpec.spreadMeters;
    this.positionTolerance = positionTolerance;
    this.headingTolerance = headingTolerance;
    this.blockedTimeoutSeconds = blockedTimeoutSeconds;
  }

  public function start():Void {
    lifecycle.begin();
    stage = Approach;
    final estimate = navigator.navigation.localization.state();
    if (estimate == null) return lifecycle.fail("PickPallet has no localization state");
    if (pallet.detection.confidence < 0.5) return lifecycle.fail("Pallet detection confidence is too low");
    if (estimate.referenceFrame
      != pallet.detection.frameId) {
      return lifecycle.fail("Pallet and localization frames differ");
    }
    final violation = forks.config.loadLimits.violation(payload, liftHeightMeters);
    if (violation != null) return lifecycle.fail(violation);
    final value = GoTo(navigator,
      NavigationGoal(approachPose, estimate.referenceFrame, positionTolerance, headingTolerance),
      observePerception,
      blockedTimeoutSeconds);
    approach = value;
    value.start();
    syncApproach(value.status());
  }

  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    switch stage {
      case Approach:
        final value:Null<GoTo> = approach;
        if (value == null) {
          lifecycle.fail("PickPallet has no active navigation task");
          return lifecycle.status();
        }
        syncApproach(value.update(snapshot, durationSeconds));
      case WaitForLoadConfirmation:
        if (forks.loadState.secured && forks.loadState.payload == payload) lifecycle.succeed("pallet load secured");
    }
    return lifecycle.status();
  }

  public function cancel():Void {
    if (!lifecycle.isRunning()) return;
    final value:Null<GoTo> = approach;
    value?.cancel();
    try forks.robot.stop(materia.robot.core.StopMode.Normal) catch (_:Exception) {}
    lifecycle.cancel();
  }

  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();

  function syncApproach(value:SkillStatus):Void switch value {
    case Idle:
      lifecycle.fail("PickPallet navigation returned to idle");
    case Running:
    case Succeeded:
      try {
        forks.command(liftHeightMeters, tiltRadians, spreadMeters);
        forks.setLoadState(LoadState.detected(payload));
        stage = WaitForLoadConfirmation;
      } catch (error:Exception) {
        lifecycle.fail('$error');
      }
    case Cancelled:
      lifecycle.cancel();
    case Failed(message):
      lifecycle.fail(message);
  }
}
