package materia.toolpath.foam;

struct WireKerfSample {
  public final position:Array<Float>;
  public final velocity:Array<Float>;
  public final normalSpeed:Float;
  public final tilt:Float;
  public final kerf:Float;
  public final powered:Bool;
}

struct WireKerfRange {
  public final minNormalSpeed:Float;
  public final maxNormalSpeed:Float;
  public final minKerf:Float;
  public final maxKerf:Float;
}

/** Shared instantaneous kerf query for planned or simulated motion.
    Guides/velocities are [left XYZ, right XYZ], in metres and m/s.
    Station normal need not be normalized. Power is effective cutting W/m,
    supplied by calibration/plant, not inferred from total supply power.
    This quasi-steady query does not model the duration of a dwell. */
class WireKerf {
  final positions:Array<Float>;
  final velocities:Array<Float>;
  final direction:Array<Float>;
  final length:Float;
  final tilt:Float;

  public function new(positions:Array<Float>, velocities:Array<Float>, stationNormal:Array<Float>) {
    if (positions.length != 6 || velocities.length != 6 || stationNormal.length != 3) {
      throw "Wire kerf needs two XYZ guides, two XYZ velocities and a station normal";
    }
    for (value in positions.concat(velocities).concat(stationNormal)) {
      if (!Math.isFinite(value)) throw "Wire kerf kinematics must be finite";
    }
    this.positions = positions.copy();
    this.velocities = velocities.copy();
    direction = [for (i in 0...3) positions[i + 3] - positions[i]];
    length = norm(direction);
    final normalLength = norm(stationNormal);
    if (!(length > 0) || !Math.isFinite(length) || !(normalLength > 0) || !Math.isFinite(normalLength)) {
      throw "Wire kerf needs distinct guides and a finite nonzero station normal";
    }
    final n = [for (value in stationNormal) value / normalLength];
    final unit = [for (value in direction) value / length];
    final along = Math.abs(unit[0] * n[0] + unit[1] * n[1] + unit[2] * n[2]);
    tilt = Math.atan2(norm(cross(unit, n)), along);
    HotWireMaterial.checkTilt(tilt);
  }

  public function at(fraction:Float, material:HotWireMaterial, powerPerLength:Float,
      wireDiameter:Float):WireKerfSample {
    if (!Math.isFinite(fraction) || fraction < 0 || fraction > 1 || !Math.isFinite(powerPerLength)
      || powerPerLength < 0 || !Math.isFinite(wireDiameter) || wireDiameter <= 0 || wireDiameter > material.maxKerf) {
      throw "Wire kerf needs a guide-span fraction, material, nonnegative cutting power and a covered diameter";
    }
    final point = [for (i in 0...3)(1 - fraction) * positions[i] + fraction * positions[i + 3]];
    final velocity = [for (i in 0...3)(1 - fraction) * velocities[i] + fraction * velocities[i + 3]];
    final normal = norm(cross(velocity, [for (value in direction) value / length]));
    if (!Math.isFinite(normal)) throw "Wire normal cutting speed overflow";
    return WireKerfSample(position: point,
      velocity:,
      normalSpeed: normal,
      tilt:,
      kerf: Math.max(wireDiameter, material.kerf(powerPerLength, normal, tilt)),
      powered: powerPerLength > 0);
  }

  /** At one instant, projected velocity is affine along the wire. Its norm
      has endpoint maxima and an analytic interior minimum. Monotonicity of
      the clamped law then bounds the complete axial interval, including a
      stationary interior point that two endpoint queries would miss. */
  public function range(from:Float, to:Float, material:HotWireMaterial, powerPerLength:Float,
      wireDiameter:Float):WireKerfRange {
    if (from > to) throw "Wire kerf range needs ordered guide-span fractions";
    final a = at(from, material, powerPerLength, wireDiameter);
    final b = at(to, material, powerPerLength, wireDiameter);
    final unit = [for (value in direction) value / length];
    final va = cross(a.velocity, unit);
    final vb = cross(b.velocity, unit);
    final delta = [for (i in 0...3) vb[i] - va[i]];
    final squared = delta[0] * delta[0] + delta[1] * delta[1] + delta[2] * delta[2];
    final t = squared > 0 ? Math.max(0,
      Math.min(1, -(va[0] * delta[0] + va[1] * delta[1] + va[2] * delta[2]) / squared)) : 0;
    var minimum = norm([for (i in 0...3) va[i] + t * delta[i]]);
    var maximum = Math.max(a.normalSpeed, b.normalSpeed);
    if (!Math.isFinite(minimum) || !Math.isFinite(maximum) || !Math.isFinite(squared)) {
      throw "Wire kerf range arithmetic overflow";
    }
    final roundoff = 128 * 2.220446049250313e-16 * Math.max(1e-12, maximum);
    minimum = Math.max(0, Math.min(minimum, maximum) - roundoff);
    maximum += roundoff;
    return WireKerfRange(minNormalSpeed: minimum,
      maxNormalSpeed: maximum,
      minKerf: Math.max(wireDiameter, material.kerf(powerPerLength, maximum, tilt)),
      maxKerf: Math.max(wireDiameter, material.kerf(powerPerLength, minimum, tilt)));
  }

  static function norm(v:Array<Float>):Float return Math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);

  static function cross(a:Array<Float>, b:Array<Float>):Array<Float>
    return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
}
