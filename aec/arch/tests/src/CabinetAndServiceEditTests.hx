import materia.arch.Authoring;
import materia.arch.CabinetEdit;
import materia.arch.Plan;
import materia.arch.ServiceEdit;
import materia.arch.ServiceLayout;
import materia.arch.ServiceLayout.ServicePoint;
import materia.bim.core.CabinetRun;
import std.test.Expect;

/** One standalone wall, 5000 mm long, on the empty level "10". */
function bareWall(vertical:Bool = false):Plan
  return Authoring.wall(Authoring.template("Empty").unwrap(), "10",
    {x: 0, y: 0, ex: vertical ? 0 : 5000, ey: vertical ? 5000 : 0}, "e1").unwrap();

function wallId(plan:Plan):String return plan.levels[0].walls[0].id;

function runOf(plan:Plan):CabinetRun
  return plan.levels[0].walls[0].cabinetRun ?? throw Exception("Missing cabinet run");

/** Cabinets from `along` on a bare wall with a door from 2000 to 2900 mm. */
function besideDoor(along:Int, count:Int):Plan {
  final base = bareWall();
  final door = Authoring.opening(base, wallId(base), "door", 2000, 900, 2100).unwrap();
  return CabinetEdit.placeAt(door, wallId(base), along, count, "positive").unwrap();
}

function refusal<T>(result:Result<T, String>):String return switch result {
  case Ok(_): throw Exception("Expected a refusal");
  case Err(reason): reason;
}

/** The plan as a later session reads it from its file. */
function reloaded(plan:Plan):Plan return Plan.load(plan.binding.document.source).unwrap();

function emptyPlan():Plan return Authoring.template("Empty").unwrap();

function pointOf(plan:Plan, id:String):ServicePoint
  return ServiceLayout.routes(plan).unwrap().points.find(p -> p.id == id) ?? throw Exception('Missing point #$id');

function pathOf(plan:Plan, run:String):Array<String>
  return plan.binding.value.serviceRun.find(r -> r.header.id == run)?.path ?? throw Exception('Missing run #$run');

@:test function cabinetsStartWhereAsked():Void {
  for (vertical in [false, true]) {
    final base = bareWall(vertical);
    final placed = CabinetEdit.placeAt(base, wallId(base), 1200, 2, "negative").unwrap();
    final run = runOf(reloaded(placed));
    Expect.equal(run.along, 1200);
    Expect.equal(run.count, 2);
    Expect.that(!run.positiveSide);
    // An existing run takes the new place and keeps its ID.
    final again = CabinetEdit.placeAt(placed, wallId(base), 700, 3, "positive").unwrap();
    Expect.equal(runOf(again).id, run.id);
    Expect.equal(runOf(again).along, 700);
    Expect.equal(runOf(again).count, 3);
    Expect.that(runOf(again).positiveSide);
  }
}

@:test function cabinetsStayOnTheWallAndClearOfOpenings():Void {
  Expect.equal(runOf(besideDoor(-400, 2)).along, 0);
  Expect.equal(runOf(besideDoor(9000, 2)).along, 3800);
  // Over the door, the run goes to the nearer side of it.
  Expect.equal(runOf(besideDoor(1500, 2)).along, 800);
  Expect.equal(runOf(besideDoor(2100, 2)).along, 2900);
  final base = bareWall();
  final door = Authoring.opening(base, wallId(base), "door", 2000, 900, 2100).unwrap();
  Expect.equal(refusal(CabinetEdit.placeAt(door, wallId(base), 0, 4, "positive")),
    "No clear stretch of this wall fits 4 cabinets");
  // Only a sill below the top of the cabinets is in the way.
  for (sill in [719, 720]) {
    final window = Authoring.opening(base, wallId(base), "window", 2000, 900, 1000, sill).unwrap();
    final placed = CabinetEdit.placeAt(window, wallId(base), 1500, 2, "positive").unwrap();
    Expect.equal(runOf(placed).along, sill == 719 ? 800 : 1500);
  }
}

