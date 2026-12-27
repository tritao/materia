package app.editor.viewport;

import app.core.ui.PerspectiveCamera;
import app.editor.viewport.ViewportOrientationCube.OrientationTarget;
import app.editor.viewport.ViewportState.ViewportPresentationState;
import app.editor.viewport.ViewportState.ViewportStates;
import app.ui.EditorPerspectiveViewport;
import app.ui.EditorScene.EditorSceneObject;
import cadkit.ui.CadFeatureEditing.SheetCameraTiltTracker;
import materia.assembly.AssemblyRecord.AssemblyVector;
import materia.presentation.AssemblyPresentation.SectionPlane;
import nativekit.scene.DepthPrecision;
import nativekit.scene.SceneRenderer;
import nativekit.scene.SceneView;
import nativekit.scene.Transform;
import projectkit.presentation.PresentationEvaluator.PresentationCursor;
import std.time.Clock;

/**
 * Camera framing, clip-range / focus-depth calculation, sheet-tilt animation,
 * sketch-plane view alignment, section clipping, and view-state persistence for `EditorPerspectiveViewport`.
 */
class ViewportCameraController implements std.Disposable {
  static inline final CAMERA_TRANSITION_SECONDS = 0.35;
  /** A view closer than this to a sheet's normal (the cosine of 20 degrees) hardly shows its thin side faces. */
  static inline final FACING_SHEET = 0.94;

  final sheetTiltTracker = SheetCameraTiltTracker();
  var savedSketchCamera:Null<Array<Float>> = null;
  final clipBoundsScratch:Array<Array<Float>> = [];
  final clipBounds:Array<Array<Float>> = [];
  var clipBoundsRevision:String = "";
  var focusDepthKey:String = "";
  var focusDepth:Float = 0.0;
  final simulationTransforms:Map<String, Transform> = Map();
  final simulationTransformScratch:Array<Transform> = [];
  var simulationTransformCount:Int = 0;

  public function new() {}

  /** Steps a camera transition; call once per frame before the view is built. True while it is still moving. */
  public function advanceCamera(vp:EditorPerspectiveViewport):Bool {
    var moving = vp.camera.advance(Clock.unixTime());
    if (tiltToNewSheet(vp)) moving = true;
    if (moving) vp.host.requestFrame();
    return moving;
  }

  /**
   * Drawing a sheet's outline leaves the view looking straight at it, which hides the side faces a flange starts from.
   * A new sheet base seen that way turns the view to an angle, once. Any other view is the user's own and stays.
   */
  function tiltToNewSheet(vp:EditorPerspectiveViewport):Bool {
    final item = vp.scene.object(vp.scene.selectedId);
    final normal = sheetTiltTracker.pendingNormal(vp.scene, vp.camera.animating(),
      item == null || vp.presentation != null || vp.simulationActive);
    if (normal == null || item == null) return false;
    final backward = vp.camera.viewDirection();
    if (Math.abs(backward[0] * normal.x + backward[1] * normal.y + backward[2] * normal.z) < FACING_SHEET) return false;
    final start = vp.camera.state();
    tiltCamera(vp.camera, backward);
    final bounds = vp.displayBounds(item);
    vp.orbitPivot = null;
    vp.camera.frame((bounds[0] + bounds[3]) / 2, (bounds[1] + bounds[4]) / 2, (bounds[2] + bounds[5]) / 2,
      bounds[3] - bounds[0], bounds[4] - bounds[1], bounds[5] - bounds[2], vp.aspect());
    final goal = vp.camera.state();
    vp.camera.restore(start);
    vp.camera.transitionTo(goal, CAMERA_TRANSITION_SECONDS, Clock.unixTime());
    return true;
  }

