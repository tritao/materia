package app.ui;

import app.blueprint.FrameAssemblyDrag;
import app.blueprint.MatePickTool;
import app.project.SceneCollision;
import app.project.SceneCollision.SceneCollisionPair;
import app.simulation.MissionOverlayView;
import app.simulation.ViewportRobotAnnotations;
import app.ui.ViewportParameters.ViewportDraft;

import haxeon.ui.core.Component;
import haxeon.ui.core.Key;
import haxeon.ui.style.StyleType;
import materia.project.CanonicalJson;
import std.Observable;
import std.collections.ReadonlyMap;
import std.json.JsonValue;

import app.editor.viewport.PresentationController;
import app.editor.viewport.ViewportClipPlane;
import app.editor.viewport.ViewportClipPlane.SectionClipState;
import app.editor.viewport.ViewportFraming;
import app.editor.viewport.ViewportInputController;
import app.editor.viewport.ViewportOrientationCube;
import app.editor.viewport.ViewportOverlayLayer.ViewportOverlayStack;
import app.editor.viewport.ViewportOverlays;
import app.editor.viewport.ViewportPresentation;
import app.editor.viewport.ViewportSketchOverlay;
import app.model.SceneCadFeatures.SheetCameraTiltTracker;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.presentation.AssemblyPresentation;
import projectkit.presentation.PresentationEvaluator.PresentationCursor;
import projectkit.presentation.PresentationEvaluator.PresentationFrame;

import app.simulation.ApplicationSimulation.SimulationPoseVisual;
import app.simulation.ApplicationSimulation.SimulationRobotVisual;
import app.ui.EditorScene.EditorSceneObject;
import haxeon.editor.ViewportLook;
import haxeon.platform.window.SurfaceFrameStep;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.GraphicsSurface;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Paint.GradientStop;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.ResolvedLayoutItem;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import nativekit.scene.SceneRenderer;
import nativekit.scene.SceneView;
import nativekit.scene.Transform;
import processkit.session.MissionPlayer.MissionOverlay;

/** Interactive SceneKit GPU viewport composited into the editor UI. */
class EditorPerspectiveViewport implements Observable implements std.Disposable {
  /** The kind of the component every viewport mounts. */
  public static final Kind = StyleType("editor-perspective-viewport");

  var cosmeticThreadsVisible:Bool = true;

  public final key:String;
  internal final scene:EditorScene;
  public var selectionTree:Null<EditorSceneTree> = null;
  internal var pressLocalX = 0.0;
  internal var pressLocalY = 0.0;
  internal var pressObjectId = "scene";
  internal var pressButton = -1;
  internal var dragAttempted = false;
  internal final host:UiHostContext;
  // What paint() renders with and last rendered: written while painting, so no build reads them reactively.
  @:unobservable internal var renderer:Null<SceneRenderer> = null;
  final style:LayoutStyle;
  @:unobservable var surface:Null<GraphicsSurface> = null;
  @:unobservable var renderedRevision:String = "";
  @:unobservable var retainedRenderView:Null<SceneView>;
  @:unobservable var retainedRenderViewKey:String = "";
  @:unobservable var retainedFocusView:Null<SceneView>;
  @:unobservable var retainedFocusViewKey:String = "";
  // Input and overlays use layout pixels; the GPU texture can be smaller on large displays.
  @:unobservable internal var viewportWidth:Float = 1.0;
  @:unobservable internal var viewportHeight:Float = 1.0;
  @:unobservable var renderedViewportWidth:Float = 0.0;
  @:unobservable var renderedViewportHeight:Float = 0.0;
  @:unobservable var renderedWidth:Int = 0;
  @:unobservable var renderedHeight:Int = 0;
  @:unobservable var renderedCameraRevision:Int = -1;
  /** Whether the shown image was drawn for a moving camera, which may leave out parts that just came into view. */
  @:unobservable var renderedMoving = false;
  @:unobservable var cameraMovedAt = 0.0;
  /** Whether frames overlap while the camera moves: smoother, but the view trails the pointer by up to a refresh more. */
  #if wasm
  static final overlapsMovingFrames = false;
  #else
  static final overlapsMovingFrames = std.process.Environment.variable("MATERIA_OVERLAP_FRAMES") == "1";
  #end
  @:unobservable var renderedLightingRevision:Int = -1;
  @:unobservable var renderedSliceRevision:Int = -1;
  @:unobservable var renderedSectionClipRevision:Int = -1;
  @:unobservable var renderedHoverRevision:Int = -1;
  /** The scene's colliding and near pairs (COLLISION.md CL8b, CL8c), drawn while editing and simulating. */
  var collisionPairs:Array<SceneCollisionPair> = [];
  var collisionRevision:Int = 0;
  @:unobservable var renderedCollisionRevision:Int = -1;
  var lightingRevision:Int = 0;
  var lightingPreset:Int = 0;
  @:unobservable var renderCount:Int = 0;
  @:unobservable var lastRenderSeconds:Float = 0.0;
  @:unobservable internal var lastViewSetupSeconds:Float = 0.0;
  @:unobservable var totalRenderSeconds:Float = 0.0;
  internal final camera:PerspectiveCamera = PerspectiveCamera();
  @:unobservable final sheetTiltTracker = SheetCameraTiltTracker();
  final overlays:ViewportOverlays;
  internal final sketchOverlay:ViewportSketchOverlay;
  internal final orientationCube:ViewportOrientationCube = ViewportOrientationCube();
  public final sectionClip:SectionClipState = SectionClipState();
  public final overlayLayers:ViewportOverlayStack = ViewportOverlayStack();
  @:unobservable var savedSketchCamera:Null<Array<Float>> = null;
  @:unobservable internal var benchmarkGeometry:Null<ResolvedLayoutItem>;
  @:unobservable internal var benchmarkDragging = false;
  @:unobservable internal var benchmarkX = 0.0;
  @:unobservable internal var benchmarkY = 0.0;
  @:unobservable internal var benchmarkInputs:Array<{
    startedAtSeconds:Float,
    inputMilliseconds:Float,
    yaw:Float,
    pitch:Float,
    orbiting:Bool,
    viewSetupMilliseconds:Float,
    planPrepareMilliseconds:Float
  }> = [];
  /** Route one degree of captured middle-drag through the same UI handlers as desktop input. */
  public function benchmarkOrbitStep(context:haxeon.ui.core.UiContext):Void
    ViewportInputController.benchmarkOrbitStep(this, context);
  public private(set) var presentation:Null<PresentationController>;
  @:unobservable var presentationCenters:Null<ReadonlyMap<String, Array<Float>>>;
  @:unobservable internal var presentationScale = 1.0;
  // Published frame state; changed only by the owner update phase.
  var presentationResult:Null<PresentationFrame>;
  var presentationRevision = "";
  @:unobservable var presentationInputKey = "";
  @:unobservable var presentationInputController:Null<PresentationController>;
  @:unobservable var presentationInputCursor:Null<PresentationCursor>;
  @:unobservable var presentationInputAnimating = false;
  @:unobservable var presentationFrameSerial = 0;
  @:unobservable var presentationPoses:Array<SimulationPoseVisual> = [];
  @:unobservable var presentationPoseById:Map<String, SimulationPoseVisual> = [];
  @:unobservable var presentationCameraDirty = true;
  @:unobservable var presentationTarget:Null<Array<Float>>;
  @:unobservable var presentationCameraView:Null<String>;
  internal var readOnly = false;
  internal var inspectionZoom:Float = 1;
  public var onInspectionZoom:Null<(Float) -> Void> = null;
  /** Section edits go through the document owner so a general plane can survive save/reopen. */
  public var onSectionEdit:Null<(Array<SectionPlane>) -> Void> = null;

  internal var offsetOriginal:Null<PresentationController>;
  var offsetSelectionRevision:Int = -1;
  internal var offsetDraft:Null<ExplodeOffset>;
  var offsetSaved:Null<(ExplodeOffset) -> Void>;
  var offsetAxis:Array<Float> = [];
  internal var offsetDragAxis:Array<Float> = [];
  internal var offsetDragDistance = 0.0;
  internal var offsetHandleLength = 0.0;

  /** Drag an occurrence along its existing parent-frame direction; new offsets start along parent Z. */
  public function beginPresentationOffsetEdit(id:Null<String>, save:(ExplodeOffset) -> Void):Bool {
    cancelPresentationOffsetEdit();
    final controller = presentation;
    if (!editingEnabled() || controller == null || id == null || !ViewportPresentation.isAssemblyObject(id))
      return false;
    final item = scene.object(id);
    if (item == null) return false;
    final occurrence = ViewportPresentation.occurrenceId(id);
    final draft = ViewportPresentation.offsetDraft(controller.record, occurrence, item, presentationScale);
    offsetOriginal = controller;
    offsetSelectionRevision = scene.selectionRevision;
    offsetDraft = draft;
    offsetSaved = save;
    previewPresentationOffset(draft.distance);
    preparePresentationFrame();
    final initial = presentationFrame();
    if (initial == null) {
      cancelPresentationOffsetEdit();
      return false;
    }
    final first = initial.poses.get(occurrence);
    if (first == null) {
      cancelPresentationOffsetEdit();
      return false;
    }
    final before = [first.x, first.y, first.z];
    final distance = draft.distance;
    previewPresentationOffset(distance + 1);
    preparePresentationFrame();
    final extended = presentationFrame();
    if (extended == null) {
      cancelPresentationOffsetEdit();
      return false;
    }
    final second = extended.poses.get(occurrence);
    if (second == null) {
      cancelPresentationOffsetEdit();
      return false;
    }
    offsetAxis = [second.x - before[0], second.y - before[1], second.z - before[2]];
    previewPresentationOffset(distance);
    offsetHandleLength = Math.max(camera.distance * 0.12, Math.max(item.width, Math.max(item.height, item.depth)));
    host.requestFrame();
    return true;
  }
  internal function previewPresentationOffset(distance:Float):Void {
    final original = offsetOriginal;
    final draft = offsetDraft;
    if (original == null || draft == null) return;
    final updatedDraft = ViewportPresentation.withDistance(draft, distance);
    offsetDraft = updatedDraft;
    presentation = ViewportPresentation.withOffset(original, updatedDraft);
    presentationRevision = "";
    presentationResult = null;
    lightingRevision++;
    host.requestFrame();
  }
  public function presentationOffsetEditing():Bool return offsetOriginal != null;

