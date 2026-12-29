import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.WireKinematics;
import materia.motion.kinematics.WireSetKinematics;

class WireSetKinematicsTests {
  static var checks = 0;
  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }
  static function wire(index:Int, length:Float = 1, stroke:Float = 0.06):WireKinematics return WireKinematics({
    plane: -0.5,
    x0: 0.0,
    z0: index * 0.02
  }, {
    plane: 0.5,
    x0: 0.0,
    z0: index * 0.02
  }, -0.3, 0.3, length, stroke,
    'spring-$index');

  public static function run():Void {
    checks = 0;
    final wires = [for (i in 0...6) wire(i)];
    final bundle = WireSetKinematics(wires);
    final q = [0.1, 0.2, 0.12, 0.22];
    final points = bundle.allStationPoints(q);
    for (i in 0...6) {
      check(Math.abs(points[i][2] - points[0][2] - i * 0.02) < 1e-12, "installed root spacing follows each guide");
      check(Math.abs(points[i][5] - points[0][5] - i * 0.02) < 1e-12, "installed tip spacing follows each guide");
    }
    final third = WireSetKinematics(wires, 3);
    final expected = wires[3].stationPoints(q);
    final actual = third.stationPoints(q);
    for (i in 0...6) {
      check(Math.abs(expected[i] - actual[i]) < 1e-12,
        "selected base defines authored station coordinates");
    }
    final limited = wires.copy();
    limited[5] = wire(5, 1, 0.001);
    final fragile = WireSetKinematics(limited);
    final tapered = [0.0, 0, 0.1, 0];
    check(wires[0].springProblem(tapered) == null, "base wire accepts the test taper");
    final problem = fragile.ruledProblem(tapered);
    check(problem != null && problem.contains("spring-5"), "a non-base spring names its stroke failure");
    check(fragile.solvePose(wires[0].forward(tapered), tapered, IkTolerance()) == null,
      "inverse refuses a taper another installed wire cannot take");
    final slackWires = wires.copy();
    slackWires[4] = wire(4, 1.01);
    final slack = WireSetKinematics(slackWires);
    final start = [-0.1, 0.0, 0.1, 0.0];
    final end = [0.1, 0.0, -0.1, 0.0];
    check(slack.ruledProblem(start) == null && slack.ruledProblem(end) == null,
      "all springs are taut at the straight span ends");
    check(wires[0].linearSpanProblem(start, end) == null, "the base spring stays taut throughout");
    final interior = slack.linearSpanProblem(start, end);
    check(interior != null && interior.contains("spring-4") && interior.contains("slack"),
      "interior slack in another wire is refused analytically");
    var duplicate = false;
    try WireSetKinematics([wires[0], wires[0]]) catch (_:Exception) duplicate = true;
    check(duplicate, "duplicate spring identities are refused");
    println('Wire set kinematics tests passed ($checks assertions)');
  }
}