  /**
   * Turns a camera looking along a plane's normal to a three-quarter view of it, `backward` being the direction from
   * its focus to its eye. The eye moves to the right, and up; one looking straight down or up has no such way, and
   * moves towards the bottom of the picture. From straight above with X to the right this is the reset view's angle.
   */
  static function tiltCamera(camera:PerspectiveCamera, backward:Array<Float>):Void {
    final rightX = -Math.sin(camera.yaw);
    final rightY = Math.cos(camera.yaw);
    // The top of the picture, which is backward x right.
    final upX = -backward[2] * rightY;
    final upY = backward[2] * rightX;
    final upZ = backward[0] * rightY - backward[1] * rightX;
    final across = 0.48;
    final along = Math.abs(backward[2]) > 0.7 ? -0.7 : 0.5;
    final away = 0.54;
    camera.lookAlong(-(backward[0] * away + rightX * across + upX * along),
      -(backward[1] * away + rightY * across + upY * along), -(backward[2] * away + upZ * along));
  }

  public function inspectObject(vp:EditorPerspectiveViewport, id:String):Void {
    vp.preparePresentationFrame();
    final item = vp.scene.object(id);
    if (item == null) throw "No displayed part for this axis";
    final bounds = vp.displayBounds(item);
    final x = (bounds[0] + bounds[3]) / 2;
    final y = (bounds[1] + bounds[4]) / 2;
    final z = (bounds[2] + bounds[5]) / 2;
    final normal = vp.camera.viewDirection();
    vp.camera.frame(x,
      y,
      z,
      Math.max(0.08, bounds[3] - bounds[0]),
      Math.max(0.08, bounds[4] - bounds[1]),
      Math.max(0.08, bounds[5] - bounds[2]),
      vp.aspect());
    final onEdit = vp.onSectionEdit;
    if (onEdit == null) throw "Section authoring requires a project document";
    onEdit(sourceSections(vp, [{
      occurrence: null,
      point: AssemblyVector(x / vp.presentationScale, y / vp.presentationScale, z / vp.presentationScale),
      normal: AssemblyVector(-normal[0], -normal[1], -normal[2])
    }]));
    vp.host.requestFrame();
  }

  /** Store authored planes in assembly coordinates, not the view's display frame. */
  public function sourceSections(vp:EditorPerspectiveViewport, planes:Array<SectionPlane>):Array<SectionPlane> {
    final controller = vp.presentation;
    final frame = vp.presentationFrame();
    return controller == null || frame == null ? planes
      : ViewportPresentation.sourceSections(controller, frame, planes);
  }

  public function flipSection(vp:EditorPerspectiveViewport):Void {
    final frame = vp.presentationFrame();
    final onEdit = vp.onSectionEdit;
    if (frame == null || onEdit == null) return;
    onEdit(sourceSections(vp, [for (plane in frame.sections) {
      occurrence: null,
      point: plane.point,
      normal: AssemblyVector(-plane.normal.x, -plane.normal.y, -plane.normal.z)
    }]));
  }

  /** Active GPU clip plane for the current viewport state (sketch Slice takes precedence over section clip). */
  public function activeClipPlane(vp:EditorPerspectiveViewport):Null<ViewportClipPlane> {
    if (vp.isSliced()) {
      final space = vp.scene.sketchSpace();
      if (space == null) return null;
      final normal = space.worldNormal();
      final origin = space.toWorld(0, 0);
      final eye = vp.camera.eyePosition();
      return ViewportClipPlane.keepingBehindCamera({x: origin.x, y: origin.y, z: origin.z},
        {x: normal.x, y: normal.y, z: normal.z}, {x: eye[0], y: eye[1], z: eye[2]}, 1e-4);
    }
    if (vp.sectionClip.active) {
      return vp.sectionClip.clipPlane(vp.camera.targetX, vp.camera.targetY, vp.camera.targetZ);
    }
    return null;
  }

  public function applyPresentation(vp:EditorPerspectiveViewport, view:SceneView):Void {
    final frame = vp.presentationResult;
    if (frame != null) ViewportPresentation.apply(view, vp.scene, frame, vp.readOnly);
  }

  public function sectionView(vp:EditorPerspectiveViewport, view:SceneView):SceneView {
    applyPresentation(vp, view);
    final frame = vp.presentationResult;
    if (frame != null) {
      for (plane in frame.sections) {
        final n = plane.normal;
        final p = plane.point;
        view.addClipPlane(n.x, n.y, n.z, -vp.presentationScale * (n.x * p.x + n.y * p.y + n.z * p.z));
      }
    }
    activeClipPlane(vp)?.apply(view);
    return view;
  }

