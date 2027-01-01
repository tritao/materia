import materia.arch.BoardSchedule;
import materia.arch.ElectricalLayout;
import materia.arch.Plan;
import materia.arch.RoomResize;
import materia.arch.ServiceLayout;
import materia.arch.ServiceLayout.ServicePoint;
import materia.arch.ServiceReview;
import materia.framing.authoring.FramingPipeline;
import materia.mep.CableRun;
import materia.mep.MepAuthoring;
import std.test.Expect;

function source():String return HouseFiles.source("housing-t2.hxon");

function rejects(from:String, to:String, reason:String):Void {
  final text = source();
  Expect.that(text.contains(from), 'Missing "$from"');
  switch FramingPipeline.load(text.replace(from, to), extensions: MepAuthoring.extensions()) {
    case Ok(_): Expect.that(false, 'Expected error "$reason"');
    case Err(error): Expect.that(error.contains(reason), 'Got "$error", expected "$reason"');
  }
}

function clashes(text:String):Array<String>
  return [for (c in ServiceReview.clashes(FramingPipeline.load(text,
    extensions: MepAuthoring.extensions()).unwrap()).unwrap()) '${c.run} ${c.other}'];

@:test function cablesOnlyJoinInsideDeviceBoxes():Void {
  final cables = CableRun.all(HouseFiles.load("housing-t2.hxon"), []);
  Expect.that(cables.length >= 15);
  for (c in cables) {
    switch c.from.device {
      case "board": Expect.equal(c.system, "electrical");
      case "cabinet": Expect.equal(c.system, "telecom");
      default: Expect.equal(c.from.circuit, c.device.circuit);
    }
  }
}

@:test function lowCablesStayInsideTheSkirting():Void {
  final text = source();
  final plan = FramingPipeline.load(text, extensions: MepAuthoring.extensions()).unwrap();
  final low = ServiceLayout.resolve(plan).unwrap().filter(s -> s.system == "electrical"
    && Math.abs(s.a.z - 190.0) < 0.5 && Math.abs(s.b.z - 190.0) < 0.5 && s.length() > 100.0);
  Expect.that(low.length >= 2);
  for (s in low) Expect.that(ServiceLayout.inSkirting(plan.building, s));
  // Tile skirting is solid, so nothing runs in it.
  final solid = FramingPipeline.load(text.replace("skirtingAssembly = #aa9", "skirtingAssembly = #aa7"),
    extensions: MepAuthoring.extensions()).unwrap();
  for (s in low) Expect.equal(ServiceLayout.inSkirting(solid.building, s), false);
}

@:test function boardHoldsEveryCircuitWithRoomToSpare():Void {
  final board = BoardSchedule.resolve(HouseFiles.load("housing-t2.hxon")).unwrap()
    ?? throw Exception("Missing board");
  Expect.equal(board.circuits.length, 4);
  Expect.that(board.spare() >= 2);
  rejects("spaces = 36", "spaces = 4", "spare");
  rejects('code = "04"', 'code = "03"', "duplicate circuit code");
  rejects('type = "lighting"', 'type = "kiln"', "kiln");
}

@:test function boxesFitBetweenTheStuds():Void {
  final text = source();
  Expect.equal(clashes(text).join(", "), "");
  final wide = clashes(text.replace("width = 360mm\n        depth = 100mm", "width = 460mm\n        depth = 100mm"));
  Expect.that(wide.length > 0 && wide[0].startsWith("sb_db w_south/"));
  rejects("along = 2820mm\n        z = 1250mm", "along = 3820mm\n        z = 1250mm", "must hold the cabinet");
}

@:test function servicesFollowTheRooms():Void {
  final text = source();
  final wall = "    height = 3000mm\n";
  final ceiling = "ceilingHeight = 2650mm";
  Expect.that(text.contains(wall) && text.contains(ceiling));
  final taller = text.replace(wall, "    height = 3200mm\n").replace(ceiling, "ceilingHeight = 2850mm");
  Expect.equal(clashes(taller).join(", "), "");
  // One number moves the five rooms behind the living room, with their services.
  final plan = FramingPipeline.load(text, extensions: MepAuthoring.extensions()).unwrap();
  function clashText(house:Plan):String
    return [for (c in ServiceReview.clashes(house).unwrap()) '${c.run} ${c.other}'].join(", ");
  function at(house:Plan,
      id:String):ServicePoint return ServiceLayout.routes(house).unwrap().points.find(p -> p.id == id)
    ?? throw Exception('Missing $id');
  final deeper = plan.setLength("a1", "depth", 4500).unwrap();
  Expect.equal(clashText(deeper), "");
  Expect.equal(at(deeper, "s_b2_1").y - at(plan, "s_b2_1").y, 300.0);
  final wider = plan.setLength("a6", "width", 3900).unwrap();
  Expect.equal(clashText(wider), "");
  Expect.equal(at(wider, "s_b2_1").x - at(plan, "s_b2_1").x, 300.0);
}

@:test function roomsKeepTheirFormulasWhenDragged():Void {
  final plan = HouseFiles.load("housing-t2.hxon");
  function room(house:Plan, id:String):materia.bim.core.Space
    return house.levels[0].spaces.find(s -> s.id == id) ?? throw Exception('Missing $id');
  final deeper = RoomResize.move(plan, "a1", North, 4500).unwrap();
  Expect.equal(room(deeper, "a5").y, 6000);
  Expect.equal(room(deeper, "a6").north(), 8700);
  final wider = RoomResize.move(plan, "a2", East, 3900).unwrap();
  Expect.equal(room(wider, "a6").east(), 11100);
  Expect.equal(room(wider, "a1").east(), 11100);
  Expect.that(wider.binding.document.source.contains("x = #a3.x + #a3.width"));
  // The width of the living room is the sum of the rooms behind it, so it has nothing of its own to drag.
  Expect.that(RoomResize.move(plan, "a1", East, 11100).isErr());
  Expect.equal(room(RoomResize.move(plan, "a6", East, 11100).unwrap(), "a1").east(), 11100);
}

@:test function wallDevicesStandBetweenTheFaces():Void {
  for (row in ElectricalLayout.csv(HouseFiles.load("housing-t2.hxon")).trim().split("\r\n").slice(1)) {
    final fields = row.split(",");
    final x = Float.parse(fields[7]).unwrap();
    final y = Float.parse(fields[8]).unwrap();
    final z = Float.parse(fields[9]).unwrap();
    if (z >= 2800 || y < 0) continue;
    // Outside walls have 89 mm on the room side of the grid line, inside walls 59 mm on both.
    final inWall = x <= 89.5 || x >= 10710.5 || y <= 89.5 || y >= 8310.5
      || [3600, 5700, 7200].exists(g -> Math.abs(x - g) <= 59.5) || [4200, 5700].exists(g -> Math.abs(y - g) <= 59.5);
    Expect.that(inWall);
  }
}

@:test function livingRoomHasAirConditionerWithDescendingCondensate():Void {
  final plan = HouseFiles.load("housing-t2.hxon");
  final routes = ServiceLayout.routes(plan).unwrap();
  final units = routes.points.filter(p -> p.device == "outdoor-unit");
  Expect.equal(units.length, 1);
  Expect.equal(routes.segments.count(s -> s.system == "condensate" && s.b.z < 0), 1);
  rejects('device = "outdoor-unit"', 'device = "outdoor-unit" circuit = "04"', "must end a refrigerant run");
}
