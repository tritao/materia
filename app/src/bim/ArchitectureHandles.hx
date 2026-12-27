package app.bim;

import app.ui.EditorScene;
import app.ui.PerspectiveCamera;
import app.ui.ViewportParameters;
import app.workbench.Workbench.WorkbenchContext;
import haxeon.ui.Canvas;
import haxeon.ui.FontCollection;

/** Route a captured gesture to its original owner until release or cancellation. */
class ArchitectureHandles implements ViewportParameters implements std.Disposable {
  final tools:Array<ViewportParameters> = [];
  var owner:Null<ViewportParameters>;

  final state:ArchitectureSession;
  final focus:Null<() -> Void>;
  final region:Null<(Float, Float, Float, Float) -> Void>;

  public function new(state:ArchitectureSession, scene:EditorScene, ?focus:() -> Void,
      ?region:(Float, Float, Float, Float) -> Void) {
    this.state = state;
    this.focus = focus;
    this.region = region;
    if (region != null) state.frameRegion = region;
    if (focus != null) state.frameSelection = focus;
    for (tool in state.workbenches.collectViewportHandles(new WorkbenchContext(Architecture, scene, state)))
      tools.push(tool);
    tools.push(new RoofParameterHandles(state, scene));
  }

  public function key():String return [for (tool in tools) tool.key()].join("|");

  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    for (tool in tools) {
      if (owner == null || owner == tool) tool.paint(canvas, fonts, camera, width, height);
    }
  }

  public function begin(camera:PerspectiveCamera, width:Float, height:Float, x:Float, y:Float):Bool {
    if (owner != null) return false;
    for (tool in tools) {
      if (tool.begin(camera, width, height, x, y)) {
        owner = tool;
        return true;
      }
    }
    return false;
  }

  public function move(dx:Float, dy:Float):Void {
    owner?.move(dx, dy);
  }

  public function finish(commit:Bool):Void {
    final active = owner;
    owner = null;
    active?.finish(commit);
  }

  public function dispose():Void {
    if (state.frameSelection == focus) state.frameSelection = null;
    if (state.frameRegion == region) state.frameRegion = null;
    finish(false);
    for (tool in tools) tool.dispose();
  }
}
