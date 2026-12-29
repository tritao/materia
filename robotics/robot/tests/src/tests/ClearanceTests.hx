package tests;

import materia.collision.native.NativeCollisionWorld;
import materia.robot.collision.CollisionClearance;
import materia.robot.manipulation.ClearanceChange;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.testing.CollisionFixture;
import materia.robot.tool.ConvexDistance;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/**
 * `CollisionClearance` on a planar two-link arm in a cell with a post and a table: clear poses, a pose that hits the post, a
 * motion whose end poses are clear but whose path is not, the margin, the tool's contact margin, bodies that touch by
 * design, and hulls whose edges cross with no corner of either inside the other.
 */
class ClearanceTests {
  static var assertions = 0;

  public static function run():Int {
    assertions = 0;
    testDescribedShapesAndRules();
    testLinkNamedStructuralRules();
    testPosesAndPath();
    testMargins();
    testMultiHullContactWindow();
    testTouchingByDesign();
    testCoupledDriveContact();
    testMovingRackContact();
    testCrossingEdges();
    testBoundsPreserveHullChecks();
    testSolidEdges();
    println('RobotKit clearance tests passed ($assertions assertions)');
    return assertions;
  }

  static function testDescribedShapesAndRules():Void {
    final model = RobotModel("described clearance");
    final base = model.addLink(Link("base"));
    final tool = model.addLink(Link("tool"));
    final slide = model.addJoint(Joint("slide", JointType.Prismatic, base, tool));
    slide.axis = [1, 0, 0];
    slide.limits.lower = -0.1;
    slide.limits.upper = 0.1;
    final frame = model.addFrame(Frame("tip", tool));
    final arm = Manipulator(model, base.id, frame.id);
    final shape = materia.robot.model.CollisionShape(materia.collision.CollisionGeometry.Box(0.01, 0.01, 0.01)) {
      name = "tool skin",
      inflation = 0.002
    };
    final scene = CollisionClearance.shapes(tool.id, [shape], true);
    final wall = scene.addFixed("wall",
      Transform3.fromTranslation(0.03, 0, 0),
      materia.collision.CollisionGeometry.Box(0.01, 0.01, 0.01),
      0);
    final clearance = CollisionClearance(arm, scene, [0.02], () -> NativeCollisionWorld());
    check(clearance.violation([0.02]) != null,
      "environment overlap at reference stays checked beside an adjacent link");
    check(clearance.violation([0.005]) != null && clearance.violation([0.005], true) == null,
      "general shape inflation and tool contact margins come from the described tool body");
    scene.setObjectRule(0, wall, materia.collision.CollisionPairRule.Allow,
      materia.collision.CollisionPairStatus.ProcessContact);
    clearance.reset();
    check(clearance.violation([0.02]) == null, "description contact rules are honored by clearance");
    scene.setObjectRule(0, wall, materia.collision.CollisionPairRule.Check,
      materia.collision.CollisionPairStatus.Checked);
    clearance.reset();
    check(clearance.violation([0.02]) != null, "an explicit description check restores collision checking");
    clearance.world.dispose();
  }

  /** Link-named descriptions get the model's structural rules: a link, its neighbour and a tool on it touch by design. */
  static function testLinkNamedStructuralRules():Void {
    final model = RobotModel("link-named structure");
    final base = model.addLink(Link("base"));
    final upper = model.addLink(Link("upper"));
    final hinge = model.addJoint(Joint("hinge", JointType.Revolute, base, upper));
    hinge.axis = [0, 0, 1];
    hinge.limits.lower = -1.0;
    hinge.limits.upper = 1.0;
    final frame = model.addFrame(Frame("tip", upper));
    final arm = Manipulator(model, base.id, frame.id);
    function cube(name:String, x:Float):materia.robot.model.CollisionShape {
      final shape = materia.robot.model.CollisionShape(materia.collision.CollisionGeometry.Box(0.02, 0.02, 0.02),
        [x, 0, 0],
        [0, 0, 0, 1]);
      shape.name = name;
      return shape;
    }
    final scene = CollisionClearance.combine([
      CollisionClearance.shapes(base.id, [cube("base block", 0.0)]),
      CollisionClearance.shapes(upper.id, [cube("upper block", 0.015)]),
      CollisionClearance.shapes(upper.id, [cube("tool block", 0.03)], true)
    ]);
    final copy = scene.copy();
    final clearance = CollisionClearance(arm, scene, [0.0], () -> NativeCollisionWorld());
    check(clearance.violation([0.0]) == null,
      "adjacent links and a tool on its link are not checked against each other");
    check(clearance.violation([0.5]) == null, "the structural rules hold away from the reference");
    clearance.world.dispose();
    copy.setObjectMargins(0, 2, null, 0.001);
    final copied = copy.copy();
    check(copied.marginBetweenObjects(0,
      2, true) == 0.001 && copied.marginBetweenObjects(0, 2) == copy.marginBetweenObjects(0,
      2),
      "a contact-only object margin survives a description copy");
  }

