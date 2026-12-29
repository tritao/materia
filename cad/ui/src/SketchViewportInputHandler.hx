package materia.cad.ui;

import materia.cad.ui.CadFeatureEditing.CadSceneSurfaces;
import app.core.editor.viewport.ViewportInputHandler;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHandlers;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHost;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.cad.ui.CadFeatureEditing.CadFeatureSceneSurface;
import materia.cad.ui.SketchViewportInput.SketchViewportPoint;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;

/** Per-viewport mutable interaction state owned by `SketchViewportInputHandler`. */
private class SketchViewportState {
  public var gesture:Bool = false;
  public var lastPressTime:Float = -1.0;
  public var lastPressX:Float = 0.0;
  public var lastPressY:Float = 0.0;
  public var labelDragId:Null<String> = null;
  public var labelDragStart:Null<SketchViewportPoint> = null;
  public var labelDragOrigin:Array<Float> = [0.0, 0.0];

  public function new() {}
}

/**
 * 2D sketch pointer, dimension-label drag, projection-edge picking, and keyboard input handler
 * plugged into `EditorPerspectiveViewport` via `ViewportInputHandlers`.
 */
class SketchViewportInputHandler implements ViewportInputHandler {
  public static inline final ID:String = "materia.cad.sketch";

  /** Viewport extension slot holding the `ViewportSketchOverlay` used for constraint/label hit testing. */
  public static final OVERLAY_KEY:ExtensionKey<ViewportSketchOverlay> =
    ExtensionKey("materia.cad.sketch-viewport-overlay",
    raw -> raw as? ViewportSketchOverlay);

  static final STATE_KEY:ExtensionKey<SketchViewportState> = ExtensionKey("materia.cad.sketch-viewport-state",
    raw -> raw as? SketchViewportState);

  public function new() {}

  public function id():String return ID;

  public function priority():Int return ViewportInputHandlers.PRIORITY_SKETCH;

  public function isActive(host:ViewportInputHost):Bool {
    final scene = sketchScene(host);
    if (scene == null) return false;
    return scene.activePart()?.overlaySketch != null || scene.hasActiveSketchEdit();
  }

  public function blocksContextMenu(host:ViewportInputHost):Bool return isActive(host);

  public function isDragging(host:ViewportInputHost):Bool {
    final state = host.extensions.get(STATE_KEY);
    return state != null && (state.gesture || state.labelDragId != null);
  }

  public function onPointerDown(host:ViewportInputHost, event:UiEvent):Bool {
    final scene = sketchScene(host);
    if (scene == null) return false;
    final part = scene.activePart();
    if (event.button != 0 || !host.editingEnabled()
      || (part?.overlaySketch == null && !scene.hasActiveSketchEdit())) {
      return false;
    }
    final space = part?.overlaySketch?.space ?? scene.sketchSpace();
    final at = space == null ? null
      : SketchViewportInput.toSketch(space, host.camera(), event.localX, event.localY, host.width(), host.height());
    if (at == null) return true;
    final state = stateOf(host);
    final now = std.time.Clock.unixTime();
    final clicks = (now - state.lastPressTime <= SketchViewportInput.DOUBLE_CLICK_SECONDS
      && Math.abs(event.localX - state.lastPressX) <= SketchViewportInput.DOUBLE_CLICK_PIXELS
      && Math.abs(event.localY - state.lastPressY) <= SketchViewportInput.DOUBLE_CLICK_PIXELS) ? 2 : 1;
    state.lastPressTime = clicks == 2 ? -1.0 : now;
    state.lastPressX = event.localX;
    state.lastPressY = event.localY;
    host.updatePointerLocal(event.localX, event.localY);

    final tool = scene.sketchToolName();
    final pickLabels = tool == null || tool == "select" || tool == "dimension";
    final overlay = host.extensions.get(OVERLAY_KEY);
    final label = (pickLabels && overlay != null) ? overlay.constraintAt(event.localX, event.localY) : null;
    if (label != null && overlay != null) {
      final dimension = overlay.isDimensionAt(event.localX, event.localY);
      if (clicks == 2 && dimension) {
        scene.sketchBeginDimensionEdit(label);
        host.markInteractionDirty();
      } else if (scene.hasActiveSketchEdit()) {
        scene.sketchSelectConstraint(label, event.modifiers.contains(UiModifier.Shift));
        if (dimension) {
          state.labelDragId = label;
          state.labelDragStart = at;
          state.labelDragOrigin = scene.sketchLabelOffset(label);
          host.capturePointer(ID, event);
        }
      }
      event.preventDefault();
      event.stopPropagation();
      host.requestFrame();
      return true;
    }
    if (scene.sketchEditingDimension() != null) scene.sketchKey("Escape");
    if (scene.hasActiveSketchEdit()) {
      scene.sketchSetGrid(host.gridSnapEnabled(), host.gridStep());
      pickSourceEdge(host, scene, event);
      scene.sketchPointer(0, at.x, at.y, at.pixel, event.modifiers.contains(UiModifier.Shift),
        event.modifiers.contains(UiModifier.Control), clicks);
      state.gesture = true;
      host.markInteractionDirty();
      host.capturePointer(ID, event);
      event.preventDefault();
      event.stopPropagation();
      host.requestFrame();
      return true;
    }
    return false;
  }

