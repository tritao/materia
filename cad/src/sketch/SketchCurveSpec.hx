package materia.cad.sketch;

import materia.cad.sketch.SketchConic.ConicControl;

/** Optional orientation and construction flags for `SketchCurveSpec` factories. */
typedef SketchCurveFlags = {
  ?clockwise:Bool,
  ?construction:Bool
}

/** Centre, semi-axes, rotation, and eccentric angle span for `SketchCurveSpec.ellipseArc`. */
typedef EllipseArcSpec = {
  cx:Float,
  cy:Float,
  along:Float,
  across:Float,
  rotation:Float,
  from:Float,
  to:Float,
  ?clockwise:Bool,
  ?construction:Bool
}

private typedef SketchCurveSpecData = {
  id:String,
  kind:Int,
  ?a:Float,
  ?b:Float,
  ?c:Float,
  ?d:Float,
  ?e:Float,
  ?clockwise:Bool,
  ?construction:Bool,
  ?f:Float,
  ?g:Float,
  ?poles:Array<Float>,
  ?degree:Int
}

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
  public final clockwise:Bool;
  public final construction:Bool;
  /** Elliptic arcs: the start and end eccentric angles. */
  public final f:Float;
  public final g:Float;
  /** Splines: the control points as x, y pairs, and the degree (in `a`... unused for others). */
  public final poles:Array<Float>;
  public final degree:Int;

  private function new(data:SketchCurveSpecData) {
    this.id = data.id;
    this.kind = data.kind;
    this.a = data.a ?? 0.0;
    this.b = data.b ?? 0.0;
    this.c = data.c ?? 0.0;
    this.d = data.d ?? 0.0;
    this.e = data.e ?? 0.0;
    this.clockwise = data.clockwise ?? false;
    this.construction = data.construction ?? false;
    this.f = data.f ?? 0.0;
    this.g = data.g ?? 0.0;
    this.poles = data.poles ?? [];
    this.degree = data.degree ?? 0;
  }

  public static function line(id:String, x0:Float, y0:Float, x1:Float, y1:Float,
      construction:Bool = false):SketchCurveSpec
    return SketchCurveSpec({id: id, kind: 1, a: x0, b: y0, c: x1, d: y1, construction: construction});

  public static function circle(id:String, cx:Float, cy:Float, radius:Float, construction:Bool = false):SketchCurveSpec
    return SketchCurveSpec({id: id, kind: 2, a: cx, b: cy, c: radius, construction: construction});

  public static function arc(id:String, cx:Float, cy:Float, radius:Float, startAngle:Float, endAngle:Float,
      ?flags:SketchCurveFlags):SketchCurveSpec
    return SketchCurveSpec({
      id: id,
      kind: 3,
      a: cx,
      b: cy,
      c: radius,
      d: startAngle,
      e: endAngle,
      clockwise: flags?.clockwise ?? false,
      construction: flags?.construction ?? false
    });

  /**
    An ellipse about (cx, cy) with semi-axis `along` in the direction `rotation` (radians from +x) and `across` the semi-axis at a quarter turn
    from it; either may be the longer.
   */
  public static function ellipse(id:String, cx:Float, cy:Float, along:Float, across:Float, rotation:Float,
      construction:Bool = false):SketchCurveSpec
    return SketchCurveSpec({
      id: id,
      kind: 4,
      a: cx,
      b: cy,
      c: along,
      d: across,
      e: rotation,
      construction: construction
    });

  /** The part of that ellipse from eccentric angle `spec.from` to `spec.to` (the point at angle t is (along cos t, across sin t) in the ellipse's frame). */
  public static function ellipseArc(id:String, spec:EllipseArcSpec):SketchCurveSpec
    return SketchCurveSpec({
      id: id,
      kind: 5,
      a: spec.cx,
      b: spec.cy,
      c: spec.along,
      d: spec.across,
      e: spec.rotation,
      clockwise: spec.clockwise ?? false,
      construction: spec.construction ?? false,
      f: spec.from,
      g: spec.to
    });

  /** A clamped uniform B-spline of `degree` on the control points `poles` (x, y pairs): the curve of a spline entity. */
  public static function spline(id:String, poles:Array<Float>, degree:Int, construction:Bool = false):SketchCurveSpec
    return SketchCurveSpec({id: id, kind: 6, construction: construction, poles: poles.copy(), degree: degree});

  /** The conic arc from (sx, sy) to (ex, ey) with apex (px, py) and weight `weight` (see `SketchConic`). */
  public static function conic(id:String, control:ConicControl, weight:Float,
      construction:Bool = false):SketchCurveSpec
    return SketchCurveSpec({
      id: id,
      kind: 7,
      a: control.sx,
      b: control.sy,
      c: control.px,
      d: control.py,
      e: control.ex,
      construction: construction,
      f: control.ey,
      g: weight
    });

  /** The whole circle or ellipse an arc, circle, ellipse or elliptic arc lies on. */
  public function carrier():SketchCurveSpec
    return if (kind == 1 || kind == 4 || kind == 6
      || kind == 7) this else if (kind == 5) ellipse(id, a, b, c, d, e, construction) else circle(id, a, b, c,
      construction);
}