  /** Selection changes dismiss this preview; the host releases any captured handle pointer. */
  public function cancelOffsetOnSelectionChange():Null<PerspectivePointer> {
    if (offsetOriginal == null || offsetSelectionRevision == scene.selectionRevision) return null;
    return cancelDrag();
  }
  public function cancelPresentationOffsetEdit():Void {
    if (offsetOriginal != null) presentation = offsetOriginal;
    offsetOriginal = null;
    offsetDraft = null;
    offsetSaved = null;
    offsetAxis = [];
    presentationRevision = "";
    presentationResult = null;
    lightingRevision++;
    host.requestFrame();
  }
  internal function finishPresentationOffsetEdit(keep:Bool):Void {
    final draft = offsetDraft;
    final save = offsetSaved;
    cancelPresentationOffsetEdit();
    if (keep && draft != null && save != null) {
      final activePresentation = presentation;
      if (activePresentation != null) {
        activePresentation.selectProcedure(null);
        activePresentation.setExplode(1);
      }
      save(draft);
    }
  }
  internal function offsetHandle(width:Float, height:Float):Null<Array<Float>> {
    final draft = offsetDraft;
    if (draft == null || offsetAxis.length != 3) return null;
    final item = ViewportPresentation.occurrenceItem(scene, draft.select.occurrence);
    if (item == null) return null;
    final pose = presentationPoseById.get(item.id);
    final at = pose == null ? [item.x, item.y, item.z] : pose.position;
    final start = camera.project(at[0], at[1], at[2], width, height);
    final end = camera.project(at[0] + offsetAxis[0] * offsetHandleLength,
      at[1] + offsetAxis[1] * offsetHandleLength,
      at[2] + offsetAxis[2] * offsetHandleLength,
      width,
      height);
    return start == null || end == null ? null : [start.x, start.y, end.x, end.y];
  }
  function paintPresentationOffset(canvas:Canvas, width:Float, height:Float):Void {
    if (!editingEnabled()) return;
    final handle = offsetHandle(width, height);
    if (handle == null) return;
    final path = PathBuilder();
    path.moveTo(handle[0], handle[1]).lineTo(handle[2], handle[3]);
    final color = Color.rgba(1, 0.55, 0.1, 1);
    canvas.strokeTransient(path.build(), color, 3);
    canvas.fillRect(Rect(handle[2] - 6, handle[3] - 6, 12, 12), color);
  }

  public function setPresentation(record:Null<AssemblyPresentation>,
      definition:Null<AssemblyDefinition>,
      centers:Null<ReadonlyMap<String, Array<Float>>>,
      scale:Float,
      readOnly:Bool = false):Void {
    // Ordinary editor refreshes rebind the same generated record while the preview owns a temporary controller.
    if (offsetOriginal != null
      && offsetOriginal.matchesSource(record, definition) && !readOnly) {
      return;
    }
    if (offsetOriginal != null) cancelPresentationOffsetEdit();
    this.readOnly = readOnly;
    final current = presentation;
    if (current == null && (record == null || definition == null)) return;
    if (current != null && current.matchesSource(record, definition)) return;
    final next = record == null || definition == null ? null : PresentationController(definition, record);
    if (next != null && current != null && definition != null
      && current.matchesDefinition(definition)) {
      next.retainCursor(current);
    }
    presentation = next;
    presentationCenters = centers;
    presentationScale = scale;
    presentationRevision = "";
    presentationResult = null;
    presentationCameraDirty = true;
    presentationTarget = null;
    lightingRevision++;
    host.requestFrame();
  }
  public function selectPresentationView(id:String):Void {
    if (offsetOriginal != null) cancelPresentationOffsetEdit();
    final controller = presentation;
    if (controller == null) return;
    controller.selectView(id);
    presentationCameraDirty = true;
    presentationTarget = null;
    inspectionZoom = 1;
    clearHover();
    lightingRevision++;
    host.requestFrame();
  }
  public function resetPresentation():Void {
    if (offsetOriginal != null) cancelPresentationOffsetEdit();
    final controller = presentation;
    if (controller == null) {
      resetView();
      return;
    }
    controller.reset();
    // The next frame places the camera; a transition still running would move it away again.
    camera.stopTransition();
    presentationCameraDirty = true;
    presentationTarget = null;
    inspectionZoom = 1;
    orbitPivot = null;
    clearHover();
    lightingRevision++;
    host.requestFrame();
  }
  public var presentationGeometryFingerprint:String = "";
  public var solvePresentationJoints:Null<(Map<String, Float>) -> Map<String, AssemblyFrame>> = null;
  public function selectPresentationProcedure(id:Null<String>):Void {
    if (presentation == null || simulationActive) return;
    presentation.selectProcedure(id);
    if (id != null) presentationControlsExpanded = true;
    presentationProcedureChanged();
  }
  public function nextPresentationStep():Void {
    if (presentation == null || simulationActive) return;
    presentation.next();
    presentationProcedureChanged();
  }
  public function previousPresentationStep():Void {
    if (presentation == null || simulationActive) return;
    presentation.previous();
    presentationProcedureChanged();
  }
  public function restartPresentationProcedure():Void {
    if (presentation == null || simulationActive) return;
    presentation.restart();
    presentationProcedureChanged();
  }
  function presentationProcedureChanged():Void {
    clearHover();
    host.requestFrame();
  }
  public function advancePresentation(seconds:Float):Bool {
    final controller = presentation;
    if (controller == null || simulationActive) return false;
    final changed = controller.advance(seconds);
    if (changed) {
      clearHover();
      host.requestFrame();
    }
    return changed;
  }
  /** Session-only disclosure; keep the default viewport clear for inspecting the assembly. */
  public var presentationControlsExpanded:Bool = false;
  public function presentationControlsEnabled():Bool return !simulationActive;
  public function setPresentationExplode(value:Float):Void {
    if (presentation == null || simulationActive) return;
    presentation.setExplode(value);
    clearHover();
    host.requestFrame();
  }
  public function presentationZoom():Float return inspectionZoom;
  public function setPresentationZoom(zoom:Float):Void {
    final next = Math.max(0.2, Math.min(8, zoom));
    if (next != inspectionZoom) {
      inspectionZoom = next;
      lightingRevision++;
      host.requestFrame();
    }
  }
  public function capturePresentationView(id:String, label:String):PresentationView {
    preparePresentationFrame();
    final controller = presentation;
    final frame = presentationResult;
    if (controller == null || frame == null) throw "No assembly presentation to save";
    return ViewportPresentation.captureView(id, label, controller, frame, scene, camera, presentationPoseById,
      presentationScale, aspect());
  }
  /** Read-only result of the last owner preparation; safe inside reactive builds. */
  public function presentationFrame():Null<PresentationFrame> {
    return presentationResult;
  }
  /** Owner-thread update phase, before any reactive UI build or retained patch. */
  public function preparePresentationFrame():Void {
    if (draftTool()?.preparePreview() == true) host.requestFrame();
    scene.prepareFrame(cosmeticThreadsVisible);
    updatePresentation();
    updatePresentationCamera();
    applyPendingViewCamera();
  }
  function updatePresentation():Void {
    final controller = presentation;
    if (controller == null) {
      presentationResult = null;
      presentationPoses = [];
      presentationPoseById = [];
      return;
    }
    final cursor = controller.cursor;
    final animating = controller.animating;
    final key = scene.visualRevision + ":" + runtimeRevision + ":" + simulationActive
      + ":" + presentationGeometryFingerprint;
    if (presentationResult != null && key == presentationInputKey && controller == presentationInputController
      && cursor == presentationInputCursor && animating == presentationInputAnimating) {
      return;
    }
    final flat = AssemblyDefinitionFlattener.flattenView(controller.definition);
    final solved = ViewportPresentation.solvedFrames(scene, flat, presentationCenters, presentationScale,
      simulationActive ? simulationPoseById : null);
    var result = controller.evaluate(solved, presentationGeometryFingerprint, simulationActive);
    if (result.jointOverrides.keys().hasNext()) {
      final solve = solvePresentationJoints;
      if (solve == null) throw "Procedure joint motions require an engineering pose provider";
      result = controller.evaluate(solve(result.jointOverrides), presentationGeometryFingerprint, simulationActive);
    }
    final nextPoses = ViewportPresentation.scenePoses(scene, flat, result, presentationCenters, presentationScale);
    final nextPoseById:Map<String, SimulationPoseVisual> = [];
    for (pose in nextPoses) nextPoseById.set(pose.id, pose);
    if (simulationActive) {
      for (live in simulationPoses) {
        if (!nextPoseById.exists(live.id)) {
          nextPoseById.set(live.id, live);
          nextPoses.push(live);
        }
      }
    }
    presentationPoses = nextPoses;
    presentationPoseById = nextPoseById;
    presentationResult = result;
    simulationTransforms.clear();
    simulationTransformCount = 0;
    presentationInputKey = key;
    presentationInputController = controller;
    presentationInputCursor = cursor;
    presentationInputAnimating = animating;
    presentationRevision = key + ":" + ++presentationFrameSerial;
  }
  @:unobservable var editPoses:Null<Array<SimulationPoseVisual>>;
  var editPoseRevision = 0;

  /** A gesture owns this display override until release. The document and scene stay unchanged. */
  public function previewPlacement(poses:Null<Array<SimulationPoseVisual>>):Void {
    editPoses = poses;
    editPoseRevision++;
    host.requestFrame();
  }

