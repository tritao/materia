package processkit.perception;

import sensorkit.LaserCalibration;
import sensorkit.LaserProfile;
import spatialkit.Transform3;
import spatialkit.Vec3;

private struct ProfileLine {
  public final u:Float;
  public final v:Float;
  public final offset:Float;
  public final residual:Float;
}

private struct FaceTrace {
  public final line:ProfileLine;
  public final points:Array<ProfilePoint>;
  public final start:Int;
  public final end:Int;
}

private struct ProfilePoint {
  public final u:Float;
  public final v:Float;
}

/** Acceptance limits for measured two-face correspondence, in metres and radians. */
class LaserSeamLimits {
  public final minFaceSamples:Int;
  public final maxResidualMeters:Float;
  public final maxNormalAngle:Float;
  public final maxCorrectionMeters:Float;
  public final ambiguityMeters:Float;
  public final maxFaceExtrapolationMeters:Float;
  public final maxIntersectionUncertaintyMeters:Null<Float>;

  public function new(minFaceSamples:Int = 6, maxResidualMeters:Float = 0.00015, maxNormalAngle:Float = 0.12,
      maxCorrectionMeters:Float = 0.005, ambiguityMeters:Float = 0.0005, maxFaceExtrapolationMeters:Float = 0.003,
      ?maxIntersectionUncertaintyMeters:Float) {
    if (minFaceSamples < 3 || !Math.isFinite(maxResidualMeters) || maxResidualMeters <= 0
      || !Math.isFinite(maxNormalAngle) || maxNormalAngle <= 0 || maxNormalAngle >= Math.PI / 4
      || !Math.isFinite(maxCorrectionMeters) || maxCorrectionMeters <= 0 || !Math.isFinite(ambiguityMeters)
      || ambiguityMeters <= 0 || !Math.isFinite(maxFaceExtrapolationMeters) || maxFaceExtrapolationMeters <= 0
      || (maxIntersectionUncertaintyMeters != null && (!Math.isFinite(maxIntersectionUncertaintyMeters)
      || maxIntersectionUncertaintyMeters <= 0))) {
      throw "Invalid laser seam limits";
    }
    this.minFaceSamples = minFaceSamples;
    this.maxResidualMeters = maxResidualMeters;
    this.maxNormalAngle = maxNormalAngle;
    this.maxCorrectionMeters = maxCorrectionMeters;
    this.ambiguityMeters = ambiguityMeters;
    this.maxFaceExtrapolationMeters = maxFaceExtrapolationMeters;
    this.maxIntersectionUncertaintyMeters = maxIntersectionUncertaintyMeters;
  }

  /** Stationary ignition/crater pools can exceed the travelling cross-section.
   * Bound their hidden-root footprint by an explicit area ratio; both original
   * faces and the same root-fit quality remain required. */
  public static function forFillet(legMeters:Float, maxPoolAreaRatio:Float = 4):LaserSeamLimits {
    if (!Math.isFinite(legMeters) || legMeters <= 0 || !Math.isFinite(maxPoolAreaRatio) || maxPoolAreaRatio < 1)
      throw "Tracked fillet needs its requested leg and bounded pool area";
    var rootBudget = 0.0001, faceBudget = rootBudget / 2;
    var poolLeg = legMeters * Math.sqrt(maxPoolAreaRatio);
    return new LaserSeamLimits(6, faceBudget, 0.12, 0.005, 0.0005, Math.max(0.003, poolLeg + faceBudget), rootBudget);
  }
}

class LaserSeamObservation {
  public final profile:LaserProfile;
  public final point:Vec3;
  /** Transverse displacement only: along-seam progress belongs to the motion owner. */
  public final correction:Vec3;
  public final maxResidualMeters:Float;

  public function new(profile:LaserProfile, point:Vec3, correction:Vec3, residual:Float) {
    this.profile = profile;
    this.point = point;
    this.correction = correction;
    maxResidualMeters = residual;
  }
}

/** Fits measured face traces; CAD supplies correspondence directions, not their measured offsets. */
class LaserSeamEstimator {
  public final limits:LaserSeamLimits;

  public function new(?limits:LaserSeamLimits) this.limits = limits ?? new LaserSeamLimits();

