import framingkit.authoring.SteelLayout;
import framingkit.authoring.SteelLayout.SteelRules;
import framingkit.ConnectionAudit;
import framingkit.ResolvedFraming;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

function source():String return Embed.text("../../examples/split-rim.hxon");
function stripFixings(text:String):String {
  final out:Array<String> = [];
  var skip = false;
  for (line in text.split("\n")) {
    if (line.contains("frameFixing")) {
      if (!line.contains("}")) skip = true;
      continue;
    }
    if (skip) {
      if (line.contains("}")) skip = false;
      continue;
    }
    out.push(line);
  }
  return out.join("\n");
}

function auto(text:String):SteelLayout {
  final bare = stripFixings(text.replace('floorProfile = "C90S41"', ''));
  final settings = new SteelRules("", "", "", "20", false, true, "C90S41", "y", 600);
  return SteelLayout.preview(FramingPipeline.load(bare).unwrap(), settings).unwrap();
}

@:test function splitSupports():Void {
  final manual = new ResolvedFraming(FramingPipeline.load(source()).unwrap().building);
  final layout = auto(source());
  Expect.equal(layout.supports.seats.length, 3);
  Expect.equal(layout.bearings.length, manual.bearings.length);
  Expect.equal(layout.audit.errors, 0);
  Expect.equal(layout.audit.reviews, 0);
  final saved = layout.accept(layout.base, layout.rules).unwrap().binding.document.source;
  final reopened = new ResolvedFraming(FramingPipeline.load(saved).unwrap().building);
  for (frame in [manual, layout.frame, reopened]) {
    final row = frame.bearings.filter(b -> b.spec.rim == "start");
    Expect.equal(row.length, 4);
    Expect.equal(row.exists(b -> b.spec.target == "b1" && b.x < 925), true);
    Expect.equal(row.exists(b -> b.spec.target == "b3" && b.x > 925), true);
    for (i in 1...row.length) {
      final gap = row[i].x - row[i - 1].x;
      Expect.equal(gap >= 40 && gap <= 600, true);
    }
    for (b in row) Expect.equal(manual.bearings.exists(a -> a.spec.target == b.spec.target && a.x == b.x), true);
  }
  manual.bearings.splice(0, 1);
  final broken = new ConnectionAudit(manual);
  Expect.equal(broken.findings.exists(f -> f.code == "MISSING_BEARING"), true);
  Expect.equal(broken.findings.exists(f -> f.code == "FLOOR_SUPPORT"), true);
}

@:test function disconnectedRim():Void {
  final gap = source().replace("startX = 925mm", "startX = 1025mm");
  Expect.equal(FramingPipeline.load(gap).isErr(), true);
  final layout = auto(gap);
  final issue = layout.supports.reviews[0].diagnostic ?? throw new Exception("Missing gap");
  Expect.equal(issue.a.x == 925 && issue.b.x == 1025, true);
  Expect.equal(issue.marks.length, 0);
  Expect.equal(layout.repair(issue, "x", 600).isErr(), true);
  Expect.equal(layout.frame.bearings.length, 0);
  Expect.equal(layout.supports.reviews.exists(r -> r.reason.contains("unsupported")), true);
  Expect.equal(FramingPipeline.load(source().replace('target = "b3"', 'target = "b1"')).isErr(), true);
}

@:test function splitBeams():Void {
  final text = Embed.text("../../examples/split-beam-rim.hxon");
  final frame = new ResolvedFraming(FramingPipeline.load(text).unwrap().building);
  final bare = stripFixings(text.replace('floorProfile = "C90S41"', '').replace('joistAxis = "x"', ''));
  final layout = SteelLayout.preview(FramingPipeline.load(bare).unwrap(),
    new SteelRules("", "", "", "20", false, true, "C90S41", "x")).unwrap();
  for (snapshot in [frame, layout.frame]) {
    final row = snapshot.bearings.filter(b -> b.spec.rim == "start");
    Expect.equal(row.length, 4);
    Expect.equal(row.exists(b -> b.spec.target == "b1" && b.y <= 1790), true);
    Expect.equal(row.exists(b -> b.spec.target == "b3" && b.y >= 2210), true);
    for (i in 1...row.length) Expect.equal(row[i - 1].y - row[i].y <= 600, true);
    final audit = new ConnectionAudit(snapshot);
    Expect.equal(audit.errors, 0);
    Expect.equal(audit.findings.filter(f -> f.code == "BEAM_SUPPORT").length, 3);
  }
  Expect.equal(FramingPipeline.load(text.replace("y = 2000mm\n    width = 300mm\n    depth = 300mm",
    "y = 2000mm\n    width = 300mm\n    depth = 600mm")).isErr(), true);
}

