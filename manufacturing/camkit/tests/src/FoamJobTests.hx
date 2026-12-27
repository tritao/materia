import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import camkit.foam.FoamCutSettings;
import camkit.foam.FoamJob;
import camkit.foam.FoamKerfField;
import camkit.foam.FoamProfile;
import camkit.foam.RuledProfiles;
import camkit.foam.RuledProfiles.ProfileSync;
import camkit.foam.Ruledness;
import camkit.hotwire.HotWireTestParts;
import motionkit.kinematics.IkTolerance;
import motionkit.kinematics.WireKinematics;
import motionkit.path.OrientationPolicy;
import motionkit.planner.ToppraPathTiming;
import motionkit.program.MotionProgram;
import motionkit.robot.ProgramCompiler;
import motionkit.robot.StartTolerances;
import motionkit.trajectory.ValidationLimits;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;
import toolpathkit.foam.HotWireMaterial;
import toolpathkit.geometry.GeometryOffset;
import toolpathkit.geometry.PathGeometry;
import toolpathkit.motion.HeaterBinding;
import toolpathkit.motion.MachineBinding;
import toolpathkit.motion.ToolpathChannels;
import toolpathkit.motion.ToolpathMotion;
import toolpathkit.motion.WireBinding;
import toolpathkit.path.MoveKind;
import toolpathkit.path.RuledGeometry;
import toolpathkit.path.ToolpathProgram;
import toolpathkit.setup.Fixture;
import toolpathkit.setup.Setup;
import toolpathkit.setup.SetupStock;
import toolpathkit.setup.WireFrame;

class FoamJobTests {
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  static function p(x:Float, y:Float, z:Float):Vec3 return new Vec3(x, y, z);

  static function setup(length:Float, ?fixtures:Array<Fixture>):Setup return new Setup("wire", p(0, 0, 0),
    new SetupStock(-0.2, 0.4, 0, length, 0.35, -0.05, 0.45, fixtures),
    new WireFrame(p(0, 0, 0), p(1, 0, 0), p(0, 0, -1), 0, length));

  static function job(length:Float, kerf:Float = 0, ?fixtures:Array<Fixture>):FoamJob
    return new FoamJob(setup(length, fixtures), {a: p(-0.3, -0.45, 0), b: p(-0.3, -0.45, length)},
      new FoamCutSettings(0.01, 30, 0.0004, 2, kerf, kerf, 0.01, 0.00005));

  static function refuses(action:() -> Void, fragment:String):Void {
    var message = "";
    try action() catch (error:Exception) message = '$error';
    check(message.contains(fragment), 'Expected "$fragment", got "$message"');
  }

  static function verifyProgram(program:ToolpathProgram, length:Float):Array<PathGeometry> {
    check(program.wireFindings.length == 0, "CAM emits valid paired wire IR");
    var powered = false;
    var waiting = 0;
    var cold = 0;
    var preheats = 0;
    var contours:Array<PathGeometry> = [];
    for (op in program.ops) {
      switch op {
        case Heat(_, Power(watts), wait, _):
          powered = watts > 0;
          if (wait) {
            check(powered, "only positive power waits");
            waiting++;
          }
        case Move(kind, geometry, feed, _, source):
          check(source.operationId == "cam:0", "all phases retain operation provenance");
          if (kind == MoveKind.Cut) {
            check(powered && feed > 0, "every cut is powered and fed");
            contours.push(geometry);
          } else {
            cold++;
            check(!powered, "every rapid is cold");
          }
        case End(_): check(!powered, "the program ends with wire power off");
        case Dwell(seconds, _):
          check(powered && seconds == 2, "sensorless preheat is explicit and powered");
          preheats++;
        case _: throw "Foam job emitted an unrelated operation";
      }
    }
    check(waiting == 1 && preheats == 1 && cold >= 3,
      "voltage settling and timed preheat separate cold approach from cutting");
    check(contours.length >= 3, "cut includes lead-in, contour and lead-out");
    // Exercise actual wire lowering, including the wait barrier and heater
    // distance events, rather than merely checking enum constructors.
    var geometry = new WireKinematics({plane: -0.1, x0: 0.0, z0: 0.0}, {plane: length + 0.1, x0: 0.0, z0: 0.0}, 0,
      length, length + 0.2, 0.5);
    var binding = MachineBinding.forWire("wire", new WireBinding(geometry), 0.1, new ToolpathChannels(""));
    binding.heaters.set("wire", new HeaterBinding(20, 50, 10));
    var lowered = ToolpathMotion.lower(program, binding).program;
    if (lowered == null) throw "CAM wire program did not lower";
    var waits = 0;
    var paths = 0;
    for (op in lowered.ops) {
      switch op {
        case WaitInput(_, _, _):
          waits++;
        case FollowPath(_, _, _, _):
          paths++;
        case _:
      }
    }
    check(waits == 1 && paths >= 2, "wire CAM lowers to a real heater barrier and paired motion paths");
    compile(lowered, geometry);
    return contours.slice(1, contours.length - 1);
  }

