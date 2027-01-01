import materia.framing.AssemblyPlan;
import materia.framing.AssemblyPlan.KitLimits;
import materia.framing.ProductionPlan.ProductionLimits;
import materia.framing.ResolvedFraming;
import materia.framing.WallGuide;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

function assembly(count:Int):AssemblyPlan {
  final frame =
    ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/housing-t2-m2.hxon"),
    extensions: MepAuthoring.extensions()).unwrap().building);
  return AssemblyPlan(frame, KitLimits(count:, revision: "M2-A01"), ProductionLimits());
}

@:test function wallGuideMatchesMatingPartsOnce():Void {
  final guide = WallGuide(assembly(24), "b1");
  Expect.equal(guide.members.length, 38);
  Expect.equal(guide.unlinked, 0);
  Expect.equal(guide.fixings.length, 141);
  final seen:Map<String, Bool> = [];
  for (f in guide.fixings) {
    Expect.that(!seen.exists(f.id));
    seen.set(f.id, true);
    Expect.equal(f.tags.length, f.group == "Base" ? 1 : 2);
    Expect.that(guide.members.exists(m -> f.tags.contains(m.tag) && m.step <= f.step));
  }
  for (i in 0...5) {
    Expect.equal(guide.members.count(m -> m.step == i + 1), [2, 18, 6, 12, 0][i]);
    Expect.equal(guide.fixings.count(f -> f.step == i + 1), [0, 36, 12, 24, 69][i]);
  }
  Expect.equal(guide.fixings.count(f -> f.group == "Base"), 19);
  Expect.that(guide.csv().contains("P141"));
  final html = guide.html();
  Expect.that(html.contains("M2-A01") && !html.contains("WALL_GUIDE_DATA"));
}

@:test function wallGuideUsesLocalAxesAndCurrentKits():Void {
  final plan = assembly(1);
  final guide = WallGuide(plan, "b2");
  Expect.equal(guide.host.kits.length, guide.members.length);
  Expect.that(guide.wall.vertical && guide.fixings.length > 0);
  for (f in guide.fixings) {
    final p = plan.checks.borePoint(f.id) ?? throw Exception(f.id);
    Expect.equal(f.along, p.y - guide.wall.bottom());
    Expect.equal(f.across, guide.wall.x - p.x);
    for (tag in f.tags) Expect.that(tag.endsWith("-1"));
  }
  var failed = false;
  try WallGuide(plan, "missing") catch (_:Exception) failed = true;
  Expect.that(failed);
}