  public function frameSelected(vp:EditorPerspectiveViewport):Void {
    vp.orbitPivot = null;
    final ids = vp.selectionTree == null ? [vp.scene.selectedId] : vp.selectionTree.selectedObjects();
    var bounds:Null<Array<Float>> = null;
    for (id in ids) {
      final item = vp.scene.object(id);
      if (item == null) continue;
      bounds = ViewportFraming.union(bounds, vp.displayBounds(item));
    }
    if (bounds != null) {
      vp.camera.frame((bounds[0] + bounds[3]) / 2,
        (bounds[1] + bounds[4]) / 2,
        (bounds[2] + bounds[5]) / 2,
        bounds[3] - bounds[0],
        bounds[4] - bounds[1],
        bounds[5] - bounds[2],
        vp.aspect());
      vp.host.requestFrame();
      return;
    }
    fitAll(vp);
  }

  public function fitAll(vp:EditorPerspectiveViewport):Void {
    vp.orbitPivot = null;
    final items = vp.scene.items();
    if (items.length == 0) {
      resetView(vp);
      return;
    }
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;
    for (item in items) {
      if (!vp.scene.isVisible(item.id) || vp.presentationHidden(item.id)) continue;
      final bounds = vp.displayBounds(item);
      minX = Math.min(minX, bounds[0]);
      minY = Math.min(minY, bounds[1]);
      minZ = Math.min(minZ, bounds[2]);
      maxX = Math.max(maxX, bounds[3]);
      maxY = Math.max(maxY, bounds[4]);
      maxZ = Math.max(maxZ, bounds[5]);
    }
    if (!minX.isFinite()) {
      resetView(vp);
      return;
    }
    vp.camera.frame((minX + maxX) / 2,
      (minY + maxY) / 2,
      (minZ + maxZ) / 2,
      maxX - minX,
      maxY - minY,
      maxZ - minZ,
      vp.aspect());
    vp.host.requestFrame();
  }

  public function resetView(vp:EditorPerspectiveViewport):Void {
    if (vp.presentation != null) {
      vp.resetPresentation();
      return;
    }
    vp.orbitPivot = null;
    vp.camera.reset();
    vp.host.requestFrame();
  }

  public function setViewAngle(vp:EditorPerspectiveViewport, yaw:Float, pitch:Float):Void {
    vp.orbitPivot = null;
    vp.camera.setAngle(yaw, pitch);
    vp.host.requestFrame();
  }

  /** Smoothly rotates the camera to `(yaw, pitch)`, preserving focus target and zoom distance. */
  public function transitionViewAngle(vp:EditorPerspectiveViewport, yaw:Float, pitch:Float):Void {
    vp.orbitPivot = null;
    final start = vp.camera.state();
    vp.camera.setAngle(yaw, pitch);
    final goal = vp.camera.state();
    vp.camera.restore(start);
    vp.camera.transitionTo(goal, CAMERA_TRANSITION_SECONDS, Clock.unixTime());
    vp.host.requestFrame();
  }

  /** Applies a clicked ViewCube target with a smooth camera glide. */
  public function applyOrientationTarget(vp:EditorPerspectiveViewport, target:OrientationTarget):Void {
    if (target.isReset) resetView(vp);
    else transitionViewAngle(vp, target.yaw, target.pitch);
  }

  /**
   * Saves the current 3D camera state and turns smoothly to face the active sketch plane.
   * Call `leaveSketchView()` when sketching ends to glide back to the saved 3D angle.
   */
  public function enterSketchView(vp:EditorPerspectiveViewport, fit:Bool = false):Bool {
    if (savedSketchCamera == null) savedSketchCamera = vp.camera.state();
    return lookAtSketch(vp, fit);
  }

  /** Smoothly restores the camera angle saved before entering sketch mode. */
  public function leaveSketchView(vp:EditorPerspectiveViewport):Bool {
    final saved = savedSketchCamera;
    savedSketchCamera = null;
    if (saved == null) return false;
    vp.camera.transitionTo(saved, CAMERA_TRANSITION_SECONDS, Clock.unixTime());
    vp.host.requestFrame();
    return true;
  }

