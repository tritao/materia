package materia.sim.blueprint.presentation.ui;

import app.core.project.AssemblySessionHost.AssemblySessionHosts;
import app.core.project.PresentationSessionHost.PresentationSessionHosts;
import app.core.ui.ViewportPresentationHost.PresentationDocumentContext;
import materia.sim.blueprint.presentation.ui.PresentationAuthoring.PresentationAuthoringContext;
import app.core.ui.ViewportPresentationHost;
import app.core.ui.ViewportPresentationHost.ViewportPresentationControlActions;
import app.core.ui.ViewportPresentationHost.ViewportPresentationControlsView;
import app.core.ui.ViewportPresentationHost.ViewportPresentationCursorState;
import app.core.ui.ViewportPresentationHost.ViewportPresentationTarget;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.core.View;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.assembly.AssemblyRecord.AssemblyVector;
import materia.presentation.AssemblyPresentation;
import materia.presentation.AssemblyPresentation.ExplodeOffset;
import materia.presentation.AssemblyPresentation.PresentationView;
import materia.presentation.AssemblyPresentation.SectionPlane;
import materia.project.CanonicalJson;
import materia.project.presentation.PresentationEvaluator.PresentationCursor;
import materia.project.presentation.PresentationEvaluator.PresentationFrame;
import materia.scene.ScenePoseOverride;
import materia.scene.SceneView;
import std.Observable;
import std.collections.ReadonlyMap;
import std.json.JsonValue;

/** Parameters binding an assembly presentation onto an `AssemblyPresentationHost`. */
typedef AssemblyPresentationInput = {
  final record:Null<AssemblyPresentation>;
  final definition:Null<AssemblyDefinition>;
  final centers:Null<ReadonlyMap<String, Array<Float>>>;
  final scale:Float;
  @:optional final readOnly:Bool;
}

/**
 * Presentation state, camera framing, section editing, and explode-offset handle editing
 * implementing `ViewportPresentationHost` for assembly documents.
 */
class AssemblyPresentationHost implements ViewportPresentationHost implements Observable {
  public private(set) var controller:Null<PresentationController> = null;
  @:unobservable var centers:Null<ReadonlyMap<String, Array<Float>>> = null;
  @:unobservable var scale:Float = 1.0;
  var result:Null<PresentationFrame> = null;
  var revisionKey:String = "";
  @:unobservable var inputKey:String = "";
  @:unobservable var inputController:Null<PresentationController> = null;
  @:unobservable var inputCursor:Null<PresentationCursor> = null;
  @:unobservable var inputAnimating:Bool = false;
  @:unobservable public private(set) var frameSerial:Int = 0;
  @:unobservable var activePoses:Array<ScenePoseOverride> = [];
  @:unobservable var activePoseById:Map<String, ScenePoseOverride> = [];
  @:unobservable var isCameraDirty:Bool = true;
  @:unobservable var targetPoint:Null<Array<Float>> = null;
  @:unobservable public private(set) var cameraView:Null<String> = null;
  var fingerprint:String = "";

  public var solveJoints:Null<(Map<String, Float>) -> Map<String, AssemblyFrame>> = null;
  /** Section edits go through the document owner so a general plane can survive save/reopen. */
  public var onSectionEdit:Null<(Array<SectionPlane>) -> Void> = null;

  var offsetOriginal:Null<PresentationController> = null;
  var offsetSelectionRevision:Int = -1;
  var offsetDraft:Null<ExplodeOffset> = null;
  var offsetSaved:Null<(ExplodeOffset) -> Void> = null;
  var offsetAxis:Array<Float> = [];
  var offsetDragAxis:Array<Float> = [];
  var offsetDragDistance:Float = 0.0;
  var offsetHandleLength:Float = 0.0;

  public function new() {}

  /** Downcasts a generic `ViewportPresentationHost` to `AssemblyPresentationHost` when present. */
  public static function of(host:ViewportPresentationHost):Null<AssemblyPresentationHost>
    return host as? AssemblyPresentationHost;

