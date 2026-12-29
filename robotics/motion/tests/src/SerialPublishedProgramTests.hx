import RobotKitRuntime;
import materia.motion.axis.MotionAxisBlueprint;
import materia.motion.event.EventValue;
import materia.motion.event.HoldPolicy;
import materia.motion.event.PathEvent;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PoseLine;
import materia.motion.path.PosePath;
import materia.motion.path.PoseWaypoint;
import materia.motion.planner.AffinePathTiming;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.robot.AxisKinematics;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.MotionSystemBlueprint;
import materia.motion.robot.PathExecutionContext;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.PublishedPathClockSettings;
import materia.motion.robot.SessionState;
import materia.motion.robot.StartTolerances;
import materia.motion.testing.MotionKitTestSupport;
import materia.motion.trajectory.InputShaper;
import materia.motion.trajectory.Trajectory;
import materia.motion.trajectory.ValidationLimits;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.execution.ProcessEventValue;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.runtime.VirtualDeviceOptions;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.spatial.Transform3;
import std.Int64;

/** Referenced Cartesian motion fixture: the real runner, UART and device own
 * publication, HOLD and restart. Synthetic drive/grid claims, no homing claim.
 */
@:access(materia.motion.robot.ManipulatorMotion) @:access(materia.motion
  .robot.PlanExecutor) class SerialPublishedProgramTests extends MotionKitTestSupport {
  public function new() super();

  public function testShapedHistoryThroughSerialRestart():Void {
    for (shaped in [false, true]) {
      for (drift in [0, 2000, -2000]) trial(shaped, drift);
    }
  }

  public function testOverrideDuringSerialRestart():Void {
    for (shaped in [false, true]) trial(shaped, 0, true);
  }

  function makeBlueprint():MotionSystemBlueprint {
    final model = RobotModel("referenced-serial-path-fixture");
    final links = [for (i in 0...4) model.addLink(Link('link-$i'))];
    final ids = ["x", "y", "z"];
    final axes:Array<MotionAxisBlueprint> = [];
    for (i in 0...3) {
      final joint = model.addJoint(Joint(ids[i], JointType.Prismatic, links[i], links[i + 1]));
      joint.axis = [i == 0 ? 1.0 : 0.0, i == 1 ? 1.0 : 0.0, i == 2 ? 1.0 : 0.0];
      joint.limits.lower = -0.1;
      joint.limits.upper = 0.1;
      joint.limits.velocity = 0.04;
      joint.limits.maxAcceleration = 1;
      joint.limits.setJerk(10, "Synthetic serial runner drive envelope; not a hardware rating");
      axes.push(MotionAxisBlueprint(ids[i], [ids[i]], -0.1, 0.1, 0.04, 1));
    }
    final blueprint = MotionSystemBlueprint.fromRobotModel(model, axes, 1, 0.001);
    blueprint.runtime.ownerPeriodNs = Int64.ofInt(1000000);
    blueprint.runtime.channels.push(ProcessChannelDeclaration("flow.enabled", ProcessEventValue.Digital(false)));
    return blueprint;
  }

  function trial(shaped:Bool, drift:Int, overrideDuringRestart:Bool = false):Void {
    final blueprint = makeBlueprint();
    final model = blueprint.model;
    final ids = ["x", "y", "z"];
    final device = VirtualDeviceOptions {
      stepsPerUnit = [1e6, 1e6, 1e6],
      baud = 2000000,
      latencyNs = Int64.ofInt(2000000),
      driftPpm = drift,
      targetError = 1e-7
    };
    final harness = SimulationHarness(0.001);
    final runtime = harness.simulation.addRobot(blueprint.runtime, null, device);
    var tick = 0;
    for (_ in 0...150) harness.step(Int64.ofInt(tick++));
    final robot = SimulatedRobot("serial-published", runtime, model.name, [for (link in model.links) link.name], ids);
    final solver = AxisKinematics(blueprint);
    final limits = ValidationLimits(3,
      Int64.ofInt(blueprint.runtime.revision),
      runtime.snapshot().calibrationRevision);
    for (i in 0...3) {
      limits.position(i, -0.1, 0.1);
      limits.velocity(i, 0.04);
      limits.acceleration(i, 1);
      limits.jerk(i, 10);
    }
    final compiler = ProgramCompiler(solver,
      limits,
      "work",
      {
        maxVelocity: [0.04, 0.04, 0.04],
        maxAcceleration: [1.0, 1.0, 1.0],
        maxJerk: [10.0, 10.0, 10.0],
        jerkProvenance: [for (_ in 0...3) "Synthetic serial runner drive envelope"],
        startTolerances: StartTolerances.uniform(3, 2e-6, 1e-6, 1e-6)
      },
      {
        timing: AffinePathTiming(1e-9, solver.affineMap())
      });
    compiler.maximumPathPlanSeconds = 1;
    if (shaped) compiler.shapeJoints([for (_ in 0...3) InputShaper.named("zv", 25, 0.01)]);
    final motion = ManipulatorMotion(robot,
      compiler,
      _ -> null,
      () -> runtime.pollEvents(),
      null,
      {
        completionPositionTolerance: [2e-6, 2e-6, 2e-6],
        pathClock: PublishedPathClockSettings(0.001, 60, 0.001)
      });
    function step():Void {
      motion.update(0.001);
      harness.step(Int64.ofInt(tick++));
      check(motion.failure == null, 'serial published execution stays healthy: ${motion.failure}');
      final q = robot.snapshot().setpointPositions;
      check(Math.abs(q.get(1) - 0.25 * q.get(0)) <= 2e-6, "serial HOLD/restart stays on the admitted line");
    }
    try {
      final path = PosePath("work",
        [PoseLine(PoseWaypoint(Transform3(), 1e-5, 1e-5),
        PoseWaypoint(Transform3(0.04, 0.01), 1e-5, 1e-5),
        OrientationPolicy.Interpolated,
        0.01,
        0.01)]);
      final program = MotionProgram([
        MotionOp.FollowPath(path,
          "work",
          0.01,
          [PathEvent(0, "flow.enabled", EventValue.Digital(true), 0, HoldPolicy.RestoreOnResume)]),
        MotionOp.SetOutput("flow.enabled", EventValue.Digital(false))
      ]);
      motion.setSpeedOverride(0.01);
      check(motion.speedOverride == 0.01, "positive override below the UI minimum is accepted");
      for (invalid in [0.0, -0.1, Math.NaN, Math.POSITIVE_INFINITY]) {
        var refused = false;
        try motion.setSpeedOverride(invalid) catch (_:Exception) refused = true;
        check(refused, "nonpositive or nonfinite override is refused");
        check(motion.speedOverride == 0.01, "refused override preserves the last valid request");
      }
      motion.setSpeedOverride(3);
      check(motion.speedOverride == 1, "serial override is capped at 100 percent");
      motion.run(program);
      final began = tick;
      for (_ in 0...600) step();
      motion.setSpeedOverride(0.5);
      var requested = false;
      var requestId = Int64.ofInt(0);
      for (_ in 0...4000) {
        step();
        final state = robot.snapshot();
        final source = motion.executor.stream.observedSourceTimeNs(state);
        final at = source == null ? -1.0 : Int64.toFloat(source) * 1e-9;
        if (at >= 0.985 && at < 0.995 && motion.executor.plan != null) {
          requestId = motion.executor.plan.planId;
          requested = true;
          break;
        }
      }
      check(requested, "serial hold reaches the end of a real one-second publication");
      motion.hold();
      for (_ in 0...1000) {
        step();
        if (motion.sessionState() == Held) break;
      }
      check(motion.sessionState() == Held, "serial runner observes its certified physical Held");
      final held = motion.executor.heldSource();
      check(held != null, "serial Held retains the materialized source owner");
      if (held == null) throw "Serial fixture lost its Held source";
      check(Int64.compare(held.plan.planId, requestId) > 0, "serial braking crosses to the queued successor owner");
      final owned = held.plan.retainContext();
      check(owned != null && (owned is PathExecutionContext), "serial Held preserves flat geometry history");
      if (owned != null) {
        check(cast(owned, PathExecutionContext).shaped == shaped, "serial Held preserves shaping ownership");
        owned.dispose();
      }
      check(switch runtime.channelValue("flow.enabled") {
        case Digital(value):
          !value;
        case _:
          false;
      }, "serial Held applies the process safe value");
      final stationary = robot.snapshot().setpointPositions.toArray();
      for (_ in 0...25) step();
      // Queue status can precede the last position packet. The reconstructed
      // binary32 setpoint must stay inside the declared device error; after
      // the UART drains, actual step feedback must remain exactly stationary.
      for (i in 0...3) {
        near(robot.snapshot().setpointPositions.get(i),
          stationary[i],
          "serial Held setpoint stays inside its device allowance",
          device.targetError);
      }
      final stopped = robot.snapshot().positions.toArray();
      for (_ in 0...25) step();
      for (i in 0...3) near(robot.snapshot().positions.get(i), stopped[i], "serial Held emits no further steps", 1e-12);
      motion.resume();
      final resumed = tick;
      var x0 = Math.NaN;
      var x1 = Math.NaN;
      var requestedDuringRestart = false;
      for (i in 0...15000) {
        step();
        if (overrideDuringRestart && !requestedDuringRestart && motion.executor.pendingRestart != null) {
          motion.setSpeedOverride(0.75);
          motion.setSpeedOverride(0.4);
          requestedDuringRestart = true;
        }
        if (i == 3000) x0 = robot.snapshot().setpointPositions.get(0);
        if (i == 4000) {
          x1 = robot.snapshot().setpointPositions.get(0);
          motion.setSpeedOverride(1.25);
          check(motion.speedOverride == 1, "running serial override caps above 100 percent");
        }
        if (motion.completed) break;
      }
      check(motion.completed, "serial normal-planner restart finishes the original program");
      if (overrideDuringRestart) check(requestedDuringRestart, "override reaches an actual pending serial restart");
      final expected = (overrideDuringRestart ? 0.004 : 0.005) * 0.04 / path.length();
      check(Math.isFinite(x0) && Math.isFinite(x1), "serial resume exposes a steady half-feed interval");
      near(x1 - x0, expected, "Held restart retains half feed exactly once", expected * 0.03);
      final q = robot.snapshot().setpointPositions;
      near(q.get(0), 0.04, "serial restart reaches original X endpoint", 2e-6);
      near(q.get(1), 0.01, "serial restart reaches original Y endpoint", 2e-6);
      var restores = 0;
      var terminal = 0;
      for (event in motion.firedEvents()) {
        if (event.cause == RobotKitRuntimeConstants.RK_EVENT_RESUME_RESTORE) restores++;
        if (event.cause == RobotKitRuntimeConstants.RK_EVENT_SCHEDULED) {
          if (event.value is Digital(value)) {
            if (!value) terminal++;
          }
        }
      }
      check(restores == 1 && terminal == 1, "serial restart restores once and consumes the terminal event once");
      println((overrideDuringRestart
        ? "SERIAL_PENDING_OVERRIDE " : "SERIAL_PUBLISHED_PROGRAM ")
        + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          std.json.JsonField("shaped", std.json.JsonValue.Bool(shaped)),
          std.json.JsonField("driftPpm", std.json.JsonValue.Number(drift)),
          std.json.JsonField("baud", std.json.JsonValue.Integer(Int64.ofInt(device.baud))),
          std.json.JsonField("oneWayNs", std.json.JsonValue.Integer(Int64.ofInt(2000000))),
          std.json.JsonField("ownerNs", std.json.JsonValue.Integer(Int64.ofInt(1000000))),
          std.json.JsonField("publicationSeconds", std.json.JsonValue.Integer(Int64.ofInt(1))),
          std.json.JsonField("cycleSeconds", std.json.JsonValue.Number((tick - began) * 0.001)),
          std.json.JsonField("resumeSeconds", std.json.JsonValue.Number((tick - resumed) * 0.001)),
          std.json.JsonField("steadyXVelocity", std.json.JsonValue.Number(x1 - x0)),
          std.json.JsonField("expectedSteadyXVelocity", std.json.JsonValue.Number(expected)),
          std.json.JsonField("restores", std.json.JsonValue.Integer(Int64.ofInt(restores))),
          std.json.JsonField("terminal", std.json.JsonValue.Integer(Int64.ofInt(terminal)))
        ]))));
      check(motion.shutdownPlanning() == 0, "serial runner retires its planning worker");
    } catch (error:Exception) {
      motion.shutdownPlanning();
      harness.dispose();
      throw error;
    }
    harness.dispose();
  }
  public function testRapidDerivativeReserve():Void {
    final settings = PublishedPathClockSettings(0.001, 60, 0.001);
    final scale = settings.sourceDerivativeScale(0.04, 1, 10, 0.04, 1, 10);
    final d = settings.planningDerivativeBounds();
    check(scale > 0 && scale < 1, "rapid reserves control authority without changing physical ratings");
    function fits(r:Float):Bool return r * 0.04 <= 0.04 * (1 - settings.derivativeMargin)
      && r * r + 0.04 * r * d.first <= 1 - settings.derivativeMargin
      && 10 * r * r * r + 3 * r * r * d.first + 0.04 * r * d.second <= 10 * (1 - settings.derivativeMargin);
    check(fits(scale) && !fits(scale * (1 + 1e-8)), "rapid time scale reaches its monotone chain-rule ceiling");
    final limits = ValidationLimits(3, Int64.ofInt(1), Int64.ofInt(1));
    for (joint in 0...2) {
      limits.velocity(joint, 0.04);
      limits.acceleration(joint, 1);
      limits.jerk(joint, 10);
    }
    final motors = materia.motion.robot.MotorSpaceConstraints([[1.0, 1.0, 0.0], [1.0, -1.0, 0.0]],
      [0.04, 0.04],
      null,
      [1.0, null],
      [10.0, null],
      ["Synthetic coupled-drive fixture; not a hardware rating", ""]);
    final v = [0.04, 0.04, 0.04];
    final a = [1.0, 1.0, 1.0];
    final j = [10.0, 10.0, 10.0];
    final r = motors.publicationScale([0, 0, 0], [0.04, 0.04, 0], v, a, j, limits, settings);
    final motion = motors.move([0, 0, 0], [0.04, 0.04, 0], v, a, j, r);
    {
      defer motion.dispose();
      for (segment in motion.segments()) {
        final row = [for (k in 0...segment.coefficients[0].length) segment.coefficients[0][k]
          + segment.coefficients[1][k]];
        final h = Int64.toFloat(segment.durationNs) * 1e-9;
        final bounds:Array<Float> = [];
        for (order in 1...4) {
          final coefficients:Array<Float> = [];
          var power = 1.0;
          var magnitude = 0.0;
          for (k in 0...6) {
            var value = 0.0;
            if (k + order < row.length) {
              var factor = 1.0;
              for (n in 1...order + 1) factor *= k + n;
              value = row[k + order] * factor * power;
            }
            coefficients.push(value);
            magnitude += Math.abs(value);
            power *= h;
          }
          var bound = 0.0;
          for (value in materia.motion.math.QuinticPolynomial.bernsteinRow(coefficients)) {
            bound = Math.max(bound,
              Math.abs(value));
          }
          bounds.push(bound + 1024 * 2.220446049250313e-16 * magnitude);
        }
        check(bounds[0] <= 0.04
          && bounds[1] + bounds[0] * d.first <= 1 && bounds[2] + 3 * bounds[1] * d.first + bounds[0] * d.second <= 10,
          "actual coupled motor polynomials retain V/A/J for all admitted clock histories");
        for (k in 0...row.length) {
          check(segment.coefficients[0][k] - segment.coefficients[1][k] == 0,
            "stationary CoreXY difference row needs no invented derivative ratings");
        }
      }
    }
    var refused = false;
    try motors.publicationScale([0, 0, 0], [0.04, 0.02, 0], v, a, j, limits, settings);
    catch (_:Exception) refused = true;
    check(refused, "an active motor row with unknown acceleration/jerk refuses publication");
  }

  public function testRapidHoldResume():Void {
    final blueprint = makeBlueprint();
    final model = blueprint.model;
    final ids = ["x", "y", "z"];
    final harness = SimulationHarness(0.001);
    final device = VirtualDeviceOptions();
    device.stepsPerUnit = [1e6, 1e6, 1e6];
    device.baud = 2000000;
    device.latencyNs = Int64.ofInt(2000000);
    device.targetError = 1e-7;
    final runtime = harness.simulation.addRobot(blueprint.runtime, null, device);
    var tick = 0;
    for (_ in 0...150) harness.step(Int64.ofInt(tick++));
    final robot = SimulatedRobot("serial-rapid", runtime, model.name, [for (link in model.links) link.name], ids);
    final solver = AxisKinematics(blueprint);
    final limits = ValidationLimits(3,
      Int64.ofInt(blueprint.runtime.revision),
      runtime.snapshot().calibrationRevision);
    for (i in 0...3) {
      limits.position(i, -0.1, 0.1);
      limits.velocity(i, 0.04);
      limits.acceleration(i, 1);
      limits.jerk(i, 10);
    }
    final compiler = ProgramCompiler(solver,
      limits,
      "work",
      {
        maxVelocity: [0.04, 0.04, 0.04],
        maxAcceleration: [1.0, 1.0, 1.0],
        maxJerk: [10.0, 10.0, 10.0],
        jerkProvenance: [for (_ in 0...3) "Synthetic serial rapid drive envelope; not a hardware rating"],
        startTolerances: StartTolerances.uniform(3, 2e-6, 1e-6, 1e-6)
      },
      {
        timing: AffinePathTiming(1e-9, solver.affineMap())
      });
    final settings = PublishedPathClockSettings(0.001, 60, 0.001);
    final motion = ManipulatorMotion(robot,
      compiler,
      _ -> null,
      () -> runtime.pollEvents(),
      null,
      {completionPositionTolerance: [2e-6, 2e-6, 2e-6], pathClock: settings});
    function step():Void {
      motion.update(0.001);
      harness.step(Int64.ofInt(tick++));
      check(motion.failure == null, 'published rapid preserves physical execution: ${motion.failure}');
    }
    try {
      final program = MotionProgram([MotionOp.MoveJ(materia.motion.program.MoveTarget.JointTarget([0.04, 0.01, 0]),
        materia.motion.MotionOptions(),
        materia.motion.program.Blend.ExactStop)]);
      final reference = Trajectory.generateStateToState({
        position: [0, 0, 0],
        velocity: [0, 0, 0],
        acceleration: [0, 0, 0]
      },
        [0.04, 0.01, 0],
        {velocity: [0.04, 0.04, 0.04], acceleration: [1, 1, 1], jerk: [10, 10, 10]});
      final originalSeconds = reference.durationSeconds();
      reference.dispose();
      motion.run(program);
      final began = tick;
      for (_ in 0...400) step();
      final source = motion.executor.plan;
      if (source == null) throw "Rapid lost its running source";
      final sourceSeconds = source.durationSeconds;
      final entry = compiler.generateEntry([0, 0, 0], [0.04, 0.01, 0]);
      near(entry.durationSeconds(), sourceSeconds, "entry transitions use the same publication reserve", 1e-9);
      entry.dispose();
      check(!motion.completed, "rapid fixture requests control while moving");
      motion.setSpeedOverride(0.5);
      for (_ in 0...100) step();
      motion.hold();
      for (_ in 0...1000) {
        step();
        if (motion.sessionState() == Held) break;
      }
      check(motion.sessionState() == Held, "published rapid reaches certified Held");
      final held = motion.executor.heldSource();
      if (held == null) throw "Published rapid lost its Held owner";
      final owned = held.plan.retainContext();
      check(owned != null && (owned is PathExecutionContext), "rapid retains its materialized geometry owner");
      if (owned != null) {
        final context = cast(owned, PathExecutionContext);
        check(context.path == null && context.retimingBudget != null,
          "free motion retains a finite restart geometry reserve");
        owned.dispose();
      }
      for (_ in 0...25) step();
      final stationary = robot.snapshot().positions.toArray();
      for (_ in 0...25) step();
      for (i in 0...3) {
        near(robot.snapshot().positions.get(i),
          stationary[i],
          "rapid Held emits no further steps",
          1e-12);
      }
      motion.resume();
      for (_ in 0...20000) {
        step();
        if (motion.completed) break;
      }
      check(motion.completed && motion.speedOverride == 0.5,
        "rapid normal-planner restart retains the executor override");
      near(robot.snapshot().setpointPositions.get(0), 0.04, "rapid restart reaches X", 2e-6);
      near(robot.snapshot().setpointPositions.get(1), 0.01, "rapid restart reaches Y", 2e-6);
      println("SERIAL_PUBLISHED_RAPID " + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
        std.json.JsonField("cycleSeconds", std.json.JsonValue.Number((tick - began) * 0.001)),
        std.json.JsonField("ownerNs", std.json.JsonValue.Integer(Int64.ofInt(1000000))),
        std.json.JsonField("oneWayNs", std.json.JsonValue.Integer(Int64.ofInt(2000000))),
        std.json.JsonField("baud", std.json.JsonValue.Integer(Int64.ofInt(device.baud))),
        std.json.JsonField("feedOverride", std.json.JsonValue.Number(motion.speedOverride)),
        std.json.JsonField("originalSourceSeconds", std.json.JsonValue.Number(originalSeconds)),
        std.json.JsonField("publishedSourceSeconds", std.json.JsonValue.Number(sourceSeconds)),
        std.json.JsonField("addedSourceSeconds", std.json.JsonValue.Number(sourceSeconds - originalSeconds))
      ]))));
      check(motion.shutdownPlanning() == 0, "rapid planning worker retires");
    } catch (error:Exception) {
      motion.shutdownPlanning();
      harness.dispose();
      throw error;
    }
    harness.dispose();
  }

}
