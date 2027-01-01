import materia.framing.ConnectionAudit;
import materia.framing.ResolvedFraming;
import materia.framing.SteelFraming;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

@:test function nestedTrackUsesClearanceInsteadOfSwage():Void {
  final frame = ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/sections.hxon"),
    extensions: MepAuthoring.extensions()).unwrap().building);
  final audit = ConnectionAudit(frame);
  Expect.equal(audit.errors, 0);
  Expect.equal(audit.reviews, 0);
  final run = frame.walls[1];
  Expect.equal(run.schedule.exists(e -> e.member.profile == "U153S41"), true);
  Expect.equal(run.schedule.exists(e -> e.member.profile == "C150S41"), true);
  for (e in run.schedule)
    Expect.equal(e.operations.exists(op -> op.kind == Swage || op.kind == LipNotch), false);
  Expect.equal(run.rivets.length > 0, true);
  for (pin in run.rivets) Expect.equal(Math.abs(pin.spacer - 0.6618) < 0.00001, true);
}

@:test function rejectWrongStudForTrack():Void {
  final source = Embed.text("../../examples/sections.hxon");
  for (name in ["C90S41", "U153S41"]) {
    Expect.equal(FramingPipeline.load(source.replace('"C150S41"', '"$name"'),
      extensions: MepAuthoring.extensions()).isErr(), true);
  }
}

@:test function layeredCoreSelectsNestedTracks():Void {
  final source = Embed.text("../../examples/wall.hxon")
    .replace('wallContribution = "lgs-90"', 'steelAssembly = "InteriorGypsumBothSides"')
    .replace('layer "Core" #e11 { thickness = 90mm }', 'steelCore = 153mm');
  final wall = FramingPipeline.load(source, extensions: MepAuthoring.extensions()).unwrap().levels[0].walls[0];
  Expect.equal(SteelFraming.preset(wall).profile, "C150S41");
  Expect.equal(SteelFraming.track(wall).profile, "U153S41");
}

@:test function portugueseWallPairsAndPilot():Void {
  final source = HouseFiles.source("housing-t2.hxon");
  final plan = FramingPipeline.load(source, extensions: MepAuthoring.extensions()).unwrap();
  final walls = plan.levels[0].walls;
  for (wall in walls) {
    if (wall.steelPreset == "") continue;
    final stud = SteelFraming.preset(wall);
    final track = SteelFraming.track(wall);
    Expect.equal(stud.manufacturer, "FERMAC");
    Expect.equal(stud.flange, 43.0);
    Expect.equal(stud.lip, 15.0);
    Expect.equal(track.inside(), stud.web);
    Expect.equal(track.thickness, 1.5);
  }
  final audit = ConnectionAudit(ResolvedFraming(plan.building));
  Expect.equal(audit.errors, 0);
  Expect.equal(audit.reviews, 0);
  Expect.equal(FramingPipeline.load(source.replace("FERMAC-LSF01", "FERMAC-LSF03"),
    extensions: MepAuthoring.extensions()).isErr(), true);
  Expect.equal(FramingPipeline.load(source.replace("FERMAC-LSF04", "C150S41"),
    extensions: MepAuthoring.extensions()).isErr(), true);
}
