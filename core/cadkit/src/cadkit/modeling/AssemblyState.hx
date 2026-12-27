package cadkit.modeling;

import cadkit.modeling.AssemblyLoopSolver.AssemblyLoopSolveOptions;
import cadkit.modeling.AssemblyLoopSolver.AssemblyLoopSolveResult;
import kinematicskit.KinematicSnapshot;
import kinematicskit.KinematicState;
import materia.assembly.AssemblyCodec;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinition.AssemblyJointCoordinate;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyRootPose;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import spatialkit.LengthUnit;

typedef AssemblyClosureResidual = {
  var joint:String;
  var position:Float;
  var axis:Float;
  var rotation:Float;
}

/** Mutable configuration and derived world poses for an immutable assembly definition. */
class AssemblyState {
  public final definition:AssemblyDefinition;
  public final model:CompiledAssembly;
  final coordinates:Map<String, Float> = [];
  final rootPoses:Map<String, AssemblyFrame> = [];
  final occurrences:Map<String, AssemblyComponentOccurrence>;
  final components:Map<String, AssemblyComponentDefinition>;
  final joints:Map<String, KinematicJoint>;
  final poses:Map<String, AssemblyFrame> = [];
  final kinematics:AssemblyKinematics;
  final kinematicState:KinematicState;
  final snapshot:KinematicSnapshot;
  var dirty:Bool = true;

  /** Existing callers retain snapshot ownership. Reuse a published model through fromModel. */
  public function new(definition:AssemblyDefinition, ?state:AssemblyStateRecord, ?sharedModel:CompiledAssembly) {
    if (sharedModel != null
      && sharedModel.definition != definition) {
      throw "Assembly model does not match its definition";
    }
    if (state != null) state = AssemblyDefinitionFlattener.flattenState(definition, state);
    model = sharedModel ?? CompiledAssembly.snapshot(definition);
    this.definition = model.definition;
    occurrences = model.occurrences;
    components = model.components;
    joints = model.joints;
    for (joint in this.definition.joints) {
      if (joint.role == AssemblyJointRole.Tree
        && AssemblyDefinitionCodec.hasCoordinate(joint.type)) {
        coordinates.set(joint.id,
          joint.defaultValue);
      }
    }
    kinematics = model.kinematics;
    kinematicState = KinematicState(kinematics.model);
    snapshot = KinematicSnapshot(kinematics.model);
    if (state != null) {
      model.validateState(state);
      for (coordinate in state.jointCoordinates) coordinates.set(coordinate.joint, coordinate.value);
      for (root in state.rootPoses) rootPoses.set(root.occurrence, root.pose);
    }
  }

  /** Shares immutable topology and compiled kinematics; owns all mutable configuration and evaluated poses. */
  public static function fromModel(model:CompiledAssembly,
      ?state:AssemblyStateRecord):AssemblyState return AssemblyState(model.definition,
    state,
    model);

  var orderedTargets:Null<Array<String>> = null;

  public function setJoint(id:String, value:Float):Void {
    final joint = joints.get(id);
    if (joint == null || joint.role != AssemblyJointRole.Tree
      || !AssemblyDefinitionCodec.hasCoordinate(joint.type)) {
      throw 'Joint "$id" is not a driving tree joint';
    }
    if (!Math.isFinite(value) || (joint.limits.lower != null && value < joint.limits.lower) || (joint.limits.upper
      != null && value > joint.limits.upper)) {
      throw 'Joint "$id" coordinate is outside its limits';
    }
    final couplings = definition.couplings ?? [];
    for (coupling in couplings) {
      if (coupling.target
        == id) {
        throw 'Joint "$id" is driven by coupled joint "${coupling.source}"';
      }
    }
    final updates = Map<String, Float>();
    updates.set(id, value);
    // A target is the sum of its terms, so recompute each one a changed joint reaches, sources first.
    final changed = Map<String, Bool>();
    changed.set(id, true);
    for (target in couplingOrder()) {
      var reached = false;
      var sum = 0.0;
      for (coupling in couplings) {
        if (coupling.target == target) {
          if (changed.exists(coupling.source)) reached = true;
          final updated = updates.get(coupling.source);
          final stored = coordinates.get(coupling.source);
          var source = 0.0;
          if (updated != null) source = updated;
          else if (stored != null) source = stored;
          sum += source * coupling.ratio + coupling.offset;
        }
      }
      if (!reached) continue;
      final follower = joints.get(target);
      if (follower == null || !Math.isFinite(sum)
        || (follower.limits.lower != null && sum < follower.limits.lower) || (follower.limits.upper != null
        && sum > follower.limits.upper)) {
        throw 'Coupled joint "$target" coordinate is outside its limits';
      }
      updates.set(target, sum);
      changed.set(target, true);
    }
    for (jointId => updated in updates) {
      if (updated != null) coordinates.set(jointId, updated);
    }
    dirty = true;
  }

