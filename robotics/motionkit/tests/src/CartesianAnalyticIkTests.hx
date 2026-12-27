import RobotKitRuntime;
import motionkit.MotionOptions;
import motionkit.event.ChannelKind;
import motionkit.event.EventValue;
import motionkit.event.PathEvent;
import motionkit.kinematics.IkTolerance;
import motionkit.kinematics.PathRequest;
import motionkit.path.OrientationPolicy;
import motionkit.path.PoseArc;
import motionkit.path.PoseLine;
import motionkit.path.PosePath;
import motionkit.path.PoseWaypoint;
import motionkit.planner.JointPathSamples;
import motionkit.planner.PathTimingLimits;
import motionkit.planner.ToppraPathTiming;
import motionkit.program.Blend;
import motionkit.program.MotionOp;
import motionkit.program.MotionProgram;
import motionkit.program.MoveTarget;
import motionkit.robot.ManipulatorKinematics;
import motionkit.robot.ProgramCompiler;
import motionkit.robot.StartTolerances;
import motionkit.testing.MotionKitTestSupport;
import motionkit.trajectory.Trajectory;
import motionkit.trajectory.ValidationLimits;
import robotkit.collision.CollisionClearance;
import robotkit.core.JointTarget;
import robotkit.execution.ProcessEventValue;
import robotkit.model.Frame;
import robotkit.model.Joint;
import robotkit.model.JointCoupling;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.testing.CollisionFixture;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;

/** The closed-form inverse of Cartesian machines. */
class CartesianAnalyticIkTests extends MotionKitTestSupport {
  public function new() {
    super();
  }

