import archkit.Plan;
import bimkit.core.Orthographic;
import bimkit.core.QuantityQuery;
import bimkit.core.QuantitySchedule;
import std.test.Expect;

@:test function stripFoundations():Void {
  final source = Embed.text("../../examples/strip-foundations.hxon");
  final plan = Plan.load(source).unwrap();
  final b = plan.building;
  final strip = b.foundation ?? throw new Exception("Missing strip");
  // 26 m perimeter, plus the 4.4 m clear span between two tees.
  Expect.equal(strip.area, 18240000.0);
  final totals = new QuantitySchedule(b).summarize(new QuantityQuery(category: Foundations));
  Expect.equal(totals.rows[0].name, "Concrete");
  Expect.equal(totals.total.volumeM3, 5.472);
  final section = new Orthographic(b, Cut(true, 2500));
  Expect.equal(section.pick(4000, -400) ?? "", strip.id);
  Expect.that(section.pick(2000, -400) == null && section.pick(4000, -501) == null);
  Expect.equal(new Orthographic(b, Cut(false, 1200)).pick(0, -400) ?? "", strip.id);
  final moved = plan.setLength("a2", "width", 5000).unwrap();
  Expect.equal(moved.building.foundation?.area ?? 0.0, 19440000.0);
  Expect.equal(new Orthographic(moved.building, Cut(true, 2500)).pick(9000, -400) ?? "", strip.id);
  final excluded = archkit.Authoring.foundationOption(plan, "c1", "bearing", Text("no")).unwrap();
  Expect.equal(excluded.building.foundation?.area ?? 0.0, 15600000.0);
  final auto = Plan.load(source.replace('bearing = "yes"', 'bearing = "auto"')).unwrap();
  Expect.equal(auto.building.foundation?.area ?? 0.0, 15600000.0);
  final wider = archkit.Authoring.foundationOption(plan, "10", "stripWidth", Number(800, "length")).unwrap();
  Expect.equal(wider.building.foundation?.area ?? 0.0, 24160000.0);
  Expect.that(Plan.load(source.replace("600mm", "100mm")).isErr());
  Expect.that(Plan.load(source.replace("300mm", "0mm")).isErr());
  Expect.that(Plan.load(source.replace("600mm", "0mm")).unwrap().building.foundation == null);
}

@:test function padFootings():Void {
  final source = Embed.text("../../examples/pad-footings.hxon");
  final plan = Plan.load(source).unwrap();
  final b = plan.building;
  Expect.equal(b.pads.length, 3);
  Expect.equal(b.pads[1].volume(), 989000000.0);
  final totals = new QuantitySchedule(b).summarize(new QuantityQuery(category: Foundations));
  Expect.that(Math.abs(totals.total.volumeM3 - 2.141) < 0.000001);
  final section = new Orthographic(b, Cut(true, 1500));
  Expect.equal(section.pick(4000, -200) ?? "", "c2:derived:pad");
  Expect.equal(section.pick(4700, -800) ?? "", "c2:derived:pad");
  Expect.that(section.pick(4700, -200) == null);
  final moved = plan.setLength("c1", "x", 1500).unwrap().setLength("c1", "width", 400).unwrap();
  Expect.equal(moved.building.pads[0].footprint.west, 850.0);
  Expect.equal(moved.building.pads[0].volume(), 624000000.0);
  final excluded = archkit.Authoring.foundationOption(plan, "c1", "pad", Text("no")).unwrap();
  Expect.equal(excluded.building.pads.length, 2);
  final off = archkit.Authoring.foundationOption(plan, "10", "padFootings", Boolean(false)).unwrap();
  Expect.equal(off.building.pads.length, 0);
  final single = archkit.Authoring.foundationOption(off, "c2", "pad", Text("yes")).unwrap();
  Expect.equal(Plan.load(single.binding.document.source).unwrap().building.pads.length, 1);
  Expect.that(plan.setLength("c2", "padWidth", 450).isErr());
  Expect.that(plan.setLength("c2", "pedestalHeight", -50).isErr());
}

@:test function stripPadIntersection():Void {
  final source = Embed.text("../../examples/strip-foundations.hxon");
  final b = Plan.load(source.replace('  section "A"',
    '  column "Edge" #e7 { base = "10" top = "10" x = 400mm y = 2500mm width = 300mm depth = 300mm pad = "yes" }\n  section "A"'))
    .unwrap().building;
  // 500 mm of the pad meets the strip over its top 300 mm only.
  Expect.equal(b.pads[0].volume(), 396000000.0);
  final totals = new QuantitySchedule(b).summarize(new QuantityQuery(category: Foundations));
  Expect.that(Math.abs(totals.total.volumeM3 - 5.868) < 0.000001);
  final section = new Orthographic(b, Cut(true, 2500));
  Expect.equal(section.pick(100, -400) ?? "", "10:derived:strip");
  Expect.equal(section.pick(100, -550) ?? "", "e7:derived:pad");
}

