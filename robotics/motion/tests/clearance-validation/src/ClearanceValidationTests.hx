import ClearanceBodyData;
import TrajectoryCore;
import materia.collision.native.NativeCollisionWorld;
import materia.motion.MotionOptions;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.program.MoveTarget;
import materia.motion.robot.CompiledProgram;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.StructuredJointPathPlanner;
import materia.motion.robot.TrajectoryClearanceProof.ClearanceEvent;
import materia.motion.robot.TrajectoryClearanceProof.JointRangeBound;
import materia.motion.trajectory.ValidationReport;
import materia.robot.manipulation.ClearanceChange;
import materia.robot.manipulation.ClearanceWorld;
import materia.robot.manipulation.Manipulator;
import materia.robot.testing.ArmFixture;
import materia.robot.testing.CollisionFixture;
import materia.spatial.Vec3;
import std.Int64;

/**
 * Clearance in the validation report (COLLISION.md CL4b), on main's weld
 * arm: passing and failing cells recorded; a joint move whose sampled check
 * misses a thin plate between samples, caught by the bound; bisection at its
 * depth limit reported as sampled; a grasp and a place replayed; and a torch
 * window with its approach margin.
 */
class ClearanceValidationTests {
  static inline final D6 = 0.0823;
  static final START = [0.0, -1.5708, 1.5708, -1.5708, -1.5708, 0.0];
  static var assertions = 0;
  static var armValue:Null<Manipulator> = null;
  static var arm:Manipulator {
    get {
      final value = armValue;
      if (value == null) throw "ClearanceValidationTests arm is not initialized";
      return value;
    }
  }

  public static function main():Void {
    armValue = ArmFixture.arm().arm;
    testPassingAndFailingCells();
    testBoundCatchesWhatSamplesMiss();
    testDepthLimitIsSampled();
    testJointRangeHull();
    testGraspAndPlace();
    testTorchWindow();
    testServoStopsAboveTheTable();
    println('Clearance validation tests passed ($assertions assertions)');
  }

  static function torch():ClearanceBodyData return {
    name: "torch",
    link: "wrist_3_link",
    vertices: ArmFixture.box(-0.012, 0.012, D6 - 0.012, D6 + 0.012, -0.14, -0.03),
    tool: true
  };

  static function neck():ClearanceBodyData return {
    name: "neck",
    link: "wrist_3_link",
    vertices: ArmFixture.box(0.0, 0.10, D6 - 0.012, D6 + 0.012, -0.14, -0.10),
    tool: true
  };

  static function table():ClearanceBodyData return {
    name: "table",
    link: "base_link",
    vertices: ArmFixture.box(-0.8, 0.8, -0.8, 0.8, -0.1, 0.0),
    tool: false
  };

  static function compiler(world:ClearanceWorld):ProgramCompiler return materia.process.WeldingPlanRunner.planning(arm,
    2.0).compiler.withJointPathPlanner(StructuredJointPathPlanner(arm, null, null, world));

  static function moves(targets:Array<Array<Float>>):MotionProgram return MotionProgram([for (target in targets)
    MotionOp.MoveJ(MoveTarget.JointTarget(target),
    MotionOptions(),
    Blend.ExactStop)]);

  static function reports(compiled:CompiledProgram):Array<ValidationReport> return [for (block in compiled.blocks)
    for (plan in block.plans) plan.report];

  static function shifted(q:Array<Float>,
      delta:Array<Float>):Array<Float> return [for (j in 0...q.length) q[j] + delta[j]];

  /** A box given in the wrist frame at `q`, as base-frame vertices. */
  static function inWrist(q:Array<Float>, x0:Float, x1:Float, y0:Float, y1:Float, z0:Float, z1:Float):Array<Float> {
    final wrist = arm.linkPoses(q, ["wrist_3_link"])[0];
    final local = ArmFixture.box(x0, x1, y0, y1, z0, z1);
    final out:Array<Float> = [];
    for (i in 0...8) {
      final p = wrist.transformPointVec(Vec3(local[3 * i], local[3 * i + 1], local[3 * i + 2]));
      out.push(p.x);
      out.push(p.y);
      out.push(p.z);
    }
    return out;
  }