  /**
   * Turns the view to face the sketch plane (looking along its negative normal), keeping what the view is centred on in the plane and the
   * zoom. False outside sketch edit.
   */
  public function lookAtSketch(vp:EditorPerspectiveViewport, fit:Bool = false):Bool {
    final space = vp.scene.sketchSpace();
    if (space == null) return false;
    ViewportFraming.focusOnSketch(vp.camera, space);
    final start = vp.camera.state();
    ViewportFraming.faceSketch(vp.camera, space);
    if (fit) ViewportFraming.frameSketch(vp.camera, space, vp.scene.sketchOverlay(0.5), vp.aspect());
    // The view glides there from where it was.
    final goal = vp.camera.state();
    vp.camera.restore(start);
    vp.camera.transitionTo(goal, CAMERA_TRANSITION_SECONDS, Clock.unixTime());
    vp.sketchDragRevision++;
    vp.host.requestFrame();
    return true;
  }

  /** World bounds change with the displayed scene, not with the camera. */
  public function updateClipBounds(vp:EditorPerspectiveViewport):Void {
    final revision = vp.editPoseRevision + ":" + vp.scene.visualRevision + ":" + vp.runtimeRevision + ":"
      + vp.simulationActive + ":" + vp.presentationRevision;
    if (clipBoundsRevision == revision) return;
    clipBounds.truncate(0);
    for (item in vp.scene.items()) {
      if (!SceneVisibility.shown(item.visible, item.hiddenBy) || vp.presentationHidden(item.id)) continue;
      if (vp.simulationActive || vp.presentation != null) {
        final index = clipBounds.length;
        if (index == clipBoundsScratch.length) clipBoundsScratch.push([0.0, 0.0, 0.0, 0.0, 0.0, 0.0]);
        final pose = vp.presentation == null
          ? vp.simulationPoseById.get(item.id) : vp.presentationPoseById.get(item.id);
        final position = pose == null ? [item.x, item.y, item.z] : pose.position;
        final rotation = pose == null ? (item.rotation ?? [0.0, 0.0, 0.0, 1.0]) : pose.rotation;
        final bounds = clipBoundsScratch[index];
        ViewportFraming.poseBounds(item, position, rotation, bounds);
        clipBounds.push(bounds);
      } else {
        final world = vp.scene.info(item.id).bounds();
        if (world.valid) clipBounds.push([world.minX, world.minY, world.minZ, world.maxX, world.maxY, world.maxZ]);
      }
    }
    clipBoundsRevision = revision;
  }

  public function fitCameraClipRange(vp:EditorPerspectiveViewport):Void {
    updateClipBounds(vp);
    final extra = vp.visiblePreview()?.previewBounds();
    if (extra != null) clipBounds.push(extra);
    defer if (extra != null) clipBounds.pop();
    final fovOverride = vp.readOnly
      ? Math.max(5, Math.min(110, nativekit.scene.PerspectiveCamera.FOV_Y * vp.inspectionZoom)) : 0.0;
    vp.camera.fitClipRange(clipBounds,
      DepthPrecision(SceneRenderer.depthBits(), vp.viewportHeight, () -> centreFocusDepth(vp)),
      vp.aspect(),
      fovOverride);
  }

  /**
   * View depth of the surface under the view centre, or zero when the centre
   * shows background. Reused until the camera or displayed scene moves.
   */
  public function centreFocusDepth(vp:EditorPerspectiveViewport):Float {
    final key = clipBoundsRevision + ":" + vp.camera.revision;
    if (key == focusDepthKey) return focusDepth;
    focusDepthKey = key;
    focusDepth = 0.0;
    final eye = vp.camera.eyePosition();
    final back = vp.camera.viewDirection();
    // The pick frustum-culls with its projection's near and far planes. Those must not
    // come from the fitted clip range this depth sizes: a camera moved close to a part
    // would then cull that part behind the previous, farther near plane.
    final view = vp.prepareFocusView(vp.camera.viewProjection(vp.aspect(), vp.camera.distance * 1e-6,
      vp.camera.distance * 1e6));
    final hit = vp.scene.surfaceHitRayWithView(view, eye[0], eye[1], eye[2], -back[0], -back[1], -back[2]);
    if (hit != null) {
      focusDepth = Math.max(0.0,
        -((hit[0] - eye[0]) * back[0] + (hit[1] - eye[1]) * back[1] + (hit[2] - eye[2]) * back[2]));
    }
    return focusDepth;
  }

