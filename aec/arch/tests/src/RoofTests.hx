import materia.arch.Plan;
import materia.arch.RoofEdit;
import materia.bim.core.Orthographic;
import std.test.Expect;

function studio():Plan return Plan.load(Embed.text("../../examples/roof.hxon")).unwrap();

@:test function roofProjection():Void {
  final plan = studio();
  final model = plan.building;
  final roof = model.roofs[0];
  Expect.equal(roof.west, -500.0);
  Expect.equal(roof.east, 8500.0);
  Expect.equal(roof.peak(), 4240.0);
  final cut = Orthographic(model, Cut(false, 4000));
  Expect.equal(cut.pick(2500, 4100) ?? "", "c1");
  Expect.that(cut.pick(2500, 3500) == null);
  Expect.equal(cut.pick(-300, 2950) ?? "", "c1");
  Expect.equal(Orthographic(model, Cut(true, 2500)).pick(3000, 4100) ?? "", "c1");
  Expect.that(Orthographic(model, Cut(true, 500)).pick(3000, 4100) == null);
  Expect.equal(Orthographic(model, Exterior(West)).pick(-2500, 4100) ?? "", "c1");
  Expect.equal(Orthographic(model, Exterior(East)).pick(2500, 4100) ?? "", "c1");
  final page = materia.arch.Sheets.compose(plan, "f1").unwrap();
  Expect.that(materia.drawing.SheetSvg.render(page).unwrap().contains("<polygon"));
}

/** Choosing a form gives a pitch which that form accepts, and keeps the rest of the roof. */
@:test function roofForm():Void {
  final gable = studio();
  final flat = RoofEdit.setForm(gable, "c1", "flat").unwrap();
  Expect.equal(flat.building.roofs[0].spec.pitch, 0);
  final mono = RoofEdit.setForm(flat, "c1", "mono").unwrap();
  Expect.equal(mono.building.roofs[0].spec.pitch, 30);
  final falling = RoofEdit.save(mono, "10", "mono", "y", -25, 200, 400).unwrap();
  final hip = RoofEdit.setForm(falling, "c1", "hip").unwrap().building.roofs[0].spec;
  Expect.equal(hip.pitch, 25);
  Expect.equal(hip.ridge, "y");
  Expect.equal(hip.overhang, 400);
  Expect.that(RoofEdit.setForm(gable, "10", "flat").isErr());
}

@:test function roofLifecycle():Void {
  final plan = studio();
  final wider = Plan.load(plan.binding.document.source.replace("width = 8m", "width = 9m")).unwrap();
  Expect.equal(wider.building.roofs[0].east, 9500.0);
  final flat = RoofEdit.save(plan, "10", "flat", "x", 0, 150, 0).unwrap();
  Expect.equal(flat.building.roofs[0].peak(), 3150.0);
  final mono = RoofEdit.save(flat, "10", "mono", "y", -25, 200, 400).unwrap();
  final roof = mono.building.roofs[0];
  Expect.equal(roof.spec.id, "c1");
  Expect.that(roof.underside(roof.west) > roof.underside(roof.east));
  final bare = RoofEdit.remove(mono, "c1").unwrap();
  Expect.equal(bare.building.roofs.length, 0);
  final added = RoofEdit.save(bare, "10", "gable", "y", 25, 200, 400).unwrap();
  Expect.equal(Plan.load(added.binding.document.source).unwrap().building.roofs.length, 1);
  Expect.that(RoofEdit.save(plan, "10", "gable", "x", -25, 200, 400).isErr());
  Expect.that(RoofEdit.save(plan, "10", "flat", "x", 25, 200, 400).isErr());
  final driven = Plan.load(plan.binding.document.source.replace("pitch = 40", "pitch = 20 + 20")).unwrap();
  Expect.that(RoofEdit.save(driven, "10", "flat", "x", 0, 200, 400).isErr());
}

@:test function hipTopologyAndSections():Void {
  final plan = RoofEdit.save(studio(), "10", "hip", "y", 40, 200, 400).unwrap();
  final roof = plan.building.roofs[0];
  final surface = roof.surface;
  Expect.that(roof.alongX());
  Expect.equal(roof.peak(), 4240.0);
  Expect.equal(surface.faces.length, 4);
  Expect.equal(surface.vertices.length, 6);
  Expect.equal(surface.edges.count(e -> e.kind == Hip), 4);
  Expect.equal(surface.edges.count(e -> e.kind == Ridge), 1);
  Expect.equal(surface.edges.count(e -> e.kind == Perimeter), 4);
  final long = surface.section(true, 2500);
  Expect.equal(long.length, 4);
  Expect.equal(long[1].u, 2500.0);
  Expect.equal(long[2].u, 5500.0);
  final short = surface.section(false, 4000);
  Expect.equal(short.length, 3);
  final offset = Orthographic(plan.building, Cut(false, 500));
  Expect.equal(offset.pick(2500, 3300) ?? "", "c1");
  Expect.that(offset.pick(2500, 4100) == null);
  final front = Orthographic(plan.building, Exterior(South));
  Expect.equal(front.pick(4000, 3500) ?? "", "c1");
  Expect.that(front.pick(0, 3900) == null);
  Expect.equal(Orthographic(plan.building, Exterior(North)).pick(-4000, 4100) ?? "", "c1");
  Expect.that(RoofEdit.save(plan, "10", "hip", "x", 0, 200, 400).isErr());
  Expect.that(RoofEdit.save(plan, "10", "hip", "x", -30, 200, 400).isErr());
}

@:test function hipReorientation():Void {
  final plan = RoofEdit.save(studio(), "10", "hip", "x", 40, 200, 400).unwrap();
  final source = plan.binding.document.source;
  final square = Plan.load(source.replace("depth = 5m", "depth = 8m")).unwrap().building.roofs[0];
  Expect.equal(square.surface.vertices.length, 5);
  Expect.equal(square.surface.edges.length, 8);
  Expect.that(!square.surface.edges.exists(e -> e.kind == Ridge));
  Expect.equal(square.surface.section(true, 4000).length, 3);
  final tall = Plan.load(source.replace("depth = 5m", "depth = 10m")).unwrap().building.roofs[0];
  Expect.that(!tall.alongX());
  Expect.equal(tall.surface.section(false, 4000).length, 4);
  Expect.equal(tall.peak(), 4840.0);
}

