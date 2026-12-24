package app;

import haxeon.ui.core.Component;
import haxeon.ui.core.Key;
import haxeon.ui.style.StyleType;
import std.Observable;
import std.collections.ReadonlyMap;
import std.json.JsonValue;

import app.editor.PresentationController;
import app.editor.ViewportFraming;
import app.editor.ViewportOverlays;
import app.editor.ViewportPresentation;
import app.editor.ViewportSketchOverlay;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.presentation.AssemblyPresentation;
import materia.presentation.PresentationEvaluator.PresentationCursor;
import materia.presentation.PresentationEvaluator.PresentationFrame;

import app.ApplicationSimulation.SimulationPoseVisual;
import app.ApplicationSimulation.SimulationRobotVisual;
import app.EditorScene.EditorSceneObject;
import app.PerspectiveCamera.PerspectiveScreenPoint;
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
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import nativekit.ffi.NativeKitTypes.ScrollSource;
import nativekit.scene.SceneRenderer;
import nativekit.scene.SceneView;
import nativekit.scene.Transform;
import processkit.session.MissionPlayer.MissionOverlay;

/** Interactive SceneKit GPU viewport composited into the editor UI. */
class EditorPerspectiveViewport implements View implements Observable implements std.Disposable {
  /** The kind of the component every viewport mounts. */
  public static final Kind = new StyleType("editor-perspective-viewport");

  var cosmeticThreadsVisible:Bool = true;

  public final key:String;
  final scene:EditorScene;
  public var selectionTree:Null<EditorSceneTree> = null;
  var pressLocalX = 0.0;
  var pressLocalY = 0.0;
  var pressObjectId = "scene";
  var pressButton = -1;
  var dragAttempted = false;
  final host:UiHostContext;
  // What paint() renders with and last rendered: written while painting, so no build reads them reactively.
  @:unobservable var renderer:Null<SceneRenderer> = null;
  final style:LayoutStyle;
  @:unobservable var surface:Null<GraphicsSurface> = null;
  @:unobservable var renderedRevision:String = "";
  @:unobservable var retainedRenderView:Null<SceneView>;
  @:unobservable var retainedRenderViewKey:String = "";
  // Input and overlays use layout pixels; the GPU texture can be smaller on large displays.
  @:unobservable var viewportWidth:Float = 1.0;
  @:unobservable var viewportHeight:Float = 1.0;
  @:unobservable var renderedViewportWidth:Float = 0.0;
  @:unobservable var renderedViewportHeight:Float = 0.0;
  @:unobservable var renderedWidth:Int = 0;
  @:unobservable var renderedHeight:Int = 0;
  @:unobservable var renderedCameraRevision:Int = -1;
  @:unobservable var renderedLightingRevision:Int = -1;
  @:unobservable var renderedSliceRevision:Int = -1;
  @:unobservable var renderedHoverRevision:Int = -1;
  /** The scene's colliding and near pairs (COLLISION.md CL8b, CL8c), drawn while editing and simulating. */
  var collisionPairs:Array<SceneCollision.SceneCollisionPair> = [];
  var collisionRevision:Int = 0;
  @:unobservable var renderedCollisionRevision:Int = -1;
  var lightingRevision:Int = 0;
  var lightingPreset:Int = 0;
  @:unobservable var renderCount:Int = 0;
  @:unobservable var lastRenderSeconds:Float = 0.0;
  @:unobservable var lastViewSetupSeconds:Float = 0.0;
  @:unobservable var totalRenderSeconds:Float = 0.0;
  final camera:PerspectiveCamera = new PerspectiveCamera();
  final overlays:ViewportOverlays;
  final sketchOverlay:ViewportSketchOverlay;
  @:unobservable var benchmarkGeometry:Null<ResolvedLayoutItem>;
  @:unobservable var benchmarkDragging = false;
  @:unobservable var benchmarkX = 0.0;
  @:unobservable var benchmarkY = 0.0;
  @:unobservable var benchmarkInputs:Array<{
    startedAtSeconds:Float,
    inputMilliseconds:Float,
    yaw:Float,
    pitch:Float,
    orbiting:Bool,
    viewSetupMilliseconds:Float,
    planPrepareMilliseconds:Float
  }> = [];
  static inline var BENCHMARK_POINTER_ID:Int = 2147483646;

  /** Route one degree of captured middle-drag through the same UI handlers as desktop input. */
  public function benchmarkOrbitStep(context:haxeon.ui.core.UiContext):Void {
    var geometry = benchmarkGeometry;
    if (geometry == null) return;
    // On the platform clock, as the host's frame timeline and the renderer's timings are, so a report can match them.
    var started = haxeon.platform.app.PlatformClock.now();
    if (!benchmarkDragging) {
      var point = geometry.localToViewport(new haxeon.ui.Point(geometry.width / 2, geometry.height / 2));
      benchmarkX = point.x;
      benchmarkY = point.y;
      context.pointerDown(benchmarkX, benchmarkY, 2, haxeon.ui.core.UiEvent.UiModifier.empty(), BENCHMARK_POINTER_ID);
      benchmarkDragging = true;
    }
    // Captured pointer coordinates may leave the window, just as during a native drag.
    benchmarkX -= Math.PI / 180.0 / 0.008;
    context.pointerMove(benchmarkX, benchmarkY, haxeon.ui.core.UiEvent.UiModifier.empty(), BENCHMARK_POINTER_ID);
    benchmarkInputs.push({
      startedAtSeconds: started,
      inputMilliseconds: (haxeon.platform.app.PlatformClock.now() - started) * 1000,
      yaw: camera.yaw,
      pitch: camera.pitch,
      orbiting: orbiting(),
      viewSetupMilliseconds: lastViewSetupSeconds * 1000,
      planPrepareMilliseconds: renderer == null ? 0.0 : renderer.lastPlanPrepareSeconds * 1000
    });
  }
  public private(set) var presentation:Null<PresentationController>;
  @:unobservable var presentationCenters:Null<ReadonlyMap<String, Array<Float>>>;
  @:unobservable var presentationScale = 1.0;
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
  var readOnly = false;
  var inspectionZoom:Float = 1;
  public var onInspectionZoom:Null<Float->Void> = null;
  /** Section edits go through the document owner so a general plane can survive save/reopen. */
  public var onSectionEdit:Null<Array<SectionPlane>->Void> = null;

  var offsetOriginal:Null<PresentationController>;
  var offsetSelectionRevision:Int = -1;
  var offsetDraft:Null<ExplodeOffset>;
  var offsetSaved:Null<ExplodeOffset->Void>;
  var offsetAxis:Array<Float> = [];
  var offsetDragAxis:Array<Float> = [];
  var offsetDragDistance = 0.0;
  var offsetHandleLength = 0.0;

