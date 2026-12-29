import materia.motion.path.PosePath;
import materia.motion.path.WeavePattern;
import materia.motion.path.WeaveProfile;
import materia.process.WeldCorner.WristLimits;
import materia.process.WeldingPlanRunner;
import materia.process.skill.WeldPlan;
import materia.process.skill.WeldPlan.WeldParameters;
import materia.process.skill.WeldPlan.WeldSegment;
import materia.process.tool.WeldBead;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

class WeldWeaveTests {
  static var assertions:Int = 0;
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
    assertions++;
  }
  static function parameters(speed:Float):WeldParameters return {
    wireSpeed: 8.0,
    voltage: 24.0,
    travelSpeed: speed,
    approach: 0.04,
    startDwell: 0.15,
    craterDwell: 0.15,
    burnback: 0.1,
    weave: WeaveProfile(WeavePattern.Sine, 0.002, 50.0, speed)
  };
  static function path(rotation:Quat, speed:Float):PosePath {
    final segment = WeldSegment(Transform3.from(Vec3(0.0, 0.0, 0.0), rotation),
      Transform3.from(Vec3(0.18, 0.0, 0.0), rotation),
      "fillet",
      Vec3(0.0, 0.0, 1.0));
    return PosePath(WeldingPlanRunner.FRAME,
      WeldingPlanRunner.pathOf(WeldPlan([segment], parameters(speed)),
      speed,
      WristLimits(3.0, 2.0),
      [0]));
  }
  public static function run():Void {
    final a = path(Quat.identity(), 0.01);
    final b = path(Quat.fromAxisAngle(Vec3(0.0, 0.0, 1.0), Math.PI / 2), 0.01);
    check(Math.abs(a.length() - 0.18) < 1e-12, "woven travel remains seam progress");
    var maximum = 0.0;
    for (i in 0...101) {
      final s = 0.18 * i / 100;
      final p = a.poseAt(s);
      final q = b.poseAt(s);
      maximum = Math.max(maximum, Math.abs(p.y));
      check(Math.abs(p.x - q.x) < 1e-12 && Math.abs(p.y - q.y) < 1e-12 && Math.abs(p.z - q.z) < 1e-12,
        "weave direction is independent of the torch roll");
    }
    check(maximum > 0.0019, "the native preflight path contains the authored weave");
    final area = 0.007 * 0.007 / 2.0;
    final speed = (8.0 / 60.0) * Math.PI * 0.0012 * 0.0012 / 4.0 * 0.95 / area;
    final woven = path(Quat.identity(), speed);
    final bead = WeldBead([0.0, 0.0, 0.0], [0.18, 0.0, 0.0], [0.0, 0.0, 1.0], [0.0, 1.0, 0.0], 1.2, 0.95);
    final steps = Math.ceil(woven.length() / (speed * 0.002));
    final dt = woven.length() / speed / steps;
    for (i in 0...steps) {
      final p = woven.poseAt(woven.length() * (i + 0.5) / steps);
      bead.step(dt, true, 8.0, [p.x, p.y, p.z]);
    }
    check(Math.abs(bead.meanLeg(0.15, 0.85) - 0.007) < 0.0005,
      "a woven pass deposits a measured 7 mm leg at the seam-progress feed");
    check(bead.gaps() == 0 && bead.stray == 0.0,
      "woven positions deposit into the seam stations without gaps or stray metal");
    check(Math.abs(bead.deposited - area * 0.18) < 1e-12, "lateral motion does not increase metal per seam metre");
    println('ProcessKit weld weave tests passed ($assertions assertions)');
  }
}
