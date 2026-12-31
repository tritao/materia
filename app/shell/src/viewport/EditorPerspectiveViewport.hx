package app.viewport;

import app.core.ui.ViewportAnnotations;
import app.core.ui.ShellSimulation.SimulationViewport;
import app.core.ui.ShellMission;
import app.core.ui.ViewportSketchLayer.SketchGrid;
import app.core.ui.ViewportSketchLayer;
import app.core.ui.SceneModelingSurface.SceneModelingSurfaces;
import app.scene.EditorScene;

import app.scene.EditorSceneTree;

import app.core.editor.viewport.ModalPointPickInput.ModalPointPickTool;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHandlers;
import app.core.editor.viewport.ViewportOverlayLayer.ViewportOverlayStack;
import app.core.ui.PerspectiveCamera;
import app.core.ui.SceneCollisionPair;
import app.core.ui.SceneSurface;
import app.core.ui.SceneSurface.SceneItemView;
import app.core.ui.ViewportPresentationHost;
import app.core.ui.ViewportPresentationHost.ViewportPresentationTarget;
import app.core.ui.ViewportParameters;
import app.core.ui.ViewportParameters.ViewportDraft;
import app.core.ui.ViewportSurface;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import app.core.project.SceneAssemblyDrag.FrameAssemblyDrag;
import app.viewport.ViewportClipPlane.SectionClipState;
import app.viewport.ViewportNavigationController.BenchmarkInput;
import app.workbench.EditorCompositions;
import haxeon.ui.Canvas;
import haxeon.ui.LayoutStyle;
import haxeon.ui.ResolvedLayoutItem;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.Component;
import haxeon.ui.core.Key;
import haxeon.ui.core.NodeId;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.style.StyleType;
import materia.scene.ScenePoseOverride;
import materia.scene.SceneRenderer;
import materia.scene.SceneView;
import materia.scene.Transform;
import std.Observable;
import std.bytes.Bytes;
import std.json.JsonValue;

/** Interactive SceneKit GPU viewport composited into the editor UI. */
class EditorPerspectiveViewport implements ViewportSurface implements ViewportPresentationTarget implements Observable implements std.Disposable implements SimulationViewport {
  /** The kind of the component every viewport mounts. */
  public static final Kind = StyleType("editor-perspective-viewport");

  internal var cosmeticThreadsVisible:Bool = true;

  public var selectionTree:Null<EditorSceneTree> = null;
  internal var pressLocalX = 0.0;
  internal var pressLocalY = 0.0;
  internal var pressObjectId = "scene";
  internal var pressButton = -1;
  internal var dragAttempted = false;
  // What paint() renders with and last rendered: written while painting, so no build reads them reactively.
  @:unobservable internal var renderer:Null<SceneRenderer> = null;
  final style:LayoutStyle;
  @:unobservable final renderSurface:ViewportRenderSurface = ViewportRenderSurface();
  @:unobservable internal final cameraController:ViewportCameraController = ViewportCameraController();
  // Input and overlays use layout pixels; the GPU texture can be smaller on large displays.
  @:unobservable internal var viewportWidth:Float = 1.0;
  @:unobservable internal var viewportHeight:Float = 1.0;
  @:unobservable internal var renderedWidth:Int = 0;
  @:unobservable internal var renderedHeight:Int = 0;
  @:unobservable internal var lastViewSetupSeconds:Float = 0.0;
  /** The scene's colliding and near pairs (COLLISION.md CL8b, CL8c), drawn while editing and simulating. */
  internal var collisionPairs:Array<SceneCollisionPair> = [];
  internal var collisionRevision:Int = 0;
  internal var lightingRevision:Int = 0;
  internal var cameraRevision:Int = 0;
  internal var lightingPreset:Int = 0;
  @:unobservable internal var darkBackdrop:Bool = false;
  internal final camera:PerspectiveCamera = PerspectiveCamera();
  internal final overlays:ViewportOverlays;
  /** Kept in `extensions`, which disposes of it. */
  @:borrowed internal final sketchOverlay:ViewportSketchLayer;
  internal final orientationCube:ViewportOrientationCube = ViewportOrientationCube();
  public final sectionClip:SectionClipState = SectionClipState();
  public final extensions:ExtensionMap = ExtensionMap();
  public final overlayLayers:ViewportOverlayStack = ViewportOverlayStack();
  public final inputHandlers:ViewportInputHandlers;
  @:unobservable var inputHostSlot:Null<PerspectiveViewportInputHost> = null;
  internal var inputHost:PerspectiveViewportInputHost {
    get {
      final existing = inputHostSlot;
      if (existing != null) return existing;
      final created = PerspectiveViewportInputHost(this, extensions);
      inputHostSlot = created;
      return created;
    }
  }
  @:unobservable internal var benchmarkGeometry:Null<ResolvedLayoutItem>;
  @:unobservable internal var benchmarkDragging = false;
  @:unobservable internal var benchmarkX = 0.0;
  @:unobservable internal var benchmarkY = 0.0;
  @:unobservable internal var benchmarkInputs:Array<BenchmarkInput> = [];

