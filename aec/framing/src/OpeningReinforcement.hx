package materia.framing;

import materia.framing.ConnectionPattern.Bore;
import materia.framing.ConnectionPattern.Rivet;
import materia.framing.FramingMachining.MachiningOperation;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.ResolvedFraming.ResolvedWallFraming;

/** Web-to-web stitch rows on paired jambs and horizontal opening members. */
class OpeningReinforcement {
  public static function plan(run:ResolvedWallFraming):Array<Rivet> {
    final w = run.wall;
    final rule = w.fastening ?? materia.bim.core.WallFastening.defaults;
    final result:Array<Rivet> = [];
    for (o in w.openings) {
      if (o.steelReinforced) {
        function entry(name:String):MemberSchedule {
          final key = o.id + "/" + name;
          return run.schedule.find(e -> e.member.component.id == key)
            ?? throw Exception('Missing opening member $key');
        }
        function pair(name:String, first:MemberSchedule, second:MemberSchedule, horizontal:Bool):Void {
          final a = first.member;
          final b = second.member;
          final c = a.component;
          final d = b.component;
          final t = c.section?.thickness ?? 0;
          final x = c.along;
          final z = c.base;
          if (a.flipped || !b.flipped || a.panel != b.panel || t <= 0 || d.section?.thickness != t
            || Math.abs(horizontal ? z - d.base - d.height : x - d.along - d.width) > 0.001) {
            throw Exception('Opening #${o.id} needs touching webs at $name');
          }
          final stations = if (horizontal) {
            final low = Math.max(x, d.along) + rule.endDistance;
            final high = Math.min(x + a.length, d.along + b.length) - rule.endDistance;
            PanelConnections.stations(low, high, rule, s -> PanelConnections.clear(first, s - x, rule.edgeDistance)
              && PanelConnections.clear(second, s - d.along, rule.edgeDistance));
          } else {
            PanelConnections.row(first, second, rule);
          }
          if (stations.length == 0) throw Exception('No clear rivet row on #${o.id} $name');
          for (i in 0...stations.length) {
            final id = w.id + "/fastener/opening/" + o.id + "/" + name + "/" + (i + 1);
            final s = stations[i];
            result.push(WallFasteners.install(Rivet(id, horizontal ? s : x, 0, horizontal ? z : s,
              0, horizontal ? 1 : 0, t, t, c.id, d.id, dx: horizontal ? 0 : 1), rule));
          }
        }
        pair("left", entry("jack-start"), entry("king-start"), false);
        pair("right", entry("king-end"), entry("jack-end"), false);
        pair("head", entry("header"), entry("header-seat"), true);
        if (o.cutBase() > 0) pair("sill", entry("sill-cap"), entry("sill"), true);
      }
    }
    return result;
  }

  public static function apply(run:ResolvedWallFraming):Void {
    for (p in plan(run)) {
      for (key in [p.first, p.second]) {
        final e = run.schedule.find(r -> r.member.component.id == key) ?? throw Exception('Missing $key');
        final m = e.member;
        final bore = p.dx != 0 ? Bore(p.id, 0, 0, 0, 0, x: p.x - m.centerX(), dx: p.dx)
          : Bore(p.id, 0, p.z - m.centerZ(), 0, p.dz);
        e.operations.push(MachiningOperation(ConnectionHole,
          p.dx != 0 ? p.z - m.component.base : p.x - m.component.along,
          diameter: p.spec().hole, bore:, mate: key == p.first ? p.second : p.first));
      }
      run.rivets.push(p);
    }
  }
}
