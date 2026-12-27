import RobotKitRuntime;
import motionkit.kinematics.IkTolerance;
import motionkit.kinematics.PathRequest;
import motionkit.path.OrientationPolicy;
import motionkit.path.PoseLine;
import motionkit.path.PosePath;
import motionkit.path.PoseWaypoint;
import motionkit.planner.PathTimingLimits;
import motionkit.planner.ToppraPathTiming;
import motionkit.robot.EaikKinematics;
import motionkit.robot.ManipulatorKinematics;
import motionkit.testing.MotionKitTestSupport;
import motionkit.trajectory.ValidationLimits;
import robotkit.model.Frame;
import robotkit.model.Joint;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;

/** Arms on moving bases and positioners: closed-form inverses and the numeric fallback. */
class ExternalIkTests extends MotionKitTestSupport {
  public function new() {
    super();
  }

  public function testExternalOpwIk():Void {
    var model = new RobotModel("opw-track-positioner");
    var root = model.addLink(new Link("cell")), carriage = model.addLink(new Link("carriage"));
    var track = model.addJoint(new Joint("track", JointType.Prismatic, root, carriage));
    track.axis = [0.8, 0.6, 0.0];
    track.limits.lower = -1;
    track.limits.upper = 1;
    var yaw = Quat.fromAxisAngle(new Vec3(0, 0, 1), 0.37);
    track.parentFrameRotation = [yaw.x, yaw.y, yaw.z, yaw.w];
    var positions = [
      [0.0, 0.0, 0.0],
      [0.1, 0.0, 0.615],
      [0.0, 0.0, 0.705],
      [-0.135, 0.0, 0.755],
      [0.0, 0.0, 0.0],
      [0.0, 0.0, 0.0]
    ];
    var axes = [[0.0, 0.0, 1.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]];
    var parent = carriage;
    for (index in 0...6) {
      var child = model.addLink(new Link('arm-link-$index'));
      var joint = model.addJoint(new Joint('arm-joint-$index', JointType.Revolute, parent, child));
      joint.axis = axes[index];
      joint.parentFramePosition = positions[index];
      joint.limits.lower = -2 * Math.PI;
      joint.limits.upper = 2 * Math.PI;
      parent = child;
    }
    var flange = model.addFrame(new Frame("arm-flange", parent));
    flange.position = [0, 0, 0.085];
    var work = model.addLink(new Link("positioner-work"));
    var positioner = model.addJoint(new Joint("positioner", JointType.Revolute, root, work));
    positioner.axis = [0, 0, 1];
    positioner.parentFramePosition = [0.25, -0.3, 0.1];
    positioner.limits.lower = -2 * Math.PI;
    positioner.limits.upper = 2 * Math.PI;
    var workFrame = model.addFrame(new Frame("work-frame", work));
    workFrame.position = [0.07, 0.02, 0.15];
    var tcp = Transform3.from(new Vec3(0.04, 0.02, 0.13), Quat.fromAxisAngle(new Vec3(0, 1, 0), 0.2));
    for (withPositioner in [false, true]) {
      var group = new robotkit.manipulation.KinematicGroup(model,
        root.id,
        flange.id,
        withPositioner ? workFrame.id : null,
        tcp,
        null,
        ["track"]);
      var analytic = new EaikKinematics(group);
      var numeric = new ManipulatorKinematics(group);
      var nativeSampler = new motionkit.robot.SerialCandidateSampler(group);
      check(analytic.jointCount() == (withPositioner ? 8 : 7), "OPW group preserves arm and external DOFs");
      var before = group.numericSolveCount();
      var nativeSeed = [for (i in 0...group.group.count()) 0.3 * Math.sin(i + 0.4)];
      var nativeTarget = numeric.forward(nativeSeed);
      var nativeBefore = group.numericSolveCount();
      var grid = [new motionkit.robot.ExternalAxisGrid.ExternalAxisRange(0,
        nativeSeed[0] - 0.02,
        nativeSeed[0] + 0.02,
        3)];
      if (withPositioner) {
        grid.push(new motionkit.robot.ExternalAxisGrid.ExternalAxisRange(nativeSeed.length - 1,
          nativeSeed[nativeSeed.length - 1] - 0.03,
          nativeSeed[nativeSeed.length - 1] + 0.03,
          3));
      }
      var coneAxis = group.tcpPose(nativeSeed).transformVectorVec(new Vec3(0, 0, 1)).toArray();
      for (policy in [
        motionkit.path.OrientationPolicy.Fixed,
        motionkit.path.OrientationPolicy.FreeAboutTool,
        motionkit.path.OrientationPolicy.Cone(motionkit.path.Direction3.of(coneAxis), 0.1)
      ]) {
        var activeGrid = switch policy {
          case Cone(_, _):
            [for (joint in 0
              ...nativeSeed.length) if (group.external[joint])
              new motionkit.robot.ExternalAxisGrid.ExternalAxisRange(joint,
              nativeSeed[joint],
              nativeSeed[joint],
              1)];
          default:
            grid;
        };
        var candidates = nativeSampler.sample(nativeTarget, nativeSeed, policy, activeGrid, 4, 1, 4);
        var repeated = nativeSampler.sample(nativeTarget, nativeSeed, policy, activeGrid, 4, 1, 4);
        check(candidates.length == repeated.length, "serial candidate counts are deterministic");
        check(candidates.length > 0, "combined native serial sampler has candidates");
        var original = false;
        for (index in 0...candidates.length) {
          var candidate = candidates[index], again = repeated[index];
          check(candidate.branch == again.branch && candidate.singular == again.singular
            && candidate.roll == again.roll && candidate.tilt == again.tilt && candidate.azimuth == again.azimuth,
            "serial branch and orientation coordinates are deterministic");
          for (joint in 0...candidate.q.length) {
            near(candidate.q[joint], again.q[joint], "serial candidate joints are deterministic", 1e-12);
            check(candidate.wraps[joint] == again.wraps[joint], "serial candidate wraps are deterministic");
            var bound = group.group.limitsOf(joint);
            check(candidate.q[joint] >= bound.lower - 1e-9 && candidate.q[joint] <= bound.upper + 1e-9,
              "combined serial lifts satisfy all compiled bounds");
            if (group.external[joint]) {
              check(candidate.wraps[joint] == 0,
                "external lattice coordinates are never independently lifted");
            }
          }
          for (axis in 0...candidate.external.length) {
            check(candidate.external[axis] == again.external[axis], "serial external coordinates are deterministic");
            var range = activeGrid[axis];
            var fraction = range.points == 1 ? 0.0 : candidate.external[axis] / (range.points - 1);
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
          var actual = numeric.forward(candidate.q);
          near(motionkit.path.PoseMath.distance(actual, nativeTarget),
            0,
            "exported serial native candidate task position",
            1e-6);
          near(motionkit.robot.ToolFreedom.orientationError(actual, nativeTarget, policy),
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
      var ruleEnd = nativeSeed.copy();
      ruleEnd[0] += 0.005;
      if (withPositioner) ruleEnd[ruleEnd.length - 1] += 0.005;
      var pathRequest = new PathRequest([0.0, 0.01],
        [nativeTarget, numeric.forward(ruleEnd)],
        nativeSeed,
        new IkTolerance(1e-6, 1e-6),
        [for (_ in nativeSeed) 0.5],
        [for (_ in nativeSeed) 1.0]);
      var options = new motionkit.robot.CandidateProblem.CandidateSamplingOptions(4, 1, 4, true, null, (index,
        distance,
        target) -> {
          var q = index == 0 ? nativeSeed : ruleEnd;
          return [for (joint in 0
            ...q.length) if (group.external[joint]) new motionkit.robot.ExternalAxisGrid.ExternalAxisRange(joint,
            q[joint],
            q[joint],
            1)];
        });
      var pathProblem = new motionkit.robot.CandidateProblem(group, pathRequest, options);
      var boundedExternalProblem = new motionkit.robot.CandidateProblem(group, pathRequest, options, true);
      check(boundedExternalProblem.samples[0].candidates.length == 1
        && boundedExternalProblem.samples[1].candidates.length > 0,
        "bounded serial construction preserves moving external rules");
      var broadPinnedOptions = new motionkit.robot.CandidateProblem.CandidateSamplingOptions(1, 1, 1, true, grid);
      var broadPinnedProblem = new motionkit.robot.CandidateProblem(group, pathRequest, broadPinnedOptions, true);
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
        var q = [for (joint in 0...group.group.count())(joint
          == 0 ? 0.8 : 1.4) * Math.sin((sample + 1) * (joint + 1) * 1.618)];
        var target = numeric.forward(q), original = false;
        near(motionkit.path.PoseMath.distance(analytic.forward(q), target),
          0,
          "External OPW analytic FK matches the compiled full-group model",
          1e-6);
        if (sample == 0) {
          var solved = analytic.solvePose(target, q, new IkTolerance(1e-6, 1e-6));
          check(solved != null, "External OPW KinematicsSolver interface returns a branch");
          var answer:Array<Float> = solved ?? throw new Exception("Missing IK solution");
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
          var actual = numeric.forward(branch.q);
          near(motionkit.path.PoseMath.distance(actual, target),
            0,
            "External OPW preserves TCP position in its reference",
            1e-6);
          near(motionkit.robot.ToolFreedom.orientationError(actual, target, motionkit.path.OrientationPolicy.Fixed),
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
    var model = new RobotModel("ur-track-positioner");
    var root = model.addLink(new Link("cell")), carriage = model.addLink(new Link("carriage"));
    var track = model.addJoint(new Joint("track", JointType.Prismatic, root, carriage));
    track.axis = [0.8, 0.6, 0.0];
    track.limits.lower = -1;
    track.limits.upper = 1;
    var yaw = Quat.fromAxisAngle(new Vec3(0, 0, 1), 0.37);
    track.parentFrameRotation = [yaw.x, yaw.y, yaw.z, yaw.w];
    var positions = [
      [0.0, 0.0, 0.089159],
      [0.0, 0.13585, 0.0],
      [0.0, -0.1197, 0.425],
      [0.0, 0.0, 0.39225],
      [0.0, 0.10915, 0.0],
      [0.0, 0.0, 0.09465]
    ];
    var axes = [[0.0, 0.0, 1.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0], [0.0, 1.0, 0.0]];
    var parent = carriage;
    for (index in 0...6) {
      var child = model.addLink(new Link('arm-link-$index'));
      var joint = model.addJoint(new Joint('arm-joint-$index', JointType.Revolute, parent, child));
      joint.axis = axes[index];
      joint.parentFramePosition = positions[index];
      joint.limits.lower = -2 * Math.PI;
      joint.limits.upper = 2 * Math.PI;
      parent = child;
    }
    var flange = model.addFrame(new Frame("arm-flange", parent));
    flange.position = [0, 0.0823, 0];
    var work = model.addLink(new Link("positioner-work"));
    var positioner = model.addJoint(new Joint("positioner", JointType.Revolute, root, work));
    positioner.axis = [0, 0, 1];
    positioner.parentFramePosition = [0.25, -0.3, 0.1];
    positioner.limits.lower = -2 * Math.PI;
    positioner.limits.upper = 2 * Math.PI;
    var workFrame = model.addFrame(new Frame("work-frame", work));
    workFrame.position = [0.07, 0.02, 0.15];
    var tcp = Transform3.from(new Vec3(0.04, 0.02, 0.13), Quat.fromAxisAngle(new Vec3(0, 1, 0), 0.2));
    for (withPositioner in [false, true]) {
      var group = new robotkit.manipulation.KinematicGroup(model,
        root.id,
        flange.id,
        withPositioner ? workFrame.id : null,
        tcp,
        null,
        ["track"]);
      var analytic = new motionkit.robot.EaikAnalyticIk(group);
      var numeric = new ManipulatorKinematics(group);
      var nativeSampler = new motionkit.robot.SerialCandidateSampler(group);
      check(analytic.jointCount() == (withPositioner ? 8 : 7), "UR group preserves arm and external DOFs");
      var before = group.numericSolveCount();
      var seed = [for (i in 0...group.group.count()) 0.3 * Math.sin(i + 0.4)];
      var ranges = [new motionkit.robot.ExternalAxisGrid.ExternalAxisRange(0, -0.2, 0.2, 3)];
      if (withPositioner) {
        ranges.push(new motionkit.robot.ExternalAxisGrid.ExternalAxisRange(seed.length - 1,
          -0.4,
          0.4,
          2));
      }
      var cells = motionkit.robot.ExternalAxisGrid.sample(group, seed, ranges);
      check(cells.length == (withPositioner ? 6 : 3), "native external grid Cartesian-product count");
      for (i in 0...cells.length) {
        var cell = cells[i];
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
        var target = numeric.forward(cell.q), found = false;
        for (branch in analytic.branches(target, cell.q)) {
          var same = true;
          for (joint in 0...seed.length) {
            if (Math.abs(branch.q[joint] - cell.q[joint]) > 1e-5) same = false;
          }
          found = found || same;
        }
        check(found, "native rotated track/positioner cell retains original UR branch");
      }
      var heldCells = motionkit.robot.ExternalAxisGrid.sample(group, seed, []);
      check(heldCells.length == 1, "unspecified external axes become one-point rules");
      for (joint in 0...seed.length) {
        near(heldCells[0].q[joint],
          seed[joint],
          "held external cell copies complete seed",
          1e-12);
      }
      var nativeSeed = [for (i in 0...group.group.count()) 0.3 * Math.sin(i + 0.4)];
      var nativeTarget = numeric.forward(nativeSeed);
      var nativeBefore = group.numericSolveCount();
      var grid = [new motionkit.robot.ExternalAxisGrid.ExternalAxisRange(0,
        nativeSeed[0] - 0.02,
        nativeSeed[0] + 0.02,
        3)];
      if (withPositioner) {
        grid.push(new motionkit.robot.ExternalAxisGrid.ExternalAxisRange(nativeSeed.length - 1,
          nativeSeed[nativeSeed.length - 1] - 0.03,
          nativeSeed[nativeSeed.length - 1] + 0.03,
          3));
      }
      var coneAxis = group.tcpPose(nativeSeed).transformVectorVec(new Vec3(0, 0, 1)).toArray();
      for (policy in [
        motionkit.path.OrientationPolicy.Fixed,
        motionkit.path.OrientationPolicy.FreeAboutTool,
        motionkit.path.OrientationPolicy.Cone(motionkit.path.Direction3.of(coneAxis), 0.1)
      ]) {
        var activeGrid = switch policy {
          case Cone(_, _):
            [for (joint in 0
              ...nativeSeed.length) if (group.external[joint])
              new motionkit.robot.ExternalAxisGrid.ExternalAxisRange(joint,
              nativeSeed[joint],
              nativeSeed[joint],
              1)];
          default:
            grid;
        };
        var candidates = nativeSampler.sample(nativeTarget, nativeSeed, policy, activeGrid, 4, 1, 4);
        var repeated = nativeSampler.sample(nativeTarget, nativeSeed, policy, activeGrid, 4, 1, 4);
        check(candidates.length == repeated.length, "serial candidate counts are deterministic");
        check(candidates.length > 0, "combined native serial sampler has candidates");
        var original = false;
        for (index in 0...candidates.length) {
          var candidate = candidates[index], again = repeated[index];
          check(candidate.branch == again.branch && candidate.singular == again.singular
            && candidate.roll == again.roll && candidate.tilt == again.tilt && candidate.azimuth == again.azimuth,
            "serial branch and orientation coordinates are deterministic");
          for (joint in 0...candidate.q.length) {
            near(candidate.q[joint], again.q[joint], "serial candidate joints are deterministic", 1e-12);
            check(candidate.wraps[joint] == again.wraps[joint], "serial candidate wraps are deterministic");
            var bound = group.group.limitsOf(joint);
            check(candidate.q[joint] >= bound.lower - 1e-9 && candidate.q[joint] <= bound.upper + 1e-9,
              "combined serial lifts satisfy all compiled bounds");
            if (group.external[joint]) {
              check(candidate.wraps[joint] == 0,
                "external lattice coordinates are never independently lifted");
            }
          }
          for (axis in 0...candidate.external.length) {
            check(candidate.external[axis] == again.external[axis], "serial external coordinates are deterministic");
            var range = activeGrid[axis];
            var fraction = range.points == 1 ? 0.0 : candidate.external[axis] / (range.points - 1);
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
          var actual = numeric.forward(candidate.q);
          near(motionkit.path.PoseMath.distance(actual, nativeTarget),
            0,
            "exported serial native candidate task position",
            1e-6);
          near(motionkit.robot.ToolFreedom.orientationError(actual, nativeTarget, policy),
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
      var ruleEnd = nativeSeed.copy();
      ruleEnd[0] += 0.005;
      if (withPositioner) ruleEnd[ruleEnd.length - 1] += 0.005;
      var pathRequest = new PathRequest([0.0, 0.01],
        [nativeTarget, numeric.forward(ruleEnd)],
        nativeSeed,
        new IkTolerance(1e-6, 1e-6),
        [for (_ in nativeSeed) 0.5],
        [for (_ in nativeSeed) 1.0]);
      var options = new motionkit.robot.CandidateProblem.CandidateSamplingOptions(4, 1, 4, true, null, (index,
        distance,
        target) -> {
          var q = index == 0 ? nativeSeed : ruleEnd;
          return [for (joint in 0
            ...q.length) if (group.external[joint]) new motionkit.robot.ExternalAxisGrid.ExternalAxisRange(joint,
            q[joint],
            q[joint],
            1)];
        });
      var pathProblem = new motionkit.robot.CandidateProblem(group, pathRequest, options);
      var boundedExternalProblem = new motionkit.robot.CandidateProblem(group, pathRequest, options, true);
      check(boundedExternalProblem.samples[0].candidates.length == 1
        && boundedExternalProblem.samples[1].candidates.length > 0,
        "bounded serial construction preserves moving external rules");
      var broadPinnedOptions = new motionkit.robot.CandidateProblem.CandidateSamplingOptions(1, 1, 1, true, grid);
      var broadPinnedProblem = new motionkit.robot.CandidateProblem(group, pathRequest, broadPinnedOptions, true);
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
        var q = [for (joint in 0...group.group.count())(joint
          == 0 ? 0.8 : 1.4) * Math.sin((sample + 1) * (joint + 1) * 1.618)];
        var target = numeric.forward(q), original = false;
        near(motionkit.path.PoseMath.distance(analytic.forward(q), target),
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
          var actual = numeric.forward(branch.q);
          near(motionkit.path.PoseMath.distance(actual, target),
            0,
            "External UR preserves TCP position in its reference",
            1e-6);
          near(motionkit.robot.ToolFreedom.orientationError(actual, target, motionkit.path.OrientationPolicy.Fixed),
            0,
            "External UR preserves work-frame orientation",
            1e-6);
        }
        check(original, "External UR includes the original arm branch");
      }
      check(group.numericSolveCount() == before, "External UR uses no numeric pose queries");
    }
  }

  function checkMovingExternalRefinement(group:robotkit.manipulation.KinematicGroup,
      pathProblem:motionkit.robot.CandidateProblem,
      nativeSeed:Array<Float>):Void {
    var numeric = new ManipulatorKinematics(group);
    var selected = motionkit.robot.StructuredLadder.search(pathProblem);
    check(selected.diagnostic == null, "moving external axes have a connected analytic route");
    var refiner = new motionkit.robot.AnalyticPathRefiner(group, pathProblem, selected);
    // Independent full-model FK differences supply task rates. Arm joints
    // remain constant while the track and optional work frame move together.
    function externalPose(s:Float):Transform3 {
      var q = nativeSeed.copy();
      for (j in 0...q.length) {
        if (group.external[j]) q[j] += 0.5 * s;
      }
      return numeric.forward(q);
    }
    var refinedSeed = nativeSeed.copy(), h = 1e-4;
    for (i in 0...11) {
      var s = 0.001 * i, p = externalPose(s), minus = externalPose(s - h), plus = externalPose(s + h);
      var omega = poseRotationDelta(minus, plus, 1 / (2 * h));
      var omegaBefore = poseRotationDelta(externalPose(s - 2 * h), p, 1 / (2 * h));
      var omegaAfter = poseRotationDelta(p, externalPose(s + 2 * h), 1 / (2 * h));
      var velocity = [(plus.x - minus.x) / (2 * h),
        (plus.y - minus.y) / (2 * h), (plus.z - minus.z) / (2 * h)].concat(omega);
      var acceleration = [
        (plus.x - 2 * p.x + minus.x) / (h * h),
        (plus.y - 2 * p.y + minus.y) / (h * h),
        (plus.z - 2 * p.z + minus.z) / (h * h)
      ].concat([for (k in 0...3)(omegaAfter[k] - omegaBefore[k]) / (2 * h)]);
      refinedSeed = refiner.sample(s, p, motionkit.path.OrientationPolicy.Fixed, refinedSeed).q;
      var derivatives = refiner.refinedDerivatives(s,
        refinedSeed,
        p,
        motionkit.path.OrientationPolicy.Fixed,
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
    var fixture = buildSevenAxisArmFixture();
    var fallback = new motionkit.robot.NumericBranchIk(fixture.arm,
      "seven-axis test arm",
      new IkTolerance(1e-6, 1e-6, 60));
    check(fallback.family() == "numeric-fallback" && fallback.diagnostic.contains("seven-axis test arm"),
      "unsupported geometry has an explicit numeric fallback diagnostic");
    var q = [for (i in 0...7) 0.3 * Math.sin(i + 0.4)];
    check(motionkit.robot.BranchIk.of(fixture.arm).family() == "numeric-fallback",
      "unsupported model selects the numeric fallback");
    var target = fallback.forward(q);
    var first = fallback.branchesFromNeighbours(target, [q, q], q),
      second = fallback.branchesFromNeighbours(target,
        [q, q],
        q);
    check(first.length > 0 && first.length == second.length,
      "numeric fallback is deterministic and keeps the neighbour solution");
    for (i in 0...first.length) {
      check(first[i].branch == second[i].branch, "numeric fallback seed identity is deterministic");
      check(!first[i].singularityKnown, "numeric fallback reports singularity classification as unknown");
      near(motionkit.path.PoseMath.distance(fallback.forward(first[i].q), target),
        0,
        "numeric fallback satisfies task position",
        1e-6);
      near(motionkit.robot.ToolFreedom.orientationError(fallback.forward(first[i].q),
        target,
        motionkit.path.OrientationPolicy.Fixed),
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
    var sevenStart = [0.2, -0.8, 0.6, -0.4, 0.5, 0.3, -0.2], sevenEnd = sevenStart.copy();
    sevenEnd[0] += 0.01;
    var sevenSolver = new ManipulatorKinematics(fixture.arm);
    var sevenLine = new PoseLine(new PoseWaypoint(sevenSolver.forward(sevenStart), 1e-6, 1e-6),
      new PoseWaypoint(sevenSolver.forward(sevenEnd), 1e-6, 1e-6),
      motionkit.path.OrientationPolicy.Interpolated,
      0.1,
      0.1);
    var sevenPath = new PosePath("task",
      [sevenLine]),
      sevenDistances = [for (i in 0...5) sevenPath.length() * i / 4];
    var sevenRequest = new PathRequest(sevenDistances,
      [for (s in sevenDistances) sevenPath.poseAt(s)],
      sevenStart,
      new IkTolerance(1e-6, 1e-6),
      [for (_ in sevenStart) 0.5],
      [for (_ in sevenStart) 1.0]);
    var sevenPlanner = new motionkit.robot.StructuredJointPathPlanner(fixture.arm);
    var sevenSamples = sevenPlanner.plan(sevenPath, sevenRequest);
    check(sevenSamples.jointCount == 7, "numeric refinement prescribes internal redundancy for a seven-axis arm");
    for (i in 0...sevenDistances.length) {
      near(motionkit.path.PoseMath.distance(sevenSolver.forward(sevenSamples.q[i]),
        sevenPath.poseAt(sevenDistances[i])),
        0,
        "seven-axis differential refinement preserves authored task geometry",
        1e-6);
    }
    var sevenMid = 2,
      sevenQ = sevenSamples.q[sevenMid],
      sevenRate = sevenSamples.qPrime[sevenMid],
      sevenCurve = sevenSamples.qDoublePrime[sevenMid];
    var sevenStep = 1e-5;
    function sevenDerivativePose(offset:Float):Transform3 return sevenSolver.forward([for (j in 0...7)
      sevenQ[j]
      + offset * sevenRate[j] + 0.5 * offset * offset * sevenCurve[j]]);
    var sevenCentre = sevenDerivativePose(0),
      sevenMinus = sevenDerivativePose(-sevenStep),
      sevenPlus = sevenDerivativePose(sevenStep);
    var sevenTask = sevenLine.derivativesAt(sevenDistances[sevenMid]);
    var sevenLinear = [
      (sevenPlus.x - sevenMinus.x) / (2 * sevenStep),
      (sevenPlus.y - sevenMinus.y) / (2 * sevenStep),
      (sevenPlus.z - sevenMinus.z) / (2 * sevenStep)
    ];
    var sevenSecond = [
      (sevenPlus.x - 2 * sevenCentre.x + sevenMinus.x) / (sevenStep * sevenStep),
      (sevenPlus.y - 2 * sevenCentre.y + sevenMinus.y) / (sevenStep * sevenStep),
      (sevenPlus.z - 2 * sevenCentre.z + sevenMinus.z) / (sevenStep * sevenStep)
    ];
    var sevenAngular = poseRotationDelta(sevenMinus, sevenPlus, 1 / (2 * sevenStep));
    var sevenAngularBefore = poseRotationDelta(sevenDerivativePose(-2 * sevenStep), sevenCentre, 1 / (2 * sevenStep));
    var sevenAngularAfter = poseRotationDelta(sevenCentre, sevenDerivativePose(2 * sevenStep), 1 / (2 * sevenStep));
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
    var sevenTimed = new ToppraPathTiming().time(sevenSamples,
      new PathTimingLimits([for (_ in sevenStart) 1.0], [for (_ in sevenStart) 2.0]));
    try {
      var sevenDuration = sevenTimed.trajectory.durationSeconds();
      check(sevenDuration > 0, "internally redundant refinement succeeds in TOPP-RA");
      var sevenFinal = sevenTimed.trajectory.evaluate(sevenDuration);
      for (j in 0...7) {
        near(sevenFinal.positions[j],
          sevenSamples.q[sevenSamples.q.length - 1][j],
          "timed seven-axis path reaches its refined endpoint",
          1e-6);
      }
      var sevenBounds = new ValidationLimits(7, Int64.ofInt(0), Int64.ofInt(0));
      for (j in 0...7) {
        var bound = fixture.arm.group.limitsOf(j);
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
    var unsupportedFixture = buildContractArmFixture();
    // A skew wrist alone remains a known EAIK three-parallel-axis family.
    // Use a genuinely generic six-axis chain to exercise explicit fallback.
    var axes = [
      [1.0, 0, 0],
      [0.0, 1, 0],
      [0.0, 0, 1],
      [1.0 / Math.sqrt(2), 1.0 / Math.sqrt(2), 0],
      [1.0 / Math.sqrt(2), 0, 1.0 / Math.sqrt(2)],
      [0.0, 1.0 / Math.sqrt(2), 1.0 / Math.sqrt(2)]
    ];
    for (i in 0...6) unsupportedFixture.arm.robot.joints[i].axis = axes[i];
    var unsupported = new robotkit.manipulation.KinematicGroup(unsupportedFixture.arm.robot,
      unsupportedFixture.arm.rootLink,
      unsupportedFixture.arm.flangeFrame);
    check(motionkit.robot.BranchIk.of(unsupported).family() == "numeric-fallback",
      "unknown EAIK decomposition retains explicit numeric fallback");
    var unsupportedSolver = new ManipulatorKinematics(unsupported),
      seed = [0.2, -0.8, 0.6, -0.4, 0.5, 0.3],
      goal = seed.copy();
    goal[0] += 0.01;
    var line = new PoseLine(new PoseWaypoint(unsupportedSolver.forward(seed), 1e-6, 1e-6),
      new PoseWaypoint(unsupportedSolver.forward(goal), 1e-6, 1e-6),
      motionkit.path.OrientationPolicy.Interpolated,
      0.1,
      0.1);
    var path = new PosePath("task", [line]), distances = [for (i in 0...5) path.length() * i / 4];
    var numericRequest = new PathRequest(distances,
      [for (s in distances) path.poseAt(s)],
      seed,
      new IkTolerance(1e-6, 1e-6),
      [for (_ in seed) 0.5],
      [for (_ in seed) 1.0]);
    var numericPlanner = new motionkit.robot.StructuredJointPathPlanner(unsupported);
    var numericPath = numericPlanner.plan(path, numericRequest);
    check(numericPlanner.fallbackDiagnostic != null,
      "numeric path planner retains the unsupported-geometry diagnostic");
    for (i in 0...distances.length) {
      near(motionkit.path.PoseMath.distance(unsupportedSolver.forward(numericPath.q[i]),
        path.poseAt(distances[i])),
        0,
        "numeric continuation refinement preserves authored geometry",
        1e-6);
    }
    var freeNumeric = new PathRequest([0.0, 0.02],
      [unsupportedSolver.forward(seed), unsupportedSolver.forward(goal)],
      seed,
      new IkTolerance(1e-6, 1e-6, 60),
      [for (_ in seed) 0.5],
      [for (_ in seed) 1.0],
      48,
      [motionkit.path.OrientationPolicy.FreeAboutTool, motionkit.path.OrientationPolicy.FreeAboutTool]);
    var finiteNumeric = new motionkit.robot.CandidateProblem(unsupported,
      freeNumeric,
      new motionkit.robot.CandidateProblem.CandidateSamplingOptions(4, 3, 8, false));
    for (layer in finiteNumeric.samples) {
      check(layer.candidates.length > 0, "numeric reduced task retains reachable lattice states");
      var cells = motionkit.robot.OrientationLattice.sample(layer.lattice, layer.freedom, 4, 3, 8);
      for (candidate in layer.candidates) {
        check(candidate.roll >= 0 && candidate.roll < 4, "numeric states retain explicit roll cell coordinates");
        near(motionkit.path.PoseMath.angle(unsupportedSolver.forward(candidate.q), cells[candidate.roll].pose),
          0,
          "numeric fallback solves the declared orientation cell",
          2e-6);
      }
    }
    var cell = buildWorkcellFixture();
    var held = new motionkit.robot.NumericBranchIk(cell.group, "test external arm", new IkTolerance(1e-6, 1e-6, 30));
    var complete = [for (i in 0...cell.group.group.count()) 0.1 * Math.sin(i + 0.3)];
    var candidates = held.branches(held.forward(complete), complete);
    check(candidates.length > 0, "numeric fallback accepts an external lattice cell");
    var changedExternal = complete.copy();
    for (i in 0...complete.length) {
      if (cell.group.external[i]) changedExternal[i] += 0.01;
    }
    var solveBefore = cell.group.numericSolveCount();
    var deduplicated = held.branchesFromNeighbours(held.forward(complete),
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