@:test function roofWallAttachment():Void {
  final plan = studio();
  final level = plan.levels[0];
  final roof = plan.building.roofs[0];
  Expect.equal(roof.perimeters[0].signedArea, 40000000.0);
  final east = level.walls.find(w -> w.face == "east");
  if (east == null) throw Exception("Missing east wall");
  final side = Orthographic(plan.building, Exterior(East));
  Expect.equal(side.faces.count(f -> f.id == east.id), 1);
  Expect.equal(side.pick(2500, 3500) ?? "", east.id);
  Expect.equal(side.pick(2500, 4100) ?? "", "c1");
  final end = Orthographic(plan.building, Cut(false, 8000));
  Expect.equal(end.pick(2500, 4039) ?? "", east.id);
  Expect.equal(end.pick(2500, 4041) ?? "", "c1");
  final transverse = Orthographic(plan.building, Cut(true, 2500));
  Expect.equal(transverse.pick(8050, 3700) ?? "", east.id);
  Expect.that(transverse.pick(7800, 3700) == null);
  final flat = RoofEdit.save(plan, "10", "flat", "x", 0, 200, 400).unwrap();
  Expect.that(!flat.building.roofs[0].heads.keys().hasNext());
  final house = Plan.load(Embed.text("../../examples/house.hxon")).unwrap();
  final upper = RoofEdit.save(house, "20", "gable", "x", 25, 200, 400).unwrap();
  final heads = upper.building.roofs[0].heads;
  for (w in upper.levels[1].walls) Expect.equal(heads.exists(w.id), w.neighbor == "" && !w.independent());
  for (w in upper.levels[0].walls) Expect.that(!heads.exists(w.id));
}

@:test function valleyRoof():Void {
  final plan = Plan.load(Embed.text("../../examples/valley.hxon")).unwrap();
  final roof = plan.building.roofs[0];
  Expect.equal(roof.volume(), 65000000.0 * 200);
  Expect.equal(roof.peak(), 4040.0);
  Expect.that(roof.surface.edges.exists(edge -> edge.kind == Valley));
}

@:test function valleyCuts():Void {
  final plan = Plan.load(Embed.text("../../examples/valley.hxon")).unwrap();
  final roof = plan.building.roofs[0];
  final east = Orthographic(plan.building, Cut(false, 6000));
  Expect.equal(east.pick(2000, 3900) ?? "", "c1");
  Expect.that(east.pick(6000, 3900) == null);
  final fold = Orthographic(plan.building, Cut(false, 3000));
  Expect.equal(fold.pick(3000, 3500) ?? "", "c1");
  Expect.that(fold.pick(3000, 3900) == null);
  final changed = Plan.load(plan.binding.document.source.replace("y = 4m\n      width = 4m",
    "y = 4m\n      width = 3m")).unwrap();
  final revised = changed.building.roofs[0];
  Expect.equal(roof.east, revised.east);
  Expect.that(roof.shapeKey() != revised.shapeKey());
}

@:test function courtyardRoof():Void {
  final plan =
    Plan.load('Building "Ring" #1 {
    level "Ground" #2 {
      elevation=0m height=3m
      space "S" #a { use="lab" width=8m depth=2m }
      space "N" #b { use="lab" y=6m width=8m depth=2m }
      space "W" #c { use="lab" y=2m width=2m depth=4m }
      space "E" #d { use="lab" x=6m y=2m width=2m depth=4m }
    }
  }')
    .unwrap();
  for (form in ["hip", "gable", "flat", "mono"]) {
    final built = RoofEdit.save(plan, "2", form, "x", form == "flat" ? 0 : 30, 200, 500).unwrap().building;
    final roof = built.roofs[0];
    Expect.equal(roof.volume(), 72000000.0 * 200);
    if (form == "flat") {
      final flat = RoofEdit.save(plan, "2", "flat", "x", 0, 200, 500).unwrap();
      final ring = materia.arch.Authoring.roofTrim(flat, roof.spec.id, "parapet",
        Boolean(true)).unwrap().building.roofs[0];
      Expect.equal(ring.trim[0].panels.faces.length, 8);
      Expect.equal(ring.trim[0].volume(), (9000.0 * 9000 - 8700.0 * 8700 + 3300.0 * 3300 - 3000.0 * 3000) * 600);
    }
    Expect.equal(roof.surface.sections(true, 4000).length, 2);
    final cut = Orthographic(built, Cut(true, 4000));
    Expect.equal(cut.faces.count(f -> f.id == roof.spec.id), 2);
    Expect.that(!cut.faces.exists(f -> f.id == roof.spec.id && f.contains(4000, 3300)));
    if (form == "hip") {
      Expect.equal(roof.peak(), 3500.0);
      Expect.equal(roof.surface.edges.count(e -> e.kind == Valley), 4);
    }
  }
  final closed = RoofEdit.save(plan, "2", "hip", "x", 30, 200, 2000).unwrap().building.roofs[0];
  Expect.equal(closed.volume(), 144000000.0 * 200);
}

@:test function detachedRoofs():Void {
  final plan =
    Plan.load('Building "Site" #1 {
    level "Ground" #2 {
      elevation=0m height=3m
      space "A" #a { use="lab" x=-4m width=4m depth=4m }
      space "B" #b { use="lab" x=3m width=2m depth=3m }
    }
  }')
    .unwrap();
  final built = RoofEdit.save(plan, "2", "hip", "x", 40, 200, 0).unwrap().building;
  final roof = built.roofs[0];
  Expect.equal(roof.volume(), 22000000.0 * 200);
  final cut = Orthographic(built, Cut(true, 1500));
  Expect.equal(cut.faces.count(f -> f.id == roof.spec.id), 2);
  Expect.that(cut.pick(1500, 3300) == null);
  Expect.equal(cut.pick(4000, 3500) ?? "", roof.spec.id);
  Expect.equal(cut.pick(-2000, 3700) ?? "", roof.spec.id);
}

@:test function mixedEnds():Void {
  final plan = RoofEdit.save(studio(), "10", "hip", "x", 40, 200, 400).unwrap();
  final roof = plan.building.roofs[0];
  Expect.equal(roof.ends.length, 4);
  final east = roof.ends.find(e -> e.face == "east");
  if (east == null) throw Exception("Missing east end");
  final mixed = RoofEdit.toggleEnd(plan, "c1", east).unwrap();
  final shaped = mixed.building.roofs[0];
  Expect.that(shaped.ends.exists(e -> e.face == "east" && e.gableId != null));
  Expect.that(RoofEdit.toggleEnd(mixed, "c1", east).isErr());
  Expect.equal(Orthographic(mixed.building, Cut(false, 8000)).pick(2500, 4100) ?? "", "c1");
  Expect.that(Orthographic(mixed.building, Cut(false, 0)).pick(2500, 4100) == null);
  Expect.that(Orthographic(mixed.building, Exterior(East)).pick(2500, 3500) != "c1");
  Expect.equal(Orthographic(mixed.building, Exterior(West)).pick(-2500, 3500) ?? "", "c1");
  final reopened = Plan.load(mixed.binding.document.source.replace("width = 8m", "width = 9m")).unwrap();
  final moved = reopened.building.roofs[0].ends.find(e -> e.face == "east");
  if (moved == null) throw Exception("Lost end");
  Expect.equal(moved.at, 9500.0);
  final restored = RoofEdit.toggleEnd(reopened, "c1", moved).unwrap();
  Expect.that(!restored.building.roofs[0].ends.exists(e -> e.gableId != null));
}

