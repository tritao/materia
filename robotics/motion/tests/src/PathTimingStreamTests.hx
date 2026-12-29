import RobotKitRuntime;
import materia.motion.planner.JointPathSamples;
import materia.motion.planner.PathTimingLimits;
import materia.motion.planner.PathTimingStream.TimingStreamStep;
import materia.motion.planner.ToppraPathTiming;
import materia.motion.robot.TimedMotionBuffer;
import materia.motion.robot.TimedMotionTransforms.MotionFilterSettings;
import materia.motion.testing.MotionKitTestSupport;
import materia.motion.testing.MotionKitTestSupport.PlanarSolver;
import materia.motion.testing.MotionKitTestSupport.SessionTransitionRobot;
import materia.motion.testing.MotionKitTestSupport.WristBranchSolver;
import materia.motion.trajectory.ShaperImpulses;
import materia.motion.trajectory.Trajectory;
import std.Int64;

private class DeclaredAffinePlanarSolver extends PlanarSolver {
  public override function affineMap():Null<materia.motion.kinematics.AffineJointMap> return materia.motion
    .kinematics.AffineJointMap([
      0,
      0,
      0,
      0,
      0,
      0
    ],
    [[1, 0, 0, 0, 0, 0], [0, 1, 0, 0, 0, 0], [0, 0, 0, 0, 0, 0]],
    [0, 0, 0],
    [[1, 0, 0, 0, 0, 0], [0, 1, 0, 0, 0, 0], [0, 0, 0, 0, 0, 0]]);
}
// Deliberately mislabel a TOPP-RA candidate to test the final trust boundary.
private class IncorrectJerkClaim extends ToppraPathTiming {
  public override function boundsJerk():Bool return true;
}

class PathTimingStreamTests extends MotionKitTestSupport {
  function blendEvaluationEquivalence():Void {
    // Independent original point-valued de Casteljau oracle. Translated tiny
    // curves and alternating controls expose reassociation/cancellation errors.
    for (count in 1...7) {
      for (scale in [1e-12, 1.0, 1e12]) {
        for (offset in [0.0, 1e12, -1e12]) {
          final points =
            [for (i in 0...count) materia.motion.path.PathPoint(offset + scale * (i % 2 == 0 ? i + 1.0 : -i - 1.0),
            offset + scale * (i * i - 2.5),
            scale * (i - 0.25))];
          for (step in 0...129) {
            final t = step / 128.0;
            final work = points.copy();
            for (remaining in 1...count) {
              for (i in 0...(count - remaining)) work[i] = work[i].lerp(work[i + 1], t);
            }
            final actual = @:privateAccess materia.motion.path.QuinticBlend.bezier(t, points);
            check(actual.x == work[0].x && actual.y == work[0].y && actual.z == work[0].z,
              "blend evaluation retains original floating-point arithmetic");
          }
        }
      }
    }
    throws(() -> {
      final points = [materia.motion.path.PathPoint(-1e308), materia.motion.path.PathPoint(1e308)];
      @:privateAccess materia.motion.path.QuinticBlend.bezier(0.5, points);
    }, "blend evaluation retains intermediate overflow rejection");
  }

