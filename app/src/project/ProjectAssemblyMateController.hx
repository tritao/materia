package app.project;

import app.editor.viewport.ViewportPresentation;
import cadkit.modeling.AssemblyMateJoints;
import cadkit.modeling.AssemblyMateJoints.AssemblyMateJoint;
import cadkit.modeling.AssemblyMateSolver.AssemblyMateSolveResult;
import cadkit.modeling.AssemblyState;
import cadkit.parametric.GeometricConnectors.GeometricConnectorError;
import cadkit.parametric.GeometricConnectors.GeometricFeatureKind;
import haxeon.ui.editing.EditHistory.EditOperation;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import materia.assembly.AssemblyCodec;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyMate;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionCodec;
import std.wire.JsonWire;
import std.wire.WireFailure;

/** Input specification for mating two faces on root assembly occurrences. */
typedef AssemblyFaceMateSpec = {
  final kind:AssemblyMateKind;
  final first:String;
  final firstFace:Int;
  final second:String;
  final secondFace:Int;
  final value:Null<Float>;
}

/** Input specification for mating two named connectors on root assembly occurrences. */
typedef AssemblyConnectorMateSpec = {
  final kind:AssemblyMateKind;
  final first:String;
  final firstConnector:String;
  final second:String;
  final secondConnector:String;
  final value:Null<Float>;
}

/** Assembly mate editing, mate overlay reframing, face-mate resolution, and mate-to-joint conversion. */
class ProjectAssemblyMateController {
  /**
   * The generated definition with `overlay` laid over it, its face connectors framed again from the rebuilt
   * project's descriptors. When the overlay no longer fits (a face lost, a component gone), `problem` says why and
   * the definition is the generated one (or the overlay with its last frames).
   */
  public static function overlayDefinition(generated:Null<AssemblyDefinition>,
      overlay:ProjectAssemblyMates,
      descriptors:Null<Map<String, String>>):{
        definition:Null<AssemblyDefinition>,
        overlay:ProjectAssemblyMates,
        problem:Null<String>
      } {
    if (generated == null || overlay.isEmpty()) return {definition: generated, overlay: overlay, problem: null};
    var framed = overlay;
    var problem:Null<String> = null;
    try framed = overlay.reframe(generated,
      descriptors ?? Map()) catch (error:Exception) problem = describeMateError(error);
    try return {definition: framed.effective(generated),
      overlay: framed, problem: problem} catch (error:Exception) return {
        definition: generated,
        overlay: framed,
        problem: describeMateError(error)
      };
  }

  static function describeMateError(error:Exception):String return (error is GeometricConnectorError)
    ? error.toString() : '$error';

  /** Places the parts by the mates after a (re)build (not an edit: it follows the source). */
  internal static function layMates(session:ProjectDocumentSession, state:AssemblyState):Void {
    final generated = session.generatedAssemblyDefinition;
    if (generated == null) return;
    try {
      final solved = session.assemblyMates.solve(generated, state.record());
      session.setAssemblyMateResult(solved.result);
      if (solved.result.converged) ProjectAssemblyController.applyAssemblyStateRecord(session, solved.state);
    } catch (error:Exception) {
      session.setAssemblyMateProblem(describeMateError(error));
    }
  }

  /** Face picks survive pose updates, but not a new assembly definition or mate overlay. */
  internal static function matePickCheck(session:ProjectDocumentSession):() -> Bool {
    final loaded = session.generation;
    final revision = session.assemblyDefinitionRevision;
    final projection = session.mechanical?.current;
    return () -> session.generation == loaded && session.assemblyDefinitionRevision == revision
      && session.mechanical?.current == projection && (projection == null || !projection.isClosed());
  }

