package materia.arch.tests;

import materia.arch.Plan;
import materia.arch.ServiceLayout;
import materia.arch.ServiceReview;
import std.test.Expect;

/** Two rooms side by side, 4 m and 3 m wide, with a 100 mm partition between them at x = 4 m. */
function source(points:String, runs:String = "", extra:String = "", level:String = ""):String
  return 'Building "House" #1 {
  exterior = "e0" partition = "e1"
  assembly "Envelope" #e0 { layer "Exterior" #e01 { thickness = 300mm } }
  assembly "Partition" #e1 { layer "Interior" #e11 { thickness = 100mm } }
  assembly "Lining" #e2 { layer "Board" #e21 { thickness = 20mm } }
  wall "Shared" #b1 { owner = "a0" face = "east" neighbor = "a1" assembly = "e1" }
  wall "South" #b2 { owner = "a0" face = "south" assembly = "e0" }
  level "Ground" #10 { elevation = 100mm height = 3m slab = 200mm $level
    space "Kitchen" #a0 { use = "room" x = 0m width = 4m depth = 3m ceilingAssembly = "e2" ceilingHeight = 2500mm }
    space "Bath" #a1 { use = "room" x = 0m + space.id_a0.width width = 3m depth = 3m }
  }
  $extra
  $points
  $runs
}';

function load(points:String, runs:String = "", extra:String = "", level:String = ""):Plan
  return Plan.load(source(points, runs, extra, level)).unwrap();

/** Where the points `p` and `q` are, joined by a run. */
function placed(points:String, extra:String = ""):String
  return at(load(points, 'serviceRun "R" #r { system = "cold" diameter = 20mm path = [#p, #q] }', extra));

function at(plan:Plan):String {
  final s = ServiceLayout.resolve(plan).unwrap()[0];
  return '${s.a.x},${s.a.y},${s.a.z} ${s.b.x},${s.b.y},${s.b.z}';
}

function rejects(points:String, reason:String):Void
  switch Plan.load(source(points)) {
    case Ok(_): Expect.that(false);
    case Err(error): Expect.that(error.contains(reason));
  }

final grid = 'servicePoint "Q" #q { level = "10" x = 1m y = 1m z = 500mm }';

@:test function pointsStandOnWallFaces():Void {
  // The owner's face by default, the other one through its space, and into the wall with a negative offset.
  Expect.equal(placed('servicePoint "P" #p { wall = #b1 along = 1m offset = 30mm height = 1100mm } $grid'),
    "3920,1000,1200 1000,1000,600");
  Expect.that(placed('servicePoint "P" #p { wall = #b1 space = #a1 along = 1m offset = 30mm height = 1100mm } $grid')
    .startsWith("4080,1000,1200 "));
  Expect.that(placed('servicePoint "P" #p { wall = #b1 along = 1m offset = -50mm height = 1100mm } $grid')
    .startsWith("4000,1000,1200 "));
  Expect.that(placed('servicePoint "P" #p { wall = #b2 along = 1m offset = 30mm height = 0mm } $grid')
    .startsWith("1000,180,100 "));
}

