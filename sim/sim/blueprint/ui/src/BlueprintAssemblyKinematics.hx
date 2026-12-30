package materia.sim.blueprint.ui;

import app.core.project.AssemblyDocumentSurface;
import app.core.project.AssemblyDocumentSurface.JointEditHandle;
import app.core.project.AssemblyOccurrenceContributor.AssemblyOccurrenceContributors;
import app.core.project.AssemblySceneSurface;
import app.core.project.SceneAssemblyDrag;
import app.persistence.AssemblyDependencies;
import materia.cad.modeling.AssemblyDrag;
import materia.cad.modeling.AssemblyState;
import haxeon.ui.editing.EditHistory.EditOperation;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointLimits;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.CanonicalJson;
import materia.spatial.LengthUnit;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

/**
 * Assembly kinematics and drag preview over a session's `AssemblySessionRuntime`. Each call looks the runtime up, so
 * history entries and live drags follow the one the session holds now.
 */
class BlueprintAssemblyKinematics {
  public static function occurrenceProperties(session:AssemblyDocumentSurface,
      sceneId:String):Array<PropertyDescriptor> {
    final runtime = AssemblySessionRuntime.of(session);
    final occurrenceId = session.assemblyOccurrenceId(sceneId);
    final contributor = session.extensions.get(AssemblyOccurrenceContributors.KEY);
    final result:Array<PropertyDescriptor> = contributor == null ? [] : contributor.occurrenceProperties(occurrenceId);
    final definition = session.projectAssemblyDefinition;
    final centers = runtime.centers;
    if (definition == null || runtime.runtime == null || centers == null
      || occurrenceId == null) {
      return result;
    }
    final occurrence = definition.occurrences.find(item -> item.id == occurrenceId);
    if (occurrence == null) return result;
    final hasClosure = definition.joints.exists(joint -> joint.role == AssemblyJointRole.Closure);
    for (joint in definition.joints) {
      if (joint.role == AssemblyJointRole.Tree && (joint.parent == occurrenceId
        || joint.child == occurrenceId) && AssemblyDefinitionCodec.hasCoordinate(joint.type)) {
        if (hasClosure) result.push(assemblyDependentProperty(session, joint.id));
        result.push(assemblyJointProperty(session,
          joint.id,
          joint.type,
          joint.limits,
          joint.type == AssemblyJointType.Prismatic ? runtimeOf(session).unitMetres : 1.0));
      }
    }
    return result;
  }

  static function runtimeOf(session:AssemblyDocumentSurface):AssemblySessionRuntime
    return AssemblySessionRuntime.of(session);

  static function sceneOf(session:AssemblyDocumentSurface):AssemblySceneSurface
    return AssemblySessionRuntime.sceneOf(session);

  static function assemblyDependentProperty(session:AssemblyDocumentSurface, jointId:String):PropertyDescriptor {
    final options = PropertyDescriptorOptions {category = "Assembly", recordHistory = false};
    return PropertyDescriptor("assembly-dependent:" + jointId, "Solved by closures",
      PropertyType.Bool, () -> PropertyValue.Bool(runtimeOf(session).dependentJoints.exists(jointId)), (_,
      value) -> switch (value) {
        case PropertyValue.Bool(dependent):
          setAssemblyJointDependent(session, jointId, dependent);
        default:
          throw "Assembly dependent setting must be boolean";
      }, options);
  }