  internal function displayPoses():Null<Array<SimulationPoseVisual>> {
    final preview = editPoses;
    if (preview != null && !simulationActive && presentation == null) return preview;
    return presentation == null ? (simulationActive ? simulationPoses : null) : presentationPoses;
  }
  function presentationHidden(id:String):Bool {
    final frame = presentationResult;
    return frame != null && frame.visibility.get(ViewportPresentation.occurrenceId(id)) == Hidden;
  }
  function applyPresentation(view:SceneView):Void {
    final frame = presentationResult;
    if (frame != null) ViewportPresentation.apply(view, scene, frame, readOnly);
  }
  function updatePresentationCamera():Void {
    final frame = presentationResult;
    if (frame == null) return;
    // Step transport changes geometry, not camera intent. Reframe only on an explicit
    // view change/reset; framing moving or disappearing parts causes camera jumps.
    final reframe = presentationCameraDirty || presentationTarget == null || presentationCameraView != frame.view;
    if (!reframe) {
      if (frame.camera is Frame(_, _, _, _)) {
        return;
      }
    }
    final controller = presentation;
    if (controller == null) return;
    final focus = ViewportPresentation.focus(frame.camera, scene, controller.definition, presentationPoseById,
      presentationScale,
      item -> !scene.isVisible(item.id) || presentationHidden(item.id) ? null : displayBounds(item));
    if (focus == null) return;
    final point = focus.point;
    final previous = presentationTarget;
    if (reframe || previous == null) {
      camera.setAngle(focus.yaw, focus.pitch);
      camera.setTarget(point[0],
        point[1],
        point[2],
        Math.max(0.0001,
        focus.span * 0.5 / Math.tan(nativekit.scene.PerspectiveCamera.FOV_Y * Math.PI / 360) * 1.15 * Math.max(1,
        1 / aspect())));
      presentationCameraDirty = false;
    } else {
      final dx = point[0] - previous[0];
      final dy = point[1] - previous[1];
      final dz = point[2] - previous[2];
      camera.setTarget(camera.targetX + dx, camera.targetY + dy, camera.targetZ + dz, camera.distance);
      if (orbitPivot != null) {
        orbitPivot[0] += dx;
        orbitPivot[1] += dy;
        orbitPivot[2] += dz;
      }
    }
    presentationTarget = point;
    presentationCameraView = frame.view;
  }
  internal function inspectionLensScale():Float {
    if (!readOnly) return 1;
    final fov = Math.max(5, Math.min(110, nativekit.scene.PerspectiveCamera.FOV_Y * inspectionZoom));
    return Math.tan(fov * Math.PI / 360) / Math.tan(nativekit.scene.PerspectiveCamera.FOV_Y * Math.PI / 360);
  }
  public var parameters:Null<ViewportParameters>;
  internal static inline final PARAMETER_DRAG = 10;
  internal var parameterRevision = 0;
  function parameterKey():String return parameterRevision + ":" + (parameters?.key() ?? "");
  internal var navigationPointer:Null<Int> = null;
  internal var navigationMode:Int = 0;
  /** Last surface pivot, retained for empty-space drags and fixed during each gesture. */
  internal var orbitPivot:Null<Array<Float>> = null;
  /** When the last touchpad orbit scroll arrived, in platform seconds; a longer pause starts a new gesture. */
  internal var touchpadOrbitAt = Math.NEGATIVE_INFINITY;
  internal static inline final TOUCHPAD_GESTURE_PAUSE = 0.25;
  /** Called with window coordinates when a right click (a press that neither dragged nor flew) asks for the context menu. */
  public var onContextMenu:Null<(Float, Float) -> Void> = null;
  internal final flyKeys:Map<Int, Bool> = Map();
  internal var flyFast:Bool = false;
  internal var sketchDragRevision:Int = 0;
  internal var pointerX:Float = 0.0;
  internal var pointerY:Float = 0.0;
  internal var pointerStartX:Float = 0.0;
  internal var pointerStartY:Float = 0.0;
  internal var pointerMoved:Bool = false;
  internal var hoveredObjectId:Null<String> = null;
  internal var hoveredFaceIndex:Int = -1;
  internal var hoverRevision:Int = 0;
  /** Where the cursor last was over the viewport (viewport coordinates), so the hover can be tested again when the scene changes under it. */
  internal var cursorInside:Bool = false;
  internal var cursorX:Float = 0.0;
  internal var cursorY:Float = 0.0;
  @:unobservable internal var hoverSceneRevision:Int = -1;
  internal var objectDrag:Null<PerspectiveSceneDrag> = null;
  /** An IK drag of a joint-driven part: the pressed point follows a screen-parallel plane. */
  internal var assemblyDrag:Null<FrameAssemblyDrag> = null;
  internal var assemblyDragPlane:Array<Float> = [0.0, 0.0, 0.0, 0.0, 0.0, 1.0];
  internal var assemblyDragRevision:Int = 0;
  /** The face mate being picked (see `MatePickTool`), or null. */
  internal var matePick:Null<MatePickTool> = null;
  internal var matePickRevision:Int = 0;
  internal var extrusionPick:Null<(String, Array<Float>) -> Bool> = null;
  internal var extrusionPickCancelled:Null<() -> Void> = null;
  internal var pointPickPrompt:String = "Pick a profile mounting surface (Esc cancels)";
  /** A sketch tool gesture is in progress (navigation mode 4): the press went to the active sketch tool, and its moves and release do. */
  internal var sketchGesture:Bool = false;
  @:unobservable internal var lastPartClick:Null<{
    step:cadkit.parametric.DocumentHxon.HxonTimelineStep,
    face:Int,
    x:Float,
    y:Float,
    time:Float
  }>;
  /** The last press that went to a sketch tool (seconds, viewport pixels), to tell a double click. */
  @:unobservable internal var sketchLastPressTime:Float = -1.0;
  @:unobservable internal var sketchLastPressX:Float = 0.0;
  @:unobservable internal var sketchLastPressY:Float = 0.0;
  /** The last pointer position a sketch tool saw (viewport pixels), for a release that comes without one. */
  @:unobservable internal var sketchPointerX:Float = 0.0;
  @:unobservable internal var sketchPointerY:Float = 0.0;
  /** A dimension label being dragged (navigation mode 6): which, where the drag began in sketch units, and the label's offset then. */
  @:unobservable internal var labelDragId:Null<String> = null;
  @:unobservable internal var labelDragStart:Null<app.editor.sketch.SketchViewportInput.SketchViewportPoint> = null;
  @:unobservable internal var labelDragOrigin:Array<Float> = [0.0, 0.0];
  var sliceEnabled:Bool = false;
  var sliceRevision:Int = 0;
  internal var gridSnapEnabled:Bool = false;
  internal var gridStep:Float = app.editor.chrome.EditorGrid.STEP;
  var gridVisible:Bool = true;
  internal var simulationActive:Bool = false;
  /** Samples per pixel the editor asked for, and what the renderer was last given. */
  var sampleCountRequested:Int = 1;
  @:unobservable var sampleCountEffective:Int = 1;
  @:unobservable var sampleCountMaximum:Int = 1;
  /** The scene image the surface shows, by graphics-image id, and whether queued steps may replace it. */
  @:unobservable var shownImageId:Int = 0;
  @:unobservable var awaitingImage:Bool = false;
  @:unobservable var gpuExhausted:Bool = false;
  @:unobservable var budgetMessage:Null<haxeon.ui.TextLayout>;
  @:unobservable var renderedSampleCount:Int = 0;
  @:unobservable var runtimeRevision:Int = 0;
  var simulationPoses:Array<SimulationPoseVisual> = [];
  // Resolve each displayed pose once per simulation presentation, shared by clipping and framing.
  var simulationPoseById:Map<String, SimulationPoseVisual> = Map();
  var simulationTransforms:Map<String, Transform> = Map();
  final simulationTransformScratch:Array<Transform> = [];
  @:unobservable var simulationTransformCount:Int = 0;
  final clipBoundsScratch:Array<Array<Float>> = [];
  final clipBounds:Array<Array<Float>> = [];
  @:unobservable var clipBoundsRevision:String = "";
  @:unobservable var focusDepthKey:String = "";
  @:unobservable var focusDepth:Float = 0.0;
  @:unobservable var pendingViewState:Null<app.editor.viewport.ViewportState> = null;
  var robotVisuals:Array<SimulationRobotVisual> = [];
  var annotationRobots:Array<app.simulation.ViewportRobotAnnotations.ViewportRobotAnnotation> = [];
  final missionOverlay = MissionOverlayView();
  var overlaysVisible:Bool = true;
  var annotations = ViewportAnnotations();
  var annotationSourceRevision:String = "";

  public function setCosmeticThreads(visible:Bool):Void {
    if (visible == cosmeticThreadsVisible) return;
    cosmeticThreadsVisible = visible;
    runtimeRevision++;
    host.requestFrame();
  }

  final accessibleName:String;

  /** `accessibleName` tells a second 3D view apart from the main one. */
  public function new(key:String, scene:EditorScene, host:UiHostContext, ?style:LayoutStyle,
      accessibleName:String = "Scene perspective GPU view") {
    this.key = key;
    this.accessibleName = accessibleName;
    this.scene = scene;
    this.host = host;
    overlays = ViewportOverlays(scene, camera);
    sketchOverlay = ViewportSketchOverlay(scene, camera, host);
    this.style = style ?? defaultStyle();
  }

  public function lightingPresetId():Int return lightingPreset;

  /** Asks for this many samples per pixel; the GPU may support fewer, and one turns anti-aliasing off. */
  public function setSampleCount(requested:Int):Void {
    if (requested < 1 || requested == sampleCountRequested) return;
    sampleCountRequested = requested;
  }

  /** Samples per pixel the last render used. */
  public function sampleCount():Int return sampleCountEffective;

  /** Whether this GPU can render the viewport with `samples` samples per pixel, as far as its renders have shown. */
  public function supportsSamples(samples:Int):Bool return samples <= sampleCountMaximum;

