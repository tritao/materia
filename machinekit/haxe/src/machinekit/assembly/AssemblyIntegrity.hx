package machinekit.assembly;

import cadkit.modeling.AssemblyModel;
import cadkit.modeling.AssemblyState;
import cadkit.modeling.Part;
import machinekit.assembly.Diagnostics.Diagnostic;
import machinekit.assembly.PosedParts.PartBox;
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
@:allow(machinekit.assembly)
class AssemblyIntegrity {
  public static inline var CONTACT_TOLERANCE:Float = 0.05;
  public static inline var OVERLAP_LIMIT:Float = 1e-3;
  public static inline var MESH_OVERLAP_LIMIT:Float = 0.05;
  /** Default running gap between bodies that move relative to each other, mm. */
  public static inline var RUNNING_GAP:Float = 1.0;
  /** Default contact area for a fixed mate that carries other members, mm² (25 x 25). */
  public static inline var MIN_CONTACT_AREA:Float = 625.0;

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
  /** Pairs the model says mesh, keyed "a|b" both ways, with the volume each may share. */
  final interfaces = new Map<String, Float>();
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
    } else if (joint.role == AssemblyJointRole.Tree
      && ((flat.member(joint.parent) is machinekit.standard.ScrewFastener)
      || (flat.member(joint.child) is machinekit.standard.ScrewFastener))) {
      // A screw or bolt fixed to its part is threaded into it: the thread overlaps the hole's.
      allow(joint.parent, joint.child, Math.POSITIVE_INFINITY);
    }
    for (contact in options.processContacts ?? []) allow(contact.a, contact.b, Math.POSITIVE_INFINITY);
    for (member in flat.members) ids.push(member.id);
    for (body in AssemblyBodies.of(definition)) for (id in body.occurrences) bodyOf.set(id, body.id);
    for (joint in definition.joints) if (joint.role == AssemblyJointRole.Tree
      && (joint.type == AssemblyJointType.Continuous || joint.type == AssemblyJointType.Revolute)) {
      var body = bodyOf.get(joint.child), parent = bodyOf.get(joint.parent);
      if (body == null || parent == null) continue;
      if (!turning.exists(body)) turning.set(body, new Map());
      turning.get(body).set(parent, true);
    }
    for (record in flat.transmissions) switch record.source {
      case LeadScrew(screw, nut):
        allow(screw, nut, Math.POSITIVE_INFINITY);
      case GearMesh(driver, driven):
        allow(driver, driven, meshOverlapLimit);
      case RackAndPinion(pinion, rack):
        if (rack != null) allow(pinion, rack, meshOverlapLimit);
      case TimingBelt(belt, pulley) | BeltIdler(belt, pulley):
        allow(belt, pulley, Math.POSITIVE_INFINITY);
      case BeltReduction(belt, driver, driven):
        allow(belt, driver, Math.POSITIVE_INFINITY);
        allow(belt, driven, Math.POSITIVE_INFINITY);
      case RollerChain(chain, sprocket):
        if (chain != null) allow(chain, sprocket, Math.POSITIVE_INFINITY);
    }
    for (path in flat.beltPaths) if (path.clamp != null) allow(path.belt,
      path.clamp.instanceId, Math.POSITIVE_INFINITY);
  }

  function allow(a:String, b:String, volume:Float):Void {
    interfaces.set(a + "|" + b, volume);
    interfaces.set(b + "|" + a, volume);
  }

  function allowed(a:String, b:String):Float {
    var volume = interfaces.get(a + "|" + b);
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
      AssemblyIntegrityGeometry.checkSupport(this, parts.parts, parts.boxes);
      if (minContactArea != null) AssemblyIntegrityGeometry.checkContactAreas(this, parts.parts, parts.boxes);
      if (flangeCutouts) AssemblyIntegrityGeometry.checkFlangeCutouts(this, parts.parts, parts.boxes, restPoses);
      if (fastenerFit) {
        AssemblyIntegrityFasteners.checkFasteners(this, parts.parts, parts.boxes, restPoses);
        AssemblyIntegrityFasteners.checkDowels(this, parts.parts, parts.boxes, restPoses);
      }
      AssemblyIntegrityGeometry.checkInterference(this, parts.parts, parts.boxes, null);
      AssemblyIntegrityGeometry.checkIsolation(this, parts.parts, parts.boxes);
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
      try AssemblyIntegrityGeometry.checkInterference(this,
        posedNow.parts,
        posedNow.boxes,
        {moved: moved, sample: sample, reported: reported}) catch (error:Exception) {
        closeAll(posedNow.parts);
        throw error;
      }
      closeAll(posedNow.parts);
    }
    for (id => value in rest) state.setJoint(id, value);
    state.forwardKinematics();
    ServiceChecks.run(assembly, flat, state, posed, diagnostics, overlapLimit, runningGap, rest, allowed,
      serviceProcedures);
    AssemblyIntegrityDrives.checkDrives(this, state, rest);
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
      AssemblyIntegrityFasteners.checkFasteners(this, parts.parts, parts.boxes, restPoses);
      AssemblyIntegrityFasteners.checkDowels(this, parts.parts, parts.boxes, restPoses);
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

  static function closeList(parts:Array<Part>):Void for (part in parts) part.close();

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

  function touching(parts:Map<String, Part>, boxes:Map<String, PartBox>, a:String, b:String):Float {
    if (PosedParts.apart(need(boxes, a), need(boxes, b), contactTolerance)) return Math.POSITIVE_INFINITY;
    return need(parts, a).distance(need(parts, b));
  }

  static function describe(sample:Map<String, Float>):String {
    var entries = [for (key => value in sample) '$key = ${round(value)}'];
    std.Comparison.sort(entries);
    return entries.join(", ");
  }

  static function round(value:Float):Float return Math.round(value * 1000) / 1000;
}
