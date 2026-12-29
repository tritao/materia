package materia.cam.foam;

import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cam.foam.RuledProfiles.ProfileSync;
import materia.cam.foam.Ruledness.RulednessReport;

typedef RuledSolidOptions = {
  ?tolerance:Float,
  ?intermediatePlanes:Int,
  ?maxSamples:Int,
  ?maxCandidates:Int
}

/** CAD section profiles and a correspondence checked against the solid.
    Owns pure geometry only; the caller retains its CAD part. */
class RuledSolid {

  function new(public final a:FoamProfile, public final b:FoamProfile, public final paired:RuledProfiles,
      public final report:RulednessReport, public final attempts:Int) {}

  /** CAD part/frame origin in mm; station coordinates and tolerance in m.
      Candidate seam alignments are ranked geometrically, then accepted only
      by the independent CAD section check. Budgets never silently truncate a
      failed search into a claim that the solid is non-ruled. */
  public static function fromPart(part:Part, frame:Plane, stationA:Float, stationB:Float,
      ?options:RuledSolidOptions):RuledSolid {
    final tolerance = options?.tolerance ?? 0.00005;
    final intermediatePlanes = options?.intermediatePlanes ?? 9;
    final maxSamples = options?.maxSamples ?? 100000;
    final maxCandidates = options?.maxCandidates ?? 256;
    if (!Math.isFinite(stationA) || !Math.isFinite(stationB) || stationA == stationB || !Math.isFinite(tolerance)
      || tolerance <= 0 || intermediatePlanes < 1 || maxSamples < 1 || maxCandidates < 1) {
      throw "Solid profiles need distinct finite stations and positive tolerance/budgets";
    }
    final local = frame.location().inverse().apply(part.shape);
    var a:FoamProfile;
    var b:FoamProfile;
    {
      defer local.close();
      a = FoamProfile.section(local, stationA, tolerance / 8, maxSamples);
      b = FoamProfile.section(local, stationB, tolerance / 8, maxSamples);
    }
    if (b.segments.length > maxCandidates) {
      throw 'Solid profile correspondence budget exhausted: ${b.segments.length} candidates need ranking (budget $maxCandidates)';
    }
    final root = a.sample(tolerance / 8, maxSamples);
    final reference = normalized(a);
    final candidates = [for (i in 0...b.segments.length) {
      final values = normalized(b.startingAt(i));
      var cost = 0.0;
      for (k in 0...reference.length) {
        final dx = reference[k].x - values[k].x;
        final dy = reference[k].y - values[k].y;
        cost += dx * dx + dy * dy;
      }
      {
        index: i, cost: cost
      };
    }];
    candidates.sort((x, y) -> if (x.cost < y.cost) -1 else if (x.cost > y.cost) 1 else x.index - y.index);
    var best:Null<RulednessReport> = null;
    var attempts = 0;
    var invalid = "";
    for (candidate in candidates) {
      attempts++;
      final tip = b.startingAt(candidate.index);
      final sampled = tip.sample(tolerance / 8, maxSamples);
      var sync:Null<Array<ProfileSync>> = null;
      if (a.segments.length == tip.segments.length) {
        sync = [for (i in 0...a.segments.length) ProfileSync(root.knots[i], sampled.knots[i])];
      }
      final paired = RuledProfiles(root.contour, sampled.contour, sync);
      // Wrong cyclic correspondences can cross. Only contour construction is
      // caught here; native failures and sampling budgets must propagate.
      var valid = true;
      for (i in 1...intermediatePlanes + 1) {
        try {
          paired.section(i / (intermediatePlanes + 1));
        } catch (error:Exception) {
          invalid = '$error';
          valid = false;
          break;
        }
      }
      if (!valid) continue;
      final report = Ruledness.measure(part, frame, paired, tolerance, intermediatePlanes, maxSamples);
      if (best == null || report.deviationBound < best.deviationBound) best = report;
      if (report.deviationBound <= tolerance) return RuledSolid(a, tip, paired, report, attempts);
    }
    best?.requireRuled();
    throw 'No valid ruled profile correspondence ($attempts candidates): $invalid';
  }

  /** Translation/scale normalization only ranks candidates; it never
      substitutes for the CAD check or assumes a small twist. */
  static function normalized(profile:FoamProfile):Array<{x:Float, y:Float}> {
    final points = [for (i in 0...32) profile.pointAt(i / 32)];
    var x = 0.0;
    var y = 0.0;
    for (point in points) {
      x += point.x / points.length;
      y += point.y / points.length;
    }
    var size = 0.0;
    for (point in points) size += (point.x - x) * (point.x - x) + (point.y - y) * (point.y - y);
    size = Math.sqrt(size / points.length);
    if (!(size > 0) || !Math.isFinite(size)) throw "Degenerate solid section profile";
    return [for (point in points) {x: (point.x - x) / size, y: (point.y - y) / size}];
  }
}
