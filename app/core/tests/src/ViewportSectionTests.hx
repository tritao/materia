import app.core.editor.viewport.ActiveViewportTool;
import app.core.editor.viewport.ActiveViewportTool.ViewportToolHandle;
import app.core.editor.viewport.ViewportSectionState;

/** A drag in progress, which X-ray must leave alone. */
private class DragTool implements ViewportToolHandle {
  public var ended:Int = 0;

  public function new() {}

  public function id():String return "drag";

  public function isActive():Bool return ended == 0;

  public function deactivate(_commit:Bool):Void ended++;

  public function statusSummary():Null<String> return null;
}

/** The section plane's half-space and the X-ray switch. */
class ViewportSectionTests {
  public static function run(check:(Bool, String) -> Void):Void {
    planes(check);
    xray(check);
  }

  static function close(a:Float, b:Float):Bool return Math.abs(a - b) < 1e-4;

  static function keeps(state:ViewportSectionState, x:Float, y:Float, z:Float):Bool {
    final plane = state.clipPlaneEquation();
    return plane == null || plane.nx * x + plane.ny * y + plane.nz * z + plane.d >= 0.0;
  }

  static function planes(check:(Bool, String) -> Void):Void {
    final state = ViewportSectionState();
    check(state.clipPlaneEquation() == null, "no plane until one is placed");
    check(!state.setOffsetMm(5.0), "nothing to slide");
    check(!state.enableOnPlane([0.0, 0.0, 0.0], [0.0, 0.0, 0.0]), "a zero normal is refused");
    check(state.enableOnPlane([0.0, 0.0, 0.02], [0.0, 0.0, 5.0]), "placed");
    check(close(state.normal[2], 1.0), "the normal is made a unit vector");
    check(keeps(state, 0.0, 0.0, 0.02), "a face on the plane stays");
    check(keeps(state, 0.0, 0.0, 0.01) && !keeps(state, 0.0, 0.0, 0.03), "the side the normal points to is cut");
    check(state.setOffsetMm(-8.0), "slid");
    check(close(state.planePointM().z, 0.012), "8 mm down the normal");
    check(keeps(state, 0.0, 0.0, 0.011) && !keeps(state, 0.0, 0.0, 0.013), "the cut follows the offset");
    final before = state.revision;
    state.flip();
    check(state.revision > before, "a flip repaints");
    check(!keeps(state, 0.0, 0.0, 0.011) && keeps(state, 0.0, 0.0, 0.013), "flipped, the other side is cut");
    check(!state.setOffsetMm(Math.NaN), "a number is needed");
    state.disable();
    check(!state.sectionActive && state.clipPlaneEquation() == null, "off");
  }

  static function xray(check:(Bool, String) -> Void):Void {
    final tools = ActiveViewportTool();
    final drag = DragTool();
    tools.activate(drag);
    final state = ViewportSectionState();
    check(state.toggleXray() && state.xrayEnabled, "X-ray on");
    check(tools.activeId() == "drag" && drag.ended == 0, "the drag carries on");
    check(!state.toggleXray(), "X-ray off");
    check(tools.activeId() == "drag" && drag.ended == 0, "and still carries on");
  }
}
