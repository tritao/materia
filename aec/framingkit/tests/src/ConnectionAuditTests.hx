import framingkit.ConnectionAudit;
import framingkit.ResolvedFraming;
import framingkit.authoring.FramingPipeline;
import std.test.Expect;

@:test function foundationPaths():Void {
  final frame =
    new ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/foundation.hxon")).unwrap().building);
  final audit = new ConnectionAudit(frame);
  Expect.equal(audit.errors, 0);
  Expect.equal(audit.verifiedPins, 18);
  Expect.equal(audit.findings.count(row -> row.code == "ANCHORED_PATH"), 9);
  Expect.equal(audit.findings.count(row -> row.code == "INFERRED_PATH"), 0);
  Expect.equal(audit.csv(), new ConnectionAudit(frame).csv());
  frame.anchors.pop();
  Expect.equal(new ConnectionAudit(frame).findings.exists(row -> row.code == "MISSING_FASTENER"), true);
  frame.anchors.splice(0, frame.anchors.length);
  final disconnected = new ConnectionAudit(frame);
  Expect.equal(disconnected.errors, 4);
  Expect.equal(disconnected.findings.count(row -> row.code == "NO_FOUNDATION_PATH"), 9);
}
@:test function eaves():Void {
  final frame = new ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/eaves.hxon")).unwrap().building);
  final audit = new ConnectionAudit(frame);
  Expect.equal(audit.errors, 0);
  Expect.equal(audit.verifiedPins, 227);
  Expect.equal(audit.findings.exists(row -> row.code == "TIE_COVERAGE"), false);
}

@:test function incompleteFloorSupport():Void {
  final floor = Embed.text("../../examples/wall-floor.hxon");
  for (input in [
    floor,
    floor.replace("south", "west").replace("north", "east"),
    floor.replace("C90S41", "C150S41"),
    floor.replace('floorProfile =', 'latticePattern = "WARREN" floorProfile =')
  ]) {
    final audit = new ConnectionAudit(new ResolvedFraming(FramingPipeline.load(input).unwrap().building));
    Expect.equal(audit.errors, 0);
    Expect.equal(audit.verifiedPins, input.contains("WARREN") ? 126 : input.contains("west") ? 42 : 46);
    Expect.equal(audit.findings.exists(row -> row.code == "FLOOR_SUPPORT"), true);
    Expect.equal(audit.findings.exists(row -> row.code == "ANCHORED_PATH" || row.code == "INFERRED_PATH"), false);
  }
}

@:test function missingAndMisalignedHoles():Void {
  final frame =
    new ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/foundation.hxon")).unwrap().building);
  final track = frame.walls[0].schedule.find(e -> e.member.role == "bottom-track") ?? throw new Exception("No track");
  final ops = track.operations;
  var i = 0;
  while (i < ops.length && ops[i].kind != ConnectionHole) i++;
  final hole = ops[i];
  ops[i] = hole.with(station: hole.station + 2);
  final shifted = new ConnectionAudit(frame);
  Expect.equal(shifted.verifiedPins, 17);
  Expect.equal(shifted.findings.exists(row -> row.code == "HOLE_MISMATCH"), true);
  ops.splice(i, 1);
  Expect.equal(new ConnectionAudit(frame).findings.exists(row -> row.code == "HOLE_PATTERN"), true);
  i = 0;
  while (i < ops.length && ops[i].mate == "") i++;
  ops.splice(i, 1);
  Expect.equal(new ConnectionAudit(frame).findings.exists(row -> row.code == "UNPAIRED_DIMPLE"), true);
}

@:test function unsupportedRoof():Void {
  final frame =
    new ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/cassettes.hxon")).unwrap().building);
  final audit = new ConnectionAudit(frame);
  Expect.equal(audit.errors, 0);
  for (code in ["NO_BEARING", "NO_FOUNDATION_PATH"])
    Expect.equal(audit.findings.exists(row -> row.code == code), true);
  final pins = frame.cassettes[0].rivets;
  pins.push(pins[0]);
  Expect.equal(new ConnectionAudit(frame).findings.exists(row -> row.code == "DUPLICATE_FASTENER"), true);
}

@:test function roofToFloorCoverage():Void {
  final input = Embed.text("../../examples/eaves.hxon")
    .replace("height = 3000mm", 'height = 3000mm floorProfile = "C90S41"')
    .replace('assembly = "e1"', 'assembly = "e1" steelBase = "floor"');
  final frame = new ResolvedFraming(FramingPipeline.load(input).unwrap().building);
  final audit = new ConnectionAudit(frame);
  Expect.equal(audit.errors, 0);
  Expect.equal(audit.verifiedPins, 245);
  Expect.equal(audit.findings.count(r -> r.code == "TIE_COVERAGE"), 0);
  Expect.equal(audit.findings.count(r -> r.code == "DISCONNECTED_GROUP"), 0);
  Expect.equal(audit.findings.count(r -> r.code == "ISOLATED_MEMBER"), 0);
  Expect.equal(audit.findings.count(r -> r.code == "NO_FOUNDATION_PATH"), 131);
  final opposite = frame.cassettes[1].schedule.find(e -> e.member.component.id == "ridge-closure")
    ?? throw new Exception("No opposite ridge closure");
  opposite.operations.splice(0, 1);
  final broken = new ConnectionAudit(frame);
  Expect.equal(broken.verifiedPins, 244);
  Expect.equal(broken.findings.exists(r -> r.code == "HOLE_PATTERN" && r.connection.contains("/seam/")), true);
}

