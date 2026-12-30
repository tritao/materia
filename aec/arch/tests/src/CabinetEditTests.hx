import materia.arch.Authoring;
import materia.arch.CabinetEdit;
import materia.arch.Plan;
import materia.arch.PlanDrawing;
import materia.bim.core.CabinetRun;
import materia.bim.core.CabinetRun.CabinetSlotKind;
import materia.cabinetry.BaseCabinets;
import std.expression.Value;
import std.test.Expect;

/** One standalone wall `a1`, 5000 mm long, on an empty level. */
function bareWall(vertical:Bool = false):Plan
  return Authoring.wall(Authoring.template("Empty").unwrap(), "10",
    {x: 0, y: 0, ex: vertical ? 0 : 5000, ey: vertical ? 5000 : 0}, "e1").unwrap();

function exampleKitchen():Plan return Plan.load(Embed.text("../../../cabinetry/examples/kitchen.hxon")).unwrap();

function exampleFullKitchen():Plan
  return Plan.load(Embed.text("../../../cabinetry/examples/kitchen-full.hxon")).unwrap();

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

@:test function fullKitchenParsesMixedSlotsAndWallRunWithPlanFootprints():Void {
  // Legacy kitchen.hxon remains 100% backward compatible.
  final legacy = exampleKitchen();
  final legacyWall = legacy.levels[0].walls[0];
  final legacyRun = legacyWall.cabinetRun ?? throw Exception("Missing legacy baseRun");
  Expect.equal(legacyRun.slots.length, 0);
  Expect.equal(legacyRun.resolvedSlots().length, 4);
  Expect.equal(legacyRun.spanMm(), 2400);
  Expect.equal(legacyRun.maxHeightMm(), 720);
  Expect.that(!legacyRun.isWallRun());
  Expect.equal(legacyWall.wallCabinetRuns.length, 0);
  Expect.equal(legacyWall.allCabinetRuns().length, 1);

  // Full straight kitchen with mixed base/tall slots + upper wallRun.
  final full = exampleFullKitchen();
  final level = full.levels[0];
  final wall = level.walls[0];
  final baseRun = wall.cabinetRun ?? throw Exception("Missing baseRun");
  Expect.equal(baseRun.id, "c1");
  Expect.equal(baseRun.along, 200);
  Expect.equal(baseRun.slotCount(), 4);
  Expect.equal(baseRun.slots.length, 4);
  Expect.equal(baseRun.spanMm(), 2600);
  Expect.equal(baseRun.maxHeightMm(), 2100);
  Expect.that(!baseRun.isWallRun());
  Expect.equal(baseRun.slots[0].kind, CabinetSlotKind.Drawer);
  Expect.equal(baseRun.slots[1].kind, CabinetSlotKind.Sink);
  Expect.equal(baseRun.slots[2].kind, CabinetSlotKind.Hob);
  Expect.equal(baseRun.slots[3].kind, CabinetSlotKind.Tall);
  Expect.equal([for (s in baseRun.slots) '${s.kind.rawValue}:${s.widthMm}'].join(","),
    "drawer:600,sink:800,hob:600,tall:600");
  Expect.equal(baseRun.slots[0].drawers, 3);
  Expect.that(CabinetSlotKind.fromRaw("drawer") == CabinetSlotKind.Drawer);
  Expect.that(CabinetSlotKind.fromRaw("unknown") == null);

  Expect.equal(wall.wallCabinetRuns.length, 1);
  Expect.equal(wall.allCabinetRuns().length, 2);
  final wallRun = wall.wallCabinetRuns[0];
  Expect.equal(wallRun.id, "w1");
  Expect.equal(wallRun.along, 200);
  Expect.equal(wallRun.elevationMm, 1450);
  Expect.that(wallRun.isWallRun());
  Expect.equal(wallRun.slotCount(), 2);
  Expect.equal(wallRun.spanMm(), 1400);
  Expect.equal(wallRun.maxHeightMm(), 720);
  for (s in wallRun.slots) {
    Expect.equal(s.kind, CabinetSlotKind.Wall);
    Expect.equal(s.widthMm, 700);
    Expect.equal(s.shelves, 2);
  }

  // PlanDrawing footprints honor custom slot widths and overhead depth.
  final baseBox = PlanDrawing.cabinets(wall) ?? throw Exception("Missing base footprint");
  Expect.equal(baseBox.west, 200.0);
  Expect.equal(baseBox.east, 2800.0);
  Expect.equal(baseBox.south, 50.0);
  Expect.equal(baseBox.north, 610.0);
  final baseSlots = PlanDrawing.cabinetSlots(wall, baseRun);
  Expect.equal(baseSlots.length, 4);
  Expect.equal(baseSlots[1].kind, CabinetSlotKind.Sink);
  Expect.equal(baseSlots[1].footprint.west, 800.0);
  Expect.equal(baseSlots[1].footprint.east, 1600.0);

  final upperBoxes = PlanDrawing.wallCabinets(wall);
  Expect.equal(upperBoxes.length, 1);
  Expect.equal(upperBoxes[0].west, 200.0);
  Expect.equal(upperBoxes[0].east, 1600.0);
  Expect.equal(upperBoxes[0].north - upperBoxes[0].south, PlanDrawing.WALL_CABINET_DEPTH * 1.0);
  final upperSlots = PlanDrawing.cabinetSlots(wall, wallRun);
  Expect.equal(upperSlots.length, 2);
  Expect.that(upperSlots[0].overhead);

  // BaseCabinets generates 3D panels for both runs cleanly.
  final allParts = BaseCabinets.parts(wall, level);
  Expect.that(allParts.exists(p -> p.component.id.startsWith("c1/cabinet/4/")));
  Expect.that(allParts.exists(p -> p.component.id.startsWith("w1/cabinet/2/")));
}

