package materia.cad.sketch;

/** 2D line segment endpoints for `SketchEllipse.tangentLine`. */
typedef EllipseTangentLine = {
  ax:Float,
  ay:Float,
  bx:Float,
  by:Float
}

/** Centre, major-axis endpoint, and minor semi-axis of an ellipse. */
typedef EllipseGeometry = {
  cx:Float,
  cy:Float,
  mx:Float,
  my:Float,
  minor:Float
}

/**
  Residuals that involve an ellipse, with their gradients (see `SketchGrad`). An ellipse is its centre C, the end M of its major
  semi-axis and its minor semi-axis b: with d = M − C, a = |d|, u = d/a and v the quarter turn of u, a point q = P − C is on the ellipse
  when (q·u / a)² + (q·v / b)² = 1.
 */
class SketchEllipse {
  /** The gradient variables of `onEllipse`, in order: P.x, P.y, C.x, C.y, M.x, M.y, b. */
  public static inline final ON_VARIABLES:Int = 7;

  /**
    How far point P is from the ellipse, as a length: a · (√((q·u/a)² + (q·v/b)²) − 1), zero on the ellipse, with the gradient over
    P, C, M and b (see `ON_VARIABLES`). (The factor a gives it a length's units, like the other point-on-curve rows.)
   */
  public static function onEllipse(px:Float, py:Float, cx:Float, cy:Float, mx:Float, my:Float, b:Float):SketchGrad {
    final n = ON_VARIABLES;
    final p = [SketchGrad.variable(px, 0, n), SketchGrad.variable(py, 1, n)];
    final c = [SketchGrad.variable(cx, 2, n), SketchGrad.variable(cy, 3, n)];
    final m = [SketchGrad.variable(mx, 4, n), SketchGrad.variable(my, 5, n)];
    final minor = SketchGrad.variable(b, 6, n);
    final dx = m[0].sub(c[0]);
    final dy = m[1].sub(c[1]);
    final a = dx.square().add(dy.square()).sqrt();
    final qx = p[0].sub(c[0]);
    final qy = p[1].sub(c[1]);
    // q·u = q·d / a, and q·v = (qy·dx − qx·dy) / a for v = (−dy, dx) / a.
    final along = qx.mul(dx).add(qy.mul(dy)).div(a);
    final across = qy.mul(dx).sub(qx.mul(dy)).div(a);
    final x = along.div(a);
    final y = across.div(minor);
    return x.square().add(y.square()).sqrt().sub(SketchGrad.constant(1, n)).mul(a);
  }

  /** The gradient variables of `tangentLine`: A.x, A.y, B.x, B.y (the line), C.x, C.y, M.x, M.y, b. */
  public static inline final TANGENT_VARIABLES:Int = 9;

  /**
    How far the line A–B is from touching the ellipse: the signed distance of the centre from the line, minus `side` times the ellipse's
    half-width across the line (its support function √((a n·u)² + (b n·v)²) for the line's unit normal n). Zero when the line is tangent,
    on the side the centre lies on when `side` was chosen.
   */
  public static function tangentLine(line:EllipseTangentLine, ellipse:EllipseGeometry, side:Float):SketchGrad {
    final n = TANGENT_VARIABLES;
    final a = [SketchGrad.variable(line.ax, 0, n), SketchGrad.variable(line.ay, 1, n)];
    final b = [SketchGrad.variable(line.bx, 2, n), SketchGrad.variable(line.by, 3, n)];
    final c = [SketchGrad.variable(ellipse.cx, 4, n), SketchGrad.variable(ellipse.cy, 5, n)];
    final m = [SketchGrad.variable(ellipse.mx, 6, n), SketchGrad.variable(ellipse.my, 7, n)];
    final bb = SketchGrad.variable(ellipse.minor, 8, n);
    final tx = b[0].sub(a[0]);
    final ty = b[1].sub(a[1]);
    final length = tx.square().add(ty.square()).sqrt();
    // The centre's signed distance: (C − A) × t / |t|, as the circle rows have it.
    final signed = c[0].sub(a[0]).mul(ty).sub(c[1].sub(a[1]).mul(tx)).div(length);
    // The ellipse's axes: d = M − C is a·u, and v = (−dy, dx) / a. The line's unit normal is n = (−ty, tx) / |t|.
    final dx = m[0].sub(c[0]);
    final dy = m[1].sub(c[1]);
    final major = dx.square().add(dy.square()).sqrt();
    final nx = ty.neg().div(length);
    final ny = tx.div(length);
    final alongD = nx.mul(dx).add(ny.mul(dy)); // n·d = a (n·u)
    final nv = nx.mul(dy.neg()).add(ny.mul(dx)).div(major); // n·v
    final half = alongD.square().add(bb.mul(nv).square()).sqrt();
    return signed.sub(half.scale(side));
  }
}
