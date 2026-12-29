package materia.human.action;

import materia.human.HumanBody;
import materia.human.HumanLimb;
import materia.human.HumanTargetBox;

/**
 * Reaches the palms to a grasp point, closes the hands there, then establishes
 * a carry pose. target is where the palm centre (HumanBody.gripPoint) goes;
 * the hands only close if they got within 2 cm of it.
 */
class Pick extends HumanActionBase {
  static inline final TOLERANCE = 0.02;

  public final target:Array<Float>;
  public final hands:Array<HumanLimb>;
  /** The box of the object being picked up, so the fingers close to its size; null for the plain grip. */
  public final object:Null<HumanTargetBox>;
  /** Becomes true for one full-weight tick at the grasp point. */
  public private(set) var grip:Bool = false;
  /** Largest palm distance from its grasp point when the hands closed, in metres. */
  public private(set) var pickError:Float = 0.0;
  var elapsed:Float = 0.0;
  var fullTick:Bool = false;
  var from:Array<Array<Float>> = [];
  var guesses:Array<Array<Float>> = [];

  public function new(target:Array<Float>, hands:Array<HumanLimb>, public final ramp:Float = 0.35,
      ?object:HumanTargetBox) {
    super();
    this.target = target.copy();
    this.hands = hands.copy();
    this.object = object;
  }

  override public function start(worker:HumanBody):Void {
    super.start(worker);
    if (target.length < 3 || hands.length == 0 || hands.length > 2 || ramp < 0.0) {
      fail("Pick needs a point, one or two hands, and a non-negative ramp");
      return;
    }
    for (hand in hands) {
      if (hand != ArmL && hand != ArmR) {
        fail("Pick requires hands, not legs");
        return;
      }
    }
    worker.setCarry([]);
    from = [];
    guesses = [];
    for (index in 0...hands.length) {
      final wrist = worker.character.pose.bonePosition(hands[index] == ArmL ? HandL : HandR);
      if (wrist == null) {
        fail("Pick needs a hand bone");
        return;
      }
      from.push(worker.toWorld(wrist));
      guesses.push(graspPoint(index));
    }
  }

  override public function advance(seconds:Float):Void {
    final worker = requireWorker();
    if (fullTick) {
      worker.setCarry(hands);
      // The grasp is made; stand up straight to carry.
      worker.setLean(0.0);
      worker.setHinge(0.0);
      worker.setCrouch(0.0);
      worker.setKneel(0.0);
      worker.setArmsDown(false);
      done = true;
      return;
    }
    elapsed += seconds;
    final weight = ramp == 0.0 ? 1.0 : Math.min(1.0, elapsed / ramp);
    final goals:Array<Array<Float>> = [];
    var worst = 0.0;
    for (index in 0...hands.length) {
      final hand = hands[index];
      final solution = worker.solveReach(hand, graspPoint(index), () -> worker.gripPoint(hand), guesses[index], 0.3);
      if (solution.failure != null) {
        fail('Pick target ${solution.failure}');
        return;
      }
      guesses[index] = solution.goal;
      goals.push(solution.goal);
      worst = Math.max(worst, solution.error);
    }
    // Approach from where the wrists were, on the solved goals.
    for (index in 0...hands.length) {
      final start = from[index];
      final goal = goals[index];
      worker.setReachWorld(hands[index], [for (axis in 0...3) start[axis] + (goal[axis] - start[axis]) * weight], 1.0);
    }
    if (weight >= 1.0) {
      pickError = worst;
      if (worst > TOLERANCE) {
        fail('Pick target not reached (${worst} m from the palm)');
        return;
      }
      grip = true;
      worker.setGrip(true);
      // Close the fingers to the object's size, measured across the palm as it lies now.
      final held = object;
      if (held != null) {
        for (hand in hands) worker.setGrasp(hand, worker.graspDepth(hand, held));
      }
      fullTick = true;
    }
  }

  /** One hand's grasp point: the target, spread across the object for two hands. */
  function graspPoint(index:Int):Array<Float> {
    final worker = requireWorker();
    final root = worker.rootTransform();
    final side = hands[index] == ArmL ? 1.0 : -1.0;
    final spread = hands.length == 2 ? worker.posture.handSpread : 0.0;
    return [target[0] + root[4] * side * spread, target[1] + root[5] * side * spread, target[2]];
  }
}