  static function assemblyJointProperty(session:AssemblyDocumentSurface,
      jointId:String,
      type:AssemblyJointType, limits:AssemblyJointLimits, factor:Float):PropertyDescriptor {
    final options = PropertyDescriptorOptions {category = "Assembly", unit = type == AssemblyJointType.Prismatic
      ? "m" : "rad", step = type == AssemblyJointType.Prismatic ? Math.max(0.0001, factor) : 0.01,
      minimum = limits.lower == null ? null : limits.lower * factor,
      maximum = limits.upper == null ? null : limits.upper * factor,
      readOnly = runtimeOf(session).dependentJoints.exists(jointId),
      recordHistory = false, validator = (_, value) -> switch (value) {
        case PropertyValue.Float(number) if (Math.isFinite(number)):
          null;
        case PropertyValue.Int(_):
          null;
        default:
          "Joint coordinate must be finite";
      }
    };
    return PropertyDescriptor("assembly-joint:" + jointId, jointId, PropertyType.Float, () -> {
      final state = runtimeOf(session).runtime;
      if (state == null) throw "Assembly state is no longer available";
      return PropertyValue.Float(state.joint(jointId) * factor);
    }, (_, value) -> {
      final number:Float = switch (value) {
        case PropertyValue.Float(next):
          next;
        case PropertyValue.Int(next):
          next;
        default:
          throw "Joint coordinate must be numeric";
      };
      setAssemblyJointCoordinate(session, jointId, number / factor);
    }, options);
  }

  /** Change a tree-joint coordinate as one undoable editor operation. */
  public static function setAssemblyJointCoordinate(session:AssemblyDocumentSurface,
      jointId:String, value:Float):Bool {
    final state = runtimeOf(session).runtime;
    if (state == null) throw "This project has no editable assembly state";
    if (runtimeOf(session).dependentJoints.exists(jointId))
      throw 'Joint "$jointId" is solved from assembly closures and cannot be driven directly';
    if (!Math.isFinite(value)) throw "Joint coordinate must be finite";
    final before = state.record();
    final after = evaluateAssemblyJointCoordinate(session, before, jointId, value);
    if (sameAssemblyState(before, after)) return false;
    return session.document.apply(EditOperation("Set joint " + jointId,
      () -> applyAssemblyStateRecord(session, after),
      () -> applyAssemblyStateRecord(session, before),
      null,
      null,
      null,
      256,
      false));
  }

  /** Persist the displayed pose only through this explicit, undoable design edit. */
  public static function saveCurrentPoseAsInitial(session:AssemblyDocumentSurface):Bool {
    final runtime = runtimeOf(session).runtime;
    if (runtime == null) throw "This project has no assembly pose";
    final before = runtimeOf(session).initialState;
    final after = runtime.record();
    if (before != null && sameAssemblyState(before, after)) return false;
    return session.document.apply(EditOperation("Save current pose as initial",
      () -> runtimeOf(session).initial = after,
      () -> runtimeOf(session).initial = before));
  }

  public static function initialJointCoordinate(session:AssemblyDocumentSurface,
      id:String, fallback:Float):Float {
    final state = runtimeOf(session).initialState;
    if (state != null) {
      for (joint in state.jointCoordinates) {
        if (joint.joint == id) return joint.value;
      }
    }
    return fallback;
  }

  public static function beginAssemblyJointEdit(session:AssemblyDocumentSurface, jointId:String):JointEditHandle {
    final state = runtimeOf(session).runtime;
    if (state == null) throw "This project has no editable assembly state";
    if (runtimeOf(session).dependentJoints.exists(jointId)) throw "This joint is solved by closures";
    final before = state.record();
    // Validate the coordinate and reject coupling targets before starting the gesture.
    evaluateAssemblyJointCoordinate(session, before, jointId, state.joint(jointId));
    return BlueprintJointEdit(session, jointId, before);
  }

  public static function previewJointEdit(session:AssemblyDocumentSurface,
      before:AssemblyStateRecord,
      jointId:String, value:Float):Void applyAssemblyStateRecord(session,
    evaluateAssemblyJointCoordinate(session, before, jointId, value));

