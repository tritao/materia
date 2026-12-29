import materia.arch.Authoring;
import materia.arch.Plan;
import std.test.Expect;

function flow(plan:Plan):materia.terrain.Drainage {
  final d = plan.building.drainage ?? throw Exception("Missing runoff");
  var total = d.trappedM2;
  for (out in d.outlets) total += out.areaM2;
  Expect.that(Math.abs(total - 168) < 0.00001);
  return d;
}

@:test function siteDrainage():Void {
  final source = Embed.text("../../examples/site-drainage.hxon");
  final plan = Plan.load(source).unwrap();
  final d = flow(plan);
  Expect.equal(d.lows.length, 1);
  Expect.equal(d.lows[0].point.z, -3600.0);
  Expect.that(d.trappedM2 > 0 && d.trappedM2 < 168);
  Expect.that(d.channelM > 14 && d.channelM < 14.2);
  final drained = Authoring.foundationOption(plan, "e7", "drainOutlets", Text("a70 a74")).unwrap();
  Expect.equal(flow(drained).trappedM2, 0.0);
  Expect.that(Authoring.foundationOption(plan, "e7", "showRunoff", Boolean(false)).unwrap().building.drainage == null);
  for (bad in ["a70 a71", "a72 a76", "a72 bogus", "a72", "a72 a71; a72 a75"])
    Expect.that(Plan.load(source.replace("a72 a71 a70", bad)).isErr());
}

@:test function finishedDrainage():Void {
  final source = Embed.text("../../examples/terrace.hxon");
  final base = Plan.load(source).unwrap();
  Expect.that(base.building.drainage == null);
  final plan = Authoring.foundationOption(base, "e7", "showRunoff", Boolean(true)).unwrap();
  final d = flow(plan);
  final finished = flow(Authoring.foundationOption(plan, "e7", "earthworkStage", Text("finished")).unwrap());
  Expect.equal(d.trappedM2, finished.trappedM2);
  Expect.equal(d.nodes.length, finished.nodes.length);
  for (n in d.nodes) {
    if (n.next >= 0) {
      final p = n.point;
      final q = d.nodes[n.next].point;
      Expect.that(p.x != q.x || p.y != q.y);
      Expect.that(q.z <= p.z + 0.0001);
    }
  }
  final flat = flow(Plan.load(source.replace('platformEdge = "retained"', 'platformEdge = "retained" showRunoff = true')
    .replace("slopeY = -1.5", "slopeY = 0")).unwrap());
  Expect.that(flat.lows.length > 0);
}

@:test function naturalOutlets():Void {
  final source = Embed.text("../../examples/site-drainage.hxon")
    .replace('drainChannels = "a72 a71 a70"', '')
    .replace('drainOutlets = "a70"', '')
    .replace("elevation = 97m", "elevation = 100m");
  final d = flow(Plan.load(source).unwrap());
  Expect.equal(d.lows.length, 0);
  Expect.equal(d.outlets.length, 1);
  Expect.equal(d.outlets[0].areaM2, 168.0);
  final level = flow(Plan.load(source.replace("showRunoff = true",
    "showRunoff = true gradeSite = true gradeLevel = 0mm")).unwrap());
  Expect.equal(level.lows.length, 0);
  // Grading can add vertices where cut changes to fill.
  Expect.that(level.nodes.exists(n -> n.next >= 0));
  for (n in level.nodes) {
    final p = n.point;
    Expect.equal(n.outlet, p.x == -3000 || p.x == 11000 || p.y == -3500 || p.y == 8500);
    var at = n;
    var hops = 0;
    while (at.next >= 0 && hops++ < level.nodes.length) at = level.nodes[at.next];
    Expect.that(at.outlet);
  }
}

