import archkit.Authoring;
import archkit.PlanGuide;
import std.test.Expect;

@:test function guideOffsets():Void {
  final a = PlanGuide.offset(true, 2125, "-1.5m");
  Expect.that(PlanGuide.offset(true, 625, "+1.5m")?.at == 2125);
  Expect.that(a != null && a.vertical && a.at == 625);
  Expect.that(PlanGuide.offset(false, -200, "250mm")?.at == 50);
  Expect.that(PlanGuide.offset(false, -200, "")?.at == -200);
  for (bad in ["1.25mm", "-", "2,0", "abc"]) Expect.that(PlanGuide.offset(true, 0, bad) == null);
  Expect.that(PlanGuide.offset(true, 2147483647, "1") == null);
}

@:test function snapToGuides():Void {
  final lines = [new PlanGuide(true, 1125), new PlanGuide(false, 725)];
  final level = Authoring.template("Empty").unwrap().levels[0];
  final pick = archkit.PolygonSnap.pick(level, 1128, 720, 1, 100, null, null, lines);
  Expect.that(pick.x == 1125 && pick.y == 725);
  Expect.equal(archkit.PolygonSnap.pick(level, 1128, 720, 3, 100, null, null, lines).x, 1100);
  Expect.equal(archkit.PolygonSnap.pick(level, 1128, 720, 1, 1, null, null, lines).x, 1128);
  Expect.that(PlanGuide.nearest(lines, 1128, 724, 6)?.vertical == false);
  Expect.that(PlanGuide.nearest(lines, 1128, 724, 6, true)?.vertical == true);
  final plan = Authoring.wall(Authoring.template("Empty").unwrap(), "10", 0, 0, 1000, 0, "e1").unwrap();
  final storey = plan.levels[0];
  final group = new archkit.TransformSnap(storey, [storey.walls[0].id], false, "");
  final both = group.pick(129, 721, 1, true, "", lines);
  Expect.that(both.dx == 125 && both.dy == 725);
  final axis = group.pick(129, 0, 1, true, "X", lines);
  Expect.that(axis.dx == 125 && axis.dy == 0);
  Expect.equal(group.pick(129, 0, 1, false, "X", lines).dx, 129);
}
