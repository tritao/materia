package tests;

import nativekit.scene.DepthPrecision;
import nativekit.scene.PerspectiveCamera;
import nativekit.scene.SceneRenderer;

/** Off-screen exploded parts must not consume the visible model's depth precision. */
@:access(app.ui.EditorPerspectiveViewport) class CameraClipRangeTests {
  static var assertions = 0;
  static function precision(height:Float = 600.0, focus:Float = 0.0):DepthPrecision {
    return new DepthPrecision(SceneRenderer.depthBits(), height, () -> focus);
  }
  /** Depth step at `depth` in pixel footprints there. */
  static function stepPixels(camera:PerspectiveCamera, depth:Float, height:Float = 600.0, fov:Float = 0.0):Float {
    return camera.depthStepAt(depth, SceneRenderer.depthBits()) / camera.pixelSizeAt(depth, height, fov);
  }
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function viewportBounds():Void {
    TestEventRuntime.withEvents(events -> viewportBoundsWithEvents(events));
    TestEventRuntime.withEvents(events -> retainedFocusWithEvents(events));
  }

  /** A viewport that keeps its centre pick's view reads the same focus as one configuring it afresh. */
  static function retainedFocusWithEvents(events:haxeon.platform.event.EventPump):Void {
    var scene = new app.ui.EditorScene([]);
    defer scene.dispose();
    scene.createRectangle();
    var id = scene.selectedId;
    scene.setDimensions(id, 1, 1, 1);
    var host = haxeon.ui.host.UiHostContext.detached(TestPaths.hostFonts(), events);
    var viewport = new app.ui.EditorPerspectiveViewport("focus-retained", scene, host);
    defer viewport.dispose();
    var poses:Array<app.simulation.ApplicationSimulation.SimulationPoseVisual> = [], active = false, revision = 0;
    function focus(label:String):Float {
      viewport.updateClipBounds();
      var read = viewport.centreFocusDepth();
      var fresh = new app.ui.EditorPerspectiveViewport("focus-fresh", scene, host);
      defer fresh.dispose();
      fresh.updateViewportSize(800, 600);
      fresh.setSimulationState(active, poses, revision);
      fresh.camera.setAngle(viewport.camera.yaw, viewport.camera.pitch);
      fresh.camera.setTarget(viewport.camera.targetX, viewport.camera.targetY, viewport.camera.targetZ,
        viewport.camera.distance);
      fresh.updateClipBounds();
      check(Math.abs(read - fresh.centreFocusDepth()) < 1e-9, '$label: the retained view reads the current focus');
      return read;
    }
    viewport.updateViewportSize(800, 600);
    viewport.camera.setAngle(0.3, 0.2);
    viewport.camera.frame(0, 0, 0, 4, 3, 2, 4.0 / 3.0);
    var first = focus("first");
    check(first > 0.0, "the box is under the view centre");
    var view = viewport.retainedFocusView;
    for (step in 0...12) {
      viewport.camera.orbit(25, step % 3 - 1);
      focus('orbit $step');
      check(viewport.retainedFocusView == view, "a camera move configures no view");
    }
    viewport.camera.pan(4000, 0, 600);
    check(focus("pan away") == 0.0, "the centre shows background");
    viewport.camera.frame(0, 0, 0, 4, 3, 2, 4.0 / 3.0);
    check(focus("framed again") > 0.0, "the centre shows the box again");
    scene.setVisible(id, false);
    check(focus("hidden") == 0.0, "a hidden box has no focus");
    scene.setVisible(id, true);
    var authored = focus("shown");
    var back = viewport.camera.viewDirection();
    active = true;
    poses = [{id: id, position: [for (value in back) value], rotation: [0, 0, 0, 1]}];
    viewport.setSimulationState(active, poses, ++revision);
    check(focus("posed") < authored - 0.5, "a pose moves the focus");
    poses = [{id: id, position: [for (value in back) -value], rotation: [0, 0, 0, 1]}];
    viewport.setSimulationState(active, poses, ++revision);
    check(focus("posed again") > authored + 0.5, "a later pose moves it again");
  }

  static function viewportBoundsWithEvents(events:haxeon.platform.event.EventPump):Void {
    var scene = new app.ui.EditorScene([]);
    scene.createRectangle();
    var id = scene.selectedId;
    scene.setDimensions(id, 1, 1, 1);
    var host = haxeon.ui.host.UiHostContext.detached(TestPaths.hostFonts(), events);
    var viewport = new app.ui.EditorPerspectiveViewport("clip-bounds-test", scene, host);
    defer {
      viewport.dispose();
      scene.dispose();
    }
    viewport.updateViewportSize(800, 600);
    viewport.camera.setAngle(0.3, 0);
    viewport.camera.frame(0, 0, 0, 4, 3, 2, 4.0 / 3.0);
    viewport.fitCameraClipRange();
    var originalNear = viewport.camera.clipNear, originalFar = viewport.camera.clipFar;
    var back = viewport.camera.viewDirection();
    scene.setPositionXY(id, back[0], back[1]);
    viewport.fitCameraClipRange();
    var movedNear = viewport.camera.clipNear;
    check(movedNear < originalNear - 0.5, "scene edits update displayed clip bounds");
    scene.setVisible(id, false);
    viewport.fitCameraClipRange();
    check(viewport.camera.clipFar > originalFar * 10, "hidden geometry leaves the clip range");
    scene.setVisible(id, true);
    viewport.fitCameraClipRange();
    check(Math.abs(viewport.camera.clipNear - movedNear) < 1e-6, "showing geometry restores its clip bounds");
    viewport.setSimulationState(true, [{id: id, position: [0, 0, 0], rotation: [0, 0, 0, 1]}], 1);
    viewport.fitCameraClipRange();
    check(Math.abs(viewport.camera.clipNear - originalNear) < 1e-6, "runtime poses replace authored clip bounds");
    viewport.setSimulationState(true, [{id: id, position: [for (value in back) value * 2], rotation: [0, 0, 0, 1]}],
      2);
    viewport.fitCameraClipRange();
    check(viewport.camera.clipNear < movedNear - 0.5, "new runtime revisions update clip bounds");
    viewport.setSimulationState(false, [], 3);
    viewport.camera.orbit(30, 20);
    viewport.camera.pan(20, -10, 600);
    viewport.fitCameraClipRange();
    var focus = viewport.centreFocusDepth();
    check(focus > 0.0 && focus < viewport.camera.distance, "the centre ray's surface sets the focus depth");
    var world = scene.info(id).bounds(), expected = new PerspectiveCamera();
    expected.setAngle(viewport.camera.yaw, viewport.camera.pitch);
    expected.setTarget(viewport.camera.targetX, viewport.camera.targetY, viewport.camera.targetZ,
      viewport.camera.distance);
    expected.fitClipRange([[world.minX, world.minY, world.minZ, world.maxX, world.maxY, world.maxZ]],
      precision(600, focus), 4.0 / 3.0);
    check(Math.abs(viewport.camera.clipNear - expected.clipNear) < 1e-6
      && Math.abs(viewport.camera.clipFar - expected.clipFar) < 1e-6,
      "camera motion refits clipping against the current world bounds");
    // A copied view state replays the same camera and lens in another viewport.
    viewport.setPresentationZoom(1.5);
    var copied = app.editor.viewport.ViewportState.ViewportStates
      .decode(app.editor.viewport.ViewportState.ViewportStates.encode(viewport.viewState()));
    check(copied.width == 800 && copied.height == 600 && copied.presentation == null,
      "view state records size, no presentation");
    var replay = new app.ui.EditorPerspectiveViewport("clip-bounds-replay", scene, host);
    {
      defer replay.dispose();
      replay.updateViewportSize(copied.width, copied.height);
      replay.applyViewState(copied);
      check(!replay.viewStatePending(), "without a presentation the camera applies at once");
      check(Math.abs(replay.camera.yaw - viewport.camera.yaw) < 1e-12
        && Math.abs(replay.camera.pitch - viewport.camera.pitch) < 1e-12
        && Math.abs(replay.camera.distance - viewport.camera.distance) < 1e-12
        && Math.abs(replay.camera.targetX - viewport.camera.targetX) < 1e-12
        && replay.presentationZoom() == 1.5, "replayed camera and lens match");
      replay.fitCameraClipRange();
      viewport.fitCameraClipRange();
      check(Math.abs(replay.camera.clipNear - viewport.camera.clipNear) < 1e-12,
        "replayed view fits the same near plane");
    }
    var rejected = false;
    try app.editor.viewport.ViewportState.ViewportStates.decode('{"format":"other"}') catch (_:Exception) rejected =
      true;
    check(rejected, "other formats are rejected");
  }

  /** Depth images invert the GL projection and measure steps in pixel footprints. */
  static function capturedDepth():Void {
    var near = 0.01, far = 10.0, depths = [0.5, 2.0, -1.0, 8.0];
    var window = std.bytes.Bytes.alloc(16);
    for (index in 0...4) {
      var d = depths[index];
      // Window depth of view depth d: ((f + n) d - 2 f n) / ((f - n) d), mapped from NDC.
      var ndc = d < 0.0 ? 1.0 : ((far + near) * d - 2.0 * far * near) / ((far - near) * d);
      window.setFloat(index * 4, d < 0.0 ? 1.0 : (ndc + 1.0) * 0.5);
    }
    var image = new app.editor.viewport.ViewportDepth(2, 2, window, near, far, 50.0, 2.0, 24);
    check(Math.abs(image.viewDepth(0, 0) - 0.5) < 1e-4 && Math.abs(image.viewDepth(1, 0) - 2.0) < 1e-3,
      "view depth inverts the projection");
    check(!image.covered(0, 1) && image.covered(1, 1), "window depth 1 is background");
    var summary = image.summary(0.02);
    check(summary.coveredPixels == 3 && Math.abs(summary.farthestSurface - 8.0) < 0.05, "summary skips background");
    var expected = 2.0 * (far - near) / (far * near) / 16777216.0 / (2.0 * Math.tan(25.0 * Math.PI / 180.0) / 2.0);
    check(Math.abs(summary.focusStepPixels - expected) < expected * 1e-9, "focus step is in pixel footprints");
    check(summary.maxStepPixels > summary.medianStepPixels && summary.pixelsOverLimit == 0,
      "far pixels have the largest steps");
    check(image.summary(0.0).pixelsOverLimit == 3, "every covered pixel counts against a zero limit");
  }
  /** A close-up on a hole rim in an exploded assembly: the exploded frame's box encloses the eye. */
  static function explodedCloseUp():Void {
    var camera = new PerspectiveCamera();
    camera.setAngle(0.6, 0.35);
    // Pivot on a 6 mm hole rim of a bracket exploded 0.4 m off a 2 m frame (metres).
    camera.setTarget(0.4, 0.1, 0.55, 0.08);
    var bracket = [0.37, 0.07, 0.53, 0.43, 0.13, 0.57];
    var frame = [-1.0, -0.4, 0.0, 1.0, 0.4, 0.9];
    var fasteners = [0.2, -0.1, 0.45, 0.6, 0.3, 0.75];
    camera.fitClipRange([bracket, frame, fasteners], precision(), 16.0 / 9.0);
    // The previous distance/10000 fallback gave ~48 um (~0.8 px) steps here; edges lost to faces at hole rims.
    var pixels = stepPixels(camera, camera.distance);
    check(pixels <= DepthPrecision.FOCUS_STEP_PIXELS * 1.001,
      'exploded close-up keeps sub-pixel depth steps (${pixels} px)');
    check(camera.clipNear < camera.distance * 0.01, "exploded close-up keeps geometry well ahead of the pivot");
    var eye = camera.eyePosition(), back = camera.viewDirection(), farthest = 0.0;
    for (corner in 0...8) {
      var depth = 0.0;
      for (axis in 0...3) depth -= (frame[(corner >> axis & 1) * 3 + axis] - eye[axis]) * back[axis];
      farthest = Math.max(farthest, depth);
    }
    check(camera.clipFar >= farthest, "exploded close-up keeps the far side of the frame");
    // A 4K-tall viewport resolves finer pixels and so needs a farther near plane.
    camera.fitClipRange([bracket, frame, fasteners], precision(2160), 16.0 / 9.0);
    check(stepPixels(camera, camera.distance, 2160) <= DepthPrecision.FOCUS_STEP_PIXELS * 1.001,
      "tall viewports keep the same pixel-relative depth step");
    // A pivot left far behind the surface in view must not clip that surface.
    var forward = [for (axis in 0...3) -back[axis]];
    camera.setTarget(eye[0] + forward[0] * 100.0, eye[1] + forward[1] * 100.0, eye[2] + forward[2] * 100.0, 100.0);
    camera.fitClipRange([bracket, frame, fasteners], precision(), 16.0 / 9.0);
    check(camera.clipNear > 0.08, "fixture: a distant pivot alone would clip a surface 8 cm ahead");
    camera.fitClipRange([bracket, frame, fasteners], precision(600, 0.08), 16.0 / 9.0);
    check(camera.clipNear <= 0.04 && stepPixels(camera, 0.08) <= DepthPrecision.FOCUS_STEP_PIXELS * 1.001,
      "the surface in view, not the pivot, sizes the near plane");
  }

  /** The looked-at surface is searched for only when its depth can change the near plane, which stays what it was. */
  static function focusSearch():Void {
    var camera = new PerspectiveCamera(), searches = 0;
    camera.setAngle(0.6, 0.35);
    function near(distance:Float, box:Array<Float>, focus:Float):Float {
      camera.setTarget(0.0, 0.0, 0.0, distance);
      searches = 0;
      camera.fitClipRange([box], new DepthPrecision(SceneRenderer.depthBits(), 600, () -> {
        searches++;
        return focus;
      }), 16.0 / 9.0);
      return camera.clipNear;
    }
    var house = [-4.0, -3.0, 0.0, 4.0, 3.0, 5.0];
    var eager = near(20.0, house, 12.0);
    check(searches == 0, "a model wholly ahead of the camera needs no search");
    check(eager > 1.0 && eager == near(20.0, house, 25.0), "its boxes alone place the near plane");
    var inside = near(2.0, house, 0.5);
    check(searches == 1, "a camera inside a box searches for the surface it looks at");
    check(inside <= 0.25 && inside < near(2.0, house, 4.0), "the surface found sizes the near plane");
  }

  public static function main():Int {
    viewportBounds();
    focusSearch();
    var camera = new PerspectiveCamera();
    for (yaw in [0.0, 0.7, 13.241878906249955]) {
      for (pitch in [-0.8, 0.0, 0.46328857421874864]) {
        camera.setAngle(yaw, pitch);
        camera.setTarget(-0.838, 0.073, 0.176, 0.05);
        var eye = camera.eyePosition(), back = camera.viewDirection(), right = [-Math.sin(yaw), Math.cos(yaw), 0.0];
        function box(depth:Float, side:Float, radius:Float):Array<Float> {
          var center = [for (i in 0...3) eye[i] - back[i] * depth + right[i] * side];
          return [
            center[0] - radius,
            center[1] - radius,
            center[2] - radius,
            center[0] + radius,
            center[1] + radius,
            center[2] + radius
          ];
        }
        var visible = box(20, 0, 0.5), crossing = box(0, 100, 0.5), distant = box(1000, 10000, 0.5);
        for (aspect in [0.5, 1.0, 2.0]) {
          camera.fitClipRange([visible], precision(), aspect);
          var near = camera.clipNear, far = camera.clipFar;
          camera.fitClipRange([visible, crossing, distant, box(-10, 0, 0.5)], precision(), aspect);
          check(Math.abs(camera.clipNear - near) < 1e-9 && Math.abs(camera.clipFar - far) < 1e-9,
            "off-screen/behind-eye boxes preserve the visible depth range");
        }
        camera.fitClipRange([visible], precision());
        var visibleNear = camera.clipNear;
        camera.fitClipRange([visible, crossing], precision());
        check(camera.clipNear < visibleNear * 0.5, "fixture straddles the eye in depth without entering the view");
        check(stepPixels(camera, camera.distance) <= DepthPrecision.FOCUS_STEP_PIXELS * 1.001,
          "boxes straddling the eye keep the focus's depth steps sub-pixel");
        var side = box(10, 8, 0.2);
        camera.fitClipRange([visible, side], precision(), 1);
        var narrowNear = camera.clipNear;
        camera.fitClipRange([visible, side], precision(), 2);
        check(camera.clipNear < narrowNear * 0.75, "wide aspect retains side geometry");
        camera.fitClipRange([visible, side], precision(), 1, 90);
        check(camera.clipNear < narrowNear * 0.75, "inspection lens FOV retains side geometry");
        camera.fitClipRange([visible, box(10, Math.tan(25 * Math.PI / 180) * 10, 1)], precision(), 1);
        check(camera.clipNear < narrowNear * 0.75, "boxes crossing a side plane stay included");
        camera.fitClipRange([visible, box(0, 0, 0.5)], precision(), 1);
        check(camera.clipNear < camera.distance * 0.01,
          "camera inside an on-screen box retains geometry ahead of the pivot");
        camera.fitClipRange([crossing], precision(), 1);
        check(camera.clipNear > 0 && camera.clipFar > camera.clipNear, "fully off-screen scene keeps valid clipping");
      }
    }
    // The saved column-mold camera, its off-screen bed, and two visible former bounds.
    camera.setAngle(13.241878906249955, 0.46328857421874864);
    camera.setTarget(-0.8380172100843716, 0.0726464048317293, 0.1761653914041284, 0.05);
    camera.fitClipRange([
      [-0.266, -0.879, -0.022, 0.266, 0.046, -0.004],
      [-1.0304913847, -0.0899, 0.0271, -0.9506913847, -0.0101, 0.0929],
      [-1.0304913847, -0.0899, 0.1671, -0.9506913847, -0.0101, 0.2329]
    ], precision(),
      1085.0 / 689.0);
    check(camera.clipNear > 0.1 && camera.clipFar < 0.5, "saved mold view keeps its useful depth precision");
    explodedCloseUp();
    capturedDepth();
    println('Camera clip range: $assertions assertions passed');
    return 0;
  }
}