  /**
   * The joint the mates of part `sceneId` amount to (see `AssemblyMateJoints.infer`), or null when the project has
   * no assembly or the part is not a root occurrence. Cached until the assembly next changes.
   */
  public static function assemblyMateJoint(session:ProjectDocumentSession, sceneId:String):Null<AssemblyMateJoint> {
    final definition = session.projectAssemblyDefinition;
    final state = session.assemblyRuntime;
    if (definition == null || state == null || session.assemblyMates.mates.length == 0) return null;
    final key = sceneId + "@" + session.assemblyRevision;
    final cached = session.mateJointCache;
    if (cached != null && cached.key == key) return cached.joint;
    final occurrence:Null<AssemblyComponentOccurrence> = try mateOccurrence(definition,
      sceneId) catch (_:Exception) null;
    final joint:Null<AssemblyMateJoint> = occurrence == null ? null : try AssemblyMateJoints.infer(definition,
      state.record(), occurrence.id) catch (_:Exception) null;
    session.mateJointCache = joint == null ? null : {key: key, joint: joint};
    return joint;
  }

  /**
   * Replaces the mates of part `sceneId` by the joint they amount to (a turn makes a revolute joint, a slide a
   * prismatic one), as one undoable edit; returns the joint's id. The part keeps its place (the joint starts at 0)
   * and from then on moves, drags and simulates on the joint.
   */
  public static function convertMatesToJoint(session:ProjectDocumentSession, sceneId:String):String {
    final definition = requireMateDefinition(session);
    final state = session.assemblyRuntime;
    final generated = session.generatedAssemblyDefinition;
    if (state == null || generated == null) throw "This project has no editable assembly state";
    final occurrence = mateOccurrence(definition, sceneId);
    final before = state.record();
    final inferred = AssemblyMateJoints.infer(definition, before, occurrence.id);
    if (inferred.type == null) throw 'The mates of "${occurrence.id}" make no joint: ${inferred.reason}';
    final jointId = freshJointId(definition, "joint-" + occurrence.id);
    final conversion = AssemblyMateJoints.convert(definition, before, inferred, jointId);
    final after = session.assemblyMates.withJoint(conversion);
    final afterDefinition = after.effective(generated);
    final coordinates = [for (coordinate in before.jointCoordinates) {
      joint: coordinate.joint, value: coordinate.value
    }];
    coordinates.push({joint: jointId, value: 0.0});
    final afterState:AssemblyStateRecord = {
      schemaVersion: before.schemaVersion,
      definition: before.definition,
      jointCoordinates: coordinates,
      rootPoses: [for (root in before.rootPoses) if (root.occurrence != occurrence.id) root]
    };
    AssemblyDefinitionCodec.validateState(afterDefinition, afterState);
    final overlayBefore = session.assemblyMates;
    final definitionBefore = definition;
    final initialBefore = session.initialAssemblyState;
    final authoredBefore = initialBefore ?? before;
    final initialCoordinates = [for (coordinate in authoredBefore.jointCoordinates) {
      joint: coordinate.joint, value: coordinate.value
    }];
    initialCoordinates.push({joint: jointId, value: 0.0});
    final initialAfter:AssemblyStateRecord = {
      schemaVersion: before.schemaVersion,
      definition: before.definition,
      jointCoordinates: initialCoordinates,
      rootPoses: [for (root in authoredBefore.rootPoses) if (root.occurrence != occurrence.id) root]
    };
    session.document.apply(EditOperation("Make the mates of " + occurrence.id + " a joint",
      () -> setAssemblyStructure(session, after, afterDefinition, afterState, initialAfter),
      () -> setAssemblyStructure(session, overlayBefore, definitionBefore, before, initialBefore)));
    return jointId;
  }

  /** Installs an overlay whose joints changed the assembly's structure, with a state of the new definition. */
  static function setAssemblyStructure(session:ProjectDocumentSession,
      overlay:ProjectAssemblyMates,
      definition:AssemblyDefinition,
      state:AssemblyStateRecord,
      initial:Null<AssemblyStateRecord>):Void {
    session.initialAssemblyState = initial;
    session.assemblyDefinitionRevision++;
    session.setAssemblyMates(overlay);
    session.setAssemblyMateProblem(null);
    session.setProjectAssemblyDefinition(definition);
    ProjectAssemblyController.applyAssemblyStateRecord(session, state);
    final generated = session.generatedAssemblyDefinition;
    session.setAssemblyMateResult((overlay.mates.length == 0
      || generated == null) ? null : overlay.solve(generated, state).result);
    session.scene.refreshAssemblyProperties();
    session.bumpGeneration();
  }

