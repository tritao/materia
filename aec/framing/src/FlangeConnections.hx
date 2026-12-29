package materia.framing;

import materia.framing.ConnectionPattern.Bore;
import materia.framing.ConnectionPattern.Rivet;
import materia.framing.FramingMachining.MachiningOperation;
import materia.framing.FramingMachining.MemberSchedule;

/** Resolve one fixing on the selected transverse face of each aligned flange pair.
    The existing punches cut both faces. Only the outer track gets a flush seat. */
class FlangeConnections {
  public static inline final clearance = 12.0;

  public static function apply(host:String, schedule:Array<MemberSchedule>, pins:Array<Rivet>,
      ?settings:materia.bim.core.WallFastening):Void {
    final rule = settings ?? materia.bim.core.WallFastening.defaults;
    final side = rule.flangeSide == "positive" ? 1.0 : -1.0;
    final spec = WallFasteners.spec(rule.rivet);
    final parts:Map<String, MemberSchedule> = [];
    for (entry in schedule) parts.set(entry.member.component.id, entry);
    for (entry in schedule) {
      final track = entry.member;
      final item = track.component;
      final section = item.section;
      if (section == null || !section.horizontal) continue;
      final floor = track.role == "rim-track";
      final t = section.thickness;
      final transverse = side * (item.depth / 2 - t);
      for (i in 0...entry.operations.length) {
        final op = entry.operations[i];
        if (op.kind != FlangeDimple || op.mate == "" || op.bore != null
          || !clear(entry, op, rule.edgeDistance)) {
          continue;
        }
        final other = parts.get(op.mate);
        if (other == null) continue;
        final post = other.member;
        final c = post.component;
        final nested = section.lip == 0;
        if (post.role != (floor ? "joist" : "stud") || (!nested && c.depth != item.depth) || c.offset != item.offset
          || c.section?.thickness != t || post.panel != track.panel) {
          continue;
        }
        final x = track.flangeX(op.station);
        final height = track.flangeZ(op.station);
        if (Math.abs(post.centerX() - x) > 0.001) continue;
        for (j in 0...other.operations.length) {
          final original = other.operations[j];
          if (original.kind != FlangeDimple || original.mate != item.id || original.bore != null
            || Math.abs(c.base + original.station - height) > 0.001) {
            continue;
          }
          // Keep the FreeCAD liner allowance. Move the pair up the open
          // header flange in whole mm, leaving both flange edges intact.
          final shift = (track.role == "header" && !track.flipped && track.trackSlope == 0
            && c.id.endsWith("/above") && original.station < rule.edgeDistance)
            ? Math.ceil(rule.edgeDistance - original.station) : 0;
          if (shift > 0 && item.height / 2 - shift < rule.edgeDistance) continue;
          final mate = original.with(station: original.station + shift);
          if (!clear(other, mate, rule.edgeDistance)) continue;
          final gap = nested ? (item.depth - c.depth) / 2 - t : spacer(other, mate.station, t, rule.edgeDistance);
          if (gap < 0 || (!nested && gap == 0)) continue;
          final id = host + "/fastener/flange/" + item.id + "/" + c.id;
          final y = floor ? height : item.offset + transverse;
          final z = floor ? t : height + shift;
          final dy = floor ? 0.0 : side;
          final dz = floor ? -1.0 : 0.0;
          // Signed seat depth selects the start or end of the local web axis.
          final seat = (floor == track.flipped ? -side : side) * t / 2;
          final by = floor ? 0.0 : transverse;
          final bz = floor ? transverse : 0.0;
          entry.operations[i] = op.with(diameter: spec.hole,
            bore: Bore(id, by, bz + shift, dy, dz, seat, seatRadius: spec.headRadius));
          other.operations[j] = mate.with(diameter: spec.hole, bore: Bore(id, by, bz, dy, dz));
          pins.push(Rivet(id, x, y, z, dy, dz, t, t + gap, item.id, c.id, gap, code: rule.rivet, recessed: true));
          break;
        }
      }
    }
  }

  public static function spacer(entry:MemberSchedule, station:Float, gauge:Float, edge:Int = 8):Float {
    for (op in entry.operations) {
      if (op.kind == Swage && station >= op.station + edge
        && station <= op.station + (op.length ?? 0) - edge) {
        return (op.step ?? 0) - gauge;
      }
    }
    return 0;
  }

  static function clear(entry:MemberSchedule, op:MachiningOperation, edge:Int):Bool {
    if (op.station < edge || op.station > entry.member.length - edge
      || op.diameter != ConnectionPattern.hole) {
      return false;
    }
    for (other in entry.operations) {
      if (other.kind == FlangeDimple && other.mate != op.mate
        && Math.abs(other.station - op.station) < clearance) {
        return false;
      }
      if (other.kind == Chamfer && op.station >= other.station - edge
        && op.station <= other.station + (other.length ?? 0) + edge) {
        return false;
      }
    }
    return true;
  }
}