@:test function cabinetRunSlides():Void {
  final base = besideDoor(0, 2);
  final id = runOf(base).id;
  final moved = CabinetEdit.move(base, id, 500).unwrap();
  Expect.equal(moved.binding.document.source, base.binding.document.source.replace("along = 0mm", "along = 500mm"));
  Expect.equal(runOf(CabinetEdit.move(base, id, 1000).unwrap()).along, 800);
  Expect.equal(runOf(CabinetEdit.move(base, id, 4900).unwrap()).along, 3800);
  Expect.that(CabinetEdit.move(base, id, -100).unwrap() == base);
  Expect.equal(refusal(CabinetEdit.move(base, wallId(base), 100)), "Select a cabinet run");
}

@:test function cabinetRunGrowsToTheNextObstacle():Void {
  final base = besideDoor(200, 1);
  final id = runOf(base).id;
  final grown = CabinetEdit.resize(base, id, 9).unwrap();
  Expect.equal(runOf(grown).count, 3);
  Expect.equal(runOf(grown).along, 200);
  Expect.equal(runOf(CabinetEdit.resize(grown, id, 2).unwrap()).count, 2);
  Expect.that(CabinetEdit.resize(grown, id, 3).unwrap() == grown);
  Expect.equal(refusal(CabinetEdit.resize(base, id, 0)), "Enter one cabinet or more");
}

@:test function cabinetRunFlipsAndGoes():Void {
  final base = bareWall();
  final placed = CabinetEdit.placeAt(base, wallId(base), 600, 2, "positive").unwrap();
  final id = runOf(placed).id;
  final flipped = CabinetEdit.flipSide(placed, id).unwrap();
  Expect.that(!runOf(flipped).positiveSide);
  Expect.equal(CabinetEdit.flipSide(flipped, id).unwrap().binding.document.source, placed.binding.document.source);
  final bare = CabinetEdit.remove(placed, id).unwrap();
  Expect.that(bare.levels[0].walls[0].cabinetRun == null);
  Expect.that(reloaded(bare).binding.document.byId(id) == null);
  Expect.equal(refusal(CabinetEdit.remove(placed, wallId(base))), "Select a cabinet run");
}

@:test function onlyStandaloneWallsTakeCabinets():Void {
  final standalone = "Cabinets need a standalone wall. This one belongs to a room.";
  final house = Authoring.template("House").unwrap();
  final level = house.levels[0];
  final outer = level.walls.find(w -> w.owner != "" && w.neighbor == "") ?? throw Exception("Missing outer wall");
  final shared = level.walls.find(w -> w.neighbor != "") ?? throw Exception("Missing shared wall");
  for (wall in [outer, shared]) {
    Expect.equal(refusal(CabinetEdit.place(house, wall.id, 1, "positive")), standalone);
    Expect.equal(refusal(CabinetEdit.placeAt(house, wall.id, 0, 1, "positive")), standalone);
    // The preview under the pointer asks `nearest`, and must refuse what the click refuses.
    Expect.equal(refusal(CabinetEdit.nearest(level, wall, 1, 0)), standalone);
  }
}

@:test function wallsThatEncloseANamedRoomTakeCabinets():Void {
  var plan = emptyPlan();
  for (side in [
    {x: 0, y: 0, ex: 4000, ey: 0},
    {x: 4000, y: 0, ex: 4000, ey: 3000},
    {x: 0, y: 3000, ex: 4000, ey: 3000},
    {x: 0, y: 0, ex: 0, ey: 3000}
  ]) {
    plan = Authoring.wall(plan, "10", side, "e1").unwrap();
  }
  final named = Authoring.promote(plan, "10", 2000, 1500, "Kitchen").unwrap();
  Expect.equal(named.levels[0].spaces.length, 1);
  final placed = CabinetEdit.placeAt(named, wallId(named), 800, 3, "positive").unwrap();
  Expect.equal(runOf(reloaded(placed)).count, 3);
  final bare = CabinetEdit.remove(placed, runOf(placed).id).unwrap();
  Expect.equal(bare.levels[0].spaces.length, 1);
  Expect.that(bare.levels[0].walls.all(w -> w.cabinetRun == null));
}