  /**
   * Moves joints as a live device asks (a pendant's wheel): each jog adds its distance, in the joint's display units, to the joint's
   * position, held within its limits. Like dragging a joint it changes the shown pose only; nothing is recorded in the history.
   */
  public static function applyLiveJogs(session:AssemblyDocumentSurface,
      jogs:Array<materia.project.LiveDisplay.LiveJog>):Void {
    final runtime = runtimeOf(session).runtime;
    final definition = session.projectAssemblyDefinition;
    if (runtime == null || definition == null) return;
    for (jog in jogs) {
      var found:Null<KinematicJoint> = null;
      for (joint in definition.joints) {
        if (joint.id == jog.joint) found = joint;
      }
      if (found == null || found.role != Tree || runtimeOf(session).dependentJoints.exists(jog.joint)) continue;
      final factor = found.type == Prismatic ? session.assemblyUnitMetres() * 1000 : 180 / Math.PI;
      var next = runtime.joint(jog.joint) + jog.delta / factor;
      if (found.limits.lower != null) next = Math.max(next, found.limits.lower);
      if (found.limits.upper != null) next = Math.min(next, found.limits.upper);
      previewJointEdit(session, runtime.record(), jog.joint, next);
    }
  }

  /**
   * Shows the assembly with these joints (by id, in the assembly's units) set, without recording history: a mirror of a
   * machine somewhere else, which the editor follows rather than edits. Joints the assembly does not have are refused.
   */
  public static function previewAssemblyJoints(session:AssemblyDocumentSurface, values:Map<String, Float>):Void {
    final state = runtimeOf(session).runtime;
    final definition = session.projectAssemblyDefinition;
    if (state == null || definition == null) throw "This project has no assembly state to show";
    final candidate = AssemblyState(definition, state.record());
    for (id => entry in values) {
      final value = entry;
      if (!Math.isFinite(value)) throw 'Joint "$id" has no finite coordinate to show';
      candidate.setJoint(id, value);
    }
    applyAssemblyStateRecord(session, candidate.record());
  }

  /**
   * Starts an IK drag of an assembly occurrence (`project:<id>`) from a world point in metres: the
   * point follows the targets given to `update`, moving the joints above it and the dependent joints
   * (so closures stay closed). Returns null when nothing can move it.
   */
  public static function beginAssemblyDrag(session:AssemblyDocumentSurface,
      sceneId:String, worldPoint:Array<Float>):Null<SceneAssemblyDrag> {
    final state = runtimeOf(session).runtime;
    final definition = session.projectAssemblyDefinition;
    final occurrence = session.assemblyOccurrenceId(sceneId);
    if (state == null || definition == null || occurrence == null) return null;
    if (worldPoint == null || worldPoint.length != 3) throw "Assembly drag needs a world point";
    final unit = runtimeOf(session).unitMetres;
    final pose = state.worldPose(occurrence);
    final local = AssemblyFrames.transformPoint(AssemblyFrames.inverse(pose),
      worldPoint[0] / unit,
      worldPoint[1] / unit,
      worldPoint[2] / unit);
    final drag:Null<AssemblyDrag> = try AssemblyDrag(state,
      occurrence,
      null,
      assemblyDependentJointIds(session),
      false,
      Vec3(local.x, local.y, local.z)) catch (_:Exception) null;
    if (drag == null) return null;
    return JointAssemblyDrag(session, drag, state.record(), unit);
  }

  /** Whether the assembly is still the one seen now: false after any edit, undo, refresh or load. */
  public static function assemblyRevisionCheck(session:AssemblyDocumentSurface):() -> Bool {
    final loaded = session.generation;
    final revision = runtimeOf(session).revision;
    return () -> session.generation == loaded && runtimeOf(session).revision == revision;
  }

  /** Drops a drag's preview and shows the recorded configuration again, without recording history. */
  public static function discardAssemblyPreview(session:AssemblyDocumentSurface):Void {
    runtimeOf(session).dragPreview = null;
    final state = session.projectAssemblyState;
    if (state != null && runtimeOf(session).centers != null) applyAssemblyStateRecord(session, state);
  }