@:test function roofToSite():Void {
  final source = Embed.text("../../examples/roof-to-site.hxon");
  function drop(plan:Plan):materia.bim.core.RoofDrainage.DownpipeEnd
    return plan.building.roofs[0].trim[0].runs[0].discharge ?? throw Exception("Missing pipe discharge");
  final plan = Plan.load(source).unwrap();
  final pipe = drop(plan);
  Expect.that(pipe.surveyed);
  Expect.that(Math.abs(pipe.foot.y + 165) < 0.0001);
  Expect.that(Math.abs(pipe.foot.z - (-200 + pipe.foot.y * 0.1)) < 0.0001);
  Expect.equal(pipe.destination(), "Channel → Outlet Outfall");
  Expect.equal(pipe.route[0].surveyId, "a71");
  final direct = Plan.load(source.replace('drainChannels = "a71 a70"', '')
    .replace('drainOutlets = "a70"', 'drainOutlets = "a71"')).unwrap();
  Expect.equal(drop(direct).destination(), "Outlet Channel head");
  final noDrain = source.replace('drainChannels = "a71 a70"', '').replace('drainOutlets = "a70"', '');
  final trapped = Plan.load(noDrain.replace("99.65m", "99.1m").replace("99.4m", "99.6m")).unwrap();
  Expect.equal(drop(trapped).destination(), "Low point Channel head");
  final hidden = Authoring.foundationOption(plan, "e7", "showRunoff", Boolean(false)).unwrap();
  Expect.equal(drop(hidden).route.length, 0);
  Expect.equal(drop(hidden).foot.z, pipe.foot.z);
  final level = Plan.load(source.replace("showRunoff = true",
    "gradeSite = true gradeLevel = -500mm showRunoff = false")).unwrap();
  Expect.that(Math.abs(drop(level).foot.z + 400) < 0.0001);
  final offset = Plan.load(source.replace("overhang = 0mm", "overhang = 500mm")).unwrap();
  Expect.equal(drop(offset).foot.z, pipe.foot.z);
  final outside = Plan.load(source.replace("originN = 0m", "originN = 30m")).unwrap();
  Expect.equal(drop(outside).foot.z, 100.0);
  Expect.that(!drop(outside).surveyed && drop(outside).route.length == 0);
  final bare = Plan.load(Embed.text("../../examples/scuppers.hxon")).unwrap();
  Expect.equal(drop(bare).foot.z, 100.0);
  final change = plan.building.roofs[0].trim[1].volume() - bare.building.roofs[0].trim[1].volume();
  Expect.that(Math.abs(change - (100 - pipe.foot.z) * (80 * 80 - 76 * 76)) < 0.01);
}

@:test function drainageWarnings():Void {
  final site = Embed.text("../../examples/site-drainage.hxon");
  final normal = Plan.load(site).unwrap();
  final checks = normal.building.drainageIssues;
  Expect.equal(checks.count(c -> c.kind == "trapped"), 1);
  Expect.that(!checks.exists(c -> c.kind == "crossing"));
  final incoming = checks.find(c -> c.kind == "foundation" && c.from.x == 4000 && c.from.y == 8500)
    ?? throw Exception("Missing incoming flow at north raft edge");
  Expect.equal(incoming.y, 8200.0);
  final clash = Authoring.foundationOption(normal, "e7", "drainChannels", Text("a77 a74")).unwrap();
  final crossing = clash.building.drainageIssues.find(c -> c.kind == "crossing")
    ?? throw Exception("Channel crossing not detected");
  Expect.equal(crossing.y, 8120.0);
  Expect.that(!clash.building.drainageIssues.exists(c -> c.kind == "foundation" && c.from.x == 4000
    && c.from.y == 8500));
  Expect.equal(Authoring.foundationOption(clash, "e7", "showRunoff",
    Boolean(false)).unwrap().building.drainageIssues.length, 0);
  final source = Embed.text("../../examples/roof-to-site.hxon");
  Expect.equal(Plan.load(source).unwrap().building.drainageIssues.length, 0);
  final outside = Plan.load(source.replace("originN = 0m", "originN = 30m")).unwrap();
  Expect.that(outside.building.drainageIssues.exists(c -> c.kind == "disconnected"
    && c.message.contains("Outside survey")));
  final trapped = Plan.load(source.replace('drainChannels = "a71 a70"', '').replace('drainOutlets = "a70"', '')
    .replace("99.65m", "99.1m").replace("99.4m", "99.6m")).unwrap();
  Expect.that(trapped.building.drainageIssues.exists(c -> c.kind == "trappedPipe"));
}

