import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cadbridge.AssemblySimulationBridge;
import materia.cadbridge.CellCollisionSnapshot;
import materia.collision.CollisionPairRule;
import materia.collision.CollisionPairStatus;
import materia.collision.native.NativeCollisionWorld;
import materia.motion.robot.CollisionPlannerSpace;
import materia.motion.robot.ManipulatorPlannerSpace;
import materia.process.screwdriving.SceneScrewDefinition.SceneScrew;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.project.SceneArtifact;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.Frame;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

private typedef CabinetProofSpace = {
  revision:Int, screw:Null<String>, world:NativeCollisionWorld, space:ManipulatorPlannerSpace,
  collision:CollisionPlannerSpace, names:Map<Int, String>
};

/** Actual robot-link and tool CAD checked by the existing conservative joint
 * edge certifier. Coordinates at this boundary are absolute source arm radians.
 * A certificate covers straight joint interpolation, not a straight TCP line;
 * playback must follow that same curve. Process coordinates remain held at
 * the source snapshot: refresh it after a feed/spindle configuration change.
 * No contact dynamics and no file-based evidence are involved.
 */
class CabinetPathPlanner {
  var snapshot:CellCollisionSnapshot;
  var carried:Null<CellCollisionSnapshot>;
  var carriedId:Null<String>;
  var carriedLocal:Null<Transform3>;
  public final state:materia.cad.modeling.AssemblyState;
  public private(set) var timeSeconds = 0.0;
  final scale:Float;
  final source:SceneArtifact.SceneArtifactData;
  var revision = 0;
  var queryDepth = 0;
  var querySpace:Null<CabinetProofSpace>;
  final precise:Map<String, Bool> = [];
  final certificates:Array<{revision:Int, screw:Null<String>, from:Array<Float>, to:Array<Float>}> = [];
  var observations:Null<(CellCollisionSnapshot, Array<Float>) -> CellCollisionSnapshot>;
  var exactGeometry:Null<(String) -> Null<Array<Array<Float>>>>;
  var contactPolicy:Null<(materia.robot.collision.CollisionSceneBuilder) -> Void>;
  var sample:Null<(Float) -> Void>;
  final screwSolids:Map<String, Array<Array<Float>>> = [];
  final carrier:String;
  final arm:Manipulator;
  final converted:materia.cadbridge.AssemblySimulationBridge.AssemblySimulationModel;
  final initial:Array<Float>;
  final jobs:Array<SceneScrew>;
  var ik:Null<CabinetPlanningRobot>;
  final bit:String;
  public private(set) var failure:Null<String>;