  static function testCoupledDriveContact():Void {
    final model = RobotModel("screw-carriage-clearance");
    final base = model.addLink(Link("base"));
    final carriage = model.addLink(Link("carriage"));
    final shaft = model.addLink(Link("shaft"));
    final slide = model.addJoint(Joint("x", JointType.Prismatic, base, carriage));
    slide.axis = [1.0, 0, 0];
    slide.limits.lower = -0.05;
    slide.limits.upper = 0.4;
    final screw = model.addJoint(Joint("screw", JointType.Continuous, base, shaft));
    screw.axis = [1.0, 0, 0];
    model.addCoupling(materia.robot.model.JointCoupling("thread", slide.id, screw.id, 100, 0));
    final tip = model.addFrame(Frame("tip", carriage));
    final group = Manipulator(model, base.id, tip.id);
    final fixture = CollisionFixture(group, [0.0]);
    fixture.mechanism("nut", carriage.id, box(-0.02, 0.02, -0.04, 0.04, -0.04, 0.04));
    fixture.mechanism("screw", shaft.id, box(-0.1, 0.5, -0.006, 0.006, -0.006, 0.006));
    fixture.fixture("work", box(0.28, 0.32, 0.025, 0.04, -0.025, 0.025), true);
    final clearance = fixture.clearance();
    check(clearance.violation([0.0]) == null && clearance.violation([0.1]) == null,
      "a driven nut's designed engagement stays clear at rest and through travel");
    final hit = clearance.violation([0.3]);
    check(hit != null && (hit.a == "work" || hit.b == "work"),
      "drive contact does not exempt the carriage from a workpiece collision");
  }

  static function testMovingRackContact():Void {
    final model = RobotModel("rack-pinion-clearance");
    final base = model.addLink(Link("base"));
    final carriage = model.addLink(Link("carriage"));
    final pinion = model.addLink(Link("pinion"));
    final slide = model.addJoint(Joint("track", JointType.Prismatic, base, carriage));
    slide.axis = [1.0, 0, 0];
    slide.parentFramePosition = [0.0, 0, 0.02];
    slide.limits.lower = 0.0;
    slide.limits.upper = 0.4;
    final shaft = model.addJoint(Joint("pinion", JointType.Continuous, carriage, pinion));
    shaft.axis = [0.0, 1, 0];
    model.addCoupling(materia.robot.model.JointCoupling("rack", slide.id, shaft.id, -50, 0));
    final tip = model.addFrame(Frame("tip", carriage));
    final group = Manipulator(model, base.id, tip.id);
    final fixture = CollisionFixture(group, [0.0]);
    fixture.mechanism("carriage", carriage.id, box(-0.02, 0.02, -0.04, 0.04, 0.08, 0.1));
    fixture.mechanism("pinion", pinion.id, box(-0.03, 0.03, -0.01, 0.01, -0.03, 0.03));
    fixture.mechanism("rack", base.id, box(-0.1, 0.6, -0.01, 0.01, -0.02, 0));
    fixture.fixture("work", box(0.28, 0.32, -0.02, 0.02, 0.01, 0.04), true);
    final clearance = fixture.clearance();
    check(clearance.violation([0.0]) == null && clearance.violation([0.1]) == null,
      "a moving pinion retains its designed engagement with the fixed rack");
    final hit = clearance.violation([0.3]);
    check(hit != null && (hit.a == "work" || hit.b == "work") && (hit.a == "pinion" || hit.b == "pinion"),
      "rack engagement does not exempt the pinion from another body on the same fixed link");
  }

