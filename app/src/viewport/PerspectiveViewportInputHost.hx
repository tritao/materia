package app.viewport;

import app.core.editor.viewport.ViewportInputHandler.ViewportInputHost;
import app.core.editor.viewport.ViewportInputHandler.ViewportPickHit;
import app.core.ui.PerspectiveCamera;
import app.core.ui.SceneSurface;
import app.core.ui.ViewportParameters;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import haxeon.ui.core.UiEvent;

/** Domain-free `ViewportInputHost` adapter backed by an `EditorPerspectiveViewport`. */
class PerspectiveViewportInputHost implements ViewportInputHost {
  public function new(final viewport:EditorPerspectiveViewport, public final extensions:ExtensionMap) {}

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

  public function pickSurfacePoint(localX:Float, localY:Float):Null<ViewportPickHit> {
    viewport.fitCameraClipRange();
    final ray = viewport.camera.screenRay(localX, localY, Math.max(1.0, viewport.viewportWidth),
      Math.max(1.0, viewport.viewportHeight));
    final view = viewport.pickView(null);
    final hit = viewport.scene.pickHitRayWithView(view, ray);
    return {id: hit.id, x: hit.x, y: hit.y, z: hit.z};
  }
}
