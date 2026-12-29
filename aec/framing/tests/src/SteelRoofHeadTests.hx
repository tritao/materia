import materia.framing.FabricationSheets;
import materia.framing.ResolvedFraming;
import materia.framing.SteelFraming;
import materia.framing.authoring.FramingPipeline;
import std.test.Expect;

@:test function monoPitchFitsBothPanelsAndRetainsMarksAfterRoofEdit():Void {
  final source = Embed.text("../../examples/sloped-wall.hxon");
  final original = FramingPipeline.load(source).unwrap();
  final edited = materia.arch.RoofEdit.save(original, "10", "mono", "y", 30, 200, 0).unwrap();
  final before = ResolvedFraming(original.building).walls[0].schedule;
  final after = ResolvedFraming(edited.building).walls[0].schedule;
  Expect.equal(before.length, after.length);
  for (i in 0...before.length) {
    final member = before[i].member;
    final updated = after[i].member;
    Expect.equal(member.component.id, updated.component.id);
    Expect.equal(member.mark(), updated.mark());
    if (member.trackSlope != 0 || member.headSlope != 0)
      Expect.equal(updated.length > member.length, true);
    else Expect.equal(updated.length, member.length);
  }
  final tracks = before.filter(entry -> entry.member.role == "top-track");
  Expect.equal(tracks.length, 2);
  final a = tracks[0].member;
  final b = tracks[1].member;
  Expect.equal(Math.abs(a.trackSlope - 0.2) < 0.000001, true);
  Expect.equal(Math.abs(a.length - a.component.width * Math.sqrt(1.04)) < 0.000001, true);
  Expect.equal(Math.abs(a.elevation + a.component.width * a.trackSlope - b.elevation) < 0.000001, true);
  final moved = before.find(entry -> entry.member.component.id == "end-start/stud/1")
    ?? throw Exception("Missing moved stud");
  final wall = original.building.storeys[0].walls.find(wall -> wall.id == "a2")
    ?? throw Exception("Missing sloped wall");
  Expect.equal(moved.member.component.along, 620 - wall.startTrim);
  Expect.equal(before.exists(entry -> entry.member.component.id.endsWith("/below") && entry.member.headSlope == 0),
    true);
  Expect.equal(before.exists(entry -> entry.member.component.id.endsWith("/above") && entry.member.headSlope != 0),
    true);
  Expect.equal(FabricationSheets.pages(original.building)[0].problem(), "");
  final csv = SteelFraming.machiningSchedule(original.building);
  final row = csv.split("\n").find(line -> line.startsWith('"10","a2","top-track",'))
    ?? throw Exception("Missing top track CSV row");
  Expect.equal(Math.abs(Float.parse(row.split(",")[19]).unwrap() - Math.atan(0.2) * 180 / Math.PI) < 0.000001, true);
  final reverse = FramingPipeline.load(source.replace("pitch = 20", "pitch = -20")).unwrap();
  final reverseTrack = ResolvedFraming(reverse.building).walls[0].schedule.find(entry -> entry.member.role
    == "top-track")
    ?? throw Exception("Missing reverse track");
  Expect.equal(Math.abs(reverseTrack.member.trackSlope + 0.2) < 0.000001, true);
}

@:test function roofHeadRejectsUnsupportedRoofAndLowOpening():Void {
  final source = Embed.text("../../examples/sloped-wall.hxon");
  for (input in [
    source.replace('form = "mono"', 'form = "hip"'),
    source.replace("sill = 900mm", "sill = 1500mm").replace("height = 1200mm", "height = 1800mm")
  ]) {
    Expect.equal(switch FramingPipeline.load(input) {
      case Err(_): true;
      case Ok(_): false;
    }, true);
  }
}

