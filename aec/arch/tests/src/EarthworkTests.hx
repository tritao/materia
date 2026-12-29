import materia.arch.Authoring;
import materia.arch.Plan;
import materia.arch.Survey;
import std.test.Expect;
import materia.terrain.Earthworks;
import materia.terrain.Earthworks.Excavation;

function closeVolume(actual:Float, expected:Float):Void {
  if (Math.abs(actual - expected) > 1e-7 || !actual.isFinite()) throw Exception('Expected $expected, got $actual');
}

@:test function gradeSlope():Void {
  final building = Plan.load(Embed.text("../../examples/raft-foundation.hxon")).unwrap();
  final imported = Survey.importText(building, "0 0 0\n10 0 2\n10 10 2\n0 10 0").unwrap();
  final site = imported.building.terrain ?? throw Exception("Missing terrain");
  // 10 x 10 m, varying from -1 to +1 m. Each wedge is 5 x 10 x 0.5 m.
  final level = Earthworks.create(site, [], 0).unwrap();
  closeVolume(level.cutM3, 25);
  closeVolume(level.fillM3, 25);
  closeVolume(level.low, 0);
  closeVolume(level.high, 0);
  final cut = Earthworks.create(site, [Excavation(-1000, -2500, 9000, 7500, 0)], null).unwrap();
  closeVolume(cut.cutM3, 25);
  closeVolume(cut.fillM3, 0);
  closeVolume(cut.low, -1000);
  final overlap = Earthworks.create(site, [
    Excavation(-1000, -2500, 9000, 7500, 0),
    Excavation(4000, -2500, 9000, 7500, -1000)
  ], 0).unwrap();
  closeVolume(overlap.cutM3, 75);
  closeVolume(overlap.fillM3, 25);
  closeVolume(overlap.outsideM2, 0);
  Expect.that(overlap.edges.length > 0);
  final partial = Earthworks.create(site, [Excavation(-2000, -2500, 0, 7500, -2000)], null).unwrap();
  closeVolume(partial.outsideM2, 10);
  closeVolume(partial.cutM3, 11);
}

function dig(source:String):Plan {
  final flat = Survey.flat(Plan.load(source).unwrap()).unwrap();
  final site = flat.building.terrain ?? throw Exception("Missing terrain");
  Expect.that(flat.building.earthworks == null);
  final excavated = Authoring.foundationOption(flat, site.id, "excavate", Boolean(true)).unwrap();
  Expect.that(Authoring.foundationOption(excavated, site.id, "clearance", Number(-1, "length")).isErr());
  return Authoring.foundationOption(excavated, site.id, "clearance", Number(0, "length")).unwrap();
}

@:test function overlappingExcavationBases():Void {
  final plan = dig(Embed.text("../../examples/pad-footings.hxon"));
  final site = plan.building.terrain ?? throw Exception("Missing terrain");
  // Two 2 x 2 m bases overlap by 1 m². Ground is at -300 mm.
  final shallow = Excavation(0, 0, 2000, 2000, -800);
  final deep = Excavation(1000, 1000, 3000, 3000, -1300);
  for (pits in [[shallow, deep], [deep, shallow, deep]]) {
    final work = Earthworks.create(site, pits, null).unwrap();
    closeVolume(work.excavationAreaM2, 7);
    closeVolume(work.cutM3, 3 * 0.5 + 4 * 1.0);
    closeVolume(work.outsideM2, 0);
  }
}

@:test function foundationEarthworks():Void {
  final raft = dig(Embed.text("../../examples/raft-foundation.hxon"));
  final work = raft.building.earthworks ?? throw Exception("Missing raft excavation");
  // Ground Z -300, raft seat -450, downstand -750, perimeter 600 mm wide.
  closeVolume(work.cutM3, 8.4 * 5.4 * 0.15 + (8.4 * 5.4 - 7.2 * 4.2) * 0.3);
  closeVolume(work.fillM3, 0);
  closeVolume(work.outsideM2, 0);
  final site = raft.building.terrain ?? throw Exception("Missing terrain");
  final wider = raft.setLength(site.id, "clearance", 300).unwrap();
  final revised = wider.building.earthworks ?? throw Exception("Missing widened pit");
  closeVolume(work.excavationAreaM2, 8.4 * 5.4);
  closeVolume(revised.excavationAreaM2, 9 * 6);
  closeVolume(revised.cutM3, 9 * 6 * 0.15 + (9 * 6 - 6.6 * 3.6) * 0.3);
  final section = materia.bim.core.Orthographic(wider.building, Cut(true, 2500));
  Expect.that(section.proposed.exists(s -> s.z == -750) && section.ground.exists(s -> s.z == -300));
  final graded = Authoring.foundationOption(wider, site.id, "gradeSite", Boolean(true)).unwrap();
  final roundTrip = Plan.load(graded.binding.document.source).unwrap();
  final result = roundTrip.building.earthworks ?? throw Exception("Missing grades");
  closeVolume(result.cutM3, revised.cutM3);
  closeVolume(result.fillM3, (12 * 9 - 9 * 6) * 0.1);
  final lower = Authoring.foundationOption(roundTrip, site.id, "gradeLevel", Number(-400, "length")).unwrap();
  Expect.that(lower.building.earthworks?.fillM3 == 0);
  final strip = dig(Embed.text("../../examples/strip-foundations.hxon")).building;
  final base = strip.foundation ?? throw Exception("Missing strips");
  closeVolume(strip.earthworks?.cutM3 ?? -1, base.area * (-300 - base.top + base.spec.depth) / 1e9);
  final pads = dig(Embed.text("../../examples/pad-footings.hxon")).building;
  var total = 0.0;
  for (p in pads.pads) {
    final r = p.footprint;
    total += (r.east - r.west) * (r.north - r.south) * Math.max(0, -300 - p.bottom) / 1e9;
  }
  closeVolume(pads.earthworks?.cutM3 ?? -1, total);
}

