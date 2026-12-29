package materia.cad.sketch.edit;

/** What the active tool wants drawn over the sketch: ghost lines, a selection box, a hint. Sketch coordinates. */
class SketchPreview {
  /** Line segments as x0, y0, x1, y1 groups. */
  public var pattern:Null<PatternPreview> = null;
  public final lines:Array<Float> = [];
  /** A selection box as left, bottom, right, top, and whether it selects by crossing; null when none. */
  public var box:Null<Array<Float>> = null;
  public var crossing:Bool = false;
  public var hint:String = "";
  /** Circles as cx, cy, r groups. */
  public final circles:Array<Float> = [];
  /** Arcs as cx, cy, r, start angle, sweep (signed, radians) groups. */
  public final arcs:Array<Float> = [];
  /** Ellipses as cx, cy, semi-axis along the direction, semi-axis across it, direction (radians) groups. */
  public final ellipses:Array<Float> = [];
  /** Dashed guide lines as x0, y0, x1, y1 groups (alignment). */
  public final guides:Array<Float> = [];
  /** Where the cursor lands after snapping, and why; null when no tool is drawing. */
  public var snap:Null<SketchSnap> = null;

  public function new() {}

  public function line(x0:Float, y0:Float, x1:Float, y1:Float):Void {
    lines.push(x0);
    lines.push(y0);
    lines.push(x1);
    lines.push(y1);
  }
}