@:test function raftFoundation():Void {
  final source = Embed.text("../../examples/raft-foundation.hxon");
  final plan = Plan.load(source).unwrap();
  final b = plan.building;
  final raft = b.raft ?? throw new Exception("Missing raft");
  Expect.equal(raft.footprint.length, 1);
  Expect.equal(raft.edges.length, 4);
  Expect.equal(raft.area, 45360000.0);
  Expect.equal(raft.edgeArea, 15120000.0);
  Expect.equal(raft.bottom, -750.0);
  final totals = new QuantitySchedule(b).summarize(new QuantityQuery(category: Foundations));
  Expect.equal(totals.total.volumeM3, 15.876);
  Expect.equal(totals.total.netLayerM2, 45.36);
  Expect.equal(totals.total.elements.length, 1);
  final section = new Orthographic(b, Cut(true, 2500));
  Expect.equal(section.faces.filter(f -> f.id == raft.id).length, 1);
  Expect.equal(section.pick(4000, -400) ?? "", raft.id);
  Expect.that(section.pick(4000, -500) == null);
  Expect.equal(section.pick(-150, -740) ?? "", raft.id);
  Expect.equal(new Orthographic(b, Cut(false, 3000)).pick(5100, -600) ?? "", raft.id);
  final page = archkit.Sheets.compose(plan, "f2").unwrap();
  Expect.that(drawingkit.SheetSvg.render(page).unwrap().contains("#c6cfd8"));
  final moved = plan.setLength("a2", "width", 5000).unwrap();
  Expect.equal(moved.building.raft?.area ?? 0.0, 50760000.0);
  final flat = archkit.Authoring.foundationOption(plan, "10", "raftEdgeDrop", Number(0, "length")).unwrap();
  Expect.equal(flat.building.raft?.volume() ?? 0.0, 11340000000.0);
  final off = flat.setLength("10", "raftThickness", 0).unwrap();
  Expect.that(off.building.raft == null);
  Expect.that(plan.setLength("10", "raftProjection", -1).isErr());
  Expect.that(plan.setLength("10", "raftEdgeWidth", 0).isErr());
  Expect.that(archkit.Authoring.foundationOption(plan, "10", "stripWidth", Number(600, "length")).isErr());
  final wide = plan.setLength("10", "raftEdgeWidth", 3000).unwrap();
  Expect.equal(wide.building.raft?.edgeArea ?? 0.0, raft.area);
}

@:test function raftCourtyard():Void {
  final plan =
    Plan.load('Building "Court" #1 {
    level "Ground" #10 {
      elevation = 0m height = 3m slab = 0mm
      raftThickness = 200mm raftProjection = 0mm raftEdgeWidth = 500mm raftEdgeDrop = 200mm
      space "S" #a1 { use = "work" width = 8m depth = 2m }
      space "N" #a2 { use = "work" width = 8m depth = 2m y = 6m }
      space "W" #a3 { use = "work" width = 2m depth = 4m y = 2m }
      space "E" #a4 { use = "work" width = 2m depth = 4m y = 2m x = 6m }
    }
  }')
    .unwrap();
  final raft = plan.building.raft ?? throw new Exception("Missing raft");
  Expect.equal(raft.area, 48000000.0);
  Expect.equal(raft.edgeArea, 24000000.0);
  final cut = new Orthographic(plan.building, Cut(true, 4000));
  Expect.that(cut.pick(4000, -100) == null && cut.pick(1000, -300) == null);
  Expect.equal(cut.pick(1750, -300) ?? "", raft.id);
}

