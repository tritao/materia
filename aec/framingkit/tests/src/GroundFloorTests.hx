import bimkit.core.QuantityQuery;
import bimkit.core.QuantitySchedule;
import bimkit.core.WallLayer;
import framingkit.RaftDetail;
import framingkit.ResolvedFraming;
import framingkit.RoomCourse;
import framingkit.WallSheathing;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

function nearGround(a:Float, b:Float):Void Expect.that(Math.abs(a - b) < 0.00001);

@:test function raftSupportsTracksBelowEditableFloor():Void {
  final source = Embed.text("../../examples/housing-t2.hxon");
  // Only 27 mm remains above the ceiling assembly at the working floor height.
  Expect.that(FramingPipeline.load(source.replace('#aa3 { thickness = 80mm', '#aa3 { thickness = 108mm')).isErr());
  for (extra in [0, 20]) {
    final plan = FramingPipeline.load(source.replace('#aa3 { thickness = 80mm',
      '#aa3 { thickness = ' + (80 + extra) + 'mm')).unwrap();
    final building = plan.building, level = building.storeys[0], frame = new ResolvedFraming(building);
    final raft = building.raft ?? throw new Exception("Missing raft");
    nearGround(raft.top, level.elevation);
    nearGround(raft.bottom, -480);
    Expect.equal(frame.anchors.length, 108);
    for (a in frame.anchors) {
      Expect.equal(a.supportId, raft.id);
      nearGround(a.lower, 80);
    }
    final height = 150 + extra;
    nearGround(level.decks[0].top, height - 40);
    for (room in level.spaces) {
      final finish = building.floorFinishes.get(room.id) ?? throw new Exception("Missing floor");
      for (part in finish) {
        nearGround(part.bottom, raft.top);
        nearGround(part.height, height);
      }
      for (part in building.skirtings.get(room.id) ?? []) nearGround(part.bottom, height);
      for (part in building.roomCeilings.get(room.id) ?? []) nearGround(part.bottom, height + 2650);
    }
    for (wall in level.walls) {
      for (opening in wall.openings) if (opening.kind == "door") {
        Expect.equal(opening.sill, height);
        Expect.equal(opening.floorStep, 0);
      }
      final layers = WallLayer.ordered(wall);
      final core = layers.find(p -> p.layer.face == "") ?? throw new Exception("Missing core");
      nearGround(core.low(wall) + core.layer.thickness / 2, wall.vertical ? wall.x : wall.y);
      if (wall.neighbor == "") {
        final outside = layers[wall.exteriorPositive ? layers.length - 1 : 0];
        Expect.equal(outside.layer.material, "Render");
      }
    }
    for (run in frame.walls) for (o in run.wall.openings) if (o.kind == "door") {
      Expect.that(run.schedule.exists(e -> e.member.component.id == o.id + "/sill"));
      Expect.that(!run.schedule.exists(e -> e.member.component.id == o.id + "/bottom-track"));
    }
    final svg = RaftDetail.svg(frame, "b1");
    Expect.that(svg.contains("Finished level   +" + height + " mm"));
    Expect.that(svg.contains("FERMAC-LSF03"));
  }
}

@:test function roomCoursesReconcileWithArchitecturalSchedules():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/housing-t2.hxon")).unwrap();
  final b = plan.building, totals = new QuantitySchedule(b);
  final floor = totals.summarize(new QuantityQuery(category: Finishes, assembly: "aa1"));
  Expect.equal(floor.rows.length, 5);
  for (row in floor.rows) nearGround(row.netLayerM2, plan.usableAreaM2());
  final csv = WallSheathing.takeoff(b);
  var length = 0.0, volume = 0.0;
  for (item in RoomCourse.resolve(b)) {
    Expect.that(csv.contains('"' + item.id() + '",'));
    if (item.role == "floor-finish") volume += item.course.volume;
    if (item.role == "skirting") {
      nearGround(item.thickness(), 10);
      length += item.length();
    }
  }
  nearGround(volume / 1e9, floor.total.volumeM3);
  nearGround(length / 1000, totals.summarize(new QuantityQuery(category: Skirting)).total.lengthM);
  Expect.that(csv.contains("Concrete,Raft gross,1,0,98.56,24.5088"));
}

@:test function raftDetailUsesHighWindowOnlyAboveTheClippedView():Void {
  final source = Embed.text("../../examples/housing-t2-m3.hxon");
  function cut(text:String):String return RaftDetail.svg(new ResolvedFraming(FramingPipeline.load(text).unwrap()
    .building), "b7");
  final svg = cut(source);
  Expect.that(svg.contains("Below window") && svg.contains("b7/base/bottom-track-end/2"));
  final low = source.replace("sill = 1650mm", "sill = 250mm");
  var refused = false;
  try cut(low) catch (e:Exception) refused = e.message.contains("No clear anchor");
  Expect.that(refused);
}
