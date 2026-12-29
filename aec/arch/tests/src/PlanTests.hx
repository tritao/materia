import materia.arch.Plan;
import materia.arch.Preview;
import materia.bim.core.Storey;
import std.test.Expect;

function sample():Plan return Plan.load(Embed.text("../../examples/house.hxon")).unwrap();

function single(body:String):String return 'Building "Test" #1 { level "Ground" #2 { elevation=0m height=3m $body } }';

function checkPerimeter(level:Storey):Void {
  var perimeter = 0.0;
  for (space in level.spaces) perimeter += 2.0 * (space.width * 1.0 + space.depth);
  var accounted = 0.0;
  for (edge in level.boundaries) {
    Expect.that(edge.levelId == level.id && edge.lengthMm() > 0);
    Expect.that(edge.owner != edge.neighbor);
    accounted += edge.lengthMm() * (edge.neighbor == null ? 1.0 : 2.0);
  }
  Expect.that(accounted == perimeter);
}

@:test function house():Void {
  final plan = sample();
  Expect.that(plan.areaM2() == 160 && plan.levels.length == 2);
  final ground = plan.levels[0];
  final upper = plan.levels[1];
  Expect.that(ground.spaces.length == 6 && upper.spaces.length == 7);
  Expect.that(upper.elevation == 3200 && upper.height == 3000);
  Expect.that(ground.boundaryMetres(true) == 24 && upper.boundaryMetres(true) == 29);
  for (storey in plan.levels) {
    Expect.that(storey.areaM2() == 80 && storey.boundaryMetres(false) == 36);
    checkPerimeter(storey);
  }
}

@:test function editAndRollback():Void {
  final plan = sample();
  final revised = plan.setLength("a1", "width", 6500).unwrap();
  Expect.that(revised.areaM2() == 168 && plan.areaM2() == 160);
  Expect.equal(revised.levels[0].spaces[1].x, 6500);
  Expect.equal(revised.levels[1].spaces[2].width, 4500);
  Expect.equal(revised.binding.model.evaluatedKeys().length, 7);
  Expect.that(revised.binding.model.reusedKeys().length > 0);
  Expect.equal(revised.binding.document.source, plan.binding.document.source.replace("width = 6m", "width = 6.5m"));
  Expect.that(Plan.load(revised.binding.document.source).unwrap().areaM2() == revised.areaM2());
  for (level in revised.levels) checkPerimeter(level);
  Expect.that(plan.setLength("b3", "width", 7000).isErr());
  Expect.that(plan.setLength("a1", "width", 3000).isErr());
  Expect.that(plan.setLength("bb", "width", 3000).isErr());
  Expect.equal(plan.setLength("10", "height", 3700).unwrap().levels[1].elevation, 3700);
  Expect.equal(plan.levels[1].elevation, 3200);
}

@:test function partialEdgesAndCorners():Void {
  final source =
    single('
    space "A" #a { use="lab" x=-1m width=1m depth=5m }
    space "B" #b { use="lab" y=1m width=2m depth=1m }
    space "C" #c { use="lab" y=2m width=1m depth=2m }
    space "D" #d { use="lab" x=1m y=4m width=1m depth=1m }
  ');
  final level = Plan.load(source).unwrap().levels[0];
  checkPerimeter(level);
  Expect.that(level.boundaryMetres(true) == 4);
  Expect.that(!level.boundaries.any(e -> e.neighbor == "d" || (e.owner == "d" && e.neighbor != null)));
  final east = level.boundaries.filter(e -> e.owner == "a" && e.x1 == 0 && e.x2 == 0);
  Expect.equal(east.length, 4);
  Expect.that(east[0].neighbor == null && east[1].neighbor == "b" && east[2].neighbor == "c"
    && east[3].neighbor == null);
  Expect.that(east[2].y1 == 2000 && east[2].y2 == 4000);
}

@:test function rejectBadInputs():Void {
  final valid = 'space "Study" #a { use="office" width=3m depth=200cm }';
  for (input in [
    valid.replace("#a", ""), valid.replace("Study", " "), valid.replace("office", ""),
    valid.replace("3m", "0mm"), valid.replace("3m", "-1m"), valid.replace("3m", "3"),
    valid.replace("3m", "0.1mm"), valid.replace("3m", "space.id_a.width"),
    valid.replace("3m", "space.id_ff.width"), valid.replace("3m", "1ft"),
    valid.replace("3m", "2147483647mm x=1mm"), valid + valid, valid + valid.replace("#a", "#b")
  ]) {
    Expect.that(Plan.load(single(input)).isErr(), input);
  }
  Expect.that(Plan.load('Building "Empty" #1 {}').isErr());
  Expect.that(Plan.load(single(valid).replace('height=3m', 'height=0m')).isErr());
}

@:test function elevationOrdering():Void {
  final source =
    'Building "House" #1 {
    level "Upper" #2 { elevation=0m height=3m space "Top" #3 { use="hall" width=2m depth=2m } }
    level "Lower" #4 { elevation=-3m height=3m space "Bottom" #5 { use="hall" width=2m depth=2m } }
  }';
  final plan = Plan.load(source).unwrap();
  Expect.equal(plan.levels[0].id, "4");
  Expect.that(Plan.load(source.replace("-3m", "-2m")).isErr());
  Expect.that(plan.levels[0].boundaryMetres(true) == 0 && plan.areaM2() == 8);
}

@:test function orderingAndIdentity():Void {
  final plan = sample();
  final living = plan.binding.document.byId("a1");
  if (living == null) throw Exception("Missing fixture");
  final changed = plan.binding.restructure([Rename(living, 0, "Family")]).unwrap();
  final renamed = Plan.resolve(changed).unwrap();
  Expect.equal(renamed.levels[0].spaces[0].label, "Family");
  Expect.equal(renamed.levels[0].spaces[0].id, "a1");
  Expect.equal(changed.model.evaluatedKeys().length, 0);
  Expect.that(renamed.areaM2() == plan.areaM2());
}

@:test function svg():Void {
  final plan = sample();
  final view = Preview.svg(plan);
  Expect.equal(view, Preview.svg(plan));
  Expect.equal(view.split('id="space-').length - 1, 13);
  final custom = Plan.load(single('space "<X> & Y" #a { use="lab" width=2m depth=2m }')).unwrap();
  Expect.that(Preview.svg(custom).find("&lt;X&gt; &amp; Y") != null);
}

@:test function construction():Void {
  final plan = sample();
  final ground = plan.building.storeys[0];
  Expect.equal(ground.clearHeight, 3000);
  Expect.equal(ground.slabs[0].thickness, 200);
  Expect.equal(ground.walls.length, plan.levels[0].boundaries.length - 1);
  Expect.that(!ground.walls.any(w -> w.owner == "a1" && w.neighbor == "a2"));
  final front = ground.walls.filter(w -> w.id == "c1")[0];
  Expect.equal(front.assembly.thickness, 300.0);
  Expect.equal(front.assembly.layers[1].material, "Insulation");
  Expect.equal(front.openings.length, 2);
  Expect.equal(front.openings[1].sill, 900);
  Expect.that(ground.walls.any(w -> w.id == "c5" && w.assembly.id == "e0"));
  Expect.that(ground.walls.any(w -> w.id == "c3" && w.vertical && w.x == 10000));
  Expect.that(ground.walls.any(w -> w.neighbor != "" && w.assembly.thickness == 120));
  Expect.equal(Preview.svg(plan).split('id="opening-').length - 1, 4);
  Expect.equal(plan.setLength("e02", "thickness",
    100).unwrap().building.storeys[0].walls.filter(w -> w.id == "c1")[0].assembly.thickness, 320.0);
  Expect.equal(front.assembly.thickness, 300.0);
}

@:test function constructionRollback():Void {
  final plan = sample();
  Expect.that(plan.setLength("d1", "along", 2500).isErr());
  Expect.that(plan.setLength("d2", "sill", 1700).isErr());
  Expect.that(plan.setLength("a1", "width", 4900).isErr());
  Expect.that(plan.setLength("20", "slab", 3200).isErr());
  Expect.that(plan.setLength("e02", "thickness", 0).isErr());
  final s = plan.binding.document.source;
  for (bad in [
    s.replace('owner = "a2"', 'owner = "ff"'),
    s.replace('partition = "e1"', 'partition = "ff"'),
    s.replace('open = true', 'open = true assembly = "e1"'),
    s.replace('wall "Entry"', 'wall "Duplicate" #f9 { owner="a1" face="south" } wall "Entry"')
  ]) {
    Expect.that(Plan.load(bad).isErr());
  }
  Expect.equal(plan.building.storeys[0].clearHeight, 3000);
}

@:test function ambiguousExposure():Void {
  final s =
    single('space "A" #a { use="lab" width=2m depth=5m } space "B" #b { use="lab" x=2m y=1m width=2m depth=1m }');
  Expect.equal(Plan.load(s).unwrap().building.storeys[0].walls.length, 0);
  Expect.that(Plan.load(s.replace('level "Ground"',
    'wall "Gap" #c { owner="a" face="east" open=true } level "Ground"')).isErr());
}

function joined(body:String):String {
  return single(body).replace('level "Ground"',
    'exterior="e" partition="e" assembly "Shell" #e { layer "Stone" #e1 { thickness=201mm } } level "Ground"');
}

@:test function cornerAndOpeningOffsets():Void {
  final room = 'space "Studio" #a { use="lab" width=3m depth=2m }';
  final source = joined(room);
  final plan = Plan.load(source).unwrap();
  final walls = plan.building.storeys[0].walls;
  var footprint = 0.0;
  for (w in walls) {
    footprint += w.span() * w.assembly.thickness;
    Expect.that(w.span() == (w.vertical ? 1799 : 3201));
    Expect.that(w.startTrim == (w.vertical ? 100.5 : -100.5));
  }
  Expect.that(footprint == 3201.0 * 2201 - 2799.0 * 1799);
  final door = source.replace('level "Ground"',
    'wall "West" #f { owner="a" face="west" door "Entry" #f1 { along=100mm width=1m height=2m } } level "Ground"');
  Expect.that(Plan.load(door).isErr());
  Expect.that(Plan.load(door.replace("100mm", "101mm")).isOk());
  Expect.that(Plan.load(source.replace("depth=2m", "depth=201mm")).isErr());
}