@:test function endCombinations():Void {
  function toggle(plan:Plan, side:String):Result<Plan, String> {
    final roof = plan.building.roofs[0];
    final end = roof.ends.find(e -> e.face == side);
    if (end == null) return Err("Missing " + side);
    return RoofEdit.toggleEnd(plan, roof.spec.id, end);
  }
  final plain = RoofEdit.save(studio(), "10", "hip", "x", 40, 200, 400).unwrap();
  final start = Plan.load(plain.binding.document.source.replace("pitch = 40", "pitch = 20 + 20")).unwrap();
  final gable = toggle(toggle(start, "west").unwrap(), "east").unwrap();
  Expect.that(gable.binding.document.source.contains("pitch = 20 + 20"));
  final shaped = gable.building.roofs[0];
  Expect.equal(shaped.peak(), 4240.0);
  Expect.equal(shaped.volume(), 9000.0 * 6000 * 200);
  final mono = toggle(gable, "north").unwrap();
  Expect.equal(mono.building.roofs[0].peak(), 5440.0);
  Expect.that(toggle(mono, "south").isErr());
  Expect.equal(mono.building.roofs[0].ends.count(e -> e.gableId != null), 3);
  final wings = Plan.load(Embed.text("../../examples/valley.hxon")).unwrap();
  Expect.equal(wings.building.roofs[0].ends.length, 4);
  final mixed = toggle(wings, "north").unwrap();
  final roof = mixed.building.roofs[0];
  Expect.equal(roof.volume(), 65000000.0 * 200);
  Expect.that(roof.surface.edges.exists(edge -> edge.kind == Valley));
  Expect.equal(Orthographic(mixed.building, Cut(true, 8000)).pick(2000, 3900) ?? "", "c1");
  Expect.that(Plan.load(mixed.binding.document.source.replace('face = "north"', 'face = "unknown"')).isErr());
}

@:test function asymmetricPitch():Void {
  final plan = RoofEdit.save(studio(), "10", "hip", "x", 40, 200, 400).unwrap();
  function south(p:Plan):materia.bim.core.RoofEnd {
    final end = p.building.roofs[0].ends.find(e -> e.face == "south");
    if (end == null) throw Exception("Missing south edge");
    return end;
  }
  Expect.that(RoofEdit.setPitch(plan, "c1", south(plan), 0).isErr());
  final mixed = RoofEdit.setPitch(plan, "c1", south(plan), 80).unwrap();
  final roof = mixed.building.roofs[0];
  // 6000 mm at 80% and 40% splits into runs of 2000 and 4000.
  Expect.equal(roof.peak(), 4640.0);
  Expect.that(roof.surface.vertices.exists(v -> v.y == 1500 && v.z == 4440));
  Expect.equal(Orthographic(mixed.building, Cut(false, 4000)).pick(1500, 4500) ?? "", "c1");
  Expect.that(RoofEdit.setPitch(mixed, "c1", south(plan), 60).isErr());
  final resized = Plan.load(mixed.binding.document.source.replace("depth = 5m", "depth = 6m")).unwrap();
  Expect.equal(south(resized).slope?.pitch ?? 0, 80);
  final shallow = RoofEdit.setPitch(mixed, "c1", south(mixed), 20).unwrap();
  Expect.equal(shallow.building.roofs[0].low, 2920.0);
  final gable = RoofEdit.toggleEnd(shallow, "c1", south(shallow)).unwrap();
  Expect.equal(gable.building.roofs[0].low, 2840.0);
  Expect.that(RoofEdit.setPitch(gable, "c1", south(gable), 60).isErr());
  final restored = RoofEdit.toggleEnd(gable, "c1", south(gable)).unwrap();
  Expect.equal(south(restored).slope?.pitch ?? 0, 20);
  final inherited = RoofEdit.setPitch(restored, "c1", south(restored), null).unwrap();
  Expect.equal(inherited.building.roofs[0].peak(), plan.building.roofs[0].peak());
  Expect.that(south(inherited).slope == null);
  final formula = Plan.load(mixed.binding.document.source.replace("pitch = 80", "pitch = 40 + 40")).unwrap();
  Expect.that(RoofEdit.setPitch(formula, "c1", south(formula), 60).isErr());
}

@:test function asymmetricWings():Void {
  final plan = Plan.load(Embed.text("../../examples/valley.hxon")).unwrap();
  final north = plan.building.roofs[0].ends.find(e -> e.face == "north");
  if (north == null) throw Exception("Missing north end");
  final mixed = RoofEdit.setPitch(plan, "c1", north, 53).unwrap();
  final roof = mixed.building.roofs[0];
  Expect.that(Math.abs(roof.volume() - plan.building.roofs[0].volume()) < 0.01);
  Expect.that(roof.surface.edges.exists(e -> e.kind == Valley));
}

@:test function inheritedPitchExpression():Void {
  final plan = RoofEdit.save(studio(), "10", "hip", "x", 40, 200, 400).unwrap();
  final source = plan.binding.document.source.replace("pitch = 40", "pitch = 20 + 20");
  final computed = Plan.load(source).unwrap();
  for (end in computed.building.roofs[0].ends) {
    Expect.that(!RoofEdit.pitchEditable(computed, "c1", end));
    Expect.that(RoofEdit.setPitch(computed, "c1", end, 60).isErr());
  }
  Expect.equal(computed.binding.document.source, source);
}

function roofEdge(p:Plan, face:String):materia.bim.core.RoofEnd {
  final edge = p.building.roofs[0].ends.find(e -> e.face == face);
  if (edge == null) throw Exception("Missing edge " + face);
  return edge;
}

