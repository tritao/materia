package cadkit.sketch;

/**
  A value with its gradient over a fixed list of variables (forward-mode differentiation). The constraint rows that are long to
  differentiate by hand (an ellipse, later splines) are written once in their natural form with these, and the Jacobian comes out of
  the same code, so it cannot disagree with the residual; `SketchJacobianSmoke` still checks it against finite differences.
 */
class SketchGrad {
  public final v:Float;
  public final g:Array<Float>;

  public function new(v:Float, g:Array<Float>) {
    this.v = v;
    this.g = g;
  }

  /** Variable number `index` of `count`, with value `value`. */
  public static function variable(value:Float, index:Int, count:Int):SketchGrad {
    var g = [for (_ in 0...count) 0.0];
    g[index] = 1;
    return new SketchGrad(value, g);
  }

  public static function constant(value:Float, count:Int):SketchGrad
    return new SketchGrad(value, [for (_ in 0...count) 0.0]);

  public function add(o:SketchGrad):SketchGrad
    return new SketchGrad(v + o.v, [for (i in 0...g.length) g[i] + o.g[i]]);

  public function sub(o:SketchGrad):SketchGrad
    return new SketchGrad(v - o.v, [for (i in 0...g.length) g[i] - o.g[i]]);

  public function mul(o:SketchGrad):SketchGrad
    return new SketchGrad(v * o.v, [for (i in 0...g.length) g[i] * o.v + v * o.g[i]]);

  public function div(o:SketchGrad):SketchGrad
    return new SketchGrad(v / o.v, [for (i in 0...g.length)(g[i] * o.v - v * o.g[i]) / (o.v * o.v)]);

  public function scale(k:Float):SketchGrad
    return new SketchGrad(v * k, [for (i in 0...g.length) g[i] * k]);

  public function neg():SketchGrad
    return scale(-1);

  public function sqrt():SketchGrad {
    var root = Math.sqrt(v);
    var inverse = root > 1e-300 ? 0.5 / root : 0.0;
    return new SketchGrad(root, [for (i in 0...g.length) g[i] * inverse]);
  }

  public function square():SketchGrad
    return mul(this);
}