@:test function removedCabinetsLeaveTheWallAsItWas():Void {
  final base = besideDoor(0, 2);
  final id = runOf(base).id;
  final bare = CabinetEdit.remove(base, id).unwrap();
  Expect.equal(bare.levels[0].walls[0].openings.length, 1);
  Expect.equal(refusal(CabinetEdit.remove(bare, id)), "Select a cabinet run");
  // The wall is free for a new run, which does not take the old ID.
  final again = CabinetEdit.placeAt(bare, wallId(bare), 0, 2, "negative").unwrap();
  Expect.that(runOf(again).id != id && !runOf(again).positiveSide);
}

@:test function serviceSizesFollowTheSystem():Void {
  final sizes = [
    "cold" => 20,
    "hot" => 20,
    "waste" => 110,
    "extract" => 125,
    "refrigerant" => 16,
    "condensate" => 20,
    "electrical" => 20,
    "telecom" => 20,
    "rain" => 75
  ];
  for (system => size in sizes) Expect.equal(ServiceEdit.defaultDiameterMm(system), size);
}

@:test function servicePointsAreAddedAndMoved():Void {
  final base = emptyPlan();
  final added = ServiceEdit.addPoint(base, "10", 1000, -250, 550, "Inlet").unwrap();
  final p = pointOf(reloaded(added.plan), added.id);
  Expect.equal(p.label, "Inlet");
  Expect.equal(p.x, 1000.0);
  Expect.equal(p.y, -250.0);
  Expect.equal(p.z, 550.0);
  final moved = ServiceEdit.movePoint(added.plan, added.id, -1200, 300).unwrap();
  Expect.equal(moved.binding.document.source,
    added.plan.binding.document.source.replace("x = 1000mm", "x = -1200mm").replace("y = -250mm", "y = 300mm"));
  Expect.equal(pointOf(ServiceEdit.movePoint(moved, added.id, -1200, 300, 900).unwrap(), added.id).z, 900.0);
  Expect.that(ServiceEdit.movePoint(moved, added.id, -1200, 300).unwrap() == moved);
  Expect.equal(refusal(ServiceEdit.addPoint(base, "missing", 0, 0, 0)), "Select a storey");
  Expect.equal(refusal(ServiceEdit.movePoint(base, "10", 0, 0)), "Select a service point");
}

@:test function hostedPointsKeepTheirHost():Void {
  final base = bareWall();
  final wall = wallId(base);
  final source = base.binding.document.source;
  final prefix = source.splitOnceLast("}")?.before ?? source;
  final plan = Plan.load(prefix
    + '  servicePoint "On wall" #w1 { wall = "$wall" along = 1000mm height = 500mm }\n'
    + '  servicePoint "From end" #w2 { wall = "$wall" fromEnd = 1000mm height = 500mm }\n'
    + '  servicePoint "Follower" #w3 { from = "w1" dx = 0.2m }\n}\n').unwrap();
  final slid = ServiceEdit.movePoint(plan, "w1", 1700, 900).unwrap();
  Expect.equal(pointOf(slid, "w1").x, 1700.0);
  Expect.equal(pointOf(slid, "w1").y, pointOf(plan, "w1").y);
  Expect.equal(pointOf(slid, "w3").x, 1900.0);
  Expect.equal(pointOf(ServiceEdit.movePoint(plan, "w2", 3500, 0).unwrap(), "w2").x, 3500.0);
  final y = Math.round(pointOf(plan, "w3").y);
  final offset = ServiceEdit.movePoint(plan, "w3", 1500, y + 400, 800).unwrap();
  Expect.equal(pointOf(offset, "w3").x, 1500.0);
  Expect.equal(pointOf(offset, "w3").y, y + 400.0);
  Expect.equal(pointOf(offset, "w3").z, 800.0);
  Expect.that(offset.binding.document.source.contains("dx = 0.5m"));
  Expect.that(refusal(ServiceEdit.movePoint(plan, "w1", 6000, 0)).contains("beyond the end of wall"));
  Expect.equal(refusal(ServiceEdit.removePoint(plan, "w1")), "The point Follower follows this point. Remove it first");
}

