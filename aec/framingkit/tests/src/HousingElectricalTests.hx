import archkit.BoardSchedule;
import archkit.CableRun;
import archkit.ElectricalLayout;
import archkit.Plan;
import archkit.ServiceLayout;
import archkit.ServiceReview;
import archkit.ServiceRules;
import archkit.ServiceRules.RuleResult;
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
  rejects('joint = "ec121"', 'joint = "ec135"', "device of circuit 04");
  rejects('joint = "ec122"', 'joint = "ec120"', "joined in a loop");
  rejects('device = "outlet" x', 'device = "outlet" joint = "ec260" x', "Only a device on a circuit");
}

@:test function lowCablesStayInsideTheSkirting():Void {
  final plan = Plan.load(source).unwrap();
  final low = ServiceLayout.resolve(plan).unwrap().filter(s -> (s.system == "electrical" || s.system == "telecom")
    && s.a.z == s.b.z && s.a.z < 400 && s.length() > 100);
  Expect.equal(low.length, 13);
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
  Expect.equal(points, 44);
  rejects("spaces = 36", "spaces = 34", "needs 31 plus 4 spare");
  rejects('code = "12"', 'code = "11"', "duplicate circuit code");
  rejects('code = "12"', 'code = "16"', "has no circuit block");
  rejects('type = "oven"', 'type = "kiln"', "Unknown circuit type");
}

@:test function portugueseRulesAreChecked():Void {
  function rows(text:String, rule:String):Array<RuleResult>
    return ServiceRules.check(Plan.load(text).unwrap()).unwrap().filter(r -> r.rule.startsWith(rule));
  final board = BoardSchedule.resolve(Plan.load(source).unwrap()).unwrap() ?? throw new Exception("Missing board");
  // Four bedroom and wet room lights in a chain, 42.598 m from the board at 5 A.
  Expect.that(Math.abs(board.circuits[1].farthest - 42.598) < 0.05);
  Expect.equal(rows(source, "Voltage drop").filter(r -> r.status != Pass).length, 0);
  final full = rows(source.replace('group = "B" load = 5', 'group = "B"'), "Voltage drop");
  Expect.equal([for (r in full) if (r.status == Fail) r.subject].join(", "), "02 Bedroom and wet room lights");
  rejects('group = "B" load = 5', 'group = "B" load = 11', "must not exceed its breaker");
  // Switches are not points of use.
  Expect.equal(rows(source, "Points on")[0].found, "6");
  // Shared conduits leave the cable sizes to the designer.
  Expect.equal(rows(source, "Cable current").filter(r -> r.status == Review).length, 15);
  Expect.equal(rows(source, "Data and TV").filter(r -> r.status == Pass).length, 3);
  final bare = source.replace('#ec263 { level = "10" device = "outlet" x = 3580mm',
    '#ec263 { level = "10" device = "outlet" x = 3620mm');
  Expect.equal(rows(bare, "Data and TV").filter(r -> r.status == Fail).length, 1);
  Expect.equal(rows(source, "Cabinet room")[0].status, Fail);
}

@:test function boxesFitBetweenTheStuds():Void {
  Expect.equal(clashes(source).join(", "), "");
  final wide = clashes(source.replace("x = 2320mm y = -11mm z = 1230mm width = 360mm",
    "x = 2320mm y = -11mm z = 1230mm width = 460mm"));
  Expect.that(wide.length > 0 && wide[0].startsWith("ef20 b1/"));
  rejects("x = 2820mm y = -11mm", "x = 3820mm y = -11mm", "must hold the cabinet");
}

@:test function hatchesAreChecked():Void {
  rejects('space = "a5" x = 400mm', 'space = "a5" x = 1300mm', "does not fit");
  rejects('space = "a5" x = 400mm', 'space = "zz" x = 400mm', "Unknown space");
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
