import TendingReach.TendingReachPose;
import cadbridge.CellCollisionSnapshot;
import cadbridge.CellCollisionSnapshot.CellHullObservation;
import cadkit.modeling.AssemblyState;
import collisionkit.CollisionDescription;
import collisionkit.CollisionGeometry;
import collisionkit.CollisionMargins;
import collisionkit.CollisionPairRule;
import collisionkit.CollisionPairStatus;
import collisionkit.native.NativeCollisionWorld;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import motionkit.robot.CollisionPlannerSpace;
import motionkit.robot.ConjunctionPlannerSpace;
import motionkit.robot.ManipulatorPlannerSpace;
import robotkit.collision.CollisionClearance;
import robotkit.manipulation.Manipulator;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

typedef ReachClearanceCheck = {
  var space:ManipulatorPlannerSpace;
  var description:CollisionDescription;
  var build:collisionkit.CollisionBuild;
}

typedef ReachPayload = {
  var body:CellHullObservation;
  var holder:String;
  var contacts:Array<String>;
  var active:Bool;
}

typedef ReachEnvironmentHull = {
  var id:String;
  var vertices:Array<Float>;
  var frame:AssemblyFrame;
  var scale:Float;
  var loose:Bool;
}

typedef ReachHoldingPath = {
  var position:Array<Float>;
  var entry:Array<Array<Float>>;
  var exterior:Array<Array<Float>>;
}

/** These worlds are fixed for the lifetime of one placement evaluation. */
class ReachCachedSpace extends motionkit.planner.CachedPlannerSpace implements std.Disposable {
  final source:ManipulatorPlannerSpace;

  public function new(source:ManipulatorPlannerSpace) {
    super(source);
    this.source = source;
  }

  public function dispose():Void source.dispose();
}

/** Owned conjunction of cached physical collision states for one reach route. */
class ReachPlannerStates extends ConjunctionPlannerSpace implements std.Disposable {
  final owned:Array<ReachCachedSpace>;

  public function new(states:Array<ReachCachedSpace>) {
    super([for (state in states)(state:motionkit.planner.PlannerSpace)]);
    this.owned = states;
  }

  public function dispose():Void for (state in owned) state.dispose();
}

/** Collision-world construction, swept envelopes and holding-posture checks for `TendingReach`. */
class TendingReachCollision {
  public static inline final SEATED_STOCK:String = "machine:mill/seated-stock";

  /** Main's description owns fixed geometry, articulation and pair-specific contact rules. */
  public static function reachClearances(arm:Manipulator,
      data:Array<CellHullObservation>,
      reference:Array<Float>,
      contactNames:Array<String>,
      contact:Bool,
      interfaces:Array<cadbridge.AssemblySimulationBridge.AssemblyJointInterface>,
      ?payloads:Array<ReachPayload>,
      ?pressureTargets:Array<String>,
      ?contactTools:Array<String>,
      ?contactPads:Array<String>,
      ?seatMembers:Array<String>):Array<ReachClearanceCheck> {
    var snapshot = reachSnapshot(data);
    var scene = snapshot.describe(arm, reference, CollisionClearance.MARGIN);
    var description = scene.description, bodies = scene.bodies;
    if (seatMembers != null) {
      processkit.HandlingCollisionPolicy.seatedStock(scene,
        scene.memberObjects([SEATED_STOCK]),
        scene.memberObjects(seatMembers));
    }
    for (pair in interfaces) {
      for (first in scene.contacts([pair.first])) {
        for (second in scene.contacts([pair.second]))
          scene.pair(first, second, CollisionPairRule.Default, CollisionPairStatus.DeclaredContact, 0.001);
      }
    }
    if (contact) {
      processkit.HandlingCollisionPolicy.workInterfaces(scene,
        scene.memberObjects(contactTools ?? []),
        scene.memberObjects(contactNames),
        scene.memberObjects(contactPads ?? []),
        scene.memberObjects(pressureTargets ?? []),
        CollisionClearance.CONTACT_MARGIN);
    }
    if (payloads != null) {
      for (payload in payloads) {
        var members = payload.contacts.copy();
        if (payload.active && contact) {
          for (target in contactNames) members.push(target);
        }
        var contacts = scene.contacts(members);
        scene.payload(payload.body.id, contacts, CollisionPairRule.Touch, CollisionPairStatus.Checked, 0.0);
      }
    }
    TendingReachGeometry.memory("before collision build: objects=" + scene.description.objects.length
      + " bodyRules=" + scene.description.bodyRules.length + " objectRules=" + scene.description.objectRules.length);
    var build = scene.build(new NativeCollisionWorld());
    TendingReachGeometry.memory("after collision build");
    var space = new ManipulatorPlannerSpace(new CollisionPlannerSpace(description, build, bodies, scene.margins()),
      arm,
      reference,
      scene.bodies.reference.q);
    return [{space: space, description: description, build: build}];
  }