  /** This viewport's camera, size, lens and presentation cursor; the host adds what is open. */
  public function viewState(vp:EditorPerspectiveViewport):ViewportState {
    final controller = vp.presentation;
    var recorded:Null<ViewportPresentationState> = null;
    if (controller != null) {
      final cursor = controller.cursor;
      recorded = {
        view: cursor.view,
        explode: cursor.explode,
        procedure: cursor.procedure,
        step: cursor.step,
        progress: cursor.progress
      };
    }
    return {
      format: ViewportStates.FORMAT,
      target: [vp.camera.targetX, vp.camera.targetY, vp.camera.targetZ],
      yaw: vp.camera.yaw,
      pitch: vp.camera.pitch,
      distance: vp.camera.distance,
      width: vp.viewportWidth,
      height: vp.viewportHeight,
      inspectionZoom: vp.inspectionZoom,
      presentation: recorded
    };
  }

  /**
   * Restores a recorded presentation cursor now and the camera once the
   * presentation has framed that view, so its own framing cannot override it.
   */
  public function applyViewState(vp:EditorPerspectiveViewport, state:ViewportState):Void {
    final recorded = state.presentation;
    if (recorded != null) {
      final controller = vp.presentation;
      if (controller == null) throw "The viewport state records a presentation, but none is open";
      if (!controller.restoreCursor(PresentationCursor(recorded.view, recorded.explode, recorded.procedure,
        recorded.step, recorded.progress))) {
        throw 'The open presentation has no view ${recorded.view} at that step';
      }
      vp.presentationCameraDirty = true;
      vp.presentationTarget = null;
      vp.clearHover();
    }
    vp.inspectionZoom = state.inspectionZoom;
    vp.lightingRevision++;
    vp.pendingViewState = state;
    if (vp.presentation == null) applyPendingViewCamera(vp);
    vp.host.requestFrame();
  }

  public function applyPendingViewCamera(vp:EditorPerspectiveViewport):Void {
    final state = vp.pendingViewState;
    if (state == null) return;
    if (vp.presentation != null && (vp.presentationResult == null || vp.presentationCameraDirty)) return;
    vp.camera.setAngle(state.yaw, state.pitch);
    vp.camera.setTarget(state.target[0], state.target[1], state.target[2], state.distance);
    vp.orbitPivot = null;
    vp.pendingViewState = null;
  }

  public function clearTransformCache():Void {
    simulationTransforms.clear();
    simulationTransformCount = 0;
  }

  public function displayTransform(vp:EditorPerspectiveViewport, item:EditorSceneObject):Transform {
    final preview = vp.editPoses;
    if (preview != null && !vp.simulationActive && vp.presentation == null) {
      final pose = preview.find(value -> value.id == item.id);
      if (pose != null) return ViewportFraming.poseTransform(pose.position, pose.rotation);
    }
    if (vp.simulationActive || vp.presentation != null) {
      final cached = simulationTransforms.get(item.id);
      if (cached != null) return cached;
      final pose = vp.presentation == null ? vp.simulationPoseById.get(item.id) : vp.presentationPoseById.get(item.id);
      if (pose != null) {
        if (simulationTransformCount == simulationTransformScratch.length) {
          simulationTransformScratch.push(Transform.identity());
        }
        final transform = ViewportFraming.poseTransform(pose.position,
          pose.rotation,
          simulationTransformScratch[simulationTransformCount++]);
        simulationTransforms.set(item.id, transform);
        return transform;
      }
    }
    return ViewportFraming.poseTransform([item.x, item.y, item.z],
      item.rotation ?? [0, 0, 0, 1]);
  }

  public function dispose():Void {
    clipBounds.truncate(0);
    clipBoundsRevision = "";
    clearTransformCache();
  }
}
