import framingkit.FabricationSheets;
import framingkit.ResolvedFraming;
import framingkit.RoofCassette;
import framingkit.SteelFraming;
import framingkit.WallSheathing;
import framingkit.authoring.FramingPipeline;
import std.json.Json;
import std.test.Expect;

function cassetteSource():String return Embed.text("../../examples/cassettes.hxon");

function nearCassette(a:Float, b:Float):Void Expect.equal(Math.abs(a - b) < 0.00001, true);

@:test function cassetteFramesAndInsulationMatchFreeCAD():Void {
  final captures = Json.parse(Embed.text("../fixtures/freecad-cassettes.json")).unwrap().asList()
    ?? throw new Exception("Expected array");
  for (entry in captures) {
    final capture = entry.asObject() ?? throw new Exception("Expected object");
    final pitch = ((capture.number("rise") ?? throw new Exception("Missing rise")) / 10).toInt();
    final plan = FramingPipeline.load(cassetteSource().replace("pitch = 20", "pitch = " + pitch)).unwrap();
    final result = new ResolvedFraming(plan.building);
    Expect.equal(result.cassettes.length, 2);
    final src = capture.array("cassettes") ?? throw new Exception("Missing cassettes");
    for (unit in result.cassettes) {
      final expected = src[unit.index - 1].asObject() ?? throw new Exception("Expected cassette object");
      nearCassette(unit.length, expected.number("length") ?? throw new Exception("Missing length"));
      nearCassette(unit.width, expected.number("width") ?? throw new Exception("Missing width"));
      nearCassette(unit.roof.spec.thickness, expected.number("depth") ?? throw new Exception("Missing depth"));
      nearCassette(unit.roof.spec.cassetteSpacing,
        expected.number("joistSpacing") ?? throw new Exception("Missing joistSpacing"));
      nearCassette(unit.roof.spec.pitch, pitch);
      final datum = unit.roof.low + unit.roof.spec.thickness;
      for (key in ["origin", "x", "y", "normal"]) {
        final v = switch key {
          case "x": unit.x;
          case "y": unit.y;
          case "normal": unit.normal;
          default: unit.origin;
        };
        final coords = expected.array(key) ?? throw new Exception('Missing $key');
        nearCassette(v.x, coords[0].asNumber() ?? throw new Exception("Expected number"));
        nearCassette(v.y, coords[1].asNumber() ?? throw new Exception("Expected number"));
        nearCassette(v.z,
          (coords[2].asNumber() ?? throw new Exception("Expected number")) + (key == "origin" ? datum : 0));
      }
      final edges = expected.array("edges") ?? throw new Exception("Missing edges");
      for (i in 0...4) {
        final edge = edges[i].asObject() ?? throw new Exception("Expected edge object");
        Expect.equal(RoofCassette.edges[i], edge.string("role_name") ?? throw new Exception("Missing role_name"));
      }
      final neighborEdge = edges[3].asObject() ?? throw new Exception("Expected edge object");
      final neighbors = neighborEdge.array("neighbor_unit_indices") ?? throw new Exception("Missing neighbors");
      Expect.equal(unit.neighbor, (neighbors[0].asNumber() ?? throw new Exception("Expected number")).toInt());
      final joists = unit.schedule.filter(e -> e.member.role == "bottom-track");
      final expectedJoists = expected.array("joists") ?? throw new Exception("Missing joists");
      Expect.equal(joists.length, expectedJoists.length);
      for (i in 0...joists.length) {
        final joist = expectedJoists[i].asObject() ?? throw new Exception("Expected joist object");
        final m = joists[i].member;
        // Reconstruct the untrimmed datum for the FreeCAD comparison.
        final shift = i == joists.length - 1 ? unit.joint.setback : 0.0;
        final base = unit.point(0, m.component.offset - m.component.depth / 2 + shift, -unit.roof.spec.thickness);
        final coords = joist.array("origin") ?? throw new Exception("Missing origin");
        nearCassette(base.x, coords[0].asNumber() ?? throw new Exception("Expected number"));
        nearCassette(base.y, coords[1].asNumber() ?? throw new Exception("Expected number"));
        nearCassette(base.z, (coords[2].asNumber() ?? throw new Exception("Expected number")) + datum);
        nearCassette(m.length, joist.number("length") ?? throw new Exception("Missing length"));
      }
      final insulation = expected.array("insulation") ?? throw new Exception("Missing insulation");
      Expect.equal(unit.panels.length, insulation.length);
      for (p in unit.panels) {
        final eps = insulation[p.index - 1].asObject() ?? throw new Exception("Expected insulation object");
        nearCassette(p.length, eps.number("panel_length") ?? throw new Exception("Missing panel_length"));
        nearCassette(p.width, eps.number("panel_width") ?? throw new Exception("Missing panel_width"));
        nearCassette(p.low, eps.number("low_thickness") ?? throw new Exception("Missing low_thickness"));
        nearCassette(p.high, eps.number("high_thickness") ?? throw new Exception("Missing high_thickness"));
      }
    }
    Expect.equal(FabricationSheets.pages(plan.building, result).length, 5);
    Expect.equal(SteelFraming.cutList(plan.building, result), SteelFraming.cutList(plan.building));
    Expect.equal(WallSheathing.takeoff(plan.building, result).split("EPS,Tapered").length, 3);
  }
}

