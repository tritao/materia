package machinekit.assembly;

import cadkit.modeling.AssemblyModel;
import cadkit.modeling.AssemblyState;
import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.assembly.Diagnostics.Diagnostic;
import machinekit.assembly.PosedParts.PartBox;
import machinekit.component.MountingFace;
import machinekit.design.DesignRequirement;
import machinekit.motion.LeadScrew;
import machinekit.transmission.Rack;
import machinekit.transmission.SpurGear;
import materia.assembly.AssemblyBodies;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** One sampled joint state of a sweep: the bodies' motion from rest, the joint values, and the pairs already reported. */
typedef SweepSample = {moved:Map<String, AssemblyFrame>, sample:Map<String, Float>, reported:Map<String, Bool>};

/** The root leader of a drive, where it rests and the small step the drive check moves it by. */
typedef LeaderMove = {id:String, from:Float, step:Float};

/** One assembly-order rule, optionally limited to the named fastening faces. */
typedef FastenerFitOrder = {
  var member:String;
  var fastened:Array<String>;
  @:optional var faces:Array<String>;
}

typedef IntegrityOptions = {
  /** Optional named removal audit. Absent checks every removal; guarded channels are always checked.
   * Unknown names are errors. An empty list checks the guarded channels only. */
  @:optional var serviceProcedures:Array<String>;
  /** Two members closer than this (mm) touch. */
  @:optional var contactTolerance:Float;
  /** Shared volume (mm³) above which two members interfere. */
  @:optional var overlapLimit:Float;
  /** Shared volume (mm³) a gear or rack mesh may have: the tooth outlines are approximations of involutes. */
  @:optional var meshOverlapLimit:Float;
  /**
	 * Height of the floor the machine stands on. When given, every member must be held up, through mates whose members
	 * touch, by a member that stands on the floor. When absent, the members no joint carries are the ground.
	 */
  @:optional var floorZ:Float;
  /** Starting pose for support and rest interference; unspecified joints retain their authored defaults. */
  @:optional var initialState:Map<String, Float>;
  /** Joint states to sweep, replacing the default sampling (see `AssemblyIntegrity.sweepStates`). */
  @:optional var sweepStates:Array<Map<String, Float>>;
  /**
	 * Least distance (mm) bodies that move relative to each other keep over the sampled sweep (`AssemblyIntegrity.RUNNING_GAP`).
	 * Off when absent: overlap is always reported, a face that merely rubs is not. Pairs a moving mate joins (a block on its
	 * rail) and pairs the model says mesh are exempt.
	 */
  @:optional var runningGap:Float;
  /**
	 * Least contact area (mm²) a fixed mate must have where its child carries other members (`AssemblyIntegrity.MIN_CONTACT_AREA`).
	 * Off when absent. Measured by pushing the child a little into its parent, so it counts faces normal to a world axis.
	 */
  @:optional var minContactArea:Float;
  /**
	 * Every part with a `mountingFace` that is fixed to a host finds its cut-out in the host: the host has no material in
	 * the pilot and bolt holes, and lies under the flange.
	 */
  @:optional var flangeCutouts:Bool;
  /**
	 * Every joint `MachineAssembly.deriveFasteners` derived has its fastener fit: the holes it passes through exist in the
	 * parts (`fasteners.hole`), its head, washer and nut stand clear of the other members (`fasteners.head-clearance`), and a
	 * driver reaches it along the axis (`fasteners.access`, among the members held rigidly with the clamped part: a moving
	 * member can be moved away). Absent when the assembly derived none.
	 */
  @:optional var fasteners:Bool;
  /**
	 * Members the operator takes away to reach a screw (a workpiece and its clamps): they do not block a driver's access
	 * (`fasteners.access`) though they are fixed to the clamped part. They still count for holes and heads.
	 */
  @:optional var removable:Array<String>;
  /**
	 * The assembly order where it matters for access: `member` is installed after the fasteners of the joints that touch any of
	 * `fastened` (member ids) are fitted, so it does not block their driver access (`fasteners.access`) - the screws are reached
	 * before it is in place. A `member` ending in `/` names every member of that sub-assembly. It still counts for holes and heads
	 * (it is there once built), and it may not be a member of a joint it is installed after (`fasteners.order`). Unlike `removable`,
	 * which exempts a part from every screw, this is per fastener: a screw fitted after `member` is installed is still blocked by it.
	 */
  @:optional var fittedBefore:Array<FastenerFitOrder>;
  /** Pairs of members the machine's process brings together (a hob in the work, a tool in the stock); they may share volume. */
  @:optional var processContacts:Array<{a:String, b:String}>;
  /**
	 * Members that must stay electrically apart (a live part and the frame): a pair fails when, at rest, a chain of
	 * touching members that all conduct (`MachineComponent.conducts`) joins them.
	 */
  @:optional var electricallyApart:Array<{live:String, ground:String}>;
  /** All three of the above at their defaults. */
  @:optional var strict:Bool;
}

/** What one `AssemblyIntegrity.check` found, and how much it looked at. */
class IntegrityReport {
  public final diagnostics:Diagnostics;
  /** Joint states the sweep posed, the rest state included. */
  public final statesChecked:Int;

  public function new(diagnostics:Diagnostics, statesChecked:Int) {
    this.diagnostics = diagnostics;
    this.statesChecked = statesChecked;
  }

  public function errors():Array<Diagnostic> return [for (item in diagnostics.items) if (item.severity == Error) item];

  /** Throws every error found, one per line. */
  public function require():Void diagnostics.throwIfErrors();
}

/**
 * Checks that an assembly is physically put together, whatever machine it is:
 *
 * - **support**: the two members of every mate touch, and every member is held up by the ground through mates whose
 *   members touch, so a part "fixed" to something it does not reach is found;
 * - **rest interference**: no two members share volume at rest, members of one rigid body included, except where the
 *   model says they mesh: a lead screw in its nut, a belt on its pulley or in its clamp, a chain on its sprocket, and
 *   gear and rack teeth up to `meshOverlapLimit`. Nothing is excused by a hand-written list; a shaft in a bore must fit;
 * - **sweeps**: bodies that move relative to each other stay clear at sampled joint states (see `sweepStates`). A
 *   sampled sweep, not a swept volume: a collision between samples can be missed;
 * - **drive consistency**: each transmission's coupling agrees with its parts' geometry. The root leader is moved a
 *   little and the parts' material points are compared: a pinion's pitch point stays on its rack, meshing gears'
 *   pitch circles roll on each other, and a nut travels one signed lead per turn of its screw (the thread's hand
 *   included). A wrong ratio or sense is found here. Belts and chains are not checked this way: their strands are not
 *   part geometry.
 *
 * Three further checks are off unless asked for (`IntegrityOptions.strict` turns them all on): a running gap between
 * bodies that move relative to each other, a minimum contact area for fixed mates that carry other members, and the
 * cut-out a flanged part (`MachineComponent.mountingFace`) needs in the host it is fixed to.
 */
class AssemblyIntegrity {
  public static inline var CONTACT_TOLERANCE:Float = 0.05;
  public static inline var OVERLAP_LIMIT:Float = 1e-3;
  public static inline var MESH_OVERLAP_LIMIT:Float = 0.05;
  /** Default running gap between bodies that move relative to each other, mm. */
  public static inline var RUNNING_GAP:Float = 1.0;
  /** Default contact area for a fixed mate that carries other members, mm² (25 x 25). */
  public static inline var MIN_CONTACT_AREA:Float = 625.0;
  /** How far the contact area probe pushes the child into its parent, mm. */
  static inline var CONTACT_PROBE:Float = 0.5;
  /** Depth of the layer of the host a flange's cut-out is checked in, mm. */
  static inline var FLANGE_PROBE:Float = 1.0;
  /** Share of the footprint's material a flange's host must supply. */
  static inline var FLANGE_SEAT_SHARE:Float = 0.5;
  /** Leader step for the drive consistency check, in the leader's units (mm or rad). */
  static inline var DRIVE_STEP:Float = 0.01;
  /** A drive's material points may part by this share of their travel (the test is first order). */
  static inline var DRIVE_SLIP:Float = 0.01;

