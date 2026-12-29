package tests;

import materia.motion.robot.PlanningLimits;
import materia.process.motion.ToolpathPlanRunner;
import materia.process.path.Toolpath;
import materia.process.path.ToolpathPoint;
import materia.process.skill.DigTrench;
import materia.process.skill.DumpAt;
import materia.process.skill.GradeRegion;
import materia.process.work.BucketSweep;
import materia.process.work.DigCyclePlanner;
import materia.process.work.EarthworkRegion;
import materia.process.work.HeightMap;
import materia.robot.manipulation.IkOptions;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.robot.skill.SkillRunner;
import materia.robot.skill.SkillStatus;
import materia.robot.tool.Tool;
import materia.robot.tool.ToolGeometry;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec2;
import materia.spatial.Vec3;
import std.Int64;

/**
 * M12 acceptance tests for the simulated excavator: the 4-DOF
 * slew/boom/stick/bucket kinematic chain, `DigCyclePlanner`, and the
 * `DigTrench`/`GradeRegion`/`DumpAt` skills, run through `SkillRunner`
 * against a `SimulatedRobot` on the default backend.
 */
class ExcavatorTests {
  static var assertions = 0;

  public static function run():Int {
    assertions = 0;
    testZeroPoseFK();
    testFourDofIkRecoversManifoldTargets();
    testToolpathProcessSpans();
    testDigCyclePlannerStages();
    testDigTrenchScenario();
    testGradeRegionScenario();
    testDumpAtMovesToTarget();
    println('RobotKit excavator tests passed ($assertions assertions)');
    return assertions;
  }

  // -- M12 kinematics -----------------------------------------------------

  static function testToolpathProcessSpans():Void {
    final fixture = buildExcavatorFixture();
    final simulationHarness = SimulationHarness(0.02);

    final simulation = simulationHarness.simulation;
    final robot = SimulatedRobot("two-pass-toolpath",
      simulation.addRobot(RobotRuntimeCompiler.compile(fixture.model, materia.robot.profile.RobotProfile())),
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);
    final seed = [0.0, 0.0, 0.0, 0.0];
    final points = [for (index in 0...6) ToolpathPoint(fixture.manipulator.tcpPose([index * 0.04, 0.0, 0.0, 0.0]),
      0.4,
      index == 2 || index == 4)];
    final motion = ToolpathPlanRunner.create(robot,
      fixture.manipulator,
      "excavator",
      PlanningLimits.ofGroup(fixture.manipulator, null, 1.0),
      {
        maxJointJump: 1.0,
        positionTolerance: 0.002,
        orientationTolerance: 0.01,
        ikMaxIterations: 300,
        ikDamping: 0.03
      });
    motion.run(Toolpath("excavator", points), seed);
    final map = HeightMap("excavator", -10.0, -10.0, 0.1, 201, 201);
    var active = false;
    var first:Null<Vec2> = null;
    var last:Null<Vec2> = null;
    var sweeps = 0;
    var removed = 0.0;
    var sawFirstCut = false;
    var sawSecondCut = false;
    var sweptApproach = false;
    for (tick in 0...10000) {
      simulationHarness.step(Int64.ofInt(tick));
      final snapshot = robot.snapshot();
      final op = motion.motion.progress().op;
      motion.update(0.02);
      final cutting = motion.cuttingMoveActive();
      if (cutting && op == 2) sawFirstCut = true;
      if (cutting && op == 4) sawSecondCut = true;
      if (cutting && op != 2 && op != 4) sweptApproach = true;
      if (cutting) {
        final q = [for (joint in 0...4) snapshot.positions.get(joint)];
        final pose = fixture.manipulator.tcpPose(q);
        final at = Vec2(pose.translation().x, pose.translation().y);
        if (!active) first = at;
        last = at;
      } else if (active && first != null && last != null) {
        removed += BucketSweep.apply(map, first, last, 0.4, -0.1).removedVolume;
        sweeps++;
      }
      active = cutting;
      if (!motion.running()) break;
    }
    if (active && first != null && last != null) {
      removed += BucketSweep.apply(map, first, last, 0.4, -0.1).removedVolume;
      sweeps++;
    }
    check(motion.completed() && sweeps == 2 && removed > 0.0 && sawFirstCut && sawSecondCut && !sweptApproach,
      "two process spans produce exactly two BucketSweep cuts");
    simulationHarness.dispose();
  }

