package app.core.ui;

import app.core.project.AssemblyDocumentSurface;
import app.core.ui.SceneSurface.SceneItemView;
import haxeon.ui.Canvas;
import haxeon.ui.core.View;
import materia.scene.ScenePoseOverride;
import materia.scene.SceneView;
import std.json.JsonValue;

/** Domain-pure snapshot of a presentation cursor (view, explode factor, and procedure step). */
typedef ViewportPresentationCursorState = {
  var view:String;
  var explode:Float;
  @:optional var procedure:String;
  var step:Int;
  var progress:Float;
}

/** Shared controls widget returned by a presentation host, with the active view's display label. */
typedef ViewportPresentationControlsView = {
  final view:View;
  final viewLabel:String;
}

/** Callbacks wired into shared presentation controls. */
typedef ViewportPresentationControlActions = {
  final changed:() -> Void;
  @:optional final save:() -> Void;
  @:optional final addStep:() -> Void;
  @:optional final editOffset:() -> Void;
}

/** What a presentation host needs of the shell to bind and author a document's presentation. */
typedef PresentationDocumentContext = {
  /** The document in front; read on each use, so a callback kept by the host follows the open tab. */
  final document:() -> AssemblyDocumentSurface;
  final reconfigure:() -> Void;
  final invalidate:() -> Void;
  final log:(String) -> Void;
}

/**
 * Minimal domain-free viewport surface passed to `ViewportPresentationHost` implementations.
 * Implemented directly by `app.viewport.EditorPerspectiveViewport`.
 */
interface ViewportPresentationTarget {
  public function sceneSurface():SceneSurface;
  public function perspectiveCamera():PerspectiveCamera;
  public function viewportLayoutWidth():Float;
  public function viewportLayoutHeight():Float;
  public function aspect():Float;
  public function isReadOnly():Bool;
  public function setReadOnly(value:Bool):Void;
  public function isSimulationActive():Bool;
  public function currentVisualRevision():Int;
  public function currentRuntimeRevision():Int;
  public function currentSelectionRevision():Int;
  public function editingEnabled():Bool;
  public function requestFrame():Void;
  public function clearHover():Void;
  public function clearCameraTransformCache():Void;
  public function bumpLightingRevision():Void;
  public function currentInspectionZoom():Float;
  public function setInspectionZoom(zoom:Float):Void;
  public function currentOrbitPivot():Null<Array<Float>>;
  public function shiftOrbitPivot(dx:Float, dy:Float, dz:Float):Void;
  public function clearOrbitPivot():Void;
  public function currentSimulationPoses():Array<ScenePoseOverride>;
  public function currentSimulationPoseById(id:String):Null<ScenePoseOverride>;
  public function displayBounds(item:SceneItemView):Array<Float>;
  public function applyHighlightTint(view:SceneView, id:String):Void;
  public function applyVisibilityMode(view:SceneView, id:String, hidden:Bool):Void;
  public function controlsExpanded():Bool;
  public function setControlsExpanded(expanded:Bool):Void;
}

/**
 * Generic viewport presentation contract keeping `app-core` and `app/src/viewport/` free of
 * `materia.presentation.*` and `materia.assembly.*` types. Implementations live in domain UI
 * packages (such as `materia.sim.blueprint.ui`).
 */
interface ViewportPresentationHost {
  public function hasPresentation():Bool;
  public function revision():String;
  public function unitScale():Float;
  public function hasSections():Bool;
  public function sectionsJson():JsonValue;
  public function isHidden(sceneObjectId:String):Bool;
  public function poses():Array<ScenePoseOverride>;
  public function poseById(sceneObjectId:String):Null<ScenePoseOverride>;
  public function cameraDirty():Bool;
  public function markCameraDirty():Void;
  public function cursorState():Null<ViewportPresentationCursorState>;
  public function restoreCursor(cursor:ViewportPresentationCursorState):Bool;
  public function geometryFingerprint():String;
  public function setGeometryFingerprint(fingerprint:String):Void;

  public function prepareFrame(target:ViewportPresentationTarget):Void;
  public function updateCamera(target:ViewportPresentationTarget):Void;
  public function applySceneView(view:SceneView, readOnly:Bool, target:ViewportPresentationTarget):Void;
  public function advance(seconds:Float, target:ViewportPresentationTarget):Bool;
  public function selectView(id:String, target:ViewportPresentationTarget):Void;
  public function reset(target:ViewportPresentationTarget):Void;
  public function selectProcedure(id:Null<String>, target:ViewportPresentationTarget):Void;
  public function nextStep(target:ViewportPresentationTarget):Void;
  public function previousStep(target:ViewportPresentationTarget):Void;
  public function restartProcedure(target:ViewportPresentationTarget):Void;
  public function setExplode(value:Float, target:ViewportPresentationTarget):Void;
  public function setZoom(zoom:Float, target:ViewportPresentationTarget):Void;

  public function isOffsetEditing():Bool;
  public function cancelOffsetEdit(target:ViewportPresentationTarget):Void;
  public function cancelOffsetOnSelectionChange(target:ViewportPresentationTarget):Bool;
  public function beginOffsetDrag(localX:Float, localY:Float, target:ViewportPresentationTarget):Bool;
  public function dragOffset(deltaX:Float, deltaY:Float, target:ViewportPresentationTarget):Void;
  public function finishOffsetEdit(keep:Bool, target:ViewportPresentationTarget):Void;
  public function paintOffset(canvas:Canvas, width:Float, height:Float, target:ViewportPresentationTarget):Void;

  public function inspectSection(point:Array<Float>, normal:Array<Float>, target:ViewportPresentationTarget):Void;
  public function flipSection(target:ViewportPresentationTarget):Void;
  public function clearSection():Void;

  /**
   * Shows the context document's presentation. A read-only binding only looks: it takes the document's record on each
   * call and never authors. Otherwise an unchanged record is left alone and section edits are saved as views.
   */
  public function bindDocument(target:ViewportPresentationTarget, context:PresentationDocumentContext,
      readOnly:Bool):Void;
  public function editOffset(target:ViewportPresentationTarget, context:PresentationDocumentContext):Void;
  public function saveView(target:ViewportPresentationTarget, context:PresentationDocumentContext):Void;
  public function addStep(target:ViewportPresentationTarget, context:PresentationDocumentContext):Void;
  /** Cuts through object `id` and frames it, keeping the camera to return to. */
  public function inspectObjectSection(target:ViewportPresentationTarget, id:String,
      inspectObject:(String) -> Void):Void;
  public function flipInspectionSection(target:ViewportPresentationTarget):Void;
  public function closeInspectionSection(target:ViewportPresentationTarget, fitAll:Bool, runFitAll:() -> Void):Void;

  public function buildControls(target:ViewportPresentationTarget,
      actions:ViewportPresentationControlActions):ViewportPresentationControlsView;
  public function buildViewSelect(target:ViewportPresentationTarget, changed:() -> Void,
      minimum:Float):Null<View>;
}