  public function estimate(profile:LaserProfile, calibration:LaserCalibration, captureToWork:Transform3,
      nominalPoint:Vec3, tangent:Vec3, faceA:Vec3, faceB:Vec3):LaserSeamObservation {
    if (profile == null || calibration == null || captureToWork == null || nominalPoint == null || tangent == null
      || faceA == null || faceB == null) {
      throw "Missing laser seam context";
    }
    var points = profile.points;
    if (points.length < 2 * limits.minFaceSamples) throw "Insufficient laser profile for two faces";
    var normal = new Vec3(calibration.normal.x, calibration.normal.y, calibration.normal.z);
    var uAxis = new Vec3(calibration.axis.x, calibration.axis.y, calibration.axis.z);
    var vAxis = normal.cross(uAxis).normalized();
    var direction = tangent.normalized();
    if (Math.abs(captureToWork.transformVectorVec(normal).dot(direction)) < 0.7)
      throw "Laser sheet does not observe a transverse seam section";
    var a = captureToWork.inverse().transformVectorVec(faceA.normalized());
    var b = captureToWork.inverse().transformVectorVec(faceB.normalized());
    var expectedA = projected(a, uAxis, vAxis), expectedB = projected(b, uAxis, vAxis);
    if (Math.abs(expectedA.u * expectedB.v - expectedA.v * expectedB.u) < 0.2)
      throw "CAD face traces do not constrain a seam intersection";
    var measured:Array<ProfilePoint> = [];
    for (point in points) {
      var value = new Vec3(point.x, point.y, point.z);
      if (Math.abs(normal.dot(value) - calibration.offsetMeters) > 1e-6)
        throw "Laser points lie outside their calibrated sheet";
      measured.push(new ProfilePoint(value.dot(uAxis), value.dot(vAxis)));
    }
    measured.sort((left, right) -> std.Comparison.compare(left.u, right.u));
    var candidates:Array<{point:Vec3, residual:Float, supportA:Int, supportB:Int}> = [];
    var rejectedUncertainty = Math.POSITIVE_INFINITY;
    var cameraNominal = captureToWork.inverse().transformPointVec(nominalPoint);
    var association = new ProfilePoint(cameraNominal.dot(uAxis), cameraNominal.dot(vAxis));
    var supports = faceSupports(measured, expectedA, expectedB, calibration.maxSurfaceStepMeters);
    var tracesA:Array<FaceTrace> = [], tracesB:Array<FaceTrace> = [];
    for (supportPoints in supports.a) {
      for (trace in traces(supportPoints, expectedA, association)) tracesA.push(trace);
    }
    for (supportPoints in supports.b) {
      for (trace in traces(supportPoints, expectedB, association)) tracesB.push(trace);
    }
    for (traceA in tracesA) {
      for (traceB in tracesB) {
        var left = traceA.line, right = traceB.line;
        var determinant = left.u * right.v - left.v * right.u;
        if (Math.abs(determinant) < 0.2) continue;
        var u = (left.offset * right.v - left.v * right.offset) / determinant;
        var v = (left.u * right.offset - left.offset * right.u) / determinant;
        if (nearest(traceA.points, traceA.start, traceA.end, u, v) > limits.maxFaceExtrapolationMeters
          || nearest(traceB.points, traceB.start, traceB.end, u, v) > limits.maxFaceExtrapolationMeters) {
          continue;
        }
        var uncertainty = limits.maxIntersectionUncertaintyMeters;
        if (uncertainty != null) {
          var fitUncertainty = (uncertaintyAt(traceA.points, traceA, u, v) + uncertaintyAt(traceB.points, traceB, u, v))
            / Math.abs(determinant);
          if (fitUncertainty > uncertainty) {
            rejectedUncertainty = Math.min(rejectedUncertainty, fitUncertainty);
            continue;
          }
        }
        var cameraPoint = uAxis.scale(u).add(vAxis.scale(v)).add(normal.scale(calibration.offsetMeters));
        var workPoint = captureToWork.transformPointVec(cameraPoint);
        var delta = workPoint.sub(nominalPoint);
        if (delta.sub(direction.scale(delta.dot(direction))).norm() > limits.maxCorrectionMeters) continue;
        candidates.push({
          point: workPoint,
          residual: Math.max(left.residual, right.residual),
          supportA: traceA.end - traceA.start,
          supportB: traceB.end - traceB.start
        });
      }
    }
    if (candidates.length == 0) {
      if (Math.isFinite(rejectedUncertainty))
        throw 'Measured laser root fit uncertainty ${rejectedUncertainty * 1000} mm exceeds its declared limit';
      throw "Measured laser faces do not match the CAD seam";
    }
    candidates.sort((left, right) -> std.Comparison.compare(left.residual, right.residual));
    var best = candidates[0];
    for (candidate in candidates) {
      if (candidate.point.sub(best.point).norm() > limits.ambiguityMeters) {
        var first = best.point.sub(nominalPoint), second = candidate.point.sub(nominalPoint);
        var normalA = faceA.normalized(), normalB = faceB.normalized();
        throw 'Ambiguous measured laser seam intersection: face offsets '
          + '${first.dot(normalA) * 1000}/${first.dot(normalB) * 1000} mm versus '
          + '${second.dot(normalA) * 1000}/${second.dot(normalB) * 1000} mm; residuals '
          + '${best.residual * 1000}/${candidate.residual * 1000} mm; support '
          + '${best.supportA}/${best.supportB} versus ${candidate.supportA}/${candidate.supportB} samples';
      }
    }
    var displacement = best.point.sub(nominalPoint);
    var correction = displacement.sub(direction.scale(displacement.dot(direction)));
    if (correction.norm() > limits.maxCorrectionMeters)
      throw "Measured seam correction exceeds its transverse bound";
    return new LaserSeamObservation(profile, best.point, correction, best.residual);
  }

