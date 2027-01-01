import materia.bim.core.QuantityQuery;
import materia.bim.core.QuantitySchedule;
import materia.bim.core.WallLayer;
import materia.framing.RaftDetail;
import materia.framing.ResolvedFraming;
import materia.framing.RoomCourse;
import materia.framing.WallSheathing;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

function nearGround(a:Float, b:Float):Void Expect.that(Math.abs(a - b) < 0.00001);

@:test function raftSupportsTracksBelowEditableFloor():Void {
  final source = HouseFiles.source("housing-t2.hxon");
  // Floor buildup + 2650 mm ceiling height + 58 mm ceiling assembly leaves 142 mm below the 3000 mm wall head.
  Expect.that(FramingPipeline.load(source.replace('layer "Floor insulation" #aa3 {\n      thickness = 80mm',
    'layer "Floor insulation" #aa3 {\n      thickness = 223mm'), extensions: MepAuthoring.extensions()).isErr());
  for (extra in [0, 20]) {
    final plan = FramingPipeline.load(source.replace('layer "Floor insulation" #aa3 {\n      thickness = 80mm',
      'layer "Floor insulation" #aa3 {\n      thickness = ' + (80 + extra) + 'mm'),
      extensions: MepAuthoring.extensions()).unwrap();
    final building = plan.building;
    final level = building.storeys[0];
    final frame = ResolvedFraming(building);
    final raft = building.raft ?? throw Exception("Missing raft");
    nearGround(raft.top, level.elevation);
    nearGround(raft.bottom, -480);
    Expect.that(frame.anchors.length > 0);
    for (a in frame.anchors) {
      Expect.equal(a.supportId, raft.id);
      nearGround(a.lower, 80);
    }
    final height = 150 + extra;
    nearGround(level.decks[0].top, height - 6);
    for (room in level.spaces) {
      final finish = building.floorFinishes.get(room.id) ?? throw Exception("Missing floor");
      for (part in finish) {
        nearGround(part.bottom, raft.top);
        nearGround(part.height, height);
      }
      for (part in building.skirtings.get(room.id) ?? []) nearGround(part.bottom, height);
      for (part in building.roomCeilings.get(room.id) ?? []) nearGround(part.bottom, height + 2650);
    }
    for (wall in level.walls) {
      for (opening in wall.openings) {
        if (opening.kind == "door") {
          Expect.equal(opening.sill, height);
          Expect.equal(opening.floorStep, 0);
        }
      }
      final layers = WallLayer.ordered(wall);
      final core = layers.find(p -> p.layer.face == "") ?? throw Exception("Missing core");
      nearGround(core.low(wall) + core.layer.thickness / 2, wall.vertical ? wall.x : wall.y);
      if (wall.neighbor == "") {
        final outside = layers[wall.exteriorPositive ? layers.length - 1 : 0];
        Expect.equal(outside.layer.material, "Render");
      }
    }
    for (run in frame.walls) {
      for (o in run.wall.openings) {
        if (o.kind == "door") {
          Expect.that(run.schedule.exists(e -> e.member.component.id == o.id + "/sill"));
          Expect.that(!run.schedule.exists(e -> e.member.component.id == o.id + "/bottom-track"));
        }
      }
    }
    final svg = RaftDetail.svg(frame, "w_south");
    Expect.that(svg.contains("Finished level   +" + height + " mm"));
    Expect.that(svg.contains("FERMAC-LSF03"));
  }
}

@:test function roomCoursesReconcileWithArchitecturalSchedules():Void {
  final plan = HouseFiles.load("housing-t2.hxon");
  final b = plan.building;
  final totals = QuantitySchedule(b);
  final floor = totals.summarize(QuantityQuery(category: Finishes, assembly: "aa1"));
  Expect.equal(floor.rows.length, 5);
  for (row in floor.rows) nearGround(row.netLayerM2, plan.usableAreaM2());
  final csv = WallSheathing.takeoff(b);
  var length = 0.0;
  var volume = 0.0;
  for (item in RoomCourse.resolve(b)) {
    Expect.that(csv.contains('"' + item.id() + '",'));
    if (item.role == "floor-finish") volume += item.course.volume;
    if (item.role == "skirting") {
      Expect.that(item.thickness() == 10.0 || item.thickness() == 20.0);
      length += item.length();
    }
  }
  nearGround(volume / 1e9, floor.total.volumeM3);
  nearGround(length / 1000, totals.summarize(QuantityQuery(category: Skirting)).total.lengthM);
  Expect.that(csv.contains("Concrete,Raft gross,1,"));
}

@:test function raftDetailUsesHighWindowOnlyAboveTheClippedView():Void {
  final base = HouseFiles.source("housing-t2.hxon");
  final split = base.splitOnceLast("}") ?? throw Exception("Expected closing brace");
  final source = split.before
    + '  wall "Bath north" #w_bath_n { owner = #a4 face = "north" steelRoofHead = false }\n}\n';
  function cut(text:String):String {
    final building = FramingPipeline.load(text, extensions: MepAuthoring.extensions()).unwrap().building;
    return RaftDetail.svg(ResolvedFraming(building), "w_bath_n");
  }
  final svg = cut(source);
  Expect.that(svg.contains("Below window") && svg.contains("w_bath_n/base/bottom-track-end/2"));
  final low = source.replace("sill = 1650mm", "sill = 250mm");
  var refused = false;
  try cut(low) catch (e:Exception) refused = e.message.contains("No clear anchor");
  Expect.that(refused);
}
