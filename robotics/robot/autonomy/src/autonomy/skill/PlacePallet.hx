package materia.robot.autonomy.skill;

import materia.robot.core.RobotSnapshot;
import materia.robot.material.Forks;
import materia.robot.material.Payload;
import materia.robot.navigation.NavigationGoal;
import materia.robot.navigation.Navigator;
import materia.robot.perception.PerceptionSnapshot;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillLifecycle;
import materia.robot.skill.SkillResult;
import materia.robot.skill.SkillStatus;
import materia.spatial.Pose2;

private enum PlaceStage {
  Approach;
  WaitForReleaseConfirmation;
}

/** Plans to a placement pose, lowers the forks, and waits for empty-load confirmation. */
class PlacePallet implements Skill {
  public final approachPose:Pose2;
  public final liftHeightMeters:Float;
  public final tiltRadians:Null<Float>;
  public final spreadMeters:Null<Float>;
  public final positionTolerance:Float;
  public final headingTolerance:Float;
  /** Forwarded to the approach GoTo; see GoTo.blockedTimeoutSeconds. */
  public final blockedTimeoutSeconds:Float;

  final lifecycle:SkillLifecycle = SkillLifecycle();
  var stage:PlaceStage = Approach;
  var approach:Null<GoTo> = null;

  public function new(public final navigator:Navigator,
      public final observePerception:(RobotSnapshot) -> PerceptionSnapshot,
      public final forks:Forks,
      public final payload:Payload,
      approachSpec:PickPallet.PalletApproachSpec) {
    final approachPose = approachSpec.approachPose;
    final liftHeightMeters = approachSpec.liftHeightMeters;
    final positionTolerance = approachSpec.positionTolerance ?? 0.08;
    final headingTolerance = approachSpec.headingTolerance ?? 0.08;
    final blockedTimeoutSeconds = approachSpec.blockedTimeoutSeconds ?? 10.0;
    if (navigator == null || observePerception == null || forks == null || payload == null
      || approachPose == null || !Math.isFinite(liftHeightMeters) || !Math.isFinite(positionTolerance)
      || positionTolerance <= 0.0 || !Math.isFinite(headingTolerance) || headingTolerance
      <= 0.0) {
      throw "PlacePallet requires navigation, perception, forks, payload, and valid approach settings";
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
    if (!forks.loadState.secured || forks.loadState.payload
      != payload) {
      return lifecycle.fail("PlacePallet requires the expected payload to be secured");
    }
    final estimate = navigator.navigation.localization.state();
    if (estimate == null) return lifecycle.fail("PlacePallet has no localization state");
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
          lifecycle.fail("PlacePallet has no active navigation task");
          return lifecycle.status();
        }
        syncApproach(value.update(snapshot, durationSeconds));
      case WaitForReleaseConfirmation:
        if (forks.loadState.observed
          && forks.loadState.payload == null && !forks.loadState.secured) {
          lifecycle.succeed("pallet release confirmed");
        }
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
      lifecycle.fail("PlacePallet navigation returned to idle");
    case Running:
    case Succeeded:
      try {
        forks.command(liftHeightMeters, tiltRadians, spreadMeters);
        stage = WaitForReleaseConfirmation;
      } catch (error:Exception) {
        lifecycle.fail('$error');
      }
    case Cancelled:
      lifecycle.cancel();
    case Failed(message):
      lifecycle.fail(message);
  }
}
