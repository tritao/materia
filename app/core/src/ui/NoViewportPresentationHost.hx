package app.core.ui;

import app.core.ui.ViewportPresentationHost.PresentationDocumentContext;
import app.core.ui.ViewportPresentationHost.ViewportPresentationControlActions;
import app.core.ui.ViewportPresentationHost.ViewportPresentationControlsView;
import app.core.ui.ViewportPresentationHost.ViewportPresentationCursorState;
import app.core.ui.ViewportPresentationHost.ViewportPresentationTarget;
import haxeon.ui.Canvas;
import haxeon.ui.core.View;
import haxeon.ui.widgets.text.Text;
import materia.project.CanonicalJson;
import materia.scene.ScenePoseOverride;
import materia.scene.SceneView;
import std.json.JsonValue;

/** The presentation host of a viewport whose extensions show no presentations. */
class NoViewportPresentationHost implements ViewportPresentationHost {
  public function new() {}

  public function hasPresentation():Bool return false;
  public function revision():String return "";
  public function unitScale():Float return 1.0;
  public function hasSections():Bool return false;
  public function sectionsJson():JsonValue return CanonicalJson.toJsonValue([]);
  public function isHidden(sceneObjectId:String):Bool return false;
  public function poses():Array<ScenePoseOverride> return [];
  public function poseById(sceneObjectId:String):Null<ScenePoseOverride> return null;
  public function cameraDirty():Bool return false;
  public function markCameraDirty():Void {}
  public function cursorState():Null<ViewportPresentationCursorState> return null;
  public function restoreCursor(cursor:ViewportPresentationCursorState):Bool
    throw "The viewport state records a presentation, but none is open";
  public function geometryFingerprint():String return "";
  public function setGeometryFingerprint(fingerprint:String):Void {}
  public function prepareFrame(target:ViewportPresentationTarget):Void {}
  public function updateCamera(target:ViewportPresentationTarget):Void {}
  public function applySceneView(view:SceneView, readOnly:Bool, target:ViewportPresentationTarget):Void {}
  public function advance(seconds:Float, target:ViewportPresentationTarget):Bool return false;
  public function selectView(id:String, target:ViewportPresentationTarget):Void {}
  public function reset(target:ViewportPresentationTarget):Void {}
  public function selectProcedure(id:Null<String>, target:ViewportPresentationTarget):Void {}
  public function nextStep(target:ViewportPresentationTarget):Void {}
  public function previousStep(target:ViewportPresentationTarget):Void {}
  public function restartProcedure(target:ViewportPresentationTarget):Void {}
  public function setExplode(value:Float, target:ViewportPresentationTarget):Void {}
  public function setZoom(zoom:Float, target:ViewportPresentationTarget):Void {}
  public function isOffsetEditing():Bool return false;
  public function cancelOffsetEdit(target:ViewportPresentationTarget):Void {}
  public function cancelOffsetOnSelectionChange(target:ViewportPresentationTarget):Bool return false;
  public function beginOffsetDrag(localX:Float, localY:Float, target:ViewportPresentationTarget):Bool return false;
  public function dragOffset(deltaX:Float, deltaY:Float, target:ViewportPresentationTarget):Void {}
  public function finishOffsetEdit(keep:Bool, target:ViewportPresentationTarget):Void {}
  public function paintOffset(canvas:Canvas, width:Float, height:Float, target:ViewportPresentationTarget):Void {}
  public function inspectSection(point:Array<Float>, normal:Array<Float>, target:ViewportPresentationTarget):Void {}
  public function flipSection(target:ViewportPresentationTarget):Void {}
  public function clearSection():Void {}
  public function bindDocument(target:ViewportPresentationTarget, context:PresentationDocumentContext,
      readOnly:Bool):Void {}
  public function editOffset(target:ViewportPresentationTarget, context:PresentationDocumentContext):Void {}
  public function saveView(target:ViewportPresentationTarget, context:PresentationDocumentContext):Void {}
  public function addStep(target:ViewportPresentationTarget, context:PresentationDocumentContext):Void {}
  public function inspectObjectSection(target:ViewportPresentationTarget, id:String,
      inspectObject:(String) -> Void):Void throw "Section view needs an open assembly";
  public function flipInspectionSection(target:ViewportPresentationTarget):Void {}
  public function closeInspectionSection(target:ViewportPresentationTarget, fitAll:Bool,
      runFitAll:() -> Void):Void {}
  public function buildControls(target:ViewportPresentationTarget,
      actions:ViewportPresentationControlActions):ViewportPresentationControlsView
    return {view: Text(""), viewLabel: ""};
  public function buildViewSelect(target:ViewportPresentationTarget, changed:() -> Void,
      minimum:Float):Null<View> return null;
}