  static function compile(program:MotionProgram, geometry:WireKinematics):Void {
    var start:Null<Transform3> = null;
    for (op in program.ops) {
      if (op is FollowPath(path, _, _, _)) {
        if (start == null) start = path.primitives[0].startWaypoint().pose;
      }
    }
    if (start == null) throw "CAM program has no motion start";
    var q = geometry.solvePose(start, [0.0, 0, 0, 0], new IkTolerance(1e-6, 0.001), OrientationPolicy.FreeAboutTool);
    if (q == null) throw "CAM fixture start is unreachable";
    var limits = new ValidationLimits(4, Int64.ofInt(1), Int64.ofInt(1));
    for (i in 0...4) {
      limits.position(i, -4, 4);
      limits.velocity(i, 0.2);
      limits.acceleration(i, 1);
      limits.jerk(i, 50);
    }
    var compiler = new ProgramCompiler(geometry, limits, "wire", [0.2, 0.2, 0.2, 0.2], [1.0, 1, 1, 1], [
      50.0,
      50,
      50,
      50
    ],
      ["foam-job test", "foam-job test", "foam-job test", "foam-job test"],
      StartTolerances.uniform(4, 1e-6, 1e-6, 1e-6), new ToppraPathTiming(), 0.005, 0.1, 0.00005, 0.001);
    var compiled = compiler.compile(program, q, Int64.ofInt(500));
    var plans = 0;
    for (block in compiled.blocks) {
      for (plan in block.plans) {
        plans++;
        check(plan.jointCount == 4 && plan.durationSeconds > 0, "CAM produces certified four-axis native plans");
      }
    }
    check(plans >= 3, "approach, heated contour and retraction all reach the planner");
    compiled.dispose();
  }

  static function solid(part:Part, length:Float, label:String):Void {
    var producer = job(length).fromSolid(part, label);
    var program = producer.finish();
    var contour = verifyProgram(program, length);
    check(producer.reports.length == 1 && producer.reports[0].deviationBound <= 0.00005,
      "CAD ruledness evidence is retained");
    var a = new FoamProfile([for (curve in contour) RuledGeometry.sides(curve).a]);
    var b = new FoamProfile([for (curve in contour) RuledGeometry.sides(curve).b]);
    var left = a.sample(0.00005 / 8);
    var right = b.sample(0.00005 / 8);
    var paired = new RuledProfiles(left.contour, right.contour, [
      for (i in 0...contour.length) new ProfileSync(left.knots[i], right.knots[i])
    ]);
    var frame = new Plane(new Vector(), Vector.X(), Vector.Y());
    var report = Ruledness.measure(part, frame, paired, 0.00005);
    check(report.deviationBound <= 0.00005, '$label emitted ruled surface reproduces independent CAD sections');
    check(part.volume() > 0, "the job borrows the CAD part");
    println('Foam job $label: ${contour.length} contour spans, ${program.ops.length} ops, ${report.deviationBound * 1e6} um emitted-surface bound');
    part.close();
  }