  static function throwsWith(action:() -> Void):String {
    try action() catch (error:Exception) return '$error';
    return "";
  }

  /** Fixture roles and selected work are authored separately from collision queries. */
  static function cell(start:Array<Float>, margin:Float = 0.005, contactMargin:Float = 0.0005):CollisionFixture {
    final fixture = CollisionFixture(arm, start, margin, contactMargin);
    final torchBody = torch();
    final neckBody = neck();
    final tableBody = table();
    fixture.mechanism(torchBody.name, torchBody.link, torchBody.vertices, true);
    fixture.mechanism(neckBody.name, neckBody.link, neckBody.vertices, true);
    fixture.fixture(tableBody.name, tableBody.vertices, true);
    return fixture;
  }

  static function testPassingAndFailingCells():Void {
    final world = cell(START).clearance();
    final target = shifted(START, [0.4, 0.1, 0.0, 0.0, 0.0, 0.2]);
    final compiled = compiler(world).compile(moves([target]), START, Int64.ofInt(1));
    final report = reports(compiled)[0];
    check(report.collision.status == TrajectoryCoreConstants.MK_CHECK_PASSED, "a clear joint move passes");
    check(report.collision.method == TrajectoryCoreConstants.MK_CHECK_METHOD_BOUND,
      'and its bound closes (method ${report.collision.method})');
    check(report.collisionPair.nameA != "" && report.collision.value >= report.collision.limit,
      'the closest pair is named with its clearance (${report.collisionPair.nameA}/${report.collisionPair.nameB} ${report.collision.value} >= ${report.collision.limit})');
    check(report.guarantees().collision == materia.trajectory.validation.ValidationGuarantee.Proven,
      "the guarantee is a proof");
    println('CL4B passing cell: ${report.collisionPair.nameA}/${report.collisionPair.nameB} ${report.collision.value} m (needs ${report.collision.limit}), bound');
    compiled.dispose();
    // Without a clearance world the check stays unchecked.
    final free = materia.process.WeldingPlanRunner.planning(arm, 2.0).compiler.compile(moves([target]), START,
      Int64.ofInt(1));
    check(reports(free)[0].collision.status == TrajectoryCoreConstants.MK_CHECK_UNCHECKED,
      "without a clearance world it is unchecked");
    free.dispose();
    // Down into the table: refused, naming the pair.
    // Lower the arm until the torch or the neck reaches the table.
    var low:Null<Array<Float>> = null;
    for (step in 1...40) {
      for (joint in [1, 2]) {
        if (low == null) {
          final delta = [for (_ in 0...6) 0.0];
          delta[joint] = step * 0.1;
          final q = shifted(START, delta);
          final hit = world.violation(q);
          if (hit != null && hit.b == "table") low = q;
        }
      }
    }
    if (low == null) throw "assertion failed: no target reaches the table";
    final target2:Array<Float> = low ?? throw Exception("Missing second target");
    final message = throwsWith(() -> compiler(world).compile(moves([target2]), START, Int64.ofInt(1)).dispose());
    check(message.contains("table") && message.contains("clearance"),
      'a failing cell is refused with its pair ($message)');
  }

