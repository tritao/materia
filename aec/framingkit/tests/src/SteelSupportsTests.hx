import framingkit.authoring.SteelLayout;
import framingkit.authoring.SteelLayout.SteelRules;
import framingkit.ResolvedFraming;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

function sample():String return Embed.text("../../examples/automatic-walls.hxon");

@:test function automaticBases():Void {
  final plan = FramingPipeline.load(sample()).unwrap();
  final rules = new SteelRules("c2", "c1", "c3", "", true, true);
  final layout = SteelLayout.preview(plan, rules).unwrap();
  Expect.equal(layout.audit.errors, 0);
  Expect.equal(layout.anchors.length, 7);
  Expect.equal(layout.anchors.exists(a -> !a.concrete() || a.run.wall.id != "a2"), false);
  Expect.equal(layout.supports.reviews.length, 5);
  Expect.equal(layout.supports.reviews.exists(r -> r.wall == "a3" && r.reason.contains("#a2")), true);
  Expect.equal(layout.accept(plan, new SteelRules("c2", "c1", "c3", "", true)).isErr(), true);
  final reopened = FramingPipeline.load(layout.accept(plan, rules).unwrap().binding.document.source).unwrap();
  Expect.equal(new ResolvedFraming(reopened.building).anchors.length, 7);
  Expect.equal(plan.binding.document.source, sample());
}

@:test function existingAndDisabled():Void {
  final plan = FramingPipeline.load(sample()).unwrap();
  final mapping = new SteelRules("", "c1", "", "10");
  final framed = SteelLayout.preview(plan, mapping).unwrap().candidate;
  final rules = new SteelRules("", "c1", "", "10", true, true);
  final fix = SteelLayout.preview(framed, rules).unwrap();
  Expect.equal(fix.walls.length, 1);
  Expect.equal(fix.skipped, 4);
  Expect.equal(fix.anchors.length, 7);
  final accepted = fix.accept(framed, rules).unwrap();
  Expect.equal(SteelLayout.preview(accepted, rules).isErr(), true);
  Expect.equal(SteelLayout.preview(framed, new SteelRules("", "c1", "", "10", false, true)).isErr(), true);
  final explicit = FramingPipeline.load(framed.binding.document.source.replace('partition "Divider" #a2 {',
    'partition "Divider" #a2 { steelBase = "none"')).unwrap();
  final untouched = SteelLayout.preview(explicit, rules).unwrap();
  Expect.equal(untouched.supports.reviews.length, 1);
  Expect.equal(untouched.accept(explicit, rules).isErr(), true);
  Expect.equal(untouched.candidate.binding.document.source, explicit.binding.document.source);
  final thin = FramingPipeline.load(sample().replace("slab = 180mm", "slab = 90mm")).unwrap();
  final noBase = SteelLayout.preview(thin, rules).unwrap();
  Expect.equal(noBase.anchors.length, 0);
  Expect.equal(noBase.supports.reviews.length, 1);
}

@:test function floorAttachmentProposals():Void {
  final input = Embed.text("../../examples/wall-floor.hxon")
    .replace('wallContribution = "lgs-90"', 'wallContribution = "lgs-90" steelPreset = "C90S41"')
    .replace(' steelBase = "floor"', '');
  for (s in [input, input.replace("south", "west").replace("north", "east")]) {
    final plan = FramingPipeline.load(s).unwrap();
    final rules = new SteelRules("e1", "", "", "10", true, true);
    final layout = SteelLayout.preview(plan, rules).unwrap();
    Expect.equal(layout.walls.length, 4);
    Expect.equal(layout.anchors.length, 16);
    Expect.equal(layout.anchors.exists(a -> a.concrete()), false);
    Expect.equal(layout.audit.errors, 0);
    Expect.equal(layout.frame.walls.exists(r -> r.wall.steelBase != "floor"), false);
    Expect.equal(layout.anchors.exists(a -> !layout.frame.floors
      .exists(f -> f.schedule.exists(e -> e.operations.exists(op -> op.bore?.id == a.id)))), false);
    Expect.equal(new ResolvedFraming(plan.building).anchors.length, 0);
  }
}

@:test function incompleteRowDoesNotDrill():Void {
  final plan = FramingPipeline.load(sample()).unwrap();
  final layout = SteelLayout.preview(plan, new SteelRules("", "c1", "", "10")).unwrap();
  final run = layout.frame.walls.find(r -> r.wall.id == "a2") ?? throw new Exception("Missing divider");
  final slab = run.storey.slabs[0];
  final partial = new bimkit.core.Slab(slab.id, slab.space, slab.thickness, slab.part.with(width: 3000));
  final pocket = new bimkit.core.Slab(slab.id, slab.space, slab.thickness, slab.part,
    cuts: [new bimkit.core.Slab.ThresholdPocket(3500, 1800, 1200, 600, 30)]);
  for (panel in [partial, pocket]) {
    final reserved = layout.frame.anchors.copy();
    final branch = run.with(storey: run.storey.with(slabs: [panel]));
    Expect.equal(framingkit.BaseAnchor.suggest(layout.frame, branch, reserved).isErr(), true);
    Expect.equal(reserved.length, 0);
    Expect.equal(run.schedule.exists(e -> e.operations.exists(op -> (op.bore?.id ?? "").startsWith("a2/base/"))),
      false);
  }
}

@:test function implicitFloorWallsAndExistingBases():Void {
  final input = Embed.text("../../examples/wall-floor.hxon")
    .replace('wallContribution = "lgs-90"', 'wallContribution = "lgs-90" steelPreset = "C90S41"')
    .replace('exterior = "e0"', 'exterior = "e1"');
  final plan = FramingPipeline.load(input).unwrap();
  final rules = new SteelRules("e1", "", "", "10", true, true);
  final layout = SteelLayout.preview(plan, rules).unwrap();
  Expect.equal(layout.walls.length, 2);
  Expect.equal(layout.anchors.length, 8);
  Expect.equal(layout.frame.anchors.length, 16);
  Expect.equal(layout.audit.errors, 0);
  for (old in new ResolvedFraming(plan.building).anchors)
    Expect.equal(layout.frame.anchors.exists(a -> a.id == old.id && a.x == old.x && a.y == old.y), true);
  final saved = layout.accept(plan, rules).unwrap().binding.document.source;
  Expect.equal(saved.split('steelBase = "floor"').length, 5);
  Expect.equal(saved.split('assembly = "e1"').length, input.split('assembly = "e1"').length);
}
