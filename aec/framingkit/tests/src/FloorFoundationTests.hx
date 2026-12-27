import framingkit.BaseAnchor;
import framingkit.ConnectionAudit;
import framingkit.ResolvedFraming;
import framingkit.WallSheathing;
import framingkit.authoring.FramingPipeline;
import std.test.Expect;

@:test function floorAnchorsCarryRoofRoutes():Void {
  final input = Embed.text("../../examples/roof-to-foundation.hxon");
  for (text in [input, input.replace("C90S41", "C150S41"), Embed.text("../../examples/lattice-foundation.hxon")]) {
    final plan = FramingPipeline.load(text).unwrap();
    final frame = new ResolvedFraming(plan.building);
    final floor = frame.floors[0];
    final audit = new ConnectionAudit(frame);
    Expect.equal(audit.errors, 0);
    Expect.equal(floor.foundations.length > 0, true);
    Expect.equal(audit.findings.exists(r -> r.code == "FLOOR_SUPPORT" || r.code == "NO_FOUNDATION_PATH"
      || r.code == "ISOLATED_MEMBER"), false);
    Expect.equal(audit.findings.exists(r -> r.code == "ANCHORED_PATH" && r.host == floor.panel.id), true);
    Expect.equal(audit.findings.exists(r -> r.code == "INFERRED_PATH" || r.code == "UNRESOLVED_FLANGE"), false);
    if (frame.cassettes.length > 0) {
      Expect.equal(audit.findings.count(r -> r.code == "ANCHORED_PATH"), 131);
      Expect.equal(audit.verifiedPins, 257);
    }
    final csv = BaseAnchor.report(frame.anchors, frame.floors);
    Expect.equal(csv.split("floor-foundation").length, floor.foundations.length + 1);
    Expect.equal(WallSheathing.takeoff(plan.building).contains("Concrete,Floor foundation 180 mm"), true);
    for (a in floor.foundations) {
      Expect.equal(a.x >= 60 && a.x <= floor.panel.part.width - 60 && a.y >= 60 && a.y <= floor.panel.part.depth - 60,
        true);
      Expect.equal(a.gap, floor.panel.latticePattern == "" ? 0.0 : 25.0);
    }
    final first = floor.foundations[0];
    floor.foundations[0] = first.with(x: first.x + 5);
    Expect.equal(new ConnectionAudit(frame).findings.exists(r -> r.code == "HOLE_MISMATCH"), true);
    floor.foundations.splice(0, floor.foundations.length);
    final broken = new ConnectionAudit(frame);
    Expect.equal(broken.findings.exists(r -> r.code == "FLOOR_SUPPORT"), true);
    Expect.equal(broken.findings.exists(r -> r.code == "INFERRED_PATH" || r.code == "ANCHORED_PATH"), false);
  }
}

@:test function floorFoundationIsOptInAndGroundOnly():Void {
  final src = Embed.text("../../examples/lattice-foundation.hxon");
  final disabled = FramingPipeline.load(src.replace("180mm", "0mm")).unwrap();
  Expect.equal(new ResolvedFraming(disabled.building).floors[0].foundations.length, 0);
  for (bad in [
    src.replace("180mm", "109mm"),
    src.replace("180mm", "-1mm"),
    src.replace('floorProfile = "C90S41"', ''),
    src.replace('level "Ground"',
      'level "Below" #20 { elevation = -3200mm height = 3000mm space "Lower" #b1 { use = "work" width = 2400mm depth = 1290mm } } level "Ground"')
  ]) {
    Expect.equal(FramingPipeline.load(bad).isErr(), true);
  }
  final plan = FramingPipeline.load(src).unwrap();
  final edited = plan.setLength("10", "floorFoundation", 200).unwrap();
  Expect.equal(edited.building.storeys[0].slabs[0].floorFoundation, 200);
}

@:test function standaloneFloorHasConsistentTakeoffColumns():Void {
  final input = Embed.text("../../examples/floor.hxon").replace("joistSpacing =",
    "floorFoundation = 180mm joistSpacing =");
  final plan = FramingPipeline.load(input).unwrap();
  final frame = new ResolvedFraming(plan.building);
  final csv = WallSheathing.takeoff(plan.building, frame);
  Expect.equal(csv.contains("Concrete,Floor foundation 180 mm"), true);
  for (line in csv.split("\n")) {
    if (line != "") Expect.equal(line.split(",").length, 10);
  }
  Expect.equal(new ConnectionAudit(frame).verifiedPins, frame.floors[0].foundations.length + 10);
  Expect.equal(FramingPipeline.load(input.replace("2400mm", "300mm")).isErr(), true);
}