  /** Coupled joints with every source before the joints it feeds (the validated terms have no cycle). */
  function couplingOrder():Array<String> {
    final cached = orderedTargets;
    if (cached != null) return cached;
    final couplings = definition.couplings ?? [];
    final order:Array<String> = [];
    final placed = Map<String, Bool>();
    final targets = [for (coupling in couplings) coupling.target];
    function place(target:String):Void {
      if (placed.exists(target)) return;
      placed.set(target, true);
      for (coupling in couplings) {
        if (coupling.target == target
          && targets.contains(coupling.source)) {
          place(coupling.source);
        }
      }
      order.push(target);
    }
    for (target in targets) place(target);
    orderedTargets = order;
    return order;
  }

  public function joint(id:String):Float {
    final joint = joints.get(id);
    if (joint == null || joint.role != AssemblyJointRole.Tree
      || !AssemblyDefinitionCodec.hasCoordinate(joint.type)) {
      throw 'Joint "$id" is not a driving tree joint';
    }
    final value = coordinates.get(id);
    if (value == null) throw 'Missing coordinate for joint "$id"';
    return value;
  }

  public function setRootPose(id:String, pose:AssemblyFrame):Void {
    if (!AssemblyDefinitionCodec.rootOccurrences(definition).exists(id))
      throw 'Occurrence "$id" is not a kinematic root';
    AssemblyCodec.validateFrame(pose);
    rootPoses.set(id, pose);
    dirty = true;
  }

  /**
    Recomputes all occurrence poses from root placements and tree-joint
    coordinates. A coupled joint follows its source through the compiled
    coupling, so its pose never depends on a stale stored coordinate.
   */
  public function forwardKinematics():Void {
    poses.clear();
    syncKinematicState();
    snapshot.evaluate(kinematicState);
    dirty = false;
  }

  /** The compiled model and a copy of this configuration in its terms, for kinematics solvers. */
  @:allow(cadkit.modeling.AssemblyLoopSolver) @:allow(cadkit.modeling.AssemblyDrag) @:allow(SceneTreeHoverTests) function kinematicModel():AssemblyKinematics return kinematics;

  @:allow(cadkit.modeling.AssemblyLoopSolver) @:allow(cadkit.modeling.AssemblyDrag) @:allow(SceneTreeHoverTests) function kinematicSeed():KinematicState {
    syncKinematicState();
    return kinematicState.copy();
  }

  function syncKinematicState():Void {
    final model = kinematics.model;
    for (dof in 0...model.dofCount()) {
      final value = coordinates.get(model.dofId(dof));
      kinematicState.q[dof] = value ?? model.jointDefault[model.dofJoint[dof]];
    }
    for (id => value in rootPoses) {
      final pose = value;
      if (pose != null) kinematicState.setRootPose(kinematics.body(id), AssemblyFrames.toTransform(pose));
    }
  }

  public function worldPose(id:String):AssemblyFrame {
    if (!occurrences.exists(id)) throw 'Missing assembly occurrence "$id"';
    if (dirty) forwardKinematics();
    var pose = poses.get(id);
    if (pose == null) {
      pose = AssemblyFrames.fromTransform(snapshot.bodyPose(kinematics.body(id)));
      poses.set(id, pose);
    }
    return pose;
  }

  public function worldConnector(id:String, name:String):AssemblyFrame {
    final occurrence = occurrences.get(id);
    if (occurrence == null) throw 'Missing assembly occurrence "$id"';
    final component = components.get(occurrence.definition);
    if (component == null) throw 'Missing assembly component "${occurrence.definition}"';
    for (connector in component.connectors) {
      if (connector.name == name) {
        return AssemblyFrames.compose(worldPose(id),
          connector.frame);
      }
    }
    throw 'Missing assembly connector "$id/$name"';
  }

  /** Closure checks are diagnostic only; dependent coordinates need a loop solver. */
  public function closureResiduals():Array<AssemblyClosureResidual> {
    if (dirty) forwardKinematics();
    final result:Array<AssemblyClosureResidual> = [];
    for (joint in definition.joints) {
      if (joint.role == AssemblyJointRole.Closure) {
        final first = worldConnector(joint.parent, joint.parentConnector);
        final second = worldConnector(joint.child, joint.childConnector);
        final dx = second.x - first.x;
        final dy = second.y - first.y;
        final dz = second.z - first.z;
        final axisFirst = AssemblyFrames.transformVector(first, joint.axis.x, joint.axis.y, joint.axis.z);
        final axisSecond = AssemblyFrames.transformVector(second, joint.axis.x, joint.axis.y, joint.axis.z);
        var axisDot = Math.abs(axisFirst.x * axisSecond.x + axisFirst.y * axisSecond.y + axisFirst.z * axisSecond.z);
        var position:Float;
        final along = dx * axisFirst.x + dy * axisFirst.y + dz * axisFirst.z;
        if (joint.type == AssemblyJointType.Prismatic || joint.type == AssemblyJointType.Cylindrical) {
          final px = dx - along * axisFirst.x;
          final py = dy - along * axisFirst.y;
          final pz = dz - along * axisFirst.z;
          position = Math.sqrt(px * px + py * py + pz * pz);
        } else if (joint.type == AssemblyJointType.Planar) position = Math.abs(along);
        else position = Math.sqrt(dx * dx + dy * dy + dz * dz);
        // A spherical closure leaves orientation free.
        if (joint.type == AssemblyJointType.Spherical) axisDot = 1;
        var rotation = 0.0;
        if (joint.type == AssemblyJointType.Fixed || joint.type == AssemblyJointType.Prismatic) {
          final dot = first.qx * second.qx + first.qy * second.qy + first.qz * second.qz + first.qw * second.qw;
          rotation = 1 - Math.abs(dot);
        }
        result.push({joint: joint.id, position: position, axis: 1 - axisDot, rotation: rotation});
      }
    }
    return result;
  }