  public function hasPresentation():Bool return controller != null;
  public function revision():String return revisionKey;
  public function unitScale():Float return scale;
  public function hasSections():Bool {
    final frame = result;
    return frame != null && frame.sections.length > 0;
  }
  public function sectionsJson():JsonValue return CanonicalJson.toJsonValue(result == null ? [] : result.sections);
  public function frame():Null<PresentationFrame> return result;
  public function poses():Array<ScenePoseOverride> return activePoses;
  public function poseById(sceneObjectId:String):Null<ScenePoseOverride> return activePoseById.get(sceneObjectId);
  public function cameraDirty():Bool return isCameraDirty;
  public function markCameraDirty():Void isCameraDirty = true;
  public function geometryFingerprint():String return fingerprint;
  public function setGeometryFingerprint(value:String):Void fingerprint = value;

  public function isHidden(sceneObjectId:String):Bool {
    final current = result;
    return current != null && current.visibility.get(ViewportPresentation.occurrenceId(sceneObjectId)) == Hidden;
  }

  public function cursorState():Null<ViewportPresentationCursorState> {
    final current = controller;
    if (current == null) return null;
    final cursor = current.cursor;
    return {
      view: cursor.view,
      explode: cursor.explode,
      procedure: cursor.procedure,
      step: cursor.step,
      progress: cursor.progress
    };
  }

  public function restoreCursor(recorded:ViewportPresentationCursorState):Bool {
    final current = controller;
    if (current == null) throw "The viewport state records a presentation, but none is open";
    if (!current.restoreCursor(PresentationCursor(recorded.view, recorded.explode, recorded.procedure,
      recorded.step, recorded.progress))) {
      throw 'The open presentation has no view ${recorded.view} at that step';
    }
    isCameraDirty = true;
    targetPoint = null;
    return true;
  }

  public function bindDocument(target:ViewportPresentationTarget, context:PresentationDocumentContext,
      readOnly:Bool):Void {
    final session = context.document();
    final input:AssemblyPresentationInput = {
      record: PresentationSessionHosts.of(session).current,
      definition: session.projectAssemblyDefinition,
      centers: AssemblySessionHosts.of(session).previewCenters(),
      scale: session.assemblyUnitMetres(),
      readOnly: readOnly
    };
    final bound = controller;
    if (readOnly || bound == null || !bound.matchesSource(input.record, input.definition)) {
      setPresentation(target, input);
    }
    if (solveJoints == null || readOnly)
      solveJoints = overrides -> AssemblyPresentationStore.of(context.document()).jointPoses(overrides);
    setGeometryFingerprint(session.presentationGeometryFingerprint);
    if (!readOnly && onSectionEdit == null)
      onSectionEdit = planes -> PresentationAuthoring.saveView(this, target, authoring(context), planes);
  }

  public function editOffset(target:ViewportPresentationTarget, context:PresentationDocumentContext):Void
    PresentationAuthoring.editOffset(this, target, authoring(context));

  public function saveView(target:ViewportPresentationTarget, context:PresentationDocumentContext):Void
    PresentationAuthoring.saveView(this, target, authoring(context));

  public function addStep(target:ViewportPresentationTarget, context:PresentationDocumentContext):Void
    PresentationAuthoring.addStep(this, target, authoring(context));

  public function inspectObjectSection(target:ViewportPresentationTarget, id:String,
      inspectObject:(String) -> Void):Void PresentationAuthoring.inspectSection(this, target, id, inspectObject);

  public function flipInspectionSection(target:ViewportPresentationTarget):Void
    PresentationAuthoring.flipSection(this, target);

  public function closeInspectionSection(target:ViewportPresentationTarget, fitAll:Bool, runFitAll:() -> Void):Void
    PresentationAuthoring.closeSection(this, target, fitAll, runFitAll);

  static function authoring(context:PresentationDocumentContext):PresentationAuthoringContext {
    final session = context.document();
    return {
      store: AssemblyPresentationStore.of(session),
      reconfigure: context.reconfigure,
      invalidate: context.invalidate,
      log: context.log,
      unitMetres: () -> context.document().assemblyUnitMetres(),
      occurrenceId: id -> context.document().assemblyOccurrenceId(id)
    };
  }

