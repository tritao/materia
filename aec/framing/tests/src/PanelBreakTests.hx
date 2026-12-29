import materia.arch.Plan;
import materia.arch.WallEdit;
import materia.drawing.SheetSvg;
import materia.framing.FabricationSheets;
import materia.framing.ResolvedFraming;
import materia.framing.SteelFraming;
import materia.framing.WallSheathing;
import materia.framing.authoring.FramingPipeline;
import std.test.Expect;

function panelExample():Plan return FramingPipeline.load(Embed.text("../../examples/panel-break.hxon")).unwrap();

@:test function panelBreakSplitsTracksAndMachiningAndKeepsMemberIds():Void {
  final original = panelExample();
  final edited = original.setLength("b1", "along", 1500).unwrap().setLength("c1", "along", 4500).unwrap();
  Expect.equal(edited.levels[0].walls[0].panelBreak?.along ?? -1, 4500);
  Expect.equal(edited.levels[0].walls[0].openings[0].along, 1500);
  for (plan in [original, edited]) {
    final resolved = ResolvedFraming(plan.building);
    final run = resolved.walls[0];
    final seam = run.wall.panelBreak ?? throw Exception("Missing panel break");
    final tracks = run.schedule.filter(e -> e.member.role == "top-track" || e.member.role == "bottom-track");
    Expect.equal(tracks.length, 4);
    for (entry in tracks) {
      final piece = entry.member;
      final item = piece.component;
      final isStart = piece.panel == "a1/start";
      Expect.equal(item.along, isStart ? 0.0 : seam.along * 1.0);
      Expect.equal(piece.length, isStart ? seam.along * 1.0 : run.wall.length - seam.along * 1.0);
      // The abutting panel's end stud never contributes track machining.
      Expect.equal(entry.operations.count(op -> op.kind == LipNotch),
        run.schedule.count(candidate -> candidate.member.role == "stud" && candidate.member.panel == piece.panel
        && candidate.member.length > 2500)
        + run.schedule.count(candidate -> candidate.member.role == "stud" && candidate.member.panel == piece.panel
        && candidate.member.component.id.endsWith(piece.role == "top-track" ? "/above" : "/below")));
    }
    for (id in ["panel-break/c1/left-end", "panel-break/c1/right-end", "b1/header", "top-track/panel-right/c1"])
      Expect.equal(run.schedule.exists(entry -> entry.member.component.id == id), true);
    Expect.equal(SteelFraming.cutList(plan.building, resolved), SteelFraming.cutList(plan.building));
    Expect.equal(SteelFraming.machiningSchedule(plan.building, resolved),
      SteelFraming.machiningSchedule(plan.building));
    Expect.equal(WallSheathing.takeoff(plan.building, resolved), WallSheathing.takeoff(plan.building));
    final svg = SheetSvg.render(FabricationSheets.pages(plan.building, resolved)[0]).unwrap();
    Expect.equal(svg.contains("Panel a1/start") && svg.contains("Panel c1"), true);
  }
  Expect.equal(original.setLength("c1", "along", 1400).isErr(), true);
  Expect.equal(original.setLength("c1", "along", 50).isErr(), true);
  Expect.equal(WallEdit.resize(original, "a1", true, 3900).isErr(), true);
}

@:test function structuralWallEditsPreservePanelBreakStation():Void {
  final original = panelExample();
  final resized = WallEdit.resize(original, "a1", false, 200).unwrap();
  final shortened = resized.levels[0].walls[0];
  Expect.equal(shortened.x + (shortened.panelBreak?.along ?? -1), 3900);
  final split = WallEdit.split(original, "a1", 3000).unwrap();
  final right = split.levels[0].walls.find(wall -> wall.panelBreak != null) ?? throw Exception("Lost break");
  Expect.equal(right.x + (right.panelBreak?.along ?? -1), 3900);
  final rightPanel = SteelFraming.members(right,
    split.levels[0]).find(member -> member.component.id == "top-track/panel-right/c1");
  Expect.equal(rightPanel?.panel ?? "", "c1");
  final joined = WallEdit.join(split, "a1", right.id).unwrap();
  Expect.equal(joined.levels[0].walls[0].panelBreak?.along ?? -1, 3900);
}

