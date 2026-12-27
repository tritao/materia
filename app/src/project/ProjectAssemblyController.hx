package app.project;

import app.ui.EditorScene;
import bimkit.ui.BimInspectorDescriptors;
import cadkit.modeling.AssemblyDrag;
import cadkit.modeling.AssemblyMateDrag;
import cadkit.modeling.AssemblyState;
import cadkit.parametric.InstanceElement;
import haxeon.ui.editing.EditHistory.EditOperation;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinition.AssemblyJointLimits;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.presentation.AssemblyPresentation;
import materia.presentation.AssemblyPresentation.ExplodeOffset;
import materia.presentation.AssemblyPresentation.PresentationView;
import materia.presentation.AssemblyPresentation.Procedure;
import materia.project.CanonicalJson;
import projectkit.presentation.PresentationEdits;
import projectkit.presentation.PresentationEdits.AuthoredPresentation;
import projectkit.scene.PresentationCopies;
import spatialkit.LengthUnit;
import spatialkit.Vec3;

/** Optional runtime metadata when installing an assembly definition and state onto a session. */
typedef AssemblyRuntimeOptions = {
  ?dependentJointIds:Array<String>,
  ?faceDescriptors:Map<String, String>,
  ?mates:ProjectAssemblyMates,
  ?generated:AssemblyDefinition,
  ?mateProblem:String
}

/** Assembly kinematics, mates, drag preview, and presentation authoring for `ProjectDocumentSession`. */
class ProjectAssemblyController {
  public static function configureAssembly(session:ProjectDocumentSession, target:EditorScene,
      definition:Null<AssemblyDefinition>):Void {
    target.extrusionTargetProvider = session.extrusionTarget;
    if (definition == null) return;
    final ids:Array<String> = [];
    for (occurrence in definition.occurrences) ids.push(session.assemblySceneId(occurrence.id));
    target.configureAssemblyOccurrences(ids,
      id -> assemblyPropertiesForOccurrence(session, id),
      (id, point) -> beginAssemblyDrag(session, id, point));
  }

  public static function installAssemblyRuntime(session:ProjectDocumentSession,
      definition:Null<AssemblyDefinition>,
      state:Null<AssemblyState>,
      centers:Null<Map<String, Array<Float>>>,
      metresPerUnit:Float,
      ?options:AssemblyRuntimeOptions):Void {
    final dependentJointIds = options?.dependentJointIds;
    final faceDescriptors = options?.faceDescriptors;
    final mates = options?.mates;
    final generated = options?.generated;
    final mateProblem = options?.mateProblem;
    session.assemblyOccurrenceIds.clear();
    session.assemblyFaceDescriptors = faceDescriptors ?? Map();
    session.assemblyDefinitionRevision++;
    session.setAssemblyMates(mates ?? ProjectAssemblyMates.empty());
    session.generatedAssemblyDefinition = generated ?? definition;
    session.setAssemblyMateResult(null);
    session.setAssemblyMateProblem(mateProblem);
    session.assemblyRevision++;
    session.assemblyDependentJoints.clear();
    session.setProjectAssemblyDefinition(definition);
    session.assemblyRuntime = session.suspendedAssembly == null ? state : null;
    session.assemblyRuntimeDefinition = definition;
    session.assemblyLocalCentersByDefinition = centers;
    session.assemblyMetresPerUnit = metresPerUnit;
    if (definition == null || state == null) {
      session.setProjectAssemblyState(null);
      session.initialAssemblyState = null;
      return;
    }
    // Without a saved choice, the joints the definition's driven inputs leave dependent; a saved list overrides.
    final dependencies = dependentJointIds ?? state.dependentJoints();
    validateAssemblyDependentJoints(definition, dependencies);
    for (id in dependencies) session.assemblyDependentJoints.set(id, true);
    for (occurrence in definition.occurrences) {
      session.assemblyOccurrenceIds.set(session.assemblySceneId(occurrence.id),
        true);
    }
    session.setProjectAssemblyState(state.record());
    session.initialAssemblyState = state.record();
    if (session.assemblyMates.mates.length > 0 && session.assemblyMateProblem == null) {
      ProjectAssemblyMateController.layMates(session, state);
    }
    session.scene.refreshExtrusionMates();
  }