  /** Revision key for state that changes the retained viewport presentation. */
  public function presentationKey():String {
    return scene.visualRevision + ":" + parameterKey() + ":" + camera.revision + ":" + lightingRevision + ":"
      + sliceRevision + ":" + sectionClip.revision + ":"
      + sketchDragRevision + ":" + scene.sketchRevision() + ":" + scene.sketchPreviewRevision() + ":"
      + assemblyDragRevision + ":" + matePickRevision + ":"
      + presentationRevision + ":" + hoverRevision + ":" + orientationCube.revision + ":" + overlayLayers.key()
      + ":orbit:" + orbiting() + ":"
      + gridVisible
      + ":" + gridStep + ":" + sampleCountRequested + ":" + collisionRevision;
  }

  public function setLightingPreset(preset:Int):Void {
    if (preset < 0 || preset > 2 || preset == lightingPreset) return;
    lightingPreset = preset;
    lightingRevision++;
  }

  @:unobservable var paintNodeId:Null<haxeon.ui.core.NodeId>;
  @:unobservable var paintNode:Null<RenderNode>;
  @:unobservable var submittedPaintKey:Null<String>;

  /** Invalidate only the display list; an unmounted binding needs the owner's ordinary UI rebuild. */
  public function updateRetainedPaint():Bool {
    final nextKey = paintKey();
    // With a dedicated render thread the first UI paint can precede GPU creation.
    // Invalidate that retained background once the renderer can be borrowed.
    final ready = renderer == null && host.gpuRendererId != 0;
    if (renderedMoving) host.requestFrame();
    if (!ready && submittedPaintKey == nextKey && !restImageDue() && !renderedImageArrived()) return true;
    final built = paintNode;
    if (built == null) return false;
    final current = RenderNode.latest(built);
    // A node no longer in the tree is not drawn: the owner's rebuild has to make a new one.
    if (current.parent == null) return false;
    current.invalidatePaint();
    submittedPaintKey = nextKey;
    return true;
  }

  function paintKey():String return "perspective:" + scene.visualRevision + ":" + parameterKey() + ":" + runtimeRevision
    + ":"
    + presentationRevision + ":" + scene.part?.overlaySketch?.id
    + ":cosmetic:" + cosmeticThreadsVisible + ":overlays:" + overlaysVisible + ":annotations:" + annotations.key() + ":"
    + annotationSourceRevision
    + ":" + sliceRevision + ":" + sectionClip.revision + ":" + sketchDragRevision + ":" + scene.sketchRevision() + ":"
    + scene.sketchPreviewRevision()
    + ":" + assemblyDragRevision + ":hover:" + hoverRevision + ":" + orientationCube.revision + ":"
    + overlayLayers.key() + ":" + camera.revision
    + ":orbit:" + orbiting() + ":light:" + lightingRevision + ":aa:" + sampleCountRequested + ":" + renderedWidth
    + "x" + renderedHeight + ":grid:" + gridVisible + ":" + gridStep + ":collisions:" + collisionRevision;

  /**
   * Places the viewport at its key, as a component kept while this same viewport describes it again: what it draws
   * changes its paint (`updateRetainedPaint`), not its build.
   */
  public function view():View
    return PerspectiveViewportView(this);

  public function build(context:BuildContext):ViewRoot
    return context.buildKeyed(Key(key), PerspectiveViewportComponent(this));

  /** The viewport's node, built in its component's scope. */
  internal function render(context:BuildContext):ViewRoot {
    final id = context.rootId("perspective");
    final node = context.createNode(id, LayoutVisualKind.Custom, style);
    node.onResolved(geometry -> {
      // One viewport can be shown in more than one place over time (a dock and an overlay), and a place that keeps its
      // node shows it again without building: the image laid out last is the one paint patches, and it repaints, since
      // what it drew last is from before it was hidden.
      if (paintNode != node) {
        paintNodeId = id;
        paintNode = node;
        submittedPaintKey = std.reactive.ReactiveRuntime.withoutTracking(paintKey);
        node.invalidatePaint();
      }
      benchmarkGeometry = geometry;
      updateViewportSize(geometry.width, geometry.height);
    });
    node.hitTestSelf = true;
    node.focusable = true;
    node.semantics = Semantics(AccessibilityRole.Image, accessibleName);
    // The owner reconciles paint every frame before building; reading the key here would rebuild the panel holding the
    // viewport for every camera move, hover or collision change.
    submittedPaintKey = std.reactive.ReactiveRuntime.withoutTracking(paintKey);
    paintNodeId = id;
    paintNode = node;
    final fonts = context.fonts;
    node.onPaint((canvas, bounds) -> {
      paint(canvas, bounds);
      if (!gpuExhausted && activeMatePick() == null && editingEnabled() && offsetOriginal == null
        && parameters != null) {
        parameters.paint(canvas, fonts, camera, bounds.width, bounds.height);
      }
      if (!gpuExhausted && !simulationActive)
        overlayLayers.paint(canvas, fonts, camera, bounds.width, bounds.height);
      if (!gpuExhausted && !readOnly && !simulationActive)
        orientationCube.paint(canvas, fonts, camera, bounds.width, bounds.height);
    });
    ViewportInputController.installNavigation(this, node);
    return node;
  }

  function updateViewportSize(width:Float, height:Float):Void {
    viewportWidth = Math.max(1.0, width);
    viewportHeight = Math.max(1.0, height);
  }

  function paint(canvas:Canvas, geometry:ResolvedLayoutItem):Void {
    updateViewportSize(geometry.width, geometry.height);
    ensureRenderer();
    final width = Math.max(1.0, Math.min(2048.0, Math.ceil(geometry.width))).toInt();
    final height = Math.max(1.0, Math.min(2048.0, Math.ceil(geometry.height))).toInt();
    final displayRevision = editPoseRevision + ":" + scene.visualRevision + ":" + runtimeRevision + ":"
      + presentationRevision + ":" + previewKey();
    final activeRenderer = renderer;
    if (renderedCameraRevision != camera.revision) cameraMovedAt = haxeon.platform.app.PlatformClock.now();
    if (activeRenderer != null && ((surface == null && !gpuExhausted) || renderedRevision != displayRevision
      || renderedCameraRevision != camera.revision || restImageDue() || renderedLightingRevision != lightingRevision
      || renderedSliceRevision != sliceRevision || renderedSectionClipRevision != sectionClip.revision
      || renderedSampleCount != sampleCountRequested || renderedHoverRevision != hoverRevision
      || renderedCollisionRevision != collisionRevision || width != renderedWidth || height != renderedHeight
      || viewportWidth != renderedViewportWidth || viewportHeight != renderedViewportHeight)) {
      final started = std.time.Clock.unixTime();
      fitCameraClipRange();
      final view = prepareRenderView(camera.viewProjection(aspect(),
        -1,
        -1,
        !readOnly ? 0 : Math.max(5, Math.min(110, nativekit.scene.PerspectiveCamera.FOV_Y * inspectionZoom))));

      final moving = cameraMoving();
      view.setCameraMoving(moving);
      if (moving) host.overlapFrames = overlapsMovingFrames;
      else if (renderedMoving) host.overlapFrames = false;
      lastViewSetupSeconds = std.time.Clock.unixTime() - started;
      // The scene renders on the render executor, ahead of this frame's UI: the step re-renders the image the surface
      // below shows, so the frame draws what it queued. The image is transparent wherever there is no geometry, so the
      // gradient shows through.
      final changes = scene.takeRenderChanges();
      var step:SurfaceFrameStep;
      {
        defer changes?.dispose();
        step = activeRenderer.renderImageStep(scene.renderSnapshot(),
          view, width, height, sampleCountRequested, 0.0, 0.0, 0.0, 0.0, changes);
      }
      host.submitFrameStep(step);
      renderedRevision = displayRevision;
      renderedCameraRevision = camera.revision;
      renderedMoving = moving;
      renderedLightingRevision = lightingRevision;
      renderedSliceRevision = sliceRevision;
      renderedSectionClipRevision = sectionClip.revision;
      renderedSampleCount = sampleCountRequested;
      renderedHoverRevision = hoverRevision;
      renderedCollisionRevision = collisionRevision;
      renderedViewportWidth = viewportWidth;
      renderedViewportHeight = viewportHeight;
      renderedWidth = width;
      renderedHeight = height;
      lastRenderSeconds = std.time.Clock.unixTime() - started;
      totalRenderSeconds += lastRenderSeconds;
      renderCount++;
    }
    if (renderer != null) showRenderedImage();
    if (renderer == null || awaitingImage || renderedMoving) host.requestFrame();
    canvas.fillLinearGradientRect(Rect(0, 0, geometry.width, geometry.height),
      0.0,
      0.0,
      0.0,
      geometry.height,
      [GradientStop(0.0, ViewportBackground.top()), GradientStop(1.0, ViewportBackground.bottom())]);
    if (gpuExhausted) {
      var message = budgetMessage;
      if (message == null) {
        message = haxeon.ui.TextLayout.create(host.fonts,
          "3D view exceeded GPU capacity. Hide some objects to retry.", 280.0, haxeon.ui.TextStyle(14.0));
        message.setColor(Color.rgba(0.45, 0.15, 0.08, 1));
        budgetMessage = message;
      }
      canvas.drawText(message, 20, 64);
      return;
    }
    if (gridVisible && gridStep > 0.0) overlays.paintWorkplane(canvas, gridStep, geometry.width, geometry.height);
    if (surface != null) canvas.drawSurface(surface, Rect(0, 0, geometry.width, geometry.height));
    paintSensors(canvas, geometry.width, geometry.height);
    if (simulationActive && overlaysVisible) missionOverlay.paint(canvas, camera, geometry.width, geometry.height);
    paintCollisions(canvas, geometry.width, geometry.height);
    final drag = assemblyDrag;
    if (drag != null) overlays.paintAssemblyDrag(canvas, drag, geometry.width, geometry.height);
    paintPresentationOffset(canvas, geometry.width, geometry.height);
    final segments = scene.partEdgeSegments;
    if (segments != null && segments.length > 0) {
      overlays.paintPartEdges(canvas, scene.requiredObject(scene.selectedId), segments, geometry.width,
        geometry.height);
    }
    sketchOverlay.paint(canvas, geometry.width, geometry.height, gridVisible, sketchPointerX, sketchPointerY);
    if (orbiting()) overlays.paintOrbitPivot(canvas, orbitPivot, geometry.width, geometry.height);
  }

