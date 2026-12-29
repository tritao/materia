import materia.machine.tooling.CastingMoldCad.CastingMoldReview;
import materia.tooling.casting.CastingMoldPlan;

/** Phase-8 ownership and manual EPS route checks, using the fresh native review. */
class HobberMoldReview {
  /** Source geometry can prove the lift polygon and vertical demand, but cannot
   * certify bought lifting equipment or invent its permitted sling angle. */
  public static function liftingReview(document:materia.tooling.ToolingDocument,
      handling:materia.tooling.casting.CastingMoldPlan.HandlingPlan):Array<materia.tooling.ToolingValidation> {
    final ids = materia.tooling.casting.CastHandling.liftingIds(document);
    final inverse = materia.assembly.AssemblyFrames.inverse(document.setup.sourceToMold);
    final center = materia.assembly.AssemblyFrames.transformPoint(inverse,
      handling.centerOfMassMoldMm.x,
      handling.centerOfMassMoldMm.y,
      handling.centerOfMassMoldMm.z);
    final points:Array<{id:String, x:Float, y:Float}> = [];
    for (point in document.input.liftingPoints) {
      if (ids.contains(point.id)) {
        final insert = document.input.inserts.filter(insert -> insert.id == point.insertId)[0];
        final hole = materia.tooling.casting.InsertFixturePlanner.holes(insert).filter(hole -> hole.id
          == point.holeId)[0];
        final entry = materia.assembly.AssemblyFrames.compose(insert.pose, hole.frame);
        points.push({id: point.id, x: entry.x, y: entry.y});
      }
    }
    points.sort((a, b) -> std.Comparison.compare(Math.atan2(a.y - center.y, a.x - center.x),
      Math.atan2(b.y - center.y, b.x - center.x)));
    var inside = points.length >= 3;
    for (index in 0...points.length) {
      final a = points[index];
      final b = points[(index + 1) % points.length];
      if ((b.x - a.x) * (center.y - a.y) - (b.y - a.y) * (center.x - a.x) <= 1e-7) inside = false;
    }
    final checks = [materia.tooling.export.ToolingLoads.check("tooling.handling.lift-polygon",
      ids,
      inside ? materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass
      : materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail,
      inside
      ? "Source casting CoM lies strictly inside the declared attachment polygon in the upright lifting projection."
      : "Source casting CoM does not lie strictly inside the declared attachment polygon.",
      [])];
    final rule = materia.casting.InsertAnchorage.InsertAnchorSelection.sourceDemandRule("hobber-source-anchors");
    final vertical = handling.castingMassKg * rule.gravityMps2 * rule.demandFactor / Math.min(rule.liftingLoadPaths,
      points.length);
    var x0 = Math.POSITIVE_INFINITY;
    var x1 = Math.NEGATIVE_INFINITY;
    var y0 = Math.POSITIVE_INFINITY;
    var y1 = Math.NEGATIVE_INFINITY;
    for (point in points) {
      x0 = Math.min(x0, point.x);
      x1 = Math.max(x1, point.x);
      y0 = Math.min(y0, point.y);
      y1 = Math.max(y1, point.y);
    }
    var rectangle = points.length == 4 && x1 > x0 && y1 > y0;
    for (point in points) {
      if (Math.min(Math.abs(point.x - x0), Math.abs(point.x - x1)) > 1e-7
        || Math.min(Math.abs(point.y - y0),
        Math.abs(point.y - y1)) > 1e-7) {
        rectangle = false;
      }
    }
    final shares:Array<String> = [];
    if (rectangle && inside) {
      final fx = (center.x - x0) / (x1 - x0);
      final fy = (center.y - y0) / (y1 - y0);
      var force = 0.0;
      var mx = 0.0;
      var my = 0.0;
      final weight = handling.castingMassKg * rule.gravityMps2;
      for (point in points) {
        final load = weight * (Math.abs(point.x - x0)
          < 1e-7 ? 1 - fx : fx) * (Math.abs(point.y - y0) < 1e-7 ? 1 - fy : fy);
        force += load;
        mx += load * point.x;
        my += load * point.y;
        shares.push(point.id + "=" + load + " N vertical (equalized nominal)");
      }
      if (Math.abs(force - weight) > weight * 1e-8 || Math.abs(mx - weight * center.x) > weight * Math.max(1,
        Math.abs(center.x)) * 1e-8 || Math.abs(my - weight * center.y) > weight * Math.max(1,
        Math.abs(center.y)) * 1e-8) {
        throw "Hobber lifting reactions do not balance casting weight and moments";
      }
    }
    checks.push(materia.tooling.export.ToolingLoads.check("tooling.handling.load-share",
      ids,
      rectangle && inside ? materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending
      : materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported,
      rectangle && inside ? shares.join("; ") + ". These vertical reactions balance weight and CoM moments. "
      + "Actual four-leg sharing requires declared equalizing rigging; the source anchors retain the conservative two-loaded-point demand."
      : "The example load-share calculation requires four rectangular, CoM-enclosing source attachment positions.",
      []));

    checks.push(materia.tooling.export.ToolingLoads.check("tooling.handling.point-ratings",
      ids,
      materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending,
      "Conservative two-loaded-point vertical demand is "
      + vertical + " N per attachment, including the source demand factor. "
      + "Declare each lifting attachment's rated load and the equalizing/load-sharing rigging before comparing individual capacities; thread strength is not a lifting rating.",
      []));
    checks.push(materia.tooling.export.ToolingLoads.check("tooling.handling.sling-angles",
      ids,
      materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending,
      "Declare suspension geometry and the bought lifting hardware's permitted sling angle. Inclined-leg tension is vertical load / cos(angle from vertical); no angle or equipment limit is assumed.",
      []));
    return checks;
  }