  function exercise():Void {
    final geometry = JointPathSamples([0.0, 0.5, 1.0],
      [[0.0], [0.5], [1.0]],
      [[1.0], [1.0], [1.0]],
      [[0.0], [0.0], [0.0]]);
    final stream = ToppraPathTiming().prepareStream(geometry, PathTimingLimits([2.0], [1.0]), 4);
    geometry.q[1][0] = 99;
    switch stream.step() {
      case Ready(stale):
        switch stream.step() {
          case Ready(current):
            var refused = false;
            try stale.commitTiming() catch (_:Exception) refused = true;
            check(refused, "superseded Haxe preview cannot commit");
            stale.dispose();
            final timed = current.peek();
            near(timed.trajectory.evaluate(0.0).positions[0], 0.0, "preview owns its input snapshot", 1e-10);
            near(timed.trajectory.durationSeconds(), 2.0, "stream preserves the analytic triangular clock", 2e-9);
            for (i in 0...11) {
              final positions = timed.trajectory.evaluatePositions(i / 10);
              near(positions[0],
                timed.trajectory.evaluate(i / 10).positions[0],
                "position-only trajectory evaluation equals complete state",
                0.0);
              positions[0] = 999;
              check(timed.trajectory.evaluatePositions(i / 10)[0] != 999,
                "position-only trajectory result owns its array");
            }
            final middle = Trajectory.nanoseconds(1.0);
            final left = timed.trajectory.sliceTicks(Trajectory.nanoseconds(0.0), middle);
            final right = timed.trajectory.sliceTicks(middle,
              Trajectory.nanoseconds(timed.trajectory.durationSeconds()));
            left.controlAcceleration = [0.6];
            right.controlAcceleration = [0.4];
            final joined = Trajectory.concatenate([left, right]);
            left.dispose();
            right.dispose();
            final joinedControl = joined.controlAcceleration;
            if (joinedControl == null) throw "concatenated trajectory lost controlAcceleration";
            near(joinedControl[0],
              0.4,
              "native concatenation preserves the strictest explicit stop policy",
              1e-12);
            for (i in 0...21) {
              final reference = timed.trajectory.evaluate(i / 10);
              final actual = joined.evaluate(i / 10);
              near(actual.positions[0], reference.positions[0], "native ranges preserve position", 1e-10);
              near(actual.velocities[0], reference.velocities[0], "native ranges preserve velocity", 1e-10);
              near(actual.accelerations[0], reference.accelerations[0], "native ranges preserve acceleration", 1e-10);
            }
            joined.dispose();
            final owned = current.commitTiming();
            stream.dispose();
            near(owned.distanceToTime(1.0), 2.0, "committed time map survives stream disposal", 2e-9);
            check(owned.bindingConstraints.length > 0, "lazy bindings survive stream disposal");
            owned.releaseDistanceMap();
            owned.trajectory.dispose();
            current.dispose();
          case _:
            throw "Expected a replacement preview";
        }
      case _:
        throw "Expected a ready single-window preview";
    }
  }
  function motors():Void {
    final path = JointPathSamples([0.0, 0.5, 1.0],
      [[0.0, 0.0], [0.5, 0.5], [1.0, 1.0]],
      [[1.0, 1.0], [1.0, 1.0], [1.0, 1.0]],
      [[0.0, 0.0], [0.0, 0.0], [0.0, 0.0]]);
    final backend = ToppraPathTiming();
    final motors = materia.motion.robot.MotorSpaceConstraints([[1.0, 1.0], [1.0, -1.0]], [1.0, 1.0]);
    final limits = PathTimingLimits([2.0, 2.0], [1.0, 1.0]);
    final ordinary = motors.time(backend, path, limits);
    final augmented = JointPathSamples(path.s,
      [for (q in path.q) q.concat([q[0] + q[1], q[0] - q[1]])],
      [for (q in path.qPrime) q.concat([q[0] + q[1], q[0] - q[1]])],
      [for (q in path.qDoublePrime) q.concat([q[0] + q[1], q[0] - q[1]])]);
    final referenceStream = backend.prepareStream(augmented,
      PathTimingLimits([2.0, 2.0, 1.0, 1.0], [1.0, 1.0, 1e12, 1e12]),
      4);
    final reference:materia.motion.planner.TimedPath = switch referenceStream.step() {
      case Ready(candidate):
        candidate.commitTiming();
      case _:
        throw "Expected augmented motor reference";
    };
    referenceStream.dispose();
    final stream = motors.prepareStream(backend, path, limits, 4);
    switch stream.step() {
      case Ready(candidate):
        final owned = candidate.commitTiming();
        stream.dispose();
        check(owned.trajectory.jointCount() == 2, "stream retains only physical motor-constrained joints");
        for (i in 0...101) {
          final seconds = owned.trajectory.durationSeconds() * i / 100;
          final actual = owned.trajectory.evaluate(seconds);
          final expected = reference.trajectory.evaluate(seconds);
          near(actual.positions[0],
            expected.positions[0],
            "selected streaming motor timing preserves the augmented solution",
            1e-8);
          check(Math.abs(actual.velocities[0] + actual.velocities[1]) <= 1.0 + 1e-8,
            "shared CoreXY motor rate is bounded");
        }
        near(owned.distanceToTime(1.0), reference.distanceToTime(1.0), "selected result owns its time map", 1e-8);
        check(owned.bindingConstraints.length > 0, "selected result preserves lazy binding diagnostics");
        var failed = false;
        try owned.takeSelectedJoints([2]) catch (_:Exception) failed = true;
        check(failed, "invalid physical joint selection is rejected atomically");
        near(owned.distanceToTime(1.0), reference.distanceToTime(1.0), "failed selection keeps its time map", 1e-8);
        owned.releaseDistanceMap();
        owned.trajectory.dispose();
      case _:
        throw "Expected single-window CoreXY timing result";
    }
    motors.validate(ordinary.trajectory);
    near(ordinary.trajectory.evaluate(ordinary.trajectory.durationSeconds()).positions[1],
      1.0,
      "ordinary motor selection keeps its endpoint",
      1e-9);
    ordinary.releaseDistanceMap();
    ordinary.trajectory.dispose();
    reference.releaseDistanceMap();
    reference.trajectory.dispose();
  }
  function authoredGeometryBound():Void {
    final limits = materia.motion.trajectory.ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0));
    final compiler = materia.motion.robot.ProgramCompiler(PlanarSolver(),
      limits,
      "work",
      {
        maxVelocity: [for (_ in 0...6) 1.0],
        maxAcceleration: [for (_ in 0...6) 2.0],
        maxJerk: [for (_ in 0...6) 10.0],
        jerkProvenance: [for (_ in 0...6) "PathTimingStreamTests explicit scenario jerk input"],
        startTolerances: materia.motion.robot.StartTolerances.uniform(6, 0.02, 0.02, 0.02)
      });
    final geometry = materia.motion.path.GeometricPath.lines([
      materia.motion.path.PathPoint(0, 0.001, 0),
      materia.motion.path.PathPoint(0.1, 0.001, 0)
    ]);
    var path = materia.motion.path.PosePath("work",
      [materia.motion.path.PoseLine(materia.motion.path.PoseWaypoint(materia.spatial.Transform3(0), 0.002, 0.02),
      materia.motion.path.PoseWaypoint(materia.spatial.Transform3(0.1), 0.002, 0.02),
      materia.motion.path.OrientationPolicy.Fixed,
      0.02,
      0.02)]);
    path.withAuthoredGeometry(geometry, 0.002, 0.001);
    function compile() return compiler.compile(materia.motion
      .program.MotionProgram([materia.motion.program.MotionOp.FollowPath(path,
      "work", 0.02, [])]),
      [for (_ in 0...6) 0.0],
      Int64.ofInt(100));
    final bounded = compile();
    check(@:privateAccess geometry.grid == null, "a sufficient authored certificate avoids a whole-path spatial index");
    final duration = bounded.blocks[0].plans[0].durationSeconds;
    bounded.dispose();
    path = materia.motion.path.PosePath("work", path.primitives).withAuthoredGeometry(geometry, 0.002);
    final queried = compile();
    check(@:privateAccess geometry.grid != null, "uncertified geometry retains the original exact query");
    near(queried.blocks[0].plans[0].durationSeconds, duration, "authored proof does not change the planned clock", 0);
    queried.dispose();
  }
  function coupledJointEntry():Void {
    final velocity = [1.0, 1.0, 1.4, 0.5, 1.0, 1.0];
    final acceleration = [4.0, 1.0, 1.5, 4.0, 1.0, 1.0];
    final jerk = [
      20.0,
      2.0,
      3.0,
      20.0,
      2.0,
      2.0
    ];
    final limits = materia.motion.trajectory.ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0));
    for (i in 0...6) {
      limits.velocity(i, velocity[i]);
      limits.acceleration(i, acceleration[i]);
      limits.jerk(i, jerk[i]);
    }
    final ids = ["x", "y", "sum", "difference", "held1", "held2"];
    final couplings = [
      materia.robot.model.JointCoupling("x-sum", "x", "sum", 1, 0),
      materia.robot.model.JointCoupling("y-sum", "y", "sum", 1, 0),
      materia.robot.model.JointCoupling("x-difference", "x", "difference", 1, 0),
      materia.robot.model.JointCoupling("y-difference", "y", "difference", -1, 0)
    ];
    final compiler = materia.motion.robot.ProgramCompiler(PlanarSolver(),
      limits,
      "work",
      {
        maxVelocity: velocity,
        maxAcceleration: acceleration,
        maxJerk: jerk,
        jerkProvenance: [for (_ in jerk) "PathTimingStreamTests explicit scenario jerk input"],
        startTolerances: materia.motion.robot.StartTolerances.uniform(6, 0.02, 0.02, 0.02)
      },
      {
        cartesianResolution: 0.01,
        maxJointJump: 0.5,
        positionTolerance: 0.005,
        orientationTolerance: 0.02,
        jointIds: ids,
        couplings: couplings
      });
    final origin = [for (_ in 0...6) 0.0];
    final goal = [1.0, 1.0, 2.0, 0.0, 0.0, 0.0];
    final entry = compiler.generateEntry(origin, goal);
    final program =
      materia.motion
      .program.MotionProgram([materia.motion.program.MotionOp.MoveJ(materia.motion.program.MoveTarget.JointTarget(goal),
      materia.motion.MotionOptions(),
      materia.motion.program.Blend.ExactStop)]);
    final compiled = compiler.compile(program, origin, Int64.ofInt(100));
    final planned = compiled.blocks[0].plans[0];
    for (i in 0...101) {
      final a = entry.evaluate(entry.durationSeconds() * i / 100);
      final b = planned.evaluate(planned.durationSeconds * i / 100);
      near(a.positions[0], a.positions[1], "generated coupled entry retains one progress law", 1e-8);
      near(b.positions[0], b.positions[1], "coupled joint moves retain one progress law", 1e-8);
      near(a.positions[2], 2 * a.positions[0], "entry coupling remains exact throughout", 1e-8);
      near(b.positions[3], 0.0, "opposite motor sum stays still throughout", 1e-8);
    }
    entry.dispose();
    compiled.dispose();
  }
  function execution():Void {
    for (mode in 0...6) {
      final fixture = buildContractArmFixture();
      for (joint in fixture.model.joints) joint.limits.maxAcceleration = 4.0;
      final dt = mode == 5 ? 0.01 : 0.001;
      final harness = materia.robot.simulation.SimulationHarness(dt);
      final blueprint = materia.robot.runtime.RobotRuntimeCompiler.compile(fixture.model,
        materia.robot.profile.RobotProfile());
      blueprint.channels.push(materia.robot.execution.ProcessChannelDeclaration("tool.enabled",
        materia.robot.execution.ProcessEventValue.Digital(false)));
      final runtime = harness.simulation.addRobot(blueprint);
      var robot:materia.robot.core.Robot = materia.robot.simulation.SimulatedRobot("streamed-arm",
        runtime,
        fixture.model.name,
        [for (link in fixture.model.links) link.name],
        [for (joint in fixture.model.joints) joint.name]);
      var stale:Null<SessionTransitionRobot> = null;
      if (mode == 5) {
        stale = SessionTransitionRobot(robot);
        stale.tagOverride = Int64.ofInt(200000011);
        robot = stale;
      }
      final limits = materia.motion.trajectory.ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0));
      final compiler = materia.motion.robot.ProgramCompiler(PlanarSolver(),
        limits,
        "work",
        {
          maxVelocity: [for (_ in 0...6) 2.0],
          maxAcceleration: [for (_ in 0...6) 4.0],
          maxJerk: [for (_ in 0...6) mode == 5 ? 0.001 : 20.0],
          jerkProvenance: [for (_ in 0...6) "PathTimingStreamTests explicit scenario jerk input"],
          startTolerances: materia.motion.robot.StartTolerances.uniform(6, 0.02, 0.02, 0.02)
        },
        {
          cartesianResolution: 0.05
        });
      compiler.maximumPathPlanSeconds = 0.05;
      final path = materia.motion.path.PosePath("work",
        [materia.motion.path.PoseLine(materia.motion.path.PoseWaypoint(materia.spatial.Transform3(0.0), 0.005, 0.02),
        materia.motion.path.PoseWaypoint(materia.spatial.Transform3(0.1), 0.005, 0.02),
        materia.motion.path.OrientationPolicy.Fixed,
        0.1,
        0.1)]);
      var program = materia.motion.program.MotionProgram([
        materia.motion.program.MotionOp.FollowPath(path,
          "work",
          0.1,
          [materia.motion.event.PathEvent(0.05, "tool.enabled", materia.motion.event.EventValue.Digital(true))]),
        materia.motion.program.MotionOp.SetOutput("tool.enabled", materia.motion.event.EventValue.Digital(false)),
        materia.motion.program.MotionOp.Dwell(0.01)
      ]);
      if (mode == 5) {
        program = materia.motion.program.MotionProgram([
          materia.motion.program.MotionOp.MoveJ(materia.motion.program.MoveTarget.JointTarget([
            0.1,
            0.0,
            0.0,
            0.0,
            0.0,
            0.0
          ]),
            materia.motion.MotionOptions(),
            materia.motion.program.Blend.ExactStop),
          materia.motion.program.MotionOp.SetOutput("tool.enabled", materia.motion.event.EventValue.Digital(true)),
          materia.motion.program.MotionOp.SetOutput("tool.enabled", materia.motion.event.EventValue.Digital(false)),
          materia.motion.program.MotionOp.Dwell(10 * dt)
        ]);
      }
      final origin = [for (_ in 0...6) 0.0];
      if (mode == 2) {
        final compiled = compiler.compile(program, origin, Int64.ofInt(900));
        defer compiled.dispose();
        final owned = compiled.takeBlocks();
        final first = owned[0].plans[0];
        check(!first.endsAtRest, "a publication cut explicitly requires a successor");
        for (block in owned) {
          for (plan in block.plans) {
            if (plan != first) plan.dispose();
          }
        }
        final executor = materia.motion.robot.PlanExecutor(robot);
        executor.start(first, false);
        var faulted = false;
        for (tick in 0...300) {
          if (!faulted) {
            try executor.update() catch (_:Exception) faulted = true;
          }
          harness.step(Int64.ofInt(tick + 1));
        }
        check(faulted && robot.snapshot().faultCode == RobotKitRuntimeConstants.RK_FAULT_TRAJECTORY_UNDERFLOW,
          "a missing moving successor faults through the runtime's bounded stop");
        for (velocity in robot.snapshot().velocities.toArray()) near(velocity, 0.0, "starvation reaches rest", 1e-6);
        executor.clear();
        first.dispose();
      } else {
        final motion = materia.motion.robot.ManipulatorMotion(robot, compiler, _ -> null, () -> runtime.pollEvents());
        if (mode == 0) {
          final compiled = compiler.compile(program, origin, Int64.ofInt(900));
          check(compiled.blocks[0].plans.length > 2, "runtime test has multiple moving publication cuts");
          motion.runCompiled(compiled);
          compiled.dispose();
        } else {
          motion.run(program);
        }
        if (stale != null) {
          // Poll before the runtime owner applies the first queued command.
          motion.update(dt);
          stale.tagOverride = null;
        }
        var previous = 0.0;
        var samples = 0;
        var sawBarrier = false;
        var held = false;
        var resumed = false;
        var heldTicks = 0;
        var stopped = false;
        for (tick in 0...3000) {
          if (motion.progress().barrier != null) sawBarrier = true;
          motion.update(dt);
          harness.step(Int64.ofInt(tick + 1));
          final current = robot.snapshot().setpointPositions.get(0);
          if (previous > 0.01 && current < 0.09 && current > 0.01) {
            if (mode < 2) check(current - previous > 0.00005, "moving publication cuts do not insert a physical stop");
            samples++;
          }
          if (mode == 3) {
            if (!held && current > 0.02) {
              motion.hold();
              held = true;
            }
            if (held && !resumed && (switch (motion.sessionState()) {
              case materia.motion.robot.SessionState.Held: true;
              default: false;
            }) && ++heldTicks >= 20) {
              motion.resume();
              resumed = true;
            }
          }
          if (mode == 4 && !stopped && current > 0.02) {
            motion.stop();
            stopped = true;
          }
          previous = current;
          if (motion.completed || motion.failure != null || (stopped && !motion.running)) break;
          if (mode == 3 || mode == 4) std.time.Clock.sleep(0.001);
        }
        if (mode == 4) {
          check(stopped && !motion.running && !motion.completed && motion.failure == null,
            'controlled stop releases queued successors without a fault: ${motion.failure}');
          check(robot.snapshot().positions.get(0) < 0.1, "controlled stop discards the unpublished suffix");
          for (velocity in robot.snapshot().velocities.toArray()) {
            near(velocity,
              0.0,
              "cancelled stream reaches rest",
              1e-6);
          }
        } else {
          check(motion.completed && motion.failure == null, 'continuous execution completes: ${motion.failure}');
          check(samples > 100 && sawBarrier, "continuous execution retains the final exact-stop barrier");
          near(robot.snapshot().positions.get(0), 0.1, "continuous execution reaches the certified end", 1e-4);
          check([for (event in motion.firedEvents()) if (event.channel == "tool.enabled") event].length == 2,
            "moving publication cuts fire each event exactly once");
          if (mode == 3) check(held && resumed, "a stream with queued successors holds and resumes");
        }
        motion.shutdownPlanning();
      }
      harness.dispose();
    }
  }
  function affineJerkCertification():Void {
    final limits = materia.motion.trajectory.ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(1));
    for (joint in 0...6) {
      limits.velocity(joint, 1);
      limits.acceleration(joint, 2);
      limits.jerk(joint, 10);
    }
    final path = materia.motion.path.PosePath("work",
      [materia.motion.path.PoseLine(materia.motion.path.PoseWaypoint(materia.spatial.Transform3(0), 0.005, 0.02),
      materia.motion.path.PoseWaypoint(materia.spatial.Transform3(2.0), 0.005, 0.02),
      materia.motion.path.OrientationPolicy.Fixed,
      0.1,
      0.1)]);
    final program =
      materia.motion.program.MotionProgram([materia.motion.program.MotionOp.FollowPath(path, "work", 0.1, [])]);
    function compiler(timing:Null<materia.motion.planner.PathTimingBackend>) {
      final result = materia.motion.robot.ProgramCompiler(DeclaredAffinePlanarSolver(),
        limits,
        "work",
        {
          maxVelocity: [for (_ in 0...6) 1.0],
          maxAcceleration: [for (_ in 0...6) 2.0],
          maxJerk: [for (_ in 0...6) 10.0],
          jerkProvenance: [for (_ in 0...6) "PathTimingStreamTests explicit scenario jerk input"],
          startTolerances: materia.motion.robot.StartTolerances.uniform(6, 0.005, 0.02, 0.02)
        },
        {
          timing: timing
        });
      return result;
    }
    final candidate = compiler(null);
    check((candidate.timing is materia.motion.planner.AffinePathTiming),
      "an exactly affine solver selects jerk-limited path timing by default");
    candidate.maximumPathPlanSeconds = 0.1;
    final compiled = candidate.compile(program, [for (_ in 0...6) 0.0], Int64.ofInt(500));
    var count = 0;
    for (block in compiled.blocks) {
      for (plan in block.plans) {
        check(plan.guarantees().jerk == materia.trajectory.validation.ValidationGuarantee.Proven,
          "every streamed affine publication retains continuously proven jerk");
        count++;
      }
    }
    check(count > 1, "jerk claims survive execution chunk boundaries");
    compiled.dispose();
    final invalid = compiler(IncorrectJerkClaim());
    var rejection = "";
    try {
      final unexpected = invalid.compile(program, [for (_ in 0...6) 0.0], Int64.ofInt(600));
      unexpected.dispose();
    } catch (error:Exception) rejection = '$error';
    check(rejection.contains("jerk"),
      "final certification rejects an acceleration-step candidate even if its producer claims bounded jerk");
  }
  function compilation():Void {
    final solver = WristBranchSolver(false);
    final limits = materia.motion.trajectory.ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(1));
    for (i in 0...6) {
      limits.velocity(i, 2.0);
      limits.acceleration(i, 4.0);
      limits.jerk(i, 20.0);
    }
    final compiler = materia.motion.robot.ProgramCompiler(solver,
      limits,
      "work",
      {
        maxVelocity: [for (_ in 0...6) 2.0],
        maxAcceleration: [for (_ in 0...6) 4.0],
        maxJerk: [for (_ in 0...6) 20.0],
        jerkProvenance: [for (_ in 0...6) "PathTimingStreamTests explicit scenario jerk input"],
        startTolerances: materia.motion.robot.StartTolerances.uniform(6, 0.02, 0.02, 0.02)
      },
      {
        cartesianResolution: 0.05
      });
    final path = materia.motion.path.PosePath("work",
      [materia.motion.path.PoseLine(materia.motion.path.PoseWaypoint(materia.spatial.Transform3(0.0), 0.005, 0.02),
      materia.motion.path.PoseWaypoint(materia.spatial.Transform3(0.1), 0.005, 0.02),
      materia.motion.path.OrientationPolicy.Fixed,
      0.1,
      0.1)]);
    final program = materia.motion.program.MotionProgram([materia.motion.program.MotionOp.FollowPath(path,
      "work",
      0.1,
      [materia.motion.event.PathEvent(0.05, "tool.enabled", materia.motion.event.EventValue.Digital(true), 0.02)])]);
    final start = [0.0, 0.0, 0.0, 0.0, 0.1, 0.0];
    final whole = compiler.compile(program, start, Int64.ofInt(700));
    compiler.maximumPathPlanSeconds = 0.1;
    final blocks = materia.motion.robot.ProgramBlocks();
    final work = compiler.begin(program, start, Int64.ofInt(800), 0, blocks);
    var steps = 0;
    var firstReady = -1;
    while (work.step()) {
      if (blocks.blocks[0].plans.length > 0 && firstReady < 0) firstReady = steps;
      if (++steps > 1000) throw "Streaming compilation failed to make bounded progress";
    }
    check(firstReady >= 0 && firstReady < steps - 1, "compiler publishes before the full path finishes");
    final plans = blocks.blocks[0].plans;
    for (i in 0...plans.length) {
      final times = blocks.blocks[0].pathTimes[i];
      final distances = blocks.blocks[0].pathDistances[i];
      check(times.length >= 2 && times.length == distances.length,
        "every streaming chunk locates progress between source samples");
      near(times[0], 0.0, "streamed progress starts at the chunk clock boundary", 1e-12);
      near(times[times.length - 1],
        plans[i].durationSeconds,
        "streamed progress ends at the chunk clock boundary",
        1e-12);
    }
    check(plans.length > 1, "compiler emits bounded continuous windows");
    var elapsed = 0.0;
    var events = 0;
    var previous:Null<materia.motion.trajectory.TrajectoryState> = null;
    for (plan in plans) {
      check(plan.durationSeconds <= 0.1 + 1e-9, "publication obeys the owning planner's duration budget");
      final initial = plan.evaluate(0.0);
      if (previous != null) {
        for (joint in 0...6) {
          near(initial.positions[joint], previous.positions[joint], "published position seam", 1e-10);
          near(initial.velocities[joint], previous.velocities[joint], "published velocity seam", 1e-8);
          near(initial.accelerations[joint], previous.accelerations[joint], "published acceleration seam", 1e-6);
        }
      }
      for (i in 0...11) {
        final local = plan.durationSeconds * i / 10;
        final actual = plan.evaluate(local);
        final reference = whole.blocks[0].plans[0].evaluate(elapsed + local);
        near(actual.positions[0], reference.positions[0], "draining and chunking use the same stream", 1e-10);
        near(actual.velocities[0], reference.velocities[0], "chunked velocity matches drained stream", 1e-8);
      }
      for (event in plan.events) {
        events++;
        near(elapsed + Int64.toFloat(event.timeNs) * 1e-9,
          Int64.toFloat(whole.blocks[0].plans[0].events[0].timeNs) * 1e-9,
          "distance event keeps its global clock and lead",
          2e-9);
      }
      previous = plan.evaluate(plan.durationSeconds);
      elapsed += plan.durationSeconds;
    }
    near(elapsed, whole.blocks[0].plans[0].durationSeconds, "stream drain preserves total duration", 2e-9);
    check(events == 1, "streaming emits each authored event once");
    work.dispose();
    blocks.dispose();
    whole.dispose();
  }
  function context():Void {
    final source = Trajectory.fromSegments([{
      timeFromStartNs: Trajectory.nanoseconds(0),
      durationNs: Trajectory.nanoseconds(2),
      coefficients: [[0.0, 0.0, 0.0, 1.25, -0.9375, 0.1875]]
    }]);
    final advanced = source.advanceJoint(0, 0.03, 0.04);
    final whole = advanced.shape([[0.0, 0.02]], [[0.5, 0.5]]);
    advanced.dispose();
    for (range in 0...3) {
      final begin = range == 0 ? 0.0 : 0.5;
      final end = range == 2 ? 2.0 : 1.5;
      final raw = source.sliceTicks(Trajectory.nanoseconds(begin), Trajectory.nanoseconds(end));
      final pressure = raw.advanceJointContext(0, 0.03, 0.04, Trajectory.nanoseconds(begin), range == 2);
      final shaped = pressure.shape([[0.0, 0.02]], [[0.5, 0.5]]);
      pressure.dispose();
      raw.dispose();
      final first = range == 0 ? 0 : 40;
      final last = range == 2 ? 1520 : ((end - begin - 0.04) * 1000).toInt();
      for (i in first...(last + 1)) {
        final reference = whole.evaluate(begin + i / 1000);
        final actual = shaped.evaluate(i / 1000);
        near(actual.positions[0], reference.positions[0], "pressure and shaping retain neighboring context", 1e-10);
        near(actual.velocities[0], reference.velocities[0], "context velocity matches whole-motion transforms", 1e-8);
        near(actual.accelerations[0],
          reference.accelerations[0],
          "context acceleration matches whole-motion transforms",
          1e-5);
      }
      shaped.dispose();
    }
    source.dispose();
    whole.dispose();
  }
  public function testFilterBuffer():Void {
    final source = Trajectory.fromSegments([{
      timeFromStartNs: Trajectory.nanoseconds(0),
      durationNs: Trajectory.nanoseconds(2),
      coefficients: [[0.0, 0.0, 0.0, 1.25, -0.9375, 0.1875]]
    }]);
    final advanced = source.advanceJoint(0, 0.03, 0.04);
    final whole = advanced.shape([[0.0, 0.02]], [[0.5, 0.5]]);
    advanced.dispose();
    final authoredShaping = [ShaperImpulses([0.0, 0.02], [0.5, 0.5])];
    final settings:MotionFilterSettings = MotionFilterSettings(pressureAdvance: 0.03,
      pressureAdvanceWindow: 0.04,
      shaping: authoredShaping,
      shapingDelay: 0.01);
    final state = TimedMotionBuffer(settings, null, 0, 0.1);
    final mutatedSettings:MotionFilterSettings = settings with {pressureAdvance: 0.0};
    _ = mutatedSettings;
    authoredShaping[0].delays[1] = 1.0;
    near(state.lagSeconds, 0.01, "filter settings are snapshotted", 1e-12);
    var chunks = 0;
    var published = Int64.ofInt(0);
    for (i in 0...10) {
      final part = source.sliceTicks(Trajectory.nanoseconds(i * 0.2), Trajectory.nanoseconds((i + 1) * 0.2));
      state.append(part, i == 9);
      part.dispose();
      while (true) {
        var candidate = state.preview();
        if (candidate == null) break;
        if (chunks == 0) {
          final replacement = state.preview();
          if (replacement == null) throw "Expected a replacement filter preview";
          var rejected = false;
          try state.retireCertified(candidate) catch (_:Exception) rejected = true;
          check(rejected && Int64.compare(state.publishedThrough(), published) == 0,
            "stale filter retirement is atomic");
          candidate.dispose();
          candidate = replacement;
        }
        check(Int64.compare(candidate.startNs, published) == 0, "filter chunks share one global integer clock");
        final duration = candidate.trajectory.durationSeconds();
        check(duration <= 0.1 + 1e-9, "filter publication obeys its application budget");
        if (!candidate.finalChunk) {
          check(duration >= 0.1 - 2e-9,
            "moving filter suffix waits for a full publication budget");
        }
        final origin = Int64.toFloat(candidate.startNs) * 1e-9;
        for (sample in 0...11) {
          final time = duration * sample / 10;
          final reference = whole.evaluate(origin + time);
          final actual = candidate.trajectory.evaluate(time);
          near(actual.positions[0],
            reference.positions[0],
            "retained filter buffer preserves whole-motion position",
            1e-9);
          near(actual.velocities[0],
            reference.velocities[0],
            "retained filter buffer preserves whole-motion velocity",
            1e-7);
          near(actual.accelerations[0],
            reference.accelerations[0],
            "retained filter buffer preserves whole-motion acceleration",
            1e-4);
        }
        if (chunks == 5) {
          var history = state.retainHistory(candidate.startNs, candidate.endNs);
          final inputAnchor = candidate.endNs;
          // The centered 40 ms pressure window first sees changed input 20 ms
          // before the raw splice. Admit at that support boundary, not earlier.
          final outputAnchor = Int64.sub(inputAnchor, Trajectory.nanoseconds(0.02));
          final suffix = source.sliceTicks(inputAnchor, source.durationNanoseconds());
          var insufficient = false;
          try TimedMotionBuffer.forReplacement(history,
            inputAnchor, suffix, history.originNs) catch (_:Exception) insufficient = true;
          check(insufficient, "replacement refuses an artificial boundary without the full filter halo");
          var restored = TimedMotionBuffer.forReplacement(history, inputAnchor, suffix, outputAnchor);
          final continuation = TimedMotionBuffer.forContinuation(history, inputAnchor, outputAnchor, 0.1);
          check(continuation.preview() == null,
            "moving revision waits for new raw input instead of inventing a stop tail");
          continuation.append(suffix, true);
          final continued = continuation.preview();
          if (continued == null) throw "Expected a bounded moving continuation";
          check(!continued.finalChunk && continued.trajectory.durationSeconds() <= 0.100000001,
            "moving source keeps bounded publications before its real final clock");
          for (sample in 0...11) {
            final time = continued.trajectory.durationSeconds() * sample / 10;
            final reference = whole.evaluate(Int64.toFloat(outputAnchor) * 1e-9 + time);
            final actual = continued.trajectory.evaluate(time);
            near(actual.positions[0],
              reference.positions[0],
              "moving continuation shapes its carried history once",
              1e-9);
            near(actual.velocities[0],
              reference.velocities[0],
              "moving continuation preserves pressure and filter velocity",
              1e-7);
            near(actual.accelerations[0],
              reference.accelerations[0],
              "moving continuation preserves filter acceleration",
              1e-4);
          }
          continued.dispose();
          continuation.dispose();
          history.dispose();
          suffix.dispose();
          var tail = restored.preview();
          if (tail == null) throw "Expected a restored filter tail";
          check(tail.finalChunk, "restored rest-ending input flushes the shaper tail once");
          check(Int64.compare(tail.startNs,
            outputAnchor) == 0, "replacement keeps its explicit output admission clock");
          for (sample in 0...21) {
            final t = tail.trajectory.durationSeconds() * sample / 20;
            final expected = whole.evaluate(Int64.toFloat(outputAnchor) * 1e-9 + t);
            final actual = tail.trajectory.evaluate(t);
            near(actual.positions[0], expected.positions[0], "restored filter preserves whole-motion position", 1e-9);
            near(actual.velocities[0], expected.velocities[0], "restored filter preserves whole-motion velocity", 1e-7);
            near(actual.accelerations[0],
              expected.accelerations[0],
              "restored filter preserves whole-motion acceleration",
              1e-4);
          }
          restored.retireCertified(tail);
          tail.dispose();
          restored.dispose();
          // A genuinely changed rest target exercises future pressure context,
          // rather than proving only that an unchanged suffix can be copied.
          history = state.retainHistory(candidate.startNs, candidate.endNs);
          final at = source.evaluate(Int64.toFloat(inputAnchor) * 1e-9);
          final changed = Trajectory.generateStateToState({
            position: at.positions,
            velocity: at.velocities,
            acceleration: at.accelerations
          },
            [at.positions[0] + 0.4],
            {velocity: [2.0], acceleration: [4.0], jerk: [20.0]});
          final fullPrefix = source.sliceTicks(Int64.ofInt(0), inputAnchor);
          final fullChanged = Trajectory.concatenate([fullPrefix, changed]);
          fullPrefix.dispose();
          final changedAdvance = fullChanged.advanceJoint(0, 0.03, 0.04);
          fullChanged.dispose();
          final changedWhole = changedAdvance.shape([[0.0, 0.02]], [[0.5, 0.5]]);
          changedAdvance.dispose();
          restored = TimedMotionBuffer.forReplacement(history, inputAnchor, changed, outputAnchor);
          history.dispose();
          changed.dispose();
          tail = restored.preview();
          if (tail == null) throw "Expected a changed replacement filter tail";
          final oldAt = whole.evaluate(Int64.toFloat(outputAnchor) * 1e-9);
          final newAt = tail.trajectory.evaluate(0.0);
          near(newAt.positions[0], oldAt.positions[0], "changed stop preserves filtered admission position", 1e-9);
          near(newAt.velocities[0], oldAt.velocities[0], "changed stop preserves filtered admission velocity", 1e-7);
          near(newAt.accelerations[0],
            oldAt.accelerations[0],
            "changed stop preserves filtered admission acceleration",
            1e-4);
          final oldSoon = whole.evaluate(Int64.toFloat(outputAnchor) * 1e-9 + 0.001);
          final newSoon = tail.trajectory.evaluate(0.001);
          check(Math.abs(newSoon.accelerations[0] - oldSoon.accelerations[0]) > 1e-8,
            "changed stop affects output within one millisecond of the filter support boundary");
          for (sample in 0...21) {
            final t = tail.trajectory.durationSeconds() * sample / 20;
            final expected = changedWhole.evaluate(Int64.toFloat(outputAnchor) * 1e-9 + t);
            final actual = tail.trajectory.evaluate(t);
            near(actual.positions[0],
              expected.positions[0],
              "changed stop retains pressure/shaper position history",
              1e-9);
            near(actual.velocities[0],
              expected.velocities[0],
              "changed stop retains pressure/shaper velocity history",
              1e-7);
            near(actual.accelerations[0],
              expected.accelerations[0],
              "changed stop retains pressure/shaper acceleration history",
              1e-4);
          }
          final finalState = tail.trajectory.evaluate(tail.trajectory.durationSeconds());
          near(finalState.velocities[0], 0.0, "changed filtered stop ends at rest", 1e-7);
          near(finalState.accelerations[0], 0.0, "changed filtered stop ends without acceleration", 1e-4);
          restored.retireCertified(tail);
          tail.dispose();
          restored.dispose();
          changedWhole.dispose();
        }
        published = candidate.endNs;
        ++chunks;
        state.retireCertified(candidate);
        candidate.dispose();
      }
    }
    check(state.finished() && chunks > 10, "final filter context flushes once across many publications");
    near(Int64.toFloat(published) * 1e-9, whole.durationSeconds(), "shaper tail is emitted only at the true end", 2e-9);
    state.dispose();
    final a = TimedMotionBuffer(MotionFilterSettings(pressureAdvance: 0.03, pressureAdvanceWindow: 0.04,
      shaping: null,
      shapingDelay: 0.0),
      null,
      0,
      0.1);
    final b = TimedMotionBuffer(MotionFilterSettings(pressureAdvance: 0.03, pressureAdvanceWindow: 0.04,
      shaping: null,
      shapingDelay: 0.0),
      null,
      0,
      0.1);
    final first = source.sliceTicks(Trajectory.nanoseconds(0), Trajectory.nanoseconds(0.2));
    a.append(first, false);
    b.append(first, false);
    first.dispose();
    final left = a.preview();
    final right = b.preview();
    if (left == null || right == null) throw "Expected independent filter previews";
    var refused = false;
    try a.retireCertified(right) catch (_:Exception) refused = true;
    check(refused, "foreign filter preview cannot retire");
    final later = source.sliceTicks(Trajectory.nanoseconds(0.2), Trajectory.nanoseconds(0.4));
    a.append(later, false);
    later.dispose();
    refused = false;
    try a.retireCertified(left) catch (_:Exception) refused = true;
    check(refused, "appending invalidates old filter previews");
    a.dispose();
    b.dispose();
    near(left.trajectory.evaluate(0.0).positions[0],
      whole.evaluate(0.0).positions[0],
      "owned filter result survives cancellation",
      1e-10);
    left.dispose();
    right.dispose();
    final events = TimedMotionBuffer(MotionFilterSettings(pressureAdvance: 0.0,
      pressureAdvanceWindow: 0.04,
      shaping: null,
      shapingDelay: 0.0),
      null,
      null,
      0.1,
      0.3);
    final early = source.sliceTicks(Trajectory.nanoseconds(0), Trajectory.nanoseconds(0.2));
    events.append(early, false);
    early.dispose();
    check(events.preview() == null, "event lead prevents premature prefix publication");
    events.dispose();
    final ticks = TimedMotionBuffer(MotionFilterSettings(pressureAdvance: 0.0,
      pressureAdvanceWindow: 0.04,
      shaping: [ShaperImpulses.delay(0.4e-9)],
      shapingDelay: 0.4e-9),
      null,
      null,
      null,
      1.6e-9);
    final tiny = source.sliceTicks(Int64.ofInt(0), Int64.ofInt(10));
    ticks.append(tiny, false);
    tiny.dispose();
    final quantized = ticks.preview();
    if (quantized == null) throw "Expected a representable event-safe tick prefix";
    check(Int64.compare(quantized.endNs, Int64.ofInt(8)) <= 0,
      "event lead and lag use separately quantized clock values");
    ticks.dispose();
    quantized.dispose();
    source.dispose();
    whole.dispose();
  }
  /** A joint positioned on its own (an indexing axis) compiles on a machine without couplings. */
  function uncoupledJointPosition():Void {
    final velocity = [1.0, 1.0, 1.0, 1.0, 1.0, 1.0];
    final acceleration = [4.0, 4.0, 4.0, 4.0, 4.0, 4.0];
    final jerk = [20.0, 20.0, 20.0, 20.0, 20.0, 20.0];
    final limits = materia.motion.trajectory.ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0));
    for (i in 0...6) {
      limits.velocity(i, velocity[i]);
      limits.acceleration(i, acceleration[i]);
      limits.jerk(i, jerk[i]);
    }
    final compiler = materia.motion.robot.ProgramCompiler(PlanarSolver(),
      limits,
      "work",
      {
        maxVelocity: velocity,
        maxAcceleration: acceleration,
        maxJerk: jerk,
        jerkProvenance: [for (_ in 0...6) "PathTimingStreamTests explicit scenario jerk input"],
        startTolerances: materia.motion.robot.StartTolerances.uniform(6, 0.02, 0.02, 0.02)
      },
      {
        cartesianResolution: 0.01,
        maxJointJump: 0.5,
        positionTolerance: 0.005,
        orientationTolerance: 0.02,
        jointIds: ["x", "y", "a", "b", "c", "d"]
      });
    final origin = [for (_ in 0...6) 0.0];
    final program =
      materia.motion
      .program.MotionProgram([materia.motion.program.MotionOp.MoveJ(materia.motion.program.MoveTarget.JointPosition(3,
      0.5),
      materia.motion.MotionOptions(),
      materia.motion.program.Blend.ExactStop)]);
    final compiled = compiler.compile(program, origin, Int64.ofInt(200));
    final planned = compiled.blocks[0].plans[0];
    final end = planned.evaluate(planned.durationSeconds);
    near(end.positions[3], 0.5, "the positioned joint reaches its target", 1e-8);
    for (i in [0, 1, 2, 4, 5]) near(end.positions[i], 0.0, "the other joints stay put", 1e-8);
    compiled.dispose();
  }

  public static function run():Void {
    PathTimeShapingTests.run();
    final test = PathTimingStreamTests();
    test.blendEvaluationEquivalence();
    test.exercise();
    test.affineJerkCertification();
    test.motors();
    test.compilation();
    test.authoredGeometryBound();
    test.coupledJointEntry();
    test.uncoupledJointPosition();
    test.execution();
    test.context();
    test.testFilterBuffer();
  }
  public static function main():Void {
    run();
    println("Path timing stream tests passed");
  }
}
