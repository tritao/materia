package materia.motion.path;

import materia.spatial.Transform3;

/** Span of a weave within its base primitive and offset along the seam. */
typedef PoseWeaveSpan = {
  from:Float,
  to:Float,
  offset:Float
}

/** Envelope parameters shaping a weave along the seam. */
typedef PoseWeaveEnvelope = {
  total:Float,
  taper:Float,
  phase:Float
}

/** A single smooth span of a weave, measured in the base primitive's seam progress. */
class PoseWeave implements PosePrimitive {
  public final from:Float;
  public final to:Float;
  public final offset:Float;
  public final total:Float;
  public final taper:Float;
  public final phase:Float;

  public function new(public final base:PosePrimitive,
      span:PoseWeaveSpan,
      public final profile:WeaveProfile,
      final frame:WeaveFrame,
      envelope:PoseWeaveEnvelope) {
    if (base == null || profile == null || frame == null || span == null || envelope == null || span.from < 0.0
      || span.to > base.length() || span.to <= span.from) {
      throw "Pose weave needs a positive span inside its base primitive";
    }
    this.from = span.from;
    this.to = span.to;
    this.offset = span.offset;
    this.total = envelope.total;
    this.taper = envelope.taper;
    this.phase = envelope.phase;
  }

  public function length():Float return to - from;
  public function speedLimit():Float return base.speedLimit();
  public function orientationPolicy():OrientationPolicy return base.orientationPolicy();
  public function startWaypoint():PoseWaypoint return waypointAt(0.0);
  public function endWaypoint():PoseWaypoint return waypointAt(length());

  function local(distance:Float):Float {
    if (!Math.isFinite(distance)
      || distance < -1e-12 || distance > length() + 1e-12) {
      throw "Pose-weave distance outside span";
    }
    return Math.max(from, Math.min(to, from + distance));
  }

  function wave(distance:Float, arriving:Bool):WeaveSample {
    final w = profile.at(distance + phase, arriving);
    if (taper <= 0.0) return w;
    final a = ramp(distance);
    final b = ramp(total - distance);
    final value = a.offset * b.offset;
    final first = a.first * b.offset - a.offset * b.first;
    final second = a.second * b.offset - 2.0 * a.first * b.first + a.offset * b.second;
    return WeaveSample(w.offset * value,
      w.first * value + w.offset * first,
      w.second * value + 2.0 * w.first * first + w.offset * second);
  }

  /** Quintic endpoint envelope: zero offset, velocity and acceleration at the seam ends. */
  function ramp(distance:Float):WeaveSample {
    if (distance >= taper) return WeaveSample(1.0, 0.0, 0.0);
    final u = Math.max(0.0, distance / taper);
    return WeaveSample(u * u * u * (10.0 + u * (-15.0 + 6.0 * u)),
      30.0 * u * u * (1.0 - u) * (1.0 - u) / taper,
      60.0 * u * (1.0 - u) * (1.0 - 2.0 * u) / (taper * taper));
  }

  public function waypointAt(distance:Float):PoseWaypoint {
    final at = local(distance);
    final s = offset + at;
    final original = base.waypointAt(at);
    final pose = original.pose;
    final w = wave(s, distance >= length());
    final axis = frame.at(s).axis;
    return PoseWaypoint(Transform3(pose.x + w.offset * axis[0],
      pose.y + w.offset * axis[1],
      pose.z + w.offset * axis[2],
      pose.qx,
      pose.qy,
      pose.qz,
      pose.qw),
      original.positionTolerance,
      original.orientationTolerance);
  }

  public function derivativesAt(distance:Float):PoseDerivatives {
    final at = local(distance);
    final s = offset + at;
    final original = base.derivativesAt(at);
    final direction = frame.at(s);
    final w = wave(s, distance >= length());
    return PoseDerivatives([for (i in 0...3) original.linear[i] + direction.axis[i] * w.first + direction.first[i]
      * w.offset],
      original.angular.copy(),
      [for (i in 0...3) original.linearSecond[i]
      + direction.axis[i] * w.second + 2.0 * direction.first[i] * w.first + direction.second[i] * w.offset],
      original.angularSecond.copy());
  }
}
