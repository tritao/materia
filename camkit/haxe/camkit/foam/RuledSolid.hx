package camkit.foam;

import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import camkit.foam.RuledProfiles.ProfileSync;
import camkit.foam.Ruledness.RulednessReport;

/** CAD section profiles and a correspondence checked against the solid.
    Owns pure geometry only; the caller retains its CAD part. */
class RuledSolid {
  public final a:FoamProfile;
  public final b:FoamProfile;
  public final paired:RuledProfiles;
  public final report:RulednessReport;
  public final attempts:Int;

  function new(a:FoamProfile, b:FoamProfile, paired:RuledProfiles, report:RulednessReport, attempts:Int) {
    this.a = a;
    this.b = b;
    this.paired = paired;
    this.report = report;
    this.attempts = attempts;
  }

  /** CAD part/frame origin in mm; station coordinates and tolerance in m.
      Candidate seam alignments are ranked geometrically, then accepted only
      by the independent CAD section check. Budgets never silently truncate a
      failed search into a claim that the solid is non-ruled. */
  public static function fromPart(part:Part, frame:Plane, stationA:Float, stationB:Float, tolerance:Float = 0.00005,
      intermediatePlanes:Int = 9, maxSamples:Int = 100000, maxCandidates:Int = 256):RuledSolid {
    if (!Math.isFinite(stationA) || !Math.isFinite(stationB) || stationA == stationB || !Math.isFinite(tolerance)
      || tolerance <= 0 || intermediatePlanes < 1 || maxSamples < 1 || maxCandidates < 1) {
      throw "Solid profiles need distinct finite stations and positive tolerance/budgets";
    }
    var local = frame.location().inverse().apply(part.shape);
    var a:FoamProfile;
    var b:FoamProfile;
    try {
      a = FoamProfile.section(local, stationA, tolerance / 8, maxSamples);
      b = FoamProfile.section(local, stationB, tolerance / 8, maxSamples);
      local.close();
    } catch (error:Exception) {
      local.close();
      throw error;
    }
    if (b.segments.length > maxCandidates) {
      throw 'Solid profile correspondence budget exhausted: ${b.segments.length} candidates need ranking (budget $maxCandidates)';
    }
    var root = a.sample(tolerance / 8, maxSamples);
    var reference = normalized(a);
    var candidates = [for (i in 0...b.segments.length) {
      var values = normalized(b.startingAt(i));
      var cost = 0.0;
      for (k in 0...reference.length) {
        var dx = reference[k].x - values[k].x;
        var dy = reference[k].y - values[k].y;
        cost += dx * dx + dy * dy;
      }
      {
        index:i, cost:cost
      };
    }];
    candidates.sort((x, y) -> x.cost < y.cost ? -1 : (x.cost > y.cost ? 1 : x.index - y.index));
    var best:Null<RulednessReport> = null;
    var attempts = 0;
    var invalid = "";
    for (candidate in candidates) {
      attempts++;
      var tip = b.startingAt(candidate.index);
      var sampled = tip.sample(tolerance / 8, maxSamples);
      var sync:Null<Array<ProfileSync>> = null;
      if (a.segments.length == tip.segments.length) {
        sync = [for (i in 0...a.segments.length) {a: root.knots[i], b: sampled.knots[i]}];
      }
      var paired = new RuledProfiles(root.contour, sampled.contour, sync);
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
      var report = Ruledness.measure(part, frame, paired, tolerance, intermediatePlanes, maxSamples);
      if (best == null || report.deviationBound < best.deviationBound) best = report;
      if (report.deviationBound <= tolerance) return new RuledSolid(a, tip, paired, report, attempts);
    }
    if (best != null) best.requireRuled();
    throw 'No valid ruled profile correspondence ($attempts candidates): $invalid';
  }

  /** Translation/scale normalization only ranks candidates; it never
      substitutes for the CAD check or assumes a small twist. */
  static function normalized(profile:FoamProfile):Array<{x:Float, y:Float}> {
    var points = [for (i in 0...32) profile.pointAt(i / 32)];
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