  public static function check(assembly:MachineAssembly, ?options:IntegrityOptions):IntegrityReport {
    var checker = new AssemblyIntegrity(assembly, options == null ? ({}:IntegrityOptions) : options);
    var states = 0;
    PosedParts.scope(posed -> {
      states = checker.run(posed);
    });
    return new IntegrityReport(checker.diagnostics, states);
  }

  /**
	 * Only the fit of the derived fasteners (`IntegrityOptions.fasteners`), at the joints' initial values: the cheap check
	 * for a machine whose other integrity checks are not run.
	 */
  public static function fasteners(assembly:MachineAssembly, ?options:IntegrityOptions):IntegrityReport {
    var checker = new AssemblyIntegrity(assembly, options == null ? ({}:IntegrityOptions) : options);
    PosedParts.scope(posed -> checker.runFasteners(posed));
    return new IntegrityReport(checker.diagnostics, 1);
  }

  /**
	 * Only the declared service removals and guarded channels (`ServiceChecks`), at the joints' initial values: the cheap check
	 * for a machine whose other integrity checks are not run. Every finding is `integrity.service.<id>` or `integrity.drain.<id>`.
	 */
  public static function service(assembly:MachineAssembly, ?options:IntegrityOptions):IntegrityReport {
    var checker = new AssemblyIntegrity(assembly, options == null ? ({}:IntegrityOptions) : options);
    PosedParts.scope(posed -> checker.runService(posed));
    return new IntegrityReport(checker.diagnostics, 1);
  }

  /**
	 * The default sweep: every corner of the leader joints' travel when there are at most six leaders, and each leader at
	 * its quarter points with the others at their initial values. A leader is a movable tree joint (prismatic or
	 * revolute, with finite limits) that no coupling drives.
	 */
  public static function sweepStates(definition:AssemblyDefinition):Array<Map<String, Float>> {
    var leaders = leaderJoints(definition);
    var states:Array<Map<String, Float>> = [];
    if (leaders.length <= 6) for (corner in 0...1 << leaders.length) {
      var state = new Map<String, Float>();
      for (index in 0...leaders.length) state.set(leaders[index].id,
        ((corner >> index) & 1) == 0 ? leaders[index].lower : leaders[index].upper);
      states.push(state);
    }
    for (joint in leaders) for (share in [0.25, 0.5, 0.75]) {
      var state = new Map<String, Float>();
      state.set(joint.id, joint.lower + share * (joint.upper - joint.lower));
      states.push(state);
    }
    return states;
  }

  /** The leader joints and their travel. */
  static function leaderJoints(definition:AssemblyDefinition):Array<{id:String, lower:Float, upper:Float}> {
    var driven = new Map<String, Bool>();
    if (definition.couplings != null) for (coupling in definition.couplings) driven.set(coupling.target, true);
    var result:Array<{id:String, lower:Float, upper:Float}> = [];
    for (joint in definition.joints) {
      if (joint.role != AssemblyJointRole.Tree || driven.exists(joint.id) || joint.passive == true) continue;
      if (joint.type != AssemblyJointType.Prismatic && joint.type != AssemblyJointType.Revolute) continue;
      var limits = joint.limits;
      if (limits == null) continue;
      var lower = limits.lower, upper = limits.upper;
      if (lower == null || upper == null || !Math.isFinite(lower) || !Math.isFinite(upper)) continue;
      result.push({id: joint.id, lower: lower, upper: upper});
    }
    return result;
  }

  final assembly:MachineAssembly;
  final flat:FlatAssembly;
  final definition:AssemblyDefinition;
  final contactTolerance:Float;
  final overlapLimit:Float;
  final meshOverlapLimit:Float;
  final floorZ:Null<Float>;
  final requestedStates:Null<Array<Map<String, Float>>>;
  final initialState:Null<Map<String, Float>>;
  final serviceProcedures:Null<Array<String>>;
  final runningGap:Null<Float>;
  final minContactArea:Null<Float>;
  final flangeCutouts:Bool;
  final fastenerFit:Bool;
  final removable = new Map<String, Bool>();
  var fittedBefore:Array<FastenerFitOrder> = [];
  final apart:Array<{live:String, ground:String}>;
  /** Pairs joined by a moving mate, keyed "a|b" both ways: they run in contact by design. */
  final movingPairs = new Map<String, Bool>();
  final gapReported = new Map<String, Bool>();
  final diagnostics = new Diagnostics();
  /** Pairs the model says mesh, with the volume each may share. */
  final interfaces:PairAllowances;
  final ids:Array<String> = [];
  final bodyOf = new Map<String, String>();
  /** Bodies a revolute or continuous joint turns relative to their parent, to the parent's body. */
  final turning = new Map<String, Map<String, Bool>>();

  function new(assembly:MachineAssembly, options:IntegrityOptions) {
    this.assembly = assembly;
    flat = assembly.derived();
    definition = flat.definition;
    for (occurrence in definition.occurrences) for (problem in OccurrenceNames.problems(occurrence.id))
      diagnostics.error("assembly.occurrence-name", occurrence.id, problem);
    contactTolerance = options.contactTolerance == null ? CONTACT_TOLERANCE : options.contactTolerance;
    overlapLimit = options.overlapLimit == null ? OVERLAP_LIMIT : options.overlapLimit;
    meshOverlapLimit = options.meshOverlapLimit == null ? MESH_OVERLAP_LIMIT : options.meshOverlapLimit;
    floorZ = options.floorZ;
    requestedStates = options.sweepStates;
    initialState = options.initialState;
    var procedures = options.serviceProcedures;
    serviceProcedures = procedures == null ? null : procedures.copy();
    var strict = options.strict == true;
    runningGap = options.runningGap ?? (strict ? RUNNING_GAP : null);
    minContactArea = options.minContactArea ?? (strict ? MIN_CONTACT_AREA : null);
    flangeCutouts = options.flangeCutouts ?? strict;
    fastenerFit = options.fasteners ?? strict;
    if (options.removable != null) for (id in options.removable) removable.set(id, true);
    if (options.fittedBefore != null) fittedBefore = options.fittedBefore;
    apart = options.electricallyApart == null ? [] : options.electricallyApart;
    for (joint in definition.joints) if (joint.type != AssemblyJointType.Fixed) {
      movingPairs.set(joint.parent + "|" + joint.child, true);
      movingPairs.set(joint.child + "|" + joint.parent, true);
    }
    interfaces = PairAllowances.of(flat, meshOverlapLimit, options.processContacts);
    for (member in flat.members) ids.push(member.id);
    for (body in AssemblyBodies.of(definition)) for (id in body.occurrences) bodyOf.set(id, body.id);
    for (joint in definition.joints) if (joint.role == AssemblyJointRole.Tree
      && (joint.type == AssemblyJointType.Continuous || joint.type == AssemblyJointType.Revolute)) {
      var body = bodyOf.get(joint.child), parent = bodyOf.get(joint.parent);
      if (body == null || parent == null) continue;
      if (!turning.exists(body)) turning.set(body, new Map());
      turning.get(body).set(parent, true);
    }
  }

  function allowed(a:String, b:String):Float {
    var volume = interfaces.volume(a, b);
    return volume == null ? overlapLimit : Math.max(volume, overlapLimit);
  }