  /** The vertices of the box spanning the given ranges. */
  static function box(x0:Float, x1:Float, y0:Float, y1:Float, z0:Float, z1:Float):Array<Float> {
    final result:Array<Float> = [];
    for (x in [x0, x1]) {
      for (y in [y0, y1]) {
        for (z in [z0, z1]) {
          result.push(x);
          result.push(y);
          result.push(z);
        }
      }
    }
    return result;
  }

  /**
   * A 2R arm in the XY plane, links 0.3 m long (bars of 5 cm), with `fixed` bodies on the base link. The second link is
   * the tool.
   */
  static function rig(fixed:Array<{name:String, vertices:Array<Float>}>,
      linkWidth:Float = 0.025,
      ?reference:Array<Float>):{
        arm:Manipulator,
        clearance:CollisionClearance
      } {
    final model = RobotModel("clearance-arm");
    final base = model.addLink(Link("base"));
    final link1 = model.addLink(Link("link1"));
    final link2 = model.addLink(Link("link2"));
    final joint1 = model.addJoint(Joint("joint1", JointType.Revolute, base, link1));
    joint1.axis = [0.0, 0.0, 1.0];
    final joint2 = model.addJoint(Joint("joint2", JointType.Revolute, link1, link2));
    joint2.parentFramePosition = [0.3, 0.0, 0.0];
    joint2.axis = [0.0, 0.0, 1.0];
    final tip = model.addFrame(Frame("tip", link2));
    tip.position = [0.3, 0.0, 0.0];
    final arm = Manipulator(model, base.id, tip.id);
    final pose = reference ?? [0.0, 0.0];
    final fixture = CollisionFixture(arm, pose);
    fixture.mechanism("upper", link1.id, box(0.0, 0.3, -linkWidth, linkWidth, -linkWidth, linkWidth));
    fixture.mechanism("forearm", link2.id, box(0.0, 0.3, -linkWidth, linkWidth, -linkWidth, linkWidth), true);
    for (body in fixed) fixture.fixture(body.name, body.vertices, true);
    return {arm: arm, clearance: fixture.clearance()};
  }

  static function testPosesAndPath():Void {
    // A post beside the straight arm, 0.1 m to its left, between 0.2 and 0.25 m out.
    final post = {name: "post", vertices: box(0.2, 0.25, 0.1, 0.2, -0.05, 0.05)};
    final cell = rig([post]);
    check(cell.clearance.violation([0.0, 0.0]) == null, "the straight arm is clear of the post");
    check(cell.clearance.violation([0.0, -1.0]) == null, "the forearm folded away from the post is clear");
    final hit = cell.clearance.violation([0.6, 0.0]);
    check(hit != null, "the arm swung toward the post hits it");
    final names = hit == null ? "" : hit.a + "," + hit.b;
    check(names.contains("post") && names.contains("upper"), 'the violation names the parts, got $names');
    check(hit != null && hit.distance <= 0.0, "the arm overlaps the post");
    // A motion whose end poses are both clear but whose path goes through the post: the arm swings from along X to nearly along Y.
    check(cell.clearance.violation([1.4, 0.0]) == null, "the arm swung well past the post is clear");
    check(cell.clearance.sweep([0.0, 0.0], [1.4, 0.0]) != null,
      "the arm swinging round through the post is found along the way");
    check(cell.clearance.sweep([0.0, 0.0], [-1.4, 0.0]) == null, "the same swing away from the post is clear");
    check(cell.clearance.pairCount() > 0 && cell.clearance.bodyCount() == 6,
      "three mechanical frames and three collision bodies check the arm against the post");
  }

