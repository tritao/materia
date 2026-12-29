package materia.gear;

import materia.spatial.Vec2;

/** One double-circular-arc tooth centred on +Y, right flank at positive X (external gear).
    The flat construction of `DoubleCircularArc` is wrapped onto the pitch circle: flat point (x, y) with y
    from the pitch line goes to radius `Rp + y`, polar angle `x / Rp`, so arc length on the pitch circle is
    exact and the angular pitch is 2 pi / Z. Wrapping is a diffeomorphism, so tangencies survive.
    Blends (assumed, the paper gives none): the tip blend is a circular arc of radius `tipFilletRadius`,
    internally tangent to the convex arc and the addendum line; the root blend is a circular arc of radius
    `cutterTipRadius` (the "root fillet radius" for this form), internally tangent to the concave arc and the
    dedendum line. It is not a generated trochoid; the rack that would cut it is recovered by `ConjugateRack`. */
class DoubleArcProfile implements ToothProfile {
  final f:DoubleCircularArc;
  final rp:Float;
  // Root blend: centre, start angle (join on arc 2), sweep to the dedendum line; join and floor points.
  final rcx:Float;
  final rcy:Float;
  final rho:Float;
  final rStart:Float;
  final rSweep:Float;
  final rootJoinY:Float;
  // Tip blend.
  final tcx:Float;
  final tcy:Float;
  final tau:Float;
  final tStart:Float;
  final tSweep:Float;
  final tipJoinY:Float;
  final tipXJoin:Float;

  public function new(final spec:GearSpec, form:DoubleCircularArc) {
    f = form;
    rp = spec.pitchRadius();
    // Root blend, circle tangent to the dedendum line (centre y = -hf + rho) and inside circle 2.
    rho = spec.cutterTipRadius;
    rcy = -f.hf + rho;
    final q = (f.r2 - rho) * (f.r2 - rho) - (rcy - f.o2y) * (rcy - f.o2y);
    if (q < 0)
      throw 'double-circular-arc cutterTipRadius ($rho): the root fillet does not fit inside the concave arc (r2 = ${f.r2}, e2 = ${f.e2}, hf = ${f.hf})';
    rcx = f.o2x - Math.sqrt(q);
    final ux = (rcx - f.o2x) / (f.r2 - rho);
    final uy = (rcy - f.o2y) / (f.r2 - rho);
    final jx = f.o2x + f.r2 * ux;
    final jy = f.o2y + f.r2 * uy;
    // Join must lie between D and C on arc 2.
    final theta = Math.atan2(f.o2y - jy, f.o2x - jx);
    if (theta < f.delta - 1e-12)
      throw 'double-circular-arc cutterTipRadius ($rho): the root fillet is tangent to the concave arc above C; use a smaller radius';
    if (rcx >= f.referenceModule * Math.PI / 2)
      throw 'double-circular-arc cutterTipRadius ($rho): the root fillet reaches the middle of the tooth space; use a smaller radius';
    rootJoinY = jy;
    rStart = Math.atan2(uy, ux);
    var sw = -Math.PI / 2 - rStart;
    while (sw < 0) sw += 2 * Math.PI;
    rSweep = sw;
    // Tip blend, circle tangent to the addendum line (centre y = ha - tau) and inside circle 1.
    tau = spec.tipFilletRadius;
    if (tau > 0) {
      tcy = f.ha - tau;
      final p = (f.r1 - tau) * (f.r1 - tau) - (tcy - f.o1y) * (tcy - f.o1y);
      if (p < 0)
        throw 'double-circular-arc tipFilletRadius ($tau): the tip fillet does not fit inside the convex arc (r1 = ${f.r1}, e1 = ${f.e1}, ha = ${f.ha})';
      tcx = f.o1x + Math.sqrt(p);
      final vx = (tcx - f.o1x) / (f.r1 - tau);
      final vy = (tcy - f.o1y) / (f.r1 - tau);
      tipJoinY = f.o1y + f.r1 * vy;
      tipXJoin = f.o1x + f.r1 * vx;
      tStart = Math.atan2(vy, vx);
      tSweep = Math.PI / 2 - tStart;
      if (tStart < f.delta - 1e-12)
        throw 'double-circular-arc tipFilletRadius ($tau): the tip fillet is tangent to the convex arc below B; use a smaller radius';
      if (tcx <= 0)
        throw 'double-circular-arc tipFilletRadius ($tau): tip rounding leaves a pointed or overlapping tooth; use a smaller radius';
    } else {
      tcx = f.ax;
      tcy = f.ha;
      tStart = 0;
      tSweep = 0;
      tipJoinY = f.ha;
      tipXJoin = f.ax;
    }
    evaluationRange();
  }