  function run(posed:PosedParts):Int {
    var model = new AssemblyModel("mm");
    assembly.addTo(model, "");
    var state = new AssemblyState(model.definition("integrity"));
    if (initialState != null) for (id => value in initialState) state.setJoint(id, value);
    state.forwardKinematics();
    // The driving joints at rest: movable tree joints no coupling drives (the state solves the others from them).
    var coupled = new Map<String, Bool>();
    if (definition.couplings != null) for (coupling in definition.couplings) coupled.set(coupling.target, true);
    var rest = new Map<String, Float>();
    for (joint in definition.joints) if (joint.role == AssemblyJointRole.Tree
      && joint.type != AssemblyJointType.Fixed && joint.passive != true && !coupled.exists(joint.id)) rest.set(joint.id,
      state.joint(joint.id));
    var restPoses = new Map<String, AssemblyFrame>();
    for (id in ids) restPoses.set(id, state.worldPose(id));

    var parts = poseAll(posed, state);
    try {
      checkSupport(parts.parts, parts.boxes);
      if (minContactArea != null) checkContactAreas(parts.parts, parts.boxes);
      if (flangeCutouts) checkFlangeCutouts(parts.parts, parts.boxes, restPoses);
      if (fastenerFit) {
        checkFasteners(parts.parts, parts.boxes, restPoses);
        checkDowels(parts.parts, parts.boxes, restPoses);
      }
      checkInterference(parts.parts, parts.boxes, null);
      checkIsolation(parts.parts, parts.boxes);
    } catch (error:Exception) {
      closeAll(parts.parts);
      throw error;
    }
    closeAll(parts.parts);

    var states = requestedStates != null ? requestedStates : sweepStates(definition);
    var reported = new Map<String, Bool>();
    for (sample in states) {
      for (id => value in rest) state.setJoint(id, value);
      for (id => value in sample) state.setJoint(id, value);
      state.forwardKinematics();
      var moved = movedBodies(state, restPoses);
      var posedNow = poseAll(posed, state);
      try checkInterference(posedNow.parts,
        posedNow.boxes, {moved: moved, sample: sample, reported: reported}) catch (error:Exception) {
        closeAll(posedNow.parts);
        throw error;
      }
      closeAll(posedNow.parts);
    }
    for (id => value in rest) state.setJoint(id, value);
    state.forwardKinematics();
    ServiceChecks.run(assembly, flat, state, posed, diagnostics, overlapLimit, runningGap, rest, allowed,
      serviceProcedures);
    checkDrives(state, rest);
    return states.length + 1;
  }

  function runService(posed:PosedParts):Void {
    var model = new AssemblyModel("mm");
    assembly.addTo(model, "");
    var state = new AssemblyState(model.definition("integrity"));
    if (initialState != null) for (id => value in initialState) state.setJoint(id, value);
    state.forwardKinematics();
    ServiceChecks.run(assembly, flat, state, posed, diagnostics, overlapLimit, runningGap, new Map<String, Float>(),
      allowed, serviceProcedures);
  }

  function runFasteners(posed:PosedParts):Void {
    var model = new AssemblyModel("mm");
    assembly.addTo(model, "");
    var state = new AssemblyState(model.definition("integrity"));
    if (initialState != null) for (id => value in initialState) state.setJoint(id, value);
    state.forwardKinematics();
    var restPoses = new Map<String, AssemblyFrame>();
    for (id in ids) restPoses.set(id, state.worldPose(id));
    var parts = poseAll(posed, state);
    try {
      checkFasteners(parts.parts, parts.boxes, restPoses);
      checkDowels(parts.parts, parts.boxes, restPoses);
    } catch (error:Exception) {
      closeAll(parts.parts);
      throw error;
    }
    closeAll(parts.parts);
  }

  function poseAll(posed:PosedParts, state:AssemblyState):{parts:Map<String, Part>, boxes:Map<String, PartBox>} {
    var parts = new Map<String, Part>(), boxes = new Map<String, PartBox>();
    try {
      for (member in flat.members) {
        var part = posed.posed(member.component, state.worldPose(member.id));
        parts.set(member.id, part);
        boxes.set(member.id, PosedParts.boxOf(part));
      }
    } catch (error:Exception) {
      closeAll(parts);
      throw error;
    }
    return {parts: parts, boxes: boxes};
  }

  static function closeAll(parts:Map<String, Part>):Void for (part in parts) part.close();

  /** The value at `key`, which the check put there. */
  static function need<T>(map:Map<String, T>, key:String):T {
    var value = map.get(key);
    if (value == null) throw 'Assembly integrity lost track of "$key"';
    return value;
  }

  /** Each body's world pose against its rest pose: the bodies that moved. */
  function movedBodies(state:AssemblyState, restPoses:Map<String, AssemblyFrame>):Map<String, AssemblyFrame> {
    var moved = new Map<String, AssemblyFrame>();
    for (id in ids) {
      var body = need(bodyOf, id);
      if (body != id) continue;
      var now = state.worldPose(id), before = need(restPoses, id);
      moved.set(id, AssemblyFrames.compose(now, AssemblyFrames.inverse(before)));
    }
    return moved;
  }

  static function sameMotion(a:AssemblyFrame,
      b:AssemblyFrame):Bool return Math.abs(a.x - b.x) < 1e-9 && Math.abs(a.y - b.y) < 1e-9
    && Math.abs(a.z - b.z) < 1e-9 && Math.abs(a.qx * b.qx + a.qy * b.qy + a.qz * b.qz + a.qw * b.qw) > 1 - 1e-12;

  // ---- support ---------------------------------------------------------------------------------------------------

  final restGapCache = new Map<String, Float>();

  static function pairKey(a:String, b:String):String return a < b ? a + "|" + b : b + "|" + a;

  function touching(parts:Map<String, Part>, boxes:Map<String, PartBox>, a:String, b:String):Float {
    var cached = restGapCache.get(pairKey(a, b));
    if (cached != null) return cached;
    if (PosedParts.apart(need(boxes, a), need(boxes, b), contactTolerance)) return Math.POSITIVE_INFINITY;
    var gap = need(parts, a).distance(need(parts, b));
    restGapCache.set(pairKey(a, b), gap);
    return gap;
  }

  function batchRestGaps(parts:Map<String, Part>, boxes:Map<String, PartBox>, pairs:Array<{a:String, b:String}>):Void {
    var shapeIdx = new Map<String, Int>();
    var shapes:Array<cadkit.Shape> = [];
    var indices:Array<Int> = [];
    var keys:Array<String> = [];
    var seen = new Map<String, Bool>();
    for (p in pairs) {
      var k = pairKey(p.a, p.b);
      if (restGapCache.exists(k) || seen.exists(k)) continue;
      if (PosedParts.apart(need(boxes, p.a), need(boxes, p.b), contactTolerance)) {
        restGapCache.set(k, Math.POSITIVE_INFINITY);
        continue;
      }
      seen.set(k, true);
      var ia = shapeIdx.get(p.a);
      if (ia == null) {
        ia = shapes.length;
        shapeIdx.set(p.a, ia);
        shapes.push(need(parts, p.a).shape);
      }
      var ib = shapeIdx.get(p.b);
      if (ib == null) {
        ib = shapes.length;
        shapeIdx.set(p.b, ib);
        shapes.push(need(parts, p.b).shape);
      }
      indices.push(ia);
      indices.push(ib);
      keys.push(k);
    }
    if (keys.length == 0) return;
    var dists = cadkit.Shape.distanceBatch(shapes, indices);
    for (i in 0...keys.length) restGapCache.set(keys[i], dists[i]);
  }

