import materia.collision.CollisionDescription;
import materia.collision.CollisionGeometry;
import materia.collision.native.NativeCollisionWorld;
import materia.robot.collision.RobotCollision;
import materia.robot.collision.RobotCollision.RobotCollisionOptions;
import materia.robot.model.CollisionShape;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.profile.RobotProfile;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulationHarness;
import materia.robot.simulation.SimulationSpace;
import materia.spatial.Transform3;

/**
 * One collision description shared by the coal world and the MuJoCo
 * simulation (COLLISION.md CL3b): the simulation excludes exactly the link
 * pairs the description allows (a declared base–forearm allowance included)
 * instead of computing its own, gets the description's hulls, and at
 * sampled configurations every MuJoCo contact is a collision in the coal
 * world.
 */
class CollisionMuJoCoTests {
  static var assertions = 0;
  static final BOXES = [[1.4, 0.9, 0.0, 0.2, 0.2, 0.3], [-0.2, 1.3, 0.0, 0.25, 0.15, 0.3]];

  public static function main():Void {
    testSharedDescription();
    testConvexPoseAndInflation();
    println('Collision MuJoCo tests passed ($assertions assertions)');
  }

  /** Authored convex pose/contact reaches MuJoCo; query inflation stays in coal. */
  static function testConvexPoseAndInflation():Void {
    final model = RobotModel("posed-convex");
    model.collisionApproximation = materia.robot.model.CollisionApproximation.None;
    final link = model.addLink(Link("base"));
    final points = [for (i in 0...8) for (axis in 0...3)(((i >> axis) & 1) == 0 ? -1 : 1) * (axis == 0 ? 0.3 : 0.05)];
    final shape = CollisionShape(Convex(points),
      [1.0, 0, 0],
      [0.0, 0.0, Math.sin(Math.PI / 4), Math.cos(Math.PI / 4)]) {
        inflation = 0.1,
        surface = materia.robot.model.CollisionShape.ContactSurface([0.7, 0.01, 0.001], 4, 0.01, 0.9),
        contact = materia.robot.model.CollisionShape.ShapeContact.PairsAndEnvironment
      };
    link.collisionShapes.push(shape);
    final description = CollisionDescription();
    RobotCollision.describe(description, model, RobotCollisionOptions("posed"));
    // Make these checked pairs in the query world, including the fixed robot root.
    for (x in [1.0, 1.12]) {
      final body = description.addBody("box", 1, false, Transform3.fromTranslation(x, 0.2, 0));
      description.addObject("box", body, Transform3.identity(), Box(0.02, 0.02, 0.02));
    }
    final world = NativeCollisionWorld();
    description.build(world);
    check(world.distances(0).length == 2, "coal signed distances apply the authored convex pose and inflation");
    check(world.colliding(0).length == 2, "convex collision queries agree with the inflated signed distances");
    final harness = SimulationHarness(0.01, 1, SimulationSpace.MUJOCO);
    final runtime = harness.simulation.addRobot(RobotRuntimeCompiler.compile(model, RobotProfile()));
    final physical = harness.spawnBox([1.0, 0.2, 0], [0.02, 0.02, 0.02], true, 1.0);
    final near = harness.spawnBox([1.12, 0.2, 0], [0.02, 0.02, 0.02], true, 1.0);
    harness.step();
    final contacts = harness.simulation.robotContacts(runtime);
    check(contacts.any(c -> c.active && c.otherObject == physical.handle.rawValue),
      "MuJoCo collides with the posed convex shape using its environment contact filter");
    check(!contacts.any(c -> c.active && c.otherObject == near.handle.rawValue),
      "MuJoCo receives the convex geometry without query inflation");
    harness.dispose();
    world.dispose();
  }

  /** Base -> shoulder (z) -> upper -> elbow (z, x = 1) -> fore: boxes along the links, a hull on the upper arm. */
  static function arm():RobotModel {
    final model = RobotModel("arm");
    final base = model.addLink(Link("base"));
    final upper = model.addLink(Link("upper"));
    final fore = model.addLink(Link("fore"));
    final shoulder = model.addJoint(Joint("shoulder", JointType.Revolute, base, upper));
    shoulder.axis = [0.0, 0, 1];
    shoulder.limits.lower = -3.1;
    shoulder.limits.upper = 3.1;
    shoulder.limits.velocity = 2;
    shoulder.limits.effort = 100;
    final elbow = model.addJoint(Joint("elbow", JointType.Revolute, upper, fore));
    elbow.axis = [0.0, 0, 1];
    elbow.limits.lower = -3.1;
    elbow.limits.upper = 3.1;
    elbow.limits.velocity = 2;
    elbow.limits.effort = 100;
    elbow.parentFramePosition = [1.0, 0, 0];
    for (link in [base, upper, fore]) link.inertiaTensor = [0.01, 0, 0, 0, 0.01, 0, 0, 0, 0.01];
    base.collisionShapes.push(CollisionShape(Box(0.2, 0.2, 0.1)));
    upper.collisionShapes.push(CollisionShape(Box(0.4, 0.05, 0.05), [0.5, 0, 0]));
    fore.collisionShapes.push(CollisionShape(Box(0.5, 0.05, 0.05), [0.55, 0, 0]));
    return model;
  }