@:test function edgeOverhangs():Void {
  final p = RoofEdit.save(studio(), "10", "hip", "x", 40, 200, 400).unwrap();
  final east = roofEdge(p, "east");
  Expect.that(RoofEdit.setOverhang(p, "c1", east, -1).isErr());
  final extended = RoofEdit.setOverhang(p, "c1", east, 900).unwrap();
  final r = extended.building.roofs[0];
  Expect.equal(r.east, 9000.0);
  Expect.equal(r.west, -500.0);
  Expect.equal(r.south, -500.0);
  Expect.equal(r.north, 5500.0);
  Expect.equal(r.volume(), 9500.0 * 6000 * 200);
  Expect.equal(roofEdge(extended, "south").end, 9000.0);
  Expect.that(RoofEdit.setOverhang(extended, "c1", east, 300).isErr());
  final resized = Plan.load(extended.binding.document.source.replace("width = 8m", "width = 9m")).unwrap();
  Expect.equal(roofEdge(resized, "east").at, 10000.0);
  final custom = RoofEdit.setPitch(extended, "c1", roofEdge(extended, "east"), 55).unwrap();
  final flush = RoofEdit.setOverhang(custom, "c1", roofEdge(custom, "east"), 0).unwrap();
  Expect.equal(flush.building.roofs[0].low, 3000.0);
  Expect.equal(roofEdge(flush, "east").at, 8100.0);
  final gable = RoofEdit.toggleEnd(flush, "c1", roofEdge(flush, "east")).unwrap();
  final projected = RoofEdit.setOverhang(gable, "c1", roofEdge(gable, "east"), 700).unwrap();
  Expect.equal(roofEdge(projected, "east").at, 8800.0);
  final reset = RoofEdit.setOverhang(projected, "c1", roofEdge(projected, "east"), null).unwrap();
  final edge = roofEdge(reset, "east");
  Expect.equal(edge.at, 8500.0);
  Expect.that(edge.eave == null && edge.gableId != null && edge.slope?.pitch == 55);
  final formula = Plan.load(extended.binding.document.source.replace("900mm", "500mm + 400mm")).unwrap();
  Expect.that(RoofEdit.setOverhang(formula, "c1", roofEdge(formula, "east"), 750).isErr());
  final inherited = Plan.load(p.binding.document.source.replace("400mm", "200mm + 200mm")).unwrap();
  Expect.that(!RoofEdit.overhangEditable(inherited, "c1", roofEdge(inherited, "east")));
}

@:test function wingOverhangs():Void {
  final p = Plan.load(Embed.text("../../examples/valley.hxon")).unwrap();
  final larger = RoofEdit.setOverhang(p, "c1", roofEdge(p, "north"), 900).unwrap();
  final mixed = RoofEdit.setOverhang(larger, "c1", roofEdge(larger, "east"), 200).unwrap();
  final roof = mixed.building.roofs[0];
  Expect.equal(roof.north, 9000.0);
  Expect.equal(roof.east, 8300.0);
  Expect.equal(roof.volume() - p.building.roofs[0].volume(), 300.0 * 5000 * 200);
  Expect.that(roof.surface.edges.exists(e -> e.kind == Valley));
  Expect.that(Plan.load(larger.binding.document.source.replace('face = "north" overhang',
    'face = "bad" overhang')).isErr());
}

@:test function overhangAcrossForms():Void {
  final p = studio();
  final extended = RoofEdit.setOverhang(p, "c1", roofEdge(p, "east"), 800).unwrap();
  for (form in ["gable", "mono", "flat", "hip"]) {
    final next = RoofEdit.save(extended, "10", form, "x", form == "flat" ? 0 : 40, 200, 400).unwrap();
    final roof = next.building.roofs[0];
    final east = roofEdge(next, "east");
    Expect.equal(roof.east, 8900.0);
    Expect.equal(roofEdge(next, "north").at, 5500.0);
    Expect.equal(roof.volume(), 9400.0 * 6000 * 200);
    if (form == "gable") Expect.equal(roof.endHeight(east), roof.peak());
    if (form != "hip") {
      Expect.that(RoofEdit.toggleEnd(next, "c1", east).isErr());
      Expect.that(RoofEdit.setPitch(next, "c1", east, 30).isErr());
    }
  }
}

@:test function layeredRoof():Void {
  final source = Embed.text("../../examples/layered-roof.hxon");
  final p = Plan.load(source).unwrap();
  final roof = p.building.roofs[0];
  Expect.equal(roof.spec.thickness, 200);
  Expect.equal(roof.layers.length, 3);
  Expect.equal(roof.layers[1].offset, 50.0);
  Expect.equal(roof.layers[1].volume, 9000.0 * 6000 * 140);
  final cut = Orthographic(p.building, Cut(false, 5000));
  final faces = cut.faces.filter(f -> f.id == "c1");
  Expect.equal(faces.length, 3);
  Expect.equal(faces[1].layer?.material ?? "", "Insulation");
  Expect.that(faces[0].contains(2500, 4050) && faces[1].contains(2500, 4100) && faces[2].contains(2500, 4235));
  Expect.equal(cut.pick(2500, 4100) ?? "", "c1");
  Expect.equal(Orthographic(p.building, Exterior(East)).faces.count(f -> f.id == "c1"), 1);
  Expect.that(materia.arch.Sheets.compose(p, "f1").isOk());
  final changed = p.setLength("e4", "thickness", 180).unwrap();
  Expect.equal(changed.building.roofs[0].peak(), roof.peak() + 40);
  Expect.equal(changed.building.roofs[0].low, roof.low);
  final next = RoofEdit.save(changed, "10", "hip", "x", 40, 240, 400).unwrap();
  Expect.equal(Plan.load(next.binding.document.source).unwrap().building.roofs[0].layers[2].offset, 230.0);
  Expect.that(Plan.load(source.replace('assembly = "e2"', 'assembly = "unknown"')).isErr());
  Expect.that(Plan.load(source.replace('assembly = "e2"', 'assembly = "e2" thickness = 200mm')).isErr());
  Expect.that(Plan.load(source.replace("140mm", "0mm")).isErr());
  final shared = Plan.load(source.replace('assembly = "e2"', 'assembly = "e0"')).unwrap();
  Expect.that(shared.building.roofs[0].spec.assembly == shared.levels[0].walls[0].assembly);
}