@:test function steppedStrips():Void {
  final text = Embed.text("../../examples/stepped-strips.hxon");
  final plan = Plan.load(text).unwrap();
  final b = plan.building;
  final strip = b.foundation ?? throw new Exception("Missing stepped strip");
  // Four equal 2150 mm bands on a 10% slope. The footprint is symmetric,
  // so its mean thickness is (1100 + 500)/2 = 800 mm.
  Expect.equal(strip.transitions.length, 3);
  Expect.equal(strip.transitions[0], 1850.0);
  Expect.equal(strip.bottom, -1300.0);
  Expect.equal(strip.volume(), 18240000.0 * 800);
  final totals = new QuantitySchedule(b).summarize(new QuantityQuery(category: Foundations));
  Expect.equal(totals.total.netLayerM2, 18.24);
  Expect.equal(totals.total.volumeM3, 14.592);
  final cut = new Orthographic(b, Cut(true, 200));
  Expect.equal(cut.faces.filter(f -> f.id == strip.id).length, 1);
  for (i in 0...4) {
    final x = 500 + i * 2150, z = -1300 + i * 200;
    Expect.equal(cut.pick(x, z + 1) ?? "", strip.id);
    Expect.that(cut.pick(x, z - 1) == null);
  }
  final finished = archkit.Authoring.foundationOption(plan, "e7", "earthworkStage", Text("finished")).unwrap();
  Expect.equal(finished.building.foundation?.key() ?? "", strip.key());
  final open = b.earthworks ?? throw new Exception("Missing excavation");
  final closed = finished.building.earthworks ?? throw new Exception("Missing finished terrain");
  Expect.that(open.stages != null && open.stages.backfillM3 > 0);
  Expect.that(Math.abs(open.balanceM3() - closed.balanceM3()) < 1e-8);
  final flat = archkit.Authoring.foundationOption(plan, "e7", "gradeSite", Boolean(true)).unwrap();
  Expect.equal(flat.building.foundation?.volume() ?? 0, 18240000.0 * 300);
  final switched = archkit.Authoring.foundationOption(plan, "10", "stripStepAxis", Text("off")).unwrap();
  Expect.equal(switched.building.foundation?.bottom ?? 0, -500.0);
  final changed = plan.setLength("10", "stripStepRise", 100).unwrap();
  final saved = Plan.load(changed.binding.document.source).unwrap();
  final revised = saved.building.foundation ?? throw new Exception("Missing revised strip");
  Expect.that(revised.key() != strip.key());
  // Neighbours are deepened to limit the rise between runs to 100 mm.
  Expect.equal(new Orthographic(saved.building, Cut(true, 200)).pick(7900, -999) ?? "", strip.id);
  Expect.that(plan.setLength("10", "stripStepRun", 0).isErr());
  Expect.that(plan.setLength("10", "stripEmbedment", -1).isErr());
  Expect.that(plan.setLength("e7", "originE", 4000).isErr());
  Expect.that(Plan.load(text.replace('stripStepAxis = "x"', 'stripStepAxis = "z"')).isErr());
  Expect.that(Plan.load(Embed.text("../../examples/strip-foundations.hxon").replace('stripWidth =',
    'stripStepAxis = "x" stripWidth =')).isErr());
}

@:test function steppedStripSurveyChanges():Void {
  final source = Embed.text("../../examples/stepped-strips.hxon");
  final text = source.replace('stripStepAxis = "x"', 'stripStepAxis = "y"')
    .replace('easting = 10m northing = -2m elevation = 100mm', 'easting = 10m northing = -2m elevation = -1100mm')
    .replace('easting = -2m northing = 7m elevation = -1100mm', 'easting = -2m northing = 7m elevation = 100mm');
  final plan = Plan.load(text).unwrap();
  final strip = plan.building.foundation ?? throw new Exception("Missing Y steps");
  Expect.equal(strip.transitions.length, 1);
  final cut = new Orthographic(plan.building, Cut(false, 0));
  Expect.equal(cut.pick(0, strip.bottom + 50) ?? "", strip.id);
  Expect.that(cut.pick(4900, strip.bottom + 50) == null);
  final dip = source.replace('    surveyPoint "SW"',
    '    surveyPoint "Dip" #a75 { easting = 4m northing = 2m elevation = -2m }\n    surveyPoint "SW"');
  final low = Plan.load(dip).unwrap();
  Expect.equal(low.building.foundation?.bottom ?? 0, -2300.0);
  final raised = low.setLength("a75", "elevation", -1000).unwrap();
  Expect.that((raised.building.foundation?.bottom ?? 0) > -2300);
  final padPlan = Plan.load(source.replace('  section "A"',
    '  column "Edge" #e9 { base = "10" top = "10" x = 400mm y = 2500mm width = 300mm depth = 300mm pad = "yes" }\n  section "A"'))
    .unwrap();
  // All 400 mm of pad depth within the 500 mm overlap belong to the strip.
  Expect.equal(padPlan.building.pads[0].volume(), 336000000.0);
}