  static function testZeroPoseFK():Void {
    final fixture = buildExcavatorFixture();
    final zero = [0.0, 0.0, 0.0, 0.0];
    final tcp = fixture.manipulator.tcpPose(zero);
    check(approx(tcp.translation().x, 6.0, 1e-9) && approx(tcp.translation().y, 0.0, 1e-9)
      && approx(tcp.translation().z,
      0.9,
      1e-9),
      "Excavator zero-pose TCP position matches the summed fixture offsets");
    check(tcp.rotation().angularDistance(Quat.identity()) < 1e-9, "Excavator zero-pose TCP has no net rotation");
    check(fixture.arm.dofCount() == 4, "Excavator fixture exposes four degrees of freedom");
  }

  static function testFourDofIkRecoversManifoldTargets():Void {
    final fixture = buildExcavatorFixture();
    final seed = [0.0, 0.3, -1.0, -1.0];
    final samples = [
      {x: 3.2, y: 0.0, z: -0.4, pitch: -0.4},
      {x: 3.6, y: 0.4, z: 0.1, pitch: -1.6},
      {x: 2.6, y: -0.3, z: 0.6, pitch: 0.5}
    ];
    var current = seed;
    for (sample in samples) {
      final target = DigCyclePlanner.poseAt(sample.x, sample.y, sample.z, sample.pitch);
      final result = fixture.arm.solve(target, current, IkOptions(1e-4, 1e-3, 300, 0.02).flange());
      check(result.converged,
        'Excavator IK converges for manifold target ($sample.x, $sample.y, $sample.z, pitch=$sample.pitch)');
      final achieved = fixture.arm.forwardKinematics(result.q);
      check(approx(achieved.translation().x, target.translation().x, 1e-3) && approx(achieved.translation().y,
        target.translation().y,
        1e-3) && approx(achieved.translation().z,
        target.translation().z,
        1e-3),
        "Excavator IK solution FK matches the requested position");
      check(achieved.rotation().angularDistance(target.rotation()) < 1e-2,
        "Excavator IK solution FK matches the requested orientation");
      current = result.q;
    }
  }