@:test function hillsideBalance():Void {
  final plan = Plan.load(Embed.text("../../examples/earthworks.hxon")).unwrap();
  final site = plan.building.terrain ?? throw Exception("Missing terrain");
  final work = plan.building.earthworks ?? throw Exception("Missing formation");
  // Cross-check the signed balance independently, with the original survey
  // triangles and the analytic volumes of the two rectangular raft courses.
  var existing = 0.0;
  for (face in site.faces) {
    final a = site.vertices[face.a];
    final b = site.vertices[face.b];
    final c = site.vertices[face.c];
    existing += ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)) * (a.z + b.z + c.z) / 6e9;
  }
  final target = -0.2 * 14 * 12 - 0.25 * 9.3 * 6.3 - 0.3 * (9.3 * 6.3 - 6.3 * 3.3);
  closeVolume(work.cutM3 - work.fillM3, existing - target);
  Expect.that(work.cutM3 > 0 && work.fillM3 > 0);
  final shifted = plan.setLength(site.id, "datum", 101600).unwrap();
  final next = shifted.building.earthworks ?? throw Exception("Missing shifted formation");
  closeVolume(next.cutM3 - next.fillM3, existing - target - 168);
  final surveyed = shifted.building.terrain ?? throw Exception("Lost survey");
  closeVolume(surveyed.points[4].elevation, 100000);
}

@:test function gradingPlatform():Void {
  final building = Plan.load(Embed.text("../../examples/raft-foundation.hxon")).unwrap();
  final imported = Survey.importText(building, "0 0 0\n10 0 0\n10 10 0\n0 10 0").unwrap();
  final site = imported.building.terrain ?? throw Exception("Missing terrain");
  // A 2 x 2 m platform at the centre of a flat 10 x 10 m survey.
  function spec(edge:String, slope:Float = 0, ratio:Float = 1):materia.terrain.Grading
    return materia.terrain.Grading(true, 3000, 1500, 2000, 2000, slope, 0, edge, ratio, 200, 0);
  final level = Earthworks.create(site, [], 1000, spec("retained")).unwrap();
  closeVolume(level.fillM3, 4);
  closeVolume(level.cutM3, 0);
  closeVolume(level.wallLength, 8);
  closeVolume(level.wallM2, 8);
  closeVolume(level.wallM3, 1.6);
  Expect.that(level.wallSection(true, 2500).length > 0);
  closeVolume(level.low, 0);
  closeVolume(level.high, 1000);
  final reverse = Earthworks.create(site, [], -1000, spec("retained")).unwrap();
  closeVolume(reverse.cutM3, 4);
  closeVolume(reverse.wallM3, 1.6);
  // From -100 to +100 mm over 2 m. Each wedge is 2 x 1 x 0.05.
  final sloped = Earthworks.create(site, [], -100, spec("retained", 10)).unwrap();
  closeVolume(sloped.fillM3, 0.1);
  closeVolume(sloped.cutM3, 0.1);
  closeVolume(sloped.wallM2, 0.6);
  closeVolume(sloped.wallLength, 8);
  // A square frustum from 2 x 2 to 4 x 4, height 1.
  final bank = Earthworks.create(site, [], 1000, spec("batter")).unwrap();
  closeVolume(bank.fillM3, 28 / 3);
  closeVolume(bank.wallM2, 0);
  final bankCut = Earthworks.create(site, [], -1000, spec("batter")).unwrap();
  closeVolume(bankCut.cutM3, 28 / 3);
  final pit = Excavation(3000, 1500, 5000, 3500, -1000);
  final open = materia.terrain.Grading(false, 0, 0, 0, 0, 0, 0, "vertical", 0, 0, 1);
  final excavation = Earthworks.create(site, [pit, pit], null, open).unwrap();
  closeVolume(excavation.cutM3, 28 / 3);
  closeVolume(excavation.fillM3, 0);
  final partial = materia.terrain.Grading(true, -2000, 0, 2000, 2000, 0, 0, "vertical", 0, 0, 0);
  final cropped = Earthworks.create(site, [], 1000, partial).unwrap();
  closeVolume(cropped.platformOutsideM2, 2);
  closeVolume(cropped.fillM3, 2);
  Expect.that(Earthworks.create(site, [], 1000, spec("batter", 0, 0)).isErr());
}

@:test function terraceControls():Void {
  final plan = Plan.load(Embed.text("../../examples/terrace.hxon")).unwrap();
  final work = plan.building.earthworks ?? throw Exception("Missing terrace");
  closeVolume(work.wallLength, 35.6);
  closeVolume(work.wallM3, work.wallM2 * 0.25);
  closeVolume(work.platformOutsideM2, 0);
  Expect.that(work.cutM3 > 0 && work.fillM3 > 0);
  final cut = materia.bim.core.Orthographic(plan.building, Cut(true, 2500));
  final stems = cut.faces.filter(f -> f.id == "e7:derived:retaining");
  Expect.equal(stems.length, 2);
  Expect.that(stems.exists(f -> f.top - f.bottom > 500));
  closeVolume(stems[0].right - stems[0].left, 250);
  Expect.equal(cut.pick(-1200, -500) ?? "", "e7:derived:retaining");
  final ramp = Authoring.foundationOption(plan, "e7", "platformEdge", Text("batter")).unwrap();
  final changed = Authoring.foundationOption(ramp, "e7", "slopeY", Number(-2, "")).unwrap();
  final reopened = Plan.load(changed.binding.document.source).unwrap();
  final earth = reopened.building.earthworks ?? throw Exception("Missing batter");
  closeVolume(earth.wallM2, 0);
  Expect.that(earth.fillM3 != work.fillM3);
  Expect.that(Authoring.foundationOption(plan, "e7", "wallThickness", Number(0, "length")).isErr());
  Expect.that(Authoring.foundationOption(plan, "e7", "pitBatter", Number(-1, "")).isErr());
}

