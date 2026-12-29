package materia.process.session;

import materia.cnc.controller.RobotCellAlarm;
import materia.project.SceneArtifact.SceneArtifactMissionStep;

/** Maps a failed mission step and its retained physical state to an operator alarm. */
class MissionAlarmClassifier {
  /**
   * A stopped robot is an emergency stop whatever it was doing; a timed-out wait raises the alarm its
   * author named for it; a pick whose tool never confirmed the part is a missed grasp; a look that found no part
   * where one belongs is an empty infeed, one that found a part where none may be an occupied outfeed, and any other
   * failed look a vision failure; anything else failed to move.
   */
  public static function classify(step:SceneArtifactMissionStep,
      missedGrasp:Bool,
      emergencyStopped:Bool,
      ?look:MissionPerception.PerceptionFailure):RobotCellAlarm {
    if (emergencyStopped) return EmergencyStop;
    if (step.kind == "look" || step.kind == "solveCamera") {
      return if (look != null && look.missingPart) EmptyInfeed else if (look != null && look.unexpectedPart)
        OutfeedOccupied else VisionFailure;
    }
    final condition = step.waitFor;
    if (step.kind == "waitFor" && condition != null) {
      final alarm = condition.alarm;
      return alarm ?? WaitTimeout;
    }
    if (missedGrasp) return MissedGrasp;
    return MotionFailure;
  }
}
