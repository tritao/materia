import framingkit.ResolvedFraming;
import framingkit.authoring.FramingPipeline;
import framingkit.authoring.SteelEdit;
import std.test.Expect;

@:test function frameStandardWalls():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/wall-workbench.hxon")).unwrap();
  final implicit = plan.levels[0].walls.find(w -> w.face == "north") ?? throw new Exception("Missing north wall");
  final next = SteelEdit.frame(plan, ["a2", "b1", implicit.id], "C150S41", 600).unwrap();
  final frame = new ResolvedFraming(next.building);
  Expect.equal(frame.walls.length, 3);
  for (r in frame.walls) {
    Expect.equal(r.wall.studSpacing, 600);
    Expect.equal(r.wall.steelPreset, "C150S41");
  }
  Expect.equal(new ResolvedFraming(plan.building).walls.length, 0);
  Expect.equal(next.levels[0].walls.exists(w -> w.assembly.id == "e0"), true);
  Expect.equal(next.levels[0].walls.exists(w -> w.id == "b1" && w.openings.length == 1), true);
  final run = frame.walls.find(r -> r.wall.id == "a2") ?? throw new Exception("Missing partition");
  final m = run.schedule.find(e -> e.member.bayEnd != "") ?? throw new Exception("No stud");
  final key = m.member.component.id, end = m.member.bayEnd;
  final moved = SteelEdit.move(next, "a2", key, end, 650).unwrap();
  final changed = SteelEdit.move(moved, "a2", key, end, 675).unwrap();
  Expect.equal(changed.levels[0].walls.exists(w -> w.id == "a2" && w.studOverrides.length == 1
    && w.studOverrides[0].along == 675), true);
  Expect.equal(SteelEdit.move(changed, "a2", key, end, 0).isErr(), true);
  Expect.equal(SteelEdit.reset(changed, "a2", key).unwrap().levels[0].walls.exists(w -> w.studOverrides.length > 0),
    false);
  Expect.equal(SteelEdit.frame(plan, ["a2", "no-wall"], "C90S41", 400).isErr(), true);
  Expect.equal(SteelEdit.frame(plan, ["a2"], "C90S41", 20).isErr(), true);
}

@:test function editInheritedSteel():Void {
  final plan =
    FramingPipeline.load(Embed.text("../../examples/wall-workbench.hxon").replace('assembly "Standard wall" #e0 {',
    'assembly "Standard wall" #e0 { wallContribution = "lgs-90"')).unwrap();
  final run = new ResolvedFraming(plan.building).walls.find(r -> r.wall.face == "north")
    ?? throw new Exception("Missing north wall");
  final id = run.wall.id;
  final changed = SteelEdit.frame(plan, [id], "C150S41", 600).unwrap();
  Expect.equal(changed.wallBlock(id)?.field("assembly") == null, true);
  for (w in changed.levels[0].walls) Expect.equal(w.studSpacing, w.id == id ? 600 : 400);
  final m = run.schedule.find(e -> e.member.bayEnd != "") ?? throw new Exception("Missing intermediate stud");
  final moved = SteelEdit.move(plan, id, m.member.component.id, m.member.bayEnd, 450).unwrap();
  Expect.equal(moved.levels[0].walls.exists(w -> w.id == id && w.studOverrides.length == 1), true);
}