  /** Route one degree of captured middle-drag through the same UI handlers as desktop input. */
  public function benchmarkOrbitStep(context:haxeon.ui.core.UiContext):Void
    ViewportInputController.benchmarkOrbitStep(this, context);

  public final presentationHost:ViewportPresentationHost;
  internal var readOnly = false;
  internal var inspectionZoom:Float = 1;
  public var onInspectionZoom:Null<(Float) -> Void> = null;
  /** Session-only disclosure; keep the default viewport clear for inspecting the assembly. */
  public var presentationControlsExpanded:Bool = false;

  public function presentationRevision():String return presentationHost.revision();

  public function cancelOffsetOnSelectionChange():Null<PerspectivePointer> {
    if (!presentationHost.cancelOffsetOnSelectionChange(this)) return null;
    return cancelDrag();
  }

  public function cancelPresentationOffsetEdit():Void presentationHost.cancelOffsetEdit(this);

  public function presentationOffsetEditing():Bool return presentationHost.isOffsetEditing();

  internal function paintPresentationOffset(canvas:Canvas, width:Float, height:Float):Void
    presentationHost.paintOffset(canvas, width, height, this);

  public function resetPresentation():Void {
    if (presentationHost.hasPresentation()) presentationHost.reset(this);
    else resetView();
  }

  public function advancePresentation(seconds:Float):Bool return presentationHost.advance(seconds, this);

  public function presentationControlsEnabled():Bool return !simulationActive;

  public function presentationZoom():Float return inspectionZoom;

  public function setPresentationZoom(zoom:Float):Void presentationHost.setZoom(zoom, this);

  /** Owner-thread update phase, before any reactive UI build or retained patch. */
  public function preparePresentationFrame():Void {
    if (draftTool()?.preparePreview() == true) host.requestFrame();
    scene.prepareFrame(cosmeticThreadsVisible);
    presentationHost.prepareFrame(this);
    cameraController.applyPendingViewCamera(this);
  }

  internal function displayPoses():Null<Array<ScenePoseOverride>> {
    if (presentationHost.hasPresentation()) return presentationHost.poses();
    return simulationActive ? simulationPoses : null;
  }

  internal function presentationHidden(id:String):Bool return presentationHost.isHidden(id);

  // ViewportPresentationTarget implementation
  public function sceneSurface():SceneSurface return scene;
  public function perspectiveCamera():PerspectiveCamera return camera;
  public function viewportLayoutWidth():Float return viewportWidth;
  public function viewportLayoutHeight():Float return viewportHeight;
  public function isReadOnly():Bool return readOnly;
  public function setReadOnly(value:Bool):Void readOnly = value;
  public function isSimulationActive():Bool return simulationActive;
  public function currentVisualRevision():Int return scene.visualRevision;
  public function currentRuntimeRevision():Int return runtimeRevision;
  public function currentSelectionRevision():Int return scene.selectionRevision;
  public function requestFrame():Void host.requestFrame();
  public function clearCameraTransformCache():Void cameraController.clearTransformCache();
  public function bumpLightingRevision():Void lightingRevision++;
  public function currentInspectionZoom():Float return inspectionZoom;
  public function setInspectionZoom(zoom:Float):Void inspectionZoom = zoom;
  public function currentOrbitPivot():Null<Array<Float>> return orbitPivot;
  public function shiftOrbitPivot(dx:Float, dy:Float, dz:Float):Void {
    if (orbitPivot != null) {
      orbitPivot[0] += dx;
      orbitPivot[1] += dy;
      orbitPivot[2] += dz;
    }
  }
  public function clearOrbitPivot():Void orbitPivot = null;
  public function currentSimulationPoses():Array<ScenePoseOverride> return simulationPoses;
  public function currentSimulationPoseById(id:String):Null<ScenePoseOverride> return simulationPoseById.get(id);
  public function applyHighlightTint(view:SceneView, id:String):Void {
    for (node in [scene.info(id).node()].concat(scene.runtimePartNodes(id))) {
      view.setDiagnosticTint(node, scene.presentationHighlightMaterial());
    }
  }
  public function applyVisibilityMode(view:SceneView, id:String, hidden:Bool):Void {
    for (node in [scene.info(id).node()].concat(scene.runtimePartNodes(id))) {
      if (hidden) view.setVisibility(node, false);
      else view.setMaterial(node, scene.translucentViewMaterial());
    }
  }
  public function controlsExpanded():Bool return presentationControlsExpanded;
  public function setControlsExpanded(expanded:Bool):Void presentationControlsExpanded = expanded;