  public static function run():Int {
    checks = 0;
    var materialPart = HotWireTestParts.frustum();
    var field = new FoamKerfField(HotWireMaterial.eps(), 20, 0.0004);
    var materialJob = new FoamJob(setup(0.4), {a: p(-0.3, -0.45, 0), b: p(-0.3, -0.45, 0.4)},
      new FoamCutSettings(0.005, 30, 0.0004, 2, null, null, 0.01, 0.00005, 100000, field));
    verifyProgram(materialJob.fromSolid(materialPart, "material-frustum").finish(), 0.4);
    check(materialJob.reports.length == 1, "material-dependent CAM borrows and checks the CAD solid");
    materialPart.close();
    solid(HotWireTestParts.starPrism(), 0.3, "star");
    solid(HotWireTestParts.frustum(), 0.4, "frustum");
    solid(HotWireTestParts.wingPanel(), 0.6, "wing");
    var frustum = HotWireTestParts.frustum();
    var compensated = job(0.4, 0.0006).fromSolid(frustum, "compensated");
    verifyProgram(compensated.finish(), 0.4);
    var count = compensated.finish().ops.length;
    var base = Part.sphere(300);
    // Both stations section the sphere away from its poles: rejection must
    // come from its interior bulge, with a deviation, rather than an empty face.
    var sphere = base.translated(new Vector(0, 200, 0));
    base.close();
    refuses(() -> {
      compensated.fromSolid(sphere);
    }, "not ruled");
    check(compensated.finish().ops.length == count, "a rejected operation leaves the authored job unchanged");
    sphere.close();
    frustum.close();
    var fixture = new Fixture("top clamp", -0.08, 0.08, 0.19, 0.21, 0.17, 0.18);
    var held = HotWireTestParts.frustum();
    refuses(() -> {
      job(0.4, 0, [fixture]).fromSolid(held);
    }, "fixture");
    held.close();
    refuses(() -> {
      new FoamJob(setup(0.4), {a: p(0, -0.1, 0), b: p(0, -0.1, 0.4)}, new FoamCutSettings(0.01, 30, 0.0004, 2));
    }, "Cold wire");
    refuses(() -> {
      new FoamCutSettings(0.01, 30, 0.0004, 2, 0.0001);
    }, "physical wire");
    refuses(() -> {
      new FoamCutSettings(0.01, 30, 0.0004, 0);
    }, "preheat time");
    refuses(() -> {
      job(0.4).finish();
    }, "no cutting operations");
    var circle = new FoamProfile([for (i in 0...4) Arc(p(0, -0.1, 0), 0.02, i * Math.PI / 2, Math.PI / 2)]);
    var triangle = new FoamProfile([
      Line(p(0.03, -0.12, 0.4), p(0, -0.08, 0.4)),
      Line(p(0, -0.08, 0.4), p(-0.03, -0.12, 0.4)),
      Line(p(-0.03, -0.12, 0.4), p(0.03, -0.12, 0.4))
    ]);
    verifyProgram(job(0.4).ruled(circle, triangle,
      [new ProfileSync(0, 0), new ProfileSync(2, 2)], "mixed features").finish(), 0.4);
    var points = [p(-0.1, -0.1, 0.8), p(-0.05, -0.1, 0.8), p(-0.05, -0.2, 0.8), p(-0.1, -0.2, 0.8)];
    var section = new FoamProfile([for (i in 0...4) Line(points[i], points[(i + 1) % 4])]);
    var repeated = job(0.4, 0.0004).profile(section, "first").profile(new FoamProfile([
      for (curve in section.segments) GeometryOffset.translate(curve, [0.2, 0.0, 0])
    ]), "second").finish();
    var waits = 0;
    var ids = new Map<String, Bool>();
    for (op in repeated.ops) {
      switch op {
        case Heat(_, Power(watts), wait, _):
          if (wait) {
            check(watts > 0, "each operation waits for positive power");
            waits++;
          }
        case Move(_, _, _, _, source): if (source.operationId != null) ids.set(source.operationId, true);
        case _:
      }
    }
    check(waits == 2 && ids.exists("cam:0") && ids.exists("cam:1"),
      "sequential profile jobs keep distinct heat barriers and provenance");
    println('Foam job tests passed ($checks assertions)');
    return checks;
  }
}
