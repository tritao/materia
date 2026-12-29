package app.viewport;

import app.scene.SceneVisibility;
import materia.cad.ui.SceneCadAdapter;

import app.viewport.EditorPerspectiveViewport.PerspectivePointer;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import nativekit.ffi.NativeKitTypes.ScrollSource;

/** Timing and camera snapshot captured for each synthetic orbit benchmark step. */
typedef BenchmarkInput = {
  startedAtSeconds:Float,
  inputMilliseconds:Float,
  yaw:Float,
  pitch:Float,
  orbiting:Bool,
  viewSetupMilliseconds:Float,
  planPrepareMilliseconds:Float
}

/**
 * Camera navigation, fly-mode movement, orbit/pan/zoom gestures, ViewCube hover, and keyboard
 * navigation for `EditorPerspectiveViewport`.
 */
class ViewportNavigationController {
  static inline final BENCHMARK_POINTER_ID:Int = 2147483646;

  /** Route one degree of captured middle-drag through the same UI handlers as desktop input. */
  public static function benchmarkOrbitStep(vp:EditorPerspectiveViewport, context:haxeon.ui.core.UiContext):Void {
    final geometry = vp.benchmarkGeometry;
    if (geometry == null) return;
    // On the platform clock, as the host's frame timeline and the renderer's timings are, so a report can match them.
    final started = haxeon.platform.app.PlatformClock.now();
    if (!vp.benchmarkDragging) {
      final point = geometry.localToViewport(haxeon.ui.Point(geometry.width / 2, geometry.height / 2));
      vp.benchmarkX = point.x;
      vp.benchmarkY = point.y;
      context.pointerDown(vp.benchmarkX,
        vp.benchmarkY,
        2,
        UiModifier.empty(),
        BENCHMARK_POINTER_ID);
      vp.benchmarkDragging = true;
    }
    // Captured pointer coordinates may leave the window, just as during a native drag.
    vp.benchmarkX -= Math.PI / 180.0 / 0.008;
    context.pointerMove(vp.benchmarkX, vp.benchmarkY, UiModifier.empty(), BENCHMARK_POINTER_ID);
    vp.benchmarkInputs.push({
      startedAtSeconds: started,
      inputMilliseconds: (haxeon.platform.app.PlatformClock.now() - started) * 1000,
      yaw: vp.camera.yaw,
      pitch: vp.camera.pitch,
      orbiting: orbiting(vp),
      viewSetupMilliseconds: vp.lastViewSetupSeconds * 1000,
      planPrepareMilliseconds: vp.renderer == null ? 0.0 : vp.renderer.lastPlanPrepareSeconds * 1000
    });
  }

  public static function flying(vp:EditorPerspectiveViewport):Bool return vp.navigationPointer != null
    && vp.navigationMode == 8;

  public static function orbiting(vp:EditorPerspectiveViewport):Bool return vp.navigationPointer != null
    && vp.navigationMode == 1;

  /** Whether `mode` is an active camera orbit, pan, or fly-look drag. */
  public static function isCameraNavigationMode(mode:Int):Bool return mode == 1 || mode == 2 || mode == 8;

  /** Whether `mode` represents any active drag gesture during which hover stays suppressed. */
  public static function isActiveDragMode(mode:Int):Bool return mode == 1 || mode == 2 || mode == 3 || mode == 4
    || mode == 5 || mode == 6 || mode == 8 || mode == 9 || mode == EditorPerspectiveViewport.HANDLER_DRAG;

  /** Advance held-key fly-mode motion once per host frame, independently of key repeat. */
  public static function advanceFly(vp:EditorPerspectiveViewport, deltaSeconds:Float):Void {
    if (!flying(vp)) return;
    final forward = flyAxis(vp, UiKey.W, UiKey.S);
    final right = flyAxis(vp, UiKey.D, UiKey.A);
    final up = flyAxis(vp, UiKey.E, UiKey.Q);
    if (forward == 0 && right == 0 && up == 0) return;
    final speed = Math.max(0.1, vp.camera.distance * 0.5) * (vp.flyFast ? 4.0 : 1.0);
    vp.camera.fly(forward, right, up, speed * Math.max(0.0, Math.min(0.1, deltaSeconds)));
    vp.host.requestFrame();
  }

