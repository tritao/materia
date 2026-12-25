import archkit.BoardSchedule;
import archkit.CableRun;
import archkit.ElectricalLayout;
import archkit.Plan;
import archkit.ServiceLayout;
import archkit.ServiceReview;
import std.test.Expect;

final source = Embed.text("../../examples/housing-t2-m3.hxon");

function rejects(from:String, to:String, reason:String):Void {
  Expect.that(source.contains(from));
  switch Plan.load(source.replace(from, to)) {
    case Ok(_): Expect.that(false);
    case Err(error): Expect.that(error.contains(reason));
  }
}

function clashes(text:String):Array<String>
  return [for (c in ServiceReview.clashes(Plan.load(text).unwrap()).unwrap()) '${c.run} ${c.other}'];

@:test function cablesOnlyJoinInsideDeviceBoxes():Void {
  final cables = CableRun.all(Plan.load(source).unwrap(), []);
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
  final plan = Plan.load(source).unwrap();
  final low = ServiceLayout.resolve(plan).unwrap().filter(s -> (s.system == "electrical" || s.system == "telecom")
    && s.a.z == s.b.z && s.a.z < 400 && s.length() > 100 && s.label != "Street entry");
  Expect.equal(low.length, 14);
  for (s in low) Expect.that(ServiceLayout.inSkirting(plan.building, s));
  // Tile skirting is solid, so nothing runs in it.
  final solid = Plan.load(source.replace('skirtingAssembly = "aa9"', 'skirtingAssembly = "aa7"')).unwrap();
  for (s in low) Expect.equal(ServiceLayout.inSkirting(solid.building, s), false);
}

@:test function boardHoldsEveryCircuitWithRoomToSpare():Void {
  final board = BoardSchedule.resolve(Plan.load(source).unwrap()).unwrap() ?? throw new Exception("Missing board");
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
  final light = source.indexOf("drop = 0mm", source.indexOf('device = "light"'));
  Expect.equal(clashes(source.substr(0, light) + "drop = -1100mm" + source.substr(light + 10)).join(", "),
    "ed110 f9:derived:cover-da4");
}

@:test function servicesFollowTheRooms():Void {
  final wall = "    height = 3000mm\n", ceiling = "ceilingHeight = 2650mm";
  Expect.that(source.contains(wall) && source.contains(ceiling));
  final taller = source.replace(wall, "    height = 3200mm\n").replace(ceiling, "ceilingHeight = 2850mm");
  Expect.equal(clashes(taller).join(", "), "");
  // The living room grows by 300 mm and pushes the five rooms behind it north.
  final plan = Plan.load(source).unwrap();
  var text = source;
  function grow(room:String, field:String, from:Int, to:Int):Void {
    final at = text.indexOf('$field = ${from}mm', text.indexOf('" #$room {'));
    Expect.that(at > 0);
    text = text.substr(0, at) + '$field = ${to}mm' + text.substr(at + '$field = ${from}mm'.length);
  }
  grow("a1", "depth", 4200, 4500);
  for (room in ["a2", "a3", "a6"]) grow(room, "y", 4200, 4500);
  for (room in ["a4", "a5"]) grow(room, "y", 5700, 6000);
  final deeper = Plan.load(text).unwrap();
  Expect.equal([for (c in ServiceReview.clashes(deeper).unwrap()) '${c.run} ${c.other}'].join(", "), "");
  function at(house:Plan,
      id:String):Float return ServiceLayout.routes(house).unwrap().points.find(p -> p.id == id)?.y ?? 0;
  Expect.equal(at(deeper, "ec124") - at(plan, "ec124"), 300.0);
}

@:test function hatchesAreChecked():Void {
  rejects('space = "a5" x = 400mm', 'space = "a5" x = 1300mm', "does not fit");
  rejects('space = "a5" x = 400mm', 'space = "zz" x = 400mm', "zz");
}

@:test function wallDevicesStandBetweenTheFaces():Void {
  for (row in ElectricalLayout.csv(Plan.load(source).unwrap()).trim().split("\r\n").slice(1)) {
    final fields = row.split(","), x = Float.parse(fields[7]).unwrap(), y = Float.parse(fields[8]).unwrap();
    final z = Float.parse(fields[9]).unwrap();
    if (z >= 2800 || y == -200 || y == 4110) continue;
    // Outside walls have 89 mm on the room side of the grid line, inside walls 59 mm on both.
    final inWall = x < 89 || x > 10711 || y < 89 || y > 8311
      || [3600, 5700, 7200].exists(g -> Math.abs(x - g) < 59) || [4200, 5700].exists(g -> Math.abs(y - g) < 59);
    Expect.that(inWall);
  }
}
