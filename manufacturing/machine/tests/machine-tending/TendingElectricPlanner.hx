import TendingElectricRecords;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.cadbridge.AssemblySimulationBridge.AssemblySimulationModel;
import materia.collision.CollisionDescription;
import materia.collision.CollisionGeometry;
import materia.collision.kinematics.ModelBodies;
import materia.collision.native.NativeCollisionWorld;
import materia.motion.planner.CachedPlannerSpace;
import materia.motion.planner.RrtConnect;
import materia.motion.robot.CollisionPlannerSpace;
import materia.motion.robot.ManipulatorPlannerSpace;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.robot.manipulation.Manipulator;
import materia.spatial.Transform3;

/** Configuration for constructing one immutable `TendingElectricPlanner` collision space. */
typedef TendingElectricPlannerConfig = {
  var arm:Manipulator;
  var converted:AssemblySimulationModel;
  var placement:AssemblyFrame;
  var armState:AssemblyState;
  var fixtures:AssemblyState;
  var tool:SceneArtifactData;
  var ts:AssemblyState;
  var hulls:Map<String, Array<Array<Float>>>;
  var hidden:Null<String>;
  var side:String;
  var working:Bool;
  var stockContacts:Array<String>;
  var workingPrefix:String;
  var work:TendingElectricApproach;
  @:optional var commandContactPair:String;
}

/** One immutable physical state/policy. Never shares query caches across stations or jaw states. */
class TendingElectricPlanner implements materia.motion.planner.PlannerSpace {
  static final AIR = materia.robot.collision.CollisionClearance.MARGIN;
  static final WORKING = materia.robot.collision.CollisionClearance.CONTACT_MARGIN;
  static final MESH_RESERVE = 0.00015;
  final native:NativeCollisionWorld;
  final manipulator:Manipulator;
  final contactPairs:Array<materia.collision.CollisionPair> = [];
  final contactNames:Array<String> = [];
  public private(set) var lastEdgeReason:Null<String> = null;
  final continuous:CollisionPlannerSpace;
  final space:CachedPlannerSpace;
  public final buildSeconds:Float;
  public final rigidQualifications:Array<TendingRigidQualification> = [];

  static function pose(f:AssemblyFrame, scale:Float):Transform3 return Transform3(f.x * scale,
    f.y * scale,
    f.z * scale,
    f.qx,
    f.qy,
    f.qz,
    f.qw);