@:test function runConnectsExistingPoints():Void {
  final a = ServiceEdit.addPoint(emptyPlan(), "10", 0, 0, 550).unwrap();
  final b = ServiceEdit.addPoint(a.plan, "10", 2000, 0, 550).unwrap();
  final run = ServiceEdit.addRun(b.plan, "cold", 25, [a.id, b.id], "Cold inlet").unwrap();
  final segments = ServiceLayout.routes(reloaded(run.plan)).unwrap().segments;
  Expect.equal(segments.length, 1);
  Expect.equal(segments[0].id, run.id);
  Expect.equal(segments[0].diameter, 25);
  Expect.equal(segments[0].length(), 2000.0);
  Expect.equal(refusal(ServiceEdit.addRun(b.plan, "cold", 25, [a.id])), "Choose two or more points");
  Expect.equal(refusal(ServiceEdit.addRun(b.plan, "cold", 0, [a.id, b.id])), "Enter a positive diameter in mm");
  Expect.equal(refusal(ServiceEdit.addRun(b.plan, "cold", 25, [a.id, "none"])), "Unknown service point #none");
}

@:test function everySystemCanBeDrawn():Void {
  final corners = [{x: 0, y: 0}, {x: 3000, y: 0}, {x: 3000, y: 0}, {x: 3000, y: 2000}];
  for (system in ["cold", "hot", "waste", "extract", "refrigerant", "condensate", "electrical", "telecom", "rain"]) {
    final size = ServiceEdit.defaultDiameterMm(system);
    final drawn = ServiceEdit.addPolylineRun(emptyPlan(), "10", system, size, 200, corners).unwrap();
    final routes = ServiceLayout.routes(reloaded(drawn.plan)).unwrap();
    Expect.equal(drawn.pointIds.length, 3);
    Expect.equal(routes.segments.length, 2);
    Expect.that(routes.segments.all(s -> s.id == drawn.runId && s.system == system && s.diameter == size));
    // 5 m of drain falls 50 mm.
    final heights = [for (id in drawn.pointIds) pointOf(drawn.plan, id).z];
    Expect.equal(heights.join(","), ServiceEdit.falls(system) ? "200,170,150" : "200,200,200");
  }
}

@:test function routesJoinThePointsAtTheirEnds():Void {
  final trunk = ServiceEdit.addPolylineRun(emptyPlan(), "10", "electrical", 20, 2400,
    [{x: 0, y: 0}, {x: 3000, y: 0}, {x: 6000, y: 0}]).unwrap();
  final branch = ServiceEdit.addPolylineRun(trunk.plan, "10", "electrical", 20, 2400,
    [{x: 3000, y: 0}, {x: 3000, y: 2000}]).unwrap();
  Expect.equal(branch.pointIds[0], trunk.pointIds[1]);
  Expect.equal(ServiceLayout.routes(branch.plan).unwrap().points.count(p -> p.device == "board"), 1);
  Expect.equal(refusal(ServiceEdit.addPolylineRun(trunk.plan, "10", "electrical", 20, 2400,
    [{x: 500, y: 500}, {x: 900, y: 500}])), "Start at the board or at a point that it already feeds");
  // Another system crosses the same place at its own point.
  final water = ServiceEdit.addPolylineRun(trunk.plan, "10", "cold", 20, 2400,
    [{x: 3000, y: 0}, {x: 3000, y: 2000}]).unwrap();
  Expect.that(water.pointIds[0] != trunk.pointIds[1]);
}

