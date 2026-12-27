package app.core.ui;

/**
 * Minimal domain-free 3D viewport contract exposed by `app-core` to document domains.
 * Implemented directly by `app.ui.EditorPerspectiveViewport` without adapter wrappers.
 */
interface ViewportSurface {
  public var parameters:Null<ViewportParameters>;

  public function fitAll():Void;
  public function frameSelected():Void;
  public function frameRegion(x:Float, y:Float, z:Float, extent:Float):Void;
  public function dragging():Bool;
}
