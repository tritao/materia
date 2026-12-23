package camkit.foam;

import camkit.foam.RuledProfiles.ProfileSync;

/** Compensate at both material faces, retaining the authored feature pairs.
    Each synchronized vertex projects to a normal-biased nearest point on
    its offset boundary. The result splits exactly there, then pairs intervening curves
    by local arc-length fraction. Collapsed or reordered anchors are refused;
    kernel edge indices and arbitrary CAD seams never become correspondence.
    Offsets are signed normal distances in metres (typically half the kerf). */
class FoamCompensation {
  public final a:FoamProfile;
  public final b:FoamProfile;
  public final syncPoints:Array<ProfileSync>;
  public final curves:RuledCurves;

  public function new(root:FoamProfile, tip:FoamProfile, offsetA:Float, offsetB:Float, ?syncPoints:Array<ProfileSync>,
      tolerance:Float = 0.000001, maxSegments:Int = 100000) {
    // Validate synchronization against the original feature indices first.
    new RuledCurves(root, tip, syncPoints, maxSegments);
    var sync = syncPoints == null ? (root.segments.length == tip.segments.length ? [
      for (i in 0...root.segments.length) new ProfileSync(i, i)
    ] : [new ProfileSync(0, 0)]) : syncPoints;
    var left = new FoamProfileAlignment(FoamOffset.apply(root, offsetA, tolerance, maxSegments),
      FoamProfileAlignment.queries(root, [for (point in sync) point.a], [for (_ in sync) offsetA]),
      maxSegments);
    var right = new FoamProfileAlignment(FoamOffset.apply(tip, offsetB, tolerance, maxSegments),
      FoamProfileAlignment.queries(tip, [for (point in sync) point.b], [for (_ in sync) offsetB]),
      maxSegments);
    a = left.profile;
    b = right.profile;
    this.syncPoints = [for (i in 0...sync.length) new ProfileSync(left.knots[i], right.knots[i])];
    curves = new RuledCurves(a, b, this.syncPoints, maxSegments);
  }
}