@:test function edgeBoards():Void {
  final plan = Plan.load(Embed.text("../../examples/roof-trim.hxon")).unwrap();
  final roof = plan.building.roofs[0];
  Expect.equal(roof.trim.length, 2);
  final fascia = roof.trim[0];
  final soffit = roof.trim[1];
  Expect.that(Math.abs(fascia.volume() - (9040.0 * 6040 - 9000.0 * 6000) * 240) < 0.1);
  Expect.that(Math.abs(soffit.volume() - (9000.0 * 6000 - 8200.0 * 5200 + 4 * 400 * 160 / 2) * 16) < 0.1);
  final cut = Orthographic(plan.building, Cut(false, 4000));
  Expect.equal(soffit.prisms.length, 4);
  Expect.equal(Orthographic(plan.building, Cut(false, -95)).pick(-200, 2900) ?? "", "c1");
  Expect.equal(cut.pick(-510, 2810) ?? "", "c1");
  Expect.equal(cut.pick(-300, 2830) ?? "", "c1");
  final sloped = Plan.load(plan.binding.document.source.replace('"horizontal"', '"sloped"')).unwrap();
  final rake = Orthographic(sloped.building, Cut(false, 4000));
  Expect.that(rake.pick(-300, 2830) == null && rake.pick(-300, 2910) == "c1");
  final q = materia.bim.core.QuantitySchedule(plan.building).summarize(materia.bim.core.QuantityQuery(category: Roofs));
  Expect.that(Math.abs(q.total.roofProjectedM2 - 54) < 0.0001);
  Expect.that(Math.abs(q.total.knownKg - (fascia.volume() * 390 + soffit.volume() * 520) / 1e9) < 0.0001);
  Expect.that(materia.arch.Sheets.compose(plan, "f1").isOk());
  Expect.equal(materia.arch.MaterialLibrary.users(plan, "f6"), 1);
  final custom = RoofEdit.setOverhang(plan, "c1", roofEdge(plan, "south"), 600).unwrap();
  Expect.that(custom.building.roofs[0].trim[1].volume() > soffit.volume());
  final changed = RoofEdit.save(plan, "10", "gable", "x", 60, 200, 400).unwrap();
  Expect.that(changed.building.roofs[0].trim[0].panels.peak > fascia.panels.peak);
  final enabled = materia.arch.Authoring.roofTrim(studio(), "c1", "fascia", Boolean(true)).unwrap();
  Expect.equal(enabled.building.roofs[0].trim.length, 1);
  Expect.that(materia.arch.Authoring.roofTrim(enabled, "c1", "fasciaThickness", Number(0, "length")).isErr());
  Expect.that(materia.arch.Authoring.roofTrim(enabled, "c1", "soffit", Text("invalid")).isErr());
  Expect.that(materia.arch.Authoring.roofTrim(enabled, "c1", "fasciaMaterial", Text("missing")).isErr());
  final flush = RoofEdit.save(plan, "10", "flat", "x", 0, 200, 0).unwrap();
  Expect.equal(flush.building.roofs[0].trim.length, 1);
  final valley = Plan.load(Embed.text("../../examples/valley.hxon").replace("overhang = 400mm",
    'overhang = 400mm fascia = true soffit = "sloped"')).unwrap();
  Expect.equal(valley.building.roofs[0].trim.length, 2);
}

@:test function roofDrainage():Void {
  final source = Embed.text("../../examples/roof-drainage.hxon");
  final plan = Plan.load(source).unwrap();
  final roof = plan.building.roofs[0];
  Expect.equal(roof.trim.length, 4);
  final gutter = roof.trim[2];
  final pipe = roof.trim[3];
  Expect.equal(gutter.runs.length, 2);
  Expect.equal(pipe.prisms.length, 8);
  final south = gutter.runs.find(r -> r.centre < 0);
  Expect.equal(south?.outlet ?? -1.0, 150.0);
  final cut = Orthographic(plan.building, Cut(false, 5000));
  Expect.equal(cut.pick(-590, 2936) ?? "", "c1");
  Expect.that(cut.pick(-590, 2960) == null);
  final outlet = Orthographic(plan.building, Cut(false, 150));
  Expect.that(outlet.pick(-590, 2936) == null && outlet.pick(-165, 400) == null);
  Expect.equal(outlet.pick(-126, 400) ?? "", "c1");
  final q = materia.bim.core.QuantitySchedule(plan.building).summarize(materia.bim.core.QuantityQuery(category: Roofs));
  final kg = (roof.trim[0].volume() * 390 + roof.trim[1].volume() * 520 + (gutter.volume() + pipe.volume()) * 2700)
    / 1e9;
  Expect.that(Math.abs(q.total.knownKg - kg) < 0.0001);
  final blocked = source.replace("250mm", "1100mm");
  Expect.that(Plan.load(blocked.replace('"auto"', '"start"')).isErr());
  final moved = Plan.load(blocked).unwrap().building.roofs[0].trim[2];
  Expect.equal(moved.runs.find(r -> r.centre < 0)?.outlet ?? -1.0, 7000.0);
  Expect.that(Plan.load(source.replace("80mm", "160mm")).isErr());
  final round = materia.arch.Authoring.roofTrim(plan, "c1", "gutter", Text("half-round")).unwrap();
  Expect.that(round.building.roofs[0].trim[2].volume() < gutter.volume());
  final custom = RoofEdit.setOverhang(round, "c1", roofEdge(round, "south"), 600).unwrap();
  Expect.that(custom.building.roofs[0].trim[2].runs.exists(r -> r.centre == -790));
  final bare = materia.arch.Authoring.roofTrim(plan, "c1", "downpipe", Text("none")).unwrap();
  Expect.equal(bare.building.roofs[0].trim.length, 3);
  Expect.that(bare.building.roofs[0].trim[2].volume() > gutter.volume());
  final mono = RoofEdit.save(plan, "10", "mono", "y", -25, 200, 400).unwrap();
  Expect.equal(mono.building.roofs[0].trim[2].runs.length, 1);
  final hip = RoofEdit.save(plan, "10", "hip", "x", 40, 200, 400).unwrap();
  Expect.equal(hip.building.roofs[0].trim[2].runs.length, 4);
}

