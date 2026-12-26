import archkit.WallEdit;
import framingkit.ConnectionAudit;
import framingkit.ResolvedFraming;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

@:test function cornerAndOpposedTeesUseTheActualGauges():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/junction-framing.hxon")).unwrap();
  final frame = new ResolvedFraming(plan.building);
  final audit = new ConnectionAudit(frame);
  Expect.equal(audit.errors, 0);
  Expect.equal(audit.findings.exists(r -> r.code == "WALL_JOINT"), false);
  for (id in ["a2", "b2", "b3"]) {
    final branch = frame.walls.find(r -> r.wall.id == id) ?? throw new Exception("Missing branch");
    final pins = branch.rivets.filter(p -> p.secondHost != "");
    Expect.equal(pins.length, 6);
    final owner = id == "a2" ? "a1" : "b1";
    final host = frame.walls.find(r -> r.wall.id == owner) ?? throw new Exception("Missing host");
    for (p in pins) {
      Expect.equal(p.secondHost, owner);
      Expect.equal(p.dx, id == "b2" ? -1.0 : 1.0);
      Expect.equal(p.front, 1.5);
      Expect.equal(p.back, id == "a2" ? 1.5 : 0.8382);
      Expect.equal(host.schedule.exists(e -> e.member.component.id == p.second
        && e.operations.exists(op -> op.bore?.id == p.id && op.bore?.dy == p.dx)), true);
    }
    final pin = pins[0];
    final index = branch.rivets.length - pins.length;
    branch.rivets[index] = pin.with(dx: -pin.dx);
    Expect.equal(new ConnectionAudit(frame).findings.exists(r -> r.code == "WALL_MISMATCH"), true);
    branch.rivets[index] = pin;
  }
}

@:test function teeMovesAndReusesExistingStud():Void {
  final source = FramingPipeline.load(Embed.text("../fixtures/junctions.hxon")).unwrap();
  for (x in [1500, 1900, 1620]) {
    final plan = x == 1500 ? source : WallEdit.move(source, "b2", x).unwrap();
    final frame = new ResolvedFraming(plan.building);
    final host = frame.walls.find(r -> r.wall.id == "b1") ?? throw new Exception("No host");
    final branch = frame.walls.find(r -> r.wall.id == "b2") ?? throw new Exception("No branch");
    final pins = branch.rivets.filter(p -> p.secondHost == "b1");
    Expect.equal(pins.length, 6);
    Expect.equal(pins[0].id, "b2/fastener/tee/b1/1");
    Expect.equal(host.schedule.exists(e -> e.member.component.id == "tee/b2"), x != 1620);
    Expect.equal(Math.abs(x - pins[0].y - (x == 1620 ? 1620.5 : x)) < 0.001, true);
    Expect.equal(new ConnectionAudit(frame).errors, 0);
  }
}

@:test function anchoredJunctionsAndBlockedWeb():Void {
  final src = Embed.text("../../examples/junction-foundation.hxon");
  final frame = new ResolvedFraming(FramingPipeline.load(src).unwrap().building);
  final clean = new ConnectionAudit(frame);
  Expect.equal(clean.errors, 0);
  Expect.equal(clean.reviews, 0);
  Expect.equal(clean.verifiedPins, 70);
  Expect.equal(clean.findings.filter(r -> r.code == "ANCHORED_PATH").length, 28);
  final branch = frame.walls.find(r -> r.wall.id == "a4") ?? throw new Exception("Missing branch");
  final pin = branch.rivets.pop() ?? throw new Exception("Missing fastener");
  Expect.equal(new ConnectionAudit(frame).findings.exists(r -> r.code == "MISSING_FASTENER" && r.connection == pin.id),
    true);
  final blocked = src.replace('      startX = 1900mm',
    '      steelMachining "Services" #f1 { studServiceRun "Route" #f2 { from = 0mm to = 200mm elevation = 100mm } }\n      startX = 1900mm');
  final conflict = new ResolvedFraming(FramingPipeline.load(blocked).unwrap().building);
  Expect.equal(new ConnectionAudit(conflict).findings.exists(r -> r.code == "WALL_JOINT" && r.host == "a4"), true);
}

@:test function crossingAndSplitTeeRows():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/four-way.hxon")).unwrap();
  final moved = WallEdit.move(plan, "a4", 2200).unwrap();
  for (candidate in [plan, moved]) {
    final frame = new ResolvedFraming(candidate.building);
    final audit = new ConnectionAudit(frame);
    Expect.equal(audit.errors, 0);
    Expect.equal(audit.reviews, 0);
    final pins = [for (run in frame.walls) for (pin in run.rivets) if (pin.secondHost != "") pin];
    Expect.equal(pins.length, 30);
    for (branch in ["a4", "a5"]) for (host in ["a2", "a3"])
      Expect.equal(pins.filter(p -> p.id.startsWith(branch + "/fastener/cross/" + host + "/")).length, 6);
    Expect.equal(pins.filter(p -> p.id.startsWith("a3/fastener/splice/a2/")).length, 6);
    final pin = pins[0];
    final peer = frame.walls.find(r -> r.wall.id == pin.secondHost) ?? throw new Exception("Missing host");
    final support = peer.schedule.find(e -> e.member.component.id == pin.second) ?? throw new Exception("Missing stud");
    for (i in 0...support.operations.length) if (support.operations[i].bore?.id == pin.id) {
      support.operations.splice(i, 1);
      break;
    }
    Expect.equal(new ConnectionAudit(frame).findings.exists(r -> r.code == "HOLE_PATTERN" && r.connection == pin.id),
      true);
  }
  for (axis in [["a2", "a3"], ["a5", "a4"]]) {
    final joined = WallEdit.join(plan, axis[0], axis[1]).unwrap();
    final frame = new ResolvedFraming(joined.building);
    Expect.equal(new ConnectionAudit(frame).reviews, 0);
    Expect.equal(new ConnectionAudit(frame).errors, 0);
    Expect.equal([for (run in frame.walls) for (pin in run.rivets) if (pin.secondHost != "") pin].length, 12);
    final split = WallEdit.split(joined, axis[0], 2000).unwrap();
    final restored = new ResolvedFraming(split.building);
    Expect.equal(restored.walls.filter(r -> r.wall.steelBase == "foundation").length, 4);
    Expect.equal(new ConnectionAudit(restored).verifiedPins, 82);
  }
}