  public static function clearanceViolation(check:ReachClearanceCheck,
      q:Array<Float>):Null<robotkit.manipulation.ClearanceViolation> {
    var found = check.space.violation(q);
    if (found == null) return null;
    var a = check.build.objectOf(found.a), b = check.build.objectOf(found.b);
    if (a < 0 || b < 0) throw "Reach violation lost its described hull";
    return {
      a: check.description.objects[a].name,
      b: check.description.objects[b].name,
      distance: found.distance,
      required: found.required
    };
  }

  public static function firstViolation(checks:Array<ReachClearanceCheck>,
      q:Array<Float>):Null<robotkit.manipulation.ClearanceViolation> {
    for (check in checks) {
      var found = clearanceViolation(check, q);
      if (found != null) return found;
    }
    return null;
  }

  public static function disposeClearances(checks:Array<ReachClearanceCheck>):Void
    for (check in checks) check.space.dispose();

  public static function outsideFront(arm:Manipulator,
      q:Array<Float>,
      data:Array<CellHullObservation>,
      placement:Transform3,
      frontMm:Float):Bool {
    var moving = [for (body in data) if (switch body.owner {
      case Mechanism(_, _) | Held(_, _): true;
      case _: false;
    }) body];
    var links = [for (body in moving) switch body.owner {
      case Mechanism(_, link) | Held(_, link): link;
      case _: throw "Moving hull has no carrier";
    }];
    var poses = arm.linkPoses(q, links);
    for (i in 0...moving.length) {
      var world = placement.compose(poses[i]).compose(moving[i].pose), hull = moving[i].vertices, r = world.rotation();
      for (v in 0...(hull.length / 3).toInt()) {
        var x = hull[3 * v], y = hull[3 * v + 1], z = hull[3 * v + 2];
        var tx = 2.0 * (r.y * z - r.z * y), ty = 2.0 * (r.z * x - r.x * z), tz = 2.0 * (r.x * y - r.y * x);
        if ((world.translation().y + (y + r.w * ty + r.z * tx - r.x * tz)) * 1000 > frontMm) return false;
      }
    }
    return true;
  }

  /** Candidate holding postures along an already certified retreat, nearest the vise first.
   * Orientation is free here: every moving hull must be outside the mill front plane,
   * and the complete native scene/door sweep must clear. The grid only selects candidates;
   * it never replaces a continuous edge certificate. Stop when the visitor accepts one.
   */
  public static function visitHoldingPaths(arm:Manipulator,
      entry:Array<Array<Float>>,
      data:Array<CellHullObservation>,
      placement:Transform3,
      frontMm:Float,
      checks:Array<ReachClearanceCheck>,
      visit:(ReachHoldingPath) -> Bool):Void {
    var moving = [for (body in data) if (switch body.owner {
      case Mechanism(_, _) | Held(_, _): true;
      case _: false;
    }) body];
    var links = [for (body in moving) switch body.owner {
      case Mechanism(_, link) | Held(_, link): link;
      case _: throw "Holding geometry lost its carrier";
    }];
    for (offset in 0...entry.length - 1) {
      var edge = entry.length - 2 - offset, from = entry[edge], to = entry[edge + 1];
      for (sample in 0...17) {
        var fraction = 1.0 - sample / 16.0;
        var q = sample == 0 ? to.copy() : sample == 16
          ? from.copy() : [for (joint in 0...from.length) from[joint] + fraction * (to[joint] - from[joint])];
        if (!TendingReachGeometry.withinMargins(arm, q)) continue;
        var poses = arm.linkPoses(q, links), outside = true;
        for (index in 0...moving.length) {
          var world = placement.compose(poses[index]).compose(moving[index].pose), hull = moving[index].vertices;
          for (vertex in 0...(hull.length / 3).toInt()) {
            var x = hull[3 * vertex], y = hull[3 * vertex + 1], z = hull[3 * vertex + 2], r = world.rotation();
            // Same operations as transformPoint().y without temporary vectors.
            var tx = 2.0 * (r.y * z - r.z * y), ty = 2.0 * (r.z * x - r.x * z), tz = 2.0 * (r.x * y - r.y * x);
            var worldY = world.translation().y + (y + r.w * ty + r.z * tx - r.x * tz);
            if (worldY * 1000 > frontMm) {
              outside = false;
              break;
            }
          }
          if (!outside) break;
        }
        if (!outside || firstViolation(checks, q) != null) continue;
        var tail = entry.slice(edge + 1);
        if (TendingReachGeometry.samePosition(q, tail[0])) tail = tail.slice(1);
        if (tail.length > 0) {
          var exteriorSegment = entry.slice(0, edge + 1);
          exteriorSegment.reverse();
          if (exteriorSegment.length > 0
            && TendingReachGeometry.samePosition(q, exteriorSegment[0])) {
            exteriorSegment = exteriorSegment.slice(1);
          }
          if (visit({position: q, entry: [q].concat(tail), exterior: [q].concat(exteriorSegment)})) return;
        }
      }
    }
  }

