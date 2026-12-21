package cadkit.sketch;

/**
	A curve as the native geometry takes it, by coordinates alone (no points, no constraints): so a tool can ask about a curve that is not
	in the sketch yet, such as a line carried past its end or a circle that an arc lies on. Lengths in the sketch's unit, angles in radians.
*/
class SketchCurveSpec {
  /** What the answers call it. */
  public final id:String;
  /** 1 line, 2 circle, 3 arc, 4 ellipse, 5 elliptic arc, 6 spline, 7 conic (as in `SketchGeometry`). */
  public final kind:Int;
  public final a:Float;
  public final b:Float;
  public final c:Float;
  public final d:Float;
  public final e:Float;
  /** Elliptic arcs: the start and end eccentric angles. */
  public final f:Float;
  public final g:Float;
  /** Splines: the control points as x, y pairs, and the degree (in `a`... unused for others). */
  public final poles:Array<Float>;
  public final degree:Int;
  public final clockwise:Bool;
  public final construction:Bool;

  private function new(id:String, kind:Int, a:Float, b:Float, c:Float, d:Float, e:Float, clockwise:Bool,
      construction:Bool,
      f:Float = 0, g:Float = 0, ?poles:Array<Float>, degree:Int = 0) {
    this.id = id;
    this.kind = kind;
    this.a = a;
    this.b = b;
    this.c = c;
    this.d = d;
    this.e = e;
    this.f = f;
    this.g = g;
    this.poles = poles == null ? [] : poles;
    this.degree = degree;
    this.clockwise = clockwise;
    this.construction = construction;
  }

  public static function line(id:String, x0:Float, y0:Float, x1:Float, y1:Float,
      construction:Bool = false):SketchCurveSpec
    return new SketchCurveSpec(id, 1, x0, y0, x1, y1, 0, false, construction);

  public static function circle(id:String, cx:Float, cy:Float, radius:Float, construction:Bool = false):SketchCurveSpec
    return new SketchCurveSpec(id, 2, cx, cy, radius, 0, 0, false, construction);

  public static function arc(id:String, cx:Float, cy:Float, radius:Float, startAngle:Float, endAngle:Float,
      clockwise:Bool = false,
      construction:Bool = false):SketchCurveSpec
    return new SketchCurveSpec(id, 3, cx, cy, radius, startAngle, endAngle, clockwise, construction);

  /**
		An ellipse about (cx, cy) with semi-axis `along` in the direction `rotation` (radians from +x) and `across` the semi-axis at a quarter turn
		from it; either may be the longer.
	*/
  public static function ellipse(id:String, cx:Float, cy:Float, along:Float, across:Float, rotation:Float,
      construction:Bool = false):SketchCurveSpec
    return new SketchCurveSpec(id, 4, cx, cy, along, across, rotation, false, construction);

  /** The part of that ellipse from eccentric angle `from` to `to` (the point at angle t is (along cos t, across sin t) in the ellipse's frame). */
  public static function ellipseArc(id:String, cx:Float, cy:Float, along:Float, across:Float, rotation:Float,
      from:Float, to:Float, clockwise:Bool = false,
      construction:Bool = false):SketchCurveSpec
    return new SketchCurveSpec(id, 5, cx, cy, along, across, rotation, clockwise, construction, from, to);

  /** A clamped uniform B-spline of `degree` on the control points `poles` (x, y pairs): the curve of a spline entity. */
  public static function spline(id:String, poles:Array<Float>, degree:Int, construction:Bool = false):SketchCurveSpec
    return new SketchCurveSpec(id, 6, 0, 0, 0, 0, 0, false, construction, 0, 0, poles.copy(), degree);

  /** The conic arc from (sx, sy) to (ex, ey) with apex (px, py) and weight `weight` (see `SketchConic`). */
  public static function conic(id:String, sx:Float, sy:Float, px:Float, py:Float, ex:Float, ey:Float, weight:Float,
      construction:Bool = false):SketchCurveSpec
    return new SketchCurveSpec(id, 7, sx, sy, px, py, ex, false, construction, ey, weight);

  /** The whole circle or ellipse an arc, circle, ellipse or elliptic arc lies on. */
  public function carrier():SketchCurveSpec
    return kind == 1 || kind == 4 || kind == 6
      || kind == 7 ? this : (kind == 5 ? ellipse(id, a, b, c, d, e, construction) : circle(id, a, b, c, construction));
}
