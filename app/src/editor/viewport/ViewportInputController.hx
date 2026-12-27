package app.editor.viewport;

import app.core.ui.ViewportParameters.InlineNumericEdit;
import app.core.ui.ViewportParameters.PrecisionDrag;
import app.core.ui.ViewportParameters.ViewportDraft;
import app.recipe.FrameAssemblyDrag;
import app.recipe.MatePickTool;
import app.ui.EditorPerspectiveViewport;
import app.ui.EditorPerspectiveViewport.PerspectivePointer;
import app.ui.PerspectiveSceneDrag;
import cadkit.ui.SketchViewportInput;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import nativekit.ffi.NativeKitTypes.ScrollSource;
import simkit.blueprint.ui.BlueprintViewportHandles;

/** Pointer, keyboard, touchpad, picking, hover, and drag interaction for `EditorPerspectiveViewport`. */
class ViewportInputController {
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

  /** Advance held-key motion once per host frame, independently of key repeat. */
  public static function advanceNavigation(vp:EditorPerspectiveViewport, deltaSeconds:Float):Void {
    revalidateHover(vp);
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

  static function flyKey(vp:EditorPerspectiveViewport, event:UiEvent, down:Bool):Bool {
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

  /** Starts picking two faces for a mate: the next clicks on faces go to `tool` until it finishes or is cancelled. */
  public static function beginMatePick(vp:EditorPerspectiveViewport, tool:MatePickTool):Void {
    cancelExtrusionPick(vp);
    vp.matePick = tool;
    vp.matePickRevision++;
    vp.host.requestFrame();
  }

  public static function beginPointPick(vp:EditorPerspectiveViewport, prompt:String,
      escaping pick:(String, Array<Float>) -> Bool, escaping cancelled:() -> Void):Void {
    cancelExtrusionPick(vp);
    vp.matePick = null;
    vp.pointPickPrompt = prompt;
    vp.extrusionPick = pick;
    vp.extrusionPickCancelled = cancelled;
    vp.matePickRevision++;
    vp.host.requestFrame();
  }

  public static function beginExtrusionPick(vp:EditorPerspectiveViewport,
      escaping pick:(String, Array<Float>) -> Bool, escaping cancelled:() -> Void):Void
    beginPointPick(vp, "Pick a profile mounting surface (Esc cancels)", pick, cancelled);

  public static function cancelExtrusionPick(vp:EditorPerspectiveViewport):Void {
    final cancelled = vp.extrusionPickCancelled;
    vp.extrusionPick = null;
    vp.extrusionPickCancelled = null;
    if (cancelled != null) {
      cancelled();
      vp.matePickRevision++;
      vp.host.requestFrame();
    }
  }

  /** Hands a clicked face to the mate tool; it ends once the mate is added. */
  static function pickMateFace(vp:EditorPerspectiveViewport, sceneId:Null<String>, faceIndex:Int):Void {
    final tool = vp.activeMatePick();
    if (tool == null) return;
    tool.pick(sceneId, faceIndex);
    if (tool.finished) vp.matePick = null;
    vp.matePickRevision++;
    vp.host.requestFrame();
  }

  static function finishParameter(vp:EditorPerspectiveViewport, commit:Bool):Void {
    if (vp.parameters != null) vp.parameters.finish(commit && vp.editingEnabled());
    vp.parameterRevision++;
    vp.host.requestFrame();
  }

  public static function commitDrag(vp:EditorPerspectiveViewport):Null<PerspectivePointer> {
    if (vp.navigationMode == EditorPerspectiveViewport.PARAMETER_DRAG) {
      finishParameter(vp, true);
      return releaseNavigation(vp);
    }
    if (vp.sketchGesture) {
      endSketchGesture(vp, true);
      return releaseNavigation(vp);
    }
    if (vp.objectDrag != null) {
      vp.objectDrag.commit();
      vp.objectDrag = null;
    } else if (vp.assemblyDrag != null) {
      vp.assemblyDrag.commit();
      vp.assemblyDrag = null;
      vp.assemblyDragRevision++;
    } else {
      return null;
    }
    return releaseNavigation(vp);
  }

  public static function cancelDrag(vp:EditorPerspectiveViewport):Null<PerspectivePointer> {
    if (vp.navigationMode == EditorPerspectiveViewport.PARAMETER_DRAG) {
      finishParameter(vp, false);
      return releaseNavigation(vp);
    }
    if (vp.extrusionPick != null) {
      cancelExtrusionPick(vp);
      return null;
    }
    if (vp.offsetOriginal != null) {
      vp.finishPresentationOffsetEdit(false);
      return vp.navigationPointer == null ? null : releaseNavigation(vp);
    }
    if (vp.sketchGesture) {
      endSketchGesture(vp, false);
      return releaseNavigation(vp);
    }
    if (vp.activeMatePick() != null && vp.navigationPointer == null) {
      vp.matePick = null;
      vp.matePickRevision++;
      return null;
    }
    if (vp.objectDrag != null) {
      vp.objectDrag.cancel();
      vp.objectDrag = null;
    } else if (vp.assemblyDrag != null) {
      vp.assemblyDrag.cancel();
      vp.assemblyDrag = null;
      vp.assemblyDragRevision++;
    } else {
      return null;
    }
    return releaseNavigation(vp);
  }

  /** Starts an IK drag when the press lands on a joint-driven part; the drag plane faces the camera. */
  static function beginAssemblyDrag(vp:EditorPerspectiveViewport, localX:Float, localY:Float):Bool {
    vp.fitCameraClipRange();
    final ray = vp.camera.screenRay(localX, localY, vp.viewportWidth, vp.viewportHeight);
    final view = vp.pickView(null);
    final hit = vp.scene.pickHitRayWithView(view,
      ray.originX,
      ray.originY,
      ray.originZ,
      ray.directionX,
      ray.directionY,
      ray.directionZ);
    if (hit.id == "scene" || !Math.isFinite(hit.x) || !Math.isFinite(hit.y) || !Math.isFinite(hit.z)) return false;
    final drag = vp.scene.beginAssemblyDrag(hit.id, [hit.x, hit.y, hit.z]);
    if (drag == null) return false;
    final normal = vp.camera.viewDirection();
    vp.assemblyDragPlane = [hit.x, hit.y, hit.z, normal[0], normal[1], normal[2]];
    vp.assemblyDrag = FrameAssemblyDrag(drag);
    vp.assemblyDragRevision++;
    return true;
  }

  static function updateAssemblyDrag(vp:EditorPerspectiveViewport, localX:Float, localY:Float):Void {
    final drag = vp.assemblyDrag;
    if (drag == null) return;
    final ray = vp.camera.screenRay(localX, localY, vp.viewportWidth, vp.viewportHeight);
    final p = vp.assemblyDragPlane;
    final denominator = ray.directionX * p[3] + ray.directionY * p[4] + ray.directionZ * p[5];
    if (Math.abs(denominator) < 1e-9) return;
    final distance = ((p[0]
      - ray.originX) * p[3] + (p[1] - ray.originY) * p[4] + (p[2] - ray.originZ) * p[5]) / denominator;
    if (distance < 0.0) return;
    drag.update(ray.originX + ray.directionX * distance,
      ray.originY + ray.directionY * distance,
      ray.originZ + ray.directionZ * distance);
    vp.assemblyDragRevision++;
    vp.host.requestFrame();
  }

  static function releaseNavigation(vp:EditorPerspectiveViewport):Null<PerspectivePointer> {
    final pointer = vp.navigationPointer;
    final wasOrbiting = orbiting(vp);
    vp.navigationPointer = null;
    vp.navigationMode = 0;
    clearFlyKeys(vp);
    if (wasOrbiting) vp.host.requestFrame();
    return pointer == null ? null : PerspectivePointer(pointer, vp.pointerX, vp.pointerY);
  }

  public static function pick(vp:EditorPerspectiveViewport, localX:Float, localY:Float):String {
    vp.fitCameraClipRange();
    final ray = vp.camera.screenRay(localX, localY, vp.viewportWidth, vp.viewportHeight);
    final view = vp.pickView(vp.displayPoses());
    return vp.scene.pickRayWithView(view,
      ray.originX,
      ray.originY,
      ray.originZ,
      ray.directionX,
      ray.directionY,
      ray.directionZ,
      edgeAngularTolerance(vp, localX, localY));
  }

  public static function updateHover(vp:EditorPerspectiveViewport, localX:Float, localY:Float):Void {
    if (vp.readOnly) return;
    final bpHandles = vp.parameters as? BlueprintViewportHandles;
    if (bpHandles != null) {
      final beforeKey = bpHandles.key();
      _ = bpHandles.hoverAt(vp.camera, vp.viewportWidth, vp.viewportHeight, localX, localY);
      if (bpHandles.key() != beforeKey) vp.host.requestFrame();
    }
    vp.fitCameraClipRange();
    final ray = vp.camera.screenRay(localX, localY, vp.viewportWidth, vp.viewportHeight);
    // A running simulation poses the scene, so hover must test the posed geometry, as picking does.
    final hit = (vp.simulationActive
      || vp.presentation != null) ? vp.scene.hoverHitRayWithView(vp.pickView(vp.displayPoses()),
      ray.originX,
      ray.originY,
      ray.originZ,
      ray.directionX,
      ray.directionY,
      ray.directionZ) : vp.scene.hoverHitRay(ray.originX,
      ray.originY,
      ray.originZ,
      ray.directionX,
      ray.directionY,
      ray.directionZ);
    var next:Null<String> = hit.id;
    var nextFace = hit.faceIndex;
    if (next == "scene") next = null;
    if (next != null && vp.scene.object(next) != null && !vp.scene.isVisible(next)) {
      next = null;
      nextFace = -1;
    }
    if (next == vp.hoveredObjectId && nextFace == vp.hoveredFaceIndex) return;
    vp.hoveredObjectId = next;
    vp.hoveredFaceIndex = next == null ? -1 : nextFace;
    vp.hoverRevision++;
    vp.host.requestFrame();
  }

  /**
   * The scene changed (a part shown or hidden, isolated, moved) while the cursor stood still, so what is under it may
   * have changed too: test it again, or drop a hover on a part that is now hidden. Under a drag the hover stays cleared,
   * and under a running simulation, whose revisions tick every frame, only a hidden part is dropped.
   */
  static function revalidateHover(vp:EditorPerspectiveViewport):Void {
    if (vp.hoverSceneRevision == vp.scene.visualRevision) return;
    vp.hoverSceneRevision = vp.scene.visualRevision;
    // A hover on a part that is now hidden is gone, wherever the cursor is.
    final hovered = vp.hoveredObjectId;
    if (hovered != null
      && vp.scene.object(hovered) != null && !vp.scene.isVisible(hovered)) {
      clearHover(vp);
    }
    if (!vp.cursorInside || vp.readOnly || vp.navigationPointer != null) return;
    if (vp.simulationActive) {
      final activeHover = vp.hoveredObjectId;
      if (activeHover != null && !vp.scene.isVisible(activeHover)) clearHover(vp);
      return;
    }
    updateHover(vp, vp.cursorX, vp.cursorY);
  }

  public static function clearHover(vp:EditorPerspectiveViewport):Void {
    final bpHandles = vp.parameters as? BlueprintViewportHandles;
    if (bpHandles != null) {
      final beforeKey = bpHandles.key();
      bpHandles.clearHover();
      if (bpHandles.key() != beforeKey) vp.host.requestFrame();
    }
    if (vp.hoveredObjectId == null && vp.hoveredFaceIndex < 0) return;
    vp.hoveredObjectId = null;
    vp.hoveredFaceIndex = -1;
    vp.hoverRevision++;
    vp.host.requestFrame();
  }

  static function edgeAngularTolerance(vp:EditorPerspectiveViewport, localX:Float, localY:Float):Float {
    final width = vp.viewportWidth;
    final height = vp.viewportHeight;
    final center = vp.camera.screenRay(localX, localY, width, height);
    final offset = vp.camera.screenRay(localX + 3.0, localY, width, height);
    final dot = center.directionX
      * offset.directionX + center.directionY * offset.directionY + center.directionZ * offset.directionZ;
    return Math.acos(Math.max(-1.0, Math.min(1.0, dot)));
  }

  /** Whether a right click may open the context menu: not while a sketch or a modal pick owns the viewport. */
  static function contextMenuAvailable(vp:EditorPerspectiveViewport):Bool return !vp.readOnly
    && vp.activeMatePick() == null
    && vp.extrusionPick == null && vp.offsetOriginal == null && vp.scene.part?.overlaySketch == null
    && !vp.scene.hasActiveSketchEdit();

  /** Only completed clicks on the same displayed face can open a feature draft. */
  static function clickAt(vp:EditorPerspectiveViewport, x:Float, y:Float, toggle:Bool = false):Void {
    final prior = vp.lastPartClick;
    vp.lastPartClick = null;
    final part = vp.scene.part;
    final before = part?.focusedStep;
    final face = vp.scene.pickedFace?.index;
    final id = selectAt(vp, x, y, toggle);
    if (part == null || !vp.editingEnabled() || id != part.objectId) return;
    final step = part.focusedStep;
    final pick = vp.scene.pickedFace;
    if (step == null || pick == null || part.editingFeature) return;
    final now = std.time.Clock.unixTime();
    if (prior != null && prior.step == step && before == step && prior.face == pick.index && face == pick.index
      && now - prior.time <= SketchViewportInput.DOUBLE_CLICK_SECONDS
      && Math.abs(x - prior.x) <= SketchViewportInput.DOUBLE_CLICK_PIXELS
      && Math.abs(y - prior.y) <= SketchViewportInput.DOUBLE_CLICK_PIXELS) {
      // A step that cannot be edited now reports why.
      part.beginFeature(part.timeline.indexOf(step));
      vp.host.requestFrame();
    } else {
      vp.lastPartClick = {step: step, face: pick.index, x: x, y: y, time: now};
    }
  }

  static function selectAt(vp:EditorPerspectiveViewport, localX:Float, localY:Float, toggle:Bool = false):String {
    var id:String;
    if (!vp.editingEnabled()) {
      vp.fitCameraClipRange();
      final ray = vp.camera.screenRay(localX, localY, vp.viewportWidth, vp.viewportHeight);
      final view = vp.pickView(vp.displayPoses());
      id = vp.scene.selectPickedRayWithView(view, ray.originX, ray.originY, ray.originZ, ray.directionX, ray.directionY,
        ray.directionZ,
        edgeAngularTolerance(vp, localX, localY));
    } else {
      vp.fitCameraClipRange();
      final ray = vp.camera.screenRay(localX, localY, vp.viewportWidth, vp.viewportHeight);
      final view = vp.pickView(null);
      id = vp.scene.selectRayWithView(view,
        ray.originX,
        ray.originY,
        ray.originZ,
        ray.directionX,
        ray.directionY,
        ray.directionZ,
        edgeAngularTolerance(vp, localX, localY), toggle);
    }
    // A tree-only assembly selection already has scene.selectedId == "scene".
    // Clear it explicitly when an empty-space click leaves that object id unchanged.
    final tree = vp.selectionTree;
    if (id == "scene" && tree != null) tree.selectKey("scene");
    return id;
  }

  /** The press, moves and release of a sketch tool gesture come from navigation mode 4; this ends it (`keep`: with a release, otherwise by cancelling). */
  static function endSketchGesture(vp:EditorPerspectiveViewport, keep:Bool):Void {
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
      }
      else {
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

  static function chooseOrbitPivot(vp:EditorPerspectiveViewport, localX:Float, localY:Float):Void {
    if (vp.readOnly) {
      vp.orbitPivot = [vp.camera.targetX, vp.camera.targetY, vp.camera.targetZ];
      return;
    }
    vp.fitCameraClipRange();
    final ray = vp.camera.screenRay(localX, localY, vp.viewportWidth, vp.viewportHeight);
    final view = vp.pickView(vp.displayPoses());
    final hit = vp.scene.pickHitRayWithView(view,
      ray.originX,
      ray.originY,
      ray.originZ,
      ray.directionX,
      ray.directionY,
      ray.directionZ);
    if (hit.id != "scene" && Math.isFinite(hit.x) && Math.isFinite(hit.y) && Math.isFinite(hit.z)) {
      vp.orbitPivot = [
        hit.x,
        hit.y,
        hit.z
      ];
    }
    else if (vp.orbitPivot == null) vp.orbitPivot = [vp.camera.targetX, vp.camera.targetY, vp.camera.targetZ];
  }

  static function precisionDrag(vp:EditorPerspectiveViewport):Null<PrecisionDrag> {
    return vp.navigationMode == EditorPerspectiveViewport.PARAMETER_DRAG ? vp.parameters as? PrecisionDrag : null;
  }

  static function updateDragSnap(vp:EditorPerspectiveViewport, modifiers:UiModifier):Void {
    final tool = precisionDrag(vp);
    if (tool == null) return;
    tool.snapTo(if (modifiers.contains(UiModifier.Alt)) 0 else if (modifiers.contains(UiModifier.Shift)) 0.001
      else if (vp.gridSnapEnabled) vp.gridStep else 0,
      modifiers.contains(UiModifier.Control) && !modifiers.contains(UiModifier.Alt));
  }

  static function parameterKeyDown(vp:EditorPerspectiveViewport, event:UiEvent):Void {
    final inlineEdit = vp.parameters as? InlineNumericEdit;
    if (inlineEdit != null && inlineEdit.isEditingInline() && vp.editingEnabled()) {
      if (event.modifiers.contains(UiModifier.Control) || event.modifiers.contains(UiModifier.Super)) return;
      if (event.key == UiKey.Escape) {
        inlineEdit.cancelInline();
      } else if (event.key == UiKey.Enter || event.key == UiKey.KpEnter) {
        _ = inlineEdit.commitInline();
      } else if (!inlineEdit.typeInlineKey(event.key)) {
        return;
      }
      vp.parameterRevision++;
      vp.host.requestFrame();
      event.preventDefault();
      event.stopPropagation();
      return;
    }
    final tool = precisionDrag(vp);
    if (tool == null || !vp.editingEnabled()) return;
    updateDragSnap(vp, event.modifiers);
    if (event.modifiers.contains(UiModifier.Control) || event.modifiers.contains(UiModifier.Super)) return;
    if (event.key == UiKey.Enter || event.key == UiKey.KpEnter) {
      if (tool.canAccept()) {
        commitDrag(vp);
        event.releasePointer();
      }
    } else if (!tool.typeValue(event.key)) return;
    vp.parameterRevision++;
    vp.host.requestFrame();
    event.preventDefault();
    event.stopPropagation();
  }

  public static function installNavigation(vp:EditorPerspectiveViewport, node:RenderNode):Void {
    node.on(UiEventKind.KeyDown, event -> {
      if (event.key == UiKey.Escape
        && (vp.offsetOriginal != null || vp.navigationMode == EditorPerspectiveViewport.PARAMETER_DRAG)) {
        cancelDrag(vp);
        event.releasePointer();
        event.preventDefault();
        event.stopPropagation();
      } else if (event.key == UiKey.Escape && vp.navigationPointer == null && vp.activeMatePick() == null
        && (vp.parameters as? ViewportDraft)?.cancelDraft() == true) {
        vp.host.requestFrame();
        event.preventDefault();
        event.stopPropagation();
      } else {
        parameterKeyDown(vp, event);
      }
    });
    node.on(UiEventKind.PointerDown, (event:UiEvent) -> {
      if (vp.navigationPointer != null) return;
      if (event.button == 1) {
        if (vp.readOnly) {
          event.preventDefault();
          event.stopPropagation();
          return;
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
        clearHover(vp);
        event.capturePointer();
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      if (event.button != 0 && event.button != 2) return;
      final navigate = event.button == 2 || (event.button == 0 && event.modifiers.contains(UiModifier.Alt));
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
        clearHover(vp);
        event.capturePointer();
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      if (vp.readOnly) {
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      if (event.button == 0 && vp.activeMatePick() == null && vp.editingEnabled() && vp.offsetOriginal == null
        && vp.parameters != null
        && vp.parameters.begin(vp.camera, vp.viewportWidth, vp.viewportHeight, event.localX, event.localY)) {
        vp.navigationPointer = event.pointerId;
        vp.navigationMode = EditorPerspectiveViewport.PARAMETER_DRAG;
        updateDragSnap(vp, event.modifiers);
        vp.pointerStartX = event.x;
        vp.pointerX = event.x;
        vp.pointerStartY = event.y;
        vp.pointerY = event.y;
        vp.parameterRevision++;
        clearHover(vp);
        event.capturePointer();
        event.preventDefault();
        event.stopPropagation();
        vp.host.requestFrame();
        return;
      }
      final handle = vp.offsetHandle(vp.viewportWidth, vp.viewportHeight);
      if (event.button == 0 && vp.offsetOriginal != null && vp.editingEnabled()) {
        if (handle == null || vp.offsetDraft == null) {
          event.preventDefault();
          event.stopPropagation();
          return;
        }
        final dx = event.localX - handle[2], dy = event.localY - handle[3];
        final ax = handle[2] - handle[0], ay = handle[3] - handle[1];
        if (dx * dx + dy * dy <= 144 && ax * ax + ay * ay > 4) {
          vp.offsetDragAxis = [ax, ay];
          vp.offsetDragDistance = vp.offsetDraft.distance;
          vp.navigationPointer = event.pointerId;
          vp.navigationMode = 9;
          vp.pointerStartX = event.x;
          vp.pointerStartY = event.y;
          event.capturePointer();
          event.preventDefault();
          event.stopPropagation();
          return;
        }
        // Blank canvas dismisses this modal preview without starting an engineering drag.
        if (pick(vp, event.localX, event.localY) == "scene") {
          vp.cancelPresentationOffsetEdit();
          final tree = vp.selectionTree;
          if (tree != null) tree.selectKey("scene");
          else vp.scene.select("scene");
          vp.host.requestFrame();
        }
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      updateHover(vp, event.localX, event.localY);
      final slotPick = vp.extrusionPick;
      if (event.button == 0 && slotPick != null && vp.editingEnabled()) {
        vp.fitCameraClipRange();
        final ray = vp.camera.screenRay(event.localX, event.localY, Math.max(1.0, vp.viewportWidth),
          Math.max(1.0, vp.viewportHeight));
        final view = vp.pickView(null);
        final hit = vp.scene.pickHitRayWithView(view, ray.originX, ray.originY, ray.originZ, ray.directionX,
          ray.directionY,
          ray.directionZ);
        if (slotPick(hit.id, [hit.x, hit.y, hit.z])) cancelExtrusionPick(vp);
        vp.host.requestFrame();
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      if (event.button == 0 && vp.activeMatePick() != null) {
        pickMateFace(vp, vp.hoveredObjectId, vp.hoveredFaceIndex);
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      final part = vp.scene.part;
      if (event.button == 0 && vp.editingEnabled() && (part?.overlaySketch != null || vp.scene.hasActiveSketchEdit())) {
        final space = part?.overlaySketch?.space ?? vp.scene.sketchSpace();
        final at = space == null ? null
          : SketchViewportInput.toSketch(space, vp.camera, event.localX, event.localY, vp.viewportWidth,
          vp.viewportHeight);
        if (at == null) return;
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
          return;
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
          return;
        }
      }
      vp.navigationPointer = event.pointerId;
      vp.navigationMode = 7; // Selection without camera movement.
      vp.pressLocalX = event.localX;
      vp.pressLocalY = event.localY;
      vp.pressButton = event.button;
      vp.pressObjectId = event.button == 0 ? pick(vp, event.localX, event.localY) : "scene";
      vp.dragAttempted = false;
      vp.pointerX = event.x;
      vp.pointerY = event.y;
      vp.pointerStartX = event.x;
      vp.pointerStartY = event.y;
      vp.pointerMoved = false;
      event.capturePointer();
      event.preventDefault();
      event.stopPropagation();
    });
    node.on(UiEventKind.PointerMove, (event:UiEvent) -> {
      vp.cursorInside = true;
      vp.cursorX = event.localX;
      vp.cursorY = event.localY;
      if (vp.navigationPointer == null) {
        if (!vp.readOnly && !vp.simulationActive && vp.orientationCube.updateHover(event.localX, event.localY,
          vp.viewportWidth, vp.viewportHeight, vp.camera)) {
          clearHover(vp);
          vp.host.requestFrame();
          return;
        }
        if (vp.orientationCube.clearHover()) vp.host.requestFrame();
        if (vp.scene.hasActiveSketchEdit()) sketchMove(vp, event);
        else updateHover(vp, event.localX, event.localY);
        return;
      }
      if (event.pointerId != vp.navigationPointer) return;
      if (vp.navigationMode == EditorPerspectiveViewport.PARAMETER_DRAG) {
        vp.pointerX = event.x;
        vp.pointerY = event.y;
        final tool = vp.parameters;
        updateDragSnap(vp, event.modifiers);
        if (tool != null && vp.editingEnabled()) {
          tool.move(vp.pointerX - vp.pointerStartX,
            vp.pointerY - vp.pointerStartY);
        }
        vp.parameterRevision++;
        vp.host.requestFrame();
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      if (vp.navigationMode == 9) {
        if (!vp.editingEnabled()) {
          vp.finishPresentationOffsetEdit(false);
          vp.navigationPointer = null;
          vp.navigationMode = 0;
          event.releasePointer();
          return;
        }
        final ax = vp.offsetDragAxis[0], ay = vp.offsetDragAxis[1];
        final distance = vp.offsetDragDistance + ((event.x - vp.pointerStartX)
          * ax + (event.y - vp.pointerStartY) * ay) / (ax * ax + ay * ay) * vp.offsetHandleLength
          / vp.presentationScale;
        vp.previewPresentationOffset(Math.max(0, Math.min(1e9, distance)));
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      final deltaX = event.x - vp.pointerX, deltaY = event.y - vp.pointerY;
      vp.pointerX = event.x;
      vp.pointerY = event.y;
      if (Math.abs(event.x - vp.pointerStartX) >= 3.0 || Math.abs(event.y - vp.pointerStartY) >= 3.0)
        vp.pointerMoved = true;
      if (vp.navigationMode == 7
        && vp.pointerMoved && !vp.dragAttempted && vp.pressButton == 0 && vp.editingEnabled()
        && vp.pressObjectId != "scene") {
        vp.dragAttempted = true;
        selectAt(vp, vp.pressLocalX, vp.pressLocalY);
        vp.objectDrag = PerspectiveSceneDrag.begin(vp.scene,
          vp.camera,
          vp.pressObjectId,
          vp.pressLocalX,
          vp.pressLocalY,
          vp.viewportWidth,
          vp.viewportHeight,
          vp.gridSnapEnabled,
          vp.gridStep);
        if (vp.objectDrag != null) vp.navigationMode = 3;
        else if (beginAssemblyDrag(vp, vp.pressLocalX, vp.pressLocalY)) vp.navigationMode = 5;
      }
      if (vp.navigationMode == 1) {
        final pivot = vp.orbitPivot;
        if (pivot == null) vp.camera.orbit(deltaX, deltaY);
        else vp.camera.orbitAround(deltaX, deltaY, pivot[0], pivot[1], pivot[2]);
      } else if (vp.navigationMode == 8) {
        vp.flyFast = event.modifiers.contains(UiModifier.Shift);
        vp.camera.look(deltaX, deltaY);
      } else if (vp.navigationMode == 2) {
        vp.camera.pan(deltaX * vp.inspectionLensScale(),
          deltaY * vp.inspectionLensScale(),
          vp.viewportHeight);
      }
      else if (vp.objectDrag != null) {
        vp.objectDrag.update(vp.camera, event.localX, event.localY, vp.viewportWidth,
          vp.viewportHeight);
      }
      else if (vp.navigationMode == 5 && vp.assemblyDrag != null) {
        // Joints with detents click to a position unless Alt is held.
        vp.assemblyDrag.setFreeDetents(event.modifiers.contains(UiModifier.Alt));
        updateAssemblyDrag(vp, event.localX, event.localY);
      } else if (vp.navigationMode == 4 && vp.sketchGesture) {
        vp.sketchPointerX = event.localX;
        vp.sketchPointerY = event.localY;
        sketchMove(vp, event);
      } else if (vp.navigationMode == 6 && vp.labelDragId != null) {
        dragLabel(vp, event.localX, event.localY);
      }
      if (vp.navigationMode == 1 || vp.navigationMode == 2 || vp.navigationMode == 8) vp.host.requestFrame();
      // Hover follows the cursor only when nothing is being dragged: under a drag the part being moved is the subject, and
      // whatever slides beneath the cursor must not flicker or cost a pick per move.
      if (vp.navigationMode == 1 || vp.navigationMode == 2 || vp.navigationMode == 3 || vp.navigationMode == 4
        || vp.navigationMode == 5 || vp.navigationMode == 6 || vp.navigationMode == 8 || vp.navigationMode == 9) {
        clearHover(vp);
      }
      else {
        updateHover(vp, event.localX, event.localY);
      }
      event.preventDefault();
      event.stopPropagation();
    });
    node.on(UiEventKind.HoverEnter, (event:UiEvent) -> {
      vp.cursorInside = true;
      vp.cursorX = event.localX;
      vp.cursorY = event.localY;
      if (vp.navigationPointer == null) updateHover(vp, event.localX, event.localY);
    });
    node.on(UiEventKind.HoverLeave, _ -> {
      vp.cursorInside = false;
      if (vp.navigationPointer == null) clearHover(vp);
    });
    final finish = (event:UiEvent) -> {
      if (vp.navigationPointer == null || event.pointerId != vp.navigationPointer) return;
      final wasOrbiting = orbiting(vp);
      final contextClick = event.kind == UiEventKind.PointerUp && flying(vp) && !vp.pointerMoved
        && contextMenuAvailable(vp);
      if (vp.navigationMode == EditorPerspectiveViewport.PARAMETER_DRAG) {
        final tool = vp.parameters;
        final accept = event.kind == UiEventKind.PointerUp && vp.editingEnabled();
        if (accept) updateDragSnap(vp, event.modifiers);
        if (accept && tool != null) tool.move(event.x - vp.pointerStartX, event.y - vp.pointerStartY);
        finishParameter(vp, accept);
      } else if (vp.navigationMode == 9) vp.finishPresentationOffsetEdit(event.kind == UiEventKind.PointerUp);
      else if (vp.navigationMode == 3 && vp.objectDrag != null) {
        if (event.kind == UiEventKind.PointerUp) vp.objectDrag.commit();
        else vp.objectDrag.cancel();
        vp.objectDrag = null;
      } else if (vp.navigationMode == 4 && vp.sketchGesture) {
        vp.sketchPointerX = event.localX;
        vp.sketchPointerY = event.localY;
        endSketchGesture(vp, event.kind == UiEventKind.PointerUp);
      } else if (vp.navigationMode == 6) {
        if (event.kind == UiEventKind.PointerUp && vp.labelDragId != null) dragLabel(vp, event.localX, event.localY);
        else if (vp.labelDragId != null) {
          vp.scene.sketchSetLabelOffset(vp.labelDragId, vp.labelDragOrigin[0],
            vp.labelDragOrigin[1]);
        }
        vp.labelDragId = null;
        vp.labelDragStart = null;
      } else if (vp.navigationMode == 5 && vp.assemblyDrag != null) {
        if (event.kind == UiEventKind.PointerUp) {
          vp.assemblyDrag.setFreeDetents(event.modifiers.contains(UiModifier.Alt));
          updateAssemblyDrag(vp, event.localX, event.localY);
          final activeDrag = vp.assemblyDrag;
          activeDrag?.commit();
        } else {
          vp.assemblyDrag.cancel();
        }
        vp.assemblyDrag = null;
        vp.assemblyDragRevision++;
      } else if (event.kind == UiEventKind.PointerUp
        && vp.navigationMode == 7 && !vp.pointerMoved && vp.pressButton == 0) {
        clickAt(vp, event.localX, event.localY,
          event.modifiers.contains(UiModifier.Control));
      }
      else {
        vp.lastPartClick = null;
      }
      vp.navigationPointer = null;
      vp.navigationMode = 0;
      clearFlyKeys(vp);
      if (wasOrbiting) vp.host.requestFrame();
      if (event.kind == UiEventKind.PointerUp) updateHover(vp, event.localX, event.localY);
      else clearHover(vp);
      event.releasePointer();
      event.preventDefault();
      event.stopPropagation();
      final openMenu = vp.onContextMenu;
      if (contextClick && openMenu != null) {
        // The menu's commands act on the selected object, so the click selects what is under it first. In a part
        // document a pick can feed the feature being edited, so there the selection stays.
        if (vp.scene.part == null) selectAt(vp, event.localX, event.localY);
        openMenu(event.x, event.y);
      }
    };
    node.on(UiEventKind.PointerUp, finish);
    node.on(UiEventKind.PointerCancel, finish);
    node.on(UiEventKind.Scroll, (event:UiEvent) -> {
      if (vp.navigationPointer == null && touchpadNavigation(vp, event)) return;
      if (vp.readOnly) {
        if (vp.navigationPointer == null) {
          inspectionScroll(vp, event);
        }
        else {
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
      final hit = vp.scene.pickHitRayWithView(view,
        ray.originX,
        ray.originY,
        ray.originZ,
        ray.directionX,
        ray.directionY,
        ray.directionZ);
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
    });
    node.on(UiEventKind.KeyUp, (event:UiEvent) -> {
      updateDragSnap(vp, event.modifiers);
      if (!visibilityKey(vp, event)) flyKey(vp, event, false);
    });
    node.on(UiEventKind.KeyRepeat, (event:UiEvent) -> {
      if (precisionDrag(vp) != null && event.key != UiKey.G && event.key != UiKey.P) parameterKeyDown(vp, event);
      else if (!visibilityKey(vp, event)) flyKey(vp, event, true);
    });
    node.on(UiEventKind.Blur, _ -> {
      clearFlyKeys(vp);
    });
    node.on(UiEventKind.FocusLost, _ -> {
      clearFlyKeys(vp);
    });
    node.on(UiEventKind.KeyDown, (event:UiEvent) -> {
      if (event.key == UiKey.Escape && vp.extrusionPick != null) {
        cancelExtrusionPick(vp);
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      if (visibilityKey(vp, event)) return;
      if (flying(vp) && event.key == UiKey.Escape) {
        clearFlyKeys(vp);
        event.cancelPointerCapture();
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      if (flyKey(vp, event, true)) return;
      if (vp.editingEnabled() && vp.scene.hasActiveSketchEdit()) {
        final name = SketchViewportInput.keyName(event.key, event.modifiers);
        if (name != null && vp.scene.sketchInput(name)) {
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
          return;
        }
      }
      if (event.key == UiKey.Escape && vp.activeMatePick() != null && vp.navigationPointer == null) {
        vp.matePick = null;
        vp.matePickRevision++;
        event.preventDefault();
        event.stopPropagation();
        vp.host.requestFrame();
        return;
      }
      if (event.key == UiKey.Escape && vp.assemblyDrag != null) {
        vp.assemblyDrag.cancel();
        vp.assemblyDrag = null;
        vp.assemblyDragRevision++;
        vp.navigationPointer = null;
        vp.navigationMode = 0;
        event.releasePointer();
        event.preventDefault();
        event.stopPropagation();
        vp.host.requestFrame();
        return;
      }
      if (event.key != UiKey.Escape || vp.objectDrag == null) return;
      vp.objectDrag.cancel();
      vp.objectDrag = null;
      vp.navigationPointer = null;
      vp.navigationMode = 0;
      event.releasePointer();
      event.preventDefault();
      event.stopPropagation();
    });
  }

  static function visibilityKey(vp:EditorPerspectiveViewport, event:UiEvent):Bool {
    if (event.key != UiKey.Space || !event.modifiers.isEmpty() || flying(vp) || vp.scene.hasActiveSketchEdit())
      return false;
    event.preventDefault();
    event.stopPropagation();
    if (event.kind == UiEventKind.KeyDown && vp.navigationPointer == null && vp.activeMatePick() == null
      && vp.editingEnabled()) {
      final tree = vp.selectionTree;
      if (tree != null) {
        if (tree.selectionKey() != "scene") tree.toggleVisibility(tree.selectionKey());
      } else if (vp.scene.selectedId != "scene") {
        SceneVisibility.toggle(vp.scene,
          vp.scene.selectedId,
          [vp.scene.selectedId],
          false);
      }
      clearHover(vp);
      vp.host.requestFrame();
    }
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
  static function sketchMove(vp:EditorPerspectiveViewport, event:UiEvent):Void {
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