  public function setPresentation(target:ViewportPresentationTarget, input:AssemblyPresentationInput):Void {
    final readOnly = input.readOnly ?? false;
    // Ordinary editor refreshes rebind the same generated record while the preview owns a temporary controller.
    if (offsetOriginal != null && offsetOriginal.matchesSource(input.record, input.definition) && !readOnly) {
      return;
    }
    if (offsetOriginal != null) cancelOffsetEdit(target);
    target.setReadOnly(readOnly);
    final current = controller;
    if (current == null && (input.record == null || input.definition == null)) return;
    if (current != null && current.matchesSource(input.record, input.definition)) return;
    final next = input.record == null || input.definition == null
      ? null : PresentationController(input.definition, input.record);
    if (next != null && current != null && input.definition != null && current.matchesDefinition(input.definition)) {
      next.retainCursor(current);
    }
    controller = next;
    centers = input.centers;
    scale = input.scale;
    revisionKey = "";
    result = null;
    isCameraDirty = true;
    targetPoint = null;
    target.bumpLightingRevision();
    target.requestFrame();
  }

  public function prepareFrame(target:ViewportPresentationTarget):Void {
    updatePresentation(target);
    updateCamera(target);
  }

  public function updatePresentation(target:ViewportPresentationTarget):Void {
    final current = controller;
    if (current == null) {
      result = null;
      activePoses = [];
      activePoseById = [];
      return;
    }
    final cursor = current.cursor;
    final animating = current.animating;
    final simActive = target.isSimulationActive();
    final key = target.currentVisualRevision() + ":" + target.currentRuntimeRevision() + ":" + simActive + ":"
      + fingerprint;
    if (result != null && key == inputKey && current == inputController
      && cursor == inputCursor && animating == inputAnimating) {
      return;
    }
    final scene = target.sceneSurface();
    final flat = AssemblyDefinitionFlattener.flattenView(current.definition);
    final solved = ViewportPresentation.solvedFrames(scene, flat, centers, scale,
      id -> simActive ? target.currentSimulationPoseById(id) : null);
    var nextFrame = current.evaluate(solved, fingerprint, simActive);
    if (nextFrame.jointOverrides.keys().hasNext()) {
      final solve = solveJoints;
      if (solve == null) throw "Procedure joint motions require an engineering pose provider";
      nextFrame = current.evaluate(solve(nextFrame.jointOverrides), fingerprint, simActive);
    }
    final nextPoses = ViewportPresentation.scenePoses(scene, flat, nextFrame, centers, scale);
    final nextPoseById:Map<String, ScenePoseOverride> = [];
    for (pose in nextPoses) nextPoseById.set(pose.id, pose);
    if (simActive) {
      for (live in target.currentSimulationPoses()) {
        if (!nextPoseById.exists(live.id)) {
          nextPoseById.set(live.id, live);
          nextPoses.push(live);
        }
      }
    }
    activePoses = nextPoses;
    activePoseById = nextPoseById;
    result = nextFrame;
    target.clearCameraTransformCache();
    inputKey = key;
    inputController = current;
    inputCursor = cursor;
    inputAnimating = animating;
    revisionKey = key + ":" + ++frameSerial;
  }

