package app.ui;

import app.core.editor.viewport.ViewportInputHandler;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHandlers;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHost;
import app.core.editor.viewport.ViewportOverlayLayer.ViewportOverlayStack;
import app.core.ui.PerspectiveCamera;
import app.core.ui.SceneCollisionPair;
import app.core.ui.SceneSurface;
import app.core.ui.ViewportAnnotations;
import app.core.ui.ViewportParameters;
import app.core.ui.ViewportParameters.ViewportDraft;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import app.editor.viewport.PresentationController;
import app.editor.viewport.ViewportCameraController;
import app.editor.viewport.ViewportClipPlane;
import app.editor.viewport.ViewportClipPlane.SectionClipState;
import app.editor.viewport.ViewportDepth;
import app.editor.viewport.ViewportFraming;
import app.editor.viewport.ViewportInputController;
import app.editor.viewport.ViewportOrientationCube;
import app.editor.viewport.ViewportOverlays;
import app.editor.viewport.ViewportPresentation;
import app.editor.viewport.ViewportPresentationDriver;
import app.editor.viewport.ViewportRenderSurface;
import app.editor.viewport.ViewportState;
import app.project.SceneAssemblyDrag.FrameAssemblyDrag;
import app.ui.EditorScene.EditorSceneObject;
import cadkit.ui.ViewportSketchOverlay;
import haxeon.ui.Canvas;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.ResolvedLayoutItem;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.Component;
import haxeon.ui.core.Key;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.style.StyleType;
import machinekit.recipe.ui.MatePickTool;
import machinekit.recipe.ui.RecipeHostSurface.RecipeViewportSurface;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.presentation.AssemblyPresentation;
import materia.presentation.AssemblyPresentation.ExplodeOffset;
import materia.presentation.AssemblyPresentation.PresentationView;
import materia.presentation.AssemblyPresentation.SectionPlane;
import nativekit.scene.SceneRenderer;
import nativekit.scene.SceneView;
import nativekit.scene.Transform;
import processkit.session.MissionPlayer.MissionOverlay;
import projectkit.presentation.PresentationEvaluator.PresentationCursor;
import projectkit.presentation.PresentationEvaluator.PresentationFrame;
import simkit.runtime.RuntimePresentationSnapshot.SimulationPoseVisual;
import simkit.runtime.RuntimePresentationSnapshot.SimulationRobotVisual;
import simkit.ui.MissionOverlayView;
import simkit.ui.ViewportRobotAnnotations;
import simkit.ui.ViewportRobotAnnotations.ViewportRobotAnnotation;
import std.Observable;
import std.bytes.Bytes;
import std.collections.ReadonlyMap;
import std.json.JsonValue;

/** Interactive SceneKit GPU viewport composited into the editor UI. */
class EditorPerspectiveViewport implements RecipeViewportSurface implements Observable implements std.Disposable {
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
  internal var lightingPreset:Int = 0;
  internal final camera:PerspectiveCamera = PerspectiveCamera();
  internal final overlays:ViewportOverlays;
  internal final sketchOverlay:ViewportSketchOverlay;
  internal final orientationCube:ViewportOrientationCube = ViewportOrientationCube();
  public final sectionClip:SectionClipState = SectionClipState();
  public final overlayLayers:ViewportOverlayStack = ViewportOverlayStack();
  public final inputHandlers:ViewportInputHandlers = ViewportInputHandlers.createWithDefaults();
  @:unobservable var inputHostSlot:Null<PerspectiveViewportInputHost> = null;
  internal var inputHost:PerspectiveViewportInputHost {
    get {
      final existing = inputHostSlot;
      if (existing != null) return existing;
      final created = PerspectiveViewportInputHost(this);
      inputHostSlot = created;
      return created;
    }
  }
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
  @:unobservable internal var presentationCenters:Null<ReadonlyMap<String, Array<Float>>>;
  @:unobservable internal var presentationScale = 1.0;
  // Published frame state; changed only by the owner update phase.
  internal var presentationResult:Null<PresentationFrame>;
  internal var presentationRevision = "";
  @:unobservable internal var presentationInputKey = "";
  @:unobservable internal var presentationInputController:Null<PresentationController>;
  @:unobservable internal var presentationInputCursor:Null<PresentationCursor>;
  @:unobservable internal var presentationInputAnimating = false;
  @:unobservable internal var presentationFrameSerial = 0;
  @:unobservable internal var presentationPoses:Array<SimulationPoseVisual> = [];
  @:unobservable internal var presentationPoseById:Map<String, SimulationPoseVisual> = [];
  @:unobservable internal var presentationCameraDirty = true;
  @:unobservable internal var presentationTarget:Null<Array<Float>>;
  @:unobservable internal var presentationCameraView:Null<String>;
  internal var readOnly = false;
  internal var inspectionZoom:Float = 1;
  public var onInspectionZoom:Null<(Float) -> Void> = null;
  /** Section edits go through the document owner so a general plane can survive save/reopen. */
  public var onSectionEdit:Null<(Array<SectionPlane>) -> Void> = null;