  public function new(config:TendingElectricPlannerConfig) {
    final arm = config.arm;
    final converted = config.converted;
    final placement = config.placement;
    final armState = config.armState;
    var fixtures = config.fixtures;
    final tool = config.tool;
    final ts = config.ts;
    final hulls = config.hulls;
    final hidden = config.hidden;
    final side = config.side;
    final working = config.working;
    final stockContacts = config.stockContacts;
    final workingPrefix = config.workingPrefix;
    final work = config.work;
    final commandContactPair = config.commandContactPair;
    manipulator = arm;
    if (commandContactPair != null
      && (!working || work.station != "vise-load" || work.stockFixed() || commandContactPair
      != "mill/mill/vise/endStop")) {
      throw "Only the active stock/end-stop search pair can have a command envelope";
    }
    final started = std.time.Clock.unixTime();
    final description = CollisionDescription(AIR);
    final reference = arm.stateOf([for (_ in 0...arm.dofCount()) 0.0]);
    final model = arm.model;
    final root = Transform3(placement.x / 1000,
      placement.y / 1000,
      placement.z / 1000,
      placement.qx,
      placement.qy,
      placement.qz,
      placement.qw);
    for (i in 0...model.bodyCount()) {
      if (model.bodyParentJoint[i] < 0) {
        reference.setRootPose(i,
          root.compose(reference.rootPose(i)));
      }
    }
    // Validate metre conversion and every CAD-to-link carrier against independent assembly FK.
    final zero = AssemblyState(armState.definition);
    for (i in 0...arm.dofCount()) zero.setJoint("j" + (i + 1), 0);
    final snapshot = materia.kinematics.KinematicSnapshot.of(reference);
    for (id => value in converted.partLinks) {
      final mapping:materia.cadbridge.AssemblySimulationBridge.AssemblyPartLink = value;
      if (mapping == null) throw 'Missing arm mapping $id';
      final actual = snapshot.bodyPose(model.bodyIndex(converted.model.links[mapping.link].id))
        .compose(Transform3(mapping.offset.x,
        mapping.offset.y,
        mapping.offset.z,
        mapping.offset.qx,
        mapping.offset.qy,
        mapping.offset.qz,
        mapping.offset.qw));
      final expected = AssemblyFrames.compose(placement, zero.worldPose(id));
      final dx = actual.x - expected.x / 1000;
      final dy = actual.y - expected.y / 1000;
      final dz = actual.z - expected.z / 1000;
      final dot = Math.abs(actual.qx
        * expected.qx + actual.qy * expected.qy + actual.qz * expected.qz + actual.qw * expected.qw);
      if (Math.sqrt(dx * dx + dy * dy + dz * dz) > 0.000001 || 2 * Math.acos(Math.min(1,
        dot)) > 0.00001) {
        throw 'Planner/assembly carrier mismatch for $id';
      }
    }
    final bodies = ModelBodies.describe(description, model, "electric-arm", 1, reference, "fixed cell placement", true);
    // Do not convert a coarse overlap at the zero pose into a permanent exemption.
    for (i in 0...bodies.bodies.length) {
      for (j in i + 1...bodies.bodies.length) {
        if (description.bodyRule(bodies.bodies[i],
          bodies.bodies[j]) == null) {
          description.setBodyRule(bodies.bodies[i],
            bodies.bodies[j],
            Check,
            Checked);
        }
      }
    }
    final flange = converted.partLinks.get("toolFlange");
    if (flange == null) throw "Missing tool flange carrier";
    final carrier = model.bodyIndex(converted.model.links[flange.link].id);
    final toolBody = bodies.carry(carrier, "complete-electric-tool", 2);
    final toolObjects:Map<String, Int> = [];
    final armObjects:Map<String, Array<Int>> = [];
    final fixtureObjects:Map<String, Array<Int>> = [];
    for (o in armState.definition.occurrences) {
      final pieces = hulls.get("arm:" + o.definition);
      if (pieces == null || pieces.length == 0) continue;
      final link = converted.partLinks.get(o.id);
      if (link == null) throw 'No robot carrier for ${o.id}';
      final body = model.bodyIndex(converted.model.links[link.link].id);
      final objects = [];
      for (piece in pieces) {
        objects.push(description.addObject("arm/" + o.id,
          bodies.bodies[body],
          pose(link.offset, 1),
          Convex([for (v in piece) v / 1000])));
      }
      armObjects.set(o.id, objects);
    }
    // Transfer space covers the complete jaw stroke, so its immutable cache
    // is shared by pickup and placement cases with the same door state.
    var closed:Null<AssemblyState> = null;
    if (work.isTransport) {
      fixtures = AssemblyState(fixtures.definition, fixtures.record());
      fixtures.setJoint("mill/mill/vise/jaw", 0);
      closed = AssemblyState(fixtures.definition, fixtures.record());
      closed.setJoint("mill/mill/vise/jaw", 6);
    }
    for (o in fixtures.definition.occurrences) {
      if (o.id == hidden) continue;
      final pieces = hulls.get("cell:" + o.definition);
      if (pieces == null || pieces.length == 0) continue;
      final body = description.addBody("cell/" + o.id, 0, true, pose(fixtures.worldPose(o.id), 0.001));
      final objects = [];
      final delta = closed == null
        ? AssemblyFrames.identity() : AssemblyFrames.compose(AssemblyFrames.inverse(fixtures.worldPose(o.id)),
        closed.worldPose(o.id));
      for (piece in pieces) {
        final vertices = [for (v in piece) v / 1000];
        if (Math.abs(delta.x) + Math.abs(delta.y) + Math.abs(delta.z) > 0.000001) {
          // A prismatic translation's endpoint convex hull is its exact sweep.
          for (i in 0...(piece.length / 3).toInt()) {
            vertices.push((piece[i * 3] + delta.x) / 1000);
            vertices.push((piece[i * 3 + 1] + delta.y) / 1000);
            vertices.push((piece[i * 3 + 2] + delta.z) / 1000);
          }
        }
        objects.push(description.addObject("cell/" + o.id, body, Transform3.identity(), Convex(vertices)));
      }
      fixtureObjects.set(o.id, objects);
    }
    if (work.isTransport) {
      final stock = description.addBody("stock/vise-envelope",
        0,
        true,
        pose(fixtures.worldConnector("mill/mill/vise/body", "seat"), 0.001));
      description.addObject("stock/vise-envelope", stock, Transform3.fromTranslation(0, 0, 0.01),
        Box(0.03, 0.03, 0.01));
    }
    var openState:Null<AssemblyState> = null;
    if (work.isTransport) {
      openState = AssemblyState(ts.definition, ts.record());
      openState.setJoint("a-jaw-opening", 25);
      openState.setJoint("b-jaw-opening", 25);
    }
    // Surface meshes preserve the cable loops; a convex hull would fill their empty interiors.
    // They remain a surface-model limitation, not a claim of exact solid penetration testing.
    for (o in ts.definition.occurrences) {
      final rendered = [for (p in tool.parts) if (p.id == o.definition) p][0];
      final vertices = [for (i in 0...rendered.vertexCount * 3) rendered.vertices.getDouble(i * 8) / 1000];
      final geometry:CollisionGeometry = o.id.endsWith("blank-60")
        ? Convex([for (v in materia.spatial.ConvexHullVertices.fromMesh(rendered.vertices,
        rendered.vertexCount)) v / 1000]) : Mesh(vertices,
        [for (i in 0...rendered.indexCount) rendered.indices.getInt32(i * 4)]);
      final local = AssemblyFrames.compose(flange.offset,
        AssemblyFrame(ts.worldPose(o.id).x / 1000, ts.worldPose(o.id).y / 1000, ts.worldPose(o.id).z / 1000,
        ts.worldPose(o.id).qx, ts.worldPose(o.id).qy, ts.worldPose(o.id).qz, ts.worldPose(o.id).qw));
      var owner = toolBody;
      var offset = pose(local, 1);
      var name = "tool/" + o.id;
      if (work.stockFixed() && o.id == side + "-blank-60") {
        owner = description.addBody("stock/" + work.station, 0, true, pose(work.stockPose(ts), 0.001));
        offset = Transform3.identity();
        name = "stock/" + work.station;
      }
      toolObjects.set(o.id, description.addObject(name, owner, offset, geometry, {
        inflation: 0,
        source: "CAD tessellation",
        member: o.id,
        tool: true
      }));
      if (openState != null && (o.id.endsWith("jaw-left") || o.id.endsWith("jaw-right") || o.id.endsWith("finger-left")
        || o.id.endsWith("finger-right"))) {
        final at = openState.worldPose(o.id);
        final opened = AssemblyFrames.compose(flange.offset,
          AssemblyFrame(at.x / 1000, at.y / 1000, at.z / 1000, at.qx, at.qy, at.qz, at.qw));
        toolObjects.set(o.id + "/open-envelope",
          description.addObject("tool/" + o.id + "/open-envelope",
          toolBody,
          pose(opened, 1),
          geometry,
          {
            inflation: 0,
            source: "Open-jaw transport envelope",
            member: o.id,
            tool: true
          }));
      }
    }
    function toolObject(id:String):Int {
      final value = toolObjects.get(id);
      if (value == null) throw 'Missing tool object $id';
      return value;
    }
    // The native backend inflates convex shapes, not mesh BVHs. Cover mesh
    // tessellation error with pair margins; whole-edge body inflation is a
    // separate conservative motion bound handled by CollisionPlannerSpace.
    for (id in toolObjects.keys()) {
      if (!id.endsWith("blank-60")) {
        for (other in 0...description.objects.length) {
          if (description.objects[other].body
            != toolBody) {
            description.setObjectMargins(toolObject(id),
              other,
              AIR + MESH_RESERVE,
              AIR + MESH_RESERVE);
          }
        }
      }
    }
    final toolFlangeObjects = armObjects.get("toolFlange");
    if (toolFlangeObjects != null) {
      for (object in toolFlangeObjects) {
        description.setObjectRule(toolObject("adapter"),
          object,
          Allow,
          DeclaredContact);
      }
    }
    final baseFlangeObjects = armObjects.get("baseFlange");
    final riserObjects = fixtureObjects.get("armRiser");
    if (baseFlangeObjects != null && riserObjects != null) {
      for (a in baseFlangeObjects) {
        for (b in riserObjects) description.setObjectRule(a, b, Allow, DeclaredContact);
      }
    }
    if (working) {
      for (id in toolObjects.keys()) {
        final member = id.startsWith(side + "-") ? id.removePrefix(side + "-") : "";
        if ((switch member {
          case "pgc-140-50" | "jaw-left" | "jaw-right" | "finger-left" | "finger-right" | "blank-60": false;
          default: true;
        })) {
          continue;
        }
        for (fixture => value in fixtureObjects) {
          final selected = fixture.startsWith(workingPrefix);
          final others = value;
          if (selected && others != null) {
            for (other in others) {
              description.setObjectMargins(toolObject(id),
                other,
                WORKING + (member == "blank-60" ? 0 : MESH_RESERVE),
                WORKING + (member == "blank-60" ? 0 : MESH_RESERVE));
            }
          }
          if (!work.stockFixed()
            && member == "blank-60" && stockContacts.contains(fixture)) {
            for (other in value) {
              // Only a bounded contact-search COMMAND envelope can cross the stop.
              // Its real stock/stop contact remains subject to live force/depth guards.
              description.setObjectRule(toolObject(id),
                other,
                fixture == commandContactPair ? Allow : Touch,
                DeclaredContact);
              description.setObjectMargins(toolObject(id), other, 0, 0);
            }
          }
        }
      }
    }
    if (work.stockFixed() && working) {
      for (member in ["finger-left", "finger-right"]) {
        description.setObjectMargins(toolObject(side + "-" + member),
          toolObject(side + "-blank-60"),
          MESH_RESERVE,
          MESH_RESERVE);
      }
    }
    // Tool and carrier share one rigid transform. Qualify only pairs whose
    // enclosing boxes in that common frame already prove the required gap.
    // No adjacency inheritance and no surface-mesh containment assumption.
    final bounds:Map<Int, materia.collision.CollisionBounds> = [];
    function box(id:Int):materia.collision.CollisionBounds {
      var value = bounds.get(id);
      if (value == null) {
        final object = description.objects[id];
        value = materia.collision.CollisionBounds.of(object.geometry, object.offset, object.inflation);
        bounds.set(id, value);
      }
      return value;
    }
    final carrierObjects = [for (i in 0...description.objects.length) if (description.objects[i].body
      == bodies.bodies[carrier]) i];
    for (id in toolObjects.keys()) {
      final first = toolObject(id);
      if (description.objects[first].body != toolBody) continue;
      final a = box(first);
      final required = AIR + (id.endsWith("blank-60") ? 0 : MESH_RESERVE);
      for (second in carrierObjects) {
        final rule = description.objectRule(first, second);
        if (rule != null && rule.rule == Allow) continue;
        final b = box(second);
        final x = Math.max(0, Math.abs(a.centre.x - b.centre.x) - a.halfExtents.x - b.halfExtents.x);
        final y = Math.max(0, Math.abs(a.centre.y - b.centre.y) - a.halfExtents.y - b.halfExtents.y);
        final z = Math.max(0, Math.abs(a.centre.z - b.centre.z) - a.halfExtents.z - b.halfExtents.z);
        final gap = Math.sqrt(x * x + y * y + z * z);
        if (gap >= required) {
          description.setObjectRule(first, second, Allow, Rigid);
          rigidQualifications.push({
            first: description.objects[first].name,
            second: description.objects[second].name,
            gapMm: gap * 1000,
            requiredMm: required * 1000
          });
        }
      }
    }
    bodies.declare();
    native = NativeCollisionWorld();
    final build = description.build(native);
    if (build.overlapsAtReference != 0) throw "Electric planning must not inherit reference-overlap exemptions";
    for (rule in description.objectRules) {
      if (rule.rule == Touch) {
        final a = description.objects[rule.a];
        final b = description.objects[rule.b];
        if (description.bodies[a.body].fixed && description.bodies[b.body].fixed) continue;
        contactPairs.push(materia.collision.CollisionPair(build.objects[rule.a],
          build.objects[rule.b],
          build.bodies[a.body],
          build.bodies[b.body]));
        contactNames.push(a.name + " / " + b.name);
      }
    }
    continuous = CollisionPlannerSpace(description, build, bodies, description.margins);
    space = CachedPlannerSpace(ManipulatorPlannerSpace(continuous,
      arm,
      [for (_ in 0...arm.dofCount()) 0.0],
      reference.q));
    buildSeconds = std.time.Clock.unixTime() - started;
  }

