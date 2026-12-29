import materia.arch.RoofEdit;
import materia.framing.ConnectionAudit;
import materia.framing.ResolvedFraming;
import materia.framing.authoring.FramingPipeline;
import materia.framing.authoring.SteelLayout;
import materia.framing.authoring.SteelLayout.SteelRules;
import std.test.Expect;

function light():String return Embed.text("../../examples/roof-light.hxon");
function flue():String return Embed.text("../../examples/roof-flue.hxon");

@:test function framingClearanceAndConnections():Void {
  for (input in [
    light(),
    light().replace("pitch = 20", "pitch = -20"),
    flue(),
    flue().replace("3300mm", "1100mm"),
    light().replace('ridge = "x"', 'ridge = "y"').replace("south", "west").replace("north", "east")
  ]) {
    final frame = ResolvedFraming(FramingPipeline.load(input).unwrap().building);
    final audit = ConnectionAudit(frame);
    Expect.equal(audit.errors + audit.reviews, 0);
    final units = frame.cassettes.filter(u -> u.cuts.length > 0);
    Expect.equal(units.length, 1);
    final u = units[0];
    final cut = u.cuts[0];
    final opening = u.roof.openings[0];
    for (p in opening.envelope()) {
      for (z in [-u.roof.spec.thickness - 41.0, 20 + 0.015 * u.width]) {
        final dx = p.x - u.origin.x;
        final dy = p.y - u.origin.y;
        final x = dx * u.x.x + dy * u.x.y;
        final y = ((dx * u.y.x + dy * u.y.y) / u.normal.z + z * u.y.z) / u.normal.z;
        Expect.equal(x > cut.left && x < cut.right && y > cut.low && y < cut.high, true);
      }
    }
    var area = 0.0;
    for (p in u.panels) {
      area += p.area();
      Expect.equal(p.x + p.length <= cut.left + 0.001 || p.x >= cut.right - 0.001 || p.y + p.width <= cut.low + 0.001
        || p.y >= cut.high - 0.001, true);
    }
    final gross = u.length * (u.width - (u.neighbor == 0 ? 0 : u.joint.epsTrim));
    Expect.equal(Math.abs(gross - area - (cut.right - cut.left) * (cut.high - cut.low)) < 0.001, true);
    final headers = u.schedule.filter(e -> e.member.role == "opening-header");
    Expect.equal(headers.length, 2);
    for (h in headers) {
      final id = h.member.component.id;
      final pins = u.rivets.filter(p -> p.first == id);
      Expect.equal(pins.count(p -> p.second.startsWith("lattice/trimmer/")), 4);
      Expect.equal(pins.exists(p -> p.second.startsWith("lattice/short/")), true);
      final axis = audit.memberAxis(u.id + "/" + id);
      Expect.equal(Math.abs(axis[0].z - axis[1].z) > 1, true);
    }
    for (entry in u.schedule) {
      final m = entry.member;
      final c = m.component;
      Expect.equal(audit.steps(u.id + "/" + c.id).length > 0, true);
      Expect.equal(m.centerX() + m.extentX() / 2 <= cut.left + 0.001 || m.centerX() - m.extentX() / 2 >= cut.right
        - 0.001 || c.offset + c.depth / 2 <= cut.low + 0.001 || c.offset - c.depth / 2 >= cut.high - 0.001, true);
    }
  }
}

@:test function openingEditsAndAutoFrame():Void {
  final plan = FramingPipeline.load(light()).unwrap();
  final removed = RoofEdit.removeSkylight(plan, "c2").unwrap();
  Expect.equal(ResolvedFraming(removed.building).cassettes[0].cuts.length, 0);
  final added = RoofEdit.addSkylight(removed, "c1", 1200, 1200).unwrap();
  Expect.equal(ResolvedFraming(added.building).cassettes[0].cuts.length, 1);
  Expect.equal(RoofEdit.addPenetration(removed, "c1", 1200, 1200, "pipe").isErr(), true);
  Expect.equal(RoofEdit.addDormer(removed, "c1", 1200, 1200).isErr(), true);
  final rules = SteelRules("", "", "", roofPattern: "WARREN");
  for (input in [light(), flue()]) {
    final base = FramingPipeline.load(input.replace('cassettePattern = "WARREN"', '').replace('cassetteSpacing = 600mm',
      ''))
      .unwrap();
    final proposal = SteelLayout.preview(base, rules).unwrap();
    Expect.equal(proposal.supports.roofs.length, 1);
    Expect.equal(proposal.accept(base, rules).isOk(), true);
  }
  for (input in [
    light().replace("x = 1200mm", "x = 420mm"),
    light().replace("y = 1200mm", "y = 500mm"),
    flue().replace("3300mm", "2200mm")
  ]) {
    Expect.equal(FramingPipeline.load(input).isErr(), true);
  }
}

@:test function sideBySideLights():Void {
  final input = light().replace("width = 2400mm", "width = 4800mm").replace("    cassettePattern",
    '    skylight "Second" #c3 { x = 3600mm y = 1200mm width = 700mm depth = 800mm }\n    cassettePattern');
  final frame = ResolvedFraming(FramingPipeline.load(input).unwrap().building);
  final u = frame.cassettes[0];
  Expect.equal(u.cuts.length, 2);
  Expect.equal(u.schedule.count(e -> e.member.role == "opening-header"), 4);
  final audit = ConnectionAudit(frame);
  Expect.equal(audit.errors + audit.reviews, 0);
}

@:test function missingHeaderFixing():Void {
  final frame = ResolvedFraming(FramingPipeline.load(light()).unwrap().building);
  final u = frame.cassettes[0];
  final pin = u.rivets.find(p -> p.first.startsWith("opening-header/")) ?? throw Exception("Missing header pin");
  for (i in 0...u.rivets.length) {
    if (u.rivets[i].id == pin.id) {
      u.rivets.splice(i, 1);
      break;
    }
  }
  for (entry in u.schedule) {
    for (i in 0...entry.operations.length) {
      if (entry.operations[i].bore?.id == pin.id) {
        entry.operations.splice(i, 1);
        break;
      }
    }
  }
  final audit = ConnectionAudit(frame);
  Expect.equal(audit.findings.exists(f -> f.code == "HEADER_CONNECTION" && f.connection == pin.id), true);
}

@:test function shortJoistSheetsIncludeHeaderDrop():Void {
  final frame = ResolvedFraming(FramingPipeline.load(light()).unwrap().building);
  final sheets = materia.framing.FabricationSheets.pages(frame.building, frame);
  final short = sheets.filter(s -> s.id.contains("/lattice/short/"));
  Expect.equal(short.length, 2);
  for (sheet in short) {
    Expect.equal(sheet.problem(), "");
    final svg = materia.drawing.SheetSvg.render(sheet).unwrap();
    Expect.equal(svg.contains("41 mm clearance below the lower chord including opening headers"), true);
  }
}