  internal function inspectionLensScale():Float {
    if (!readOnly) return 1;
    final fov = Math.max(5, Math.min(110, materia.scene.PerspectiveCamera.FOV_Y * inspectionZoom));
    return Math.tan(fov * Math.PI / 360) / Math.tan(materia.scene.PerspectiveCamera.FOV_Y * Math.PI / 360);
  }

  public var parameters:Null<ViewportParameters>;
  internal static inline final PARAMETER_DRAG = 10;
  internal static inline final HANDLER_DRAG = 11;
  internal var parameterRevision = 0;
  internal function parameterKey():String return parameterRevision + ":" + (parameters?.key() ?? "");
  internal var navigationPointer:Null<Int> = null;
  internal var navigationMode:Int = 0;
  internal var activeHandlerId:Null<String> = null;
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
  internal var matePickRevision:Int = 0;
  @:unobservable internal var lastPartClick:Null<{
    step:String,
    face:Int,
    x:Float,
    y:Float,
    time:Float
  }>;
  /** The last pointer position a viewport input handler saw (viewport pixels), for a release that comes without one. */
  @:unobservable internal var sketchPointerX:Float = 0.0;
  @:unobservable internal var sketchPointerY:Float = 0.0;
  internal var sliceEnabled:Bool = false;
  internal var sliceRevision:Int = 0;
  internal var gridSnapEnabled:Bool = false;
  internal var gridStep:Float = app.core.editor.chrome.EditorGrid.STEP;
  internal var gridVisible:Bool = true;
  internal var simulationActive:Bool = false;
  /** Samples per pixel the editor asked for, and what the renderer was last given. */
  internal var sampleCountRequested:Int = 1;
  @:unobservable internal var runtimeRevision:Int = 0;
  internal var simulationPoses:Array<ScenePoseOverride> = [];
  // Resolve each displayed pose once per simulation presentation, shared by clipping and framing.
  internal var simulationPoseById:Map<String, ScenePoseOverride> = Map();
  @:unobservable internal var pendingViewState:Null<ViewportState> = null;
  internal var mission:Null<ShellMission> = null;
  internal var overlaysVisible:Bool = true;
  internal var annotations = ViewportAnnotations();

  public function setCosmeticThreads(visible:Bool):Void {
    if (visible == cosmeticThreadsVisible) return;
    cosmeticThreadsVisible = visible;
    runtimeRevision++;
    host.requestFrame();
  }

  /** `accessibleName` tells a second 3D view apart from the main one. */
  public function new(public final key:String, @:borrowed internal final scene:EditorScene,
      internal final host:UiHostContext,
      ?style:LayoutStyle, final accessibleName:String = "Scene perspective GPU view", ?plugins:EditorPluginBundle) {
    final bundle = plugins ?? EditorCompositions.current().defaultBundle();
    inputHandlers = bundle.createViewportInputHandlers();
    presentationHost = bundle.createViewportPresentation();
    overlays = ViewportOverlays(scene, camera);
    sketchOverlay = SceneModelingSurfaces.of(scene).createViewportLayer(camera, host.fonts);
    this.style = style ?? ViewportRenderSurface.defaultStyle();
    sketchOverlay.attachInputs(inputHost.extensions);
  }

  public function lightingPresetId():Int return lightingPreset;

