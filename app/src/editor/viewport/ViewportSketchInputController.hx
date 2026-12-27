package app.editor.viewport;

import app.ui.EditorPerspectiveViewport;
import cadkit.ui.SketchViewportInput;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;

/**
 * 2D sketch pointer, label-drag, projection-edge picking, and keyboard input handling for
 * `EditorPerspectiveViewport`.
 */
class ViewportSketchInputController {
  /** The press, moves and release of a sketch tool gesture come from navigation mode 4; this ends it (`keep`: with a release, otherwise by cancelling). */
  public static function endSketchGesture(vp:EditorPerspectiveViewport, keep:Bool):Void {
    vp.sketchGesture = false;
    final space = vp.scene.sketchSpace();
    final at = space == null ? null
      : SketchViewportInput.toSketch(space, vp.camera, vp.sketchPointerX, vp.sketchPointerY,
      vp.viewportWidth,
      vp.viewportHeight);
    if (keep && at != null) vp.scene.sketchPointer(2, at.x, at.y, at.pixel);
    else vp.scene.sketchKey("Escape");
    vp.sketchDragRevision++;
  }

  public static function tryBeginSketchPointer(vp:EditorPerspectiveViewport, event:UiEvent):Bool {
    final part = vp.scene.part;
    if (event.button != 0 || !vp.editingEnabled()
      || (part?.overlaySketch == null && !vp.scene.hasActiveSketchEdit())) {
      return false;
    }
    final space = part?.overlaySketch?.space ?? vp.scene.sketchSpace();
    final at = space == null ? null
      : SketchViewportInput.toSketch(space, vp.camera, event.localX, event.localY, vp.viewportWidth,
      vp.viewportHeight);
    if (at == null) return true;
    final now = std.time.Clock.unixTime();
    final clicks = (now - vp.sketchLastPressTime <= SketchViewportInput.DOUBLE_CLICK_SECONDS
      && Math.abs(event.localX - vp.sketchLastPressX) <= SketchViewportInput.DOUBLE_CLICK_PIXELS
      && Math.abs(event.localY - vp.sketchLastPressY) <= SketchViewportInput.DOUBLE_CLICK_PIXELS) ? 2 : 1;
    vp.sketchLastPressTime = clicks == 2 ? -1.0 : now;
    vp.sketchLastPressX = event.localX;
    vp.sketchLastPressY = event.localY;
    vp.sketchPointerX = event.localX;
    vp.sketchPointerY = event.localY;
    // A glyph or a dimension's label is not geometry: a click selects its constraint, a double click on a dimension types over its
    // value, and dragging a dimension's label moves it.
    final tool = vp.scene.sketchToolName();
    final pickLabels = tool == null || tool == "select" || tool == "dimension";
    final label = pickLabels ? vp.sketchOverlay.constraintAt(event.localX, event.localY) : null;
    if (label != null) {
      final dimension = vp.sketchOverlay.isDimensionAt(event.localX, event.localY);
      if (clicks == 2 && dimension) {
        vp.scene.sketchBeginDimensionEdit(label);
        vp.sketchDragRevision++;
      } else if (vp.scene.hasActiveSketchEdit()) {
        vp.scene.sketchSelectConstraint(label, event.modifiers.contains(UiModifier.Shift));
        if (dimension) {
          vp.labelDragId = label;
          vp.labelDragStart = at;
          vp.labelDragOrigin = vp.scene.sketchLabelOffset(label);
          vp.navigationPointer = event.pointerId;
          vp.navigationMode = 6;
          vp.pointerX = event.x;
          vp.pointerY = event.y;
          event.capturePointer();
        }
      }
      event.preventDefault();
      event.stopPropagation();
      vp.host.requestFrame();
      return true;
    }
    if (vp.scene.sketchEditingDimension() != null) vp.scene.sketchKey("Escape");
    if (vp.scene.hasActiveSketchEdit()) {
      vp.scene.sketchSetGrid(vp.gridSnapEnabled, vp.gridStep);
      pickSourceEdge(vp, event);
      vp.scene.sketchPointer(0, at.x, at.y, at.pixel, event.modifiers.contains(UiModifier.Shift),
        event.modifiers.contains(UiModifier.Control), clicks);
      vp.sketchGesture = true;
      vp.sketchDragRevision++;
      vp.navigationPointer = event.pointerId;
      vp.navigationMode = 4;
      vp.pointerX = event.x;
      vp.pointerY = event.y;
      event.capturePointer();
      event.preventDefault();
      event.stopPropagation();
      vp.host.requestFrame();
      return true;
    }
    return false;
  }

