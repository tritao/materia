package archkit.tests;

import archkit.Plan;
import archkit.ServiceLayout;
import archkit.ServiceReview;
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

@:test function anchorsAreChecked():Void {
  rejects('servicePoint "P" #p { wall = "b9" height = 1m }', "Unknown wall #b9");
  rejects('servicePoint "P" #p { wall = #b9 height = 1m }', "#b9");
  rejects('servicePoint "P" #p { space = "a9" height = 1m }', "Unknown space #a9");
  rejects('servicePoint "P" #p { from = "p9" }', "Unknown service point #p9 for service point #p");
  rejects('servicePoint "P" #p { from = #q } servicePoint "Q" #q { from = #p }', "follows itself");
  rejects('servicePoint "P" #p { wall = #b1 along = 3500mm height = 1m }', "beyond the end");
  rejects('servicePoint "P" #p { wall = #b2 space = #a1 along = 1m height = 1m }', "no face to space #a1");
  rejects('servicePoint "P" #p { wall = #b1 from = #q height = 1m } $grid', "more than one anchor");
  rejects('servicePoint "P" #p { wall = #b1 height = 1m drop = 1m }', "one of height and drop");
  rejects('servicePoint "P" #p { wall = #b1 z = 1m }', "Use height, drop or dz");
  rejects('servicePoint "P" #p { wall = #b1 x = 1m height = 1m }', "x and y");
  rejects('servicePoint "P" #p { level = "10" x = 1m }', "one of z and drop");
  rejects('servicePoint "P" #p { level = "10" z = 1m along = 1m }', "along on service point #p needs a wall");
  rejects('servicePoint "P" #p { from = #q drop = 1m } $grid', "drop");
  rejects('servicePoint "P" #p { x = 1m z = 1m }', "Unknown level");
  rejects('servicePoint "P" #p { level = "11" space = #a0 height = 1m }', "not #11");
}
