package app.project;

import bimkit.ui.BimInspectorDescriptors;
import app.ui.EditorScene;
import cadkit.modeling.AssemblyDrag;
import cadkit.modeling.AssemblyMateDrag;
import cadkit.modeling.AssemblyMateJoints;
import cadkit.modeling.AssemblyMateJoints.AssemblyMateJoint;
import cadkit.modeling.AssemblyMateSolver.AssemblyMateSolveResult;
import cadkit.modeling.AssemblyState;
import cadkit.parametric.GeometricConnectors.GeometricConnectorError;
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
import materia.assembly.AssemblyDefinition.AssemblyMate;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.presentation.AssemblyPresentation;
import materia.project.CanonicalJson;
import projectkit.presentation.PresentationEdits;
import projectkit.presentation.PresentationEdits.AuthoredPresentation;
import projectkit.scene.PresentationCopies;
import spatialkit.LengthUnit;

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
    if (session.assemblyMates.mates.length > 0 && session.assemblyMateProblem == null) layMates(session, state);
    session.scene.refreshExtrusionMates();
  }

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
    var framed = overlay, problem:Null<String> = null;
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
  static function layMates(session:ProjectDocumentSession, state:AssemblyState):Void {
    final generated = session.generatedAssemblyDefinition;
    if (generated == null) return;
    try {
      final solved = session.assemblyMates.solve(generated, state.record());
      session.setAssemblyMateResult(solved.result);
      if (solved.result.converged) applyAssemblyStateRecord(session, solved.state);
    } catch (error:Exception) {
      session.setAssemblyMateProblem(describeMateError(error));
    }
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
    applyAssemblyStateRecord(session, state);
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
   * Mates face `firstFace` of occurrence `first` (a scene id, `project:<occurrence>`) to face `secondFace` of
   * `second`, as one undoable edit; returns the mate's id. The faces become connectors of their components
   * (captured from the project's face descriptors), and the parts move to satisfy every mate. A mate that
   * cannot hold is kept, the placement unchanged, and `assemblyMateResult` says what conflicts.
   */
  public static function addAssemblyFaceMate(session:ProjectDocumentSession,
      kind:AssemblyMateKind,
      first:String,
      firstFace:Int,
      second:String,
      secondFace:Int,
      ?value:Float):String {
    final definition = requireMateDefinition(session);
    final firstOccurrence = mateOccurrence(definition, first);
    final secondOccurrence = mateOccurrence(definition, second);
    function reserved(component:String):Array<String> {
      final part = definition.definitions.find(item -> item.id == component);
      return part == null ? [] : [for (connector in part.connectors) connector.name];
    }
    final firstSide = session.assemblyMates.faceConnector(firstOccurrence.definition,
      firstFace,
      session.assemblyFaceDescriptors.get(firstOccurrence.definition), reserved(firstOccurrence.definition));
    final secondSide = firstSide.overlay.faceConnector(secondOccurrence.definition,
      secondFace,
      session.assemblyFaceDescriptors.get(secondOccurrence.definition), reserved(secondOccurrence.definition));
    return addMateTo(session, secondSide.overlay, {
      kind: kind,
      first: firstOccurrence.id,
      firstConnector: firstSide.name,
      second: secondOccurrence.id,
      secondConnector: secondSide.name,
      value: value
    });
  }

  /** Mates two existing connectors (named on the components of `first` and `second`), as one undoable edit. */
  public static function addAssemblyConnectorMate(session:ProjectDocumentSession,
      kind:AssemblyMateKind,
      first:String,
      firstConnector:String,
      second:String,
      secondConnector:String,
      ?value:Float):String {
    final definition = requireMateDefinition(session);
    return addMateTo(session, session.assemblyMates, {
      kind: kind,
      first: mateOccurrence(definition, first).id,
      firstConnector: firstConnector,
      second: mateOccurrence(definition, second).id,
      secondConnector: secondConnector,
      value: value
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
      faceIndex:Int):Null<cadkit.parametric.GeometricConnectors.GeometricFeatureKind> {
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
    final free = if (report.degreesOfFreedom == 0) "fully placed" else report.degreesOfFreedom
      + " degrees of freedom free" + (if (result.movable.length > 0) " (" + result.movable.join(", ") + ")" else "");
    return "Mates: " + free + (redundant.length
      > 0 ? "; redundant: " + redundant.join(", ") : "") + (result.degenerate ? " (singular placement)" : "");
  }

  static function addMateTo(session:ProjectDocumentSession,
    overlay:ProjectAssemblyMates,
    spec:{final kind:AssemblyMateKind;
  final first:String;
  final firstConnector:String;
  final second:String;
  final secondConnector:String;
  final value:Null<Float>;
  }):String {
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
    if (state != null) applyAssemblyStateRecord(session, state);
    else if (runtime != null) applyAssemblyStateRecord(session, runtime.record());
    session.scene.refreshAssemblyProperties();
  }

  static function requireMateDefinition(session:ProjectDocumentSession):AssemblyDefinition {
    final definition = session.projectAssemblyDefinition;
    if (definition == null || session.assemblyRuntime == null) throw "This project has no assembly to mate";
    return definition;
  }

  /** The root occurrence a scene id names; parts inside nested assemblies cannot be mated yet. */
  static function mateOccurrence(definition:AssemblyDefinition, sceneId:String):AssemblyComponentOccurrence {
    final id = app.editor.viewport.ViewportPresentation.occurrenceId(sceneId);
    for (occurrence in definition.occurrences) {
      if (occurrence.id == id) {
        if (occurrence.assembly != null) throw 'Mate a part inside "$id", not the sub-assembly itself';
        return occurrence;
      }
    }
    throw 'There is no assembly part "$id" to mate';
  }

  public static function assemblyPropertiesForOccurrence(session:ProjectDocumentSession,
      sceneId:String):Array<PropertyDescriptor> {
    var result:Array<PropertyDescriptor> = [];
    final wholeFrame = session.extrusionFrameSettings();
    final recipe = session.recipeDocument;
    final occurrenceId = session.assemblyOccurrenceId(sceneId);
    if (wholeFrame != null) result = app.editor.extrusion.ExtrusionFrameEditing.properties(session);
    else if (recipe != null && occurrenceId != null) {
      for (element in recipe.allElements()) {
        final identity = element.property("machinekit.occurrence");
        if (!(element is InstanceElement) || identity == null || identity.value != occurrenceId) continue;
        result = result.concat(BimInspectorDescriptors.forInstanceInputs(element,
          (label, change, undo) -> session.applyRecipeEdit(label, change)));
        break;
      }
    }
    final definition = session.projectAssemblyDefinition;
    final centers = session.assemblyLocalCentersByDefinition;
    if (definition == null || session.assemblyRuntime == null || centers == null
      || occurrenceId == null) {
      return result;
    }
    var occurrence:Null<AssemblyComponentOccurrence> = null;
    for (item in definition.occurrences) {
      if (item.id == occurrenceId) {
        occurrence = item;
        break;
      }
    }
    if (occurrence == null) return result;
    var hasClosure = false;
    for (joint in definition.joints) {
      if (joint.role == AssemblyJointRole.Closure) hasClosure = true;
    }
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
      if (mate.first == occurrenceId
        || mate.second == occurrenceId) {
        result.push(assemblyMateProperty(session, mate));
      }
    }
    return result;
  }

  /** A mate on the selected part, as a checked box: clearing it removes the mate (one undoable edit). */
  static function assemblyMateProperty(session:ProjectDocumentSession, mate:AssemblyMate):PropertyDescriptor {
    final options = PropertyDescriptorOptions {category = "Mates", recordHistory = false};
    final label = mate.kind
      + ": " + mate.first + "." + mate.firstConnector + " ↔ " + mate.second + "." + mate.secondConnector;
    final id = mate.id;
    return PropertyDescriptor("assembly-mate:" + id, label, PropertyType.Bool, () -> {
      for (current in session.assemblyMates.mates) {
        if (current.id == id) return PropertyValue.Bool(true);
      }
      return PropertyValue.Bool(false);
    }, (_, value) -> switch (value) {
      case PropertyValue.Bool(keep):
        if (!keep) removeAssemblyMate(session, id);
      default:
        throw "A mate's setting must be boolean";
    }, options);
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
  public static function savePresentationProcedure(session:ProjectDocumentSession,
      procedure:materia.presentation.AssemblyPresentation.Procedure):Void {
    final definition = session.projectAssemblyDefinition;
    if (definition == null) throw "Procedure authoring requires an assembly";
    final prior = session.authoredPresentation;
    final next:AuthoredPresentation = prior
      == null ? PresentationEdits.empty(definition.id) : PresentationEdits.decode(PresentationEdits.encode(prior));
    final copied = PresentationCopies.procedure(procedure);
    final copy:materia.presentation.AssemblyPresentation.Procedure = {
      id: copied.id,
      label: copied.label,
      kind: copied.kind,
      start: copied.start,
      steps: copied.steps,
      source: Authored
    };
    var found = false;
    for (index in 0...next.procedures.length) {
      if (next.procedures[index].id == copy.id) {
        next.procedures[index] = copy;
        found = true;
      }
    }
    if (!found) next.procedures.push(copy);
    final merged = PresentationEdits.merge(definition, session.generatedPresentation, next);
    final previous = session.presentation;
    session.document.apply(EditOperation("Save procedure " + copy.label, () -> {
      session.authoredPresentation = next;
      session.setPresentation(merged);
    }, () -> {
      session.authoredPresentation = prior;
      session.setPresentation(previous);
    }));
  }

  /** Replace an occurrence's generated offset with an undoable authored display offset. */
  public static function savePresentationOffset(session:ProjectDocumentSession,
      offset:materia.presentation.AssemblyPresentation.ExplodeOffset):Void {
    final definition = session.projectAssemblyDefinition;
    if (definition == null) throw "Offset authoring requires an assembly";
    final prior = session.authoredPresentation;
    var next = prior
      == null ? PresentationEdits.empty(definition.id) : PresentationEdits.decode(PresentationEdits.encode(prior));
    final copied = PresentationCopies.explodeOffset(offset);
    final copy:materia.presentation.AssemblyPresentation.ExplodeOffset = {
      select: copied.select,
      direction: copied.direction,
      distance: copied.distance,
      stage: copied.stage,
      source: Authored
    };
    final nextExplode = [for (item in next.explode) if (item.select.occurrence != copy.select.occurrence
      || item.select.subtree != copy.select.subtree) item];
    nextExplode.push(copy);
    next = {
      schemaVersion: next.schemaVersion,
      definition: next.definition,
      views: next.views,
      explode: nextExplode,
      procedures: next.procedures
    };
    final merged = PresentationEdits.merge(definition, session.generatedPresentation, next);
    final previous = session.presentation;
    session.document.apply(EditOperation("Edit explode offset " + copy.select.occurrence, () -> {
      session.authoredPresentation = next;
      session.setPresentation(merged);
    }, () -> {
      session.authoredPresentation = prior;
      session.setPresentation(previous);
    }));
  }

  /** Save or update an authored view as one undoable display-only edit. */
  public static function savePresentationView(session:ProjectDocumentSession, view:PresentationView):Void {
    final definition = session.projectAssemblyDefinition;
    if (definition == null) throw "View authoring requires a generated assembly";
    final prior = session.authoredPresentation;
    final next:AuthoredPresentation = prior
      == null ? PresentationEdits.empty(definition.id) : PresentationEdits.decode(PresentationEdits.encode(prior));
    final copy:PresentationView = PresentationCopies.view(view);
    copy.source = Authored;
    var found = false;
    for (index in 0...next.views.length) {
      if (next.views[index].id == copy.id) {
        next.views[index] = copy;
        found = true;
      }
    }
    if (!found) next.views.push(copy);
    final merged = PresentationEdits.merge(definition, session.generatedPresentation, next);
    final previous = session.presentation;
    session.document.apply(EditOperation("Save presentation view " + copy.label, () -> {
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
    var mated = false;
    for (mate in session.assemblyMates.mates) {
      if (mate.first == occurrence || mate.second == occurrence) mated = true;
    }
    if (mated) {
      // The runtime definition already has the mates overlay laid over it.
      final before = state.record();
      final mateDrag:Null<AssemblyMateDrag> = try AssemblyMateDrag(definition,
        before,
        occurrence,
        spatialkit.Vec3(local.x, local.y, local.z)) catch (_:Exception) null;
      if (mateDrag != null) return ProjectAssemblyDrag.mates(session, mateDrag, before, unit);
    }
    final drag:Null<AssemblyDrag> = try AssemblyDrag(state,
      occurrence,
      null,
      assemblyDependentJointIds(session),
      false,
      spatialkit.Vec3(local.x, local.y, local.z)) catch (_:Exception) null;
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
    if (project.assemblyDependentJoints != null)
      validateDependencies(generated.joints.concat(joints), project.assemblyDependentJoints);
    if (encoded == null) return;
    final state = switch std.wire.JsonWire.decode<AssemblyStateRecord>(encoded) {
      case Ok(value): value;
      case Err(error): throw std.wire.WireFailure(error);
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
      materia.assembly.AssemblyCodec.validateFrame(root.pose);
      lost.set(root.occurrence, true);
    }
    AssemblyDefinitionCodec.validateState(generated, {
      definition: state.definition, schemaVersion: state.schemaVersion,
      jointCoordinates: state.jointCoordinates.filter(value -> !added.exists(value.joint)),
      rootPoses: state.rootPoses.filter(root -> !lost.exists(root.occurrence))
    });
  }

  public static function validateAssemblyDependentJoints(definition:Null<AssemblyDefinition>,
      dependentJointIds:Array<String>):Void {
    if (dependentJointIds == null) throw "Assembly dependent-joint list is required";
    if (dependentJointIds.length == 0) return;
    if (definition == null) throw "Assembly dependent joints need a matching assembly definition";
    validateDependencies(definition.joints, dependentJointIds);
  }

  static function validateDependencies(available:Array<KinematicJoint>, dependentJointIds:Array<String>):Void {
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