  static function freshJointId(definition:AssemblyDefinition, base:String):String {
    final taken = Map<String, Bool>();
    for (joint in definition.joints) taken.set(joint.id, true);
    if (definition.mates != null) {
      for (mate in definition.mates) taken.set(mate.id, true);
    }
    if (!taken.exists(base)) return base;
    var index = 2;
    while (taken.exists(base + "-" + index)) index++;
    return base + "-" + index;
  }

  /**
   * Mates face `spec.firstFace` of occurrence `spec.first` (a scene id, `project:<occurrence>`) to face
   * `spec.secondFace` of `spec.second`, as one undoable edit; returns the mate's id. The faces become connectors
   * of their components (captured from the project's face descriptors), and the parts move to satisfy every mate.
   * A mate that cannot hold is kept, the placement unchanged, and `assemblyMateResult` says what conflicts.
   */
  public static function addAssemblyFaceMate(session:ProjectDocumentSession, spec:AssemblyFaceMateSpec):String {
    final definition = requireMateDefinition(session);
    final firstOccurrence = mateOccurrence(definition, spec.first);
    final secondOccurrence = mateOccurrence(definition, spec.second);
    function reserved(component:String):Array<String> {
      final part = definition.definitions.find(item -> item.id == component);
      return part == null ? [] : [for (connector in part.connectors) connector.name];
    }
    final firstSide = session.assemblyMates.faceConnector(firstOccurrence.definition,
      spec.firstFace,
      session.assemblyFaceDescriptors.get(firstOccurrence.definition), reserved(firstOccurrence.definition));
    final secondSide = firstSide.overlay.faceConnector(secondOccurrence.definition,
      spec.secondFace,
      session.assemblyFaceDescriptors.get(secondOccurrence.definition), reserved(secondOccurrence.definition));
    return addMateTo(session, secondSide.overlay, {
      kind: spec.kind,
      first: firstOccurrence.id,
      firstConnector: firstSide.name,
      second: secondOccurrence.id,
      secondConnector: secondSide.name,
      value: spec.value
    });
  }

  /** Mates two existing connectors (named on the components of `spec.first` and `spec.second`), as one undoable edit. */
  public static function addAssemblyConnectorMate(session:ProjectDocumentSession,
      spec:AssemblyConnectorMateSpec):String {
    final definition = requireMateDefinition(session);
    return addMateTo(session, session.assemblyMates, {
      kind: spec.kind,
      first: mateOccurrence(definition, spec.first).id,
      firstConnector: spec.firstConnector,
      second: mateOccurrence(definition, spec.second).id,
      secondConnector: spec.secondConnector,
      value: spec.value
    });
  }

  /** Removes mate `id` (and the face connectors only it named), as one undoable edit; the parts stay where they are. */
  public static function removeAssemblyMate(session:ProjectDocumentSession, id:String):Bool {
    requireMateDefinition(session);
    final state = session.assemblyRuntime;
    final generated = session.generatedAssemblyDefinition;
    final before = session.assemblyMates;
    final after = session.assemblyMates.withoutMate(id);
    final beforeResult = session.assemblyMateResult;
    final afterResult = after.mates.length == 0 || state == null || generated == null ? null : after.solve(generated,
      state.record()).result;
    return session.document.apply(EditOperation("Remove mate " + id,
      () -> setMates(session, after, afterResult, null),
      () -> setMates(session, before, beforeResult, null)));
  }

  /** The feature face `faceIndex` of part `sceneId` offers a mate (from the project's face descriptors), or null. */
  public static function assemblyFaceFeature(session:ProjectDocumentSession,
      sceneId:String,
      faceIndex:Int):Null<GeometricFeatureKind> {
    final definition = session.projectAssemblyDefinition;
    if (definition == null) return null;
    final occurrence:Null<AssemblyComponentOccurrence> = try mateOccurrence(definition,
      sceneId) catch (_:Exception) null;
    if (occurrence == null) return null;
    return ProjectAssemblyMates.describedFeature(session.assemblyFaceDescriptors.get(occurrence.definition), faceIndex);
  }

  /** Whether faces of this project's parts can be mated (it has an assembly and described faces). */
  public static function canMateFaces(session:ProjectDocumentSession):Bool {
    if (session.projectAssemblyDefinition == null || session.assemblyRuntime == null) return false;
    for (_ in session.assemblyFaceDescriptors.keys()) return true;
    return false;
  }

