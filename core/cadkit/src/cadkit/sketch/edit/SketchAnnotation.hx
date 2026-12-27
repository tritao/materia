package cadkit.sketch.edit;

/**
  One constraint as the canvas shows it: a short glyph near what it constrains, or a dimension with its measure
  lines and value. Positions are sketch units; `slot` orders annotations that share an anchor so the painter can
  stack them.
 */
class SketchAnnotation {
  /** The glyph text of a geometric constraint ("H", "=", "//"); empty for a dimension (see `label`). */
  public final glyph:String;
  /** A dimension's value text ("12.5", "45°"); empty for a geometric constraint. */
  public final label:String;
  /** Where the glyph or the dimension's label sits. */
  public final x:Float;
  /** Line segments to draw with a dimension, as x0, y0, x1, y1 groups (extension lines and the measure line). */
  public final lines:Array<Float>;
  /** An arc or other polyline to draw with a dimension, as x, y pairs; empty when none. */
  public final curve:Array<Float>;
  /** Distinguishes annotations sharing an anchor (0, 1, 2 ...). */
  public final slot:Int;

  public function new(public final constraintId:String, public final kind:String, glyph:String, label:String,
      public final dimension:Bool, public final reference:Bool,
      public final inactive:Bool,
      x:Float, public final y:Float, lines:Array<Float>, curve:Array<Float>, slot:Int) {
    this.glyph = glyph;
    this.label = label;
    this.x = x;
    this.lines = lines;
    this.curve = curve;
    this.slot = slot;
  }
}