  /**
   * Shows the image the scene renderer last rendered. A step renders into the image already shown, so a new image only
   * arrives with the first render and a new size; while steps are queued, `updateRetainedPaint` watches for it.
   */
  function showRenderedImage():Void {
    final activeRenderer = renderer;
    if (activeRenderer == null) return;
    final rendered = activeRenderer.renderedImage();
    gpuExhausted = rendered.exhausted;
    sampleCountEffective = rendered.sampleCount;
    sampleCountMaximum = rendered.maxSampleCount;
    watchRenderedImage(rendered.pending);
    final image = rendered.image;
    if (image == null) return;
    final id = image.nativeHandle().rawValue;
    if (id == shownImageId) {
      image.dispose();
      return;
    }
    final next = GraphicsSurface.fromImage(image);
    image.dispose();
    surface?.dispose();
    surface = next;
    shownImageId = id;
  }

  // The host can sleep before the first image or a resized image arrives.
  // Keep polling only while the render executor still has queued work.
  function watchRenderedImage(pending:Bool):Void {
    awaitingImage = pending;
    if (pending) host.requestFrame();
  }

  /** Whether the renderer has an image this viewport does not show yet; queries it only while steps are queued. */
  function renderedImageArrived():Bool {
    if (!awaitingImage || renderer == null) return false;
    final rendered = renderer.renderedImage();
    awaitingImage = rendered.pending;
    if (awaitingImage) host.requestFrame();
    final image = rendered.image;
    final statusChanged = rendered.exhausted != gpuExhausted;
    if (image == null) return statusChanged;
    final arrived = statusChanged || image.nativeHandle().rawValue != shownImageId;
    image.dispose();
    return arrived;
  }

  function flying():Bool return ViewportInputController.flying(this);

  /** Advance held-key motion once per host frame, independently of key repeat. */
  public function advanceNavigation(deltaSeconds:Float):Void
    ViewportInputController.advanceNavigation(this, deltaSeconds);

  function orbiting():Bool return ViewportInputController.orbiting(this);

  /** Whether a drag moved the camera just now. A pause this short between pointer moves is still one movement. */
  function cameraMoving():Bool
    return navigationPointer != null && haxeon.platform.app.PlatformClock.now() - cameraMovedAt < 0.1;

  /** Whether the camera came to rest on an image drawn for a moving one: every part belongs in the next. */
  function restImageDue():Bool return renderedMoving && !cameraMoving();

  public function diagnosticState():JsonValue return CanonicalJson.toJsonValue({
    width: renderedWidth,
    height: renderedHeight,
    viewportWidth: viewportWidth,
    viewportHeight: viewportHeight,
    composition: "gpu-surface",
    renders: renderCount,
    sampleCount: sampleCountEffective,
    cpuTransferBytes: 0,
    benchmarkInputs: benchmarkInputs,
    lastRenderMilliseconds: lastRenderSeconds * 1000.0,
    averageRenderMilliseconds: renderCount == 0 ? 0.0 : totalRenderSeconds * 1000.0 / renderCount,
    orbitPivot: orbitPivot,
    sections: presentationResult == null ? [] : presentationResult.sections,
    camera: {
      targetX: camera.targetX,
      targetY: camera.targetY,
      targetZ: camera.targetZ,
      yaw: camera.yaw,
      pitch: camera.pitch,
      distance: camera.distance
    }
  });

  public function sectionActive():Bool {
    final frame = presentationFrame();
    return frame != null && frame.sections.length > 0;
  }
  public function inspectObject(id:String):Void {
    preparePresentationFrame();
    final item = scene.object(id);
    if (item == null) throw "No displayed part for this axis";
    final bounds = displayBounds(item);
    final x = (bounds[0] + bounds[3]) / 2;
    final y = (bounds[1] + bounds[4]) / 2;
    final z = (bounds[2] + bounds[5]) / 2;
    final normal = camera.viewDirection();
    camera.frame(x,
      y,
      z,
      Math.max(0.08, bounds[3] - bounds[0]),
      Math.max(0.08, bounds[4] - bounds[1]),
      Math.max(0.08, bounds[5] - bounds[2]),
      aspect());
    if (onSectionEdit == null) throw "Section authoring requires a project document";
    onSectionEdit(sourceSections([{
      occurrence: null,
      point: AssemblyVector(x / presentationScale, y / presentationScale, z / presentationScale),
      normal: AssemblyVector(-normal[0], -normal[1], -normal[2])
    }]));
    host.requestFrame();
  }
  /** Store authored planes in assembly coordinates, not the view's display frame. */
  function sourceSections(planes:Array<SectionPlane>):Array<SectionPlane> {
    final controller = presentation;
    final frame = presentationFrame();
    return controller == null || frame == null ? planes
      : ViewportPresentation.sourceSections(controller, frame, planes);
  }
  public function clearSection():Void {
    if (onSectionEdit != null) onSectionEdit([]);
  }
  public function flipSection():Void {
    final frame = presentationFrame();
    if (frame == null || onSectionEdit == null) return;
    onSectionEdit(sourceSections([for (plane in frame.sections) {
      occurrence: null, point: plane.point,
      normal: AssemblyVector(-plane.normal.x, -plane.normal.y, -plane.normal.z)
    }]));
  }
  function sectionView(view:SceneView):SceneView {
    applyPresentation(view);
    final frame = presentationResult;
    if (frame != null) {
      for (plane in frame.sections) {
        final n = plane.normal;
        final p = plane.point;
        view.addClipPlane(n.x, n.y, n.z, -presentationScale * (n.x * p.x + n.y * p.y + n.z * p.z));
      }
    }
    applyClipPlane(view);
    return view;
  }

  static inline final CAMERA_TRANSITION_SECONDS = 0.35;

  /** Steps a camera transition; call once per frame before the view is built. True while it is still moving. */
  public function advanceCamera():Bool {
    var moving = camera.advance(std.time.Clock.unixTime());
    if (tiltToNewSheet()) moving = true;
    if (moving) host.requestFrame();
    return moving;
  }

  /** A view closer than this to a sheet's normal (the cosine of 20 degrees) hardly shows its thin side faces. */
  static inline final FACING_SHEET = 0.94;

  /**
   * Drawing a sheet's outline leaves the view looking straight at it, which hides the side faces a flange starts from.
   * A new sheet base seen that way turns the view to an angle, once. Any other view is the user's own and stays.
   */
  function tiltToNewSheet():Bool {
    final item = scene.object(scene.selectedId);
    final normal = sheetTiltTracker.pendingNormal(scene, camera.animating(),
      item == null || presentation != null || simulationActive);
    if (normal == null || item == null) return false;
    final backward = camera.viewDirection();
    if (Math.abs(backward[0] * normal.x + backward[1] * normal.y + backward[2] * normal.z) < FACING_SHEET) return false;
    final start = camera.state();
    tiltCamera(backward);
    final bounds = displayBounds(item);
    orbitPivot = null;
    camera.frame((bounds[0] + bounds[3]) / 2, (bounds[1] + bounds[4]) / 2, (bounds[2] + bounds[5]) / 2,
      bounds[3] - bounds[0], bounds[4] - bounds[1], bounds[5] - bounds[2], aspect());
    final goal = camera.state();
    camera.restore(start);
    camera.transitionTo(goal, CAMERA_TRANSITION_SECONDS, std.time.Clock.unixTime());
    return true;
  }

  /**
   * Turns a camera looking along a plane's normal to a three-quarter view of it, `backward` being the direction from
   * its focus to its eye. The eye moves to the right, and up; one looking straight down or up has no such way, and
   * moves towards the bottom of the picture. From straight above with X to the right this is the reset view's angle.
   */
  function tiltCamera(backward:Array<Float>):Void {
    final rightX = -Math.sin(camera.yaw);
    final rightY = Math.cos(camera.yaw);
    // The top of the picture, which is backward x right.
    final upX = -backward[2] * rightY;
    final upY = backward[2] * rightX;
    final upZ = backward[0] * rightY - backward[1] * rightX;
    final across = 0.48;
    final along = Math.abs(backward[2]) > 0.7 ? -0.7 : 0.5;
    final away = 0.54;
    camera.lookAlong(-(backward[0] * away + rightX * across + upX * along),
      -(backward[1] * away + rightY * across + upY * along), -(backward[2] * away + upZ * along));
  }

  public function cameraAnimating():Bool return camera.animating();

  /** Changes with every step of a camera transition, so a cached panel holding the viewport is rebuilt (and repainted) while it moves. */
  public function animationRevision():Int return camera.animating() ? camera.revision : 0;

  /**
   * Slice: while sketching, the part of the model between the camera and the sketch plane is cut away, so the geometry behind the plane
   * can be seen and snapped to. It is one clip plane in every render and pick view (the renderer clips per fragment).
   */
  public function isSliced():Bool return sliceEnabled && scene.hasActiveSketchEdit();

  public function toggleSlice():Void {
    sliceEnabled = !sliceEnabled;
    sliceRevision++;
    sketchDragRevision++;
    host.requestFrame();
  }

  /** Enable an interactive world-axis section plane (0=X, 1=Y, 2=Z) around the current view focus. */
  public function setSectionPlane(axis:Int = 2, offsetMetres:Float = 0.0, flipped:Bool = false):Void {
    sectionClip.enable(axis, offsetMetres, flipped);
    host.requestFrame();
  }

