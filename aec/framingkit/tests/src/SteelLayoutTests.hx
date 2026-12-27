import framingkit.ResolvedFraming;
import framingkit.WallClash;
import framingkit.WallClash.JunctionPart;
import framingkit.authoring.FramingPipeline;
import framingkit.authoring.SteelEdit;
import framingkit.authoring.SteelLayout;
import framingkit.authoring.SteelLayout.SteelRules;
import framingkit.authoring.SteelTemplates;
import std.test.Expect;

function source():String return Embed.text("../../examples/automatic-walls.hxon");

@:test function buildingPreview():Void {
  final original = source().replace('face = "north"', 'face = "north" steelFlangeSide = "positive"');
  final plan = FramingPipeline.load(original).unwrap();
  final defaults = SteelLayout.preview(plan, new SteelRules("c2", "c1", "c3")).unwrap();
  Expect.equal(defaults.skipped, 1);
  Expect.equal(defaults.changed.exists("b2"), false);
  final rules = new SteelRules("c2", "c1", "c3", "", true);
  final preview = SteelLayout.preview(plan, rules).unwrap();
  Expect.equal(preview.walls.length, 6);
  Expect.equal(preview.changed.get("a2") ?? "", "c1");
  Expect.equal(preview.changed.get("a3") ?? "", "c3");
  Expect.equal(preview.changed.get("b1") ?? "", "c2");
  Expect.equal(preview.members > 0 && preview.cuts.exists("C150S41") && preview.finishes.exists("Gypsum"), true);
  Expect.equal(plan.binding.document.source, original);
  final floor = new SteelRules("c2", "c1", "c3", "10", true);
  Expect.equal(preview.accept(plan, floor).isErr(), true);
  Expect.equal(preview.accept(FramingPipeline.load(source()).unwrap(), rules).isErr(), true);
  final updated = preview.accept(plan, rules).unwrap();
  Expect.equal(updated.levels[0].walls.exists(w -> w.id == "b1" && w.openings.length == 1), true);
  Expect.equal(updated.levels[0].walls.exists(w -> w.id == "b2" && w.fastening?.flangeSide == "positive"), true);
  Expect.equal(SteelLayout.preview(updated, rules).isErr(), true);
  final ground = SteelLayout.preview(plan, floor).unwrap();
  Expect.equal(ground.walls.length, 5);
  Expect.equal(ground.candidate.levels[1].walls[0].assembly.id, "e0");
  Expect.equal(SteelLayout.preview(plan, new SteelRules("missing", "", "")).isErr(), true);
  Expect.equal(SteelLayout.preview(plan, new SteelRules("", "", "", "bad")).isErr(), true);
}

@:test function remapKeepsOverrides():Void {
  final plan = FramingPipeline.load(source()).unwrap();
  final framed = SteelTemplates.apply(plan, ["a2"], "c1").unwrap();
  final spaced = SteelTemplates.spacing(framed, "a2", 500).unwrap();
  final moved = SteelEdit.move(spaced, "a2", "end-start/stud/1", "end-end", 450).unwrap();
  Expect.equal(SteelLayout.preview(moved, new SteelRules("", "c3", "")).isErr(), true);
  final rules = new SteelRules("", "c3", "", "10", true);
  final remap = SteelLayout.preview(moved, rules).unwrap();
  final result = FramingPipeline.load(remap.accept(moved, rules).unwrap().binding.document.source).unwrap();
  final divider = result.levels[0].walls.find(w -> w.id == "a2") ?? throw new Exception("Missing divider");
  Expect.equal(divider.assembly.id, "c3");
  Expect.equal(divider.studSpacing, 500);
  Expect.equal(divider.studOverrides[0].along ?? 0, 450);
  final resized = result.setLength("a2", "endX", 4700).unwrap();
  final after = resized.levels[0].walls.find(w -> w.id == "a2") ?? throw new Exception("Missing resized divider");
  Expect.equal(after.studOverrides[0].along ?? 0, 450);
}

@:test function classificationAndConflicts():Void {
  final plan = FramingPipeline.load(source()).unwrap();
  final wall = plan.levels[0].walls.find(w -> w.id == "b1") ?? throw new Exception("Missing exterior");
  Expect.equal(SteelLayout.category(wall.with(neighbor: "a4")), "Interior");
  Expect.equal(SteelLayout.category(wall.with(neighbor: "a4", bearing: "yes")), "Bearing");
  final local = source().replace('assembly = "e0"\n      startX',
    'assembly = "c2"\n      steelTrack = "U153S41"\n      startX');
  final existing = FramingPipeline.load(local).unwrap();
  final rules = new SteelRules("c2", "c1", "c3", "", true);
  Expect.equal(SteelLayout.preview(existing, rules).isErr(), true);
  Expect.equal(existing.binding.document.source, local);
}