  /** Asks for this many samples per pixel; the GPU may support fewer, and one turns anti-aliasing off. */
  public function setSampleCount(requested:Int):Void {
    if (requested < 1 || requested == sampleCountRequested) return;
    sampleCountRequested = requested;
  }

  /** Samples per pixel the last render used. */
  public function sampleCount():Int return renderSurface.sampleCount();

  /** Whether this GPU can render the viewport with `samples` samples per pixel, as far as its renders have shown. */
  public function supportsSamples(samples:Int):Bool return renderSurface.supportsSamples(samples);

  /** Revision key for state that changes the retained viewport presentation. */
  public function presentationKey():String return renderSurface.presentationKey(this);

  public function setLightingPreset(preset:Int):Void {
    if (preset < 0 || preset > 2 || preset == lightingPreset) return;
    lightingPreset = preset;
    lightingRevision++;
  }

  internal var paintNodeId:Null<NodeId> {
    get return renderSurface.paintNodeId;
  }
  internal var submittedPaintKey:Null<String> {
    get return renderSurface.submittedPaintKey;
  }

  /** Invalidate only the display list; an unmounted binding needs the owner's ordinary UI rebuild. */
  public function updateRetainedPaint():Bool return renderSurface.updateRetainedPaint(this);

  internal function paintKey():String return renderSurface.paintKey(this);

  /**
   * Places the viewport at its key, as a component kept while this same viewport describes it again: what it draws
   * changes its paint (`updateRetainedPaint`), not its build.
   */
  public function view():View return PerspectiveViewportView(this);

  public function build(context:BuildContext):ViewRoot
    return context.buildKeyed(Key(key), PerspectiveViewportComponent(this));

  /** The viewport's node, built in its component's scope. */
  internal function render(context:BuildContext):ViewRoot
    return renderSurface.renderNode(this, context, style, accessibleName);

  internal function updateViewportSize(width:Float, height:Float):Void {
    viewportWidth = Math.max(1.0, width);
    viewportHeight = Math.max(1.0, height);
  }

  function flying():Bool return ViewportInputController.flying(this);

  /** Advance held-key motion once per host frame, independently of key repeat. */
  public function advanceNavigation(deltaSeconds:Float):Void
    ViewportInputController.advanceNavigation(this, deltaSeconds);

  internal function orbiting():Bool return ViewportInputController.orbiting(this);

  public function diagnosticState():JsonValue return renderSurface.diagnosticState(this);

  public function sectionActive():Bool return presentationHost.hasSections();

  public function inspectObject(id:String):Void cameraController.inspectObject(this, id);

  public function clearSection():Void presentationHost.clearSection();

  public function flipSection():Void cameraController.flipSection(this);

  internal function applyPresentation(view:SceneView):Void cameraController.applyPresentation(this, view);

  internal function sectionView(view:SceneView):SceneView return cameraController.sectionView(this, view);

  /** Steps a camera transition; call once per frame before the view is built. True while it is still moving. */
  public function advanceCamera():Bool {
    final moving = cameraController.advanceCamera(this);
    if (cameraRevision != camera.revision) cameraRevision = camera.revision;
    return moving;
  }

  public function cameraAnimating():Bool return camera.animating();

  /** Overrides the clock used by camera transitions (useful for deterministic headless test/video stepping). */
  public function setCameraClock(clock:() -> Float):Void cameraController.nowSeconds = clock;

  /** Changes with every step of a camera transition, so a cached panel holding the viewport is rebuilt (and repainted) while it moves. */
  public function animationRevision():Int return camera.animating() ? camera.revision : 0;

  /**
   * Slice: while sketching, the part of the model between the camera and the sketch plane is cut away, so the geometry behind the plane
   * can be seen and snapped to. It is one clip plane in every render and pick view (the renderer clips per fragment).
   */
  public function isSliced():Bool return sliceEnabled
    && SceneModelingSurfaces.existing(scene)?.hasActiveSketchEdit() == true;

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
  public function activeClipPlane():Null<ViewportClipPlane> return cameraController.activeClipPlane(this);

  public function isOrthographic():Bool return camera.orthographic;

  /** Switches between perspective and parallel projection, keeping the framing. */
  public function toggleOrthographic():Void {
    camera.setOrthographic(!camera.orthographic);
    sketchDragRevision++;
    host.requestFrame();
  }