@:test function polygonFormation():Void {
  final building = Plan.load(Embed.text("../../examples/raft-foundation.hxon")).unwrap();
  final imported = Survey.importText(building, "0 0 0\n10 0 0\n10 10 0\n0 10 0").unwrap();
  final site = imported.building.terrain ?? throw Exception("Missing terrain");
  function spec(text:String, slope:Float = 0):materia.terrain.Grading
    return materia.terrain.Grading(true, 0, 0, 0, 0, slope, 0, "vertical", 0, 0, 0, Survey.footprint(text).unwrap());
  // L of area 20 with a one-square-metre courtyard.
  final shape = spec("0,0 500,0 6000,0 6000,2000 2000,2000 2000,6000 0,6000; 500,500 1500,500 1500,1500 500,1500");
  final level = Earthworks.create(site, [], 1000, shape).unwrap();
  closeVolume(level.platformM2, 19);
  closeVolume(level.platformOutsideM2, 0);
  closeVolume(level.fillM3, 19);
  closeVolume(level.cutM3, 0);
  var length = 0.0;
  for (s in level.edges) length += Math.abs(s.a.x - s.b.x) + Math.abs(s.a.y - s.b.y);
  closeVolume(length, 28000);
  final pit = Excavation(500, 500, 1500, 1500, -1000);
  final dug = Earthworks.create(site, [pit], 1000, shape).unwrap();
  closeVolume(dug.fillM3, 19);
  closeVolume(dug.cutM3, 1);
  // 18 m² triangle with mean depth 0.2 m and one oblique face.
  final triangle = Earthworks.create(site, [], 0, spec("0,0 0,6000 6000,0", 10)).unwrap();
  closeVolume(triangle.fillM3, 3.6);
  closeVolume(triangle.platformM2, 18);
  Expect.that(triangle.edges.exists(s -> s.a.x != s.b.x && s.a.y != s.b.y));
  final clipped = Earthworks.create(site, [], -1000, spec("-2000,0 0,0 0,2000 -2000,2000")).unwrap();
  closeVolume(clipped.platformOutsideM2, 2);
  closeVolume(clipped.cutM3, 2);
}

@:test function platformRingEdits():Void {
  final plan = Plan.load(Embed.text("../../examples/garden-terrace.hxon")).unwrap();
  function area(p:Plan):Float return (p.building.earthworks ?? throw Exception("No grading")).platformM2;
  closeVolume(area(plan), 11 * 7.6 + 5.7 * 1.7 - 2.6 * 1.2);
  final filled = Survey.setPlatformRing(plan, 1, []).unwrap();
  closeVolume(area(filled) - area(plan), 3.12);
  Expect.that(Survey.setPlatformRing(plan, 0, []).isErr());
  final rectangle = Survey.setPlatformRing(filled, 0, []).unwrap();
  closeVolume(area(rectangle), 70);
  final shape = Survey.footprint(plan.binding.value.terrain[0].platformRings).unwrap()
    ?? throw Exception("No rings");
  final restored = Survey.setPlatformRing(Survey.setPlatformRing(rectangle, 0, shape.rings[0]).unwrap(), 1,
    shape.rings[1]).unwrap();
  closeVolume(area(restored), area(plan));
  final square = "0,0 100,0 100,100 0,100; ";
  for (text in [
    "0,0 0,1",
    "0,0 10,10 0,10 10,0",
    "0,0 100,0 50,0 0,10",
    square + "0,1 5,1 5,5",
    square + "10,10 200,10 50,20",
    square + "101,101 102,101 102,102",
    square + "1,1 90,1 1,90; 2,2 5,2 2,5"
  ]) {
    Expect.that(Survey.footprint(text).isErr());
  }
}

@:test function exclusionSection():Void {
  final building = Plan.load(Embed.text("../../examples/raft-foundation.hxon")).unwrap();
  final imported = Survey.importText(building, "0 0 0\n10 0 0\n10 10 0\n0 10 0").unwrap();
  final site = imported.building.terrain ?? throw Exception("Missing terrain");
  final rings = "0,0 6000,0 6000,4000 0,4000; 1000,1000 2000,1000 2000,3000 1000,3000; "
    + "3000,2000 4000,3000 5000,2000 4000,1000";
  final spec = materia.terrain.Grading(true, 0, 0, 0, 0, 0, 0, "vertical", 0, 0, 0, Survey.footprint(rings).unwrap());
  final raised = Earthworks.create(site, [], 1000, spec).unwrap();
  closeVolume(raised.fillM3, 20);
  // At y=1.5 m both beds are 1 m wide. Six vertical steps separate
  // 4 m of raised ground from the remaining 6 m of existing ground.
  var steps = 0.0;
  var pad = 0.0;
  var ground = 0.0;
  for (s in raised.section(true, 1500)) {
    steps += Math.abs(s.a.z - s.b.z);
    if (s.a.z == 1000 && s.b.z == 1000) pad += Math.abs(s.a.x - s.b.x);
    if (s.a.z == 0 && s.b.z == 0) ground += Math.abs(s.a.x - s.b.x);
  }
  closeVolume(steps, 6000);
  closeVolume(pad, 4000);
  closeVolume(ground, 6000);
}