  /** Disable the interactive section plane. */
  public function clearSectionPlane():Void {
    sectionClip.disable();
    host.requestFrame();
  }

  /** Active GPU clip plane for the current viewport state (sketch Slice takes precedence over section clip). */
  public function activeClipPlane():Null<ViewportClipPlane> {
    if (isSliced()) {
      final space = scene.sketchSpace();
      if (space == null) return null;
      final normal = space.worldNormal();
      final origin = space.toWorld(0, 0);
      final eye = camera.eyePosition();
      return ViewportClipPlane.keepingBehindCamera(origin.x, origin.y, origin.z, normal.x, normal.y, normal.z,
        eye[0], eye[1], eye[2], 1e-4);
    }
    if (sectionClip.active) {
      return sectionClip.clipPlane(camera.targetX, camera.targetY, camera.targetZ);
    }
    return null;
  }

  function applyClipPlane(view:SceneView):Void {
    final clip = activeClipPlane();
    clip?.apply(view);
  }

  public function isOrthographic():Bool return camera.orthographic;

  /** Switches between perspective and parallel projection, keeping the framing. */
  public function toggleOrthographic():Void {
    camera.setOrthographic(!camera.orthographic);
    sketchDragRevision++;
    host.requestFrame();
  }

  function draftTool():Null<ViewportDraft> return parameters as? ViewportDraft;

  function visiblePreview():Null<ViewportDraft>
    return activeMatePick() == null && editingEnabled() && offsetOriginal == null ? draftTool() : null;

  function previewKey():String return visiblePreview()?.previewKey() ?? "";

  function renderViewKey():String {
    return editPoseRevision + ":" + scene.visualRevision + ":" + scene.selectionRevision + ":" + runtimeRevision + ":"
      + simulationActive
      + ":" + presentationRevision + ":" + lightingRevision + ":" + sliceRevision + ":" + sectionClip.revision + ":"
      + camera.orthographic + ":"
      + scene.hasActiveSketchEdit() + ":" + hoverRevision + ":" + collisionRevision
      + ":" + cosmeticThreadsVisible + ":" + readOnly + ":" + gridVisible + ":" + gridStep + ":" + previewKey();
  }

  /** Camera motion changes projection and lighting, not the scene's presentation overrides. */
  function prepareRenderView(projection:Transform):SceneView {
    var view = retainedRenderView;
    if (view == null || retainedRenderViewKey != renderViewKey()) {
      view = sectionView(scene.configureRenderView(SceneView(), projection, displayPoses(),
        hoveredObjectId, hoveredFaceIndex, collisionPairs, cosmeticThreadsVisible));
      final sourceSelection = scene.sourceSelection;
      final sourceFeatures = sourceSelection == null ? null : sourceSelection();
      view.setFullDetail(readOnly || scene.part?.focusedStep != null
        || (sourceFeatures != null && sourceFeatures.length > 0));
      visiblePreview()?.applyPreview(view);
      retainedRenderView = view;
      // Creating derived overlays can publish a new visual revision; retain the resulting state.
      retainedRenderViewKey = renderViewKey();
    } else {
      view.setViewProjection(projection);
    }
    configureView(view);
    return view;
  }

  /**
   * The viewport's camera pose, grid and studio look on `view`. Every render path (the live paint, frame and depth
   * captures) goes through prepareRenderView, so they all draw the same view, not only while a live frame's
   * configuration happens to be retained.
   */
  function configureView(view:SceneView):Void {
    view.setCameraViewPose(camera.eyePosition(), camera.viewDirection());
    // The GPU grid casts its rays from the eye, which a parallel projection does not have.
    if (gridVisible && gridStep > 0.0 && !camera.orthographic) {
      final scale = Math.tan(nativekit.scene.PerspectiveCamera.FOV_Y * Math.PI / 360.0);
      view.setWorkplaneGrid(camera.eyePosition(),
        camera.studioDirection(0.0, 0.0, -1.0),
        camera.studioDirection(scale * aspect(), 0.0, 0.0),
        camera.studioDirection(0.0, scale, 0.0),
        gridStep,
        camera.distance);
    }
    final look = ViewportLook.preset(lightingPreset);
    final directions:Array<Float> = [];
    final colors:Array<Float> = [];
    for (light in look.lights) {
      // Look directions point from each light into the scene; the shader needs the reverse.
      final direction = camera.studioDirection(-light.direction[0], -light.direction[1], -light.direction[2]);
      directions.push(direction[0]);
      directions.push(direction[1]);
      directions.push(direction[2]);
      directions.push(light.intensity);
      for (channel in light.color) colors.push(channel);
      colors.push(0.0);
    }
    view.setStudioLighting(directions, look.sky, look.ground, colors);
    view.setStudioEnvironment([for (light in look.lights) light.radius], look.reflection, look.exposure);
    view.setStudioEdges(ViewportLook.edgeOnLight(), ViewportLook.edgeOnDark(), ViewportLook.EdgeContrastLuminance);
    view.setStudioDetail(look.occlusionRadius, look.occlusionStrength, look.occlusionBias, look.roughnessFloor);
  }

  /** Focus temporary geometry that has no selectable scene object. Units are metres. */
  public function frameRegion(x:Float, y:Float, z:Float, extent:Float):Void {
    orbitPivot = null;
    camera.frame(x, y, z, extent, extent, extent, aspect());
    host.requestFrame();
  }

  public function frameSelected():Void {
    orbitPivot = null;
    final ids = selectionTree == null ? [scene.selectedId] : selectionTree.selectedObjects();
    var bounds:Null<Array<Float>> = null;
    for (id in ids) {
      final item = scene.object(id);
      if (item == null) continue;
      bounds = ViewportFraming.union(bounds, displayBounds(item));
    }
    if (bounds != null) {
      camera.frame((bounds[0] + bounds[3]) / 2,
        (bounds[1] + bounds[4]) / 2,
        (bounds[2] + bounds[5]) / 2,
        bounds[3] - bounds[0],
        bounds[4] - bounds[1],
        bounds[5] - bounds[2],
        aspect());
      host.requestFrame();
      return;
    }
    fitAll();
  }

  public function fitAll():Void {
    orbitPivot = null;
    final items = scene.items();
    if (items.length == 0) {
      resetView();
      return;
    }
    var minX = 1000000000.0;
    var minY = 1000000000.0;
    var minZ = 1000000000.0;
    var maxX = -1000000000.0;
    var maxY = -1000000000.0;
    var maxZ = -1000000000.0;
    for (item in items) {
      if (!scene.isVisible(item.id) || presentationHidden(item.id)) continue;
      final bounds = displayBounds(item);
      minX = Math.min(minX, bounds[0]);
      minY = Math.min(minY, bounds[1]);
      minZ = Math.min(minZ, bounds[2]);
      maxX = Math.max(maxX, bounds[3]);
      maxY = Math.max(maxY, bounds[4]);
      maxZ = Math.max(maxZ, bounds[5]);
    }
    if (minX == 1000000000.0) {
      resetView();
      return;
    }
    camera.frame((minX + maxX) / 2,
      (minY + maxY) / 2,
      (minZ + maxZ) / 2,
      maxX - minX,
      maxY - minY,
      maxZ - minZ,
      aspect());
    host.requestFrame();
  }

  public function resetView():Void {
    if (presentation != null) {
      resetPresentation();
      return;
    }
    orbitPivot = null;
    camera.reset();
    host.requestFrame();
  }

  public function setViewAngle(yaw:Float, pitch:Float):Void {
    orbitPivot = null;
    camera.setAngle(yaw, pitch);
    host.requestFrame();
  }

  /** Smoothly rotates the camera to `(yaw, pitch)`, preserving focus target and zoom distance. */
  public function transitionViewAngle(yaw:Float, pitch:Float):Void {
    orbitPivot = null;
    final start = camera.state();
    camera.setAngle(yaw, pitch);
    final goal = camera.state();
    camera.restore(start);
    camera.transitionTo(goal, CAMERA_TRANSITION_SECONDS, std.time.Clock.unixTime());
    host.requestFrame();
  }

  /** Applies a clicked ViewCube target with a smooth camera glide. */
  public function applyOrientationTarget(target:ViewportOrientationCube.OrientationTarget):Void {
    if (target.isReset) resetView();
    else transitionViewAngle(target.yaw, target.pitch);
  }
  public function viewAngleLabel():String return camera.angleLabel();

  public function setPlacementOptions(snap:Bool, step:Float, ?visible:Bool = true):Void {
    if (gridStep != step || gridVisible != visible) renderedRevision = "";
    gridSnapEnabled = snap;
    gridStep = step;
    gridVisible = visible;
  }
  public function setSimulationState(active:Bool,
      poses:Array<SimulationPoseVisual>,
      revision:Int,
      ?robots:Array<SimulationRobotVisual>):Void {
    if (active && offsetOriginal != null) cancelPresentationOffsetEdit();
    simulationActive = active;
    simulationPoses = poses == null ? [] : poses.copy();
    runtimeRevision = revision;
    simulationPoseById.clear();
    simulationTransforms.clear();
    simulationTransformCount = 0;
    if (active) {
      for (pose in simulationPoses) {
        if (!simulationPoseById.exists(pose.id)) {
          simulationPoseById.set(pose.id,
            pose);
        }
      }
    }
    robotVisuals = robots == null ? [] : robots.copy();
    annotationRobots = ViewportRobotAnnotations.measured(robotVisuals);
  }
  /** Master visibility for inspection annotations and live mission overlays. */
  public function setSimulationOverlays(visible:Bool):Void overlaysVisible = visible;

  public function annotationsRequested():Bool return overlaysVisible && annotations.any();

  public function setAnnotationRobots(robots:Array<app.simulation.ViewportRobotAnnotations.ViewportRobotAnnotation>,
      revision:String):Void {
    annotationRobots = robots;
    if (annotationSourceRevision == revision) return;
    annotationSourceRevision = revision;
    host.requestFrame();
  }