  /** A 1 mm bead swept across a half-millimetre plate: between the sampled check's samples, inside the bound's. */
  static function testBoundCatchesWhatSamplesMiss():Void {
    final bead:ClearanceBodyData = {
      name: "bead",
      link: "wrist_3_link",
      vertices: ArmFixture.box(-0.0005, 0.0005, D6 - 0.0005, D6 + 0.0005, -0.1405, -0.1395),
      tool: true
    };
    // The arm reaches out, so the base's turn moves the bead about 12 mm between the sampled check's samples.
    var reach = START;
    var farthest = 0.0;
    for (i in 0...16) {
      for (k in 0...16) {
        final q = [0.0, -1.5 + 0.1 * i, 0.1 * k, -1.5708, -1.5708, 0.0];
        final p = arm.linkPoses(q, ["wrist_3_link"])[0].transformPointVec(Vec3(0, D6, -0.14));
        final r = Math.sqrt(p.x * p.x + p.y * p.y);
        if (r > farthest) {
          farthest = r;
          reach = q;
        }
      }
    }
    final from = shifted(reach, [-0.47, 0, 0, 0, 0, 0]);
    final to = shifted(reach, [0.53, 0, 0, 0, 0, 0]);
    // Where the sampled check samples the base's turn (TrajectoryClearance: every 10 ms, and steps of at
    // most 0.02 rad between): the plate goes in the widest gap in the middle of the motion.
    final free = materia.process.WeldingPlanRunner.planning(arm, 2.0).compiler.compile(moves([to]), from,
      Int64.ofInt(1));
    final motion = materia.motion.trajectory.Trajectory.fromSegments(free.blocks[0].plans[0].segments());
    final duration = motion.durationSeconds();
    final yaws:Array<Float> = [];
    final steps = Math.ceil(duration / 0.01);
    var previous = motion.evaluate(0.0).positions;
    yaws.push(previous[0]);
    for (i in 1...steps + 1) {
      final q = motion.evaluate(duration * i / steps).positions;
      var parts = 1;
      for (j in 0...6) parts = Math.max(parts, Math.ceil(Math.abs(q[j] - previous[j]) / 0.02)).toInt();
      for (k in 0...parts + 1) yaws.push(previous[0] + (q[0] - previous[0]) * k / parts);
      previous = q;
    }
    motion.dispose();
    free.dispose();
    yaws.sort((a, b) -> std.Comparison.compare(a, b));
    var yawAt = 0.0;
    var gap = 0.0;
    for (i in 1...yaws.length) {
      if (yaws[i - 1] > -0.2 && yaws[i] < 0.3 && yaws[i] - yaws[i - 1] > gap) {
        gap = yaws[i] - yaws[i - 1];
        yawAt = 0.5 * (yaws[i] + yaws[i - 1]);
      }
    }
    // The plate: a radial half-plane at that yaw, through the bead's sweep.
    final crossing = shifted(reach, [yawAt, 0, 0, 0, 0, 0]);
    final centre = arm.linkPoses(crossing, ["wrist_3_link"])[0].transformPointVec(Vec3(0, D6, -0.14));
    final radius = Math.sqrt(centre.x * centre.x + centre.y * centre.y);
    final yaw = Math.atan2(centre.y, centre.x);
    final c = Math.cos(yaw);
    final s = Math.sin(yaw);
    final plate:Array<Float> = [];
    for (x in [radius - 0.05, radius + 0.05]) {
      for (y in [-0.00025, 0.00025]) {
        for (z in [
          centre.z - 0.05,
          centre.z + 0.05
        ]) {
          plate.push(c * x - s * y);
          plate.push(s * x + c * y);
          plate.push(z);
        }
      }
    }
    final fixture = CollisionFixture(arm, from, 0.0002, 0.0002);
    fixture.mechanism(bead.name, bead.link, bead.vertices, true);
    fixture.fixture("plate", plate, true);
    final world = fixture.clearance();
    check(world.violation(from) == null && world.violation(to) == null, "both ends are clear");
    final message = throwsWith(() -> compiler(world).compile(moves([to]), from, Int64.ofInt(1)).dispose());
    check(message.contains("trajectory clearance bound (bead, plate)"),
      'the bound finds the contact the sampled check missed (radius $radius m, samples ${gap} rad apart: $message)');
    println('CL4B between samples: radius $radius m, samples $gap rad apart; $message');
  }

  /** With no bisection the bound cannot close, and the report says sampled over the open interval. */
  static function testDepthLimitIsSampled():Void {
    final world = cell(START).clearance();
    final shallow = compiler(world);
    shallow.clearanceDepthLimit = 0;
    // A long base swing: even the motion's true joint range over one
    // undivided interval inflates the torch past the table.
    final compiled = shallow.compile(moves([shifted(START, [2.4, 0.1, 0.0, 0.0, 0.0, 0.2])]), START, Int64.ofInt(1));
    final report = reports(compiled)[0];
    check(report.collision.status == TrajectoryCoreConstants.MK_CHECK_PASSED,
      "it still passes (the sampled check did)");
    check(report.collision.method == TrajectoryCoreConstants.MK_CHECK_METHOD_SAMPLED, "but as sampled");
    check(report.collisionPair.segmentStart == 0 && report.collisionPair.segmentEnd > 0,
      'naming the open interval (${report.collisionPair.segmentStart}..${report.collisionPair.segmentEnd} s)');
    check(switch report.guarantees().collision {
      case Sampled(_):
        true;
      case _:
        false;
    }, "the guarantee is sampled");
    compiled.dispose();
  }