  public function updateCamera(target:ViewportPresentationTarget):Void {
    final currentFrame = result;
    if (currentFrame == null) return;
    // Step transport changes geometry, not camera intent. Reframe only on an explicit
    // view change/reset; framing moving or disappearing parts causes camera jumps.
    final reframe = isCameraDirty || targetPoint == null || cameraView != currentFrame.view;
    if (!reframe) {
      if (currentFrame.camera is Frame(_, _, _, _)) {
        return;
      }
    }
    final current = controller;
    if (current == null) return;
    final scene = target.sceneSurface();
    final focus = ViewportPresentation.focus(currentFrame.camera, scene, current.definition, activePoseById, scale,
      item -> !scene.isVisible(item.id) || isHidden(item.id) ? null : target.displayBounds(item));
    if (focus == null) return;
    final point = focus.point;
    final previous = targetPoint;
    final camera = target.perspectiveCamera();
    if (reframe || previous == null) {
      camera.setAngle(focus.yaw, focus.pitch);
      camera.setTarget(point[0],
        point[1],
        point[2],
        Math.max(0.0001,
        focus.span * 0.5 / Math.tan(materia.scene.PerspectiveCamera.FOV_Y * Math.PI / 360) * 1.15 * Math.max(1,
        1 / target.aspect())));
      isCameraDirty = false;
    } else {
      final dx = point[0] - previous[0];
      final dy = point[1] - previous[1];
      final dz = point[2] - previous[2];
      camera.setTarget(camera.targetX + dx, camera.targetY + dy, camera.targetZ + dz, camera.distance);
      target.shiftOrbitPivot(dx, dy, dz);
    }
    targetPoint = point;
    cameraView = currentFrame.view;
  }

  public function applySceneView(view:SceneView, readOnly:Bool, target:ViewportPresentationTarget):Void {
    final currentFrame = result;
    if (currentFrame == null) return;
    ViewportPresentation.apply(view, target, currentFrame, readOnly);
    for (plane in currentFrame.sections) {
      final n = plane.normal;
      final p = plane.point;
      view.addClipPlane(n.x, n.y, n.z, -scale * (n.x * p.x + n.y * p.y + n.z * p.z));
    }
  }

  public function selectView(id:String, target:ViewportPresentationTarget):Void {
    if (offsetOriginal != null) cancelOffsetEdit(target);
    final current = controller;
    if (current == null) return;
    current.selectView(id);
    isCameraDirty = true;
    targetPoint = null;
    target.setInspectionZoom(1);
    target.clearHover();
    target.bumpLightingRevision();
    target.requestFrame();
  }

  public function reset(target:ViewportPresentationTarget):Void {
    if (offsetOriginal != null) cancelOffsetEdit(target);
    final current = controller;
    if (current == null) return;
    current.reset();
    // The next frame places the camera; a transition still running would move it away again.
    target.perspectiveCamera().stopTransition();
    isCameraDirty = true;
    targetPoint = null;
    target.setInspectionZoom(1);
    target.clearOrbitPivot();
    target.clearHover();
    target.bumpLightingRevision();
    target.requestFrame();
  }

  public function selectProcedure(id:Null<String>, target:ViewportPresentationTarget):Void {
    final current = controller;
    if (current == null || target.isSimulationActive()) return;
    current.selectProcedure(id);
    if (id != null) target.setControlsExpanded(true);
    procedureChanged(target);
  }

  public function nextStep(target:ViewportPresentationTarget):Void {
    final current = controller;
    if (current == null || target.isSimulationActive()) return;
    current.next();
    procedureChanged(target);
  }

  public function previousStep(target:ViewportPresentationTarget):Void {
    final current = controller;
    if (current == null || target.isSimulationActive()) return;
    current.previous();
    procedureChanged(target);
  }

  public function restartProcedure(target:ViewportPresentationTarget):Void {
    final current = controller;
    if (current == null || target.isSimulationActive()) return;
    current.restart();
    procedureChanged(target);
  }

  static function procedureChanged(target:ViewportPresentationTarget):Void {
    target.clearHover();
    target.requestFrame();
  }

  public function advance(seconds:Float, target:ViewportPresentationTarget):Bool {
    final current = controller;
    if (current == null || target.isSimulationActive()) return false;
    final changed = current.advance(seconds);
    if (changed) {
      target.clearHover();
      target.requestFrame();
    }
    return changed;
  }

  public function setExplode(value:Float, target:ViewportPresentationTarget):Void {
    final current = controller;
    if (current == null || target.isSimulationActive()) return;
    current.setExplode(value);
    target.clearHover();
    target.requestFrame();
  }

  public function setZoom(zoom:Float, target:ViewportPresentationTarget):Void {
    final next = Math.max(0.2, Math.min(8, zoom));
    if (next != target.currentInspectionZoom()) {
      target.setInspectionZoom(next);
      target.bumpLightingRevision();
      target.requestFrame();
    }
  }