  public static function overlayDefinition(generated:Null<AssemblyDefinition>,
      overlay:ProjectAssemblyMates,
      descriptors:Null<Map<String, String>>):{
        definition:Null<AssemblyDefinition>,
        overlay:ProjectAssemblyMates,
        problem:Null<String>
      } return ProjectAssemblyMateController.overlayDefinition(generated, overlay, descriptors);

  public static function assemblyPropertiesForOccurrence(session:ProjectDocumentSession,
      sceneId:String):Array<PropertyDescriptor> {
    var result:Array<PropertyDescriptor> = [];
    final wholeFrame = session.extrusionFrameSettings();
    final recipe = session.recipeDocument;
    final occurrenceId = session.assemblyOccurrenceId(sceneId);
    if (wholeFrame != null) result = app.recipe.ExtrusionFrameEditing.properties(session);
    else if (recipe != null && occurrenceId != null) {
      for (element in recipe.allElements()) {
        final identity = element.property("machinekit.occurrence");
        if (!(element is InstanceElement) || identity == null || identity.value != occurrenceId) continue;
        result = result.concat(BimInspectorDescriptors.forInstanceInputs(element,
          (label, change, _) -> session.applyRecipeEdit(label, change)));
        break;
      }
    }
    final definition = session.projectAssemblyDefinition;
    final centers = session.assemblyLocalCentersByDefinition;
    if (definition == null || session.assemblyRuntime == null || centers == null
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
          joint.type == AssemblyJointType.Prismatic ? session.assemblyMetresPerUnit : 1.0));
      }
    }
    for (mate in session.assemblyMates.mates) {
      if (mate.first == occurrenceId || mate.second == occurrenceId) {
        result.push(ProjectAssemblyMateController.assemblyMateProperty(session, mate));
      }
    }
    return result;
  }

  static function assemblyDependentProperty(session:ProjectDocumentSession, jointId:String):PropertyDescriptor {
    final options = PropertyDescriptorOptions {category = "Assembly", recordHistory = false};
    return PropertyDescriptor("assembly-dependent:" + jointId, "Solved by closures",
      PropertyType.Bool, () -> PropertyValue.Bool(session.assemblyDependentJoints.exists(jointId)), (_,
      value) -> switch (value) {
        case PropertyValue.Bool(dependent):
          setAssemblyJointDependent(session, jointId, dependent);
        default:
          throw "Assembly dependent setting must be boolean";
      }, options);
  }

  static function assemblyJointProperty(session:ProjectDocumentSession,
      jointId:String,
      type:AssemblyJointType, limits:AssemblyJointLimits, factor:Float):PropertyDescriptor {
    final options = PropertyDescriptorOptions {category = "Assembly", unit = type == AssemblyJointType.Prismatic
      ? "m" : "rad", step = type == AssemblyJointType.Prismatic ? Math.max(0.0001, factor) : 0.01,
      minimum = limits.lower == null ? null : limits.lower * factor,
      maximum = limits.upper == null ? null : limits.upper * factor,
      readOnly = session.assemblyDependentJoints.exists(jointId),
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
      final state = session.assemblyRuntime;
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
  public static function setAssemblyJointCoordinate(session:ProjectDocumentSession,
      jointId:String, value:Float):Bool {
    final state = session.assemblyRuntime;
    if (state == null) throw "This project has no editable assembly state";
    if (session.assemblyDependentJoints.exists(jointId))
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
  public static function saveCurrentPoseAsInitial(session:ProjectDocumentSession):Bool {
    final runtime = session.assemblyRuntime;
    if (runtime == null) throw "This project has no assembly pose";
    final before = session.initialAssemblyState;
    final after = runtime.record();
    if (before != null && sameAssemblyState(before, after)) return false;
    return session.document.apply(EditOperation("Save current pose as initial",
      () -> session.initialAssemblyState = after,
      () -> session.initialAssemblyState = before));
  }

  public static function initialJointCoordinate(session:ProjectDocumentSession,
      id:String, fallback:Float):Float {
    final state = session.initialAssemblyState;
    if (state != null) {
      for (joint in state.jointCoordinates) {
        if (joint.joint == id) return joint.value;
      }
    }
    return fallback;
  }

  public static function beginAssemblyJointEdit(session:ProjectDocumentSession, jointId:String):ProjectJointEdit {
    final state = session.assemblyRuntime;
    if (state == null) throw "This project has no editable assembly state";
    if (session.assemblyDependentJoints.exists(jointId)) throw "This joint is solved by closures";
    final before = state.record();
    // Validate the coordinate and reject coupling targets before starting the gesture.
    evaluateAssemblyJointCoordinate(session, before, jointId, state.joint(jointId));
    return ProjectJointEdit(session, jointId, before);
  }

  public static function previewJointEdit(session:ProjectDocumentSession,
      before:AssemblyStateRecord,
      jointId:String, value:Float):Void applyAssemblyStateRecord(session,
    evaluateAssemblyJointCoordinate(session, before, jointId, value));

  /**
   * Moves joints as a live device asks (a pendant's wheel): each jog adds its distance, in the joint's display units, to the joint's
   * position, held within its limits. Like dragging a joint it changes the shown pose only; nothing is recorded in the history.
   */
  public static function applyLiveJogs(session:ProjectDocumentSession,
      jogs:Array<materia.project.LiveDisplay.LiveJog>):Void {
    final runtime = session.assemblyRuntime;
    final definition = session.projectAssemblyDefinition;
    if (runtime == null || definition == null) return;
    for (jog in jogs) {
      var found:Null<KinematicJoint> = null;
      for (joint in definition.joints) {
        if (joint.id == jog.joint) found = joint;
      }
      if (found == null || found.role != Tree || session.assemblyDependentJoints.exists(jog.joint)) continue;
      final factor = found.type == Prismatic ? session.assemblyUnitMetres() * 1000 : 180 / Math.PI;
      var next = runtime.joint(jog.joint) + jog.delta / factor;
      if (found.limits.lower != null) next = Math.max(next, found.limits.lower);
      if (found.limits.upper != null) next = Math.min(next, found.limits.upper);
      previewJointEdit(session, runtime.record(), jog.joint, next);
    }
  }

  /** A separate kinematic state for procedure display; the live runtime is never edited. */
  public static function presentationJointPoses(session:ProjectDocumentSession,
      overrides:Map<String, Float>):Map<String, AssemblyFrame> {
    final runtime = session.assemblyRuntime;
    if (runtime == null) throw "Procedure requires an assembly runtime";
    final display = AssemblyState.fromModel(runtime.model, runtime.record());
    for (id => value in overrides) display.setJoint(id, value);
    final poses = Map<String, AssemblyFrame>();
    for (part in display.definition.occurrences) poses.set(part.id, display.worldPose(part.id));
    return poses;
  }

  /** Authored procedures cannot claim planner evidence. Generated originals remain read-only. */
  public static function savePresentationProcedure(session:ProjectDocumentSession, procedure:Procedure):Void {
    final copied = PresentationCopies.procedure(procedure);
    final copy:Procedure = {
      id: copied.id,
      label: copied.label,
      kind: copied.kind,
      start: copied.start,
      steps: copied.steps,
      source: Authored
    };
    applyAuthoredPresentation(session, "Procedure authoring requires an assembly", "Save procedure " + copy.label,
      next -> {
        var found = false;
        for (index in 0...next.procedures.length) {
          if (next.procedures[index].id == copy.id) {
            next.procedures[index] = copy;
            found = true;
          }
        }
        if (!found) next.procedures.push(copy);
        return next;
      });
  }

  /** Replace an occurrence's generated offset with an undoable authored display offset. */
  public static function savePresentationOffset(session:ProjectDocumentSession, offset:ExplodeOffset):Void {
    final copied = PresentationCopies.explodeOffset(offset);
    final copy:ExplodeOffset = {
      select: copied.select,
      direction: copied.direction,
      distance: copied.distance,
      stage: copied.stage,
      source: Authored
    };
    applyAuthoredPresentation(session, "Offset authoring requires an assembly",
      "Edit explode offset " + copy.select.occurrence, next -> {
        final nextExplode = [
          for (item in next.explode)
            if (item.select.occurrence != copy.select.occurrence || item.select.subtree != copy.select.subtree) item
        ];
        nextExplode.push(copy);
        return {
          schemaVersion: next.schemaVersion,
          definition: next.definition,
          views: next.views,
          explode: nextExplode,
          procedures: next.procedures
        };
      });
  }

  /** Save or update an authored view as one undoable display-only edit. */
  public static function savePresentationView(session:ProjectDocumentSession, view:PresentationView):Void {
    final copy:PresentationView = PresentationCopies.view(view);
    copy.source = Authored;
    applyAuthoredPresentation(session, "View authoring requires a generated assembly",
      "Save presentation view " + copy.label, next -> {
        var found = false;
        for (index in 0...next.views.length) {
          if (next.views[index].id == copy.id) {
            next.views[index] = copy;
            found = true;
          }
        }
        if (!found) next.views.push(copy);
        return next;
      });
  }

  static function applyAuthoredPresentation(session:ProjectDocumentSession, missingMessage:String, label:String,
      update:(AuthoredPresentation) -> AuthoredPresentation):Void {
    final definition = session.projectAssemblyDefinition;
    if (definition == null) throw missingMessage;
    final prior = session.authoredPresentation;
    final cloned:AuthoredPresentation = prior == null ? PresentationEdits.empty(definition.id)
      : PresentationEdits.decode(PresentationEdits.encode(prior));
    final next = update(cloned);
    final merged = PresentationEdits.merge(definition, session.generatedPresentation, next);
    final previous = session.presentation;
    session.document.apply(EditOperation(label, () -> {
      session.authoredPresentation = next;
      session.setPresentation(merged);
    }, () -> {
      session.authoredPresentation = prior;
      session.setPresentation(previous);
    }));
  }

  /**
   * Shows the assembly with these joints (by id, in the assembly's units) set, without recording history: a mirror of a
   * machine somewhere else, which the editor follows rather than edits. Joints the assembly does not have are refused.
   */
  public static function previewAssemblyJoints(session:ProjectDocumentSession, values:Map<String, Float>):Void {
    final state = session.assemblyRuntime;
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
  public static function beginAssemblyDrag(session:ProjectDocumentSession,
      sceneId:String, worldPoint:Array<Float>):Null<SceneAssemblyDrag> {
    final state = session.assemblyRuntime;
    final definition = session.projectAssemblyDefinition;
    final occurrence = session.assemblyOccurrenceId(sceneId);
    if (state == null || definition == null || occurrence == null) return null;
    if (worldPoint == null || worldPoint.length != 3) throw "Assembly drag needs a world point";
    final unit = session.assemblyMetresPerUnit;
    final pose = state.worldPose(occurrence);
    final local = AssemblyFrames.transformPoint(AssemblyFrames.inverse(pose),
      worldPoint[0] / unit,
      worldPoint[1] / unit,
      worldPoint[2] / unit);
    // A part with mates moves as they allow (and holds them); otherwise its joints carry it.
    final mated = session.assemblyMates.mates.exists(mate -> mate.first == occurrence || mate.second == occurrence);
    if (mated) {
      // The runtime definition already has the mates overlay laid over it.
      final before = state.record();
      final mateDrag:Null<AssemblyMateDrag> = try AssemblyMateDrag(definition,
        before,
        occurrence,
        Vec3(local.x, local.y, local.z)) catch (_:Exception) null;
      if (mateDrag != null) return ProjectAssemblyDrag.mates(session, mateDrag, before, unit);
    }
    final drag:Null<AssemblyDrag> = try AssemblyDrag(state,
      occurrence,
      null,
      assemblyDependentJointIds(session),
      false,
      Vec3(local.x, local.y, local.z)) catch (_:Exception) null;
    if (drag == null) return null;
    return ProjectAssemblyDrag.joints(session, drag, state.record(), unit);
  }

  /** Whether the assembly is still the one seen now: false after any edit, undo, refresh or load. */
  public static function assemblyRevisionCheck(session:ProjectDocumentSession):() -> Bool {
    final loaded = session.generation;
    final revision = session.assemblyRevision;
    return () -> session.generation == loaded && session.assemblyRevision == revision;
  }

  /** Drops a drag's preview and shows the recorded configuration again, without recording history. */
  public static function discardAssemblyPreview(session:ProjectDocumentSession):Void {
    session.assemblyDragPreview = null;
    if (session.suspendedAssembly != null) return;
    final state = session.projectAssemblyState;
    if (state != null && session.assemblyLocalCentersByDefinition != null) applyAssemblyStateRecord(session, state);
  }

  /**
   * Shows a drag's preview, the configuration `record` with each occurrence at `poseOf(occurrence)`, without recording
   * history.
   */
  public static function previewAssemblyDrag(session:ProjectDocumentSession,
      record:AssemblyStateRecord,
      poseOf:(String) -> AssemblyFrame):Void {
    final definition = session.projectAssemblyDefinition;
    final centers = session.assemblyLocalCentersByDefinition;
    if (definition == null || centers == null
      || session.suspendedAssembly != null) {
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
        x: world.x * session.assemblyMetresPerUnit,
        y: world.y * session.assemblyMetresPerUnit,
        z: world.z * session.assemblyMetresPerUnit,
        rotation: [pose.qx, pose.qy, pose.qz, pose.qw]
      });
    }
    session.scene.setAssemblyOccurrenceTransforms(transforms);
    session.assemblyDragPreview = record;
  }

  public static function finishAssemblyDrag(session:ProjectDocumentSession,
      label:String,
      before:AssemblyStateRecord,
      after:Null<AssemblyStateRecord>):Bool {
    session.assemblyDragPreview = null;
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
  static function springsReleased(session:ProjectDocumentSession, state:AssemblyStateRecord):AssemblyStateRecord {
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
  public static function setAssemblyJointDependent(session:ProjectDocumentSession,
      jointId:String, dependent:Bool):Bool {
    if (session.projectAssemblyDefinition == null
      || session.assemblyRuntime == null) {
      throw "This project has no editable assembly definition";
    }
    final wasDependent = session.assemblyDependentJoints.exists(jointId);
    if (wasDependent == dependent) return false;
    final beforeIds = assemblyDependentJointIds(session);
    final afterIds = beforeIds.copy();
    if (dependent) afterIds.push(jointId);
    else afterIds.remove(jointId);
    validateAssemblyDependentJoints(session.projectAssemblyDefinition, afterIds);
    final label = dependent ? "Make joint " + jointId + " dependent" : "Make joint " + jointId + " driven";
    return session.document.apply(EditOperation(label,
      () -> applyAssemblyDependentJoints(session, afterIds),
      () -> applyAssemblyDependentJoints(session, beforeIds)));
  }

  /**
   * A configuration of the session's assembly at `record`, independent of the one shown. Coordinates change without
   * the topology, so it shares the shown configuration's compiled model while that is still `definition`'s.
   */
  public static function assemblyStateAt(session:ProjectDocumentSession,
      definition:AssemblyDefinition,
      record:Null<AssemblyStateRecord>):AssemblyState {
    final runtime = session.assemblyRuntime;
    return runtime == null || session.assemblyRuntimeDefinition != definition ? AssemblyState(definition,
      record) : AssemblyState.fromModel(runtime.model,
      record);
  }

  static function evaluateAssemblyJointCoordinate(session:ProjectDocumentSession,
      stateRecord:AssemblyStateRecord,
      jointId:String, value:Float):AssemblyStateRecord {
    final definition = session.projectAssemblyDefinition;
    if (definition == null) throw "Assembly definition is unavailable";
    final candidate = assemblyStateAt(session, definition, stateRecord);
    candidate.setJoint(jointId, value);
    return evaluateAssemblyConfigurationState(session, candidate, assemblyDependentJointIds(session));
  }

  static function evaluateAssemblyConfigurationState(session:ProjectDocumentSession,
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

  static function applyAssemblyDependentJoints(session:ProjectDocumentSession,
      dependentJointIds:Array<String>):Void {
    final definition = session.projectAssemblyDefinition;
    if (definition == null) throw "Assembly definition is unavailable";
    validateAssemblyDependentJoints(definition, dependentJointIds);
    session.assemblyDependentJoints.clear();
    for (id in dependentJointIds) session.assemblyDependentJoints.set(id, true);
    session.scene.refreshAssemblyProperties();
  }

  public static function applyAssemblyStateRecord(session:ProjectDocumentSession,
      stateRecord:AssemblyStateRecord):Void {
    final definition = session.projectAssemblyDefinition;
    final centers = session.assemblyLocalCentersByDefinition;
    if (definition == null || centers == null
      || session.suspendedAssembly != null) {
      throw "Assembly placement data is unavailable";
    }
    final candidate = assemblyStateAt(session, definition, stateRecord);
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
        x: world.x * session.assemblyMetresPerUnit,
        y: world.y * session.assemblyMetresPerUnit,
        z: world.z * session.assemblyMetresPerUnit,
        rotation: [pose.qx, pose.qy, pose.qz, pose.qw]
      });
    }
    final nextRecord = candidate.record();
    session.scene.setAssemblyOccurrenceTransforms(transforms);
    session.assemblyRuntime = candidate;
    session.assemblyRuntimeDefinition = definition;
    session.setProjectAssemblyState(nextRecord);
    session.assemblyRevision++;
  }

  /** The dependent joints to save: null when they are what the definition derives, so later source changes apply. */
  public static function savedDependentJoints(session:ProjectDocumentSession):Null<Array<String>> {
    final runtime = session.assemblyRuntime;
    if (session.projectAssemblyDefinition == null || runtime == null) return null;
    final chosen = assemblyDependentJointIds(session);
    return chosen.join(",") == runtime.dependentJoints().join(",") ? null : chosen;
  }

  public static function assemblyDependentJointIds(session:ProjectDocumentSession):Array<String> {
    final result:Array<String> = [];
    final definition = session.projectAssemblyDefinition;
    if (definition == null) return result;
    for (joint in definition.joints) {
      if (session.assemblyDependentJoints.exists(joint.id)) result.push(joint.id);
    }
    return result;
  }

  public static function validateSuspended(generated:AssemblyDefinition, overlay:ProjectAssemblyMates,
      project:ProjectSceneRecord):Void ProjectAssemblyMateController.validateSuspended(generated, overlay, project);

  public static function validateAssemblyDependentJoints(definition:Null<AssemblyDefinition>,
      dependentJointIds:Array<String>):Void {
    if (dependentJointIds == null) throw "Assembly dependent-joint list is required";
    if (dependentJointIds.length == 0) return;
    if (definition == null) throw "Assembly dependent joints need a matching assembly definition";
    validateDependencies(definition.joints, dependentJointIds);
  }

  internal static function validateDependencies(available:Array<KinematicJoint>,
      dependentJointIds:Array<String>):Void {
    if (dependentJointIds.length == 0) return;
    if (dependentJointIds.length > available.length)
      throw "Assembly dependent joints need a matching assembly definition";
    final joints = Map<String, KinematicJoint>();
    var hasClosure = false;
    for (joint in available) {
      joints.set(joint.id, joint);
      if (joint.role == AssemblyJointRole.Closure) hasClosure = true;
    }
    if (!hasClosure) throw "Assembly dependent joints require at least one closure";
    final seen = Map<String, Bool>();
    for (id in dependentJointIds) {
      final joint = joints.get(id);
      if (joint == null
        || seen.exists(id) || joint.role != AssemblyJointRole.Tree
        || !AssemblyDefinitionCodec.hasCoordinate(joint.type)) {
        throw 'Assembly dependent joint "$id" is missing, duplicated, or not a movable tree joint';
      }
      seen.set(id, true);
    }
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