@:test function polygonEdgeTreatments():Void {
  final building = Plan.load(Embed.text("../../examples/raft-foundation.hxon")).unwrap();
  final imported = Survey.importText(building, "0 0 0\n10 0 0\n10 10 0\n0 10 0").unwrap();
  final site = imported.building.terrain ?? throw Exception("Missing terrain");
  function spec(text:String, edge:String, width:Float = 200):materia.terrain.Grading
    return materia.terrain.Grading(true, 0, 0, 0, 0, 0, 0, edge, 1, width, 0, Survey.footprint(text).unwrap());
  final shape = "0,0 6000,0 6000,6000 0,6000; 2000,2000 4000,2000 4000,4000 2000,4000";
  final retained = Earthworks.create(site, [], 1000, spec(shape, "retained")).unwrap();
  closeVolume(retained.wallLength, 32);
  closeVolume(retained.wallM2, 32);
  closeVolume(retained.wallM3, 6.4);
  closeVolume(retained.fillM3, 32);
  Expect.that(retained.wallVertices.exists(p -> p.x == 1900 && p.y == 1900));
  Expect.that(Earthworks.create(site, [], 1000, spec(shape, "retained", 2100)).isErr());
  final near = "0,0 6000,0 6000,6000 0,6000; 100,2000 100,4000 4000,4000 4000,2000";
  Expect.that(Earthworks.create(site, [], 1000, spec(near, "retained")).isErr());
  // A 3-4-5 triangle, clockwise. The mitres on the hypotenuse extend
  // 0.3 m at the acute X corner and 0.2 m at the Y corner.
  final triangle = Earthworks.create(site, [], -1000, spec("0,0 0,3000 4000,0", "retained")).unwrap();
  closeVolume(triangle.wallLength, 12);
  closeVolume(triangle.wallM2, 12);
  closeVolume(triangle.wallM3, 2.4);
  Expect.that(triangle.wallVertices.exists(p -> Math.abs(p.x - 4300) < 1e-6 && Math.abs(p.y + 100) < 1e-6));
  // Integrate (6+2t)^2 - (2-2t)^2 from t=0 to 1.
  final bank = Earthworks.create(site, [], 1000, spec(shape, "batter")).unwrap();
  closeVolume(bank.fillM3, 48);
  closeVolume(bank.platformM2, 32);
  closeVolume(bank.wallM3, 0);
  closeVolume(Earthworks.create(site, [], -1000, spec(shape, "batter")).unwrap().cutM3, 48);
  final diamond = "3000,0 5000,2000 3000,4000 1000,2000";
  final rotated = Earthworks.create(site, [], 1000, spec(diamond, "batter")).unwrap();
  closeVolume(rotated.fillM3, 8 + 4 * Math.sqrt(2) + 4 / 3);
}

@:test function gardenEdgeControls():Void {
  final plan = Plan.load(Embed.text("../../examples/garden-terrace.hxon")).unwrap();
  final walls = Authoring.foundationOption(plan, "e7", "platformEdge", Text("retained")).unwrap();
  final retained = walls.building.earthworks ?? throw Exception("Missing garden walls");
  closeVolume(retained.wallLength, 11 + 7.6 + 4.8 + Math.sqrt(1 + 1.7 * 1.7) + 5.2 + 9.3 + 7.6);
  closeVolume(retained.wallM3, retained.wallM2 * 0.2);
  final slopes = Authoring.foundationOption(walls, "e7", "platformEdge", Text("batter")).unwrap();
  final reopened = Plan.load(slopes.binding.document.source).unwrap();
  final bank = reopened.building.earthworks ?? throw Exception("Missing garden batter");
  closeVolume(bank.platformM2, retained.platformM2);
  closeVolume(bank.wallM2, 0);
  Expect.that(bank.cutM3 > retained.cutM3 && bank.fillM3 > retained.fillM3);
}

@:test function independentPlatformEdges():Void {
  final building = Plan.load(Embed.text("../../examples/raft-foundation.hxon")).unwrap();
  final imported = Survey.importText(building, "0 0 0\n10 0 0\n10 10 0\n0 10 0").unwrap();
  final site = imported.building.terrain ?? throw Exception("Missing terrain");
  function work(text:String, fallback:String):Earthworks {
    final spec = materia.terrain.Grading(true, 0, 0, 0, 0, 0, 0, fallback, 1, 200, 0, Survey.footprint(text).unwrap());
    return Earthworks.create(site, [], 1000, spec).unwrap();
  }
  final square = "0,0 6000,0 6000,6000 0,6000";
  final bed = "; 2000,2000:retained 4000,2000:retained 4000,4000:retained 2000,4000:retained";
  final garden = work(square + bed, "batter");
  closeVolume(garden.wallLength, 8);
  closeVolume(garden.wallM3, 1.6);
  closeVolume(garden.fillM3, 36 + 12 + 4 / 3 - 4);
  final touching =
    Survey.footprint(square + "; 100,2000:batter 100,4000:batter 2000,4000:batter 2000,2000:batter").unwrap();
  Expect.that(Earthworks.create(site, [], 1000,
    materia.terrain.Grading(true, 0, 0, 0, 0, 0, 0, "retained", 1, 200, 0, touching)).isErr());
  // Leave 50 mm beyond the inside wall face. A slope cannot escape through
  // the platform and disturb the outer retaining wall.
  final narrow = work(square + "; 150,2000:batter 150,4000:batter 2000,4000:batter 2000,2000:batter", "retained");
  closeVolume(narrow.wallLength, 24);
  closeVolume(narrow.wallM2, 24);
  final separate = work("0,0:retained 6000,0 6000,6000:batter 0,6000", "vertical");
  closeVolume(separate.wallLength, 6);
  closeVolume(separate.wallM2, 6);
  closeVolume(separate.fillM3, 36 + 3 + 4 / 3);
  Expect.that(separate.wallVertices.exists(p -> p.x == 0 && p.y == -100));
  Expect.that(!separate.wallVertices.exists(p -> p.x < 0 || p.x > 6000));
  Expect.that(Survey.footprint("0,0:oops 6000,0 6000,6000").isErr());
}

@:test function mixedTerraceEdits():Void {
  final plan = Plan.load(Embed.text("../../examples/mixed-terrace.hxon")).unwrap();
  function walls(p:Plan):Float return (p.building.earthworks ?? throw Exception("Missing terrace")).wallLength;
  closeVolume(walls(plan), 18.6);
  final bed = Survey.setPlatformEdge(plan, 8, "vertical", true).unwrap();
  closeVolume(walls(bed), 11);
  final none = Survey.setPlatformEdge(bed, 0, "").unwrap();
  closeVolume(walls(none), 0);
  final saved = Survey.setPlatformEdge(none, 0, "retained").unwrap();
  closeVolume(walls(Plan.load(saved.binding.document.source).unwrap()), 11);
  final shape = Survey.footprint(plan.binding.value.terrain[0].platformRings).unwrap()
    ?? throw Exception("No outline");
  final reversed = shape.rings[0].copy();
  reversed.reverse();
  final reordered = Survey.setPlatformRing(plan, 0, reversed).unwrap();
  closeVolume(walls(reordered), 18.6);
  closeVolume(walls(Survey.setPlatformRing(reordered, 1, []).unwrap()), 11);
  Expect.that(Survey.setPlatformEdge(plan, 0, "invalid").isErr());
  Expect.that(Survey.setPlatformEdge(plan, 99, "vertical").isErr());
}