@:test function wallRunRespectsElevationAwareOpeningClearanceAndAuthoringHelpers():Void {
  final base = bareWall();
  final wallId = base.levels[0].walls[0].id;

  // Low window (sill 800, height 600 -> top 1400 mm) clears an upper wallRun at 1450 mm.
  final lowWin = Authoring.opening(base, wallId, "window", 400, 900, 600, 800).unwrap();
  final addedClear = CabinetEdit.addWallRun(lowWin, wallId, 0, 3, "positive", 1450).unwrap();
  final clearRun = addedClear.levels[0].walls[0].wallCabinetRuns[0];
  Expect.equal(clearRun.along, 0);
  Expect.equal(clearRun.elevationMm, 1450);
  Expect.equal(clearRun.count, 3);
  Expect.that(BaseCabinets.parts(addedClear.levels[0].walls[0], addedClear.levels[0]).length > 0);

  // Tall window (sill 800, height 1000 -> top 1800 mm) overlaps [1450, 2170], pushing wallRun past 1300 mm.
  final tallWin = Authoring.opening(base, wallId, "window", 400, 900, 1000, 800).unwrap();
  final addedMoved = CabinetEdit.addWallRun(tallWin, wallId, 0, 3, "positive", 1450).unwrap();
  final movedRun = addedMoved.levels[0].walls[0].wallCabinetRuns[0];
  Expect.equal(movedRun.along, 1300);
  Expect.that(BaseCabinets.parts(addedMoved.levels[0].walls[0], addedMoved.levels[0]).length > 0);

  // Remove works on wallRun as well as baseRun.
  final removed = CabinetEdit.remove(addedMoved, movedRun.id).unwrap();
  Expect.equal(removed.levels[0].walls[0].wallCabinetRuns.length, 0);

  // setUnitKind and setUnitWidth edit authored slots and validate bounds/placement.
  final full = exampleFullKitchen();
  final widened = CabinetEdit.setUnitWidth(full, "u1", 800).unwrap();
  Expect.equal(widened.levels[0].walls[0].cabinetRun?.spanMm() ?? 0, 2800);
  final retyped = CabinetEdit.setUnitKind(widened, "u1", CabinetSlotKind.Base).unwrap();
  final retypedRun = retyped.levels[0].walls[0].cabinetRun ?? throw Exception("Missing retyped run");
  Expect.equal(retypedRun.slots[0].kind, CabinetSlotKind.Base);

  // Validation refusals for out-of-range width, wall kind on baseRun, and exceeding wall length.
  Expect.that(CabinetEdit.setUnitWidth(full, "u1", 150).isErr());
  Expect.that(CabinetEdit.setUnitWidth(full, "u1", 1300).isErr());
  Expect.that(CabinetEdit.setUnitKind(full, "u1", CabinetSlotKind.Wall).isErr());
  Expect.that(CabinetEdit.setUnitKind(full, "uw1", CabinetSlotKind.Base).isErr());
  // Widening u1 from 600 -> 1200 pushes total end to 200 + 3200 = 3400 > 3200 wall length.
  Expect.that(CabinetEdit.setUnitWidth(full, "u1", 1200).isErr());
}
