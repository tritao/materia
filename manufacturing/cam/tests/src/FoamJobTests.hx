import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cam.foam.FoamCutSettings;
import materia.cam.foam.FoamJob;
import materia.cam.foam.FoamKerfField;
import materia.cam.foam.FoamProfile;
import materia.cam.foam.RuledProfiles;
import materia.cam.foam.RuledProfiles.ProfileSync;
import materia.cam.foam.Ruledness;
import materia.cam.hotwire.HotWireTestParts;
import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.WireKinematics;
import materia.motion.path.OrientationPolicy;
import materia.motion.planner.ToppraPathTiming;
import materia.motion.program.MotionProgram;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.StartTolerances;
import materia.motion.trajectory.ValidationLimits;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;
import materia.toolpath.foam.HotWireMaterial;
import materia.toolpath.geometry.GeometryOffset;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.motion.HeaterBinding;
import materia.toolpath.motion.MachineBinding;
import materia.toolpath.motion.ToolpathChannels;
import materia.toolpath.motion.ToolpathMotion;
import materia.toolpath.motion.WireBinding;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.RuledGeometry;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Fixture;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.SetupStock;
import materia.toolpath.setup.WireFrame;

class FoamJobTests {
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  static function p(x:Float, y:Float, z:Float):Vec3 return Vec3(x, y, z);

  static function setup(length:Float, ?fixtures:Array<Fixture>):Setup return Setup("wire", p(0, 0, 0),
    SetupStock({
      minX: -0.2,
      maxX: 0.4,
      minY: 0,
      maxY: length,
      top: 0.35,
      bottom: -0.05,
      safeZ: 0.45,
      fixtures: fixtures
    }),
    WireFrame(p(0, 0, 0), p(1, 0, 0), p(0, 0, -1), 0, length));

