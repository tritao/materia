import archkit.BoardSchedule;
import framingkit.authoring.CableRun;
import archkit.ElectricalLayout;
import archkit.Plan;
import archkit.RoomResize;
import archkit.ServiceLayout;
import archkit.ServiceLayout.ServicePoint;
import archkit.ServiceReview;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

final source = Embed.text("../../examples/housing-t2-m3.hxon");

function rejects(from:String, to:String, reason:String):Void {
  Expect.that(source.contains(from));
  switch FramingPipeline.load(source.replace(from, to)) {
    case Ok(_): Expect.that(false);
    case Err(error): Expect.that(error.contains(reason));
  }
}

function clashes(text:String):Array<String>
  return [for (c in ServiceReview.clashes(FramingPipeline.load(text).unwrap()).unwrap()) '${c.run} ${c.other}'];

@:test function cablesOnlyJoinInsideDeviceBoxes():Void {
  final cables = CableRun.all(FramingPipeline.load(source).unwrap(), []);
  for (c in cables) switch c.from.device {
    case "board": Expect.equal(c.system, "electrical");
    case "cabinet": Expect.equal(c.system, "telecom");
    default: Expect.equal(c.from.circuit, c.device.circuit);
  }
  final bedside = cables.find(c -> c.device.id == "ec120") ?? throw new Exception("Missing bedside socket");
  Expect.equal(bedside.from.id, "ec121");
  // Down 275 mm, out 59 mm, 2160 mm along the skirting, then back up the wall.
  Expect.that(Math.abs(bedside.length - 2.828) < 1e-6);
}

@:test function jointsAreChecked():Void {
  rejects('joint = "ec121"', 'joint = "ec118"', "device of circuit 04");
  rejects('joint = "ec121"', 'joint = "ec157"', "device of circuit 04");
  rejects('joint = "ec122"', 'joint = "ec120"', "joined in a loop");
  rejects('device = "outlet"', 'device = "outlet" joint = "ec260"', "Only a device on a circuit");
}

@:test function lowCablesStayInsideTheSkirting():Void {
  final plan = FramingPipeline.load(source).unwrap();
  final low = ServiceLayout.resolve(plan).unwrap().filter(s -> (s.system == "electrical" || s.system == "telecom")
    && s.a.z == s.b.z && s.a.z < 400 && s.length() > 100 && s.label != "Street entry");
  Expect.equal(low.length, 14);
  for (s in low) Expect.that(ServiceLayout.inSkirting(plan.building, s));
  // Tile skirting is solid, so nothing runs in it.
  final solid = FramingPipeline.load(source.replace('skirtingAssembly = "aa9"', 'skirtingAssembly = "aa7"')).unwrap();
  for (s in low) Expect.equal(ServiceLayout.inSkirting(solid.building, s), false);
}

@:test function boardHoldsEveryCircuitWithRoomToSpare():Void {
  final board = BoardSchedule.resolve(FramingPipeline.load(source).unwrap()).unwrap()
    ?? throw new Exception("Missing board");
  Expect.equal(board.circuits.length, 15);
  Expect.equal(board.used, 31);
  Expect.equal(board.spare(), 4);
  var points = 0;
  for (c in board.circuits) points += c.points;
  Expect.equal(points, 45);
  rejects("spaces = 36", "spaces = 34", "needs 31 plus 4 spare");
  rejects('code = "12"', 'code = "11"', "duplicate circuit code");
  rejects('code = "12"', 'code = "16"', "has no circuit block");
  rejects('type = "oven"', 'type = "kiln"', "kiln");
}

@:test function boxesFitBetweenTheStuds():Void {
  Expect.equal(clashes(source).join(", "), "");
  final wide = clashes(source.replace("width = 360mm\n    depth = 100mm", "width = 460mm\n    depth = 100mm"));
  Expect.that(wide.length > 0 && wide[0].startsWith("ef20 b1/"));
  rejects("along = 2820mm", "along = 3820mm", "must hold the cabinet");
}

@:test function conduitsClearSteelOpeningsAndRoof():Void {
  final socket = "along = 1000mm\n    offset = -49mm\n    height = 450mm";
  Expect.that(source.contains(socket));
  function moved(to:String):Array<String> return clashes(source.replace(socket, to));
  Expect.equal(moved("along = 1300mm\n    offset = -49mm\n    height = 450mm").join(", "),
    "ed154 b2/end-start/stud/2, ed154 b2/end-start/stud/2");
  // Across the window beside the socket.
  Expect.that(moved("along = 2100mm\n    offset = -49mm\n    height = 1200mm").contains("ed154 d9"));
  // A ceiling light pushed up through the loft.
  final atLight = source.splitOnce('device = "light"');
  final atDrop = atLight == null ? null : atLight.after.splitOnce("drop = 0mm");
  Expect.that(atLight != null && atDrop != null);
  final raisedLight = (atLight?.before ?? "") + 'device = "light"' + (atDrop?.before ?? "") + "drop = -1100mm"
    + (atDrop?.after ?? "");
  Expect.equal(clashes(raisedLight).join(", "),
    "ed110 f9:derived:cover-da4");
}