  public function onPointerMove(host:ViewportInputHost, event:UiEvent):Bool {
    final scene = sketchScene(host);
    if (scene == null) return false;
    final state = host.extensions.get(STATE_KEY);
    if (host.pointerCaptured()) {
      if (state == null) return false;
      if (state.gesture) {
        host.updatePointerLocal(event.localX, event.localY);
        sketchMove(host, scene, event);
        return true;
      }
      if (state.labelDragId != null) {
        dragLabel(host, scene, state, event.localX, event.localY);
        return true;
      }
      return false;
    }
    if (!scene.hasActiveSketchEdit()) return false;
    sketchMove(host, scene, event);
    return true;
  }

  public function onPointerUp(host:ViewportInputHost, event:UiEvent):Bool {
    final scene = sketchScene(host);
    final state = host.extensions.get(STATE_KEY);
    if (scene == null || state == null) return false;
    if (state.gesture) {
      host.updatePointerLocal(event.localX, event.localY);
      endGesture(host, scene, state, event.kind == UiEventKind.PointerUp);
      return true;
    }
    final dragId = state.labelDragId;
    if (dragId != null) {
      if (event.kind == UiEventKind.PointerUp) dragLabel(host, scene, state, event.localX, event.localY);
      else scene.sketchSetLabelOffset(dragId, state.labelDragOrigin[0], state.labelDragOrigin[1]);
      state.labelDragId = null;
      state.labelDragStart = null;
      return true;
    }
    return false;
  }

  public function onKeyDown(host:ViewportInputHost, event:UiEvent):Bool {
    final scene = sketchScene(host);
    if (scene == null || !host.editingEnabled() || !scene.hasActiveSketchEdit()) return false;
    final name = SketchViewportInput.keyName(event.key, event.modifiers);
    if (name == null || !scene.sketchInput(name)) return false;
    final state = host.extensions.get(STATE_KEY);
    if (name == "Escape" && state != null && state.gesture) {
      state.gesture = false;
      host.clearHandlerCapture();
      event.releasePointer();
    }
    host.markInteractionDirty();
    event.preventDefault();
    event.stopPropagation();
    host.requestFrame();
    return true;
  }

  public function onCancel(host:ViewportInputHost, commit:Bool):Bool {
    final scene = sketchScene(host);
    final state = host.extensions.get(STATE_KEY);
    if (scene == null || state == null) return false;
    if (state.gesture) {
      endGesture(host, scene, state, commit);
      return true;
    }
    final dragId = state.labelDragId;
    if (dragId != null) {
      if (!commit) scene.sketchSetLabelOffset(dragId, state.labelDragOrigin[0], state.labelDragOrigin[1]);
      state.labelDragId = null;
      state.labelDragStart = null;
      return true;
    }
    return false;
  }

  public function onDispose(host:ViewportInputHost):Void {
    host.extensions.remove(STATE_KEY);
  }

  static function sketchScene(host:ViewportInputHost):Null<CadFeatureSceneSurface>
    return CadSceneSurfaces.of(host.sceneSurface()) as? CadFeatureSceneSurface;

  static function stateOf(host:ViewportInputHost):SketchViewportState
    return host.extensions.getOrCreate(STATE_KEY, () -> SketchViewportState());

  static function endGesture(host:ViewportInputHost, scene:CadFeatureSceneSurface, state:SketchViewportState,
      keep:Bool):Void {
    state.gesture = false;
    final space = scene.sketchSpace();
    final at = space == null ? null
      : SketchViewportInput.toSketch(space, host.camera(), host.pointerLocalX(), host.pointerLocalY(), host.width(),
      host.height());
    if (keep && at != null) scene.sketchPointer(2, at.x, at.y, at.pixel);
    else scene.sketchKey("Escape");
    host.markInteractionDirty();
  }

  static function dragLabel(host:ViewportInputHost, scene:CadFeatureSceneSurface, state:SketchViewportState,
      localX:Float, localY:Float):Void {
    final space = scene.sketchSpace();
    final start = state.labelDragStart;
    final dragId = state.labelDragId;
    if (space == null || start == null || dragId == null) return;
    final at = SketchViewportInput.toSketch(space, host.camera(), localX, localY, host.width(), host.height());
    if (at == null) return;
    scene.sketchSetLabelOffset(dragId, state.labelDragOrigin[0] + at.x - start.x,
      state.labelDragOrigin[1] + at.y - start.y);
    host.requestFrame();
  }

  static function pickSourceEdge(host:ViewportInputHost, scene:CadFeatureSceneSurface, event:UiEvent):Bool {
    final tool = scene.sketchProjectionTool();
    if (tool == null) return false;
    if (tool.pick(event.localX, event.localY,
      v -> host.camera().project(v.x, v.y, v.z, host.width(), host.height()))) {
      host.markInteractionDirty();
      host.requestFrame();
    }
    return true;
  }

  static function sketchMove(host:ViewportInputHost, scene:CadFeatureSceneSurface, event:UiEvent):Void {
    if (pickSourceEdge(host, scene, event)) return;
    final space = scene.sketchSpace();
    final at = space == null ? null
      : SketchViewportInput.toSketch(space, host.camera(), event.localX, event.localY, host.width(), host.height());
    if (at == null) return;
    host.updatePointerLocal(event.localX, event.localY);
    scene.sketchSetGrid(host.gridSnapEnabled(), host.gridStep());
    scene.sketchPointer(1, at.x, at.y, at.pixel, event.modifiers.contains(UiModifier.Shift),
      event.modifiers.contains(UiModifier.Control));
    host.requestFrame();
  }
}