@:test function graphicalDrainage():Void {
  final source = Embed.text("../../examples/site-drainage.hxon");
  final base = Plan.load(source).unwrap();
  final start = materia.arch.DrainageEdit.begin(base, 1).unwrap().pick("a77").unwrap();
  Expect.that(start.next.contains("a74"));
  Expect.that(start.pick("a78").isErr());
  Expect.that(start.pick("a70").isErr());
  Expect.that(start.pick("a77").isErr());
  final path = start.pick("a74").unwrap();
  Expect.that(path.preview.building.drainageIssues.exists(i -> i.kind == "crossing"));
  Expect.equal(base.binding.document.source, source);
  Expect.that(path.back().unwrap().preview == base);
  final saved = Plan.load(path.preview.binding.document.source).unwrap();
  Expect.equal(saved.binding.value.terrain[0].drainChannels, "a72 a71 a70; a77 a74");
  final edit = materia.arch.DrainageEdit.begin(saved, 0).unwrap();
  Expect.equal(edit.clear().unwrap().preview.binding.value.terrain[0].drainChannels, "a77 a74");
  final shorter = edit.back().unwrap();
  Expect.equal(shorter.preview.binding.value.terrain[0].drainChannels, "a72 a71; a77 a74");
  final outlets = materia.arch.DrainageEdit.begin(base, -1).unwrap();
  Expect.that(outlets.pick("a71").isErr());
  final drained = outlets.pick("a74").unwrap();
  Expect.equal(flow(Plan.load(drained.preview.binding.document.source).unwrap()).trappedM2, 0.0);
  Expect.equal(flow(drained.pick("a74").unwrap().preview).trappedM2, flow(base).trappedM2);
  Expect.equal(outlets.clear().unwrap().preview.binding.value.terrain[0].drainOutlets, "");
}

