import motionkit.kinematics.WireKinematics;
import motionkit.kinematics.WireSetKinematics;
import toolpathkit.motion.WireBinding;
import toolpathkit.motion.WireProcessError;
import toolpathkit.motion.WireTrajectoryChecks;
import toolpathkit.path.Provenance;

class WireTrajectoryTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function geometry(length:Float, stroke:Float, id:String = "test-spring"):WireKinematics
    return new WireKinematics({plane: 0.0, x0: 0.0, z0: 0.0}, {plane: 1.0, x0: 0.0, z0: 0.0}, 0, 1, length, stroke,
      id);

  static function runCheck(power:Array<Array<Float>>, wire:WireBinding, code:String, depth:Int = 24,
      cells:Int = 100000):Void {
    var report = WireTrajectoryChecks.logicalSegment(power, wire, depth, cells), failure = report.failure;
    check(report.cells > 0, "certificate performs bounded work");
    if (code == "") check(failure == null, 'Expected certificate, got ${failure == null ? "" : failure.message}');
    else {
      check(failure != null, 'Expected $code refusal');
      if (failure != null) check(failure.code == code, 'Expected $code, got ${failure.code}: ${failure.message}');
    }
  }

  public static function run():Int {
    checks = 0;
    var taut = new WireBinding(geometry(1, 0.05)), constant = [[0.0], [0.0], [0.0], [0.0]];
    runCheck(constant, taut, "");
    runCheck([[0.0], [0.0], [0.0, 0.4, -0.4], [0.0]], new WireBinding(geometry(1, 0.002)), "WIRE_SPRING");
    var safe = WireTrajectoryChecks.logicalSegment([[0.0], [0.0], [0.0, 0.4, -0.4], [0.0]],
      new WireBinding(geometry(1, Math.sqrt(1 + 0.11 * 0.11) - 1)));
    check(safe.failure == null && safe.cells > 1,
      "subdivision proves a safe polynomial whose initial hull exceeds the stroke");
    var slack = new WireBinding(geometry(1.002, 0.01));
    runCheck([[-0.1, 0.2], [0.0], [0.0], [0.0]], slack, "WIRE_SPRING");
    var centre = 0.53125, peak = [0.01 - 0.01 * centre * centre, 0.02 * centre, -0.01];
    var narrow = geometry(1, Math.sqrt(1 + 0.009999 * 0.009999) - 1, "narrow-overstroke");
    for (i in 0...17) {
      var u = i / 16, dx = peak[0] + peak[1] * u + peak[2] * u * u;
      check(narrow.springProblem([0.0, 0, dx, 0]) == null, "coarse time samples all miss the narrow overstroke");
    }
    var report = WireTrajectoryChecks.logicalSegment([[0.0], [0.0], peak, [0.0]], new WireBinding(narrow));
    check(report.failure != null && report.failure.code == "WIRE_SPRING",
      "continuous certificate finds the violation between coarse samples");
    var travel = new WireBinding(geometry(1, 0.05));
    travel.setTravel([-1.0, -1, -1, -1], [0.2, 1, 0.2, 1]);
    runCheck([[0.0, 1, -1], [0.0], [0.0, 1, -1], [0.0]], travel, "WIRE_TRAVEL");
    var installed = new WireBinding(new WireSetKinematics([geometry(1, 0.05, "base"), geometry(1, 0.002, "second")]));
    runCheck([[0.0], [0.0], [0.0, 0.4, -0.4], [0.0]], installed, "WIRE_SPRING");
    runCheck([[0.0], [0.0], [0.0, 0.4, -0.4], [0.0]], new WireBinding(geometry(1, 0.002)), "WIRE_SPRING", 0);
    runCheck([[0.0], [0.0], [0.0, 0.4, -0.4], [0.0]], new WireBinding(geometry(1, 0.002)), "WIRE_CERTIFICATE_BUDGET",
      24, 1);
    var cam = new WireProcessError("WIRE_SPRING", Provenance.cam(12, "wing-tip"), "spring test", 0.5);
    check(cam.toString().indexOf("cam:12") >= 0 && cam.toString().indexOf("wing-tip") >= 0,
      "compiled CAM diagnostic retains its operation and feature");
    var gcode = new WireProcessError("WIRE_TRAVEL", new Provenance(23, 4, 10), "axis test", 0.5);
    check(gcode.toString().indexOf("line 23 column 4") >= 0 && gcode.toString().indexOf("0.5") >= 0,
      "compiled G-code diagnostic retains source and time");
    println('Continuous wire trajectory tests passed ($checks assertions)');
    return checks;
  }
}