  static function testMargins():Void {
    // A table whose top is 3 mm below the arm's bars: closer than the 5 mm margin, but not touching.
    final table = {name: "table", vertices: box(-0.2, 0.8, -0.5, 0.5, -0.2, -0.025 - 0.003)};
    final cell = rig([table]);
    final tight = cell.clearance.violation([0.0, 0.0]);
    check(tight != null && tight.distance > 0.0 && tight.distance < CollisionClearance.MARGIN,
      "3 mm above the table is a violation of the margin, not a collision");
    check(tight != null && Math.abs(tight.distance - 0.003) < 0.0005,
      'its distance is 3 mm, got ${tight == null ? -1 : tight.distance * 1000} mm');
    // The tool in the contact zone may come as close as the contact margin: 3 mm is clear for the forearm but not the upper arm.
    final contact = cell.clearance.violation([0.0, 0.0], true);
    check(contact != null && contact.a != "forearm" && contact.b != "forearm",
      'only the arm itself, not the tool, is held to the margin there, got ${contact == null ? "" : contact.a + "," + contact.b}');
    final lifted = rig([{name: "table", vertices: box(-0.2, 0.8, -0.5, 0.5, -0.2, -0.025 - 0.00025)}]);
    check(lifted.clearance.violation([0.0, 0.0], true) != null, "0.25 mm is closer than even the contact margin");
    final roomy = rig([{name: "table", vertices: box(-0.2, 0.8, -0.5, 0.5, -0.2, -0.025 - 0.02)}]);
    check(roomy.clearance.violation([0.0, 0.0]) == null, "20 mm above the table is clear");
    // With a margin wider than the gap the violation reports the distance between the faces.
    final wideFixture = CollisionFixture(cell.arm, [0.0, 0.0], 0.05, 0.05);
    wideFixture.mechanism("forearm", "link2", box(0.0, 0.3, -0.025, 0.025, -0.025, 0.025), true);
    wideFixture.fixture("table", box(-0.2, 0.8, -0.5, 0.5, -0.2, -0.025 - 0.0123), true);
    final strict = wideFixture.clearance();
    final found = strict.violation([0.0, 0.0]);
    check(found != null && Math.abs(found.distance - 0.0123) < 1e-6,
      'the distance between parallel faces is measured, got ${found?.distance ?? -1}');
  }

  static function testMultiHullContactWindow():Void {
    final model = RobotModel("multi-hull-contact-window");
    final base = model.addLink(Link("base"));
    final upper = model.addLink(Link("upper"));
    final tool = model.addLink(Link("tool-link"));
    final shoulder = model.addJoint(Joint("shoulder", JointType.Revolute, base, upper));
    shoulder.axis = [0.0, 0.0, 1.0];
    final elbow = model.addJoint(Joint("elbow", JointType.Revolute, upper, tool));
    elbow.parentFramePosition = [0.3, 0.0, 0.0];
    elbow.axis = [0.0, 0.0, 1.0];
    final tip = model.addFrame(Frame("tip", tool));
    final arm = Manipulator(model, base.id, tip.id);
    final toolHull = box(0.0, 0.3, -0.01, 0.01, -0.01, 0.01);
    final bodies = CollisionClearance.combine([
      CollisionClearance.convex("tool", tool.id, toolHull, true),
      CollisionClearance.convex("tool", tool.id, toolHull.copy(), true),
      CollisionClearance.convex("fixture", base.id, box(0.4, 0.42, -0.01, 0.01, 0.01025, 0.03)),
      CollisionClearance.convex("fixture", base.id, box(0.43, 0.45, -0.01, 0.01, 0.01025, 0.03)),
      CollisionClearance.convex("other", base.id, box(0.46, 0.48, -0.01, 0.01, 0.01025, 0.03))
    ]);
    final clearance = CollisionClearance(arm, bodies, [0.0, 0.0], () -> NativeCollisionWorld());
    final initial = clearance.violation([0.0, 0.0], true);
    check(initial != null && (initial.a == "fixture" || initial.b == "fixture"),
      "named CAD member initially violates the contact margin across its compound hulls");
    clearance.apply(ClearanceChange.OpenWindow("tool", "fixture", null), [0.0, 0.0]);
    final outsideWindow = clearance.violation([0.0, 0.0], true);
    check(outsideWindow != null && (outsideWindow.a == "other" || outsideWindow.b == "other"),
      "a contact window covers every tool/target hull but keeps other obstacle pairs checked");
    clearance.apply(ClearanceChange.CloseWindow("tool", "fixture"), [0.0, 0.0]);
    final restored = clearance.violation([0.0, 0.0], true);
    check(restored != null && (restored.a == "fixture" || restored.b == "fixture"),
      "closing a compound contact window restores the original checks");
    clearance.world.dispose();
  }