  static function flyAxis(vp:EditorPerspectiveViewport, positive:UiKey, negative:UiKey):Int
    return (vp.flyKeys.exists(positive.rawValue) ? 1 : 0) - (vp.flyKeys.exists(negative.rawValue) ? 1 : 0);

  public static function clearFlyKeys(vp:EditorPerspectiveViewport):Void {
    vp.flyKeys.clear();
    vp.flyFast = false;
  }

  public static function flyKey(vp:EditorPerspectiveViewport, event:UiEvent, down:Bool):Bool {
    if (!flying(vp)) return false;
    final key = event.key;
    vp.flyFast = event.modifiers.contains(UiModifier.Shift);
    final shift = key == UiKey.LeftShift || key == UiKey.RightShift;
    if (shift) vp.flyFast = down;
    final movement = key == UiKey.W || key == UiKey.A || key == UiKey.S || key == UiKey.D || key == UiKey.Q
      || key == UiKey.E;
    if (!movement && !shift) return false;
    if (movement) {
      // Flying without moving the pointer is still a gesture, not a click.
      if (down) vp.pointerMoved = true;
      if (down) vp.flyKeys.set(key.rawValue, true);
      else vp.flyKeys.remove(key.rawValue);
    }
    vp.host.requestFrame();
    event.preventDefault();
    event.stopPropagation();
    return true;
  }

  public static function releaseNavigation(vp:EditorPerspectiveViewport):Null<PerspectivePointer> {
    final pointer = vp.navigationPointer;
    final wasOrbiting = orbiting(vp);
    vp.navigationPointer = null;
    vp.navigationMode = 0;
    vp.activeHandlerId = null;
    clearFlyKeys(vp);
    if (wasOrbiting) vp.host.requestFrame();
    return pointer == null ? null : PerspectivePointer(pointer, vp.pointerX, vp.pointerY);
  }

  /**
   * Starts a camera navigation pointer gesture (fly look on right-click, orbit/pan on middle-click or Alt+left)
   * or blocks non-navigational buttons/read-only presses. Returns true when PointerDown has been fully handled.
   */
  public static function tryStartNavigationPointer(vp:EditorPerspectiveViewport, event:UiEvent):Bool {
    if (event.button == 1) {
      if (vp.readOnly) {
        event.preventDefault();
        event.stopPropagation();
        return true;
      }
      clearFlyKeys(vp);
      vp.flyFast = event.modifiers.contains(UiModifier.Shift);
      vp.navigationPointer = event.pointerId;
      vp.navigationMode = 8;
      vp.pointerStartX = event.x;
      vp.pointerX = event.x;
      vp.pointerStartY = event.y;
      vp.pointerY = event.y;
      vp.pointerMoved = false;
      vp.clearHover();
      event.capturePointer();
      event.preventDefault();
      event.stopPropagation();
      return true;
    }
    if (event.button != 0 && event.button != 2) return true;
    final navigate = event.button == 2 || (event.button == 0 && event.modifiers.contains(UiModifier.Alt)
      && !vp.inputHandlers.claimsAltPress(vp.inputHost));
    if (navigate) {
      vp.navigationPointer = event.pointerId;
      vp.navigationMode = event.modifiers.contains(UiModifier.Shift) ? 2 : 1;
      vp.pointerStartX = event.x;
      vp.pointerX = event.x;
      vp.pointerStartY = event.y;
      vp.pointerY = event.y;
      vp.pointerMoved = false;
      if (orbiting(vp)) {
        chooseOrbitPivot(vp, event.localX, event.localY);
        vp.host.requestFrame();
      }
      vp.clearHover();
      event.capturePointer();
      event.preventDefault();
      event.stopPropagation();
      return true;
    }
    if (vp.readOnly) {
      event.preventDefault();
      event.stopPropagation();
      return true;
    }
    return false;
  }