@:test function touchingEndWebsJoinAcrossTheBreak():Void {
  final original = panelExample();
  final edited = original.setLength("c1", "along", 4500).unwrap();
  final src = Embed.text("../../examples/panel-break.hxon");
  final vertical = FramingPipeline.load(src.replace("endX = 7200mm endY = 0mm", "endX = 0mm endY = 7200mm")).unwrap();
  for (plan in [original, edited, vertical]) {
    final frame = ResolvedFraming(plan.building);
    final run = frame.walls[0];
    final pins = run.rivets.filter(pin -> pin.dx != 0);
    Expect.equal(pins.length, 6);
    final audit = materia.framing.ConnectionAudit(frame);
    Expect.equal(audit.errors, 0);
    Expect.equal(audit.findings.exists(r -> r.code == "DISCONNECTED_GROUP"), false);
    for (i in 0...pins.length) {
      final pin = pins[i];
      Expect.equal(pin.id, "a1/fastener/panel/c1/" + (i + 1));
      Expect.equal(pin.x, (run.wall.panelBreak?.along ?? 0) * 1.0);
      Expect.equal(pin.grip(), 3.0);
      if (i > 0) Expect.equal(pin.z - pins[i - 1].z <= 600, true);
      final ends = run.schedule.filter(e -> e.operations.exists(o -> o.kind == ConnectionHole && o.bore?.id == pin.id));
      Expect.equal(ends.length, 2);
      Expect.equal(ends[0].member.panel != ends[1].member.panel, true);
    }
    final row = run.rivets.length - pins.length;
    run.rivets[row] = pins[0].with(x: pins[0].x + 1);
    Expect.equal(materia.framing.ConnectionAudit(frame).findings.exists(r -> r.code == "PANEL_MISMATCH"), true);
    run.rivets.splice(row, pins.length);
    final missing = materia.framing.ConnectionAudit(frame);
    Expect.equal(missing.errors, 6);
    Expect.equal(missing.findings.exists(r -> r.code == "DISCONNECTED_GROUP"), true);
  }
}

@:test function blockedPanelWebStaysUnconnected():Void {
  final src = Embed.text("../../examples/panel-break.hxon").replace('      panelBreak',
    '      steelMachining "Services" #e2 { studServiceRun "Route" #e21 { from = 3700mm to = 4200mm elevation = 100mm } }\n      panelBreak');
  final frame = ResolvedFraming(FramingPipeline.load(src).unwrap().building);
  Expect.equal(frame.walls[0].rivets.exists(pin -> pin.dx != 0), false);
  final audit = materia.framing.ConnectionAudit(frame);
  for (code in ["PANEL_JOINT", "DISCONNECTED_GROUP"])
    Expect.equal(audit.findings.exists(r -> r.code == code), true);
}

@:test function supportedPanelsStillNeedTheirWebFixings():Void {
  final frame =
    ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/roof-panels.hxon")).unwrap().building);
  final audit = materia.framing.ConnectionAudit(frame);
  Expect.equal(audit.errors, 0);
  Expect.equal(audit.reviews, 0);
  Expect.equal(audit.verifiedPins, 273);
  Expect.equal(audit.findings.count(r -> r.code == "ANCHORED_PATH"), 137);
  for (run in frame.walls) {
    final pins = run.rivets.filter(pin -> pin.dx != 0);
    Expect.equal(pins.length, 6);
    final id = pins[0].id;
    run.rivets.splice(run.rivets.length - pins.length, 1);
    for (entry in run.schedule) {
      for (i in 0...entry.operations.length) {
        if (entry.operations[i].bore?.id == id) {
          entry.operations.splice(i, 1);
          break;
        }
      }
    }
    Expect.equal(materia.framing.ConnectionAudit(frame).findings.exists(r -> r.code == "MISSING_FASTENER"
      && r.connection == id), true);
  }
}