  internal var offsetOriginal:Null<PresentationController>;
  internal var offsetSelectionRevision:Int = -1;
  internal var offsetDraft:Null<ExplodeOffset>;
  internal var offsetSaved:Null<(ExplodeOffset) -> Void>;
  internal var offsetAxis:Array<Float> = [];
  internal var offsetDragAxis:Array<Float> = [];
  internal var offsetDragDistance = 0.0;
  internal var offsetHandleLength = 0.0;

  internal function setPresentationController(next:Null<PresentationController>):Void presentation = next;

  /** Drag an occurrence along its existing parent-frame direction; new offsets start along parent Z. */
  public function beginPresentationOffsetEdit(id:Null<String>, save:(ExplodeOffset) -> Void):Bool
    return ViewportPresentationDriver.beginOffsetEdit(this, id, save);

  internal function previewPresentationOffset(distance:Float):Void
    ViewportPresentationDriver.previewOffset(this, distance);

  public function presentationOffsetEditing():Bool return offsetOriginal != null;

  /** Selection changes dismiss this preview; the host releases any captured handle pointer. */
  public function cancelOffsetOnSelectionChange():Null<PerspectivePointer> {
    if (offsetOriginal == null || offsetSelectionRevision == scene.selectionRevision) return null;
    return cancelDrag();
  }

  public function cancelPresentationOffsetEdit():Void ViewportPresentationDriver.cancelOffsetEdit(this);

  internal function finishPresentationOffsetEdit(keep:Bool):Void
    ViewportPresentationDriver.finishOffsetEdit(this, keep);

  internal function offsetHandle(width:Float, height:Float):Null<Array<Float>>
    return ViewportPresentationDriver.offsetHandle(this, width, height);

  internal function paintPresentationOffset(canvas:Canvas, width:Float, height:Float):Void
    ViewportPresentationDriver.paintOffset(this, canvas, width, height);

  public function setPresentation(record:Null<AssemblyPresentation>, definition:Null<AssemblyDefinition>,
      centers:Null<ReadonlyMap<String, Array<Float>>>, scale:Float, readOnly:Bool = false):Void
    ViewportPresentationDriver.setPresentation(this, record, definition, centers, scale, readOnly);

  public function selectPresentationView(id:String):Void ViewportPresentationDriver.selectView(this, id);

  public function resetPresentation():Void ViewportPresentationDriver.reset(this);

  public var presentationGeometryFingerprint:String = "";
  public var solvePresentationJoints:Null<(Map<String, Float>) -> Map<String, AssemblyFrame>> = null;

  public function selectPresentationProcedure(id:Null<String>):Void
    ViewportPresentationDriver.selectProcedure(this, id);

  public function nextPresentationStep():Void ViewportPresentationDriver.nextStep(this);

  public function previousPresentationStep():Void ViewportPresentationDriver.previousStep(this);

  public function restartPresentationProcedure():Void ViewportPresentationDriver.restartProcedure(this);

