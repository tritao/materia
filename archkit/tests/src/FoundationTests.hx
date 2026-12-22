import archkit.Plan;
import bimkit.core.Orthographic;
import bimkit.core.QuantitySchedule;
import bimkit.core.QuantityQuery;
import std.test.Expect;

@:test function stripFoundations():Void {
  final source = Embed.text("../../examples/strip-foundations.hxd");
  final plan = Plan.load(source).unwrap();
  final b = plan.building;
  final strip = b.foundation ?? throw new Exception("Missing strip");
  // 26 m perimeter, plus the 4.4 m clear span between two tees.
  Expect.equal(strip.area,18240000.0);
  final totals = new QuantitySchedule(b).summarize(new QuantityQuery(category:Foundations));
  Expect.equal(totals.rows[0].name,"Concrete");
  Expect.equal(totals.total.volumeM3,5.472);
  final section = new Orthographic(b,Cut(true,2500));
  Expect.equal(section.pick(4000,-400) ?? "",strip.id);
  Expect.that(section.pick(2000,-400) == null && section.pick(4000,-501) == null);
  Expect.equal(new Orthographic(b,Cut(false,1200)).pick(0,-400) ?? "",strip.id);
  final moved = plan.setLength("a2","width",5000).unwrap();
  Expect.equal(moved.building.foundation?.area ?? 0.0,19440000.0);
  Expect.equal(new Orthographic(moved.building,Cut(true,2500)).pick(9000,-400) ?? "",strip.id);
  final excluded = archkit.Authoring.foundationOption(plan,"c1","bearing",Text("no")).unwrap();
  Expect.equal(excluded.building.foundation?.area ?? 0.0,15600000.0);
  final auto = Plan.load(source.replace('bearing = "yes"','bearing = "auto"')).unwrap();
  Expect.equal(auto.building.foundation?.area ?? 0.0,15600000.0);
  final wider = archkit.Authoring.foundationOption(plan,"10","stripWidth",Number(800,"length")).unwrap();
  Expect.equal(wider.building.foundation?.area ?? 0.0,24160000.0);
  Expect.that(Plan.load(source.replace("600mm","100mm")).isErr());
  Expect.that(Plan.load(source.replace("300mm","0mm")).isErr());
  Expect.that(Plan.load(source.replace("600mm","0mm")).unwrap().building.foundation == null);
}

@:test function padFootings():Void {
  final source = Embed.text("../../examples/pad-footings.hxd");
  final plan = Plan.load(source).unwrap();
  final b = plan.building;
  Expect.equal(b.pads.length,3);
  Expect.equal(b.pads[1].volume(),989000000.0);
  final totals = new QuantitySchedule(b).summarize(new QuantityQuery(category:Foundations));
  Expect.that(Math.abs(totals.total.volumeM3-2.141) < 0.000001);
  final section = new Orthographic(b,Cut(true,1500));
  Expect.equal(section.pick(4000,-200) ?? "","c2:derived:pad");
  Expect.equal(section.pick(4700,-800) ?? "","c2:derived:pad");
  Expect.that(section.pick(4700,-200) == null);
  final moved = plan.setLength("c1","x",1500).unwrap().setLength("c1","width",400).unwrap();
  Expect.equal(moved.building.pads[0].footprint.west,850.0);
  Expect.equal(moved.building.pads[0].volume(),624000000.0);
  final excluded = archkit.Authoring.foundationOption(plan,"c1","pad",Text("no")).unwrap();
  Expect.equal(excluded.building.pads.length,2);
  final off = archkit.Authoring.foundationOption(plan,"10","padFootings",Boolean(false)).unwrap();
  Expect.equal(off.building.pads.length,0);
  final single = archkit.Authoring.foundationOption(off,"c2","pad",Text("yes")).unwrap();
  Expect.equal(Plan.load(single.binding.document.source).unwrap().building.pads.length,1);
  Expect.that(plan.setLength("c2","padWidth",450).isErr());
  Expect.that(plan.setLength("c2","pedestalHeight",-50).isErr());
}