  public function new(scene:SceneArtifact.SceneArtifactData, ?prepared:AssemblyPhysicalData) {
    source = scene;
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Cabinet path planning needs its actual CAD definition";
    scale = scene.metresPerUnit;
    state = materia.cad.modeling.AssemblyState(definition, scene.assemblyState);
    final tools = scene.robotTools;
    if (tools == null || tools.length == 0) throw "Cabinet planning lost the robot tool";
    final tool = tools[0];
    final capacity = ScrewdrivingArtifact.screwdriver(tool);
    if (capacity == null) throw "Cabinet planning lost the fitted screwdriver";
    bit = capacity.bitMember;
    jobs = [];
    final missions = scene.missions;
    if (missions == null || missions.length == 0) throw "Cabinet planning needs its authored fastening mission";
    for (step in missions[0].steps) {
      final job = materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
        missions[0].steps);
      if (job != null) jobs.push(job);
    }
    final owned = [for (i in 1...7) 'arm/j$i'];
    owned.push(capacity.feedJoint);
    owned.push(capacity.spindleJoint);
    initial = [for (i in 1...7) state.joint('arm/j$i')];
    final physical = prepared ?? physicalData(scene);
    converted = AssemblySimulationBridge.toRobotModel(definition, physical, scene.assemblyState, {
      freeOccurrences: [for (job in jobs) job.screw],
      ownedJoints: owned,
      ownedSensors: []
    });
    final part = converted.partLinks.get("arm/toolFlange");
    if (part == null) throw "Cabinet planner lost its actual flange carrier";
    final flat = AssemblyDefinitionFlattener.flatten(definition);
    final occurrence = [for (o in flat.occurrences) if (o.id == "arm/toolFlange") o][0];
    final component = [for (d in flat.definitions) if (d.id == occurrence.definition) d][0];
    final face = [for (c in component.connectors) if (c.name == "face") c][0];
    final frame = AssemblyFrames.compose(part.offset,
      AssemblyFrame(face.frame.x * scene.metresPerUnit, face.frame.y * scene.metresPerUnit,
      face.frame.z * scene.metresPerUnit, face.frame.qx, face.frame.qy, face.frame.qz, face.frame.qw));
    final flange = Frame("cabinet planning flange", converted.model.links[part.link], "cabinet-planning-flange") {
      position = [frame.x, frame.y, frame.z],
      rotation = [frame.qx, frame.qy, frame.qz, frame.qw]
    };
    converted.model.addFrame(flange);
    arm = Manipulator(converted.model, converted.model.links[0].id, flange.id);
    if (arm.dofCount() != 6) throw "Cabinet planning must select exactly the six arm joints";
    for (i in 0...6) {
      if (arm.group.jointIds[i] != 'arm/j${i+1}') throw "Cabinet planner arm DOF order differs from CAD";
    }
    final members = [for (o in flat.occurrences) if ((o.id).startsWith("arm/tool/")) o.id];
    final tcpPart = converted.partLinks.get(tool.contact.occurrence);
    if (tcpPart == null) throw "Cabinet planner lost its actual tool carrier";
    carrier = converted.model.links[tcpPart.link].id;
    for (job in jobs) {
      final screwOccurrence = [for (o in flat.occurrences) if (o.id == job.screw) o][0];
      final screwComponent = [for (d in flat.definitions) if (d.id == screwOccurrence.definition) d][0];
      final screwPart = [for (p in physical.parts) if (p.id == screwOccurrence.definition) p][0];
      screwSolids.set(job.screw,
        [for (piece in materia.assembly.AssemblyPhysical.collisionPieces(job.screw, screwComponent, screwPart))
        [for (v in piece) v * scene.metresPerUnit]]);
    }
    snapshot = CellCollisionSnapshot.fromAssembly("cabinet-planning", definition, physical, state, converted, [],
      members);
  }

  public function coordinates():Array<Float> return [for (i in 1...7) state.joint('arm/j$i')];
  public function carrierLink(member:String):String {
    final part = converted.partLinks.get(member);
    if (part == null) throw "Unknown planning mechanism member";
    return converted.model.links[part.link].id;
  }
  public function memberPose(member:String, q:Array<Float>):Transform3 {
    if (!bounded(q)) throw "Invalid observed mechanism coordinates";
    final part = converted.partLinks.get(member);
    if (part == null) throw "Unknown planning mechanism member";
    final pose = arm.linkPoses([for (i in 0...6) q[i] - initial[i]], [converted.model.links[part.link].id])[0];
    return pose.compose(Transform3.from(Vec3(part.offset.x, part.offset.y, part.offset.z),
      Quat(part.offset.qx, part.offset.qy, part.offset.qz, part.offset.qw)));
  }
  public function carrierPose(member:String, q:Array<Float>):Transform3 {
    if (!bounded(q)) throw "Invalid observed mechanism coordinates";
    return arm.linkPoses([for (i in 0...6) q[i] - initial[i]], [carrierLink(member)])[0];
  }
  /** Geometry ownership may differ from source CAD design mates, e.g. parked
   * interchangeable tools. The observer supplies actual named CAD solids.
   */
  public function observeScene(geometry:(CellCollisionSnapshot, Array<Float>) -> CellCollisionSnapshot,
      policy:(materia.robot.collision.CollisionSceneBuilder) -> Void, onSample:(Float) -> Void,
      ?exact:(String) -> Null<Array<Array<Float>>>):Void {
    if (geometry == null || policy == null
      || onSample == null) {
      throw "Scene observations need geometry, named contact policy and a pose owner";
    }
    observations = geometry;
    contactPolicy = policy;
    sample = onSample;
    exactGeometry = exact;
    revision++;
  }
  public function observationsChanged():Void {
    revision++;
    precise.clear();
  }
  /** Intended mating interfaces always use their authored solids. */
  public function requireExact(members:Array<String>):Void {
    for (member in members) precise.set(member, true);
    revision++;
  }
  /** Canonical execution of a short certified contact/feed chord. */
  public function processCoordinates(q:ReadonlyArray<Float>, dt:Float, screw:String):Void {
    if (!bounded(q) || !Math.isFinite(dt) || dt <= 0) throw "Invalid kinematic process sample";
    if (!certify(coordinates(), q, screw)) throw 'Process path refused: $failure';
    acceptCoordinates(q, dt);
  }

  public function wait(dt:Float):Void {
    if (!Math.isFinite(dt) || dt <= 0) throw "Planning clock needs positive finite elapsed time";
    timeSeconds += dt;
    final onSample = sample;
    if (onSample != null) onSample(dt);
  }

  /** Air motion only, with the exact certified joint curve. Contact primitives
   * own their physical approach and entry, rather than borrowing this proof.
   */
  public function motion(speeds:Array<Float>, activeScrew:() -> Null<String>, ?accelerations:Array<Float>,
      flangeTarget:Bool = false,
      ?flangeTtcp:Transform3):materia.process.screwdriving.simulation.JointScrewdrivingMotion {
    if (activeScrew == null) throw "Cabinet motion needs its current payload identity owner";
    final robot = ikRobot();
    final declared = metricFrame(robot.toolMountTtcp);
    final tcpToFlange = if (flangeTtcp != null) flangeTtcp.inverse() else if (flangeTarget) Transform3.identity()
      else declared.inverse();
    var prepared:Null<Array<Array<Float>>> = null;
    var preparedRevision = revision;
    return playback(speeds, activeScrew, target -> {
      final flange = target.compose(tcpToFlange);
      final path = flangeRoute(flange, activeScrew());
      prepared = path;
      preparedRevision = revision;
      return path[path.length - 1].copy();
    }, accelerations, (from, to, contact) -> {
      final path = prepared;
      prepared = null;
      if (contact || path == null
        || preparedRevision != revision) {
        throw "Cabinet route changed before joint qualification";
      }
      for (i in 0...6) {
        if (path[0][i] != from[i]
          || path[path.length - 1][i] != to[i]) {
          throw "Cabinet route lost its selected IK endpoints";
        }
      }
      return [for (q in path) q.copy()];
    });
  }

  function ikRobot():CabinetPlanningRobot {
    var robot = ik;
    if (robot == null) {
      robot = CabinetPlanningRobot(source);
      ik = robot;
    }
    return robot;
  }
  function metricFrame(p:AssemblyFrame):Transform3
    return Transform3.from(Vec3(p.x * scale, p.y * scale, p.z * scale), Quat(p.qx, p.qy, p.qz, p.qw));

  /** Distinct collision-free solutions from the configured IK seeds, without
   * changing the executed pose. Endpoint validity does not imply a connecting path exists.
   */
  function flangeCandidates(target:Transform3, activeScrew:Null<String>,
      ?accept:(Array<Float>) -> Bool):Array<Array<Float>> {
    final from = coordinates();
    if (!certify(from, from, activeScrew)) throw 'Cabinet start blocked: $failure';
    final robot = ikRobot();
    final yaw = Math.atan2(target.translation().y, target.translation().x);
    final half = Math.PI / 2;
    final seeds = [
      from,
      initial,
      [yaw, -half, -half, half, -half, 0.0],
      [yaw, -Math.PI / 4, -half, -half, half, 0.0],
      [yaw, -half, half, -half, half, 0.0],
      [yaw + Math.PI, -half, -half, half, -half, 0.0]
    ];
    var obstruction = "No full-frame IK solution";
    final candidates:Array<Array<Float>> = [];
    for (seed in seeds) {
      robot.setCoordinates(seed);
      if (!robot.solveFlange(sourcePose(target))) continue;
      final candidate = robot.coordinates().copy();
      final actual = metricFrame(robot.flange());
      if (actual.translation().sub(target.translation()).norm() > 0.000005
        || actual.rotation().angularDistance(target.rotation()) > 0.00005) {
        throw "Cabinet IK endpoint failed independent CAD flange acceptance";
      }
      if (!certify(candidate, candidate, activeScrew)) {
        obstruction = '${failure}';
        continue;
      }
      var duplicate = false;
      for (prior in candidates) {
        var distance = 0.0;
        for (i in 0...6) distance += Math.abs(prior[i] - candidate[i]);
        if (distance < 1e-6) duplicate = true;
      }
      if (!duplicate) {
        candidates.push(candidate);
        // Search other IK branches only when the current branch cannot supply
        // the requested proof. Most local moves have a clear direct edge.
        if (accept != null && accept(candidate)) return candidates;
      }
    }
    if (candidates.length == 0) throw 'Cabinet endpoint blocked at ${target.translation().toArray()}: $obstruction';
    return candidates;
  }
  public function flangeCoordinates(target:Transform3, ?activeScrew:String):Array<Float>
    return withCollisionChecks(() -> flangeCandidates(target, activeScrew, _ -> true)[0]);

  /** Prefer a clear direct branch, then try shared RRT routes to the other
   * valid IK branches. Every returned edge is certified before any playback.
   */
  public function flangeRoute(target:Transform3, ?activeScrew:String):Array<Array<Float>> {
    return withCollisionChecks(() -> {
      final from = coordinates();
      var direct:Null<Array<Float>> = null;
      final candidates = flangeCandidates(target, activeScrew, candidate -> {
        if (!certify(from, candidate, activeScrew)) return false;
        direct = candidate;
        return true;
      });
      if (direct != null) return [from, direct];
      var last = "No connecting route";
      for (candidate in candidates) {
        try return route(from, candidate, activeScrew) catch (error:Exception) last = '${error}';
      }
      throw 'Cabinet routes to ${candidates.length} clear IK endpoints refused: $last';
    });
  }

  /** Play the selected joint endpoint without solving IK again and potentially
   * selecting a different elbow branch. Requalify against the live scene first.
   */
  public function edgeMotion(to:Array<Float>, speeds:Array<Float>, activeScrew:() -> Null<String>,
      ?accelerations:Array<Float>):materia.process.screwdriving.simulation.JointScrewdrivingMotion {
    if (!bounded(to)) throw "Joint edge needs a finite in-bounds endpoint";
    final goal = to.copy();
    final motion = playback(speeds, activeScrew, _ -> goal.copy(), accelerations);
    motion.move(Transform3.identity(), false);
    return motion;
  }
  function playback(speeds:Array<Float>, activeScrew:() -> Null<String>, solve:(Transform3) -> Array<Float>,
      accelerations:Null<Array<Float>>,
      ?routing:(Array<Float>, Array<Float>,
    Bool) -> Array<Array<Float>>):materia.process.screwdriving.simulation.JointScrewdrivingMotion {
    if (activeScrew == null) throw "Cabinet motion needs its current payload identity owner";
    var qualifiedRevision = revision;
    return materia.process.screwdriving.simulation.JointScrewdrivingMotion(coordinates, (q, dt) -> {
      if (revision != qualifiedRevision) throw "Cabinet scene changed after joint-path certification";
      if (!bounded(q)) throw "Cabinet playback exceeded its arm limits";
      acceptCoordinates(q, dt);
    }, solve, (from, to, contact) -> {
      if (contact) throw "Cabinet contact motion requires its qualified pickup/entry primitive";
      if (!certify(from, to, activeScrew())) {
        final reason = failure;
        throw reason ?? "Cabinet path blocked";
      }
      qualifiedRevision = revision;
    }, speeds, {contactScale: 0.1, accelerations: accelerations, route: routing});
  }

  function acceptCoordinates(q:ReadonlyArray<Float>, dt:Float):Void {
    for (i in 0...6) state.setJoint('arm/j${i+1}', q[i]);
    final local = carriedLocal;
    final id = carriedId;
    if (local != null && id != null) {
      final world = arm.linkPoses([for (i in 0...6) q[i] - initial[i]], [carrier])[0].compose(local);
      state.setRootPose(id, sourcePose(world));
    }
    state.forwardKinematics();
    timeSeconds += dt;
    final onSample = sample;
    if (onSample != null) onSample(dt);
  }

  function sourcePose(world:Transform3):AssemblyFrame {
    final p = world.translation();
    final q = world.rotation();
    return AssemblyFrame(p.x / scale, p.y / scale, p.z / scale, q.x, q.y, q.z, q.w);
  }

  /** World-space planning obstacle, e.g. a newly observed fixture. */
  public function obstacle(id:String, hull:Array<Float>, pose:Transform3):Void {
    if (snapshot.includes(id)) throw "Planning obstacles need unique observation identities";
    snapshot.fixture(id, hull, pose);
    final held = carried;
    held?.fixture(id, hull, pose);
    revision++;
  }

  /** Pickup transfers the actual body pose onto the moving tool's carrier.
   * A caller can supply measured physics handoff data or a declared planning
   * pose; this layer certifies geometry and does not claim a vacuum seal.
   */
  public function carry(screw:String, bodyWorld:Transform3, at:Array<Float>):Void {
    if (carried != null || at == null
      || at.length != 6) {
      throw "Cabinet planner needs one newly captured screw and six arm coordinates";
    }
    if (!bounded(at) || bodyWorld == null) throw "Carried screw needs a finite in-bounds arm state and body pose";
    final current = coordinates();
    for (i in 0...6) {
      if (Math.abs(at[i] - current[i]) > 1e-9)
        throw "Pickup handoff does not match the current robot state";
    }
    final pieces = screwSolids.get(screw);
    if (pieces == null) throw "Cabinet planner cannot carry an unidentified screw";
    final relative = [for (i in 0...6) at[i] - initial[i]];
    final local = arm.linkPoses(relative, [carrier])[0].inverse().compose(bodyWorld);
    final observations = snapshot.hulls.copy();
    for (i in 0...pieces.length) {
      observations.push(CellCollisionSnapshot.observation(screw + "/held/" + i,
        materia.robot.collision.CollisionSceneBuilder.CollisionOwner.Held("cabinet-planning", carrier), pieces[i],
        local,
        false, screw));
    }
    final next = CellCollisionSnapshot("cabinet-planning", Transform3.identity(), [], observations);
    for (part in snapshot.parts) {
      if (part.member != screw) next.part(part);
    }
    state.setRootPose(screw, sourcePose(bodyWorld));
    carried = next;
    carriedId = screw;
    carriedLocal = local;
    revision++;
  }

  /** Update collision geometry after a body transfer. Process acceptance and
   * attachment qualification belong to their owners, not this observation.
   */
  public function observeScrew(screw:String, world:Transform3):Void {
    if (!screwSolids.exists(screw) || carriedId != screw || world == null)
      throw "Screw observation must identify the currently carried CAD body";
    final next = CellCollisionSnapshot("cabinet-planning", Transform3.identity(), [], snapshot.hulls);
    var found = false;
    for (part in snapshot.parts) {
      if (part.member != screw) {
        next.part(part);
      }
      else {
        found = true;
        final t = world.translation();
        final r = world.rotation();
        final s = part.metresPerUnit;
        next.part({
          member: screw,
          frame: AssemblyFrame(t.x / s, t.y / s, t.z / s, r.x, r.y, r.z, r.w),
          metresPerUnit: s,
          collision: part.collision,
          owner: part.owner
        });
      }
    }
    if (!found) throw "Screw observation lost its original CAD geometry";
    state.setRootPose(screw, sourcePose(world));
    snapshot = next;
    carried = null;
    carriedId = null;
    carriedLocal = null;
    revision++;
  }

  public function certify(from:ReadonlyArray<Float>, to:ReadonlyArray<Float>,
      ?activeScrew:String):Bool return certifyRefined(from, to,
    activeScrew, 0);
  function certifyRefined(from:ReadonlyArray<Float>, to:ReadonlyArray<Float>, activeScrew:Null<String>,
      attempt:Int):Bool {
    if (from == null || to == null || from.length != 6
      || to.length != 6) {
      throw "Cabinet path needs six arm coordinates at each end";
    }
    if (!bounded(from) || !bounded(to)) {
      failure = "Arm path endpoint is nonfinite or outside its authored joint limits";
      return false;
    }
    if (carriedId != null && carriedId != activeScrew) throw "Held path must name the screw actually carried";
    // Adaptive approach preparation and playback often request the identical
    // joint chord. Reuse only successful proofs for this exact scene revision,
    // payload identity and ordered coordinates; scene observations invalidate it.
    for (proof in certificates) {
      if (proof.revision == revision && proof.screw == activeScrew
        && sameCoordinates(proof.from, from) && sameCoordinates(proof.to, to)) {
        failure = null;
        return true;
      }
    }
    final current = collisionSpace(from, activeScrew);
    try {
      final first = [for (i in 0...6) from[i] - initial[i]];
      final last = [for (i in 0...6) to[i] - initial[i]];
      var invalid = current.space.invalid(first);
      final valid = invalid == null && current.space.edgesClear(first.concat(last), 1)[0];
      var violation = current.collision.lastViolation;
      // A failed swept bound can have a clear midpoint but a blocked endpoint.
      // Prefer an actual limiting pair before treating a coarse proxy as final.
      if (!valid && invalid == null) {
        var endpoint = current.space.invalid(last);
        if (endpoint == null) endpoint = current.space.invalid([for (i in 0...6)(first[i] + last[i]) * 0.5]);
        if (endpoint != null) {
          invalid = endpoint;
          violation = current.collision.lastViolation;
        }
      }
      if (!valid && violation != null && attempt < 32) {
        var changed = false;
        for (object in [violation.a, violation.b]) {
          final member = current.names.get(object);
          if (member != null && !precise.exists(member)) {
            precise.set(member, true);
            changed = true;
          }
        }
        if (changed) {
          closeCollisionSpace();
          return certifyRefined(from, to, activeScrew, attempt + 1);
        }
      }
      failure = valid ? null : invalid;
      if (!valid && failure == null) {
        var obstacle = current.space.invalid(last);
        if (obstacle == null) obstacle = current.space.invalid([for (i in 0...6)(first[i] + last[i]) * 0.5]);
        failure = "Joint path clearance could not be certified"
          + (if (obstacle == null)(if (violation == null) "" else ": " + current.names.get(violation.a) + " / "
          + current.names.get(violation.b) + " (bounded swept clearance)") else ": " + obstacle);
      }
      if (queryDepth == 0) closeCollisionSpace();
      if (valid) {
        if (certificates.length >= 64) certificates.truncate(0);
        certificates.push({revision: revision, screw: activeScrew, from: from.copy(), to: to.copy()});
      }
      return valid;
    } catch (error:Exception) {
      closeCollisionSpace();
      throw error;
    }
  }

  /** Find a free-space detour with the shared planner against this exact
   * scene. Return source joint coordinates; playback reuses checked edges and
   * still rejects any intervening observation/ownership change.
   */
  public function route(from:Array<Float>, to:Array<Float>, ?activeScrew:String):Array<Array<Float>> {
    if (!bounded(from) || !bounded(to)) throw "Cabinet route needs finite in-bounds endpoints";
    return withCollisionChecks(() -> {
      final current = collisionSpace(from, activeScrew);
      final search = materia.motion.planner.RrtConnect(current.space, 7) {
        maxIterations = 1000,
        step = 0.4,
        shortcutRounds = 16,
        visibilityCheckLimit = 64
      };
      final result = search.plan([for (i in 0...6) from[i] - initial[i]], [for (i in 0...6) to[i] - initial[i]]);
      final path = result.waypoints;
      if (path == null) throw 'Cabinet free-space route refused: ${result.failure}';
      final sourcePath = [for (q in path) [for (i in 0...6) q[i] + initial[i]]];
      // Restore the caller's exact endpoints, then qualify the actual source
      // coordinates that playback will use (including conversion residue).
      sourcePath[0] = from.copy();
      sourcePath[sourcePath.length - 1] = to.copy();
      for (i in 1...sourcePath.length) {
        if (!certify(sourcePath[i - 1], sourcePath[i], activeScrew))
          throw 'Cabinet free-space playback edge refused: $failure';
      }
      return sourcePath;
    });
  }

  /** Share compiled geometry during a bounded group of queries. Observed
   * world/link-local geometry must remain unchanged within its scene revision.
   * Invalidation rebuilds the space; exiting the outer scope releases it even
   * after failure. Ordinary one-off queries keep their previous lifetime.
   */
  public function withCollisionChecks<T>(work:() -> T):T {
    if (work == null) throw "Collision query scope needs work";
    queryDepth++;
    var result:T;
    try result = work() catch (error:Exception) {
      leaveCollisionChecks();
      throw error;
    }
    leaveCollisionChecks();
    return result;
  }
  function leaveCollisionChecks():Void {
    queryDepth--;
    if (queryDepth == 0) closeCollisionSpace();
  }
  function closeCollisionSpace():Void {
    final existing = querySpace;
    if (existing != null) {
      existing.world.dispose();
      querySpace = null;
    }
  }
  function collisionSpace(from:ReadonlyArray<Float>, activeScrew:Null<String>):CabinetProofSpace {
    var current = querySpace;
    if (current != null && current.revision == revision && current.screw == activeScrew) return current;
    closeCollisionSpace();
    final reference = [for (_ in 0...6) 0.0];
    final held = carried;
    var source = held ?? snapshot;
    final observe = observations;
    if (observe != null) source = observe(source, from.copy());
    source = CabinetCollisionProxies.snapshot(source, precise, exactGeometry);
    final scene = source.describe(arm, reference, 0.001);
    for (pair in converted.jointInterfaces) {
      for (a in scene.contacts([pair.first])) {
        for (b in scene.contacts([pair.second]))
          scene.pair(a, b, CollisionPairRule.Default, CollisionPairStatus.DeclaredContact, 0.001);
      }
    }
    final connections:Array<{screw:String, member:String}> = [];
    for (job in jobs) {
      connections.push({screw: job.screw, member: job.frame});
      connections.push({screw: job.screw, member: job.clamped});
    }
    final heldId = carriedId;
    if (heldId != null) {
      for (name in scene.contacts([heldId]))
        scene.payload(name, scene.contacts([bit]), CollisionPairRule.Allow, CollisionPairStatus.ProcessContact, 0.0);
    }
    materia.process.screwdriving.ScrewCollisionPolicy.apply(scene, connections, activeScrew,
      activeScrew == null ? null : bit, 0.001);
    final applyPolicy = contactPolicy;
    if (applyPolicy != null) applyPolicy(scene);
    final world = NativeCollisionWorld();
    try {
      scene.bodies.declare();
      final query = materia.motion.robot.RigidCollisionQuery.project(scene.description, scene.bodies);
      final mapped = scene.bodies.copyForDescription(query);
      final build = query.build(world);
      final collisionSpace = CollisionPlannerSpace(query, build, mapped, scene.margins());
      if (activeScrew != null || contactPolicy != null) collisionSpace.depthLimit = 16;
      final byName:Map<String, String> = [];
      for (hull in source.hulls) byName.set(hull.id, hull.member);
      final names:Map<Int, String> = [];
      for (i in 0...query.objects.length) {
        final memberName = byName.get(query.objects[i].name);
        if (memberName != null) names.set(build.objects[i], memberName);
      }
      current = {
        revision: revision,
        screw: activeScrew,
        world: world,
        collision: collisionSpace,
        names: names,
        space: ManipulatorPlannerSpace(collisionSpace, arm, reference, mapped.reference.q)
      };
      querySpace = current;
      return current;
    } catch (error:Exception) {
      world.dispose();
      throw error;
    }
  }

  static function sameCoordinates(a:ReadonlyArray<Float>, b:ReadonlyArray<Float>):Bool {
    for (i in 0...6) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  function bounded(q:ReadonlyArray<Float>):Bool {
    if (q == null || q.length != 6) return false;
    for (i in 0...6) {
      final value = q[i] - initial[i];
      final limit = arm.group.limitsOf(i);
      if (!Math.isFinite(value) || value < limit.lower || value > limit.upper) return false;
    }
    return true;
  }

  /** Same bounded CAD mesh hull primitive used by the application preparer;
   * authored compound solids still take precedence in collisionPieces.
   */
  public static function physicalData(scene:SceneArtifact.SceneArtifactData):AssemblyPhysicalData {
    return {metresPerUnit: scene.metresPerUnit, parts: [for (part in scene.parts) {
      if (part.volume == null || part.centerOfMass == null
        || part.inertia == null) {
        throw "Planning CAD must export its mass properties";
      }
      final material = part.materialId ?? "neutral";
      // Arm casings already use a single convex proxy. Other parts use a box;
      // authored contact compounds are available to local refinement.
      final hull = (part.id).startsWith("arm/")
        ? materia.spatial.ConvexHullVertices.safeFromMesh(part.vertices, part.vertexCount,
        0.0005 / scene.metresPerUnit) : {
          vertices: CabinetCollisionProxies.meshBox(part.vertices, part.vertexCount, 0.0005 / scene.metresPerUnit),
          warning: null,
          errorRatio: 0.0
        };
      {
        id: part.id, materialId: material, volume: part.volume ?? throw Exception("Missing volume"),
        centerOfMass: part.centerOfMass ?? throw Exception("Missing center of mass"),
        inertia: part.inertia ?? throw Exception("Missing inertia"),
        density: part.materialDensity ?? materia.material.MaterialLibrary.require(material).physical.density,
        physicalMassKg: part.physicalMassKg, physicalInertiaKgM2: part.physicalInertiaKgM2,
        physicalMassDeclared: part.physicalMassDeclared,
        collisionHull: hull.vertices, collisionWarning: hull.warning, collisionErrorRatio: hull.errorRatio
      };
    }]};
  }
}
