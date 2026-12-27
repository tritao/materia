import motionkit.kinematics.WireKinematics;
import motionkit.path.OrientationPolicy;
import motionkit.path.PoseDerivatives;
import motionkit.path.PosePath;
import motionkit.path.PoseSampling;
import motionkit.path.PoseWaypoint;
import motionkit.path.RuledPathPrimitive;
import motionkit.planner.ToppraPathTiming;
import motionkit.program.MotionOp;
import motionkit.program.MotionProgram;
import motionkit.robot.CompiledProgram;
import motionkit.robot.PathSampler;
import motionkit.robot.ProgramCompiler;
import motionkit.robot.StartTolerances;
import motionkit.trajectory.ValidationLimits;
import spatialkit.Vec3;
import std.Int64;
import toolpathkit.geometry.PathGeometry;
import toolpathkit.motion.RuledWirePrimitive;
import toolpathkit.motion.WireCornerBlender;
import toolpathkit.setup.WireFrame;

class WirePathTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 1e-9):Void
    check(Math.abs(actual - expected) <= tolerance, '$message: expected $expected, got $actual');

  static function refuses(action:() -> Void, fragment:String):Void {
    var message = "";
    try action() catch (error:Exception) message = '$error';
    check(message.contains(fragment), 'Expected "$fragment", got "$message"');
  }

  static function p(x:Float, y:Float, z:Float):Vec3 return new Vec3(x, y, z);

  static function frame():WireFrame return new WireFrame(p(0, 0, 0), p(1, 0, 0), p(0, 0, -1), 0.25, 0.75);

  static function primitive(g:PathGeometry, feed:Float = 0.1):RuledWirePrimitive
    return new RuledWirePrimitive(g, frame(), p(0, 0, 0), feed, 1e-5, 0.001);

  static function solver(length:Float = 0.99):WireKinematics
    return new WireKinematics({plane: 0.0, x0: 0.0, z0: 0.0}, {plane: 1.0, x0: 0.0, z0: 0.0}, 0.25, 0.75, length, 3,
      "test-spring");

  static function validationLimits(jointSpeed:Float = 2):ValidationLimits {
    var limits = new ValidationLimits(4, Int64.ofInt(1), Int64.ofInt(1));
    for (i in 0...4) {
      limits.position(i, -4, 4);
      limits.velocity(i, jointSpeed);
      limits.acceleration(i, 100);
      limits.jerk(i, 10000);
    }
    return limits;
  }

  static function compile(path:PosePath, kinematics:WireKinematics, jointSpeed:Float = 2):CompiledProgram {
    var limits = validationLimits(jointSpeed);
    var compiler = new ProgramCompiler(kinematics, limits, "wire", [jointSpeed, jointSpeed, jointSpeed, jointSpeed],
      [100.0, 100, 100, 100], [10000.0, 10000, 10000, 10000],
      ["wire-test", "wire-test", "wire-test", "wire-test"],
      StartTolerances.uniform(4, 1e-6, 1e-6, 1e-6), new ToppraPathTiming(), 0.005, 0.1, 1e-5, 0.001);
    var q = kinematics.solvePose(path.primitives[0].startWaypoint().pose, [0.0, 0, 0, 0],
      new motionkit.kinematics.IkTolerance(), FreeAboutTool);
    if (q == null) throw "wire test start is unreachable";
    return compiler.compile(new MotionProgram([FollowPath(path, "wire", 0.1, [])]), q, Int64.ofInt(600));
  }

  public static function run():Int {
    checks = 0;
    var g = Ruled(Line(p(0, 0, 0.25), p(1, 0, 0.25)), Line(p(0, 0, 0.75), p(0.5, 0, 0.75)));
    var line = primitive(g), path = new PosePath("wire", [line]), kinematics = solver();
    check(PoseSampling.pieces(line, 0.002, 0.1, true) == 1, "affine station lines need no interior IK samples");
    var rates = line.stationRatesAt(0.5), derivatives = line.derivativesAt(0.5);
    near(rates[0], 1, "root speed ratio");
    near(rates[3], 0.5, "tip speed ratio");
    // The wire direction is proportional to (-s/2, 1/2, 0), whose heading rate is 1/(1+s²).
    near(derivatives.angular[2], 0.8, "exact line angular derivative");
    near(derivatives.angularSecond[2], -0.64, "exact line angular second derivative");
    var compiled = compile(path, kinematics), plan = compiled.blocks[0].plans[0];
    near(plan.durationSeconds, 10, "faster face sets duration", 0.005 * 10);
    var middle = plan.evaluate(plan.durationSeconds / 2);
    var fastFeed = 0.75 * middle.velocities[0] + 0.25 * middle.velocities[2];
    var slowFeed = 0.25 * middle.velocities[0] + 0.75 * middle.velocities[2];
    near(fastFeed, 0.1, "fast face feed within FC3's 0.5 percent budget", 0.0005);
    near(slowFeed, 0.05, "slow face feed within FC3's 0.5 percent budget", 0.00025);
    near(slowFeed / fastFeed, 0.5, "exact face speed ratio");
    println('Wire frustum: ${plan.durationSeconds} s for 1 m / 0.5 m faces at 0.1 m/s; '
      + 'midpoint face speeds $fastFeed / $slowFeed m/s');
    for (i in 0...101) {
      var state = plan.evaluate(plan.durationSeconds * i / 100), stations = kinematics.stationPoints(state.positions);
      near(stations[3], stations[0] / 2, "both faces share the path fraction");
      near(state.positions[0], 1.25 * stations[0], "left guide extrapolation");
      near(state.positions[2], 0.25 * stations[0], "right guide extrapolation");
      near(stations[1], 0.25, "root station plane");
      near(stations[4], 0.75, "tip station plane");
    }
    // Independently certify an already-timed trajectory against a bad B
    // declaration. Its A pose and orientation still match: this isolates the
    // final second-face check from geometric-planner validation.
    var copied = motionkit.trajectory.Trajectory.fromSegments(plan.segments());
    var declared = new PosePath("wire", [new ShiftedStation(line)]), duration = plan.durationSeconds;
    var pending = new motionkit.robot.ProgramCompiler.PendingMotion(0, plan.startPositions(),
      plan.evaluate(duration).positions, copied, [], declared, [0.0, 1.0], [0.0, duration], null, 0, [0.0, 1.0],
      [0.0, 1.0], [0.0, duration]);
    var certification = new motionkit.robot.PlanCertification({solver: kinematics,
      limits: validationLimits(),
      timing: new ToppraPathTiming(),
      projection: null,
      motorSpace: null,
      jointPathPlanner: null,
      configurationConstraint: null,
      controllerPeriodSeconds: 0.001,
      startTolerances: StartTolerances.uniform(4, 1e-6, 1e-6, 1e-6),
      positionTolerance: 1e-5,
      planCheck: null,
      clearanceEvents: [],
      clearanceDepthLimit: 10,
      shapingDelay: 0.0,
      shapingTail: 0.0,
      shapingDeviation: 0.0,
      retimingBudget: null,
      mergeRefused: (_: String) -> {}
    });
    refuses(() -> {
      var bad = certification.certify(pending,
        new motionkit.robot.TimedMotionTransforms.TimedMotion(copied, null, false, []),
        Int64.ofInt(601), (_:String) -> {}, false);
      bad.dispose();
    }, "task-space tolerance");
    copied.dispose();
    compiled.dispose();

    // A guide outside the stock moves faster than either face. The joint
    // bound must slow the whole wire, preserving the face-speed ratio.
    var limited = primitive(Ruled(Line(p(0, 0, 0.25), p(0.01, 0, 0.25)), Line(p(0, 0, 0.75), p(0.005, 0, 0.75))));
    compiled = compile(new PosePath("wire", [limited]), kinematics, 0.02);
    plan = compiled.blocks[0].plans[0];
    check(plan.durationSeconds >= 0.01 / (0.02 / 1.25), "extrapolated guide speed caps the face feed");
    for (i in 0...21) {
      var state = plan.evaluate(plan.durationSeconds * i / 20);
      check(Math.abs(state.velocities[0]) <= 0.020001 && Math.abs(state.velocities[2]) <= 0.020001,
        "both guides respect their speed limits");
      near(state.positions[2], state.positions[0] / 5, "limited wire preserves taper");
    }
    compiled.dispose();

    // The root never moves; only the far face traces a circle. Neither grid
    // selection nor certification may use just the pose's stationary point.
    var arc = primitive(Ruled(Line(p(0, 0, 0.25), p(0, 0, 0.25)), Arc(p(0, 0, 0.75), 0.1, 0, 2 * Math.PI)), 0.05);
    check(PoseSampling.pieces(arc, 0.005, 0.1, true) > 100, "tip-only arc is sampled");
    compiled = compile(new PosePath("wire", [arc]), kinematics);
    plan = compiled.blocks[0].plans[0];
    near(plan.durationSeconds, 2 * Math.PI * 0.1 / 0.05, "tip-only arc feed", 0.005 * 2 * Math.PI * 0.1 / 0.05);
    for (i in 0...101) {
      var stations = kinematics.stationPoints(plan.evaluate(plan.durationSeconds * i / 100).positions);
      near(stations[0], 0, "pivot root X", 1e-6);
      near(stations[2], 0, "pivot root height", 1e-6);
      near(Math.sqrt(stations[3] * stations[3] + stations[5] * stations[5]), 0.1, "tip follows exact circle", 2e-6);
    }
    compiled.dispose();
    var wrong = new ShiftedStation(line);
    refuses(() -> {
      var bad = compile(new PosePath("wire", [wrong]), kinematics);
      bad.dispose();
    }, "station geometry");

    // Matching positions and directions do not make a change of the slow
    // face's speed ratio continuous. It must become another timing section.
    var next = primitive(Ruled(Line(p(1, 0, 0.25), p(2, 0, 0.25)), Line(p(0.5, 0, 0.75), p(0.75, 0, 0.75))));
    check(PathSampler.timingSections(new PosePath("wire", [line, next])).length == 2,
      "both-face rate discontinuity stops");
    var continued = primitive(Ruled(Line(p(1, 0, 0.25), p(2, 0, 0.25)), Line(p(0.5, 0, 0.75), p(1, 0, 0.75))));
    check(PathSampler.timingSections(new PosePath("wire", [line, continued])).length == 1,
      "both-face smooth line stays one section");
    var broken = primitive(Ruled(Line(p(1, 0, 0.25), p(2, 0, 0.25)), Line(p(0.6, 0, 0.75), p(1, 0, 0.75))));
    refuses(() -> {
      new PosePath("wire", [line, broken]);
    }, "disconnected wire station");

    // Endpoints are taut, but the guides become parallel in the middle.
    var slack = solver(1.01),
      crossing = primitive(Ruled(Line(p(0, 0, 0.25), p(0, 0, 0.25)), Line(p(0.1, 0, 0.75), p(-0.1, 0, 0.75))));
    check(slack.springProblem([-0.05, 0.0, 0.15, 0.0]) == null, "slack test start is taut");
    check(slack.springProblem([0.05, 0.0, -0.15, 0.0]) == null, "slack test end is taut");
    refuses(() -> {
      var bad = compile(new PosePath("wire", [crossing]), slack);
      bad.dispose();
    }, "go slack");

    // Analytic spatial derivatives agree with differentiation of the wire
    // direction, including an arc with a moving, offset root.
    var paired = primitive(Ruled(Arc(p(0, 0, 0.25), 0.2, 0, Math.PI), Arc(p(0.03, 0.01, 0.75), 0.1, 0, Math.PI)));
    var s = paired.length() * 0.37, h = 1e-5, before = paired.stationCoordinatesAt(s - h);
    var at = paired.stationCoordinatesAt(s),
      after = paired.stationCoordinatesAt(s + h),
      exact = paired.stationRatesAt(s);
    var second = paired.stationSecondAt(s);
    for (i in 0...6) {
      near(exact[i], (after[i] - before[i]) / (2 * h), "analytic station first derivative", 2e-8);
      near(second[i], (after[i] - 2 * at[i] + before[i]) / (h * h), "analytic station second derivative", 2e-6);
    }
    var pose = paired.waypointAt(s).pose;
    var analytic = paired.derivativesAt(s), numeric = PoseDerivatives.numeric(paired, s);
    var angular = motionkit.robot.ToolFreedom.requiredAngular(pose, numeric.angular, FreeAboutTool);
    for (i in 0...3) near(analytic.angular[i], angular[i], "spatial wire-direction derivative", 2e-7);
    rapidStations();
    roundedCorners();
    return checks;
  }

  /** A faceted tapered curve: both stations turn, by different amounts and at different speeds. */
  static function facets(count:Int):Array<RuledWirePrimitive> {
    function at(i:Int, radius:Float, y:Float):Vec3 {
      var angle = Math.PI / 2 * i / count;
      return p(radius * Math.sin(angle), radius * (1 - Math.cos(angle)), y);
    }
    return [
      for (i in 0...count)
        primitive(Ruled(Line(at(i, 0.1, 0.25), at(i + 1, 0.1, 0.25)), Line(at(i, 0.06, 0.75), at(i + 1, 0.06, 0.75))))
    ];
  }

  static function wirePath(primitives:Array<RuledPathPrimitive>):PosePath
    return new PosePath("wire", [for (primitive in primitives) primitive]);

  static function roundedCorners():Void {
    var tolerance = 0.00005, maxTurn = Math.PI * 5 / 6, moves = facets(24);
    var sharp = wirePath([for (move in moves) move]);
    check(PathSampler.timingSections(sharp).length == 24, "an unrounded facet stops the wire at each end");
    var rounded = WireCornerBlender.round(moves, [for (_ in 1...24) tolerance], maxTurn);
    check(rounded.stops.length == 0, "every facet corner is rounded");
    var path = wirePath(rounded.primitives);
    check(PathSampler.timingSections(path).length == 1, "the wire passes every rounded facet without a stop");
    near(path.length(), sharp.length(), "rounding keeps distance along the moves", 1e-12);
    var worst = 0.0, blends = 0;
    for (index in 0...rounded.primitives.length) {
      var piece = rounded.primitives[index], from = path.startOf(index), length = piece.length();
      if (!piece.stationsLinear()) blends++;
      for (i in 0...21) {
        var s = length * (i / 20), wanted = stationsAt(moves, from + s), found = piece.stationCoordinatesAt(s);
        worst = Math.max(worst, WireCornerBlender.faster([for (axis in 0...6) found[axis] - wanted[axis]]));
      }
      if (index > 0) {
        var before = rounded.primitives[index - 1], end = before.length();
        for (axis in 0...6) {
          near(before.stationCoordinatesAt(end)[axis], piece.stationCoordinatesAt(0)[axis], "joins meet", 1e-12);
          near(before.stationRatesAt(end)[axis], piece.stationRatesAt(0)[axis], "joins keep both speeds", 1e-9);
          near(before.stationSecondAt(end)[axis], piece.stationSecondAt(0)[axis], "joins keep both accelerations",
            1e-6);
        }
      }
    }
    check(blends == 23, "one curve for each corner");
    check(worst > tolerance / 10 && worst <= tolerance, 'both stations stay inside the tolerance: $worst m');

    // At the cost of no more than the tolerance, the wire keeps its cutting speed through every corner.
    var compiled = compile(path, solver()), plan = compiled.blocks[0].plans[0], kinematics = solver(), slowest = 1.0;
    var seconds = plan.durationSeconds;
    for (i in 10...191) {
      var a = kinematics.stationPoints(plan.evaluate(seconds * i / 200 - 1e-4).positions);
      var b = kinematics.stationPoints(plan.evaluate(seconds * i / 200 + 1e-4).positions);
      slowest = Math.min(slowest, WireCornerBlender.faster([for (axis in 0...6)(b[axis] - a[axis]) / 2e-4]));
    }
    compiled.dispose();
    check(slowest > 0.05, 'the wire never rests on a rounded facet: slowest $slowest m/s of 0.1');

    // Kerf compensation leaves micrometre moves between two halves of one corner; they are one curve.
    var joined = [
      primitive(Ruled(Line(p(0, 0, 0.25), p(0.05, 0, 0.25)), Line(p(0, 0, 0.75), p(0.05, 0, 0.75)))),
      primitive(Ruled(Line(p(0.05, 0, 0.25), p(0.050003, 1e-7, 0.25)),
        Line(p(0.05, 0, 0.75), p(0.050003, 1e-7, 0.75)))),
      primitive(Ruled(Line(p(0.050003, 1e-7, 0.25), p(0.1, 0.004, 0.25)),
        Line(p(0.050003, 1e-7, 0.75), p(0.1, 0.004, 0.75))))
    ];
    rounded = WireCornerBlender.round(joined, [tolerance, tolerance], maxTurn);
    check(rounded.primitives.length == 3 && rounded.stops.length == 0, "a micrometre move joins its corner");
    check(PathSampler.timingSections(wirePath(rounded.primitives)).length == 1,
      "a joined corner does not stop");

    // So do several in a row, down to nanometres and in slightly different directions, whichever of them turns.
    var points = [
      p(0, 0, 0),
      p(0.007, 0, 0),
      p(0.0070000341, 1e-9, 0),
      p(0.0070000682, 2e-9, 0),
      p(0.0070002725, 3e-9, 0),
      p(0.0070005639, 1.8e-8, 0),
      p(0.0144, 0.00037, 0)
    ];
    var run = [for (i in 0...points.length - 1) {
      var a = points[i], b = points[i + 1];
      primitive(Ruled(Line(p(a.x, a.y, 0.25), p(b.x, b.y, 0.25)), Line(p(a.x / 3, a.y, 0.75), p(b.x / 3, b.y, 0.75))));
    }];
    rounded = WireCornerBlender.round(run, [for (_ in 1...run.length) tolerance], maxTurn);
    var curves = [for (piece in rounded.primitives) if (!piece.stationsLinear()) piece.length()];
    check(curves.length == 1 && curves[0] > 0.001, 'a run of tiny moves is one wide curve: $curves');

    // What a tolerance cannot round stays exact, and is reported.
    var back = primitive(Ruled(Line(p(0.05, 0, 0.25), p(0, 0, 0.25)), Line(p(0.05, 0, 0.75), p(0, 0, 0.75))));
    rounded = WireCornerBlender.round([joined[0], back], [tolerance], maxTurn);
    check(rounded.primitives.length == 2 && rounded.stops.length == 1 && rounded.stops[0] == 0, "a reversal stops");
    rounded = WireCornerBlender.round(moves, [for (_ in 1...24) 0.0], maxTurn);
    check(rounded.primitives.length == 24 && rounded.stops.length == 0, "a zero tolerance asks for exact corners");
    refuses(() -> WireCornerBlender.round(moves, [tolerance], maxTurn), "every corner");
    refuses(() -> WireCornerBlender.round(moves, [for (_ in 1...24) -tolerance], maxTurn), "nonnegative");
  }

  static function stationsAt(moves:Array<RuledWirePrimitive>, distance:Float):Array<Float> {
    var from = 0.0;
    for (move in moves) {
      if (distance <= from + move.length()) return move.stationCoordinatesAt(Math.min(distance - from, move.length()));
      from += move.length();
    }
    var last = moves[moves.length - 1];
    return last.stationCoordinatesAt(last.length());
  }

  static function rapidStations():Void {
    var durations:Array<Float> = [];
    for (planes in [[0.25, 0.75], [0.0, 1.0]]) {
      var k = new WireKinematics({plane: 0.0, x0: 0.0, z0: 0.0}, {plane: 1.0, x0: 0.0, z0: 0.0}, planes[0], planes[1],
        0.9, 0.4);
      var wire = new toolpathkit.motion.WireBinding(k);
      var frame = new WireFrame(p(0, 0, 0), p(1, 0, 0), p(0, 0, -1), planes[0], planes[1]);
      var a = k.stationPoints([0.0, 0.1, 0, 0.1]), b = k.stationPoints([0.1, 0.4, 0.2, 0.2]);
      var geometry = Ruled(Line(frame.local(p(a[0], a[1], a[2])), frame.local(p(b[0], b[1], b[2]))),
        Line(frame.local(p(a[3], a[4], a[5])), frame.local(p(b[3], b[4], b[5]))));
      var speed = wire.rapidFeed(geometry, frame, 0.1),
        duration = toolpathkit.path.RuledGeometry.length(geometry)
          / speed;
      near(duration, Math.sqrt(0.1 * 0.1 + 0.3 * 0.3) / 0.1, "rapid is capped at the faster tower");
      durations.push(duration);
      var arc = Ruled(Arc(p(0, 0, planes[0]), 0.1, 0, Math.PI), Arc(p(0, 0, planes[1]), 0.15, 0, Math.PI / 2));
      var feed = wire.rapidFeed(arc, frame, 0.1);
      var primitive = new RuledWirePrimitive(arc, frame, p(0, 0, 0), feed, 1e-5, 0.001);
      var map = k.affineMap();
      if (map == null) throw "rapid test needs an affine map";
      for (i in 0...101) {
        var rates = map.mapCoordinates(primitive.stationRatesAt(i == 100 ? primitive.length() : primitive.length()
          * (i / 100)));
        for (j in [0, 2]) {
          check(feed * Math.sqrt(rates[j] * rates[j] + rates[j + 1] * rates[j + 1]) <= 0.100000000001,
            "curved rapid conservatively bounds each tower throughout the arc");
        }
      }
    }
    near(durations[0], durations[1], "rapid timing is independent of declared material station planes");
  }
}

