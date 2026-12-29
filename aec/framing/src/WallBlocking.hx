package materia.framing;

import materia.bim.core.WallContribution.WallComponent;
import materia.bim.core.WallContribution.WallSection;
import materia.framing.ConnectionPattern.Bore;
import materia.framing.ConnectionPattern.Rivet;
import materia.framing.FramingMachining.MachiningOperation;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.ResolvedFraming.ResolvedWallFraming;
import materia.framing.SheetPiece.SectionPoint;
import materia.framing.SteelFraming.CutMember;

struct BlockFixing {
  public final pin:Rivet;
  public final targets:Array<String>;
}

private typedef ClipMount = {
  final x:Float;
  final h:Float;
  final side:Float;
  final t:Float;
}

/** Internal C60 blocking with opposed angle clips. All positions are wall-local mm. */
class WallBlocking {
  static inline final gauge = 1.5;
  static inline final leg = 46.0;
  static inline final gap = 5.0;
  static inline final clipWidth = 40.0;

  public static function apply(run:ResolvedWallFraming):Void {
    final w = run.wall;
    final spec = w.bracing;
    if (spec == null || spec.blockHeight == 0) return;
    final limit = run.storey.clearHeight - 100;
    if (spec.blockHeight < 100 || spec.blockHeight > limit)
      throw Exception('Blocking on #${w.id} must clear both tracks by 100 mm');
    final studs = run.schedule.filter(e -> e.member.role == "stud");
    studs.sort((a, b) -> std.Comparison.compare(a.member.centerX(), b.member.centerX()));
    final t = SteelFraming.preset(w).thickness;
    final tracks = run.schedule.filter(e -> e.member.component.section?.horizontal == true && e.member.strap == null);
    var height = spec.blockHeight;
    var row = 1;
    while (height <= limit) {
      final active = studs.filter(e -> {
        final m = e.member, s = height - m.component.base;
        return s >= 0 && s <= m.length - Math.abs(m.headSlope) * m.component.width;
      });
      var count = 0;
      for (i in 1...active.length) {
        final left = active[i - 1];
        final right = active[i];
        final a = left.member;
        final b = right.member;
        if (a.panel != b.panel) continue;
        final x = web(a, t) + t / 2;
        final end = web(b, t) - t / 2;
        if (end - x < 0.001) continue; // Touching webs at a ridge.
        if (w.openings.exists(o -> height >= o.cutBase() && height <= o.sill + o.height
          && x < o.along - w.startTrim + o.width && end > o.along - w.startTrim)) {
          continue;
        }
        if (end - x < 2 * leg + 2) throw Exception('Blocking bay too narrow on #${w.id} at ${a.component.id}');
        for (e in tracks) {
          final m = e.member;
          final c = m.component;
          if (c.along >= end || c.along + c.width <= x) continue;
          final low = Math.min(m.trackBottomAt(x), m.trackBottomAt(end));
          final high = Math.max(m.trackBottomAt(x), m.trackBottomAt(end)) + c.height * m.trackFactor();
          if (height + leg + gauge >= low && height - leg <= high)
            throw Exception('Blocking on #${w.id} conflicts with ${c.id}');
        }
        final id = 'block/$row/${a.component.id}';
        final item = WallComponent(id, "Rigid blocking", x + gap, height, end - x - 2 * gap, 30, 60,
          WallSection(gauge, 6, true, false));
        final block = MemberSchedule(CutMember(item, "C60S30x1.5", item.width, "blocking", height, false,
          a.panel, b.component.id), []);
        run.schedule.push(block);
        attach(run, active, block, left, {x: x, h: height, side: 1, t: t});
        attach(run, active, block, right, {x: end, h: height, side: -1, t: t});
        count++;
      }
      if (count == 0) throw Exception('No supported blocking bays at $height mm on #${w.id}');
      if (spec.blockSpacing == 0 || spec.blockSpacing > limit - height) break;
      height += spec.blockSpacing;
      row++;
    }
  }

  static function web(m:CutMember, t:Float):Float
    return m.component.along + (m.flipped ? m.component.width - t / 2 : t / 2);