  /** Spatial neighbours supply face direction evidence, independently of the
   * camera's ordering axis. Each sample belongs to at most one face family.
   * Connections obey the sensor's declared surface-step bound: direction
   * agreement alone cannot bridge unobserved gaps in surrounding geometry. */
  function faceSupports(points:Array<ProfilePoint>, a:ProfilePoint, b:ProfilePoint, maxSurfaceStep:Float):{
    a:Array<Array<ProfilePoint>>,
    b:Array<Array<ProfilePoint>>
  } {
    var labels = [for (_ in points) -1], parents = [for (index in 0...points.length) index];
    var neighbours:Array<Array<Int>> = [], cosine = Math.cos(limits.maxNormalAngle);
    var threshold = cosine * cosine, count = limits.minFaceSamples - 1, maximum = maxSurfaceStep * maxSurfaceStep;
    for (index in 0...points.length) {
      var left:Array<{index:Int, distance:Float}> = [], right:Array<{index:Int, distance:Float}> = [];
      for (other in 0...points.length) {
        if (index == other) continue;
        var du = points[other].u - points[index].u,
          dv = points[other].v - points[index].v,
          squared = du * du + dv * dv;
        if (squared < 1e-10 || squared > maximum) continue;
        var na = dv * a.u - du * a.v, nb = dv * b.u - du * b.v;
        if (na * na >= threshold * squared) insertNeighbour(left, other, squared, count);
        else if (nb * nb >= threshold * squared) insertNeighbour(right, other, squared, count);
      }
      var family = left.length == 0 ? (right.length == 0 ? -1 : 1) : (right.length == 0
        || left[0].distance <= right[0].distance) ? 0 : 1;
      labels[index] = family;
      neighbours.push(family < 0 ? [] : [for (value in family == 0 ? left : right) value.index]);
    }
    for (index in 0...points.length) {
      for (other in neighbours[index]) {
        if (labels[index] == labels[other]) {
          var first = supportRoot(parents, index), second = supportRoot(parents, other);
          if (first != second) parents[second] = first;
        }
      }
    }
    var leftGroups = new Map<Int, Array<ProfilePoint>>(), rightGroups = new Map<Int, Array<ProfilePoint>>();
    for (index in 0...points.length) {
      if (labels[index] >= 0) {
        var groups = labels[index] == 0 ? leftGroups : rightGroups,
          key = supportRoot(parents, index),
          group = groups.get(key);
        if (group == null) {
          group = [];
          groups.set(key, group);
        }
        group.push(points[index]);
      }
    }
    return {a: orderedSupports(leftGroups, a), b: orderedSupports(rightGroups, b)};
  }

  static function insertNeighbour(values:Array<{index:Int, distance:Float}>, index:Int, distance:Float,
      count:Int):Void {
    var position = 0;
    while (position < values.length && values[position].distance <= distance) position++;
    if (position >= count) return;
    values.insert(position, {index: index, distance: distance});
    if (values.length > count) values.pop();
  }

  static function supportRoot(parents:Array<Int>, index:Int):Int {
    var root = index;
    while (parents[root] != root) root = parents[root];
    while (parents[index] != index) {
      var next = parents[index];
      parents[index] = root;
      index = next;
    }
    return root;
  }

