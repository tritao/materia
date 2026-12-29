import materia.kinematics.KinematicSnapshot;
import materia.motion.robot.JointLifts;
import std.wire.JsonWire;

/** A return to the press may use a nearer rotary turn only if the whole checked stroke still fits. */
class BendingStrokeWindingChecks {
  public static function main():Void run();

  public static function run():Void {
    final cell = BendingCell(BendingPartPlan(2), materia.machine.robotics.CobotClass.Reach1300, 450, 550);
    final arm = BendingRobotGeometry(cell.arm).arm;
    final lifts = JointLifts(arm, [for (_ in 0...6) true]);
    final entry = [
      -2.3325943509231033,
      -1.6973630140994973,
      2.056012059245519,
      -0.3586493037310064,
      0.8089983976295929,
      -0.7853979109113651
    ];
    final next = entry.copy();
    next[0] += 0.2;
    final reference = entry.copy();
    reference[0] = 1.9351399188445493;
    final source = [entry.copy(), next.copy()];
    final original = JsonWire.encode(source);
    final chosen = BendingStrokeWinding.choose(arm, lifts, entry, source, reference);
    if (Math.abs(chosen.entry[0] - entry[0] - 2 * Math.PI) > 0.000000001)
      throw "The press return must select the nearer legal base turn from the post-pickup reference";
    if (JsonWire.encode(source) != original) throw "Winding selection must preserve the accepted source stroke";
    for (i in 0...source.length) {
      if (BendingRobotGripCheck.marginFailure(arm, chosen.samples[i]) != null)
        throw "A selected stroke lost its margin";
      final a = KinematicSnapshot.of(arm.stateOf(source[i]));
      final b = KinematicSnapshot.of(arm.stateOf(chosen.samples[i]));
      for (body in 0...arm.model.bodyCount()) {
        for (point in [
          [0.0, 0.0, 0.0],
          [0.1, 0.0, 0.0],
          [0.0, 0.1, 0.0],
          [0.0, 0.0, 0.1]
        ]) {
          final before = a.bodyPose(body).transformPoint(point[0], point[1], point[2]);
          final after = b.bodyPose(body).transformPoint(point[0], point[1], point[2]);
          if (Math.abs(before.x - after.x) + Math.abs(before.y - after.y) + Math.abs(before.z - after.z) > 0.00000001)
            throw "A stroke winding changed a physical link pose";
        }
      }
    }
    final later = entry.copy();
    later[0] += 2;
    final limited = BendingStrokeWinding.choose(arm, lifts, entry, [entry.copy(), later], reference);
    if (Math.abs(limited.entry[0] - entry[0]) > 0.000000001)
      throw "A nearer start winding must be refused when its later stroke crosses the joint margin";
    final singular = entry.copy();
    singular[4] = 0;
    var refused = false;
    try BendingStrokeWinding.choose(arm, lifts, entry, [entry.copy(), singular], reference)
    catch (_:Exception) refused = true;
    if (!refused) throw "Rotary winding must not hide a singular later stroke";
    println("Bending stroke winding passed: nearer return, full link poses, whole-stroke margins and wrist conditioning retained");
  }
}
