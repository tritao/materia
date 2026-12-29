import RobotKitRuntime;
import materia.motion.MotionOptions;
import materia.motion.event.ChannelKind;
import materia.motion.event.EventValue;
import materia.motion.event.PathEvent;
import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.PathRequest;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PoseArc;
import materia.motion.path.PoseLine;
import materia.motion.path.PosePath;
import materia.motion.path.PoseWaypoint;
import materia.motion.planner.JointPathSamples;
import materia.motion.planner.PathTimingLimits;
import materia.motion.planner.ToppraPathTiming;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.program.MoveTarget;
import materia.motion.robot.ManipulatorKinematics;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.StartTolerances;
import materia.motion.testing.MotionKitTestSupport;
import materia.motion.trajectory.Trajectory;
import materia.motion.trajectory.ValidationLimits;
import materia.robot.collision.CollisionClearance;
import materia.robot.core.JointTarget;
import materia.robot.execution.ProcessEventValue;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointCoupling;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.testing.CollisionFixture;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;

/** The closed-form inverse of Cartesian machines. */
class CartesianAnalyticIkTests extends MotionKitTestSupport {
  public function new() {
    super();
  }

  public function testCartesianAnalyticIk():Void {
    final rollModel = RobotModel("physical-roll-reroute");
    final rollBase = rollModel.addLink(Link("base"));
    var rollParent = rollBase;
    for (j in 0...4) {
      final child = rollModel.addLink(Link('roll-link-$j'));
      final joint = rollModel.addJoint(Joint('roll-joint-$j',
        j < 3 ? JointType.Prismatic : JointType.Revolute,
        rollParent,
        child));
      joint.axis = j < 3 ? [for (k in 0...3) k == j ? 1.0 : 0.0] : [0.0, 0.0, 1.0];
      joint.limits.lower = j < 3 ? -1 : -Math.PI;
      joint.limits.upper = j < 3 ? 1 : Math.PI;
      rollParent = child;
    }
    final rollTip = rollModel.addFrame(Frame("tip", rollParent));
    final rollGroup = materia.robot.manipulation.KinematicGroup(rollModel, rollBase.id, rollTip.id);
    final rollStart = [0.0, 0.0, 0.0, 0.0];
    final rollEnd = [0.2, 0.0, 0.0, 0.0];
    final rollSolver = ManipulatorKinematics(rollGroup);
    final rollRequest = PathRequest([0.0, 0.2],
      [rollSolver.forward(rollStart), rollSolver.forward(rollEnd)],
      rollStart,
      IkTolerance(1e-6, 1e-6),
      [1.0, 1.0, 1.0, 2.0],
      [1.0, 1.0, 1.0, 1.0],
      {
        maxCandidates: 32,
        freedoms: [
          materia.motion.path.OrientationPolicy.FreeAboutTool,
          materia.motion.path.OrientationPolicy.FreeAboutTool
        ]
      });
    final rollProblem = materia.motion.robot.CandidateProblem(rollGroup,
      rollRequest,
      materia.motion.robot.CandidateProblem.CandidateSamplingOptions(4, 1, 1));
    final partitionProblem = materia.motion.robot.CandidateProblem(rollGroup,
      PathRequest(rollRequest.distances,
      rollRequest.poses,
      rollStart,
      rollRequest.tolerance,
      [1.0, 1.0, 1.0, 0.1],
      rollRequest.velocity,
      {maxCandidates: 32, freedoms: rollRequest.freedoms}),
      materia.motion.robot.CandidateProblem.CandidateSamplingOptions(4, 1, 1, false));
    // Small joint drift crosses a bin boundary near zero without separating
    // its physical component. Packet partitioning must match the full graph.
    for (candidate in partitionProblem.samples[1].candidates) candidate.q[3] -= 0.01;
    final partitionCost = (sample:Int,
      candidate:materia.motion.robot.CartesianCandidateSampler.LatticeCandidate) -> 10
      * Math.pow(candidate.q[3] - Math.PI / 2,
      2);
    final completeRoute = materia.motion.robot.StructuredLadder.search(partitionProblem, null, 0, partitionCost);
    final packetBudget = materia.motion.robot.StructuredLadder.packetCandidateBytes(partitionProblem) * 4;
    final componentRoute = materia.motion.robot.StructuredLadder.search(partitionProblem,
      null,
      0,
      partitionCost,
      null,
      null,
      packetBudget);
    near(componentRoute.cost, completeRoute.cost, "component packets preserve exhaustive optimal cost", 1e-12);
    for (i in 0...completeRoute.candidates.length) {
      for (j in 0...4) {
        near(componentRoute.candidates[i].q[j],
          completeRoute.candidates[i].q[j],
          "component packets retain the exhaustive physical route",
          1e-12);
      }
    }
    final removedEdge = materia.motion.robot.StructuredLadder.BlockedLadderEdge(1,
      partitionProblem.samples[0].candidates.indexOf(completeRoute.candidates[0]),
      partitionProblem.samples[1].candidates.indexOf(completeRoute.candidates[1]));
    final fullFiltered = materia.motion.robot.StructuredLadder.search(partitionProblem,
      null,
      0,
      partitionCost,
      null,
      [removedEdge]);
    final componentFiltered = materia.motion.robot.StructuredLadder.search(partitionProblem,
      null,
      0,
      partitionCost,
      null,
      [removedEdge],
      packetBudget);
    near(componentFiltered.cost,
      fullFiltered.cost,
      "component packet search preserves global blocked-edge indices",
      1e-12);
    for (i in 0...fullFiltered.candidates.length) {
      for (j in 0...4) {
        near(componentFiltered.candidates[i].q[j],
          fullFiltered.candidates[i].q[j],
          "component packet blocked edges retain the exhaustive alternative route",
          1e-12);
      }
    }
    throws(() -> materia.motion.robot.StructuredLadder.search(partitionProblem,
      null,
      0,
      null,
      null,
      null,
      materia.motion.robot.StructuredLadder.packetCandidateBytes(partitionProblem)),
      "connected components exceeding a packet are diagnosed without pruning states");
    // Abstract ladder coordinates outside the integer-bin range retain the
    // exhaustive typed-sort fallback; no physical model solve is involved.
    for (layer in partitionProblem.samples) {
      for (candidate in layer.candidates) candidate.q[0] += 3e9;
    }
    partitionProblem.request.startQ[0] += 3e9;
    final wideFull = materia.motion.robot.StructuredLadder.search(partitionProblem, null, 0, partitionCost);
    final widePackets = materia.motion.robot.StructuredLadder.search(partitionProblem,
      null,
      0,
      partitionCost,
      null,
      null,
      packetBudget);
    near(widePackets.cost, wideFull.cost, "large-coordinate fallback preserves exhaustive route cost", 1e-12);
    for (i in 0...wideFull.candidates.length) {
      for (j in 0...4) {
        near(widePackets.candidates[i].q[j],
          wideFull.candidates[i].q[j],
          "large-coordinate fallback preserves exhaustive route joints",
          1e-12);
      }
    }
    function rollHull(x:Float):Array<Float> {
      final vertices:Array<Float> = [];
      for (dx in [-0.01, 0.01]) {
        for (y in [-0.01, 0.01]) {
          for (z in [-0.01, 0.01]) {
            vertices.push(x + dx);
            vertices.push(y);
            vertices.push(z);
          }
        }
      }
      return vertices;
    }
    final rollFixture = CollisionFixture(rollGroup, rollStart);
    rollFixture.mechanism("offset-tool", rollParent.id, rollHull(0.1), true);
    rollFixture.fixture("post", rollHull(0.3), false);
    final rollWorld = rollFixture.clearance();
    final marginFixture = CollisionFixture(rollGroup, rollStart, 0.01, 0.001);
    marginFixture.mechanism("offset-tool", rollParent.id, rollHull(0.1), true);
    marginFixture.fixture("contact-work", rollHull(0.124), true);
    final marginWorld = marginFixture.clearance();
    check(marginWorld.violation(rollStart, false) != null && marginWorld.violation(rollStart, true) == null,
      "contact policy fixture distinguishes air from contact clearance");
    final policyFrom = [0.0, -0.04, 0.0, 0.0];
    final policyTo = [0.0, 0.04, 0.0, 0.0];
    check(marginWorld.violation(policyFrom, false) == null && marginWorld.violation(policyTo, false) == null,
      "interior sweep fixture has two checked clear endpoints");
    check(marginWorld.sweep(policyFrom, policyTo, false, 0.005, null, null, true) != null,
      "reusing clear endpoints retains every colliding interior sample");
    check(marginWorld.sweep(policyFrom, policyTo, false) != null,
      "air-only sweep rejects close approach at its interior");
    check(marginWorld.sweep(policyFrom, policyTo, false, 0.005, null, q -> Math.abs(q[1]) < 0.035) == null,
      "sweep evaluates contact permission at interior configurations");
    check(marginWorld.sweep(policyFrom, policyTo, true, 0.005, null, q -> Math.abs(q[1]) > 0.035) != null,
      "interior air policy overrides permissive endpoint contact");
    final mixedTrajectory = Trajectory.fromSegments([{
      timeFromStartNs: Int64.ofInt(0),
      durationNs: Trajectory.nanoseconds(1.0),
      coefficients: [[0.0, 0.0, 0.0], [-0.04, 0.08, 0.0], [0.0, 0.0, 0.0], [0.0, 0.0, 0.0]]
    }]);
    final mixedPlanner = materia.motion.robot.StructuredJointPathPlanner(rollGroup,
      null,
      null,
      marginWorld,
      {contactPose: p -> Math.abs(p.y) < 0.035});
    check(mixedPlanner.checkMotion(mixedTrajectory) == null,
      "final timed trajectory uses the pose-dependent contact margin");
    final mixedWorker = mixedPlanner.withSolver(rollSolver.fork());
    check(mixedWorker.checkMotion(mixedTrajectory) == null, "worker planner retains contact geometry policy");
    final airInteriorPlanner = materia.motion.robot.StructuredJointPathPlanner(rollGroup,
      null,
      null,
      marginWorld,
      {contact: true, contactPose: p -> Math.abs(p.y) > 0.035});
    check(airInteriorPlanner.checkMotion(mixedTrajectory) != null,
      "final timed checks enforce air margins inside mixed-contact motion");
    final mixedPath = PosePath("task",
      [PoseLine(PoseWaypoint(rollSolver.forward(policyFrom), 1e-6, 1e-6),
      PoseWaypoint(rollSolver.forward(policyTo), 1e-6, 1e-6),
      OrientationPolicy.Fixed,
      0.1,
      0.1)]);
    final mixedDistances = [for (i in 0...5) mixedPath.length() * i / 4];
    final mixedRequest = PathRequest(mixedDistances,
      [for (s in mixedDistances) mixedPath.poseAt(s)],
      policyFrom,
      IkTolerance(1e-6, 1e-6),
      [1.0, 1.0, 1.0, 1.0],
      [1.0, 1.0, 1.0, 1.0],
      {maxCandidates: 32, freedoms: [for (_ in mixedDistances) OrientationPolicy.Fixed]});
    final mixedSections = [
      PosePath("task",
        [PoseLine(PoseWaypoint(rollSolver.forward(policyFrom), 1e-6, 1e-6),
        PoseWaypoint(rollSolver.forward(rollStart), 1e-6, 1e-6),
        OrientationPolicy.Fixed,
        0.1,
        0.1)]),
      PosePath("task",
        [PoseLine(PoseWaypoint(rollSolver.forward(rollStart), 1e-6, 1e-6),
        PoseWaypoint(rollSolver.forward(policyTo), 1e-6, 1e-6),
        OrientationPolicy.Fixed,
        0.1,
        0.1)])
    ];
    final joinedCurves = mixedPlanner.planSections(mixedSections, mixedRequest);
    check(joinedCurves.length == 2 && joinedCurves[0].s[0] == 0 && joinedCurves[1].s[0] == 0,
      "whole-route selection returns locally timed section curves");
    for (j in 0...4) {
      near(joinedCurves[0].q[2][j],
        joinedCurves[1].q[0][j],
        "whole-route sections retain a shared selected configuration",
        1e-9);
    }
    throws(() -> mixedPlanner.planSections(mixedSections,
      PathRequest([0.0, 0.08],
      [rollSolver.forward(policyFrom), rollSolver.forward(policyTo)],
      policyFrom,
      IkTolerance(1e-6, 1e-6),
      [1.0, 1.0, 1.0, 1.0],
      [1.0, 1.0, 1.0, 1.0],
      {maxCandidates: 32, freedoms: [OrientationPolicy.Fixed, OrientationPolicy.Fixed]})),
      "whole-route planning requires sampled timing stops");
    final reselections = [0];
    final reuseChecks = materia.motion.robot.StructuredJointPathPlanner(rollGroup,
      null,
      null,
      marginWorld,
      {stateCost: (_, candidate) -> {
        reselections[0]++;
        return 0.0;
      },
        contactPose: p -> Math.abs(p.y) < 0.035});
    final retained = materia.motion.robot.SelectedJointPathPlanner(rollSolver, reuseChecks, mixedSections,
      joinedCurves);
    final retainedRequest = PathRequest(joinedCurves[0].s,
      [for (distance in joinedCurves[0].s) mixedSections[0].poseAt(distance)],
      joinedCurves[0].q[0],
      IkTolerance(1e-6, 1e-6),
      [1.0, 1.0, 1.0, 1.0],
      [1.0, 1.0, 1.0, 1.0],
      {maxCandidates: 32, freedoms: [for (_ in joinedCurves[0].s) OrientationPolicy.Fixed]});
    final retainedCurve = retained.plan(mixedSections[0], retainedRequest, true);
    near(retainedCurve.q[1][1], joinedCurves[0].q[1][1], "retained execution uses selected physical joints", 0);
    retainedCurve.q[1][1] += 0.01;
    near(retained.plan(mixedSections[0], retainedRequest, true).q[1][1],
      joinedCurves[0].q[1][1],
      "returned curve mutation cannot change retained selection",
      0);
    throws(() -> retained.plan(mixedSections[0], retainedRequest, false),
      "retained execution cannot request a new free start");
    final changedStart = retainedRequest.startQ.copy();
    changedStart[0] += 0.01;
    throws(() -> retained.plan(mixedSections[0],
      PathRequest(retainedRequest.distances,
      retainedRequest.poses,
      changedStart,
      retainedRequest.tolerance,
      retainedRequest.maxJump,
      retainedRequest.velocity,
      {maxCandidates: 32, freedoms: retainedRequest.freedoms})),
      "retained selection rejects a changed execution start");
    final changedGrid = retainedRequest.distances.copy();
    changedGrid[1] += 0.001;
    throws(() -> retained.plan(mixedSections[0],
      PathRequest(changedGrid,
      retainedRequest.poses,
      retainedRequest.startQ,
      retainedRequest.tolerance,
      retainedRequest.maxJump,
      retainedRequest.velocity,
      {maxCandidates: 32, freedoms: retainedRequest.freedoms})),
      "retained selection rejects a changed sampling grid");
    final retainedCompiler = ProgramCompiler(rollSolver,
      ValidationLimits(4, Int64.ofInt(1), Int64.ofInt(0)),
      "task",
      {
        maxVelocity: [1.0, 1.0, 1.0, 1.0],
        maxAcceleration: [2.0, 2.0, 2.0, 2.0],
        maxJerk: [20.0, 20.0, 20.0, 20.0],
        jerkProvenance: [for (_ in 0...4) "KinematicsTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(4, 0.01, 0.01, 0.01)
      },
      {
        cartesianResolution: 0.02,
        maxJointJump: 1.0,
        positionTolerance: 1e-4,
        orientationTolerance: 1e-4,
        jointPathPlanner: retained
      });
    final retainedProgram = MotionProgram([for (path in mixedSections) MotionOp.FollowPath(path, "task", 0.1, [])]);
    for (worker in [false, true]) {
      final execution = (worker ? retainedCompiler.forWorker() : retainedCompiler).compile(retainedProgram,
        policyFrom,
        Int64.ofInt(939));
      defer execution.dispose();
      final selectedPlans = [for (block in execution.blocks) for (plan in block.plans) plan];
      check(selectedPlans.length == 2, "selected process sections compile into separately stopped paths");
      for (section in 0...2) {
        final trajectory = selectedPlans[section];
        final from = trajectory.evaluate(0);
        final to = trajectory.evaluate(trajectory.durationSeconds);
        for (j in 0...4) {
          near(from.positions[j], joinedCurves[section].q[0][j], "execution retains selected section start", 1e-8);
          near(to.positions[j], joinedCurves[section].q[2][j], "execution retains selected section end", 1e-8);
          near(from.velocities[j], 0, "retained section starts stopped", 1e-7);
          near(to.velocities[j], 0, "retained section ends stopped", 1e-7);
        }
      }
    }
    check(reselections[0] == 0, "main and worker execution reuse curves without candidate reselection");
    final farthestSample = [-1];
    final cornerPlanner = materia.motion.robot.StructuredJointPathPlanner(rollGroup,
      null,
      null,
      null,
      {stateCost: (sample, candidate) -> {
        farthestSample[0] = Math.max(farthestSample[0], sample).toInt();
        return 0.0;
      }
    });
    final cornerPath = PosePath("task",
      [
        mixedSections[0].primitives[0],
        PoseLine(PoseWaypoint(rollSolver.forward(rollStart), 1e-6, 1e-6),
          PoseWaypoint(rollSolver.forward([0.04, 0.0, 0.0, 0.0]), 1e-6, 1e-6),
          OrientationPolicy.Fixed,
          0.1,
          0.1)
      ]);
    final cornerCompiler = ProgramCompiler(rollSolver,
      ValidationLimits(4, Int64.ofInt(1), Int64.ofInt(0)),
      "task",
      {
        maxVelocity: [1.0, 1.0, 1.0, 1.0],
        maxAcceleration: [2.0, 2.0, 2.0, 2.0],
        maxJerk: [20.0, 20.0, 20.0, 20.0],
        jerkProvenance: [for (_ in 0...4) "KinematicsTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(4, 0.01, 0.01, 0.01)
      },
      {
        cartesianResolution: 0.01,
        maxJointJump: 1.0,
        positionTolerance: 1e-4,
        orientationTolerance: 1e-4,
        jointPathPlanner: cornerPlanner
      });
    final cornerProgram = MotionProgram([MotionOp.FollowPath(cornerPath,
      "task",
      0.1,
      [
        PathEvent(0.04, "corner-marker", materia.motion.event.EventValue.Digital(true)),
        PathEvent(0.08, "end-marker", materia.motion.event.EventValue.Digital(true))
      ])]);
    final cornerCompiled = cornerCompiler.compile(cornerProgram, policyFrom, Int64.ofInt(940));
    {
      defer cornerCompiled.dispose();
      check(cornerCompiled.blocks[0].plans.length == 2, "global selection retains two sharp-corner timing stops");
      check(farthestSample[0] == 8, "compiler costs all sections on one global ladder sample index");
      final beforeCorner = cornerCompiled.blocks[0].plans[0];
      final afterCorner = cornerCompiled.blocks[0].plans[1];
      check(beforeCorner.events.length == 0 && afterCorner.events.length == 2
        && afterCorner.events[0].channel == "corner-marker" && afterCorner.events[1].channel == "end-marker",
        "global corner distance events retain outgoing section ownership");
      final arrival = beforeCorner.evaluate(beforeCorner.durationSeconds);
      final departure = afterCorner.evaluate(0);
      for (j in 0...4) {
        near(arrival.positions[j], departure.positions[j], "global corner plans share physical joints", 1e-8);
        near(arrival.velocities[j], 0, "global corner stops arriving motion", 1e-7);
        near(departure.velocities[j], 0, "global corner starts departing motion from rest", 1e-7);
      }
    }
    farthestSample[0] = -1;
    final cornerWorkerPlan = cornerCompiler.forWorker().compile(cornerProgram, policyFrom, Int64.ofInt(942));
    {
      defer cornerWorkerPlan.dispose();
      check(cornerWorkerPlan.blocks[0].plans.length == 2 && farthestSample[0] == 8,
        "worker compiler uses the same whole-route selection and timing stops");
    }
    final mixedCurve = mixedPlanner.plan(mixedPath, mixedRequest);
    check(mixedCurve.q.length == 5, "lazy route and refinement accept mixed air/contact margins");
    throws(() -> airInteriorPlanner.plan(mixedPath, mixedRequest),
      "lazy route rejects a contact configuration designated as air");
    mixedTrajectory.dispose();
    final excursion = Trajectory.fromSegments([{
      timeFromStartNs: Int64.ofInt(0),
      durationNs: Trajectory.nanoseconds(1.0),
      coefficients: [[0.0, 0.8, -0.8], [0.0, 0.0, 0.0], [0.0, 0.0, 0.0], [0.0, 0.0, 0.0]]
    }]);
    check(rollWorld.sweep(excursion.evaluate(0.0).positions, excursion.evaluate(1.0).positions) == null,
      "straight entry endpoints miss a curved trajectory's obstacle");
    final excursionFailure = materia.motion.robot.TrajectoryClearance.violation(rollWorld, excursion);
    check(excursionFailure != null && (excursionFailure.a == "post" || excursionFailure.b == "post"),
      "generated trajectory clearance detects the physical mid-motion obstacle");
    excursion.dispose();
    final entryCurrent = [0.0, -0.1, 0.0, 0.0];
    final entryFixture = CollisionFixture(rollGroup, entryCurrent);
    entryFixture.mechanism("offset-tool", rollParent.id, rollHull(0.1), true);
    entryFixture.fixture("entry-post", rollHull(0.2), false);
    final entryWorld = entryFixture.clearance();
    final entryPath = PosePath("task",
      [PoseLine(PoseWaypoint(Transform3(0.2, 0.1, 0.0), 1e-6, 1e-6),
      PoseWaypoint(Transform3(0.21, 0.1, 0.0), 1e-6, 1e-6),
      OrientationPolicy.FreeAboutTool,
      0.1,
      0.1)]);
    final physicalEntryPlanner = materia.motion.robot.StructuredJointPathPlanner(rollGroup,
      materia.motion.robot.CandidateProblem.CandidateSamplingOptions(4, 1, 1, false),
      null,
      entryWorld,
      {collisionRounds: 4, retreat: entryCurrent});
    final physicalEntryCompiler = ProgramCompiler(rollSolver,
      ValidationLimits(4, Int64.ofInt(1), Int64.ofInt(0)),
      "task",
      {
        maxVelocity: [1.0, 1.0, 1.0, 1.0],
        maxAcceleration: [2.0, 2.0, 2.0, 2.0],
        maxJerk: [20.0, 20.0, 20.0, 20.0],
        jerkProvenance: [for (_ in 0...4) "KinematicsTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(4, 0.01, 0.01, 0.01)
      },
      {
        cartesianResolution: 0.005,
        maxJointJump: 2.0,
        positionTolerance: 0.001,
        orientationTolerance: 0.001,
        jointPathPlanner: physicalEntryPlanner
      });
    final rejectedEntry = Trajectory.generateStateToState({
      position: entryCurrent,
      velocity: [0.0, 0.0, 0.0, 0.0],
      acceleration: [0.0, 0.0, 0.0, 0.0]
    },
      [0.2, 0.1, 0.0, 0.0],
      {velocity: [1.0, 1.0, 1.0, 1.0], acceleration: [2.0, 2.0, 2.0, 2.0], jerk: [20.0, 20.0, 20.0, 20.0]});
    check(physicalEntryPlanner.checkMotion(rejectedEntry) != null, "cheapest generated entry is physically blocked");
    rejectedEntry.dispose();
    final physicalEntryPlan =
      physicalEntryCompiler.compile(MotionProgram([MotionOp.FollowPath(entryPath, "task", 0.1, [])]),
      entryCurrent,
      Int64.ofInt(950));
    check(physicalEntryPlan.blocks[0].plans.length == 3
      && Math.abs(physicalEntryPlan.blocks[0].plans[1].evaluate(0.0).positions[3]) > 1.0,
      "compiler retries a blocked generated entry with a clear rolled start");
    final acceptedEntry = physicalEntryPlan.blocks[0].plans[0];
    for (i in 0...101) {
      check(entryWorld.violation(acceptedEntry.evaluate(acceptedEntry.durationSeconds * i / 100.0).positions) == null,
        "emitted alternative entry remains clear of the physical post");
    }
    final acceptedExit = physicalEntryPlan.blocks[0].plans[2];
    for (i in 0...101) {
      check(entryWorld.violation(acceptedExit.evaluate(acceptedExit.durationSeconds * i / 100.0).positions) == null,
        "emitted retreat remains clear of the physical post");
    }
    for (joint in 0...4) {
      near(acceptedExit.evaluate(acceptedExit.durationSeconds).positions[joint],
        entryCurrent[joint],
        "physical retreat reaches its safe station",
        1e-7);
    }
    physicalEntryPlan.dispose();
    final unobstructed = materia.motion.robot.StructuredLadder.search(rollProblem);
    check(rollWorld.violation(unobstructed.candidates[1].q) != null, "physical post blocks the cheapest roll route");
    final avoided = materia.motion.robot.LazyCollisionLadder.select(rollProblem, rollWorld, 3);
    check(avoided.diagnostic == null && Math.abs(avoided.candidates[1].q[3]) > 1,
      "physical obstacle forces a native tool-roll change within the round budget");
    check(rollWorld.sweep(avoided.candidates[0].q, avoided.candidates[1].q) == null,
      "physical rerouted roll transition has no sampled clearance violation");
    near(materia.motion.path.PoseMath.distance(rollSolver.forward(avoided.candidates[1].q), rollRequest.poses[1]),
      0,
      "physical roll rerouting retains the TCP position",
      1e-8);
    check(avoided.closestClearance != null, "physical reroute returns its closest sampled clearance");
    if (avoided.closestClearance != null) {
      check(avoided.closestClearance.distance >= avoided.closestClearance.required,
        "physical reroute clearance exceeds the required margin");
    }
    final rollPath = PosePath("task",
      [PoseLine(PoseWaypoint(rollRequest.poses[0], 1e-6, 1e-6),
      PoseWaypoint(rollRequest.poses[1], 1e-6, 1e-6),
      materia.motion.path.OrientationPolicy.FreeAboutTool,
      0.1,
      0.1)]);
    final plannerWeights = [0.1, 0.1, 0.1, 1.0];
    final physicalPlanner = materia.motion.robot.StructuredJointPathPlanner(rollGroup,
      materia.motion.robot.CandidateProblem.CandidateSamplingOptions(4, 1, 1),
      null,
      rollWorld,
      {collisionRounds: 3, weights: plannerWeights, rollWeight: 0.2});
    plannerWeights[3] = -1.0; // A caller's later mutation must not corrupt the owned native weights.
    final physicalCurve = physicalPlanner.plan(rollPath, rollRequest);
    check(Math.abs(physicalCurve.q[1][3]) > 1, "integrated planner refines the physical obstacle-avoiding roll");
    check(rollWorld.sweep(physicalCurve.q[0], physicalCurve.q[1]) == null,
      "integrated refined route has a clear sampled sweep");
    final weightedWorkerCurve = physicalPlanner.withSolver(rollSolver.fork()).plan(rollPath, rollRequest);
    for (sample in 0...physicalCurve.q.length) {
      for (joint in 0...4) {
        near(weightedWorkerCurve.q[sample][joint],
          physicalCurve.q[sample][joint],
          "weighted planner worker retains the physical route despite caller mutation",
          1e-7);
      }
    }
    final finalCompiler = ProgramCompiler(rollSolver,
      ValidationLimits(4, Int64.ofInt(1), Int64.ofInt(0)),
      "task",
      {
        maxVelocity: [1.0, 1.0, 1.0, 1.0],
        maxAcceleration: [2.0, 2.0, 2.0, 2.0],
        maxJerk: [20.0, 20.0, 20.0, 20.0],
        jerkProvenance: [for (_ in 0...4) "KinematicsTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(4, 0.01, 0.01, 0.01)
      },
      {
        cartesianResolution: 0.005,
        maxJointJump: 2.0,
        positionTolerance: 0.001,
        orientationTolerance: 0.001,
        jointPathPlanner: physicalPlanner
      });
    final unsafeEnd = [0.4, 0.0, 0.0, 0.0];
    check(rollWorld.violation(rollStart) == null && rollWorld.violation(unsafeEnd) == null,
      "compiled motion clearance fixture has clear endpoints");
    var finalFailure = "";
    try finalCompiler.compile(MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(unsafeEnd), MotionOptions(),
      Blend.ExactStop)]),
      rollStart,
      Int64.ofInt(960)) catch (error:Exception) finalFailure = '$error';
    check(finalFailure.contains("compiled trajectory clearance")
      && finalFailure.contains("post") && finalFailure.contains("op 0"),
      "final compiler check rejects an interior collision and names the physical pair and operation");
    final finalSafe = finalCompiler.compile(MotionProgram([MotionOp.FollowPath(rollPath, "task", 0.1, [])]),
      rollStart,
      Int64.ofInt(961));
    check(finalSafe.blocks[0].plans.length == 1,
      "final compiler check accepts the obstacle-avoiding timed path after a rejected motion");
    finalSafe.dispose();
    final blockedFixture = CollisionFixture(rollGroup, rollStart);
    blockedFixture.mechanism("offset-tool", rollParent.id, rollHull(0.1), true);
    blockedFixture.fixture("blocking-post", rollHull(0.1), false);
    final blockedWorld = blockedFixture.clearance();
    var blockage = "";
    try {
      materia.motion.robot.LazyCollisionLadder.select(rollProblem, blockedWorld, 3);
    } catch (error:Exception) {
      blockage = '$error';
    }
    check(blockage.contains("sample 0")
      && blockage.contains("offset-tool") && blockage.contains("blocking-post"),
      "impossible physical pinned start reports both blocking bodies and sample");
    final clearanceModel = RobotModel("closest-clearance");
    final fixedLink = clearanceModel.addLink(Link("fixed"));
    final movingLink = clearanceModel.addLink(Link("moving"));
    final slide = clearanceModel.addJoint(Joint("slide", JointType.Prismatic, fixedLink, movingLink));
    slide.axis = [1.0, 0.0, 0.0];
    slide.limits.lower = -2;
    slide.limits.upper = 2;
    final tip = clearanceModel.addFrame(Frame("tip", movingLink));
    final clearanceGroup = materia.robot.manipulation.KinematicGroup(clearanceModel, fixedLink.id, tip.id);
    function cube(x:Float):Array<Float> {
      final vertices:Array<Float> = [];
      for (dx in [-0.01, 0.01]) {
        for (y in [-0.01, 0.01]) {
          for (z in [-0.01, 0.01]) {
            vertices.push(x + dx);
            vertices.push(y);
            vertices.push(z);
          }
        }
      }
      return vertices;
    }
    final closestFixture = CollisionFixture(clearanceGroup, [0.0]);
    closestFixture.mechanism("tool", movingLink.id, cube(0), true);
    closestFixture.fixture("far", cube(1.5), true);
    closestFixture.fixture("near", cube(1), true);
    final world = closestFixture.clearance();
    final closest = world.closest([0.0]);
    check(closest != null, "closest clearance reports clear pairs");
    if (closest != null) {
      near(closest.distance, 0.98, "closest clearance measures the nearest hull gap", 1e-8);
      check(closest.a == "near" || closest.b == "near", "closest clearance retains the nearest body pair");
    }
    final moved = world.closest([0.5], true);
    if (moved != null) {
      near(moved.distance, 0.48, "closest clearance follows moving geometry", 1e-8);
      near(moved.required,
        CollisionClearance.CONTACT_MARGIN,
        "closest clearance retains contact margin",
        1e-12);
    }
    final sweepClosest = world.closestSweep([0.0], [1.2], false, 0.02);
    check(sweepClosest != null, "closest sweep reports a checked hull pair");
    if (sweepClosest != null) {
      near(sweepClosest.distance,
        0,
        "closest sweep finds an interior collision between clear endpoints",
        1e-8);
    }
    final clearSweep = world.closestSweep([0.0], [0.5]);
    if (clearSweep != null) near(clearSweep.distance, 0.48, "closest sweep aggregates clear route distances", 1e-8);
    throws(() -> world.closestSweep([0.0], [0.5], false, Math.POSITIVE_INFINITY),
      "closest sweep rejects an infinite sampling step");
    final displacement = world.displacementBounds([0.0], [0.002]);
    near(displacement[world.bodyIndex("tool")],
      0.002,
      "prismatic hull motion includes complete lowering neighborhood",
      1e-12);
    near(displacement[world.bodyIndex("near")], 0, "held hull has zero displacement", 1e-12);
    final certifiedCurve = JointPathSamples([0.0, 1.0], [[0.0], [0.5]], [[0.5], [0.5]], [[0.0], [0.0]]);
    final certificate = materia.motion.robot.JointCurveClearance(world,
      certifiedCurve,
      [for (_ in 0...certifiedCurve.jointCount) 1e-6],
      false);
    check(!certificate.covers(certifiedCurve, [for (_ in 0...certifiedCurve.jointCount) 1e-6]),
      "unchecked curve is not clearance evidence");
    check(certificate.check(), "Bernstein subdivision certifies the continuous quintic curve");
    check(certificate.covers(certifiedCurve, [for (_ in 0...certifiedCurve.jointCount) 1e-6]),
      "certificate covers exact curve and lowering budget");
    check(!certificate.covers(certifiedCurve, [for (_ in 0...certifiedCurve.jointCount) 2e-6]),
      "larger lowering error needs a fresh certificate");
    final realigned = JointPathSamples([0.0, 1.0 + 1e-13],
      certifiedCurve.q,
      certifiedCurve.qPrime,
      certifiedCurve.qDoublePrime);
    check(certificate.covers(realigned, [for (_ in 0...realigned.jointCount) 1e-6]),
      "coefficient bound covers floating-point grid realignment");
    certifiedCurve.q[1][0] = 1.2;
    check(!certificate.covers(certifiedCurve, [for (_ in 0...certifiedCurve.jointCount) 1e-6]),
      "mutating public curve arrays invalidates clearance evidence");
    final bowed = JointPathSamples([0.0, 1.0], [[0.0], [0.0]], [[4.0], [-4.0]], [[0.0], [0.0]]);
    check(world.violation(bowed.q[0]) == null && world.violation(bowed.q[1]) == null,
      "quintic interior collision fixture has clear endpoints");
    final bowedProof = materia.motion.robot.JointCurveClearance(world,
      bowed,
      [for (_ in 0...bowed.jointCount) 1e-6],
      false);
    check(!bowedProof.check() && bowedProof.failure != null,
      "continuous certificate catches collision missed by endpoint chord");
    final nearCurve = JointPathSamples([0.0, 1.0], [[0.9749995], [0.9749995]], [[0.0], [0.0]], [[0.0], [0.0]]);
    check(world.violation(nearCurve.q[0]) == null, "lowering-margin fixture is clear without inflation");
    check(!materia.motion.robot.JointCurveClearance(world,
      nearCurve, [for (_ in 0...nearCurve.jointCount) 1e-6], false).check(),
      "lowering hull displacement rejects an insufficient geometric margin");
    final coupledModel = RobotModel("coupled-clearance-bounds");
    final root = coupledModel.addLink(Link("root"));
    final turnLink = coupledModel.addLink(Link("turn-link"));
    final slideLink = coupledModel.addLink(Link("slide-link"));
    final followerLink = coupledModel.addLink(Link("follower-link"));
    final turn = coupledModel.addJoint(Joint("turn", JointType.Revolute, root, turnLink));
    turn.limits.lower = -3;
    turn.limits.upper = 3;
    turn.childFramePosition = [-0.2, 0, 0];
    final travel = coupledModel.addJoint(Joint("travel", JointType.Prismatic, turnLink, slideLink));
    travel.axis = [1, 0, 0];
    travel.limits.lower = -2;
    travel.limits.upper = 2;
    final follower = coupledModel.addJoint(Joint("follower", JointType.Revolute, slideLink, followerLink));
    follower.parentFramePosition = [0.3, 0, 0];
    coupledModel.addCoupling(JointCoupling("travel-drive", travel.id, follower.id, 12, 0.1));
    coupledModel.addCoupling(JointCoupling("turn-drive", turn.id, follower.id, -0.5, 0));
    final flange = coupledModel.addFrame(Frame("flange", followerLink));
    final work = coupledModel.addFrame(Frame("work",
      slideLink));
    final coupledGroup = materia.robot.manipulation.KinematicGroup(coupledModel, root.id, flange.id, work.id);
    final coupledFixture = CollisionFixture(coupledGroup, [0, 0]);
    coupledFixture.mechanism("coupled-tool", followerLink.id, cube(0.4), true);
    final coupledWorld = coupledFixture.clearance();
    final cachedEnvelope = coupledWorld.motionEnvelope([-2.01, -1.51], [2.01, 1.51]);
    for (i in 0...100) {
      final q = [Math.sin(i * 0.31) * 2, Math.cos(i * 0.17) * 1.5];
      final errors = [0.002, 0.001];
      final perturbed = [
        q[0] + errors[0] * (i % 2 == 0 ? 1 : -1),
        q[1] + errors[1] * (i % 3 == 0 ? 1 : -1)
      ];
      check(coupledWorld.auditDisplacement(q, perturbed, errors, cachedEnvelope) <= 1 + 1e-8,
        "fixed envelope bounds exact hull and moving-work TCP displacement");
      check(coupledWorld.auditDisplacement(q, perturbed, errors) <= 1 + 1e-8,
        "rotary, prismatic and multi-source follower hull motion stays inside CL-D5 bound");
      final exactTip = coupledGroup.tcpPose(perturbed);
      final initialTip = coupledGroup.tcpPose(q);
      final tipJacobian = coupledGroup.tcpJacobian(q);
      var remainderSquared = 0.0;
      for (axis in 0...3) {
        var residual = if (axis == 0) exactTip.translation().x - initialTip.translation().x else if (axis
          == 1) exactTip.translation().y - initialTip.translation().y else exactTip.translation().z
          - initialTip.translation().z;
        for (j in 0...q.length) residual -= tipJacobian[axis * q.length + j] * (perturbed[j] - q[j]);
        remainderSquared += residual * residual;
      }
      check(Math.sqrt(remainderSquared) <= cachedEnvelope.tcpLinearizationRemainder(errors) + 1e-12,
        "TCP Taylor remainder bounds affine followers and a moving work reference");
    }
    final screwModel = RobotModel("axial-screw-bound");
    final screwRoot = screwModel.addLink(Link("screw-root"));
    final carriage = screwModel.addLink(Link("carriage"));
    final shaft = screwModel.addLink(Link("shaft"));
    final shaftSlide = screwModel.addJoint(Joint("slide", JointType.Prismatic, screwRoot, carriage));
    shaftSlide.axis = [1, 0, 0];
    final shaftSpin = screwModel.addJoint(Joint("spin", JointType.Continuous, screwRoot, shaft));
    shaftSpin.axis = [0, 0, 1];
    screwModel.addCoupling(JointCoupling("screw-gain", shaftSlide.id, shaftSpin.id, 2000, 0));
    final screwFlange = screwModel.addFrame(Frame("flange", carriage));
    final screwGroup = materia.robot.manipulation.KinematicGroup(screwModel,
      screwRoot.id, screwFlange.id);
    final shaftCorners:Array<Float> = [];
    for (x in [-0.004, 0.004]) {
      for (y in [-0.004, 0.004]) {
        for (z in [-1.0, 1.0]) {
          shaftCorners.push(x);
          shaftCorners.push(y);
          shaftCorners.push(z);
        }
      }
    }
    final screwFixture = CollisionFixture(screwGroup, [0.0]);
    screwFixture.mechanism("long-shaft", shaft.id, shaftCorners);
    final screwWorld = screwFixture.clearance();
    final shaftEnvelope = screwWorld.motionEnvelope([-0.1], [0.1]);
    final shaftBound = shaftEnvelope.bounds([1e-6])[screwWorld.bodyIndex("long-shaft")];
    check(shaftBound > 0 && shaftBound < 0.000012, "axial shaft length does not inflate its rotational lever arm");
    for (i in 0...50) {
      check(screwWorld.auditDisplacement([0.09 * Math.sin(i)],
        [0.09 * Math.sin(i) + (i % 2 == 0 ? 1 : -1) * 1e-6],
        [1e-6],
        shaftEnvelope) <= 1 + 1e-8,
        "perpendicular shaft bound covers exact coupled hull movement");
    }
    // The per-call bound that trajectory proofs use applies the same lever rule.
    final pointBound = screwWorld.displacementBounds([0.0], [1e-6])[screwWorld.bodyIndex("long-shaft")];
    check(pointBound > 0 && pointBound < 0.000012,
      'per-call shaft bound uses the perpendicular lever ($pointBound m)');
    for (i in 0...50) {
      check(screwWorld.auditDisplacement([0.09 * Math.sin(i)],
        [0.09 * Math.sin(i) + (i % 2 == 0 ? 1 : -1) * 1e-6],
        [1e-6]) <= 1 + 1e-8,
        "per-call perpendicular shaft bound covers exact coupled hull movement");
    }
    final emptyWorld = CollisionFixture(clearanceGroup, [0.0]).clearance();
    check(emptyWorld.closest([0.0]) == null, "empty clearance world has no closest pair");
    function waypoint(x:Float, y:Float):PoseWaypoint return PoseWaypoint(Transform3(x, y, 0), 1e-6,
      1e-6);
    final line = PoseLine(waypoint(-1, 0), waypoint(0, 0), materia.motion.path.OrientationPolicy.Fixed, 0.1, 0.1);
    final arc = PoseArc(waypoint(0, 0),
      waypoint(Math.sqrt(0.5), 1 - Math.sqrt(0.5)),
      waypoint(1, 1),
      materia.motion.path.OrientationPolicy.Fixed,
      0.1);
    final joined = materia.motion.robot.PosePathRefinement(PosePath("task", [line, arc]));
    final knot = joined.at(line.length());
    near(knot.velocity[0], 1, "line/arc refinement retains the shared tangent", 1e-6);
    near(knot.acceleration[1], 1, "line/arc refinement selects outgoing curvature", 1e-4);
    near(knot.accelerationBefore[1], 0, "line/arc refinement retains incoming line curvature", 1e-6);
    final corner = PoseLine(waypoint(0, 0), waypoint(0, 1), materia.motion.path.OrientationPolicy.Fixed, 0.1, 0.1);
    final discontinuous = materia.motion.robot.PosePathRefinement(PosePath("task", [line, corner]));
    throws(() -> discontinuous.at(line.length()), "refinement rejects an unblended task-velocity corner");
    throws(() -> joined.at(-0.01), "refinement rejects distance before the authored path");
    final decimalPath = PosePath("task",
      [
        PoseLine(waypoint(0, 0), waypoint(0.1, 0), materia.motion.path.OrientationPolicy.Fixed, 0.1, 0.1),
        PoseLine(waypoint(0.1, 0), waypoint(0.1, 0.2), materia.motion.path.OrientationPolicy.Fixed, 0.1, 0.1)
      ]);
    final decimalEnd = materia.motion.robot.PosePathRefinement(decimalPath).at(decimalPath.length());
    near(decimalEnd.pose.y, 0.2, "refinement preserves an endpoint after accumulated decimal lengths", 1e-12);
    near(decimalEnd.velocity[1], 1, "endpoint roundoff retains final primitive derivatives", 1e-12);
    throws(() -> materia.motion.robot.PosePathRefinement(decimalPath).at(decimalPath.length() + 1e-6),
      "endpoint rounding does not admit an out-of-path request");
    for (count in 3...6) {
      final model = RobotModel('analytic-cartesian-$count');
      final base = model.addLink(Link("cartesian-base"));
      var parent = base;
      for (index in 0...count) {
        final child = model.addLink(Link('cartesian-link-$index'));
        final joint = model.addJoint(Joint('cartesian-joint-$index',
          index < 3 ? JointType.Prismatic : JointType.Revolute,
          parent,
          child));
        joint.axis = if (index < 3) [for (axis in 0...3)(if (axis == index) 1.0 else 0.0)] else if (index == 3) [
          0.0,
          0.0,
          1.0
        ] else [
          0.0,
          1.0,
          0.0
        ];
        if (index == 0) {
          final yaw = Quat.fromAxisAngle(Vec3(0, 0, 1), 0.37);
          joint.parentFrameRotation = [yaw.x, yaw.y, yaw.z, yaw.w];
        }
        joint.parentFramePosition = [0.03 * index, -0.02 * index, 0.04 * index];
        joint.limits.lower = index < 3 ? -2 : -2 * Math.PI;
        joint.limits.upper = index < 3 ? 2 : 2 * Math.PI;
        parent = child;
      }
      final cartesianFlange = model.addFrame(Frame("cartesian-flange", parent));
      cartesianFlange.position = [0.04, 0.02, 0.07];
      final tool = Transform3.from(Vec3(0.08, -0.03, 0.14), Quat.fromAxisAngle(Vec3(0, 1, 0), 0.4));
      final group = materia.robot.manipulation.KinematicGroup(model, base.id, cartesianFlange.id, null, tool);
      final analytic:materia.motion.robot.AnalyticIk = materia.motion.robot.CartesianAnalyticIk(group);
      final numeric = ManipulatorKinematics(group);
      final sampler = materia.motion.robot.CartesianCandidateSampler(group);
      if (count == 3) {
        final start = [0.0, 0.0, 0.0];
        final end = [0.02, 0.0, 0.0];
        final from = numeric.forward(start);
        final to = numeric.forward(end);
        final airPath = PosePath("task",
          [PoseLine(PoseWaypoint(from, 1e-6, 1e-6),
          PoseWaypoint(to, 1e-6, 1e-6),
          OrientationPolicy.Fixed,
          0.08,
          0.08)]);
        final speed = [0.01, 1.0, 1.0];
        final acceleration = [1.0, 1.0, 1.0];
        final mask = [false, false];
        final cap = materia.motion.kinematics.PathDriveLimits(acceleration, [0.08, 0.08], null, mask);
        mask[0] = true;
        check(!cap.fixedFeed[0], "air feed mask is copied into the path request");
        final airRequest = PathRequest([0.0, airPath.length()],
          [from, to],
          start,
          IkTolerance(1e-6, 1e-6),
          [1.0, 1.0, 1.0],
          speed,
          {maxCandidates: 32, freedoms: [OrientationPolicy.Fixed, OrientationPolicy.Fixed], drives: cap});
        final planner = materia.motion.robot.StructuredJointPathPlanner(group);
        final curve = planner.plan(airPath, airRequest);
        final timed = ToppraPathTiming().time(curve, PathTimingLimits(speed, acceleration, [0.08]));
        check(timed.trajectory.durationSeconds() >= 2.0, "air time law slows below its cap to obey actual joint speed");
        for (i in 0...21) {
          check(Math.abs(timed.trajectory.evaluate(timed.trajectory.durationSeconds() * i
            / 20).velocities[0]) <= 0.010001,
            "air slowdown retains the original physical velocity limit");
        }
        timed.releaseDistanceMap();
        timed.trajectory.dispose();
        final taskArc = PoseArc(PoseWaypoint(from, 0.0001, 0.001),
          PoseWaypoint(Transform3(from.x + 0.02 * Math.sqrt(0.5),
          from.y + 0.02 * (1 - Math.sqrt(0.5)),
          from.z,
          from.qx,
          from.qy,
          from.qz,
          from.qw),
          0.0001,
          0.001),
          PoseWaypoint(Transform3(from.x + 0.02, from.y + 0.02, from.z, from.qx, from.qy, from.qz,
          from.qw),
          0.0001,
          0.001),
          OrientationPolicy.Fixed,
          0.01);
        final taskArcPath = PosePath("task",
          [taskArc]);
        final taskArcDistances = [for (i in 0...21) taskArcPath.length() * i / 20];
        final taskArcRequest = PathRequest(taskArcDistances,
          [for (s in taskArcDistances) taskArcPath.poseAt(s)],
          start,
          IkTolerance(1e-6, 1e-6),
          [1.0, 1.0, 1.0],
          [1.0, 1.0, 1.0]);
        final taskArcCurve = planner.plan(taskArcPath,
          taskArcRequest);
        final taskArcProof = materia.motion.robot.JointCurveTask.prove(group,
          taskArcPath,
          taskArcCurve,
          [for (_ in 0...taskArcCurve.jointCount) 1e-6]);
        check(taskArcProof != null, "curved authored geometry has a continuous task certificate");
        final taskArcBound = taskArcProof ?? throw Exception("Missing curved task proof");
        for (span in 0...taskArcCurve.s.length - 1) {
          for (piece in 0...5) {
            final fraction = piece / 4.0;
            final taskArcQ = materia.motion.planner.JointPathPolynomial
              .at(materia.motion.planner.JointPathPolynomial.coefficients(taskArcCurve, span),
              fraction);
            final taskArcDistance = taskArcCurve.s[span] + fraction * (taskArcCurve.s[span + 1] - taskArcCurve.s[span]);
            check(materia.motion.path.PoseMath.distance(numeric.forward(taskArcQ),
              taskArcPath.poseAt(taskArcDistance)) <= taskArcBound.positionBound + 1e-10,
              "task bound includes exact interior arc curvature");
          }
        }
        final fixedRequest = PathRequest([0.0, airPath.length()],
          [from, to],
          start,
          IkTolerance(1e-6, 1e-6),
          [1.0, 1.0, 1.0],
          speed,
          {
            maxCandidates: 32,
            freedoms: [OrientationPolicy.Fixed, OrientationPolicy.Fixed],
            drives: materia.motion.kinematics.PathDriveLimits(acceleration, [0.08, 0.08])
          });
        throws(() -> planner.plan(airPath, fixedRequest),
          "a fixed process feed remains infeasible under the same physical limits");
      }
      final before = group.numericSolveCount();
      check(analytic.jointCount() == count, "Cartesian family keeps model DOF count");
      final marked = materia.robot.manipulation.KinematicGroup(model, base.id, cartesianFlange.id, null, tool,
        {externalAxes: ["cartesian-joint-0"]});
      check(marked.external[0], "Cartesian regression fixture marks a leading axis external");
      final markedQ = [for (i in 0...count) 0.2 * Math.sin(i + 0.3)];
      final markedTarget = ManipulatorKinematics(marked).forward(markedQ);
      final markedSampler = materia.motion.robot.CartesianCandidateSampler(marked);
      final markedCandidates = markedSampler.sample(markedTarget, markedQ, materia.motion.path.OrientationPolicy.Fixed);
      check(markedCandidates.length > 0, "complete Cartesian chain exports despite external markers");
      for (candidate in markedCandidates) {
        near(materia.motion.path.PoseMath.distance(ManipulatorKinematics(marked).forward(candidate.q), markedTarget),
          0,
          "marked Cartesian native candidates satisfy compiled FK",
          1e-7);
      }
      final markedRequest = PathRequest([0.0],
        [markedTarget],
        markedQ,
        IkTolerance(1e-6, 1e-6),
        [for (_ in markedQ) 0.5],
        [for (_ in markedQ) 1.0]);
      final markedProblem = materia.motion.robot.CandidateProblem(marked, markedRequest);
      check(markedProblem.externalJoints.length == 0 && markedProblem.samples[0].candidates.length == 1,
        "Cartesian task axes are solved geometrically rather than sampled independently");
      final refinedEnd = markedQ.copy();
      refinedEnd[0] += 0.02;
      final refineRequest = PathRequest([0.0, 0.04],
        [markedTarget, ManipulatorKinematics(marked).forward(refinedEnd)],
        markedQ,
        IkTolerance(1e-6, 1e-6),
        [for (_ in markedQ) 0.5],
        [for (_ in markedQ) 1.0]);
      final refineProblem = materia.motion.robot.CandidateProblem(marked, refineRequest);
      final route = materia.motion.robot.StructuredLadder.search(refineProblem);
      check(route.diagnostic == null, "Cartesian refinement has a complete selected route");
      final refiner = materia.motion.robot.AnalyticPathRefiner(marked, refineProblem, route);
      final delta = ManipulatorKinematics(marked).forward(refinedEnd);
      final velocity = [
        (delta.x - markedTarget.x) / 0.04,
        (delta.y - markedTarget.y) / 0.04,
        (delta.z - markedTarget.z) / 0.04,
        0.0,
        0.0,
        0.0
      ];
      final refined = refiner.refinePath([for (i in 0...11) 0.004 * i], distance -> {
        final q = markedQ.copy();
        q[0] += 0.5 * distance;
        return materia.motion.robot.AnalyticPathRefiner.RefinementTarget(ManipulatorKinematics(marked).forward(q),
          materia.motion.path.OrientationPolicy.Fixed,
          velocity,
          [for (_ in 0...6) 0.0]);
      });
      for (i in 0...11) {
        for (j in 0...count) {
          near(refined.q[i][j],
            markedQ[j] + (j == 0 ? 0.002 * i : 0),
            "Cartesian refinement preserves geometric task axes",
            1e-7);
          near(refined.qPrime[i][j], j == 0 ? 0.5 : 0, "Cartesian refinement solves task derivatives", 1e-7);
          near(refined.qDoublePrime[i][j], 0, "Cartesian straight refinement has zero curvature", 1e-6);
        }
      }
      final authoredLine = PoseLine(PoseWaypoint(markedTarget, 1e-6, 1e-6),
        PoseWaypoint(delta, 1e-6, 1e-6),
        materia.motion.path.OrientationPolicy.Fixed,
        0.1,
        0.1);
      final authoredPath = PosePath("task", [authoredLine]);
      final authoredRequest = PathRequest([0.0, authoredPath.length()],
        [markedTarget, delta],
        markedQ,
        IkTolerance(1e-6, 1e-6),
        [for (_ in markedQ) 0.5],
        [for (_ in markedQ) 1.0]);
      final authoredProblem = materia.motion.robot.CandidateProblem(marked, authoredRequest);
      final authoredRefiner = materia.motion.robot.AnalyticPathRefiner(marked,
        authoredProblem,
        materia.motion.robot.StructuredLadder.search(authoredProblem));
      final provider = materia.motion.robot.PosePathRefinement(authoredPath);
      final authoredSamples = authoredRefiner.refinePath([for (i in 0...11) authoredPath.length() * i / 10],
        provider.at);
      final taskProof = materia.motion.robot.JointCurveTask.prove(marked,
        authoredPath,
        authoredSamples,
        [for (_ in 0...authoredSamples.jointCount) 1e-8]);
      check(taskProof != null, "refined Cartesian line has a continuous task certificate");
      final certifiedTask = taskProof ?? throw Exception("Missing line task proof");
      for (span in 0...authoredSamples.s.length - 1) {
        for (piece in 0...5) {
          final at = piece / 4.0;
          final actualQ = materia.motion.planner.JointPathPolynomial
            .at(materia.motion.planner.JointPathPolynomial.coefficients(authoredSamples, span),
            at);
          final desiredPose = authoredPath.poseAt(authoredSamples.s[span]
            + at * (authoredSamples.s[span + 1] - authoredSamples.s[span]));
          check(materia.motion.path.PoseMath.distance(ManipulatorKinematics(marked).forward(actualQ),
            desiredPose) <= certifiedTask.positionBound + 1e-10,
            "continuous task bound covers exact interior FK");
        }
      }
      final badRates = [for (row in authoredSamples.qPrime) row.copy()];
      badRates[0][1] += 5;
      final badTaskCurve = JointPathSamples(authoredSamples.s,
        authoredSamples.q,
        badRates,
        authoredSamples.qDoublePrime,
        authoredSamples.qDoublePrimeBefore);
      check(materia.motion.robot.JointCurveTask.prove(marked,
        authoredPath,
        badTaskCurve,
        [for (_ in 0...badTaskCurve.jointCount) 1e-8]) == null,
        "matching endpoint IK does not certify an interior task excursion");
      check(materia.motion.robot.JointCurveTask.prove(marked,
        authoredPath,
        authoredSamples,
        [for (_ in 0...authoredSamples.jointCount) 0.001]) == null,
        "task certificate refuses a lowering reserve larger than the task tolerance");
      final plannedDistances = [for (i in 0...11) authoredPath.length() * i / 10];
      final plannedRequest = PathRequest(plannedDistances,
        [for (s in plannedDistances) authoredPath.poseAt(s)],
        markedQ,
        IkTolerance(1e-6, 1e-6),
        [for (_ in markedQ) 0.5],
        [for (_ in markedQ) 1.0]);
      final planner:materia.motion.robot.JointPathPlanner = materia.motion.robot.StructuredJointPathPlanner(marked);
      final plannedSamples = planner.plan(authoredPath, plannedRequest);
      for (i in 0...11) {
        for (j in 0...count) {
          near(plannedSamples.q[i][j], authoredSamples.q[i][j], "joint planner composes selection and refinement",
            1e-7);
          near(plannedSamples.qPrime[i][j],
            authoredSamples.qPrime[i][j],
            "joint planner returns timing-ready derivatives",
            1e-7);
        }
      }
      for (i in 0...11) {
        for (j in 0...count) {
          near(authoredSamples.q[i][j],
            markedQ[j] + (j == 0 ? 0.002 * i : 0),
            "authored pose path drives analytic refinement",
            1e-7);
          near(authoredSamples.qPrime[i][j], j == 0 ? 1.0 : 0, "authored primitive supplies task rates", 1e-6);
        }
      }
      final plannerSolver = ManipulatorKinematics(marked);
      final ignoredRotation = Quat.fromAxisAngle(Vec3(1, 2, 3).normalized(), 0.73);
      function freeWaypoint(p:Transform3):PoseWaypoint return PoseWaypoint(Transform3(p.x,
        p.y, p.z, ignoredRotation.x,
        ignoredRotation.y, ignoredRotation.z, ignoredRotation.w),
        1e-6,
        1e-6);
      final freeCartesianPath = PosePath("task",
        [PoseLine(freeWaypoint(authoredPath.poseAt(0)),
        freeWaypoint(authoredPath.poseAt(authoredPath.length())),
        OrientationPolicy.Free,
        0.1,
        0.1)]);
      final freeCartesianDistances = [0.0, freeCartesianPath.length()];
      final freeCartesianCurve = planner.plan(freeCartesianPath,
        PathRequest(freeCartesianDistances,
        [for (s in freeCartesianDistances) freeCartesianPath.poseAt(s)],
        markedQ,
        IkTolerance(1e-6, 1e-6),
        [for (_ in markedQ) 0.5],
        [for (_ in markedQ) 1.0],
        {maxCandidates: 32, freedoms: [OrientationPolicy.Free, OrientationPolicy.Free]}));
      for (i in 0...2) {
        near(materia.motion.path.PoseMath.distance(plannerSolver.forward(freeCartesianCurve.q[i]),
          freeCartesianPath.poseAt(freeCartesianDistances[i])),
          0,
          "Cartesian full-free travel ignores unreachable authored rotation",
          1e-6);
        for (j in 3...count) {
          near(freeCartesianCurve.q[i][j],
            markedQ[j],
            "Cartesian free travel retains the nearest seeded rotary configuration",
            1e-6);
        }
      }
      final plannerLimits = ValidationLimits(count, Int64.ofInt(1), Int64.ofInt(0));
      final plannerCompiler = ProgramCompiler(plannerSolver,
        plannerLimits,
        "task",
        {
          maxVelocity: [for (_ in markedQ) 1.0],
          maxAcceleration: [for (_ in markedQ) 2.0],
          maxJerk: [for (_ in markedQ) 20.0],
          jerkProvenance: [for (_ in markedQ) "KinematicsTests explicit scenario jerk input"],
          startTolerances: StartTolerances.uniform(count, 0.02, 0.02, 0.02)
        },
        {
          cartesianResolution: 0.01,
          maxJointJump: 0.5,
          positionTolerance: 0.005,
          orientationTolerance: 0.02,
          jointPathPlanner: materia.motion.robot.StructuredJointPathPlanner(marked)
        });
      final plannerProgram = MotionProgram([MotionOp.MoveL(delta, "task", 0.1, Blend.ExactStop)]);
      final compiledPlanner = plannerCompiler.compile(plannerProgram, markedQ, Int64.ofInt(910));
      check(compiledPlanner.blocks[0].plans.length == 1, "compiler consumes structured timing-ready joint path");
      compiledPlanner.dispose();
      final workerCompiler = plannerCompiler.forWorker();
      check(workerCompiler.jointPathPlanner != plannerCompiler.jointPathPlanner,
        "worker compiler rebuilds its structured planner");
      final workerPlan = workerCompiler.compile(plannerProgram, markedQ, Int64.ofInt(911));
      check(workerPlan.blocks[0].plans.length == 1, "worker compiler plans with independent analytic kinematics");
      workerPlan.dispose();
      if (count > 3) {
        final opposite = markedQ.copy();
        opposite[3] += Math.PI;
        final oppositePose = ManipulatorKinematics(marked).forward(opposite);
        final centreX = (markedTarget.x + oppositePose.x) / 2;
        final centreY = (markedTarget.y + oppositePose.y) / 2;
        final rotaryEnd = markedQ.copy();
        rotaryEnd[3] += 0.5 * 0.04 + 0.2 * 0.04 * 0.04;
        final rotaryRequest = PathRequest([0.0, 0.04],
          [markedTarget, ManipulatorKinematics(marked).forward(rotaryEnd)],
          markedQ,
          IkTolerance(1e-6, 1e-6),
          [for (_ in markedQ) 0.5],
          [for (_ in markedQ) 1.0]);
        final rotaryProblem = materia.motion.robot.CandidateProblem(marked, rotaryRequest);
        final rotaryRoute = materia.motion.robot.StructuredLadder.search(rotaryProblem);
        check(rotaryRoute.diagnostic == null, "Cartesian rotary refinement has a connected route");
        final rotaryRefiner = materia.motion.robot.AnalyticPathRefiner(marked, rotaryProblem, rotaryRoute);
        final rotaryPath = rotaryRefiner.refinePath([for (i in 0...11) 0.004 * i], distance -> {
          final q = markedQ.copy();
          q[3] += 0.5 * distance + 0.2 * distance * distance;
          final p = ManipulatorKinematics(marked).forward(q), rate = 0.5 + 0.4 * distance;
          final x = p.x - centreX, y = p.y - centreY;
          return materia.motion.robot.AnalyticPathRefiner.RefinementTarget(p,
            materia.motion.path.OrientationPolicy.Fixed,
            [-rate * y, rate * x, 0.0, 0.0, 0.0, rate],
            [-rate * rate * x - 0.4 * y, -rate * rate * y + 0.4 * x, 0.0, 0.0, 0.0, 0.4]);
        });
        for (i in 0...11) {
          for (j in 0...count) {
            final distance = rotaryPath.s[i];
            near(rotaryPath.q[i][j],
              markedQ[j] + (j == 3 ? 0.5 * distance + 0.2 * distance * distance : 0),
              "Cartesian rotary refinement preserves the offset-tool curve",
              1e-7);
            near(rotaryPath.qPrime[i][j],
              j == 3 ? 0.5 + 0.4 * distance : 0,
              "Cartesian rotary differential velocity",
              1e-7);
            near(rotaryPath.qDoublePrime[i][j], j == 3 ? 0.4 : 0, "Cartesian rotary differential curvature", 1e-6);
          }
        }
      }
      for (sample in 0...40) {
        final q = [for (joint in 0...count) 1.4 * Math.sin((sample + 1) * (joint + 1) * 1.618)];
        final target = numeric.forward(q);
        final axis = group.tcpPose(q).transformVectorVec(Vec3(0, 0, 1)).toArray();
        for (policy in [
          materia.motion.path.OrientationPolicy.Fixed,
          materia.motion.path.OrientationPolicy.FreeAboutTool,
          materia.motion.path.OrientationPolicy.Cone(materia.motion.path.Direction3.of(axis), 0.1)
        ]) {
          final candidates = sampler.sample(target, q, policy, 4, 1, 4);
          var found = false;
          for (candidate in candidates) {
            var same = true;
            for (joint in 0...count) {
              if (Math.abs(candidate.q[joint] - q[joint]) > 1e-6) same = false;
            }
            found = found || same;
            final actual = numeric.forward(candidate.q);
            near(materia.motion.path.PoseMath.distance(actual, target),
              0,
              "combined native Cartesian sampler task position",
              1e-7);
            near(materia.motion.robot.ToolFreedom.orientationError(actual, target, policy),
              0,
              "combined native Cartesian sampler freedom",
              1e-7);
            check(candidate.wraps.length == count && candidate.external.length == 0,
              "native candidate retains wrap coordinates");
          }
          check(found, "combined native Cartesian sampler retains original legal configuration");
        }
        check(group.numericSolveCount() == before, "combined Cartesian sampling uses no numeric IK");
        near(materia.motion.path.PoseMath.distance(analytic.forward(q), target), 0, "Cartesian model-derived FK", 1e-7);
        for (freedom in [
          materia.motion.path.OrientationPolicy.Fixed,
          materia.motion.path.OrientationPolicy.FreeAboutTool
        ]) {
          final answers = analytic.branches(target, q, freedom);
          var original = false;
          check(answers.length > 0, "Cartesian analytic inverse returns a legal branch");
          for (answer in answers) {
            var same = true;
            for (joint in 0...count) {
              same = same && Math.abs(answer.q[joint] - q[joint]) < 1e-6;
              final bounds = group.group.limitsOf(joint);
              check(answer.q[joint] >= bounds.lower - 1e-9 && answer.q[joint] <= bounds.upper + 1e-9,
                "Every Cartesian periodic lift respects compiled limits");
            }
            original = original || same;
            final actual = numeric.forward(answer.q);
            near(materia.motion.path.PoseMath.distance(actual, target), 0, "Cartesian branch preserves TCP position",
              1e-7);
            near(materia.motion.robot.ToolFreedom.orientationError(actual, target, freedom),
              0,
              "Cartesian branch preserves permitted orientation",
              1e-7);
          }
          check(original, "Cartesian analytic branches contain original model configuration");
        }
      }
    }
  }
}