@:test function parametricSkylights():Void {
  final source = Embed.text("../../examples/skylights.hxon");
  final p = Plan.load(source).unwrap();
  final roof = p.building.roofs[0];
  Expect.equal(roof.netArea, 52320000.0);
  for (part in roof.layers) Expect.equal(part.volume, 52320000.0 * part.layer.thickness);
  final cut = Orthographic(p.building, Cut(false, 5000));
  Expect.that(cut.pick(1200, 3600) == null);
  Expect.equal(cut.pick(1200, 3750) ?? "", "c2");
  Expect.equal(cut.pick(530, 3410) ?? "", "c2");
  final cross = Orthographic(p.building, Cut(true, 1200));
  Expect.that(cross.pick(5000, 3600) == null);
  Expect.equal(cross.pick(5000, 3750) ?? "", "c2");
  Expect.equal(cross.pick(4000, 3600) ?? "", "c1");
  final q = materia.bim.core.QuantitySchedule(p.building).summarize(materia.bim.core.QuantityQuery(category: Roofs));
  Expect.that(Math.abs(q.total.roofSurfaceM2 - 3 * 52.32 * Math.sqrt(1.16)) < 0.00001);
  Expect.that(Math.abs(q.total.knownKg - (roof.trim[0].volume() * 2700 + roof.trim[1].volume() * 2500) / 1e9)
    < 0.00001);
  Expect.equal(materia.arch.MaterialLibrary.users(p, "a2"), 1);
  Expect.that(materia.arch.Sheets.compose(p, "f1").isOk());
  Expect.that(p.setLength("c2", "width", 120).isErr());
  Expect.that(p.setLength("c2", "y", 2500).isErr());
  Expect.that(RoofEdit.addSkylight(p, "c1", 5200, 1100).isErr());
  Expect.that(RoofEdit.addSkylight(p, "c1", -10000, 1100).isErr());
  final moved = p.setLength("c2", "x", 4000).unwrap();
  final steep = RoofEdit.save(moved, "10", "gable", "x", 60, 200, 400).unwrap();
  Expect.equal(Orthographic(steep.building, Cut(false, 4000)).pick(1200, 4015) ?? "", "c2");
  final hip = RoofEdit.save(moved, "10", "hip", "x", 40, 200, 400).unwrap();
  Expect.that(RoofEdit.addSkylight(hip, "c1", 1200, 1200).isErr());
  final added = RoofEdit.addSkylight(p, "c1", 2000, 1200).unwrap();
  final id = added.building.roofs[0].spec.skylights[1].id;
  final linked = materia.arch.Authoring.skylightOption(added, id, "frameMaterial", Text("project:a2")).unwrap();
  Expect.equal(materia.arch.MaterialLibrary.users(linked, "a2"), 2);
  final restored = RoofEdit.removeSkylight(linked, id).unwrap();
  Expect.equal(Plan.load(restored.binding.document.source).unwrap().building.roofs[0].volume(), roof.volume());
}

@:test function dormerOpenings():Void {
  final source = Embed.text("../../examples/dormers.hxon")
    .replace('pitch = 20\n      junction = "intersect"', 'pitch = 35\n      junction = "box"')
    .replace('height = 1250mm', 'height = 1450mm');
  final p = Plan.load(source).unwrap();
  final roof = p.building.roofs[0];
  Expect.equal(roof.netArea, 81000000.0);
  for (part in roof.layers) Expect.equal(part.volume, 81000000.0 * part.layer.thickness);
  Expect.equal(roof.trim.length, 4);
  final cut = Orthographic(p.building, Cut(false, 5000));
  Expect.that(cut.pick(1200, 3880) == null);
  Expect.equal(cut.pick(360, 4200) ?? "", "c2");
  Expect.equal(cut.pick(1200, 5300) ?? "", "c2");
  Expect.equal(cut.pick(2050, 4650) ?? "", "c2");
  final cross = Orthographic(p.building, Cut(true, 1200));
  Expect.equal(cross.pick(4050, 4450) ?? "", "c2");
  Expect.that(cross.pick(5000, 3880) == null);
  Expect.equal(cross.pick(3900, 3880) ?? "", "c1");
  final q = materia.bim.core.QuantitySchedule(p.building).summarize(materia.bim.core.QuantityQuery(category: Roofs));
  Expect.that(Math.abs(q.total.roofSurfaceM2 - (3 * 81.0 * Math.sqrt(1.36) + 3.6 * Math.sqrt(1.1225))) < 0.00001);
  final densities = [390, 500, 2700, 2500];
  var kg = 0.0;
  for (i in 0...4) kg += roof.trim[i].volume() * densities[i] / 1e9;
  Expect.that(Math.abs(q.total.knownKg - kg) < 0.00001);
  Expect.equal(materia.arch.MaterialLibrary.users(p, "a4"), 1);
  Expect.that(materia.arch.Sheets.compose(p, "f1").isOk());
  Expect.that(p.setLength("c2", "height", 800).isErr());
  Expect.that(p.setLength("c2", "width", 300).isErr());
  Expect.that(p.setLength("c2", "y", 4200).isErr());
  Expect.that(RoofEdit.addSkylight(p, "c1", 5000, 1200).isErr());
  Expect.that(RoofEdit.addDormer(p, "c1", 4500, 1200).isErr());
  Expect.that(RoofEdit.save(p, "10", "flat", "x", 0, 200, 400).isErr());
  final moved = p.setLength("c2", "x", 4000).unwrap();
  final hip = RoofEdit.save(moved, "10", "hip", "x", 40, 200, 400).unwrap();
  Expect.equal(hip.building.roofs[0].openings[0].left(), 3000.0);
  final north = p.setLength("c2", "y", 7200).unwrap();
  Expect.equal(Orthographic(north.building, Cut(false, 5000)).pick(8040, 4200) ?? "", "c2");
  for (form in ["shed", "flat"]) {
    final changed = Plan.load(source.replace('form = "gable"\n      pitch = 35',
      'form = "' + form + '"\n      pitch = 35')).unwrap();
    final z = form == "flat" ? 4950 : 5265;
    Expect.equal(Orthographic(changed.building, Cut(false, 5000)).pick(1200, z) ?? "", "c2");
  }
  final bare = RoofEdit.removeDormer(p, "c2").unwrap();
  Expect.equal(bare.building.roofs[0].netArea, 84600000.0);
  final added = RoofEdit.addDormer(bare, "c1", 3000, 1200).unwrap();
  final id = added.building.roofs[0].spec.dormers[0].id;
  final linked = materia.arch.Authoring.dormerMaterial(added, id, "wallMaterial", Text("project:a4")).unwrap();
  Expect.equal(materia.arch.MaterialLibrary.users(Plan.load(linked.binding.document.source).unwrap(), "a4"), 1);
}

