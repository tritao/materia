package materia.framing;

import materia.framing.ConnectionPattern.Bore;
import materia.framing.ConnectionPattern.Rivet;
import materia.framing.FramingMachining.MachiningOperation;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.ResolvedFraming.ResolvedWallFraming;

/** The terminating wall owns the pins. Each stud is drilled in its own wall frame. */
class WallConnections {
  public static function visit(walls:Array<ResolvedWallFraming>,
      accept:(ResolvedWallFraming, ResolvedWallFraming, String, Array<Rivet>) -> Void):Void {
    for (branch in walls) {
      for (node in branch.junctions) {
        if (node.kind != Corner && node.kind != Tee && node.kind != Cross) continue;
        final w = branch.wall;
        final contact = node.contacts.find(c -> c.wall.id == w.id);
        if (contact == null || contact.through()) continue;
        final start = contact.along == 0;
        final hostAxis = node.hostVertical();
        // A split host has two mating webs. The positive segment owns the splice.
        final splice = w.vertical == hostAxis;
        if (splice && (!start || node.kind == Corner)) continue;
        for (peer in node.contacts) {
          if (peer.wall.vertical != hostAxis || peer.wall.id == w.id || (splice && peer.along == 0)) continue;
          final host = walls.find(r -> r.wall.id == peer.wall.id && r.storey.id == branch.storey.id);
          if (host == null) continue;
          final kind = if (splice) "splice" else if (node.kind == Cross) "cross" else if (node.kind == Tee) "tee"
            else "corner";
          final prefix = w.id + "/fastener/" + kind + "/" + host.wall.id + "/";
          final seam = host.wall.panelBreak;
          if (peer.through() && seam != null && seam.along == peer.along) {
            for (side in ["left-end", "right-end"]) {
              final member = "panel-break/" + seam.id + "/" + side;
              final row = prefix + member + "/";
              accept(branch, host, row, plan(branch, host, start, row, member));
            }
          } else {
            accept(branch, host, prefix,
              splice ? joinEnds(branch, host, prefix) : plan(branch, host, start, prefix));
          }
        }
      }
    }
  }

  static function joinEnds(right:ResolvedWallFraming, left:ResolvedWallFraming, prefix:String):Array<Rivet> {
    final a = right.schedule.find(e -> e.member.component.id == "end-start");
    final b = left.schedule.find(e -> e.member.component.id == "end-end");
    if (a == null || b == null || a.member.flipped || !b.member.flipped) return [];
    final x = a.member.component.along;
    final start = (right.wall.vertical ? right.wall.bottom() : right.wall.left()) + x;
    final finish = (left.wall.vertical ? left.wall.bottom() : left.wall.left())
      + b.member.component.along + b.member.component.width;
    if (Math.abs(start - finish) > 0.001) return [];
    final rule = right.wall.fastening ?? materia.bim.core.WallFastening.defaults;
    final stations = PanelConnections.row(a, b, rule);
    return [for (i in 0...stations.length)
      WallFasteners.install(Rivet(prefix + (i + 1), x, 0, stations[i], 0, 0,
      SteelFraming.preset(right.wall).thickness,
      SteelFraming.preset(left.wall).thickness, "end-start", "end-end", dx: 1, secondHost: left.wall.id), rule)];
  }

  static function plan(branch:ResolvedWallFraming, host:ResolvedWallFraming, start:Bool, prefix:String,
      target:String = ""):Array<Rivet> {
    final w = branch.wall;
    final h = host.wall;
    final id = start ? "end-start" : "end-end";
    final end = branch.schedule.find(e -> e.member.component.id == id);
    if (end == null || end.member.flipped == start) return [];
    final m = end.member;
    final item = m.component;
    final dx = start ? 1.0 : -1.0;
    final x = item.along + (start ? 0 : item.width);
    final face = (w.vertical ? w.bottom() + x - h.y : w.left() + x - h.x) * dx;
    final studFace = SteelFraming.preset(h).web / 2;
    final railFace = SteelFraming.track(h).web / 2;
    if (Math.abs(face - railFace) > 0.001) return [];
    final gap = railFace - studFace;
    final center = w.vertical ? w.x - h.left() : w.y - h.bottom();
    var backing:Null<MemberSchedule> = null;
    final rule = w.fastening ?? materia.bim.core.WallFastening.defaults;
    var limit = item.depth / 2 - Math.max(12, rule.edgeDistance);
    for (candidate in host.schedule) {
      final stud = candidate.member;
      if (target != "" && stud.component.id != target) continue;
      if (stud.role != "stud" || stud.component.id.endsWith("/above") || stud.component.id.endsWith("/below")
        || stud.component.offset != 0 || Math.abs(stud.component.depth / 2 - studFace) > 0.001) {
        continue;
      }
      final distance = Math.abs(stud.centerX() - center);
      if (distance > limit) continue;
      limit = distance;
      backing = candidate;
    }
    if (backing == null) return [];
    final other = backing.member;
    final y = (other.centerX() - center) * (w.vertical ? -1 : 1);
    final stations = PanelConnections.row(end, backing, rule);
    return [for (i in 0...stations.length)
      WallFasteners.install(Rivet(prefix + (i + 1), x, y, stations[i], 0, 0, SteelFraming.preset(w).thickness,
      SteelFraming.preset(h).thickness + gap, id, other.component.id, dx:, secondHost: h.id, jointOffset: -gap,
      junctionShim: WallFasteners.junctionShim(gap)), rule)];
  }

  public static function apply(walls:Array<ResolvedWallFraming>):Void {
    visit(walls, (branch, host, prefix, pins) -> {
      for (pin in pins) {
        final end = branch.schedule.find(e -> e.member.component.id == pin.first)
          ?? throw Exception("Missing return");
        final support = host.schedule.find(e -> e.member.component.id == pin.second)
          ?? throw Exception("Missing backing");
        final dy = host.wall.vertical ? -pin.dx : pin.dx;
        final web = Bore(pin.id, pin.y, 0, 0, 0, x: pin.x - end.member.centerX(), dx: pin.dx);
        final receiving = branch.wall.vertical == host.wall.vertical
          ? Bore(pin.id, 0, 0, 0, 0, x: support.member.component.width / 2, dx: pin.dx)
          : Bore(pin.id, (pin.first == "end-start" ? 1 : -1) * (host.wall.vertical ? -1 : 1)
          * support.member.component.depth / 2, 0, dy, 0);
        end.operations.push(MachiningOperation(ConnectionHole, pin.z - end.member.component.base,
          diameter: pin.spec().hole, bore: web, mate: host.wall.id + "/" + pin.second));
        support.operations.push(MachiningOperation(ConnectionHole, pin.z - support.member.component.base,
          diameter: pin.spec().hole, bore: receiving, mate: branch.wall.id + "/" + pin.first));
        branch.rivets.push(pin);
      }
    });
  }
}