  public static function supportRecords(planned:CastingMoldPlan):Void {
    final coreRecords = materia.machine.tooling.ToolingFabricationExport.coreSupportRecords(planned.cores,
      planned.panels.members.concat(planned.supportPanels));
    if (coreRecords.length != planned.cores.length) throw 'Every EPS unit needs a shop support record';
    for (index in 0...coreRecords.length) {
      final record = coreRecords[index];
      final manual = planned.cores[index].support.breakoutAfterLift;
      if (manual == materia.casting.CastingRecordCodec.has(record,
        'withdrawal')) {
        throw 'EPS shop removal must match its checked/manual route: ' + record.coreId;
      }
    }
  }

  public static function run(planned:CastingMoldPlan, review:CastingMoldReview):Void {
    for (check in liftingReview(planned.document, planned.handling)) {
      if (check.status
        == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail) {
        throw check.rule + ": " + check.message;
      }
    }
    if (review.symmetricDifferenceMm3 > 1e-3) throw 'Hobber native reconstruction differs from source';
    final cured = review.permanentGroups.filter(group -> group.id == 'cured-casting');
    final lifted = planned.cores.filter(core -> core.support.breakoutAfterLift);
    if (cured.length
      != (lifted.length > 0 ? 1 : 0)) {
      throw 'Manually broken EPS must belong to the checked cured composite';
    }
    final map = Map<String, Array<String>>();
    for (group in review.assemblyGroups.concat(review.permanentGroups)) map.set(group.id, group.members);
    function leaves(id:String):Array<String> {
      final group = map.get(id);
      return group == null ? [id] : [for (member in group) for (leaf in leaves(member)) leaf];
    }
    final installed = [for (motion in review.assemblyMotions) for (id in leaves(motion.id)) id];
    for (core in planned.cores) {
      for (id in materia.tooling.casting.MoldCores.assemblyMembers(core)) {
        if (installed.count(member -> member
          == id) != 1) {
          throw 'EPS assembly stock must be checked exactly once: ' + id;
        }
        final inCured = cured.length == 1 && cured[0].members.contains(id);
        if (inCured
          != core.support.breakoutAfterLift) {
          throw 'Cured lifting ownership differs from the EPS removal route: '
            + id;
        }
      }
    }
    final breakup = review.demoldingSteps.filter(step -> step.kind
      == materia.machine.tooling.CastingMoldCad.DemoldingStepKind.BreakoutEPS);
    if (breakup.length != planned.cores.count(core -> core.support.breakoutAfterLift)
      || breakup.any(step -> step.status
      != materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending)) {
      throw 'Sacrificial breakup must be an explicit unqualified manual step after lifting';
    }
    supportRecords(planned);
    final memberIds = [for (member in materia.machine.tooling.CastingMoldCad.assembly(planned).components()) member.id];
    final playback = materia.machine.tooling.MoldPlayback.frames(planned, review, memberIds);
    final bondRelease = playback.filter(frame -> frame.action
      == materia.machine.tooling.MoldPlayback.MoldPlaybackAction.ReleaseCoreBonds);
    if (bondRelease.length != 1
      || bondRelease[0].status != materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending) {
      throw 'EPS bond release must stay one explicit manual Pending step';
    }
    for (id in bondRelease[0].activeMemberIds) {
      if (!bondRelease[0].visibleMemberIds.contains(id)) throw 'Releasing an EPS bond must not remove the EPS: ' + id;
    }
    final breakoutFrames = playback.filter(frame -> frame.action
      == materia.machine.tooling.MoldPlayback.MoldPlaybackAction.BreakoutCore);
    if (breakoutFrames.length != breakup.length) throw 'Every manual EPS breakup needs its own playback snapshot';
    for (frame in breakoutFrames) {
      for (id in frame.activeMemberIds) {
        if (frame.visibleMemberIds.contains(id)) throw 'Manual breakup must remove the sacrificial EPS: ' + id;
      }
    }
    final finalFrame = playback[playback.length - 1];
    if (finalFrame.visibleMemberIds.length != 1 || finalFrame.visibleMemberIds[0]
      != 'cured-casting') {
      throw 'All sacrificial EPS must be removed in the final playback';
    }
    println('Hobber playback: checked stock installation, manual bond release, EPS breakup and cured ownership pass');
    println('Hobber native reconstruction and both continuous removal graphs pass');
  }
}
