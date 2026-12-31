package materia.process.session;

import materia.process.WeldingArtifact;
import materia.process.session.MissionProcessSkill.MissionProcessSkillContributor;
import materia.project.SceneArtifact.SceneArtifactMissionStep;

/** Shared user-facing labels and scene targets for mission views. */
class MissionStepPresentation {
  public static function targetOf(step:SceneArtifactMissionStep):Null<String> {
    if (step.at != null) return step.at.occurrence;
    final weld = WeldingArtifact.weld(step);
    if (weld != null) return weld.frame;
    if (step.contactWork != null) return step.contactWork.frame;
    return null;
  }

  /** The digital channel a step sets or waits for; it is not a part of the scene. */
  static function channelOf(step:SceneArtifactMissionStep):Null<String> {
    if (step.signal != null) return step.signal.name;
    if (step.waitFor != null) return step.waitFor.name;
    return null;
  }

  /** The label of `step`; the cell's process `contributors` may qualify it. */
  public static function label(step:SceneArtifactMissionStep,
      ?contributors:Array<MissionProcessSkillContributor>):String {
    var qualified:Null<String> = null;
    if (contributors != null) {
      for (contributor in contributors) qualified = contributor.label(step) ?? qualified;
    }
    final action = qualified ?? switch step.kind {
      case "goTo":
        "Move base";
      case "pick":
        "Pick";
      case "place":
        "Place";
      case "regrip":
        "Regrip";
      case "bend":
        "Bend sheet";
      case "moveJoints":
        "Move joints";
      case "moveVia":
        "Move via";
      case "signal":
        "Set output";
      case "waitFor":
        "Wait for input";
      case "changeTool":
        "Change tool";
      case "look":
        "Look with camera";
      case "solveCamera":
        "Calibrate camera";
      case "findWork":
        "Locate workpiece";
      case "weld":
        "Weld seam";
      case "stow":
        "Return arm";
      case "screw":
        "Drive screw";
      default:
        step.kind;
    };
    final target = targetOf(step) ?? channelOf(step);
    return action + (target == null ? "" : " · " + target);
  }

}