@:test function teeAndCross():Void {
  final grid =
    'space "SW" #a { use="office" width=2m depth=2m }
    space "SE" #b { use="office" x=2m width=2m depth=2m }
    space "NW" #c { use="office" y=2m width=2m depth=2m }
    space "NE" #d { use="office" x=2m y=2m width=2m depth=2m }';
  final walls = Plan.load(joined(grid)).unwrap().building.storeys[0].walls;
  Expect.equal(walls.length, 12);
  for (w in walls) {
    if (w.neighbor != "") Expect.that(w.span() == (w.vertical ? 1799 : 1899.5));
    for (v in walls) {
      if (v.id != w.id) {
        Expect.that(w.right() <= v.left() || v.right() <= w.left()
          || w.top() <= v.bottom() || v.top() <= w.bottom());
      }
    }
  }
  final narrowGap =
    joined('space "A" #a { use="lab" width=2m depth=2m }
    space "B" #b { use="lab" x=2100mm width=2m depth=2m }');
  Expect.that(Plan.load(narrowGap).isErr());
}

@:test function lineage():Void {
  final p = sample();
  final changed = p.setLength("a1", "width", 6500).unwrap();
  for (i in 0...2) {
    final was = p.building.storeys[i].walls;
    final now = changed.building.storeys[i].walls;
    for (w in was) Expect.equal(now.count(v -> v.id == w.id), 1);
    Expect.equal(now.length, was.length + (i == 0 ? 1 : 0));
  }
}

@:test function planPicking():Void {
  final level = sample().levels[0];
  Expect.that(materia.arch.PlanDrawing.element(level, 1200, 0, 30) == "d1");
  Expect.that(materia.arch.PlanDrawing.element(level, 2600, 0, 30) == "c1");
  Expect.that(materia.arch.PlanDrawing.element(level, 10000, 2000, 30) == "d3");
  Expect.that(materia.arch.PlanDrawing.element(level, 3000, 2500, 30) == "slab-a1");
  Expect.that(materia.arch.PlanDrawing.element(level, -1000, -1000, 30) == null);
}

@:test function resizeRiverside():Void {
  final plan = sample();
  final east = materia.arch.RoomResize.move(plan, "a1", East, 6500).unwrap();
  Expect.equal(east.levels[0].spaces[1].x, 6500);
  final west = materia.arch.RoomResize.move(plan, "a1", West, -500).unwrap();
  Expect.equal(west.levels[0].spaces[0].east(), 6000);
  final south = materia.arch.RoomResize.move(plan, "a1", South, -500).unwrap();
  Expect.equal(south.levels[0].spaces[0].north(), 5000);
  final north = materia.arch.RoomResize.move(plan, "a1", North, 5500).unwrap();
  Expect.equal(north.levels[0].spaces[5].y, 5500);
}

@:test function sharedResize():Void {
  final plan =
    Plan.load(single('
    space "Café" #a { use="lab" x=-1m width=100cm depth=4m }
    space "B" #b { use="lab" width=2m depth=2m }
    space "C" #c { use="lab" y=2m width=2m depth=2m }
  '))
    .unwrap();
  final revised = materia.arch.RoomResize.move(plan, "b", West, 250).unwrap();
  final rooms = revised.levels[0].spaces;
  Expect.that(rooms[0].east() == 250 && rooms[0].x == -1000);
  for (i in 1...3) Expect.that(rooms[i].x == 250 && rooms[i].east() == 2000);
  Expect.that(revised.binding.document.source.contains("width=125cm"));
  Expect.equal(Plan.load(revised.binding.document.source).unwrap().areaM2(), plan.areaM2());
  Expect.that(materia.arch.RoomResize.move(plan, "a", East, 2000).isErr());
  Expect.that(materia.arch.RoomResize.move(plan, "a", East, 0).unwrap() == plan);
  Expect.that(materia.arch.RoomResize.move(plan, "missing", East, 10).isErr());
}

@:test function resizeConstraints():Void {
  final plan = sample();
  final shared = materia.arch.RoomResize.move(plan, "a2", West, 6500).unwrap();
  final kitchen = shared.levels[0].spaces[1];
  Expect.that(kitchen.x == 6500 && kitchen.east() == 10000);
  Expect.equal(shared.levels[0].spaces[0].width, 6500);
  Expect.that(shared.binding.document.source.contains("x = space.id_a1.x + space.id_a1.width"));
  final alias = materia.arch.RoomResize.move(plan, "a2", North, 5400).unwrap();
  Expect.equal(alias.levels[0].spaces[0].depth, 5400);
  Expect.equal(alias.levels[0].spaces[1].depth, 5400);
  Expect.that(alias.binding.document.source.contains("depth = space.id_a1.depth"));
  final hall = materia.arch.RoomResize.move(plan, "a5", West, 6300).unwrap();
  Expect.that(hall.levels[0].spaces[4].x == 6300 && hall.levels[0].spaces[4].east() == 8000);
  final east = materia.arch.RoomResize.move(plan, "a5", East, 8100).unwrap();
  Expect.that(east.levels[0].spaces[4].east() == 8100 && east.levels[0].spaces[5].width == 1900);
  final south = materia.arch.RoomResize.move(plan, "a2", South, -400).unwrap();
  Expect.that(south.levels[0].spaces[1].y == -400 && south.levels[0].spaces[0].y == -400);
  final fixed = Plan.load(single('space "A" #a { use="lab" width=2m + 2m depth=5m }')).unwrap();
  Expect.that(materia.arch.RoomResize.move(fixed, "a", East, 4500).isErr());
  Expect.that(materia.arch.RoomResize.move(plan, "a1", East, 3000).isErr());
  Expect.equal(plan.binding.document.source, Embed.text("../../examples/house.hxon"));
}

@:test function resizePreservesContact():Void {
  final plan =
    Plan.load(single('
    space "A" #a { use="lab" width=2m depth=1m }
    space "B" #b { use="lab" x=space.id_a.width y=space.id_a.width - 2m width=2m depth=1m }
  '))
    .unwrap();
  Expect.that(materia.arch.RoomResize.move(plan, "a", East, 2500).isOk());
  Expect.that(materia.arch.RoomResize.move(plan, "a", East, 3000).isErr());
}

@:test function sharedBoundaryIntent():Void {
  final plan = sample();
  final source = plan.binding.document.source;
  final a = materia.arch.RoomResize.moveBoundary(plan, "a1", East, 6500).unwrap();
  final b = materia.arch.RoomResize.moveBoundary(plan, "a2", West, 6500).unwrap();
  final rooms = a.levels[0].spaces;
  Expect.equal(rooms[0].width, 6500);
  Expect.that(rooms[1].x == 6500 && rooms[1].width == 3500 && rooms[1].east() == 10000);
  Expect.equal(a.binding.document.source, b.binding.document.source);
  Expect.equal(a.areaM2(), plan.areaM2());
  Expect.equal(materia.arch.RoomResize.moveBoundary(b, "a2", West, 6000).unwrap().binding.document.source, source);
  Expect.that(materia.arch.RoomResize.moveBoundary(plan, "a1", East, 3000).isErr());
  Expect.that(materia.arch.RoomResize.moveBoundary(plan, "a1", East, 10000).isErr());
  Expect.that(materia.arch.RoomResize.moveBoundary(plan, "a1", West, -100).isErr());
  final north = materia.arch.RoomResize.moveBoundary(plan, "a1", North, 5300).unwrap();
  final south = materia.arch.RoomResize.moveBoundary(plan, "a6", South, 5300).unwrap();
  Expect.equal(north.binding.document.source, south.binding.document.source);
  Expect.that(north.levels[0].spaces[2].depth == 2700 && north.levels[1].spaces[6].north() == 8000);
  final hall = materia.arch.RoomResize.moveBoundary(plan, "a5", East, 8100).unwrap();
  Expect.that(hall.levels[0].spaces[5].width == 1900);
  Expect.equal(hall.binding.document.source,
    materia.arch.RoomResize.moveBoundary(plan, "a6", West, 8100).unwrap().binding.document.source);
}

@:test function solidPartition():Void {
  final plan =
    Plan.load(joined('
    space "A" #a { use="lab" width=200cm depth=4m }
    space "B" #b { use="lab" x=space.id_a.width width=2m depth=2m }
    space "C" #c { use="lab" x=space.id_b.x y=2m width=2m depth=2m }
    space "Corner" #d { use="lab" x=2m y=4m width=2m depth=2m }
  '))
    .unwrap();
  final changed = materia.arch.RoomResize.moveBoundary(plan, "c", West, 1700).unwrap();
  Expect.equal(changed.binding.document.source,
    materia.arch.RoomResize.moveBoundary(plan, "a", East, 1700).unwrap().binding.document.source);
  Expect.that(changed.binding.document.source.contains("width=170cm"));
  Expect.equal(changed.levels[0].spaces[3].x, 2000);
  Expect.equal(changed.levels[0].walls.count(w -> w.x == 1700 && w.vertical && w.neighbor != ""), 2);
}

@:test function footprintConflicts():Void {
  final partial =
    Plan.load(single('
    space "A" #a { use="lab" width=2m depth=4m }
    space "B" #b { use="lab" x=2m width=2m depth=2m }
  '))
    .unwrap();
  Expect.that(materia.arch.RoomResize.moveBoundary(partial, "b", West, 1800).isErr());
  final linked =
    Plan.load(single('
    space "A" #a { use="lab" width=2m depth=2m }
    space "B" #b { use="lab" x=2m width=2m depth=2m }
    space "C" #c { use="lab" y=2m x=space.id_a.width - 1m width=1m depth=2m }
  '))
    .unwrap();
  // Moving the projection changes neither total area nor the bounding box.
  Expect.that(materia.arch.RoomResize.moveBoundary(linked, "a", East, 2200).isErr());
  final dependent = Plan.load(sample().binding.document.source.replace("width = space.id_a6.width",
    "width = space.id_a1.width - 4m")).unwrap();
  Expect.that(materia.arch.RoomResize.moveBoundary(dependent, "a1", East, 6300).isErr());
}

@:test function doorSymbols():Void {
  final plan = sample();
  final source = plan.binding.document.source;
  final wall = plan.levels[0].walls.filter(w -> w.id == "c1")[0];
  final door = wall.openings[0];
  final standard = materia.arch.PlanDrawing.symbol(wall, door, plan);
  Expect.that(standard.direction == 1 && standard.side == -1);
  final original = Plan.load(source.replace("Front", "Entrée")).unwrap();
  final hinged = materia.arch.Authoring.flipDoor(original, door.id, true).unwrap();
  final swung = materia.arch.Authoring.flipDoor(hinged, door.id, false).unwrap();
  Expect.that(swung.door(door.id)?.hinge == "end" && swung.door(door.id)?.swing == "out");
  Expect.that(swung.binding.document.source.contains("Entrée"));
  final restored = materia.arch.Authoring.flipDoor(materia.arch.Authoring.flipDoor(swung, door.id, true).unwrap(),
    door.id,
    false).unwrap();
  Expect.that(restored.door(door.id)?.hinge == "start" && restored.door(door.id)?.swing == "in");
  Expect.that(materia.arch.Authoring.flipDoor(plan, "d2", true).isErr());
  final reversed = Plan.load(source.replace("along = 800mm", 'along = 800mm hinge="end" swing="out"')).unwrap();
  final flipped = materia.arch.PlanDrawing.symbol(wall, door, reversed);
  Expect.that(flipped.direction == -1 && flipped.side == 1);
  Expect.that(Preview.svg(reversed) != Preview.svg(plan));
  final upper = plan.levels[1].walls.filter(w -> w.id == "c4")[0];
  Expect.equal(materia.arch.PlanDrawing.symbol(upper, upper.openings[0], plan).side, -1);
  for (field in ['hinge="left"', 'swing="both"'])
    Expect.that(Plan.load(source.replace("along = 800mm", 'along = 800mm $field')).isErr());
  Expect.that(plan.setLength("d1", "width", 2300).isErr());
  Expect.that(plan.setLength("d3", "along", 4000).isErr());
  Expect.that(plan.setLength("d2", "along", 1500).isErr());
  Expect.that(plan.setLength("d1", "width", 1100).isOk());
  Expect.that(plan.setLength("d3", "along", 1500).isOk());
}

@:test function creationWorkflow():Void {
  final blank = materia.arch.Authoring.template("Empty").unwrap();
  Expect.that(blank.levels[0].spaces.length == 0 && Preview.svg(blank).contains("Ground"));
  final first = materia.arch.Authoring.room(blank, "10", 0, 0, 10000, 8000, {label: "Main"}).unwrap();
  final split = materia.arch.Authoring.partition(first, "a1", true, 6000).unwrap();
  final interior = split.levels[0].walls.filter(w -> w.neighbor != "")[0];
  final combined = materia.arch.Authoring.merge(split, interior.id).unwrap();
  Expect.equal(combined.binding.document.source, first.binding.document.source);
  final pair = materia.arch.Authoring.partition(split, "a1", false, 4000).unwrap();
  final four = materia.arch.Authoring.partition(pair, "a2", false, 4000).unwrap();
  final host = four.levels[0].walls.filter(w -> w.owner == "a1" && w.face == "south")[0];
  final door = materia.arch.Authoring.opening(four, host.id, "door", 800, 900, 2100).unwrap();
  final front = door.levels[0].walls.filter(w -> w.openings.length > 0)[0];
  final window = materia.arch.Authoring.opening(door, front.id, "window", 3000, 1500, 1200, 900).unwrap();
  final upper = materia.arch.Authoring.storey(window, "10", true).unwrap();
  Expect.equal(upper.areaM2(), 160.0);
  Expect.equal(upper.levels[1].walls.count(w -> w.openings.length == 2), 1);
  Expect.equal(materia.arch.Authoring.remove(upper, upper.levels[1].id).unwrap().binding.document.source,
    window.binding.document.source);
  Expect.that(materia.arch.Authoring.remove(upper, front.openings[0].id).isOk());
  Expect.that(materia.arch.Authoring.storey(window, "10", false).unwrap().levels[1].spaces.length == 0);
  Expect.that(materia.arch.Authoring.storey(sample(), "10", true).isOk());
  Expect.that(materia.arch.Authoring.template("Apartment").isOk());
  Expect.that(materia.arch.Authoring.room(first, "10", 0, 0, 500, 500).isErr());
  Expect.that(materia.arch.Authoring.remove(sample(), "a1").isErr());
}

@:test function persistentWallSpans():Void {
  final source =
    joined('space "Main" #a { use="lab" width=8m depth=4m }
    space "Annex" #b { use="lab" x=3m y=4m width=2m depth=2m }');
  final plan = Plan.load(source).unwrap();
  final north = plan.levels[0].walls.filter(w -> w.owner == "a" && w.face == "north" && w.neighbor == "");
  Expect.equal(north.length, 2);
  final right = north.filter(w -> w.x == 5000)[0];
  final edited = materia.arch.Authoring.opening(plan, right.id, "window", 500, 1000, 1200, 800).unwrap();
  final reopened = Plan.load(edited.binding.document.source).unwrap();
  final host = reopened.levels[0].walls.filter(w -> w.openings.length > 0)[0];
  Expect.equal(host.id, right.id);
  Expect.that(reopened.wallBlock(host.id) != null);
  final second = materia.arch.Authoring.opening(reopened, right.id, "door", 1700, 900, 2000).unwrap();
  Expect.equal(second.binding.value.wall.length, 1);
  final moved = second.setLength("b", "x", 2700).unwrap();
  final start = second.levels[0].wallNetwork().along(right.id)[0];
  final shifted = moved.levels[0].wallNetwork().along(right.id)[0];
  Expect.that(start.id == shifted.id && start.x == 5000 && shifted.x == 4700);
  Expect.equal(moved.levels[0].walls.filter(w -> w.id == right.id)[0].openings.length, 2);
  final upper = materia.arch.Authoring.storey(moved, "2", true).unwrap();
  final copy = upper.levels[1].walls.filter(w -> w.openings.length > 0)[0];
  Expect.that(copy.id != right.id && copy.x == 4700 && copy.openings.length == 2);
  Expect.that(Plan.load(edited.binding.document.source.replace('span = "b-end"', 'span = "dead-end"')).isErr());
  Expect.that(sample().wallBlock("c1")?.id == "c1");
}

@:test function legacyRoomNames():Void {
  final blank = materia.arch.Authoring.template("Empty").unwrap();
  final named = materia.arch.Authoring.room(blank, "10", 0, 0, 3000, 3000, {label: "Room 1"}).unwrap();
  final legacy = materia.arch.Authoring.room(named, "10", 3000, 0, 3000, 3000, {label: "Room a2"}).unwrap();
  final level = legacy.levels[0];
  Expect.equal(legacy.roomLabel(level, level.spaces[0]), "Room 1");
  Expect.equal(legacy.roomLabel(level, level.spaces[1]), "Room 2");
  Expect.equal(level.spaces[1].label, "Room a2");
  final next = materia.arch.Authoring.room(legacy, "10", 6000, 0, 3000, 3000).unwrap();
  Expect.equal(next.levels[0].spaces[2].label, "Room 3");
}

@:test function removePromotedPartition():Void {
  final blank = materia.arch.Authoring.template("Empty").unwrap();
  final room = materia.arch.Authoring.room(blank, "10", 0, 0, 6000, 4000).unwrap();
  final pair = materia.arch.Authoring.partition(room, "a1", true, 3000).unwrap();
  Expect.equal(pair.levels[0].spaces[0].label, "Room 1");
  Expect.equal(pair.levels[0].spaces[1].label, "Room 2");
  final id = pair.levels[0].walls.filter(w -> w.neighbor != "")[0].id;
  final edited = materia.arch.Authoring.opening(pair, id, "door", 1000, 900, 2000).unwrap();
  for (space in edited.levels[0].spaces) Expect.that(materia.arch.PlanDrawing.hasEntrance(edited.levels[0], space));
  Expect.that(materia.arch.Authoring.merge(edited, id).isErr());
  final door = edited.levels[0].walls.filter(w -> w.id == id)[0].openings[0];
  final closed = materia.arch.Authoring.remove(edited, door.id).unwrap();
  final merged = materia.arch.Authoring.merge(closed, id).unwrap();
  Expect.equal(merged.binding.document.source, room.binding.document.source);
}

@:test function compoundRooms():Void {
  final blank = materia.arch.Authoring.template("Empty").unwrap();
  final base = materia.arch.Authoring.room(blank, "10", 0, 0, 6000, 3000).unwrap();
  final pair = materia.arch.Authoring.room(base, "10", 0, 3000, 2000, 2000).unwrap();
  final divider = pair.levels[0].walls.filter(w -> w.neighbor != "")[0];
  final merged = materia.arch.Authoring.merge(pair, divider.id).unwrap();
  final shaped = Plan.load(merged.binding.document.source).unwrap();
  final level = shaped.levels[0];
  Expect.equal(level.spaces.length, 1);
  Expect.equal(level.spaces[0].id, "a1");
  Expect.equal(level.spaces[0].areaM2(), 22.0);
  Expect.equal(level.slabs.length, 2);
  Expect.equal(level.boundaryMetres(false), 22.0);
  Expect.equal(level.boundaryMetres(true), 0.0);
  Expect.equal(level.walls.length, 6);
  Expect.that(materia.arch.PlanDrawing.room(level, 3000, 4000) == null);
  Expect.that(materia.arch.PlanDrawing.element(level, 1000, 4000, 1) == level.slabs[1].id);
  Expect.that(Preview.svg(shaped).contains("22.0 m²"));
  final leg = level.walls.filter(w -> w.face == "east" && w.x == 2000)[0];
  final window = materia.arch.Authoring.opening(shaped, leg.id, "window", 400, 900, 1200, 800).unwrap();
  final copy = materia.arch.Authoring.storey(window, "10", true).unwrap();
  Expect.equal(copy.areaM2(), 44.0);
  Expect.equal(copy.levels[1].walls.filter(w -> w.openings.length > 0)[0].x, 2000);
  Expect.that(materia.arch.Authoring.room(shaped, "10", 2000, 3000, 4000, 2000).isOk());
  Expect.that(materia.arch.Authoring.room(shaped, "10", 1900, 3000, 4000, 2000).isErr());
  Expect.that(materia.arch.Authoring.extend(base, "a1", 0, 3000, 2000, 2000).isOk());
  Expect.that(materia.arch.Authoring.extend(base, "a1", 6000, 3000, 1000, 1000).isErr());
  Expect.that(materia.arch.Authoring.extend(base, "a1", 0, 2999, 1000, 1000).isErr());
  Expect.that(materia.arch.Authoring.partition(shaped, "a1", true, 2000).isErr());
}

@:test function steppedFootprint():Void {
  final studio = Plan.load(Embed.text("../../examples/studio.hxon")).unwrap();
  final grown = studio.setLength("a1", "depth", 3500).unwrap();
  Expect.equal(grown.levels[0].spaces[0].parts[1].y, 3500);
  Expect.equal(grown.areaM2(), 25.0);
  final u = materia.arch.Authoring.extend(studio, "a1", 4000, 3000, 2000, 2000).unwrap();
  final level = u.levels[0];
  Expect.equal(level.walls.length, 8);
  Expect.equal(level.boundaryMetres(false), 26.0);
  Expect.equal(level.areaM2(), 26.0);
  Expect.that(materia.arch.PlanDrawing.room(level, 3000, 4000) == null);
  Expect.that(materia.arch.Authoring.remove(u, "a2").isErr());
  Expect.equal(materia.arch.Authoring.remove(u, level.spaces[0].parts[2].id).unwrap().areaM2(), 22.0);
}

@:test function independentWalls():Void {
  final blank = materia.arch.Authoring.template("Empty").unwrap();
  final first = materia.arch.Authoring.wall(blank, "10", {x: 6000, y: 0, ex: 0, ey: 0}, "e0", "Entry").unwrap();
  final initial = first.levels[0].walls[0];
  Expect.that(initial.independent() && initial.x == 0 && initial.endX() == 6000);
  Expect.that(!Preview.svg(first).contains("NaN"));
  Expect.that(materia.arch.Authoring.wall(first, "10", {x: 100, y: 0, ex: 2600, ey: 0}, "e1").isErr());
  Expect.that(materia.arch.Authoring.wall(first, "10", {x: 0, y: 0, ex: 0, ey: 0}, "e1").isErr());
  Expect.that(materia.arch.Authoring.wall(first, "10", {x: 0, y: 0, ex: 200, ey: 200}, "e1").isErr());
  Expect.that(materia.arch.Authoring.wall(first, "10", {x: 0, y: 0, ex: 0, ey: 200}, "bad").isErr());
  final tee = materia.arch.Authoring.wall(first, "10", {x: 3200, y: 0, ex: 3200, ey: -2500}, "e1").unwrap();
  Expect.that(tee.levels[0].wallNetwork().along(initial.id)[1].kind == Tee);
  Expect.that(materia.arch.Authoring.opening(tee, initial.id, "door", 2800, 900, 2100).isErr());
  final door = materia.arch.Authoring.opening(tee, initial.id, "door", 600, 900, 2100).unwrap();
  final copy = materia.arch.Authoring.storey(door, "10", true).unwrap();
  Expect.that(copy.levels[1].walls[0].openings.length == 1 && copy.levels[1].walls[0].id != initial.id);
  Expect.equal(materia.arch.Authoring.remove(first, initial.id).unwrap().binding.document.source,
    blank.binding.document.source);
  final mixed = materia.arch.Authoring.room(blank, "10", 0, 0, 6000, 4000).unwrap();
  final connected = materia.arch.Authoring.wall(mixed, "10", {x: 2000, y: 0, ex: 2000, ey: 4000}, "e1").unwrap();
  Expect.equal(connected.levels[0].walls.length, 5);
  Expect.equal(connected.levels[0].spaces.length, 1);
}

@:test function wallEnclosure():Void {
  final source = Embed.text("../../examples/enclosure.hxon");
  final plan = Plan.load(source).unwrap();
  final face = plan.enclosures(0)[0];
  Expect.that(face.areaM2 == 22 && face.perimeterM == 22);
  final level = plan.levels[0];
  Expect.that(level.spaces.length == 0 && level.slabs.length == 0 && level.walls.length == 6);
  final network = level.wallNetwork();
  Expect.equal(network.junctions.length, 6);
  for (node in network.junctions) Expect.that(node.kind == Corner);
  Expect.that(plan.door("a7") != null && level.walls[0].openings.length == 2);
  final bounds = materia.arch.PlanDrawing.bounds(plan.levels);
  Expect.that(bounds.west == 0 && bounds.east == 6000 && bounds.south == 0 && bounds.north == 5000);
  final linked = Plan.load(source.replace("startX = 6000mm\n      startY = 0mm",
    "startX = partition.id_a1.endX\n      startY = 0mm")).unwrap();
  Expect.that(linked.setLength("a2", "startX", 4500).isErr());
  Expect.that(materia.arch.Authoring.remove(linked, "a1").isErr());
  final copied = materia.arch.Authoring.storey(plan, "10", true).unwrap();
  Expect.that(copied.levels[1].walls.length == 6 && copied.levels[1].walls[0].openings.length == 2);
}

@:test function editIndependentWalls():Void {
  final plan = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final moved = materia.arch.WallEdit.move(plan, "a1", 300).unwrap();
  Expect.equal(moved.levels[0].walls[1].openings[0].along, 600);
  Expect.equal(moved.levels[0].wallNetwork().junctions.length, 6);
  final trimmed = materia.arch.WallEdit.resize(plan, "a1", false, 500).unwrap();
  Expect.equal(trimmed.levels[0].walls[0].openings[0].along, 600);
  Expect.that(materia.arch.WallEdit.resize(plan, "a1", false, 1200).isErr());
  final split = materia.arch.WallEdit.split(plan, "a1", 3000).unwrap();
  final high = split.levels[0].walls[6];
  Expect.equal(high.openings[0].along, 600);
  Expect.equal(high.openings[0].id, "a8");
  final joined = materia.arch.WallEdit.join(split, high.id, "a1").unwrap();
  Expect.equal(joined.binding.document.source, plan.binding.document.source);
  Expect.that(materia.arch.WallEdit.split(plan, "a1", 1500).isErr());
}

@:test function constrainedWallEdits():Void {
  final raw = Embed.text("../../examples/enclosure.hxon");
  final plan = Plan.load(raw).unwrap();
  final linked = Plan.load(raw.replace("startX = 6000mm\n      startY = 0mm",
    "startX = partition.id_a1.endX\n      startY = 0mm")).unwrap();
  final followed = materia.arch.WallEdit.move(linked, "a2", 6500).unwrap();
  Expect.that(followed.binding.document.source.contains("partition.id_a1.endX"));
  Expect.equal(followed.levels[0].walls[0].length, 6500);
  Expect.that(materia.arch.WallEdit.split(linked, "a1", 3000).isErr());
  Expect.that(materia.arch.WallEdit.join(plan, "a1", "a2").isErr());
  final reverse = materia.arch.WallEdit.resize(plan, "a3", false, 1500).unwrap();
  Expect.equal(reverse.levels[0].walls[3].x, 1500);
  Expect.equal(reverse.levels[0].walls[2].endX(), 6000);
  Expect.that(materia.arch.WallEdit.move(plan, "a1", 1500).isErr());
  final first = materia.arch.Authoring.wall(materia.arch.Authoring.template("Empty").unwrap(), "10",
    {x: 0, y: 0, ex: 5000, ey: 0}, "e0").unwrap();
  final tee = materia.arch.Authoring.wall(first, "10", {x: 2300, y: 0, ex: 2300, ey: 2500}, "e0").unwrap();
  Expect.that(materia.arch.WallEdit.move(tee, "a2", 5200).isErr());
  Expect.that(materia.arch.WallEdit.resize(tee, "a1", true, 2100).isErr());
  Expect.equal(materia.arch.WallEdit.move(tee, "a2", 2600).unwrap().levels[0].walls[0].length, 5000);
  final pair = materia.arch.WallEdit.split(first, "a1", 2300).unwrap();
  Expect.equal(materia.arch.WallEdit.move(pair, "a1", 700).unwrap().levels[0].walls[1].y, 700);
  Expect.equal(materia.arch.WallEdit.resize(pair, "a1", true, 2500).unwrap().levels[0].walls[1].length, 2500);
}

@:test function wallSeamsAndSource():Void {
  final raw = Embed.text("../../examples/enclosure.hxon");
  final source = raw.replace("along = 3600mm", "along = 3.6m")
    .replace("width = 900mm height = 2100mm", "width = window.id_a8.width - 300mm height = 2100mm")
    .replace("sill = 900mm\n      }", "sill = 900mm /* } façade */\n      }");
  final before = Plan.load(source).unwrap();
  final split = materia.arch.WallEdit.split(before, "a1", 3000).unwrap();
  final seams = materia.arch.WallEdit.seams(split.levels[0]);
  Expect.equal(seams.length, 1);
  Expect.that(seams[0].x == 3000 && seams[0].y == 0);
  final joined = materia.arch.WallEdit.join(split, seams[0].first, seams[0].second).unwrap();
  Expect.equal(joined.binding.document.source, source);
  final blank = materia.arch.Authoring.template("Empty").unwrap();
  final first = materia.arch.Authoring.wall(blank, "10", {x: 0, y: 0, ex: 0, ey: -3000}, "e0").unwrap();
  final other = materia.arch.Authoring.wall(first, "10", {x: 0, y: 0, ex: 0, ey: 3000}, "e1").unwrap();
  Expect.equal(materia.arch.WallEdit.seams(other.levels[0]).length, 0);
  Expect.that(materia.arch.WallEdit.join(other, "a1", "a2").isErr());
  final reverse = materia.arch.WallEdit.split(first, "a1", -1100).unwrap();
  Expect.equal(reverse.levels[0].walls[0].length, 1900);
  Expect.equal(materia.arch.WallEdit.join(reverse, "a1", "a2").unwrap().binding.document.source,
    first.binding.document.source);
}

@:test function detectedEnclosureLifecycle():Void {
  final plan = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final open = materia.arch.Authoring.remove(plan, "a5").unwrap();
  Expect.equal(open.enclosures(0).length, 0);
  final divided = materia.arch.Authoring.wall(plan, "10", {x: 3000, y: 0, ex: 3000, ey: 3000}, "e1").unwrap();
  final faces = divided.enclosures(0);
  Expect.equal(faces.length, 2);
  Expect.that(faces[0].areaM2 == 13 && faces[0].perimeterM == 16);
  Expect.that(faces[1].areaM2 == 9 && faces[1].perimeterM == 12);
  final split = materia.arch.WallEdit.split(plan, "a1", 3000).unwrap();
  Expect.that(split.enclosures(0).length == 1 && split.enclosures(0)[0].areaM2 == 22);
  final moved = materia.arch.WallEdit.move(plan, "a1", 500).unwrap();
  Expect.that(moved.enclosures(0)[0].areaM2 == 19 && moved.enclosures(0)[0].perimeterM == 21);
  Expect.that(plan.enclosures(0)[0].areaM2 == 22 && plan.areaM2() == 0);
  Expect.equal(sample().enclosures(0).length, 0);
}

@:test function nestedAndOpenBaselines():Void {
  final assembly = sample().levels[0].walls[0].assembly;
  final walls:Array<materia.bim.core.Wall> = [];
  function add(x:Int, y:Int, vertical:Bool, length:Int):Void {
    walls.push(materia.bim.core.Wall("w" + walls.length, "Wall", "", "", "", assembly, x, y, vertical,
      length, [], 0, 0));
  }
  function square(r:Int):Void {
    add(-r, -r, false, 2 * r);
    add(-r, r, false, 2 * r);
    add(-r, -r, true, 2 * r);
    add(r, -r, true, 2 * r);
  }
  final level = Storey("g", "Ground", 0, 3000, 3000, [], [], [], walls);
  square(5000);
  square(1000);
  add(-5000, 0, false, 2000);
  add(3000, -5000, true, 3000);
  walls.reverse();
  final faces = materia.arch.Enclosure.detect(level);
  Expect.equal(faces.length, 2);
  Expect.that(faces[0].areaM2 == 96 && faces[0].perimeterM == 48);
  Expect.that(faces[1].areaM2 == 4 && faces[1].perimeterM == 8);
  level.spaces.push(materia.bim.core.Space("r", "Room", "", {x: -500, y: -500, width: 1000, depth: 1000}));
  final remaining = materia.arch.Enclosure.detect(level);
  Expect.that(remaining.length == 1 && remaining[0].areaM2 == 96);
  walls.pop();
  add(-5000, -5000, false, 4999);
  add(0, -5000, false, 5000);
  Expect.equal(materia.arch.Enclosure.detect(level).length, 0);
}

@:test function promoteEnclosure():Void {
  final plan = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final named = materia.arch.Authoring.promote(plan, "10", 1000, 3000, "Café", "public").unwrap();
  final room = named.levels[0].spaces[0];
  Expect.that(room.label == "Café" && room.use == "public" && named.followsWalls(room.id));
  Expect.that(named.areaM2() == 22 && named.enclosures(0).length == 0);
  Expect.that(named.levels[0].slabs.length == 2 && named.levels[0].walls.length == 6);
  Expect.that(named.levels[0].walls[0].independent() && named.door("a7") != null);
  Expect.that(materia.arch.Authoring.promote(named, "10", 3000, 1500, "Duplicate").isErr());
  Expect.that(materia.arch.Authoring.promote(plan, "10", 3000, 3000, "On wall").isErr());
  Expect.that(materia.arch.Authoring.promote(plan, "10", 3000, 4000, "Outside").isErr());
  Expect.that(materia.arch.Authoring.promote(plan, "10", 3000, 1000, " ").isErr());
  Expect.that(materia.arch.Authoring.remove(named, "a5").isErr());
  final moved = materia.arch.WallEdit.move(named, "a1", 500).unwrap();
  final reopened = Plan.load(moved.binding.document.source).unwrap();
  Expect.that(reopened.areaM2() == 19 && reopened.levels[0].spaces[0].id == room.id);
  Expect.equal(reopened.levels[0].slabs[0].part.depth, 2500);
  final split = materia.arch.WallEdit.split(named, "a6", 2000).unwrap();
  Expect.that(split.levels[0].slabs.length == 2 && split.areaM2() == 22);
  final copied = materia.arch.Authoring.storey(named, "10", true).unwrap();
  Expect.that(copied.areaM2() == 44 && copied.levels[1].spaces[0].id != room.id
    && copied.followsWalls(copied.levels[1].spaces[0].id));
  final removed = materia.arch.Authoring.remove(named, room.id).unwrap();
  Expect.equal(removed.binding.document.source, plan.binding.document.source);
  Expect.that(removed.enclosures(0).length == 1 && removed.levels[0].slabs.length == 0);
}

@:test function subdividePromotedRoom():Void {
  final plan = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final named = materia.arch.Authoring.promote(plan, "10", 2500, 1000, "West").unwrap();
  final divided = materia.arch.Authoring.wall(named, "10", {x: 3000, y: 0, ex: 3000, ey: 3000}, "e1").unwrap();
  final rooms = divided.levels[0].spaces;
  Expect.equal(rooms[1].label, "Room 1");
  Expect.that(materia.arch.PlanDrawing.hasEntrance(divided.levels[0], rooms[0]));
  Expect.that(!materia.arch.PlanDrawing.hasEntrance(divided.levels[0], rooms[1]));
  Expect.that(divided.areaM2() == 22 && divided.enclosures(0).length == 0 && rooms.length == 2);
  Expect.that(rooms[0].id == named.levels[0].spaces[0].id && rooms[0].areaM2() == 13 && rooms[1].areaM2() == 9);
  final divider = divided.levels[0].walls[6].id;
  final shifted = materia.arch.WallEdit.move(divided, divider, 2400).unwrap();
  Expect.that(shifted.areaM2() == 22 && shifted.levels[0].spaces[0].areaM2() == 11.2);
  Expect.that(shifted.levels[0].spaces[0].label == "West" && shifted.levels[0].spaces[1].id == rooms[1].id);
  final back = materia.arch.WallEdit.move(shifted, divider, 5100).unwrap();
  Expect.that(back.levels[0].spaces[1].areaM2() == 2.7 && back.levels[0].spaces[1].id == rooms[1].id);
  final reopened = Plan.load(back.binding.document.source).unwrap();
  final merged = materia.arch.Authoring.merge(reopened, divider).unwrap();
  Expect.that(merged.levels[0].spaces.length == 1 && merged.levels[0].spaces[0].id == rooms[0].id
    && merged.areaM2() == 22 && merged.levels[0].slabs.length == 2);
  Expect.equal(materia.arch.Authoring.remove(divided, divider).unwrap().binding.document.source,
    named.binding.document.source);
}

@:test function divideAcrossRoomPoint():Void {
  final plan = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final named = materia.arch.Authoring.promote(plan, "10", 3000, 1000, "Café", "public").unwrap();
  final cut = materia.arch.Authoring.wall(named, "10", {x: 3000, y: 3000, ex: 3000, ey: 0}, "e1").unwrap();
  final rooms = cut.levels[0].spaces;
  Expect.that(rooms.length == 2 && rooms[0].label == "Café" && rooms[0].areaM2() == 13);
  Expect.that(rooms[1].use == "public" && rooms[1].areaM2() == 9);
  final partial = materia.arch.Authoring.wall(named, "10", {x: 3000, y: 0, ex: 3000, ey: 1500}, "e1").unwrap();
  Expect.that(partial.levels[0].spaces.length == 1 && partial.areaM2() == 22);
  final complete = materia.arch.WallEdit.resize(partial, partial.levels[0].walls[6].id, true, 3000).unwrap();
  Expect.that(complete.levels[0].spaces.length == 2 && complete.areaM2() == 22);
  Expect.that(materia.arch.Authoring.remove(complete, "a1").isErr());
  Expect.that(materia.arch.Authoring.merge(partial, partial.levels[0].walls[6].id).isErr());
}

@:test function horizontalRoomPartition():Void {
  final plan = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final named = materia.arch.Authoring.promote(plan, "10", 1200, 1000, "North").unwrap();
  final room = named.levels[0].spaces[0];
  final divided = materia.arch.Authoring.partition(named, room.id, false, 600, 3000).unwrap();
  final divider = divided.levels[0].walls[6];
  Expect.that(divider.length == 6000 && divided.levels[0].spaces[0].areaM2() == 18.4);
  final shifted = materia.arch.WallEdit.move(divided, divider.id, 2400).unwrap();
  Expect.that(shifted.levels[0].spaces[0].areaM2() == 7.6 && shifted.levels[0].spaces[0].id == room.id);
  Expect.that(shifted.binding.value.level[0].room[0].y.amount > 2400);
  final merged = materia.arch.Authoring.remove(shifted, divider.id).unwrap();
  Expect.that(merged.levels[0].spaces.length == 1 && merged.areaM2() == 22);
}

@:test function roomPointExpressions():Void {
  final plan = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final source = materia.arch.Authoring.promote(plan, "10", 2500, 1000, "West").unwrap().binding.document.source;
  final fixed = Plan.load(source.replace("x = 2500mm", "x = 2m + 500mm")).unwrap();
  final cut = materia.arch.Authoring.wall(fixed, "10", {x: 3000, y: 0, ex: 3000, ey: 3000}, "e1").unwrap();
  Expect.that(materia.arch.WallEdit.move(cut, cut.levels[0].walls[6].id, 2400).isErr());
  Expect.that(cut.binding.document.source.contains("x = 2m + 500mm"));
  final free = Plan.load(source.replace("y = 1000mm", "y = 2m - 1m")).unwrap();
  final split = materia.arch.Authoring.wall(free, "10", {x: 3000, y: 0, ex: 3000, ey: 3000}, "e1").unwrap();
  final moved = materia.arch.WallEdit.move(split, split.levels[0].walls[6].id, 2400).unwrap();
  Expect.that(moved.binding.document.source.contains("y = 2m - 1m"));
}

@:test function clearFloorMeasures():Void {
  final plan = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final measure = plan.enclosureMeasure(plan.levels[0], plan.enclosures(0)[0]);
  Expect.that(measure.areaM2 == 18.79 && measure.perimeterM == 20.8);
  final span = measure.clear;
  Expect.that(span != null && span.width() == 5700 && span.depth() == 2700);
  final arm = measure.spansAt(1000, 4000);
  Expect.that(arm != null && arm.width() == 1700 && arm.depth() == 4700);
  Expect.that(measure.spansAt(3000, 4000) == null && measure.spansAt(1500, 50) == null);
  Expect.equal(plan.usableAreaM2(), 0.0);
  final named = materia.arch.Authoring.promote(plan, "10", 1000, 4000, "Study").unwrap();
  Expect.that(named.usableAreaM2() == 18.79 && named.areaM2() == 22);
}

@:test function halfMillimetreWallFaces():Void {
  final text = 'space "Studio" #a { use="lab" width=3m depth=2m }';
  final plan = Plan.load(joined(text)).unwrap();
  final level = plan.levels[0];
  final measure = plan.roomMeasure(level, level.spaces[0]);
  final span = measure.clear;
  Expect.that(span != null && span.west == 100.5 && span.east == 2899.5 && span.depth() == 1799);
  Expect.that(measure.areaM2 == 5.035401 && measure.perimeterM == 9.196);
  final thicker = plan.setLength("e1", "thickness", 300).unwrap();
  Expect.that(thicker.usableAreaM2() == 4.59 && plan.usableAreaM2() == measure.areaM2);
  final noWalls = Plan.load(single(text)).unwrap();
  Expect.that(noWalls.usableAreaM2() == noWalls.areaM2());
}

@:test function clearPartitionAndOpenSide():Void {
  final blank = materia.arch.Authoring.template("Empty").unwrap();
  final plan = materia.arch.Authoring.room(blank, "10", -3000, -2000, 6000, 4000).unwrap();
  final divided = materia.arch.Authoring.partition(plan, "a1", true, 0).unwrap();
  final level = divided.levels[0];
  for (s in level.spaces) {
    final span = divided.roomMeasure(level, s).clear;
    Expect.that(span != null && span.width() == 2790 && span.depth() == 3700);
  }
  Expect.that(Math.abs(divided.usableAreaM2() - 20.646) < 0.000001);
  final open = Plan.load(divided.binding.document.source.replace('  level "Ground"',
    '  wall "Open" #ff { owner="a1" face="east" neighbor="a2" open=true }\n  level "Ground"')).unwrap();
  Expect.that(open.usableAreaM2() == plan.usableAreaM2() && open.usableAreaM2() == 21.09);
  final other = materia.arch.Authoring.storey(divided, "10", true).unwrap();
  Expect.that(Math.abs(other.usableAreaM2() - 41.292) < 0.000001);
}

@:test function partialInteriorWall():Void {
  final blank = materia.arch.Authoring.template("Empty").unwrap();
  final plan = materia.arch.Authoring.room(blank, "10", 0, 0, 6000, 4000).unwrap();
  final partial = materia.arch.Authoring.wall(plan, "10", {x: 2000, y: 0, ex: 2000, ey: 2000}, "e1").unwrap();
  final level = partial.levels[0];
  final measured = partial.roomMeasure(level, level.spaces[0]);
  Expect.that(measured.areaM2 == 20.868 && measured.perimeterM == 22.5);
  final lower = measured.spansAt(1000, 1000);
  final upper = measured.spansAt(2000, 3000);
  Expect.that(lower != null && lower.width() == 1790 && lower.depth() == 3700);
  Expect.that(upper != null && upper.width() == 5700 && upper.depth() == 1850);
  Expect.that(measured.spansAt(2000, 1000) == null);
}

@:test function clearDimensionDivider():Void {
  final plan = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final width = materia.arch.ClearDimension.bind(plan, 0, null, true).unwrap();
  Expect.that(width.length == 5700 && width.preferred == East);
  final expanded = width.setLength(6000).unwrap();
  Expect.equal(expanded.levels[0].walls[0].length, 6300);
  final named = materia.arch.Authoring.promote(plan, "10", 1200, 1000, "Study").unwrap();
  final split = materia.arch.Authoring.wall(named, "10", {x: 3000, y: 0, ex: 3000, ey: 3000}, "e1").unwrap();
  final east = split.levels[0].spaces[1].id;
  final dimension = materia.arch.ClearDimension.bind(split, 0, east, true).unwrap();
  Expect.that(dimension.preferred == West && dimension.length == 2790);
  final changed = dimension.setLength(3000).unwrap();
  Expect.that(changed.levels[0].walls[6].x == 2790 && changed.areaM2() == split.areaM2());
  Expect.equal(materia.arch.ClearDimension.bind(changed, 0, east, true).unwrap().length, 3000.0);
  Expect.that(dimension.setLength(0).isErr() && dimension.setLength(3000.5).isErr());
  Expect.that(dimension.setLength(3990).isErr() && dimension.setLength(3000, North).isErr());
}

@:test function clearDimensionExplicitRooms():Void {
  final blank = materia.arch.Authoring.template("Empty").unwrap();
  final full = materia.arch.Authoring.room(blank, "10", 0, 0, 6000, 4000).unwrap();
  final divided = materia.arch.Authoring.partition(full, "a1", false, 2000).unwrap();
  final depth = materia.arch.ClearDimension.bind(divided, 0, "a2", false).unwrap();
  Expect.that(depth.preferred == South && depth.length == 1790);
  final shifted = depth.setLength(2000).unwrap();
  Expect.that(shifted.areaM2() == 24 && shifted.levels[0].spaces[0].depth == 1790);
  final enlarged = depth.setLength(2000, North).unwrap();
  Expect.equal(enlarged.levels[0].spaces[1].north(), 4210);
  final kitchen = materia.arch.ClearDimension.bind(sample(), 0, "a2", true).unwrap();
  Expect.that(kitchen.length == 3850 && kitchen.preferred == West);
  final moved = kitchen.setLength(3350).unwrap();
  Expect.that(moved.levels[0].spaces[0].width == 6500 && moved.levels[0].spaces[1].east() == 10000);
  Expect.that(moved.areaM2() == 160 && kitchen.setLength(kitchen.length).unwrap() == kitchen.base);
}

@:test function clearDimensionGridAndLimits():Void {
  final blank = materia.arch.Authoring.template("Empty").unwrap().setLength("e11", "thickness", 121).unwrap();
  final plan = materia.arch.Authoring.room(blank, "10", 0, 0, 6000, 4000).unwrap();
  final divided = materia.arch.Authoring.partition(plan, "a1", true, 3000).unwrap();
  final width = materia.arch.ClearDimension.bind(divided, 0, "a1", true).unwrap();
  Expect.that(width.length == 2789.5 && width.setLength(3000).isErr());
  final next = width.setLength(3000.5).unwrap();
  Expect.equal(next.levels[0].spaces[0].width, 3211);
  Expect.that(width.setLength(Math.NaN).isErr() && width.setLength(6000.5).isErr());
  Expect.that(materia.arch.ClearDimension.bind(plan, 0, "missing", false).isErr());
  final shell = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final depth = materia.arch.ClearDimension.bind(shell, 0, null, false).unwrap();
  Expect.that(depth.length == 2700 && depth.setLength(3200).unwrap().levels[0].walls[2].y == 3500);
}

@:test function persistentClearLock():Void {
  final blank = materia.arch.Authoring.template("Empty").unwrap();
  final full = materia.arch.Authoring.room(blank, "10", 0, 0, 10000, 4000).unwrap();
  final first = materia.arch.Authoring.partition(full, "a1", true, 3000).unwrap();
  final three = materia.arch.Authoring.partition(first, "a2", true, 6120).unwrap();
  final dim = materia.arch.ClearDimension.bind(three, 0, "a2", true).unwrap();
  Expect.equal(dim.length, 3000.0);
  final locked = materia.arch.DimensionLock.set(dim, true).unwrap();
  final reopened = Plan.load(locked.binding.document.source).unwrap();
  Expect.that(materia.arch.DimensionLock.has(reopened, "a2", true));
  final shifted = materia.arch.RoomResize.moveBoundary(reopened, "a1", East, 3400).unwrap();
  final rooms = shifted.levels[0].spaces;
  Expect.that(rooms[1].x == 3400 && rooms[2].x == 6520 && rooms[2].east() == 10000);
  final updated = materia.arch.ClearDimension.bind(shifted, 0, "a2", true).unwrap();
  Expect.that(updated.length == 3000 && updated.setLength(3100).isErr());
  final unlocked = materia.arch.DimensionLock.set(updated, false).unwrap();
  Expect.that(materia.arch.ClearDimension.bind(unlocked, 0, "a2", true).unwrap().setLength(3100).isOk());
  Expect.that(Plan.load(locked.binding.document.source.replace("length = 3000mm", "length = 2980mm")).isErr());
}

@:test function chainedDepthLocks():Void {
  final blank = materia.arch.Authoring.template("Empty").unwrap();
  final full = materia.arch.Authoring.room(blank, "10", 0, 0, 6000, 12000).unwrap();
  final one = materia.arch.Authoring.partition(full, "a1", false, 3000).unwrap();
  final two = materia.arch.Authoring.partition(one, "a2", false, 6000).unwrap();
  final four = materia.arch.Authoring.partition(two, "a3", false, 9000).unwrap();
  // Reverse source order requires revisiting a lock after another one moves.
  final first = materia.arch.DimensionLock.set(materia.arch.ClearDimension.bind(four, 0, "a3", false).unwrap(),
    true).unwrap();
  final locked = materia.arch.DimensionLock.set(materia.arch.ClearDimension.bind(first, 0, "a2", false).unwrap(),
    true).unwrap();
  final next = materia.arch.RoomResize.moveBoundary(locked, "a1", North, 3300).unwrap();
  final rooms = next.levels[0].spaces;
  Expect.that(rooms[1].y == 3300 && rooms[2].y == 6300 && rooms[3].y == 9300 && rooms[3].north() == 12000);
  final fixed = materia.arch.DimensionLock.set(materia.arch.ClearDimension.bind(next, 0, "a4", false).unwrap(),
    true).unwrap();
  Expect.that(materia.arch.RoomResize.moveBoundary(fixed, "a1", North, 3500).isErr());
  Expect.that(materia.arch.Authoring.remove(fixed, "a3").isErr());
  Expect.that(fixed.setLength("e11", "thickness", 125).isErr());
  final copy = materia.arch.Authoring.storey(next, "10", true).unwrap();
  Expect.that(materia.arch.DimensionLock.has(copy, copy.levels[1].spaces[1].id, false));
  Expect.that(materia.arch.DimensionLock.has(copy, copy.levels[1].spaces[2].id, false));
}

@:test function wallRoomLock():Void {
  final shell = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  Expect.that(materia.arch.DimensionLock.set(materia.arch.ClearDimension.bind(shell, 0, null, true).unwrap(),
    true).isErr());
  final named = materia.arch.Authoring.promote(shell, "10", 1200, 1000, "Study").unwrap();
  final split = materia.arch.Authoring.wall(named, "10", {x: 3000, y: 0, ex: 3000, ey: 3000}, "e1").unwrap();
  final room = split.levels[0].spaces[1].id;
  final locked = materia.arch.DimensionLock.set(materia.arch.ClearDimension.bind(split, 0, room, true).unwrap(),
    true).unwrap();
  final both = materia.arch.DimensionLock.set(materia.arch.ClearDimension.bind(locked, 0, room, false).unwrap(),
    true).unwrap();
  final moved = materia.arch.WallEdit.move(both, "a2", 6300).unwrap();
  Expect.equal(moved.levels[0].walls[6].x, 3300);
  Expect.equal(materia.arch.ClearDimension.bind(moved, 0, room, true).unwrap().length, 2790.0);
  Expect.that(materia.arch.WallEdit.move(both, "a1", 200).isErr());
  Expect.that(materia.arch.Authoring.merge(both, split.levels[0].walls[6].id).isErr());
  final copy = materia.arch.Authoring.storey(both, "10", true).unwrap();
  final copied = copy.levels[1].spaces[1].id;
  Expect.that(materia.arch.DimensionLock.has(copy, copied, true) && materia.arch.DimensionLock.has(copy, copied,
    false));
  final release = materia.arch.DimensionLock.set(materia.arch.ClearDimension.bind(locked, 0, room, true).unwrap(),
    false).unwrap();
  Expect.equal(release.binding.document.source, split.binding.document.source);
}

@:test function halfMillimetreLock():Void {
  final blank = materia.arch.Authoring.template("Empty").unwrap().setLength("e11", "thickness", 121).unwrap();
  final full = materia.arch.Authoring.room(blank, "10", 0, 0, 6000, 4000).unwrap();
  final divided = materia.arch.Authoring.partition(full, "a1", true, 3000).unwrap();
  final locked = materia.arch.DimensionLock.set(materia.arch.ClearDimension.bind(divided, 0, "a1", true).unwrap(),
    true).unwrap();
  final source = locked.binding.document.source;
  Expect.that(source.contains("2789.5mm") && Plan.load(source).isOk());
  Expect.that(Plan.load(source.replace('lock "width"', 'lock "angle"')).isErr());
  Expect.that(Plan.load(source.replace('room = "a1"', 'room = "missing"')).isErr());
  Expect.that(Plan.load(source.replace('lock "width"',
    'lock "width" #bb { room = "a1" length = 2789.5mm } lock "width"')).isErr());
}

@:test function lockRejectsExposedContinuation():Void {
  final shell = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final clear = materia.arch.Authoring.remove(shell, "a7").unwrap();
  final named = materia.arch.Authoring.promote(clear, "10", 4000, 1000, "Study").unwrap();
  final divided = materia.arch.Authoring.wall(named, "10", {x: 2000, y: 0, ex: 2000, ey: 3000}, "e1").unwrap();
  final dim = materia.arch.ClearDimension.bind(divided, 0, divided.levels[0].spaces[0].id, true).unwrap();
  final locked = materia.arch.DimensionLock.set(dim, true).unwrap();
  Expect.that(materia.arch.WallEdit.move(divided, "a2", 6300).isOk());
  Expect.that(materia.arch.WallEdit.move(locked, "a2", 6300).isErr());
}

function checkRebuild(candidate:Plan):Void {
  final full = Plan.load(candidate.binding.document.source).unwrap();
  Expect.equal(Preview.svg(candidate), Preview.svg(full));
  Expect.that(candidate.usableAreaM2() == full.usableAreaM2());
  for (i in 0...candidate.levels.length) {
    final level = candidate.levels[i];
    final reference = full.levels[i];
    Expect.equal(level.walls.length, reference.walls.length);
    for (j in 0...level.walls.length) {
      final w = level.walls[j];
      final r = reference.walls[j];
      Expect.that(w.id == r.id && w.startTrim == r.startTrim && w.endTrim == r.endTrim
        && w.x == r.x && w.y == r.y && w.length == r.length && w.assembly.thickness == r.assembly.thickness);
    }
    for (room in level.spaces) {
      final direct = materia.arch.FloorMeasure.room(level, room);
      final indexed = candidate.roomMeasure(level, room);
      Expect.that(direct.areaM2 == indexed.areaM2 && direct.perimeterM == indexed.perimeterM);
    }
  }
}

@:test function incrementalSpaceEdits():Void {
  final source =
    joined('
    space "A" #a { use="lab" width=2m depth=2m }
    space "B" #b { use="lab" x=space.id_a.width width=2m depth=2m }
    space "Other" #c { use="lab" x=-5m width=2m depth=2m }
  ')
    .replace('level "Ground"',
    'level "Upper" #3 { elevation=4m height=3m
    space "Upper" #d { use="lab" width=2m depth=2m } } level "Ground"');
  final before = Plan.load(source).unwrap();
  final upper = before.levels[1];
  final measure = before.roomMeasure(upper, upper.spaces[0]);
  var current = before;
  for (at in [2100, 1700, 2600, 2000]) {
    current = materia.arch.RoomResize.moveBoundary(current, "a", East, at).unwrap();
    checkRebuild(current);
    Expect.that(current.levels[1].walls == upper.walls && current.roomMeasure(upper, upper.spaces[0]) == measure);
    Expect.that(current.levels[0].spaces[2] == before.levels[0].spaces[2]);
    Expect.that(current.levels[0].walls.find(w -> w.owner == "c")?.openings
      == before.levels[0].walls.find(w -> w.owner == "c")?.openings);
    Expect.that(current.binding.model.evaluatedKeys().contains("space.id_b.x"));
    Expect.that(current.binding.model.reusedKeys().contains("space.id_c.width"));
  }
  Expect.equal(before.binding.document.source, source);
  Expect.that(materia.arch.RoomResize.move(before, "c", East, 1000).isErr());
  // A dependent layer must invalidate both levels and use the standard decoder.
  final linked = Plan.load(source.replace("201mm", "space.id_a.width / 10")).unwrap();
  final changed = materia.arch.RoomResize.moveBoundary(linked, "a", East, 2300).unwrap();
  Expect.equal(changed.levels[1].walls[0].assembly.thickness, 230.0);
  checkRebuild(changed);
  checkRebuild(materia.arch.RoomResize.moveBoundary(sample(), "a1", North, 5300).unwrap());
}

@:test function rectangularJunctionParity():Void {
  // A distant free wall forces the general network for this same T and corner layout.
  final rooms =
    '
    space "A" #a { use="lab" x=-2m width=2m depth=4m }
    space "B" #b { use="lab" width=2m depth=2m }
    space "C" #c { use="lab" y=2m width=2m depth=2m }
    space "D" #d { use="lab" x=2m y=4m width=2m depth=2m }
  ';
  final simple = Plan.load(joined(rooms)).unwrap().levels[0];
  final general = Plan.load(joined(rooms
    + '
    partition "Remote" #f { startX=9m startY=0m endX=10m endY=0m assembly="e" }
  ')).unwrap().levels[0];
  Expect.equal(simple.walls.length + 1, general.walls.length);
  for (i in 0...simple.walls.length) {
    final a = simple.walls[i];
    final b = general.walls[i];
    Expect.that(a.id == b.id && a.startTrim == b.startTrim && a.endTrim == b.endTrim);
  }
}

function stacked():Plan {
  var source = 'Building "Stack" #1 {';
  for (i in 0...3) {
    source +=
      ' level "Floor $i" #c$i { elevation=${i * 3}m height=3m
    space "Left" #a$i { use="office" width=4m depth=3m }
    space "Right" #b$i { use="office" x=4m width=4m depth=3m }
  }';
  }
  return Plan.load(source + "}").unwrap();
}

@:test function alignmentChain():Void {
  final base = stacked();
  final top = materia.arch.Alignment.toggle(base, "a2", East, base.levels[1]).unwrap();
  final linked = materia.arch.Alignment.link(top, "b1", West, "a0", East).unwrap();
  final loaded = Plan.load(linked.binding.document.source).unwrap();
  final moved = materia.arch.RoomResize.moveBoundary(loaded, "b0", West, 4300).unwrap();
  for (level in moved.levels) {
    Expect.equal(level.spaces[0].width, 4300);
    Expect.equal(level.spaces[1].x, 4300);
    Expect.equal(level.spaces[1].east(), 8000);
  }
  Expect.equal(Plan.load(moved.binding.document.source).unwrap().areaM2(), base.areaM2());
  Expect.that(materia.arch.RoomResize.moveBoundary(loaded, "a1", East, 4200).isErr());
  Expect.that(materia.arch.Alignment.link(loaded, "a0", East, "b2", West).isErr());
  Expect.that(materia.arch.Alignment.link(loaded, "a1", East, "b0", West).isErr());
  final free = materia.arch.Alignment.toggle(moved, "a2", East, null).unwrap();
  final again = materia.arch.RoomResize.moveBoundary(free, "a0", East, 4100).unwrap();
  Expect.equal(again.levels[2].spaces[0].width, 4300);
  Expect.equal(again.levels[1].spaces[0].width, 4100);
}

@:test function alignmentValidation():Void {
  final plan = stacked();
  Expect.that(materia.arch.Alignment.link(plan, "a1", East, "a1", East).isErr());
  Expect.that(materia.arch.Alignment.link(plan, "a1", West, "a0", South).isErr());
  Expect.that(materia.arch.Alignment.link(plan, "a1", West, "a0", East).isErr());
  Expect.that(materia.arch.Alignment.link(plan, "a1", East, "ff", East).isErr());
  final linked = materia.arch.Alignment.link(plan, "a1", North, "a0", North).unwrap();
  final changed = linked.setLength("a0", "depth", 3500).unwrap();
  Expect.equal(changed.levels[1].spaces[0].depth, 3500);
  Expect.that(linked.setLength("a1", "depth", 3900).isErr());
  Expect.that(Plan.load(linked.binding.document.source.replace('driver = "a0"', 'driver = "ff"')).isErr());
  Expect.equal(linked.levels[1].spaces[0].depth, 3000);
}

@:test function alignmentProtectsExpressions():Void {
  final source = stacked().binding.document.source.replace('#a1 { use="office" width=4m',
    '#a1 { use="office" width=space.id_a2.width');
  final plan = Plan.load(source).unwrap();
  final linked = materia.arch.Alignment.link(plan, "a1", East, "a0", East).unwrap();
  Expect.that(materia.arch.RoomResize.moveBoundary(linked, "a0", East, 4200).isErr());
  Expect.equal(linked.levels[2].spaces[0].width, 4000);
}

@:test function columnSpan():Void {
  final base = stacked();
  final plan = materia.arch.Authoring.column(base, "c0", "c2", 1500, 1000, 301, 400).unwrap();
  final column = plan.building.columns[0];
  Expect.equal(Preview.svg(plan).split('id="column-').length - 1, 3);
  Expect.that(materia.arch.PlanDrawing.column(plan, plan.levels[1], 1500, 1000) == column.id);
  Expect.that(column.height == 9000 && column.left() == 1349.5 && column.crosses(plan.levels[1]));
  Expect.that(plan.areaM2() == base.areaM2());
  Expect.equal(plan.setLength("c2", "height", 3500).unwrap().building.columns[0].height, 9500);
  Expect.equal(materia.arch.RoomResize.moveBoundary(plan, "a0", East, 4300).unwrap().building.columns[0].height, 9000);
  Expect.that(materia.arch.Authoring.remove(plan, "c0").isErr());
  Expect.that(materia.arch.Authoring.remove(plan, "c2").isErr());
  Expect.that(materia.arch.Authoring.column(base, "c1", "c0", 0, 0, 300, 300).isErr());
  Expect.that(materia.arch.Authoring.column(base, "c0", "ff", 0, 0, 300, 300).isErr());
  Expect.that(plan.setLength(column.id, "width", 0).isErr());
  final saved = Plan.load(plan.binding.document.source).unwrap();
  Expect.that(materia.arch.Authoring.remove(saved, column.id).unwrap().building.columns.length == 0);
}

@:test function galleryColumns():Void {
  final plan = Plan.load(Embed.text("../../examples/frame.hxon")).unwrap();
  Expect.equal(plan.building.columns.length, 6);
  Expect.equal(plan.building.columns[0].height, 6400);
  Expect.equal(Preview.svg(plan).split('id="column-').length - 1, 12);
  final taller = plan.setLength("10", "height", 4000).unwrap();
  Expect.equal(taller.building.columns[0].height, 6800);
  Expect.that(!taller.building.columns[0].crosses(taller.levels[2]));
}

@:test function framing():Void {
  final gallery = Plan.load(Embed.text("../../examples/frame.hxon")).unwrap();
  final p = materia.arch.Authoring.beam(gallery, "10", "c2", "c1", 300, 450).unwrap();
  final b = p.building.beams[0];
  Expect.that(b.span == 5100 && b.left == 700 && b.south == 350 && b.bottom == 2950);
  Expect.that(materia.arch.PlanDrawing.beam(p, p.levels[0], 3000, 500) == b.spec.id);
  Expect.that(materia.arch.PlanDrawing.beam(p, p.levels[1], 3000, 500) == null);
  Expect.that(Preview.svg(p).contains('id="beam-${b.spec.id}"'));
  final shifted = p.setLength("c2", "x", 6500).unwrap().setLength("c1", "width", 401).unwrap();
  Expect.that(shifted.building.beams[0].span == 5599.5);
  Expect.that(p.setLength("10", "height", 4000).unwrap().building.beams[0].bottom == 3350);
  final cross = materia.arch.Authoring.beam(p, "20", "c1", "c4", 250, 500).unwrap();
  Expect.that(cross.building.beams[1].sizeY() == 4600 && cross.building.beams[1].sizeX() == 250);
  Expect.equal(Plan.load(cross.binding.document.source).unwrap().building.beams.length, 2);
  Expect.that(materia.arch.Authoring.remove(p, "c1").isErr());
  Expect.that(materia.arch.Authoring.remove(p, b.spec.id).unwrap().building.beams.length == 0);
  Expect.that(p.setLength("c1", "y", 700).isErr());
  Expect.that(p.setLength(b.spec.id, "depth", 3500).isErr());
  Expect.that(materia.arch.Authoring.beam(p, "10", "c1", "c2", 300, 450).isErr());
  Expect.that(materia.arch.Authoring.beam(p, "10", "c1", "c3", 300, 450).isErr());
  Expect.that(materia.arch.Authoring.beam(p, "30", "c1", "c2", 300, 450).isErr());
}

@:test function pavilion():Void {
  final plan = Plan.load(Embed.text("../../examples/framing.hxon")).unwrap();
  final revised = plan.setLength("c2", "x", 5500).unwrap();
  final beams = revised.building.beams;
  Expect.that(beams.length == 7 && beams[0].span == 4600 && beams[1].span == 3600);
  Expect.that(beams[2].span == 4600 && beams[3].span == 3600 && beams[5].left == 5350);
  Expect.equal(Preview.svg(Plan.load(revised.binding.document.source).unwrap()), Preview.svg(revised));
  final wider = materia.arch.RoomResize.move(revised, "a0", East, 11000).unwrap();
  Expect.that(wider.building.beams[1].span == 4600 && wider.building.beams[6].left == 10350);
}

@:test function pavilionSection():Void {
  final plan = Plan.load(Embed.text("../../examples/framing.hxon")).unwrap();
  final cut = materia.bim.core.Section(plan.building, true, 500);
  Expect.that(cut.bottom == -250 && cut.top == 6600 && cut.left == 0 && cut.right == 10000);
  Expect.that(cut.pick(500, 3000) == "c1" && cut.pick(2000, 3000) == "b1" && cut.pick(2000, 2900) == null);
  Expect.that(cut.pick(2000, 3400) == "slab-a1" && cut.pick(2000, -100) == "slab-a0");
  final other = materia.bim.core.Section(plan.building, false, 5000);
  Expect.that(other.pick(3000, 3000) == "b6" && other.right == 6000);
  final moved = plan.setLength("c2", "x", 5500).unwrap();
  Expect.that(materia.bim.core.Section(moved.building, false, 5000).pick(3000, 3000) == null);
  Expect.that(materia.bim.core.Section(moved.building, false, 5500).pick(3000, 3000) == "b6");
  final gallery = Plan.load(Embed.text("../../examples/frame.hxon")).unwrap();
  final multi = materia.bim.core.Section(gallery.building, true, 500);
  Expect.that(multi.pick(500, 3500) == "c1" && multi.pick(500, 6400) == "slab-a2");
}

@:test function planWarnings():Void {
  final plan = sample();
  final checks = plan.warnings(plan.levels[0]);
  Expect.that(checks.get("a1") == null && checks.get("a2") == null && checks.get("a3") != null);
  final obstructed = materia.arch.Authoring.column(plan, "10", "10", 1000, 400, 200, 200).unwrap();
  Expect.that(obstructed.warnings(obstructed.levels[0]).get("d1") != null);
  final flipped = materia.arch.Authoring.flipDoor(obstructed, "d1", false).unwrap();
  Expect.that(flipped.warnings(flipped.levels[0]).get("d1") == null);
  final blocked = materia.arch.Authoring.column(plan, "10", "10", 4000, 0, 200, 200).unwrap();
  Expect.that(blocked.warnings(blocked.levels[0]).get("d2") != null);
  final enclosure = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final near = materia.arch.Authoring.opening(enclosure, "a6", "door", 200, 1400, 2100).unwrap();
  Expect.that(near.warnings(near.levels[0]).get("a7") != null);
  final away = materia.arch.Authoring.flipDoor(near, "a7", false).unwrap();
  Expect.that(away.warnings(away.levels[0]).get("a7") == null);
}

@:test function swingConflictsNameTheOtherDoor():Void {
  final base = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final walls = base.levels[0].walls;
  final south = walls.find(w -> !w.vertical && w.y == 0) ?? throw Exception("No south wall");
  final west = walls.find(w -> w.vertical && w.x == 0) ?? throw Exception("No west wall");
  final one = materia.arch.Authoring.opening(base, south.id, "door", 200, 900, 2100).unwrap();
  final both = materia.arch.Authoring.opening(one, west.id, "door", 200, 900, 2100).unwrap();
  final level = both.levels[0];
  final checks = both.warnings(level);
  final doors = [for (w in level.walls) for (o in w.openings)
    if (!base.levels[0].walls.exists(old -> old.openings.exists(p -> p.id == o.id))) o];
  Expect.equal(doors.length, 2);
  for (i in 0...2) {
    final other = doors[1 - i];
    Expect.equal(checks.get(doors[i].id) ?? "",
      "Swing conflicts with " + other.label + " " + both.openingTag(other.id));
  }
}

@:test function accessThroughPartition():Void {
  final base = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final named = materia.arch.Authoring.promote(base, "10", 2500, 1000, "West").unwrap();
  final divided = materia.arch.Authoring.wall(named, "10", {x: 3000, y: 0, ex: 3000, ey: 3000}, "e1").unwrap();
  final ground = divided.levels[0];
  Expect.equal(divided.warnings(ground).count, 1);
  Expect.that(divided.warnings(ground).get(ground.spaces[1].id) != null);
  final joined = materia.arch.Authoring.opening(divided, ground.walls[6].id, "door", 1000, 900, 2100).unwrap();
  Expect.equal(joined.warnings(joined.levels[0]).count, 0);
  final isolated = materia.arch.Authoring.remove(joined, "a7").unwrap();
  final issues = isolated.warnings(isolated.levels[0]);
  for (room in ground.spaces) Expect.that(issues.get(room.id) == "No route to exterior");
  Expect.equal(divided.warnings(ground).count, 1);
}

@:test function wallAndOpeningLocks():Void {
  final base = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final fixed = materia.arch.DimensionLock.pin(base, 0, "a1", "length", true).unwrap();
  final pinned = materia.arch.DimensionLock.pin(fixed, 0, "a7", "offset", true).unwrap();
  final reopened = Plan.load(pinned.binding.document.source).unwrap();
  Expect.that(materia.arch.WallEdit.move(reopened, "a2", 6300).isErr());
  Expect.that(reopened.setLength("a7", "along", 1300).isErr());
  Expect.that(reopened.setLength("a7", "width", 850).isOk());
  Expect.that(materia.arch.Authoring.remove(reopened, "a7").isErr());
  final copy = materia.arch.Authoring.storey(reopened, "10", true).unwrap();
  Expect.that(materia.arch.DimensionLock.pinned(copy, copy.levels[1].walls[0].id, "length"));
  Expect.that(materia.arch.DimensionLock.pinned(copy, copy.levels[1].walls[0].openings[0].id, "offset"));
  final free = materia.arch.DimensionLock.pin(reopened, 0, "a7", "offset", false).unwrap();
  Expect.that(free.setLength("a7", "along", 1300).isOk());
  final end = materia.arch.DimensionLock.pin(free, 0, "a7", "end", true).unwrap();
  Expect.equal(end.setLength("a7", "width", 850).unwrap().levels[0].walls[0].openings[0].along, 1150);
  Expect.that(materia.arch.DimensionLock.pin(base, 0, "a7", "length", true).isErr());
}

@:test function straightStair():Void {
  final source = Embed.text("../../examples/stair.hxon");
  final plan = Plan.load(source).unwrap();
  final stair = plan.building.stairs[0];
  Expect.that(stair.count == 17 && stair.strips[0].going == 280 && stair.riser * stair.count == 3000);
  Expect.that(stair.openings[0].x == 2920 && stair.openings[0].width == 3360);
  final upper = plan.levels[1];
  var area = 0.0;
  for (p in upper.slabs) {
    Expect.that(!p.part.overlaps(stair.openings[0]));
    area += p.part.width * 1.0 * p.part.depth;
  }
  Expect.that(area == 40000000 - 3360000 && plan.warnings(upper).count == 0);
  final section = materia.bim.core.Section(plan.building, true, 3800);
  Expect.that(section.pick(5200, 1000) == "c1" && section.pick(5200, 2900) == null);
  final taller = plan.setLength("20", "elevation", 3200).unwrap();
  Expect.that(taller.building.stairs[0].count == 18);
  final free = materia.arch.Authoring.remove(plan, "c1").unwrap();
  Expect.that(free.levels[1].slabs.length == 1 && free.warnings(free.levels[1]).count == 1);
  final net = plan.roomMeasure(upper, upper.spaces[0]);
  final uncut = free.roomMeasure(free.levels[1], free.levels[1].spaces[0]);
  Expect.that(net.spansAt(5200, 3800) == null && Math.round((uncut.areaM2 - net.areaM2) * 100) == 336);
  final pair = materia.arch.Authoring.stair(plan, 0, {
    x: 1800,
    y: 2000,
    direction: "east",
    run: 4480,
    width: 1000
  }).unwrap();
  Expect.that(pair.building.stairs.length == 2 && pair.levels[1].slabs.length == 5);
  final reverse = materia.arch.Authoring.stair(free, 0, {
    x: 6280,
    y: 3800,
    direction: "west",
    run: 4480,
    width: 1000,
    risers: 16
  }).unwrap();
  Expect.that(reverse.building.stairs[0].strips[0].sign == -1 && reverse.building.stairs[0].riser == 187.5);
  Expect.that(materia.arch.Authoring.stair(plan, 0, {
    x: 1800,
    y: 3800,
    direction: "east",
    run: 4200,
    width: 950
  }).isErr());
  Expect.that(materia.arch.Authoring.column(plan, "10", "20", 4500, 3800, 250, 250).isErr());
  for (bad in [
    source.replace("risers = 0", "risers = 1"),
    source.replace("1800mm", "300mm"),
    source.replace("2000mm", "3000mm"),
    source.replace('top = "20"', 'top = "10"')
  ]) {
    Expect.that(Plan.load(bad).isErr());
  }
}

@:test function turningStairs():Void {
  final l = Plan.load(Embed.text("../../examples/stair-l.hxon")).unwrap();
  final u = Plan.load(Embed.text("../../examples/stair-u.hxon")).unwrap();
  for (plan in [l, u]) {
    final s = plan.building.stairs[0];
    final first = s.strips[0];
    final landing = s.strips[1];
    final last = s.strips[2];
    Expect.that(first.steps == 8 && landing.offset == 8 && last.steps == 7 && last.offset == 9);
    Expect.that(first.going == 280 && last.going == 280 && first.start == 1120);
    Expect.that(landing.width == (plan == u ? 2000 : 1000) && landing.run == 1000);
    Expect.that(first.part.touches(landing.part) && last.part.touches(landing.part));
    final upper = plan.levels[1];
    var area = 0.0;
    for (panel in upper.slabs) {
      Expect.that(!s.openings.exists(o -> o.overlaps(panel.part)));
      area += panel.part.width * 1.0 * panel.part.depth;
    }
    Expect.that(area == 40000000 - (plan == u ? 5080000 : 4080000));
    final x = landing.part.x + 500;
    final y = landing.part.y + 500;
    final section = materia.bim.core.Section(plan.building, true, y);
    Expect.that(section.pick(x, 1580) == "c1" && section.pick(x, 1600) == null);
    Expect.that(materia.arch.PlanDrawing.stair(plan, upper, x, y) == "c1");
    Expect.that(materia.arch.Authoring.column(plan, "10", "20", x, y, 150, 150).isErr());
    Expect.that(materia.arch.Authoring.column(plan, "10", "20", last.part.x + 200, last.part.y + 200, 150,
      150).isErr());
    Expect.that(materia.arch.Authoring.remove(plan, "c1").unwrap().levels[1].slabs.length == 1);
  }
  Expect.that(l.levels[1].slabs.exists(p -> p.part.contains(4500, 2500)));
  // At this clearance the soffit covers all eight lower treads but leaves the landing exposed.
  final partial = l.setLength("c1", "headroom", 1300).unwrap().building.stairs[0];
  Expect.that(partial.openings.length == 2);
  var tips = 0;
  materia.arch.StairDrawing.lines(partial, true, (x, y, u2, v, heavy) -> {
    if (heavy && x != u2 && y != v) tips++;
  });
  Expect.that(tips == 2);
  final empty = materia.arch.Authoring.remove(l, "c1").unwrap();
  for (direction in ["east", "west", "north", "south"]) {
    for (layout in ["l-left", "l-right", "u-left", "u-right"]) {
      final plan = materia.arch.Authoring.stair(empty, 0, {
        x: 4000,
        y: 2500,
        direction: direction,
        run: 1000,
        width: 500,
        risers: 16,
        headroom: 2000,
        layout: layout
      }).unwrap();
      final s = plan.building.stairs[0];
      final a = s.strips[0];
      final b = s.strips[2];
      Expect.that(a.steps == 7 && b.steps == 7 && a.going == b.going);
      Expect.that(a.part.touches(s.strips[1].part) && b.part.touches(s.strips[1].part));
      Expect.that(!a.part.overlaps(b.part) && !s.lower.overlaps(s.upper));
      Expect.that(layout.startsWith("u") ? a.vertical == b.vertical && a.sign == -b.sign : a.vertical != b.vertical);
      final cross = (a.vertical ? -a.sign : a.sign) * (a.vertical ? b.part.x - a.part.x : b.part.y - a.part.y);
      Expect.that(layout.endsWith("left") ? cross > 0 : cross < 0);
    }
  }
  for (layout in ["l-left", "u-right", "invalid"]) {
    Expect.that(materia.arch.Authoring.stair(empty, 0, {
      x: 4000,
      y: 2500,
      direction: "east",
      run: 1000,
      width: 500,
      risers: 3,
      headroom: 2000,
      layout: layout
    }).isErr());
  }
}

@:test function detailedStairs():Void {
  final source = Embed.text("../../examples/stair-winder.hxon");
  final plan = Plan.load(source).unwrap();
  final s = plan.building.stairs[0];
  Expect.that(s.count == 17 && s.strips[0].steps == 7 && s.strips[1].steps == 3 && s.strips[2].steps == 6);
  Expect.that(s.pieces.count(p -> p.role == "stringer" && p.strip != 1) == 4);
  Expect.that(s.pieces.count(p -> p.role == "tread") == 13);
  final cut = materia.bim.core.Section(plan.building, true, 3800);
  Expect.that(cut.pick(4100, 860) == "c1" && cut.pick(4100, 790) == null);
  Expect.that(cut.pick(4900, 1450) == null && cut.pick(5500, 1450) == null && cut.pick(5500, 1570) == "c1");
  final side = materia.bim.core.Section(plan.building, true, 3320);
  Expect.that(side.pick(4100, 790) == "c1" && side.pick(4100, 1920) == "c1");
  final higher = plan.setLength("c1", "railHeight", 1050).unwrap();
  Expect.that(materia.bim.core.Section(higher.building, true, 3320).pick(4100, 2020) == "c1");
  Expect.that(s.shapeKey() != higher.building.stairs[0].shapeKey());
  final more = plan.setLength("c1", "postSpacing", 450).unwrap();
  Expect.that(more.building.stairs[0].pieces.count(p -> p.role == "post")
    > s.pieces.count(p -> p.role == "post"));
  for (layout in ["l-right", "l-left", "u-right", "u-left"]) {
    for (n in [2, 3, 4]) {
      final text = source.replace("l-right", layout).replace("winders = 3", "winders = " + n)
        .replace("3800mm", layout.endsWith("left") ? "1200mm" : "3800mm").replace("1960mm", "1600mm");
      final stair = Plan.load(text).unwrap().building.stairs[0];
      final turn = stair.strips[1];
      var area = 0.0;
      for (p in stair.pieces) {
        if (p.role == "winder") area += p.volume() / (p.high - p.low);
      }
      Expect.that(Math.round(area) == turn.part.width * turn.part.depth);
      Expect.that(turn.steps == (layout.startsWith("u") ? 2 * n : n));
      Expect.that(stair.strips[2].offset + stair.strips[2].steps == stair.count - 1);
    }
  }
  for (bad in [
    source.replace("winders = 3", "winders = 1"),
    source.replace("l-right", "straight"),
    source.replace("stringerWidth = 60mm", "stringerWidth = 510mm"),
    source.replace("treadThickness = 40mm", "treadThickness = 200mm"),
    source.replace("950mm", "2000mm"),
    source.replace("postSpacing = 900mm", "postSpacing = 80mm")
  ]) {
    Expect.that(Plan.load(bad).isErr());
  }
}

@:test function openStairTurns():Void {
  final base = Plan.load(Embed.text("../../examples/stair-balanced.hxon")).unwrap();
  final empty = materia.arch.Authoring.remove(base, "c1").unwrap();
  for (direction in ["east", "west", "north", "south"]) {
    for (layout in ["l-left", "l-right", "u-left", "u-right"]) {
      for (n in [0, 2, 3, 4]) {
        final current = materia.arch.Authoring.stair(empty, 0, {
          x: 4000,
          y: 2500,
          direction: direction,
          run: 950,
          width: 500,
          risers: 17,
          headroom: 2000,
          layout: layout,
          winders: n,
          stringerWidth: 40
        }).unwrap();
        final stair = current.building.stairs[0];
        final turn = stair.strips[1];
        final pieces = stair.pieces.filter(p -> p.strip == 1);
        final seats = pieces.filter(p -> p.role == "stringer");
        // A section along each stringer should hit timber on both sides of
        // the flight joint, half a riser below the lower tread's seat.
        for (i in [0, 2]) {
          final flight = stair.strips[i];
          final edge = flight.vertical ? flight.part.x : flight.part.y;
          final station = i == 0 ? flight.run : 0;
          final z = (flight.offset + (i == 0 ? flight.steps : 0) - 0.5) * stair.riser - stair.spec.treadThickness;
          for (offset in [edge + 20, edge + flight.width - 20]) {
            final section = materia.bim.core.Section(current.building, !flight.vertical, offset);
            for (delta in [-0.1, 0.1]) Expect.that(section.pick(flight.at(station + delta), z) == stair.spec.id);
          }
        }
        Expect.that(seats.length > 0 && !pieces.exists(p -> p.role == "solid"));
        for (piece in pieces) {
          Expect.that(piece.volume() > 0);
          if (piece.horizontal) Expect.that(piece.low > 0);
          else Expect.that(!piece.path.exists(v -> v.z <= 0));
        }
        if (n == 0) {
          final deck = pieces.find(p -> p.role == "landing");
          Expect.that(deck != null && Math.abs(deck.volume() - turn.width * turn.run * 40) < 0.001);
          final cx = turn.part.x + turn.part.width / 2;
          final cy = turn.part.y + turn.part.depth / 2;
          final cut = materia.bim.core.Section(current.building, true, Math.round(cy));
          final z = (turn.offset + 1) * stair.riser;
          Expect.that(cut.pick(cx, z - 20) == stair.spec.id && cut.pick(cx, z - 600) == null);
        } else {
          final treads = pieces.filter(p -> p.role == "winder");
          Expect.that(treads.length == turn.steps);
          for (tread in treads) {
            Expect.that(Math.abs(tread.high - tread.low - 40) < 0.00001);
            Expect.that(seats.count(p -> p.high == tread.low) >= 2);
          }
          // Per quarter the outside mitre loses a square and the inside gains it.
          final expected = 2.0 * stair.spec.stringerWidth * (2 * turn.run - stair.spec.width) * (turn.steps / n);
          var area = 0.0;
          for (seat in seats) area += seat.volume() / (seat.high - seat.low);
          Expect.that(Math.abs(area - expected) < 0.001);
        }
      }
    }
  }
  final deep = Plan.load(Embed.text("../../examples/stair-l.hxon")
    .replace("layout =", "stringerWidth = 60mm landingDepth = 1350mm treadThickness = 35mm layout =")).unwrap();
  final stair = deep.building.stairs[0];
  final deck = stair.pieces.find(p -> p.role == "landing");
  Expect.that(deck != null && Math.abs(deck.volume() - 1350 * 1000 * 35) < 0.001);
  final solid = deep.setLength("c1", "stringerWidth", 0).unwrap().building.stairs[0];
  Expect.that(solid.pieces.exists(p -> p.strip == 1 && p.role == "solid"));
  Expect.that(!solid.pieces.exists(p -> p.role == "stringer"));
}

@:test function balancedWinders():Void {
  final source = Embed.text("../../examples/stair-balanced.hxon");
  final plan = Plan.load(source).unwrap();
  final s = plan.building.stairs[0];
  final turn = s.strips[1];
  Expect.that(turn.run == 1112 && s.turnGoing() == 280 && turn.regions.length == 2);
  // Distinct inner endpoints. Each division crosses the walking line at its station.
  final pieces = s.pieces.filter(p -> p.role == "winder");
  for (i in 1...3) {
    final a = pieces[i].path[0];
    final b = pieces[i].path[1];
    final angle = (i * 280 - 112) / s.walkingRadius();
    final x = 4872 + s.walkingRadius() * Math.sin(angle);
    final y = 3300 + s.walkingRadius() * Math.cos(angle);
    Expect.that(Math.abs((x - a.u) * (b.z - a.z) - (y - a.z) * (b.u - a.u)) < 0.001);
    Expect.that(a.u != pieces[i - 1].path[0].u || a.z != pieces[i - 1].path[0].z);
  }
  Expect.that(plan.levels[1].slabs.exists(p -> p.part.contains(4800, 3250)));
  Expect.that(materia.arch.PlanDrawing.stair(plan, plan.levels[1], 4800, 3250) == null);
  final empty = materia.arch.Authoring.remove(plan, "c1").unwrap();
  for (direction in ["east", "west", "north", "south"]) {
    for (layout in ["l-left", "l-right", "u-left", "u-right"]) {
      for (n in [2, 3, 4]) {
        final current = materia.arch.Authoring.stair(empty, 0, {
          x: 4000,
          y: 2500,
          direction: direction,
          run: 950,
          width: 500,
          risers: 17,
          headroom: 2000,
          layout: layout,
          winders: n
        }).unwrap();
        final stair = current.building.stairs[0];
        final corner = stair.strips[1];
        var expected = 0.0;
        var actual = 0.0;
        for (r in corner.regions) expected += r.width * r.depth;
        for (piece in stair.pieces) {
          if (piece.role == "winder") actual += piece.volume() / (piece.high - piece.low);
        }
        Expect.that(stair.spec.balanced && Math.abs(actual - expected) < 0.001);
        for (a in stair.footprint) {
          for (b in stair.footprint) {
            if (a != b) Expect.that(!a.overlaps(b));
          }
        }
        for (panel in current.levels[1].slabs) {
          for (o in stair.openings) Expect.that(!panel.part.overlaps(o));
        }
      }
    }
  }
  final flat = Plan.load(Embed.text("../../examples/stair-l.hxon").replace('layout =',
    'landingDepth = 1350mm layout =')).unwrap();
  final landing = flat.building.stairs[0];
  Expect.that(landing.strips[1].run == 1350 && landing.strips[2].part.x == 5390);
  Expect.that(flat.setLength("c1", "landingDepth", 900).isErr());
  Expect.that(Plan.load(source.replace("balanced = true", "landingDepth = 1250mm")).isErr());
}

@:test function stairHandrailJoints():Void {
  final plan = Plan.load(Embed.text("../../examples/stair-guard.hxon")).unwrap();
  final empty = materia.arch.Authoring.remove(plan, "c1").unwrap();
  for (layout in ["l-left", "l-right", "u-left", "u-right"]) {
    for (direction in ["east", "south", "west", "north"]) {
      for (winders in [0, 2, 3, 4]) {
        final back = layout.startsWith("u-");
        final outer = layout.endsWith("left") ? "right" : "left";
        final spec = materia.bim.core.Stair.RailingSpec.preset(outer, "steel", "glass", false);
        final stair = materia.arch.Authoring.stair(empty, 0, {
          x: 4000,
          y: 2500,
          direction: direction,
          run: 1120,
          width: 500,
          risers: 18,
          headroom: 2000,
          layout: layout,
          winders: winders,
          stringerWidth: 0,
          railHeight: 950,
          railing: spec
        }).unwrap().building.stairs[0];
        final rails = stair.pieces.filter(p -> p.role == "rail");
        final landing = (stair.strips[1].offset + 1) * stair.riser;
        var caps = 0;
        for (i in 1...rails.length) {
          final a = rails[i - 1];
          final b = rails[i];
          // Successive top and bottom faces meet at the same elevation.
          Expect.that(Math.abs(a.path[2].z - b.path[3].z) < 0.00001);
          Expect.that(Math.abs(a.path[1].z - b.path[0].z) < 0.00001);
          // The two footprints must share an entire face, not just touch at a point.
          final ax = a.vertical ? a.low : Math.min(a.path[0].u, a.path[1].u);
          final ay = a.vertical ? Math.min(a.path[0].u, a.path[1].u) : a.low;
          final bx = b.vertical ? b.low : Math.min(b.path[0].u, b.path[1].u);
          final by = b.vertical ? Math.min(b.path[0].u, b.path[1].u) : b.low;
          final rightA = a.vertical ? a.high : Math.max(a.path[0].u, a.path[1].u);
          final topA = a.vertical ? Math.max(a.path[0].u, a.path[1].u) : a.high;
          final rightB = b.vertical ? b.high : Math.max(b.path[0].u, b.path[1].u);
          final topB = b.vertical ? Math.max(b.path[0].u, b.path[1].u) : b.high;
          final dx = Math.min(rightA, rightB) - Math.max(ax, bx);
          final dy = Math.min(topA, topB) - Math.max(ay, by);
          Expect.that(Math.abs(Math.min(dx, dy)) < 0.00001
            && Math.abs(Math.max(dx, dy) - spec.railThickness) < 0.00001);
          if (b.strip != 1) continue;
          final length = Math.abs(b.path[0].u - b.path[1].u);
          if (length == spec.railThickness) {
            Expect.that(b.path[2].z == b.path[3].z);
            caps++;
          }
          if (winders == 0) {
            Expect.that(Math.abs(b.path[3].z - landing - 950) < 0.00001);
            if (b.path[2].z > b.path[3].z)
              Expect.that(length <= stair.strips[2].going + 0.00001 && rails[i + 1].strip == 2);
          }
        }
        Expect.that(caps == (back ? 2 : 1));
        for (piece in stair.pieces) {
          Expect.that(piece.volume() > 0);
          if (winders == 0 && piece.strip == 1 && piece.role == "glass")
            Expect.that(piece.path[0].z == landing + 60 && piece.path[1].z == landing + 60);
        }
      }
    }
  }
  final lowGuard = plan.setLength("c1", "guardHeight", 800).unwrap().building.stairs[0];
  final extensions = lowGuard.pieces.filter(p -> p.strip < 0 && p.role == "post" && p.path[0].z == 3800);
  Expect.that(extensions.length == 2);
  for (p in extensions) Expect.that(p.path[2].z == 3950);
}

@:test function sharedGlassGuards():Void {
  final plan = Plan.load(Embed.text("../../examples/stair-guard.hxon")).unwrap();
  final stair = plan.building.stairs[0];
  final flight = stair.strips[2];
  final t = stair.spec.railing.railThickness;
  final exit = flight.at(flight.run);
  final panes = stair.pieces.filter(p -> p.strip == 2 && p.role == "glass");
  Expect.that(stair.slabUnderside == 2800);
  Expect.that(panes.length > 0 && panes.exists(p -> p.path.exists(v -> v.z == stair.slabUnderside)));
  final thinner = plan.setLength("20", "slab", 180).unwrap().building.stairs[0];
  Expect.that(thinner.strips[0].start == stair.strips[0].start && thinner.shapeKey() != stair.shapeKey());
  Expect.that(thinner.pieces.exists(p -> p.strip == 2 && p.role == "glass" && p.path.exists(v -> v.z == 2820)));
  for (p in stair.pieces) {
    Expect.that(p.volume() > 0);
    if (p.strip == 2 && (p.role == "glass" || p.role == "post"))
      Expect.that(!p.path.exists(v -> v.z > stair.slabUnderside));
    if (p.strip < 0 && p.role == "glass")
      Expect.that(p.path.exists(v -> v.z == stair.rise));
  }
  final rails = stair.pieces.filter(p -> p.strip == 2 && p.role == "rail");
  Expect.that(rails.length == 2);
  for (rail in rails) {
    final posts = stair.pieces.filter(p -> p.strip < 0 && p.role == "post" && p.vertical == flight.vertical
      && (p.high == rail.low || p.low == rail.high) && p.path.exists(v -> v.u == exit));
    Expect.that(posts.length == 1 && posts[0].path[2].z >= rail.path[2].z);
  }
  // With the floor guard removed, the flight needs its full glass height again.
  final bare = materia.arch.Authoring.stairOption(plan, "c1", "autoGuard", Boolean(false)).unwrap().building.stairs[0];
  Expect.that(bare.pieces.exists(p -> p.strip == 2 && p.role == "glass" && p.path.exists(v -> v.z > stair.rise)));
  final empty = materia.arch.Authoring.remove(plan, "c1").unwrap();
  // Inside a U return the flights share an open edge. Only the outer pane meets a guard.
  for (layout in ["u-left", "u-right"]) {
    final back = materia.arch.Authoring.stair(empty, 0, {
      x: 4000,
      y: 2500,
      direction: "east",
      run: 1120,
      width: 500,
      risers: 12,
      headroom: 2000,
      layout: layout,
      winders: 0,
      stringerWidth: 0,
      railHeight: 950,
      railing: stair.spec.railing
    }).unwrap().building.stairs[0];
    final backPanes = back.pieces.filter(p -> p.strip == 2 && p.role == "glass");
    final mid = back.strips[2].part.y + 250;
    final inner = backPanes.filter(p -> (p.low < mid) == (layout == "u-left"));
    final outer = backPanes.filter(p -> (p.low < mid) != (layout == "u-left"));
    Expect.that(inner.exists(p -> p.path.exists(v -> v.z > back.rise)));
    Expect.that(outer.length > 0 && !outer.exists(p -> p.path.exists(v -> v.z > back.slabUnderside)));
  }
  for (direction in ["east", "west", "north", "south"]) {
    final straight = materia.arch.Authoring.stair(empty, 0, {
      x: 4000,
      y: 2500,
      direction: direction,
      run: 1650,
      width: 500,
      risers: 12,
      headroom: 2000,
      layout: "straight",
      winders: 0,
      stringerWidth: 0,
      railHeight: 950,
      railing: stair.spec.railing
    }).unwrap().building.stairs[0];
    final panels = straight.pieces.filter(p -> p.strip == 0 && p.role == "glass");
    Expect.that(panels.length > 0 && !panels.exists(p -> p.path.exists(v -> v.z > straight.slabUnderside)));
    // A horizontal guard owns the outside corner, with no second post beside it.
    for (p in straight.pieces) {
      if (p.strip < 0 && p.role == "post" && p.vertical) {
        final y = p.path[0].u;
        Expect.that(!straight.guards.exists(g -> g.depth == t && (g.north() == y || g.y == y + t)
          && (g.x == p.low || g.east() == p.high)));
      }
    }
  }
}

@:test function stairGuards():Void {
  final source = Embed.text("../../examples/stair-guard.hxon");
  final plan = Plan.load(source).unwrap();
  final stair = plan.building.stairs[0];
  Expect.that(stair.guards.length > 2 && stair.groups.contains(":derived:glass"));
  for (g in stair.guards) {
    Expect.that(!g.overlaps(stair.upper) && !stair.openings.exists(o -> g.overlaps(o)));
    Expect.that(!stair.guards.exists(other -> other != g && other.overlaps(g)));
    final x = g.x + g.width / 2;
    final y = g.y + g.depth / 2;
    Expect.that(materia.arch.PlanDrawing.stair(plan, plan.levels[1], x, y) == "c1");
    Expect.that(materia.bim.core.Section(plan.building, true, y).pick(x, 4080) == "c1");
  }
  final unguarded = materia.arch.Authoring.stairOption(plan, "c1", "autoGuard", Boolean(false)).unwrap();
  Expect.that(unguarded.building.stairs[0].guards.length == 0);
  final taller = plan.setLength("c1", "guardHeight", 1250).unwrap().building.stairs[0];
  Expect.that(taller.shapeKey() != stair.shapeKey());
  final changed = plan.setLength("c1", "headroom", 2300).unwrap().building.stairs[0];
  Expect.that(changed.shapeKey() != stair.shapeKey() && changed.openings[0].x < stair.openings[0].x);
  final empty = materia.arch.Authoring.remove(plan, "c1").unwrap();
  for (layout in ["straight", "l-left", "l-right", "u-left", "u-right"]) {
    for (direction in [
      "east",
      "west",
      "north",
      "south"
    ]) {
      final rail = materia.bim.core.Stair.RailingSpec.preset("left", "timber", "horizontal", true);
      final turnedStair = materia.arch.Authoring.stair(empty, 0, {
        x: 4000,
        y: 2500,
        direction: direction,
        run: 1120,
        width: 500,
        risers: 12,
        headroom: 2000,
        layout: layout,
        winders: 0,
        stringerWidth: 0,
        railHeight: 950,
        railing: rail
      }).unwrap().building.stairs[0];
      final first = turnedStair.strips[0];
      final bars = turnedStair.pieces.filter(p -> p.strip == 0 && p.role == "rail");
      Expect.that(bars.length == 1 && turnedStair.pieces.exists(p -> p.role == "infill"));
      final base = first.vertical ? first.part.x : first.part.y;
      Expect.that(bars[0].low == base + (if ((if (first.vertical) -first.sign else first.sign) > 0) 460 else 0));
      // Sample both sides of every boundary. Internal seams and the exit must remain clear.
      for (o in turnedStair.openings) {
        for (vertical in [false, true]) {
          for (sign in [-1, 1]) {
            final length = vertical ? o.depth : o.width;
            for (i in 0...length) {
              final x = if (vertical)(if (sign > 0) o.east() + 0.5 else o.x - 0.5) else o.x + i + 0.5;
              final y = if (vertical) o.y + i + 0.5 else if (sign > 0) o.north() + 0.5 else o.y - 0.5;
              final exposed = !turnedStair.upper.contains(x, y) && !turnedStair.openings.exists(p -> p.contains(x, y));
              if (exposed != turnedStair.guards.exists(g -> g.contains(x, y))) Expect.that(false);
            }
          }
        }
      }
    }
  }
  final right = materia.arch.Authoring.stairOption(plan, "c1", "railSides", Text("right")).unwrap();
  final timber = materia.arch.Authoring.stairOption(right, "c1", "infill", Text("balusters")).unwrap();
  final sparse = timber.setLength("c1", "infillSpacing", 220).unwrap();
  Expect.that(timber.building.stairs[0].pieces.count(p -> p.role == "baluster")
    > sparse.building.stairs[0].pieces.count(p -> p.role == "baluster"));
  Expect.that(plan.setLength("c1", "infillThickness", 50).isErr());
  Expect.that(plan.setLength("c1", "guardHeight", 3200).isErr());
  Expect.that(materia.arch.Authoring.stairOption(plan, "c1", "railSides", Text("diagonal")).isErr());
}

@:test function framedOpenings():Void {
  final studio = Plan.load(Embed.text("../../examples/openings.hxon")).unwrap();
  Expect.that(studio.levels[0].walls[0].openings[1].mullions == 2);
  final plan = sample();
  final door = plan.levels[0].walls[0].openings[0];
  Expect.that(door.frame() == 55 && door.clearWidth() == 790);
  final framed = materia.arch.Authoring.openingOption(plan, "d2", "frameWidth", Number(50, "length")).unwrap();
  final divided = materia.arch.Authoring.openingOption(framed, "d2", "mullions", Number(2, "")).unwrap();
  final grid = materia.arch.Authoring.openingOption(divided, "d2", "transoms", Number(1, "")).unwrap();
  final window = Plan.load(grid.binding.document.source).unwrap().levels[0].walls[0].openings[1];
  Expect.that(window.uprights().join(",") == "0,650,1300,1950" && window.transoms == 1);
  Expect.that(grid.setLength("d2", "frameWidth", 500).isErr());
  Expect.that(grid.setLength("d2", "width", 200).isErr());
  Expect.that(materia.arch.Authoring.openingOption(grid, "d2", "transoms", Number(7, "")).isErr());
  Expect.that(materia.arch.Authoring.openingOption(grid, "d1", "mullions", Number(1, "")).isErr());
}

@:test function openingOperations():Void {
  final studio = Plan.load(Embed.text("../../examples/openings.hxon")).unwrap();
  final front = studio.levels[0].walls[0].openings[0];
  Expect.that(front.swings(1).length == 2 && front.swingRadius() == 740);
  Expect.that(Preview.svg(studio).split("stroke-dasharray=\"4 2\"").length == 3);
  final plan = materia.arch.Authoring.openingOption(sample(), "d1", "operation", Text("sliding")).unwrap();
  final moved = materia.arch.Authoring.openingOption(plan, "d1", "openPercent", Number(100, "")).unwrap();
  final slider = moved.levels[0].walls[0].openings[0];
  Expect.that(slider.trackStart(0) == slider.trackStart(1) && slider.swings(1).length == 0);
  Expect.that(materia.arch.Authoring.openingOption(plan, "d1", "openPercent", Number(101, "")).isErr());
  Expect.that(materia.arch.Authoring.openingOption(plan, "d2", "operation", Text("double")).isErr());
}

@:test function windowModesAndFinishes():Void {
  final studio = Plan.load(Embed.text("../../examples/openings.hxon")).unwrap();
  final wall = studio.levels[0].walls.find(w -> w.id == "c4");
  if (wall == null) throw Exception("Missing courtyard wall");
  final turn = wall.openings[0];
  final tilt = wall.openings[1];
  Expect.that(turn.hinged() && turn.hinge == "end" && turn.inside == -1 && turn.frameFinish == "timber");
  Expect.that(tilt.tilting() && Math.abs(tilt.angle() - Math.PI / 15) < 0.00001);
  var segments = 0;
  turn.sashLine(200, (x, y, u, v) -> {
    Expect.that(u < x && v < y);
    segments++;
  });
  Expect.that(segments == 1);
  final changed = materia.arch.Authoring.openingOption(studio, "d6", "openingMode", Text("turn")).unwrap();
  Expect.that(Plan.load(changed.binding.document.source).isOk());
  Expect.that(materia.arch.Authoring.openingOption(studio, "d6", "frameFinish", Text("unknown")).isErr());
  Expect.that(materia.arch.Authoring.openingOption(studio, "d5", "hinge", Text("top")).isErr());
  Expect.that(materia.arch.Authoring.openingOption(studio, "d1", "handle", Text("unknown")).isErr());
}

@:test function generatedWallDimensions():Void {
  final plan = Plan.load(joined('space "Studio" #a { use="lab" width=3m depth=2m }')).unwrap();
  final level = plan.levels[0];
  final id = level.walls[0].id;
  final pinned = materia.arch.WallDimensions.set(plan, level.id, id, true).unwrap();
  Expect.equal(pinned.binding.value.wall.length, 0);
  Expect.equal(materia.arch.WallDimensions.targets(pinned, level.id)[0], id);
  Expect.equal(materia.arch.WallDimensions.targets(materia.arch.Authoring.remove(pinned, "a").unwrap(),
    level.id).length, 0);
}