  static function job(length:Float, kerf:Float = 0, ?fixtures:Array<Fixture>):FoamJob
    return FoamJob(setup(length, fixtures), {a: p(-0.3, -0.45, 0), b: p(-0.3, -0.45, length)},
      FoamCutSettings(0.01, 30, 0.0004, 2, {kerfA: kerf, kerfB: kerf, clearance: 0.01, tolerance: 0.00005}));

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
    final contours:Array<PathGeometry> = [];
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
    final geometry = WireKinematics({plane: -0.1, x0: 0.0, z0: 0.0}, {plane: length + 0.1, x0: 0.0, z0: 0.0}, 0,
      length, length + 0.2, 0.5);
    final binding = MachineBinding.forWire("wire", WireBinding(geometry), 0.1, ToolpathChannels(""));
    binding.heaters.set("wire", HeaterBinding(20, 50, 10));
    final lowered = ToolpathMotion.lower(program, binding).program;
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
    final q = geometry.solvePose(start, [0.0, 0, 0, 0], IkTolerance(1e-6, 0.001), OrientationPolicy.FreeAboutTool);
    if (q == null) throw "CAM fixture start is unreachable";
    final limits = ValidationLimits(4, Int64.ofInt(1), Int64.ofInt(1));
    for (i in 0...4) {
      limits.position(i, -4, 4);
      limits.velocity(i, 0.2);
      limits.acceleration(i, 1);
      limits.jerk(i, 50);
    }
    final compiler = ProgramCompiler(geometry,
      limits,
      "wire",
      {
        maxVelocity: [0.2, 0.2, 0.2, 0.2],
        maxAcceleration: [1.0, 1, 1, 1],
        maxJerk: [
          50.0,
          50,
          50,
          50
        ],
        jerkProvenance: ["foam-job test", "foam-job test", "foam-job test", "foam-job test"],
        startTolerances: StartTolerances.uniform(4, 1e-6, 1e-6, 1e-6)
      },
      {
        timing: ToppraPathTiming(),
        cartesianResolution: 0.005,
        maxJointJump: 0.1,
        positionTolerance: 0.00005,
        orientationTolerance: 0.001
      });
    final compiled = compiler.compile(program, q, Int64.ofInt(500));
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
    final producer = job(length).fromSolid(part, label);
    final program = producer.finish();
    final contour = verifyProgram(program, length);
    check(producer.reports.length == 1 && producer.reports[0].deviationBound <= 0.00005,
      "CAD ruledness evidence is retained");
    final a = FoamProfile([for (curve in contour) RuledGeometry.sides(curve).a]);
    final b = FoamProfile([for (curve in contour) RuledGeometry.sides(curve).b]);
    final left = a.sample(0.00005 / 8);
    final right = b.sample(0.00005 / 8);
    final paired = RuledProfiles(left.contour, right.contour, [
      for (i in 0...contour.length) ProfileSync(left.knots[i], right.knots[i])
    ]);
    final frame = Plane(Vector(), Vector.X(), Vector.Y());
    final report = Ruledness.measure(part, frame, paired, 0.00005);
    check(report.deviationBound <= 0.00005, '$label emitted ruled surface reproduces independent CAD sections');
    check(part.volume() > 0, "the job borrows the CAD part");
    println('Foam job $label: ${contour.length} contour spans, ${program.ops.length} ops, ${report.deviationBound * 1e6} um emitted-surface bound');
    part.close();
  }

  public static function run():Int {
    checks = 0;
    final materialPart = HotWireTestParts.frustum();
    final field = FoamKerfField(HotWireMaterial.eps(), 20, 0.0004);
    final materialJob = FoamJob(setup(0.4), {a: p(-0.3, -0.45, 0), b: p(-0.3, -0.45, 0.4)},
      FoamCutSettings(0.005, 30, 0.0004, 2, {
        clearance: 0.01,
        tolerance: 0.00005,
        maxSegments: 100000,
        kerfField: field
      }));
    verifyProgram(materialJob.fromSolid(materialPart, "material-frustum").finish(), 0.4);
    check(materialJob.reports.length == 1, "material-dependent CAM borrows and checks the CAD solid");
    materialPart.close();
    solid(HotWireTestParts.starPrism(), 0.3, "star");
    solid(HotWireTestParts.frustum(), 0.4, "frustum");
    solid(HotWireTestParts.wingPanel(), 0.6, "wing");
    final frustum = HotWireTestParts.frustum();
    final compensated = job(0.4, 0.0006).fromSolid(frustum, "compensated");
    verifyProgram(compensated.finish(), 0.4);
    final count = compensated.finish().ops.length;
    final base = Part.sphere(300);
    // Both stations section the sphere away from its poles: rejection must
    // come from its interior bulge, with a deviation, rather than an empty face.
    final sphere = base.translated(Vector(0, 200, 0));
    base.close();
    refuses(() -> {
      compensated.fromSolid(sphere);
    }, "not ruled");
    check(compensated.finish().ops.length == count, "a rejected operation leaves the authored job unchanged");
    sphere.close();
    frustum.close();
    final fixture = Fixture("top clamp", -0.08, 0.08, 0.19, 0.21, 0.17, 0.18);
    final held = HotWireTestParts.frustum();
    refuses(() -> {
      job(0.4, 0, [fixture]).fromSolid(held);
    }, "fixture");
    held.close();
    refuses(() -> {
      FoamJob(setup(0.4), {a: p(0, -0.1, 0), b: p(0, -0.1, 0.4)}, FoamCutSettings(0.01, 30, 0.0004, 2));
    }, "Cold wire");
    refuses(() -> {
      FoamCutSettings(0.01, 30, 0.0004, 2, {kerfA: 0.0001});
    }, "physical wire");
    refuses(() -> {
      FoamCutSettings(0.01, 30, 0.0004, 0);
    }, "preheat time");
    refuses(() -> {
      job(0.4).finish();
    }, "no cutting operations");
    final circle = FoamProfile([for (i in 0...4) Arc(p(0, -0.1, 0), 0.02, i * Math.PI / 2, Math.PI / 2)]);
    final triangle = FoamProfile([
      Line(p(0.03, -0.12, 0.4), p(0, -0.08, 0.4)),
      Line(p(0, -0.08, 0.4), p(-0.03, -0.12, 0.4)),
      Line(p(-0.03, -0.12, 0.4), p(0.03, -0.12, 0.4))
    ]);
    verifyProgram(job(0.4).ruled(circle, triangle,
      [ProfileSync(0, 0), ProfileSync(2, 2)], "mixed features").finish(), 0.4);
    final points = [p(-0.1, -0.1, 0.8), p(-0.05, -0.1, 0.8), p(-0.05, -0.2, 0.8), p(-0.1, -0.2, 0.8)];
    final section = FoamProfile([for (i in 0...4) Line(points[i], points[(i + 1) % 4])]);
    final repeated = job(0.4, 0.0004).profile(section, "first").profile(FoamProfile([
      for (curve in section.segments) GeometryOffset.translate(curve, [0.2, 0.0, 0])
    ]), "second").finish();
    var waits = 0;
    final ids = Map<String, Bool>();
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
