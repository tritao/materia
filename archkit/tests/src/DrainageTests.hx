import archkit.Plan;
import archkit.Authoring;
import std.test.Expect;

function flow(plan:Plan):terrainkit.Drainage {
  final d = plan.building.drainage ?? throw new Exception("Missing runoff");
  var total = d.trappedM2;
  for (out in d.outlets) total += out.areaM2;
  Expect.that(Math.abs(total-168) < 0.00001);
  return d;
}

@:test function siteDrainage():Void {
  final source = Embed.text("../../examples/site-drainage.hxd");
  final plan = Plan.load(source).unwrap();
  final d = flow(plan);
  Expect.equal(d.lows.length,1);
  Expect.equal(d.lows[0].point.z,-3600.0);
  Expect.that(d.trappedM2 > 0 && d.trappedM2 < 168);
  Expect.that(d.channelM > 14 && d.channelM < 14.2);
  final drained = Authoring.foundationOption(plan,"e7","drainOutlets",Text("a70 a74")).unwrap();
  Expect.equal(flow(drained).trappedM2,0.0);
  Expect.that(Authoring.foundationOption(plan,"e7","showRunoff",Boolean(false)).unwrap().building.drainage == null);
  for (bad in ["a70 a71","a72 a76","a72 bogus","a72","a72 a71; a72 a75"])
    Expect.that(Plan.load(source.replace("a72 a71 a70",bad)).isErr());
}

@:test function finishedDrainage():Void {
  final source = Embed.text("../../examples/terrace.hxd");
  final base = Plan.load(source).unwrap();
  Expect.that(base.building.drainage == null);
  final plan = Authoring.foundationOption(base,"e7","showRunoff",Boolean(true)).unwrap();
  final d = flow(plan);
  final finished = flow(Authoring.foundationOption(plan,"e7","earthworkStage",Text("finished")).unwrap());
  Expect.equal(d.trappedM2,finished.trappedM2);
  Expect.equal(d.nodes.length,finished.nodes.length);
  for (n in d.nodes) if (n.next >= 0) {
    final p = n.point, q = d.nodes[n.next].point;
    Expect.that(p.x != q.x || p.y != q.y);
    Expect.that(q.z <= p.z+0.0001);
  }
  final flat = flow(Plan.load(source.replace('platformEdge = "retained"','platformEdge = "retained" showRunoff = true')
    .replace("slopeY = -1.5","slopeY = 0")).unwrap());
  Expect.that(flat.lows.length > 0);
}

@:test function naturalOutlets():Void {
  final source = Embed.text("../../examples/site-drainage.hxd")
    .replace('drainChannels = "a72 a71 a70" drainOutlets = "a70"','')
    .replace("elevation = 97m","elevation = 100m");
  final d = flow(Plan.load(source).unwrap());
  Expect.equal(d.lows.length,0);
  Expect.equal(d.outlets.length,1);
  Expect.equal(d.outlets[0].areaM2,168.0);
  final level = flow(Plan.load(source.replace("showRunoff = true","showRunoff = true gradeSite = true gradeLevel = 0mm")).unwrap());
  Expect.equal(level.lows.length,0);
  // Grading can add vertices where cut changes to fill.
  Expect.that(level.nodes.exists(n -> n.next >= 0));
  for (n in level.nodes) {
    final p = n.point;
    Expect.equal(n.outlet,p.x == -3000 || p.x == 11000 || p.y == -3500 || p.y == 8500);
    var at = n, hops = 0;
    while (at.next >= 0 && hops++ < level.nodes.length) at = level.nodes[at.next];
    Expect.that(at.outlet);
  }
}