  function checkSupport(parts:Map<String, Part>, boxes:Map<String, PartBox>):Void {
    restGapCache.clear();
    var prePairs:Array<{a:String, b:String}> = [];
    var belts = new Map<String, Bool>();
    for (path in flat.beltPaths) {
      belts.set(path.belt, true);
      for (wrap in path.wraps) prePairs.push({a: path.belt, b: wrap.instanceId});
      if (path.clamp != null) prePairs.push({a: path.belt, b: path.clamp.instanceId});
    }
    for (joint in definition.joints) if (joint.role == AssemblyJointRole.Tree) {
      if (belts.exists(joint.child) && joint.type == AssemblyJointType.Fixed) continue;
      prePairs.push({a: joint.parent, b: joint.child});
    }
    batchRestGaps(parts, boxes, prePairs);

    var parent = new Map<String, String>();
    function find(id:String):String {
      var current = id;
      while (true) {
        var next = parent.get(current);
        if (next == null || next == current) return current;
        current = next;
      }
    }
    function join(a:String, b:String):Void parent.set(find(a), find(b));
    for (id in ids) parent.set(id, id);
    // A closed belt's fixed mate places its stationary envelope. Its physical supports are the
    // pulleys/clamp declared by its path, whose real contacts must still reach grounded members.
    for (path in flat.beltPaths) {
      var supports = [for (wrap in path.wraps) wrap.instanceId];
      if (path.clamp != null) supports.push(path.clamp.instanceId);
      for (support in supports) {
        if (touching(parts, boxes, path.belt, support) <= contactTolerance) join(path.belt, support);
        else diagnostics.error("integrity.support.gap", path.belt,
          'Belt ${path.belt} does not touch its declared support $support');
      }
    }
    var carried = new Map<String, Bool>();
    for (joint in definition.joints) if (joint.role == AssemblyJointRole.Tree) {
      carried.set(joint.child, true);
      if (belts.exists(joint.child) && joint.type == AssemblyJointType.Fixed) continue;
      var gap = touching(parts, boxes, joint.parent, joint.child);
      if (gap <= contactTolerance) join(joint.parent, joint.child);
      else if (joint.type == AssemblyJointType.Fixed
        && interfaceLayers(joint.parent, joint.child, parts, boxes).length > 0) {
        for (layer in interfaceLayers(joint.parent, joint.child, parts, boxes)) {
          join(joint.parent, layer);
          join(layer, joint.child);
        }
      } else diagnostics.error("integrity.support.gap",
        joint.id,
        'Mate ${joint.id} (${joint.type}) holds ${joint.child} on ${joint.parent}, ' + (Math.isFinite(gap)
        ? 'which it does not touch: ${round(gap)} mm apart' : 'which it does not reach'));
    }
    var grounded = new Map<String, Bool>();
    var floor = floorZ;
    for (id in ids) {
      var bottom = need(boxes, id).minZ;
      var ground = if (floor == null) !carried.exists(id) else {
        if (bottom < floor - contactTolerance) diagnostics.error("integrity.support.floor",
          id,
          '$id reaches ${round(floor - bottom)} mm below the floor');
        Math.abs(bottom - floor) <= contactTolerance;
      }
      if (ground) grounded.set(find(id), true);
    }
    var loose = new Map<String, Array<String>>();
    for (id in ids) {
      var root = find(id);
      if (grounded.exists(root)) continue;
      if (!loose.exists(root)) loose.set(root, []);
      need(loose, root).push(id);
    }
    for (group in loose) diagnostics.error("integrity.support.ground",
      group[0],
      'Nothing holds up ${group.length} member(s) from the ' + (floorZ
      == null ? "ground" : "floor") + ': ${group.slice(0, 6).join(", ")}${group.length > 6 ? ", ..." : ""}');
  }

  // ---- interference -----------------------------------------------------------------------------------------------

  /** Each `electricallyApart` pair, through the members that conduct and touch each other at rest. */
  function checkIsolation(parts:Map<String, Part>, boxes:Map<String, PartBox>):Void {
    if (apart.length == 0) return;
    for (pair in apart) for (id in [pair.live, pair.ground]) if (!parts.exists(id))
      throw 'Electrical isolation names "$id", which is not a member';
    var conductors = [for (id in ids) if (flat.member(id).conducts()) id];
    var touches = new Map<String, Array<String>>();
    for (id in conductors) touches.set(id, []);
    for (i in 0...conductors.length) for (j in i + 1...conductors.length) {
      var a = conductors[i], b = conductors[j];
      if (touching(parts, boxes, a, b) <= contactTolerance) {
        need(touches, a).push(b);
        need(touches, b).push(a);
      }
    }
    for (pair in apart) {
      if (!touches.exists(pair.live) || !touches.exists(pair.ground)) continue;
      // Breadth first from the live member, so the path reported is a shortest one.
      var from = new Map<String, String>();
      from.set(pair.live, pair.live);
      var queue = [pair.live], head = 0;
      while (head < queue.length && !from.exists(pair.ground)) {
        var at = queue[head++];
        for (next in need(touches, at)) if (!from.exists(next)) {
          from.set(next, at);
          queue.push(next);
        }
      }
      if (!from.exists(pair.ground)) continue;
      var path = [pair.ground];
      while (path[0] != pair.live) path.unshift(need(from, path[0]));
      diagnostics.error("integrity.live-path",
        pair.live,
        '${pair.live} is electrically joined to ${pair.ground} through ${path.join(" - ")} (all conducting, touching at rest)');
    }
  }

  /**
	 * Pairs that share more volume than they may. At rest (`sweep` null) every pair; in a sweep only pairs whose bodies moved
	 * relative to each other, and each pair once.
	 */
  function checkInterference(parts:Map<String, Part>, boxes:Map<String, PartBox>, sweep:Null<SweepSample>):Void {
    var shapes:Array<cadkit.Shape> = [for (id in ids) need(parts, id).shape];
    var pairIndices:Array<Int> = [];
    var pairMeta:Array<{a:String, b:String}> = [];
    var gapOnly:Array<{a:String, b:String}> = [];
    for (i in 0...ids.length) {
      var a = ids[i], boxA = need(boxes, a);
      for (j in i + 1...ids.length) {
        var b = ids[j];
        if (sweep != null) {
          var bodyA = need(bodyOf, a), bodyB = need(bodyOf, b);
          if (bodyA == bodyB || sameMotion(need(sweep.moved, bodyA), need(sweep.moved, bodyB))) continue;
          if (sweep.reported.exists(a + "|" + b)) continue;
        }
        var boxB = need(boxes, b);
        if (PosedParts.apart(boxA, boxB)) {
          if (sweep != null && runningGap != null) gapOnly.push({a: a, b: b});
          continue;
        }
        pairIndices.push(i);
        pairIndices.push(j);
        pairMeta.push({a: a, b: b});
      }
    }
    var volumes = cadkit.Shape.commonVolumeBatch(shapes, pairIndices);
    for (idx => pair in pairMeta) {
      var a = pair.a, b = pair.b;
      var shared = volumes[idx];
      var limit = allowed(a, b);
      if (shared <= limit) {
        if (sweep != null && runningGap != null) checkRunningGap(parts, boxes, a, b, sweep);
        continue;
      }
      if (sweep == null) diagnostics.error("integrity.overlap",
        '$a|$b',
        '$a and $b share ${round(shared)} mm³ at rest' + (limit
        > overlapLimit ? ' (their mesh may share ${round(limit)})' : ''));
      else {
        sweep.reported.set(a + "|" + b, true);
        diagnostics.error("integrity.sweep",
          '$a|$b',
          '$a and $b share ${round(shared)} mm³ at ${describe(sweep.sample)} (sampled sweep)');
      }
    }
    if (sweep != null && runningGap != null) for (pair in gapOnly) checkRunningGap(parts, boxes, pair.a, pair.b, sweep);
  }