@:test function waypointIsSplicedIntoThePath():Void {
  final drawn = ServiceEdit.addPolylineRun(emptyPlan(), "10", "waste", 110, 200,
    [{x: 0, y: 0}, {x: 4000, y: 0}, {x: 4000, y: 2000}]).unwrap();
  final bent = ServiceEdit.insertWaypoint(drawn.plan, drawn.runId, 1, 4000, 1000).unwrap();
  final ids = drawn.pointIds;
  Expect.equal(pathOf(reloaded(bent.plan), drawn.runId).join(","), [ids[0], ids[1], bent.pointId, ids[2]].join(","));
  Expect.equal(pointOf(bent.plan, bent.pointId).z, 150.0);
  Expect.equal(ServiceLayout.routes(bent.plan).unwrap().segments.length, 3);
  Expect.equal(refusal(ServiceEdit.insertWaypoint(drawn.plan, drawn.runId, 2, 0, 0)), "Choose a segment of the run");
  Expect.equal(refusal(ServiceEdit.insertWaypoint(drawn.plan, "none", 0, 0, 0)), "Select a service run");
}

@:test function spliceKeepsTheLayoutOfThePath():Void {
  final drawn = ServiceEdit.addPolylineRun(emptyPlan(), "10", "cold", 20, 550,
    [{x: 0, y: 0}, {x: 4000, y: 0}, {x: 4000, y: 2000}]).unwrap();
  final ids = drawn.pointIds;
  final path = '["${ids[0]}", "${ids[1]}", "${ids[2]}"]';
  final written = '[\n      #${ids[0]}, // inlet, main\n      #${ids[1]}, #${ids[2]}\n    ]';
  final source = drawn.plan.binding.document.source;
  Expect.that(source.contains(path));
  final plan = Plan.load(source.replace(path, written)).unwrap();
  final bent = ServiceEdit.insertWaypoint(plan, drawn.runId, 1, 4000, 1000).unwrap();
  Expect.equal(pathOf(bent.plan, drawn.runId)[2], bent.pointId);
  Expect.that(bent.plan.binding.document.source.contains(written.replace('#${ids[1]}, ',
    '#${ids[1]}, #${bent.pointId}, ')));
}

@:test function pointsGoOnlyWhenNothingUsesThem():Void {
  final drawn = ServiceEdit.addPolylineRun(emptyPlan(), "10", "cold", 20, 550, [{x: 0, y: 0}, {x: 4000, y: 0}],
    "Kitchen cold").unwrap();
  final first = drawn.pointIds[0];
  Expect.equal(refusal(ServiceEdit.removePoint(drawn.plan, first)),
    "The run Kitchen cold passes through this point. Remove the run first");
  final loose = ServiceEdit.removeRun(drawn.plan, drawn.runId).unwrap();
  Expect.equal(ServiceLayout.routes(loose).unwrap().segments.length, 0);
  Expect.equal(ServiceLayout.routes(loose).unwrap().points.length, 2);
  final less = ServiceEdit.removePoint(loose, first).unwrap();
  Expect.equal(ServiceLayout.routes(reloaded(less)).unwrap().points.length, 1);
  Expect.equal(refusal(ServiceEdit.removeRun(loose, drawn.runId)), "Select a service run");
  Expect.equal(refusal(ServiceEdit.removePoint(less, first)), "Select a service point");
}