@:test function junctionStudConstraints():Void {
  final plan = FramingPipeline.load(source().replace("studSpacing = 400mm", "studSpacing = 600mm")).unwrap();
  final rules = new SteelRules("", "c1", "", "10");
  final key = "end-start/stud/6";
  final hit = new WallClash(new JunctionPart("a2", key), new JunctionPart("b2", "end-start"), 1);
  function obstacle(frame:ResolvedFraming, changed:Map<String, String>):Array<WallClash> {
    final run = frame.walls.find(r -> r.wall.id == "a2") ?? throw new Exception("No divider");
    final stud = run.schedule.find(e -> e.member.component.id == key) ?? throw new Exception("No sixth stud");
    return stud.member.component.along >= 3600 ? [hit] : [];
  }
  final fixed = SteelLayout.preview(plan, rules, obstacle).unwrap();
  Expect.equal(fixed.clashes.length, 0);
  Expect.equal(fixed.adjustments.length, 1);
  final updated = fixed.accept(plan, rules).unwrap();
  final wall = updated.levels[0].walls.find(w -> w.id == "a2") ?? throw new Exception("No divider");
  Expect.equal(wall.studOverrides[0].along ?? 0, 3590);
  final locked = SteelLayout.preview(updated, new SteelRules("", "c3", "", "10", true), (_, _) -> [hit]).unwrap();
  Expect.equal(locked.clashes.length, 1);
  Expect.equal(locked.adjustments.length, 0);
  Expect.equal(locked.accept(updated, locked.rules).isErr(), true);
  final tight = new WallClash(new JunctionPart("a2", "end-start/stud/2"), hit.b, 1);
  var checks = 0;
  final blocked = SteelLayout.preview(plan, rules, (_, _) -> {
    checks++;
    return [tight];
  }).unwrap();
  Expect.equal(checks, 1);
  Expect.equal(blocked.accept(plan, rules).isErr(), true);
}

@:test function flangeRepairAndManualSettings():Void {
  final plan = FramingPipeline.load(source()).unwrap();
  final rules = new SteelRules("c2", "", "", "10", true);
  function obstacle(frame:ResolvedFraming, changed:Map<String, String>):Array<WallClash> {
    final run = frame.walls.find(r -> r.wall.id == "b2") ?? throw new Exception("No north wall");
    final pin = run.rivets.find(p -> p.id.startsWith("b2/fastener/flange/") && p.second == "end-start")
      ?? throw new Exception("No end fixing");
    return pin.dy > 0
      ? [] : [new WallClash(new JunctionPart("b2", pin.second, pin.id), new JunctionPart("b1", "end-start"), 5)];
  }
  final fixed = SteelLayout.preview(plan, rules, obstacle).unwrap();
  Expect.equal(fixed.adjustments.length, 1);
  Expect.equal(fixed.accept(plan,
    rules).unwrap().levels[0].walls.exists(w -> w.id == "b2" && w.fastening?.flangeSide == "positive"), true);
  final locked = FramingPipeline.load(source().replace('face = "north"',
    'face = "north" steelFlangeSide = "negative"')).unwrap();
  final stopped = SteelLayout.preview(locked, rules, obstacle).unwrap();
  Expect.equal(stopped.clashes.length, 1);
  Expect.equal(stopped.accept(locked, rules).isErr(), true);
  final skip = SteelLayout.preview(plan, new SteelRules("c2", "", "", "10"), obstacle).unwrap();
  Expect.equal(skip.adjustments.length, 0);
  Expect.equal(skip.clashes.length, 1);
}

@:test function reversedNestedRivets():Void {
  final plan = FramingPipeline.load(source().replace('steelCore = 153mm',
    'steelCore = 153mm steelRowSide = "mate"')).unwrap();
  final layout = SteelLayout.preview(plan, new SteelRules("c2", "", "", "10", true)).unwrap();
  Expect.equal(layout.audit.errors, 0);
  final branch = layout.frame.walls.find(r -> r.wall.face == "east") ?? throw new Exception("No return");
  final pin = branch.rivets.find(p -> p.secondHost == "b2") ?? throw new Exception("No corner fastener");
  Expect.equal(pin.jointOffset, 1.5);
  for (i in 0...branch.rivets.length) {
    if (branch.rivets[i].id == pin.id) branch.rivets[i] = pin.with(jointOffset: 0);
  }
  Expect.equal(new framingkit.ConnectionAudit(layout.frame).findings.exists(f -> f.code == "WALL_MISMATCH"), true);
}