@:test function polygonStripFoundations():Void {
  final source = Embed.text("../../examples/polygon-strips.hxon");
  final plan = Plan.load(source).unwrap();
  final b = plan.building;
  final strip = b.foundation ?? throw new Exception("Missing polygon strips");
  // Outer centreline perimeter plus the diagonal's clear length between the two tees.
  final expected = 0.6 * (24 + Math.sqrt(26) + 4.4 * Math.sqrt(26) / 5);
  Expect.that(Math.abs(strip.area / 1e6 - expected) < 0.000001);
  Expect.equal(strip.top, -200);
  Expect.equal(strip.bottom, -500.0);
  final totals = new QuantitySchedule(b).summarize(new QuantityQuery(category: Foundations));
  Expect.that(Math.abs(totals.total.netLayerM2 - expected) < 0.000001);
  Expect.that(Math.abs(totals.total.volumeM3 - expected * 0.3) < 0.000001);
  final cut = new Orthographic(b, Cut(true, 2500));
  Expect.equal(cut.faces.filter(f -> f.id == strip.id).length, 3);
  Expect.equal(cut.pick(4500, -400) ?? "", strip.id);
  Expect.that(cut.pick(4900, -400) == null && cut.pick(4500, -501) == null);
  Expect.equal(new Orthographic(b, Cut(false, 4500)).pick(2500, -400) ?? "", strip.id);
  Expect.equal(new Orthographic(b, Cut(true, 0)).faces.filter(f -> f.id == strip.id).length, 1);
  final sheet = archkit.Sheets.compose(plan, "f2").unwrap();
  Expect.that(drawingkit.SheetSvg.render(sheet).unwrap().contains("#c6cfd8"));
  final moved = plan.movePolygonCorner("b2", 5500, 0).unwrap();
  Expect.that(moved.building.foundation?.key() != strip.key());
  Expect.equal(new Orthographic(moved.building, Cut(true, 2500)).pick(4750, -400) ?? "", strip.id);
  Expect.that(Plan.load(source.replace("600mm", "100mm")).isErr());
  Expect.that(Plan.load(source.replace("600mm", '600mm stripStepAxis = "x"')).isErr());
  Expect.that(plan.setLength("10", "stripWidth", 0).unwrap().building.foundation == null);
}

@:test function stripsUnderLayeredPolygon():Void {
  final source = Embed.text("../../examples/polygon-floor.hxon");
  final plan = archkit.Authoring.foundationOption(Plan.load(source).unwrap(), "10", "stripWidth",
    Number(600, "length")).unwrap();
  final strip = plan.building.foundation ?? throw new Exception("Missing polygon strips");
  Expect.that(Math.abs(strip.area / 1e6 - plan.levels[0].polygons[0].perimeterM * 0.6) < 0.000001);
  final changed = plan.setLength("e9", "thickness", 220).unwrap();
  Expect.equal(changed.building.foundation?.top ?? 0, -240);
  Expect.equal(changed.building.foundation?.bottom ?? 0, -540.0);
}

@:test function concaveStripWinding():Void {
  final base = archkit.Authoring.template("Empty").unwrap();
  final ring = [
    {x: 0, y: 0},
    {x: 5000, y: 0},
    {x: 5000, y: 2000},
    {x: 2500, y: 2000},
    {x: 2500, y: 4000},
    {x: 0, y: 4000}
  ];
  for (_ in 0...2) {
    final room = archkit.Authoring.polygonRoom(base, "10", ring).unwrap();
    final plan = archkit.Authoring.foundationOption(room, "10", "stripWidth", Number(600, "length")).unwrap();
    final strip = plan.building.foundation ?? throw new Exception("Missing L-shaped strip");
    Expect.equal(strip.area, 10800000.0);
    final cut = new Orthographic(plan.building, Cut(true, 3000));
    Expect.equal(cut.pick(2500, strip.bottom + 50) ?? "", strip.id);
    Expect.that(cut.pick(5000, strip.bottom + 50) == null);
    ring.reverse();
  }
}

@:test function steppedPolygonStrips():Void {
  final source = Embed.text("../../examples/stepped-polygon.hxon");
  final plan = Plan.load(source).unwrap();
  final b = plan.building;
  final strip = b.foundation ?? throw new Exception("Missing stepped polygon strip");
  // Half-turn symmetry gives mean depth 1 m and mean surveyed grade -700 mm.
  final area = 0.6 * (26 + 4.4 * Math.sqrt(26) / 5);
  Expect.that(Math.abs(strip.area / 1e6 - area) < 1e-7);
  Expect.that(Math.abs(strip.volume() / 1e9 - area) < 1e-7);
  Expect.equal(strip.transitions.length, 3);
  Expect.equal(strip.transitions[1], 4000.0);
  Expect.equal(strip.risers.length, 7);
  Expect.equal(strip.bottom, -1500.0);
  final totals = new QuantitySchedule(b).summarize(new QuantityQuery(category: Foundations));
  Expect.that(Math.abs(totals.total.volumeM3 - area) < 1e-7);
  Expect.that(Math.abs(totals.total.netLayerM2 - area) < 1e-7);
  final cut = new Orthographic(b, Cut(true, 200));
  Expect.equal(cut.faces.filter(f -> f.id == strip.id).length, 1);
  for (i in 0...4) {
    final x = 500 + i * 2150, z = -1500 + i * 200;
    Expect.equal(cut.pick(x, z + 1) ?? "", strip.id);
    Expect.that(cut.pick(x, z - 1) == null);
  }
  final cross = new Orthographic(b, Cut(true, 2500));
  Expect.equal(cross.pick(3900, -1250) ?? "", strip.id);
  Expect.that(cross.pick(4100, -1250) == null);
  final tight = plan.setLength("e7", "clearance", 0).unwrap();
  final zero = tight.building.earthworks?.stages ?? throw new Exception("Missing trench");
  Expect.that(Math.abs(zero.excavationM3 - area * 0.5) < 1e-7);
  Expect.that(Math.abs(zero.backfillM3) < 1e-7);
  final open = b.earthworks?.stages ?? throw new Exception("Missing trench");
  Expect.that(open.backfillM3 > 0 && Math.abs(open.foundationM3 - zero.foundationM3) < 1e-7);
  final finished = archkit.Authoring.foundationOption(plan, "e7", "earthworkStage", Text("finished")).unwrap();
  Expect.equal(finished.building.foundation?.key() ?? "", strip.key());
  Expect.that(Math.abs((finished.building.earthworks?.stages?.backfillM3 ?? -1) - open.backfillM3) < 1e-7);
  final flat = archkit.Authoring.foundationOption(plan, "e7", "gradeSite", Boolean(true)).unwrap();
  Expect.equal(flat.building.foundation?.bottom ?? 0, -500.0);
  Expect.that(Plan.load(source.replace("easting = -2m", "easting = 0m")).isErr());
  final y = Plan.load(source.replace('stripStepAxis = "x"', 'stripStepAxis = "y"')).unwrap();
  Expect.equal((y.building.foundation ?? throw new Exception("Missing Y strips")).transitions.length, 0);
  Expect.that(Math.abs((y.building.foundation?.volume() ?? 0) / 1e9 - area * 1.3) < 1e-7);
}