@:test function stripPadIntersection():Void {
  final source = Embed.text("../../examples/strip-foundations.hxd");
  final b = Plan.load(source.replace('  section "A"',
    '  column "Edge" #e7 { base = "10" top = "10" x = 400mm y = 2500mm width = 300mm depth = 300mm pad = "yes" }\n  section "A"')).unwrap().building;
  // 500 mm of the pad meets the strip over its top 300 mm only.
  Expect.equal(b.pads[0].volume(),396000000.0);
  final totals = new QuantitySchedule(b).summarize(new QuantityQuery(category:Foundations));
  Expect.that(Math.abs(totals.total.volumeM3-5.868) < 0.000001);
  final section = new Orthographic(b,Cut(true,2500));
  Expect.equal(section.pick(100,-400) ?? "","10:derived:strip");
  Expect.equal(section.pick(100,-550) ?? "","e7:derived:pad");
}

@:test function raftFoundation():Void {
  final source = Embed.text("../../examples/raft-foundation.hxd");
  final plan = Plan.load(source).unwrap();
  final b = plan.building;
  final raft = b.raft ?? throw new Exception("Missing raft");
  Expect.equal(raft.footprint.length,1);
  Expect.equal(raft.edges.length,4);
  Expect.equal(raft.area,45360000.0);
  Expect.equal(raft.edgeArea,15120000.0);
  Expect.equal(raft.bottom,-750.0);
  final totals = new QuantitySchedule(b).summarize(new QuantityQuery(category:Foundations));
  Expect.equal(totals.total.volumeM3,15.876);
  Expect.equal(totals.total.netLayerM2,45.36);
  Expect.equal(totals.total.elements.length,1);
  final section = new Orthographic(b,Cut(true,2500));
  Expect.equal(section.faces.filter(f -> f.id == raft.id).length,1);
  Expect.equal(section.pick(4000,-400) ?? "",raft.id);
  Expect.that(section.pick(4000,-500) == null);
  Expect.equal(section.pick(-150,-740) ?? "",raft.id);
  Expect.equal(new Orthographic(b,Cut(false,3000)).pick(5100,-600) ?? "",raft.id);
  final page = archkit.Sheets.compose(plan,"f2").unwrap();
  Expect.that(drawingkit.SheetSvg.render(page).unwrap().contains("#c6cfd8"));
  final moved = plan.setLength("a2","width",5000).unwrap();
  Expect.equal(moved.building.raft?.area ?? 0.0,50760000.0);
  final flat = archkit.Authoring.foundationOption(plan,"10","raftEdgeDrop",Number(0,"length")).unwrap();
  Expect.equal(flat.building.raft?.volume() ?? 0.0,11340000000.0);
  final off = flat.setLength("10","raftThickness",0).unwrap();
  Expect.that(off.building.raft == null);
  Expect.that(plan.setLength("10","raftProjection",-1).isErr());
  Expect.that(plan.setLength("10","raftEdgeWidth",0).isErr());
  Expect.that(archkit.Authoring.foundationOption(plan,"10","stripWidth",Number(600,"length")).isErr());
  final wide = plan.setLength("10","raftEdgeWidth",3000).unwrap();
  Expect.equal(wide.building.raft?.edgeArea ?? 0.0,raft.area);
}

@:test function raftCourtyard():Void {
  final plan = Plan.load('Building "Court" #1 {
    level "Ground" #10 {
      elevation = 0m height = 3m slab = 0mm
      raftThickness = 200mm raftProjection = 0mm raftEdgeWidth = 500mm raftEdgeDrop = 200mm
      space "S" #a1 { use = "work" width = 8m depth = 2m }
      space "N" #a2 { use = "work" width = 8m depth = 2m y = 6m }
      space "W" #a3 { use = "work" width = 2m depth = 4m y = 2m }
      space "E" #a4 { use = "work" width = 2m depth = 4m y = 2m x = 6m }
    }
  }').unwrap();
  final raft = plan.building.raft ?? throw new Exception("Missing raft");
  Expect.equal(raft.area,48000000.0);
  Expect.equal(raft.edgeArea,24000000.0);
  final cut = new Orthographic(plan.building,Cut(true,4000));
  Expect.that(cut.pick(4000,-100) == null && cut.pick(1000,-300) == null);
  Expect.equal(cut.pick(1750,-300) ?? "",raft.id);
}

