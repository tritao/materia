import framingkit.ResolvedFraming;
import framingkit.authoring.FramingPipeline;
import framingkit.authoring.SteelLayout;
import framingkit.authoring.SteelLayout.SteelRules;
import std.test.Expect;

function source():String return Embed.text("../../examples/automatic-perimeter.hxon");
function layout(text:String):SteelLayout {
  final plan = FramingPipeline.load(text).unwrap();
  return SteelLayout.preview(plan, new SteelRules("c2", "c1", "c3", "", true, true)).unwrap();
}

@:test function directPerimeter():Void {
  for (mode in ["strip", "raft"]) {
    final text = mode == "strip" ? source() : source().replace("stripWidth = 600mm\n    stripDepth = 300mm",
      "raftThickness = 180mm");
    final p = layout(text);
    Expect.equal(p.audit.errors, 0);
    final support = p.frame.foundationSupport ?? throw new Exception("Missing concrete");
    Expect.equal(support.mode, mode);
    Expect.equal(p.supports.reviews.length, mode == "strip" ? 2 : 1);
    Expect.equal(p.anchors.length > 20, true);
    for (a in p.anchors) {
      Expect.equal(a.concrete() && a.supportId == support.id && a.run.wall.steelBase == mode, true);
      Expect.equal(support.covers(a.x, a.y), true);
      Expect.equal(a.run.storey.id, "10");
    }
    final updated = p.accept(p.base, p.rules).unwrap().binding.document.source;
    final restored = new ResolvedFraming(FramingPipeline.load(updated).unwrap().building);
    Expect.equal(restored.anchors.length, p.anchors.length);
    Expect.equal(restored.anchors.exists(a -> a.run.wall.id == "a2"), mode == "raft");
    Expect.equal(p.audit.findings.exists(f -> f.code == "NO_FOUNDATION_PATH" && f.host == "b1"), false);
  }
}

@:test function perimeterExclusions():Void {
  final strip = "stripWidth = 600mm\n    stripDepth = 300mm";
  final gap = layout(source().replace(strip, strip + " slab = 180mm"));
  Expect.equal(gap.anchors.length, 7);
  Expect.equal(gap.anchors.exists(a -> a.run.wall.steelBase == "strip"), false);
  Expect.equal(gap.supports.reviews.exists(r -> r.wall == "b1" && r.reason.contains("180 mm below")), true);
  final shallow = layout(source().replace(strip, "stripWidth = 600mm stripDepth = 100mm"));
  Expect.equal(shallow.anchors.length, 0);
  final edge = layout(source().replace(strip, "raftThickness = 180mm raftProjection = 0mm"));
  Expect.equal(edge.anchors.length, 7);
  Expect.equal(edge.anchors.exists(a -> a.run.wall.id != "a2"), false);
  final opted = layout(source().replace('face = "north"', 'face = "north" steelBase = "none"'));
  Expect.equal(opted.anchors.exists(a -> a.run.wall.id == "b2"), false);
  final anchored = layout(source()).candidate.binding.document.source;
  Expect.equal(FramingPipeline.load(anchored.replace(strip, strip + " slab = 180mm")).isErr(), true);
  Expect.equal(FramingPipeline.load(anchored.replace(strip, "raftThickness = 180mm")).isErr(), true);
}

@:test function concreteSeamsAndRimDepth():Void {
  final strip = "stripWidth = 600mm\n    stripDepth = 300mm";
  final p = layout(source().replace(strip, "raftThickness = 90mm raftEdgeDrop = 250mm"));
  final s = p.frame.foundationSupport ?? throw new Exception("Missing mat");
  Expect.equal(s.covers(0, 0), true);
  Expect.equal(s.covers(-140, 100), true);
  Expect.equal(s.covers(-141, 100), false);
  Expect.equal(s.covers(2000, 2100), false);
  Expect.equal(p.anchors.exists(a -> a.run.wall.id == "a2"), false);
  final band = layout(source()).frame.foundationSupport ?? throw new Exception("Missing strip");
  Expect.equal(band.covers(0, 300), true);
  Expect.equal(band.covers(260, 300), false);
  Expect.equal(band.covers(2000, 2100), false);
}
