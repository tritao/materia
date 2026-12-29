package materia.human.action;

import materia.human.HumanBody;
import materia.human.HumanCarryPosture;
import materia.human.HumanLimb;

/** Establishes a persistent carry posture for subsequent walking actions. */
class Carry extends HumanActionBase {

  public function new(public final posture:HumanCarryPosture) {
    super();
  }

  override public function start(worker:HumanBody):Void {
    super.start(worker);
    final hands:Array<HumanLimb> = switch posture {
      case HumanCarryPosture.None:
        [];
      case HumanCarryPosture.LeftHand:
        [ArmL];
      case HumanCarryPosture.RightHand:
        [ArmR];
      case HumanCarryPosture.BothHands:
        [ArmL, ArmR];
      default:
        [];
    };
    worker.setCarry(hands);
    done = true;
  }
}
