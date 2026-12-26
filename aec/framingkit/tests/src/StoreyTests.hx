import framingkit.authoring.SteelLayout;
import framingkit.authoring.SteelLayout.SteelRules;
import framingkit.ResolvedFraming;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

function source():String return Embed.text("../../examples/automatic-storeys.hxon");
function layout(text:String):SteelLayout {
  final plan = FramingPipeline.load(text).unwrap();
  return SteelLayout.preview(plan, new SteelRules("c2", "c1", "c3", "", true, true)).unwrap();
}

@:test function continuousStoreys():Void {
  final p = layout(source());
  Expect.equal(p.supports.reviews.length, 0);
  Expect.equal(p.anchors.filter(a -> a.run.wall.id == "a3").length, 7);
  final path = p.audit.route("a3/bottom-track-end");
  final steps = p.audit.steps("a3/bottom-track-end");
  Expect.equal(steps.length, path.length);
  for (i in 0...steps.length) {
    final step = steps[i];
    Expect.equal(step.from, i == 0 ? "a3/bottom-track-end" : path[i - 1]);
    Expect.equal(step.to, path[i]);
    Expect.equal(p.audit.borePoint(step.fastener) != null, true);
    Expect.equal(p.audit.memberAxis(step.from).length, 2);
  }
  Expect.equal(steps.exists(s -> s.fastener.contains("/bearing/")), true);
  Expect.equal(steps[steps.length - 1].fastener.contains("/base/"), true);
  Expect.equal(path.exists(id -> id.startsWith("slab-d2/joist/")), true);
  Expect.equal(path.exists(id -> id.startsWith("slab-d2/rim/")), true);
  Expect.equal(path.exists(id -> id.endsWith("/top-track")), true);
  Expect.equal(path[path.length - 1], p.frame.foundationSupport?.id ?? throw new Exception("Missing raft"));
  Expect.equal(new ResolvedFraming(p.base.building).bearings.length, 0);
  Expect.equal(p.bearings.length, 18);
  Expect.equal(p.audit.errors, 0);
  Expect.equal(p.audit.findings.exists(f -> f.code == "NO_FOUNDATION_PATH" || f.code == "FLOOR_SUPPORT"), false);
  final restored =
    new ResolvedFraming(FramingPipeline.load(p.accept(p.base,
    p.rules).unwrap().binding.document.source).unwrap().building);
  Expect.equal(restored.bearings.length, 18);
}

@:test function incompleteRimsStayUnmodified():Void {
  final p = layout(source().replace('face = "north"', 'face = "north" bearing = "no"'));
  Expect.equal(p.bearings.length, 0);
  Expect.equal(p.candidate.binding.document.source.contains("frameFixing"), false);
  Expect.equal(p.supports.reviews.exists(r -> r.reason.contains("end rim")), true);
  Expect.equal(p.audit.route("a3/bottom-track-end").length, 0);
  final scoped = SteelLayout.preview(FramingPipeline.load(source()).unwrap(),
    new SteelRules("c2", "c1", "c3", "20", true, true)).unwrap();
  Expect.equal(scoped.bearings.length, 0);
  Expect.equal(scoped.audit.findings.exists(f -> f.code == "FLOOR_SUPPORT"), true);
  final off = SteelLayout.preview(FramingPipeline.load(source()).unwrap(),
    new SteelRules("c2", "c1", "c3", "", true, false)).unwrap();
  Expect.equal(off.frame.bearings.length, 0);
}

@:test function retainExplicitRim():Void {
  final p = layout(source());
  final saved = p.candidate.binding.document.source;
  final partial = saved.split("\n").filter(line -> !line.contains('rim = "end"')).join("\n");
  final next = layout(partial);
  Expect.equal(next.anchors.length, 0);
  Expect.equal(next.bearings.length, 9);
  Expect.equal(next.bearings.exists(b -> b.spec.rim != "end"), false);
  Expect.equal(next.frame.bearings.length, 18);
  Expect.equal(next.accept(next.base, next.rules).isOk(), true);
  Expect.equal(SteelLayout.preview(p.candidate, p.rules).isErr(), true);
}

@:test function transverseDeck():Void {
  final p = layout(source().replace('joistSpacing = 300mm', 'joistSpacing = 300mm joistAxis = "x"'));
  Expect.equal(p.bearings.length, 14);
  Expect.equal(p.audit.errors, 0);
  Expect.equal(p.bearings.exists(b -> b.spec.target == "b1" || b.spec.target == "b2"), false);
}