@:test function steppedStrips():Void {
  final text = Embed.text("../../examples/stepped-strips.hxd");
  final plan = Plan.load(text).unwrap();
  final b = plan.building;
  final strip = b.foundation ?? throw new Exception("Missing stepped strip");
  // Four equal 2150 mm bands on a 10% slope. The footprint is symmetric,
  // so its mean thickness is (1100 + 500)/2 = 800 mm.
  Expect.equal(strip.transitions.length,3);
  Expect.equal(strip.transitions[0],1850.0);
  Expect.equal(strip.bottom,-1300.0);
  Expect.equal(strip.volume(),18240000.0*800);
  final totals = new QuantitySchedule(b).summarize(new QuantityQuery(category:Foundations));
  Expect.equal(totals.total.netLayerM2,18.24);
  Expect.equal(totals.total.volumeM3,14.592);
  final cut = new Orthographic(b,Cut(true,200));
  Expect.equal(cut.faces.filter(f -> f.id == strip.id).length,1);
  for (i in 0...4) {
    final x = 500+i*2150, z = -1300+i*200;
    Expect.equal(cut.pick(x,z+1) ?? "",strip.id);
    Expect.that(cut.pick(x,z-1) == null);
  }
  final finished = archkit.Authoring.foundationOption(plan,"e7","earthworkStage",Text("finished")).unwrap();
  Expect.equal(finished.building.foundation?.key() ?? "",strip.key());
  final open = b.earthworks ?? throw new Exception("Missing excavation");
  final closed = finished.building.earthworks ?? throw new Exception("Missing finished terrain");
  Expect.that(open.stages != null && open.stages.backfillM3 > 0);
  Expect.that(Math.abs(open.balanceM3()-closed.balanceM3()) < 1e-8);
  final flat = archkit.Authoring.foundationOption(plan,"e7","gradeSite",Boolean(true)).unwrap();
  Expect.equal(flat.building.foundation?.volume() ?? 0,18240000.0*300);
  final switched = archkit.Authoring.foundationOption(plan,"10","stripStepAxis",Text("off")).unwrap();
  Expect.equal(switched.building.foundation?.bottom ?? 0,-500.0);
  final changed = plan.setLength("10","stripStepRise",100).unwrap();
  final saved = Plan.load(changed.binding.document.source).unwrap();
  final revised = saved.building.foundation ?? throw new Exception("Missing revised strip");
  Expect.that(revised.key() != strip.key());
  // Neighbours are deepened to limit the rise between runs to 100 mm.
  Expect.equal(new Orthographic(saved.building,Cut(true,200)).pick(7900,-999) ?? "",strip.id);
  Expect.that(plan.setLength("10","stripStepRun",0).isErr());
  Expect.that(plan.setLength("10","stripEmbedment",-1).isErr());
  Expect.that(plan.setLength("e7","originE",4000).isErr());
  Expect.that(Plan.load(text.replace('stripStepAxis = "x"','stripStepAxis = "z"')).isErr());
  Expect.that(Plan.load(Embed.text("../../examples/strip-foundations.hxd").replace('stripWidth =','stripStepAxis = "x" stripWidth =')).isErr());
}

@:test function steppedStripSurveyChanges():Void {
  final source = Embed.text("../../examples/stepped-strips.hxd");
  final text = source.replace('stripStepAxis = "x"','stripStepAxis = "y"')
    .replace('easting = 10m northing = -2m elevation = 100mm','easting = 10m northing = -2m elevation = -1100mm')
    .replace('easting = -2m northing = 7m elevation = -1100mm','easting = -2m northing = 7m elevation = 100mm');
  final plan = Plan.load(text).unwrap();
  final strip = plan.building.foundation ?? throw new Exception("Missing Y steps");
  Expect.equal(strip.transitions.length,1);
  final cut = new Orthographic(plan.building,Cut(false,0));
  Expect.equal(cut.pick(0,strip.bottom+50) ?? "",strip.id);
  Expect.that(cut.pick(4900,strip.bottom+50) == null);
  final dip = source.replace('    surveyPoint "SW"','    surveyPoint "Dip" #a75 { easting = 4m northing = 2m elevation = -2m }\n    surveyPoint "SW"');
  final low = Plan.load(dip).unwrap();
  Expect.equal(low.building.foundation?.bottom ?? 0,-2300.0);
  final raised = low.setLength("a75","elevation",-1000).unwrap();
  Expect.that((raised.building.foundation?.bottom ?? 0) > -2300);
  final padPlan = Plan.load(source.replace('  section "A"',
    '  column "Edge" #e9 { base = "10" top = "10" x = 400mm y = 2500mm width = 300mm depth = 300mm pad = "yes" }\n  section "A"')).unwrap();
  // All 400 mm of pad depth within the 500 mm overlap belong to the strip.
  Expect.equal(padPlan.building.pads[0].volume(),336000000.0);
}