  /** Whether the mates still let part `sceneId` move (see `AssemblyMateSolveResult.movable`). */
  public static function assemblyPartStillFree(session:ProjectDocumentSession, sceneId:String):Bool {
    final result = session.assemblyMateResult;
    final occurrence = session.assemblyOccurrenceId(sceneId);
    return result != null && occurrence != null && result.movable.contains(occurrence);
  }

  /** A one-line account of the mates for the status bar, or null when there are none. */
  public static function assemblyMateStatus(session:ProjectDocumentSession):Null<String> {
    final problem = session.assemblyMateProblem;
    if (problem != null) return "Mates: " + problem;
    final result = session.assemblyMateResult;
    if (result == null) return null;
    final report = result.report;
    if (!result.converged) {
      final conflicting = report.conflictingOwners();
      return conflicting.length > 0 ? "Mates conflict: " + conflicting.join(", ") : "Mates: " + result.message;
    }
    final redundant = result.implied;
    final movableText = result.movable.length > 0 ? " (" + result.movable.join(", ") + ")" : "";
    final free = report.degreesOfFreedom == 0
      ? "fully placed" : report.degreesOfFreedom + " degrees of freedom free" + movableText;
    final redundantText = redundant.length > 0 ? "; redundant: " + redundant.join(", ") : "";
    final degenerateText = result.degenerate ? " (singular placement)" : "";
    return "Mates: " + free + redundantText + degenerateText;
  }

  /** A mate on the selected part, as a checked box: clearing it removes the mate (one undoable edit). */
  internal static function assemblyMateProperty(session:ProjectDocumentSession, mate:AssemblyMate):PropertyDescriptor {
    final options = PropertyDescriptorOptions {category = "Mates", recordHistory = false};
    final label = mate.kind
      + ": " + mate.first + "." + mate.firstConnector + " ↔ " + mate.second + "." + mate.secondConnector;
    final id = mate.id;
    return PropertyDescriptor("assembly-mate:" + id, label, PropertyType.Bool, () -> {
      return PropertyValue.Bool(session.assemblyMates.mates.exists(current -> current.id == id));
    }, (_, value) -> switch (value) {
      case PropertyValue.Bool(keep):
        if (!keep) removeAssemblyMate(session, id);
      default:
        throw "A mate's setting must be boolean";
    }, options);
  }

  /**
   * Validate a saved configuration without installing it. A missing component can remove both the joint
   * added by the overlay and its parent root. Only those references get special handling. The normal
   * codec still validates the remaining coordinates, root poses, definition ID and schema version.
   */
  public static function validateSuspended(generated:AssemblyDefinition, overlay:ProjectAssemblyMates,
      project:ProjectSceneRecord):Void {
    final encoded = project.assemblyState;
    final joints = overlay.joints;
    final added = Map<String, KinematicJoint>();
    for (joint in joints) {
      if (added.exists(joint.id)) throw Exception("Duplicate saved joint " + joint.id);
      added.set(joint.id, joint);
    }
    if (project.assemblyDependentJoints != null) {
      ProjectAssemblyController.validateDependencies(generated.joints.concat(joints), project.assemblyDependentJoints);
    }
    if (encoded == null) return;
    final state = switch JsonWire.decode<AssemblyStateRecord>(encoded) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    final seen = Map<String, Bool>();
    for (coordinate in state.jointCoordinates) {
      final joint = added.get(coordinate.joint);
      if (joint == null) continue;
      final value = coordinate.value;
      if (seen.exists(joint.id) || joint.role != AssemblyJointRole.Tree
        || !AssemblyDefinitionCodec.hasCoordinate(joint.type) || !Math.isFinite(value)
        || (joint.limits.lower != null && value < joint.limits.lower)
        || (joint.limits.upper != null && value > joint.limits.upper)) {
        throw Exception("Invalid saved joint coordinate " + joint.id);
      }
      seen.set(joint.id, true);
    }
    final lost = Map<String, Bool>();
    for (root in state.rootPoses) {
      if (!joints.exists(joint -> joint.parent == root.occurrence)
        || generated.occurrences.exists(item -> item.id == root.occurrence)) {
        continue;
      }
      if (lost.exists(root.occurrence)) throw Exception("Duplicate root pose " + root.occurrence);
      AssemblyCodec.validateFrame(root.pose);
      lost.set(root.occurrence, true);
    }
    AssemblyDefinitionCodec.validateState(generated, {
      definition: state.definition,
      schemaVersion: state.schemaVersion,
      jointCoordinates: state.jointCoordinates.filter(value -> !added.exists(value.joint)),
      rootPoses: state.rootPoses.filter(root -> !lost.exists(root.occurrence))
    });
  }