  static function testTouchingByDesign():Void {
    // The upper arm and forearm bars meet at the elbow in the reference pose: neighbours that touch there are not counted,
    // however the arm folds. A body on a farther link that touches in the reference is a violation.
    final cell = rig([]);
    check(cell.clearance.violation([0.0, 0.0]) == null, "bars that meet at the elbow are not a collision");
    check(cell.clearance.violation([0.0, 2.0]) == null, "the elbow turning does not make its own bars collide");
    check(cell.clearance.pairCount() == 0, "no pair is checked in an arm of two neighbouring links");
  }

  static function testCrossingEdges():Void {
    // A thin bar across the forearm's path, at the forearm's height: no corner of either lies inside the other, but they cross.
    final bar = {name: "bar", vertices: box(0.45, 0.46, -0.2, 0.2, -0.006, 0.006)};
    final cell = rig([bar], 0.004);
    final crossing = cell.clearance.violation([0.0, 0.0]);
    check(crossing != null, "a bar across the arm is a collision although no corner of either is inside the other");
    check(crossing != null && crossing.distance <= 0.0, "they overlap");
    final below = rig([{name: "bar", vertices: box(0.45, 0.46, -0.2, 0.2, -0.02, -0.0121)}], 0.004);
    check(below.clearance.violation([0.0, 0.0]) == null, "the same bar 8 mm under the arm is clear");
  }

  static function testBoundsPreserveHullChecks():Void {
    // Compare the broad-phase result with direct hull distances throughout a
    // rotation. Long thin obstacles defeat spheres; rotated bars and near
    // contact ensure a box cannot replace the exact hull test.
    final obstacles = [
      box(-2.0, 2.0, 0.07, 0.09, -0.01, 0.01),
      box(0.44, 0.46, -2.0, 2.0, -0.01, 0.01),
      box(-2.0, 2.0, -2.0, 2.0, -0.04, -0.026)
    ];
    for (vertices in obstacles) {
      final model = RobotModel("bounds-clearance");
      final base = model.addLink(Link("base"));
      final moving = model.addLink(Link("moving"));
      final obstacle = model.addLink(Link("obstacle"));
      model.addJoint(Joint("fixture", JointType.Fixed, base, obstacle));
      final joint = model.addJoint(Joint("turn", JointType.Revolute, base, moving));
      joint.axis = [0.0, 0.0, 1.0];
      final flange = model.addFrame(Frame("flange", moving));
      final group = Manipulator(model, base.id, flange.id);
      final tool = box(0.3, 0.6, -0.025, 0.025, -0.025, 0.025);
      final fixture = CollisionFixture(group, [0.0]);
      fixture.mechanism("tool", moving.id, tool, true);
      fixture.fixture("obstacle", vertices, true);
      final clearance = fixture.clearance();
      for (sample in 0...61) {
        final q = [-Math.PI + sample * Math.PI / 30];
        final poses = group.linkPoses(q, [moving.id, obstacle.id]);
        function placed(points:Array<Float>, pose:Transform3):Array<Float> {
          final result:Array<Float> = [];
          for (i in 0...(points.length / 3).toInt()) {
            final point = pose.transformPointVec(Vec3(points[3 * i], points[3 * i + 1], points[3 * i + 2]));
            result.push(point.x);
            result.push(point.y);
            result.push(point.z);
          }
          return result;
        }
        for (contact in [false, true]) {
          final margin = contact ? CollisionClearance.CONTACT_MARGIN : CollisionClearance.MARGIN;
          final exact = ConvexDistance.between(placed(tool, poses[0]), placed(vertices, poses[1]), margin);
          check((clearance.violation(q, contact) != null) == (exact < margin),
            "bounds preserve exact rotated hull clearance and contact margins");
        }
      }
    }
  }