  /** Bodies that move relative to each other keep `runningGap` apart, unless a moving mate joins them or they mesh. */
  function checkRunningGap(parts:Map<String, Part>,
      boxes:Map<String, PartBox>,
      a:String,
      b:String,
      sweep:SweepSample):Void {
    var margin = runningGap;
    if (margin == null || interfaces.has(a, b) || movingPairs.exists(a + "|" + b)
      || gapReported.exists(a + "|" + b) || PosedParts.apart(need(boxes, a), need(boxes, b), margin)) return;
    var gap = need(parts, a).distance(need(parts, b));
    if (gap >= margin) return;
    // A shaft in the bearing it turns in (a turning body next to a part that carries a journal) and a guide block on its rail
    // run close by design; an overlap is still an error, found by the interference check.
    if (journalAgainst(a, b) || journalAgainst(b, a) || guided(a, b)) return;
    gapReported.set(a + "|" + b, true);
    diagnostics.error("integrity.gap",
      '$a|$b',
      '$a and $b move relative to each other and come within ${round(gap)} mm (running gap ${round(margin)} mm) at '
      + describe(sweep.sample) + " (sampled sweep)");
  }

  /**
	 * Parts that run close by design: a guide block and its guide rail (the block rides the rail it touches), and a sealed scale's
	 * reading head in its housing's slot (they keep the datasheet's running gap and never touch).
	 */
  function guided(a:String, b:String):Bool {
    var first = flat.member(a), second = flat.member(b);
    if ((first is machinekit.motion.SealedScalePart)
      && (second is machinekit.motion.SealedScalePart)) {
      var one = cast(first, machinekit.motion.SealedScalePart),
        two = cast(second, machinekit.motion.SealedScalePart);
      return one.variant != two.variant;
    }
    return ((first is machinekit.motion.LinearRail)
      && (second is machinekit.motion.LinearRailBlock))
      || ((second is machinekit.motion.LinearRail) && (first is machinekit.motion.LinearRailBlock));
  }

  /**
	 * `bearing` carries a journal and `other` is in a body that turns relative to the bearing's own body: the shaft runs in its
	 * bearing. A turning body next to some other part with bearings (another axis's motor) is still a rubbing contact.
	 */
  function journalAgainst(bearing:String, other:String):Bool {
    if (!flat.member(bearing).carriesJournal()) return false;
    var body = bodyOf.get(other), host = bodyOf.get(bearing);
    var parents = body == null ? null : turning.get(body);
    return parents != null && host != null && parents.exists(host);
  }

  static function describe(sample:Map<String, Float>):String {
    var entries = [for (key => value in sample) '$key = ${round(value)}'];
    std.Comparison.sort(entries);
    return entries.join(", ");
  }

  static function round(value:Float):Float return Math.round(value * 1000) / 1000;

  // ---- fixed mates ------------------------------------------------------------------------------------------------

  static final PUSHES:Array<Array<Float>> = [[1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1]];

  /**
	 * A fixed mate whose child carries other members must touch its parent over `minContactArea`: a block on a plate's edge
	 * that holds up a frame is a mounting in name only. The area is the volume the child shares with the parent when pushed
	 * `CONTACT_PROBE` into it, over the push, summed over the six axis directions.
	 */
  function checkContactAreas(parts:Map<String, Part>, boxes:Map<String, PartBox>):Void {
    var least = minContactArea;
    if (least == null) return;
    var carries = new Map<String, Bool>();
    for (joint in definition.joints) if (joint.role == AssemblyJointRole.Tree) carries.set(joint.parent, true);

    var batchShapes:Array<cadkit.Shape> = [];
    var hostSlot = new Map<String, Int>();
    var unnamedCache = new Map<String, cadkit.Shape>();
    var shiftedShapes:Array<cadkit.Shape> = [];
    var pairIndices:Array<Int> = [];
    var pushScale:Array<Float> = [];

    function hostIdx(id:String):Int {
      var idx = hostSlot.get(id);
      if (idx == null) {
        idx = batchShapes.length;
        hostSlot.set(id, idx);
        batchShapes.push(need(parts, id).shape);
      }
      return idx;
    }

    function queueContact(child:String, parent:String, gap:Float):{start:Int, end:Int} {
      var start = pushScale.length;
      var childPart = need(parts, child), childBox = need(boxes, child), parentBox = need(boxes, parent);
      var denom = Math.max(CONTACT_PROBE - gap, 1e-6);
      var pIdx = hostIdx(parent);
      for (push in PUSHES) {
        var dx = push[0] * CONTACT_PROBE, dy = push[1] * CONTACT_PROBE, dz = push[2] * CONTACT_PROBE;
        var ox = Math.min(childBox.maxX + dx, parentBox.maxX) - Math.max(childBox.minX + dx, parentBox.minX);
        var oy = Math.min(childBox.maxY + dy, parentBox.maxY) - Math.max(childBox.minY + dy, parentBox.minY);
        var oz = Math.min(childBox.maxZ + dz, parentBox.maxZ) - Math.max(childBox.minZ + dz, parentBox.minZ);
        if (ox <= 1e-8 || oy <= 1e-8 || oz <= 1e-8) continue;
        var base = unnamedCache.get(child);
        if (base == null) {
          var copy = childPart.shape.cloneShape();
          copy.setThreadedFaces([]);
          base = copy.withoutNames();
          copy.close();
          base.key = null;
          unnamedCache.set(child, base);
        }
        var shifted = base.translate(new Vector(dx, dy, dz).native());
        shifted.key = null;
        shiftedShapes.push(shifted);
        var sIdx = batchShapes.length;
        batchShapes.push(shifted);
        pairIndices.push(sIdx);
        pairIndices.push(pIdx);
        pushScale.push(1.0 / denom);
      }
      return {start: start, end: pushScale.length};
    }

    var jobs:Array<{
      jointId:String, child:String, parent:String,
      direct:Null<{start:Int, end:Int}>,
      layers:Array<{a:{start:Int, end:Int}, b:{start:Int, end:Int}}>
    }> = [];
    defer {
      for (s in shiftedShapes) s.close();
      for (s in unnamedCache) s.close();
    }
    for (joint in definition.joints) {
      if (joint.role != AssemblyJointRole.Tree || joint.type != AssemblyJointType.Fixed
        || !carries.exists(joint.child) || flat.member(joint.child).fastensByForm()) continue;
      var gap = touching(parts, boxes, joint.parent, joint.child);
      if (gap > contactTolerance) {
        var layerJobs:Array<{a:{start:Int, end:Int}, b:{start:Int, end:Int}}> = [];
        for (layer in interfaceLayers(joint.parent, joint.child, parts, boxes)) {
          layerJobs.push({
            a: queueContact(joint.parent, layer, touching(parts, boxes, joint.parent, layer)),
            b: queueContact(joint.child, layer, touching(parts, boxes, joint.child, layer))
          });
        }
        if (layerJobs.length == 0) continue;
        jobs.push({jointId: joint.id, child: joint.child, parent: joint.parent, direct: null, layers: layerJobs});
      } else {
        jobs.push({
          jointId: joint.id,
          child: joint.child,
          parent: joint.parent,
          direct: queueContact(joint.child, joint.parent, gap),
          layers: []
        });
      }
    }
    var volumes = cadkit.Shape.commonVolumeBatch(batchShapes, pairIndices);
    function rangeArea(r:{start:Int, end:Int}):Float {
      var sum = 0.0;
      for (i in r.start...r.end) sum += volumes[i] * pushScale[i];
      return sum;
    }
    for (job in jobs) {
      var area = 0.0;
      if (job.direct != null) {
        area = rangeArea(job.direct);
      } else {
        for (l in job.layers) area += Math.min(rangeArea(l.a), rangeArea(l.b));
        if (area == 0) continue; // support-gap diagnostic already identifies this mate
      }
      if (area < least) diagnostics.error("integrity.contact.area",
        job.jointId,
        'Mate ${job.jointId} holds ${job.child}, which carries other members, on ${job.parent} over only '
        + '${round(area)} mm² (at least ${round(least)} mm² wanted)');
    }
  }