  static function addMateTo(session:ProjectDocumentSession,
      overlay:ProjectAssemblyMates,
      spec:AssemblyConnectorMateSpec):String {
    final kind = spec.kind;
    final first = spec.first;
    final firstConnector = spec.firstConnector;
    final second = spec.second;
    final secondConnector = spec.secondConnector;
    final value = spec.value;
    _ = requireMateDefinition(session);
    final state = session.assemblyRuntime;
    if (state == null) throw "This project has no editable assembly state";
    final mate:AssemblyMate = value == null ? {
      id: overlay.freshId(kind + "-"),
      kind: kind,
      first: first,
      firstConnector: firstConnector,
      second: second,
      secondConnector: secondConnector,
      axis: AssemblyVector(0, 0, 1)
    } : {
      id: overlay.freshId(kind + "-"),
      kind: kind,
      first: first,
      firstConnector: firstConnector,
      second: second,
      secondConnector: secondConnector,
      axis: AssemblyVector(0, 0, 1),
      value: value
    };
    final after = overlay.withMate(mate);
    final generated = session.generatedAssemblyDefinition;
    if (generated == null) throw "This project has no assembly to mate";
    final solved = after.solve(generated, state.record());
    final before = session.assemblyMates;
    final beforeResult = session.assemblyMateResult;
    final beforeState = state.record();
    final initialBefore = session.initialAssemblyState;
    final afterState = solved.result.converged ? solved.state : beforeState;
    final initialSolved = after.solve(generated, initialBefore ?? beforeState);
    final initialAfter = initialSolved.result.converged ? initialSolved.state : initialBefore;
    session.document.apply(EditOperation("Add " + kind + " mate", () -> {
      setMates(session, after, solved.result, afterState);
      session.initialAssemblyState = initialAfter;
    }, () -> {
      setMates(session, before, beforeResult, beforeState);
      session.initialAssemblyState = initialBefore;
    }));
    return mate.id;
  }

  static function setMates(session:ProjectDocumentSession,
      overlay:ProjectAssemblyMates,
      result:Null<AssemblyMateSolveResult>, state:Null<AssemblyStateRecord>):Void {
    session.assemblyDefinitionRevision++;
    session.setAssemblyMates(overlay);
    session.setAssemblyMateResult(result);
    session.setAssemblyMateProblem(null);
    final generated = session.generatedAssemblyDefinition;
    final runtime = session.assemblyRuntime;
    if (generated != null) session.setProjectAssemblyDefinition(overlay.effective(generated));
    if (state != null) ProjectAssemblyController.applyAssemblyStateRecord(session, state);
    else if (runtime != null) ProjectAssemblyController.applyAssemblyStateRecord(session, runtime.record());
    session.scene.refreshAssemblyProperties();
  }

  static function requireMateDefinition(session:ProjectDocumentSession):AssemblyDefinition {
    final definition = session.projectAssemblyDefinition;
    if (definition == null || session.assemblyRuntime == null) throw "This project has no assembly to mate";
    return definition;
  }

  /** The root occurrence a scene id names; parts inside nested assemblies cannot be mated yet. */
  static function mateOccurrence(definition:AssemblyDefinition, sceneId:String):AssemblyComponentOccurrence {
    final id = ViewportPresentation.occurrenceId(sceneId);
    for (occurrence in definition.occurrences) {
      if (occurrence.id == id) {
        if (occurrence.assembly != null) throw 'Mate a part inside "$id", not the sub-assembly itself';
        return occurrence;
      }
    }
    throw 'There is no assembly part "$id" to mate';
  }
}