@:test function gableTracksMeetAboveTheWindowAndStayStableAfterPitchEdit():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/gable-wall.hxon")).unwrap();
  final edited = materia.arch.RoofEdit.save(plan, "10", "gable", "y", 30, 200, 0).unwrap();
  final original = ResolvedFraming(plan.building).walls[0].schedule;
  final changed = ResolvedFraming(edited.building).walls[0].schedule;
  Expect.equal(original.length, changed.length);
  for (i in 0...original.length) {
    Expect.equal(original[i].member.component.id, changed[i].member.component.id);
    Expect.equal(original[i].member.mark(), changed[i].member.mark());
  }
  final tracks = original.filter(entry -> entry.member.role == "top-track");
  Expect.equal(tracks.length, 3);
  final left = tracks[0].member;
  final right = tracks[1].member;
  Expect.equal(left.trackSlope > 0 && right.trackSlope < 0, true);
  Expect.equal(Math.abs(left.elevation + left.trackSlope * left.component.width - right.elevation) < 0.000001, true);
  Expect.equal(left.component.along + left.component.width, right.component.along);
  for (i in 0...2) {
    final id = i == 0 ? "ridge-left/above" : "ridge-right/above";
    final stud = original.find(entry -> entry.member.component.id == id) ?? throw Exception('Missing $id');
    Expect.equal(stud.member.headSlope, tracks[i].member.trackSlope);
    // Each ridge cripple connects to its own upper track and the window header.
    Expect.equal(stud.operations.count(op -> op.kind == Swage), 2);
    final track = tracks[i].member;
    // The lip is a full flange depth away from the top web datum.
    Expect.equal(tracks[i].operations.exists(op -> op.kind == LipNotch
      && Math.abs(track.component.along + (op.station + track.trackSlope * track.component.height)
      / track.trackFactor() - stud.member.component.along) < 0.000001), true);
  }
  Expect.equal(original.exists(entry -> entry.member.component.id == "end-start/stud/1"
    && entry.member.headSlope > 0), true);
  Expect.equal(FabricationSheets.pages(plan.building)[0].problem(), "");
}

@:test function coincidentRidgeAndPanelBreakShareTheEndStuds():Void {
  final source = Embed.text("../../examples/gable-wall.hxon");
  final same = source.replace("along = 2400mm\n      width = 1200mm", "along = 1200mm\n      width = 1200mm")
    .replace("along = 4800mm", "along = 3000mm");
  final plan = FramingPipeline.load(same).unwrap();
  final schedule = ResolvedFraming(plan.building).walls[0].schedule;
  final tracks = schedule.filter(entry -> entry.member.role == "top-track");
  Expect.equal(tracks.length, 2);
  Expect.equal(tracks[0].member.panel, "a2/start");
  Expect.equal(tracks[1].member.panel, "d1");
  for (side in ["left-end", "right-end"])
    Expect.equal(schedule.count(entry -> entry.member.component.id == 'panel-break/d1/$side'), 1);
  Expect.equal(schedule.exists(entry -> entry.member.component.id.startsWith("ridge-")), false);
  for (invalid in [
    same.replace("along = 3000mm", "along = 3040mm"),
    source.replace("along = 2400mm\n      width = 1200mm", "along = 1790mm\n      width = 1200mm")
  ]) {
    Expect.equal(switch FramingPipeline.load(invalid) {
      case Err(_): true;
      case Ok(_): false;
    }, true);
  }
}

@:test function inspectorCanAddRoofFitToAuthoredAndGeneratedWalls():Void {
  final source = Embed.text("../../examples/gable-wall.hxon").replace("steelRoofHead = true", "")
    .replace('exterior = "e0"', 'exterior = "e1"');
  final plan = FramingPipeline.load(source).unwrap();
  for (face in ["south", "north"]) {
    final wall = plan.levels[0].walls.find(w -> w.face == face) ?? throw Exception("Missing wall");
    final fitted = materia.arch.Authoring.fitSteelToRoof(plan, wall, true).unwrap();
    final updated = fitted.levels[0].walls.find(w -> w.id == wall.id) ?? throw Exception("Wall ID changed");
    Expect.equal(updated.steelRoofHead, true);
    final flat = materia.arch.Authoring.fitSteelToRoof(fitted, updated, false).unwrap();
    Expect.equal(flat.levels[0].walls.exists(w -> w.steelRoofHead), false);
  }
}
