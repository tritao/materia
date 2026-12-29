import RobotKitRuntime;
import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.PathRequest;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PoseLine;
import materia.motion.path.PosePath;
import materia.motion.path.PoseWaypoint;
import materia.motion.planner.PathTimingLimits;
import materia.motion.planner.ToppraPathTiming;
import materia.motion.robot.EaikKinematics;
import materia.motion.robot.ManipulatorKinematics;
import materia.motion.testing.MotionKitTestSupport;
import materia.motion.trajectory.ValidationLimits;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;

/** Arms on moving bases and positioners: closed-form inverses and the numeric fallback. */
class ExternalIkTests extends MotionKitTestSupport {
  public function new() {
    super();
  }

  public function testExternalOpwIk():Void {
    final model = RobotModel("opw-track-positioner");
    final root = model.addLink(Link("cell"));
    final carriage = model.addLink(Link("carriage"));
    final track = model.addJoint(Joint("track", JointType.Prismatic, root, carriage));
    track.axis = [0.8, 0.6, 0.0];
    track.limits.lower = -1;
    track.limits.upper = 1;
    final yaw = Quat.fromAxisAngle(Vec3(0, 0, 1), 0.37);
    track.parentFrameRotation = [yaw.x, yaw.y, yaw.z, yaw.w];
    final positions = [
      [0.0, 0.0, 0.0],
      [0.1, 0.0, 0.615],
      [0.0, 0.0, 0.705],
      [-0.135, 0.0, 0.755],
      [0.0, 0.0, 0.0],
      [0.0, 0.0, 0.0]
    ];
    final axes = [[0.0, 0.0, 1.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]];
    var parent = carriage;
    for (index in 0...6) {
      final child = model.addLink(Link('arm-link-$index'));
      final joint = model.addJoint(Joint('arm-joint-$index', JointType.Revolute, parent, child));
      joint.axis = axes[index];
      joint.parentFramePosition = positions[index];
      joint.limits.lower = -2 * Math.PI;
      joint.limits.upper = 2 * Math.PI;
      parent = child;
    }
    final flange = model.addFrame(Frame("arm-flange", parent));
    flange.position = [0, 0, 0.085];
    final work = model.addLink(Link("positioner-work"));
    final positioner = model.addJoint(Joint("positioner", JointType.Revolute, root, work));
    positioner.axis = [0, 0, 1];
    positioner.parentFramePosition = [0.25, -0.3, 0.1];
    positioner.limits.lower = -2 * Math.PI;
    positioner.limits.upper = 2 * Math.PI;
    final workFrame = model.addFrame(Frame("work-frame", work));
    workFrame.position = [0.07, 0.02, 0.15];
    final tcp = Transform3.from(Vec3(0.04, 0.02, 0.13), Quat.fromAxisAngle(Vec3(0, 1, 0), 0.2));
    for (withPositioner in [false, true]) {
      final group = materia.robot.manipulation.KinematicGroup(model, root.id, flange.id,
        withPositioner ? workFrame.id : null, tcp, {externalAxes: ["track"]});
      final analytic = EaikKinematics(group);
      final numeric = ManipulatorKinematics(group);
      final nativeSampler = materia.motion.robot.SerialCandidateSampler(group);
      check(analytic.jointCount() == (withPositioner ? 8 : 7), "OPW group preserves arm and external DOFs");
      final before = group.numericSolveCount();
      final nativeSeed = [for (i in 0...group.group.count()) 0.3 * Math.sin(i + 0.4)];
      final nativeTarget = numeric.forward(nativeSeed);
      final nativeBefore = group.numericSolveCount();
      final grid = [materia.motion.robot.ExternalAxisGrid.ExternalAxisRange(0,
        nativeSeed[0] - 0.02,
        nativeSeed[0] + 0.02,
        3)];
      if (withPositioner) {
        grid.push(materia.motion.robot.ExternalAxisGrid.ExternalAxisRange(nativeSeed.length - 1,
          nativeSeed[nativeSeed.length - 1] - 0.03,
          nativeSeed[nativeSeed.length - 1] + 0.03,
          3));
      }
      final coneAxis = group.tcpPose(nativeSeed).transformVectorVec(Vec3(0, 0, 1)).toArray();
      for (policy in [
        materia.motion.path.OrientationPolicy.Fixed,
        materia.motion.path.OrientationPolicy.FreeAboutTool,
        materia.motion.path.OrientationPolicy.Cone(materia.motion.path.Direction3.of(coneAxis), 0.1)
      ]) {
        final activeGrid = switch policy {
          case Cone(_, _):
            [for (joint in 0
              ...nativeSeed.length) if (group.external[joint])
              materia.motion.robot.ExternalAxisGrid.ExternalAxisRange(joint,
              nativeSeed[joint],
              nativeSeed[joint],
              1)];
          default:
            grid;
        };
        final candidates = nativeSampler.sample(nativeTarget, nativeSeed, policy, activeGrid,
          {rollCount: 4, tiltRings: 1, azimuthCount: 4});
        final repeated = nativeSampler.sample(nativeTarget, nativeSeed, policy, activeGrid,
          {rollCount: 4, tiltRings: 1, azimuthCount: 4});
        check(candidates.length == repeated.length, "serial candidate counts are deterministic");
        check(candidates.length > 0, "combined native serial sampler has candidates");
        var original = false;
        for (index in 0...candidates.length) {
          final candidate = candidates[index];
          final again = repeated[index];
          check(candidate.branch == again.branch && candidate.singular == again.singular
            && candidate.roll == again.roll && candidate.tilt == again.tilt && candidate.azimuth == again.azimuth,
            "serial branch and orientation coordinates are deterministic");
          for (joint in 0...candidate.q.length) {
            near(candidate.q[joint], again.q[joint], "serial candidate joints are deterministic", 1e-12);
            check(candidate.wraps[joint] == again.wraps[joint], "serial candidate wraps are deterministic");
            final bound = group.group.limitsOf(joint);
            check(candidate.q[joint] >= bound.lower - 1e-9 && candidate.q[joint] <= bound.upper + 1e-9,
              "combined serial lifts satisfy all compiled bounds");
            if (group.external[joint]) {
              check(candidate.wraps[joint] == 0,
                "external lattice coordinates are never independently lifted");
            }
          }
          for (axis in 0...candidate.external.length) {
            check(candidate.external[axis] == again.external[axis], "serial external coordinates are deterministic");
            final range = activeGrid[axis];
            final fraction = range.points == 1 ? 0.0 : candidate.external[axis] / (range.points - 1);
            near(candidate.q[range.joint],
              range.lower + (range.upper - range.lower) * fraction,
              "serial external coordinates match their values",
              1e-12);
          }
          var same = true;
          for (joint in 0...nativeSeed.length) {
            if (Math.abs(candidate.q[joint] - nativeSeed[joint])
              > 1e-5) {
              same = false;
            }
          }
          original = original || same;
          final actual = numeric.forward(candidate.q);
          near(materia.motion.path.PoseMath.distance(actual, nativeTarget),
            0,
            "exported serial native candidate task position",
            1e-6);
          near(materia.motion.robot.ToolFreedom.orientationError(actual, nativeTarget, policy),
            0,
            "exported serial native candidate orientation",
            1e-6);
        }
        switch policy {
          case Cone(_, _):
          default:
            check(original, "combined native serial sampling retains the original centre-cell branch");
        }
      }
      check(group.numericSolveCount() == nativeBefore, "combined serial native sampler uses no numeric IK");
      final ruleEnd = nativeSeed.copy();
      ruleEnd[0] += 0.005;
      if (withPositioner) ruleEnd[ruleEnd.length - 1] += 0.005;
      final pathRequest = PathRequest([0.0, 0.01],
        [nativeTarget, numeric.forward(ruleEnd)],
        nativeSeed,
        IkTolerance(1e-6, 1e-6),
        [for (_ in nativeSeed) 0.5],
        [for (_ in nativeSeed) 1.0]);
      final options = materia.motion.robot.CandidateProblem.CandidateSamplingOptions(4, 1, 4, true,
        {externalRule: (index,
        distance,
        target) -> {
          final q = index == 0 ? nativeSeed : ruleEnd;
          return [for (joint in 0
            ...q.length) if (group.external[joint]) materia.motion.robot.ExternalAxisGrid.ExternalAxisRange(joint,
            q[joint],
            q[joint],
            1)];
        }
      });
      final pathProblem = materia.motion.robot.CandidateProblem(group, pathRequest, options);
      final boundedExternalProblem = materia.motion.robot.CandidateProblem(group, pathRequest, options, true);
      check(boundedExternalProblem.samples[0].candidates.length == 1
        && boundedExternalProblem.samples[1].candidates.length > 0,
        "bounded serial construction preserves moving external rules");
      final broadPinnedOptions = materia.motion.robot.CandidateProblem.CandidateSamplingOptions(1, 1, 1, true,
        {externalRanges: grid});
      final broadPinnedProblem = materia.motion.robot.CandidateProblem(group, pathRequest, broadPinnedOptions, true);
      check(broadPinnedProblem.samples[0].candidates.length == 1,
        "bounded pinned construction accepts an authored external grid wider than the joint window");
      check(pathProblem.samples[0].candidates.length == 1 && pathProblem.samples[1].candidates.length > 0,
        "per-sample external rules build a populated path ladder");
      for (candidate in pathProblem.samples[1].candidates) {
        for (joint in 0...ruleEnd.length) {
          if (group.external[joint]) {
            near(candidate.q[joint],
              ruleEnd[joint],
              "path ladder holds the per-sample external rule",
              1e-12);
          }
        }
      }

      checkMovingExternalRefinement(group, pathProblem, nativeSeed);

      for (sample in 0...30) {
        final q = [for (joint in 0...group.group.count())(joint
          == 0 ? 0.8 : 1.4) * Math.sin((sample + 1) * (joint + 1) * 1.618)];
        final target = numeric.forward(q);
        var original = false;
        near(materia.motion.path.PoseMath.distance(analytic.forward(q), target),
          0,
          "External OPW analytic FK matches the compiled full-group model",
          1e-6);
        if (sample == 0) {
          final solved = analytic.solvePose(target, q, IkTolerance(1e-6, 1e-6));
          check(solved != null, "External OPW KinematicsSolver interface returns a branch");
          final answer:Array<Float> = solved ?? throw Exception("Missing IK solution");
          for (joint in 0...q.length) {
            near(answer[joint],
              q[joint],
              "External OPW seeded solve selects the original complete configuration",
              1e-5);
          }
        }
        for (branch in analytic.branches(target, q)) {
          var same = true;
          for (joint in 0...q.length) {
            same = same && Math.abs(branch.q[joint] - q[joint]) < 1e-5;
            if (group.external[joint]) {
              near(branch.q[joint],
                q[joint],
                "OPW holds the requested external lattice cell",
                1e-12);
            }
          }
          original = original || same;
          final actual = numeric.forward(branch.q);
          near(materia.motion.path.PoseMath.distance(actual, target),
            0,
            "External OPW preserves TCP position in its reference",
            1e-6);
          near(materia.motion.robot.ToolFreedom.orientationError(actual, target,
            materia.motion.path.OrientationPolicy.Fixed),
            0,
            "External OPW preserves work-frame orientation",
            1e-6);
        }
        check(original, "External OPW includes the original arm branch");
      }
      check(group.numericSolveCount() == before, "External OPW uses no numeric pose queries");
    }
  }