  /** Check closures using a one-micrometre default in the definition's length unit. */
  public function checkClosures():Void {
    for (residual in closureResiduals()) {
      final joint = joints.get(residual.joint);
      if (joint == null) throw 'Missing assembly joint "${residual.joint}"';
      var tolerance = joint.closureTolerance;
      if (tolerance == null) tolerance = 1e-6 / LengthUnit.metresPerUnit(definition.lengthUnit ?? "mm");
      if (residual.position > tolerance) throw 'Assembly joint "${residual.joint}" has separated connectors';
      if (joint.type == AssemblyJointType.Fixed || joint.type == AssemblyJointType.Prismatic) {
        if (residual.rotation > 1e-5) throw 'Assembly fixed joint "${residual.joint}" has misaligned frames';
      } else if (residual.axis > 1e-5) throw 'Assembly joint "${residual.joint}" has misaligned axes';
    }
  }

  /**
    Adjusts tree-joint coordinates until the assembly closures are satisfied: the named ones, or by default
    `dependentJoints()`.
   */
  public function solveClosures(?dependentJointIds:Array<String>,
      ?options:AssemblyLoopSolveOptions):AssemblyLoopSolveResult return AssemblyLoopSolver.solve(this,
    dependentJointIds ?? dependentJoints(),
    options);

  /**
    The coordinates closures depend on: every movable tree joint on the tree path between a closure's two
    occurrences that is neither driven nor a coupling target (a coupled joint follows its source). In
    definition order.
   */
  public function dependentJoints():Array<String> {
    final parentJoint = Map<String, KinematicJoint>();
    for (joint in definition.joints) {
      if (joint.role == AssemblyJointRole.Tree) parentJoint.set(joint.child, joint);
    }
    final coupled = Map<String, Bool>();
    if (definition.couplings != null) {
      for (coupling in definition.couplings) coupled.set(coupling.target, true);
    }
    final onLoop = Map<String, Bool>();
    for (closure in definition.joints) {
      if (closure.role == AssemblyJointRole.Closure) {
        // Occurrences from each end up to its root, then the joints below their lowest common ancestor.
        final fromParent = pathToRoot(closure.parent, parentJoint);
        final fromChild = pathToRoot(closure.child, parentJoint);
        final common = Map<String, Bool>();
        for (step in fromParent) common.set(step.occurrence, true);
        var meet:Null<String> = null;
        for (step in fromChild) {
          if (common.exists(step.occurrence)) {
            meet = step.occurrence;
            break;
          }
        }
        for (path in [fromParent, fromChild]) {
          for (step in path) {
            if (step.occurrence == meet) break;
            if (step.joint != null) onLoop.set(step.joint.id, true);
          }
        }
      }
    }
    return [for (joint in definition.joints) if (onLoop.exists(joint.id)
      && AssemblyDefinitionCodec.hasCoordinate(joint.type)
      && joint.driven != true && !coupled.exists(joint.id)) joint.id];
  }

  /** Each occurrence from `start` to its root, with the tree joint that attaches it to the next (null at the root). */
  static function pathToRoot(start:String, parentJoint:Map<String, KinematicJoint>):Array<{
    occurrence:String,
    joint:Null<KinematicJoint>
  }> {
    final path:Array<{occurrence:String, joint:Null<KinematicJoint>}> = [];
    var current:Null<String> = start;
    while (current != null) {
      final joint = parentJoint.get(current);
      path.push({occurrence: current, joint: joint});
      current = joint?.parent;
    }
    return path;
  }

  public function record():AssemblyStateRecord {
    final values:Array<AssemblyJointCoordinate> = [];
    for (joint in definition.joints) {
      if (joint.role == AssemblyJointRole.Tree
        && AssemblyDefinitionCodec.hasCoordinate(joint.type)) {
        final value = coordinates.get(joint.id);
        if (value == null) throw 'Missing coordinate for joint "${joint.id}"';
        values.push({joint: joint.id, value: value});
      }
    }
    final roots:Array<AssemblyRootPose> = [];
    for (occurrence in definition.occurrences) {
      final pose = rootPoses.get(occurrence.id);
      if (pose != null) {
        roots.push({
          occurrence: occurrence.id,
          pose: pose
        });
      }
    }
    final result:AssemblyStateRecord = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      definition: definition.id,
      jointCoordinates: values,
      rootPoses: roots
    };
    model.validateState(result);
    return result;
  }
}