  static function testDigCyclePlannerStages():Void {
    final entry = Vec2(3.0, 0.0);
    final exit = Vec2(4.0, 0.0);
    final dump = Vec2(1.5, 3.0);
    final plan = DigCyclePlanner.planCycle({
      frameId: "excavator",
      entry: entry,
      exit: exit,
      groundZ: 0.0,
      depth: 0.3,
      clearanceZ: 0.6,
      dump: dump,
      dumpZ: 0.4,
      bucketHalfWidth: 0.4,
      digPitch: -0.4,
      curlPitch: -1.8,
      dumpPitch: 0.6,
      feedRate: 0.4,
      swingSteps: 8
    });
    final points = plan.toolpath.points;
    check(points.length == 14, "Dig cycle toolpath has entry + cut + curl + lift + 8 swing steps + descend + open");
    check(!points[0].processOn, "Entry point is not engaged with the ground");
    check(points[1].processOn, "Cut point is engaged with the ground");
    check(points[2].processOn, "Curl point is engaged with the ground");
    check(!points[3].processOn, "Lift point is not engaged with the ground");
    check(approx(points[1].work_T_tcp.translation().x, exit.x - 0.4, 1e-9)
      && approx(points[1].work_T_tcp.translation().z,
      -0.3,
      1e-9),
      "Cut point reaches the inward offset from the exit wall at target depth");
    final descend = points[points.length - 2];
    final open = points[points.length - 1];
    check(approx(descend.work_T_tcp.translation().x,
      dump.x, 1e-9) && approx(descend.work_T_tcp.translation().y, dump.y, 1e-9)
      && approx(descend.work_T_tcp.translation().z,
      0.4,
      1e-9),
      "Descend point reaches the dump position and elevation, still curled");
    check(approx(open.work_T_tcp.translation().x,
      dump.x, 1e-9) && approx(open.work_T_tcp.translation().y, dump.y, 1e-9) && approx(open.work_T_tcp.translation().z,
      0.4,
      1e-9),
      "Open point stays at the dump position and elevation");
    check(descend.work_T_tcp.rotation().angularDistance(open.work_T_tcp.rotation()) > 0.1,
      "Open point's pitch differs from the descend point's curled pitch");
    check(plan.sweepFrom == entry && plan.sweepTo == exit,
      "Dig cycle plan retains the full authored sweep segment for material accounting");
    check(approx(plan.cuttingEdgeFrom.x, entry.x + 0.4, 1e-9) && approx(plan.cuttingEdgeTo.x, exit.x - 0.4, 1e-9),
      "Dig cycle plan insets the cutting edge by half the bucket width at both walls");
    check(approx(plan.sweepHalfWidth, 0.4, 1e-9), "Dig cycle plan carries the sweep half-width");
    check(approx(plan.sweepEdgeHeight, -0.3, 1e-9), "Dig cycle plan carries the cut depth as the sweep edge height");
  }

  // -- M12 scenario ---------------------------------------------------------

