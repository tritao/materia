package materia.cam.foam;

import materia.cam.CamContour;
import materia.spatial.Vec3;

struct ProfileSync implements Hashable {

  public function new(public final a:Int, public final b:Int) {}
}

struct PairedProfileSpan implements Hashable {

  public function new(public final a0:Vec3, public final a1:Vec3, public final b0:Vec3, public final b1:Vec3) {}
}

/** Pair closed polygonal profiles without skipping either profile's corners.
    Equal vertex counts pair vertex to vertex by default. Otherwise both
    profiles start together and explicit sync points can align features.
    Sync points name matching vertices, in increasing contour order, starting
    at (0,0). Within each synchronized region, both sides use the same local
    arc-length fraction. Input winding and starting vertices are deliberate;
    pairing never guesses an orientation or rotates a contour. */
class RuledProfiles {
  public final spans:Array<PairedProfileSpan>;

  public function new(a:CamContour, b:CamContour, ?syncPoints:Array<ProfileSync>) {
    if (a.signedArea * b.signedArea <= 0) throw "Ruled profiles need matching winding";
    final sync = if (syncPoints == null)(if (a.vertices.length == b.vertices.length) [
      for (i in 0...a.vertices.length) ProfileSync(i, i)
    ] else [ProfileSync(0, 0)]) else [for (p in syncPoints) ProfileSync(p.a, p.b)];
    if (sync.length == 0 || sync[0].a != 0 || sync[0].b != 0) {
      throw "Profile synchronization must start at vertices (0,0)";
    }
    for (i in 0...sync.length) {
      final p = sync[i];
      if (p.a < 0 || p.a >= a.vertices.length || p.b < 0 || p.b >= b.vertices.length
        || (i > 0 && (p.a <= sync[i - 1].a || p.b <= sync[i - 1].b))) {
        throw 'Invalid or non-increasing profile synchronization point $i';
      }
    }
    sync.push(ProfileSync(a.vertices.length, b.vertices.length));
    spans = [];
    for (i in 0...sync.length - 1) {
      final first = sync[i];
      final last = sync[i + 1];
      final left = region(a, first.a, last.a);
      final right = region(b, first.b, last.b);
      // The union makes every segment endpoint on either face a wire span
      // boundary. Equal vertex counts alone would miss corners on one face.
      final fractions = left.fractions.concat(right.fractions);
      fractions.sort((x, y) -> std.Comparison.compare(x, y));
      // Coincident fractions from independently accumulated lengths can
      // differ by roundoff. Coalesce only within 1 pm along the longer side,
      // below CamContour's minimum distinct-edge length.
      final unique:Array<Float> = [];
      final epsilon = 1e-12 / Math.max(left.length, right.length);
      for (fraction in fractions) {
        if (unique.length == 0 || fraction - unique[unique.length - 1] > epsilon) unique.push(fraction);
        else if (fraction == 1) unique[unique.length - 1] = 1;
      }
      var previous = 0.0;
      for (fraction in unique) {
        if (fraction <= previous) continue;
        spans.push(PairedProfileSpan(at(left, previous), at(left, fraction), at(right, previous),
          at(right, fraction)));
        previous = fraction;
      }
    }
  }

  /** A proposed intermediate section, validated as a closed planar contour. */
  public function section(fraction:Float):CamContour {
    if (!Math.isFinite(fraction) || fraction < 0 || fraction > 1) throw "Ruled section fraction must be in [0,1]";
    return CamContour([
      for (span in spans) Vec3(span.a0.x + (span.b0.x - span.a0.x) * fraction,
        span.a0.y + (span.b0.y - span.a0.y) * fraction, span.a0.z + (span.b0.z - span.a0.z) * fraction)
    ]);
  }

  static function region(contour:CamContour, first:Int, last:Int):ProfileRegion {
    final points = [for (i in first...last + 1) contour.vertices[i % contour.vertices.length]];
    final lengths = [0.0];
    var total = 0.0;
    for (i in 1...points.length) {
      total += points[i - 1].distanceTo(points[i]);
      lengths.push(total);
    }
    if (!Math.isFinite(total) || total <= 0) throw "Profile synchronization has an empty region";
    return {points: points, fractions: [for (length in lengths) length / total], length: total};
  }

  static function at(region:ProfileRegion, fraction:Float):Vec3 {
    if (fraction == 1) return region.points[region.points.length - 1];
    for (i in 1...region.fractions.length) {
      if (fraction <= region.fractions[i]) {
        final local = (fraction - region.fractions[i - 1]) / (region.fractions[i] - region.fractions[i - 1]);
        final a = region.points[i - 1];
        final b = region.points[i];
        return Vec3(a.x + (b.x - a.x) * local, a.y + (b.y - a.y) * local, a.z + (b.z - a.z) * local);
      }
    }
    throw "Profile fraction outside its region";
  }
}

private typedef ProfileRegion = {
  var points:Array<Vec3>;
  var fractions:Array<Float>;
  var length:Float;
}
