package app.core.ui;

import app.core.workbench.ExtensionSlots.ExtensionMap;

/**
 * Minimal domain-free 3D viewport contract exposed by `app-core` to document domains.
 * Implemented directly by `app.viewport.EditorPerspectiveViewport` without adapter wrappers.
 */
interface ViewportSurface {
  public final extensions:ExtensionMap;
  public var parameters:Null<ViewportParameters>;

  public function fitAll():Void;
  public function frameSelected():Void;
  public function frameRegion(x:Float, y:Float, z:Float, extent:Float):Void;
  public function dragging():Bool;
}