  static function testDigTrenchScenario():Void {
    final fixture = buildExcavatorFixture();
    final blueprint = RobotRuntimeCompiler.compile(fixture.model, materia.robot.profile.RobotProfile());
    final simulationHarness = SimulationHarness(0.02);

    final simulation = simulationHarness.simulation;
    final linkNames = [for (link in fixture.model.links) link.name];
    final jointNames = [for (joint in fixture.model.joints) joint.name];
    final robot = SimulatedRobot("excavator",
      simulation.addRobot(blueprint),
      fixture.model.name,
      linkNames,
      jointNames);

    final groundZ = 0.0;
    final heightMap = HeightMap("excavator", 0.0, -2.0, 0.1, 61, 41);
    for (row in 0...41) {
      for (col in 0...61) heightMap.setElevation(col, row, groundZ);
    }

    final lineFrom = Vec2(2.5, 0.0);
    final lineTo = Vec2(4.0, 0.0);
    final width = 0.8;
    final depth = 0.5;
    final gradeTolerance = 0.03;
    final spec:DigTrenchSpec = {
      clearanceZ: 0.6,
      dumpX: 2.0,
      dumpY: 2.5,
      dumpZ: 0.4,
      digPitch: -0.4,
      curlPitch: -1.8,
      dumpPitch: 0.6,
      feedRate: 0.4,
      maxAcceleration: 0.6,
      maxCutPerPass: 0.2,
      maxCycles: 10,
      maxJointStep: 6.5,
      positionTolerance: 2e-3,
      orientationTolerance: 5e-3,
      ikMaxIterations: 300,
      ikDamping: 0.03,
      progressSamples: 4
    };
    final seed = [0.0, 0.3, -1.0, -1.0];
    final digMotion = ToolpathPlanRunner.create(robot,
      fixture.manipulator,
      "excavator",
      PlanningLimits.ofGroup(fixture.manipulator, null, spec.maxAcceleration),
      {
        maxJointJump: spec.maxJointStep,
        positionTolerance: spec.positionTolerance,
        orientationTolerance: spec.orientationTolerance,
        ikMaxIterations: spec.ikMaxIterations,
        ikDamping: spec.ikDamping
      });
    final dig = DigTrench(fixture.manipulator,
      robot,
      heightMap,
      {
        frameId: "excavator",
        lineFrom: lineFrom,
        lineTo: lineTo,
        width: width,
        depth: depth,
        gradeTolerance: gradeTolerance
      },
      spec,
      seed,
      digMotion);

    final runner = SkillRunner();
    var tick = 0;
    var lastCyclesReported = 0;
    var status = runner.start(dig);
    var steps = 0;
    while ((switch (status) {
      case SkillStatus.Running: true;
      default: false;
    }) && steps < 200000) {
      simulationHarness.step(Int64.ofInt(tick));
      tick++;
      final snapshot = robot.snapshot();
      status = runner.update(snapshot, 0.02);
      if (dig.cyclesCompleted != lastCyclesReported) {
        lastCyclesReported = dig.cyclesCompleted;
        println('M12 trench dig cycle $lastCyclesReported: remainingDepthError=${dig.remainingDepthError()} totalRemovedVolume=${dig.totalRemovedVolume}');
      }
      steps++;
    }

    check(switch status {
      case SkillStatus.Succeeded:
        true;
      case _:
        false;
    }, 'DigTrench reaches Succeeded (got $status)');
    check(dig.cyclesCompleted >= 1 && dig.cyclesCompleted <= spec.maxCycles,
      'DigTrench completes within the cycle budget (${dig.cyclesCompleted} cycles)');
    check(dig.remainingDepthError() <= gradeTolerance,
      'DigTrench reaches the design depth within grade tolerance (remaining=${dig.remainingDepthError()})');
    final expectedVolume = (lineTo.x - lineFrom.x) * width * depth;
    check(dig.totalRemovedVolume >= expectedVolume * 0.9 && dig.totalRemovedVolume <= expectedVolume * 1.1,
      'DigTrench removed volume (${dig.totalRemovedVolume} m^3) stays within 10% of the design volume ($expectedVolume m^3)');
    final design = dig.designMap;
    final trenchFootprint = dig.footprint;
    if (design == null || trenchFootprint == null) throw "DigTrench did not retain its generated design region";
    var belowDesign = false;
    var outsideFootprint = false;
    for (row in 0...heightMap.rows) {
      for (col in 0...heightMap.columns) {
        final point = Vec2(heightMap.worldX(col), heightMap.worldY(row));
        final actual = heightMap.elevationAt(col, row);
        if (actual < design.elevationAt(col, row) - gradeTolerance - 1e-9) belowDesign = true;
        if (!trenchFootprint.containsOrWithin(point,
          heightMap.cellSize * 0.5) && actual < groundZ - 1e-9) {
          outsideFootprint = true;
        }
      }
    }
    check(!belowDesign, "DigTrench does not cut below the design surface beyond grade tolerance");
    check(!outsideFootprint, "DigTrench does not lower vertices outside the footprint plus half a cell");
    println('M12 trench scenario: cycles=${dig.cyclesCompleted} finalDepthError=${dig.remainingDepthError()} removedVolume=${dig.totalRemovedVolume}');
    simulationHarness.dispose();
  }