  static function cube(x:Float,
      y:Float, z:Float, half:Float):Array<Float> return [for (i in 0...8) for (axis in 0...3)(if (axis
    == 0) x else if (axis == 1) y else z) + (if (((i >> axis) & 1) == 1) half else -half)];

  static function testSharedDescription():Void {
    final model = arm();
    final description = CollisionDescription();
    final options = RobotCollisionOptions("arm");
    model.links[1].collisionShapes.push(CollisionShape(Convex(cube(0.3, 0, 0.0, 0.06))));
    final robot = RobotCollision.describe(description, model, options);
    final boxes = [for (box in BOXES) description.addFixed('box',
      Transform3.fromTranslation(box[0], box[1], box[2]),
      CollisionGeometry.Box(box[3], box[4], box[5]),
      1)];
    final world = NativeCollisionWorld();
    final build = description.build(world);
    check(build.layoutErrors.length == 0, "the cell starts clear");
    final excludes = RobotCollision.simulationExcludes(description, build, robot);
    final pairs = [for (i in 0...(excludes.length / 2).toInt()) excludes[2 * i] + "-" + excludes[2 * i + 1]];
    check(pairs.join(",") == "0-1,1-2",
      'the description allows base-upper and upper-fore, and checks base-fore (${pairs.join(",")})');
    final hulls = [for (shape in model.links[1].collisionShapes) if (switch shape.geometry {
      case Convex(_):
        true;
      case _:
        false;
    }) materia.robot.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape(1, shape)];
    check(hulls.length == 1 && hulls[0].link == 1, "the description's hull feeds the simulation");
    final blueprint = RobotRuntimeCompiler.compile(model, RobotProfile());

    /** MuJoCo's contacts with the robot at `q` (a fresh simulation, one step), with or without the shared excludes. */
    function contactsAt(q:Array<Float>, shared:Bool):Array<{link:Int, otherLink:Int, box:Int, distance:Float}> {
      final harness = SimulationHarness(0.01, 1, SimulationSpace.MUJOCO);
      final simulation = harness.simulation;
      final runtime = simulation.addRobotAtPose(blueprint,
        [0, 0, 0],
        [0, 0, 0, 1],
        {holdAtRest: false, linkExcludes: shared ? excludes : null});
      final objects = [for (box in BOXES) harness.spawnBox([box[0], box[1], box[2]], [box[3], box[4], box[5]])];
      simulation.setJointPositions(0, q);
      harness.step();
      final found = [for (c in simulation.robotContacts(runtime)) if (c.active && c.distance <= 0) {
        var box = -1;
        for (i in 0...objects.length) {
          if (objects[i].handle.rawValue == c.otherObject) box = i;
        }
        {
          link: c.linkIndex, otherLink: c.otherKind == RobotLink ? c.otherLink : -1, box: box, distance: c.distance
        };
      }];
      harness.dispose();
      return found;
    }

    // Folded back, the forearm reaches over the base. SimKit's own rule excludes the pair (its
    // bounding-radius test calls them overlapping at rest); the description checks it, and with its
    // excludes MuJoCo reports the contact, as coal does.
    final folded = [0.0, 3.0];
    function baseFore(found:Array<{link:Int, otherLink:Int, box:Int,
      distance:Float}>):Int return found.count(c -> (c.link == 0 && c.otherLink == 2)
      || (c.link == 2 && c.otherLink == 0));
    check(baseFore(contactsAt(folded, false)) == 0, "SimKit's own rule excludes the base and the forearm");
    check(baseFore(contactsAt(folded, true)) > 0, "with the description's excludes MuJoCo reports their contact");
    robot.bodies.place(build, robot.bodies.state(folded));
    final baseBody = build.bodies[robot.linkBody("base")];
    final foreBody = build.bodies[robot.linkBody("fore")];
    check(world.colliding(0.0).any(p -> (p.bodyA == baseBody
      && p.bodyB == foreBody) || (p.bodyA == foreBody && p.bodyB == baseBody)),
      "and coal reports it too");

    // Sampled configurations: every MuJoCo contact is a collision in the coal world.
    var rng = 7;
    var contacts = 0;
    function next():Float {
      rng = (rng * 1103515245 + 12345) & 0x7fffffff;
      return rng / 2147483647.0 * 2.0 - 1.0;
    }
    for (_ in 0...60) {
      final q = [3.0 * next(), 3.0 * next()];
      robot.bodies.place(build, robot.bodies.state(q));
      final colliding = world.colliding(1e-4);
      for (contact in contactsAt(q, true)) {
        contacts++;
        final a = build.bodies[robot.bodies.bodies[contact.link]];
        final b = if (contact.otherLink >= 0) build.bodies[robot.bodies.bodies[contact.otherLink]]
          else if (contact.box >= 0) build.bodies[description.objects[boxes[contact.box]].body] else -2;
        final found = colliding.filter(p -> (p.bodyA == a && p.bodyB == b) || (p.bodyA == b && p.bodyB == a));
        check(found.length > 0,
          'MuJoCo contact link ${contact.link} / ${contact.otherLink >= 0 ? "link " + contact.otherLink : "box " + contact.box} at q $q (depth ${contact.distance}) is a coal collision');
      }
    }
    check(contacts > 0, 'the sampled configurations touch ($contacts contacts)');
    println('CL3B cross-check: $contacts MuJoCo contacts over 60 configurations, all coal collisions');
    world.dispose();
  }

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'assertion failed: $message';
  }
}