  /**
   * Shows a drag's preview, the configuration `record` with each occurrence at `poseOf(occurrence)`, without recording
   * history.
   */
  public static function previewAssemblyDrag(session:AssemblyDocumentSurface,
      record:AssemblyStateRecord,
      poseOf:(String) -> AssemblyFrame):Void {
    final definition = session.projectAssemblyDefinition;
    final centers = runtimeOf(session).centers;
    if (definition == null || centers == null) {
      throw "Assembly placement data is unavailable";
    }
    final transforms:Array<{id:String, x:Float, y:Float, z:Float, rotation:Array<Float>}> = [];
    for (occurrence in definition.occurrences) {
      final center = centers.get(occurrence.definition);
      if (center == null
        || center.length != 3) {
        throw 'Assembly component "${occurrence.definition}" has no local preview center';
      }
      final pose = poseOf(occurrence.id);
      final world = AssemblyFrames.transformPoint(pose, center[0], center[1], center[2]);
      transforms.push({
        id: session.assemblySceneId(occurrence.id),
        x: world.x * runtimeOf(session).unitMetres,
        y: world.y * runtimeOf(session).unitMetres,
        z: world.z * runtimeOf(session).unitMetres,
        rotation: [pose.qx, pose.qy, pose.qz, pose.qw]
      });
    }
    sceneOf(session).setAssemblyOccurrenceTransforms(transforms);
    runtimeOf(session).dragPreview = record;
  }

  public static function finishAssemblyDrag(session:AssemblyDocumentSurface,
      label:String,
      before:AssemblyStateRecord,
      after:Null<AssemblyStateRecord>):Bool {
    runtimeOf(session).dragPreview = null;
    if (after != null) after = springsReleased(session, after);
    if (after == null || sameAssemblyState(before, after)) {
      applyAssemblyStateRecord(session, before);
      return false;
    }
    final committedAfter = after;
    applyAssemblyStateRecord(session, committedAfter);
    session.document.record(EditOperation(label,
      () -> applyAssemblyStateRecord(session, committedAfter),
      () -> applyAssemblyStateRecord(session, before),
      null,
      null,
      null,
      256,
      false));
    return true;
  }

  /** `state` with each spring-loaded joint (a momentary button) back at its rest position. */
  static function springsReleased(session:AssemblyDocumentSurface, state:AssemblyStateRecord):AssemblyStateRecord {
    final definition = session.projectAssemblyDefinition;
    if (definition == null) return state;
    final rests:Map<String, Float> = [];
    for (joint in definition.joints) {
      if (joint.limits.rest != null) rests.set(joint.id, joint.limits.rest);
    }
    if (!rests.keys().hasNext()) return state;
    return {
      schemaVersion: state.schemaVersion,
      definition: state.definition,
      jointCoordinates: [for (c in state.jointCoordinates) rests.exists(c.joint) ? {
        joint: c.joint,
        value: rests.get(c.joint)
      } : c],
      rootPoses: state.rootPoses
    };
  }

  /** Select whether a tree coordinate is driven by the user or solved from loop closures. */
  public static function setAssemblyJointDependent(session:AssemblyDocumentSurface,
      jointId:String, dependent:Bool):Bool {
    if (session.projectAssemblyDefinition == null
      || runtimeOf(session).runtime == null) {
      throw "This project has no editable assembly definition";
    }
    final wasDependent = runtimeOf(session).dependentJoints.exists(jointId);
    if (wasDependent == dependent) return false;
    final beforeIds = assemblyDependentJointIds(session);
    final afterIds = beforeIds.copy();
    if (dependent) afterIds.push(jointId);
    else afterIds.remove(jointId);
    AssemblyDependencies.validate(session.projectAssemblyDefinition, afterIds);
    final label = dependent ? "Make joint " + jointId + " dependent" : "Make joint " + jointId + " driven";
    return session.document.apply(EditOperation(label,
      () -> applyAssemblyDependentJoints(session, afterIds),
      () -> applyAssemblyDependentJoints(session, beforeIds)));
  }

