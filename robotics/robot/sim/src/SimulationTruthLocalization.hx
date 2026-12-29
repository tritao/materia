package materia.robot.simulation;

import materia.robot.core.RobotSnapshot;
import materia.robot.localization.Localization;
import materia.robot.localization.LocalizationQuality;
import materia.robot.localization.LocalizationState;
import materia.robot.localization.PoseCovariance2;
import materia.robot.mobile.PlanarMath;
import materia.spatial.Pose2;

/** Projects an owned Simulation robot base pose into a map-frame estimate. */
class SimulationTruthLocalization implements Localization {
  var currentState:Null<LocalizationState> = null;

  public function new(public final simulation:Simulation,
      public final robotIndex:Int, public final referenceFrame:String = "map", public final bodyFrame:String = "base") {
    if (simulation == null
      || robotIndex < 0) {
      throw "Simulation truth localization requires a simulation and valid robot index";
    }
  }

  public function update(snapshot:RobotSnapshot):LocalizationState {
    if (snapshot == null) throw "Simulation truth localization requires a robot snapshot";
    final value = simulation.robotPose(robotIndex);
    if (value.position.length != 3 || value.rotation.length != 4) throw "Simulation returned an invalid base pose";
    var qx = value.rotation[0];
    var qy = value.rotation[1];
    var qz = value.rotation[2];
    var qw = value.rotation[3];
    final norm = qx * qx + qy * qy + qz * qz + qw * qw;
    if (!Math.isFinite(norm) || norm <= 1e-12) throw "Simulation returned an invalid base orientation";
    final scale = 1.0 / Math.sqrt(norm);
    qx *= scale;
    qy *= scale;
    qz *= scale;
    qw *= scale;
    final sinYaw = 2.0 * (qw * qz + qx * qy);
    final cosYaw = 1.0 - 2.0 * (qy * qy + qz * qz);
    final pose = Pose2(value.position[0], value.position[1], PlanarMath.atan2(sinYaw, cosYaw));
    currentState = LocalizationState(snapshot.sourceSequence, pose, referenceFrame, bodyFrame, PoseCovariance2.zero(),
      LocalizationQuality.Good, {
        sourceTimestampNs: snapshot.sourceTimestampNs,
        receivedTimestampNs: snapshot.receivedTimestampNs,
        sourceClockId: snapshot.sourceClockId,
        receivedClockId: snapshot.receivedClockId
      });
    return currentState;
  }

  public function state():Null<LocalizationState> return currentState;

  public function reset(?pose:Pose2):Void {
    // Simulation owns truth; a requested estimate cannot teleport or rewrite it.
    if (pose != null) throw "Simulation truth reset cannot override the simulation pose";
    currentState = null;
  }
}