@:test function sharedPointsOutliveARun():Void {
  final trunk = ServiceEdit.addPolylineRun(emptyPlan(), "10", "cold", 20, 550,
    [{x: 0, y: 0}, {x: 3000, y: 0}], "Trunk").unwrap();
  final branch = ServiceEdit.addPolylineRun(trunk.plan, "10", "cold", 20, 550,
    [{x: 3000, y: 0}, {x: 3000, y: 2000}], "Branch").unwrap();
  final joint = trunk.pointIds[1];
  final bent = ServiceEdit.insertWaypoint(branch.plan, branch.runId, 0, 3000, 1000).unwrap();
  final less = ServiceEdit.removeRun(bent.plan, trunk.runId).unwrap();
  Expect.equal(pathOf(reloaded(less), branch.runId).length, 3);
  Expect.equal(refusal(ServiceEdit.removePoint(less, joint)),
    "The run Branch passes through this point. Remove the run first");
  Expect.equal(ServiceLayout.routes(ServiceEdit.removePoint(less, trunk.pointIds[0]).unwrap()).unwrap().points.length,
    3);
}

@:test function refusedRoutesSayWhy():Void {
  final base = emptyPlan();
  Expect.equal(refusal(ServiceEdit.addPolylineRun(base, "10", "cold", 20, 550, [{x: 0, y: 0}, {x: 0, y: 0}])),
    "Choose two or more places for the route");
  Expect.equal(refusal(ServiceEdit.addPolylineRun(base, "10", "cold", 0, 550, [{x: 0, y: 0}, {x: 9, y: 0}])),
    "Enter a positive diameter in mm");
  final formula = ServiceEdit.addPoint(base, "10", 1000, 0, 550).unwrap();
  final plan = Plan.load(formula.plan.binding.document.source.replace("x = 1000mm", "x = 2 * 500mm")).unwrap();
  Expect.equal(refusal(ServiceEdit.movePoint(plan, formula.id, 0, 0)), "Edit the formula in Source");
}

/** A cold water route through three points, with a bend in the middle. */
function threePoints():{plan:Plan, runId:String, pointIds:Array<String>} return ServiceEdit.addPolylineRun(emptyPlan(),
  "10", "cold", 20, 550,
  [{x: 0, y: 0}, {x: 4000, y: 0}, {x: 4000, y: 2000}], "Kitchen cold").unwrap();

@:test function waypointLeavesThePathWithItsPoint():Void {
  final drawn = threePoints();
  final ids = drawn.pointIds;
  final less = ServiceEdit.removeWaypoint(drawn.plan, drawn.runId, ids[1]).unwrap();
  final again = reloaded(less);
  Expect.equal(pathOf(again, drawn.runId).join(","), [ids[0], ids[2]].join(","));
  Expect.that(again.binding.document.byId(ids[1]) == null);
  Expect.equal(ServiceLayout.routes(again).unwrap().segments.length, 1);
  Expect.equal(ServiceLayout.routes(again).unwrap().points.length, 2);
  Expect.equal(refusal(ServiceEdit.removeWaypoint(less, drawn.runId, ids[0])),
    "A service run needs at least two points; delete the run instead");
  Expect.equal(refusal(ServiceEdit.removeWaypoint(drawn.plan, "none", ids[1])), "Select a service run");
  Expect.equal(refusal(ServiceEdit.removeWaypoint(drawn.plan, drawn.runId, "none")), "Select a point of this run");
}