@:test function steppedPolygonGradeAndClearance():Void {
  final source = Embed.text("../../examples/stepped-polygon.hxon");
  final plan = Plan.load(source).unwrap();
  final work = plan.building.earthworks ?? throw new Exception("Missing stepped trench");
  // The concrete changes base at 1850. With 300 mm of working space
  // the lower excavation continues to 2150, including under the next run.
  final cut = work.section(true, 200);
  function at(x:Float, z:Float):Bool return cut.exists(s -> s.a.z == z && s.b.z == z
    && Math.min(s.a.x, s.b.x) <= x && Math.max(s.a.x, s.b.x) >= x);
  Expect.that(at(2000, -1500) && at(2200, -1300));
  final battered = archkit.Authoring.foundationOption(plan, "e7", "pitBatter", Number(0.5, "")).unwrap();
  final bank = battered.building.earthworks?.stages ?? throw new Exception("Missing battered excavation");
  final original = work.stages ?? throw new Exception("Missing initial quantities");
  Expect.that(bank.excavationM3 > original.excavationM3);
  Expect.that(Math.abs(bank.foundationM3 - original.foundationM3) < 1e-7);
  final axis = source.replace('stripStepAxis = "x"', 'stripStepAxis = "y"')
    .replace("easting = 10m northing = -2m elevation = -100mm", "easting = 10m northing = -2m elevation = -1300mm")
    .replace("easting = -2m northing = 7m elevation = -1300mm", "easting = -2m northing = 7m elevation = -100mm");
  final alongY = Plan.load(axis).unwrap();
  final strip = alongY.building.foundation ?? throw new Exception("Missing Y steps");
  Expect.equal(strip.transitions.length, 1);
  Expect.equal(strip.risers.length, 3);
  Expect.equal(strip.transitions[0], 2500.0);
  final section = new Orthographic(alongY.building, Cut(false, 4000));
  Expect.equal(section.pick(2450, strip.bottom + 1) ?? "", strip.id);
  Expect.that(section.pick(2550, strip.bottom + 1) == null);
}

@:test function polygonPadAtStep():Void {
  final source = Embed.text("../../examples/polygon-pad.hxon");
  final plan = Plan.load(source).unwrap();
  final b = plan.building;
  final strip = b.foundation ?? throw new Exception("Missing strip");
  final pad = b.pads[0];
  // The diagonal cuts a 1.2 m square symmetrically across the 200 mm step.
  // Half of the overlap is 1.1 m deep, the other half 0.9 m.
  final overlap = 1.2 * 0.6 * Math.sqrt(26) / 5;
  final net = 1.44 * 1.4 - overlap;
  Expect.that(Math.abs(pad.volume() / 1e9 - net) < 1e-7);
  final totals = new QuantitySchedule(b).summarize(new QuantityQuery(category: Foundations));
  Expect.that(Math.abs(totals.total.volumeM3 - strip.volume() / 1e9 - net) < 1e-7);
  final cut = new Orthographic(b, Cut(true, 2500));
  Expect.equal(cut.pick(3900, -1250) ?? "", strip.id);
  Expect.equal(cut.pick(4100, -1250) ?? "", pad.id);
  Expect.equal(cut.pick(3900, -1350) ?? "", pad.id);
  Expect.equal(cut.pick(3500, -300) ?? "", pad.id);
  final tight = plan.setLength("e7", "clearance", 0).unwrap().building;
  final work = tight.earthworks ?? throw new Exception("Missing excavation");
  final zero = work.stages ?? throw new Exception("Missing stages");
  // The grade averages -700 mm. Deduct the existing trench once.
  final buried = strip.area / 2e6 + 1.44 * 0.9 - overlap * 0.5;
  Expect.that(Math.abs(zero.excavationM3 - buried) < 1e-7);
  Expect.that(Math.abs(zero.foundationM3 - buried) < 1e-7);
  Expect.that(zero.backfillM3 < 1e-7 && work.outsideM2 < 1e-7);
  final open = b.earthworks?.stages ?? throw new Exception("Missing open dig");
  Expect.that(open.backfillM3 > 0 && Math.abs(open.foundationM3 - buried) < 1e-7);
  final finished = archkit.Authoring.foundationOption(plan, "e7", "earthworkStage", Text("finished")).unwrap();
  Expect.that(Math.abs((finished.building.earthworks?.stages?.backfillM3 ?? -1) - open.backfillM3) < 1e-7);
  final flat = Plan.load(source.replace('stripStepAxis = "x"', 'stripStepAxis = "off"')).unwrap().building;
  Expect.that(Math.abs(flat.pads[0].volume() / 1e9 - (1.44 * 1.4 - overlap * 0.3)) < 1e-7);
}