  /** Only an explicitly declared layer fixed to one mate member can bridge its
   * gap. Both physical contacts are checked in every sampled state. */
  function interfaceLayers(a:String, b:String, parts:Map<String, Part>, boxes:Map<String, PartBox>):Array<String> {
    var result:Array<String> = [];
    for (joint in definition.joints) {
      if (joint.role != AssemblyJointRole.Tree || joint.type != AssemblyJointType.Fixed
        || (joint.parent != a && joint.parent != b)) continue;
      var layer = joint.child;
      if (layer == a || layer == b || machinekit.component.InterfaceLayer.of(flat.member(layer)) == null) continue;
      if (touching(parts, boxes, a, layer) <= contactTolerance
        && touching(parts, boxes, b, layer) <= contactTolerance) result.push(layer);
    }
    return result;
  }

  // ---- flanges ----------------------------------------------------------------------------------------------------

  /** A part with a `mountingFace` fixed to a host: the host is cut for the flange's pilot and bolts, and lies under it. */
  function checkFlangeCutouts(parts:Map<String, Part>, boxes:Map<String, PartBox>,
      poses:Map<String, AssemblyFrame>):Void {
    for (joint in definition.joints) {
      if (joint.role != AssemblyJointRole.Tree || joint.type != AssemblyJointType.Fixed) continue;
      checkFlange(parts, boxes, poses, joint.child, joint.parent, joint.id);
      checkFlange(parts, boxes, poses, joint.parent, joint.child, joint.id);
    }
  }

  function checkFlange(parts:Map<String, Part>,
      boxes:Map<String, PartBox>,
      poses:Map<String, AssemblyFrame>,
      flanged:String,
      host:String,
      mate:String):Void {
    var face:Null<MountingFace> = flat.member(flanged).mountingFace();
    if (face == null) return;
    var pose = AssemblyFrames.compose(need(poses, flanged), face.pose);
    var owned:Array<Part> = [];
    try {
      var localTool = face.hostTool(FLANGE_PROBE);
      owned.push(localTool);
      var tool = PosedParts.moved(localTool, pose);
      owned.push(tool);
      final faceWidth = face.width, faceHeight = face.height;
      var slab = machinekit.component.PartRecordings.evaluate(b -> b.block(faceWidth, faceHeight, FLANGE_PROBE));
      owned.push(slab);
      var seat = machinekit.component.PartRecordings.evaluate(b -> b.placeFrame(b.block(faceWidth, faceHeight,
        FLANGE_PROBE), pose));
      owned.push(seat);
      var hostPart = need(parts, host), hostBox = need(boxes, host);
      var cut = PosedParts.commonVolume(hostPart, hostBox, tool, PosedParts.boxOf(tool));
      var under = PosedParts.commonVolume(hostPart, hostBox, seat, PosedParts.boxOf(seat));
      // The tools start ahead of the flange face; only their part inside the probed layer takes host material away.
      var available = slab.volume() - PosedParts.commonVolume(slab, PosedParts.boxOf(slab), localTool,
        PosedParts.boxOf(localTool));
      // A host with no material at the flange at all is some other mate of this part (a motor on a mount, a ring on a support).
      if (cut <= overlapLimit && under <= overlapLimit) {
        closeList(owned);
        return;
      }
      if (cut > overlapLimit) diagnostics.error("integrity.mount.cutout",
        mate,
        '$flanged is bolted to $host, which has ${round(cut)} mm³ of material in the pilot and bolt holes the flange needs '
        + "(the host is not cut for it)");
      else if (under < FLANGE_SEAT_SHARE * available) diagnostics.error("integrity.mount.seat",
        mate,
        '$flanged is bolted to $host, which supplies ${round(under)} of the ${round(available)} mm³ under the flange face');
    } catch (error:Exception) {
      closeList(owned);
      throw error;
    }
    closeList(owned);
  }

  // ---- fasteners -----------------------------------------------------------------------------------------------------

  /**
	 * The envelope of every derived fastener (`FastenedJoint.volumes`), carried to the receiving face's pose, against the
	 * members: the holes must be free of material, heads and nuts must have room, and a driver must reach them.
	 */
  function checkFasteners(parts:Map<String, Part>, boxes:Map<String, PartBox>, poses:Map<String, AssemblyFrame>):Void {
    var derivation = assembly.derivedFasteners();
    if (derivation == null) return;
    var group = JointFasteners.rigidGroups(assembly);
    // A part cannot be installed after the joint it is a member of: it is part of what the screw clamps or threads into.
    for (joint in derivation.joints) for (rule in fittedBefore) for (member in [
      joint.clampedMember,
      joint.receivingMember
    ]) {
      if (rule.faces != null && rule.faces.indexOf(joint.clampedFace) < 0
        && rule.faces.indexOf(joint.receivingFace) < 0) continue;
      var matches = rule.member.endsWith("/") ? member.startsWith(rule.member) : member
        == rule.member;
      if (matches && (rule.fastened.indexOf(joint.clampedMember) >= 0
        || rule.fastened.indexOf(joint.receivingMember) >= 0)) diagnostics.error("fasteners.order",
        joint.id,
        '${joint.id}: $member is a member of the joint but is declared installed after its fasteners are fitted');
    }
    var faces = new Map<String, machinekit.component.BoltedFace>();
    var edgeEntries:Array<{
      joint:JointFasteners.FastenedJoint,
      receivingFace:machinekit.component.BoltedFace,
      receivingFrame:AssemblyFrame,
      clampedPart:machinekit.component.MachineComponent,
      receivingPart:machinekit.component.MachineComponent
    }> = [];
    var batchShapes:Array<cadkit.Shape> = [];
    var partSlot = new Map<String, Int>();
    var toolsOwned:Array<Part> = [];
    var pairIndices:Array<Int> = [];
    var checks:Array<{
      joint:JointFasteners.FastenedJoint, volume:JointFasteners.FastenerVolume, px:Float, py:Float, id:String
    }> = [];
    defer for (t in toolsOwned) t.close();
    for (joint in derivation.joints) {
      var key = joint.receivingMember + "#" + joint.receivingFace;
      if (!faces.exists(key)) for (face in flat.member(joint.receivingMember).fasteningFaces()) if (face.id
        == joint.receivingFace)
        faces.set(key, face);
      var face = faces.get(key);
      if (face == null) throw 'Assembly integrity lost the face "$key" of joint ${joint.id}';
      var frame = AssemblyFrames.compose(need(poses, joint.receivingMember), face.frame);
      edgeEntries.push({
        joint: joint,
        receivingFace: face,
        receivingFrame: frame,
        clampedPart: flat.member(joint.clampedMember),
        receivingPart: flat.member(joint.receivingMember)
      });
      for (volume in joint.volumes) {
        var radius = volume.diameter / 2;
        var lo = Math.min(volume.from, volume.to), hi = Math.max(volume.from, volume.to);
        var height = hi - lo;
        var rawCyl = cadkit.Shape.cylinder(radius, height);
        var baseCyl = rawCyl.withoutNames();
        rawCyl.close();
        baseCyl.key = null;
        defer baseCyl.close();
        for (point in joint.hostHoles) {
          var box = PosedParts.carried(new PartBox(point.x - radius, point.y - radius, lo,
            point.x + radius, point.y + radius, hi), frame);
          var toolIdx = -1;
          for (id => part in parts) {
            if (volume.access && (group.get(id) != group.get(joint.clampedMember) || removable.exists(id)
              || installedLater(id, joint))) continue;
            var otherBox = need(boxes, id);
            if (PosedParts.apart(otherBox, box)) continue;
            if (toolIdx < 0) {
              var localShape = baseCyl.translate(new Vector(point.x, point.y, lo).native());
              localShape.key = null;
              var localPart = new Part(localShape);
              var tool = PosedParts.moved(localPart, frame);
              localPart.close();
              toolsOwned.push(tool);
              toolIdx = batchShapes.length;
              batchShapes.push(tool.shape);
            }
            var pIdx = partSlot.get(id);
            if (pIdx == null) {
              pIdx = batchShapes.length;
              partSlot.set(id, pIdx);
              batchShapes.push(part.shape);
            }
            pairIndices.push(pIdx);
            pairIndices.push(toolIdx);
            checks.push({joint: joint, volume: volume, px: point.x, py: point.y, id: id});
          }
        }
      }
    }
    JointFasteners.checkAllEdgeSupport(edgeEntries, parts, diagnostics);
    var volumes = cadkit.Shape.commonVolumeBatch(batchShapes, pairIndices);
    var reported = new Map<String, Bool>();
    for (idx => c in checks) {
      var rKey = c.joint.id + "|" + c.volume.name + "|" + c.id;
      if (reported.exists(rKey)) continue;
      var shared = volumes[idx];
      if (shared <= overlapLimit) continue;
      reported.set(rKey, true);
      diagnostics.error(c.volume.code,
        c.joint.id,
        '${c.joint.id}: the ${c.joint.size} x ${Math.round(c.joint.length)} fastener\'s ${c.volume.name} '
        + (c.volume.access
        ? 'cannot be reached: ${c.id} stands in its ${Math.round(c.volume.to - c.volume.from)} mm access'
        : 'meets ${c.id}')
        + ' (${round(shared)} mm³ at (${round(c.px)}, ${round(c.py)}))');
    }
  }

