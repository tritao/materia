package camkit.foam;

import camkit.CamContour;
import camkit.foam.RuledProfiles.ProfileSync;
import spatialkit.Vec3;
import toolpathkit.geometry.GeometryTools;
import toolpathkit.geometry.PathGeometry;
import toolpathkit.path.RuledGeometry;

/** Nominal-feed material compensation with bounded body/join chords.
    Re-entrant corners trim intersecting offset branches; convex corners
    interpolate endpoint radii around the original vertex. Each resulting
    station boundary is simple, outside the nominal part, and checked for
    kerf-radius clearance. Lost features or unresolved calculations refuse.
    Actual acceleration/heat/corner transients require process simulation. */
class FoamVariableCompensation {
  public final a:FoamProfile;
  public final b:FoamProfile;
  public final syncPoints:Array<ProfileSync>;
  public final curves:RuledCurves;
  public final trace:FoamKerfTrace;
  public final calculations:Int;

  public function new(root:FoamProfile, tip:FoamProfile, field:FoamKerfField, feed:Float,
      ?syncPoints:Array<ProfileSync>,
      tolerance:Float = 0.00001, maxSegments:Int = 100000, maxCalculations:Int = 1000000) {
    if (!Math.isFinite(tolerance) || tolerance <= 0 || maxSegments < 1 || maxCalculations < 1) {
      throw "Variable foam compensation needs a field and positive tolerance/budgets";
    }
    var nominal = new RuledCurves(root, tip, syncPoints, maxSegments);
    var resolvedTolerance = Math.min(tolerance, field.wireDiameter / 8);
    var trace = new FoamKerfTrace(nominal, field, feed, root.signedArea, resolvedTolerance / 8, maxCalculations);
    var builder = new VariableCompensationBuilder(nominal, trace, resolvedTolerance, maxSegments, maxCalculations);
    builder.spend(trace.cells);
    var sync = syncPoints == null ? (root.segments.length == tip.segments.length ? [
      for (i in 0...root.segments.length) new ProfileSync(i, i)
    ] : [new ProfileSync(0, 0)]) : syncPoints;
    var left = builder.boundary(root, true);
    var right = builder.boundary(tip, false);
    var alignedA = new FoamProfileAlignment(left,
      FoamProfileAlignment.queries(root, [for (p in sync) p.a], builder.distances(root, [for (p in sync) p.a], true)),
      maxSegments);
    var alignedB = new FoamProfileAlignment(right,
      FoamProfileAlignment.queries(tip, [for (p in sync) p.b], builder.distances(tip, [for (p in sync) p.b], false)),
      maxSegments);
    this.trace = trace;
    a = alignedA.profile;
    b = alignedB.profile;
    this.syncPoints = [for (i in 0...sync.length) new ProfileSync(alignedA.knots[i], alignedB.knots[i])];
    curves = new RuledCurves(a, b, this.syncPoints, maxSegments);
    calculations = builder.used;
  }
}

private class VariableCompensationBuilder {
  final nominal:RuledCurves;
  final trace:FoamKerfTrace;
  final tolerance:Float;
  final maxSegments:Int;
  final maxCalculations:Int;
  final featureRadiiA:Array<Float>;
  final featureRadiiB:Array<Float>;
  public var used(default, null):Int = 0;

  public function new(nominal:RuledCurves, trace:FoamKerfTrace, tolerance:Float, maxSegments:Int, maxCalculations:Int) {
    this.nominal = nominal;
    this.trace = trace;
    this.tolerance = tolerance;
    this.maxSegments = maxSegments;
    this.maxCalculations = maxCalculations;
    var entryA = [for (_ in nominal.spans) 0.0];
    var exitA = entryA.copy();
    var entryB = entryA.copy();
    var exitB = entryA.copy();
    for (chord in trace.chords) {
      if (chord.from == 0) {
        entryA[chord.sourceSpan] = chord.start.kerfA / 2;
        entryB[chord.sourceSpan] = chord.start.kerfB / 2;
      }
      if (chord.to == 1) {
        exitA[chord.sourceSpan] = chord.end.kerfA / 2;
        exitB[chord.sourceSpan] = chord.end.kerfB / 2;
      }
    }
    featureRadiiA = [
      for (i in 0...nominal.spans.length)(entryA[i] + exitA[(i + nominal.spans.length - 1) % nominal.spans.length]) / 2
    ];
    featureRadiiB = [
      for (i in 0...nominal.spans.length)(entryB[i] + exitB[(i + nominal.spans.length - 1) % nominal.spans.length]) / 2
    ];
  }