  function orderedSupports(groups:Map<Int, Array<ProfilePoint>>, normal:ProfilePoint):Array<Array<ProfilePoint>> {
    var result:Array<Array<ProfilePoint>> = [];
    for (group in groups) {
      if (group.length >= limits.minFaceSamples) {
        group.sort((a, b) -> {
          var left = -normal.v * a.u + normal.u * a.v, right = -normal.v * b.u + normal.u * b.v;
          return left < right ? -1 : left > right ? 1 : 0;
        });
        result.push(group);
      }
    }
    return result;
  }

  /** Contiguous support within a spatial face component bounds fitted traces. */
  function traces(points:Array<ProfilePoint>, expected:ProfilePoint, association:ProfilePoint):Array<FaceTrace> {
    var result:Array<FaceTrace> = [];
    for (start in 0...(points.length - limits.minFaceSamples + 1)) {
      var end = start + limits.minFaceSamples;
      var line = fit(points, start, end);
      if (line == null || line.residual > limits.maxResidualMeters || !matches(line, expected)) continue;
      var bestLine = line;
      var qualified = qualifiedAt(points, new FaceTrace(bestLine, points, start, end), association);
      while (end < points.length) {
        var extended = fit(points, start, end + 1);
        if (extended == null || extended.residual > limits.maxResidualMeters || !matches(extended, expected)) break;
        var nextQualified = qualifiedAt(points, new FaceTrace(extended, points, start, end + 1), association);
        // Once support resolves the associated root, do not grow through an
        // edge that destroys that quality merely to maximize sample count.
        if (qualified && !nextQualified) break;
        bestLine = extended;
        end++;
        qualified = nextQualified;
      }
      result.push(new FaceTrace(bestLine, points, start, end));
    }
    return result;
  }

  function qualifiedAt(points:Array<ProfilePoint>, trace:FaceTrace, association:ProfilePoint):Bool {
    var budget = limits.maxIntersectionUncertaintyMeters;
    return budget == null || uncertaintyAt(points, trace, association.u, association.v) <= budget / 2;
  }

  static function projected(normal:Vec3, uAxis:Vec3, vAxis:Vec3):ProfilePoint {
    var u = normal.dot(uAxis), v = normal.dot(vAxis), length = Math.sqrt(u * u + v * v);
    if (length < 1e-6) throw "CAD face is not observable in the laser sheet";
    return new ProfilePoint(u / length, v / length);
  }

  function matches(line:ProfileLine, expected:ProfilePoint):Bool
    return Math.abs(line.u * expected.u + line.v * expected.v) >= Math.cos(limits.maxNormalAngle);

  static function nearest(points:Array<ProfilePoint>, start:Int, end:Int, u:Float, v:Float):Float {
    var squared = Math.POSITIVE_INFINITY;
    for (index in start...end) {
      var du = points[index].u - u, dv = points[index].v - v;
      squared = Math.min(squared, du * du + dv * dv);
    }
    return Math.sqrt(squared);
  }

  /** Residual amplification beyond the measured span gates hidden-root fits. */
  static function uncertaintyAt(points:Array<ProfilePoint>, trace:FaceTrace, u:Float, v:Float):Float {
    var line = trace.line, lower = Math.POSITIVE_INFINITY, upper = Math.NEGATIVE_INFINITY;
    for (index in trace.start...trace.end) {
      var along = -line.v * points[index].u + line.u * points[index].v;
      lower = Math.min(lower, along);
      upper = Math.max(upper, along);
    }
    var target = -line.v * u + line.u * v;
    var beyond = Math.max(0.0, Math.max(lower - target, target - upper));
    return line.residual * (1.0 + 2.0 * beyond / Math.max(1e-9, upper - lower));
  }

  /** Total least squares fits both coordinates without assuming a nonvertical face. */
  static function fit(points:Array<ProfilePoint>, start:Int, end:Int):Null<ProfileLine> {
    var u = 0.0, v = 0.0, count = end - start;
    for (index in start...end) {
      u += points[index].u;
      v += points[index].v;
    }
    u /= count;
    v /= count;
    var uu = 0.0, uv = 0.0, vv = 0.0;
    for (index in start...end) {
      var du = points[index].u - u, dv = points[index].v - v;
      uu += du * du;
      uv += du * dv;
      vv += dv * dv;
    }
    if (uu + vv < 1e-10) return null;
    var angle = 0.5 * Math.atan2(2 * uv, uu - vv);
    var nu = -Math.sin(angle), nv = Math.cos(angle), offset = nu * u + nv * v, residual = 0.0;
    for (index in start...end) {
      residual = Math.max(residual,
        Math.abs(nu * points[index].u + nv * points[index].v - offset));
    }
    return new ProfileLine(nu, nv, offset, residual);
  }
}