  /** Updates the ViewCube orientation hover state. Returns true if the cursor is over the ViewCube. */
  public static function updateOrientationCubeHover(vp:EditorPerspectiveViewport, localX:Float, localY:Float):Bool {
    if (!vp.readOnly && !vp.simulationActive && vp.orientationCube.updateHover(localX, localY,
      vp.viewportWidth, vp.viewportHeight, vp.camera)) {
      vp.clearHover();
      vp.host.requestFrame();
      return true;
    }
    if (vp.orientationCube.clearHover()) vp.host.requestFrame();
    return false;
  }

  /** Applies camera orbit, fly-look, or pan deltas for active camera navigation modes. */
  public static function handleNavigationMove(vp:EditorPerspectiveViewport, event:UiEvent, deltaX:Float,
      deltaY:Float):Bool {
    if (vp.navigationMode == 1) {
      final pivot = vp.orbitPivot;
      if (pivot == null) vp.camera.orbit(deltaX, deltaY);
      else vp.camera.orbitAround(deltaX, deltaY, pivot[0], pivot[1], pivot[2]);
      vp.host.requestFrame();
      return true;
    }
    if (vp.navigationMode == 8) {
      vp.flyFast = event.modifiers.contains(UiModifier.Shift);
      vp.camera.look(deltaX, deltaY);
      vp.host.requestFrame();
      return true;
    }
    if (vp.navigationMode == 2) {
      vp.camera.pan(deltaX * vp.inspectionLensScale(),
        deltaY * vp.inspectionLensScale(),
        vp.viewportHeight);
      vp.host.requestFrame();
      return true;
    }
    return false;
  }

  /** Handles touchpad orbit/pan, read-only inspection zoom, and cursor-anchored wheel zoom. */
  public static function handleScroll(vp:EditorPerspectiveViewport, event:UiEvent):Void {
    if (vp.navigationPointer == null && touchpadNavigation(vp, event)) return;
    if (vp.readOnly) {
      if (vp.navigationPointer == null) {
        inspectionScroll(vp, event);
      } else {
        event.preventDefault();
        event.stopPropagation();
      }
      return;
    }
    if (vp.navigationPointer != null) {
      event.preventDefault();
      event.stopPropagation();
      return;
    }
    final ray = vp.camera.screenRay(event.localX, event.localY, vp.viewportWidth, vp.viewportHeight);
    final view = vp.pickView(vp.displayPoses());
    final hit = vp.scene.pickHitRayWithView(view, ray);
    final anchor = hit.id != "scene" && Math.isFinite(hit.x) && Math.isFinite(hit.y) && Math.isFinite(hit.z) ? [
      hit.x,
      hit.y,
      hit.z
    ] : vp.camera.cursorAnchor(event.localX,
      event.localY,
      vp.viewportWidth,
      vp.viewportHeight);
    vp.camera.zoomAt(event.deltaY, anchor[0], anchor[1], anchor[2]);
    vp.host.requestFrame();
    event.preventDefault();
    event.stopPropagation();
  }

  static function inspectionScroll(vp:EditorPerspectiveViewport, event:UiEvent):Void {
    if (Math.isFinite(event.deltaY) && event.deltaY != 0) {
      final next = Math.max(0.2, Math.min(8, vp.inspectionZoom * Math.pow(2, event.deltaY * 0.002)));
      if (next != vp.inspectionZoom) {
        vp.setPresentationZoom(next);
        if (vp.onInspectionZoom != null) vp.onInspectionZoom(next);
      }
    }
    event.preventDefault();
    event.stopPropagation();
  }