/** Deliberately inconsistent station declaration: the pose and all rates
    still match, but B is misplaced. Only the second-face check rejects it. */
private class ShiftedStation implements RuledPathPrimitive {
  final source:RuledWirePrimitive;

  public function new(source:RuledWirePrimitive) this.source = source;

  public function stationCoordinatesAt(distance:Float):Array<Float> {
    var values = source.stationCoordinatesAt(distance);
    values[3] += 0.001;
    return values;
  }

  public function stationRatesAt(distance:Float):Array<Float> return source.stationRatesAt(distance);
  public function stationSecondAt(distance:Float):Array<Float> return source.stationSecondAt(distance);
  public function stationsLinear():Bool return source.stationsLinear();
  public function stationErrorBound(control:Array<Array<Float>>, from:Float, to:Float):Float
    return Math.POSITIVE_INFINITY;
  public function length():Float return source.length();
  public function speedLimit():Float return source.speedLimit();
  public function orientationPolicy():OrientationPolicy return source.orientationPolicy();
  public function startWaypoint():PoseWaypoint return source.startWaypoint();
  public function endWaypoint():PoseWaypoint return source.endWaypoint();
  public function waypointAt(distance:Float):PoseWaypoint return source.waypointAt(distance);
  public function derivativesAt(distance:Float):PoseDerivatives return source.derivativesAt(distance);
}