  public function plan(start:Array<Float>,
      goal:Array<Float>,
      other:TendingElectricPlanner,
      ?proposals:Array<Array<Array<Float>>>):TendingTransferPlan {
    final combined = ElectricJawStates(space, other.space);
    final started = std.time.Clock.unixTime();
    final rejected:Array<String> = [];
    if (proposals != null) {
      for (path in proposals) {
        final failure = materia.motion.planner.SavedPathValidation.failure(combined, path, start, goal);
        if (failure == null) {
          return {
            found: true,
            failure: "",
            waypoints: path,
            iterations: 0,
            nodes: 0,
            edgeChecks: path.length - 1,
            checkSeconds: std.time.Clock.unixTime() - started,
            totalSeconds: std.time.Clock.unixTime() - started,
            buildSeconds: buildSeconds,
            reused: true,
            qualifiedRigidPairs: rigidQualifications.length,
            proposalFailures: rejected
          };
        }
        rejected.push(failure);
      }
    }
    final planner = RrtConnect(combined, 17) {maxIterations = 1000, shortcutRounds = 16, visibilityCheckLimit = 128};
    final result = planner.plan(start, goal);
    return {
      found: result.found(),
      failure: result.failure,
      waypoints: result.waypoints,
      iterations: result.iterations,
      nodes: result.nodes,
      edgeChecks: result.edgeChecks,
      checkSeconds: result.checkSeconds,
      totalSeconds: result.totalSeconds,
      buildSeconds: buildSeconds,
      reused: false,
      proposalFailures: rejected,
      qualifiedRigidPairs: rigidQualifications.length,
      continuousQueries: continuous.queries,
      pointCacheHits: space.pointHits,
      edgeCacheHits: space.edgeHits
    };
  }
  public function dimension():Int return space.dimension();
  public function lower():Array<Float> return space.lower();
  public function upper():Array<Float> return space.upper();
  public function edgesClear(edges:Array<Float>, count:Int):Array<Bool> return space.edgesClear(edges, count);
  function touching(q:Array<Float>):Null<String> {
    if (contactPairs.length == 0) return null;
    continuous.bodies.place(continuous.build, continuous.bodies.state(manipulator.stateOf(q).q));
    final distances = native.pairDistances(contactPairs);
    // Up to one micron of numerical penetration is classified as guarded
    // contact, never accepted. Larger penetration retains its collision error.
    for (i in 0...distances.length) {
      if (distances[i].distance >= -0.000001 && distances[i].distance
        <= 0.00000001) {
        return "intended stock/fixture contact requires a guarded transition: " + contactNames[i];
      }
    }
    return null;
  }
  public function edge(a:Array<Float>, b:Array<Float>):Bool {
    lastEdgeReason = touching(a);
    if (lastEdgeReason == null) lastEdgeReason = touching(b);
    // Isotropic motion inflation cannot prove a zero-clearance endpoint or
    // sliding contact. Return the missing process action, never waive the pair.
    return lastEdgeReason == null && space.edgesClear(a.concat(b), 1)[0];
  }
  public function invalid(q:Array<Float>):Null<String> return space.invalid(q);
  public function close():Void native.dispose();
}

/** Every search edge must be clear in both retained-stock jaw states. */
private class ElectricJawStates implements materia.motion.planner.PlannerSpace {
  final first:materia.motion.planner.PlannerSpace;
  final second:materia.motion.planner.PlannerSpace;
  public function new(first, second) {
    this.first = first;
    this.second = second;
  }
  public function dimension():Int return first.dimension();
  public function lower():Array<Float> return first.lower();
  public function upper():Array<Float> return first.upper();
  public function invalid(q:Array<Float>):Null<String> {
    final found = first.invalid(q);
    return found ?? second.invalid(q);
  }
  public function edgesClear(edges:Array<Float>, count:Int):Array<Bool> {
    final a = first.edgesClear(edges, count);
    final b = second.edgesClear(edges, count);
    return [for (i in 0...count) a[i] && b[i]];
  }
}