  public function isOffsetEditing():Bool return offsetOriginal != null;

  public function cancelOffsetOnSelectionChange(target:ViewportPresentationTarget):Bool
    return offsetOriginal != null && offsetSelectionRevision != target.currentSelectionRevision();

  /** Drag an occurrence along its existing parent-frame direction; new offsets start along parent Z. */
  public function beginOffsetEdit(target:ViewportPresentationTarget, id:Null<String>,
      save:(ExplodeOffset) -> Void):Bool {
    cancelOffsetEdit(target);
    final current = controller;
    if (!target.editingEnabled() || current == null || id == null || !ViewportPresentation.isAssemblyObject(id)) {
      return false;
    }
    final scene = target.sceneSurface();
    final item = scene.sceneObject(id);
    if (item == null) return false;
    final occurrence = ViewportPresentation.occurrenceId(id);
    final draft = ViewportPresentation.offsetDraft(current.record, occurrence, item, scale);
    offsetOriginal = current;
    offsetSelectionRevision = target.currentSelectionRevision();
    offsetDraft = draft;
    offsetSaved = save;
    previewOffset(target, draft.distance);
    prepareFrame(target);
    final initial = result;
    if (initial == null) {
      cancelOffsetEdit(target);
      return false;
    }
    final first = initial.poses.get(occurrence);
    if (first == null) {
      cancelOffsetEdit(target);
      return false;
    }
    final before = [first.x, first.y, first.z];
    final distance = draft.distance;
    previewOffset(target, distance + 1);
    prepareFrame(target);
    final extended = result;
    if (extended == null) {
      cancelOffsetEdit(target);
      return false;
    }
    final second = extended.poses.get(occurrence);
    if (second == null) {
      cancelOffsetEdit(target);
      return false;
    }
    offsetAxis = [second.x - before[0], second.y - before[1], second.z - before[2]];
    previewOffset(target, distance);
    offsetHandleLength = Math.max(target.perspectiveCamera().distance * 0.12,
      Math.max(item.width, Math.max(item.height, item.depth)));
    target.requestFrame();
    return true;
  }

  public function previewOffset(target:ViewportPresentationTarget, distance:Float):Void {
    final original = offsetOriginal;
    final draft = offsetDraft;
    if (original == null || draft == null) return;
    final updatedDraft = ViewportPresentation.withDistance(draft, distance);
    offsetDraft = updatedDraft;
    controller = ViewportPresentation.withOffset(original, updatedDraft);
    revisionKey = "";
    result = null;
    target.bumpLightingRevision();
    target.requestFrame();
  }

  public function cancelOffsetEdit(target:ViewportPresentationTarget):Void {
    if (offsetOriginal != null) controller = offsetOriginal;
    offsetOriginal = null;
    offsetDraft = null;
    offsetSaved = null;
    offsetAxis = [];
    revisionKey = "";
    result = null;
    target.bumpLightingRevision();
    target.requestFrame();
  }

  public function finishOffsetEdit(keep:Bool, target:ViewportPresentationTarget):Void {
    final draft = offsetDraft;
    final save = offsetSaved;
    cancelOffsetEdit(target);
    if (keep && draft != null && save != null) {
      final active = controller;
      if (active != null) {
        active.selectProcedure(null);
        active.setExplode(1);
      }
      save(draft);
    }
  }

  public function offsetHandle(target:ViewportPresentationTarget, width:Float, height:Float):Null<Array<Float>> {
    final draft = offsetDraft;
    if (draft == null || offsetAxis.length != 3) return null;
    final item = ViewportPresentation.occurrenceItem(target.sceneSurface(), draft.select.occurrence);
    if (item == null) return null;
    final pose = activePoseById.get(item.id);
    final at = pose == null ? [item.x, item.y, item.z] : pose.position;
    final camera = target.perspectiveCamera();
    final start = camera.project(at[0], at[1], at[2], width, height);
    final end = camera.project(at[0] + offsetAxis[0] * offsetHandleLength,
      at[1] + offsetAxis[1] * offsetHandleLength,
      at[2] + offsetAxis[2] * offsetHandleLength,
      width,
      height);
    return start == null || end == null ? null : [start.x, start.y, end.x, end.y];
  }