@:test function dormerValleys():Void {
  final source = Embed.text("../../examples/dormers.hxon");
  final plan = Plan.load(source).unwrap();
  final roof = plan.building.roofs[0];
  final cut = roof.openings[0];
  final apex = 300 + 1570 / 0.6;
  Expect.equal(cut.outline.length, 5);
  Expect.that(Math.abs(cut.north() - apex) < 0.00001);
  Expect.that(cut.contains(5000, 2800) && !cut.contains(4050, 2800));
  Expect.that(Math.abs(roof.netArea - (84600000 - 2000 * 1470 / 0.6)) < 0.001);
  for (part in roof.layers) Expect.that(Math.abs(part.volume - roof.netArea * part.layer.thickness) < 0.001);
  final long = Orthographic(plan.building, Cut(false, 5000));
  // No rear wall at the nominal end. The inner roof remains open to the valley.
  Expect.that(long.pick(2050, 4650) == null && long.pick(2800, 4780) == null);
  Expect.equal(long.pick(2800, 4950) ?? "", "c2");
  Expect.equal(long.pick(3200, 5080) ?? "", "c1");
  final cross = Orthographic(plan.building, Cut(true, 2800));
  Expect.equal(cross.pick(4050, 4800) ?? "", "c1");
  Expect.that(cross.pick(5000, 4800) == null);
  Expect.equal(cross.pick(5000, 4950) ?? "", "c2");
  Expect.that(roof.trim.exists(t -> t.id == "c2:derived:fascia" && t.volume() > 0));
  Expect.that(roof.trim.exists(t -> t.id == "c2:derived:flashing" && t.volume() > 0));
  final q = materia.bim.core.QuantitySchedule(plan.building).summarize(materia.bim.core.QuantityQuery(category: Roofs));
  final projected = 2300 * (150 + (1570 - 115) / 0.6) / 1e6;
  Expect.that(Math.abs(q.total.roofProjectedM2 - 3 * roof.netArea / 1e6 - projected) < 0.00001);
  Expect.that(Math.abs(q.total.roofSurfaceM2 - 3 * roof.netArea / 1e6 * Math.sqrt(1.36) - projected * Math.sqrt(1.04))
    < 0.00001);
  Expect.that(plan.setLength("c2", "height", 2300).isErr());
  Expect.that(plan.setLength("c2", "overhang", 10).isErr());
  Expect.that(RoofEdit.addSkylight(plan, "c1", 5000, 3300).isErr());
  final changed = RoofEdit.save(plan, "10", "gable", "x", 80, 200, 400).unwrap();
  Expect.that(changed.building.roofs[0].openings[0].north() < apex);
  final north = plan.setLength("c2", "y", 7200).unwrap();
  Expect.that(Math.abs(north.building.roofs[0].openings[0].south() - (8400 - apex)) < 0.001);
  final bare = plan.setLength("c2", "overhang", 0).unwrap().building.roofs[0];
  Expect.that(!bare.trim.exists(t -> t.id == "c2:derived:fascia"));
  for (form in ["flat", "shed"]) {
    final text = source.replace('form = "gable"\n      pitch = 20', 'form = "' + form + '"\n      pitch = 20');
    final r = Plan.load(text).unwrap().building.roofs[0];
    Expect.equal(r.openings[0].outline.length, 4);
    Expect.that(Math.abs(r.openings[0].north() - 300 - 1370 / (form == "flat" ? 0.6 : 0.4)) < 0.001);
    if (form == "shed") Expect.that(Plan.load(text.replace("pitch = 20", "pitch = 60")).isErr());
  }
  final automatic = materia.arch.Authoring.dormerJoin(plan, "c2", "junction", Text("auto")).unwrap();
  Expect.equal(automatic.setLength("c2", "height", 2300).unwrap().building.roofs[0].openings[0].outline.length, 0);
  Expect.that(materia.arch.Sheets.compose(plan, "f1").isOk());
}

@:test function roofPenetrations():Void {
  final source = Embed.text("../../examples/roof-penetrations.hxon");
  final p = Plan.load(source).unwrap();
  final roof = p.building.roofs[0];
  Expect.equal(roof.openings.length, 3);
  final net = 54000000.0 - 600 * 450 - Math.PI * (125 * 125 + 55 * 55);
  Expect.that(Math.abs(roof.netArea - net) < 0.00001);
  for (part in roof.layers) Expect.that(Math.abs(part.volume - net * part.layer.thickness) < 0.001);
  final cut = Orthographic(p.building, Cut(true, 1600));
  Expect.that(cut.pick(5000, 3800) == null && cut.pick(5000, 5200) == null);
  Expect.equal(cut.pick(4750, 3800) ?? "", "c2");
  Expect.equal(cut.pick(4675, 5200) ?? "", "c2");
  Expect.equal(cut.pick(4600, 3881) ?? "", "c2");
  Expect.equal(cut.pick(4699, 3940) ?? "", "c2");
  Expect.that(cut.pick(2450, 3800) == null && cut.pick(2450, 4450) == null);
  Expect.equal(cut.pick(2450, 4491) ?? "", "c3");
  Expect.that(cut.pick(3400, 3800) == null && cut.pick(3400, 4500) == null);
  Expect.equal(cut.pick(3454, 4400) ?? "", "c4");
  final chord = Orthographic(p.building, Cut(false, 3433));
  Expect.equal(chord.pick(1645, 3810) ?? "", "c1");
  Expect.equal(chord.pick(1643, 3810) ?? "", "c4");
  Expect.that(chord.pick(1630, 3810) == null);
  final q = materia.bim.core.QuantitySchedule(p.building).summarize(materia.bim.core.QuantityQuery(category: Roofs));
  Expect.that(Math.abs(q.total.roofSurfaceM2 - 3 * net * Math.sqrt(1.16) / 1e6) < 0.00001);
  var mass = 0.0;
  for (part in roof.trim) {
    mass += part.volume()
      * (if (part.layer.material == "Brick") 1800 else if (part.layer.material == "Steel") 7850 else 7140) / 1e9;
  }
  Expect.that(Math.abs(q.total.knownKg - mass) < 0.00001);
  Expect.equal(materia.arch.MaterialLibrary.users(p, "a3"), 3);
  Expect.that(materia.arch.Sheets.compose(p, "f1").isOk());
  Expect.that(p.setLength("c4", "thickness", 55).isErr());
  Expect.that(p.setLength("c2", "height", 100).isErr());
  Expect.that(p.setLength("c3", "y", 2300).isErr());
  Expect.that(RoofEdit.addPenetration(p, "c1", 3700, 1600, "pipe").isErr());
  Expect.that(RoofEdit.addSkylight(p, "c1", 5000, 1600).isErr());
  final changed = RoofEdit.save(p, "10", "gable", "x", 60, 200, 400).unwrap();
  final shaft = changed.building.roofs[0].trim[0].sleeves[0];
  Expect.that(shaft.dx == 0 && shaft.dy == 0 && shaft.base + shaft.height == 5555);
  Expect.equal(changed.building.roofs[0].trim[1].sleeves[0].dy, 0.6);
  final flat = RoofEdit.save(p, "10", "flat", "x", 0, 200, 400).unwrap();
  Expect.equal(flat.building.roofs[0].trim[1].sleeves[0].dy, 0.0);
  final bare = RoofEdit.removePenetration(p, "c4").unwrap();
  Expect.equal(materia.arch.MaterialLibrary.users(bare, "a3"), 2);
  for (kind in ["pipe", "chimney", "vent"]) {
    final added = RoofEdit.addPenetration(bare, "c1", 3400, 1600, kind).unwrap();
    final id = added.building.roofs[0].spec.penetrations[2].id;
    Expect.that(added.building.roofs[0].trim.exists(part -> part.id == id && part.label.toLowerCase() == kind));
    final linked = materia.arch.Authoring.penetrationOption(added, id, "bodyMaterial", Text("project:a4")).unwrap();
    Expect.equal(materia.arch.MaterialLibrary.users(Plan.load(linked.binding.document.source).unwrap(), "a4"), 2);
  }
}