  public function spend(count:Int = 1):Void {
    if (count < 0 || count > maxCalculations - used) throw "Variable foam compensation calculation budget exhausted";
    used += count;
  }

  public function boundary(original:FoamProfile, left:Bool):FoamProfile {
    var bodies:Array<VariableBody> = [for (_ in nominal.spans) new VariableBody([], [])];
    for (chord in trace.chords) {
      var body = bodies[chord.sourceSpan];
      if (body.points.length == 0) {
        body.points.push(left ? chord.start.centerA : chord.start.centerB);
        body.radii.push((left ? chord.start.kerfA : chord.start.kerfB) / 2);
      }
      body.points.push(left ? chord.end.centerA : chord.end.centerB);
      body.radii.push((left ? chord.end.kerfA : chord.end.kerfB) / 2);
    }
    var turns:Array<Float> = [];
    for (i in 0...bodies.length) {
      var previous = (i + bodies.length - 1) % bodies.length;
      var incoming = side(previous, left);
      var outgoing = side(i, left);
      var x = GeometryTools.tangentAt(incoming, GeometryTools.length(incoming));
      var y = GeometryTools.tangentAt(outgoing, 0);
      var angle = Math.atan2(x.x * y.y - x.y * y.x, x.x * y.x + x.y * y.y);
      turns.push(angle);
      if (angle * original.signedArea < -1e-12) trim(bodies[previous], bodies[i]);
    }
    var points:Array<Vec3> = [];
    var radii:Array<Float> = [];
    function append(point:Vec3, radius:Float):Void {
      if (points.length > 0 && points[points.length - 1].distanceTo(point) < 1e-12) {
        radii[radii.length - 1] = Math.max(radii[radii.length - 1], radius);
        return;
      }
      if (points.length >= maxSegments) throw "Variable foam compensation segment budget exhausted";
      points.push(point);
      radii.push(radius);
    }
    for (i in 0...bodies.length) {
      var body = bodies[i];
      var previous = bodies[(i + bodies.length - 1) % bodies.length];
      var from = previous.points[previous.points.length - 1];
      var to = body.points[0];
      if (turns[i] * original.signedArea >= -1e-12 && from.distanceTo(to) >= 1e-12) {
        var center = GeometryTools.pointAt(side(i, left), 0);
        var start = Math.atan2(from.y - center.y, from.x - center.x);
        var r0 = previous.radii[previous.radii.length - 1];
        var r1 = body.radii[0];
        var angle = turns[i];
        var curvature = Math.max(r0, r1) * angle * angle + 2 * Math.abs((r1 - r0) * angle);
        var pieces = Math.max(1,
          Math.max(Math.ceil(Math.sqrt(curvature / tolerance)), Math.ceil(Math.abs(r1 - r0) / (tolerance / 8))));
        if (!Math.isFinite(pieces) || pieces > maxSegments - points.length) {
          throw "Variable foam corner join budget exhausted";
        }
        append(from, r0);
        var pieceCount = pieces.toInt();
        for (j in 1...pieceCount) {
          spend();
          var t = j / pieces;
          var radius = r0 + t * (r1 - r0);
          var theta = start + t * angle;
          append(new Vec3(center.x + radius * Math.cos(theta), center.y + radius * Math.sin(theta), center.z), radius);
        }
      }
      for (j in 0...body.points.length) append(body.points[j], body.radii[j]);
    }
    if (points.length > 1 && points[0].distanceTo(points[points.length - 1]) < 1e-12) {
      radii[0] = Math.max(radii[0], radii[radii.length - 1]);
      points.pop();
      radii.pop();
    }
    validate(points, radii, original);
    return new FoamProfile([for (i in 0...points.length) Line(points[i], points[(i + 1) % points.length])]);
  }