@:test function incompleteRivetRow():Void {
  // Both rim centres sit above steel. The final stations extend past the supporting tracks.
  final p = layout(source().replace('space "Deck" #d2 { use = "work" width = 5400mm',
    'space "Deck" #d2 { use = "work" width = 6600mm'));
  Expect.equal(p.supports.reviews.exists(r -> r.reason.contains("No clear contact")), true);
  Expect.equal(p.frame.bearings.length, 0);
  Expect.equal(p.candidate.binding.document.source.contains("frameFixing"), false);
  Expect.equal(p.audit.errors, 0);
}

@:test function unanchoredSupports():Void {
  final p = layout(source().replace(" raftThickness = 180mm", ""));
  Expect.equal(p.bearings.length, 18);
  Expect.equal(p.audit.route("a3/bottom-track-end").length, 0);
  Expect.equal(p.audit.findings.exists(f -> f.code == "NO_FOUNDATION_PATH" && f.host == "a3"), true);
}

@:test function headerAndReturnFit():Void {
  final p = layout(source());
  Expect.equal(p.audit.reviews, 0);
  Expect.equal(p.audit.findings.filter(f -> f.code == "JUNCTION_SPACER" && f.severity == "info").length, 8);
  final run = p.frame.walls.find(r -> r.wall.id == "b1") ?? throw new Exception("Missing entry");
  final header = run.schedule.find(e -> e.member.component.id == "d1/header") ?? throw new Exception("Missing header");
  final shifted = header.operations.filter(o -> o.flangeLift() > 0);
  Expect.equal(shifted.length, 2);
  for (op in shifted) {
    Expect.equal(op.flangeLift(), 2.0);
    final post = run.schedule.find(e -> e.member.component.id == op.mate) ?? throw new Exception("Missing cripple");
    final mate = post.operations.find(o -> o.bore?.id == op.bore?.id) ?? throw new Exception("Missing stud hole");
    Expect.equal(mate.station >= 8, true);
    Expect.equal(Math.abs(header.member.centerZ() + op.flangeLift() - post.member.component.base - mate.station)
      < 0.001, true);
  }
  final branch = p.frame.walls.find(r -> r.rivets.exists(pin -> pin.junctionShim > 0))
    ?? throw new Exception("Missing return");
  final pin = branch.rivets.find(r -> r.junctionShim > 0) ?? throw new Exception("Missing shim");
  var index = 0;
  while (branch.rivets[index].id != pin.id) index++;
  for (invalid in [pin.with(junctionShim: 0), pin.with(junctionShim: 2)]) {
    branch.rivets[index] = invalid;
    final audit = new framingkit.ConnectionAudit(p.frame);
    Expect.equal(audit.findings.exists(f -> f.code == "JUNCTION_FIT" && f.connection == pin.id), true);
    Expect.equal(audit.findings.filter(f -> f.code == "JUNCTION_SPACER").length, 7);
  }
}

@:test function constrainedHeader():Void {
  final p = layout(source().replace('face = "south"', 'face = "south" assembly = "c2" steelEdgeDistance = 16mm'));
  Expect.equal(p.audit.findings.filter(f -> f.code == "UNRESOLVED_FLANGE" && f.connection == "d1/header").length, 2);
}

@:test function absentJointKeepsItsInspectionPoint():Void {
  final frame =
    new ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/junction-foundation.hxon")).unwrap().building);
  final id = "a4/fastener/tee/a2/1";
  final expected = new framingkit.ConnectionAudit(frame).borePoint(id) ?? throw new Exception("Missing tee hole");
  for (run in frame.walls) {
    final index = run.rivets.map(pin -> pin.id).indexOf(id);
    if (index >= 0) run.rivets.splice(index, 1);
    for (entry in run.schedule) {
      final i = entry.operations.map(op -> op.bore?.id ?? "").indexOf(id);
      if (i >= 0) entry.operations.splice(i, 1);
    }
  }
  final broken = new framingkit.ConnectionAudit(frame);
  Expect.equal(broken.borePoint(id) == null, true);
  final at = broken.fixingPoint(id) ?? throw new Exception("Missing expected tee station");
  Expect.equal(Math.abs(at.x - expected.x) + Math.abs(at.y - expected.y) + Math.abs(at.z - expected.z) < 0.001, true);
  Expect.equal(broken.findings.exists(f -> f.code == "MISSING_FASTENER" && f.connection == id && f.member != ""), true);
}

@:test function inspectConcreteRoute():Void {
  final frame =
    new ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/beam-to-pad.hxon")).unwrap().building);
  final audit = new framingkit.ConnectionAudit(frame);
  final steps = audit.steps("slab-a2/rim/start");
  Expect.equal(steps.length, 3);
  for (step in steps) {
    Expect.equal(audit.memberAxis(step.from).length, 2);
    Expect.equal(audit.fixingPoint(step.fastener) != null, true);
  }
}