@:test function overlappingPolygonPads():Void {
  final source = Embed.text("../../examples/polygon-pad.hxon");
  final pair = source.replace('x = 4m\n    y = 2500mm', 'x = 3700mm\n    y = 2500mm').replace('  terrain "Site"',
    '  column "Second" #e8 { base = "10" top = "10" x = 4300mm y = 2500mm width = 300mm depth = 300mm pad = "yes" padThickness = 1400mm }\n  terrain "Site"');
  final wide = source.replace('padThickness =', 'padWidth = 1800mm padThickness =');
  for (axis in ["x", "y", "off"]) {
    final setting = 'stripStepAxis = "' + axis + '"';
    final a = Plan.load(pair.replace('stripStepAxis = "x"', setting)).unwrap().building;
    final b = Plan.load(wide.replace('stripStepAxis = "x"', setting)).unwrap().building;
    Expect.equal(a.pads.length, 2);
    Expect.that(Math.abs(a.pads[0].volume() + a.pads[1].volume() - b.pads[0].volume()) < 0.01);
    final dig = a.earthworks?.stages ?? throw new Exception("Missing dig");
    final single = b.earthworks?.stages ?? throw new Exception("Missing dig");
    Expect.that(Math.abs(dig.excavationM3 - single.excavationM3) < 1e-7);
    Expect.that(Math.abs(dig.backfillM3 - single.backfillM3) < 1e-7);
  }
}

@:test function polygonBearingOverrides():Void {
  final source = Embed.text("../../examples/polygon-bearing.hxon");
  final plan = Plan.load(source).unwrap();
  final b = plan.building;
  final strip = b.foundation ?? throw new Exception("Missing perimeter");
  // Two tees become uninterrupted straight runs around the 8 x 5 m perimeter.
  Expect.that(Math.abs(strip.area - 15600000) < 0.001);
  Expect.that(Math.abs(strip.volume() / 1e9 - 15.6) < 1e-7);
  Expect.equal(strip.risers.length, 6);
  final cut = new Orthographic(b, Cut(true, 2500));
  Expect.that(cut.pick(4000, -400) == null);
  Expect.equal(new Orthographic(b, Cut(true, 250)).pick(4500, -400) ?? "", strip.id);
  final tight = plan.setLength("e7", "clearance", 0).unwrap().building;
  final stages = tight.earthworks?.stages ?? throw new Exception("Missing dig");
  Expect.that(Math.abs(stages.excavationM3 - 7.8) < 1e-7 && stages.backfillM3 < 1e-7);
  final on = archkit.Authoring.foundationOption(plan, "b2", "bearing", Text("yes")).unwrap();
  Expect.equal((on.building.foundation ?? throw new Exception("Missing restored strips")).risers.length, 7);
  final auto = archkit.Authoring.foundationOption(on, "b2", "bearing", Text("auto")).unwrap();
  Expect.equal(auto.building.foundation?.key() ?? "", on.building.foundation?.key() ?? "");
  final other = archkit.Authoring.foundationOption(auto, "c4", "bearing", Text("no")).unwrap();
  Expect.equal(other.building.foundation?.key() ?? "", strip.key());
  Expect.that(archkit.Authoring.foundationOption(on, "c4", "bearing", Text("no")).isErr());
  Expect.that(archkit.Authoring.foundationOption(plan, "b2", "bearing", Text("invalid")).isErr());
  final copy = archkit.Authoring.storey(plan, "10", true).unwrap();
  Expect.equal(copy.levels[1].polygons[0].corners[1].bearing, "no");
  final restored = Plan.load(other.binding.document.source).unwrap();
  Expect.equal(restored.building.foundation?.key() ?? "", strip.key());
}