  static function testGradeRegionScenario():Void {
    final fixture = buildExcavatorFixture();
    final blueprint = RobotRuntimeCompiler.compile(fixture.model, materia.robot.profile.RobotProfile());
    final simulationHarness = SimulationHarness(0.02);

    final simulation = simulationHarness.simulation;
    final linkNames = [for (link in fixture.model.links) link.name];
    final jointNames = [for (joint in fixture.model.joints) joint.name];
    final robot = SimulatedRobot("excavator-grade",
      simulation.addRobot(blueprint),
      fixture.model.name,
      linkNames,
      jointNames);

    final columns = 9;
    final rows = 9;
    final cellSize = 0.15;
    final originX = 2.8;
    final originY = -0.6;
    final design = HeightMap("excavator", originX, originY, cellSize, columns, rows);
    final existingElevation:Array<Float> = [for (_ in 0...(columns * rows)) 0.0];
    final existing = HeightMap("excavator", originX, originY, cellSize, columns, rows, existingElevation);
    // One high spot needs grading down to design (0.0); everything else already at grade.
    existing.setElevation(4, 4, 0.12);
    final region = EarthworkRegion("pad", existing, design, [], 0.01);

    final spec:GradeRegionSpec = {
      clearanceZ: 0.6,
      dumpX: 2.0,
      dumpY: 2.5,
      dumpZ: 0.4,
      digPitch: -0.4,
      curlPitch: -1.8,
      dumpPitch: 0.6,
      feedRate: 0.4,
      maxAcceleration: 0.6,
      maxCutPerPass: 0.2,
      maxCycles: 10,
      maxJointStep: 6.5,
      positionTolerance: 2e-3,
      orientationTolerance: 5e-3,
      ikMaxIterations: 300,
      ikDamping: 0.03,
      bucketHalfWidth: 0.3
    };
    final seed = [0.0, 0.3, -1.0, -1.0];
    final gradeMotion = ToolpathPlanRunner.create(robot,
      fixture.manipulator,
      "excavator",
      PlanningLimits.ofGroup(fixture.manipulator, null, spec.maxAcceleration),
      {
        maxJointJump: spec.maxJointStep,
        positionTolerance: spec.positionTolerance,
        orientationTolerance: spec.orientationTolerance,
        ikMaxIterations: spec.ikMaxIterations,
        ikDamping: spec.ikDamping
      });
    final grade = GradeRegion(fixture.manipulator, robot, region, "excavator", spec, seed, gradeMotion);

    final runner = SkillRunner();
    var tick = 0;
    var status = runner.start(grade);
    var steps = 0;
    while ((switch (status) {
      case SkillStatus.Running: true;
      default: false;
    }) && steps < 200000) {
      simulationHarness.step(Int64.ofInt(tick));
      tick++;
      status = runner.update(robot.snapshot(), 0.02);
      steps++;
    }

    check(switch status {
      case SkillStatus.Succeeded:
        true;
      case _:
        false;
    }, 'GradeRegion reaches Succeeded (got $status)');
    check(approx(region.gradeFraction(), 1.0, 1e-9), "GradeRegion brings every vertex to grade");
    check(grade.cyclesCompleted >= 1, "GradeRegion runs at least one cycle");
    simulationHarness.dispose();
  }

  static function testDumpAtMovesToTarget():Void {
    final fixture = buildExcavatorFixture();
    final blueprint = RobotRuntimeCompiler.compile(fixture.model, materia.robot.profile.RobotProfile());
    final simulationHarness = SimulationHarness(0.02);

    final simulation = simulationHarness.simulation;
    final linkNames = [for (link in fixture.model.links) link.name];
    final jointNames = [for (joint in fixture.model.joints) joint.name];
    final robot = SimulatedRobot("excavator-dump",
      simulation.addRobot(blueprint),
      fixture.model.name,
      linkNames,
      jointNames);

    // Seed already at the dump position, curled (as if just swung in after a
    // dig); DumpAt only needs to open the bucket in place. The target remains
    // on this four-joint chain's reachable orientation manifold.
    final seed = [0.8961, 0.994, -1.609, -1.185];
    final targetPose = DigCyclePlanner.poseAt(2.0, 2.5, 0.4, 0.6);
    final dumpMotion = ToolpathPlanRunner.create(robot,
      fixture.manipulator,
      "excavator",
      PlanningLimits.ofGroup(fixture.manipulator, null, 0.6),
      {
        maxJointJump: 6.5,
        positionTolerance: 2e-3,
        orientationTolerance: 8e-3,
        ikMaxIterations: 500,
        ikDamping: 0.03
      });
    final dumpAt = DumpAt(fixture.manipulator, robot, "excavator", targetPose, seed, dumpMotion, {
      feedRate: 0.4,
      maxAcceleration: 0.6,
      maxJointStep: 6.5,
      positionTolerance: 2e-3,
      orientationTolerance: 8e-3,
      ikMaxIterations: 500,
      ikDamping: 0.03
    });

    final runner = SkillRunner();
    var tick = 0;
    var status = runner.start(dumpAt);
    var steps = 0;
    var lastQ = seed;
    while ((switch (status) {
      case SkillStatus.Running: true;
      default: false;
    }) && steps < 20000) {
      simulationHarness.step(Int64.ofInt(tick));
      tick++;
      final snapshot = robot.snapshot();
      lastQ = [for (i in 0...4) snapshot.positions.get(i)];
      status = runner.update(snapshot, 0.02);
      steps++;
    }

    check(switch status {
      case SkillStatus.Succeeded:
        true;
      case _:
        false;
    }, 'DumpAt reaches Succeeded (got $status)');
    final achieved = fixture.manipulator.tcpPose(lastQ);
    check(approx(achieved.translation().x, targetPose.translation().x, 5e-3) && approx(achieved.translation().y,
      targetPose.translation().y,
      5e-3) && approx(achieved.translation().z,
      targetPose.translation().z,
      5e-3),
      "DumpAt drives the TCP to the requested position");
    simulationHarness.dispose();
  }