  /** Check actual convex hulls independently of the placement's separating bounds. */
  public static function checkFixtureDoorSweep(sweeps:Array<ReachEnvironmentHull>,
      fixture:Array<ReachEnvironmentHull>):Void {
    var description = new CollisionDescription();
    var doorObjects = [
      for (body in sweeps) description.addFixed(body.id,
        Transform3.identity(),
        CollisionGeometry.Convex(posedVertices(body)),
        0,
        0,
        "prismatic door sweep")
    ];
    var fixtureObjects = [
      for (body in fixture) description.addFixed(body.id,
        Transform3.identity(),
        CollisionGeometry.Convex(posedVertices(body)),
        1,
        0,
        "installed cell fixture hull")
    ];
    for (door in doorObjects) {
      for (part in fixtureObjects)
        description.setObjectRule(door, part, CollisionPairRule.Check, CollisionPairStatus.Checked);
    }
    var world = new NativeCollisionWorld();
    var problem:Null<String> = null;
    {
      defer world.dispose();
      var build = description.build(world);
      var hit = world.violation(new CollisionMargins(2, CollisionClearance.MARGIN));
      if (hit != null) {
        problem = 'Cell fixture intersects the door sweep: '
          + description.objects[build.objectOf(hit.a)].name + "/" + description.objects[build.objectOf(hit.b)].name
          + ' (${hit.distance} m, needs ${hit.required} m)';
      }
    }
    if (problem != null) throw problem;
  }

  /** Keep independent observations posed in the articulation's cell frame. */
  public static function environmentBodies(data:Array<ReachEnvironmentHull>,
      inverse:Transform3,
      _rootLink:String):Array<CellHullObservation> return [
        for (body in data) CellCollisionSnapshot.observation("machine:" + body.id,
          body.loose ? Loose : Fixture,
          localVertices(body),
          inverse.compose(metricPose(body.frame, body.scale)))
      ];

  public static function environmentPart(id:String,
      vertices:Array<Float>,
      frame:AssemblyFrame,
      scale:Float,
      loose:Bool = false):ReachEnvironmentHull return {
        id: id,
        vertices: vertices,
        frame: AssemblyFrames.compose(frame, AssemblyFrames.identity()),
        scale: scale,
        loose: loose
      };

  /** Source hull dimensions are scaled once; no description is flattened back into hulls. */
  public static function localVertices(part:ReachEnvironmentHull):Array<Float> return [
    for (value in part.vertices) value * part.scale
  ];

  public static function posedVertices(part:ReachEnvironmentHull):Array<Float>
    return CollisionClearance.placed(localVertices(part), metricPose(part.frame, part.scale));

  /** Independent CAD observations enter through part(), retaining typed ownership. */
  public static function reachSnapshot(data:Array<CellHullObservation>):CellCollisionSnapshot {
    var raw = [for (body in data) if (!(switch body.owner {
      case Fixture | Loose: body.id == body.member;
      case _: false;
    })) body];
    var snapshot = new CellCollisionSnapshot("reach-arm", Transform3.identity(), [], raw);
    for (body in data) {
      switch body.owner {
        case Fixture | Loose if (body.id == body.member):
          var p = body.pose.translation(), q = body.pose.rotation();
          snapshot.part({
            member: body.member,
            frame: new AssemblyFrame(p.x, p.y, p.z, q.x, q.y, q.z, q.w),
            metresPerUnit: 1.0,
            collision: cadbridge.CadCollision.CadPartCollision.Hull(body.vertices),
            owner: body.owner
          });
        case _:
      }
    }
    return snapshot;
  }

  public static function metricPose(frame:AssemblyFrame,
      scale:Float):Transform3 return Transform3.from(new Vec3(frame.x * scale, frame.y * scale, frame.z * scale),
    new Quat(frame.qx, frame.qy, frame.qz, frame.qw));