  static function evaluateAssemblyJointCoordinate(session:AssemblyDocumentSurface,
      stateRecord:AssemblyStateRecord,
      jointId:String, value:Float):AssemblyStateRecord {
    final definition = session.projectAssemblyDefinition;
    if (definition == null) throw "Assembly definition is unavailable";
    final candidate = runtimeOf(session).stateAt(definition, stateRecord);
    candidate.setJoint(jointId, value);
    return evaluateAssemblyConfigurationState(session, candidate, assemblyDependentJointIds(session));
  }

  static function evaluateAssemblyConfigurationState(session:AssemblyDocumentSurface,
      candidate:AssemblyState,
      dependentJointIds:Array<String>):AssemblyStateRecord {
    final definition = session.projectAssemblyDefinition;
    if (definition == null) throw "Assembly definition is unavailable";
    if (dependentJointIds.length > 0) {
      final result = candidate.solveClosures(dependentJointIds);
      if (!result.converged)
        throw 'Assembly closure solve ${result.status}: ${result.message}; unresolved: ${result.closureIds.join(", ")}';
    } else if (!assemblyClosuresSatisfied(candidate)) {
      throw "Joint edit breaks an assembly closure; mark dependent joints in the inspector to solve the linkage";
    }
    return candidate.record();
  }

  static function applyAssemblyDependentJoints(session:AssemblyDocumentSurface,
      dependentJointIds:Array<String>):Void {
    final definition = session.projectAssemblyDefinition;
    if (definition == null) throw "Assembly definition is unavailable";
    AssemblyDependencies.validate(definition, dependentJointIds);
    runtimeOf(session).dependentJoints.clear();
    for (id in dependentJointIds) runtimeOf(session).dependentJoints.set(id, true);
    sceneOf(session).refreshAssemblyProperties();
  }

  public static function applyAssemblyStateRecord(session:AssemblyDocumentSurface,
      stateRecord:AssemblyStateRecord):Void {
    final definition = session.projectAssemblyDefinition;
    final centers = runtimeOf(session).centers;
    if (definition == null || centers == null) {
      throw "Assembly placement data is unavailable";
    }
    final candidate = runtimeOf(session).stateAt(definition, stateRecord);
    final transforms:Array<{id:String, x:Float, y:Float, z:Float, rotation:Array<Float>}> = [];
    for (occurrence in definition.occurrences) {
      final center = centers.get(occurrence.definition);
      if (center == null
        || center.length != 3) {
        throw 'Assembly component "${occurrence.definition}" has no local preview center';
      }
      final pose = candidate.worldPose(occurrence.id);
      final world = AssemblyFrames.transformPoint(pose, center[0], center[1], center[2]);
      transforms.push({
        id: session.assemblySceneId(occurrence.id),
        x: world.x * runtimeOf(session).unitMetres,
        y: world.y * runtimeOf(session).unitMetres,
        z: world.z * runtimeOf(session).unitMetres,
        rotation: [pose.qx, pose.qy, pose.qz, pose.qw]
      });
    }
    final nextRecord = candidate.record();
    sceneOf(session).setAssemblyOccurrenceTransforms(transforms);
    runtimeOf(session).adoptShown(candidate, definition, nextRecord);
  }

  /** The dependent joints to save: null when they are what the definition derives, so later source changes apply. */
  public static function savedDependentJoints(session:AssemblyDocumentSurface):Null<Array<String>> {
    final runtime = runtimeOf(session).runtime;
    if (session.projectAssemblyDefinition == null || runtime == null) return null;
    final chosen = assemblyDependentJointIds(session);
    return chosen.join(",") == runtime.dependentJoints().join(",") ? null : chosen;
  }

  public static function assemblyDependentJointIds(session:AssemblyDocumentSurface):Array<String> {
    final result:Array<String> = [];
    final definition = session.projectAssemblyDefinition;
    if (definition == null) return result;
    for (joint in definition.joints) {
      if (runtimeOf(session).dependentJoints.exists(joint.id)) result.push(joint.id);
    }
    return result;
  }