@:test function braceEndPatterns():Void {
  for (pattern in ["PRATT", "HOWE", "WARREN"]) {
    for (profile in ["C90S41", "C150S41"]) {
      final input = Embed.text("../../examples/lattice.hxon").replace("WARREN", pattern)
        .replace("C90S41", profile).replace("1290mm", "1500mm");
      final frame = new ResolvedFraming(FramingPipeline.load(input).unwrap().building);
      final floor = frame.floors[0];
      final braces = floor.schedule.filter(e -> e.member.braceRise != 0);
      Expect.equal(braces.length > 0, true);
      Expect.equal(floor.rivets.count(pin -> pin.spacer == 0), braces.length * 2);
      for (entry in braces) {
        final id = entry.member.component.id;
        final pins = floor.rivets.filter(pin -> pin.first == id);
        Expect.equal(pins[0].second
          == entry.member.panel + (entry.member.braceRise > 0 ? "/bottom-track" : "/top-track"),
          true);
        Expect.equal(pins[0].second != pins[1].second, true);
        Expect.equal(entry.operations.count(op -> op.kind == Swage), 2);
      }
      final audit = new ConnectionAudit(frame);
      Expect.equal(audit.errors, 0);
      Expect.equal(audit.verifiedPins, floor.rivets.length);
      Expect.equal(audit.findings.exists(row -> row.code == "ISOLATED_MEMBER"), false);
      floor.rivets.pop();
      Expect.equal(new ConnectionAudit(frame).errors, 1);
    }
  }
}

@:test function transverseStrapsReachEveryRow():Void {
  final input = Embed.text("../../examples/eaves.hxon");
  for (src in [
    input,
    input.replace("overhang = 200mm", "overhang = 900mm"),
    Embed.text("../../examples/cassettes.hxon")
  ]) {
    final frame = new ResolvedFraming(FramingPipeline.load(src).unwrap().building);
    for (unit in frame.cassettes) {
      final straps = unit.schedule.filter(e -> e.member.role == "transverse-strap");
      Expect.equal(straps.length, 2);
      for (strap in straps) {
        final rows = unit.schedule.filter(e -> e.member.role == "bottom-track");
        Expect.equal(strap.operations.length, rows.length);
        for (row in rows) {
          Expect.equal(unit.rivets.exists(r -> r.first == strap.member.component.id
            && r.second == row.member.component.id), true);
        }
      }
    }
    final audit = new ConnectionAudit(frame);
    Expect.equal(audit.errors, 0);
    Expect.equal(audit.findings.exists(row -> row.code == "DISCONNECTED_GROUP" || row.code == "BRACE_END"), false);
  }
}

@:test function flangeEvidenceAndStableIds():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/foundation.hxon")).unwrap();
  final frame = new ResolvedFraming(plan.building);
  final run = frame.walls[0];
  Expect.equal(run.rivets.length, 14);
  final pin = run.rivets[0];
  Expect.equal(pin.spacer, 3.0);
  Expect.equal(pin.grip(), 6.0);
  final edited = new ResolvedFraming(plan.setLength("10", "height", 3200).unwrap().building);
  Expect.equal(edited.walls[0].rivets.map(r -> r.id).join(","), run.rivets.map(r -> r.id).join(","));
  run.rivets[0] = pin.with(y: pin.y + 1);
  Expect.equal(new ConnectionAudit(frame).findings.exists(r -> r.code == "HOLE_MISMATCH"), true);
  run.rivets[0] = pin.with(dy: -pin.dy);
  Expect.equal(new ConnectionAudit(frame).findings.exists(r -> r.code == "HOLE_MISMATCH"), true);
  run.rivets[0] = pin.with(front: pin.front + 1, back: pin.back - 1);
  Expect.equal(new ConnectionAudit(frame).findings.exists(r -> r.code == "FLANGE_MISMATCH"), true);
  run.rivets[0] = pin.with(back: pin.back + 1);
  Expect.equal(new ConnectionAudit(frame).findings.exists(r -> r.code == "GRIP_MISMATCH"), true);
  run.rivets[0] = pin.with(spacer: pin.spacer + 1);
  Expect.equal(new ConnectionAudit(frame).findings.exists(r -> r.code == "FLANGE_MISMATCH"), true);
  run.rivets.splice(0, run.rivets.length);
  final broken = new ConnectionAudit(frame);
  Expect.equal(broken.errors, 14);
  Expect.equal(broken.findings.count(r -> r.code == "ANCHORED_PATH"), 1);
  Expect.equal(broken.findings.exists(r -> r.code == "INFERRED_PATH"), false);
}

@:test function openingAndSlopedConnections():Void {
  final frame =
    new ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/authored-machining.hxon")).unwrap().building);
  for (part in ["b1/header", "b1/sill"])
    Expect.equal(frame.walls[0].rivets.exists(r -> r.first == part), true);
  final src = Embed.text("../../examples/sloped-wall.hxon");
  for (input in [
    src,
    src.replace("pitch = 20", "pitch = -20"),
    src.replace("pitch = 20", "pitch = 30"),
    Embed.text("../../examples/gable-wall.hxon")
  ]) {
    final sloped = new ResolvedFraming(FramingPipeline.load(input).unwrap().building);
    final audit = new ConnectionAudit(sloped);
    Expect.equal(audit.errors, 0);
    Expect.equal(audit.findings.exists(r -> r.code == "UNRESOLVED_FLANGE" || r.code == "DISCONNECTED_GROUP"), false);
    Expect.equal(sloped.walls[0].rivets.exists(pin -> pin.dx == 1), true);
    for (track in sloped.walls[0].schedule) {
      if (track.member.trackSlope != 0) {
        final punches = track.operations.filter(op -> op.kind == FlangeDimple);
        Expect.equal(punches.length > 0 && !punches.exists(op -> op.bore == null), true);
      }
    }
  }
}