  public function testExternalUrIk():Void {
    final model = RobotModel("ur-track-positioner");
    final root = model.addLink(Link("cell"));
    final carriage = model.addLink(Link("carriage"));
    final track = model.addJoint(Joint("track", JointType.Prismatic, root, carriage));
    track.axis = [0.8, 0.6, 0.0];
    track.limits.lower = -1;
    track.limits.upper = 1;
    final yaw = Quat.fromAxisAngle(Vec3(0, 0, 1), 0.37);
    track.parentFrameRotation = [yaw.x, yaw.y, yaw.z, yaw.w];
    final positions = [
      [0.0, 0.0, 0.089159],
      [0.0, 0.13585, 0.0],
      [0.0, -0.1197, 0.425],
      [0.0, 0.0, 0.39225],
      [0.0, 0.10915, 0.0],
      [0.0, 0.0, 0.09465]
    ];
    final axes = [[0.0, 0.0, 1.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0], [0.0, 1.0, 0.0]];
    var parent = carriage;
    for (index in 0...6) {
      final child = model.addLink(Link('arm-link-$index'));
      final joint = model.addJoint(Joint('arm-joint-$index', JointType.Revolute, parent, child));
      joint.axis = axes[index];
      joint.parentFramePosition = positions[index];
      joint.limits.lower = -2 * Math.PI;
      joint.limits.upper = 2 * Math.PI;
      parent = child;
    }
    final flange = model.addFrame(Frame("arm-flange", parent));
    flange.position = [0, 0.0823, 0];
    final work = model.addLink(Link("positioner-work"));
    final positioner = model.addJoint(Joint("positioner", JointType.Revolute, root, work));
    positioner.axis = [0, 0, 1];
    positioner.parentFramePosition = [0.25, -0.3, 0.1];
    positioner.limits.lower = -2 * Math.PI;
    positioner.limits.upper = 2 * Math.PI;
    final workFrame = model.addFrame(Frame("work-frame", work));
    workFrame.position = [0.07, 0.02, 0.15];
    final tcp = Transform3.from(Vec3(0.04, 0.02, 0.13), Quat.fromAxisAngle(Vec3(0, 1, 0), 0.2));
    for (withPositioner in [false, true]) {
      final group = materia.robot.manipulation.KinematicGroup(model, root.id, flange.id,
        withPositioner ? workFrame.id : null, tcp, {externalAxes: ["track"]});
      final analytic = materia.motion.robot.EaikAnalyticIk(group);
      final numeric = ManipulatorKinematics(group);
      final nativeSampler = materia.motion.robot.SerialCandidateSampler(group);
      check(analytic.jointCount() == (withPositioner ? 8 : 7), "UR group preserves arm and external DOFs");
      final before = group.numericSolveCount();
      final seed = [for (i in 0...group.group.count()) 0.3 * Math.sin(i + 0.4)];
      final ranges = [materia.motion.robot.ExternalAxisGrid.ExternalAxisRange(0, -0.2, 0.2, 3)];
      if (withPositioner) {
        ranges.push(materia.motion.robot.ExternalAxisGrid.ExternalAxisRange(seed.length - 1,
          -0.4,
          0.4,
          2));
      }
      final cells = materia.motion.robot.ExternalAxisGrid.sample(group, seed, ranges);
      check(cells.length == (withPositioner ? 6 : 3), "native external grid Cartesian-product count");
      for (i in 0...cells.length) {
        final cell = cells[i];
        check(cell.coordinates[0] == (withPositioner ? (i / 2).toInt() : i),
          "track lattice coordinate follows group ordering");
        if (withPositioner) check(cell.coordinates[1] == i % 2, "positioner lattice coordinate varies fastest");
        for (joint in 0...seed.length) {
          if (!group.external[joint]) {
            near(cell.q[joint],
              seed[joint],
              "native external grid retains arm joints",
              1e-12);
          }
        }
        final target = numeric.forward(cell.q);
        var found = false;
        for (branch in analytic.branches(target, cell.q)) {
          var same = true;
          for (joint in 0...seed.length) {
            if (Math.abs(branch.q[joint] - cell.q[joint]) > 1e-5) same = false;
          }
          found = found || same;
        }
        check(found, "native rotated track/positioner cell retains original UR branch");
      }
      final heldCells = materia.motion.robot.ExternalAxisGrid.sample(group, seed, []);
      check(heldCells.length == 1, "unspecified external axes become one-point rules");
      for (joint in 0...seed.length) {
        near(heldCells[0].q[joint],
          seed[joint],
          "held external cell copies complete seed",
          1e-12);
      }
      final nativeSeed = [for (i in 0...group.group.count()) 0.3 * Math.sin(i + 0.4)];
      final nativeTarget = numeric.forward(nativeSeed);
      final nativeBefore = group.numericSolveCount();
      final grid = [materia.motion.robot.ExternalAxisGrid.ExternalAxisRange(0,
        nativeSeed[0] - 0.02,
        nativeSeed[0] + 0.02,
        3)];
      if (withPositioner) {
        grid.push(materia.motion.robot.ExternalAxisGrid.ExternalAxisRange(nativeSeed.length - 1,
          nativeSeed[nativeSeed.length - 1] - 0.03,
          nativeSeed[nativeSeed.length - 1] + 0.03,
          3));
      }
      final coneAxis = group.tcpPose(nativeSeed).transformVectorVec(Vec3(0, 0, 1)).toArray();
      for (policy in [
        materia.motion.path.OrientationPolicy.Fixed,
        materia.motion.path.OrientationPolicy.FreeAboutTool,
        materia.motion.path.OrientationPolicy.Cone(materia.motion.path.Direction3.of(coneAxis), 0.1)
      ]) {
        final activeGrid = switch policy {
          case Cone(_, _):
            [for (joint in 0
              ...nativeSeed.length) if (group.external[joint])
              materia.motion.robot.ExternalAxisGrid.ExternalAxisRange(joint,
              nativeSeed[joint],
              nativeSeed[joint],
              1)];
          default:
            grid;
        };
        final candidates = nativeSampler.sample(nativeTarget, nativeSeed, policy, activeGrid,
          {rollCount: 4, tiltRings: 1, azimuthCount: 4});
        final repeated = nativeSampler.sample(nativeTarget, nativeSeed, policy, activeGrid,
          {rollCount: 4, tiltRings: 1, azimuthCount: 4});
        check(candidates.length == repeated.length, "serial candidate counts are deterministic");
        check(candidates.length > 0, "combined native serial sampler has candidates");
        var original = false;
        for (index in 0...candidates.length) {
          final candidate = candidates[index];
          final again = repeated[index];
          check(candidate.branch == again.branch && candidate.singular == again.singular
            && candidate.roll == again.roll && candidate.tilt == again.tilt && candidate.azimuth == again.azimuth,
            "serial branch and orientation coordinates are deterministic");
          for (joint in 0...candidate.q.length) {
            near(candidate.q[joint], again.q[joint], "serial candidate joints are deterministic", 1e-12);
            check(candidate.wraps[joint] == again.wraps[joint], "serial candidate wraps are deterministic");
            final bound = group.group.limitsOf(joint);
            check(candidate.q[joint] >= bound.lower - 1e-9 && candidate.q[joint] <= bound.upper + 1e-9,
              "combined serial lifts satisfy all compiled bounds");
            if (group.external[joint]) {
              check(candidate.wraps[joint] == 0,
                "external lattice coordinates are never independently lifted");
            }
          }
          for (axis in 0...candidate.external.length) {
            check(candidate.external[axis] == again.external[axis], "serial external coordinates are deterministic");
            final range = activeGrid[axis];
            final fraction = range.points == 1 ? 0.0 : candidate.external[axis] / (range.points - 1);
            near(candidate.q[range.joint],
              range.lower + (range.upper - range.lower) * fraction,
              "serial external coordinates match their values",
              1e-12);
          }
          var same = true;
          for (joint in 0...nativeSeed.length) {
            if (Math.abs(candidate.q[joint] - nativeSeed[joint])
              > 1e-5) {
              same = false;
            }
          }
          original = original || same;
          final actual = numeric.forward(candidate.q);
          near(materia.motion.path.PoseMath.distance(actual, nativeTarget),
            0,
            "exported serial native candidate task position",
            1e-6);
          near(materia.motion.robot.ToolFreedom.orientationError(actual, nativeTarget, policy),
            0,
            "exported serial native candidate orientation",
            1e-6);
        }
        switch policy {
          case Cone(_, _):
          default:
            check(original, "combined native serial sampling retains the original centre-cell branch");
        }
      }
      check(group.numericSolveCount() == nativeBefore, "combined serial native sampler uses no numeric IK");
      final ruleEnd = nativeSeed.copy();
      ruleEnd[0] += 0.005;
      if (withPositioner) ruleEnd[ruleEnd.length - 1] += 0.005;
      final pathRequest = PathRequest([0.0, 0.01],
        [nativeTarget, numeric.forward(ruleEnd)],
        nativeSeed,
        IkTolerance(1e-6, 1e-6),
        [for (_ in nativeSeed) 0.5],
        [for (_ in nativeSeed) 1.0]);
      final options = materia.motion.robot.CandidateProblem.CandidateSamplingOptions(4, 1, 4, true,
        {externalRule: (index,
        distance,
        target) -> {
          final q = index == 0 ? nativeSeed : ruleEnd;
          return [for (joint in 0
            ...q.length) if (group.external[joint]) materia.motion.robot.ExternalAxisGrid.ExternalAxisRange(joint,
            q[joint],
            q[joint],
            1)];
        }
      });
      final pathProblem = materia.motion.robot.CandidateProblem(group, pathRequest, options);
      final boundedExternalProblem = materia.motion.robot.CandidateProblem(group, pathRequest, options, true);
      check(boundedExternalProblem.samples[0].candidates.length == 1
        && boundedExternalProblem.samples[1].candidates.length > 0,
        "bounded serial construction preserves moving external rules");
      final broadPinnedOptions = materia.motion.robot.CandidateProblem.CandidateSamplingOptions(1, 1, 1, true,
        {externalRanges: grid});
      final broadPinnedProblem = materia.motion.robot.CandidateProblem(group, pathRequest, broadPinnedOptions, true);
      check(broadPinnedProblem.samples[0].candidates.length == 1,
        "bounded pinned construction accepts an authored external grid wider than the joint window");
      check(pathProblem.samples[0].candidates.length == 1 && pathProblem.samples[1].candidates.length > 0,
        "per-sample external rules build a populated path ladder");
      for (candidate in pathProblem.samples[1].candidates) {
        for (joint in 0...ruleEnd.length) {
          if (group.external[joint]) {
            near(candidate.q[joint],
              ruleEnd[joint],
              "path ladder holds the per-sample external rule",
              1e-12);
          }
        }
      }

      checkMovingExternalRefinement(group, pathProblem, nativeSeed);

      for (sample in 0...30) {
        final q = [for (joint in 0...group.group.count())(joint
          == 0 ? 0.8 : 1.4) * Math.sin((sample + 1) * (joint + 1) * 1.618)];
        final target = numeric.forward(q);
        var original = false;
        near(materia.motion.path.PoseMath.distance(analytic.forward(q), target),
          0,
          "External UR analytic FK matches the compiled full-group model",
          1e-6);
        for (branch in analytic.branches(target, q)) {
          var same = true;
          for (joint in 0...q.length) {
            same = same && Math.abs(branch.q[joint] - q[joint]) < 1e-5;
            if (group.external[joint]) {
              near(branch.q[joint],
                q[joint],
                "UR holds the requested external lattice cell",
                1e-12);
            }
          }
          original = original || same;
          final actual = numeric.forward(branch.q);
          near(materia.motion.path.PoseMath.distance(actual, target),
            0,
            "External UR preserves TCP position in its reference",
            1e-6);
          near(materia.motion.robot.ToolFreedom.orientationError(actual, target,
            materia.motion.path.OrientationPolicy.Fixed),
            0,
            "External UR preserves work-frame orientation",
            1e-6);
        }
        check(original, "External UR includes the original arm branch");
      }
      check(group.numericSolveCount() == before, "External UR uses no numeric pose queries");
    }
  }