  static function assemblyClosuresSatisfied(state:AssemblyState):Bool {
    final positionTolerance = 1e-6 / LengthUnit.metresPerUnit(state.definition.lengthUnit ?? "mm");
    final angularTolerance = 1e-5;
    final axisTolerance = 1 - Math.cos(angularTolerance);
    final rotationTolerance = 1 - Math.cos(angularTolerance * 0.5);
    for (residual in state.closureResiduals()) {
      if (residual.position > positionTolerance
        || residual.axis > axisTolerance || residual.rotation > rotationTolerance) {
        return false;
      }
    }
    return true;
  }

  static function sameAssemblyState(first:AssemblyStateRecord,
      second:AssemblyStateRecord):Bool return CanonicalJson.write(first) == CanonicalJson.write(second);
}

/**
 * Runtime joint-IK `SceneAssemblyDrag`: previews `AssemblyDrag` in the scene and commits as one
 * configuration edit. Dropped cleanly if the assembly changes underneath it.
 */
private class JointAssemblyDrag implements SceneAssemblyDrag {
  final unchanged:() -> Bool;
  var currentTarget:Array<Float>;
  var lastMessage = "Following";
  var onTarget = true;
  var moved = false;
  var finished = false;

  public function new(final session:AssemblyDocumentSurface, final drag:AssemblyDrag,
      final before:AssemblyStateRecord, final metresPerUnit:Float) {
    unchanged = BlueprintAssemblyKinematics.assemblyRevisionCheck(session);
    currentTarget = grabbedPoint();
  }

  function live():Bool {
    if (finished) return false;
    if (unchanged()) return true;
    finished = true;
    onTarget = false;
    lastMessage = "The assembly changed during the drag";
    BlueprintAssemblyKinematics.discardAssemblyPreview(session);
    return false;
  }

  public function update(x:Float, y:Float, z:Float):Void {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z) || !live()) return;
    currentTarget = [x, y, z];
    final result = drag.drag(AssemblyFrame(x / metresPerUnit, y / metresPerUnit, z / metresPerUnit, 0.0, 0.0, 0.0,
      1.0));
    onTarget = result.status == Following;
    lastMessage = result.message;
    moved = true;
    BlueprintAssemblyKinematics.previewAssemblyDrag(session, drag.commit(), drag.previewPose);
  }

  public function setFreeDetents(free:Bool):Void drag.snapToDetents = !free;

  public function grabbedPoint():Array<Float> {
    final pose = drag.grabbedPose();
    return [pose.x * metresPerUnit, pose.y * metresPerUnit, pose.z * metresPerUnit];
  }

  public function target():ReadonlyArray<Float> return currentTarget;

  public function following():Bool return onTarget;

  public function message():String return lastMessage;

  public function commit():Bool {
    if (!live()) return false;
    finished = true;
    return BlueprintAssemblyKinematics.finishAssemblyDrag(session, "Drag " + drag.occurrence, before,
      moved ? drag.commit() : null);
  }

  public function cancel():Void {
    if (!live()) return;
    finished = true;
    BlueprintAssemblyKinematics.finishAssemblyDrag(session, "Drag " + drag.occurrence, before, null);
  }
}

/** A live coordinate preview which records only the final position on release. */
private class BlueprintJointEdit implements JointEditHandle {
  final generation:Int;
  var finished = false;

  public function new(final session:AssemblyDocumentSurface, final joint:String, final before:AssemblyStateRecord) {
    generation = session.generation;
  }

  public function update(value:Float):Void {
    if (finished || session.generation != generation) return;
    BlueprintAssemblyKinematics.previewJointEdit(session, before, joint, value);
  }

  public function commit():Bool {
    if (finished) return false;
    finished = true;
    if (session.generation != generation) return false;
    return BlueprintAssemblyKinematics.finishAssemblyDrag(session, "Set joint " + joint, before,
      session.projectAssemblyState);
  }

  public function cancel():Void {
    if (finished) return;
    finished = true;
    if (session.generation == generation)
      BlueprintAssemblyKinematics.finishAssemblyDrag(session, "Set joint " + joint, before, null);
  }
}