@:test function flatRoofParapets():Void {
  final source = Embed.text("../../examples/parapet.hxon");
  final plan = Plan.load(source).unwrap();
  final roof = plan.building.roofs[0];
  final wall = roof.trim[0];
  Expect.equal(wall.panels.faces.length, 4);
  Expect.equal(wall.panels.peak, 3200.0);
  Expect.equal(wall.volume(), (8200.0 * 5200 - 7900.0 * 4900) * 600);
  Expect.equal(Orthographic(plan.building, Cut(false, 4000)).pick(0, 3500) ?? "", "c1");
  final q = materia.bim.core.QuantitySchedule(plan.building).summarize(materia.bim.core.QuantityQuery(category: Roofs));
  Expect.that(Math.abs(q.total.knownKg - wall.volume() * 2200 / 1e9) < 0.001);
  Expect.that(Math.abs(q.total.roofProjectedM2 - 42.64) < 0.001);
  Expect.equal(materia.arch.MaterialLibrary.users(plan, "f6"), 1);
  Expect.that(materia.arch.Sheets.compose(plan, "f1").isOk());
  final open = materia.arch.Authoring.roofTrim(plan, "c1", "parapetOpen", Text("south")).unwrap();
  Expect.equal(open.building.roofs[0].trim[0].volume(), wall.volume() - 7900.0 * 150 * 600);
  Expect.that(Orthographic(open.building, Cut(false, 4000)).pick(0, 3500) == null);
  final moved = RoofEdit.setOverhang(open, "c1", roofEdge(open, "north"), 300).unwrap();
  Expect.equal(moved.building.roofs[0].trim[0].volume(),
    open.building.roofs[0].trim[0].volume() + 2.0 * 300 * 150 * 600);
  Expect.that(materia.arch.Authoring.roofTrim(plan, "c1", "parapetThickness", Number(2700, "length")).isErr());
  Expect.that(materia.arch.Authoring.roofTrim(plan, "c1", "parapetOpen", Text("invalid")).isErr());
  Expect.that(materia.arch.Authoring.roofTrim(plan, "c1", "parapetMaterial", Text("bad")).isErr());
  Expect.that(materia.arch.Authoring.roofTrim(studio(), "c1", "parapet", Boolean(true)).isErr());
  Expect.that(Plan.load(source.replace("parapet = true",
    'parapet = true skylight "Light" #bb { x = 4m y = 500mm width = 1m depth = 1m }')).isErr());
  final wings = Plan.load(Embed.text("../../examples/valley.hxon")).unwrap();
  final flat = RoofEdit.save(wings, "10", "flat", "x", 0, 200, 400).unwrap();
  final l = materia.arch.Authoring.roofTrim(flat, "c1", "parapet", Boolean(true)).unwrap().building.roofs[0];
  Expect.equal(l.trim[0].panels.faces.length, 6);
  Expect.equal(l.trim[0].volume(), (9000.0 * 9000 - 8700.0 * 8700) * 600);
}

@:test function parapetScuppers():Void {
  final source = Embed.text("../../examples/scuppers.hxon");
  final plan = Plan.load(source).unwrap();
  final roof = plan.building.roofs[0];
  final box = roof.trim[0];
  final pipe = roof.trim[1];
  final wall = roof.trim[2];
  Expect.equal(box.runs.length, 1);
  final run = box.runs[0];
  Expect.equal(run.edge, "south");
  final at = run.outlet ?? throw Exception("Missing outlet");
  Expect.equal(at, (run.start + run.end) / 2);
  Expect.equal(pipe.prisms.length, 4);
  Expect.equal(wall.prisms.length, 1);
  Expect.equal(wall.panels.faces.length, 3);
  final section = Orthographic(plan.building, Cut(false, (at).toInt()));
  Expect.that(section.pick(-25, 3240) == null);
  Expect.equal(section.pick(-25, 3300) ?? "", "c1");
  final solid = Plan.load(Embed.text("../../examples/parapet.hxon")).unwrap().building.roofs[0].trim[0];
  Expect.equal(solid.volume() - wall.volume(), 140.0 * 90 * 150);
  final q = materia.bim.core.QuantitySchedule(plan.building).summarize(materia.bim.core.QuantityQuery(category: Roofs));
  Expect.that(Math.abs(q.total.knownKg - wall.volume() * 2200 / 1e9) < 0.001);
  Expect.that(Math.abs(q.total.roofProjectedM2 - 42.64) < 0.001);
  final every = materia.arch.Authoring.roofTrim(plan, "c1", "scupperEdge", Text("all")).unwrap();
  final four = every.building.roofs[0];
  Expect.equal(four.trim[0].runs.length, 4);
  Expect.equal(four.trim[1].prisms.length, 16);
  Expect.equal(solid.volume() - four.trim[2].volume(), 4.0 * 140 * 90 * 150);
  final three = materia.arch.Authoring.roofTrim(every, "c1", "parapetOpen", Text("west")).unwrap();
  Expect.equal(three.building.roofs[0].trim[0].runs.length, 3);
  Expect.that(materia.arch.Authoring.roofTrim(plan, "c1", "parapetOpen", Text("south")).isErr());
  Expect.that(materia.arch.Authoring.roofTrim(plan, "c1", "downpipe", Text("none")).isErr());
  Expect.that(materia.arch.Authoring.roofTrim(plan, "c1", "gutterDepth", Number(600, "length")).isErr());
  Expect.that(materia.arch.Authoring.roofTrim(plan, "c1", "parapet", Boolean(false)).isErr());
  final clash = source.replace("downpipeInset = 400mm", "downpipeInset = 1200mm");
  Expect.that(Plan.load(clash.replace('downpipe = "auto"', 'downpipe = "start"')).isErr());
  final shifted = Plan.load(clash).unwrap().building.roofs[0].trim[0].runs[0];
  Expect.that((shifted.outlet ?? 0) > 1800);
}