  /** Drag an occurrence along its existing parent-frame direction; new offsets start along parent Z. */
  public function beginPresentationOffsetEdit(id:Null<String>, save:ExplodeOffset->Void):Bool {
    cancelPresentationOffsetEdit();
    var controller = presentation;
    if (!editingEnabled() || controller == null || id == null || !id.startsWith("project:")) return false;
    var item = scene.object(id);
    if (item == null) return false;
    var occurrence = id.substr(8);
    var draft = ViewportPresentation.offsetDraft(controller.record, occurrence, item, presentationScale);
    offsetOriginal = controller;
    offsetSelectionRevision = scene.selectionRevision;
    offsetDraft = draft;
    offsetSaved = save;
    previewPresentationOffset(draft.distance);
    preparePresentationFrame();
    var initial = presentationFrame();
    if (initial == null) {
      cancelPresentationOffsetEdit();
      return false;
    }
    var first = initial.poses.get(occurrence);
    if (first == null) {
      cancelPresentationOffsetEdit();
      return false;
    }
    var before = [first.x, first.y, first.z], distance = draft.distance;
    previewPresentationOffset(distance + 1);
    preparePresentationFrame();
    var extended = presentationFrame();
    if (extended == null) {
      cancelPresentationOffsetEdit();
      return false;
    }
    var second = extended.poses.get(occurrence);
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
  function previewPresentationOffset(distance:Float):Void {
    var original = offsetOriginal, draft = offsetDraft;
    if (original == null || draft == null) return;
    var updatedDraft = ViewportPresentation.withDistance(draft, distance);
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
  function finishPresentationOffsetEdit(keep:Bool):Void {
    var draft = offsetDraft, save = offsetSaved;
    cancelPresentationOffsetEdit();
    if (keep && draft != null && save != null) {
      var activePresentation = presentation;
      if (activePresentation != null) {
        activePresentation.selectProcedure(null);
        activePresentation.setExplode(1);
      }
      save(draft);
    }
  }
  function offsetHandle(width:Float, height:Float):Null<Array<Float>> {
    var draft = offsetDraft;
    if (draft == null || offsetAxis.length != 3) return null;
    var item = scene.object("project:" + draft.select.occurrence);
    if (item == null) return null;
    var pose = presentationPoseById.get(item.id), at = pose == null ? [item.x, item.y, item.z] : pose.position;
    var start = camera.project(at[0], at[1], at[2], width, height);
    var end = camera.project(at[0] + offsetAxis[0] * offsetHandleLength,
      at[1] + offsetAxis[1] * offsetHandleLength,
      at[2] + offsetAxis[2] * offsetHandleLength,
      width,
      height);
    return start == null || end == null ? null : [start.x, start.y, end.x, end.y];
  }
  function paintPresentationOffset(canvas:Canvas, width:Float, height:Float):Void {
    if (!editingEnabled()) return;
    var handle = offsetHandle(width, height);
    if (handle == null) return;
    var path = new PathBuilder();
    path.moveTo(handle[0], handle[1]).lineTo(handle[2], handle[3]);
    var color = Color.rgba(1, 0.55, 0.1, 1);
    canvas.strokeTransient(path.build(), color, 3);
    canvas.fillRect(new Rect(handle[2] - 6, handle[3] - 6, 12, 12), color);
  }

  public function setPresentation(record:Null<AssemblyPresentation>,
      definition:Null<AssemblyDefinition>,
      centers:Null<ReadonlyMap<String, Array<Float>>>,
      scale:Float,
      readOnly:Bool = false):Void {
    // Ordinary editor refreshes rebind the same generated record while the preview owns a temporary controller.
    if (offsetOriginal != null
      && offsetOriginal.matchesSource(record, definition) && !readOnly) return;
    if (offsetOriginal != null) cancelPresentationOffsetEdit();
    this.readOnly = readOnly;
    var current = presentation;
    if (current == null && (record == null || definition == null)) return;
    if (current != null && current.matchesSource(record, definition)) return;
    var next = record == null || definition == null ? null : new PresentationController(definition, record);
    if (next != null && current != null && definition != null
      && current.matchesDefinition(definition)) next.retainCursor(current);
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
    var controller = presentation;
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
    var controller = presentation;
    if (controller == null) {
      resetView();
      return;
    }
    controller.reset();
    presentationCameraDirty = true;
    presentationTarget = null;
    inspectionZoom = 1;
    orbitPivot = null;
    clearHover();
    lightingRevision++;
    host.requestFrame();
  }
  public var presentationGeometryFingerprint:String = "";
  public var solvePresentationJoints:Null<Map<String, Float>->Map<String, AssemblyFrame>> = null;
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
    var controller = presentation;
    if (controller == null || simulationActive) return false;
    var changed = controller.advance(seconds);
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
    var next = Math.max(0.2, Math.min(8, zoom));
    if (next != inspectionZoom) {
      inspectionZoom = next;
      lightingRevision++;
      host.requestFrame();
    }
  }
  public function capturePresentationView(id:String, label:String):PresentationView {
    preparePresentationFrame();
    var controller = presentation, frame = presentationResult;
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
    scene.prepareFrame(cosmeticThreadsVisible);
    updatePresentation();
    updatePresentationCamera();
    applyPendingViewCamera();
  }
  function updatePresentation():Void {
    var controller = presentation;
    if (controller == null) {
      presentationResult = null;
      presentationPoses = [];
      presentationPoseById = [];
      return;
    }
    var cursor = controller.cursor, animating = controller.animating;
    var key = scene.visualRevision + ":" + runtimeRevision + ":" + simulationActive
      + ":" + presentationGeometryFingerprint;
    if (presentationResult != null && key == presentationInputKey && controller == presentationInputController
      && cursor == presentationInputCursor && animating == presentationInputAnimating) return;
    var flat = AssemblyDefinitionFlattener.flattenView(controller.definition);
    var solved = ViewportPresentation.solvedFrames(scene, flat, presentationCenters, presentationScale,
      simulationActive ? simulationPoseById : null);
    var result = controller.evaluate(solved, presentationGeometryFingerprint, simulationActive);
    if (result.jointOverrides.keys().hasNext()) {
      var solve = solvePresentationJoints;
      if (solve == null) throw "Procedure joint motions require an engineering pose provider";
      result = controller.evaluate(solve(result.jointOverrides), presentationGeometryFingerprint, simulationActive);
    }
    var nextPoses = ViewportPresentation.scenePoses(scene, flat, result, presentationCenters, presentationScale);
    var nextPoseById:Map<String, SimulationPoseVisual> = [];
    for (pose in nextPoses) nextPoseById.set(pose.id, pose);
    if (simulationActive) for (live in simulationPoses) if (!nextPoseById.exists(live.id)) {
      nextPoseById.set(live.id, live);
      nextPoses.push(live);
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
  function displayPoses():Null<Array<SimulationPoseVisual>> {
    return presentation == null ? (simulationActive ? simulationPoses : null) : presentationPoses;
  }
  function presentationHidden(id:String):Bool {
    var frame = presentationResult;
    return frame != null && frame.visibility.get(ViewportPresentation.occurrenceId(id)) == Hidden;
  }
  function applyPresentation(view:SceneView):Void {
    var frame = presentationResult;
    if (frame != null) ViewportPresentation.apply(view, scene, frame, readOnly);
  }
  function updatePresentationCamera():Void {
    var frame = presentationResult;
    if (frame == null) return;
    // Step transport changes geometry, not camera intent. Reframe only on an explicit
    // view change/reset; framing moving or disappearing parts causes camera jumps.
    var reframe = presentationCameraDirty || presentationTarget == null || presentationCameraView != frame.view;
    if (!reframe) if (frame.camera is Frame(_, _, _, _)) {
      return;
    }
    var controller = presentation;
    if (controller == null) return;
    var focus = ViewportPresentation.focus(frame.camera, scene, controller.definition, presentationPoseById,
      presentationScale,
      item -> !scene.isVisible(item.id) || presentationHidden(item.id) ? null : displayBounds(item));
    if (focus == null) return;
    var point = focus.point;
    var previous = presentationTarget;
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
      var dx = point[0] - previous[0], dy = point[1] - previous[1], dz = point[2] - previous[2];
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
  function inspectionLensScale():Float {
    if (!readOnly) return 1;
    var fov = Math.max(5, Math.min(110, nativekit.scene.PerspectiveCamera.FOV_Y * inspectionZoom));
    return Math.tan(fov * Math.PI / 360) / Math.tan(nativekit.scene.PerspectiveCamera.FOV_Y * Math.PI / 360);
  }
  function inspectionScroll(event:UiEvent):Void {
    if (Math.isFinite(event.deltaY) && event.deltaY != 0) {
      var next = Math.max(0.2, Math.min(8, inspectionZoom * Math.pow(2, event.deltaY * 0.002)));
      if (next != inspectionZoom) {
        setPresentationZoom(next);
        if (onInspectionZoom != null) onInspectionZoom(next);
      }
    }
    event.preventDefault();
    event.stopPropagation();
  }
  public var parameters:Null<ViewportParameters>;
  static inline final PARAMETER_DRAG = 10;
  var parameterRevision = 0;
  function parameterKey():String return parameterRevision + ":" + (parameters?.key() ?? "");
  var navigationPointer:Null<Int> = null;
  var navigationMode:Int = 0;
  /** Last surface pivot, retained for empty-space drags and fixed during each gesture. */
  var orbitPivot:Null<Array<Float>> = null;
  /** When the last touchpad orbit scroll arrived, in platform seconds; a longer pause starts a new gesture. */
  var touchpadOrbitAt = Math.NEGATIVE_INFINITY;
  static inline final TOUCHPAD_GESTURE_PAUSE = 0.25;
  /** Called with window coordinates when a right click (a press that neither dragged nor flew) asks for the context menu. */
  public var onContextMenu:Null<(Float, Float) -> Void> = null;
  final flyKeys:Map<Int, Bool> = new Map();
  var flyFast:Bool = false;
  var sketchDragRevision:Int = 0;
  var pointerX:Float = 0.0;
  var pointerY:Float = 0.0;
  var pointerStartX:Float = 0.0;
  var pointerStartY:Float = 0.0;
  var pointerMoved:Bool = false;
  var hoveredObjectId:Null<String> = null;
  var hoveredFaceIndex:Int = -1;
  var hoverRevision:Int = 0;
  /** Where the cursor last was over the viewport (viewport coordinates), so the hover can be tested again when the scene changes under it. */
  var cursorInside:Bool = false;
  var cursorX:Float = 0.0;
  var cursorY:Float = 0.0;
  @:unobservable var hoverSceneRevision:Int = -1;
  var objectDrag:Null<PerspectiveSceneDrag> = null;
  /** An IK drag of a joint-driven part: the pressed point follows a screen-parallel plane. */
  var assemblyDrag:Null<FrameAssemblyDrag> = null;
  var assemblyDragPlane:Array<Float> = [0.0, 0.0, 0.0, 0.0, 0.0, 1.0];
  var assemblyDragRevision:Int = 0;
  /** The face mate being picked (see `MatePickTool`), or null. */
  var matePick:Null<MatePickTool> = null;
  var matePickRevision:Int = 0;
  var extrusionPick:Null<(String, Array<Float>) -> Bool> = null;
  var extrusionPickCancelled:Null<Void->Void> = null;
  /** A sketch tool gesture is in progress (navigation mode 4): the press went to the active sketch tool, and its moves and release do. */
  var sketchGesture:Bool = false;
  @:unobservable var lastPartClick:Null<{
    step:cadkit.parametric.DocumentHxon.HxonTimelineStep,
    face:Int,
    x:Float,
    y:Float,
    time:Float
  }>;
  /** The last press that went to a sketch tool (seconds, viewport pixels), to tell a double click. */
  @:unobservable var sketchLastPressTime:Float = -1.0;
  @:unobservable var sketchLastPressX:Float = 0.0;
  @:unobservable var sketchLastPressY:Float = 0.0;
  /** The last pointer position a sketch tool saw (viewport pixels), for a release that comes without one. */
  @:unobservable var sketchPointerX:Float = 0.0;
  @:unobservable var sketchPointerY:Float = 0.0;
  /** A dimension label being dragged (navigation mode 6): which, where the drag began in sketch units, and the label's offset then. */
  @:unobservable var labelDragId:Null<String> = null;
  @:unobservable var labelDragStart:Null<app.editor.SketchViewportInput.SketchViewportPoint> = null;
  @:unobservable var labelDragOrigin:Array<Float> = [0.0, 0.0];
  var sliceEnabled:Bool = false;
  var sliceRevision:Int = 0;
  var gridSnapEnabled:Bool = false;
  var gridStep:Float = app.editor.EditorGrid.STEP;
  var gridVisible:Bool = true;
  var simulationActive:Bool = false;
  /** Samples per pixel the editor asked for, and what the renderer was last given. */
  var sampleCountRequested:Int = 1;
  @:unobservable var sampleCountEffective:Int = 1;
  @:unobservable var sampleCountMaximum:Int = 1;
  /** The scene image the surface shows, by graphics-image id, and whether queued steps may replace it. */
  @:unobservable var shownImageId:Int = 0;
  @:unobservable var awaitingImage:Bool = false;
  @:unobservable var renderedSampleCount:Int = 0;
  @:unobservable var runtimeRevision:Int = 0;
  var simulationPoses:Array<SimulationPoseVisual> = [];
  // Resolve each displayed pose once per simulation presentation, shared by clipping and framing.
  var simulationPoseById:Map<String, SimulationPoseVisual> = new Map();
  var simulationTransforms:Map<String, Transform> = new Map();
  final simulationTransformScratch:Array<Transform> = [];
  @:unobservable var simulationTransformCount:Int = 0;
  final clipBoundsScratch:Array<Array<Float>> = [];
  final clipBounds:Array<Array<Float>> = [];
  @:unobservable var clipBoundsRevision:String = "";
  @:unobservable var focusDepthKey:String = "";
  @:unobservable var focusDepth:Float = 0.0;
  @:unobservable var pendingViewState:Null<app.editor.ViewportState> = null;
  var robotVisuals:Array<SimulationRobotVisual> = [];
  var annotationRobots:Array<app.ViewportRobotAnnotations.ViewportRobotAnnotation> = [];
  final missionOverlay = new MissionOverlayView();
  var overlaysVisible:Bool = true;
  var annotations = new ViewportAnnotations();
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
    overlays = new ViewportOverlays(scene, camera);
    sketchOverlay = new ViewportSketchOverlay(scene, camera, host);
    this.style = style == null ? defaultStyle() : style;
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
      + sliceRevision + ":"
      + sketchDragRevision + ":" + scene.sketchRevision() + ":" + scene.sketchPreviewRevision() + ":"
      + assemblyDragRevision + ":" + matePickRevision + ":"
      + presentationRevision + ":" + hoverRevision + ":orbit:" + orbiting() + ":" + gridVisible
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
    var nextKey = paintKey();
    // With a dedicated render thread the first UI paint can precede GPU creation.
    // Invalidate that retained background once the renderer can be borrowed.
    final ready = renderer == null && host.gpuRendererId != 0;
    if (!ready && submittedPaintKey == nextKey && !renderedImageArrived()) return true;
    var built = paintNode;
    if (built == null) return false;
    var current = RenderNode.latest(built);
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
    + ":" + sliceRevision + ":" + sketchDragRevision + ":" + scene.sketchRevision() + ":"
    + scene.sketchPreviewRevision()
    + ":" + assemblyDragRevision + ":hover:" + hoverRevision + ":" + camera.revision
    + ":orbit:" + orbiting() + ":light:" + lightingRevision + ":aa:" + sampleCountRequested + ":" + renderedWidth
    + "x" + renderedHeight + ":grid:" + gridVisible + ":" + gridStep + ":collisions:" + collisionRevision;

  /**
   * Places the viewport at its key, as a component kept while this same viewport describes it again: what it draws
   * changes its paint (`updateRetainedPaint`), not its build.
   */
  public function build(context:BuildContext):ViewRoot
    return context.buildKeyed(new Key(key), new PerspectiveViewportComponent(this));

  /** The viewport's node, built in its component's scope. */
  function render(context:BuildContext):ViewRoot {
    var id = context.rootId("perspective");
    var node = context.createNode(id, LayoutVisualKind.Custom, style);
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
    node.semantics = new Semantics(AccessibilityRole.Image, accessibleName);
    // The owner reconciles paint every frame before building; reading the key here would rebuild the panel holding the
    // viewport for every camera move, hover or collision change.
    submittedPaintKey = std.reactive.ReactiveRuntime.withoutTracking(paintKey);
    paintNodeId = id;
    paintNode = node;
    final fonts = context.fonts;
    node.onPaint((canvas, bounds) -> {
      paint(canvas, bounds);
      if (editingEnabled() && offsetOriginal == null && parameters != null)
        parameters.paint(canvas, fonts, camera, bounds.width, bounds.height);
    });
    installNavigation(node);
    return node;
  }

  function updateViewportSize(width:Float, height:Float):Void {
    viewportWidth = Math.max(1.0, width);
    viewportHeight = Math.max(1.0, height);
  }

  function paint(canvas:Canvas, geometry:ResolvedLayoutItem):Void {
    updateViewportSize(geometry.width, geometry.height);
    ensureRenderer();
    var width = Math.max(1.0, Math.min(2048.0, Math.ceil(geometry.width))).toInt();
    var height = Math.max(1.0, Math.min(2048.0, Math.ceil(geometry.height))).toInt();
    var displayRevision = scene.visualRevision + ":" + runtimeRevision + ":" + presentationRevision;
    var activeRenderer = renderer;
    if (activeRenderer != null && (surface == null || renderedRevision != displayRevision
      || renderedCameraRevision != camera.revision || renderedLightingRevision != lightingRevision
      || renderedSliceRevision != sliceRevision
      || renderedSampleCount != sampleCountRequested || renderedHoverRevision != hoverRevision
      || renderedCollisionRevision != collisionRevision || width != renderedWidth || height != renderedHeight
      || viewportWidth != renderedViewportWidth || viewportHeight != renderedViewportHeight)) {
      var started = std.time.Clock.unixTime();
      fitCameraClipRange();
      var view = prepareRenderView(camera.viewProjection(aspect(),
        -1,
        -1,
        !readOnly ? 0 : Math.max(5, Math.min(110, nativekit.scene.PerspectiveCamera.FOV_Y * inspectionZoom))));

      lastViewSetupSeconds = std.time.Clock.unixTime() - started;
      // The scene renders on the render executor, ahead of this frame's UI: the step re-renders the image the surface
      // below shows, so the frame draws what it queued. The image is transparent wherever there is no geometry, so the
      // gradient shows through.
      var changes = scene.takeRenderChanges();
      var step:SurfaceFrameStep;
      {
        defer changes?.dispose();
        step = activeRenderer.renderImageStep(scene.renderSnapshot(),
          view, width, height, sampleCountRequested, 0.0, 0.0, 0.0, 0.0, changes);
      }
      host.submitFrameStep(step);
      renderedRevision = displayRevision;
      renderedCameraRevision = camera.revision;
      renderedLightingRevision = lightingRevision;
      renderedSliceRevision = sliceRevision;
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
    if (renderer == null || awaitingImage) host.requestFrame();
    canvas.fillLinearGradientRect(new Rect(0, 0, geometry.width, geometry.height),
      0.0,
      0.0,
      0.0,
      geometry.height,
      [new GradientStop(0.0, ViewportBackground.top()), new GradientStop(1.0, ViewportBackground.bottom())]);
    if (gridVisible && gridStep > 0.0) overlays.paintWorkplane(canvas, gridStep, geometry.width, geometry.height);
    if (surface != null) canvas.drawSurface(surface, new Rect(0, 0, geometry.width, geometry.height));
    paintSensors(canvas, geometry.width, geometry.height);
    if (simulationActive && overlaysVisible) missionOverlay.paint(canvas, camera, geometry.width, geometry.height);
    paintCollisions(canvas, geometry.width, geometry.height);
    final drag = assemblyDrag;
    if (drag != null) overlays.paintAssemblyDrag(canvas, drag, geometry.width, geometry.height);
    paintPresentationOffset(canvas, geometry.width, geometry.height);
    final segments = scene.partEdgeSegments;
    if (segments != null && segments.length > 0)
      overlays.paintPartEdges(canvas, scene.requiredObject(scene.selectedId), segments, geometry.width,
        geometry.height);
    sketchOverlay.paint(canvas, geometry.width, geometry.height, gridVisible, sketchPointerX, sketchPointerY);
    if (!simulationActive && scene.selectedSheetFeature() != null && scene.cadSession(scene.selectedId).sheetFlatView)
      overlays.paintSheetBends(canvas, scene.requiredObject(scene.selectedId), scene.selectedSheetFlatPattern(),
        geometry.width, geometry.height);
    if (orbiting()) overlays.paintOrbitPivot(canvas, orbitPivot, geometry.width, geometry.height);
  }

  /**
   * Shows the image the scene renderer last rendered. A step renders into the image already shown, so a new image only
   * arrives with the first render and a new size; while steps are queued, `updateRetainedPaint` watches for it.
   */
  function showRenderedImage():Void {
    var activeRenderer = renderer;
    if (activeRenderer == null) return;
    var rendered = activeRenderer.renderedImage();
    sampleCountEffective = rendered.sampleCount;
    sampleCountMaximum = rendered.maxSampleCount;
    watchRenderedImage(rendered.pending);
    var image = rendered.image;
    if (image == null) return;
    var id = image.nativeHandle().rawValue;
    if (id == shownImageId) {
      image.dispose();
      return;
    }
    var next = GraphicsSurface.fromImage(image);
    image.dispose();
    if (surface != null) surface.dispose();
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
    var rendered = renderer.renderedImage();
    awaitingImage = rendered.pending;
    if (awaitingImage) host.requestFrame();
    var image = rendered.image;
    if (image == null) return false;
    var arrived = image.nativeHandle().rawValue != shownImageId;
    image.dispose();
    return arrived;
  }

  function flying():Bool return navigationPointer != null && navigationMode == 8;

  /** Advance held-key motion once per host frame, independently of key repeat. */
  public function advanceNavigation(deltaSeconds:Float):Void {
    revalidateHover();
    if (!flying()) return;
    var forward = flyAxis(UiKey.W, UiKey.S);
    var right = flyAxis(UiKey.D, UiKey.A);
    var up = flyAxis(UiKey.E, UiKey.Q);
    if (forward == 0 && right == 0 && up == 0) return;
    var speed = Math.max(0.1, camera.distance * 0.5) * (flyFast ? 4.0 : 1.0);
    camera.fly(forward, right, up, speed * Math.max(0.0, Math.min(0.1, deltaSeconds)));
    host.requestFrame();
  }

  function flyAxis(positive:UiKey, negative:UiKey):Int
    return (flyKeys.exists(positive.rawValue) ? 1 : 0) - (flyKeys.exists(negative.rawValue) ? 1 : 0);

  function clearFlyKeys():Void {
    flyKeys.clear();
    flyFast = false;
  }

  function flyKey(event:UiEvent, down:Bool):Bool {
    if (!flying()) return false;
    var key = event.key;
    flyFast = event.modifiers.contains(UiModifier.Shift);
    var shift = key == UiKey.LeftShift || key == UiKey.RightShift;
    if (shift) flyFast = down;
    var movement = key == UiKey.W || key == UiKey.A || key == UiKey.S || key == UiKey.D || key == UiKey.Q
      || key == UiKey.E;
    if (!movement && !shift) return false;
    if (movement) {
      // Flying without moving the pointer is still a gesture, not a click.
      if (down) pointerMoved = true;
      if (down) flyKeys.set(key.rawValue, true);
      else flyKeys.remove(key.rawValue);
    }
    host.requestFrame();
    event.preventDefault();
    event.stopPropagation();
    return true;
  }

  function orbiting():Bool return navigationPointer != null && navigationMode == 1;

  public function diagnosticState():JsonValue return cadkit.parametric.DocumentCodec.toJsonValue({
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
    var frame = presentationFrame();
    return frame != null && frame.sections.length > 0;
  }
  public function inspectObject(id:String):Void {
    preparePresentationFrame();
    var item = scene.object(id);
    if (item == null) throw "No displayed part for this axis";
    var bounds = displayBounds(item);
    var x = (bounds[0] + bounds[3]) / 2, y = (bounds[1] + bounds[4]) / 2, z = (bounds[2] + bounds[5]) / 2;
    var normal = camera.viewDirection();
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
      point: new AssemblyVector(x / presentationScale, y / presentationScale, z / presentationScale),
      normal: new AssemblyVector(-normal[0], -normal[1], -normal[2])
    }]));
    host.requestFrame();
  }
  /** Store authored planes in assembly coordinates, not the view's display frame. */
  function sourceSections(planes:Array<SectionPlane>):Array<SectionPlane> {
    var controller = presentation, frame = presentationFrame();
    return controller == null || frame == null ? planes
      : ViewportPresentation.sourceSections(controller, frame, planes);
  }
  public function clearSection():Void {
    if (onSectionEdit != null) onSectionEdit([]);
  }
  public function flipSection():Void {
    var frame = presentationFrame();
    if (frame == null || onSectionEdit == null) return;
    onSectionEdit(sourceSections([for (plane in frame.sections) {
      occurrence: null, point: plane.point,
      normal: new AssemblyVector(-plane.normal.x, -plane.normal.y, -plane.normal.z)
    }]));
  }
  function sectionView(view:SceneView):SceneView {
    applyPresentation(view);
    var frame = presentationResult;
    if (frame != null) for (plane in frame.sections) {
      var n = plane.normal, p = plane.point;
      view.addClipPlane(n.x, n.y, n.z, -presentationScale * (n.x * p.x + n.y * p.y + n.z * p.z));
    }
    applySlice(view);
    return view;
  }

  static inline var CAMERA_TRANSITION_SECONDS = 0.35;

  /** Steps a camera transition; call once per frame before the view is built. True while it is still moving. */
  public function advanceCamera():Bool {
    var moving = camera.advance(std.time.Clock.unixTime());
    if (moving) host.requestFrame();
    return moving;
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

  function applySlice(view:SceneView):Void {
    if (!isSliced()) return;
    var space = scene.sketchSpace();
    if (space == null) return;
    var normal = space.worldNormal(), origin = space.toWorld(0, 0);
    // Kept side: normal . p + distance >= 0. Keep what lies behind the plane as seen from the camera, with a hair of room so the
    // sketch's own plane (and a face it lies on) is not clipped away.
    var eye = camera.eyePosition();
    var facing = (eye[0] - origin.x) * normal.x + (eye[1] - origin.y) * normal.y + (eye[2] - origin.z) * normal.z >= 0
      ? 1.0 : -1.0;
    var distance = facing * (normal.x * origin.x + normal.y * origin.y + normal.z * origin.z);
    view.addClipPlane(-facing * normal.x, -facing * normal.y, -facing * normal.z, distance + 1e-4);
  }

  public function isOrthographic():Bool return camera.orthographic;

  /** Switches between perspective and parallel projection, keeping the framing. */
  public function toggleOrthographic():Void {
    camera.setOrthographic(!camera.orthographic);
    sketchDragRevision++;
    host.requestFrame();
  }

  function renderViewKey():String {
    return scene.visualRevision + ":" + scene.selectionRevision + ":" + runtimeRevision + ":" + simulationActive
      + ":" + presentationRevision + ":" + lightingRevision + ":" + sliceRevision + ":" + camera.orthographic + ":"
      + scene.hasActiveSketchEdit() + ":" + hoverRevision + ":" + collisionRevision
      + ":" + cosmeticThreadsVisible + ":" + readOnly + ":" + gridVisible + ":" + gridStep;
  }

  /** Camera motion changes projection and lighting, not the scene's presentation overrides. */
  function prepareRenderView(projection:Transform):SceneView {
    var view = retainedRenderView;
    if (view == null || retainedRenderViewKey != renderViewKey()) {
      view = sectionView(scene.configureRenderView(new SceneView(), projection, displayPoses(),
        hoveredObjectId, hoveredFaceIndex, collisionPairs, cosmeticThreadsVisible));
      var sourceSelection = scene.sourceSelection;
      var sourceFeatures = sourceSelection == null ? null : sourceSelection();
      view.setFullDetail(readOnly || scene.part?.focusedStep != null
        || (sourceFeatures != null && sourceFeatures.length > 0));
      retainedRenderView = view;
      // Creating derived overlays can publish a new visual revision; retain the resulting state.
      retainedRenderViewKey = renderViewKey();
    } else view.setViewProjection(projection);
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
      var scale = Math.tan(nativekit.scene.PerspectiveCamera.FOV_Y * Math.PI / 360.0);
      view.setWorkplaneGrid(camera.eyePosition(),
        camera.studioDirection(0.0, 0.0, -1.0),
        camera.studioDirection(scale * aspect(), 0.0, 0.0),
        camera.studioDirection(0.0, scale, 0.0),
        gridStep,
        camera.distance);
    }
    var look = ViewportLook.preset(lightingPreset);
    var directions:Array<Float> = [], colors:Array<Float> = [];
    for (light in look.lights) {
      // Look directions point from each light into the scene; the shader needs the reverse.
      var direction = camera.studioDirection(-light.direction[0], -light.direction[1], -light.direction[2]);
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
    var ids = selectionTree == null ? [scene.selectedId] : selectionTree.selectedObjects();
    var bounds:Null<Array<Float>> = null;
    for (id in ids) {
      var item = scene.object(id);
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
    var items = scene.items();
    if (items.length == 0) {
      resetView();
      return;
    }
    var minX = 1000000000.0, minY = 1000000000.0, minZ = 1000000000.0;
    var maxX = -1000000000.0, maxY = -1000000000.0, maxZ = -1000000000.0;
    for (item in items) {
      if (!scene.isVisible(item.id) || presentationHidden(item.id)) continue;
      var bounds = displayBounds(item);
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
    if (active) for (pose in simulationPoses) if (!simulationPoseById.exists(pose.id)) simulationPoseById.set(pose.id,
      pose);
    robotVisuals = robots == null ? [] : robots.copy();
    annotationRobots = ViewportRobotAnnotations.measured(robotVisuals);
  }
  /** Master visibility for inspection annotations and live mission overlays. */
  public function setSimulationOverlays(visible:Bool):Void overlaysVisible = visible;

  public function annotationsRequested():Bool return overlaysVisible && annotations.any();

  public function setAnnotationRobots(robots:Array<app.ViewportRobotAnnotations.ViewportRobotAnnotation>,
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
  public function setCollisions(pairs:Array<SceneCollision.SceneCollisionPair>):Void {
    if (ViewportOverlays.sameCollisionPairs(collisionPairs, pairs)) return;
    collisionPairs = pairs;
    collisionRevision++;
  }

  public function collisionPairCount():Int return collisionPairs.length;

  function paintCollisions(canvas:Canvas, width:Float, height:Float):Void {
    if (!overlaysVisible || !annotations.enabled || collisionPairs.length == 0) return;
    var selected = selectionTree == null ? [scene.selectedId] : selectionTree.selectedObjects();
    var projection = camera.viewProjection(width / Math.max(1.0, height));
    overlays.paintCollisions(canvas, collisionPairs, annotations, selected, occlusionView(projection), width, height);
  }
  public function setMissionOverlay(overlay:Null<MissionOverlay>):Void missionOverlay.set(overlay);
  public function editingEnabled():Bool return !readOnly && !simulationActive;

  public function dragging():Bool return navigationMode == PARAMETER_DRAG || objectDrag != null || assemblyDrag != null
    || matePick != null
    || sketchGesture || offsetOriginal != null;

  /** Starts picking two faces for a mate: the next clicks on faces go to `tool` until it finishes or is cancelled. */
  public function beginMatePick(tool:MatePickTool):Void {
    cancelExtrusionPick();
    matePick = tool;
    matePickRevision++;
    host.requestFrame();
  }

  public function beginExtrusionPick(pick:(String, Array<Float>) -> Bool, cancelled:Void->Void):Void {
    cancelExtrusionPick();
    matePick = null;
    extrusionPick = pick;
    extrusionPickCancelled = cancelled;
    matePickRevision++;
    host.requestFrame();
  }

  public function cancelExtrusionPick():Void {
    var cancelled = extrusionPickCancelled;
    extrusionPick = null;
    extrusionPickCancelled = null;
    if (cancelled != null) {
      cancelled();
      matePickRevision++;
      host.requestFrame();
    }
  }

  /** The face mate being picked, or null. */
  public function activeMatePick():Null<MatePickTool> return matePick;

  /** What the mate tool asks for, or what it did; null when no mate is being picked. */
  public function matePickMessage():Null<String> return extrusionPick != null
    ? "Pick a profile mounting surface (Esc cancels)" : matePick == null ? null : matePick.message;

  /** Hands a clicked face to the mate tool; it ends once the mate is added. */
  function pickMateFace(sceneId:Null<String>, faceIndex:Int):Void {
    var tool = matePick;
    if (tool == null) return;
    tool.pick(sceneId, faceIndex);
    if (tool.finished) matePick = null;
    matePickRevision++;
    host.requestFrame();
  }

  /** While a jointed part is dragged, why it is or is not following the cursor; null otherwise. */
  public function assemblyDragMessage():Null<String> return assemblyDrag == null ? null : assemblyDrag.message();

  function finishParameter(commit:Bool):Void {
    if (parameters != null) parameters.finish(commit && editingEnabled());
    parameterRevision++;
    host.requestFrame();
  }

  public function commitDrag():Null<PerspectivePointer> {
    if (navigationMode == PARAMETER_DRAG) {
      finishParameter(true);
      return releaseNavigation();
    }
    if (sketchGesture) {
      endSketchGesture(true);
      return releaseNavigation();
    }
    if (objectDrag != null) {
      objectDrag.commit();
      objectDrag = null;
    } else if (assemblyDrag != null) {
      assemblyDrag.commit();
      assemblyDrag = null;
      assemblyDragRevision++;
    } else return null;
    return releaseNavigation();
  }

  public function cancelDrag():Null<PerspectivePointer> {
    if (navigationMode == PARAMETER_DRAG) {
      finishParameter(false);
      return releaseNavigation();
    }
    if (extrusionPick != null) {
      cancelExtrusionPick();
      return null;
    }
    if (offsetOriginal != null) {
      finishPresentationOffsetEdit(false);
      return navigationPointer == null ? null : releaseNavigation();
    }
    if (sketchGesture) {
      endSketchGesture(false);
      return releaseNavigation();
    }
    if (matePick != null && navigationPointer == null) {
      matePick = null;
      matePickRevision++;
      return null;
    }
    if (objectDrag != null) {
      objectDrag.cancel();
      objectDrag = null;
    } else if (assemblyDrag != null) {
      assemblyDrag.cancel();
      assemblyDrag = null;
      assemblyDragRevision++;
    } else return null;
    return releaseNavigation();
  }

  /** Starts an IK drag when the press lands on a joint-driven part; the drag plane faces the camera. */
  function beginAssemblyDrag(localX:Float, localY:Float):Bool {
    fitCameraClipRange();
    var ray = camera.screenRay(localX, localY, viewportWidth, viewportHeight);
    var view = pickView(null);
    var hit = scene.pickHitRayWithView(view,
      ray.originX,
      ray.originY,
      ray.originZ,
      ray.directionX,
      ray.directionY,
      ray.directionZ);
    if (hit.id == "scene" || !Math.isFinite(hit.x) || !Math.isFinite(hit.y) || !Math.isFinite(hit.z)) return false;
    var drag = scene.beginAssemblyDrag(hit.id, [hit.x, hit.y, hit.z]);
    if (drag == null) return false;
    var normal = camera.viewDirection();
    assemblyDragPlane = [hit.x, hit.y, hit.z, normal[0], normal[1], normal[2]];
    assemblyDrag = new FrameAssemblyDrag(drag);
    assemblyDragRevision++;
    return true;
  }

  /** Apply input before panels, collision queries and presentation sample this frame. */
  public function flushAssemblyDrag():Void {
    var drag = assemblyDrag;
    if (drag != null && drag.flush()) assemblyDragRevision++;
  }

  function updateAssemblyDrag(localX:Float, localY:Float):Void {
    var drag = assemblyDrag;
    if (drag == null) return;
    var ray = camera.screenRay(localX, localY, viewportWidth, viewportHeight);
    var p = assemblyDragPlane;
    var denominator = ray.directionX * p[3] + ray.directionY * p[4] + ray.directionZ * p[5];
    if (Math.abs(denominator) < 1e-9) return;
    var distance = ((p[0]
      - ray.originX) * p[3] + (p[1] - ray.originY) * p[4] + (p[2] - ray.originZ) * p[5]) / denominator;
    if (distance < 0.0) return;
    drag.update(ray.originX + ray.directionX * distance,
      ray.originY + ray.directionY * distance,
      ray.originZ + ray.directionZ * distance);
    assemblyDragRevision++;
    host.requestFrame();
  }

  function releaseNavigation():Null<PerspectivePointer> {
    var pointer = navigationPointer;
    var wasOrbiting = orbiting();
    navigationPointer = null;
    navigationMode = 0;
    clearFlyKeys();
    if (wasOrbiting) host.requestFrame();
    return pointer == null ? null : new PerspectivePointer(pointer, pointerX, pointerY);
  }

  public function pick(localX:Float, localY:Float):String {
    fitCameraClipRange();
    var ray = camera.screenRay(localX, localY, viewportWidth, viewportHeight);
    var view = pickView(displayPoses());
    return scene.pickRayWithView(view,
      ray.originX,
      ray.originY,
      ray.originZ,
      ray.directionX,
      ray.directionY,
      ray.directionZ,
      edgeAngularTolerance(localX, localY));
  }

  public function hoveredId():Null<String> return hoveredObjectId;

  public function hoveredFace():Int return hoveredFaceIndex;

  function updateHover(localX:Float, localY:Float):Void {
    if (readOnly) return;
    fitCameraClipRange();
    var ray = camera.screenRay(localX, localY, viewportWidth, viewportHeight);
    // A running simulation poses the scene, so hover must test the posed geometry, as picking does.
    var hit = simulationActive
      || presentation != null ? scene.hoverHitRayWithView(pickView(displayPoses()),
      ray.originX,
      ray.originY,
      ray.originZ,
      ray.directionX,
      ray.directionY,
      ray.directionZ) : scene.hoverHitRay(ray.originX,
      ray.originY,
      ray.originZ,
      ray.directionX,
      ray.directionY,
      ray.directionZ);
    var next:Null<String> = hit.id;
    var nextFace = hit.faceIndex;
    if (next == "scene") next = null;
    if (next != null && scene.object(next) != null && !scene.isVisible(next)) {
      next = null;
      nextFace = -1;
    }
    if (next == hoveredObjectId && nextFace == hoveredFaceIndex) return;
    hoveredObjectId = next;
    hoveredFaceIndex = next == null ? -1 : nextFace;
    hoverRevision++;
    host.requestFrame();
  }

  /**
   * The scene changed (a part shown or hidden, isolated, moved) while the cursor stood still, so what is under it may
   * have changed too: test it again, or drop a hover on a part that is now hidden. Under a drag the hover stays cleared,
   * and under a running simulation, whose revisions tick every frame, only a hidden part is dropped.
   */
  function revalidateHover():Void {
    if (hoverSceneRevision == scene.visualRevision) return;
    hoverSceneRevision = scene.visualRevision;
    // A hover on a part that is now hidden is gone, wherever the cursor is.
    var hovered = hoveredObjectId;
    if (hovered != null
      && scene.object(hovered) != null && !scene.isVisible(hovered)) clearHover();
    if (!cursorInside || readOnly || navigationPointer != null) return;
    if (simulationActive) {
      var activeHover = hoveredObjectId;
      if (activeHover != null && !scene.isVisible(activeHover)) clearHover();
      return;
    }
    updateHover(cursorX, cursorY);
  }

  function clearHover():Void {
    if (hoveredObjectId == null && hoveredFaceIndex < 0) return;
    hoveredObjectId = null;
    hoveredFaceIndex = -1;
    hoverRevision++;
    host.requestFrame();
  }

  function edgeAngularTolerance(localX:Float, localY:Float):Float {
    var width = viewportWidth, height = viewportHeight;
    var center = camera.screenRay(localX, localY, width, height);
    var offset = camera.screenRay(localX + 3.0, localY, width, height);
    var dot = center.directionX
      * offset.directionX + center.directionY * offset.directionY + center.directionZ * offset.directionZ;
    return Math.acos(Math.max(-1.0, Math.min(1.0, dot)));
  }

  /** Whether a right click may open the context menu: not while a sketch or a modal pick owns the viewport. */
  function contextMenuAvailable():Bool return !readOnly && matePick == null
    && extrusionPick == null && offsetOriginal == null && scene.part?.overlaySketch == null
    && !scene.hasActiveSketchEdit();

  /** Only completed clicks on the same displayed face can open a feature draft. */
  function clickAt(x:Float, y:Float, toggle:Bool = false):Void {
    final prior = lastPartClick;
    lastPartClick = null;
    final part = scene.part;
    final before = part?.focusedStep;
    final face = scene.pickedFace?.index;
    final id = selectAt(x, y, toggle);
    if (part == null || !editingEnabled() || id != part.objectId) return;
    final step = part.focusedStep;
    final pick = scene.pickedFace;
    if (step == null || pick == null || part.editingFeature) return;
    final now = std.time.Clock.unixTime();
    if (prior != null && prior.step == step && before == step && prior.face == pick.index && face == pick.index
      && now - prior.time <= app.editor.SketchViewportInput.DOUBLE_CLICK_SECONDS
      && Math.abs(x - prior.x) <= app.editor.SketchViewportInput.DOUBLE_CLICK_PIXELS
      && Math.abs(y - prior.y) <= app.editor.SketchViewportInput.DOUBLE_CLICK_PIXELS) {
      // A step that cannot be edited now reports why.
      part.beginFeature(part.timeline.indexOf(step));
      host.requestFrame();
    } else lastPartClick = {step: step, face: pick.index, x: x, y: y, time: now};
  }

  function selectAt(localX:Float, localY:Float, toggle:Bool = false):String {
    var id:String;
    if (!editingEnabled()) {
      fitCameraClipRange();
      var ray = camera.screenRay(localX, localY, viewportWidth, viewportHeight);
      var view = pickView(displayPoses());
      id = scene.selectPickedRayWithView(view, ray.originX, ray.originY, ray.originZ, ray.directionX, ray.directionY,
        ray.directionZ,
        edgeAngularTolerance(localX, localY));
    } else {
      fitCameraClipRange();
      var ray = camera.screenRay(localX, localY, viewportWidth, viewportHeight);
      var view = pickView(null);
      id = scene.selectRayWithView(view,
        ray.originX,
        ray.originY,
        ray.originZ,
        ray.directionX,
        ray.directionY,
        ray.directionZ,
        edgeAngularTolerance(localX, localY), toggle);
    }
    // A tree-only assembly selection already has scene.selectedId == "scene".
    // Clear it explicitly when an empty-space click leaves that object id unchanged.
    var tree = selectionTree;
    if (id == "scene" && tree != null) tree.selectKey("scene");
    return id;
  }

  public static function pickScene(scene:EditorScene,
      camera:PerspectiveCamera,
      width:Float,
      height:Float,
      localX:Float,
      localY:Float):String {
    var ray = camera.screenRay(localX, localY, width, height);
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
    var revision = scene.visualRevision + ":" + runtimeRevision + ":" + simulationActive + ":" + presentationRevision;
    if (clipBoundsRevision == revision) return;
    clipBounds.truncate(0);
    for (item in scene.items()) {
      if (!app.editor.SceneVisibility.shown(item.visible, item.hiddenBy) || presentationHidden(item.id)) continue;
      if (simulationActive || presentation != null) {
        var index = clipBounds.length;
        if (index == clipBoundsScratch.length) clipBoundsScratch.push([0.0, 0.0, 0.0, 0.0, 0.0, 0.0]);
        var pose = presentation == null ? simulationPoseById.get(item.id) : presentationPoseById.get(item.id);
        var position = pose == null ? [item.x, item.y, item.z] : pose.position;
        var rotation = pose == null ? (item.rotation == null ? [0.0, 0.0, 0.0, 1.0] : item.rotation) : pose.rotation;
        var bounds = clipBoundsScratch[index];
        ViewportFraming.poseBounds(item, position, rotation, bounds);
        clipBounds.push(bounds);
      } else {
        var world = scene.info(item.id).bounds();
        if (world.valid) clipBounds.push([world.minX, world.minY, world.minZ, world.maxX, world.maxY, world.maxZ]);
      }
    }
    clipBoundsRevision = revision;
  }

  function fitCameraClipRange():Void {
    updateClipBounds();
    camera.fitClipRange(clipBounds,
      new nativekit.scene.DepthPrecision(SceneRenderer.depthBits(), viewportHeight, centreFocusDepth()),
      aspect(),
      !readOnly ? 0.0 : Math.max(5, Math.min(110, nativekit.scene.PerspectiveCamera.FOV_Y * inspectionZoom)));
  }

  /** This viewport's camera, size, lens and presentation cursor; the host adds what is open. */
  public function viewState():app.editor.ViewportState {
    var controller = presentation;
    var recorded:Null<app.editor.ViewportState.ViewportPresentationState> = null;
    if (controller != null) {
      var cursor = controller.cursor;
      recorded = {
        view: cursor.view,
        explode: cursor.explode,
        procedure: cursor.procedure,
        step: cursor.step,
        progress: cursor.progress
      };
    }
    return {
      format: app.editor.ViewportState.ViewportStates.FORMAT,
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
  public function applyViewState(state:app.editor.ViewportState):Void {
    var recorded = state.presentation;
    if (recorded != null) {
      var controller = presentation;
      if (controller == null) throw "The viewport state records a presentation, but none is open";
      if (!controller.restoreCursor(new PresentationCursor(recorded.view, recorded.explode, recorded.procedure,
        recorded.step, recorded.progress))) throw 'The open presentation has no view ${recorded.view} at that step';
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
    var state = pendingViewState;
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
  public function captureDepth(width:Int, height:Int):app.editor.ViewportDepth {
    ensureRenderer();
    var target = renderer;
    if (target == null) throw "The viewport has no renderer to capture depth with";
    scene.prepareFrame(cosmeticThreadsVisible);
    var shownWidth = viewportWidth, shownHeight = viewportHeight;
    updateViewportSize(width, height);
    var fov = !readOnly ? nativekit.scene.PerspectiveCamera.FOV_Y : Math.max(5,
      Math.min(110, nativekit.scene.PerspectiveCamera.FOV_Y * inspectionZoom));
    var result:app.editor.ViewportDepth;
    try {
      fitCameraClipRange();
      var view = prepareRenderView(camera.viewProjection(aspect(), -1, -1, readOnly ? fov : 0));
      var snapshot = scene.renderSnapshot();
      var window = target.captureDepth(snapshot, view, width, height);
      var objects = std.bytes.Bytes.alloc(width * height * 4), faces = std.bytes.Bytes.alloc(width * height * 4);
      target.captureSurfaceIds(snapshot, view, width, height, objects, faces);
      var focus = centreFocusDepth();
      result = new app.editor.ViewportDepth(width, height, window, camera.clipNear, camera.clipFar, fov,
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
    var target = renderer;
    if (target == null) throw "The viewport has no renderer to capture a frame with";
    scene.prepareFrame(cosmeticThreadsVisible);
    var shownWidth = viewportWidth, shownHeight = viewportHeight;
    updateViewportSize(width, height);
    var fov = !readOnly ? nativekit.scene.PerspectiveCamera.FOV_Y : Math.max(5,
      Math.min(110, nativekit.scene.PerspectiveCamera.FOV_Y * inspectionZoom));
    var pixels:std.bytes.Bytes;
    try {
      fitCameraClipRange();
      var view = prepareRenderView(camera.viewProjection(aspect(), -1, -1, readOnly ? fov : 0));
      pixels = target.captureRgba8(scene.renderSnapshot(), view, width, height, 0.0, 0.0, 0.0, 0.0);
      // The capture brought the render plan up to this snapshot, so the next live frame must not apply its changes again.
      var changes = scene.takeRenderChanges();
      if (changes != null) changes.dispose();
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
    var key = clipBoundsRevision + ":" + camera.revision;
    if (key == focusDepthKey) return focusDepth;
    focusDepthKey = key;
    focusDepth = 0.0;
    var eye = camera.eyePosition(), back = camera.viewDirection();
    // The pick frustum-culls with its projection's near and far planes. Those must not
    // come from the fitted clip range this depth sizes: a camera moved close to a part
    // would then cull that part behind the previous, farther near plane.
    var view = sectionView(scene.configureRenderView(new SceneView(),
      camera.viewProjection(aspect(), camera.distance * 1e-6, camera.distance * 1e6),
      displayPoses(),
      null,
      -1,
      null,
      cosmeticThreadsVisible));
    var hit = scene.surfaceHitRayWithView(view, eye[0], eye[1], eye[2], -back[0], -back[1], -back[2]);
    if (hit != null)
      focusDepth = Math.max(0.0,
        -((hit[0] - eye[0]) * back[0] + (hit[1] - eye[1]) * back[1] + (hit[2] - eye[2]) * back[2]));
    return focusDepth;
  }

  function displayTransform(item:EditorSceneObject):Transform {
    if (simulationActive || presentation != null) {
      var cached = simulationTransforms.get(item.id);
      if (cached != null) return cached;
      var pose = presentation == null ? simulationPoseById.get(item.id) : presentationPoseById.get(item.id);
      if (pose != null) {
        if (simulationTransformCount
          == simulationTransformScratch.length) simulationTransformScratch.push(Transform.identity());
        var transform = ViewportFraming.poseTransform(pose.position,
          pose.rotation,
          simulationTransformScratch[simulationTransformCount++]);
        simulationTransforms.set(item.id, transform);
        return transform;
      }
    }
    return ViewportFraming.poseTransform([item.x, item.y, item.z],
      item.rotation == null ? [0, 0, 0, 1] : item.rotation);
  }

  public function dispose():Void {
    cancelExtrusionPick();
    sketchOverlay.dispose();
    if (parameters != null) parameters.dispose();
    parameters = null;
    clipBounds.truncate(0);
    clipBoundsRevision = "";
    retainedRenderView = null;
    retainedRenderViewKey = "";
    paintNodeId = null;
    paintNode = null;
    submittedPaintKey = null;
    clearFlyKeys();
    if (surface != null) surface.dispose();
    surface = null;
    shownImageId = 0;
    awaitingImage = false;
    if (renderer != null) renderer.dispose();
    renderer = null;
  }

  function paintSensors(canvas:Canvas, width:Float, height:Float):Void {
    if (!overlaysVisible || !annotations.any() || annotationRobots.length == 0) return;
    var projection = camera.viewProjection(width / Math.max(1.0, height));
    overlays.paintRobots(canvas, projection, annotationRobots, annotations, occlusionView(projection), width, height);
  }

  /** The displayed scene to test annotations against, or null when they show through geometry. */
  function occlusionView(projection:Transform):Null<SceneView>
    return annotations.throughGeometry ? null : pickView(displayPoses(), projection);

  /** The posed, visible, sectioned scene picking tests, without any hover or collision highlight. */
  function pickView(poses:Null<Array<SimulationPoseVisual>>, ?projection:Transform):SceneView
    return sectionView(scene.configureRenderView(new SceneView(), projection ?? camera.viewProjection(aspect()), poses,
      null, -1, null, cosmeticThreadsVisible));

  /** The spacing of a sketch grid line for a pixel size: 1, 2 or 5 times a power of ten, about sixty pixels apart. */
  public static function gridSpacing(pixel:Float):Float return ViewportSketchOverlay.gridSpacing(pixel);

  /** The press, moves and release of a sketch tool gesture come from navigation mode 4; this ends it (`keep`: with a release, otherwise by cancelling). */
  function endSketchGesture(keep:Bool):Void {
    sketchGesture = false;
    var space = scene.sketchSpace();
    var at = space == null ? null
      : app.editor.SketchViewportInput.toSketch(space, camera, sketchPointerX, sketchPointerY, viewportWidth,
      viewportHeight);
    if (keep && at != null) scene.sketchPointer(2, at.x, at.y, at.pixel);
    else scene.sketchKey("Escape");
    sketchDragRevision++;
  }

  function ensureRenderer():Void {
    if (renderer != null || host.gpuRendererId == 0) return;
    renderer = SceneRenderer.createBorrowedId(host.gpuRendererId);
  }

  function aspect():Float return viewportWidth / viewportHeight;

  /**
   * Two-finger touchpad scrolling navigates like a middle drag: it orbits, or pans with Shift, and Ctrl+scroll zooms
   * like the wheel. A mouse wheel, or a device the platform cannot name, keeps zooming.
   */
  function touchpadNavigation(event:UiEvent):Bool {
    if (event.scrollSource() != ScrollSource.Continuous || event.modifiers.contains(UiModifier.Control)) return false;
    // A scroll moves content opposite to the fingers; dragging moves it with them.
    var deltaX = -event.deltaX, deltaY = -event.deltaY;
    if (Math.isFinite(deltaX) && Math.isFinite(deltaY) && (deltaX != 0 || deltaY != 0)) {
      if (event.modifiers.contains(UiModifier.Shift)) camera.pan(deltaX * inspectionLensScale(),
        deltaY * inspectionLensScale(),
        viewportHeight);
      else {
        var now = haxeon.platform.app.PlatformClock.now();
        // Framing or resetting the view mid-gesture clears the pivot; the next scroll picks one again.
        if (now - touchpadOrbitAt > TOUCHPAD_GESTURE_PAUSE || orbitPivot == null) chooseOrbitPivot(event.localX,
          event.localY);
        touchpadOrbitAt = now;
        var pivot = orbitPivot;
        if (pivot == null) camera.orbit(deltaX, deltaY);
        else camera.orbitAround(deltaX, deltaY, pivot[0], pivot[1], pivot[2]);
      }
      host.requestFrame();
    }
    event.preventDefault();
    event.stopPropagation();
    return true;
  }

  function chooseOrbitPivot(localX:Float, localY:Float):Void {
    if (readOnly) {
      orbitPivot = [camera.targetX, camera.targetY, camera.targetZ];
      return;
    }
    fitCameraClipRange();
    var ray = camera.screenRay(localX, localY, viewportWidth, viewportHeight);
    var view = pickView(displayPoses());
    var hit = scene.pickHitRayWithView(view,
      ray.originX,
      ray.originY,
      ray.originZ,
      ray.directionX,
      ray.directionY,
      ray.directionZ);
    if (hit.id != "scene" && Math.isFinite(hit.x) && Math.isFinite(hit.y) && Math.isFinite(hit.z)) orbitPivot = [
      hit.x,
      hit.y,
      hit.z
    ];
    else if (orbitPivot == null) orbitPivot = [camera.targetX, camera.targetY, camera.targetZ];
  }

  function installNavigation(node:RenderNode):Void {
    node.on(UiEventKind.KeyDown, event -> {
      if (event.key == UiKey.Escape && (offsetOriginal != null || navigationMode == PARAMETER_DRAG)) {
        cancelDrag();
        event.releasePointer();
        event.preventDefault();
        event.stopPropagation();
      }
    });
    node.on(UiEventKind.PointerDown, (event:UiEvent) -> {
      if (navigationPointer != null) return;
      if (event.button == 1) {
        if (readOnly) {
          event.preventDefault();
          event.stopPropagation();
          return;
        }
        clearFlyKeys();
        flyFast = event.modifiers.contains(UiModifier.Shift);
        navigationPointer = event.pointerId;
        navigationMode = 8;
        pointerX = pointerStartX = event.x;
        pointerY = pointerStartY = event.y;
        pointerMoved = false;
        clearHover();
        event.capturePointer();
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      if (event.button != 0 && event.button != 2) return;
      var navigate = event.button == 2 || (event.button == 0 && event.modifiers.contains(UiModifier.Alt));
      if (navigate) {
        navigationPointer = event.pointerId;
        navigationMode = event.modifiers.contains(UiModifier.Shift) ? 2 : 1;
        pointerX = pointerStartX = event.x;
        pointerY = pointerStartY = event.y;
        pointerMoved = false;
        if (orbiting()) {
          chooseOrbitPivot(event.localX, event.localY);
          host.requestFrame();
        }
        clearHover();
        event.capturePointer();
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      if (readOnly) {
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      if (event.button == 0 && editingEnabled() && offsetOriginal == null && parameters != null
        && parameters.begin(camera, viewportWidth, viewportHeight, event.localX, event.localY)) {
        navigationPointer = event.pointerId;
        navigationMode = PARAMETER_DRAG;
        pointerX = pointerStartX = event.x;
        pointerY = pointerStartY = event.y;
        parameterRevision++;
        clearHover();
        event.capturePointer();
        event.preventDefault();
        event.stopPropagation();
        host.requestFrame();
        return;
      }
      var handle = offsetHandle(viewportWidth, viewportHeight);
      if (event.button == 0 && offsetOriginal != null && editingEnabled()) {
        if (handle == null || offsetDraft == null) {
          event.preventDefault();
          event.stopPropagation();
          return;
        }
        var dx = event.localX - handle[2], dy = event.localY - handle[3];
        var ax = handle[2] - handle[0], ay = handle[3] - handle[1];
        if (dx * dx + dy * dy <= 144 && ax * ax + ay * ay > 4) {
          offsetDragAxis = [ax, ay];
          offsetDragDistance = offsetDraft.distance;
          navigationPointer = event.pointerId;
          navigationMode = 9;
          pointerStartX = event.x;
          pointerStartY = event.y;
          event.capturePointer();
          event.preventDefault();
          event.stopPropagation();
          return;
        }
        // Blank canvas dismisses this modal preview without starting an engineering drag.
        if (pick(event.localX, event.localY) == "scene") {
          cancelPresentationOffsetEdit();
          var tree = selectionTree;
          if (tree != null) tree.selectKey("scene");
          else scene.select("scene");
          host.requestFrame();
        }
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      updateHover(event.localX, event.localY);
      var slotPick = extrusionPick;
      if (event.button == 0 && slotPick != null && editingEnabled()) {
        fitCameraClipRange();
        var ray = camera.screenRay(event.localX, event.localY, Math.max(1.0, viewportWidth),
          Math.max(1.0, viewportHeight));
        var view = pickView(null);
        var hit = scene.pickHitRayWithView(view, ray.originX, ray.originY, ray.originZ, ray.directionX, ray.directionY,
          ray.directionZ);
        if (slotPick(hit.id, [hit.x, hit.y, hit.z])) cancelExtrusionPick();
        host.requestFrame();
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      if (event.button == 0 && matePick != null) {
        pickMateFace(hoveredObjectId, hoveredFaceIndex);
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      final part = scene.part;
      if (event.button == 0 && editingEnabled() && (part?.overlaySketch != null || scene.hasActiveSketchEdit())) {
        final space = part?.overlaySketch?.space ?? scene.sketchSpace();
        final at = space == null ? null
          : app.editor.SketchViewportInput.toSketch(space, camera, event.localX, event.localY, viewportWidth,
          viewportHeight);
        if (at == null) return;
        final now = std.time.Clock.unixTime();
        final clicks = now - sketchLastPressTime <= app.editor.SketchViewportInput.DOUBLE_CLICK_SECONDS
          && Math.abs(event.localX - sketchLastPressX) <= app.editor.SketchViewportInput.DOUBLE_CLICK_PIXELS
          && Math.abs(event.localY - sketchLastPressY) <= app.editor.SketchViewportInput.DOUBLE_CLICK_PIXELS ? 2 : 1;
        sketchLastPressTime = clicks == 2 ? -1.0 : now;
        sketchLastPressX = event.localX;
        sketchLastPressY = event.localY;
        sketchPointerX = event.localX;
        sketchPointerY = event.localY;
        // A glyph or a dimension's label is not geometry: a click selects its constraint, a double click on a dimension types over its
        // value, and dragging a dimension's label moves it.
        final tool = scene.sketchToolName();
        final pickLabels = tool == null || tool == "select" || tool == "dimension";
        var label = pickLabels ? sketchOverlay.constraintAt(event.localX, event.localY) : null;
        if (label != null) {
          var dimension = sketchOverlay.isDimensionAt(event.localX, event.localY);
          if (clicks == 2 && dimension) {
            scene.sketchBeginDimensionEdit(label);
            sketchDragRevision++;
          } else if (scene.hasActiveSketchEdit()) {
            scene.sketchSelectConstraint(label, event.modifiers.contains(UiModifier.Shift));
            if (dimension) {
              labelDragId = label;
              labelDragStart = at;
              labelDragOrigin = scene.sketchLabelOffset(label);
              navigationPointer = event.pointerId;
              navigationMode = 6;
              pointerX = event.x;
              pointerY = event.y;
              event.capturePointer();
            }
          }
          event.preventDefault();
          event.stopPropagation();
          host.requestFrame();
          return;
        }
        if (scene.sketchEditingDimension() != null) scene.sketchKey("Escape");
        if (scene.hasActiveSketchEdit()) {
          scene.sketchSetGrid(gridSnapEnabled, gridStep);
          pickSourceEdge(event);
          scene.sketchPointer(0, at.x, at.y, at.pixel, event.modifiers.contains(UiModifier.Shift),
            event.modifiers.contains(UiModifier.Control), clicks);
          sketchGesture = true;
          sketchDragRevision++;
          navigationPointer = event.pointerId;
          navigationMode = 4;
          pointerX = event.x;
          pointerY = event.y;
          event.capturePointer();
          event.preventDefault();
          event.stopPropagation();
          host.requestFrame();
          return;
        }
      }
      navigationPointer = event.pointerId;
      navigationMode = 7; // Selection without camera movement.
      pressLocalX = event.localX;
      pressLocalY = event.localY;
      pressButton = event.button;
      pressObjectId = event.button == 0 ? pick(event.localX, event.localY) : "scene";
      dragAttempted = false;
      pointerX = event.x;
      pointerY = event.y;
      pointerStartX = event.x;
      pointerStartY = event.y;
      pointerMoved = false;
      event.capturePointer();
      event.preventDefault();
      event.stopPropagation();
    });
    node.on(UiEventKind.PointerMove, (event:UiEvent) -> {
      cursorInside = true;
      cursorX = event.localX;
      cursorY = event.localY;
      if (navigationPointer == null) {
        if (scene.hasActiveSketchEdit()) sketchMove(event);
        else updateHover(event.localX, event.localY);
        return;
      }
      if (event.pointerId != navigationPointer) return;
      if (navigationMode == PARAMETER_DRAG) {
        pointerX = event.x;
        pointerY = event.y;
        final tool = parameters;
        if (tool != null && editingEnabled()) tool.move(pointerX - pointerStartX, pointerY - pointerStartY);
        parameterRevision++;
        host.requestFrame();
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      if (navigationMode == 9) {
        if (!editingEnabled()) {
          finishPresentationOffsetEdit(false);
          navigationPointer = null;
          navigationMode = 0;
          event.releasePointer();
          return;
        }
        var ax = offsetDragAxis[0], ay = offsetDragAxis[1];
        var distance = offsetDragDistance + ((event.x - pointerStartX)
          * ax + (event.y - pointerStartY) * ay) / (ax * ax + ay * ay) * offsetHandleLength / presentationScale;
        previewPresentationOffset(Math.max(0, Math.min(1e9, distance)));
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      var deltaX = event.x - pointerX, deltaY = event.y - pointerY;
      pointerX = event.x;
      pointerY = event.y;
      if (Math.abs(event.x - pointerStartX) >= 3.0 || Math.abs(event.y - pointerStartY) >= 3.0) pointerMoved = true;
      if (navigationMode == 7
        && pointerMoved && !dragAttempted && pressButton == 0 && editingEnabled() && pressObjectId != "scene") {
        dragAttempted = true;
        selectAt(pressLocalX, pressLocalY);
        objectDrag = PerspectiveSceneDrag.begin(scene,
          camera,
          pressObjectId,
          pressLocalX,
          pressLocalY,
          viewportWidth,
          viewportHeight,
          gridSnapEnabled,
          gridStep);
        if (objectDrag != null) navigationMode = 3;
        else if (beginAssemblyDrag(pressLocalX, pressLocalY)) navigationMode = 5;
      }
      if (navigationMode == 1) {
        var pivot = orbitPivot;
        if (pivot == null) camera.orbit(deltaX, deltaY);
        else camera.orbitAround(deltaX, deltaY, pivot[0], pivot[1], pivot[2]);
      } else if (navigationMode == 8) {
        flyFast = event.modifiers.contains(UiModifier.Shift);
        camera.look(deltaX, deltaY);
      } else if (navigationMode == 2) camera.pan(deltaX * inspectionLensScale(),
        deltaY * inspectionLensScale(),
        viewportHeight);
      else if (objectDrag != null) objectDrag.update(camera, event.localX, event.localY, viewportWidth, viewportHeight);
      else if (navigationMode == 5 && assemblyDrag != null) {
        // Joints with detents click to a position unless Alt is held.
        assemblyDrag.setFreeDetents(event.modifiers.contains(UiModifier.Alt));
        updateAssemblyDrag(event.localX, event.localY);
      } else if (navigationMode == 4 && sketchGesture) {
        sketchPointerX = event.localX;
        sketchPointerY = event.localY;
        sketchMove(event);
      } else if (navigationMode == 6 && labelDragId != null) {
        dragLabel(event.localX, event.localY);
      }
      if (navigationMode == 1 || navigationMode == 2 || navigationMode == 8) host.requestFrame();
      // Hover follows the cursor only when nothing is being dragged: under a drag the part being moved is the subject, and
      // whatever slides beneath the cursor must not flicker or cost a pick per move.
      if (navigationMode == 1 || navigationMode == 2 || navigationMode == 3 || navigationMode == 4
        || navigationMode == 5 || navigationMode == 6 || navigationMode == 8 || navigationMode == 9) clearHover();
      else updateHover(event.localX, event.localY);
      event.preventDefault();
      event.stopPropagation();
    });
    node.on(UiEventKind.HoverEnter, (event:UiEvent) -> {
      cursorInside = true;
      cursorX = event.localX;
      cursorY = event.localY;
      if (navigationPointer == null) updateHover(event.localX, event.localY);
    });
    node.on(UiEventKind.HoverLeave, _ -> {
      cursorInside = false;
      if (navigationPointer == null) clearHover();
    });
    var finish = (event:UiEvent) -> {
      if (navigationPointer == null || event.pointerId != navigationPointer) return;
      var wasOrbiting = orbiting();
      var contextClick = event.kind == UiEventKind.PointerUp && flying() && !pointerMoved && contextMenuAvailable();
      if (navigationMode == PARAMETER_DRAG) {
        final tool = parameters;
        final accept = event.kind == UiEventKind.PointerUp && editingEnabled();
        if (accept && tool != null) tool.move(event.x - pointerStartX, event.y - pointerStartY);
        finishParameter(accept);
      } else if (navigationMode == 9) finishPresentationOffsetEdit(event.kind == UiEventKind.PointerUp);
      else if (navigationMode == 3 && objectDrag != null) {
        if (event.kind == UiEventKind.PointerUp) objectDrag.commit();
        else objectDrag.cancel();
        objectDrag = null;
      } else if (navigationMode == 4 && sketchGesture) {
        sketchPointerX = event.localX;
        sketchPointerY = event.localY;
        endSketchGesture(event.kind == UiEventKind.PointerUp);
      } else if (navigationMode == 6) {
        if (event.kind == UiEventKind.PointerUp && labelDragId != null) dragLabel(event.localX, event.localY);
        else if (labelDragId != null) scene.sketchSetLabelOffset(labelDragId, labelDragOrigin[0], labelDragOrigin[1]);
        labelDragId = null;
        labelDragStart = null;
      } else if (navigationMode == 5 && assemblyDrag != null) {
        if (event.kind == UiEventKind.PointerUp) {
          assemblyDrag.setFreeDetents(event.modifiers.contains(UiModifier.Alt));
          updateAssemblyDrag(event.localX, event.localY);
          var activeDrag = assemblyDrag;
          if (activeDrag != null) activeDrag.commit();
        } else assemblyDrag.cancel();
        assemblyDrag = null;
        assemblyDragRevision++;
      } else if (event.kind == UiEventKind.PointerUp
        && navigationMode == 7 && !pointerMoved && pressButton == 0) clickAt(event.localX, event.localY,
        event.modifiers.contains(UiModifier.Control));
      else lastPartClick = null;
      navigationPointer = null;
      navigationMode = 0;
      clearFlyKeys();
      if (wasOrbiting) host.requestFrame();
      if (event.kind == UiEventKind.PointerUp) updateHover(event.localX, event.localY);
      else clearHover();
      event.releasePointer();
      event.preventDefault();
      event.stopPropagation();
      var openMenu = onContextMenu;
      if (contextClick && openMenu != null) {
        // The menu's commands act on the selected object, so the click selects what is under it first. In a part
        // document a pick can feed the feature being edited, so there the selection stays.
        if (scene.part == null) selectAt(event.localX, event.localY);
        openMenu(event.x, event.y);
      }
    };
    node.on(UiEventKind.PointerUp, finish);
    node.on(UiEventKind.PointerCancel, finish);
    node.on(UiEventKind.Scroll, (event:UiEvent) -> {
      if (navigationPointer == null && touchpadNavigation(event)) return;
      if (readOnly) {
        if (navigationPointer == null) inspectionScroll(event);
        else {
          event.preventDefault();
          event.stopPropagation();
        }
        return;
      }
      if (navigationPointer != null) {
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      var ray = camera.screenRay(event.localX, event.localY, viewportWidth, viewportHeight);
      var view = pickView(displayPoses());
      var hit = scene.pickHitRayWithView(view,
        ray.originX,
        ray.originY,
        ray.originZ,
        ray.directionX,
        ray.directionY,
        ray.directionZ);
      var anchor = hit.id != "scene" && Math.isFinite(hit.x) && Math.isFinite(hit.y) && Math.isFinite(hit.z) ? [
        hit.x,
        hit.y,
        hit.z
      ] : camera.cursorAnchor(event.localX,
        event.localY,
        viewportWidth,
        viewportHeight);
      camera.zoomAt(event.deltaY, anchor[0], anchor[1], anchor[2]);
      host.requestFrame();
      event.preventDefault();
      event.stopPropagation();
    });
    node.on(UiEventKind.KeyUp, (event:UiEvent) -> {
      if (!visibilityKey(event)) flyKey(event, false);
    });
    node.on(UiEventKind.KeyRepeat, (event:UiEvent) -> {
      if (!visibilityKey(event)) flyKey(event, true);
    });
    node.on(UiEventKind.Blur, _ -> {
      clearFlyKeys();
    });
    node.on(UiEventKind.FocusLost, _ -> {
      clearFlyKeys();
    });
    node.on(UiEventKind.KeyDown, (event:UiEvent) -> {
      if (event.key == UiKey.Escape && extrusionPick != null) {
        cancelExtrusionPick();
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      if (visibilityKey(event)) return;
      if (flying() && event.key == UiKey.Escape) {
        clearFlyKeys();
        event.cancelPointerCapture();
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      if (flyKey(event, true)) return;
      if (editingEnabled() && scene.hasActiveSketchEdit()) {
        var name = app.editor.SketchViewportInput.keyName(event.key, event.modifiers);
        if (name != null && scene.sketchInput(name)) {
          if (name == "Escape" && sketchGesture) {
            sketchGesture = false;
            navigationPointer = null;
            navigationMode = 0;
            event.releasePointer();
          }
          sketchDragRevision++;
          event.preventDefault();
          event.stopPropagation();
          host.requestFrame();
          return;
        }
      }
      if (event.key == UiKey.Escape && matePick != null && navigationPointer == null) {
        matePick = null;
        matePickRevision++;
        event.preventDefault();
        event.stopPropagation();
        host.requestFrame();
        return;
      }
      if (event.key == UiKey.Escape && assemblyDrag != null) {
        assemblyDrag.cancel();
        assemblyDrag = null;
        assemblyDragRevision++;
        navigationPointer = null;
        navigationMode = 0;
        event.releasePointer();
        event.preventDefault();
        event.stopPropagation();
        host.requestFrame();
        return;
      }
      if (event.key != UiKey.Escape || objectDrag == null) return;
      objectDrag.cancel();
      objectDrag = null;
      navigationPointer = null;
      navigationMode = 0;
      event.releasePointer();
      event.preventDefault();
      event.stopPropagation();
    });
  }

  function visibilityKey(event:UiEvent):Bool {
    if (event.key != UiKey.Space || !event.modifiers.isEmpty() || flying() || scene.hasActiveSketchEdit()) return false;
    event.preventDefault();
    event.stopPropagation();
    if (event.kind == UiEventKind.KeyDown && navigationPointer == null && matePick == null && editingEnabled()) {
      var tree = selectionTree;
      if (tree != null) {
        if (tree.selectionKey() != "scene") tree.toggleVisibility(tree.selectionKey());
      } else if (scene.selectedId != "scene") app.editor.SceneVisibility.toggle(scene,
        scene.selectedId,
        [scene.selectedId],
        false);
      clearHover();
      host.requestFrame();
    }
    return true;
  }

  /**
   * Turns the view to face the sketch plane (looking along its negative normal), keeping what the view is centred on in the plane and the
   * zoom. False outside sketch edit.
   */
  public function lookAtSketch(fit:Bool = false):Bool {
    var space = scene.sketchSpace();
    if (space == null) return false;
    ViewportFraming.focusOnSketch(camera, space);
    var start = camera.state();
    ViewportFraming.faceSketch(camera, space);
    if (fit) ViewportFraming.frameSketch(camera, space, scene.sketchOverlay(0.5), aspect());
    // The view glides there from where it was.
    var goal = camera.state();
    camera.restore(start);
    camera.transitionTo(goal, CAMERA_TRANSITION_SECONDS, std.time.Clock.unixTime());
    sketchDragRevision++;
    host.requestFrame();
    return true;
  }

  /** Moves the dragged dimension label with the pointer: its offset is where it started plus how far the pointer has gone in the sketch. */
  function dragLabel(localX:Float, localY:Float):Void {
    var space = scene.sketchSpace();
    var start = labelDragStart;
    var id = labelDragId;
    if (space == null || start == null || id == null) return;
    var at = app.editor.SketchViewportInput.toSketch(space, camera, localX, localY, viewportWidth, viewportHeight);
    if (at == null) return;
    scene.sketchSetLabelOffset(id, labelDragOrigin[0] + at.x - start.x, labelDragOrigin[1] + at.y - start.y);
    host.requestFrame();
  }

  function pickSourceEdge(event:UiEvent):Bool {
    final tool = scene.sketchProjectionTool();
    if (tool == null) return false;
    if (tool.pick(event.localX, event.localY, v -> camera.project(v.x, v.y, v.z, viewportWidth, viewportHeight))) {
      sketchDragRevision++;
      host.requestFrame();
    }
    return true;
  }

  /** A pointer move over the sketch (with or without a button): the active tool sees it, for its rubber band and snapping. */
  function sketchMove(event:UiEvent):Void {
    if (pickSourceEdge(event)) return;
    var space = scene.sketchSpace();
    var at = space == null ? null
      : app.editor.SketchViewportInput.toSketch(space, camera, event.localX, event.localY, viewportWidth,
      viewportHeight);
    if (at == null) return;
    sketchPointerX = event.localX;
    sketchPointerY = event.localY;
    scene.sketchSetGrid(gridSnapEnabled, gridStep);
    scene.sketchPointer(1, at.x, at.y, at.pixel, event.modifiers.contains(UiModifier.Shift),
      event.modifiers.contains(UiModifier.Control));
    host.requestFrame();
  }

  static function defaultStyle():LayoutStyle {
    var result = new LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.stretch(), clipToParent = true};
    return result;
  }
}

class PerspectivePointer {
  public final id:Int;
  public final x:Float;
  public final y:Float;
  public function new(id:Int, x:Float, y:Float) {
    this.id = id;
    this.x = x;
    this.y = y;
  }
}

/** The component an `EditorPerspectiveViewport` mounts: one viewport, equal to itself. */
@:access(app.EditorPerspectiveViewport)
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