@:test function extraStationForShortReturns():Void {
  // The two short end supports force a span greater than three pitches between the outer fixings.
  final text = source().replace('steelBase = "foundation"', '').replace("925mm", "300mm")
    .replace("endX = 2400mm\n      endY = 0mm\n    }", "endX = 2100mm\n      endY = 0mm\n    }\n"
    + '    partition "End" #b4 { assembly = "e1" startX = 2100mm startY = 0mm endX = 2400mm endY = 0mm }');
  final layout = auto(text);
  final row = layout.bearings.filter(b -> b.spec.rim == "start");
  Expect.equal(row.length, 5);
  Expect.equal(row[0].spec.target, "b1");
  Expect.equal(row[4].spec.target, "b4");
  Expect.equal(layout.audit.errors, 0);
  for (i in 1...row.length) Expect.equal(row[i].x - row[i - 1].x <= 600, true);
  final reopened =
    new ResolvedFraming(FramingPipeline.load(layout.candidate.binding.document.source).unwrap().building);
  Expect.equal(reopened.bearings.length, 9);
  for (a in row) Expect.equal(reopened.bearings.exists(b -> b.id == a.id && b.x == a.x), true);
}

@:test function clearServiceCrossing():Void {
  final text = source().replace('endX = 2400mm\n      endY = 2400mm\n    }',
    'endX = 2400mm\n      endY = 2400mm\n      steelMachining "Services" #e2 { '
    + 'trackServiceRun "Conflict" #e22 { along = 900mm from = 2890mm to = 2910mm } }\n    }');
  final layout = auto(text);
  final row = layout.frame.bearings.filter(b -> b.spec.rim == "end");
  Expect.equal(row.length, 4);
  Expect.equal(layout.audit.errors, 0);
  var shifted = 0;
  for (i in 0...row.length) {
    Expect.equal(Math.abs(row[i].x - 900) >= 80, true);
    if (row[i].x != 300 + 600 * i) shifted++;
    if (i > 0) Expect.equal(row[i].x - row[i - 1].x <= 600, true);
  }
  Expect.equal(shifted >= 2, true);
}

@:test function repairPreview():Void {
  final text = Embed.text("../../examples/rim-repair.hxon");
  final base = FramingPipeline.load(text).unwrap();
  final settings = new SteelRules("c2", "c1", "c3", "", true, true, "C90S41", "y");
  final original = SteelLayout.preview(base, settings).unwrap();
  final issue = original.supports.reviews[0].diagnostic ?? throw new Exception("Missing diagnostic");
  Expect.equal(issue.rim, "end");
  Expect.equal(issue.panel, "slab-d2");
  Expect.equal(issue.a.x == 0 && issue.b.x == 5400 && issue.a.z == 2910, true);
  Expect.equal(original.repair(issue, "y", 300).isErr(), true);
  final fixed = original.repair(issue, "x", 300).unwrap();
  Expect.equal(fixed.bearings.length, 14);
  Expect.equal(fixed.supports.reviews.length, 0);
  Expect.equal(fixed.frame.floors[0].panel.turned, true);
  Expect.equal(original.frame.bearings.length, 0);
  Expect.equal(base.binding.document.source, text);
  Expect.equal(fixed.accept(base, settings.with(joistSpacing: 400)).isErr(), true);
  Expect.equal(fixed.accept(FramingPipeline.load(text).unwrap(), settings).isErr(), true);
  Expect.equal(fixed.accept(base, settings).isOk(), true);
  Expect.equal(fixed.repair(issue, "x", 300).isErr(), true);
}

@:test function inspectSavedPanel():Void {
  final bare = stripFixings(source());
  final base = FramingPipeline.load(bare).unwrap();
  final opts = new SteelRules("", "", "", autoBase: true, rimPanel: "slab-a2");
  final proposal = SteelLayout.preview(base, opts).unwrap();
  Expect.equal(proposal.walls.length, 0);
  Expect.equal(proposal.supports.floors.length, 0);
  Expect.equal(proposal.bearings.length, 8);
  final fixed = proposal.accept(base, opts).unwrap();
  Expect.equal(SteelLayout.preview(fixed, opts).isErr(), true);
  Expect.equal(fixed.levels[1].frameFixings.length, 3);
  Expect.equal(base.levels[1].frameFixings.length, 0);
  final reversed = stripFixings(Embed.text("../../examples/split-beam-rim.hxon")
    .replace("y = 2000mm\n    width = 300mm\n    depth = 300mm",
    "y = 2000mm\n    width = 300mm\n    depth = 600mm"));
  final plan = FramingPipeline.load(reversed).unwrap();
  final review = SteelLayout.preview(plan, opts).unwrap();
  final d = review.supports.reviews[0].diagnostic ?? throw new Exception("Missing blocked row");
  Expect.equal(d.issue.blocked, true);
  Expect.equal(d.marks.length > 0, true);
  Expect.equal(d.a.x == d.b.x && d.a.y > d.b.y, true);
  Expect.equal(d.marks.exists(m -> m.point.y > d.a.y || m.point.y < d.b.y), false);
  Expect.equal(review.accept(plan, opts).isErr(), true);
  Expect.equal(review.repair(d, "x", 300).isErr(), true);
}
