import materia.collision.CollisionBuild;
import materia.collision.CollisionDescription;
import materia.collision.CollisionGeometry;
import materia.collision.CollisionMargins;
import materia.collision.CollisionPairRule;
import materia.collision.CollisionPairStatus;
import materia.collision.native.NativeCollisionWorld;
import materia.machine.pressbrake.planning.PressCollisionBody;
import materia.motion.robot.CollisionPlannerSpace;
import materia.motion.robot.ManipulatorPlannerSpace;
import materia.robot.collision.CollisionClearance;
import materia.robot.collision.RobotCollision;
import materia.robot.collision.RobotCollision.RobotCollisionOptions;
import materia.robot.manipulation.Manipulator;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Optional cell fixtures and stock-contact policy for reach clearance checks. */
typedef BendingReachClearanceOptions = {
  ?fixtures:CollisionDescription,
  ?supportContact:String,
  ?carrySheet:Bool
}

/** Full mounted arm/tool hulls and optional rigidly carried stock against the measured press state. */
class BendingReachClearance implements std.Disposable {
  final description:CollisionDescription;
  final build:CollisionBuild;
  final space:ManipulatorPlannerSpace;

  public function new(arm:Manipulator, reference:Array<Float>, baseFromPress:Transform3,
      press:Array<PressCollisionBody>, sheet:Array<PressCollisionBody>,
      ?clearanceOptions:BendingReachClearanceOptions) {
    final fixtures = clearanceOptions?.fixtures;
    final supportContact = clearanceOptions?.supportContact;
    final carrySheet = clearanceOptions?.carrySheet ?? false;
    description = CollisionDescription();
    final options = RobotCollisionOptions("bending-arm") {
      reference = arm.stateOf(reference).q,
      declareArticulation = !carrySheet
    };
    final robot = RobotCollision.describe(description, arm.robot, options);
    addFixtures(description, press, baseFromPress, 1);
    var stockBody = -1;
    if (carrySheet) {
      if (sheet.length == 0) throw "Carried clearance needs the complete stock geometry";
      final carrier = robot.model.bodyIndex(arm.flangeLink);
      if (carrier < 0) throw "Carried clearance lost its tool carrier";
      final pose = description.bodies[robot.bodies.bodies[carrier]].pose;
      final carrierFromWorld = Transform3.from(Vec3(pose.x, pose.y, pose.z),
        Quat(pose.qx, pose.qy, pose.qz, pose.qw)).inverse();
      stockBody = robot.bodies.carry(carrier, "carried-sheet", 2);
      addFixtures(description, sheet, baseFromPress, 2, stockBody, carrierFromWorld);
    } else {
      addFixtures(description, sheet, baseFromPress, 2);
    }
    if (fixtures != null) description.append(fixtures);
    final margins = CollisionMargins(3, CollisionClearance.MARGIN);
    final tool = BendingVacuumTool().build(materia.machine.robotics.RobotFlange(50));
    final members = BendingStockClearance.contacts(tool, "bending-arm/arm/tool/");
    final stockObjects = [for (i in 0...description.objects.length)
      if (description.objects[i].body >= 0 && description.bodies[description.objects[i].body].group == 2) i];
    final cupObjects = [for (i in 0...description.objects.length)
      if (members.contains(description.objects[i].name)) i];
    if (cupObjects.length == 0) throw "Bending reach lost the typed suction contact geometry";
    if (carrySheet) {
      if ([for (object in description.objects) if (object.body == stockBody) object].length == 0)
        throw "Carried clearance has no material pieces";
      // A payload inherits no rigid-link or reference-overlap exemptions.
      description.setHeldContacts(stockBody, cupObjects, CollisionPairRule.Check, CollisionPairStatus.ProcessContact,
        BendingStockClearance.CUP_MARGIN);
      robot.bodies.declare();
    } else {
      BendingStockClearance.describe(description, stockObjects, cupObjects);
    }
    if (supportContact != null) BendingSupportClearance.describe(description, supportContact, cupObjects);
    build = description.build(NativeCollisionWorld());
    space = ManipulatorPlannerSpace(CollisionPlannerSpace(description, build, robot.bodies, margins), arm,
      reference);
  }

  /** Stock is expressed at the reference pose, in press mm, and follows the flange link thereafter. */
  public static function carrying(arm:Manipulator, reference:Array<Float>, baseFromPress:Transform3,
      press:Array<PressCollisionBody>, sheet:Array<PressCollisionBody>,
      ?fixtures:CollisionDescription):BendingReachClearance
    return BendingReachClearance(arm, reference, baseFromPress, press, sheet, {
      fixtures: fixtures,
      carrySheet: true
    });

  static function addFixtures(description:CollisionDescription, bodies:Array<PressCollisionBody>,
      baseFromPress:Transform3, group:Int, carrier:Int = -1,
      ?carrierFromWorld:Transform3):Void {
    for (body in bodies) {
      for (piece in body.pieces()) {
        final vertices:Array<Float> = [];
        for (point in piece.vertices()) {
          var placed = baseFromPress.transformPointVec(Vec3(point.x * 0.001, point.y * 0.001, point.z * 0.001));
          if (carrierFromWorld != null) placed = carrierFromWorld.transformPointVec(placed);
          vertices.push(placed.x);
          vertices.push(placed.y);
          vertices.push(placed.z);
        }
        final name = '${body.owner}/' + piece.id;
        if (carrier < 0) {
          description.addFixed(name, Transform3.identity(), CollisionGeometry.Convex(vertices), group,
            body.error * 0.001, "canonical press/stock sample");
        }
        else {
          description.addObject(name, carrier, Transform3.identity(), CollisionGeometry.Convex(vertices),
            {inflation: body.error * 0.001, source: "complete carried sheet at its measured reference"});
        }
      }
    }
  }

  public function violation(q:Array<Float>):Null<String> {
    final found = space.violation(q);
    if (found == null) return null;
    final a = build.objectOf(found.a);
    final b = build.objectOf(found.b);
    if (a < 0 || b < 0) throw "Bending reach collision lost its object ownership";
    return '${description.objects[a].name}/${description.objects[b].name}: ${found.distance} m, required ${found.required} m';
  }

  /** Certify the whole joint-space line, including carried material between its endpoints. */
  public function edgeClear(from:Array<Float>, to:Array<Float>):Bool
    return space.edgesClear(from.concat(to), 1)[0];

  /** Certify every polynomial interval of a compiled handling motion, including between samples. */
  public function checkMotion(plan:materia.motion.trajectory.ExecutionPlan, velocity:Array<Float>):Void {
    final motion = materia.motion.trajectory.Trajectory.fromSegments(plan.segments());
    var clear:Bool;
    var reason = "";
    {
      defer motion.dispose();
      clear = materia.motion.robot.JointPathTiming.certified(space, motion, velocity, 16, value -> reason = value);
    }
    if (!clear) throw "Handling trajectory cannot be certified clear of the cell fixtures: " + reason;
  }

  public function dispose():Void space.dispose();
}
