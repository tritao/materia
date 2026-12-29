import TendingElectricRecords;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.collision.CollisionDescription;
import materia.collision.CollisionGeometry;
import materia.collision.CollisionPairRule;
import materia.collision.CollisionPairStatus;
import materia.collision.kinematics.ModelBodies;
import materia.collision.native.NativeCollisionWorld;
import materia.kinematics.KinematicBodyPairs;
import materia.kinematics.KinematicSnapshot;
import materia.kinematics.KinematicState;
import materia.kinematics.MotionReach;
import materia.motion.robot.CollisionPlannerSpace;
import materia.robot.runtime.RobotRuntimeIdentity;
import materia.robot.simulation.Simulation;
import materia.spatial.Transform3;
import nativekit.sim.SimObject;

/** Continuous clearance of an arm path at the observed cell state. */
typedef TendingObservedPathProof = {
  var passed:Bool;
  var continuous:Bool;
  var edgesChecked:Int;
  var maximumPointMotionBoundMm:Float;
  var maximumFKMismatchMm:Float;
  var pointReserveMm:Float;
  var fixtureCommandContacts:Array<String>;
  var scope:String;
}

/** The checked arm correction that centres a gripper on the observed stock. */
typedef TendingGraspAlignment = {
  var from:Array<Float>;
  var to:Array<Float>;
  var proof:TendingObservedPathProof;
  var observedStock:TendingFrameRecord;
  var targetWrist:TendingFrameRecord;
  var translationMm:Array<Float>;
  var poseSource:String;
  var hardwareQualified:Bool;
}

typedef TendingGraspQueryControls = {
  var positiveControl:TendingObservedPathProof;
  var negativeControlRejectsOverlap:Bool;
  var queryOnly:Bool;
}

/** Observed scene state and edge/path parameters for `TendingGraspRegistration.check`. */
typedef TendingObservedPathCheck = {
  var scene:TendingElectricSimScene;
  var sim:Simulation;
  var fixed:Array<{name:String, object:SimObject}>;
  var carried:Array<{side:String, object:SimObject}>;
  var from:Array<Float>;
  var to:Array<Float>;
  var maximumPointMotionMm:Float;
  var activeObject:Int;
  var fixtureCommandContacts:Array<String>;
  @:optional var syntheticOverlap:Bool;
  @:optional var path:Array<Array<Float>>;
}