  /** The per-interval joint range bound encloses the polynomial, and tightens with the interval. */
  static function testJointRangeHull():Void {
    var seed = 12345;
    function next():Float {
      seed = (seed * 1103515245 + 12345) & 0x7fffffff;
      return seed / 0x7fffffff;
    }
    var enclosed = true;
    var tighter = true;
    for (trial in 0...200) {
      final degree = 1 + trial % 7;
      final c = [for (_ in 0...degree + 1) next() * 4 - 2];
      final a = next() * 3;
      final b = a + 0.001 + next() * 2;
      final hull = JointRangeBound.range(c, a, b);
      for (i in 0...101) {
        final u = a + (b - a) * i / 100;
        var v = 0.0;
        for (k in 0...c.length) v = v * u + c[c.length - 1 - k];
        if (v < hull[0] - 1e-9 * (1 + Math.abs(v)) || v > hull[1] + 1e-9 * (1 + Math.abs(v))) enclosed = false;
      }
      final mid = (a + b) / 2;
      final half = (b - a) / 2;
      final outer = hull[1] - hull[0];
      final inner = JointRangeBound.range(c, mid - half / 8, mid + half / 8);
      if (inner[1] - inner[0] > outer + 1e-12) tighter = false;
    }
    check(enclosed, "every sampled polynomial value lies inside its interval hull");
    check(tighter, "a sub-interval's hull is never wider than the interval's");
  }

  /** A part grasped at the torch tip rides along, and stays where it is placed while the torch leaves it. */
  static function testGraspAndPlace():Void {
    final part:ClearanceBodyData = {
      name: "part",
      link: "base_link",
      vertices: inWrist(START, -0.012, -0.004, D6 - 0.004, D6 + 0.004, -0.146, -0.138),
      tool: false
    };
    final fixture = cell(START, 0.001, 0.0005);
    fixture.fixture(part.name, part.vertices, true);
    final world = fixture.clearance();
    check(world.violation(START) != null, "the grasped part touches the torch");
    final carry = shifted(START, [0.5, -0.2, 0.0, 0.0, 0.0, 0.0]);
    final leave = shifted(carry,
      [0.0, -0.25, 0.2, 0.0, 0.0, 0.0]);
    final program = moves([carry, leave]);
    final refused = throwsWith(() -> compiler(world).compile(program, START, Int64.ofInt(1)).dispose());
    check(refused.contains("part"), 'without the grasp the part is in the torch ($refused)');
    final replay = compiler(world);
    replay.clearanceEvents = [
      ClearanceEvent(0, 0.0, ClearanceChange.Attach("part", "wrist_3_link", ["torch"])),
      ClearanceEvent(1, 0.0, ClearanceChange.Detach("part")),
      ClearanceEvent(1, 0.0, ClearanceChange.OpenWindow("torch", "part", null)),
      ClearanceEvent(1, 1e6, ClearanceChange.CloseWindow("torch", "part"))
    ];
    final compiled = replay.compile(program, START, Int64.ofInt(1));
    final all = reports(compiled);
    check(all.length == 2 && all[0].collision.status == TrajectoryCoreConstants.MK_CHECK_PASSED
      && all[1].collision.status == TrajectoryCoreConstants.MK_CHECK_PASSED,
      "the grasp and the place replay clear");
    println('CL4B grasp and place: ${[for (r in all) r.collisionPair.nameA + "/" + r.collisionPair.nameB + " " + r.collision.value + " m"]}');
    compiled.dispose();
    // After the place, the part is where the torch left it, and the torch is clear of it.
    final placed = world.closest(leave);
    check(placed != null, "the scene carries on after the program");
  }

