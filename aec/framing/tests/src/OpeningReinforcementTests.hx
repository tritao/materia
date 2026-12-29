import materia.framing.ConnectionAudit;
import materia.framing.ResolvedFraming;
import materia.framing.authoring.FramingPipeline;
import std.test.Expect;

@:test function reinforcedDoorAndWindowMaintainClearanceAndConnections():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/reinforced.hxon")).unwrap();
  final frame = ResolvedFraming(plan.building);
  final run = frame.walls[0];
  final audit = ConnectionAudit(frame);
  Expect.equal(audit.errors, 0);
  Expect.equal(audit.reviews, 0);
  function member(id:String):materia.framing.SteelFraming.CutMember {
    final entry = run.schedule.find(e -> e.member.component.id == id) ?? throw Exception('Missing $id');
    return entry.member;
  }
  for (id in ["d1", "b1"]) {
    final header = member(id + "/header");
    final seat = member(id + "/header-seat");
    Expect.equal(header.component.base, seat.component.base + seat.component.height);
    Expect.equal(seat.component.base, 2100.0);
    for (end in ["start", "end"]) {
      final king = member(id + "/king-" + end);
      final jack = member(id + "/jack-" + end);
      Expect.equal(king.length > jack.length, true);
      Expect.equal(jack.component.base + jack.length, header.component.base - 1.5);
    }
    for (name in ["left", "right", "head"]) {
      final row = run.rivets.filter(p -> p.id.startsWith("a2/fastener/opening/" + id + "/" + name + "/"));
      Expect.equal(row.length >= 2, true);
      for (p in row) Expect.equal(p.grip(), 3.0);
    }
  }
  Expect.equal(member("b1/sill-cap").component.base + 41, 900.0);
  Expect.equal(run.schedule.exists(e -> e.member.component.id == "d1/sill-cap"), false);
  for (i in 0...run.rivets.length) {
    if (run.rivets[i].first == "b1/header") {
      final p = run.rivets[i];
      if (p.dz == 0) continue;
      run.rivets[i] = p.with(dz: -p.dz);
      break;
    }
  }
  Expect.equal(ConnectionAudit(frame).findings.exists(f -> f.code == "OPENING_MISMATCH"), true);
}

@:test function openingOptionIsLocalAndReversible():Void {
  final source = Embed.text("../../examples/reinforced.hxon");
  final plan = FramingPipeline.load(source).unwrap();
  final standard = materia.arch.Authoring.openingOption(plan, "b1", "steelReinforced", Boolean(false)).unwrap();
  final frame = ResolvedFraming(standard.building);
  Expect.equal(frame.walls[0].schedule.exists(e -> e.member.component.id == "b1/jamb-start"), true);
  Expect.equal(frame.walls[0].schedule.exists(e -> e.member.component.id == "d1/king-start"), true);
  Expect.equal(FramingPipeline.load(source.replace("1100mm", "110mm")).isErr(), true);
  Expect.equal(FramingPipeline.load(source.replace("2100mm", "2900mm")).isErr(), true);
  final reversed = source.replace('steelBase = "foundation"',
    'steelBase = "foundation" steelRowSide = "mate" steelRivet = "R40"');
  final other = ResolvedFraming(FramingPipeline.load(reversed).unwrap().building);
  Expect.equal(ConnectionAudit(other).errors, 0);
  Expect.equal(other.walls[0].rivets.exists(p -> p.dz < 0 && p.code == "R40"), true);
}
