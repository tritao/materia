import TendingReach.TendingReachPose;
import materia.cadbridge.CellCollisionSnapshot;
import materia.cadbridge.CellCollisionSnapshot.CellHullObservation;
import materia.cad.modeling.AssemblyState;
import materia.collision.CollisionDescription;
import materia.collision.CollisionGeometry;
import materia.collision.CollisionMargins;
import materia.collision.CollisionPairRule;
import materia.collision.CollisionPairStatus;
import materia.collision.native.NativeCollisionWorld;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.motion.robot.CollisionPlannerSpace;
import materia.motion.robot.ConjunctionPlannerSpace;
import materia.motion.robot.ManipulatorPlannerSpace;
import materia.robot.collision.CollisionClearance;
import materia.robot.manipulation.Manipulator;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

typedef ReachClearanceCheck = {
  var space:ManipulatorPlannerSpace;
  var description:CollisionDescription;
  var build:materia.collision.CollisionBuild;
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

/** Optional work-contact, payload and seat-clearance policy inputs for `TendingReachCollision.reachClearances`. */
typedef ReachClearanceOptions = {
  ?contactNames:Array<String>,
  ?contact:Bool,
  ?payloads:Array<ReachPayload>,
  ?pressureTargets:Array<String>,
  ?contactTools:Array<String>,
  ?contactPads:Array<String>,
  ?seatMembers:Array<String>
}

/** These worlds are fixed for the lifetime of one placement evaluation. */
class ReachCachedSpace extends materia.motion.planner.CachedPlannerSpace implements std.Disposable {

  public function new(final source:ManipulatorPlannerSpace) {
    super(source);
  }

  public function dispose():Void source.dispose();
}

/** Owned conjunction of cached physical collision states for one reach route. */
class ReachPlannerStates extends ConjunctionPlannerSpace implements std.Disposable {
  final owned:Array<ReachCachedSpace>;

  public function new(states:Array<ReachCachedSpace>) {
    super([for (state in states)(state:materia.motion.planner.PlannerSpace)]);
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
      interfaces:Array<materia.cadbridge.AssemblySimulationBridge.AssemblyJointInterface>,
      ?options:ReachClearanceOptions):Array<ReachClearanceCheck> {
    final contactNames = options?.contactNames ?? [];
    final contact = options?.contact ?? false;
    final payloads = options?.payloads;
    final pressureTargets = options?.pressureTargets;
    final contactTools = options?.contactTools;
    final contactPads = options?.contactPads;
    final seatMembers = options?.seatMembers;
    final snapshot = reachSnapshot(data);
    final scene = snapshot.describe(arm, reference, CollisionClearance.MARGIN);
    final description = scene.description;
    final bodies = scene.bodies;
    if (seatMembers != null) {
      materia.process.HandlingCollisionPolicy.seatedStock(scene,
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
      materia.process.HandlingCollisionPolicy.workInterfaces(scene,
        scene.memberObjects(contactTools ?? []),
        scene.memberObjects(contactNames),
        scene.memberObjects(contactPads ?? []),
        scene.memberObjects(pressureTargets ?? []),
        CollisionClearance.CONTACT_MARGIN);
    }
    if (payloads != null) {
      for (payload in payloads) {
        final members = payload.contacts.copy();
        if (payload.active && contact) {
          for (target in contactNames) members.push(target);
        }
        final contacts = scene.contacts(members);
        scene.payload(payload.body.id, contacts, CollisionPairRule.Touch, CollisionPairStatus.Checked, 0.0);
      }
    }
    TendingReachGeometry.memory("before collision build: objects=" + scene.description.objects.length
      + " bodyRules=" + scene.description.bodyRules.length + " objectRules=" + scene.description.objectRules.length);
    final build = scene.build(NativeCollisionWorld());
    TendingReachGeometry.memory("after collision build");
    final space = ManipulatorPlannerSpace(CollisionPlannerSpace(description, build, bodies, scene.margins()),
      arm,
      reference,
      scene.bodies.reference.q);
    return [{space: space, description: description, build: build}];
  }

  public static function clearanceViolation(check:ReachClearanceCheck,
      q:Array<Float>):Null<materia.robot.manipulation.ClearanceViolation> {
    final found = check.space.violation(q);
    if (found == null) return null;
    final a = check.build.objectOf(found.a);
    final b = check.build.objectOf(found.b);
    if (a < 0 || b < 0) throw "Reach violation lost its described hull";
    return {
      a: check.description.objects[a].name,
      b: check.description.objects[b].name,
      distance: found.distance,
      required: found.required
    };
  }

  public static function firstViolation(checks:Array<ReachClearanceCheck>,
      q:Array<Float>):Null<materia.robot.manipulation.ClearanceViolation> {
    for (check in checks) {
      final found = clearanceViolation(check, q);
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
    final moving = [for (body in data) if (switch body.owner {
      case Mechanism(_, _) | Held(_, _): true;
      case _: false;
    }) body];
    final links = [for (body in moving) switch body.owner {
      case Mechanism(_, link) | Held(_, link): link;
      case _: throw "Moving hull has no carrier";
    }];
    final poses = arm.linkPoses(q, links);
    for (i in 0...moving.length) {
      final world = placement.compose(poses[i]).compose(moving[i].pose);
      final hull = moving[i].vertices;
      final r = world.rotation();
      for (v in 0...(hull.length / 3).toInt()) {
        final x = hull[3 * v];
        final y = hull[3 * v + 1];
        final z = hull[3 * v + 2];
        final tx = 2.0 * (r.y * z - r.z * y);
        final ty = 2.0 * (r.z * x - r.x * z);
        final tz = 2.0 * (r.x * y - r.y * x);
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
    final moving = [for (body in data) if (switch body.owner {
      case Mechanism(_, _) | Held(_, _): true;
      case _: false;
    }) body];
    final links = [for (body in moving) switch body.owner {
      case Mechanism(_, link) | Held(_, link): link;
      case _: throw "Holding geometry lost its carrier";
    }];
    for (offset in 0...entry.length - 1) {
      final edge = entry.length - 2 - offset;
      final from = entry[edge];
      final to = entry[edge + 1];
      for (sample in 0...17) {
        final fraction = 1.0 - sample / 16.0;
        final q = if (sample == 0) to.copy() else if (sample == 16) from.copy()
          else [for (joint in 0...from.length) from[joint] + fraction * (to[joint] - from[joint])];
        if (!TendingReachGeometry.withinMargins(arm, q)) continue;
        final poses = arm.linkPoses(q, links);
        var outside = true;
        for (index in 0...moving.length) {
          final world = placement.compose(poses[index]).compose(moving[index].pose);
          final hull = moving[index].vertices;
          for (vertex in 0...(hull.length / 3).toInt()) {
            final x = hull[3 * vertex];
            final y = hull[3 * vertex + 1];
            final z = hull[3 * vertex + 2];
            final r = world.rotation();
            // Same operations as transformPoint().y without temporary vectors.
            final tx = 2.0 * (r.y * z - r.z * y);
            final ty = 2.0 * (r.z * x - r.x * z);
            final tz = 2.0 * (r.x * y - r.y * x);
            final worldY = world.translation().y + (y + r.w * ty + r.z * tx - r.x * tz);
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
    final description = CollisionDescription();
    final doorObjects = [
      for (body in sweeps) description.addFixed(body.id,
        Transform3.identity(),
        CollisionGeometry.Convex(posedVertices(body)),
        0,
        0,
        "prismatic door sweep")
    ];
    final fixtureObjects = [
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
    final world = NativeCollisionWorld();
    var problem:Null<String> = null;
    {
      defer world.dispose();
      final build = description.build(world);
      final hit = world.violation(CollisionMargins(2, CollisionClearance.MARGIN));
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
    final raw = [for (body in data) if (!(switch body.owner {
      case Fixture | Loose: body.id == body.member;
      case _: false;
    })) body];
    final snapshot = CellCollisionSnapshot("reach-arm", Transform3.identity(), [], raw);
    for (body in data) {
      switch body.owner {
        case Fixture | Loose if (body.id == body.member):
          final p = body.pose.translation();
          final q = body.pose.rotation();
          snapshot.part({
            member: body.member,
            frame: AssemblyFrame(p.x, p.y, p.z, q.x, q.y, q.z, q.w),
            metresPerUnit: 1.0,
            collision: materia.cadbridge.CadCollision.CadPartCollision.Hull(body.vertices),
            owner: body.owner
          });
        case _:
      }
    }
    return snapshot;
  }

  public static function metricPose(frame:AssemblyFrame,
      scale:Float):Transform3 return Transform3.from(Vec3(frame.x * scale, frame.y * scale, frame.z * scale),
    Quat(frame.qx, frame.qy, frame.qz, frame.qw));

  public static function mechanismObservations(converted:materia.cadbridge.AssemblySimulationBridge.AssemblySimulationModel,
      toolMembers:Array<String>):Array<CellHullObservation> {
    final model = materia.robot.kinematics.RobotKinematics.compile(converted.model);
    final poses = materia.kinematics.KinematicSnapshot(model);
    poses.evaluate(materia.kinematics.KinematicState(model));
    final captured = CellCollisionSnapshot("reach-arm", Transform3.identity(), []);
    captured.mechanism("reach-arm",
      converted.model,
      materia.cadbridge.AssemblySimulationBridge.shapes(converted.model),
      [for (link in converted.model.links) poses.bodyPose(model.bodyIndex(link.id))],
      toolMembers);
    return captured.hulls;
  }

  /** Conservatively cover every jaw position from open to contact with this blank.
   * The study freezes process DOFs, so their real closing motion must be in the hull.
   */
  public static function sweepGripperClosure(converted:materia.cadbridge.AssemblySimulationBridge.AssemblySimulationModel,
      scene:materia.project.SceneArtifact.SceneArtifactData,
      spec:materia.machine.robotics.ParallelGripperSpec,
      tools:Array<materia.project.SceneArtifact.SceneArtifactRobotTool>):Array<materia.robot.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape> {
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Gripper envelope needs the reach assembly";
    final open = AssemblyState(definition);
    final closed = AssemblyState(definition);
    final flat = AssemblyDefinitionFlattener.flatten(definition);
    final travel = (spec.maximumPartWidth() - spec.expectedPartWidth) / 2;
    final sensors = flat.sensors;
    if (sensors == null) throw "Gripper sweep lost its flattened sensors";
    for (tool in tools) {
      final switches = [for (sensor in sensors) if (sensor.id == tool.sensor) sensor];
      if (switches.length != 1 || switches[0].joint == null) throw "Gripper sweep lost its typed jaw switch";
      closed.setJoint(switches[0].joint, travel);
    }
    final result = [for (hull in materia.cadbridge.AssemblySimulationBridge.shapes(converted.model)) {
      final shape = materia.robot.model.CollisionShape(CollisionGeometry.Convex(hull.shape.convexVertices()));
      shape.name = hull.shape.name;
      materia.robot.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape(hull.link, shape);
    }];
    for (hull in result) {
      final delta = AssemblyFrames.compose(AssemblyFrames.inverse(open.worldPose(hull.shape.name)),
        closed.worldPose(hull.shape.name));
      if (Math.abs(delta.x) + Math.abs(delta.y) + Math.abs(delta.z) < 1e-9) continue;
      final carrier = converted.partLinks.get(hull.shape.name);
      if (carrier == null) throw "Gripper envelope lost its physical carrier";
      final metric:AssemblyFrame = AssemblyFrame(delta.x * scene.metresPerUnit, delta.y * scene.metresPerUnit,
        delta.z * scene.metresPerUnit, delta.qx, delta.qy, delta.qz, delta.qw);
      final shift = AssemblyFrames.compose(carrier.offset,
        AssemblyFrames.compose(metric, AssemblyFrames.inverse(carrier.offset)));
      final vertices = switch hull.shape.geometry {
        case Convex(points): points;
        case _: throw "Envelope must be convex";
      };
      final original = vertices.copy();
      for (i in 0...(original.length / 3).toInt()) {
        final point = AssemblyFrames.transformPoint(shift, original[3 * i], original[3 * i + 1], original[3 * i + 2]);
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
    final snapshot = reachSnapshot(data);
    final scene = snapshot.describe(arm, reference, CollisionClearance.MARGIN);
    materia.process.HandlingCollisionPolicy.seatedStock(scene,
      scene.memberObjects([SEATED_STOCK]),
      scene.memberObjects(seatMembers));
    for (payload in payloads) {
      final contacts = scene.contacts(payload.contacts);
      scene.payload(payload.body.id, contacts, CollisionPairRule.Allow, CollisionPairStatus.DeclaredContact, 0.0);
    }
    TendingReachGeometry.memory("before collision build: objects=" + scene.description.objects.length
      + " bodyRules=" + scene.description.bodyRules.length + " objectRules=" + scene.description.objectRules.length);
    final build = scene.build(NativeCollisionWorld());
    TendingReachGeometry.memory("after collision build");
    return ReachCachedSpace(ManipulatorPlannerSpace(CollisionPlannerSpace(scene.description, build,
      scene.bodies, scene.margins()),
      arm,
      reference,
      scene.bodies.reference.q));
  }
}