  /** Whether member `id` is installed after the fasteners of `joint` are fitted (`IntegrityOptions.fittedBefore`). */
  function installedLater(id:String, joint:JointFasteners.FastenedJoint):Bool {
    for (rule in fittedBefore) {
      if (rule.faces != null && rule.faces.indexOf(joint.clampedFace) < 0
        && rule.faces.indexOf(joint.receivingFace) < 0) continue;
      var matches = rule.member.endsWith("/") ? id.startsWith(rule.member) : id
        == rule.member;
      if (matches && (rule.fastened.indexOf(joint.clampedMember) >= 0
        || rule.fastened.indexOf(joint.receivingMember) >= 0)) return true;
    }
    return false;
  }

  /** The dowel pins of the dowelled joints: their holes must be free of the other members' material (`fasteners.hole`). */
  function checkDowels(parts:Map<String, Part>, boxes:Map<String, PartBox>, poses:Map<String, AssemblyFrame>):Void {
    var derivation = assembly.derivedFasteners();
    if (derivation == null) return;
    for (joint in derivation.dowels) {
      var face:Null<machinekit.component.BoltedFace.PinnedFace> = null;
      for (candidate in flat.member(joint.memberB).pinnedFaces()) if (candidate.id == joint.faceB) face = candidate;
      if (face == null)
        throw 'Assembly integrity lost the pinned face "${joint.memberB}#${joint.faceB}" of joint ${joint.id}';
      var frame = AssemblyFrames.compose(need(poses, joint.memberB), face.frame);
      for (volume in joint.volumes) {
        var radius = volume.diameter / 2;
        var lo = Math.min(volume.from, volume.to), hi = Math.max(volume.from, volume.to);
        var rawCyl = cadkit.Shape.cylinder(radius, hi - lo);
        var baseCyl = rawCyl.withoutNames();
        rawCyl.close();
        baseCyl.key = null;
        defer baseCyl.close();
        for (point in joint.hostHoles) {
          var box = PosedParts.carried(new PartBox(point.x - radius, point.y - radius, lo,
            point.x + radius, point.y + radius, hi), frame);
          var tool:Null<Part> = null;
          defer if (tool != null) tool.close();
          for (id => part in parts) {
            // The two parts the pin joins hold it in their own holes (a catalogue foot's is reamed at assembly and not modelled).
            if (id == joint.memberA || id == joint.memberB) continue;
            var otherBox = need(boxes, id);
            if (PosedParts.apart(otherBox, box)) continue;
            if (tool == null) {
              var localShape = baseCyl.translate(new Vector(point.x, point.y, lo).native());
              localShape.key = null;
              var localPart = new Part(localShape);
              tool = PosedParts.moved(localPart, frame);
              localPart.close();
            }
            var shared = PosedParts.commonVolume(part, otherBox, tool, box);
            if (shared <= overlapLimit) continue;
            diagnostics.error(volume.code,
              joint.id,
              '${joint.id}: the ${joint.diameter} x ${Math.round(joint.length)} dowel pin\'s ${volume.name} meets $id (${round(shared)} mm³ at (${round(point.x)}, ${round(point.y)}))');
          }
        }
      }
    }
  }

  static function closeList(parts:Array<Part>):Void for (part in parts) part.close();

  // ---- drive consistency -------------------------------------------------------------------------------------------

  function checkDrives(state:AssemblyState, rest:Map<String, Float>):Void {
    if (definition.couplings == null) return;
    var bySource = new Map<String, AssemblyJointCoupling>();
    for (coupling in definition.couplings) bySource.set(coupling.id, coupling);
    var drivenBy = new Map<String, String>();
    for (coupling in definition.couplings) drivenBy.set(coupling.target, coupling.source);
    var limitsOf = new Map<String, AssemblyJointLimits>();
    for (joint in definition.joints) limitsOf.set(joint.id, joint.limits);
    for (record in flat.transmissions) {
      var coupling = bySource.get(record.coupling);
      if (coupling == null) continue;
      var leader = coupling.source;
      for (_ in 0...definition.joints.length) {
        var up = drivenBy.get(leader);
        if (up == null) break;
        leader = up;
      }
      var at = rest.get(leader);
      if (at == null) continue;
      var limits = limitsOf.get(leader);
      var upper = limits == null ? null : limits.upper;
      var step = upper != null && at + DRIVE_STEP > upper ? -DRIVE_STEP : DRIVE_STEP;
      var leaderMove = {id: leader, from: at, step: step};
      switch record.source {
        case RackAndPinion(pinion, rack):
          if (rack != null) checkRack(state, rest, leaderMove, record.coupling, pinion, rack);
        case GearMesh(driver, driven):
          checkGears(state, rest, leaderMove, record.coupling, driver, driven);
        case LeadScrew(screw, nut):
          checkScrew(state, rest, leaderMove, record.coupling, screw, nut);
        case _:
      }
    }
  }

  /** World poses of `members` at rest and with the leader moved by its step. */
  function stepped(state:AssemblyState, rest:Map<String, Float>, leader:LeaderMove, members:Array<String>):{
    before:Array<AssemblyFrame>,
    after:Array<AssemblyFrame>
  } {
    for (id => value in rest) state.setJoint(id, value);
    state.forwardKinematics();
    var before = [for (id in members) state.worldPose(id)];
    state.setJoint(leader.id, leader.from + leader.step);
    state.forwardKinematics();
    var after = [for (id in members) state.worldPose(id)];
    for (id => value in rest) state.setJoint(id, value);
    state.forwardKinematics();
    return {before: before, after: after};
  }

