package materia.framing;

import materia.framing.ConnectionPattern.Bore;
import materia.framing.ConnectionPattern.Rivet;
import materia.framing.FramingMachining.MachiningOperation;
import materia.framing.ResolvedFraming.ResolvedFloorFraming;

/** Join touching perimeter webs in the same authored horizontal frame.
    U runs across the joists, V along them. Both axes rotate with the panel. */
class BayConnections {
  public static function apply(frames:Array<ResolvedFloorFraming>):Void {
    for (front in frames) {
      for (back in frames) {
        final a = front.panel;
        final b = back.panel;
        if (a == b || a.group() != b.group() || front.storey.id != back.storey.id || a.turned != b.turned
          || a.thickness != b.thickness || a.base(0) != b.base(0)
          || a.latticePattern != "" || b.latticePattern != "") {
          continue;
        }
        final du = a.turned ? b.part.north() - a.part.north() : a.part.x - b.part.x;
        final dv = a.turned ? a.part.x - b.part.x : a.part.y - b.part.y;
        if (du == b.across()) join(front, back, true, dv);
        if (dv == b.span()) join(front, back, false, du);
      }
    }
  }

  static function join(front:ResolvedFloorFraming, back:ResolvedFloorFraming, joist:Bool, shift:Float):Void {
    final role = joist ? "joist" : "rim";
    final first = front.schedule.find(e -> e.member.component.id == role + "/start");
    final second = back.schedule.find(e -> e.member.component.id == role + "/end");
    if (first == null || second == null) throw Exception("Missing horizontal frame edge");
    final a = first.member;
    final b = second.member;
    final start = joist ? a.component.base : a.component.along;
    final peer = (joist ? b.component.base : b.component.along) - shift;
    final low = Math.max(start, peer);
    final high = Math.min(start + a.length, peer + b.length);
    if (high <= low) return;
    final ta = a.component.section?.thickness ?? 0;
    final tb = b.component.section?.thickness ?? 0;
    final inset = joist ? 60.0 : 20.0;
    final count = Math.ceil((high - low) / 600);
    if (high - low < 2 * inset)
      throw Exception('Insufficient web overlap between ${front.panel.id} and ${back.panel.id}');
    for (i in 0...count) {
      final s = low + (i + 0.5) * (high - low) / count;
      final id = front.panel.id + "/fastener/bay/" + back.panel.id + "/" + (i + 1);
      final dx = joist ? 1.0 : 0.0;
      final dy = joist ? 0.0 : 1.0;
      final pin = Rivet(id, joist ? 0 : s, joist ? s : 0, a.component.depth / 2, dy, 0, ta, tb,
        a.component.id, b.component.id, dx:, secondHost: back.panel.id);
      first.operations.push(MachiningOperation(ConnectionHole, s - start, diameter: ConnectionPattern.hole,
        bore: Bore(id, -(joist ? a.component.width : a.component.height) / 2, 0, dy, 0, dx:)));
      second.operations.push(MachiningOperation(ConnectionHole, s - peer, diameter: ConnectionPattern.hole,
        bore: Bore(id, (joist ? b.component.width : b.component.height) / 2, 0, dy, 0, dx:)));
      front.rivets.push(pin);
    }
  }
}