  function side(index:Int, left:Bool):PathGeometry {
    var pair = RuledGeometry.sides(nominal.spans[index]);
    return left ? pair.a : pair.b;
  }

  function trim(incoming:VariableBody, outgoing:VariableBody):Void {
    var found = false;
    for (back in 0...incoming.points.length - 1) {
      var i = incoming.points.length - 2 - back;
      for (j in 0...outgoing.points.length - 1) {
        spend();
        var hit = FoamBoundaryDistance.intersection(incoming.points[i], incoming.points[i + 1], outgoing.points[j],
          outgoing.points[j + 1]);
        if (hit == null) continue;
        var r0 = incoming.radii[i] + hit.t * (incoming.radii[i + 1] - incoming.radii[i]);
        var r1 = outgoing.radii[j] + hit.u * (outgoing.radii[j + 1] - outgoing.radii[j]);
        incoming.points = incoming.points.slice(0, i + 1);
        incoming.points.push(hit.point);
        incoming.radii = incoming.radii.slice(0, i + 1);
        incoming.radii.push(Math.max(r0, r1));
        outgoing.points = [hit.point].concat(outgoing.points.slice(j + 1));
        outgoing.radii = [Math.max(r0, r1)].concat(outgoing.radii.slice(j + 1));
        found = true;
        break;
      }
      if (found) break;
    }
    if (!found) throw "Variable foam compensation collapses a re-entrant feature";
  }

  function validate(points:Array<Vec3>, radii:Array<Float>, original:FoamProfile):Void {
    // CamContour validates finite/nondegenerate planar area. Its proper
    // crossing check is supplemented with endpoint/collinear contact below.
    var contour = new CamContour(points, true);
    if (contour.signedArea * original.signedArea <= 0)
      throw "Variable foam compensation reverses the retained boundary";
    for (i in 0...points.length) {
      var a = points[i];
      var b = points[(i + 1) % points.length];
      var radius = Math.max(radii[i], radii[(i + 1) % points.length]);
      spend(original.segments.length);
      if (FoamBoundaryDistance.contains(original, a)) throw "Variable foam compensation enters the retained part";
      for (curve in original.segments) {
        spend();
        if (FoamBoundaryDistance.segment(a, b, curve) < radius - tolerance / 2) {
          throw "Variable foam compensation cannot preserve retained-part kerf clearance";
        }
      }
      for (j in i + 2...points.length) {
        if ((j + 1) % points.length == i) continue;
        spend();
        if (FoamBoundaryDistance.lines(a, b, points[j], points[(j + 1) % points.length]) <= 1e-11) {
          throw "Variable foam compensation self-intersects or touches";
        }
      }
    }
  }

  public function distances(profile:FoamProfile, indices:Array<Int>, left:Bool):Array<Float> {
    return [for (index in indices) {
      var vertex = GeometryTools.pointAt(profile.segments[index], 0);
      var best = Math.POSITIVE_INFINITY;
      var selected = 0;
      for (i in 0...nominal.spans.length) {
        spend();
        var point = GeometryTools.pointAt(side(i, left), 0);
        var distance = point.distanceTo(vertex);
        if (distance < best) {
          best = distance;
          selected = i;
        }
      }
      if (best > 1e-9) throw "Variable foam compensation loses an authored feature";
      left ? featureRadiiA[selected] : featureRadiiB[selected];
    }];
  }
}

private class VariableBody {
  public var points:Array<Vec3>;
  public var radii:Array<Float>;

  public function new(points:Array<Vec3>, radii:Array<Float>) {
    this.points = points;
    this.radii = radii;
  }
}