@:test function removedWaypointKeepsTheLayoutOfThePath():Void {
  final drawn = threePoints();
  final ids = drawn.pointIds;
  final path = '["${ids[0]}", "${ids[1]}", "${ids[2]}"]';
  final written = '[\n      #${ids[0]}, // inlet, main\n      #${ids[1]}, /* sink, [1] */ #${ids[2]}\n    ]';
  final source = drawn.plan.binding.document.source;
  final plan = Plan.load(source.replace(path, written)).unwrap();
  final results = [
    '[\n      // inlet, main\n      #${ids[1]}, /* sink, [1] */ #${ids[2]}\n    ]',
    '[\n      #${ids[0]}, // inlet, main\n      /* sink, [1] */ #${ids[2]}\n    ]',
    '[\n      #${ids[0]}, // inlet, main\n      #${ids[1]} /* sink, [1] */\n    ]'
  ];
  for (i in 0...3) {
    final less = ServiceEdit.removeWaypoint(plan, drawn.runId, ids[i]).unwrap();
    Expect.that(less.binding.document.source.contains(results[i]));
    Expect.equal(pathOf(reloaded(less), drawn.runId).join(","), ids.filter(id -> id != ids[i]).join(","));
  }
  // A line that held only the item goes with it.
  final lines = '[\n      "${ids[0]}",\n      "${ids[1]}",\n      "${ids[2]}"\n    ]';
  final stacked = Plan.load(source.replace(path, lines)).unwrap();
  for (i in 0...3) {
    final left = ids.filter(id -> id != ids[i]);
    final less = ServiceEdit.removeWaypoint(stacked, drawn.runId, ids[i]).unwrap();
    Expect.that(less.binding.document.source.contains('[\n      "${left[0]}",\n      "${left[1]}"'));
    Expect.equal(pathOf(reloaded(less), drawn.runId).join(","), left.join(","));
  }
  for (i in 0...3) {
    final less = ServiceEdit.removeWaypoint(drawn.plan, drawn.runId, ids[i]).unwrap();
    final left = ids.filter(id -> id != ids[i]);
    Expect.that(less.binding.document.source.contains('["${left[0]}", "${left[1]}"]'));
  }
}

@:test function waypointThatOthersUseStaysInThePlan():Void {
  final drawn = threePoints();
  final joint = drawn.pointIds[1];
  final branch = ServiceEdit.addPolylineRun(drawn.plan, "10", "cold", 20, 550,
    [{x: 4000, y: 0}, {x: 6000, y: 0}], "Branch").unwrap();
  final less = ServiceEdit.removeWaypoint(branch.plan, drawn.runId, joint).unwrap();
  Expect.that(reloaded(less).binding.document.byId(joint) != null);
  Expect.equal(pathOf(less, branch.runId)[0], joint);
  final source = drawn.plan.binding.document.source;
  final prefix = source.splitOnceLast("}")?.before ?? source;
  final followed = Plan.load(prefix
    + '  servicePoint "Follower" #w1 { from = "$joint" dx = 0.2m }\n}\n').unwrap();
  final kept = ServiceEdit.removeWaypoint(followed, drawn.runId, joint).unwrap();
  Expect.that(reloaded(kept).binding.document.byId(joint) != null);
  Expect.equal(pathOf(kept, drawn.runId).length, 2);
  Expect.equal(refusal(ServiceEdit.removePointOrWaypoint(followed, joint)),
    "The point Follower follows this point. Remove it first");
}

@:test function pointOrWaypointGoesOnlyWhenTheRoutesAllowIt():Void {
  final drawn = threePoints();
  final ids = drawn.pointIds;
  final less = ServiceEdit.removePointOrWaypoint(drawn.plan, ids[1]).unwrap();
  Expect.equal(pathOf(reloaded(less), drawn.runId).join(","), [ids[0], ids[2]].join(","));
  Expect.that(less.binding.document.byId(ids[1]) == null);
  Expect.equal(refusal(ServiceEdit.removePointOrWaypoint(less, ids[0])),
    "The run Kitchen cold needs this point. Remove the run first");
  final loose = ServiceEdit.removeRun(less, drawn.runId).unwrap();
  Expect.that(ServiceEdit.removePointOrWaypoint(loose, ids[0]).unwrap().binding.document.byId(ids[0]) == null);
  final branch = ServiceEdit.addPolylineRun(drawn.plan, "10", "cold", 20, 550,
    [{x: 4000, y: 0}, {x: 6000, y: 0}], "Branch").unwrap();
  Expect.equal(refusal(ServiceEdit.removePointOrWaypoint(branch.plan, ids[1])),
    "The runs Kitchen cold, Branch pass through this point. Remove all but one of them first");
  Expect.equal(refusal(ServiceEdit.removePointOrWaypoint(drawn.plan, drawn.runId)), "Select a service point");
}
