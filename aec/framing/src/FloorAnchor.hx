package materia.framing;

import materia.bim.core.Building;
import materia.framing.ConnectionPattern.Bore;
import materia.framing.FramingMachining.MachiningOperation;
import materia.framing.ResolvedFraming.ResolvedFloorFraming;

/** Floor-local XY, with the steel underside at Z zero. */
struct FloorAnchor {
  public final id:String;
  public final member:String;
  public final x:Float;
  public final y:Float;
  public final gauge:Float;
  public final gap:Float;

  public static inline final clearance = 25.0;
  public function grip():Float return BaseAnchor.embed + gap + gauge;
  public function key():String return "floor-anchor/" + gauge + "/" + gap;
  public function description():String return "Foundation anchor 10 mm embed 80 mm"
    + (gap > 0 ? " with 25 mm spacer" : "");

  public static function resolve(building:Building, floor:ResolvedFloorFraming):Void {
    final p = floor.panel;
    if (building.storeys.exists(s -> s.elevation < floor.storey.elevation))
      throw Exception('Floor foundation requires the lowest storey on #${p.id}');
    if (p.floorFoundation < BaseAnchor.drillDepth + 20 || p.pockets.length > 0)
      throw Exception('Invalid foundation depth or threshold pocket on #${p.id}');
    for (entry in floor.schedule) {
      final m = entry.member;
      final item = m.component;
      final joist = m.role == "joist";
      if (!joist && m.role != "bottom-track") continue;
      // The outer solid-web joists bear directly but cannot meet the drill margin.
      if (joist && (m.centerX() < 60 || m.centerX() > p.across() - 60)) continue;
      final section = item.section ?? throw Exception("Missing floor steel section");
      final count = (Math.max(2, Math.ceil(m.length / 600))).toInt();
      final span = m.length / count;
      final yRow = Math.max(60, Math.min(p.span() - 60, item.offset));
      for (i in 0...count) {
        final id = p.id + "/foundation/" + item.id + "/" + (i + 1);
        var found = false;
        for (k in 0...Math.ceil(span / 5)) {
          final shift = Math.ceil(k / 2) * 5 * (k % 2 == 0 ? 1 : -1);
          final station = (i + 0.5) * span + shift;
          if (Math.abs(shift) > span / 2 - 20) continue;
          final x = joist ? m.centerX() : item.along + station;
          final y = joist ? item.base + station : yRow;
          if (x < 60 || y < 60 || x > p.across() - 60 || y > p.span() - 60) continue;
          if (joist && (station < 70 || station > m.length - 70)) continue;
          if (!joist && floor.schedule.exists(e -> e.member.panel == m.panel && e.member.role == "stud"
            && Math.abs(e.member.centerX() - x) < 70)) {
            continue;
          }
          if (entry.operations.exists(op -> op.bore != null && Math.abs(op.station - station) < 35)) continue;
          if (floor.foundations.exists(a -> Math.abs(a.x - p.planX(x, y)) < 35 && Math.abs(a.y - p.planY(x, y)) < 35))
            continue;
          final bore = Bore(id, joist ? 0 : y - item.offset, -(joist ? item.depth : item.height) / 2, 0, 1);
          entry.operations.push(MachiningOperation(ConnectionHole, station, diameter: BaseAnchor.bit, bore:));
          floor.foundations.push(FloorAnchor(id, item.id, p.planX(x, y), p.planY(x, y), section.thickness,
            joist ? 0 : clearance));
          found = true;
          break;
        }
        if (!found) throw Exception('No clear floor foundation fixing for $id');
      }
    }
    if (floor.foundations.length == 0)
      throw Exception('No interior floor fixing on #${p.id}. Check joist spacing and edge distances.');
  }
}