@:test function multipleFormations():Void {
  final building = Plan.load(Embed.text("../../examples/raft-foundation.hxon")).unwrap();
  final imported = Survey.importText(building, "0 0 0\n10 0 0\n10 10 0\n0 10 0").unwrap();
  final site = imported.building.terrain ?? throw Exception("Missing terrain");
  function square(x:Float, edge:String):materia.terrain.Grading
    return materia.terrain.Grading(true, x, 1000, 2000, 2000, 0, 0, edge, 1, 200, 0);
  final main = square(1000, "retained");
  final drive = materia.terrain.Grading.Platform("drive", -500, square(4000, "retained"));
  final w = Earthworks.create(site, [], 1000, main, [drive]).unwrap();
  closeVolume(w.platformM2, 8);
  closeVolume(w.cutM3, 2);
  closeVolume(w.fillM3, 4);
  closeVolume(w.wallLength, 16);
  closeVolume(w.wallM2, 12);
  closeVolume(w.wallM3, 2.4);
  final dug = Earthworks.create(site, [Excavation(1000, 1000, 2000, 2000, -1000)], 1000, main, [drive]).unwrap();
  closeVolume(dug.fillM3, 3);
  closeVolume(dug.cutM3, 3);
  for (x in [2000, 3000]) {
    final other = materia.terrain.Grading.Platform("other", 0, square(x, "vertical"));
    Expect.that(Earthworks.create(site, [], 1000, main, [other]).isErr());
  }
  final tight = materia.terrain.Grading.Platform("tight", 0, square(3150, "retained"));
  Expect.that(Earthworks.create(site, [], 1000, main, [tight]).isErr());
  final bank = square(1000, "batter");
  final other = materia.terrain.Grading.Platform("other", 1000, square(4000, "batter"));
  final merged = Earthworks.create(site, [], 1000, bank, [other]).unwrap();
  // Integrate two (2+2t)^2 sections less their (2t-1)(2+2t)
  // overlap from t=0.5 to 1. Overlap volume is 11/12 cubic metres.
  closeVolume(merged.fillM3, 56 / 3 - 11 / 12);
  closeVolume(merged.cutM3, 0);
  final low = materia.terrain.Grading.Platform("low", -1000, square(4000, "batter"));
  Expect.that(Earthworks.create(site, [], 1000, bank, [low]).isErr());
  final reverse = Earthworks.create(site, [], 1000, other.spec,
    [materia.terrain.Grading.Platform("left", 1000, bank)]).unwrap();
  closeVolume(reverse.fillM3, merged.fillM3);
  final cut = Earthworks.create(site, [], -1000, bank, [low]).unwrap();
  closeVolume(cut.cutM3, merged.fillM3);
  closeVolume(cut.fillM3, 0);
  // A platform crossing the survey boundary contributes only its measured half.
  final partial = materia.terrain.Grading.Platform("partial", 500, square(8000, "vertical"));
  final cropped = Earthworks.create(site, [], 1000, main, [partial]).unwrap();
  closeVolume(cropped.areas.get("partial") ?? 0, 2);
  closeVolume(cropped.platformOutsideM2, 2);
  closeVolume(cropped.platformM2, 6);
  closeVolume(cropped.fillM3, 5);
}

@:test function terracePlatforms():Void {
  final plan = Plan.load(Embed.text("../../examples/hillside-terraces.hxon")).unwrap();
  function work(p:Plan):Earthworks return p.building.earthworks ?? throw Exception("Missing platforms");
  final earth = work(plan);
  Expect.equal(earth.platforms.length, 3);
  closeVolume(earth.areas.get("a80") ?? 0, 14.7);
  closeVolume(earth.areas.get("a81") ?? 0, 7.68);
  closeVolume(earth.platformM2, 57.04 + 14.7 + 7.68);
  final off = Authoring.foundationOption(plan, "e7", "gradeSite", Boolean(false)).unwrap();
  Expect.that(off.building.earthworks == null);
  final back = Authoring.foundationOption(off, "e7", "gradeSite", Boolean(true)).unwrap();
  closeVolume(work(back).cutM3, earth.cutM3);
  closeVolume(work(back).fillM3, earth.fillM3);
  final raised = Authoring.foundationOption(plan, "a80", "gradeLevel", Number(-1100, "length")).unwrap();
  final reopened = Plan.load(raised.binding.document.source).unwrap();
  Expect.that(work(reopened).fillM3 > earth.fillM3);
  closeVolume(work(reopened).platforms[1].level, -1100);
  final garden = earth.platforms[2].shape.rings[0];
  final reduced = Survey.remove(plan, "a81").unwrap();
  closeVolume(work(reduced).platformM2, 57.04 + 14.7);
  final restored = Survey.addPlatform(reduced, "Bed", 350, garden).unwrap();
  closeVolume(work(restored).platformM2, earth.platformM2);
  Expect.that(Survey.addPlatform(restored, "Duplicate", 400, garden).isErr());
  final edge = Survey.setPlatformEdge(restored, 0, "vertical", true, "a80").unwrap();
  Expect.that(work(edge).platforms[1].shape.treatments[0] == "vertical");
  Expect.that(work(edge).platforms[0].spec.edge == "retained");
}

function exposedArea(work:Earthworks):Float {
  final mesh = work.soil ?? throw Exception("Missing finished soil");
  var area = 0.0;
  for (f in mesh.faces) {
    final a = mesh.vertices[f.a];
    final b = mesh.vertices[f.b];
    final c = mesh.vertices[f.c];
    area += ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)) / 2e6;
  }
  return area;
}