@:test function servicesFollowTheRooms():Void {
  final wall = "    height = 3000mm\n", ceiling = "ceilingHeight = 2650mm";
  Expect.that(source.contains(wall) && source.contains(ceiling));
  final taller = source.replace(wall, "    height = 3200mm\n").replace(ceiling, "ceilingHeight = 2850mm");
  Expect.equal(clashes(taller).join(", "), "");
  // One number moves the five rooms behind the living room, with their services.
  final plan = FramingPipeline.load(source).unwrap();
  function clashes(house:Plan):String
    return [for (c in ServiceReview.clashes(house).unwrap()) '${c.run} ${c.other}'].join(", ");
  function at(house:Plan,
      id:String):ServicePoint return ServiceLayout.routes(house).unwrap().points.find(p -> p.id == id)
    ?? throw new Exception('Missing $id');
  final deeper = plan.setLength("a1", "depth", 4500).unwrap();
  Expect.equal(clashes(deeper), "");
  Expect.equal(at(deeper, "ec124").y - at(plan, "ec124").y, 300.0);
  final wider = plan.setLength("a6", "width", 3900).unwrap();
  Expect.equal(clashes(wider), "");
  Expect.equal(at(wider, "ec124").x - at(plan, "ec124").x, 300.0);
}

@:test function roomsKeepTheirFormulasWhenDragged():Void {
  final plan = FramingPipeline.load(source).unwrap();
  function room(house:Plan, id:String):bimkit.core.Space
    return house.levels[0].spaces.find(s -> s.id == id) ?? throw new Exception('Missing $id');
  final deeper = RoomResize.move(plan, "a1", North, 4500).unwrap();
  Expect.equal(room(deeper, "a5").y, 6000);
  Expect.equal(room(deeper, "a6").north(), 8700);
  final wider = RoomResize.move(plan, "a2", East, 3900).unwrap();
  Expect.equal(room(wider, "a6").east(), 11100);
  Expect.equal(room(wider, "a1").east(), 11100);
  Expect.that(wider.binding.document.source.contains("x = space.id_a3.x + space.id_a3.width"));
  // The width of the living room is the sum of the rooms behind it, so it has nothing of its own to drag.
  Expect.that(RoomResize.move(plan, "a1", East, 11100).isErr());
  Expect.equal(room(RoomResize.move(plan, "a6", East, 11100).unwrap(), "a1").east(), 11100);
}

@:test function hatchesAreChecked():Void {
  rejects('space = "a5" x = 400mm', 'space = "a5" x = 1300mm', "does not fit");
  rejects('space = "a5" x = 400mm', 'space = "zz" x = 400mm', "zz");
}

@:test function wallDevicesStandBetweenTheFaces():Void {
  for (row in ElectricalLayout.csv(FramingPipeline.load(source).unwrap()).trim().split("\r\n").slice(1)) {
    final fields = row.split(","), x = Float.parse(fields[7]).unwrap(), y = Float.parse(fields[8]).unwrap();
    final z = Float.parse(fields[9]).unwrap();
    if (z >= 2800 || y == -200 || y == 4110) continue;
    // Outside walls have 89 mm on the room side of the grid line, inside walls 59 mm on both.
    final inWall = x < 89 || x > 10711 || y < 89 || y > 8311
      || [3600, 5700, 7200].exists(g -> Math.abs(x - g) < 59) || [4200, 5700].exists(g -> Math.abs(y - g) < 59);
    Expect.that(inWall);
  }
}

@:test function everyMainRoomHasItsAirConditioner():Void {
  final plan = FramingPipeline.load(source).unwrap(), routes = ServiceLayout.routes(plan).unwrap();
  final feeds = routes.points.filter(p -> p.device == "appliance" && p.label.contains("air conditioning"));
  final units = routes.points.filter(p -> p.device == "outdoor-unit");
  Expect.equal([for (p in feeds) p.circuit].join(" "), "13 14 14");
  Expect.equal(units.length, 3);
  // One indoor unit covers its box and its pipes, and the outdoor unit is just behind the wall.
  for (i in 0...feeds.length) {
    final dx = Math.abs(feeds[i].x - units[i].x), dy = Math.abs(feeds[i].y - units[i].y);
    Expect.that(Math.min(dx, dy) < 500 && Math.max(dx, dy) < 700);
  }
  Expect.equal(routes.segments.filter(s -> s.system == "condensate" && s.b.z < 0).length, 3);
  rejects("height = 2350mm", "height = 2370mm", "Condensate run #eb17 must descend");
  rejects('device = "outdoor-unit"', 'device = "outdoor-unit" circuit = "13"', "must end a refrigerant run");
  rejects('device = "outlet"', 'device = "outdoor-unit"', "must end a refrigerant run");
}

@:test function emptyConduitStartsAtASpareBox():Void {
  Expect.that(source.contains('device = "spare"'));
  // Nothing is wired to the box, so it has no cable of its own.
  Expect.that(!CableRun.all(FramingPipeline.load(source).unwrap(), []).exists(c -> c.device.device == "spare"));
  rejects('device = "spare"', 'device = "spare" circuit = "15"', "Spare box #eb50 takes no circuit");
  rejects('device = "spare"', "", "Unterminated electrical route");
}