  static function testSolidEdges():Void {
    // The distance between hulls: two boxes 0.05 apart face to face, and 0.05 apart edge to edge (a diagonal gap of 0.05 * sqrt(2)).
    final a = box(0.0, 1.0, 0.0, 1.0, 0.0, 1.0);
    near(ConvexDistance.between(a, box(1.05, 2.0, 0.0, 1.0, 0.0, 1.0), 1.0), 0.05, 1e-9, "boxes apart face to face");
    near(ConvexDistance.between(a, box(1.05, 2.0, 1.05, 2.0, 0.0, 1.0), 1.0),
      0.05 * Math.sqrt(2),
      1e-9,
      "boxes apart edge to edge");
    near(ConvexDistance.between(a, box(1.05, 2.0, 1.05, 2.0, 1.05, 2.0), 1.0),
      0.05 * Math.sqrt(3),
      1e-9,
      "boxes apart corner to corner");
    check(ConvexDistance.between(a, box(0.5, 1.5, 0.5, 1.5, 0.5, 1.5), 1.0) == 0.0,
      "overlapping boxes are at no distance");
    check(ConvexDistance.between(a,
      box(1.0, 2.0, 0.0, 1.0, 0.0, 1.0), 1.0) == 0.0, "touching boxes are at no distance");
    // Two bars that cross, edges against faces, with no corner of either inside the other.
    check(ConvexDistance.between(box(0.0, 1.0, 0.4, 0.6, -0.01, 0.01), box(0.4, 0.6, 0.0, 1.0, -0.02, 0.02), 1.0)
      == 0.0,
      "crossing bars overlap");
    near(ConvexDistance.between(box(0.0, 1.0, 0.4, 0.6, -0.01, 0.01), box(0.4, 0.6, 0.0, 1.0, 0.03, 0.05), 1.0),
      0.02,
      1e-9,
      "crossing bars one above the other");
    // A cylinder (a 24-sided prism, as hulls of round parts are) against a box face, upright and tilted 45 degrees: the nearest
    // corner to the face is the distance. Prisms are symmetric and give flat simplices, which a naive search takes for overlap.
    for (tilt in [0.0, Math.PI / 4, 1.0]) {
      final prism:Array<Float> = [];
      for (end in [0.0, 0.05]) {
        for (side in 0...24) {
          final angle = 2 * Math.PI * side / 24;
          final x = 0.013 * Math.cos(angle);
          final y = 0.013 * Math.sin(angle);
          final z = end;
          prism.push(x * Math.cos(tilt) + z * Math.sin(tilt) + 0.05);
          prism.push(y);
          prism.push(-x * Math.sin(tilt) + z * Math.cos(tilt) + 0.2);
        }
      }
      var lowest = Math.POSITIVE_INFINITY;
      for (i in 0...48) lowest = Math.min(lowest, prism[3 * i + 2]);
      near(ConvexDistance.between(prism, box(-1.0, 1.0, -1.0, 1.0, lowest - 0.5, lowest - 0.003), 1.0),
        0.003,
        1e-9,
        'a cylinder tilted $tilt rad over a face');
    }
    // Far apart: the search stops at a separating plane's gap, which is at least `enough`.
    check(ConvexDistance.between(a, box(5.0, 6.0, 0.0, 1.0, 0.0, 1.0), 0.1) >= 0.1,
      "far boxes are reported farther than the margin asked");
  }

  static function near(actual:Float, expected:Float, tolerance:Float, message:String):Void {
    assertions++;
    if (!(Math.abs(actual - expected)
      <= tolerance)) {
      throw 'Assertion failed: $message (expected $expected, got $actual)';
    }

  }

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'Assertion failed: $message';
  }
}