@:test function stagedRaft():Void {
  final raft = dig(Embed.text("../../examples/raft-foundation.hxon"));
  final site = raft.building.terrain ?? throw Exception("Missing terrain");
  function work(p:Plan):Earthworks return p.building.earthworks ?? throw Exception("Missing stages");
  function report(p:Plan):materia.terrain.Earthworks.StageVolumes
    return work(p).stages ?? throw Exception("Missing stage volumes");
  closeVolume(report(raft).backfillM3, 0);
  final open = raft.setLength(site.id, "clearance", 300).unwrap();
  final digVolume = 9 * 6 * 0.15 + (9 * 6 - 6.6 * 3.6) * 0.3;
  final buried = 8.4 * 5.4 * 0.15 + (8.4 * 5.4 - 7.2 * 4.2) * 0.3;
  closeVolume(report(open).excavationM3, digVolume);
  closeVolume(report(open).foundationM3, buried);
  closeVolume(report(open).backfillM3, digVolume - buried);
  closeVolume(work(open).balanceM3(), buried);
  Expect.that(!work(open).finished);
  final restored = Authoring.foundationOption(open, site.id, "earthworkStage", Text("finished")).unwrap();
  final finalPlan = Plan.load(restored.binding.document.source).unwrap();
  final finalGrade = work(finalPlan);
  Expect.that(finalGrade.finished);
  closeVolume(finalGrade.cutM3, 0);
  closeVolume(finalGrade.low, -300);
  closeVolume(exposedArea(finalGrade), 12 * 9 - 8.4 * 5.4);
  closeVolume(finalGrade.high, -300);
  closeVolume(finalGrade.balanceM3(), work(open).balanceM3());
  closeVolume(report(finalPlan).backfillM3, report(open).backfillM3);
  final drawing = materia.bim.core.Orthographic(finalPlan.building, Cut(true, 2500));
  Expect.that(drawing.proposed.length > 0 && !drawing.proposed.exists(s -> s.z != -300 || s.endZ != -300));
  Expect.that(Authoring.foundationOption(open, site.id, "earthworkStage", Text("bad")).isErr());
  // Raising the final grade by 100 mm places fill both outside and inside the dig.
  final raised = Authoring.foundationOption(finalPlan, site.id, "gradeSite", Boolean(true)).unwrap();
  final s = report(raised);
  closeVolume(exposedArea(work(raised)), 12 * 9 - 8.4 * 5.4);
  final covered = Authoring.foundationOption(raised, site.id, "gradeLevel", Number(-150, "length")).unwrap();
  closeVolume(exposedArea(work(covered)), 12 * 9);
  closeVolume(s.formationFillM3, (12 * 9 - 9 * 6) * 0.1);
  closeVolume(s.foundationM3, buried + 8.4 * 5.4 * 0.1);
  closeVolume(s.backfillM3, digVolume + 9 * 6 * 0.1 - s.foundationM3);
  closeVolume(s.placedM3(), s.backfillM3 + s.formationFillM3);
  closeVolume(work(raised).balanceM3(), s.foundationM3 - 12 * 9 * 0.1);
  final strip = dig(Embed.text("../../examples/strip-foundations.hxon"));
  closeVolume(report(strip).backfillM3, 0);
  final pads = dig(Embed.text("../../examples/pad-footings.hxon"));
  // Central pedestal occupies only 500 x 500 mm for the upper 200 mm.
  closeVolume(report(pads).backfillM3, (1.6 * 1.2 - 0.5 * 0.5) * 0.2);
}

@:test function measuredBackfill():Void {
  final building = Plan.load(Embed.text("../../examples/raft-foundation.hxon")).unwrap();
  final imported = Survey.importText(building, "0 0 0\n10 0 2\n10 10 2\n0 10 0").unwrap();
  final site = imported.building.terrain ?? throw Exception("Missing terrain");
  // A 1 m deep footing crosses a 2 m rise. The measured half-height
  // average is 0.5 m. The extra metre west of the survey is excluded.
  final pit = Excavation(-2000, -2500, 9000, 7500, -500);
  final solid = materia.terrain.Earthworks.FoundationSolid(-2000, -2500, -500, 9000, 7500, 500);
  final restored = Earthworks.staged(site, [pit, pit], {grade: null}, [solid], "finished").unwrap();
  final s = restored.stages ?? throw Exception("Missing backfill");
  closeVolume(restored.outsideM2, 10);
  closeVolume(exposedArea(restored), 50);
  closeVolume(s.excavationM3, 56.25);
  closeVolume(s.foundationM3, 50);
  closeVolume(s.backfillM3, 6.25);
  closeVolume(s.extraCutM3(), 56.25);
  final flat = Survey.importText(building, "0 0 0\n10 0 0\n10 10 0\n0 10 0").unwrap();
  final grade = flat.building.terrain ?? throw Exception("Missing flat survey");
  final battered = materia.terrain.Grading(false, 0, 0, 0, 0, 0, 0, "vertical", 0, 0, 1);
  final cut = Excavation(3000, 1500, 5000, 3500, -1000);
  final base = materia.terrain.Earthworks.FoundationSolid(3000, 1500, -1000, 5000, 3500, 0);
  final work = Earthworks.staged(grade, [cut], {grade: null, settings: battered}, [base], "excavation").unwrap();
  closeVolume(work.stages?.backfillM3 ?? -1, 28 / 3 - 4);
}

@:test function stagedTerraces():Void {
  final plan = Plan.load(Embed.text("../../examples/hillside-terraces.hxon")).unwrap();
  final open = Authoring.foundationOption(plan, "e7", "excavate", Boolean(true)).unwrap();
  final restored = Authoring.foundationOption(open, "e7", "earthworkStage", Text("finished")).unwrap();
  final result = restored.building.earthworks ?? throw Exception("Missing grade");
  final stage = result.stages ?? throw Exception("Missing stage volumes");
  final original = plan.building.earthworks ?? throw Exception("Missing original");
  closeVolume(result.cutM3, original.cutM3);
  closeVolume(result.fillM3, original.fillM3);
  closeVolume(result.wallM3, original.wallM3);
  closeVolume(result.balanceM3(), original.balanceM3() + stage.foundationM3);
  Expect.that(stage.backfillM3 > 0 && stage.extraCutM3() > 0);
}