@:test function pointsHangFromWhatIsAbove():Void {
  // The lined kitchen ceiling is at 2500 mm. The bath has none, so the slab above counts.
  Expect.equal(placed('servicePoint "P" #p { space = #a0 x = 1m y = 2m drop = 60mm }
    servicePoint "Q" #q { space = #a1 x = 1m y = 2m drop = 60mm }'),
    "1000,2000,2540 5000,2000,3040");
  Expect.equal(placed('servicePoint "P" #p { wall = #b1 along = 1m drop = 60mm }
    servicePoint "Q" #q { wall = #b1 space = #a1 along = 1m drop = 60mm }'),
    "3950,1000,2540 4050,1000,3040");
  final frame =
    'column "A" #c1 { base = "10" top = "10" x = 4500mm y = 1500mm width = 200mm depth = 200mm }
    column "B" #c2 { base = "10" top = "10" x = 6500mm y = 1500mm width = 200mm depth = 200mm }
    beam "Lintel" #c3 { level = "10" start = "c1" end = "c2" width = 200mm depth = 400mm }';
  Expect.that(placed('servicePoint "P" #p { level = "10" x = 5500mm y = 1500mm drop = 60mm } $grid', frame)
    .startsWith("5500,1500,2640 "));
}

@:test function pointsFollowOtherPoints():Void {
  // The order in the file does not matter.
  Expect.equal(placed('servicePoint "Q" #q { from = #m dz = -1m } servicePoint "M" #m { from = #p dx = 200mm dy = 50mm }
    servicePoint "P" #p { wall = #b1 along = 1m drop = 100mm }'),
    "3950,1000,2500 4150,1050,1500");
}

@:test function followersKeepTheirOwnHeight():Void {
  // Inside the wall there is no ceiling, so the one in front of the wall counts.
  Expect.equal(placed('servicePoint "P" #p { wall = #b1 along = 1m offset = -30mm height = 450mm }
    servicePoint "Q" #q { from = #p drop = -100mm }'),
    "3980,1000,550 3980,1000,2700");
  Expect.equal(placed('servicePoint "P" #p { wall = #b1 along = 1m offset = -30mm drop = 60mm }
    servicePoint "Q" #q { from = #p dx = -200mm height = 175mm }'),
    "3980,1000,2540 3780,1000,275");
}

@:test function pointsCanCountFromTheFarEnd():Void {
  final points = 'servicePoint "P" #p { wall = #b2 fromEnd = 200mm offset = 30mm height = 1m } $grid';
  Expect.that(placed(points).startsWith("3800,180,1100 "));
  final plan = load(points, 'serviceRun "R" #r { system = "cold" diameter = 20mm path = [#p, #q] }');
  Expect.that(at(plan.setLength("a0", "width", 3600).unwrap()).startsWith("3400,180,1100 "));
}

@:test function boxesAndFramesStandOnWalls():Void {
  final parts =
    'serviceFrame "F" #f { wall = #b1 along = 500mm width = 1m depth = 150mm height = 1450mm }
    serviceFrame "G" #g { wall = #b1 space = #a1 along = 500mm width = 1m depth = 150mm height = 1450mm }';
  final plan = load("", "", parts);
  function frames(house:Plan):String
    return [for (f in house.building.serviceFrames) '${f.x},${f.y},${f.width},${f.depth}'].join(" ");
  Expect.equal(frames(plan), "3800,500,150,1000 4050,500,150,1000");
  Expect.equal(plan.building.serviceFrames[0].face, West);
  Expect.equal(plan.building.serviceFrames[1].face, East);
  Expect.equal(frames(plan.setLength("a0", "width", 3600).unwrap()), "3400,500,150,1000 3650,500,150,1000");
  switch Plan.load(source("", "", parts.replace("along = 500mm", "along = 2500mm"))) {
    case Ok(_): Expect.that(false);
    case Err(error): Expect.that(error.contains("beyond the end of wall"));
  }
}

@:test function routesFollowWallsAndCeilings():Void {
  final points =
    'servicePoint "P" #p { wall = #b1 along = 1m offset = 30mm drop = 100mm }
    servicePoint "Q" #q { from = #p dy = 1m }';
  final run = 'serviceRun "R" #r { system = "cold" diameter = 20mm path = [#p, #q] }';
  final plan = load(points, run);
  Expect.equal(at(plan), "3920,1000,2500 3920,2000,2500");
  Expect.equal(at(plan.setLength("a0", "width", 3600).unwrap()), "3520,1000,2500 3520,2000,2500");
  Expect.equal(at(plan.setLength("a0", "ceilingHeight", 2300).unwrap()),
    "3920,1000,2300 3920,2000,2300");
  Expect.equal(at(plan.setLength("10", "elevation", 400).unwrap()), "3920,1000,2800 3920,2000,2800");
  // Without a ceiling of its own, the room follows the storey height.
  final bare = load(points.replace("#b1 along", "#b1 space = #a1 along"), run);
  Expect.equal(at(bare), "4080,1000,3000 4080,2000,3000");
  Expect.equal(at(bare.setLength("10", "height", 3200).unwrap()), "4080,1000,3200 4080,2000,3200");
  Expect.that(ServiceLayout.csv(plan) != ServiceLayout.csv(plan.setLength("a0", "width", 3600).unwrap()));
}

@:test function clashesFollowWallsAndCeilings():Void {
  function clashes(plan:Plan):String
    return [for (c in ServiceReview.clashes(plan).unwrap()) c.run + "/" + c.other].join(",");
  final column = 'column "Post" #c1 { base = "10" top = "10" x = 3500mm y = 1500mm width = 200mm depth = 200mm }';
  final points =
    'servicePoint "P" #p { wall = #b1 along = 1m offset = 30mm drop = 100mm }
    servicePoint "Q" #q { from = #p dy = 1m }
    servicePoint "D1" #d1 { level = "10" x = 3m y = 2500mm z = 2100mm }
    servicePoint "D2" #d2 { level = "10" x = 4500mm y = 2500mm z = 2100mm }
    servicePoint "E1" #e1p { wall = #b1 along = 2200mm offset = 30mm drop = 100mm }
    servicePoint "E2" #e2p { from = #e1p dy = 700mm }';
  final runs =
    'serviceRun "Pipe" #r { system = "cold" diameter = 20mm path = [#p, #q] }
    serviceRun "Conduit" #s { system = "hot" diameter = 20mm path = [#e1p, #e2p] }
    serviceRun "Duct" #t { system = "extract" diameter = 100mm path = [#d1, #d2] }';
  final plan = load(points, runs, column);
  Expect.equal(clashes(plan), "");
  // The wall brings its pipe to the post.
  final moved = plan.setLength("a0", "width", 3600).unwrap();
  Expect.equal(clashes(moved), "r/c1");
  Expect.that(ServiceReview.clashCsv(moved).unwrap().split("\r\n").length == 3);
  // The ceiling brings the other pipe down to the duct.
  final low = plan.setLength("a0", "ceilingHeight", 2200).unwrap();
  Expect.equal(clashes(low), "s/t");
  Expect.equal(ServiceReview.clashes(low).unwrap()[0].overlap, 60.0);
}

@:test function runsOfOneSystemMeetOnlyAtPoints():Void {
  final points =
    'servicePoint "A" #p1 { level = "10" x = 1m y = 1m z = 2m }
    servicePoint "B" #p2 { level = "10" x = 2m y = 1m z = 2m }
    servicePoint "C" #p3 { level = "10" x = 3m y = 1m z = 2m }
    servicePoint "D" #p4 { level = "10" x = 1500mm y = 500mm z = 2m }
    servicePoint "E" #p5 { level = "10" x = 1500mm y = 1500mm z = 2m }
    servicePoint "F" #p6 { level = "10" x = 2m y = 2m z = 2m }';
  function clashes(path:String):String {
    final plan = load(points,
      'serviceRun "Pipe" #r { system = "cold" diameter = 20mm path = [#p1, #p2] }
      serviceRun "Other" #s { system = "cold" diameter = 20mm path = [$path] }');
    return [for (c in ServiceReview.clashes(plan).unwrap()) c.run + "/" + c.other].join(",");
  }
  Expect.equal(clashes("#p2, #p3"), "");
  Expect.equal(clashes("#p2, #p6"), "");
  Expect.equal(clashes("#p4, #p5"), "r/s");
  // Back along the same line.
  Expect.equal(clashes("#p1, #p3"), "r/s");
}

@:test function anchorsAreChecked():Void {
  rejects('servicePoint "P" #p { wall = "b9" height = 1m }',
    "Wrong reference in servicePoint.id_p.wall: no block has the ID #b9");
  rejects('servicePoint "P" #p { wall = #b9 height = 1m }', "#b9");
  rejects('servicePoint "P" #p { space = "a9" height = 1m }', "no block has the ID #a9");
  rejects('servicePoint "P" #p { from = "p9" }', "no block has the ID #p9");
  rejects('servicePoint "P" #p { from = #q } servicePoint "Q" #q { from = #p }', "follows itself");
  rejects('servicePoint "P" #p { wall = #b1 along = 3500mm height = 1m }', "beyond the end");
  rejects('servicePoint "P" #p { wall = #b2 space = #a1 along = 1m height = 1m }', "no face to space #a1");
  rejects('servicePoint "P" #p { wall = #b1 from = #q height = 1m } $grid', "more than one anchor");
  rejects('servicePoint "P" #p { wall = #b1 height = 1m drop = 1m }', "one of height and drop");
  rejects('servicePoint "P" #p { wall = #b1 z = 1m }', "Use height, drop or dz");
  rejects('servicePoint "P" #p { wall = #b1 x = 1m height = 1m }', "x and y");
  rejects('servicePoint "P" #p { level = "10" x = 1m }', "one of z and drop");
  rejects('servicePoint "P" #p { level = "10" z = 1m along = 1m }', "along on service point #p needs a wall");
  rejects('servicePoint "P" #p { from = #q drop = 1m dz = 1m } $grid', "only one of dz, height and drop");
  rejects('servicePoint "P" #p { wall = #b1 along = 1m fromEnd = 1m height = 1m }', "both along and fromEnd");
  rejects('servicePoint "P" #p { wall = #b1 fromEnd = 3500mm height = 1m }', "beyond the end");
  rejects('servicePoint "P" #p { x = 1m z = 1m }', "Unknown level");
  rejects('servicePoint "P" #p { level = "11" space = #a0 height = 1m }',
    "Wrong reference in servicePoint.id_p.level: no block has the ID #11");
  rejects('level "Up" #11 { elevation = 9m height = 3m } servicePoint "P" #p { level = #11 space = #a0 height = 1m }',
    "Service point #p is on level #10, not #11");
}

/** A room with one slanted corner beside another one. The box around #a1 starts at (1 m, 2 m). */
function polygons(points:String, extra:String = ""):Result<Plan, String>
  return Plan.load('Building "House" #1 {
  assembly "Lining" #e2 { layer "Board" #e21 { thickness = 20mm } }
  level "Ground" #10 { elevation = 100mm height = 3m slab = 200mm
    polygonRoom "Studio" #a1 { thickness = 200mm ceilingAssembly = "e2" ceilingHeight = 2500mm
      corner "South" #b1 { x = 2m y = 2m }
      corner "Partition" #b2 { x = 5m y = 2m }
      corner "North" #b3 { x = 5m y = 6m }
      corner "West" #b4 { x = 1m y = 6m }
    }
    polygonRoom "Store" #a2 { thickness = 200mm
      corner "Front" #c1 { x = 5m y = 2m }
      corner "East" #c2 { x = 8m y = 2m }
      corner "Rear" #c3 { x = 8m y = 6m }
      corner "Return" #c4 { x = 5m y = 6m }
    }
  }
  $extra
  $points
  serviceRun "R" #r { system = "cold" diameter = 20mm path = [#p, #q] }
}');

@:test function pointsStandInPolygonRooms():Void {
  final points =
    'servicePoint "P" #p { space = #a1 x = 2m y = 1m height = 500mm }
    servicePoint "Q" #q { space = #a1 x = 2m y = 1m drop = 60mm }';
  final plan = polygons(points).unwrap();
  // The height is above the level and the drop is from the room's own ceiling.
  Expect.equal(at(plan), "3000,3000,600 3000,3000,2540");
  Expect.equal(at(plan.setLength("a1", "ceilingHeight", 2300).unwrap()), "3000,3000,600 3000,3000,2340");
  Expect.equal(at(plan.setLength("10", "elevation", 400).unwrap()), "3000,3000,900 3000,3000,2840");
  // The corner furthest west carries the points. One inside the box leaves them.
  Expect.equal(at(plan.setLength("b4", "x", 1500).unwrap()), "3500,3000,600 3500,3000,2540");
  Expect.equal(at(plan.setLength("b1", "x", 2300).unwrap()), "3000,3000,600 3000,3000,2540");
  // Without a ceiling of its own, the room follows the storey height.
  final bare = polygons(points.replace("#a1", "#a2")).unwrap();
  Expect.equal(at(bare), "7000,3000,600 7000,3000,3040");
  Expect.equal(at(bare.setLength("10", "height", 3200).unwrap()), "7000,3000,600 7000,3000,3240");
}

@:test function aRectangleAnchorsPointsAlikeAsAPolygon():Void {
  final points =
    'servicePoint "P" #p { space = #a1 x = 1200mm y = 700mm height = 500mm }
    servicePoint "Q" #q { from = #p dy = 1m }';
  function room(text:String):Plan return Plan.load('Building "House" #1 { exterior = "e0" partition = "e0"
    assembly "Wall" #e0 { layer "Core" #e01 { thickness = 200mm } }
    level "Ground" #10 { elevation = 0mm height = 3m slab = 200mm $text }
    $points
    serviceRun "R" #r { system = "cold" diameter = 20mm path = [#p, #q] }
  }')
    .unwrap();
  final rectangle = room('space "Room" #a1 { use = "room" x = 1m y = 2m width = 4m depth = 3m }');
  // The first corner does not matter.
  final polygon =
    room('polygonRoom "Room" #a1 { thickness = 200mm
    corner "A" #b1 { x = 5m y = 5m } corner "B" #b2 { x = 1m y = 5m }
    corner "C" #b3 { x = 1m y = 2m } corner "D" #b4 { x = 5m y = 2m } }');
  Expect.equal(at(polygon), "2200,2700,500 2200,3700,500");
  Expect.equal(at(polygon), at(rectangle));
}

@:test function polygonWallsHaveAFaceToEachRoom():Void {
  final points =
    'servicePoint "P" #p { wall = #b2 space = #a1 along = 1m offset = 30mm drop = 60mm }
    servicePoint "Q" #q { wall = #b2 space = #a2 along = 1m offset = 30mm drop = 60mm }';
  Expect.equal(at(polygons(points).unwrap()), "4870,3000,2540 5130,3000,3040");
}

@:test function polygonAnchorsAreChecked():Void {
  function refuses(point:String, reason:String):Void
    switch polygons('servicePoint "P" #p { $point } servicePoint "Q" #q { level = "10" x = 3m y = 3m z = 1m }') {
      case Ok(_): Expect.that(false);
      case Err(error): Expect.that(error.contains(reason));
    }
  // In the box, but beyond the slanted wall.
  refuses("space = #a1 x = 100mm y = 100mm height = 1m", "Service point #p is outside space #a1");
  refuses("space = #a1 x = 5m y = 1m height = 1m", "Service point #p is outside space #a1");
  refuses('space = "a9" height = 1m', "no block has the ID #a9");
  refuses("space = #a1 x = 2m y = 1m", "one of height and drop");
  // An edit that leaves a point outside is refused.
  final plan =
    polygons('servicePoint "P" #p { space = #a1 x = 3800mm y = 1m height = 1m }
    servicePoint "Q" #q { from = #p dy = 1m }')
    .unwrap();
  Expect.that(plan.setLength("b4", "x", 1800).isErr());
}