@:test function rotatedCassetteSeamAndInvalidSettings():Void {
  final source = cassetteSource().replace('ridge = "x"', 'ridge = "y"').replace("width = 2000mm",
    "x = 250mm y = 500mm width = 5600mm");
  final plan = FramingPipeline.load(source).unwrap();
  final units = RoofCassette.resolve(plan.building.roofs[0]);
  final a = units[0], b = units[1];
  final start = a.point(0, a.width, 0), end = b.point(b.length, b.width, 0);
  nearCassette(start.x, end.x);
  nearCassette(start.y, end.y);
  nearCassette(start.z, end.z);
  nearCassette(start.x, 3050);
  nearCassette(start.y, 500);
  Expect.equal(a.panels.length, 4);
  nearCassette(a.panels[0].high, a.panels[2].low);
  for (bad in [
    source.replace("WARREN", "BAD"),
    source.replace("cassetteSpacing = 600mm", "cassetteSpacing = 0mm"),
    source.replace("300mm", "50mm"),
    source.replace("gable", "hip"),
    source.replace("5600mm", "250mm")
  ]) {
    Expect.equal(FramingPipeline.load(bad).isErr(), true);
  }
  final off = archkit.Authoring.cassetteOption(plan, "c1", "cassettePattern", Text("")).unwrap();
  Expect.equal(new ResolvedFraming(off.building).cassettes.length, 0);
}

@:test function ridgeSeatAndBevelFollowSlope():Void {
  for (pitch in [1, 20, 30, 60, 100]) {
    final plan = FramingPipeline.load(cassetteSource().replace("pitch = 20", "pitch = " + pitch)).unwrap();
    final units = RoofCassette.resolve(plan.building.roofs[0]);
    final a = units[0], b = units[1];
    final joint = a.joint;
    nearCassette(joint.angle, Math.atan(pitch / 100) * 180 / Math.PI);
    if (pitch > 1) nearCassette(joint.setback, 319 * pitch / 100 + 2 * Math.sqrt(1 + pitch * pitch / 10000));
    else Expect.equal(joint.setback > 8.5, true);
    final last = a.schedule.find(e -> e.member.component.id == "lattice/end/top-track")
      ?? throw new Exception("Missing end chord");
    nearCassette(last.member.component.offset + 45, a.width - joint.setback);
    final ridge = a.point(0, a.width, 0);
    for (e in a.schedule) {
      final m = e.member;
      if (m.sheetPiece != null) continue;
      final corner = a.point(0, m.component.offset + 45, m.centerZ() - m.extentZ() / 2 - 300);
      Expect.equal(ridge.y - corner.y >= 1.99999, true);
    }
    for (p in joint.plate.points) {
      final pt = a.point(0, a.width + p.y, p.z);
      Expect.equal(pt.y <= ridge.y + 0.00001 && pt.y >= ridge.y - joint.gauge - 0.00001, true);
    }
    nearCassette(joint.track.points[6].y, joint.plate.points[3].y);
    nearCassette(a.width - a.panels[0].width, joint.epsTrim);
    nearCassette(a.joint.setback, b.joint.setback);
    Expect.equal(SteelFraming.machiningSchedule(plan.building).split("EDGE_BEVEL").length, 3);
    Expect.equal(WallSheathing.takeoff(plan.building).split("Ridge plate").length, 3);
  }
  Expect.equal(FramingPipeline.load(cassetteSource().replace("depth = 2000mm", "depth = 420mm")).isErr(), true);
}