  public function setAnnotations(value:ViewportAnnotations):Void {
    if (value == null) throw "Viewport annotations require a visibility policy";
    if (annotations.key() == value.key()) return;
    annotations = value;
    host.requestFrame();
  }

  /** The pairs to tint and draw; an unchanged query result keeps the rendered image. */
  public function setCollisions(pairs:Array<SceneCollisionPair>):Void {
    if (ViewportOverlays.sameCollisionPairs(collisionPairs, pairs)) return;
    collisionPairs = pairs;
    collisionRevision++;
  }

  public function collisionPairCount():Int return collisionPairs.length;

  function paintCollisions(canvas:Canvas, width:Float, height:Float):Void {
    if (!overlaysVisible || !annotations.enabled || collisionPairs.length == 0) return;
    final selected = selectionTree == null ? [scene.selectedId] : selectionTree.selectedObjects();
    final projection = camera.viewProjection(width / Math.max(1.0, height));
    overlays.paintCollisions(canvas, collisionPairs, annotations, selected, occlusionView(projection), width, height);
  }
  public function setMissionOverlay(overlay:Null<MissionOverlay>):Void missionOverlay.set(overlay);
  public function editingEnabled():Bool return !readOnly && !simulationActive;

  public function dragging():Bool return navigationMode == PARAMETER_DRAG || objectDrag != null || assemblyDrag != null
    || activeMatePick() != null
    || sketchGesture || offsetOriginal != null;

  /** Starts picking two faces for a mate: the next clicks on faces go to `tool` until it finishes or is cancelled. */
  public function beginMatePick(tool:MatePickTool):Void ViewportInputController.beginMatePick(this, tool);

  /** Generic single-point surface pick mode usable by any workbench tool (e.g. extrusion mounting). */
  public function beginPointPick(prompt:String, escaping pick:(String, Array<Float>) -> Bool,
      escaping cancelled:() -> Void):Void
    ViewportInputController.beginPointPick(this, prompt, pick, cancelled);

  public function cancelPointPick():Void ViewportInputController.cancelExtrusionPick(this);

  public function beginExtrusionPick(escaping pick:(String, Array<Float>) -> Bool,
      escaping cancelled:() -> Void):Void
    beginPointPick("Pick a profile mounting surface (Esc cancels)", pick, cancelled);

  public function cancelExtrusionPick():Void cancelPointPick();

  /** The face mate being picked, or null. */
  public function activeMatePick():Null<MatePickTool> return matePick?.current() == true ? matePick : null;

  /** What the mate tool asks for, or what it did; null when no mate is being picked. */
  public function matePickMessage():Null<String> return extrusionPick != null
    ? pointPickPrompt : activeMatePick()?.message;

  /** While a jointed part is dragged, why it is or is not following the cursor; null otherwise. */
  public function assemblyDragMessage():Null<String> return assemblyDrag?.message();

  public function commitDrag():Null<PerspectivePointer> return ViewportInputController.commitDrag(this);

  public function cancelDrag():Null<PerspectivePointer> return ViewportInputController.cancelDrag(this);

  /** Apply input before panels, collision queries and presentation sample this frame. */
  public function flushAssemblyDrag():Void {
    final drag = assemblyDrag;
    if (drag != null && drag.flush()) assemblyDragRevision++;
  }

  public function pick(localX:Float, localY:Float):String return ViewportInputController.pick(this, localX, localY);

  public function hoveredId():Null<String> return hoveredObjectId;

  public function hoveredFace():Int return hoveredFaceIndex;

  function updateHover(localX:Float, localY:Float):Void ViewportInputController.updateHover(this, localX, localY);

  function clearHover():Void ViewportInputController.clearHover(this);

  public static function pickScene(scene:EditorScene,
      camera:PerspectiveCamera,
      width:Float,
      height:Float,
      localX:Float,
      localY:Float):String {
    final ray = camera.screenRay(localX, localY, width, height);
    return scene.pickRay(ray.originX, ray.originY, ray.originZ, ray.directionX, ray.directionY, ray.directionZ);
  }

  static function transformedBounds(transform:Transform,
      width:Float, height:Float, depth:Float, ?target:Array<Float>):Array<Float>
    return ViewportFraming.transformedBounds(transform, width, height, depth, target);

  /** World bounds of an object where this viewport displays it. */
  function displayBounds(item:EditorSceneObject):Array<Float>
    return ViewportFraming.transformedBounds(displayTransform(item), item.width, item.height, item.depth);

  /** World bounds change with the displayed scene, not with the camera. */
  function updateClipBounds():Void {
    final revision = editPoseRevision + ":" + scene.visualRevision + ":" + runtimeRevision + ":" + simulationActive
      + ":"
      + presentationRevision;
    if (clipBoundsRevision == revision) return;
    clipBounds.truncate(0);
    for (item in scene.items()) {
      if (!app.editor.viewport.SceneVisibility.shown(item.visible, item.hiddenBy) || presentationHidden(item.id))
        continue;
      if (simulationActive || presentation != null) {
        final index = clipBounds.length;
        if (index == clipBoundsScratch.length) clipBoundsScratch.push([0.0, 0.0, 0.0, 0.0, 0.0, 0.0]);
        final pose = presentation == null ? simulationPoseById.get(item.id) : presentationPoseById.get(item.id);
        final position = pose == null ? [item.x, item.y, item.z] : pose.position;
        final rotation = pose == null ? (item.rotation ?? [0.0, 0.0, 0.0, 1.0]) : pose.rotation;
        final bounds = clipBoundsScratch[index];
        ViewportFraming.poseBounds(item, position, rotation, bounds);
        clipBounds.push(bounds);
      } else {
        final world = scene.info(item.id).bounds();
        if (world.valid) clipBounds.push([world.minX, world.minY, world.minZ, world.maxX, world.maxY, world.maxZ]);
      }
    }
    clipBoundsRevision = revision;
  }

  internal function fitCameraClipRange():Void {
    updateClipBounds();
    final extra = visiblePreview()?.previewBounds();
    if (extra != null) clipBounds.push(extra);
    defer if (extra != null) clipBounds.pop();
    camera.fitClipRange(clipBounds,
      nativekit.scene.DepthPrecision(SceneRenderer.depthBits(), viewportHeight, () -> centreFocusDepth()),
      aspect(),
      !readOnly ? 0.0 : Math.max(5, Math.min(110, nativekit.scene.PerspectiveCamera.FOV_Y * inspectionZoom)));
  }

  /** This viewport's camera, size, lens and presentation cursor; the host adds what is open. */
  public function viewState():app.editor.viewport.ViewportState {
    final controller = presentation;
    var recorded:Null<app.editor.viewport.ViewportState.ViewportPresentationState> = null;
    if (controller != null) {
      final cursor = controller.cursor;
      recorded = {
        view: cursor.view,
        explode: cursor.explode,
        procedure: cursor.procedure,
        step: cursor.step,
        progress: cursor.progress
      };
    }
    return {
      format: app.editor.viewport.ViewportState.ViewportStates.FORMAT,
      target: [camera.targetX, camera.targetY, camera.targetZ],
      yaw: camera.yaw,
      pitch: camera.pitch,
      distance: camera.distance,
      width: viewportWidth,
      height: viewportHeight,
      inspectionZoom: inspectionZoom,
      presentation: recorded
    };
  }

  /**
   * Restores a recorded presentation cursor now and the camera once the
   * presentation has framed that view, so its own framing cannot override it.
   */
  public function applyViewState(state:app.editor.viewport.ViewportState):Void {
    final recorded = state.presentation;
    if (recorded != null) {
      final controller = presentation;
      if (controller == null) throw "The viewport state records a presentation, but none is open";
      if (!controller.restoreCursor(PresentationCursor(recorded.view, recorded.explode, recorded.procedure,
        recorded.step, recorded.progress))) {
        throw 'The open presentation has no view ${recorded.view} at that step';
      }
      presentationCameraDirty = true;
      presentationTarget = null;
      clearHover();
    }
    inspectionZoom = state.inspectionZoom;
    lightingRevision++;
    pendingViewState = state;
    if (presentation == null) applyPendingViewCamera();
    host.requestFrame();
  }

  /** True until a pending view state's camera has been applied. */
  public function viewStatePending():Bool return pendingViewState != null;

  function applyPendingViewCamera():Void {
    final state = pendingViewState;
    if (state == null) return;
    if (presentation != null && (presentationResult == null || presentationCameraDirty)) return;
    camera.setAngle(state.yaw, state.pitch);
    camera.setTarget(state.target[0], state.target[1], state.target[2], state.distance);
    orbitPivot = null;
    pendingViewState = null;
  }

  /**
   * Depth of the displayed scene from this camera, rendered at `width` x `height`
   * with that aspect and with the near plane fitted for that size.
   */
  public function captureDepth(width:Int, height:Int):app.editor.viewport.ViewportDepth {
    ensureRenderer();
    final target = renderer;
    if (target == null) throw "The viewport has no renderer to capture depth with";
    if (draftTool()?.preparePreview() == true) host.requestFrame();
    scene.prepareFrame(cosmeticThreadsVisible);
    final shownWidth = viewportWidth;
    final shownHeight = viewportHeight;
    updateViewportSize(width, height);
    final fov = !readOnly ? nativekit.scene.PerspectiveCamera.FOV_Y : Math.max(5,
      Math.min(110, nativekit.scene.PerspectiveCamera.FOV_Y * inspectionZoom));
    var result:app.editor.viewport.ViewportDepth;
    try {
      fitCameraClipRange();
      final view = prepareRenderView(camera.viewProjection(aspect(), -1, -1, readOnly ? fov : 0));
      final snapshot = scene.renderSnapshot();
      final window = target.captureDepth(snapshot, view, width, height);
      final objects = std.bytes.Bytes.alloc(width * height * 4);
      final faces = std.bytes.Bytes.alloc(width * height * 4);
      target.captureSurfaceIds(snapshot, view, width, height, objects, faces);
      final focus = centreFocusDepth();
      result = app.editor.viewport.ViewportDepth(width, height, window, camera.clipNear, camera.clipFar, fov,
        focus > 0.0 ? focus : camera.distance, SceneRenderer.depthBits(), objects, faces);
    } catch (error:Exception) {
      updateViewportSize(shownWidth, shownHeight);
      fitCameraClipRange();
      throw error;
    }
    updateViewportSize(shownWidth, shownHeight);
    fitCameraClipRange();
    return result;
  }