  function checkMovingExternalRefinement(group:materia.robot.manipulation.KinematicGroup,
      pathProblem:materia.motion.robot.CandidateProblem,
      nativeSeed:Array<Float>):Void {
    final numeric = ManipulatorKinematics(group);
    final selected = materia.motion.robot.StructuredLadder.search(pathProblem);
    check(selected.diagnostic == null, "moving external axes have a connected analytic route");
    final refiner = materia.motion.robot.AnalyticPathRefiner(group, pathProblem, selected);
    // Independent full-model FK differences supply task rates. Arm joints
    // remain constant while the track and optional work frame move together.
    function externalPose(s:Float):Transform3 {
      final q = nativeSeed.copy();
      for (j in 0...q.length) {
        if (group.external[j]) q[j] += 0.5 * s;
      }
      return numeric.forward(q);
    }
    var refinedSeed = nativeSeed.copy();
    final h = 1e-4;
    for (i in 0...11) {
      final s = 0.001 * i;
      final p = externalPose(s);
      final minus = externalPose(s - h);
      final plus = externalPose(s + h);
      final omega = poseRotationDelta(minus, plus, 1 / (2 * h));
      final omegaBefore = poseRotationDelta(externalPose(s - 2 * h), p, 1 / (2 * h));
      final omegaAfter = poseRotationDelta(p, externalPose(s + 2 * h), 1 / (2 * h));
      final velocity = [(plus.x - minus.x) / (2 * h),
        (plus.y - minus.y) / (2 * h), (plus.z - minus.z) / (2 * h)].concat(omega);
      final acceleration = [
        (plus.x - 2 * p.x + minus.x) / (h * h),
        (plus.y - 2 * p.y + minus.y) / (h * h),
        (plus.z - 2 * p.z + minus.z) / (h * h)
      ].concat([for (k in 0...3)(omegaAfter[k] - omegaBefore[k]) / (2 * h)]);
      refinedSeed = refiner.sample(s, p, materia.motion.path.OrientationPolicy.Fixed, refinedSeed).q;
      final derivatives = refiner.refinedDerivatives(s,
        refinedSeed,
        p,
        materia.motion.path.OrientationPolicy.Fixed,
        velocity,
        acceleration);
      for (j in 0...refinedSeed.length) {
        near(refinedSeed[j],
          nativeSeed[j] + (group.external[j] ? 0.5 * s : 0),
          "moving-frame refinement preserves the selected arm configuration",
          1e-6);
        near(derivatives.first[j],
          group.external[j] ? 0.5 : 0,
          "moving-frame differential rates separate arm and external motion",
          1e-6);
        near(derivatives.second[j], 0, "moving-frame differential acceleration cancels reference curvature", 1e-4);
      }
    }
  }

