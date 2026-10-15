package motionkit.robot;

import motionkit.kinematics.Pose3;
import robotkit.spatial.Vec3;

/** Translate the authored absolute search limits into the force owner's measured entry frame. */
class SeatingForceWindow {
  public final lowerM:Float;
  public final upperM:Float;
  public final press:Vec3;
  public final goal:Pose3;
  public final entry:Pose3;
  public function new(goal:Pose3, entry:Pose3, press:Vec3, searchDistance:Float, overtravel:Float) {
    if (goal == null || entry == null || press == null || !Math.isFinite(searchDistance) || searchDistance <= 0 ||
        !Math.isFinite(overtravel) || overtravel < 0 || overtravel >= searchDistance)
      throw "Seating force regulation needs an existing finite search envelope";
    this.press = press.normalized(); this.goal = goal; this.entry = entry;
    var offset = new Vec3(entry.x-goal.x,entry.y-goal.y,entry.z-goal.z).dot(this.press);
    lowerM = -searchDistance-offset; upperM = overtravel-offset;
    if (!Math.isFinite(lowerM) || !Math.isFinite(upperM) || lowerM > 0 || upperM <= 0)
      throw "Seating force regulation entry is outside its absolute search envelope or has no remaining press travel";
  }
}