  internal function draftTool():Null<ViewportDraft> return parameters as? ViewportDraft;

  internal function visiblePreview():Null<ViewportDraft>
    return !inputHandlers.blocksParameterDrag(inputHost) && editingEnabled() && !presentationHost.isOffsetEditing()
      ? draftTool() : null;

  internal function previewKey():String return visiblePreview()?.previewKey() ?? "";

  internal function prepareRenderView(projection:Transform):SceneView
    return renderSurface.prepareRenderView(this, projection);

  var retainedFocusView:Null<SceneView> {
    get return renderSurface.retainedFocusView;
  }

  internal function prepareFocusView(projection:Transform):SceneView
    return renderSurface.prepareFocusView(this, projection);

  /** Focus temporary geometry that has no selectable scene object. Units are metres. */
  public function frameRegion(x:Float, y:Float, z:Float, extent:Float):Void {
    orbitPivot = null;
    camera.frame(x, y, z, extent, extent, extent, aspect());
    host.requestFrame();
  }

  public function frameSelected():Void cameraController.frameSelected(this);

  public function fitAll():Void cameraController.fitAll(this);

  public function resetView():Void cameraController.resetView(this);

  public function setViewAngle(yaw:Float, pitch:Float):Void cameraController.setViewAngle(this, yaw, pitch);

  /** Smoothly rotates the camera to `(yaw, pitch)`, preserving focus target and zoom distance. */
  public function transitionViewAngle(yaw:Float, pitch:Float):Void
    cameraController.transitionViewAngle(this, yaw, pitch);

  /** Applies a clicked ViewCube target with a smooth camera glide. */
  public function applyOrientationTarget(target:ViewportOrientationCube.OrientationTarget):Void
    cameraController.applyOrientationTarget(this, target);

  public function viewAngleLabel():String {
    final _ = cameraRevision;
    return camera.angleLabel();
  }

  public function setPlacementOptions(snap:Bool, step:Float, ?visible:Bool = true):Void {
    if (gridStep != step || gridVisible != visible) renderSurface.invalidate();
    gridSnapEnabled = snap;
    gridStep = step;
    gridVisible = visible;
  }

  public function setSimulationState(active:Bool,
      poses:Array<ScenePoseOverride>,
      revision:Int):Void
    renderSurface.setSimulationState(this, active, poses, revision);

  /** Master visibility for inspection annotations and live mission overlays. */
  public function setSimulationOverlays(visible:Bool):Void overlaysVisible = visible;

  public function annotationsRequested():Bool return overlaysVisible && annotations.any();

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

  internal function paintCollisions(canvas:Canvas, width:Float, height:Float):Void
    renderSurface.paintCollisions(this, canvas, width, height);

  public function syncMissionOverlay(followed:ShellMission, active:Bool):Void {
    mission = followed;
    followed.syncOverlay(active);
  }

  public function editingEnabled():Bool return !readOnly && !simulationActive;

  public function dragging():Bool return navigationMode == PARAMETER_DRAG || objectDrag != null || assemblyDrag != null
    || presentationHost.isOffsetEditing() || inputHandlers.isDragging(inputHost);

  /** Clears any active modal input tool (such as mate picking). */
  internal function clearModalInput():Void _ = inputHandlers.dispatchCancel(inputHost, false);

  /** Generic single-point surface pick mode usable by any workbench tool (e.g. extrusion mounting). */
  public function beginPointPick(prompt:String, escaping pick:(String, Array<Float>) -> Bool,
      escaping cancelled:() -> Void):Void {
    cancelPointPick();
    clearModalInput();
    ModalPointPickTool.of(scene).begin(prompt, pick, cancelled);
    matePickRevision++;
    host.requestFrame();
  }

  public function cancelPointPick():Void {
    if (ModalPointPickTool.existing(scene)?.cancel() == true) {
      matePickRevision++;
      host.requestFrame();
    }
  }

  /** What the active modal pick tool asks for, or what it did; null when none is active. */
  public function matePickMessage():Null<String> return inputHandlers.statusMessage(inputHost);

  /** While a jointed part is dragged, why it is or is not following the cursor; null otherwise. */
  public function assemblyDragMessage():Null<String> return assemblyDrag?.message();

  public function commitDrag():Null<PerspectivePointer> return ViewportInputController.commitDrag(this);

  public function cancelDrag():Null<PerspectivePointer> return ViewportInputController.cancelDrag(this);