  /**
   * Two-finger touchpad scrolling navigates like a middle drag: it orbits, or pans with Shift, and Ctrl+scroll zooms
   * like the wheel. A mouse wheel, or a device the platform cannot name, keeps zooming.
   */
  static function touchpadNavigation(vp:EditorPerspectiveViewport, event:UiEvent):Bool {
    if (event.scrollSource() != ScrollSource.Continuous || event.modifiers.contains(UiModifier.Control)) return false;
    // A scroll moves content opposite to the fingers; dragging moves it with them.
    final deltaX = -event.deltaX;
    final deltaY = -event.deltaY;
    if (Math.isFinite(deltaX) && Math.isFinite(deltaY) && (deltaX != 0 || deltaY != 0)) {
      if (event.modifiers.contains(UiModifier.Shift)) {
        vp.camera.pan(deltaX * vp.inspectionLensScale(),
          deltaY * vp.inspectionLensScale(),
          vp.viewportHeight);
      } else {
        final now = haxeon.platform.app.PlatformClock.now();
        // Framing or resetting the view mid-gesture clears the pivot; the next scroll picks one again.
        if (now - vp.touchpadOrbitAt > EditorPerspectiveViewport.TOUCHPAD_GESTURE_PAUSE
          || vp.orbitPivot == null) {
          chooseOrbitPivot(vp, event.localX, event.localY);
        }
        vp.touchpadOrbitAt = now;
        final pivot = vp.orbitPivot;
        if (pivot == null) vp.camera.orbit(deltaX, deltaY);
        else vp.camera.orbitAround(deltaX, deltaY, pivot[0], pivot[1], pivot[2]);
      }
      vp.host.requestFrame();
    }
    event.preventDefault();
    event.stopPropagation();
    return true;
  }

  public static function chooseOrbitPivot(vp:EditorPerspectiveViewport, localX:Float, localY:Float):Void {
    if (vp.readOnly) {
      vp.orbitPivot = [vp.camera.targetX, vp.camera.targetY, vp.camera.targetZ];
      return;
    }
    vp.fitCameraClipRange();
    final ray = vp.camera.screenRay(localX, localY, vp.viewportWidth, vp.viewportHeight);
    final view = vp.pickView(vp.displayPoses());
    final hit = vp.scene.pickHitRayWithView(view, ray);
    if (hit.id != "scene" && Math.isFinite(hit.x) && Math.isFinite(hit.y) && Math.isFinite(hit.z)) {
      vp.orbitPivot = [
        hit.x,
        hit.y,
        hit.z
      ];
    } else if (vp.orbitPivot == null) {
      vp.orbitPivot = [vp.camera.targetX, vp.camera.targetY, vp.camera.targetZ];
    }
  }

  /** Handles visibility toggle, fly-mode Escape, and fly movement key presses. Returns true when consumed. */
  public static function handleNavigationKeyDown(vp:EditorPerspectiveViewport, event:UiEvent):Bool {
    if (visibilityKey(vp, event)) return true;
    if (flying(vp) && event.key == UiKey.Escape) {
      clearFlyKeys(vp);
      event.cancelPointerCapture();
      event.preventDefault();
      event.stopPropagation();
      return true;
    }
    return flyKey(vp, event, true);
  }

  public static function handleNavigationKeyUp(vp:EditorPerspectiveViewport, event:UiEvent):Void {
    if (!visibilityKey(vp, event)) flyKey(vp, event, false);
  }

  public static function handleNavigationKeyRepeat(vp:EditorPerspectiveViewport, event:UiEvent):Void {
    if (!visibilityKey(vp, event)) flyKey(vp, event, true);
  }

  public static function visibilityKey(vp:EditorPerspectiveViewport, event:UiEvent):Bool {
    if (event.key != UiKey.Space || !event.modifiers.isEmpty() || flying(vp)
      || SceneCadAdapter.existing(vp.scene)?.hasActiveSketchEdit() == true) {
      return false;
    }
    event.preventDefault();
    event.stopPropagation();
    if (event.kind == UiEventKind.KeyDown && vp.navigationPointer == null
      && !vp.inputHandlers.blocksParameterDrag(vp.inputHost) && vp.editingEnabled()) {
      final tree = vp.selectionTree;
      if (tree != null) {
        if (tree.selectionKey() != "scene") tree.toggleVisibility(tree.selectionKey());
      } else if (vp.scene.selectedId != "scene") {
        SceneVisibility.toggle(vp.scene,
          vp.scene.selectedId,
          [vp.scene.selectedId],
          false);
      }
      vp.clearHover();
      vp.host.requestFrame();
    }
    return true;
  }
}