@:test function polygonExcavation():Void {
  final source = Embed.text("../../examples/polygon-excavation.hxon");
  final plan = Plan.load(source).unwrap();
  function work(p:Plan):Earthworks return p.building.earthworks ?? throw Exception("Missing trench");
  function stages(p:Plan):materia.terrain.Earthworks.StageVolumes
    return work(p).stages ?? throw Exception("Missing stages");
  // Perimeter plus the length of the diagonal between the inside faces of both tees.
  function area(width:Float):Float return width * (24 + Math.sqrt(26) * (1 + (5 - width) / 5));
  final open = work(plan);
  final volumes = stages(plan);
  closeVolume(open.outsideM2, 0);
  closeVolume(open.excavationAreaM2, area(1.2));
  closeVolume(volumes.excavationM3, area(1.2) * 0.2);
  closeVolume(volumes.foundationM3, area(0.6) * 0.2);
  closeVolume(volumes.backfillM3, (area(1.2) - area(0.6)) * 0.2);
  closeVolume(open.balanceM3(), volumes.foundationM3);
  Expect.that(open.edges.length > 0);
  final cut = open.section(true, 2500);
  Expect.that(cut.exists(s -> s.a.z == -500 && s.b.z == -500 && Math.min(s.a.x, s.b.x) <= 4500
    && Math.max(s.a.x, s.b.x) >= 4500));
  final tight = plan.setLength("e7", "clearance", 0).unwrap();
  closeVolume(stages(tight).backfillM3, 0);
  closeVolume(work(tight).cutM3, volumes.foundationM3);
  final finished = Authoring.foundationOption(plan, "e7", "earthworkStage", Text("finished")).unwrap();
  final saved = Plan.load(finished.binding.document.source).unwrap();
  closeVolume(stages(saved).backfillM3, volumes.backfillM3);
  closeVolume(exposedArea(work(saved)), 14 * 9 - area(0.6));
  closeVolume(work(saved).excavationAreaM2, area(1.2));
  closeVolume(work(saved).cutM3, 0);
  final moved = plan.movePolygonCorner("b2", 5500, 0).unwrap();
  Expect.that(Math.abs(work(moved).cutM3 - open.cutM3) > 0.001);
  Expect.that(plan.setLength("e7", "clearance", 5000).isErr());
  final bank = Plan.load(source.replace("excavate = true", "excavate = true pitBatter = 1")).unwrap();
  Expect.that(stages(bank).excavationM3 > volumes.excavationM3);
  closeVolume(work(bank).excavationAreaM2, area(1.2));
  closeVolume(stages(bank).foundationM3, volumes.foundationM3);
}

@:test function polygonExcavationSurvey():Void {
  final source = Embed.text("../../examples/polygon-excavation.hxon");
  function work(text:String):Earthworks
    return Plan.load(text).unwrap().building.earthworks ?? throw Exception("Missing trench");
  function slopes(west:Int, east:Int):materia.terrain.Earthworks.StageVolumes {
    final s = source.replace("easting = -2m northing = -2m elevation = -300mm",
      'easting = -2m northing = -2m elevation = ${west}mm')
      .replace("easting = -2m northing = 7m elevation = -300mm", 'easting = -2m northing = 7m elevation = ${west}mm')
      .replace("easting = 12m northing = -2m elevation = -300mm", 'easting = 12m northing = -2m elevation = ${east}mm')
      .replace("easting = 12m northing = 7m elevation = -300mm", 'easting = 12m northing = 7m elevation = ${east}mm');
    return work(s).stages ?? throw Exception("Missing sloping quantities");
  }
  // Opposite slopes average to the flat survey at every point.
  final a = slopes(-370, -230);
  final b = slopes(-230, -370);
  final flat = work(source).stages ?? throw Exception("Missing quantities");
  closeVolume(a.excavationM3 + b.excavationM3, 2 * flat.excavationM3);
  closeVolume(a.foundationM3 + b.foundationM3, 2 * flat.foundationM3);
  closeVolume(a.backfillM3 + b.backfillM3, 2 * flat.backfillM3);
  final partial = work(source.replace("easting = -2m", "easting = 0m"));
  // The cut loses the outer half of the 5 m west run and its two mitres.
  closeVolume(partial.outsideM2, 0.6 * 6.2);
  closeVolume(partial.excavationAreaM2, flat.excavationM3 / 0.2 - partial.outsideM2);
  closeVolume(partial.cutM3, flat.excavationM3 - 0.6 * 6.2 * 0.2);
  closeVolume(partial.stages?.foundationM3 ?? -1, flat.foundationM3 - 0.3 * 5.6 * 0.2);
}

@:test function polygonTrenchBatter():Void {
  final base = Authoring.template("Empty").unwrap();
  final room = Authoring.polygonRoom(base, "10",
    [{x: 0, y: 0}, {x: 6000, y: 0}, {x: 6000, y: 4000}, {x: 0, y: 4000}]).unwrap();
  final plan = Survey.flat(Authoring.foundationOption(room, "10", "stripWidth",
    Number(600, "length")).unwrap()).unwrap();
  final id = plan.building.terrain?.id ?? throw Exception("Missing survey");
  final open = Authoring.foundationOption(plan, id, "excavate", Boolean(true)).unwrap();
  final bank = Authoring.foundationOption(open, id, "pitBatter", Number(1, "")).unwrap();
  final work = bank.building.earthworks ?? throw Exception("Missing trench");
  final depth = (-300 - work.low) / 1000;
  // At 1:1 each side grows by the height above the trench bottom.
  // Mean width for 300 mm clearance is 1.2 m plus the cut depth.
  closeVolume(work.cutM3, 20 * depth * (1.2 + depth));
}

