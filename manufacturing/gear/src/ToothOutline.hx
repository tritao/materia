package materia.gear;

import materia.spatial.Vec2;

/** The closed one-pitch polygon shared by the tooth profiles. `side` is the right-hand boundary in
    order: root circle point, root blend to the flank join, flank, tip blend to the tip circle. */
class ToothOutline {
  /** Throws unless a curve parameter is finite and in [0, 1]. */
  public static function checkParameter(t:Float):Void {
    if (!Math.isFinite(t) || t < 0 || t > 1) throw "curve parameter must be in [0, 1]";
  }

  /** The default evaluation window, the whole unrounded flank and face between radii `lo` and `hi`, or the
      spec's own window when it lies within them. */
  public static function evaluationRange(spec:GearSpec, lo:Float, hi:Float):GearEvaluationRange {
    final result = spec.evaluation;
    if (result == null) return GearEvaluationRange(lo, hi, 0, spec.faceWidth);
    if (result.radiusMin < lo || result.radiusMax > hi || result.axialMax
      > spec.faceWidth) {
      throw "evaluation window must lie on the unrounded flank and within the face";
    }
    return result;
  }

  /** Closed polygon of one pitch built from a profile's root blend, flank and tip blend. */
  public static function of(profile:ToothProfile, samples:Int):Array<Vec2> {
    if (samples < 4) throw "profile needs at least four samples per segment";
    final side:Array<Vec2> = [];
    for (i in 0...samples + 1) side.push(profile.rootFillet(1 - i / samples));
    for (i in 1...samples + 1) side.push(profile.flank(i / samples));
    for (i in 1...samples + 1) side.push(profile.tipFillet(i / samples));
    return close(profile.gearSpec(), side, samples);
  }

  /** Region of a point at `radius` on the tooth: flank strictly between the two join radii, root blend up to
      the root join, tip (blend and land) from the tip join on, whatever the gear kind. The join points
      themselves belong to the blends (to 1e-9 mm, so outline points built at a join classify consistently). */
  public static function regionAt(profile:ToothProfile, radius:Float):ToothRegion {
    final sign = profile.gearSpec().sign();
    final rootJoin = profile.rootJoinRadius();
    final along = sign * (radius - rootJoin);
    final span = sign * (profile.tipJoinRadius() - rootJoin);
    return if (along <= 1e-9) Root else if (along >= span - 1e-9) Tip else Flank;
  }

  public static function close(spec:GearSpec, side:Array<Vec2>, samples:Int):Array<Vec2> {
    final result:Array<Vec2> = [];
    final pitchHalf = Math.PI / spec.teeth;
    result.push(Vec2(-spec.rootRadius() * Math.sin(pitchHalf), spec.rootRadius() * Math.cos(pitchHalf)));
    final rootAngle = Math.atan2(side[0].x, side[0].y);
    for (i in 1...samples + 1) {
      final angle = -pitchHalf + (pitchHalf - rootAngle) * i / samples;
      result.push(Vec2(spec.rootRadius() * Math.sin(angle), spec.rootRadius() * Math.cos(angle)));
    }
    var j = 1;
    while (j < side.length) {
      result.push(Vec2(-side[j].x, side[j].y));
      j++;
    }
    final tipAngle = Math.atan2(side[side.length - 1].x, side[side.length - 1].y);
    for (i in 1...samples + 1) {
      final angle = -tipAngle + 2 * tipAngle * i / samples;
      result.push(Vec2(spec.tipRadius() * Math.sin(angle), spec.tipRadius() * Math.cos(angle)));
    }
    j = side.length - 2;
    while (j >= 0) result.push(side[j--]);
    for (i in 1...samples + 1) {
      final angle = rootAngle + (pitchHalf - rootAngle) * i / samples;
      result.push(Vec2(spec.rootRadius() * Math.sin(angle), spec.rootRadius() * Math.cos(angle)));
    }
    // The last-to-first edge follows the root chord across a pitch; repeat/rotate for a full gear.
    result.push(result[0]);
    return result;
  }
}
