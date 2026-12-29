import materia.arch.Plan;
import materia.framing.ResolvedFraming;
import materia.framing.geometry.WallInterference;
import std.test.Expect;

@:test function clearWallIntersections():Void {
  for (source in [
    Embed.text("../../../examples/junction-foundation.hxon"),
    Embed.text("../../../examples/four-way.hxon")
  ]) {
    final frame = ResolvedFraming(Plan.load(source).unwrap().building);
    final hits = WallInterference.check(frame, [for (run in frame.walls) run.wall.id => run.wall.assembly.id]);
    Expect.equal([for (hit in hits) hit.detail()].join(", "), "");
  }
}

@:test function nestedTrackIntersections():Void {
  final plan =
    materia.framing.authoring.FramingPipeline.load(Embed.text("../../../examples/automatic-walls.hxon")).unwrap();
  final rules = materia.framing.authoring.SteelLayout.SteelRules("c2", "c1", "c3", "", true);
  final layout = materia.framing.authoring.SteelLayout.preview(plan, rules, WallInterference.check).unwrap();
  Expect.equal([for (hit in layout.clashes) hit.detail()].join(", "), "");
  Expect.equal(layout.audit.errors, 0);
  Expect.equal(layout.audit.findings.count(f -> f.code == "JUNCTION_SPACER" && f.severity == "info"), 4);
  Expect.equal(layout.accept(plan, rules).isOk(), true);
}

@:test function displacedPinIntersections():Void {
  final frame =
    ResolvedFraming(Plan.load(Embed.text("../../../examples/junction-foundation.hxon")).unwrap().building);
  for (id in ["a3", "a4"]) {
    final branch = frame.walls.find(r -> r.wall.id == id) ?? throw Exception("Missing return");
    final pin = branch.rivets.find(p -> p.secondHost == "a2") ?? throw Exception("Missing pin");
    var index = 0;
    while (branch.rivets[index].id != pin.id) index++;
    branch.rivets[index] = pin.with(z: pin.z + 20);
    final hits = WallInterference.check(frame, [id => "e1"]);
    Expect.equal(hits.exists(h -> h.a.pin == pin.id && h.b.host == "a2" && h.volume > 0), true);
    branch.rivets[index] = pin;
  }
}