  public function cancelGesture():Void _ = cancelDrag();

  /** Apply input before panels, collision queries and presentation sample this frame. */
  public function flushAssemblyDrag():Void {
    final drag = assemblyDrag;
    if (drag != null && drag.flush()) assemblyDragRevision++;
  }

  public function pick(localX:Float, localY:Float):String return ViewportInputController.pick(this, localX, localY);

  public function hoveredId():Null<String> return hoveredObjectId;

  public function hoveredFace():Int return hoveredFaceIndex;

  function updateHover(localX:Float, localY:Float):Void ViewportInputController.updateHover(this, localX, localY);

  internal function clearHover():Void ViewportInputController.clearHover(this);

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
  public function displayBounds(item:SceneItemView):Array<Float>
    return ViewportFraming.transformedBounds(displayTransform(item), item.width, item.height, item.depth);

  function updateClipBounds():Void cameraController.updateClipBounds(this);

  internal function fitCameraClipRange():Void cameraController.fitCameraClipRange(this);

  internal function centreFocusDepth():Float return cameraController.centreFocusDepth(this);

  /** This viewport's camera, size, lens and presentation cursor; the host adds what is open. */
  public function viewState():ViewportState return cameraController.viewState(this);

  /**
   * Restores a recorded presentation cursor now and the camera once the
   * presentation has framed that view, so its own framing cannot override it.
   */
  public function applyViewState(state:ViewportState):Void cameraController.applyViewState(this, state);

  /** True until a pending view state's camera has been applied. */
  public function viewStatePending():Bool return pendingViewState != null;

  /**
   * Depth of the displayed scene from this camera, rendered at `width` x `height`
   * with that aspect and with the near plane fitted for that size.
   */
  public function captureDepth(width:Int, height:Int):ViewportDepth
    return renderSurface.captureDepth(this, width, height);

  /** Whether this viewport has shown a rendered scene: false without a GPU, and before its first frame. */
  public function hasRenderedImage():Bool return renderSurface.hasRenderedImage(this);

  /**
   * The displayed frame as RGBA8 from this camera at `width` x `height`, with the
   * viewport's own lighting, edges and sample count; an empty background is transparent.
   */
  public function captureFrame(width:Int, height:Int):Bytes return renderSurface.captureFrame(this, width, height);

  function displayTransform(item:SceneItemView):Transform return cameraController.displayTransform(this, item);

  public function dispose():Void {
    cancelPointPick();
    inputHandlers.disposeAll(inputHost);
    extensions.clear();
    orientationCube.dispose();
    parameters?.dispose();
    parameters = null;
    cameraController.dispose();
    ViewportInputController.clearFlyKeys(this);
    renderSurface.dispose(this);
    renderer?.dispose();
    renderer = null;
  }

  internal function paintSceneOverlays(canvas:Canvas, width:Float, height:Float):Void
    renderSurface.paintSceneOverlays(this, canvas, host.fonts, width, height);

  /** The posed, visible, sectioned scene picking tests, without any hover or collision highlight. */
  internal function pickView(poses:Null<Array<ScenePoseOverride>>, ?projection:Transform):SceneView
    return sectionView(scene.configureRenderView(SceneView(), projection ?? camera.viewProjection(aspect()), poses,
      null, -1, null, cosmeticThreadsVisible));

  /** The spacing of a sketch grid line for a pixel size: 1, 2 or 5 times a power of ten, about sixty pixels apart. */
  public static function gridSpacing(pixel:Float):Float return SketchGrid.spacing(pixel);

  public function aspect():Float return viewportWidth / viewportHeight;

  /**
   * Saves the current 3D camera state and turns smoothly to face the active sketch plane.
   * Call `leaveSketchView()` when sketching ends to glide back to the saved 3D angle.
   */
  public function enterSketchView(fit:Bool = false):Bool return cameraController.enterSketchView(this, fit);

  /** Smoothly restores the camera angle saved before entering sketch mode. */
  public function leaveSketchView():Bool return cameraController.leaveSketchView(this);

  /**
   * Turns the view to face the sketch plane (looking along its negative normal), keeping what the view is centred on in the plane and the
   * zoom. False outside sketch edit.
   */
  public function lookAtSketch(fit:Bool = false):Bool return cameraController.lookAtSketch(this, fit);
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