@:test function seatsMeetActualWallsAndLowerChords():Void {
  final src = Embed.text("../../examples/eaves.hxon");
  for (input in [
    src,
    src.replace("200mm", "0mm"),
    src.replace("pitch = 20", "pitch = 30"),
    src.replace('ridge = "x"', 'ridge = "y"').replace("south", "west").replace("north", "east")
  ]) {
    final plan = FramingPipeline.load(input).unwrap();
    final result = new ResolvedFraming(plan.building);
    for (unit in result.cassettes) {
      Expect.equal(unit.bearings.length, 1);
      final bearing = unit.bearings[0];
      Expect.equal(bearing.stations.length > 0, true);
      final seats = unit.schedule.filter(e -> e.member.role == "eave-seat");
      Expect.equal(seats.length, bearing.stations.length);
      final points = bearing.section.points;
      for (i in [0, 1]) {
        final v = unit.point(0, points[i].y, points[i].z - unit.roof.spec.thickness);
        nearCassette(v.z, 3000);
        nearCassette(Math.abs(bearing.wall.vertical ? v.x - bearing.wall.x : v.y - bearing.wall.y), 20);
      }
      nearCassette(points[6].z, 0);
      nearCassette(points[7].z, 0);
      Expect.equal(points[6].y > bearing.row && points[6].y <= bearing.row + 90, true);
      for (seat in seats) {
        Expect.equal(seat.member.bayEnd, bearing.wall.id);
        Expect.equal(seat.member.component.along >= bearing.start, true);
        Expect.equal(seat.member.component.along + seat.member.length <= bearing.end, true);
      }
    }
  }
  Expect.equal(FramingPipeline.load(src.replace("200mm", "0mm").replace("pitch = 20", "pitch = 100")).isErr(), true);
}

@:test function connectionBoresPairAndCountOnce():Void {
  final src = Embed.text("../../examples/eaves.hxon");
  for (input in [src, src.replace("pitch = 20", "pitch = 30"), cassetteSource()]) {
    final plan = FramingPipeline.load(input).unwrap();
    final result = new ResolvedFraming(plan.building);
    final holes:Map<String, Int> = [];
    function collect(entries:Array<framingkit.FramingMachining.MemberSchedule>):Void {
      for (e in entries) {
        for (op in e.operations) {
          final bore = op.bore;
          if (bore == null) continue;
          nearCassette(bore.dy * bore.dy + bore.dz * bore.dz, 1);
          holes.set(bore.id, (holes.get(bore.id) ?? 0) + 1);
        }
      }
    }
    for (unit in result.cassettes) collect(unit.schedule);
    for (wall in result.walls) collect(wall.schedule);
    var count = 0, cuts = 0;
    final pins = [for (unit in result.cassettes) for (r in unit.rivets) r];
    for (run in result.walls) {
      for (r in run.rivets) pins.push(r);
    }
    for (r in pins) {
      final seam = r.id.contains("/seam/");
      Expect.equal(holes.get(r.id) ?? 0, seam ? 4 : 2);
      nearCassette(r.grip(), seam || r.spacer > 0 ? 6 : 3);
      if (r.spacer == 0) cuts += seam ? 4 : 2;
      holes.remove(r.id);
      count++;
    }
    Expect.equal(holes.keys().hasNext(), false);
    Expect.equal(count > 0, true);
    final csv = SteelFraming.machiningSchedule(plan.building, result);
    Expect.equal(csv.split("CONNECTION_HOLE").length, cuts + 1);
    Expect.equal(csv, SteelFraming.machiningSchedule(plan.building));
    Expect.equal(WallSheathing.takeoff(plan.building, result).contains("Fastener,Rivet"), true);
  }
}

