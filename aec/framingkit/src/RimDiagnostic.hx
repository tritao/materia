package framingkit;

import bimkit.core.RoofSurface.RoofVertex;
import framingkit.ResolvedFraming.ResolvedFloorFraming;
import framingkit.RimLayout.RimIssue;
import framingkit.RimLayout.RimSupport;

/** Snapshot in world millimetres. Mark one rejected station per contiguous obstruction. */
class RimDiagnostic {
  public final panel:String;
  public final level:String;
  public final rim:String;
  public final issue:RimIssue;
  public final a:RoofVertex;
  public final b:RoofVertex;
  public final marks:Array<{point:RoofVertex, member:String}> = [];

  public static function inspect(frame:ResolvedFraming, run:ResolvedFloorFraming, rim:String,
      targets:Array<RimSupport>):Null<RimDiagnostic> {
    final zones:Array<{lo:Float, hi:Float, member:String}> = [];
    function reject(u:Float, member:String):Void {
      final last = zones.length == 0 ? null : zones[zones.length - 1];
      if (last != null && last.member == member && u == last.hi + 5)
        zones[zones.length - 1] = {lo: last.lo, hi: u, member: last.member};
      else zones.push({lo: u, hi: u, member: member});
    }
    return switch RimLayout.assess(frame, run, rim, targets, reject) {
      case Ok(_): null;
      case Err(issue): new RimDiagnostic(run, rim, issue, zones);
    };
  }

  function new(run:ResolvedFloorFraming, rim:String, issue:RimIssue, zones:Array<{lo:Float, hi:Float, member:String}>) {
    final p = run.panel;
    this.panel = p.id;
    this.level = run.storey.id;
    this.rim = rim;
    this.issue = issue;
    final rail = run.schedule.find(e -> e.member.component.id == "rim/" + rim) ?? throw new Exception("Missing rim");
    final v = rail.member.centerZ();
    function point(u:Float):RoofVertex return {
      x: p.part.x + p.planX(u, v),
      y: p.part.y + p.planY(u, v),
      z: p.base(run.storey.elevation)
    };
    a = point(issue.lo);
    b = point(issue.hi);
    for (zone in zones) {
      final start = Math.max(issue.lo, zone.lo), end = Math.min(issue.hi, zone.hi);
      if (end >= start) marks.push({point: point(start + 5 * Math.floor((end - start) / 10)), member: zone.member});
    }
  }
}