  /** Whether this viewport has shown a rendered scene: false without a GPU, and before its first frame. */
  public function hasRenderedImage():Bool return renderer != null && surface != null;

  /**
   * The displayed frame as RGBA8 from this camera at `width` x `height`, with the
   * viewport's own lighting, edges and sample count; an empty background is transparent.
   */
  public function captureFrame(width:Int, height:Int):std.bytes.Bytes {
    ensureRenderer();
    final target = renderer;
    if (target == null) throw "The viewport has no renderer to capture a frame with";
    if (draftTool()?.preparePreview() == true) host.requestFrame();
    scene.prepareFrame(cosmeticThreadsVisible);
    final shownWidth = viewportWidth;
    final shownHeight = viewportHeight;
    updateViewportSize(width, height);
    final fov = !readOnly ? nativekit.scene.PerspectiveCamera.FOV_Y : Math.max(5,
      Math.min(110, nativekit.scene.PerspectiveCamera.FOV_Y * inspectionZoom));
    var pixels:std.bytes.Bytes;
    try {
      fitCameraClipRange();
      final view = prepareRenderView(camera.viewProjection(aspect(), -1, -1, readOnly ? fov : 0));
      pixels = target.captureRgba8(scene.renderSnapshot(), view, width, height, 0.0, 0.0, 0.0, 0.0);
      // The capture brought the render plan up to this snapshot, so the next live frame must not apply its changes again.
      final changes = scene.takeRenderChanges();
      changes?.dispose();
    } catch (error:Exception) {
      updateViewportSize(shownWidth, shownHeight);
      fitCameraClipRange();
      throw error;
    }
    updateViewportSize(shownWidth, shownHeight);
    fitCameraClipRange();
    return pixels;
  }

  /**
   * View depth of the surface under the view centre, or zero when the centre
   * shows background. Reused until the camera or displayed scene moves.
   */
  function centreFocusDepth():Float {
    final key = clipBoundsRevision + ":" + camera.revision;
    if (key == focusDepthKey) return focusDepth;
    focusDepthKey = key;
    focusDepth = 0.0;
    final eye = camera.eyePosition();
    final back = camera.viewDirection();
    // The pick frustum-culls with its projection's near and far planes. Those must not
    // come from the fitted clip range this depth sizes: a camera moved close to a part
    // would then cull that part behind the previous, farther near plane.
    final view = prepareFocusView(camera.viewProjection(aspect(), camera.distance * 1e-6, camera.distance * 1e6));
    final hit = scene.surfaceHitRayWithView(view, eye[0], eye[1], eye[2], -back[0], -back[1], -back[2]);
    if (hit != null) {
      focusDepth = Math.max(0.0,
        -((hit[0] - eye[0]) * back[0] + (hit[1] - eye[1]) * back[1] + (hit[2] - eye[2]) * back[2]));
    }
    return focusDepth;
  }

  /** The centre pick's view. Configuring one walks every object, so a camera move only aims the one retained. */
  function prepareFocusView(projection:Transform):SceneView {
    final retained = retainedFocusView;
    final key = renderViewKey();
    // A clip plane (sketch slice or section plane) cuts away geometry relative to plane/camera.
    if (retained != null && retainedFocusViewKey == key && activeClipPlane() == null)
      return retained.setViewProjection(projection);
    final view = sectionView(scene.configureRenderView(SceneView(), projection, displayPoses(), null, -1, null,
      cosmeticThreadsVisible));
    retainedFocusView = view;
    // Configuring can publish a new visual revision, as in prepareRenderView.
    retainedFocusViewKey = renderViewKey();
    return view;
  }

  function displayTransform(item:EditorSceneObject):Transform {
    final preview = editPoses;
    if (preview != null && !simulationActive && presentation == null) {
      final pose = preview.find(value -> value.id == item.id);
      if (pose != null) return ViewportFraming.poseTransform(pose.position, pose.rotation);
    }
    if (simulationActive || presentation != null) {
      final cached = simulationTransforms.get(item.id);
      if (cached != null) return cached;
      final pose = presentation == null ? simulationPoseById.get(item.id) : presentationPoseById.get(item.id);
      if (pose != null) {
        if (simulationTransformCount
          == simulationTransformScratch.length) {
          simulationTransformScratch.push(Transform.identity());
        }
        final transform = ViewportFraming.poseTransform(pose.position,
          pose.rotation,
          simulationTransformScratch[simulationTransformCount++]);
        simulationTransforms.set(item.id, transform);
        return transform;
      }
    }
    return ViewportFraming.poseTransform([item.x, item.y, item.z],
      item.rotation ?? [0, 0, 0, 1]);
  }

  public function dispose():Void {
    cancelExtrusionPick();
    if (renderedMoving) host.overlapFrames = false;
    sketchOverlay.dispose();
    orientationCube.dispose();
    parameters?.dispose();
    parameters = null;
    clipBounds.truncate(0);
    clipBoundsRevision = "";
    retainedRenderView = null;
    retainedRenderViewKey = "";
    retainedFocusView = null;
    retainedFocusViewKey = "";
    paintNodeId = null;
    paintNode = null;
    submittedPaintKey = null;
    ViewportInputController.clearFlyKeys(this);
    surface?.dispose();
    surface = null;
    shownImageId = 0;
    awaitingImage = false;
    gpuExhausted = false;
    budgetMessage?.dispose();
    budgetMessage = null;
    renderer?.dispose();
    renderer = null;
  }

  function paintSensors(canvas:Canvas, width:Float, height:Float):Void {
    if (!overlaysVisible || !annotations.any() || annotationRobots.length == 0) return;
    final projection = camera.viewProjection(width / Math.max(1.0, height));
    overlays.paintRobots(canvas, projection, annotationRobots, annotations, occlusionView(projection), width, height);
  }

  /** The displayed scene to test annotations against, or null when they show through geometry. */
  function occlusionView(projection:Transform):Null<SceneView>
    return annotations.throughGeometry ? null : pickView(displayPoses(), projection);

  /** The posed, visible, sectioned scene picking tests, without any hover or collision highlight. */
  internal function pickView(poses:Null<Array<SimulationPoseVisual>>, ?projection:Transform):SceneView
    return sectionView(scene.configureRenderView(SceneView(), projection ?? camera.viewProjection(aspect()), poses,
      null, -1, null, cosmeticThreadsVisible));

  /** The spacing of a sketch grid line for a pixel size: 1, 2 or 5 times a power of ten, about sixty pixels apart. */
  public static function gridSpacing(pixel:Float):Float return ViewportSketchOverlay.gridSpacing(pixel);

  function ensureRenderer():Void {
    if (renderer != null || host.gpuRendererId == 0) return;
    renderer = SceneRenderer.createBorrowedId(host.gpuRendererId);
  }

  function aspect():Float return viewportWidth / viewportHeight;

  /**
   * Saves the current 3D camera state and turns smoothly to face the active sketch plane.
   * Call `leaveSketchView()` when sketching ends to glide back to the saved 3D angle.
   */
  public function enterSketchView(fit:Bool = false):Bool {
    if (savedSketchCamera == null) savedSketchCamera = camera.state();
    return lookAtSketch(fit);
  }

  /** Smoothly restores the camera angle saved before entering sketch mode. */
  public function leaveSketchView():Bool {
    final saved = savedSketchCamera;
    savedSketchCamera = null;
    if (saved == null) return false;
    camera.transitionTo(saved, CAMERA_TRANSITION_SECONDS, std.time.Clock.unixTime());
    host.requestFrame();
    return true;
  }

  /**
   * Turns the view to face the sketch plane (looking along its negative normal), keeping what the view is centred on in the plane and the
   * zoom. False outside sketch edit.
   */
  public function lookAtSketch(fit:Bool = false):Bool {
    final space = scene.sketchSpace();
    if (space == null) return false;
    ViewportFraming.focusOnSketch(camera, space);
    final start = camera.state();
    ViewportFraming.faceSketch(camera, space);
    if (fit) ViewportFraming.frameSketch(camera, space, scene.sketchOverlay(0.5), aspect());
    // The view glides there from where it was.
    final goal = camera.state();
    camera.restore(start);
    camera.transitionTo(goal, CAMERA_TRANSITION_SECONDS, std.time.Clock.unixTime());
    sketchDragRevision++;
    host.requestFrame();
    return true;
  }

  static function defaultStyle():LayoutStyle {
    final result = LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.stretch(), clipToParent = true};
    return result;
  }
}

class PerspectivePointer {
  public function new(public final id:Int, public final x:Float, public final y:Float) {}
}

/** The component an `EditorPerspectiveViewport` mounts: one viewport, equal to itself. */
private struct PerspectiveViewportComponent implements Component implements Equatable {
  final viewport:EditorPerspectiveViewport;

  public function new(viewport:EditorPerspectiveViewport)
    this.viewport = viewport;

  public function kind():StyleType
    return EditorPerspectiveViewport.Kind;

  public function equals(other:PerspectiveViewportComponent):Bool
    return viewport == other.viewport;

  public function body(context:BuildContext):ViewRoot
    return viewport.render(context);
}

/** Lightweight value view mounting an `EditorPerspectiveViewport` controller. */
private struct PerspectiveViewportView implements View {
  final viewport:EditorPerspectiveViewport;

  public function new(viewport:EditorPerspectiveViewport)
    this.viewport = viewport;

  public function build(context:BuildContext):ViewRoot
    return viewport.build(context);
}