  public function advancePresentation(seconds:Float):Bool return ViewportPresentationDriver.advance(this, seconds);

  /** Session-only disclosure; keep the default viewport clear for inspecting the assembly. */
  public var presentationControlsExpanded:Bool = false;

  public function presentationControlsEnabled():Bool return !simulationActive;

  public function setPresentationExplode(value:Float):Void ViewportPresentationDriver.setExplode(this, value);

  public function presentationZoom():Float return inspectionZoom;

  public function setPresentationZoom(zoom:Float):Void ViewportPresentationDriver.setZoom(this, zoom);

  public function capturePresentationView(id:String, label:String):PresentationView
    return ViewportPresentationDriver.captureView(this, id, label);

  /** Read-only result of the last owner preparation; safe inside reactive builds. */
  public function presentationFrame():Null<PresentationFrame> return presentationResult;

  /** Owner-thread update phase, before any reactive UI build or retained patch. */
  public function preparePresentationFrame():Void {
    if (draftTool()?.preparePreview() == true) host.requestFrame();
    scene.prepareFrame(cosmeticThreadsVisible);
    ViewportPresentationDriver.updatePresentation(this);
    ViewportPresentationDriver.updateCamera(this);
    cameraController.applyPendingViewCamera(this);
  }

  @:unobservable internal var editPoses:Null<Array<SimulationPoseVisual>>;
  internal var editPoseRevision = 0;

  /** A gesture owns this display override until release. The document and scene stay unchanged. */
  public function previewPlacement(poses:Null<Array<SimulationPoseVisual>>):Void {
    editPoses = poses;
    editPoseRevision++;
    host.requestFrame();
  }

  internal function displayPoses():Null<Array<SimulationPoseVisual>> {
    final preview = editPoses;
    if (preview != null && !simulationActive && presentation == null) return preview;
    if (presentation != null) return presentationPoses;
    return simulationActive ? simulationPoses : null;
  }

  internal function presentationHidden(id:String):Bool {
    final frame = presentationResult;
    return frame != null && frame.visibility.get(ViewportPresentation.occurrenceId(id)) == Hidden;
  }

  internal function inspectionLensScale():Float {
    if (!readOnly) return 1;
    final fov = Math.max(5, Math.min(110, nativekit.scene.PerspectiveCamera.FOV_Y * inspectionZoom));
    return Math.tan(fov * Math.PI / 360) / Math.tan(nativekit.scene.PerspectiveCamera.FOV_Y * Math.PI / 360);
  }

