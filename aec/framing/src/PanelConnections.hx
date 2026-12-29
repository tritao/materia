package materia.framing;

import materia.framing.ConnectionPattern.Bore;
import materia.framing.ConnectionPattern.Rivet;
import materia.framing.FramingMachining.MachiningOperation;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.ResolvedFraming.ResolvedWallFraming;

/** Proposed field joint between the touching webs of two shop panels. */
class PanelConnections {

  public static function clear(entry:MemberSchedule, station:Float, edge:Int):Bool {
    for (op in entry.operations) {
      if (op.kind == ConnectionHole || op.kind == FlangeDimple) continue;
      final margin = Math.max(12, edge) + (op.diameter ?? 0) / 2;
      if (station >= op.station - margin && station <= op.station + (op.length ?? 0) + margin) return false;
    }
    return true;
  }

  public static function plan(run:ResolvedWallFraming):Array<Rivet> {
    final seam = run.wall.panelBreak;
    if (seam == null) return [];
    final prefix = "panel-break/" + seam.id + "/";
    final left = run.schedule.find(e -> e.member.component.id == prefix + "left-end");
    final right = run.schedule.find(e -> e.member.component.id == prefix + "right-end");
    if (left == null || right == null) return [];
    final a = left.member;
    final b = right.member;
    final x = b.component.along;
    final y = b.component.offset;
    final gauge = b.component.section?.thickness ?? 0;
    if (!a.flipped || b.flipped || a.panel == b.panel || gauge <= 0 || a.component.section?.thickness != gauge
      || a.component.offset != y || a.component.depth != b.component.depth
      || Math.abs(a.component.along + a.component.width - x) > 0.001) {
      return [];
    }
    final rule = run.wall.fastening ?? materia.bim.core.WallFastening.defaults;
    final stations = row(left, right, rule);
    return [for (i in 0...stations.length)
      WallFasteners.install(Rivet(run.wall.id + "/fastener/panel/" + seam.id + "/" + (i + 1), x, y, stations[i], 0,
      0,
      gauge, gauge, b.component.id, a.component.id, dx: 1), rule)];
  }

  /** Shared longitudinal layout for panel seams and perpendicular wall joints. */
  public static function row(left:MemberSchedule, right:MemberSchedule,
      rule:materia.bim.core.WallFastening):Array<Float> {
    final inset = rule.endDistance;
    final a = left.member;
    final b = right.member;
    // Use the short points so both raked webs have material at the end fixings.
    function top(m:SteelFraming.CutMember):Float
      return m.component.base + m.length - Math.abs(m.headSlope) * m.component.width;
    final low = Math.max(a.component.base, b.component.base) + inset;
    final high = Math.min(top(a), top(b)) - inset;
    return stations(low, high, rule, z -> clear(left, z - a.component.base, rule.edgeDistance)
      && clear(right, z - b.component.base, rule.edgeDistance));
  }

  public static function stations(low:Float, high:Float, rule:materia.bim.core.WallFastening,
      available:(Float) -> Bool):Array<Float> {
    final pitch = rule.pitch;
    final minimum = Math.max(2 * rule.edgeDistance, Math.min(100, pitch));
    if (high - low < minimum) return [];
    final intervals = Math.ceil((high - low) / pitch);
    final stations:Array<Float> = [];
    // Search near the equal-pitch stations without widening an adjacent span.
    for (i in 0...intervals + 1) {
      final target = low + (high - low) * i / intervals;
      final minZ = Math.max(high - (intervals - i) * pitch, i == 0 ? low : stations[i - 1] + minimum);
      final maxZ = i == 0 ? low : Math.min(high, stations[i - 1] + pitch);
      for (k in 0...41) {
        final z = target + (k % 2 == 0 ? 1 : -1) * Math.ceil(k / 2) * 5;
        if (z < minZ - 0.001 || z > maxZ + 0.001 || !available(z)) continue;
        stations.push(z);
        break;
      }
      if (stations.length <= i) return [];
    }
    return stations;
  }

  public static function apply(run:ResolvedWallFraming):Void {
    for (pin in plan(run)) {
      for (id in [pin.first, pin.second]) {
        final entry = run.schedule.find(e -> e.member.component.id == id) ?? throw Exception("Missing panel end");
        final m = entry.member;
        final bore = Bore(pin.id, 0, 0, 0, 0, x: pin.x - m.centerX(), dx: pin.dx);
        entry.operations.push(MachiningOperation(ConnectionHole, pin.z - m.component.base,
          diameter: pin.spec().hole, bore:, mate: id == pin.first ? pin.second : pin.first));
      }
      run.rivets.push(pin);
    }
  }
}