@:test function polygonFreeStripEnds():Void {
  final source = Embed.text("../../examples/polygon-room.hxon").replace("slab = 200mm",
    "slab = 200mm stripWidth = 600mm");
  var plan = Plan.load(source).unwrap();
  for (id in ["b2", "b3", "b4", "b5"]) plan = archkit.Authoring.foundationOption(plan, id, "bearing",
    Text("no")).unwrap();
  final single = plan.building.foundation ?? throw new Exception("Missing isolated strip");
  Expect.equal(single.area, 7600.0 * 600);
  final off = archkit.Authoring.foundationOption(plan, "b1", "bearing", Text("no")).unwrap();
  Expect.that(off.building.foundation == null);
  Expect.equal(off.levels[0].polygons[0].parts.length, 6);
}

@:test function polygonPartialBearing():Void {
  final source = Embed.text("../../examples/polygon-network.hxon").replace("slab = 200mm",
    "slab = 200mm stripWidth = 600mm");
  final plan = Plan.load(source).unwrap();
  // c4 coincides with the lower half of b2, ending at the angled divider.
  final partial = archkit.Authoring.foundationOption(plan, "c4", "bearing", Text("no")).unwrap();
  final b = partial.building;
  final strip = b.foundation ?? throw new Exception("Missing strip network");
  Expect.that(new Orthographic(b, Cut(true, 1500)).pick(5000, -400) == null);
  Expect.equal(new Orthographic(b, Cut(true, 5500)).pick(5000, -400) ?? "", strip.id);
  Expect.equal(new Orthographic(b, Cut(true, 3500)).pick(5000, -400) ?? "", strip.id);
  Expect.that(archkit.Authoring.foundationOption(partial, "b2", "bearing", Text("yes")).isErr());
  Expect.equal(partial.levels[0].polygons[0].parts[2].openings.length, 2);
}

@:test function polygonBearingAtPad():Void {
  final plan = Plan.load(Embed.text("../../examples/polygon-pad.hxon")).unwrap();
  final perimeter = archkit.Authoring.foundationOption(plan, "b2", "bearing", Text("no")).unwrap();
  final b = perimeter.setLength("e7", "clearance", 0).unwrap().building;
  // Removing the diagonal gives the entire 1.2 x 1.2 x 1.4 m pad back
  // to the column. Its pit now stands alone at an average 0.9 m depth.
  Expect.equal(b.pads[0].volume(), 2016000000.0);
  final cut = new Orthographic(b, Cut(true, 2500));
  Expect.equal(cut.pick(3900, -1250) ?? "", b.pads[0].id);
  final stages = b.earthworks?.stages ?? throw new Exception("Missing separate pit");
  Expect.that(Math.abs(stages.excavationM3 - (7.8 + 1.44 * 0.9)) < 1e-7);
  Expect.that(stages.backfillM3 < 1e-7);
  final restored = archkit.Authoring.foundationOption(perimeter, "b2", "bearing", Text("auto")).unwrap();
  Expect.equal(restored.building.pads[0].key(), plan.building.pads[0].key());
}

@:test function sharedBearingTool():Void {
  final source = Embed.text("../../examples/polygon-network.hxon").replace("slab = 200mm",
    "slab = 200mm stripWidth = 600mm");
  final plan = Plan.load(source).unwrap();
  function line(p:Plan, y:Int):archkit.BearingPlan
    return archkit.BearingPlan.pick(p.levels[0], 5000, y, 50) ?? throw new Exception("Missing span");
  final next = archkit.Authoring.setBearing(plan, line(plan, 1500), "no").unwrap();
  Expect.that(!line(next, 1500).included && line(next, 5000).included);
  Expect.that(new Orthographic(next.building, Cut(true, 1500)).pick(5000, -400) == null);
  final both = archkit.Authoring.setBearing(next, line(next, 5000), "no").unwrap();
  final saved = Plan.load(both.binding.document.source).unwrap();
  Expect.that(!line(saved, 1500).included && !line(saved, 5000).included);
  final copy = archkit.Authoring.storey(next, "10", true).unwrap();
  Expect.that(!(archkit.BearingPlan.pick(copy.levels[1], 5000, 1500, 50) ?? throw new Exception("Copy")).included);
  final reset = archkit.Authoring.setBearing(saved, line(saved, 1500), "auto").unwrap();
  Expect.that(line(reset, 1500).included && !line(reset, 5000).included);
  Expect.that(archkit.Authoring.setBearing(reset, line(plan, 5000), "no").isErr());
  Expect.that(archkit.BearingPlan.pick(plan.levels[0], 2500, 4000, 50) == null);
}

