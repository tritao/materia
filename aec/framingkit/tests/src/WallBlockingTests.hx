import framingkit.ConnectionAudit;
import framingkit.ResolvedFraming;
import framingkit.authoring.FramingPipeline;
import std.test.Expect;

@:test function blockingRespectsOpeningsAndPanels():Void {
  final frame =
    new ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/wall-blocking.hxon")).unwrap().building);
  final audit = new ConnectionAudit(frame);
  Expect.equal(audit.errors, 0);
  Expect.equal(audit.reviews, 0);
  final run = frame.walls.find(r -> r.wall.id == "a2") ?? throw new Exception("Missing wall");
  final channels = run.schedule.filter(e -> e.member.role == "blocking");
  Expect.equal(channels.length > 0, true);
  Expect.equal(run.blockFixings.length, 4 * channels.length);
  Expect.equal(run.blockFixings.count(f -> f.targets.length == 3), 4);
  Expect.equal(run.schedule.count(e -> e.member.role == "block-clip"), 2 * channels.length);
  for (e in channels) {
    final c = e.member.component;
    Expect.equal(c.along < 3800 && c.along + c.width > 3800, false);
    if (c.base == 1000) Expect.equal(c.along < 2400 && c.along + c.width > 1200, false);
    Expect.equal(e.operations.length, 2);
  }
  Expect.equal(channels.exists(e -> e.member.component.base == 2500 && e.member.centerX() > 1200
    && e.member.centerX() < 2400), true);
  final broken = run.blockFixings[0].pin;
  for (i in 0...run.rivets.length) {
    if (run.rivets[i].id == broken.id) {
      run.rivets.splice(i, 1);
      break;
    }
  }
  for (e in run.schedule) {
    for (i in 0...e.operations.length) {
      if (e.operations[i].bore?.id == broken.id) {
        e.operations.splice(i, 1);
        break;
      }
    }
  }
  Expect.equal(new ConnectionAudit(frame).findings.exists(f -> f.code == "BLOCK_FIXING"), true);
}

@:test function blockingEditsPreserveBayIdentityAndRejectConflicts():Void {
  final src = Embed.text("../../examples/wall-blocking.hxon");
  for (bad in [
    src.replace("1000mm\n      steelBlock", "35mm\n      steelBlock"),
    src.replace("1500mm", "20mm"),
    src.replace("1000mm\n      steelBlock", "1200mm\n      steelBlock"),
    src.replace("1000mm\n      steelBlock", "880mm\n      steelBlock")
  ]) {
    Expect.equal(FramingPipeline.load(bad).isErr(), true);
  }
  final service = Embed.text("../../examples/authored-machining.hxon").replace('assembly = "e1"',
    'assembly = "e1" steelBlockHeight = 1400mm');
  Expect.equal(FramingPipeline.load(service).isErr(), true);
  final plan = FramingPipeline.load(src).unwrap();
  final edit = archkit.Authoring.fastening(plan, "a3", "steelBlockHeight", Number(1600, "length")).unwrap();
  final before = new ResolvedFraming(plan.building);
  final after = new ResolvedFraming(edit.building);
  final old = before.walls.find(r -> r.wall.id == "a3") ?? throw new Exception("Missing original");
  final moved = after.walls.find(r -> r.wall.id == "a3") ?? throw new Exception("Missing edited");
  Expect.equal(old.blockFixings.length > 0, true);
  for (f in old.blockFixings) {
    final match = moved.blockFixings.find(r -> r.pin.id == f.pin.id) ?? throw new Exception("Changed fixing identity");
    Expect.equal(match.pin.z - f.pin.z, 200.0);
    Expect.equal(match.pin.code, "R40");
  }
}