  // -- fixture --------------------------------------------------------

  static function buildExcavatorFixture():{model:RobotModel, arm:Manipulator, manipulator:Manipulator, tool:Tool} {
    final model = RobotModel("excavator-fixture");
    final undercarriage = model.addLink(Link("undercarriage"));
    final upperStructure = model.addLink(Link("upper_structure"));
    final boomLink = model.addLink(Link("boom_link"));
    final stickLink = model.addLink(Link("stick_link"));
    final bucketLink = model.addLink(Link("bucket_link"));

    final slew = model.addJoint(Joint("slew_joint", JointType.Revolute, undercarriage, upperStructure));
    slew.axis = [0.0, 0.0, 1.0];
    slew.limits.lower = -Math.PI * 2.0;
    slew.limits.upper = Math.PI * 2.0;

    final boom = model.addJoint(Joint("boom_joint", JointType.Revolute, upperStructure, boomLink));
    boom.parentFramePosition = [0.3, 0.0, 1.0];
    boom.axis = [0.0, 1.0, 0.0];
    boom.limits.lower = -2.2;
    boom.limits.upper = 2.2;

    final stick = model.addJoint(Joint("stick_joint", JointType.Revolute, boomLink, stickLink));
    stick.parentFramePosition = [3.0, 0.0, 0.0];
    stick.axis = [0.0, 1.0, 0.0];
    stick.limits.lower = -3.0;
    stick.limits.upper = 3.0;

    final bucket = model.addJoint(Joint("bucket_joint", JointType.Revolute, stickLink, bucketLink));
    bucket.parentFramePosition = [1.8, 0.0, 0.0];
    bucket.axis = [0.0, 1.0, 0.0];
    bucket.limits.lower = -3.0;
    bucket.limits.upper = 3.0;

    // Synthetic mechanism: state the former toolpath runner assumption explicitly.
    for (joint in model.joints) joint.limits.velocity = 10.0;
    final flange = model.addFrame(Frame("bucket_flange", bucketLink));

    final arm = Manipulator(model, undercarriage.id, flange.id);
    final tool = Tool("bucket",
      "bucket",
      Transform3.from(Vec3(0.9, 0.0, -0.1), Quat.identity()),
      ToolGeometry.box(Vec3(0.5, 0.6, 0.4)),
      400.0);
    final manipulator = arm.withTool(tool.flangeTTcp);
    return {model: model, arm: arm, manipulator: manipulator, tool: tool};
  }

  // -- small local helpers ---------------------------------------------

  static function approx(a:Float, b:Float, tolerance:Float):Bool return Math.abs(a - b) <= tolerance;

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'assertion failed: $message';
  }
}
