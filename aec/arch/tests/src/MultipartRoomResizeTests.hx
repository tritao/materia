import materia.arch.Plan;
import materia.arch.RoomResize;
import materia.bim.core.Boundary.Face;
import std.test.Expect;

function lRoomPlan(?partFields:String):Plan {
  final extra = partFields ?? "x = 4000mm y = 0mm width = 2000mm depth = 2000mm";
  final source = 'Building "L-Room" #1 {\n'
    + '  exterior = "e0"\n'
    + '  assembly "Wall" #e0 { layer "Core" #e1 { thickness = 200mm } }\n'
    + '  level "Ground" #10 {\n'
    + '    elevation = 0m\n'
    + '    height = 3m\n'
    + '    slab = 200mm\n'
    + '    space "Living" #a1 {\n'
    + '      use = "living"\n'
    + '      width = 4000mm\n'
    + '      depth = 4000mm\n'
    + '      part "Alcove" #p1 { $extra }\n'
    + '    }\n'
    + '  }\n'
    + '}\n';
  return Plan.load(source).unwrap();
}

@:test function exteriorPartFacesSkipsInternalSeams():Void {
  final plan = lRoomPlan();
  final room = plan.levels[0].spaces[0];
  Expect.equal(room.parts.length, 2);
  Expect.equal(RoomResize.partCoordinate(room.parts[1], West), 4000);
  Expect.equal(RoomResize.partCoordinate(room.parts[1], East), 6000);
  Expect.equal(RoomResize.partCoordinate(room.parts[1], South), 0);
  Expect.equal(RoomResize.partCoordinate(room.parts[1], North), 2000);

  final exposed = RoomResize.exteriorPartFaces(room);
  Expect.equal(exposed.length, 6);
  // Internal shared seam: #a1 East abuts #p1 West -> both must be suppressed.
  Expect.that(!exposed.exists(item -> item.part.id == "a1" && item.face == East));
  Expect.that(!exposed.exists(item -> item.part.id == "p1" && item.face == West));
  // All 6 exposed faces must be present.
  Expect.that(exposed.exists(item -> item.part.id == "a1" && item.face == West));
  Expect.that(exposed.exists(item -> item.part.id == "a1" && item.face == North));
  Expect.that(exposed.exists(item -> item.part.id == "a1" && item.face == South));
  Expect.that(exposed.exists(item -> item.part.id == "p1" && item.face == East));
  Expect.that(exposed.exists(item -> item.part.id == "p1" && item.face == North));
  Expect.that(exposed.exists(item -> item.part.id == "p1" && item.face == South));
}

@:test function movePartFaceResizesLRoomParts():Void {
  final plan = lRoomPlan();

  // Extend alcove east face: 6000 -> 7000
  final wider = RoomResize.movePartFace(plan, "a1", "p1", East, 7000).unwrap();
  final widerRoom = wider.levels[0].spaces[0];
  Expect.equal(widerRoom.parts[1].width, 3000);
  Expect.equal(widerRoom.parts[1].east(), 7000);
  Expect.equal(widerRoom.width, 7000);
  Expect.equal(widerRoom.areaM2(), 22.0);

  // Extend alcove north face: 2000 -> 2600
  final deeper = RoomResize.movePartFace(wider, "a1", "p1", North, 2600).unwrap();
  Expect.equal(deeper.levels[0].spaces[0].parts[1].depth, 2600);
  Expect.equal(deeper.levels[0].spaces[0].parts[1].north(), 2600);

  // Pull alcove south face outward: 0 -> -500 (north stays fixed at 2600)
  final south = RoomResize.movePartFace(deeper, "a1", "p1", South, -500).unwrap();
  final southPart = south.levels[0].spaces[0].parts[1];
  Expect.equal(southPart.y, -500);
  Expect.equal(southPart.depth, 3100);
  Expect.equal(southPart.north(), 2600);

  // Pull primary space west face outward (materializes omitted x = 0mm cleanly)
  final west = RoomResize.movePartFace(plan, "a1", "a1", West, -600).unwrap();
  final primary = west.levels[0].spaces[0].parts[0];
  Expect.equal(primary.x, -600);
  Expect.equal(primary.width, 4600);
  Expect.equal(primary.east(), 4000);

  // No-op returns original plan unchanged.
  Expect.that(RoomResize.movePartFace(plan, "a1", "p1", East, 6000).unwrap() == plan);
}

@:test function movePartFaceRejectsCollapseDisconnectAndOverlap():Void {
  final plan = lRoomPlan();

  // Minimum part dimension is 500 mm.
  Expect.that(RoomResize.movePartFace(plan, "a1", "p1", East, 4400).isErr());
  Expect.that(RoomResize.movePartFace(plan, "a1", "p1", North, 400).isErr());
  Expect.that(RoomResize.movePartFace(plan, "a1", "p1", East, 4500).isOk());

  // Moving primary south face to 2500 disconnects #a1 (y: 2500..4000) from #p1 (y: 0..2000).
  Expect.that(RoomResize.movePartFace(plan, "a1", "a1", South, 2500).isErr());

  // Moving #p1 west face into #a1 overlaps both parts.
  Expect.that(RoomResize.movePartFace(plan, "a1", "p1", West, 3500).isErr());

  // Moving #p1 west face away from #a1 disconnects both parts.
  Expect.that(RoomResize.movePartFace(plan, "a1", "p1", West, 4500).isErr());

  // Unknown ids fail cleanly.
  Expect.that(RoomResize.movePartFace(plan, "missing", "p1", East, 6500).isErr());
  Expect.that(RoomResize.movePartFace(plan, "a1", "missing", East, 6500).isErr());
}

@:test function movePartFaceProtectsFormulas():Void {
  final widthFormula = lRoomPlan("x = 4000mm y = 0mm width = 1000mm + 1000mm depth = 2000mm");
  switch RoomResize.movePartFace(widthFormula, "a1", "p1", East, 6500) {
    case Err(msg): Expect.equal(msg, "Edit the formula in Source");
    case Ok(_): Expect.fail("Expected formula rejection for part width");
  }

  final yFormula = lRoomPlan("x = 4000mm y = 0mm + 0mm width = 2000mm depth = 2000mm");
  switch RoomResize.movePartFace(yFormula, "a1", "p1", South, -400) {
    case Err(msg): Expect.equal(msg, "Edit the formula in Source");
    case Ok(_): Expect.fail("Expected formula rejection for part y");
  }
}