  public var parameters:Null<ViewportParameters>;
  internal static inline final PARAMETER_DRAG = 10;
  internal static inline final HANDLER_DRAG = 11;
  internal var parameterRevision = 0;
  function parameterKey():String return parameterRevision + ":" + (parameters?.key() ?? "");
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
  internal var extrusionPick:Null<(String, Array<Float>) -> Bool> = null;
  internal var extrusionPickCancelled:Null<() -> Void> = null;
  internal var pointPickPrompt:String = "Pick a profile mounting surface (Esc cancels)";
  @:unobservable internal var lastPartClick:Null<{
    step:cadkit.parametric.DocumentHxon.HxonTimelineStep,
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
  internal var simulationPoses:Array<SimulationPoseVisual> = [];
  // Resolve each displayed pose once per simulation presentation, shared by clipping and framing.
  internal var simulationPoseById:Map<String, SimulationPoseVisual> = Map();
  @:unobservable internal var pendingViewState:Null<ViewportState> = null;
  var robotVisuals:Array<SimulationRobotVisual> = [];
  var annotationRobots:Array<ViewportRobotAnnotation> = [];
  internal final missionOverlay = MissionOverlayView();
  internal var overlaysVisible:Bool = true;
  var annotations = ViewportAnnotations();
  var annotationSourceRevision:String = "";

  public function setCosmeticThreads(visible:Bool):Void {
    if (visible == cosmeticThreadsVisible) return;
    cosmeticThreadsVisible = visible;
    runtimeRevision++;
    host.requestFrame();
  }

  /** `accessibleName` tells a second 3D view apart from the main one. */
  public function new(public final key:String, internal final scene:EditorScene, internal final host:UiHostContext,
      ?style:LayoutStyle, final accessibleName:String = "Scene perspective GPU view") {
    overlays = ViewportOverlays(scene, camera);
    sketchOverlay = ViewportSketchOverlay(scene, camera, host);
    this.style = style ?? defaultStyle();
    inputHost.extensions.set(cadkit.ui.SketchViewportInputHandler.OVERLAY_KEY, sketchOverlay);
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
    if (renderSurface.renderedMoving) host.requestFrame();
    if (!ready && submittedPaintKey == nextKey && !renderSurface.restImageDue(this)
      && !renderSurface.renderedImageArrived(this)) {
      return true;
    }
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
  public function view():View return PerspectiveViewportView(this);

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
      renderSurface.paint(this, canvas, bounds);
      if (!renderSurface.gpuExhausted && !inputHandlers.blocksParameterDrag(inputHost) && editingEnabled()
        && offsetOriginal == null && parameters != null) {
        parameters.paint(canvas, fonts, camera, bounds.width, bounds.height);
      }
      if (!renderSurface.gpuExhausted && !simulationActive)
        overlayLayers.paint(canvas, fonts, camera, bounds.width, bounds.height);
      if (!renderSurface.gpuExhausted && !readOnly && !simulationActive)
        orientationCube.paint(canvas, fonts, camera, bounds.width, bounds.height);
    });
    ViewportInputController.installNavigation(this, node);
    return node;
  }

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

  public function sectionActive():Bool {
    final frame = presentationFrame();
    return frame != null && frame.sections.length > 0;
  }

  public function inspectObject(id:String):Void cameraController.inspectObject(this, id);

  public function clearSection():Void {
    if (onSectionEdit != null) onSectionEdit([]);
  }

  public function flipSection():Void cameraController.flipSection(this);

  internal function applyPresentation(view:SceneView):Void cameraController.applyPresentation(this, view);

  internal function sectionView(view:SceneView):SceneView return cameraController.sectionView(this, view);

  /** Steps a camera transition; call once per frame before the view is built. True while it is still moving. */
  public function advanceCamera():Bool return cameraController.advanceCamera(this);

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
    return !inputHandlers.blocksParameterDrag(inputHost) && editingEnabled() && offsetOriginal == null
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

  public function viewAngleLabel():String return camera.angleLabel();

  public function setPlacementOptions(snap:Bool, step:Float, ?visible:Bool = true):Void {
    if (gridStep != step || gridVisible != visible) renderSurface.invalidate();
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
    cameraController.clearTransformCache();
    if (active) {
      for (pose in simulationPoses) {
        if (!simulationPoseById.exists(pose.id)) {
          simulationPoseById.set(pose.id, pose);
        }
      }
    }
    robotVisuals = robots == null ? [] : robots.copy();
    annotationRobots = ViewportRobotAnnotations.measured(robotVisuals);
  }

  /** Master visibility for inspection annotations and live mission overlays. */
  public function setSimulationOverlays(visible:Bool):Void overlaysVisible = visible;

  public function annotationsRequested():Bool return overlaysVisible && annotations.any();

  public function setAnnotationRobots(robots:Array<ViewportRobotAnnotation>, revision:String):Void {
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

  internal function paintCollisions(canvas:Canvas, width:Float, height:Float):Void {
    if (!overlaysVisible || !annotations.enabled || collisionPairs.length == 0) return;
    final selected = selectionTree == null ? [scene.selectedId] : selectionTree.selectedObjects();
    final projection = camera.viewProjection(width / Math.max(1.0, height));
    overlays.paintCollisions(canvas, collisionPairs, annotations, selected, occlusionView(projection), width, height);
  }

  public function setMissionOverlay(overlay:Null<MissionOverlay>):Void missionOverlay.set(overlay);

  public function editingEnabled():Bool return !readOnly && !simulationActive;

  public function dragging():Bool return navigationMode == PARAMETER_DRAG || objectDrag != null || assemblyDrag != null
    || offsetOriginal != null || inputHandlers.isDragging(inputHost);

  /** Clears any active modal input tool (such as mate picking). */
  internal function clearModalInput():Void machinekit.recipe.ui.RecipeMateViewportHandler.clear(inputHost);

  /** Starts picking two faces for a mate: the next clicks on faces go to `tool` until it finishes or is cancelled. */
  public function beginMatePick(tool:MatePickTool):Void {
    cancelExtrusionPick();
    machinekit.recipe.ui.RecipeMateViewportHandler.begin(inputHost, tool);
  }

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
  public function activeMatePick():Null<MatePickTool>
    return machinekit.recipe.ui.RecipeMateViewportHandler.active(inputHost);

  /** What the active modal pick tool asks for, or what it did; null when none is active. */
  public function matePickMessage():Null<String> return extrusionPick != null
    ? pointPickPrompt : inputHandlers.statusMessage(inputHost);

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
  internal function displayBounds(item:EditorSceneObject):Array<Float>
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

  function displayTransform(item:EditorSceneObject):Transform return cameraController.displayTransform(this, item);

  public function dispose():Void {
    cancelExtrusionPick();
    inputHandlers.disposeAll(inputHost);
    inputHost.extensions.clear();
    orientationCube.dispose();
    parameters?.dispose();
    parameters = null;
    cameraController.dispose();
    paintNodeId = null;
    paintNode = null;
    submittedPaintKey = null;
    ViewportInputController.clearFlyKeys(this);
    renderSurface.dispose(this);
  }

  internal function paintSensors(canvas:Canvas, width:Float, height:Float):Void {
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

  internal function aspect():Float return viewportWidth / viewportHeight;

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

/** Domain-free `ViewportInputHost` adapter backed by an `EditorPerspectiveViewport`. */
private class PerspectiveViewportInputHost implements ViewportInputHost {
  public final extensions:ExtensionMap = ExtensionMap();

  public function new(final viewport:EditorPerspectiveViewport) {}

  @:borrowed public function sceneSurface():SceneSurface return viewport.scene;

  @:borrowed public function camera():PerspectiveCamera return viewport.camera;

  @:borrowed public function activeParameters():Null<ViewportParameters> return viewport.parameters;

  public function width():Float return viewport.viewportWidth;

  public function height():Float return viewport.viewportHeight;

  public function editingEnabled():Bool return viewport.editingEnabled();

  public function readOnly():Bool return viewport.readOnly;

  public function gridSnapEnabled():Bool return viewport.gridSnapEnabled;

  public function gridStep():Float return viewport.gridStep;

  public function hoveredObjectId():Null<String> return viewport.hoveredObjectId;

  public function hoveredFaceIndex():Int return viewport.hoveredFaceIndex;

  public function pointerCaptured():Bool return viewport.navigationPointer != null;

  public function pointerLocalX():Float return viewport.sketchPointerX;

  public function pointerLocalY():Float return viewport.sketchPointerY;

  public function updatePointerLocal(localX:Float, localY:Float):Void {
    viewport.sketchPointerX = localX;
    viewport.sketchPointerY = localY;
  }

  public function capturePointer(handlerId:String, event:UiEvent):Void {
    viewport.activeHandlerId = handlerId;
    viewport.navigationPointer = event.pointerId;
    viewport.navigationMode = EditorPerspectiveViewport.HANDLER_DRAG;
    viewport.pointerX = event.x;
    viewport.pointerY = event.y;
    event.capturePointer();
  }

  public function releasePointer(event:UiEvent):Void event.releasePointer();

  public function clearHandlerCapture():Void {
    viewport.activeHandlerId = null;
    viewport.navigationPointer = null;
    viewport.navigationMode = 0;
  }

  public function requestFrame():Void viewport.host.requestFrame();

  public function markInteractionDirty():Void {
    viewport.sketchDragRevision++;
    viewport.matePickRevision++;
  }
}
