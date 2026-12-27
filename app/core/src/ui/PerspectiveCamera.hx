package app.core.ui;

/** Compatibility subclass for the reusable SceneKit orbit camera. */
class PerspectiveCamera extends nativekit.scene.PerspectiveCamera {
  public function new() super();

  /** Also ends a transition under way, which would otherwise carry on from the reset view to its own goal. */
  override public function reset():Void {
    stopTransition();
    super.reset();
  }

  /** Leaves the camera where a transition has brought it so far. */
  public function stopTransition():Void duration = 0.0;
}
typedef PerspectiveRay = nativekit.scene.PerspectiveCamera.PerspectiveRay;
typedef PerspectivePlanePoint = nativekit.scene.PerspectiveCamera.PerspectivePlanePoint;
typedef PerspectiveScreenPoint = nativekit.scene.PerspectiveCamera.PerspectiveScreenPoint;