@:test function channelSections():Void {
  final source = Embed.text("../../examples/channel-section.hxon");
  final plan = Plan.load(source).unwrap();
  function work(p:Plan):materia.terrain.Earthworks return p.building.earthworks
    ?? throw Exception("Missing channel cut");
  function close(actual:Float, expected:Float):Void {
    if (!actual.isFinite()
      || Math.abs(actual - expected) > 1e-6) {
      throw Exception('Expected $expected, got $actual');
    }
  }
  // 14 m on plan, 5% longitudinal fall. Verify the actual surface and a transverse section.
  final bank = work(plan);
  close(bank.channelM3, 14 * 0.3 * (0.4 + 0.3));
  close(bank.cutM3, bank.channelM3);
  close(bank.balanceM3(), bank.channelM3);
  close(bank.sample(1000, 2500)?.point?.z ?? 0, -1100);
  close(bank.sample(1000, 2850)?.point?.z ?? 0, -950);
  close(bank.sample(1000, 3050)?.point?.z ?? 0, -800);
  final section = materia.bim.core.Orthographic(plan.building, Cut(false, 1000));
  Expect.that(section.proposed.exists(s -> Math.abs(s.z + 1100) < 1e-6 && Math.abs(s.endZ + 1100) < 1e-6));
  Expect.that(section.ground.exists(s -> Math.abs(s.z + 800) < 1e-6));
  final rect = Authoring.foundationOption(plan, "e7", "channelBatter", Number(0, "")).unwrap();
  final walls = work(rect);
  close(walls.channelM3, 14 * 0.4 * 0.3);
  close(walls.sample(1000, 2850)?.point?.z ?? 0, -800);
  for (side in [2300, 2700]) {
    Expect.that(walls.section(false,
      1000).exists(s -> Math.abs(s.a.y - side) < 1e-6 && Math.abs(s.b.y - side) < 1e-6 && Math.abs(s.b.z - s.a.z) > 1));
  }
  final wider = rect.setLength("e7", "channelWidth", 600).unwrap();
  close(work(Plan.load(wider.binding.document.source).unwrap()).channelM3, 14 * 0.6 * 0.3);
  final short = materia.arch.DrainageEdit.begin(plan, 0).unwrap().back().unwrap().preview;
  close(work(short).channelM3, bank.channelM3 / 2);
  final hidden = Authoring.foundationOption(plan, "e7", "showRunoff", Boolean(false)).unwrap();
  Expect.that(hidden.building.drainage == null);
  close(work(hidden).channelM3, bank.channelM3);
  final off = Authoring.foundationOption(plan, "e7", "cutChannels", Boolean(false)).unwrap();
  Expect.that(off.building.earthworks == null);
  close(flow(off).channelM, flow(plan).channelM);
  final boundary = Plan.load(source.replace("a75 a74 a73", "a72 a71 a70")).unwrap();
  close(work(boundary).channelM3, bank.channelM3 / 2);
  final raised = Plan.load(source.replace("99.95m", "100.05m")).unwrap();
  close(work(raised).sample(4000, 2500)?.point?.z ?? 0, -850);
  for (bad in [
    source.replace("channelBatter = 1", "channelBatter = -1"),
    source.replace("channelWidth = 400mm", "channelWidth = 0mm"),
    source.replace("channelDepth = 300mm", "channelDepth = -1mm")
  ]) {
    Expect.that(Plan.load(bad).isErr());
  }
}

@:test function channelJunctions():Void {
  final source = Embed.text("../../examples/channel-section.hxon");
  final plan = Plan.load(source).unwrap();
  final site = plan.building.terrain ?? throw Exception("Missing terrain");
  final channel = [site.vertices[5], site.vertices[4], site.vertices[3]];
  final profile = materia.terrain.ChannelCut.ChannelProfile(400, 300, 0);
  // Overlapping profiles must never double the volume.
  final cut = materia.terrain.ChannelCut.create([channel, channel], profile).unwrap();
  final union = materia.terrain.Earthworks.create(site, [], null, null, null, {channels: cut}).unwrap();
  Expect.that(Math.abs(union.channelM3 - 1.68) < 1e-6);
  final turn = Plan.load(Embed.text("../../examples/site-drainage.hxon")
    .replace('drainChannels = "a72 a71 a70"', 'cutChannels = true drainChannels = "a75 a74 a71"').replace("97m",
    "100m")).unwrap();
  final work = turn.building.earthworks ?? throw Exception("Missing bend");
  Expect.that(work.channelM3 > 0 && work.channelM3.isFinite());
  final dig = Plan.load(source.replace("cutChannels = true", "excavate = true cutChannels = true")).unwrap();
  final finalGrade = Authoring.foundationOption(dig, "e7", "earthworkStage", Text("finished")).unwrap();
  for (p in [dig, finalGrade]) {
    final stage = p.building.earthworks ?? throw Exception("Missing earthwork stage");
    Expect.that(stage.stages != null && Math.abs(stage.channelM3 - 2.94) < 1e-6);
    Expect.that(Math.abs((stage.sample(1000, 2500)?.point?.z ?? 0) + 1100) < 1e-6);
  }
}

