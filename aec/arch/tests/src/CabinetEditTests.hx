import materia.arch.Authoring;
import materia.arch.CabinetEdit;
import materia.arch.Plan;
import materia.bim.core.CabinetRun;
import materia.cabinetry.BaseCabinets;
import std.expression.Value;
import std.test.Expect;

/** One standalone wall `a1`, 5000 mm long, on an empty level. */
function bareWall(vertical:Bool = false):Plan
  return Authoring.wall(Authoring.template("Empty").unwrap(), "10",
    {x: 0, y: 0, ex: vertical ? 0 : 5000, ey: vertical ? 5000 : 0}, "e1").unwrap();

function exampleKitchen():Plan return Plan.load(Embed.text("../../../cabinetry/examples/kitchen.hxon")).unwrap();

function runOf(plan:Plan):CabinetRun
  return plan.levels[0].walls[0].cabinetRun ?? throw Exception("Missing cabinet run");

/** The placed run also passes the checks of the kit that builds its panels. */
function checkBuilds(plan:Plan):Void {
  final level = plan.levels[0];
  Expect.equal(BaseCabinets.parts(level.walls[0], level).length, runOf(plan).count * 6);
}

function refusal(result:Result<Plan, String>):String return switch result {
  case Ok(_): throw Exception("Expected a refusal");
  case Err(reason): reason;
}

@:test function runIsAddedToBareWall():Void {
  for (vertical in [false, true]) {
    for (side in ["positive", "negative"]) {
      final base = bareWall(vertical);
      final wall = base.levels[0].walls[0].id;
      final placed = CabinetEdit.place(base, wall, 3, side).unwrap();
      final run = runOf(placed);
      Expect.equal(run.count, 3);
      Expect.equal(run.along, 0);
      Expect.equal(run.positiveSide, side == "positive");
      Expect.that(base.binding.document.byId(run.id) == null);
      Expect.that(base.levels[0].walls[0].cabinetRun == null);
      checkBuilds(placed);
      // The edit is authored text, so it survives a save.
      Expect.equal(runOf(Plan.load(placed.binding.document.source).unwrap()).id, run.id);
    }
  }
}

@:test function existingRunIsUpdatedInPlace():Void {
  final base = exampleKitchen();
  final changed = CabinetEdit.place(base, "a1", 3, "negative").unwrap();
  final run = runOf(changed);
  Expect.equal(run.id, "c1");
  Expect.equal(run.label, "Kitchen base run");
  Expect.equal(run.along, 250);
  Expect.equal(changed.binding.document.source,
    base.binding.document.source.replace("count = 4", "count = 3").replace('"positive"', '"negative"'));
  checkBuilds(changed);
}

@:test function longerRunMovesToFit():Void {
  final moved = Authoring.setProperty(exampleKitchen(), "c1", "along", Number(800, "length")).unwrap();
  final longer = CabinetEdit.place(moved, "a1", 5, "positive").unwrap();
  Expect.equal(runOf(longer).along, 0);
  Expect.equal(runOf(longer).count, 5);
  checkBuilds(longer);
}

@:test function runAvoidsDoorsAndLowWindows():Void {
  final base = bareWall();
  final wall = base.levels[0].walls[0].id;
  final door = Authoring.opening(base, wall, "door", 500, 900, 2100).unwrap();
  final beside = CabinetEdit.place(door, wall, 3, "positive").unwrap();
  Expect.equal(runOf(beside).along, 1400);
  checkBuilds(beside);
  Expect.equal(refusal(CabinetEdit.place(door, wall, 7, "positive")), "No clear stretch of this wall fits 7 cabinets");

  // Cabinets fit below a sill at their own height, and not below a lower one.
  final high = Authoring.opening(base, wall, "window", 500, 900, 1000, 720).unwrap();
  Expect.equal(runOf(CabinetEdit.place(high, wall, 3, "positive").unwrap()).along, 0);
  final low = Authoring.opening(base, wall, "window", 500, 900, 1000, 719).unwrap();
  Expect.equal(runOf(CabinetEdit.place(low, wall, 3, "positive").unwrap()).along, 1400);
}

@:test function cabinetsStartClearOfWallJunction():Void {
  final base = Authoring.wall(bareWall(), "10", {x: 0, y: 0, ex: 0, ey: 3000}, "e1").unwrap();
  for (wall in base.levels[0].walls) {
    final placed = CabinetEdit.place(base, wall.id, 2, "positive").unwrap();
    final level = placed.levels[0];
    final host = level.walls.find(w -> w.id == wall.id) ?? throw Exception("Missing wall");
    Expect.that((host.cabinetRun?.along ?? -1) >= host.startTrim);
    Expect.equal(BaseCabinets.parts(host, level).length, 12);
  }
}

@:test function refusalsSayWhy():Void {
  final base = exampleKitchen();
  Expect.equal(refusal(CabinetEdit.place(base, "a1", 6, "positive")), "This wall has room for 5 cabinets, not 6");
  Expect.equal(refusal(CabinetEdit.place(base, "a1", 4, "positive")), "This wall already has these cabinets");
  Expect.equal(refusal(CabinetEdit.place(base, "a1", 0, "positive")), "Enter one cabinet or more");
  Expect.equal(refusal(CabinetEdit.place(base, "a1", 3, "left")), "Choose the positive or negative side");
  Expect.equal(refusal(CabinetEdit.place(base, "missing", 3, "positive")), "Select a wall");
  final short = Authoring.wall(Authoring.template("Empty").unwrap(), "10", {x: 0, y: 0, ex: 500, ey: 0}, "e1").unwrap();
  Expect.equal(refusal(CabinetEdit.place(short, short.levels[0].walls[0].id, 1, "positive")),
    "This wall is too short for a cabinet");
  final house = Plan.load(Embed.text("../../examples/house.hxon")).unwrap();
  Expect.equal(refusal(CabinetEdit.place(house, house.levels[0].walls[0].id, 2, "positive")),
    "Cabinets need a standalone wall. This one belongs to a room.");
}