@:test function polygonRaft():Void {
  final source = Embed.text("../../examples/polygon-raft.hxon");
  final plan = Plan.load(source).unwrap();
  final b = plan.building;
  final raft = b.raft ?? throw new Exception("Missing polygon raft");
  // Parallel trapezoid offsets. East side has a 1:5 slope.
  function area(d:Float):Float return (5 + 2 * d) * (7.5 + d * (1 + Math.sqrt(26) / 5));
  final deck = area(0.2), rim = deck - area(-0.4);
  Expect.that(Math.abs(raft.area / 1e6 - deck) < 1e-7 && Math.abs(raft.edgeArea / 1e6 - rim) < 1e-7);
  final totals = new QuantitySchedule(b).summarize(new QuantityQuery(category: Foundations));
  Expect.that(Math.abs(totals.total.volumeM3 - deck * 0.25 - rim * 0.3) < 1e-7);
  final cut = new Orthographic(b, Cut(true, 2500));
  Expect.equal(cut.faces.filter(f -> f.id == raft.id).length, 1);
  Expect.equal(cut.pick(4000, -400) ?? "", raft.id);
  Expect.that(cut.pick(4000, -550) == null);
  Expect.equal(cut.pick(7650, -700) ?? "", raft.id);
  Expect.that(cut.pick(7750, -700) == null);
  final dig = b.earthworks?.stages ?? throw new Exception("Missing excavation");
  final space = area(0.5) * 0.15 + (area(0.5) - area(-0.7)) * 0.3;
  Expect.that(Math.abs(dig.excavationM3 - space) < 1e-7);
  Expect.that(Math.abs(dig.foundationM3 - deck * 0.15 - rim * 0.3) < 1e-7);
  Expect.that(Math.abs(dig.backfillM3 - space + dig.foundationM3) < 1e-7);
  final tight = plan.setLength("e7", "clearance", 0).unwrap();
  Expect.that((tight.building.earthworks?.stages?.backfillM3 ?? 1) < 1e-7);
  final flat = plan.setLength("10", "raftEdgeDrop", 0).unwrap();
  Expect.that(Math.abs((flat.building.raft?.volume() ?? 0) / 1e9 - deck * 0.25) < 1e-7);
  final sheet = archkit.Sheets.compose(plan, "f2").unwrap();
  Expect.that(drawingkit.SheetSvg.render(sheet).unwrap().contains("#c6cfd8"));
  final square = Plan.load(source.replace("x = 7m y = 5m", "x = 8m y = 5m")).unwrap();
  Expect.that(Math.abs((square.building.raft?.volume() ?? 0) / 1e9 - 15.876) < 1e-7);
  Expect.that(plan.setLength("10", "raftEdgeWidth", 4000).isErr());
}

@:test function generatedBearingTool():Void {
  final plan = Plan.load(Embed.text("../../examples/strip-foundations.hxon")).unwrap();
  function west(p:Plan):archkit.BearingPlan
    return archkit.BearingPlan.pick(p.levels[0], 0, 2000, 50) ?? throw new Exception("Missing west");
  final no = archkit.Authoring.setBearing(plan, west(plan), "no").unwrap();
  Expect.that(!west(no).included);
  final yes = archkit.Authoring.setBearing(no, west(no), "yes").unwrap();
  Expect.that(west(yes).included);
  Expect.equal(yes.binding.value.wall.length, no.binding.value.wall.length);
  Expect.equal(yes.building.foundation?.area ?? 0, plan.building.foundation?.area ?? -1);
}

@:test function courtyardPolygonRaft():Void {
  var text =
    'Building "Court" #1 { level "Ground" #10 { elevation = 0mm height = 3m slab = 200mm raftThickness = 250mm raftProjection = 200mm raftEdgeWidth = 600mm raftEdgeDrop = 300mm\n';
  var n = 0;
  for (r in [[0, 0, 10, 3], [0, 7, 10, 10], [0, 3, 3, 7], [7, 3, 10, 7]]) {
    text += 'polygonRoom "Room" #a${++n} { thickness = 200mm\n';
    for (p in [[r[0], r[1]], [r[2], r[1]], [r[2], r[3]], [r[0], r[3]]])
      text += 'corner "Wall" #a${++n} { x = ${p[0]}m y = ${p[1]}m }\n';
    text += '}\n';
  }
  final b = Plan.load(text + '} }').unwrap().building;
  final raft = b.raft ?? throw new Exception("Missing raft");
  Expect.that(Math.abs(raft.area / 1e6 - 95.2) < 1e-7);
  Expect.that(Math.abs(raft.edgeArea / 1e6 - 33.6) < 1e-7);
  final cut = new Orthographic(b, Cut(true, 5000));
  Expect.that(cut.pick(5000, -300) == null);
  Expect.equal(cut.pick(3100, -700) ?? "", raft.id);
  Expect.equal(cut.pick(6950, -700) ?? "", raft.id);
}