@:test function channelClashes():Void {
  // The axis at Y=2500 misses the raft at Y=3800 and exterior at Y=3880.
  final source = Embed.text("../../examples/channel-section.hxon");
  function model(width:Int, batter:Int, datum:String):Plan
    return Plan.load(source.replace("channelWidth = 400mm", "channelWidth = " + width + "mm")
      .replace("channelBatter = 1", "channelBatter = " + batter).replace("100.6m", datum)).unwrap();
  function count(plan:Plan, kind:String):Int return plan.building.drainageIssues.count(i -> i.kind == kind);
  final tangent = model(2600, 0, "100.4m");
  Expect.equal(count(tangent, "channelFoundation"), 0);
  final edge = model(2700, 0, "100.4m");
  Expect.equal(count(edge, "channelFoundation"), 1);
  Expect.equal(count(edge, "channelBuilding"), 0);
  final banks = model(2400, 1, "100.4m");
  Expect.equal(count(banks, "channelFoundation"), 1);
  Expect.equal(count(banks, "channelBuilding"), 1);
  final hit = banks.building.drainageIssues.find(i -> i.kind == "channelFoundation")
    ?? throw Exception("Missing physical hit");
  Expect.that(hit.y > 3800 && hit.y < 4000);
  final section = materia.bim.core.Orthographic(banks.building, Cut(false, 1000));
  Expect.that(section.channelConflicts.exists(c -> c.concrete));
  for (c in section.channelConflicts) {
    if (c.concrete) {
      for (p in c.path)
        Expect.that(p.y >= 3799.999 && p.y <= 4000.001 && p.z >= -750.001 && p.z <= -199.999);
    }
  }
  Expect.equal(materia.bim.core.Orthographic(banks.building, Cut(true, 2500)).channelConflicts.length, 0);
  Expect.equal(materia.bim.core.Orthographic(banks.building, Cut(false, 8000)).channelConflicts.length, 0);
  final below = model(2400, 1, "102m");
  Expect.equal(count(below, "channelFoundation"), 0);
  Expect.equal(count(below, "channelBuilding"), 1);
  final above = model(2400, 1, "99m");
  Expect.equal(count(above, "channelFoundation"), 0);
  final shallow = model(3000, 0, "99.5m");
  Expect.equal(count(shallow, "channelFoundation"), 0);
  final deeper = shallow.setLength("e7", "channelDepth", 600).unwrap();
  Expect.equal(count(deeper, "channelFoundation"), 1);
  final narrower = banks.setLength("e7", "channelWidth", 400).unwrap();
  Expect.equal(count(narrower, "channelFoundation"), 0);
  Expect.equal(count(narrower, "channelBuilding"), 0);
  final edited = materia.arch.DrainageEdit.begin(banks, 0).unwrap().clear().unwrap();
  Expect.equal(count(edited.preview, "channelFoundation"), 0);
  Expect.equal(count(Plan.load(banks.binding.document.source).unwrap(), "channelFoundation"), 1);
}

@:test function channelFootings():Void {
  final source = Embed.text("../../examples/channel-section.hxon")
    .replace("raftThickness = 250mm", "")
    .replace("raftProjection = 200mm", "")
    .replace("raftEdgeWidth = 600mm", "")
    .replace("raftEdgeDrop = 300mm", "")
    .replace("100.6m", "100.2m").replace("channelWidth = 400mm", "channelWidth = 2000mm");
  final strip = Plan.load(source.replace("slab = 200mm",
    "slab = 200mm stripWidth = 600mm stripDepth = 500mm")).unwrap();
  Expect.that(strip.building.drainageIssues.exists(i -> i.message.contains("strip footing")));
  final pad = Plan.load(source.replace("slab = 200mm", "slab = 200mm padFootings = true")
    .replace('terrain "Survey"',
    'column "Porch" #c8 { base = "10" top = "10" x = 1m y = 4100mm width = 300mm depth = 300mm } terrain "Survey"'))
    .unwrap();
  Expect.that(pad.building.drainageIssues.exists(i -> i.message.contains("pad footing")));
  Expect.that(!pad.building.drainageIssues.exists(i -> i.kind == "channelBuilding"));
  final excavation = Authoring.foundationOption(pad, "e7", "excavate", Boolean(true)).unwrap();
  final finished = Authoring.foundationOption(excavation, "e7", "earthworkStage", Text("finished")).unwrap();
  for (p in [excavation, finished])
    Expect.equal(p.building.drainageIssues.count(i -> i.kind == "channelFoundation"), 1);
}

