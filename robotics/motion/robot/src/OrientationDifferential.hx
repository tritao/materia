package materia.motion.robot;
import materia.motion.robot.RedundancySpline.SplineSample;
import materia.spatial.Quat;
import std.collections.ReadonlyArray;

/** Analytic second-order quaternion composition for a moving orientation
 * centre, a spline swing vector, and periodic roll. Angular rates are spatial
 * (expressed in the same reference frame as the centre quaternion). */
class OrientationDifferential {
  public static function refine(centre:Quat,
      omega:Array<Float>,
      alpha:Array<Float>,
      x:SplineSample,
      y:SplineSample,
      roll:SplineSample):OrientationMotion {
    if (centre == null || omega == null || alpha == null || omega.length != 3 || alpha.length != 3 || x == null
      || y == null || roll == null) {
      throw "Orientation derivatives require a centre, angular rates and spline states";
    }
    for (v in omega.concat(alpha)) {
      if (!Math.isFinite(v)) throw "Angular rates must be finite";
    }
    final q = [centre.x, centre.y, centre.z, centre.w];
    final w = [omega[0], omega[1], omega[2], 0.0];
    final a = [
      alpha[0],
      alpha[1],
      alpha[2],
      0.0
    ];
    final dq = product(w, q);
    final ddq = product(a, q);
    final wwq = product(w, dq);
    final base = [for (i in 0...4) ScalarJet(q[i], 0.5 * dq[i], 0.5 * ddq[i] + 0.25 * wwq[i])];
    final sx = ScalarJet.of(x);
    final sy = ScalarJet.of(y);
    final spin = ScalarJet.of(roll).scale(0.5);
    final u = sx.mul(sx).add(sy.mul(sy));
    var factor:ScalarJet;
    var cosine:ScalarJet;
    if (u.value < 1e-4) {
      // Entire power series in squared tilt avoids a polar singularity at zero.
      factor = ScalarJet(0.5).add(u.scale(
        -1.0 / 48)).add(u.mul(u).scale(1.0 / 3840)).add(u.mul(u).mul(u).scale(-1.0 / 645120));
      cosine = ScalarJet(1).add(u.scale(
        -1.0 / 8)).add(u.mul(u).scale(1.0 / 384)).add(u.mul(u).mul(u).scale(-1.0 / 46080));
    } else {
      final radius = u.sqrt();
      factor = radius.scale(0.5).sin().mul(radius.inverse());
      cosine = radius.scale(0.5).cos();
    }
    final swing = [sy.mul(factor).scale(-1), sx.mul(factor), ScalarJet(0), cosine];
    final twist = [ScalarJet(0), ScalarJet(0), spin.sin(), spin.cos()];
    final result = compose(compose(base, swing), twist);
    return motion(result);
  }
  /** Differentiate the minimal rotation aligning tool Z to a fixed cone axis. */
  public static function cone(orientation:Quat,
      omega:ReadonlyArray<Float>, alpha:ReadonlyArray<Float>, axis:Array<Float>):OrientationMotion {
    if (orientation == null || omega == null || alpha == null || omega.length != 3 || alpha.length != 3
      || axis == null || axis.length != 3) {
      throw "Cone centre needs an orientation, angular rates and axis";
    }
    for (v in omega.concat(alpha).concat(axis)) {
      if (!Math.isFinite(v)) throw "Cone centre data must be finite";
    }
    final norm = Math.sqrt(axis[0] * axis[0] + axis[1] * axis[1] + axis[2] * axis[2]);
    if (norm < 1e-12) throw "Cone centre axis must be nonzero";
    final wanted = [for (v in axis) ScalarJet(v / norm)];
    final q = [orientation.x, orientation.y, orientation.z, orientation.w];
    final dq = product([omega[0], omega[1], omega[2], 0.0], q);
    final ddq = product([alpha[0], alpha[1], alpha[2], 0.0], q);
    final wwq = product([omega[0], omega[1], omega[2], 0.0], dq);
    final base = [for (i in 0...4) ScalarJet(q[i], 0.5 * dq[i], 0.5 * ddq[i] + 0.25 * wwq[i])];
    final conjugate = [base[0].scale(-1), base[1].scale(-1), base[2].scale(-1), base[3]];
    final from = compose(compose(base, [ScalarJet(0), ScalarJet(0), ScalarJet(1), ScalarJet(0)]),
      conjugate);
    final dot = from[0].mul(wanted[0]).add(from[1].mul(wanted[1])).add(from[2].mul(wanted[2]));
    if (dot.value < -1 + 1e-10) throw "Cone centre derivatives are undefined at antipodal alignment";
    var turn = [
      from[1].mul(wanted[2]).add(from[2].mul(wanted[1]).scale(-1)),
      from[2].mul(wanted[0]).add(from[0].mul(wanted[2]).scale(-1)),
      from[0].mul(wanted[1]).add(from[1].mul(wanted[0]).scale(-1)),
      dot.add(ScalarJet(1))
    ];
    var square = ScalarJet(0);
    for (c in turn) square = square.add(c.mul(c));
    final inverse = square.sqrt().inverse();
    turn = [for (c in turn) c.mul(inverse)];
    return motion(compose(turn, base));
  }
  static function motion(result:Array<ScalarJet>):OrientationMotion {
    final value = [for (c in result) c.value];
    final first = [for (c in result) c.first];
    final second = [for (c in result) c.second];
    final conjugate = [-value[0], -value[1], -value[2], value[3]];
    final velocity = product(first, conjugate);
    final acceleration = product(second, conjugate);
    for (v in value.concat(first).concat(second)) {
      if (!Math.isFinite(v))
        throw "Orientation derivatives are unrepresentable";
    }
    return OrientationMotion(Quat(value[0], value[1], value[2], value[3]),
      [for (i in 0...3) 2 * velocity[i]],
      [for (i in 0...3) 2 * acceleration[i]]);
  }
  static function product(a:Array<Float>, b:Array<Float>):Array<Float> return [
    a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1],
    a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0],
    a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3],
    a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2]
  ];
  static function compose(a:Array<ScalarJet>, b:Array<ScalarJet>):Array<ScalarJet> return [
    a[3].mul(b[0]).add(a[0].mul(b[3])).add(a[1].mul(b[2])).add(a[2].mul(b[1]).scale(-1)),
    a[3].mul(b[1]).add(a[0].mul(b[2]).scale(-1)).add(a[1].mul(b[3])).add(a[2].mul(b[0])),
    a[3].mul(b[2]).add(a[0].mul(b[1])).add(a[1].mul(b[0]).scale(-1)).add(a[2].mul(b[3])),
    a[3].mul(b[3]).add(a[0].mul(b[0]).scale(-1)).add(a[1].mul(b[1]).scale(-1)).add(a[2].mul(b[2]).scale(-1))
  ];
}
class OrientationMotion {
  public function new(public final rotation:Quat, public final velocity:Array<Float>,
      public final acceleration:Array<Float>) {}
}
private class ScalarJet {
  public function new(public final value:Float, public final first:Float = 0, public final second:Float = 0) {}
  public static function of(s:SplineSample):ScalarJet {
    if (!Math.isFinite(s.value)
      || !Math.isFinite(s.first) || !Math.isFinite(s.second)) {
      throw "Spline states must be finite";
    }
    return ScalarJet(s.value, s.first, s.second);
  }
  public function add(b:ScalarJet):ScalarJet return ScalarJet(value + b.value, first + b.first, second + b.second);
  public function scale(b:Float):ScalarJet return ScalarJet(value * b, first * b, second * b);
  public function mul(b:ScalarJet):ScalarJet return ScalarJet(value * b.value,
    first * b.value + value * b.first,
    second * b.value + 2 * first * b.first + value * b.second);
  public function inverse():ScalarJet return ScalarJet(1 / value,
    -first / (value * value),
    2 * first * first / (value * value * value) - second / (value * value));
  public function sqrt():ScalarJet {
    final r = Math.sqrt(value);
    return ScalarJet(r, first / (2 * r), second / (2 * r) - first * first / (4 * r * r * r));
  }
  public function sin():ScalarJet return ScalarJet(Math.sin(value),
    Math.cos(value) * first,
    Math.cos(value) * second - Math.sin(value) * first * first);
  public function cos():ScalarJet return ScalarJet(Math.cos(value),
    -Math.sin(value) * first,
    -Math.sin(value) * second - Math.cos(value) * first * first);
}
