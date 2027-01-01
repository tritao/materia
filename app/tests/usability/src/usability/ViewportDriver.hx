package usability;

import app.EditorApp;
import app.viewport.EditorPerspectiveViewport;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.testing.UiTestDriver;
import materia.cad.ui.SceneCadAdapter;

/**
 * 3D perspective viewport helper extracted from `UiDriver`: manages the deterministic camera transition clock
 * (so video recordings glide smoothly regardless of host load) and projects 2D sketch coordinates into window space.
 */
@:access(app.EditorApp) @:access(app.viewport.EditorPerspectiveViewport) class ViewportDriver {
  /** The accessible name of the 3D view. */
  public static inline final MODEL_VIEW = "Scene perspective GPU view";

  final app:EditorApp;
  @:borrowed final ui:UiContext;
  final frame:LayoutFrame;
  final inner:UiTestDriver;
  var cameraClock:Float;
  var boundCameraViewport:Null<EditorPerspectiveViewport> = null;

  public function new(app:EditorApp, @:borrowed ui:UiContext, frame:LayoutFrame, inner:UiTestDriver) {
    this.app = app;
    this.ui = ui;
    this.frame = frame;
    this.inner = inner;
    cameraClock = std.time.Clock.unixTime();
  }

  /** Binds the deterministic camera clock to the active 3D viewport, if any. */
  public function ensureCameraClock():Void {
    final vp = app.perspectiveViewport;
    if (vp == null || vp == boundCameraViewport) return;
    final wall = std.time.Clock.unixTime();
    if (cameraClock < wall) cameraClock = wall;
    boundCameraViewport = vp;
    vp.setCameraClock(() -> cameraClock);
  }

  /** Advances the deterministic 3D camera transition clock by `deltaSeconds` and runs `submitFrame`. */
  public function advanceCameraClock(deltaSeconds:Float, submitFrame:() -> RenderNode):RenderNode {
    ensureCameraClock();
    cameraClock += deltaSeconds;
    return submitFrame();
  }

  /** True while the 3D viewport camera is mid-transition. */
  public function cameraAnimating():Bool {
    ensureCameraClock();
    final viewport = app.perspectiveViewport;
    if (viewport == null) return false;
    final view:EditorPerspectiveViewport = viewport;
    return view.cameraAnimating();
  }

  /** Advances the deterministic camera clock until any active 3D viewport transition finishes and the UI settles. */
  public function settleCamera(submitFrame:() -> RenderNode):Void {
    ensureCameraClock();
    var steps = 0;
    while (cameraAnimating() && steps < 100) {
      advanceCameraClock(0.05, submitFrame);
      steps++;
    }
    if (steps > 0) inner.settle();
  }

  /** Where in the window the open sketch's point is; fails when it is out of sight or under a control. */
  public function sketchPoint(x:Float, y:Float, submitFrame:() -> RenderNode):{x:Float, y:Float} {
    final viewport = app.perspectiveViewport;
    if (viewport == null) throw "The editor has no 3D view: open it with a host";
    final view:EditorPerspectiveViewport = viewport;
    settleCamera(submitFrame);
    final space = SceneCadAdapter.of(app.scene).sketchSpace();
    if (space == null) throw "No sketch is open to click in";
    final node = inner.require(MODEL_VIEW, AccessibilityRole.Image);
    final bounds = node.viewportBounds();
    final world = space.toWorld(x, y);
    final point = view.camera.project(world.x, world.y, world.z, bounds.width, bounds.height);
    if (point == null) throw 'The sketch point $x, $y is behind the view';
    final at = {x: bounds.x + point.x, y: bounds.y + point.y};
    final shown = UiTestDriver.shownBounds(node, frame);
    if (at.x < shown.x || at.y < shown.y || at.x >= shown.x + shown.width || at.y >= shown.y + shown.height)
      throw 'The sketch point $x, $y is outside the 3D view';
    var over:Null<RenderNode> = null;
    for (hit in ui.events.hitTestPath(at.x, at.y)) {
      if (hit.semantics != null) over = hit;
    }
    if (over != node)
      throw 'The sketch point $x, $y is under ' + (over == null ? "nothing" : UiTestDriver.describe(over));
    return at;
  }

  /** Projects a world-space point into window coordinates inside the 3D viewport, or null if behind the camera. */
  public function projectWorld(wx:Float, wy:Float, wz:Float):Null<{x:Float, y:Float}> {
    final viewport = app.perspectiveViewport;
    if (viewport == null) return null;
    final view:EditorPerspectiveViewport = viewport;
    final node = inner.find(MODEL_VIEW, AccessibilityRole.Image);
    if (node == null) return null;
    final bounds = node.viewportBounds();
    final point = view.camera.project(wx, wy, wz, bounds.width, bounds.height);
    return point == null ? null : {x: bounds.x + point.x, y: bounds.y + point.y};
  }
}