/** Observed, bounded grasp-centre registration. No stock placement or attachment. */
class TendingGraspRegistration {
  static final RESERVE = 0.00012;
  static function pose(f:AssemblyFrame):Transform3 return Transform3(f.x, f.y, f.z, f.qx, f.qy, f.qz, f.qw);
  static function physical(sim:Simulation, link:Int):AssemblyFrame {
    final p = sim.linkPose(0, link);
    return AssemblyFrame(p.position[0], p.position[1], p.position[2], p.rotation[0], p.rotation[1], p.rotation[2],
      p.rotation[3]);
  }
  static function objectFrame(sim:Simulation, object:SimObject):AssemblyFrame {
    final p = sim.objectPose(object);
    return AssemblyFrame(p.x, p.y, p.z, p.qx, p.qy, p.qz, p.qw);
  }
  static function pieces(object:SimObject):Array<Array<Float>> {
    final vertices = object.shape.convexVertices();
    var counts = object.shape.convexPieceCounts();
    if (counts.length == 0) counts = [vertices.length];
    final result = [];
    var offset = 0;
    for (count in counts) {
      if (count < 12 || count % 3 != 0) throw "Observed collision checking needs physical convex pieces";
      result.push(vertices.slice(offset, offset + count));
      offset += count;
    }
    if (offset != vertices.length) throw "Physical convex-piece coverage differs";
    return result;
  }
  public static function plan(scene:TendingElectricSimScene,
      sim:Simulation,
      object:SimObject,
      side:String,
      fixed:Array<{name:String, object:SimObject}>,
      carried:Array<{side:String, object:SimObject}>,
      maximumPointMotionMm:Float):TendingGraspAlignment {
    final wrist = physical(sim, scene.flangeLink), stock = objectFrame(sim, object);
    final local:AssemblyFrame = scene.graspFrames.get(side) ?? throw Exception('Missing grasp frame $side'),
      nominal = AssemblyFrames.compose(wrist, local);
    // Orientation already passed the vise's full-pose check. Register translation
    // while retaining the reviewed wrist orientation and local finger arrangement.
    final target:AssemblyFrame = AssemblyFrame(wrist.x + stock.x - nominal.x, wrist.y + stock.y - nominal.y,
      wrist.z + stock.z - nominal.z, wrist.qx, wrist.qy, wrist.qz, wrist.qw);
    final from = [for (j in scene.armJoints) sim.jointSample(0, j).get_position()],
      to = solveWrist(scene,
        sim,
        target,
        from);
    final proof = check({
      scene: scene,
      sim: sim,
      fixed: fixed,
      carried: carried,
      from: from,
      to: to,
      maximumPointMotionMm: maximumPointMotionMm,
      activeObject: -1,
      fixtureCommandContacts: []
    });
    return {
      from: from,
      to: to,
      proof: proof,
      observedStock: AssemblyFrames.record(stock),
      targetWrist: AssemblyFrames.record(target),
      translationMm: [(stock.x - nominal.x) * 1000, (stock.y - nominal.y) * 1000, (stock.z - nominal.z) * 1000],
      poseSource: "simulation observation; hardware sensing uncommissioned",
      hardwareQualified: false
    };
  }
  /** Uninflated closest hull distance at observed poses, with no simulation mutation. */
  public static function observedGapMm(sim:Simulation, a:SimObject, b:SimObject):Float {
    final world = NativeCollisionWorld();
    defer world.dispose();
    final ba = world.addBody(0);
    final bb = world.addBody(1);
    final identity = Transform3(0, 0, 0, 0, 0, 0, 1);
    world.setBodyPose(ba, pose(objectFrame(sim, a)));
    world.setBodyPose(bb, pose(objectFrame(sim, b)));
    final aa = [for (vertices in pieces(a)) world.add(ba, identity, Convex(vertices))];
    final ab = [for (vertices in pieces(b)) world.add(bb, identity, Convex(vertices))];
    final pairs = [for (i in aa) for (j in ab) materia.collision.CollisionPair(i, j, ba, bb)];
    var minimum = Math.POSITIVE_INFINITY;
    if (pairs.length == 0) throw "Stop-gap query needs both physical hulls";
    for (row in world.pairDistances(pairs)) {
      if (!Math.isFinite(row.distance)) throw "Stop-gap query is unproven";
      minimum = Math.min(minimum, row.distance * 1000);
    }
    return minimum;
  }
  public static function solveWrist(scene:TendingElectricSimScene,
      sim:Simulation,
      target:AssemblyFrame,
      from:Array<Float>):Array<Float> {
    final base:materia.cadbridge.AssemblySimulationBridge.AssemblyPartLink = scene.arm.partLinks.get("baseFlange")
      ?? throw Exception("Missing part link baseFlange");
    final relative = AssemblyFrames.compose(AssemblyFrames.inverse(physical(sim, base.link)), target);
    final answer = scene.graspManipulator
      .solve(Transform3.from(materia.spatial.Vec3(relative.x, relative.y, relative.z),
      materia.spatial.Quat(relative.qx, relative.qy, relative.qz, relative.qw)),
      from,
      materia.robot.manipulation.IkOptions(1e-9, 1e-8, 200).reaching());
    if (!answer.converged || answer.q.length != 6) throw "Observed grasp/extraction IK failed";
    return [for (i in 0...6) answer.q[i] + 2 * Math.PI * Math.round((from[i] - answer.q[i]) / (2 * Math.PI))];
  }
  public static function wristAt(scene:TendingElectricSimScene, sim:Simulation, q:Array<Float>):AssemblyFrame {
    final base:materia.cadbridge.AssemblySimulationBridge.AssemblyPartLink = scene.arm.partLinks.get("baseFlange")
      ?? throw Exception("Missing part link baseFlange");
    final local = scene.graspManipulator.forwardKinematics(q);
    final p = local.translation();
    final r = local.rotation();
    return AssemblyFrames.compose(physical(sim, base.link),
      AssemblyFrame(p.x, p.y, p.z, r.x, r.y, r.z, r.w));
  }
  public static function escape(scene:TendingElectricSimScene,
      sim:Simulation,
      deltaMm:Array<Float>,
      maximumStepMm:Float):Array<Array<Float>> {
    if (deltaMm.length != 3 || !Math.isFinite(maximumStepMm) || maximumStepMm <= 0) throw "Invalid extraction sampling";
    var squared = 0.0;
    for (v in deltaMm) {
      if (!Math.isFinite(v)) throw "Invalid extraction vector";
      squared += v * v;
    }
    final count = Math.ceil(Math.sqrt(squared) / maximumStepMm);
    if (count < 1 || count > 200) throw "Extraction exceeds its bounded local corridor";
    final start = physical(sim,
      scene.flangeLink);
    var q = [for (j in scene.armJoints) sim.jointSample(0, j).get_position()];
    final result = [q];
    for (i in 1...count + 1) {
      final target:AssemblyFrame = AssemblyFrame(start.x + deltaMm[0] * i / count * 0.001, start.y + deltaMm[1] * i
        / count * 0.001, start.z + deltaMm[2] * i / count * 0.001, start.qx, start.qy, start.qz, start.qw);
      q = solveWrist(scene, sim, target, q);
      result.push(q);
    }
    return result;
  }
  public static function checkPath(scene:TendingElectricSimScene,
      sim:Simulation,
      fixed:Array<{name:String, object:SimObject}>,
      carried:Array<{side:String, object:SimObject}>,
      path:Array<Array<Float>>,
      activeObject:Int,
      fixtureCommandContacts:Array<String>):TendingObservedPathProof {
    if (path.length < 2) throw "Observed path needs endpoints";
    return check({
      scene: scene,
      sim: sim,
      fixed: fixed,
      carried: carried,
      from: path[0],
      to: path[path.length - 1],
      maximumPointMotionMm: 0,
      activeObject: activeObject,
      fixtureCommandContacts: fixtureCommandContacts,
      syntheticOverlap: false,
      path: path
    });
  }
  /** Full observed geometry for a new edge; only declared working-stock contacts may be command envelopes. */
  public static function check(input:TendingObservedPathCheck):TendingObservedPathProof {
    final scene = input.scene;
    final sim = input.sim;
    final fixed = input.fixed;
    final carried = input.carried;
    final from = input.from;
    final to = input.to;
    final maximumPointMotionMm = input.maximumPointMotionMm;
    final activeObject = input.activeObject;
    final fixtureCommandContacts = input.fixtureCommandContacts;
    final syntheticOverlap = input.syntheticOverlap ?? false;
    final path = input.path;
    if (from.length != 6 || to.length != 6
      || !Math.isFinite(maximumPointMotionMm) || maximumPointMotionMm < 0) {
      throw "Invalid observed edge";
    }
    final route:Array<Array<Float>> = path ?? [from, to];
    if (route.length < 2) throw "Observed path needs endpoints";
    for (q in route) {
      if (q.length != 6) throw "Observed path needs six arm coordinates";
      for (v in q) {
        if (!Math.isFinite(v)) throw "Observed path must be finite";
      }
    }
    final model = scene.arm.model;
    final kinematic = materia.robot.kinematics.RobotKinematics.compile(model);
    final identity:RobotRuntimeIdentity = scene.blueprint.identity ?? throw Exception("Missing identity");
    final reference = KinematicState(kinematic);
    final armDofs = [for (i in 1...7) kinematic.dofIndex("j" + i)];
    for (i in 0...kinematic.dofCount()) {
      var measured = sim.jointSample(0, identity.jointIndex(model.joints[kinematic.dofJoint[i]].id)).get_position();
      if (!armDofs.contains(i)) {
        final clipped = Math.max(kinematic.dofLower[i], Math.min(kinematic.dofUpper[i], measured));
        if (Math.abs(clipped - measured) > 1e-5) throw "Observed process joint is outside its collision model";
        measured = clipped;
      }
      reference.q[i] = measured;
    }
    final root = physical(sim, 0);
    reference.setRootPose(kinematic.bodyIndex(model.links[0].id),
      Transform3(root.x, root.y, root.z, root.qx, root.qy, root.qz, root.qw));
    final snapshot = KinematicSnapshot(kinematic);
    snapshot.evaluate(reference);
    final description = CollisionDescription(1e-6);
    final bodies = ModelBodies.describe(description,
      kinematic,
      "observed-grasp",
      1,
      reference,
      "observed state",
      true);
    final flangeId = identity.linkId(scene.flangeLink);
    if (flangeId == null) throw "Missing flange link id";
    final flange = kinematic.bodyIndex(flangeId);
    final inverse = AssemblyFrames.inverse(physical(sim,
      scene.flangeLink));
    final tool = bodies.carry(flange, "observed-constant-jaws", 2);
    final groups = KinematicBodyPairs.rigidGroups(kinematic);
    // These geometries share a constant carrier during an arm-only correction.
    for (i in 0...groups.length) {
      if (groups[i] == groups[flange]) {
        description.setBodyRule(tool,
          bodies.bodies[i],
          Allow,
          Rigid);
      }
    }
    final travel = [for (_ in 0...kinematic.dofCount()) 0.0];
    for (i in 0...6) {
      if (armDofs[i] < 0 || !Math.isFinite(to[i]) || !Math.isFinite(from[i])) throw "Invalid observed arm edge";
      for (k in 1...route.length) travel[armDofs[i]] += Math.abs(route[k][i] - route[k - 1][i]);
    }
    final reach = MotionReach(kinematic);
    var maximumMotion = 0.0;
    var maximumMismatch = 0.0;
    final toolObjects:Array<{
      id:Int,
      link:Int
    }> = [];
    for (piece in scene.blueprint.linkCollisionShapes) {
      final id = identity.linkId(piece.link);
      if (id == null) throw 'Missing link id for collision piece ${piece.link}';
      final body = kinematic.bodyIndex(id);
      final actual = physical(sim, piece.link);
      final vertices = piece.shape.convexVertices();
      var owner = bodies.bodies[body];
      var offset = AssemblyFrames.identity();
      var carrier = body;
      if (id.startsWith("electric/")) {
        owner = tool;
        offset = AssemblyFrames.compose(inverse, actual);
        carrier = flange;
      }
      final predicted = snapshot.bodyPose(carrier).compose(Transform3(offset.x,
        offset.y,
        offset.z,
        offset.qx,
        offset.qy,
        offset.qz,
        offset.qw));
      var radius = 0.0;
      for (i in 0...(vertices.length / 3).toInt()) {
        radius = Math.max(radius,
          Math.sqrt(vertices[i
          * 3] * vertices[i * 3] + vertices[i * 3 + 1] * vertices[i * 3 + 1] + vertices[i * 3 + 2]
          * vertices[i * 3 + 2]));
      }
      final dx = predicted.x - actual.x;
      final dy = predicted.y - actual.y;
      final dz = predicted.z - actual.z;
      final dot = Math.min(1,
        Math.abs(predicted.qx
        * actual.qx + predicted.qy * actual.qy + predicted.qz * actual.qz + predicted.qw * actual.qw));
      final mismatch = Math.sqrt(dx * dx + dy * dy + dz * dz) + 2 * radius * Math.sqrt(Math.max(0, 1 - dot * dot));
      maximumMismatch = Math.max(maximumMismatch, mismatch);
      if (mismatch > RESERVE) throw "Observed grasp FK differs from physical geometry beyond reserve";
      maximumMotion = Math.max(maximumMotion,
        reach.bound(carrier,
        radius + Math.sqrt(offset.x * offset.x + offset.y * offset.y + offset.z * offset.z),
        travel));
      final object = description.addObject(id,
        owner,
        pose(offset),
        Convex(vertices),
        {inflation: piece.shape.inflation + RESERVE, source: "observed physical hull"});
      toolObjects.push({id: object, link: piece.link});
    }
    final active:Array<Int> = [];
    for (payload in carried) {
      final offset = AssemblyFrames.compose(inverse, objectFrame(sim, payload.object));
      final owner = bodies.carry(flange,
        "payload-" + payload.side,
        2);
      for (vertices in pieces(payload.object)) {
        final object = description.addObject("payload/" + payload.side,
          owner,
          pose(offset),
          Convex(vertices),
          {inflation: RESERVE, source: "observed grasp"});
        if (payload.object.handle.rawValue == activeObject) active.push(object);
        final jaws:Array<Int> = scene.jawLinks.get(payload.side) ?? throw Exception("Missing jaw link");
        for (piece in toolObjects) {
          if (jaws.contains(piece.link)) {
            description.setObjectRule(object,
              piece.id,
              Allow,
              DeclaredContact);
          }
        }
        final radius = payload.object.shape.boundingRadius()
          + Math.sqrt(offset.x * offset.x + offset.y * offset.y + offset.z * offset.z);
        maximumMotion = Math.max(maximumMotion, reach.bound(flange, radius, travel));
      }
    }
    if (maximumPointMotionMm > 0 && maximumMotion * 1000
      > maximumPointMotionMm) {
      throw "Observed grasp correction exceeds its point-motion budget: "
        + maximumMotion * 1000;
    }
    final moving = bodies.all();
    for (i in 0...moving.length) {
      for (j in i + 1...moving.length) {
        if (description.bodyRule(moving[i],
          moving[j]) == null) {
          description.setBodyRule(moving[i],
            moving[j],
            Check,
            Checked);
        }
      }
    }
    for (item in fixed) {
      for (vertices in pieces(item.object)) {
        final object = description.addFixed(item.name,
          pose(objectFrame(sim, item.object)),
          Convex(vertices),
          0,
          0,
          "observed fixture/stock");
        if (item.name == "armRiser") {
          for (piece in toolObjects) {
            if (piece.link == 0) {
              description.setObjectRule(piece.id,
                object,
                Allow,
                Rigid);
            }
          }
        } // Matches the explicit physical base/riser exclusion.
        if (fixtureCommandContacts.contains(item.name)) {
          for (stock in active) {
            description.setObjectRule(stock,
              object,
              Allow,
              DeclaredContact);
          }
        }
      }
    }
    if (syntheticOverlap) {
      var added = false;
      for (piece in scene.blueprint.linkCollisionShapes) {
        final pieceId = identity.linkId(piece.link);
        if (!added && pieceId != null && pieceId.startsWith("electric/")) {
          final vertices = piece.shape.convexVertices();
          final centre = [0.0, 0, 0];
          final count = (vertices.length / 3).toInt();
          if (count < 4) throw "Collision control needs a solid physical hull";
          for (i in 0...count) {
            for (j in 0...3) centre[j] += vertices[i * 3 + j] / count;
          }
          final at = AssemblyFrames.transformPoint(physical(sim, piece.link), centre[0], centre[1], centre[2]);
          description.addFixed("synthetic query-only overlapping obstacle",
            Transform3(at.x, at.y, at.z, 0, 0, 0, 1),
            Box(0.001, 0.001, 0.001),
            0);
          added = true;
        }
      }
      if (!added) throw "Collision control needs tool geometry";
    }
    bodies.declare();
    final world = NativeCollisionWorld();
    defer world.dispose();
    final build = description.build(world);
    if (build.overlapsAtReference != 0) throw "Observed grasp checking cannot inherit reference-overlap exemptions";
    final space = CollisionPlannerSpace(description, build, bodies, description.margins);
    function full(q:Array<Float>):Array<Float> {
      final value = reference.q.copy();
      for (i in 0...6) value[armDofs[i]] = q[i];
      return value;
    }
    final packed:Array<Float> = [];
    for (i in 1...route.length) {
      for (q in [route[i - 1], route[i]]) {
        for (v in full(q)) packed.push(v);
      }
    }
    final checks = space.edgesClear(packed, route.length - 1);
    for (i in 0...checks.length) {
      if (!checks[i]) {
        throw "Observed grasp edge is blocked or unproven: "
          + i + "; " + space.invalid(full(route[i + 1]));
      }
    }
    final result = {
      passed: true,
      continuous: true,
      edgesChecked: route.length - 1,
      maximumPointMotionBoundMm: maximumMotion * 1000,
      maximumFKMismatchMm: maximumMismatch * 1000,
      pointReserveMm: RESERVE * 1000,
      fixtureCommandContacts: fixtureCommandContacts.copy(),
      scope: "observed robot, constant jaw geometry, retained grasps and all cell fixture/stock hulls; live contacts unchanged"
    };
    return result;
  }
  public static function controls(scene:TendingElectricSimScene,
      sim:Simulation,
      fixed:Array<{name:String, object:SimObject}>,
      carried:Array<{side:String, object:SimObject}>):TendingGraspQueryControls {
    final time = sim.simulationTime(), q = [for (j in scene.armJoints) sim.jointSample(0, j).get_position()];
    var positive = check({
      scene: scene,
      sim: sim,
      fixed: fixed,
      carried: carried,
      from: q,
      to: q,
      maximumPointMotionMm: 0.12,
      activeObject: -1,
      fixtureCommandContacts: []
    }),
      rejected = false;
    try check({
      scene: scene,
      sim: sim,
      fixed: fixed,
      carried: carried,
      from: q,
      to: q,
      maximumPointMotionMm: 0.12,
      activeObject: -1,
      fixtureCommandContacts: [],
      syntheticOverlap: true
    }) catch (error:Exception) {
      if (!'$error'.contains("blocked or unproven")) throw error;
      rejected = true;
    }
    if (!rejected || sim.simulationTime() != time) throw "Observed grasp collision controls failed or advanced physics";
    return {positiveControl: positive, negativeControlRejectsOverlap: true, queryOnly: true};
  }
}
