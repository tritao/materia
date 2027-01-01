import materia.framing.AssemblyPlan;
import materia.framing.AssemblyPlan.KitLimits;
import materia.framing.HouseManual;
import materia.framing.ProductionPlan.ProductionLimits;
import materia.framing.ResolvedFraming;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

@:test function manualIndexesSharedJointsOnce():Void {
  final frame =
    ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/housing-t2-m2.hxon"),
    extensions: MepAuthoring.extensions()).unwrap().building);
  final plan = AssemblyPlan(frame, KitLimits(revision: "M2-A01"), ProductionLimits());
  final book = HouseManual(plan);
  Expect.equal(book.walls.length, 18);
  Expect.equal(book.unlinked, 0);
  Expect.equal(book.joints.length, 1874);
  final ids:Map<String, Bool>= [];
  final tags:Map<String, Bool>= [];
  for (j in book.joints) {
    Expect.that(!ids.exists(j.id) && j.code != "Review");
    ids.set(j.id, true);
    for (tag in j.tags) tags.set(tag, true);
    if (j.tags.length == 4) Expect.equal(j.hosts.length, 2);
  }
  for (k in plan.kits) {
    for (i in 0...k.pieces.length) Expect.that(tags.exists(k.tag(i)));
  }
  Expect.equal(book.joints.count(j -> j.tags.length == 4), 20);
  Expect.equal(book.joints.count(j -> j.tags.length == 1), 108);
  for (w in book.walls) {
    for (f in w.fixings) Expect.that(ids.exists(f.id));
  }
  Expect.that(book.csv().contains("J1874"));
  final html = book.html();
  Expect.that(html.contains("f9/cassette/2") && !html.contains("HOUSE_MANUAL_DATA"));
}
