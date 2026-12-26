import archkit.WallEdit;
import drawingkit.SheetSvg;
import framingkit.FabricationSheets;
import framingkit.ResolvedFraming;
import framingkit.SteelFraming;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

function backingSource():String return Embed.text("../../examples/backing-stud.hxon");

@:test function backingStudMovesWithoutReschedulingGeneratedStuds():Void {
  final before = FramingPipeline.load(backingSource()).unwrap();
  final edited = before.setLength("d1", "along", 2630).unwrap();
  final bare = FramingPipeline.load(backingSource()
    .replace('backingStud "Window backing stud" #d1 { along = 2510mm facing = "start" }', "")).unwrap();
  final standard = new ResolvedFraming(bare.building).walls[0].schedule;
  for (plan in [before, edited]) {
    final station = plan == before ? 2510.0 : 2630.0;
    final resolved = new ResolvedFraming(plan.building);
    final wall = resolved.walls[0];
    final entry = wall.schedule.find(e -> e.member.component.id == "backing/d1")
      ?? throw new Exception("Missing backing stud");
    final stud = entry.member;
    Expect.equal(stud.component.along, station);
    Expect.equal(stud.flipped, true);
    Expect.equal(stud.panel, "a1/start");
    Expect.equal(stud.mark(), "BS-D1");
    Expect.equal(entry.operations.filter(op -> op.kind == Swage).length, 2);
    Expect.equal(wall.schedule.length, standard.length + 1);
    for (old in standard) {
      final current = wall.schedule.find(e -> e.member.component.id == old.member.component.id)
        ?? throw new Exception("Generated member disappeared");
      Expect.equal(current.member.component.along, old.member.component.along);
      Expect.equal(current.member.length, old.member.length);
    }
    for (id in ["top-track", "bottom-track-end"]) {
      final track = wall.schedule.find(e -> e.member.component.id == id) ?? throw new Exception("Missing track");
      Expect.equal(track.operations.exists(op -> op.kind == LipNotch && op.station == station), true);
      Expect.equal(track.operations.exists(op -> op.kind == FlangeDimple && op.station == station + 20.5), true);
      final stale = station == 2510 ? 2630.0 : 2510.0;
      Expect.equal(track.operations.exists(op -> op.kind == LipNotch && op.station == stale), false);
    }
    Expect.equal(SheetSvg.render(FabricationSheets.pages(plan.building, resolved)[0]).unwrap().contains("BS-D1"), true);
    Expect.equal(SteelFraming.cutList(plan.building, resolved).contains('"BS-D1","a1/start"'), true);
    Expect.equal(SteelFraming.machiningSchedule(plan.building, resolved).contains('"BS-D1","a1/start"'), true);
  }
  final across = before.setLength("d1", "along", 4110).unwrap();
  final panel = new ResolvedFraming(across.building).walls[0];
  final moved = panel.schedule.find(e -> e.member.component.id == "backing/d1")
    ?? throw new Exception("Missing moved backing stud");
  Expect.equal(moved.member.panel, "c1");
  Expect.equal(moved.member.mark(), "BS-D1");
  final oldTrack = panel.schedule.find(e -> e.member.component.id == "top-track")
    ?? throw new Exception("Missing first panel track");
  final newTrack = panel.schedule.find(e -> e.member.component.id == "top-track/panel-right/c1")
    ?? throw new Exception("Missing second panel track");
  Expect.equal(oldTrack.operations.exists(op -> op.kind == LipNotch && op.station == 4110), false);
  Expect.equal(newTrack.operations.exists(op -> op.kind == LipNotch && op.station == 210), true);
}

@:test function backingStudRequiresClearSteelSpace():Void {
  final original = FramingPipeline.load(backingSource()).unwrap();
  for (station in [2, 1600, 2420, 3890, 7190])
    Expect.equal(original.setLength("d1", "along", station).isErr(), true);
  Expect.equal(FramingPipeline.load(backingSource().replace('facing = "start"', 'facing = "sideways"')).isErr(), true);
  Expect.equal(FramingPipeline.load(backingSource().replace('facing = "start" }',
    'facing = "start" } backingStud "Second backing" #d2 { along = 2530mm }')).isErr(), true);
}

@:test function wallEditsKeepTheBackingStudAtItsStation():Void {
  final original = FramingPipeline.load(backingSource()).unwrap();
  final resized = WallEdit.resize(original, "a1", false, 200).unwrap().levels[0].walls[0];
  Expect.equal(resized.x + resized.backingStuds[0].along, 2510);
  final split = WallEdit.split(original, "a1", 1000).unwrap();
  final right = split.levels[0].walls.find(wall -> wall.backingStuds.length > 0)
    ?? throw new Exception("Lost backing stud");
  Expect.equal(right.x + right.backingStuds[0].along, 2510);
  final joined = WallEdit.join(split, "a1", right.id).unwrap();
  Expect.equal(joined.levels[0].walls[0].backingStuds[0].id, "d1");
  Expect.equal(joined.levels[0].walls[0].backingStuds[0].along, 2510);
}