  function wrap(x:Float, y:Float):Vec2 {
    final r = rp + y;
    final a = x / rp;
    return Vec2(r * Math.sin(a), r * Math.cos(a));
  }

  /** Derivative of the wrapped point for flat derivative (dx, dy) at flat point (x, y). */
  function wrapD(x:Float, y:Float, dx:Float, dy:Float):Vec2 {
    final r = rp + y;
    final a = x / rp;
    final k = r / rp * dx;
    return Vec2(k * Math.cos(a) + dy * Math.sin(a), -k * Math.sin(a) + dy * Math.cos(a));
  }

  public function gearSpec():GearSpec return spec;
  public function rootJoinRadius():Float return rp + rootJoinY;
  public function tipJoinRadius():Float return rp + tipJoinY;

  function yAtRadius(radius:Float):Float {
    final lo = rootJoinRadius();
    final hi = tipJoinRadius();
    if (!Math.isFinite(radius) || radius < lo - 1e-12
      || radius > hi + 1e-12) {
      throw "radius is outside the active double-arc flank";
    }
    return Math.min(tipJoinY, Math.max(rootJoinY, radius - rp));
  }

  public function flankAtRadius(radius:Float):Vec2 {
    final y = yAtRadius(radius);
    return wrap(f.xAt(y), y);
  }

  public function flank(t:Float):Vec2 {
    ToothOutline.checkParameter(t);
    return flankAtRadius(rootJoinRadius() + t * (tipJoinRadius() - rootJoinRadius()));
  }

  /** Derivative w.r.t. radius, towards increasing radius. */
  public function flankDerivative(t:Float):Vec2 {
    ToothOutline.checkParameter(t);
    final y = rootJoinY + t * (tipJoinY - rootJoinY);
    return wrapD(f.xAt(y), y, f.dxdyAt(y), 1);
  }

  /** t=0: join on the concave arc; t=1: dedendum circle, both tangent. */
  public function rootFillet(t:Float):Vec2 {
    ToothOutline.checkParameter(t);
    final a = rStart + t * rSweep;
    return wrap(rcx + rho * Math.cos(a), rcy + rho * Math.sin(a));
  }

  public function rootDerivative(t:Float):Vec2 {
    ToothOutline.checkParameter(t);
    final a = rStart + t * rSweep;
    return wrapD(rcx + rho * Math.cos(a), rcy + rho * Math.sin(a), -rho * rSweep * Math.sin(a),
      rho * rSweep * Math.cos(a));
  }

  /** t=0: join on the convex arc; t=1: addendum circle, both tangent. */
  public function tipFillet(t:Float):Vec2 {
    ToothOutline.checkParameter(t);
    if (tau <= 0) return wrap(f.ax, f.ha);
    final a = tStart + t * tSweep;
    return wrap(tcx + tau * Math.cos(a), tcy + tau * Math.sin(a));
  }

  public function tipDerivative(t:Float):Vec2 {
    ToothOutline.checkParameter(t);
    if (tau <= 0) return Vec2(0, 0);
    final a = tStart + t * tSweep;
    return wrapD(tcx + tau * Math.cos(a), tcy + tau * Math.sin(a), -tau * tSweep * Math.sin(a),
      tau * tSweep * Math.cos(a));
  }

  public function regionAt(radius:Float):ToothRegion return ToothOutline.regionAt(this, radius);

  public function evaluationRange():GearEvaluationRange return ToothOutline.evaluationRange(spec, rootJoinRadius(),
    tipJoinRadius());

  public function outline(samples:Int):Array<Vec2> return ToothOutline.of(this, samples);

  public function halfAngleAt(radius:Float):Float {
    final y = yAtRadius(radius);
    return f.xAt(y) / rp;
  }

  /** Length along the flank (flat frame, mm) from the root join. */
  public function profileCoordinate(radius:Float):Float {
    final y = yAtRadius(radius);
    return f.lengthAt(y) - f.lengthAt(rootJoinY);
  }

  public function radiusAtCoordinate(u:Float):Float return rp + f.heightAtLength(u + f.lengthAt(rootJoinY));

  /** Radius times the cosine between the flank normal and the tangential direction. */
  public function normalLever(radius:Float):Float {
    final y = yAtRadius(radius);
    final x = f.xAt(y);
    final a = x / rp;
    final r = rp + y;
    final d = wrapD(x, y, f.dxdyAt(y), 1);
    final len = d.norm();
    // unit normal (d.y, -d.x)/len dotted with the tangential direction (cos a, -sin a)
    return r * Math.abs((d.y * Math.cos(a) + d.x * Math.sin(a)) / len);
  }
}