  public function testNumericBranchFallback():Void {
    final fixture = buildSevenAxisArmFixture();
    final fallback = materia.motion.robot.NumericBranchIk(fixture.arm,
      "seven-axis test arm",
      IkTolerance(1e-6, 1e-6, 60));
    check(fallback.family() == "numeric-fallback" && fallback.diagnostic.contains("seven-axis test arm"),
      "unsupported geometry has an explicit numeric fallback diagnostic");
    final q = [for (i in 0...7) 0.3 * Math.sin(i + 0.4)];
    check(materia.motion.robot.BranchIk.of(fixture.arm).family() == "numeric-fallback",
      "unsupported model selects the numeric fallback");
    final target = fallback.forward(q);
    final first = fallback.branchesFromNeighbours(target, [q, q], q);
    final second = fallback.branchesFromNeighbours(target,
      [q, q],
      q);
    check(first.length > 0 && first.length == second.length,
      "numeric fallback is deterministic and keeps the neighbour solution");
    for (i in 0...first.length) {
      check(first[i].branch == second[i].branch, "numeric fallback seed identity is deterministic");
      check(!first[i].singularityKnown, "numeric fallback reports singularity classification as unknown");
      near(materia.motion.path.PoseMath.distance(fallback.forward(first[i].q), target),
        0,
        "numeric fallback satisfies task position",
        1e-6);
      near(materia.motion.robot.ToolFreedom.orientationError(fallback.forward(first[i].q),
        target,
        materia.motion.path.OrientationPolicy.Fixed),
        0,
        "numeric fallback satisfies task orientation",
        1e-6);
      for (j in 0...7) near(first[i].q[j], second[i].q[j], "numeric fallback deterministic joints", 1e-9);
      for (j in 0...i) {
        var distance = 0.0;
        for (k in 0...7) distance += Math.pow(first[i].q[k] - first[j].q[k], 2);
        check(Math.sqrt(distance) >= 1e-3, "numeric fallback deduplicates neighbour seeds");
      }
    }
    final sevenStart = [0.2, -0.8, 0.6, -0.4, 0.5, 0.3, -0.2];
    final sevenEnd = sevenStart.copy();
    sevenEnd[0] += 0.01;
    final sevenSolver = ManipulatorKinematics(fixture.arm);
    final sevenLine = PoseLine(PoseWaypoint(sevenSolver.forward(sevenStart), 1e-6, 1e-6),
      PoseWaypoint(sevenSolver.forward(sevenEnd), 1e-6, 1e-6),
      materia.motion.path.OrientationPolicy.Interpolated,
      0.1,
      0.1);
    final sevenPath = PosePath("task",
      [sevenLine]);
    final sevenDistances = [for (i in 0...5) sevenPath.length() * i / 4];
    final sevenRequest = PathRequest(sevenDistances,
      [for (s in sevenDistances) sevenPath.poseAt(s)],
      sevenStart,
      IkTolerance(1e-6, 1e-6),
      [for (_ in sevenStart) 0.5],
      [for (_ in sevenStart) 1.0]);
    final sevenPlanner = materia.motion.robot.StructuredJointPathPlanner(fixture.arm);
    final sevenSamples = sevenPlanner.plan(sevenPath, sevenRequest);
    check(sevenSamples.jointCount == 7, "numeric refinement prescribes internal redundancy for a seven-axis arm");
    for (i in 0...sevenDistances.length) {
      near(materia.motion.path.PoseMath.distance(sevenSolver.forward(sevenSamples.q[i]),
        sevenPath.poseAt(sevenDistances[i])),
        0,
        "seven-axis differential refinement preserves authored task geometry",
        1e-6);
    }
    final sevenMid = 2;
    final sevenQ = sevenSamples.q[sevenMid];
    final sevenRate = sevenSamples.qPrime[sevenMid];
    final sevenCurve = sevenSamples.qDoublePrime[sevenMid];
    final sevenStep = 1e-5;
    function sevenDerivativePose(offset:Float):Transform3 return sevenSolver.forward([for (j in 0...7)
      sevenQ[j]
      + offset * sevenRate[j] + 0.5 * offset * offset * sevenCurve[j]]);
    final sevenCentre = sevenDerivativePose(0);
    final sevenMinus = sevenDerivativePose(-sevenStep);
    final sevenPlus = sevenDerivativePose(sevenStep);
    final sevenTask = sevenLine.derivativesAt(sevenDistances[sevenMid]);
    final sevenLinear = [
      (sevenPlus.x - sevenMinus.x) / (2 * sevenStep),
      (sevenPlus.y - sevenMinus.y) / (2 * sevenStep),
      (sevenPlus.z - sevenMinus.z) / (2 * sevenStep)
    ];
    final sevenSecond = [
      (sevenPlus.x - 2 * sevenCentre.x + sevenMinus.x) / (sevenStep * sevenStep),
      (sevenPlus.y - 2 * sevenCentre.y + sevenMinus.y) / (sevenStep * sevenStep),
      (sevenPlus.z - 2 * sevenCentre.z + sevenMinus.z) / (sevenStep * sevenStep)
    ];
    final sevenAngular = poseRotationDelta(sevenMinus, sevenPlus, 1 / (2 * sevenStep));
    final sevenAngularBefore = poseRotationDelta(sevenDerivativePose(-2 * sevenStep), sevenCentre, 1 / (2 * sevenStep));
    final sevenAngularAfter = poseRotationDelta(sevenCentre, sevenDerivativePose(2 * sevenStep), 1 / (2 * sevenStep));
    for (axis in 0...3) {
      near(sevenLinear[axis],
        sevenTask.linear[axis],
        "seven-axis rates recover task velocity through independent FK",
        1e-5);
      near(sevenSecond[axis],
        sevenTask.linearSecond[axis],
        "seven-axis curvature recovers task acceleration through independent FK",
        1e-3);
      near(sevenAngular[axis], sevenTask.angular[axis], "seven-axis rates recover task angular velocity", 1e-5);
      near((sevenAngularAfter[axis] - sevenAngularBefore[axis]) / (2 * sevenStep),
        sevenTask.angularSecond[axis],
        "seven-axis curvature recovers task angular acceleration",
        1e-3);
    }
    final sevenTimed = ToppraPathTiming().time(sevenSamples,
      PathTimingLimits([for (_ in sevenStart) 1.0], [for (_ in sevenStart) 2.0]));
    try {
      final sevenDuration = sevenTimed.trajectory.durationSeconds();
      check(sevenDuration > 0, "internally redundant refinement succeeds in TOPP-RA");
      final sevenFinal = sevenTimed.trajectory.evaluate(sevenDuration);
      for (j in 0...7) {
        near(sevenFinal.positions[j],
          sevenSamples.q[sevenSamples.q.length - 1][j],
          "timed seven-axis path reaches its refined endpoint",
          1e-6);
      }
      final sevenBounds = ValidationLimits(7, Int64.ofInt(0), Int64.ofInt(0));
      for (j in 0...7) {
        final bound = fixture.arm.group.limitsOf(j);
        sevenBounds.position(j, bound.lower, bound.upper);
        sevenBounds.velocity(j, 1.00001);
        sevenBounds.acceleration(j, 2.00001);
      }
      check(!sevenTimed.trajectory.validate(sevenBounds).hasFailure(),
        "timed seven-axis path passes native extrema limits");
    } catch (error:Exception) {
      sevenTimed.releaseDistanceMap();
      sevenTimed.trajectory.dispose();
      throw error;
    }
    sevenTimed.releaseDistanceMap();
    sevenTimed.trajectory.dispose();
    final unsupportedFixture = buildContractArmFixture();
    // A skew wrist alone remains a known EAIK three-parallel-axis family.
    // Use a genuinely generic six-axis chain to exercise explicit fallback.
    final axes = [
      [1.0, 0, 0],
      [0.0, 1, 0],
      [0.0, 0, 1],
      [1.0 / Math.sqrt(2), 1.0 / Math.sqrt(2), 0],
      [1.0 / Math.sqrt(2), 0, 1.0 / Math.sqrt(2)],
      [0.0, 1.0 / Math.sqrt(2), 1.0 / Math.sqrt(2)]
    ];
    for (i in 0...6) unsupportedFixture.arm.robot.joints[i].axis = axes[i];
    final unsupported = materia.robot.manipulation.KinematicGroup(unsupportedFixture.arm.robot,
      unsupportedFixture.arm.rootLink,
      unsupportedFixture.arm.flangeFrame);
    check(materia.motion.robot.BranchIk.of(unsupported).family() == "numeric-fallback",
      "unknown EAIK decomposition retains explicit numeric fallback");
    final unsupportedSolver = ManipulatorKinematics(unsupported);
    final seed = [0.2, -0.8, 0.6, -0.4, 0.5, 0.3];
    final goal = seed.copy();
    goal[0] += 0.01;
    final line = PoseLine(PoseWaypoint(unsupportedSolver.forward(seed), 1e-6, 1e-6),
      PoseWaypoint(unsupportedSolver.forward(goal), 1e-6, 1e-6),
      materia.motion.path.OrientationPolicy.Interpolated,
      0.1,
      0.1);
    final path = PosePath("task", [line]);
    final distances = [for (i in 0...5) path.length() * i / 4];
    final numericRequest = PathRequest(distances,
      [for (s in distances) path.poseAt(s)],
      seed,
      IkTolerance(1e-6, 1e-6),
      [for (_ in seed) 0.5],
      [for (_ in seed) 1.0]);
    final numericPlanner = materia.motion.robot.StructuredJointPathPlanner(unsupported);
    final numericPath = numericPlanner.plan(path, numericRequest);
    check(numericPlanner.fallbackDiagnostic != null,
      "numeric path planner retains the unsupported-geometry diagnostic");
    for (i in 0...distances.length) {
      near(materia.motion.path.PoseMath.distance(unsupportedSolver.forward(numericPath.q[i]),
        path.poseAt(distances[i])),
        0,
        "numeric continuation refinement preserves authored geometry",
        1e-6);
    }
    final freeNumeric = PathRequest([0.0, 0.02],
      [unsupportedSolver.forward(seed), unsupportedSolver.forward(goal)],
      seed,
      IkTolerance(1e-6, 1e-6, 60),
      [for (_ in seed) 0.5],
      [for (_ in seed) 1.0],
      {
        maxCandidates: 48,
        freedoms: [
          materia.motion.path.OrientationPolicy.FreeAboutTool,
          materia.motion.path.OrientationPolicy.FreeAboutTool
        ]
      });
    final finiteNumeric = materia.motion.robot.CandidateProblem(unsupported,
      freeNumeric,
      materia.motion.robot.CandidateProblem.CandidateSamplingOptions(4, 3, 8, false));
    for (layer in finiteNumeric.samples) {
      check(layer.candidates.length > 0, "numeric reduced task retains reachable lattice states");
      final cells = materia.motion.robot.OrientationLattice.sample(layer.lattice, layer.freedom, 4, 3, 8);
      for (candidate in layer.candidates) {
        check(candidate.roll >= 0 && candidate.roll < 4, "numeric states retain explicit roll cell coordinates");
        near(materia.motion.path.PoseMath.angle(unsupportedSolver.forward(candidate.q), cells[candidate.roll].pose),
          0,
          "numeric fallback solves the declared orientation cell",
          2e-6);
      }
    }
    final cell = buildWorkcellFixture();
    final held = materia.motion.robot.NumericBranchIk(cell.group, "test external arm", IkTolerance(1e-6, 1e-6, 30));
    final complete = [for (i in 0...cell.group.group.count()) 0.1 * Math.sin(i + 0.3)];
    final candidates = held.branches(held.forward(complete), complete);
    check(candidates.length > 0, "numeric fallback accepts an external lattice cell");
    final changedExternal = complete.copy();
    for (i in 0...complete.length) {
      if (cell.group.external[i]) changedExternal[i] += 0.01;
    }
    final solveBefore = cell.group.numericSolveCount();
    final deduplicated = held.branchesFromNeighbours(held.forward(complete),
      [complete, changedExternal, complete.copy()],
      complete,
      null,
      false);
    check(cell.group.numericSolveCount() - solveBefore == 1,
      "held external cells collapse identical numeric seeds before solving");
    check(deduplicated.length == 1 && deduplicated[0].branch == 0,
      "collapsed numeric seeds retain the first original identity");

    for (candidate in candidates) {
      for (i in 0...complete.length) {
        if (cell.group.external[i]) {
          near(candidate.q[i],
            complete[i],
            "numeric fallback holds external coordinates",
            1e-12);
        }
      }
    }
  }
}
