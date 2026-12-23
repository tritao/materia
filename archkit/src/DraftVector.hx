package archkit;

/** One gesture in world coordinates. Hold the first dominant axis until Shift is released. */
class DraftVector {
  public var axis(default, null) = "";
  public var x(default, null) = 0.0;
  public var y(default, null) = 0.0;

  public function new() {}

  public function update(dx:Float, dy:Float, shift:Bool):Void {
    if (!shift) axis = "";
    else if (axis == "" && (dx != 0 || dy != 0)) axis = Math.abs(dx) >= Math.abs(dy) ? "X" : "Y";
    x = axis == "Y" ? 0 : dx;
    y = axis == "X" ? 0 : dy;
  }
}