  /**
	 * Where the material point at world `point` (at rest) of each of two members is after the step: how far apart the two
	 * copies end up, against how far the members moved. A pitch point is at rest on a fixed rack to first order, so the
	 * scale is the larger of the point's travel and each member's own origin's travel, which is first order in the step.
	 */
  static function slip(point:{x:Float, y:Float, z:Float},
      poses:{before:Array<AssemblyFrame>, after:Array<AssemblyFrame>}):{
        apart:Float,
        travel:Float
      } {
    var moved = [for (index in 0...2) {
      var local = AssemblyFrames.transformPoint(AssemblyFrames.inverse(poses.before[index]), point.x, point.y, point.z);
      AssemblyFrames.transformPoint(poses.after[index], local.x, local.y, local.z);
    }];
    var travel = Math.max(distance(moved[0], point), distance(moved[1], point));
    for (index in 0...2) {
      var before = poses.before[index], after = poses.after[index];
      travel = Math.max(travel,
        distance({x: before.x, y: before.y, z: before.z}, {x: after.x, y: after.y, z: after.z}));
    }
    return {apart: distance(moved[0], moved[1]), travel: travel};
  }

  static function distance(a:{x:Float,
    y:Float, z:Float}, b:{x:Float, y:Float, z:Float}):Float return Math.sqrt((a.x
    - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y) + (a.z - b.z) * (a.z - b.z));

  function gear(id:String):Null<SpurGear> {
    var member = flat.member(id);
    return (member is SpurGear) ? cast(member, SpurGear) : null;
  }

  function checkRack(state:AssemblyState,
      rest:Map<String, Float>,
      leader:LeaderMove,
      coupling:String,
      pinion:String,
      rack:String):Void {
    var wheel = flat.member(pinion), bar = flat.member(rack);
    if ((!(wheel is SpurGear) && !(wheel is machinekit.transmission.HelicalPinion))
      || (!(bar is Rack) && !(bar is machinekit.transmission.HelicalRack) && !(bar is machinekit.transmission.GearRack)
      && !(bar is machinekit.transmission.GearRackRun))) return;
    var radius = machinekit.transmission.RackGeometry.pinion(wheel).diameter / 2;
    var poses = stepped(state, rest, leader, [pinion, rack]);
    var wheelPose = poses.before[0], rackPose = poses.before[1];
    var centre = AssemblyFrames.transformPoint(wheelPose, 0, 0, 0);
    var axis = AssemblyFrames.transformVector(wheelPose, 0, 0, 1);
    var up = AssemblyFrames.transformVector(rackPose, 0, 1, 0),
      across = AssemblyFrames.transformVector(rackPose,
        1,
        0,
        0);
    // The pitch line is the rack's local y = 0; its teeth point along local +Y, its face runs along local +X.
    var height = (centre.x - rackPose.x) * up.x + (centre.y - rackPose.y) * up.y + (centre.z - rackPose.z) * up.z;
    if (Math.abs(height - radius) > contactTolerance
      || Math.abs(Math.abs(axis.x * across.x + axis.y * across.y + axis.z * across.z) - 1) > 1e-6)
      diagnostics.error("integrity.drive.mesh",
        coupling,
        '$pinion does not stand on $rack\'s pitch line: its centre is ${round(height)} mm '
        + 'above it, its pitch radius ${round(radius)} mm');
    var contact = {x: centre.x - radius * up.x, y: centre.y - radius * up.y, z: centre.z - radius * up.z};
    reportSlip(coupling, '$pinion on $rack', slip(contact, poses));
  }

  function checkGears(state:AssemblyState,
      rest:Map<String, Float>,
      leader:LeaderMove,
      coupling:String,
      driver:String,
      driven:String):Void {
    var a = gear(driver), b = gear(driven);
    if (a == null || b == null) return;
    var poses = stepped(state, rest, leader, [driver, driven]);
    var ca = AssemblyFrames.transformPoint(poses.before[0], 0, 0, 0),
      cb = AssemblyFrames.transformPoint(poses.before[1],
        0,
        0,
        0);
    var axis = AssemblyFrames.transformVector(poses.before[0], 0, 0, 1);
    var dx = cb.x - ca.x, dy = cb.y - ca.y, dz = cb.z - ca.z;
    var along = dx * axis.x + dy * axis.y + dz * axis.z;
    dx -= along * axis.x;
    dy -= along * axis.y;
    dz -= along * axis.z;
    var centres = Math.sqrt(dx * dx + dy * dy + dz * dz);
    if (Math.abs(centres - (a.pitchDiameter + b.pitchDiameter) / 2) > contactTolerance)
      diagnostics.error("integrity.drive.mesh",
        coupling,
        '$driver and $driven stand ${round(centres)} mm apart, their pitch radii sum to '
        + '${round((a.pitchDiameter + b.pitchDiameter) / 2)} mm');
    var r = a.pitchDiameter / 2 / centres;
    reportSlip(coupling, '$driver and $driven', slip({x: ca.x + r * dx, y: ca.y + r * dy, z: ca.z + r * dz}, poses));
  }

  function reportSlip(coupling:String, what:String, result:{apart:Float, travel:Float}):Void {
    if (!(result.travel > 0)) {
      diagnostics.error("integrity.drive.still", coupling, 'Moving the leader of $coupling does not move $what');
      return;
    }
    if (result.apart > DRIVE_SLIP * result.travel) diagnostics.error("integrity.drive.slip",
      coupling,
      'The coupling $coupling disagrees with its parts: $what part by '
      + '${round(result.apart / result.travel * 100)} % of their travel at the pitch point (a wrong sense or ratio)');
  }

  function checkScrew(state:AssemblyState,
      rest:Map<String, Float>,
      leader:LeaderMove,
      coupling:String,
      screw:String,
      nut:String):Void {
    var member = flat.member(screw);
    if (!(member is LeadScrew)) return;
    var thread = member.thread;
    var poses = stepped(state, rest, leader, [screw, nut]);
    // The nut in the screw's frame before and after: it must turn about the screw's +Z and travel along it as the
    // thread says.
    var before = AssemblyFrames.compose(AssemblyFrames.inverse(poses.before[0]), poses.before[1]);
    var after = AssemblyFrames.compose(AssemblyFrames.inverse(poses.after[0]), poses.after[1]);
    if (Math.sqrt(before.x * before.x + before.y * before.y) > contactTolerance)
      diagnostics.error("integrity.drive.mesh",
        coupling,
        '$nut is ${round(Math.sqrt(before.x * before.x + before.y * before.y))} mm off $screw\'s axis');
    var turn = AssemblyFrames.compose(after, AssemblyFrames.inverse(before));
    // The nut's turn relative to the screw, about the screw's +Z.
    var nutTurn = 2 * Math.atan2(turn.qz, turn.qw);
    if (nutTurn > Math.PI) nutTurn -= 2 * Math.PI;
    if (nutTurn < -Math.PI) nutTurn += 2 * Math.PI;
    var travel = after.z - before.z;
    // A screw turning by θ against its nut moves the nut by signedLead·θ/2π along +Z; the nut turning by -θ is the same.
    var expected = -thread.signedLead() * nutTurn / (2 * Math.PI);
    var scale = Math.max(Math.abs(travel), Math.abs(expected));
    if (!(scale > 0)) {
      diagnostics.error("integrity.drive.still",
        coupling,
        'Moving the leader of $coupling neither turns $screw nor moves $nut');
      return;
    }
    if (Math.abs(travel - expected) > DRIVE_SLIP * scale) diagnostics.error("integrity.drive.slip",
      coupling,
      'The coupling $coupling disagrees with $screw\'s thread: $nut travels ${round(travel)} mm '
      + 'for a turn that should move it ${round(expected)} mm (a wrong sense or lead)');
  }
}
