package materia.machine.assembly;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.Diagnostics.Diagnostic;
import materia.machine.design.DesignRequirement;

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
  /** Joint states the sweep posed, the rest state included. */
  public final statesChecked:Int;

  public function new(public final diagnostics:Diagnostics, statesChecked:Int) {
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
  public static inline final CONTACT_TOLERANCE:Float = 0.05;
  public static inline final OVERLAP_LIMIT:Float = 1e-3;
  public static inline final MESH_OVERLAP_LIMIT:Float = 0.05;
  /** Default running gap between bodies that move relative to each other, mm. */
  public static inline final RUNNING_GAP:Float = 1.0;
  /** Default contact area for a fixed mate that carries other members, mm² (25 x 25). */
  public static inline final MIN_CONTACT_AREA:Float = 625.0;
  /** How far the contact area probe pushes the child into its parent, mm. */

  public static function check(assembly:MachineAssembly, ?options:IntegrityOptions):IntegrityReport {
    final checker = AssemblyIntegrity(assembly, options ?? ({}:IntegrityOptions));
    var states = 0;
    PosedParts.scope(posed -> {
      states = checker.run(posed);
    });
    return IntegrityReport(checker.diagnostics, states);
  }

  /**
   * Only the fit of the derived fasteners (`IntegrityOptions.fasteners`), at the joints' initial values: the cheap check
   * for a machine whose other integrity checks are not run.
   */
  public static function fasteners(assembly:MachineAssembly, ?options:IntegrityOptions):IntegrityReport {
    final checker = AssemblyIntegrity(assembly, options ?? ({}:IntegrityOptions));
    PosedParts.scope(posed -> checker.runFasteners(posed));
    return IntegrityReport(checker.diagnostics, 1);
  }

  /**
   * Only the declared service removals and guarded channels (`ServiceChecks`), at the joints' initial values: the cheap check
   * for a machine whose other integrity checks are not run. Every finding is `integrity.service.<id>` or `integrity.drain.<id>`.
   */
  public static function service(assembly:MachineAssembly, ?options:IntegrityOptions):IntegrityReport {
    final checker = AssemblyIntegrity(assembly, options ?? ({}:IntegrityOptions));
    PosedParts.scope(posed -> checker.runService(posed));
    return IntegrityReport(checker.diagnostics, 1);
  }

  /**
   * The default sweep: every corner of the leader joints' travel when there are at most six leaders, and each leader at
   * its quarter points with the others at their initial values. A leader is a movable tree joint (prismatic or
   * revolute, with finite limits) that no coupling drives.
   */
  public static function sweepStates(definition:AssemblyDefinition):Array<Map<String, Float>> {
    final leaders = leaderJoints(definition);
    final states:Array<Map<String, Float>> = [];
    if (leaders.length <= 6) {
      for (corner in 0...1 << leaders.length) {
        final state = Map<String, Float>();
        for (index in 0...leaders.length) {
          state.set(leaders[index].id,
            ((corner >> index) & 1) == 0 ? leaders[index].lower : leaders[index].upper);
        }
        states.push(state);
      }
    }
    for (joint in leaders) {
      for (share in [0.25, 0.5, 0.75]) {
        final state = Map<String, Float>();
        state.set(joint.id, joint.lower + share * (joint.upper - joint.lower));
        states.push(state);
      }
    }
    return states;
  }

  /** The leader joints and their travel. */
  static function leaderJoints(definition:AssemblyDefinition):Array<{id:String, lower:Float, upper:Float}> {
    final driven = Map<String, Bool>();
    if (definition.couplings != null) {
      for (coupling in definition.couplings) driven.set(coupling.target, true);
    }
    final result:Array<{id:String, lower:Float, upper:Float}> = [];
    for (joint in definition.joints) {
      if (joint.role != AssemblyJointRole.Tree || driven.exists(joint.id) || joint.passive == true) continue;
      if (joint.type != AssemblyJointType.Prismatic && joint.type != AssemblyJointType.Revolute) continue;
      final limits = joint.limits;
      if (limits == null) continue;
      final lower = limits.lower, upper = limits.upper;
      if (lower == null || upper == null || !Math.isFinite(lower) || !Math.isFinite(upper)) continue;
      result.push({id: joint.id, lower: lower, upper: upper});
    }
    return result;
  }

  final geometry:AssemblyIntegrityGeometry;
  final requestedStates:Null<Array<Map<String, Float>>>;
  final initialState:Null<Map<String, Float>>;
  final serviceProcedures:Null<Array<String>>;
  final diagnostics = Diagnostics();

  function new(final assembly:MachineAssembly, options:IntegrityOptions) {
    geometry = AssemblyIntegrityGeometry(assembly, options, diagnostics);
    requestedStates = options.sweepStates;
    initialState = options.initialState;
    final procedures = options.serviceProcedures;
    serviceProcedures = procedures?.copy();
  }

  function run(posed:PosedParts):Int {
    final model = AssemblyModel("mm");
    assembly.addTo(model, "");
    final state = AssemblyState(model.definition("integrity"));
    if (initialState != null) {
      for (id => value in initialState) state.setJoint(id, value);
    }
    state.forwardKinematics();
    // The driving joints at rest: movable tree joints no coupling drives (the state solves the others from them).
    final coupled = Map<String, Bool>();
    if (geometry.definition.couplings != null) {
      for (coupling in geometry.definition.couplings) coupled.set(coupling.target, true);
    }
    final rest = Map<String, Float>();
    for (joint in geometry.definition.joints) {
      if (joint.role == AssemblyJointRole.Tree
        && joint.type != AssemblyJointType.Fixed && joint.passive != true && !coupled.exists(joint.id)) {
        rest.set(joint.id,
          state.joint(joint.id));
      }
    }
    final restPoses = Map<String, AssemblyFrame>();
    for (id in geometry.ids) restPoses.set(id, state.worldPose(id));

    final parts = geometry.poseAll(posed, state);
    try {
      geometry.checkSupport(parts.parts, parts.boxes);
      if (geometry.minContactArea != null) geometry.checkContactAreas(parts.parts, parts.boxes);
      if (geometry.flangeCutouts) geometry.checkFlangeCutouts(parts.parts, parts.boxes, restPoses);
      if (geometry.fastenerFit) {
        geometry.checkFasteners(parts.parts, parts.boxes, restPoses);
        geometry.checkDowels(parts.parts, parts.boxes, restPoses);
      }
      geometry.checkInterference(parts.parts, parts.boxes, null);
      geometry.checkIsolation(parts.parts, parts.boxes);
    } catch (error:Exception) {
      AssemblyIntegrityGeometry.closeAll(parts.parts);
      throw error;
    }
    AssemblyIntegrityGeometry.closeAll(parts.parts);

    final states = requestedStates ?? sweepStates(geometry.definition);
    final motion = AssemblyIntegrityMotion(geometry);
    motion.checkSweep(posed, state, states, rest, restPoses);
    for (id => value in rest) state.setJoint(id, value);
    state.forwardKinematics();
    ServiceChecks.run({
      flat: geometry.flat,
      state: state,
      posed: posed,
      diagnostics: diagnostics,
      overlapLimit: geometry.overlapLimit,
      runningGap: geometry.runningGap,
      rest: rest,
      allowed: geometry.allowed
    }, serviceProcedures);
    motion.checkDrives(state, rest);
    return states.length + 1;
  }

  function runService(posed:PosedParts):Void {
    final model = AssemblyModel("mm");
    assembly.addTo(model, "");
    final state = AssemblyState(model.definition("integrity"));
    if (initialState != null) {
      for (id => value in initialState) state.setJoint(id, value);
    }
    state.forwardKinematics();
    ServiceChecks.run({
      flat: geometry.flat,
      state: state,
      posed: posed,
      diagnostics: diagnostics,
      overlapLimit: geometry.overlapLimit,
      runningGap: geometry.runningGap,
      rest: Map<String, Float>(),
      allowed: geometry.allowed
    }, serviceProcedures);
  }

  function runFasteners(posed:PosedParts):Void {
    final model = AssemblyModel("mm");
    assembly.addTo(model, "");
    final state = AssemblyState(model.definition("integrity"));
    if (initialState != null) {
      for (id => value in initialState) state.setJoint(id, value);
    }
    state.forwardKinematics();
    final restPoses = Map<String, AssemblyFrame>();
    for (id in geometry.ids) restPoses.set(id, state.worldPose(id));
    final parts = geometry.poseAll(posed, state);
    try {
      geometry.checkFasteners(parts.parts, parts.boxes, restPoses);
      geometry.checkDowels(parts.parts, parts.boxes, restPoses);
    } catch (error:Exception) {
      AssemblyIntegrityGeometry.closeAll(parts.parts);
      throw error;
    }
    AssemblyIntegrityGeometry.closeAll(parts.parts);
  }
}