  public static function handleSketchMove(vp:EditorPerspectiveViewport, event:UiEvent):Bool {
    if (vp.navigationMode == 4 && vp.sketchGesture) {
      vp.sketchPointerX = event.localX;
      vp.sketchPointerY = event.localY;
      sketchMove(vp, event);
      return true;
    }
    if (vp.navigationMode == 6 && vp.labelDragId != null) {
      dragLabel(vp, event.localX, event.localY);
      return true;
    }
    return false;
  }

  public static function handleSketchFinish(vp:EditorPerspectiveViewport, event:UiEvent):Bool {
    if (vp.navigationMode == 4 && vp.sketchGesture) {
      vp.sketchPointerX = event.localX;
      vp.sketchPointerY = event.localY;
      endSketchGesture(vp, event.kind == UiEventKind.PointerUp);
      return true;
    }
    if (vp.navigationMode == 6) {
      if (event.kind == UiEventKind.PointerUp && vp.labelDragId != null) dragLabel(vp, event.localX, event.localY);
      else if (vp.labelDragId != null) {
        vp.scene.sketchSetLabelOffset(vp.labelDragId, vp.labelDragOrigin[0],
          vp.labelDragOrigin[1]);
      }
      vp.labelDragId = null;
      vp.labelDragStart = null;
      return true;
    }
    return false;
  }

  public static function handleSketchKeyDown(vp:EditorPerspectiveViewport, event:UiEvent):Bool {
    if (!vp.editingEnabled() || !vp.scene.hasActiveSketchEdit()) return false;
    final name = SketchViewportInput.keyName(event.key, event.modifiers);
    if (name == null || !vp.scene.sketchInput(name)) return false;
    if (name == "Escape" && vp.sketchGesture) {
      vp.sketchGesture = false;
      vp.navigationPointer = null;
      vp.navigationMode = 0;
      event.releasePointer();
    }
    vp.sketchDragRevision++;
    event.preventDefault();
    event.stopPropagation();
    vp.host.requestFrame();
    return true;
  }

  /** Moves the dragged dimension label with the pointer: its offset is where it started plus how far the pointer has gone in the sketch. */
  static function dragLabel(vp:EditorPerspectiveViewport, localX:Float, localY:Float):Void {
    final space = vp.scene.sketchSpace();
    final start = vp.labelDragStart;
    final id = vp.labelDragId;
    if (space == null || start == null || id == null) return;
    final at = SketchViewportInput.toSketch(space, vp.camera, localX, localY, vp.viewportWidth, vp.viewportHeight);
    if (at == null) return;
    vp.scene.sketchSetLabelOffset(id, vp.labelDragOrigin[0] + at.x - start.x, vp.labelDragOrigin[1] + at.y - start.y);
    vp.host.requestFrame();
  }

  static function pickSourceEdge(vp:EditorPerspectiveViewport, event:UiEvent):Bool {
    final tool = vp.scene.sketchProjectionTool();
    if (tool == null) return false;
    if (tool.pick(event.localX, event.localY,
      v -> vp.camera.project(v.x, v.y, v.z, vp.viewportWidth, vp.viewportHeight))) {
      vp.sketchDragRevision++;
      vp.host.requestFrame();
    }
    return true;
  }

  /** A pointer move over the sketch (with or without a button): the active tool sees it, for its rubber band and snapping. */
  public static function sketchMove(vp:EditorPerspectiveViewport, event:UiEvent):Void {
    if (pickSourceEdge(vp, event)) return;
    final space = vp.scene.sketchSpace();
    final at = space == null ? null
      : SketchViewportInput.toSketch(space, vp.camera, event.localX, event.localY, vp.viewportWidth,
      vp.viewportHeight);
    if (at == null) return;
    vp.sketchPointerX = event.localX;
    vp.sketchPointerY = event.localY;
    vp.scene.sketchSetGrid(vp.gridSnapEnabled, vp.gridStep);
    vp.scene.sketchPointer(1, at.x, at.y, at.pixel, event.modifiers.contains(UiModifier.Shift),
      event.modifiers.contains(UiModifier.Control));
    vp.host.requestFrame();
  }
}