  public function testCartesianAnalyticIk():Void {
    var rollModel = new RobotModel("physical-roll-reroute");
    var rollBase = rollModel.addLink(new Link("base")), rollParent = rollBase;
    for (j in 0...4) {
      var child = rollModel.addLink(new Link('roll-link-$j'));
      var joint = rollModel.addJoint(new Joint('roll-joint-$j',
        j < 3 ? JointType.Prismatic : JointType.Revolute,
        rollParent,
        child));
      joint.axis = j < 3 ? [for (k in 0...3) k == j ? 1.0 : 0.0] : [0.0, 0.0, 1.0];
      joint.limits.lower = j < 3 ? -1 : -Math.PI;
      joint.limits.upper = j < 3 ? 1 : Math.PI;
      rollParent = child;
    }
    var rollTip = rollModel.addFrame(new Frame("tip", rollParent));
    var rollGroup = new robotkit.manipulation.KinematicGroup(rollModel, rollBase.id, rollTip.id);
    var rollStart = [0.0, 0.0, 0.0, 0.0], rollEnd = [0.2, 0.0, 0.0, 0.0];
    var rollSolver = new ManipulatorKinematics(rollGroup);
    var rollRequest = new PathRequest([0.0, 0.2],
      [rollSolver.forward(rollStart), rollSolver.forward(rollEnd)],
      rollStart,
      new IkTolerance(1e-6, 1e-6),
      [1.0, 1.0, 1.0, 2.0],
      [1.0, 1.0, 1.0, 1.0],
      32,
      [motionkit.path.OrientationPolicy.FreeAboutTool, motionkit.path.OrientationPolicy.FreeAboutTool]);
    var rollProblem = new motionkit.robot.CandidateProblem(rollGroup,
      rollRequest,
      new motionkit.robot.CandidateProblem.CandidateSamplingOptions(4, 1, 1));
    var partitionProblem = new motionkit.robot.CandidateProblem(rollGroup,
      new PathRequest(rollRequest.distances,
      rollRequest.poses,
      rollStart,
      rollRequest.tolerance,
      [1.0, 1.0, 1.0, 0.1],
      rollRequest.velocity,
      32,
      rollRequest.freedoms),
      new motionkit.robot.CandidateProblem.CandidateSamplingOptions(4, 1, 1, false));
    // Small joint drift crosses a bin boundary near zero without separating
    // its physical component. Packet partitioning must match the full graph.
    for (candidate in partitionProblem.samples[1].candidates) candidate.q[3] -= 0.01;
    var partitionCost = (sample:Int,
      candidate:motionkit.robot.CartesianCandidateSampler.LatticeCandidate) -> 10
      * Math.pow(candidate.q[3] - Math.PI / 2,
      2);
    var completeRoute = motionkit.robot.StructuredLadder.search(partitionProblem, null, 0, partitionCost);
    var packetBudget = motionkit.robot.StructuredLadder.packetCandidateBytes(partitionProblem) * 4;
    var componentRoute = motionkit.robot.StructuredLadder.search(partitionProblem,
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
    var removedEdge = new motionkit.robot.StructuredLadder.BlockedLadderEdge(1,
      partitionProblem.samples[0].candidates.indexOf(completeRoute.candidates[0]),
      partitionProblem.samples[1].candidates.indexOf(completeRoute.candidates[1]));
    var fullFiltered = motionkit.robot.StructuredLadder.search(partitionProblem,
      null,
      0,
      partitionCost,
      null,
      [removedEdge]);
    var componentFiltered = motionkit.robot.StructuredLadder.search(partitionProblem,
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
    throws(() -> motionkit.robot.StructuredLadder.search(partitionProblem,
      null,
      0,
      null,
      null,
      null,
      motionkit.robot.StructuredLadder.packetCandidateBytes(partitionProblem)),
      "connected components exceeding a packet are diagnosed without pruning states");
    // Abstract ladder coordinates outside the integer-bin range retain the
    // exhaustive typed-sort fallback; no physical model solve is involved.
    for (layer in partitionProblem.samples) {
      for (candidate in layer.candidates) candidate.q[0] += 3e9;
    }
    partitionProblem.request.startQ[0] += 3e9;
    var wideFull = motionkit.robot.StructuredLadder.search(partitionProblem, null, 0, partitionCost);
    var widePackets = motionkit.robot.StructuredLadder.search(partitionProblem,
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
      var vertices:Array<Float> = [];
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
    var rollFixture = new CollisionFixture(rollGroup, rollStart);
    rollFixture.mechanism("offset-tool", rollParent.id, rollHull(0.1), true);
    rollFixture.fixture("post", rollHull(0.3), false);
    var rollWorld = rollFixture.clearance();
    var marginFixture = new CollisionFixture(rollGroup, rollStart, 0.01, 0.001);
    marginFixture.mechanism("offset-tool", rollParent.id, rollHull(0.1), true);
    marginFixture.fixture("contact-work", rollHull(0.124), true);
    var marginWorld = marginFixture.clearance();
    check(marginWorld.violation(rollStart, false) != null && marginWorld.violation(rollStart, true) == null,
      "contact policy fixture distinguishes air from contact clearance");
    var policyFrom = [0.0, -0.04, 0.0, 0.0], policyTo = [0.0, 0.04, 0.0, 0.0];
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
    var mixedTrajectory = Trajectory.fromSegments([{
      timeFromStartNs: Int64.ofInt(0),
      durationNs: Trajectory.nanoseconds(1.0),
      coefficients: [[0.0, 0.0, 0.0], [-0.04, 0.08, 0.0], [0.0, 0.0, 0.0], [0.0, 0.0, 0.0]]
    }]);
    var mixedPlanner = new motionkit.robot.StructuredJointPathPlanner(rollGroup,
      null,
      null,
      marginWorld,
      8,
      false,
      null,
      null,
      null,
      0,
      null,
      p -> Math.abs(p.y) < 0.035);
    check(mixedPlanner.checkMotion(mixedTrajectory) == null,
      "final timed trajectory uses the pose-dependent contact margin");
    var mixedWorker = mixedPlanner.withSolver(rollSolver.fork());
    check(mixedWorker.checkMotion(mixedTrajectory) == null, "worker planner retains contact geometry policy");
    var airInteriorPlanner = new motionkit.robot.StructuredJointPathPlanner(rollGroup,
      null,
      null,
      marginWorld,
      8,
      true,
      null,
      null,
      null,
      0,
      null,
      p -> Math.abs(p.y) > 0.035);
    check(airInteriorPlanner.checkMotion(mixedTrajectory) != null,
      "final timed checks enforce air margins inside mixed-contact motion");
    var mixedPath = new PosePath("task",
      [new PoseLine(new PoseWaypoint(rollSolver.forward(policyFrom), 1e-6, 1e-6),
      new PoseWaypoint(rollSolver.forward(policyTo), 1e-6, 1e-6),
      OrientationPolicy.Fixed,
      0.1,
      0.1)]);
    var mixedDistances = [for (i in 0...5) mixedPath.length() * i / 4];
    var mixedRequest = new PathRequest(mixedDistances,
      [for (s in mixedDistances) mixedPath.poseAt(s)],
      policyFrom,
      new IkTolerance(1e-6, 1e-6),
      [1.0, 1.0, 1.0, 1.0],
      [1.0, 1.0, 1.0, 1.0],
      32,
      [for (_ in mixedDistances) OrientationPolicy.Fixed]);
    var mixedSections = [
      new PosePath("task",
        [new PoseLine(new PoseWaypoint(rollSolver.forward(policyFrom), 1e-6, 1e-6),
        new PoseWaypoint(rollSolver.forward(rollStart), 1e-6, 1e-6),
        OrientationPolicy.Fixed,
        0.1,
        0.1)]),
      new PosePath("task",
        [new PoseLine(new PoseWaypoint(rollSolver.forward(rollStart), 1e-6, 1e-6),
        new PoseWaypoint(rollSolver.forward(policyTo), 1e-6, 1e-6),
        OrientationPolicy.Fixed,
        0.1,
        0.1)])
    ];
    var joinedCurves = mixedPlanner.planSections(mixedSections, mixedRequest);
    check(joinedCurves.length == 2 && joinedCurves[0].s[0] == 0 && joinedCurves[1].s[0] == 0,
      "whole-route selection returns locally timed section curves");
    for (j in 0...4) {
      near(joinedCurves[0].q[2][j],
        joinedCurves[1].q[0][j],
        "whole-route sections retain a shared selected configuration",
        1e-9);
    }
    throws(() -> mixedPlanner.planSections(mixedSections,
      new PathRequest([0.0, 0.08],
      [rollSolver.forward(policyFrom), rollSolver.forward(policyTo)],
      policyFrom,
      new IkTolerance(1e-6, 1e-6),
      [1.0, 1.0, 1.0, 1.0],
      [1.0, 1.0, 1.0, 1.0],
      32,
      [OrientationPolicy.Fixed, OrientationPolicy.Fixed])),
      "whole-route planning requires sampled timing stops");
    var reselections = [0];
    var reuseChecks = new motionkit.robot.StructuredJointPathPlanner(rollGroup, null, null, marginWorld, 8, false, (_,
      candidate) -> {
        reselections[0]++;
        return 0.0;
      }, null, null, 0, null, p -> Math.abs(p.y) < 0.035);
    var retained = new motionkit.robot.SelectedJointPathPlanner(rollSolver, reuseChecks, mixedSections, joinedCurves);
    var retainedRequest = new PathRequest(joinedCurves[0].s,
      [for (distance in joinedCurves[0].s) mixedSections[0].poseAt(distance)],
      joinedCurves[0].q[0],
      new IkTolerance(1e-6, 1e-6),
      [1.0, 1.0, 1.0, 1.0],
      [1.0, 1.0, 1.0, 1.0],
      32,
      [for (_ in joinedCurves[0].s) OrientationPolicy.Fixed]);
    var retainedCurve = retained.plan(mixedSections[0], retainedRequest, true);
    near(retainedCurve.q[1][1], joinedCurves[0].q[1][1], "retained execution uses selected physical joints", 0);
    retainedCurve.q[1][1] += 0.01;
    near(retained.plan(mixedSections[0], retainedRequest, true).q[1][1],
      joinedCurves[0].q[1][1],
      "returned curve mutation cannot change retained selection",
      0);
    throws(() -> retained.plan(mixedSections[0], retainedRequest, false),
      "retained execution cannot request a new free start");
    var changedStart = retainedRequest.startQ.copy();
    changedStart[0] += 0.01;
    throws(() -> retained.plan(mixedSections[0],
      new PathRequest(retainedRequest.distances,
      retainedRequest.poses,
      changedStart,
      retainedRequest.tolerance,
      retainedRequest.maxJump,
      retainedRequest.velocity,
      32,
      retainedRequest.freedoms)),
      "retained selection rejects a changed execution start");
    var changedGrid = retainedRequest.distances.copy();
    changedGrid[1] += 0.001;
    throws(() -> retained.plan(mixedSections[0],
      new PathRequest(changedGrid,
      retainedRequest.poses,
      retainedRequest.startQ,
      retainedRequest.tolerance,
      retainedRequest.maxJump,
      retainedRequest.velocity,
      32,
      retainedRequest.freedoms)),
      "retained selection rejects a changed sampling grid");
    var retainedCompiler = new ProgramCompiler(rollSolver,
      new ValidationLimits(4, Int64.ofInt(1), Int64.ofInt(0)),
      "task",
      [1.0, 1.0, 1.0, 1.0],
      [2.0, 2.0, 2.0, 2.0],
      [20.0, 20.0, 20.0, 20.0],
      [for (_ in 0...4) "KinematicsTests explicit scenario jerk input"],
      StartTolerances.uniform(4, 0.01, 0.01, 0.01),
      null,
      0.02,
      1.0,
      1e-4,
      1e-4,
      null,
      retained);
    var retainedProgram = new MotionProgram([for (path in mixedSections) MotionOp.FollowPath(path, "task", 0.1, [])]);
    for (worker in [false, true]) {
      var execution = (worker ? retainedCompiler.forWorker() : retainedCompiler).compile(retainedProgram,
        policyFrom,
        Int64.ofInt(939));
      defer execution.dispose();
      var selectedPlans = [for (block in execution.blocks) for (plan in block.plans) plan];
      check(selectedPlans.length == 2, "selected process sections compile into separately stopped paths");
      for (section in 0...2) {
        var trajectory = selectedPlans[section];
        var from = trajectory.evaluate(0), to = trajectory.evaluate(trajectory.durationSeconds);
        for (j in 0...4) {
          near(from.positions[j], joinedCurves[section].q[0][j], "execution retains selected section start", 1e-8);
          near(to.positions[j], joinedCurves[section].q[2][j], "execution retains selected section end", 1e-8);
          near(from.velocities[j], 0, "retained section starts stopped", 1e-7);
          near(to.velocities[j], 0, "retained section ends stopped", 1e-7);
        }
      }
    }
    check(reselections[0] == 0, "main and worker execution reuse curves without candidate reselection");
    var farthestSample = [-1];
    var cornerPlanner = new motionkit.robot.StructuredJointPathPlanner(rollGroup, null, null, null, 8, false, (sample,
      candidate) -> {
        farthestSample[0] = Math.max(farthestSample[0],
          sample).toInt();
        return 0.0;
      });
    var cornerPath = new PosePath("task",
      [
        mixedSections[0].primitives[0],
        new PoseLine(new PoseWaypoint(rollSolver.forward(rollStart), 1e-6, 1e-6),
          new PoseWaypoint(rollSolver.forward([0.04, 0.0, 0.0, 0.0]), 1e-6, 1e-6),
          OrientationPolicy.Fixed,
          0.1,
          0.1)
      ]);
    var cornerCompiler = new ProgramCompiler(rollSolver,
      new ValidationLimits(4, Int64.ofInt(1), Int64.ofInt(0)),
      "task",
      [1.0, 1.0, 1.0, 1.0],
      [2.0, 2.0, 2.0, 2.0],
      [20.0, 20.0, 20.0, 20.0],
      [for (_ in 0...4) "KinematicsTests explicit scenario jerk input"],
      StartTolerances.uniform(4, 0.01, 0.01, 0.01),
      null,
      0.01,
      1.0,
      1e-4,
      1e-4,
      null,
      cornerPlanner);
    var cornerProgram = new MotionProgram([MotionOp.FollowPath(cornerPath,
      "task",
      0.1,
      [
        new PathEvent(0.04, "corner-marker", motionkit.event.EventValue.Digital(true)),
        new PathEvent(0.08, "end-marker", motionkit.event.EventValue.Digital(true))
      ])]);
    var cornerCompiled = cornerCompiler.compile(cornerProgram, policyFrom, Int64.ofInt(940));
    {
      defer cornerCompiled.dispose();
      check(cornerCompiled.blocks[0].plans.length == 2, "global selection retains two sharp-corner timing stops");
      check(farthestSample[0] == 8, "compiler costs all sections on one global ladder sample index");
      var beforeCorner = cornerCompiled.blocks[0].plans[0], afterCorner = cornerCompiled.blocks[0].plans[1];
      check(beforeCorner.events.length == 0 && afterCorner.events.length == 2
        && afterCorner.events[0].channel == "corner-marker" && afterCorner.events[1].channel == "end-marker",
        "global corner distance events retain outgoing section ownership");
      var arrival = beforeCorner.evaluate(beforeCorner.durationSeconds), departure = afterCorner.evaluate(0);
      for (j in 0...4) {
        near(arrival.positions[j], departure.positions[j], "global corner plans share physical joints", 1e-8);
        near(arrival.velocities[j], 0, "global corner stops arriving motion", 1e-7);
        near(departure.velocities[j], 0, "global corner starts departing motion from rest", 1e-7);
      }
    }
    farthestSample[0] = -1;
    var cornerWorkerPlan = cornerCompiler.forWorker().compile(cornerProgram, policyFrom, Int64.ofInt(942));
    {
      defer cornerWorkerPlan.dispose();
      check(cornerWorkerPlan.blocks[0].plans.length == 2 && farthestSample[0] == 8,
        "worker compiler uses the same whole-route selection and timing stops");
    }
    var mixedCurve = mixedPlanner.plan(mixedPath, mixedRequest);
    check(mixedCurve.q.length == 5, "lazy route and refinement accept mixed air/contact margins");
    throws(() -> airInteriorPlanner.plan(mixedPath, mixedRequest),
      "lazy route rejects a contact configuration designated as air");
    mixedTrajectory.dispose();
    var excursion = Trajectory.fromSegments([{
      timeFromStartNs: Int64.ofInt(0),
      durationNs: Trajectory.nanoseconds(1.0),
      coefficients: [[0.0, 0.8, -0.8], [0.0, 0.0, 0.0], [0.0, 0.0, 0.0], [0.0, 0.0, 0.0]]
    }]);
    check(rollWorld.sweep(excursion.evaluate(0.0).positions, excursion.evaluate(1.0).positions) == null,
      "straight entry endpoints miss a curved trajectory's obstacle");
    var excursionFailure = motionkit.robot.TrajectoryClearance.violation(rollWorld, excursion);
    check(excursionFailure != null && (excursionFailure.a == "post" || excursionFailure.b == "post"),
      "generated trajectory clearance detects the physical mid-motion obstacle");
    excursion.dispose();
    var entryCurrent = [0.0, -0.1, 0.0, 0.0];
    var entryFixture = new CollisionFixture(rollGroup, entryCurrent);
    entryFixture.mechanism("offset-tool", rollParent.id, rollHull(0.1), true);
    entryFixture.fixture("entry-post", rollHull(0.2), false);
    var entryWorld = entryFixture.clearance();
    var entryPath = new PosePath("task",
      [new PoseLine(new PoseWaypoint(new Transform3(0.2, 0.1, 0.0), 1e-6, 1e-6),
      new PoseWaypoint(new Transform3(0.21, 0.1, 0.0), 1e-6, 1e-6),
      OrientationPolicy.FreeAboutTool,
      0.1,
      0.1)]);
    var physicalEntryPlanner = new motionkit.robot.StructuredJointPathPlanner(rollGroup,
      new motionkit.robot.CandidateProblem.CandidateSamplingOptions(4, 1, 1, false),
      null,
      entryWorld,
      4,
      false,
      null,
      entryCurrent);
    var physicalEntryCompiler = new ProgramCompiler(rollSolver,
      new ValidationLimits(4, Int64.ofInt(1), Int64.ofInt(0)),
      "task",
      [1.0, 1.0, 1.0, 1.0],
      [2.0, 2.0, 2.0, 2.0],
      [20.0, 20.0, 20.0, 20.0],
      [for (_ in 0...4) "KinematicsTests explicit scenario jerk input"],
      StartTolerances.uniform(4, 0.01, 0.01, 0.01),
      null,
      0.005,
      2.0,
      0.001,
      0.001,
      null,
      physicalEntryPlanner);
    var rejectedEntry = Trajectory.generateStateToState(entryCurrent,
      [0.0, 0.0, 0.0, 0.0],
      [0.0, 0.0, 0.0, 0.0],
      [0.2, 0.1, 0.0, 0.0],
      [1.0, 1.0, 1.0, 1.0],
      [2.0, 2.0, 2.0, 2.0],
      [20.0, 20.0, 20.0, 20.0]);
    check(physicalEntryPlanner.checkMotion(rejectedEntry) != null, "cheapest generated entry is physically blocked");
    rejectedEntry.dispose();
    var physicalEntryPlan =
      physicalEntryCompiler.compile(new MotionProgram([MotionOp.FollowPath(entryPath, "task", 0.1, [])]),
      entryCurrent,
      Int64.ofInt(950));
    check(physicalEntryPlan.blocks[0].plans.length == 3
      && Math.abs(physicalEntryPlan.blocks[0].plans[1].evaluate(0.0).positions[3]) > 1.0,
      "compiler retries a blocked generated entry with a clear rolled start");
    var acceptedEntry = physicalEntryPlan.blocks[0].plans[0];
    for (i in 0...101) {
      check(entryWorld.violation(acceptedEntry.evaluate(acceptedEntry.durationSeconds * i / 100.0).positions) == null,
        "emitted alternative entry remains clear of the physical post");
    }
    var acceptedExit = physicalEntryPlan.blocks[0].plans[2];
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
    var unobstructed = motionkit.robot.StructuredLadder.search(rollProblem);
    check(rollWorld.violation(unobstructed.candidates[1].q) != null, "physical post blocks the cheapest roll route");
    var avoided = motionkit.robot.LazyCollisionLadder.select(rollProblem, rollWorld, 3);
    check(avoided.diagnostic == null && Math.abs(avoided.candidates[1].q[3]) > 1,
      "physical obstacle forces a native tool-roll change within the round budget");
    check(rollWorld.sweep(avoided.candidates[0].q, avoided.candidates[1].q) == null,
      "physical rerouted roll transition has no sampled clearance violation");
    near(motionkit.path.PoseMath.distance(rollSolver.forward(avoided.candidates[1].q), rollRequest.poses[1]),
      0,
      "physical roll rerouting retains the TCP position",
      1e-8);
    check(avoided.closestClearance != null, "physical reroute returns its closest sampled clearance");
    if (avoided.closestClearance != null) {
      check(avoided.closestClearance.distance >= avoided.closestClearance.required,
        "physical reroute clearance exceeds the required margin");
    }
    var rollPath = new PosePath("task",
      [new PoseLine(new PoseWaypoint(rollRequest.poses[0], 1e-6, 1e-6),
      new PoseWaypoint(rollRequest.poses[1], 1e-6, 1e-6),
      motionkit.path.OrientationPolicy.FreeAboutTool,
      0.1,
      0.1)]);
    var plannerWeights = [0.1, 0.1, 0.1, 1.0];
    var physicalPlanner = new motionkit.robot.StructuredJointPathPlanner(rollGroup,
      new motionkit.robot.CandidateProblem.CandidateSamplingOptions(4, 1, 1),
      null,
      rollWorld,
      3,
      false,
      null,
      null,
      plannerWeights,
      0.2);
    plannerWeights[3] = -1.0; // A caller's later mutation must not corrupt the owned native weights.
    var physicalCurve = physicalPlanner.plan(rollPath, rollRequest);
    check(Math.abs(physicalCurve.q[1][3]) > 1, "integrated planner refines the physical obstacle-avoiding roll");
    check(rollWorld.sweep(physicalCurve.q[0], physicalCurve.q[1]) == null,
      "integrated refined route has a clear sampled sweep");
    var weightedWorkerCurve = physicalPlanner.withSolver(rollSolver.fork()).plan(rollPath, rollRequest);
    for (sample in 0...physicalCurve.q.length) {
      for (joint in 0...4) {
        near(weightedWorkerCurve.q[sample][joint],
          physicalCurve.q[sample][joint],
          "weighted planner worker retains the physical route despite caller mutation",
          1e-7);
      }
    }
    var finalCompiler = new ProgramCompiler(rollSolver,
      new ValidationLimits(4, Int64.ofInt(1), Int64.ofInt(0)),
      "task",
      [1.0, 1.0, 1.0, 1.0],
      [2.0, 2.0, 2.0, 2.0],
      [20.0, 20.0, 20.0, 20.0],
      [for (_ in 0...4) "KinematicsTests explicit scenario jerk input"],
      StartTolerances.uniform(4, 0.01, 0.01, 0.01),
      null,
      0.005,
      2.0,
      0.001,
      0.001,
      null,
      physicalPlanner);
    var unsafeEnd = [0.4, 0.0, 0.0, 0.0];
    check(rollWorld.violation(rollStart) == null && rollWorld.violation(unsafeEnd) == null,
      "compiled motion clearance fixture has clear endpoints");
    var finalFailure = "";
    try finalCompiler.compile(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(unsafeEnd), new MotionOptions(),
      Blend.ExactStop)]),
      rollStart,
      Int64.ofInt(960)) catch (error:Exception) finalFailure = '$error';
    check(finalFailure.contains("compiled trajectory clearance")
      && finalFailure.contains("post") && finalFailure.contains("op 0"),
      "final compiler check rejects an interior collision and names the physical pair and operation");
    var finalSafe = finalCompiler.compile(new MotionProgram([MotionOp.FollowPath(rollPath, "task", 0.1, [])]),
      rollStart,
      Int64.ofInt(961));
    check(finalSafe.blocks[0].plans.length == 1,
      "final compiler check accepts the obstacle-avoiding timed path after a rejected motion");
    finalSafe.dispose();
    var blockedFixture = new CollisionFixture(rollGroup, rollStart);
    blockedFixture.mechanism("offset-tool", rollParent.id, rollHull(0.1), true);
    blockedFixture.fixture("blocking-post", rollHull(0.1), false);
    var blockedWorld = blockedFixture.clearance();
    var blockage = "";
    try {
      motionkit.robot.LazyCollisionLadder.select(rollProblem, blockedWorld, 3);
    } catch (error:Exception) {
      blockage = '$error';
    }
    check(blockage.contains("sample 0")
      && blockage.contains("offset-tool") && blockage.contains("blocking-post"),
      "impossible physical pinned start reports both blocking bodies and sample");
    var clearanceModel = new RobotModel("closest-clearance");
    var fixedLink = clearanceModel.addLink(new Link("fixed")), movingLink = clearanceModel.addLink(new Link("moving"));
    var slide = clearanceModel.addJoint(new Joint("slide", JointType.Prismatic, fixedLink, movingLink));
    slide.axis = [1.0, 0.0, 0.0];
    slide.limits.lower = -2;
    slide.limits.upper = 2;
    var tip = clearanceModel.addFrame(new Frame("tip", movingLink));
    var clearanceGroup = new robotkit.manipulation.KinematicGroup(clearanceModel, fixedLink.id, tip.id);
    function cube(x:Float):Array<Float> {
      var vertices:Array<Float> = [];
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
    var closestFixture = new CollisionFixture(clearanceGroup, [0.0]);
    closestFixture.mechanism("tool", movingLink.id, cube(0), true);
    closestFixture.fixture("far", cube(1.5), true);
    closestFixture.fixture("near", cube(1), true);
    var world = closestFixture.clearance();
    var closest = world.closest([0.0]);
    check(closest != null, "closest clearance reports clear pairs");
    if (closest != null) {
      near(closest.distance, 0.98, "closest clearance measures the nearest hull gap", 1e-8);
      check(closest.a == "near" || closest.b == "near", "closest clearance retains the nearest body pair");
    }
    var moved = world.closest([0.5], true);
    if (moved != null) {
      near(moved.distance, 0.48, "closest clearance follows moving geometry", 1e-8);
      near(moved.required,
        CollisionClearance.CONTACT_MARGIN,
        "closest clearance retains contact margin",
        1e-12);
    }
    var sweepClosest = world.closestSweep([0.0], [1.2], false, 0.02);
    check(sweepClosest != null, "closest sweep reports a checked hull pair");
    if (sweepClosest != null) {
      near(sweepClosest.distance,
        0,
        "closest sweep finds an interior collision between clear endpoints",
        1e-8);
    }
    var clearSweep = world.closestSweep([0.0], [0.5]);
    if (clearSweep != null) near(clearSweep.distance, 0.48, "closest sweep aggregates clear route distances", 1e-8);
    throws(() -> world.closestSweep([0.0], [0.5], false, Math.POSITIVE_INFINITY),
      "closest sweep rejects an infinite sampling step");
    var displacement = world.displacementBounds([0.0], [0.002]);
    near(displacement[world.bodyIndex("tool")],
      0.002,
      "prismatic hull motion includes complete lowering neighborhood",
      1e-12);
    near(displacement[world.bodyIndex("near")], 0, "held hull has zero displacement", 1e-12);
    var certifiedCurve = new JointPathSamples([0.0, 1.0], [[0.0], [0.5]], [[0.5], [0.5]], [[0.0], [0.0]]);
    var certificate = new motionkit.robot.JointCurveClearance(world,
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
    var realigned = new JointPathSamples([0.0, 1.0 + 1e-13],
      certifiedCurve.q,
      certifiedCurve.qPrime,
      certifiedCurve.qDoublePrime);
    check(certificate.covers(realigned, [for (_ in 0...realigned.jointCount) 1e-6]),
      "coefficient bound covers floating-point grid realignment");
    certifiedCurve.q[1][0] = 1.2;
    check(!certificate.covers(certifiedCurve, [for (_ in 0...certifiedCurve.jointCount) 1e-6]),
      "mutating public curve arrays invalidates clearance evidence");
    var bowed = new JointPathSamples([0.0, 1.0], [[0.0], [0.0]], [[4.0], [-4.0]], [[0.0], [0.0]]);
    check(world.violation(bowed.q[0]) == null && world.violation(bowed.q[1]) == null,
      "quintic interior collision fixture has clear endpoints");
    var bowedProof = new motionkit.robot.JointCurveClearance(world,
      bowed,
      [for (_ in 0...bowed.jointCount) 1e-6],
      false);
    check(!bowedProof.check() && bowedProof.failure != null,
      "continuous certificate catches collision missed by endpoint chord");
    var nearCurve = new JointPathSamples([0.0, 1.0], [[0.9749995], [0.9749995]], [[0.0], [0.0]], [[0.0], [0.0]]);
    check(world.violation(nearCurve.q[0]) == null, "lowering-margin fixture is clear without inflation");
    check(!new motionkit.robot.JointCurveClearance(world,
      nearCurve, [for (_ in 0...nearCurve.jointCount) 1e-6], false).check(),
      "lowering hull displacement rejects an insufficient geometric margin");
    var coupledModel = new RobotModel("coupled-clearance-bounds"),
      root = coupledModel.addLink(new Link("root")),
      turnLink = coupledModel.addLink(new Link("turn-link")),
      slideLink = coupledModel.addLink(new Link("slide-link")),
      followerLink = coupledModel.addLink(new Link("follower-link"));
    var turn = coupledModel.addJoint(new Joint("turn", JointType.Revolute, root, turnLink));
    turn.limits.lower = -3;
    turn.limits.upper = 3;
    turn.childFramePosition = [-0.2, 0, 0];
    var travel = coupledModel.addJoint(new Joint("travel", JointType.Prismatic, turnLink, slideLink));
    travel.axis = [1, 0, 0];
    travel.limits.lower = -2;
    travel.limits.upper = 2;
    var follower = coupledModel.addJoint(new Joint("follower", JointType.Revolute, slideLink, followerLink));
    follower.parentFramePosition = [0.3, 0, 0];
    coupledModel.addCoupling(new JointCoupling("travel-drive", travel.id, follower.id, 12, 0.1));
    coupledModel.addCoupling(new JointCoupling("turn-drive", turn.id, follower.id, -0.5, 0));
    var flange = coupledModel.addFrame(new Frame("flange", followerLink)),
      work = coupledModel.addFrame(new Frame("work",
        slideLink));
    var coupledGroup = new robotkit.manipulation.KinematicGroup(coupledModel, root.id, flange.id, work.id);
    var coupledFixture = new CollisionFixture(coupledGroup, [0, 0]);
    coupledFixture.mechanism("coupled-tool", followerLink.id, cube(0.4), true);
    var coupledWorld = coupledFixture.clearance();
    var cachedEnvelope = coupledWorld.motionEnvelope([-2.01, -1.51], [2.01, 1.51]);
    for (i in 0...100) {
      var q = [Math.sin(i * 0.31) * 2, Math.cos(i * 0.17) * 1.5],
        errors = [0.002, 0.001],
        perturbed = [
          q[0] + errors[0] * (i % 2 == 0 ? 1 : -1),
          q[1] + errors[1] * (i % 3 == 0 ? 1 : -1)
        ];
      check(coupledWorld.auditDisplacement(q, perturbed, errors, cachedEnvelope) <= 1 + 1e-8,
        "fixed envelope bounds exact hull and moving-work TCP displacement");
      check(coupledWorld.auditDisplacement(q, perturbed, errors) <= 1 + 1e-8,
        "rotary, prismatic and multi-source follower hull motion stays inside CL-D5 bound");
      var exactTip = coupledGroup.tcpPose(perturbed),
        initialTip = coupledGroup.tcpPose(q),
        tipJacobian = coupledGroup.tcpJacobian(q),
        remainderSquared = 0.0;
      for (axis in 0...3) {
        var residual = axis == 0 ? exactTip.translation().x - initialTip.translation().x : axis
          == 1 ? exactTip.translation().y - initialTip.translation().y : exactTip.translation().z
          - initialTip.translation().z;
        for (j in 0...q.length) residual -= tipJacobian[axis * q.length + j] * (perturbed[j] - q[j]);
        remainderSquared += residual * residual;
      }
      check(Math.sqrt(remainderSquared) <= cachedEnvelope.tcpLinearizationRemainder(errors) + 1e-12,
        "TCP Taylor remainder bounds affine followers and a moving work reference");
    }
    var screwModel = new RobotModel("axial-screw-bound"),
      screwRoot = screwModel.addLink(new Link("screw-root")),
      carriage = screwModel.addLink(new Link("carriage")),
      shaft = screwModel.addLink(new Link("shaft"));
    var shaftSlide = screwModel.addJoint(new Joint("slide", JointType.Prismatic, screwRoot, carriage));
    shaftSlide.axis = [1, 0, 0];
    var shaftSpin = screwModel.addJoint(new Joint("spin", JointType.Continuous, screwRoot, shaft));
    shaftSpin.axis = [0, 0, 1];
    screwModel.addCoupling(new JointCoupling("screw-gain", shaftSlide.id, shaftSpin.id, 2000, 0));
    var screwFlange = screwModel.addFrame(new Frame("flange", carriage));
    var screwGroup = new robotkit.manipulation.KinematicGroup(screwModel,
      screwRoot.id, screwFlange.id),
      shaftCorners:Array<Float> = [];
    for (x in [-0.004, 0.004]) {
      for (y in [-0.004, 0.004]) {
        for (z in [-1.0, 1.0]) {
          shaftCorners.push(x);
          shaftCorners.push(y);
          shaftCorners.push(z);
        }
      }
    }
    var screwFixture = new CollisionFixture(screwGroup, [0.0]);
    screwFixture.mechanism("long-shaft", shaft.id, shaftCorners);
    var screwWorld = screwFixture.clearance();
    var shaftEnvelope = screwWorld.motionEnvelope([-0.1], [0.1]);
    var shaftBound = shaftEnvelope.bounds([1e-6])[screwWorld.bodyIndex("long-shaft")];
    check(shaftBound > 0 && shaftBound < 0.000012, "axial shaft length does not inflate its rotational lever arm");
    for (i in 0...50) {
      check(screwWorld.auditDisplacement([0.09 * Math.sin(i)],
        [0.09 * Math.sin(i) + (i % 2 == 0 ? 1 : -1) * 1e-6],
        [1e-6],
        shaftEnvelope) <= 1 + 1e-8,
        "perpendicular shaft bound covers exact coupled hull movement");
    }
    // The per-call bound that trajectory proofs use applies the same lever rule.
    var pointBound = screwWorld.displacementBounds([0.0], [1e-6])[screwWorld.bodyIndex("long-shaft")];
    check(pointBound > 0 && pointBound < 0.000012,
      'per-call shaft bound uses the perpendicular lever ($pointBound m)');
    for (i in 0...50) {
      check(screwWorld.auditDisplacement([0.09 * Math.sin(i)],
        [0.09 * Math.sin(i) + (i % 2 == 0 ? 1 : -1) * 1e-6],
        [1e-6]) <= 1 + 1e-8,
        "per-call perpendicular shaft bound covers exact coupled hull movement");
    }
    var emptyWorld = new CollisionFixture(clearanceGroup, [0.0]).clearance();
    check(emptyWorld.closest([0.0]) == null, "empty clearance world has no closest pair");
    function waypoint(x:Float, y:Float):PoseWaypoint return new PoseWaypoint(new Transform3(x, y, 0), 1e-6,
      1e-6);
    var line = new PoseLine(waypoint(-1, 0), waypoint(0, 0), motionkit.path.OrientationPolicy.Fixed, 0.1, 0.1);
    var arc = new PoseArc(waypoint(0, 0),
      waypoint(Math.sqrt(0.5), 1 - Math.sqrt(0.5)),
      waypoint(1, 1),
      motionkit.path.OrientationPolicy.Fixed,
      0.1);
    var joined = new motionkit.robot.PosePathRefinement(new PosePath("task", [line, arc]));
    var knot = joined.at(line.length());
    near(knot.velocity[0], 1, "line/arc refinement retains the shared tangent", 1e-6);
    near(knot.acceleration[1], 1, "line/arc refinement selects outgoing curvature", 1e-4);
    near(knot.accelerationBefore[1], 0, "line/arc refinement retains incoming line curvature", 1e-6);
    var corner = new PoseLine(waypoint(0, 0), waypoint(0, 1), motionkit.path.OrientationPolicy.Fixed, 0.1, 0.1);
    var discontinuous = new motionkit.robot.PosePathRefinement(new PosePath("task", [line, corner]));
    throws(() -> discontinuous.at(line.length()), "refinement rejects an unblended task-velocity corner");
    throws(() -> joined.at(-0.01), "refinement rejects distance before the authored path");
    var decimalPath = new PosePath("task",
      [
        new PoseLine(waypoint(0, 0), waypoint(0.1, 0), motionkit.path.OrientationPolicy.Fixed, 0.1, 0.1),
        new PoseLine(waypoint(0.1, 0), waypoint(0.1, 0.2), motionkit.path.OrientationPolicy.Fixed, 0.1, 0.1)
      ]);
    var decimalEnd = new motionkit.robot.PosePathRefinement(decimalPath).at(decimalPath.length());
    near(decimalEnd.pose.y, 0.2, "refinement preserves an endpoint after accumulated decimal lengths", 1e-12);
    near(decimalEnd.velocity[1], 1, "endpoint roundoff retains final primitive derivatives", 1e-12);
    throws(() -> new motionkit.robot.PosePathRefinement(decimalPath).at(decimalPath.length() + 1e-6),
      "endpoint rounding does not admit an out-of-path request");
    for (count in 3...6) {
      var model = new RobotModel('analytic-cartesian-$count');
      var base = model.addLink(new Link("cartesian-base")), parent = base;
      for (index in 0...count) {
        var child = model.addLink(new Link('cartesian-link-$index'));
        var joint = model.addJoint(new Joint('cartesian-joint-$index',
          index < 3 ? JointType.Prismatic : JointType.Revolute,
          parent,
          child));
        joint.axis = index < 3 ? [for (axis in 0...3) axis == index ? 1.0 : 0.0] : index == 3 ? [0.0, 0.0, 1.0] : [
          0.0,
          1.0,
          0.0
        ];
        if (index == 0) {
          var yaw = Quat.fromAxisAngle(new Vec3(0, 0, 1), 0.37);
          joint.parentFrameRotation = [yaw.x, yaw.y, yaw.z, yaw.w];
        }
        joint.parentFramePosition = [0.03 * index, -0.02 * index, 0.04 * index];
        joint.limits.lower = index < 3 ? -2 : -2 * Math.PI;
        joint.limits.upper = index < 3 ? 2 : 2 * Math.PI;
        parent = child;
      }
      var cartesianFlange = model.addFrame(new Frame("cartesian-flange", parent));
      cartesianFlange.position = [0.04, 0.02, 0.07];
      var tool = Transform3.from(new Vec3(0.08, -0.03, 0.14), Quat.fromAxisAngle(new Vec3(0, 1, 0), 0.4));
      var group = new robotkit.manipulation.KinematicGroup(model, base.id, cartesianFlange.id, null, tool);
      var analytic:motionkit.robot.AnalyticIk = new motionkit.robot.CartesianAnalyticIk(group);
      var numeric = new ManipulatorKinematics(group);
      var sampler = new motionkit.robot.CartesianCandidateSampler(group);
      if (count == 3) {
        var start = [0.0, 0.0, 0.0], end = [0.02, 0.0, 0.0], from = numeric.forward(start), to = numeric.forward(end);
        var airPath = new PosePath("task",
          [new PoseLine(new PoseWaypoint(from, 1e-6, 1e-6),
          new PoseWaypoint(to, 1e-6, 1e-6),
          OrientationPolicy.Fixed,
          0.08,
          0.08)]);
        var speed = [0.01, 1.0, 1.0], acceleration = [1.0, 1.0, 1.0], mask = [false, false];
        var cap = new motionkit.kinematics.PathDriveLimits(acceleration, [0.08, 0.08], null, mask);
        mask[0] = true;
        check(!cap.fixedFeed[0], "air feed mask is copied into the path request");
        var airRequest = new PathRequest([0.0, airPath.length()],
          [from, to],
          start,
          new IkTolerance(1e-6, 1e-6),
          [1.0, 1.0, 1.0],
          speed,
          32,
          [OrientationPolicy.Fixed, OrientationPolicy.Fixed],
          cap);
        var planner = new motionkit.robot.StructuredJointPathPlanner(group), curve = planner.plan(airPath, airRequest);
        var timed = new ToppraPathTiming().time(curve, new PathTimingLimits(speed, acceleration, [0.08]));
        check(timed.trajectory.durationSeconds() >= 2.0, "air time law slows below its cap to obey actual joint speed");
        for (i in 0...21) {
          check(Math.abs(timed.trajectory.evaluate(timed.trajectory.durationSeconds() * i
            / 20).velocities[0]) <= 0.010001,
            "air slowdown retains the original physical velocity limit");
        }
        timed.releaseDistanceMap();
        timed.trajectory.dispose();
        var taskArc = new PoseArc(new PoseWaypoint(from, 0.0001, 0.001),
          new PoseWaypoint(new Transform3(from.x + 0.02 * Math.sqrt(0.5),
          from.y + 0.02 * (1 - Math.sqrt(0.5)),
          from.z,
          from.qx,
          from.qy,
          from.qz,
          from.qw),
          0.0001,
          0.001),
          new PoseWaypoint(new Transform3(from.x + 0.02, from.y + 0.02, from.z, from.qx, from.qy, from.qz,
          from.qw),
          0.0001,
          0.001),
          OrientationPolicy.Fixed,
          0.01);
        var taskArcPath = new PosePath("task",
          [taskArc]),
          taskArcDistances = [for (i in 0...21) taskArcPath.length() * i / 20];
        var taskArcRequest = new PathRequest(taskArcDistances,
          [for (s in taskArcDistances) taskArcPath.poseAt(s)],
          start,
          new IkTolerance(1e-6, 1e-6),
          [1.0, 1.0, 1.0],
          [1.0, 1.0, 1.0]);
        var taskArcCurve = planner.plan(taskArcPath,
          taskArcRequest),
          taskArcProof = motionkit.robot.JointCurveTask.prove(group,
            taskArcPath,
            taskArcCurve,
            [for (_ in 0...taskArcCurve.jointCount) 1e-6]);
        check(taskArcProof != null, "curved authored geometry has a continuous task certificate");
        var taskArcBound = taskArcProof ?? throw new Exception("Missing curved task proof");
        for (span in 0...taskArcCurve.s.length - 1) {
          for (piece in 0...5) {
            var fraction = piece / 4.0;
            var taskArcQ = motionkit.planner.JointPathPolynomial
              .at(motionkit.planner.JointPathPolynomial.coefficients(taskArcCurve, span),
              fraction);
            var taskArcDistance = taskArcCurve.s[span] + fraction * (taskArcCurve.s[span + 1] - taskArcCurve.s[span]);
            check(motionkit.path.PoseMath.distance(numeric.forward(taskArcQ),
              taskArcPath.poseAt(taskArcDistance)) <= taskArcBound.positionBound + 1e-10,
              "task bound includes exact interior arc curvature");
          }
        }
        var fixedRequest = new PathRequest([0.0, airPath.length()],
          [from, to],
          start,
          new IkTolerance(1e-6, 1e-6),
          [1.0, 1.0, 1.0],
          speed,
          32,
          [OrientationPolicy.Fixed, OrientationPolicy.Fixed],
          new motionkit.kinematics.PathDriveLimits(acceleration, [0.08, 0.08]));
        throws(() -> planner.plan(airPath, fixedRequest),
          "a fixed process feed remains infeasible under the same physical limits");
      }
      var before = group.numericSolveCount();
      check(analytic.jointCount() == count, "Cartesian family keeps model DOF count");
      var marked = new robotkit.manipulation.KinematicGroup(model,
        base.id,
        cartesianFlange.id,
        null,
        tool,
        null,
        ["cartesian-joint-0"]);
      check(marked.external[0], "Cartesian regression fixture marks a leading axis external");
      var markedQ = [for (i in 0...count) 0.2 * Math.sin(i + 0.3)];
      var markedTarget = new ManipulatorKinematics(marked).forward(markedQ);
      var markedSampler = new motionkit.robot.CartesianCandidateSampler(marked);
      var markedCandidates = markedSampler.sample(markedTarget, markedQ, motionkit.path.OrientationPolicy.Fixed);
      check(markedCandidates.length > 0, "complete Cartesian chain exports despite external markers");
      for (candidate in markedCandidates) {
        near(motionkit.path.PoseMath.distance(new ManipulatorKinematics(marked).forward(candidate.q), markedTarget),
          0,
          "marked Cartesian native candidates satisfy compiled FK",
          1e-7);
      }
      var markedRequest = new PathRequest([0.0],
        [markedTarget],
        markedQ,
        new IkTolerance(1e-6, 1e-6),
        [for (_ in markedQ) 0.5],
        [for (_ in markedQ) 1.0]);
      var markedProblem = new motionkit.robot.CandidateProblem(marked, markedRequest);
      check(markedProblem.externalJoints.length == 0 && markedProblem.samples[0].candidates.length == 1,
        "Cartesian task axes are solved geometrically rather than sampled independently");
      var refinedEnd = markedQ.copy();
      refinedEnd[0] += 0.02;
      var refineRequest = new PathRequest([0.0, 0.04],
        [markedTarget, new ManipulatorKinematics(marked).forward(refinedEnd)],
        markedQ,
        new IkTolerance(1e-6, 1e-6),
        [for (_ in markedQ) 0.5],
        [for (_ in markedQ) 1.0]);
      var refineProblem = new motionkit.robot.CandidateProblem(marked, refineRequest);
      var route = motionkit.robot.StructuredLadder.search(refineProblem);
      check(route.diagnostic == null, "Cartesian refinement has a complete selected route");
      var refiner = new motionkit.robot.AnalyticPathRefiner(marked, refineProblem, route);
      var delta = new ManipulatorKinematics(marked).forward(refinedEnd);
      var velocity = [
        (delta.x - markedTarget.x) / 0.04,
        (delta.y - markedTarget.y) / 0.04,
        (delta.z - markedTarget.z) / 0.04,
        0.0,
        0.0,
        0.0
      ];
      var refined = refiner.refinePath([for (i in 0...11) 0.004 * i], distance -> {
        var q = markedQ.copy();
        q[0] += 0.5 * distance;
        return new motionkit.robot.AnalyticPathRefiner.RefinementTarget(new ManipulatorKinematics(marked).forward(q),
          motionkit.path.OrientationPolicy.Fixed,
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
      var authoredLine = new PoseLine(new PoseWaypoint(markedTarget, 1e-6, 1e-6),
        new PoseWaypoint(delta, 1e-6, 1e-6),
        motionkit.path.OrientationPolicy.Fixed,
        0.1,
        0.1);
      var authoredPath = new PosePath("task", [authoredLine]);
      var authoredRequest = new PathRequest([0.0, authoredPath.length()],
        [markedTarget, delta],
        markedQ,
        new IkTolerance(1e-6, 1e-6),
        [for (_ in markedQ) 0.5],
        [for (_ in markedQ) 1.0]);
      var authoredProblem = new motionkit.robot.CandidateProblem(marked, authoredRequest);
      var authoredRefiner = new motionkit.robot.AnalyticPathRefiner(marked,
        authoredProblem,
        motionkit.robot.StructuredLadder.search(authoredProblem));
      var provider = new motionkit.robot.PosePathRefinement(authoredPath);
      var authoredSamples = authoredRefiner.refinePath([for (i in 0...11) authoredPath.length() * i / 10], provider.at);
      var taskProof = motionkit.robot.JointCurveTask.prove(marked,
        authoredPath,
        authoredSamples,
        [for (_ in 0...authoredSamples.jointCount) 1e-8]);
      check(taskProof != null, "refined Cartesian line has a continuous task certificate");
      var certifiedTask = taskProof ?? throw new Exception("Missing line task proof");
      for (span in 0...authoredSamples.s.length - 1) {
        for (piece in 0...5) {
          var at = piece / 4.0,
            actualQ = motionkit.planner.JointPathPolynomial
              .at(motionkit.planner.JointPathPolynomial.coefficients(authoredSamples, span),
              at);
          var desiredPose = authoredPath.poseAt(authoredSamples.s[span]
            + at * (authoredSamples.s[span + 1] - authoredSamples.s[span]));
          check(motionkit.path.PoseMath.distance(new ManipulatorKinematics(marked).forward(actualQ),
            desiredPose) <= certifiedTask.positionBound + 1e-10,
            "continuous task bound covers exact interior FK");
        }
      }
      var badRates = [for (row in authoredSamples.qPrime) row.copy()];
      badRates[0][1] += 5;
      var badTaskCurve = new JointPathSamples(authoredSamples.s,
        authoredSamples.q,
        badRates,
        authoredSamples.qDoublePrime,
        authoredSamples.qDoublePrimeBefore);
      check(motionkit.robot.JointCurveTask.prove(marked,
        authoredPath,
        badTaskCurve,
        [for (_ in 0...badTaskCurve.jointCount) 1e-8]) == null,
        "matching endpoint IK does not certify an interior task excursion");
      check(motionkit.robot.JointCurveTask.prove(marked,
        authoredPath,
        authoredSamples,
        [for (_ in 0...authoredSamples.jointCount) 0.001]) == null,
        "task certificate refuses a lowering reserve larger than the task tolerance");
      var plannedDistances = [for (i in 0...11) authoredPath.length() * i / 10];
      var plannedRequest = new PathRequest(plannedDistances,
        [for (s in plannedDistances) authoredPath.poseAt(s)],
        markedQ,
        new IkTolerance(1e-6, 1e-6),
        [for (_ in markedQ) 0.5],
        [for (_ in markedQ) 1.0]);
      var planner:motionkit.robot.JointPathPlanner = new motionkit.robot.StructuredJointPathPlanner(marked);
      var plannedSamples = planner.plan(authoredPath, plannedRequest);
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
      var plannerSolver = new ManipulatorKinematics(marked);
      var ignoredRotation = Quat.fromAxisAngle(new Vec3(1, 2, 3).normalized(), 0.73);
      function freeWaypoint(p:Transform3):PoseWaypoint return new PoseWaypoint(new Transform3(p.x,
        p.y, p.z, ignoredRotation.x,
        ignoredRotation.y, ignoredRotation.z, ignoredRotation.w),
        1e-6,
        1e-6);
      var freeCartesianPath = new PosePath("task",
        [new PoseLine(freeWaypoint(authoredPath.poseAt(0)),
        freeWaypoint(authoredPath.poseAt(authoredPath.length())),
        OrientationPolicy.Free,
        0.1,
        0.1)]);
      var freeCartesianDistances = [0.0, freeCartesianPath.length()];
      var freeCartesianCurve = planner.plan(freeCartesianPath,
        new PathRequest(freeCartesianDistances,
        [for (s in freeCartesianDistances) freeCartesianPath.poseAt(s)],
        markedQ,
        new IkTolerance(1e-6, 1e-6),
        [for (_ in markedQ) 0.5],
        [for (_ in markedQ) 1.0],
        32,
        [OrientationPolicy.Free, OrientationPolicy.Free]));
      for (i in 0...2) {
        near(motionkit.path.PoseMath.distance(plannerSolver.forward(freeCartesianCurve.q[i]),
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
      var plannerLimits = new ValidationLimits(count, Int64.ofInt(1), Int64.ofInt(0));
      var plannerCompiler = new ProgramCompiler(plannerSolver,
        plannerLimits,
        "task",
        [for (_ in markedQ) 1.0],
        [for (_ in markedQ) 2.0],
        [for (_ in markedQ) 20.0],
        [for (_ in markedQ) "KinematicsTests explicit scenario jerk input"],
        StartTolerances.uniform(count, 0.02, 0.02, 0.02),
        null,
        0.01,
        0.5,
        0.005,
        0.02,
        null,
        new motionkit.robot.StructuredJointPathPlanner(marked));
      var plannerProgram = new MotionProgram([MotionOp.MoveL(delta, "task", 0.1, Blend.ExactStop)]);
      var compiledPlanner = plannerCompiler.compile(plannerProgram, markedQ, Int64.ofInt(910));
      check(compiledPlanner.blocks[0].plans.length == 1, "compiler consumes structured timing-ready joint path");
      compiledPlanner.dispose();
      var workerCompiler = plannerCompiler.forWorker();
      check(workerCompiler.jointPathPlanner != plannerCompiler.jointPathPlanner,
        "worker compiler rebuilds its structured planner");
      var workerPlan = workerCompiler.compile(plannerProgram, markedQ, Int64.ofInt(911));
      check(workerPlan.blocks[0].plans.length == 1, "worker compiler plans with independent analytic kinematics");
      workerPlan.dispose();
      if (count > 3) {
        var opposite = markedQ.copy();
        opposite[3] += Math.PI;
        var oppositePose = new ManipulatorKinematics(marked).forward(opposite);
        var centreX = (markedTarget.x + oppositePose.x) / 2, centreY = (markedTarget.y + oppositePose.y) / 2;
        var rotaryEnd = markedQ.copy();
        rotaryEnd[3] += 0.5 * 0.04 + 0.2 * 0.04 * 0.04;
        var rotaryRequest = new PathRequest([0.0, 0.04],
          [markedTarget, new ManipulatorKinematics(marked).forward(rotaryEnd)],
          markedQ,
          new IkTolerance(1e-6, 1e-6),
          [for (_ in markedQ) 0.5],
          [for (_ in markedQ) 1.0]);
        var rotaryProblem = new motionkit.robot.CandidateProblem(marked, rotaryRequest);
        var rotaryRoute = motionkit.robot.StructuredLadder.search(rotaryProblem);
        check(rotaryRoute.diagnostic == null, "Cartesian rotary refinement has a connected route");
        var rotaryRefiner = new motionkit.robot.AnalyticPathRefiner(marked, rotaryProblem, rotaryRoute);
        var rotaryPath = rotaryRefiner.refinePath([for (i in 0...11) 0.004 * i], distance -> {
          var q = markedQ.copy();
          q[3] += 0.5 * distance + 0.2 * distance * distance;
          var p = new ManipulatorKinematics(marked).forward(q), rate = 0.5 + 0.4 * distance;
          var x = p.x - centreX, y = p.y - centreY;
          return new motionkit.robot.AnalyticPathRefiner.RefinementTarget(p,
            motionkit.path.OrientationPolicy.Fixed,
            [-rate * y, rate * x, 0.0, 0.0, 0.0, rate],
            [-rate * rate * x - 0.4 * y, -rate * rate * y + 0.4 * x, 0.0, 0.0, 0.0, 0.4]);
        });
        for (i in 0...11) {
          for (j in 0...count) {
            var distance = rotaryPath.s[i];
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
        var q = [for (joint in 0...count) 1.4 * Math.sin((sample + 1) * (joint + 1) * 1.618)];
        var target = numeric.forward(q);
        var axis = group.tcpPose(q).transformVectorVec(new Vec3(0, 0, 1)).toArray();
        for (policy in [
          motionkit.path.OrientationPolicy.Fixed,
          motionkit.path.OrientationPolicy.FreeAboutTool,
          motionkit.path.OrientationPolicy.Cone(motionkit.path.Direction3.of(axis), 0.1)
        ]) {
          var candidates = sampler.sample(target, q, policy, 4, 1, 4), found = false;
          for (candidate in candidates) {
            var same = true;
            for (joint in 0...count) {
              if (Math.abs(candidate.q[joint] - q[joint]) > 1e-6) same = false;
            }
            found = found || same;
            var actual = numeric.forward(candidate.q);
            near(motionkit.path.PoseMath.distance(actual, target),
              0,
              "combined native Cartesian sampler task position",
              1e-7);
            near(motionkit.robot.ToolFreedom.orientationError(actual, target, policy),
              0,
              "combined native Cartesian sampler freedom",
              1e-7);
            check(candidate.wraps.length == count && candidate.external.length == 0,
              "native candidate retains wrap coordinates");
          }
          check(found, "combined native Cartesian sampler retains original legal configuration");
        }
        check(group.numericSolveCount() == before, "combined Cartesian sampling uses no numeric IK");
        near(motionkit.path.PoseMath.distance(analytic.forward(q), target), 0, "Cartesian model-derived FK", 1e-7);
        for (freedom in [motionkit.path.OrientationPolicy.Fixed, motionkit.path.OrientationPolicy.FreeAboutTool]) {
          var answers = analytic.branches(target, q, freedom), original = false;
          check(answers.length > 0, "Cartesian analytic inverse returns a legal branch");
          for (answer in answers) {
            var same = true;
            for (joint in 0...count) {
              same = same && Math.abs(answer.q[joint] - q[joint]) < 1e-6;
              var bounds = group.group.limitsOf(joint);
              check(answer.q[joint] >= bounds.lower - 1e-9 && answer.q[joint] <= bounds.upper + 1e-9,
                "Every Cartesian periodic lift respects compiled limits");
            }
            original = original || same;
            var actual = numeric.forward(answer.q);
            near(motionkit.path.PoseMath.distance(actual, target), 0, "Cartesian branch preserves TCP position", 1e-7);
            near(motionkit.robot.ToolFreedom.orientationError(actual, target, freedom),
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
