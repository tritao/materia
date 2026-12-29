package materia.cad.sketch.edit;

/** Fields used to construct a `SketchAnnotation`. */
typedef SketchAnnotationData = {
  constraintId:String,
  kind:String,
  glyph:String,
  label:String,
  dimension:Bool,
  reference:Bool,
  inactive:Bool,
  x:Float,
  y:Float,
  lines:Array<Float>,
  curve:Array<Float>,
  slot:Int
}

/**
  One constraint as the canvas shows it: a short glyph near what it constrains, or a dimension with its measure
  lines and value. Positions are sketch units; `slot` orders annotations that share an anchor so the painter can
  stack them.
 */
class SketchAnnotation {
  public final constraintId:String;
  public final kind:String;
  /** The glyph text of a geometric constraint ("H", "=", "//"); empty for a dimension (see `label`). */
  public final glyph:String;
  /** A dimension's value text ("12.5", "45°"); empty for a geometric constraint. */
  public final label:String;
  public final dimension:Bool;
  public final reference:Bool;
  public final inactive:Bool;
  /** Where the glyph or the dimension's label sits. */
  public final x:Float;
  public final y:Float;
  /** Line segments to draw with a dimension, as x0, y0, x1, y1 groups (extension lines and the measure line). */
  public final lines:Array<Float>;
  /** An arc or other polyline to draw with a dimension, as x, y pairs; empty when none. */
  public final curve:Array<Float>;
  /** Distinguishes annotations sharing an anchor (0, 1, 2 ...). */
  public final slot:Int;

  public function new(data:SketchAnnotationData) {
    this.constraintId = data.constraintId;
    this.kind = data.kind;
    this.glyph = data.glyph;
    this.label = data.label;
    this.dimension = data.dimension;
    this.reference = data.reference;
    this.inactive = data.inactive;
    this.x = data.x;
    this.y = data.y;
    this.lines = data.lines;
    this.curve = data.curve;
    this.slot = data.slot;
  }
}