@:test function serviceOpeningMovesSeatOrBlocksAnEntireBay():Void {
  final src = Embed.text("../../examples/eaves.hxon");
  final shifted = src.replace('face = "south" assembly = "e1" }',
    'face = "south" assembly = "e1" steelMachining "Services" #e2 { '
    + 'trackServiceRun "Conflict" #e22 { along = 180mm from = 2980mm to = 3000mm } } }');
  final frame = new ResolvedFraming(FramingPipeline.load(shifted).unwrap().building);
  final unit = frame.cassettes.find(u -> u.bearings[0].wall.id == "a2") ?? throw new Exception("Missing south eave");
  final seat = unit.bearings[0];
  final bay = seat.bays[0];
  final center = seat.stations[0] + 20;
  Expect.equal(Math.abs(center - (bay.lo + bay.hi) / 2) > 0.001, true);
  Expect.equal(seat.tieStations.length, seat.stations.length);
  final foot = unit.rivets.find(r -> r.id.endsWith("/a2/1/foot")) ?? throw new Exception("Missing foot");
  final point = unit.point(foot.x, foot.y, foot.z - unit.roof.spec.thickness);
  Expect.equal(Math.abs(point.x - seat.wall.x - 180) >= 66, true);
  final contact = unit.point(center, foot.y, foot.z - unit.roof.spec.thickness);
  Expect.equal(Math.abs(contact.x - seat.wall.x - 180) >= 80, true);
  Expect.equal(Math.abs(foot.x - center) <= 10, true);
  Expect.equal(new framingkit.ConnectionAudit(frame).errors, 0);
  final blocked = shifted.replace("180mm", "1950mm").replace("width = 2000mm", "width = 1970mm");
  final plan = FramingPipeline.load(blocked);
  Expect.equal(plan.isErr(), true);
  Expect.equal(switch plan {
    case Err(reason): reason.contains("No clear top-track hole");
    case Ok(_): false;
  }, true);
}

@:test function upliftTiesMeetOuterTrackFlangesAndAvoidSeats():Void {
  final src = Embed.text("../../examples/eaves.hxon");
  for (input in [
    src,
    src.replace("pitch = 20", "pitch = 30"),
    src.replace("200mm", "0mm"),
    src.replace('ridge = "x"', 'ridge = "y"').replace("south", "west").replace("north", "east")
  ]) {
    final plan = FramingPipeline.load(input).unwrap();
    final result = new ResolvedFraming(plan.building);
    Expect.equal(SteelFraming.cutList(plan.building, result), SteelFraming.cutList(plan.building));
    for (unit in result.cassettes) {
      final seat = unit.bearings[0], wall = seat.wall;
      final ties = unit.schedule.filter(e -> e.member.role == "uplift-tie");
      Expect.equal(ties.length > 0, true);
      Expect.equal(ties.length, seat.tieStations.length);
      nearCassette(unit.joint.track.fold + seat.tie.fold, 180);
      for (tie in ties) {
        final x = tie.member.component.along;
        Expect.equal(seat.stations.exists(a -> x + 30 > a && x < a + 40), false);
        final id = unit.id + "/fastener/" + tie.member.component.id + "/wall";
        final pin = unit.rivets.find(r -> r.id == id) ?? throw new Exception("Missing tie pin");
        final pt = unit.point(pin.x, pin.y, pin.z - unit.roof.spec.thickness);
        nearCassette(pt.z, 3000 - 20.5);
        nearCassette(((pt.x - wall.x) * unit.y.x + (pt.y - wall.y) * unit.y.y) / unit.normal.z, -45);
        Expect.equal(tie.operations.length, 2);
      }
    }
  }
}

@:test function narrowEaveBayPreservesClearanceOrReportsMissingTie():Void {
  final src = Embed.text("../../examples/eaves.hxon");
  for (input in [src, src.replace("width = 2000mm", "width = 1970mm")]) {
    final frame = new ResolvedFraming(FramingPipeline.load(input).unwrap().building);
    final fits = input == src;
    final audit = new framingkit.ConnectionAudit(frame);
    Expect.equal(audit.findings.count(r -> r.code == "TIE_COVERAGE"), fits ? 0 : 2);
    for (unit in frame.cassettes) {
      final seat = unit.bearings[0];
      Expect.equal(seat.stations.length, 5);
      Expect.equal(seat.tieStations.length, fits ? 5 : 4);
      for (i in 0...seat.bays.length) {
        final bay = seat.bays[i], start = seat.stations[i];
        nearCassette(unit.schedule[bay.slot].member.component.along, start);
        Expect.equal(start >= bay.lo && start + 40 <= bay.hi, true);
        if (i < seat.tieStations.length) {
          final tie = seat.tieStations[i];
          Expect.equal(tie >= bay.lo && tie + 30 <= bay.hi, true);
          Expect.equal(tie + 32 <= start || start + 42 <= tie, true);
        }
      }
    }
  }
}