@:test function splitTeeAndAuthoredSeam():Void {
  final source = Embed.text("../../examples/junction-foundation.hxon");
  final plan = FramingPipeline.load(source).unwrap();
  final split = WallEdit.split(plan, "a2", 1900).unwrap();
  final panel = FramingPipeline.load(source.replace('partition "Through wall" #a2 {',
    'partition "Through wall" #a2 { panelBreak "Second" #f9 { along = 1500mm }')).unwrap();
  for (candidate in [split, panel]) {
    final frame = new ResolvedFraming(candidate.building);
    final audit = new ConnectionAudit(frame);
    Expect.equal(audit.errors, 0);
    Expect.equal(audit.reviews, 0);
    final branch = frame.walls.find(r -> r.wall.id == "a4") ?? throw new Exception("Missing branch");
    final pins = branch.rivets.filter(pin -> pin.secondHost != "");
    Expect.equal(pins.length, 12);
    Expect.equal(pins.filter(p -> p.y == 20.5).length, 6);
    Expect.equal(pins.filter(p -> p.y == -20.5).length, 6);
    Expect.equal(pins[0].secondHost != pins[6].secondHost, candidate == split);
  }
}

@:test function configuredCrossingUsesSelectedHardwareAndSpacing():Void {
  final source = Embed.text("../../examples/fastening.hxon");
  final frame = new ResolvedFraming(FramingPipeline.load(source).unwrap().building);
  final audit = new ConnectionAudit(frame);
  Expect.equal(audit.errors, 0);
  Expect.equal(audit.reviews, 0);
  var count = 0, flanges = 0;
  for (run in frame.walls) {
    final last:Map<String, Float> = [];
    for (p in run.rivets) {
      Expect.equal(p.code, "R40");
      Expect.equal(p.spec().hole, 4.3);
      if (p.spacer > 0) {
        flanges++;
        Expect.equal(p.dy, 1.0);
        continue;
      }
      count++;
      final previous = last.get(p.secondHost);
      if (previous == null) Expect.equal(p.z, 151.5);
      else Expect.equal(p.z > previous && p.z - previous <= 400.001, true);
      last.set(p.secondHost, p.z);
    }
  }
  Expect.equal(count, 40);
  Expect.equal(flanges > 0, true);
  for (bad in [
    source.replace("R40", "R99"),
    source.replace("400mm\n      steelEnd", "20mm\n      steelEnd"),
    source.replace("150mm", "10mm"),
    source.replace("12mm", "21mm"),
    source.replace('"mate"', '"both"')
  ])
    Expect.equal(FramingPipeline.load(bad).isErr(), true);
}

@:test function reversedRowsExchangeGripAndKeepBoresAligned():Void {
  final options = ' steelRivet = "R40" steelRowSide = "mate"';
  final tee = Embed.text("../../examples/junction-framing.hxon").replace('assembly = "e2"',
    'assembly = "e2"' + options);
  final frame = new ResolvedFraming(FramingPipeline.load(tee).unwrap().building);
  Expect.equal(new ConnectionAudit(frame).errors, 0);
  final branch = frame.walls.find(r -> r.wall.id == "b2") ?? throw new Exception("Missing tee");
  final pin = branch.rivets.find(p -> p.secondHost == "b1") ?? throw new Exception("Missing rivet");
  Expect.equal(pin.dx, 1.0);
  Expect.equal(pin.front, 0.8382);
  Expect.equal(pin.back, 1.5);
  final seam = Embed.text("../../examples/panel-break.hxon").replace('assembly = "a0"', 'assembly = "a0"' + options);
  final panels = new ResolvedFraming(FramingPipeline.load(seam).unwrap().building);
  Expect.equal(new ConnectionAudit(panels).errors, 0);
  final row = panels.walls[0].rivets.filter(p -> p.dx == -1 && p.code == "R40");
  Expect.equal(row.length, 6);
}

@:test function splitKeepsFasteningAndJoinRejectsConflictingRules():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/fastening.hxon")).unwrap();
  final changed = archkit.Authoring.fastening(plan, "a3", "steelPitch", Number(500, "length")).unwrap();
  Expect.equal(WallEdit.join(changed, "a2", "a3").isErr(), true);
  final joined = WallEdit.join(plan, "a2", "a3").unwrap();
  final restored = new ResolvedFraming(WallEdit.split(joined, "a2", 2000).unwrap().building);
  final expected = new bimkit.core.WallFastening("R40", 400, 150, 12, "positive", "mate");
  Expect.equal(restored.walls.filter(r -> r.wall.fastening?.same(expected) == true).length, 4);
  Expect.equal(new ConnectionAudit(restored).verifiedPins, 92);
}