@:test function channelWallBase():Void {
  final source = Embed.text("../../examples/channel-section.hxon")
    .replace("showRunoff = true",
    'gradeSite = true boundedGrade = true platformEdge = "retained" platformRings = "-1000,3200 3000,3200 3000,6200 -1000,6200" wallBase = true wallToe = 600mm showRunoff = true');
  final plan = Plan.load(source).unwrap();
  final short = Authoring.foundationOption(plan, "e7", "wallToe", Number(50, "length")).unwrap();
  Expect.that(!short.building.drainageIssues.exists(i -> i.message.contains("retaining wall base")));
  for (p in [plan, Authoring.foundationOption(plan, "e7", "earthworkStage", Text("finished")).unwrap()])
    Expect.equal(p.building.drainageIssues.count(i -> i.message.contains("retaining wall base")), 1);
}

/** A platform's outline cuts the whole terrain, so it also splits channels it stays clear of. */
@:test function channelBesidePlatform():Void {
  final source = Embed.text("../../examples/site-drainage.hxon");
  function graded(settings:String):Result<Plan, String>
    return Plan.load(source.replace("showRunoff = true", "gradeSite = true boundedGrade = true showRunoff = true "
      + settings));
  function message(result:Result<Plan, String>):String return switch result {
    case Ok(_): "";
    case Err(text): text;
  }
  final base = Plan.load(source).unwrap();
  final plan = graded("").unwrap();
  final d = flow(plan);
  Expect.that(plan.building.earthworks != null);
  Expect.that(Math.abs(d.channelM - flow(base).channelM) < 1e-6);
  Expect.that(d.nodes.exists(n -> n.channel && n.surveyId == ""));
  _ = graded('platformEdge = "retained"').unwrap();
  // A steep bank ends before the channel. A flatter one buries it.
  _ = graded('platformEdge = "batter" platformBatter = 1').unwrap();
  Expect.equal(message(graded('platformEdge = "batter"')), "Channel must fall downhill to S");

  // Cutting the channel itself removes the same soil along the split edges as along whole ones.
  function cut(p:Plan):Float
    return Authoring.foundationOption(p, "e7", "cutChannels",
      Boolean(true)).unwrap().building.earthworks?.channelM3 ?? 0;
  Expect.that(cut(base) > 0 && Math.abs(cut(plan) - cut(base)) < 1e-6);

  // The editor still offers the next survey point over a split edge.
  final edit = materia.arch.DrainageEdit.begin(plan, 0).unwrap().back().unwrap();
  Expect.equal(edit.ids.join(" "), "a72 a71");
  Expect.that(edit.next.contains("a70"));

  // A platform over the channel still refuses it, by the name of the point.
  Expect.equal(message(graded("platformY = -4m platformX = 2m platformWidth = 1m")),
    "Channel crosses a vertical grade edge before SW");
  Expect.equal(message(Plan.load(source.replace("showRunoff = true", "gradeSite = true showRunoff = true"))),
    "Channel must fall downhill to S");
}

@:test function drainageNames():Void {
  final source = Embed.text("../../examples/site-drainage.hxon");
  final issues = Plan.load(source).unwrap().building.drainageIssues;
  Expect.that(issues.exists(i -> i.message == "Trapped runoff at C · 126 m²"));
  Expect.that(issues.exists(i -> i.message == "Runoff from N enters foundation footprint"));
  final clash = Plan.load(source.replace("a72 a71 a70", "a77 a74")).unwrap().building.drainageIssues;
  Expect.equal(clash.count(i -> i.message == "Channel from N crosses building"), 1);
}