@:test function retainingBases():Void {
  final building = Plan.load(Embed.text("../../examples/raft-foundation.hxon")).unwrap();
  final imported = Survey.importText(building, "0 0 0\n10 0 0\n10 10 0\n0 10 0").unwrap();
  final site = imported.building.terrain ?? throw Exception("Missing terrain");
  function spec(depth:Float, toe:Float, heel:Float):materia.terrain.Grading
    return materia.terrain.Grading(true, 3000, 1500, 4000, 4000, 0, 0, "retained", 1, 200, 0, null,
      materia.terrain.Grading.WallBaseSpec(depth, toe, heel));
  final g = spec(250, 300, 500);
  for (grade in [1000, -1000]) {
    for (stage in ["finished", "excavation"]) {
      final work = Earthworks.staged(site, [], {grade: grade, settings: g, additional: []}, [], stage).unwrap();
      final outer = grade > 0 ? 4.8 : 5.2;
      final inner = grade > 0 ? 2.8 : 3.2;
      final area = outer * outer - inner * inner;
      final below = grade > 0 ? -250 : -1250;
      closeVolume(work.wallBaseM3, area * 0.25);
      closeVolume(work.wallM3, 3.2);
      closeVolume(work.excavationAreaM2, area);
      final highSide = grade > 0 ? 16 - inner * inner : outer * outer - 16;
      closeVolume(work.wallBaseCutM3, area * 0.25 + highSide);
      final stages = work.stages ?? throw Exception("Missing base excavation");
      closeVolume(stages.foundationM3, area * 0.25);
      closeVolume(stages.backfillM3, highSide);
      Expect.that(work.wallSection(true, 2500).exists(s -> s.a.z == below && s.b.z == below));
    }
  }
  // A deeper pit under one metre of base already removes the toe and heel.
  final pit = Excavation(2600, 2500, 3600, 3500, -500);
  final shared = Earthworks.staged(site, [pit], {grade: 1000, settings: g, additional: []}, [], "finished").unwrap();
  closeVolume(shared.wallBaseCutM3, 3.8 + 16 - 2.8 * 2.8 - 0.85);
  closeVolume(shared.stages?.foundationM3 ?? 0, 3.8);
  final shape = Survey.footprint("3000,1500:retained 7000,1500 7000,5500 3000,5500").unwrap();
  final single = materia.terrain.Grading(true, 0, 0, 0, 0, 0, 0, "vertical", 1, 200, 0, shape, g.base);
  final strip = Earthworks.staged(site, [], {grade: 1000, settings: single, additional: []}, [], "excavation").unwrap();
  closeVolume(strip.wallBaseM3, 1);
  closeVolume(strip.wallBaseCutM3, 3.4);
  Expect.that(spec(0, 0, 0).validate().isErr());
  Expect.that(spec(250, -10, 0).validate().isErr());
  Expect.that(spec(250, 0, 2000).validate().isErr());
}

@:test function retainingBaseSection():Void {
  final plan = Plan.load(Embed.text("../../examples/retaining-base.hxon")).unwrap();
  final cut = materia.bim.core.Orthographic(plan.building, Cut(true, 2500));
  final walls = cut.faces.filter(f -> f.id == "e7:derived:retaining");
  Expect.equal(walls.length, 2);
  closeVolume(walls[0].right - walls[0].left, 1050);
  Expect.equal(cut.pick(-1500, -1300) ?? "", "e7:derived:retaining");
  final off = Authoring.foundationOption(plan, "e7", "wallBase", Boolean(false)).unwrap();
  final work = off.building.earthworks ?? throw Exception("Missing terrace");
  closeVolume(work.wallBaseM3, 0);
  Expect.that(work.stages == null);
}

@:test function terrainComparison():Void {
  final building = Plan.load(Embed.text("../../examples/raft-foundation.hxon")).unwrap();
  final imported = Survey.importText(building, "0 0 0\n10 0 2\n10 10 2\n0 10 0").unwrap();
  final site = imported.building.terrain ?? throw Exception("Missing survey");
  final work = Earthworks.create(site, [], 0).unwrap();
  // Two equal wedges. The plan changes colour at the centre, where both
  // section profiles meet. Integrate their slices independently of cutM3.
  for (cut in [true, false]) {
    var area = 0.0;
    var section = 0.0;
    for (zone in (cut ? work.cutZones : work.fillZones)) {
      area += zone.area() / 1e6;
      for (v in zone.poly) Expect.that(cut ? v.z >= 0 : v.z <= 0);
      final quad = zone.section(true, 2500);
      if (quad.length == 0) continue;
      for (v in quad) Expect.that(cut ? v.z >= 0 : v.z <= 0);
      section += Math.abs(quad[0].x - quad[1].x) * ((quad[3].z - quad[0].z) + (quad[2].z - quad[1].z)) / 2e6;
    }
    closeVolume(area, 50);
    closeVolume(section, 2.5);
    closeVolume(section * 10, cut ? work.cutM3 : work.fillM3);
  }
  final flat = Plan.load(Embed.text("../../examples/land-surfaces.hxon")).unwrap();
  final ground = flat.building.terrain ?? throw Exception("Missing ground");
  final unchanged = Earthworks.create(ground, [], -200).unwrap();
  Expect.that(unchanged.cutZones.length == 0 && unchanged.fillZones.length == 0);
  final fill = Earthworks.create(ground, [], 800).unwrap();
  var area = 0.0;
  for (zone in fill.fillZones) area += zone.area() / 1e6;
  closeVolume(area, 96);
  final pit = Excavation(0, 0, 1000, 1000, -1200);
  for (stage in ["excavation", "finished"]) {
    final staged = Earthworks.staged(ground, [pit], {grade: -200}, [], stage).unwrap();
    closeVolume(staged.cutM3, stage == "finished" ? 0 : 1);
    Expect.that((staged.cutZones.length == 0) == (stage == "finished"));
    closeVolume(staged.stages?.excavationM3 ?? 0, 1);
  }
}
