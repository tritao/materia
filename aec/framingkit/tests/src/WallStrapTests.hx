import framingkit.ConnectionAudit;
import framingkit.ResolvedFraming;
import framingkit.authoring.FramingPipeline;
import std.test.Expect;

@:test function pairedWallStrapsFollowStudsAndHardware():Void {
  final frame =
    new ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/wall-bracing.hxon")).unwrap().building);
  final audit = new ConnectionAudit(frame);
  Expect.equal(audit.errors, 0);
  Expect.equal(audit.reviews, 0);
  for (run in frame.walls) {
    final strips = run.schedule.filter(e -> e.member.strap != null);
    final studs = run.schedule.filter(e -> e.member.role == "stud");
    Expect.equal(strips.length, 2);
    Expect.equal(strips[0].member.component.offset * strips[1].member.component.offset < 0, true);
    for (strip in strips) {
      Expect.equal(strip.operations.length, studs.length);
      for (op in strip.operations) {
        final pin = run.rivets.find(p -> p.id == (op.bore?.id ?? "")) ?? throw new Exception("Missing strap rivet");
        Expect.equal(pin.code, run.wall.id == "a2" ? "R48" : "R40");
        Expect.equal(pin.front, run.wall.id == "a2" ? 1.0 : 1.2);
        Expect.equal(pin.back, 1.5);
        Expect.equal(pin.dy * strip.member.component.offset > 0, true);
      }
    }
    final lost = strips[0].operations[0].bore?.id ?? "";
    strips[0].operations.splice(0, 1);
    Expect.equal(new ConnectionAudit(frame).findings.exists(f -> f.code == "HOLE_PATTERN" && f.connection == lost),
      true);
  }
}

@:test function rejectUnsupportedStripsBeforeAcceptingEdit():Void {
  final src = Embed.text("../../examples/wall-bracing.hxon");
  for (bad in [
    src.replace('"cross"', '"random"'),
    src.replace("1400mm", "20mm"),
    src.replace("32mm", "12mm"),
    src.replace("1.2mm", "3mm"),
    src.replace('"cross"', '"cross" steelBridgeHeight = 1200mm'),
    src.replace('endX = 3400mm\n      endY = 500mm',
      'endX = 3400mm\n      endY = 500mm\n      window "Opening" #b1 { along = 900mm width = 1200mm height = 1200mm sill = 900mm }')
  ])
    Expect.equal(FramingPipeline.load(bad).isErr(), true);
  final bridge = new ResolvedFraming(FramingPipeline.load(src.replace('"falling"', '"none"')).unwrap().building);
  Expect.equal(bridge.walls[1].schedule.filter(e -> e.member.strap != null).length, 1);
}
