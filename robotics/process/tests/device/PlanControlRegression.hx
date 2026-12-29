import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.TrajectorySegment;
import std.Int64;

class PlanControlRegression {
  public static function main():Void {
    final segments = [for (i in 0...4) TrajectorySegment(Int64.ofInt(i * 1000000),
      Int64.ofInt(1000000),
      [for (_ in 0...6) [0.0]])];
    final plan = ExecutionPlanSubmission(Int64.ofInt(1), Int64.ofInt(1), Int64.ofInt(1), 0, {
      position: [for (_ in 0...6) 0.0],
      velocity: [for (_ in 0...6) 0.0],
      acceleration: [for (_ in 0...6) 0.0]
    }, segments);
    println('Plan control: ${plan.startPosition.length} joints, ${plan.segments.length} segments, '
      + '${plan.controlAcceleration.length} control accelerations');
    if (plan.controlAcceleration.length
      != plan.startPosition.length) {
      throw "Control-acceleration defaults are sized by segments instead of joints";
    }
    final explicit = make(segments, [for (_ in 0...6) 2.0]);
    if (explicit.controlAcceleration.get(5) != 2.0) throw "Explicit joint acceleration lost";
    var rejected = false;
    try make(segments, [for (_ in 0...4) 2.0]) catch (_:Exception) rejected = true;
    if (!rejected) throw "Segment-sized control acceleration accepted";
    println("Default and explicit joint arrays pass; segment-sized array rejected");
  }
  static function make(segments:Array<TrajectorySegment>, control:Array<Float>):ExecutionPlanSubmission {
    return ExecutionPlanSubmission(Int64.ofInt(1), Int64.ofInt(1), Int64.ofInt(1), 0, {
      position: [for (_ in 0...6) 0.0],
      velocity: [for (_ in 0...6) 0.0],
      acceleration: [for (_ in 0...6) 0.0]
    }, segments, {
      endsAtRest: true,
      jerkUnchecked: false,
      controlAcceleration: control
    });
  }
}
