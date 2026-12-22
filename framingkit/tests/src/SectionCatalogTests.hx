import archkit.Plan;
import framingkit.ConnectionAudit;
import framingkit.ResolvedFraming;
import framingkit.SteelFraming;
import std.test.Expect;

@:test function nestedTrackUsesClearanceInsteadOfSwage():Void {
  final frame = new ResolvedFraming(Plan.load(Embed.text("../../examples/sections.hxd")).unwrap().building);
  final audit = new ConnectionAudit(frame);
  Expect.equal(audit.errors,0);
  Expect.equal(audit.reviews,0);
  final run = frame.walls[1];
  Expect.equal(run.schedule.exists(e -> e.member.profile == "U153S41"),true);
  Expect.equal(run.schedule.exists(e -> e.member.profile == "C150S41"),true);
  for (e in run.schedule)
    Expect.equal(e.operations.exists(op -> op.kind == Swage || op.kind == LipNotch),false);
  Expect.equal(run.rivets.length > 0,true);
  for (pin in run.rivets) Expect.equal(Math.abs(pin.spacer-0.6618)<0.00001,true);
}

@:test function rejectWrongStudForTrack():Void {
  final source = Embed.text("../../examples/sections.hxd");
  for (name in ["C90S41","U153S41"])
    Expect.equal(Plan.load(source.replace('"C150S41"','"$name"')).isErr(),true);
}

@:test function layeredCoreSelectsNestedTracks():Void {
  final source = Embed.text("../../examples/wall.hxd")
    .replace('wallContribution = "lgs-90"','steelAssembly = "InteriorGypsumBothSides"')
    .replace('layer "Core" #e11 { thickness = 90mm }','steelCore = 153mm');
  final wall = Plan.load(source).unwrap().levels[0].walls[0];
  Expect.equal(SteelFraming.preset(wall).profile,"C150S41");
  Expect.equal(SteelFraming.track(wall).profile,"U153S41");
}