  public static function mechanismObservations(converted:cadbridge.AssemblySimulationBridge.AssemblySimulationModel,
      toolMembers:Array<String>):Array<CellHullObservation> {
    var model = robotkit.kinematics.RobotKinematics.compile(converted.model);
    var poses = new kinematicskit.KinematicSnapshot(model);
    poses.evaluate(new kinematicskit.KinematicState(model));
    var captured = new CellCollisionSnapshot("reach-arm", Transform3.identity(), []);
    captured.mechanism("reach-arm",
      converted.model,
      cadbridge.AssemblySimulationBridge.shapes(converted.model),
      [for (link in converted.model.links) poses.bodyPose(model.bodyIndex(link.id))],
      toolMembers);
    return captured.hulls;
  }

  /** Conservatively cover every jaw position from open to contact with this blank.
   * The study freezes process DOFs, so their real closing motion must be in the hull.
   */
  public static function sweepGripperClosure(converted:cadbridge.AssemblySimulationBridge.AssemblySimulationModel,
      scene:materia.project.SceneArtifact.SceneArtifactData,
      spec:machinekit.robotics.ParallelGripperSpec,
      tools:Array<materia.project.SceneArtifact.SceneArtifactRobotTool>):Array<robotkit.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape> {
    var definition = scene.assemblyDefinition;
    if (definition == null) throw "Gripper envelope needs the reach assembly";
    var open = new AssemblyState(definition), closed = new AssemblyState(definition);
    var flat = AssemblyDefinitionFlattener.flatten(definition);
    var travel = (spec.maximumPartWidth() - spec.expectedPartWidth) / 2;
    var sensors = flat.sensors;
    if (sensors == null) throw "Gripper sweep lost its flattened sensors";
    for (tool in tools) {
      var switches = [for (sensor in sensors) if (sensor.id == tool.sensor) sensor];
      if (switches.length != 1 || switches[0].joint == null) throw "Gripper sweep lost its typed jaw switch";
      closed.setJoint(switches[0].joint, travel);
    }
    var result = [for (hull in cadbridge.AssemblySimulationBridge.shapes(converted.model)) {
      var shape = new robotkit.model.CollisionShape(CollisionGeometry.Convex(hull.shape.convexVertices()));
      shape.name = hull.shape.name;
      new robotkit.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape(hull.link, shape);
    }];
    for (hull in result) {
      var delta = AssemblyFrames.compose(AssemblyFrames.inverse(open.worldPose(hull.shape.name)),
        closed.worldPose(hull.shape.name));
      if (Math.abs(delta.x) + Math.abs(delta.y) + Math.abs(delta.z) < 1e-9) continue;
      var carrier = converted.partLinks.get(hull.shape.name);
      if (carrier == null) throw "Gripper envelope lost its physical carrier";
      var metric:AssemblyFrame = new AssemblyFrame(delta.x * scene.metresPerUnit, delta.y * scene.metresPerUnit,
        delta.z * scene.metresPerUnit, delta.qx, delta.qy, delta.qz, delta.qw);
      var shift = AssemblyFrames.compose(carrier.offset,
        AssemblyFrames.compose(metric, AssemblyFrames.inverse(carrier.offset)));
      var vertices = switch hull.shape.geometry {
        case Convex(points): points;
        case _: throw "Envelope must be convex";
      };
      var original = vertices.copy();
      for (i in 0...(original.length / 3).toInt()) {
        var point = AssemblyFrames.transformPoint(shift, original[3 * i], original[3 * i + 1], original[3 * i + 2]);
        vertices.push(point.x);
        vertices.push(point.y);
        vertices.push(point.z);
      }
    }
    return result;
  }

  public static function transitSpace(arm:Manipulator,
      data:Array<CellHullObservation>,
      reference:Array<Float>,
      payloads:Array<ReachPayload>,
      seatMembers:Array<String>):ReachCachedSpace {
    var snapshot = reachSnapshot(data);
    var scene = snapshot.describe(arm, reference, CollisionClearance.MARGIN);
    processkit.HandlingCollisionPolicy.seatedStock(scene,
      scene.memberObjects([SEATED_STOCK]),
      scene.memberObjects(seatMembers));
    for (payload in payloads) {
      var contacts = scene.contacts(payload.contacts);
      scene.payload(payload.body.id, contacts, CollisionPairRule.Allow, CollisionPairStatus.DeclaredContact, 0.0);
    }
    TendingReachGeometry.memory("before collision build: objects=" + scene.description.objects.length
      + " bodyRules=" + scene.description.bodyRules.length + " objectRules=" + scene.description.objectRules.length);
    var build = scene.build(new NativeCollisionWorld());
    TendingReachGeometry.memory("after collision build");
    return new ReachCachedSpace(new ManipulatorPlannerSpace(new CollisionPlannerSpace(scene.description, build,
      scene.bodies, scene.margins()),
      arm,
      reference,
      scene.bodies.reference.q));
  }
}
