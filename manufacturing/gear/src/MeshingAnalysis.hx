package materia.gear;

/** Meshing of a flexspline in its derived circular spline (TOOTH_DESIGN_PLAN.md TD-D4), unloaded.
    The state of the whole ring repeats, up to relabelling teeth, every circular pitch of
    wave-generator angle, so one pitch is scanned with every flexspline tooth. */
class MeshingAnalysis {
  /** `contactThreshold` mm: a tooth is in contact when some point is within it of the circular spline. It is
      flank-engaged when its closest point lies on the working flank, and tip edge contact when its closest point
      lies on the tip (tip blend and land), which is not engagement. A closest point on the root blend counts as
      neither. Per-region minimum clearances are reported over all points of each region.
      `minThicknessFraction` x module is the thinnest acceptable circular-spline tooth (assumed 0.05). */
  public static function run(pair:StrainWavePair,
      contactThreshold:Float,
      thetaSamples:Int = 48,
      minThicknessFraction:Float = 0.05):MeshingReport {
    final input = pair.input;
    final space = pair.space();
    final kin = pair.kinematics;
    final report = MeshingReport();
    final m = input.module;
    final zf = input.flexTeeth;
    final zc = input.circularTeeth;
    final rTip = pair.circularTipRadius();
    final rRoot = pair.circularRootRadius();
    report.name = input.name;
    report.contactThreshold = contactThreshold;
    report.fitBound = space.deviationBound;
    report.minThickness = minThicknessFraction * m;
    final points = pair.boundary(64);
    final major = kin.poseAt(0, 0);
    final minor = kin.poseAt(0, Math.PI / 2);
    var reach = 0.0;
    var minorTip = 0.0;
    for (p in points) {
      reach = Math.max(reach, major.apply(p).norm());
      minorTip = Math.max(minorTip, minor.apply(p).norm());
    }
    report.rootClearance = rRoot - reach;
    report.minorTipClearance = rTip - minorTip;
    // Circular-spline tooth thickness from the derived space.
    var thin = Math.POSITIVE_INFINITY;
    var thinAt = rTip;
    var derivedTip = space.maxRadius();
    final n = 400;
    for (i in 0...n + 1) {
      final r = space.minRadius() + (space.maxRadius() - space.minRadius()) * i / n;
      final t = space.toothThickness(r);
      if (t < thin) {
        thin = t;
        thinAt = r;
      }
    }
    for (i in 0...n + 1) {
      final r = space.maxRadius() - (space.maxRadius() - space.minRadius()) * i / n;
      if (space.toothThickness(r) >= report.minThickness) derivedTip = r;
      else break;
    }
    report.minToothThickness = Math.max(0, thin);
    report.minToothThicknessRadius = thinAt;
    report.derivedTipRadius = derivedTip;
    // Scan one circular pitch of wave-generator angle with every tooth. Each sample point is classified
    // by its region on the tooth: flank (the working involute or arc between the root join and the tip
    // blend start), tip (tip blend and land: edge contact) or root blend.
    final profile = pair.profile;
    final regions = [for (p in points) profile.regionAt(p.norm())];
    final pitch = 2 * Math.PI / zc;
    var worst = 0.0;
    var flankSum = 0;
    var flankMax = 0;
    var tipSum = 0;
    var tipMax = 0;
    for (s in 0...thetaSamples) {
      final theta = pitch * s / thetaSamples;
      var flankEngaged = 0;
      var tipContact = 0;
      for (j in 0...zf) {
        final delta = kin.sectionAngle(j, theta);
        final pose = kin.pose(j, theta);
        final folded = delta - Math.PI * Math.round(delta / Math.PI);
        var flankMin = Math.POSITIVE_INFINITY;
        var tipMin = Math.POSITIVE_INFINITY;
        var rootMin = Math.POSITIVE_INFINITY;
        var closest = Math.POSITIVE_INFINITY;
        var closestRegion = ToothRegion.Root;
        for (i in 0...points.length) {
          final q = pose.apply(points[i]);
          final r = q.norm();
          var c:Float;
          if (r > rRoot) c = rRoot - r;
          else if (r < derivedTip || r > space.maxRadius()) continue;
          else c = space.clearance(q);
          if (c < closest) {
            closest = c;
            closestRegion = regions[i];
          }
          switch regions[i] {
            case Flank: if (c < flankMin) flankMin = c;
            case Tip: if (c < tipMin) tipMin = c;
            case Root: if (c < rootMin) rootMin = c;
          }
        }
        // A tooth within the threshold is attributed to the region of its closest point: the working flank,
        // or the tip (edge contact). Counting every flank point near the tip edge as flank engagement would
        // report the edge's own neighbourhood as engagement.
        if (closest <= contactThreshold) {
          switch closestRegion {
            case Flank:
              flankEngaged++;
              report.contactZone = Math.max(report.contactZone, Math.abs(folded));
            case Tip: tipContact++;
            case Root:
          }
        }
        report.minFlankClearance = Math.min(report.minFlankClearance, flankMin);
        report.minTipClearance = Math.min(report.minTipClearance, tipMin);
        report.minRootBlendClearance = Math.min(report.minRootBlendClearance, rootMin);
        final toothMin = Math.min(flankMin, Math.min(tipMin, rootMin));
        if (-toothMin > worst) {
          worst = -toothMin;
          report.penetrationTooth = j;
          report.penetrationAngle = theta;
          report.penetrationSection = folded;
        }
      }
      flankSum += flankEngaged;
      flankMax = Math.max(flankMax, flankEngaged).toInt();
      tipSum += tipContact;
      tipMax = Math.max(tipMax, tipContact).toInt();
    }
    report.minClearance = Math.min(report.minFlankClearance,
      Math.min(report.minTipClearance, report.minRootBlendClearance));
    report.penetration = worst;
    report.meanFlankEngaged = flankSum / thetaSamples;
    report.flankEngagedFraction = report.meanFlankEngaged / zf;
    report.maxFlankEngaged = flankMax;
    report.meanTipContact = tipSum / thetaSamples;
    report.tipContactFraction = report.meanTipContact / zf;
    report.maxTipContact = tipMax;
    // Interference, each naming the parameter responsible.
    if (report.rootClearance < 0) {
      report.interference
        .push('kappa too large: flexspline tips reach ${-report.rootClearance} mm past the circular-spline root (tooth ${report.penetrationTooth}, wave generator ${report.penetrationAngle} rad)');
    }
    if (report.minorTipClearance < -space.deviationBound) {
      report.interference
        .push('kappa too small (or tooth too tall): at the minor axis the flexspline tip is ${-report.minorTipClearance} mm inside the circular-spline tip circle, tooth meets tooth (circular-spline thickness there ${report.minToothThickness} mm)');
    }
    if (report.penetration > space.deviationBound && report.rootClearance >= 0) {
      report.interference
        .push('penetration ${report.penetration} mm exceeds the fit bound at tooth ${report.penetrationTooth}, wave generator ${report.penetrationAngle} rad');
    }
    return report;
  }
}