  static function attach(run:ResolvedWallFraming, studs:Array<MemberSchedule>, block:MemberSchedule,
      support:MemberSchedule, mount:ClipMount):Void {
    final x = mount.x;
    final h = mount.h;
    final side = mount.side;
    final t = mount.t;
    final w = run.wall;
    final rule = w.fastening ?? materia.bim.core.WallFastening.defaults;
    final m = support.member;
    final c = m.component;
    final z = h + (side > 0 ? gauge : 0);
    final at = z + side * leg / 2;
    final id = block.member.component.id + (side > 0 ? "/clip-left" : "/clip-right");
    final prefix = w.id + "/fastener/" + id;
    final base = Math.min(z, z + side * leg);
    if (base < c.base || base + leg > c.base + m.length - Math.abs(m.headSlope) * c.width || c.offset != 0)
      throw Exception('Unsupported blocking clip #${w.id}/$id');
    // A flush seam has two webs in contact. Continue the bore through the second sheet.
    final peer = studs.find(e -> e.member.component.id != c.id
      && Math.abs(web(e.member, t) - (x - side * 1.5 * t)) < 0.001);
    final contacts = [support];
    if (peer != null) contacts.push(peer);
    for (e in contacts) {
      for (op in e.operations) {
        final bore = op.bore;
        if (bore != null && bore.dx != 0 && op.mate.contains("/") && !bore.id.contains("/fastener/panel/")
          && !bore.id.contains("/fastener/block/") && !bore.id.contains("/fastener/opening/")) {
          throw Exception('Blocking on #${w.id} needs a clear web at ${e.member.component.id}');
        }
        if (bore != null && Math.abs(bore.y) > 36) continue;
        final start = e.member.component.base + op.station;
        final margin = Math.max(6, rule.edgeDistance) + (op.diameter ?? 0) / 2;
        if (start - margin <= base + leg && start + (op.length ?? 0) + margin >= base)
          throw Exception('Blocking on #${w.id} conflicts with ${op.kind} on ${e.member.component.id}');
      }
    }
    // Local Y of the developed sheet maps to negative wall X.
    function corner(u:Float, v:Float):SectionPoint return SectionPoint(-side * u, side * v);
    final strip = SheetPiece([
      corner(0, 0),
      corner(leg, 0),
      corner(leg, gauge),
      corner(gauge, gauge),
      corner(gauge, leg),
      corner(0, leg)
    ], 0, 0, 90, gauge);
    final item = WallComponent(id, "Blocking angle", Math.min(x, x + side * leg), base, leg, leg, clipWidth,
      WallSection(gauge, 0, true, side < 0));
    final clip = MemberSchedule(CutMember(item, "L46x46x1.5", clipWidth, "block-clip", base, side < 0,
      m.panel, c.id, sheetPiece: strip), []);
    run.schedule.push(clip);
    function drill(e:MemberSchedule, p:Rivet, s:Float, b:Bore, mate:String):Void
      e.operations.push(MachiningOperation(ConnectionHole, s, diameter: p.spec().hole, bore: b, mate:));
    final post = Rivet(prefix + "/stud", x, 0, at, 0, 0, gauge, t * contacts.length, id, c.id, dx: side,
      code: rule.rivet);
    final ids = [id];
    for (e in contacts) {
      final stud = e.member;
      ids.push(stud.component.id);
      drill(e, post, at - stud.component.base,
        Bore(post.id, 0, 0, 0, 0, x: web(stud, t) - stud.centerX(), dx: side), id);
    }
    drill(clip, post, clipWidth / 2, Bore(post.id, 0, 0, 0, 0, x: -side * leg / 2, dx: side), c.id);
    final px = x + side * (leg + gap) / 2;
    final foot = Rivet(prefix + "/channel", px, 0, z, 0, side, gauge, gauge, id, block.member.component.id,
      code: rule.rivet);
    drill(clip, foot, clipWidth / 2, Bore(foot.id, 0, -side * leg / 2, 0, side, x: side * gap / 2), foot.second);
    drill(block, foot, px - block.member.component.along, Bore(foot.id, 0, z - block.member.centerZ(), 0, side),
      id);
    run.blockFixings.push(BlockFixing(post, ids));
    run.blockFixings.push(BlockFixing(foot, [id, foot.second]));
    run.rivets.push(post);
    run.rivets.push(foot);
  }
}
