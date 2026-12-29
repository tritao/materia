import haxeon.animation.rig.HumanBone;

/**
 * After setting a part down, the worker withdraws the hand and walks away. The hand must stay in
 * front of the chest, where an arm can go, and the elbow below the shoulder: a wrist dragged
 * behind the chest plane folds the arm into a raised elbow.
 */
class PlaceWithdrawTests {
  static inline final MIN_AHEAD = 0.05;

  public static function run():Void {
    final scenario = RackScenario.build();
    final pose = scenario.worker.body.character.pose;
    var closest = Math.POSITIVE_INFINITY;
    var highest = Math.NEGATIVE_INFINITY;
    var ticks = 0;
    var reached = 0;
    while (!scenario.worker.currentJobDone() && ticks++ < 900) {
      scenario.tick();
      // Only in the place step, and only while the hand is held fully out by a reach: as it is
      // released it blends into the gait, which carries it behind the chest.
      if (scenario.worker.currentStep() != 1
        || scenario.worker.body.reachWeight(materia.human.HumanLimb.ArmR) < 1.0) {
        continue;
      }
      reached++;
      final chest = pose.bonePosition(HumanBone.Chest);
      final hand = pose.bonePosition(HumanBone.HandR);
      final shoulder = pose.bonePosition(HumanBone.UpperArmR);
      final elbow = pose.bonePosition(HumanBone.ForearmR);
      if (chest == null || hand == null || shoulder == null || elbow == null) throw "Missing withdrawal bone position";
      closest = Math.min(closest, hand[0] - chest[0]);
      highest = Math.max(highest, elbow[2] - shoulder[2]);
    }
    if (!scenario.worker.currentJobDone()) throw "The withdrawal job did not finish";
    if (reached < 60) throw 'The hand was held out by a reach for only $reached ticks';
    if (closest
      < MIN_AHEAD) {
      throw 'The hand came ${closest} m in front of the chest; it should stay at least $MIN_AHEAD m ahead';
    }
    if (highest > 0.0) throw 'The elbow rose ${highest} m above the shoulder';
    println('place withdrawal: hand stayed at least ${closest.roundTo(3)} m ahead of the chest, elbow below the shoulder');
  }
}