  public function beginOffsetDrag(localX:Float, localY:Float, target:ViewportPresentationTarget):Bool {
    final draft = offsetDraft;
    final handle = offsetHandle(target, target.viewportLayoutWidth(), target.viewportLayoutHeight());
    if (handle == null || draft == null) return false;
    final dx = localX - handle[2];
    final dy = localY - handle[3];
    final ax = handle[2] - handle[0];
    final ay = handle[3] - handle[1];
    if (dx * dx + dy * dy <= 144 && ax * ax + ay * ay > 4) {
      offsetDragAxis = [ax, ay];
      offsetDragDistance = draft.distance;
      return true;
    }
    return false;
  }

  public function dragOffset(deltaX:Float, deltaY:Float, target:ViewportPresentationTarget):Void {
    final ax = offsetDragAxis[0];
    final ay = offsetDragAxis[1];
    final distance = offsetDragDistance + (deltaX * ax + deltaY * ay) / (ax * ax + ay * ay) * offsetHandleLength
      / scale;
    previewOffset(target, Math.max(0, Math.min(1e9, distance)));
  }

  public function paintOffset(canvas:Canvas, width:Float, height:Float, target:ViewportPresentationTarget):Void {
    if (!target.editingEnabled()) return;
    final handle = offsetHandle(target, width, height);
    if (handle == null) return;
    final path = PathBuilder();
    path.moveTo(handle[0], handle[1]).lineTo(handle[2], handle[3]);
    final color = Color.rgba(1, 0.55, 0.1, 1);
    canvas.strokeTransient(path.build(), color, 3);
    canvas.fillRect(Rect(handle[2] - 6, handle[3] - 6, 12, 12), color);
  }

  /** Store authored planes in assembly coordinates, not the view's display frame. */
  public function sourceSections(planes:Array<SectionPlane>):Array<SectionPlane> {
    final current = controller;
    final currentFrame = result;
    return current == null || currentFrame == null ? planes
      : ViewportPresentation.sourceSections(current, currentFrame, planes);
  }

  public function inspectSection(point:Array<Float>, normal:Array<Float>,
      target:ViewportPresentationTarget):Void {
    final onEdit = onSectionEdit;
    if (onEdit == null) throw "Section authoring requires a project document";
    onEdit(sourceSections([{
      occurrence: null,
      point: AssemblyVector(point[0] / scale, point[1] / scale, point[2] / scale),
      normal: AssemblyVector(normal[0], normal[1], normal[2])
    }]));
    target.requestFrame();
  }

  public function flipSection(_target:ViewportPresentationTarget):Void {
    final currentFrame = result;
    final onEdit = onSectionEdit;
    if (currentFrame == null || onEdit == null) return;
    onEdit(sourceSections([for (plane in currentFrame.sections) {
      occurrence: null,
      point: plane.point,
      normal: AssemblyVector(-plane.normal.x, -plane.normal.y, -plane.normal.z)
    }]));
  }

  public function clearSection():Void {
    final onEdit = onSectionEdit;
    if (onEdit != null) onEdit([]);
  }

  public function captureView(target:ViewportPresentationTarget, id:String, label:String):PresentationView {
    prepareFrame(target);
    final current = controller;
    final currentFrame = result;
    if (current == null || currentFrame == null) throw "No assembly presentation to save";
    return ViewportPresentation.captureView(id, label, {
      controller: current,
      frame: currentFrame,
      scene: target.sceneSurface(),
      camera: target.perspectiveCamera(),
      poses: activePoseById,
      scale: scale,
      aspect: target.aspect()
    });
  }

  public function buildControls(target:ViewportPresentationTarget,
      actions:ViewportPresentationControlActions):ViewportPresentationControlsView
    return PresentationControls.buildWithLabel(this, target, actions);

  public function buildViewSelect(target:ViewportPresentationTarget, changed:() -> Void,
      minimum:Float):Null<View>
    return PresentationControls.viewSelect(this, target, changed, minimum);
}
