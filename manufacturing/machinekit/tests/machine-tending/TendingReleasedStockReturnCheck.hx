import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.collision.CollisionDescription;
import materia.collision.CollisionGeometry;
import materia.collision.CollisionPairRule;
import materia.collision.CollisionPairStatus;
import materia.collision.kinematics.ModelBodies;
import materia.collision.native.NativeCollisionWorld;
import materia.kinematics.KinematicSnapshot;
import materia.kinematics.KinematicState;
import materia.motion.robot.CollisionPlannerSpace;
import materia.robot.runtime.RobotRuntimeIdentity;
import materia.robot.simulation.Simulation;
import materia.spatial.Transform3;
import nativekit.sim.SimObject;
import std.collections.ReadonlyArray;

typedef TendingReturnProof = {
  var passed:Bool;
  var edgesChecked:Int;
  var stockPose:Transform3;
  var pointReserveMm:Float;
  var maximumCarrierMismatchMm:Float;
  var continuous:Bool;
  var scope:String;
}

typedef TendingReturnQueryControls = {
  var positiveControl:TendingReturnProof;
  var negativeControlRejectsOverlap:Bool;
  var syntheticQueryOnly:Bool;
}

/** Recheck only the changed released-stock pair set; never waive a live contact. */
class TendingReleasedStockReturnCheck {
  static final RESERVE = 0.00012;
  static function pose(f:AssemblyFrame):Transform3 return Transform3(f.x, f.y, f.z, f.qx, f.qy, f.qz, f.qw);
  static function physical(sim:Simulation, link:Int):AssemblyFrame {
    final p = sim.linkPose(0, link);
    return AssemblyFrame(p.position[0], p.position[1], p.position[2], p.rotation[0], p.rotation[1], p.rotation[2],
      p.rotation[3]);
  }
  static function frame(t:Transform3):AssemblyFrame return AssemblyFrame(t.x, t.y, t.z, t.qx, t.qy, t.qz, t.qw);
  public static function run(scene:TendingElectricSimScene,
      sim:Simulation,
      stock:SimObject,
      carried:Array<SimObject>,
      edges:Array<{from:Array<Float>, to:Array<Float>}>):TendingReturnProof return check(scene,
    sim,
    stock,
    carried,
    edges,
    sim.objectPose(stock));
  static function check(scene:TendingElectricSimScene,
      sim:Simulation,
      stock:SimObject,
      carried:Array<SimObject>,
      edges:Array<{from:Array<Float>, to:Array<Float>}>,
      released:Transform3):TendingReturnProof {
    final model = scene.arm.model, kinematic = materia.robot.kinematics.RobotKinematics.compile(model);
    final identity:RobotRuntimeIdentity = scene.blueprint.identity ?? throw Exception("Missing identity");
    final reference = KinematicState(kinematic), armDofs = [for (i in 1...7) kinematic.dofIndex("j" + i)];
    for (i in 0...kinematic.dofCount()) {
      final joint = identity.jointIndex(model.joints[kinematic.dofJoint[i]].id);
      var measured = sim.jointSample(0, joint).get_position();
      if (!armDofs.contains(i)) {
        final projected = Math.max(kinematic.dofLower[i], Math.min(kinematic.dofUpper[i], measured));
        if (Math.abs(projected - measured) > 0.00001) throw "Process pose is outside its collision model";
        measured = projected;
      }
      reference.q[i] = measured;
    }
    final root = physical(sim, identity.linkIndex(model.links[0].id));
    reference.setRootPose(kinematic.bodyIndex(model.links[0].id),
      Transform3(root.x, root.y, root.z, root.qx, root.qy, root.qz, root.qw));
    final snapshot = KinematicSnapshot(kinematic);
    snapshot.evaluate(reference);
    final description = CollisionDescription(0.000001);
    final bodies = ModelBodies.describe(description,
      kinematic,
      "observed-return",
      1,
      reference,
      "measured physical state",
      true);
    final flangeId = identity.linkId(scene.flangeLink);
    if (flangeId == null) throw "Missing flange link id";
    final flange = kinematic.bodyIndex(flangeId);
    final observedFlange = physical(sim, scene.flangeLink), inverse = AssemblyFrames.inverse(observedFlange);
    var tool = bodies.carry(flange, "observed-tool", 2), maxMismatch = 0.0;
    for (piece in scene.blueprint.linkCollisionShapes) {
      final id = identity.linkId(piece.link);
      if (id == null) throw 'Missing link id for collision piece ${piece.link}';
      final actual = physical(sim, piece.link), vertices = piece.shape.convexVertices();
      var isTool = id.startsWith("electric/"), offset = AssemblyFrames.identity();
      var owner = bodies.bodies[kinematic.bodyIndex(id)], predicted = frame(snapshot.bodyPose(kinematic.bodyIndex(id)));
      if (isTool) {
        owner = tool;
        offset = AssemblyFrames.compose(inverse, actual);
        predicted = AssemblyFrames.compose(frame(snapshot.bodyPose(flange)), offset);
      }
      var radius = 0.0;
      for (i in 0...(vertices.length / 3).toInt()) {
        radius = Math.max(radius,
          Math.sqrt(vertices[i
          * 3] * vertices[i * 3] + vertices[i * 3 + 1] * vertices[i * 3 + 1] + vertices[i * 3 + 2]
          * vertices[i * 3 + 2]));
      }
      final dx = predicted.x - actual.x, dy = predicted.y - actual.y, dz = predicted.z - actual.z;
      final dot = Math.abs(predicted.qx
        * actual.qx + predicted.qy * actual.qy + predicted.qz * actual.qz + predicted.qw * actual.qw);
      final mismatch = Math.sqrt(dx * dx + dy * dy + dz * dz) + 2 * radius * Math.sqrt(Math.max(0,
        1 - Math.min(1, dot) * Math.min(1, dot)));
      maxMismatch = Math.max(maxMismatch, mismatch);
      if (mismatch > RESERVE) throw "Physical/FK return geometry differs beyond its explicit reserve: " + id;
      description.addObject(id,
        owner,
        pose(offset),
        Convex(vertices),
        {inflation: piece.shape.inflation + RESERVE, source: "physical collision hull"});
    }
    for (object in carried) {
      if (object.handle.rawValue == stock.handle.rawValue) throw "Released stock is still marked carried";
      final p = sim.objectPose(object),
        local = AssemblyFrames.compose(inverse,
          AssemblyFrame(p.x, p.y, p.z, p.qx, p.qy, p.qz, p.qw));
      final body = bodies.carry(flange, "observed-payload-" + object.handle.rawValue, 2);
      description.addObject("retained payload",
        body,
        pose(local),
        Convex(object.shape.convexVertices().copy()),
        {inflation: RESERVE, source: "observed physical grasp"});
    }
    // Self/environment pairs retain their existing reviewed route policies.
    // This additional query checks every robot/tool/payload shape against the
    // newly observed released stock, including its unconstrained staging yaw.
    final moving = bodies.all();
    for (i in 0...moving.length) {
      for (j in i + 1...moving.length) {
        description.setBodyRule(moving[i],
          moving[j],
          Allow,
          Allowed);
      }
    }
    description.addFixed("observed released stock",
      released,
      Convex(stock.shape.convexVertices().copy()),
      0,
      0,
      "physical stock at measured release pose");
    bodies.declare();
    final world = NativeCollisionWorld();
    defer world.dispose();
    final build = description.build(world);
    if (build.overlapsAtReference != 0) throw "Released-stock recheck cannot inherit overlap exemptions";
    var space = CollisionPlannerSpace(description, build, bodies, description.margins), checked = 0;
    function full(q:Array<Float>):Array<Float> {
      if (q.length != 6) throw "Return edge needs six arm coordinates";
      final value = [for (i in 0...kinematic.dofCount()) reference.q[i]];
      for (i in 0...6) {
        if (armDofs[i] < 0) throw "Return arm DOF is missing";
        value[armDofs[i]] = q[i];
      }
      return value;
    }
    for (edge in edges) {
      final a = full(edge.from), b = full(edge.to);
      if (!space.edgesClear(a.concat(b),
        1)[0]) {
        throw "Measured released-stock return edge is blocked or unproven: " + checked;
      }
      checked++;
    }
    final result = {
      passed: true,
      edgesChecked: checked,
      stockPose: released,
      pointReserveMm: RESERVE * 1000,
      maximumCarrierMismatchMm: maxMismatch * 1000,
      continuous: true,
      scope: "measured released stock versus robot, observed tool and retained payloads; remaining pairs use reviewed routes and live guards"
    };
    return result;
  }
  /** Positive and deliberately overlapping QUERY controls; never move a physical object. */
  public static function controls(scene:TendingElectricSimScene, sim:Simulation,
      stock:SimObject):TendingReturnQueryControls {
    final q = [for (j in scene.armJoints) sim.jointSample(0, j).get_position()];
    final next = q.copy();
    next[0] += 0.01;
    final edges = [{from: q, to: next}];
    final positive = run(scene, sim, stock, [], edges);
    final identity:RobotRuntimeIdentity = scene.blueprint.identity ?? throw Exception("Missing identity");
    final selected = [for (piece in scene.blueprint.linkCollisionShapes) {
      final pieceId = identity.linkId(piece.link);
      if (pieceId != null && pieceId.startsWith("electric/")) piece;
    }];
    if (selected.length == 0) throw "Return query control needs a moving tool hull";
    function centre(points:ReadonlyArray<Float>):Array<Float> {
      final result = [0.0, 0, 0];
      final count = (points.length / 3).toInt();
      if (count < 4) throw "Return query control needs a solid convex hull";
      for (i in 0...count) {
        for (j in 0...3) result[j] += points[i * 3 + j] / count;
      }
      return result;
    }
    final piece = selected[0];
    final c = centre(piece.shape.convexVertices());
    final world = AssemblyFrames.transformPoint(physical(sim, piece.link),
      c[0],
      c[1],
      c[2]);
    final offset = centre(stock.shape.convexVertices());
    final synthetic = Transform3(world.x - offset[0], world.y - offset[1], world.z - offset[2]);
    var rejected = false;
    try check(scene, sim, stock, [], edges, synthetic) catch (error:Exception) {
      final message = '$error';
      if (!message.contains("blocked or unproven") && !message.contains("overlap exemptions")) throw error;
      rejected = true;
    }
    if (!rejected) throw "Released-stock return query accepted an overlapping tool hull";
    return {positiveControl: positive, negativeControlRejectsOverlap: true, syntheticQueryOnly: true};
  }

}