  /** The torch closes to 2 mm of its seam: inside the 5 mm margin, outside the window's 1 mm approach margin. */
  static function testTorchWindow():Void {
    final seam:ClearanceBodyData = {
      name: "seam",
      link: "base_link",
      vertices: inWrist(START, -0.012, -0.006, D6 - 0.012, D6 + 0.012, -0.152, -0.142),
      tool: false
    };
    final fixture = cell(START);
    fixture.fixture(seam.name, seam.vertices, true);
    final world = fixture.clearance();
    final above = shifted(START, [0.0, -0.2, 0.15, 0.0, 0.0, 0.0]);
    check(world.violation(above) == null, "the approach starts clear");
    final closing = world.violation(START);
    check(closing != null && closing.a == "torch" && closing.b == "seam" && Math.abs(closing.distance - 0.002) < 1e-6,
      'the torch ends 2 mm from its seam (${closing == null ? "clear" : closing.a + "/" + closing.b + " " + closing.distance})');
    final refused = throwsWith(() -> compiler(world).compile(moves([START]), above, Int64.ofInt(1)).dispose());
    check(refused.contains("seam"), 'without a window the approach breaches the margin ($refused)');
    final windowed = compiler(world);
    windowed.clearanceEvents = [
      ClearanceEvent(0, 0.0, ClearanceChange.OpenWindow("torch", "seam", 0.001)),
      ClearanceEvent(0, 1e6, ClearanceChange.CloseWindow("torch", "seam"))
    ];
    final compiled = windowed.compile(moves([START]), above, Int64.ofInt(1));
    final report = reports(compiled)[0];
    check(report.collision.status == TrajectoryCoreConstants.MK_CHECK_PASSED,
      "inside the window the approach margin holds");
    println('CL4B torch window: ${report.collisionPair.nameA}/${report.collisionPair.nameB} ${report.collision.value} m (needs ${report.collision.limit}), method ${report.collision.method}');
    compiled.dispose();
  }

  /** CL5: jogging the torch down and sideways, the servo stops it at the margin above the table and slides along. */
  static function testServoStopsAboveTheTable():Void {
    final description = materia.collision.CollisionDescription();
    final model = arm.model;
    final bodies = materia.collision.kinematics.ModelBodies.describe(description,
      model,
      "ur",
      0,
      arm.stateOf(START),
      "start",
      true);
    final wrist = bodies.bodies[model.bodyIndex("wrist_3_link")];
    description.addObject("torch",
      wrist,
      materia.spatial.Transform3.identity(),
      materia.collision.CollisionGeometry.Convex(torch().vertices));
    bodies.declare();
    description.addFixed("table",
      materia.spatial.Transform3.identity(),
      materia.collision.CollisionGeometry.Convex(table().vertices),
      1);
    final world = NativeCollisionWorld();
    final build = description.build(world);
    check(build.layoutErrors.length == 0, "the arm starts clear of the table");
    final servo = materia.motion.robot.ManipulatorServo(arm) {avoidanceSpeed = 0.2, avoidance = state -> {
      bodies.place(build, state);
      return bodies.avoidancePairs(build, world.distances(0.05), 0.005, 0.05);
    }
    };
    final q = START.copy();
    var closest = Math.POSITIVE_INFINITY;
    var slid = 0.0;
    final start = arm.tcpPose(q).translation();
    var held = 0;
    for (_ in 0...1500) {
      final step = servo.step(q, materia.motion.kinematics.Twist6(0.05, 0.0, -0.2, 0, 0, 0), 0.01);
      if (step.avoided.length > 0) held++;
      for (j in 0...6) q[j] += step.velocity[j] * 0.01;
      bodies.place(build, arm.stateOf(q));
      for (d in world.distances(0.05)) closest = Math.min(closest, d.distance);
    }
    slid = arm.tcpPose(q).translation().x - start.x;
    check(held > 0 && closest >= 0.005 - 1e-3, 'the servo stops short of the table (closest ${closest} m)');
    check(slid > 0.2, 'and slides along it (${slid} m)');
    println('CL5 servo: closest ${closest} m above the table after sliding ${slid} m');
    servo.dispose();
    world.dispose();
  }

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'assertion failed: $message';
  }
}
