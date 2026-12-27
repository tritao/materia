import kinematicskit.KinematicSnapshot;
import motionkit.robot.JointLifts;
import std.wire.JsonWire;

/** A return to the press may use a nearer rotary turn only if the whole checked stroke still fits. */
class BendingStrokeWindingChecks {
  public static function main():Void run();

  public static function run():Void {
    var cell = new BendingCell(new BendingPartPlan(2), machinekit.robotics.CobotClass.Reach1300, 450, 550);
    var arm = new BendingRobotGeometry(cell.arm).arm;
    var lifts = new JointLifts(arm, [for (_ in 0...6) true]);
    var entry = [
      -2.3325943509231033,
      -1.6973630140994973,
      2.056012059245519,
      -0.3586493037310064,
      0.8089983976295929,
      -0.7853979109113651
    ];
    var next = entry.copy();
    next[0] += 0.2;
    var reference = entry.copy();
    reference[0] = 1.9351399188445493;
    var source = [entry.copy(), next.copy()], original = JsonWire.encode(source);
    var chosen = BendingStrokeWinding.choose(arm, lifts, entry, source, reference);
    if (Math.abs(chosen.entry[0] - entry[0] - 2 * Math.PI) > 0.000000001)
      throw "The press return must select the nearer legal base turn from the post-pickup reference";
    if (JsonWire.encode(source) != original) throw "Winding selection must preserve the accepted source stroke";
    for (i in 0...source.length) {
      if (BendingRobotGripCheck.marginFailure(arm, chosen.samples[i]) != null)
        throw "A selected stroke lost its margin";
      var a = KinematicSnapshot.of(arm.stateOf(source[i])), b = KinematicSnapshot.of(arm.stateOf(chosen.samples[i]));
      for (body in 0...arm.model.bodyCount()) {
        for (point in [
          [0.0, 0.0, 0.0],
          [0.1, 0.0, 0.0],
          [0.0, 0.1, 0.0],
          [0.0, 0.0, 0.1]
        ]) {
          var before = a.bodyPose(body).transformPoint(point[0], point[1], point[2]);
          var after = b.bodyPose(body).transformPoint(point[0], point[1], point[2]);
          if (Math.abs(before.x - after.x) + Math.abs(before.y - after.y) + Math.abs(before.z - after.z) > 0.00000001)
            throw "A stroke winding changed a physical link pose";
        }
      }
    }
    var later = entry.copy();
    later[0] += 2;
    var limited = BendingStrokeWinding.choose(arm, lifts, entry, [entry.copy(), later], reference);
    if (Math.abs(limited.entry[0] - entry[0]) > 0.000000001)
      throw "A nearer start winding must be refused when its later stroke crosses the joint margin";
    var singular = entry.copy();
    singular[4] = 0;
    var refused = false;
    try BendingStrokeWinding.choose(arm, lifts, entry, [entry.copy(), singular], reference)
    catch (_:Exception) refused = true;
    if (!refused) throw "Rotary winding must not hide a singular later stroke";
    println("Bending stroke winding passed: nearer return, full link poses, whole-stroke margins and wrist conditioning retained");
  }
}
