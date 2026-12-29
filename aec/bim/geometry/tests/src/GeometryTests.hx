import materia.bim.core.Building;
import materia.bim.core.Slab;
import materia.bim.core.Space;
import materia.bim.core.Storey;
import materia.bim.geometry.LiveModel;
import std.test.Expect;

// This consumer has no ArchKit, document parser or HXON schema dependency.
function building(width:Int):Building {
  final space = Space("office", "Office", "work", {x: 0, y: 0, width: width, depth: 4000});
  final slab = Slab("site", space, 200);
  final level = Storey("level", "Ground", 0, 3000, 3000, [space], [], [slab], []);
  return Building.create("campus", "Campus", [level]).unwrap();
}

@:test function directMaterialization():Void {
  final original = building(6000);
  final live = LiveModel(original);
  // An authored ID may match the name of a synthetic IFC container.
  final panel = live.element("site");
  Expect.that(live.exportIfc().contains("=IFCSLAB("));
  final volume = panel.shape().volume();
  live.apply(building(9000));
  Expect.that(live.element("site") == panel);
  Expect.that(Math.abs(panel.shape().volume() - volume * 1.5) < 0.01);
  Expect.that(live.undo() && live.building == original);
  Expect.that(Math.abs(panel.shape().volume() - volume) < 0.01);
  live.close();
}

@:test function changedSolidWithSameExpectedVolume():Void {
  final original = building(6000);
  final live = LiveModel(original);
  final slab = live.element("site");
  final output = slab.output ?? throw Exception("Missing slab output");
  final body = cast(output, materia.cad.parametric.features.BlockFeature);
  final originalVolume = slab.shape().volume();
  var inject = true;
  final hook = live.cad.addBeforeRecomputeHook(() -> {
    if (inject) {
      inject = false;
      body.x.set(6001);
    }
  });
  var rejected = false;
  try live.apply(building(6000)) catch (error:Exception) rejected = error.message.contains("Invalid solid");
  _ = live.cad.removeBeforeRecomputeHook(hook);
  Expect.that(rejected && live.building == original && slab.shape().volume() == originalVolume);
  live.apply(building(7000));
  Expect.that(Math.abs(slab.shape().volume() - originalVolume * 7 / 6) < 0.01);
  live.close();
}

@:test function liveColumns():Void {
  function stack(z:Int, include:Bool):Building {
    final a = Storey("a", "Base", -500, 3000, 3000, [], [], [], []);
    final b = Storey("b", "Upper", z, 3000, 3000, [], [], [], []);
    final c = materia.bim.core.Column("post", "Post", a, b, {x: 1800, y: 2300, width: 301, depth: 400});
    return Building.create("stack", "Stack", [a, b], {members: include ? [c] : []}).unwrap();
  }
  final initial = stack(2500, true);
  final live = LiveModel(initial);
  final member = live.element("post");
  final volume = member.shape().volume();
  Expect.that(Math.abs(volume - 301.0 * 400 * 6000) < 0.01);
  live.apply(stack(3000, true));
  Expect.that(live.element("post") == member && Math.abs(member.shape().volume() - 301.0 * 400 * 6500) < 0.01);
  live.apply(stack(3000, false));
  Expect.that(live.undo() && live.element("post") == member);
  Expect.that(live.undo() && live.building == initial && Math.abs(member.shape().volume() - volume) < 0.01);
  live.close();
}

@:test function liveBeams():Void {
  function frame(x:Int, include:Bool):Building {
    final l = Storey("g", "Ground", -500, 3000, 2800, [], [], [], []);
    final a = materia.bim.core.Column("a", "A", l, l, {x: 0, y: 0, width: 301, depth: 400});
    final b = materia.bim.core.Column("b", "B", l, l, {x: x, y: 0, width: 400, depth: 400});
    final spec = materia.bim.core.Beam.BeamSpec("beam", "Beam", "g", "a", "b", 250, 500);
    return Building.create("frame", "Frame", [l], {members: [a, b], spans: include ? [spec] : []}).unwrap();
  }
  final initial = frame(5000, true);
  final live = LiveModel(initial);
  final member = live.element("beam");
  final original = member.shape().volume();
  Expect.that(Math.abs(original - 4649.5 * 250 * 500) < 0.01);
  final origin = live.cad.worldPlacement(member).location.plane.origin;
  Expect.that(origin.x == 150.5 && origin.y == -125 && origin.z == 1800);
  live.apply(frame(5500, true));
  Expect.that(live.element("beam") == member && Math.abs(member.shape().volume() - 5149.5 * 250 * 500) < 0.01);
  live.apply(frame(5500, false));
  Expect.that(live.undo() && live.element("beam") == member);
  Expect.that(live.undo() && live.building == initial && Math.abs(member.shape().volume() - original) < 0.01);
  live.close();
}

@:test function liveRoofs():Void {
  function cover(form:String, ridge:String, pitch:Int):Building {
    final spec = materia.bim.core.Roof.RoofSpec("r", "Roof", "level", form, ridge, pitch, 200, 500);
    return Building.create("campus", "Campus", building(6000).storeys, {covers: [spec]}).unwrap();
  }
  final initial = cover("gable", "x", 40);
  final live = LiveModel(initial);
  defer live.close();
  final roof = live.element("r");
  Expect.that(Math.abs(roof.shape().volume() - 7000.0 * 5000 * 200) < 0.1);
  function bounds(peak:Float):Void {
    final box = live.element("r").shape().bounds();
    final a = box.get_min();
    final b = box.get_max();
    Expect.that(Math.abs(a.get_x() + 500) < 0.01 && Math.abs(a.get_y() + 500) < 0.01);
    Expect.that(Math.abs(b.get_x() - 6500) < 0.01 && Math.abs(b.get_y() - 4500) < 0.01);
    Expect.that(Math.abs(b.get_z() - peak) < 0.01);
  }
  bounds(4000);
  live.apply(cover("mono", "y", -25));
  bounds(4825);
  live.apply(cover("hip", "x", 40));
  bounds(4000);
  live.apply(cover("flat", "x", 0));
  bounds(3200);
  live.apply(building(6000));
  Expect.that(live.undo() && live.undo() && live.undo() && live.undo()
    && live.element("r") == roof);
  bounds(4000);
}

@:test function hipSolidResize():Void {
  function hip(width:Int):Building {
    final spec = materia.bim.core.Roof.RoofSpec("r", "Roof", "level", "hip", "x", 40, 200, 500);
    return Building.create("campus", "Campus", building(width).storeys, {covers: [spec]}).unwrap();
  }
  final live = LiveModel(hip(4000));
  defer live.close();
  final pyramid = live.element("r");
  Expect.that(pyramid.shape().hasSolidBoundary());
  Expect.that(Math.abs(pyramid.shape().volume() - 5000.0 * 5000 * 200) < 0.1);
  live.apply(hip(3000));
  final tall = live.element("r").shape();
  Expect.that(tall.hasSolidBoundary());
  Expect.that(Math.abs(tall.volume() - 4000.0 * 5000 * 200) < 0.1);
  final box = tall.bounds();
  Expect.that(Math.abs(box.get_min().get_y() + 500) < 0.01);
  Expect.that(Math.abs(box.get_max().get_z() - 3800) < 0.01);
  Expect.that(live.undo() && live.element("r") == pyramid);
}

@:test function attachedWallSolids():Void {
  function house(form:String, pitch:Int):Building {
    final space = Space("room", "Room", "work", {x: 0, y: 0, width: 6000, depth: 4000});
    final assembly = materia.bim.core.Assembly("assembly", "Wall", 200,
      [materia.bim.core.Layer("layer", "Brick", 200)]);
    final window = materia.bim.core.Opening("window", "Window", "window", 1000, 1000, 1200, 800);
    final end = materia.bim.core.Wall("end", "End", "room", "east", "", assembly, 6000, 0, true, 4000,
      [window], 100, 100);
    final eave = materia.bim.core.Wall("eave", "Eave", "room", "south", "", assembly, 0, 0, false, 6000,
      [], -100, -100);
    final level = Storey("level", "Ground", 0, 3000, 3000, [space], [], [], [end, eave]);
    final spec = materia.bim.core.Roof.RoofSpec("roof", "Roof", "level", form, "x", pitch, 200, 400);
    return Building.create("campus", "Campus", [level], {covers: form == "" ? [] : [spec]}).unwrap();
  }
  final initial = house("gable", 40);
  final live = LiveModel(initial);
  defer live.close();
  final end = live.element("end");
  final window = live.element("window");
  final base = (3800.0 * 3000 - 1000 * 1200) * 200;
  // The north edge of this fixture is the room edge. Its centre ridge is at y=1950.
  final extra = (2050.0 * 2050 - (200 * 200 + 100 * 100) / 2) * 0.4 * 200;
  Expect.that(Math.abs(end.shape().volume() - base - extra) < 0.1);
  Expect.that(Math.abs(live.element("eave").shape().volume() - 6200.0 * 200 * 3040) < 0.1);
  live.apply(house("hip", 40));
  Expect.that(Math.abs(end.shape().volume() - base - 3800.0 * 200 * 40 + 0.4 * 100 * 100 * 100 / 6) < 0.1);
  live.apply(house("mono", -20));
  Expect.that(live.element("end") == end && live.element("window") == window);
  Expect.that(Math.abs(end.shape().volume() - base - 3800.0 * 200 * 400) < 0.1);
  live.apply(house("", 0));
  Expect.that(Math.abs(end.shape().volume() - base) < 0.1);
  Expect.that(live.undo() && live.undo() && live.undo());
  Expect.that(Math.abs(end.shape().volume() - base - extra) < 0.1);
}

@:test function valleySolid():Void {
  final spaces = [
    Space("a", "A", "work", {x: 0, y: 0, width: 8000, depth: 4000}),
    Space("b", "B", "work", {x: 0, y: 4000, width: 4000, depth: 4000})
  ];
  function edge(x:Int, y:Int, u:Int, v:Int, face:materia.bim.core.Boundary.Face):materia.bim.core.Boundary
    return materia.bim.core.Boundary("level", "a", face, null, x, y, u, v);
  final edges = [
    edge(0, 0, 8000, 0, South),
    edge(8000, 0, 8000, 4000, East),
    edge(4000, 4000, 8000, 4000, North),
    edge(4000, 4000, 4000, 8000, East),
    edge(0, 8000, 4000, 8000, North),
    edge(0, 0, 0, 8000, West)
  ];
  final assembly = materia.bim.core.Assembly("asm", "Wall", 200, [materia.bim.core.Layer("layer", "Brick", 200)]);
  final wall = materia.bim.core.Wall("end", "End", "a", "north", "", assembly, 4000, 4000, false, 4000, [], 0, 0);
  final level = Storey("level", "Ground", 0, 3000, 3000, spaces, edges, [], [wall]);
  function roof(form:String, layered:Bool = false, ?trim:materia.bim.core.RoofTrim.TrimSpec):Building {
    final stack = materia.bim.core.Assembly("roofing", "Roofing", 200,
      [materia.bim.core.Layer("deck", "Deck", 60), materia.bim.core.Layer("insulation", "Insulation", 140)]);
    final spec = materia.bim.core.Roof.RoofSpec("roof", "Roof", "level", form, "x", form == "flat" ? 0 : 40, 200, 400,
      null, null, null, layered ? stack : null, trim:);
    return Building.create("campus", "Campus", [level], {covers: [spec]}).unwrap();
  }
  final initial = roof("hip");
  final live = LiveModel(initial);
  defer live.close();
  final solid = live.element("roof").shape();
  Expect.that(solid.hasSolidBoundary());
  Expect.that(Math.abs(solid.volume() - initial.roofs[0].volume()) < 1);
  final encoded = materia.cad.parametric.DocumentCodec.encode(live.cad);
  final restored = materia.cad.parametric.DocumentCodec.decode(encoded);
  defer restored.close();
  final saved = restored.element(live.element("roof").id);
  final savedOut = saved.output;
  final union = savedOut is materia.cad.parametric.features.UnionAllFeature
    ? cast(savedOut, materia.cad.parametric.features.UnionAllFeature) : null;
  Expect.that(union != null && union.refine);
  Expect.that(Math.abs(saved.shape().volume() - solid.volume()) < 1);
  Expect.that(live.element("end").shape().hasSolidBoundary());
  final layered = roof("hip", true);
  live.apply(layered);
  final roofOut = live.element("roof").output;
  final stack = roofOut is materia.cad.parametric.features.ToolCollectionFeature
    ? cast(roofOut, materia.cad.parametric.features.ToolCollectionFeature) : null;
  if (stack == null) throw Exception("Missing valley layers");
  for (i in 0...stack.tools.length) {
    final shape = stack.tools[i].currentShape();
    if (shape == null) throw Exception("Missing valley layer solid");
    Expect.that(shape.hasSolidBoundary());
    Expect.that(Math.abs(shape.volume() - layered.roofs[0].layers[i].volume) < 1);
  }
  final edgeTrim = materia.bim.core.RoofTrim.TrimSpec(materia.bim.core.Layer("f", "Fascia", 20), 40,
    materia.bim.core.Layer("s", "Soffit", 16));
  final finished = roof("hip", true, edgeTrim);
  live.apply(finished);
  for (part in finished.roofs[0].trim) {
    final boards = live.element(part.id).shape();
    Expect.that(boards.hasSolidBoundary() && Math.abs(boards.volume() - part.volume()) < 0.1);
  }
  for (form in ["flat", "mono", "gable"]) {
    live.apply(roof(form));
    Expect.that(live.element("roof").shape().hasSolidBoundary());
  }
}

@:test function mixedRoofSolids():Void {
  final assembly = materia.bim.core.Assembly("asm", "Wall", 200, [materia.bim.core.Layer("layer", "Brick", 200)]);
  function house(sides:Array<String>, south:Int = 0, east:Int = -1, ?style:String):Building {
    final form = style ?? "hip";
    final edges = [
      materia.bim.core.Boundary("level", "office", South, null, 0, 0, 6000, 0),
      materia.bim.core.Boundary("level", "office", East, null, 6000, 0, 6000, 4000),
      materia.bim.core.Boundary("level", "office", North, null, 0, 4000, 6000, 4000),
      materia.bim.core.Boundary("level", "office", West, null, 0, 0, 0, 4000)
    ];
    final wall = materia.bim.core.Wall("end", "End", "office", "east", "", assembly, 6000, 0, true, 4000, [], 0, 0);
    final level = Storey("level", "Ground", 0, 3000, 3000, building(6000).storeys[0].spaces, edges, [], [wall]);
    final spec = materia.bim.core.Roof.RoofSpec("roof", "Roof", "level", form, "x", form == "flat" ? 0 : 40, 200, 400,
      [for (name in sides) materia.bim.core.RoofEnd.GableSpec(name, "office", name)],
      south == 0 ? [] : [materia.bim.core.RoofEnd.SlopeSpec("pitch", "office", "south", south)],
      east < 0 ? [] : [materia.bim.core.RoofEnd.EaveSpec("eave", "office", "east", east)]);
    return Building.create("campus", "Campus", [level], {covers: [spec]}).unwrap();
  }
  final initial = house([]);
  final live = LiveModel(initial);
  defer live.close();
  final volume = live.element("end").shape().volume();
  live.apply(house(["east"]));
  Expect.that(Math.abs(live.element("end").shape().volume() - 4000.0 * 200 * 3400) < 0.1);
  for (form in ["flat", "mono", "gable"]) {
    live.apply(house([], 0, 900, form));
    Expect.that(Math.abs(live.element("roof").shape().volume() - 7400.0 * 4800 * 200) < 0.1);
    Expect.that(live.undo());
  }
  live.apply(house(["east"], 0, 900));
  Expect.that(Math.abs(live.element("roof").shape().volume() - 7400.0 * 4800 * 200) < 0.1);
  Expect.that(Math.abs(live.element("end").shape().volume() - 4000.0 * 200 * 3400) < 0.1);
  live.apply(house([], 0, 0));
  Expect.that(Math.abs(live.element("roof").shape().volume() - 6500.0 * 4800 * 200) < 0.1);
  Expect.that(live.undo() && live.undo());
  live.apply(house(["east"], 53));
  // Integrate the two sloping wall heads on either side of the fractional ridge.
  final ridge = 4800.0 * 40 / 93 - 400;
  final peak = 2840 + 0.53 * (ridge + 400);
  final expected = 200 * (ridge * (3052 + peak) / 2 + (4000 - ridge) * (3000 + peak) / 2);
  Expect.that(Math.abs(live.element("end").shape().volume() - expected) < 0.1);
  Expect.that(live.undo());
  live.apply(house(["east", "west"]));
  live.apply(house(["east", "west", "north"]));
  Expect.that(Math.abs(live.element("roof").shape().volume() - 6900.0 * 4800 * 200) < 0.1);
  Expect.that(live.undo() && live.undo() && live.undo() && live.building == initial);
  Expect.that(Math.abs(live.element("end").shape().volume() - volume) < 0.1);
}

@:test function roofLayerSolids():Void {
  function house(form:String, deck:Int, finish:Int):Building {
    final layers = [materia.bim.core.Layer("deck", "Deck", deck), materia.bim.core.Layer("finish", "Finish", finish)];
    final assembly = materia.bim.core.Assembly("roofing", "Roofing", deck + finish, layers);
    final spec = materia.bim.core.Roof.RoofSpec("r", "Roof", "level", form, "x", form == "flat" ? 0 : 40,
      deck + finish, 500, null, null, null, assembly);
    return Building.create("campus", "Campus", building(6000).storeys, {covers: [spec]}).unwrap();
  }
  final initial = house("gable", 150, 50);
  final live = LiveModel(initial);
  defer live.close();
  function check(deck:Int, finish:Int):Void {
    final element = live.element("r");
    final elementOut = element.output;
    final parts = elementOut is materia.cad.parametric.features.ToolCollectionFeature
      ? cast(elementOut, materia.cad.parametric.features.ToolCollectionFeature) : null;
    if (parts == null) throw Exception("Missing layer solids");
    Expect.equal(parts.labels.join(","), "deck,finish");
    Expect.that(element.property("ifc.ArchKit.Layer1") != null);
    for (i in 0...2) {
      final solid = parts.tools[i].currentShape();
      if (solid == null) throw Exception("Missing layer");
      Expect.that(solid.hasSolidBoundary());
      Expect.that(Math.abs(solid.volume() - 7000.0 * 5000 * (i == 0 ? deck : finish)) < 0.1);
    }
    Expect.that(Math.abs(element.shape().volume() - 7000.0 * 5000 * (deck + finish)) < 0.1);
  }
  check(150, 50);
  live.apply(house("gable", 120, 80));
  check(120, 80);
  Expect.that(live.undo() && live.building == initial);
  check(150, 50);
  for (form in ["flat", "mono", "hip"]) {
    live.apply(house(form, 140, 75));
    check(140, 75);
  }
  final restored = materia.cad.parametric.DocumentCodec.decode(materia.cad.parametric.DocumentCodec.encode(live.cad));
  defer restored.close();
  Expect.that(Math.abs(restored.element(live.element("r").id).shape().volume() - 7000.0 * 5000 * 215) < 0.1);
}

@:test function liveRoofBoards():Void {
  final space = Space("room", "Room", "work", {x: 0, y: 0, width: 6000, depth: 4000});
  final level = Storey("level", "Ground", 0, 3000, 3000, [space], [], [], []);
  function roof(form:String, mm:Int):Building {
    final trim = materia.bim.core.RoofTrim.TrimSpec(materia.bim.core.Layer("f", "Fascia", 20), 40,
      materia.bim.core.Layer("s", "Soffit", 16), form == "gable");
    final spec = materia.bim.core.Roof.RoofSpec("roof", "Roof", "level", form, "y", 40, 200, mm, trim:);
    return Building.create("campus", "Campus", [level], {covers: [spec]}).unwrap();
  }
  final initial = roof("gable", 400);
  final live = LiveModel(initial);
  defer live.close();
  final id = "roof:derived:soffit";
  final original = live.element(id);
  for (part in initial.roofs[0].trim) {
    final shape = live.element(part.id).shape();
    Expect.that(shape.hasSolidBoundary() && Math.abs(shape.volume() - part.volume()) < 0.1);
  }
  final hip = roof("hip", 600);
  live.apply(hip);
  Expect.that(Math.abs(live.element(id).shape().volume() - hip.roofs[0].trim[1].volume()) < 0.1);
  live.apply(roof("gable", 0));
  Expect.that(live.undo() && live.undo() && live.element(id) == original);
}

@:test function liveRoofDrainage():Void {
  final level = Storey("level", "Ground", 0, 3000, 3000, [Space("room", "Room", "work", {
    x: 0,
    y: 0,
    width: 6000,
    depth: 4000
  })], [],
    [], []);
  function roof(round:Bool):Building {
    final drainage = materia.bim.core.RoofDrainage(materia.bim.core.Layer("g", "Gutter", 2),
      materia.bim.core.Layer("p", "Pipe", 2), round, 140, 90, "auto", 80, 250);
    final trim = materia.bim.core.RoofTrim.TrimSpec(drainage:);
    final spec = materia.bim.core.Roof.RoofSpec("roof", "Roof", "level", "gable", "y", 40, 200, 400, trim:);
    return Building.create("campus", "Campus", [level], {covers: [spec]}).unwrap();
  }
  final initial = roof(false);
  final live = LiveModel(initial);
  defer live.close();
  function verify(b:Building):Void {
    Expect.equal(b.roofs[0].trim.length, 2);
    for (part in b.roofs[0].trim) {
      final shape = live.element(part.id).shape();
      Expect.that(shape.hasSolidBoundary() && Math.abs(shape.volume() - part.volume()) < 0.1);
    }
  }
  verify(initial);
  final rounded = roof(true);
  live.apply(rounded);
  verify(rounded);
  Expect.that(live.undo());
  verify(initial);
}

@:test function layeredSkylightSolids():Void {
  final level = Storey("level", "Ground", 0, 3000, 3000, [Space("room", "Room", "work", {
    x: 0,
    y: 0,
    width: 6000,
    depth: 4000
  })], [],
    [], []);
  final layers = materia.bim.core.Assembly("a", "Roof", 200, [
    materia.bim.core.Layer("b", "Deck", 50),
    materia.bim.core.Layer("c", "Insulation", 150)
  ]);
  function roof(x:Int, pitch:Int):Building {
    final s = materia.bim.core.Skylight("light", "Light", x, 1000, 900, 1200, materia.bim.core.Layer("f", "Frame", 60),
      materia.bim.core.Layer("g", "Glass", 24));
    final spec = materia.bim.core.Roof.RoofSpec("roof", "Roof", "level", "gable", "x", pitch, 200, 400,
      assembly: layers, skylights: x == 0 ? [] : [s]);
    return Building.create("campus", "Campus", [level], {covers: [spec]}).unwrap();
  }
  final initial = roof(2000, 40);
  final live = LiveModel(initial);
  defer live.close();
  final original = live.element("roof");
  function check():Void {
    final r = live.building.roofs[0];
    Expect.that(Math.abs(live.element("roof").shape().volume() - r.volume()) < 0.1);
    for (part in r.trim) {
      final solid = live.element(part.id).shape();
      Expect.that(solid.hasSolidBoundary() && Math.abs(solid.volume() - part.volume()) < 0.1);
    }
  }
  check();
  live.apply(roof(3000, 40));
  Expect.that(original != live.element("roof"));
  check();
  live.apply(roof(3000, 60));
  check();
  live.apply(roof(0, 60));
  check();
  Expect.that(live.undo());
  check();
}

@:test function liveDormer():Void {
  final level = Storey("level", "Ground", 0, 3000, 3000, [Space("room", "Room", "work", {
    x: 0,
    y: 0,
    width: 10000,
    depth: 10000
  })],
    [], [], []);
  function roof(form:String, axis:String, pos:Int = 1500, pitch:Int = 65, thickness:Int = 200):Building {
    final d = materia.bim.core.Dormer("d", "Dormer", pos, pos, 1600, 1400, 1250, form, 20,
      materia.bim.core.Layer("w", "Walls", 120), materia.bim.core.Layer("r", "Cover", 120),
      materia.bim.core.Layer("f", "Frame", 60), materia.bim.core.Layer("g", "Glass", 24));
    final spec = materia.bim.core.Roof.RoofSpec("roof", "Roof", "level", "gable", axis, pitch, thickness, 400,
      dormers: [d]);
    return Building.create("campus", "Campus", [level], {covers: [spec]}).unwrap();
  }
  final initial = roof("gable", "x");
  final live = LiveModel(initial);
  defer live.close();
  function verify():Void {
    final r = live.building.roofs[0];
    Expect.equal(r.trim.length, 6);
    Expect.that(Math.abs(live.element("roof").shape().volume() - r.volume()) < 0.1);
    for (part in r.trim) {
      final solid = live.element(part.id).shape();
      Expect.that(solid.hasSolidBoundary() && Math.abs(solid.volume() - part.volume()) < 0.1);
    }
  }
  verify();
  for (form in ["shed", "flat", "gable"]) {
    live.apply(roof(form, "y"));
    verify();
  }
  final before = live.element("roof");
  live.apply(roof("gable", "y", 1500, 80));
  Expect.that(before != live.element("roof"));
  verify();
  live.apply(roof("gable", "x", 8500, 65, 100));
  Expect.that(Math.abs(live.building.roofs[0].openings[0].south() - (9200 - (1250 + 100 + 160) / 0.65)) < 0.001);
  verify();
  Expect.that(live.undo());
  verify();
}

@:test function livePenetrations():Void {
  final level = Storey("level", "Ground", 0, 3000, 3000, [Space("room", "Room", "work", {
    x: 0,
    y: 0,
    width: 6000,
    depth: 4000
  })], [],
    [], []);
  final layers = materia.bim.core.Assembly("a", "Roof", 200, [
    materia.bim.core.Layer("b", "Deck", 50),
    materia.bim.core.Layer("c", "Insulation", 150)
  ]);
  function roof(axis:String, pitch:Int):Building {
    function opening(id:String, x:Int, round:Bool, size:Int, t:Int):materia.bim.core.RoofPenetration
      return materia.bim.core.RoofPenetration(id, id, id, round ? "circular" : "rectangular", x, 1000, size, 400, 700,
        materia.bim.core.Layer(id + "b", "Body", t), materia.bim.core.Layer(id + "f", "Flashing", 2));
    final spec = materia.bim.core.Roof.RoofSpec("roof", "Roof", "level", "gable", axis, pitch, 200, 400,
      assembly: layers, penetrations: [
        opening("chimney", 1000, false, 600, 100),
        opening("vent", 2000, true, 240, 4),
        opening("pipe", 5000, true, 110, 3)
      ]);
    return Building.create("campus", "Campus", [level], {covers: [spec]}).unwrap();
  }
  final initial = roof("x", 40);
  final live = LiveModel(initial);
  defer live.close();
  function verify():Void {
    final r = live.building.roofs[0];
    Expect.equal(r.trim.length, 8);
    Expect.that(Math.abs(live.element("roof").shape().volume() - r.volume()) < 0.1);
    for (part in r.trim) {
      final solid = live.element(part.id).shape();
      Expect.that(solid.hasSolidBoundary() && Math.abs(solid.volume() - part.volume()) < 0.1);
    }
  }
  verify();
  live.apply(roof("y", 60));
  verify();
  Expect.that(live.undo());
  verify();
}

@:test function liveStripFoundation():Void {
  function ground(length:Int, width:Int):Building {
    final a = materia.bim.core.Assembly("a", "Wall", 200, [materia.bim.core.Layer("b", "Block", 200)]);
    final w = materia.bim.core.Wall("w", "Support", "", "", "", a, 0, 0, false, length, [], 0, 0, bearing: "yes");
    final cross = materia.bim.core.Wall("c", "Cross", "", "", "", a, 1500, -1000, true, 2000, [], 0, 0, bearing: "yes");
    final level = Storey("g", "Ground", 0, 3000, 3000, [], [], [], [w, cross]);
    final spec = width == 0 ? null : materia.bim.core.StripFoundation.StripSpec("g", width, 300, 0);
    return Building.create("campus", "Campus", [level], {strip: spec}).unwrap();
  }
  final live = LiveModel(ground(4000, 600));
  defer live.close();
  function check(volume:Float):Void {
    final shape = live.element("g:derived:strip").shape();
    Expect.that(shape.hasSolidBoundary() && Math.abs(shape.volume() - volume) < 0.1);
  }
  check(6600.0 * 600 * 300);
  live.apply(ground(5000, 800));
  check(7800.0 * 800 * 300);
  live.apply(ground(5000, 0));
  Expect.that(live.undo());
  check(7800.0 * 800 * 300);
}

@:test function livePadFootings():Void {
  function ground(x:Int, height:Int):Building {
    final level = Storey("g", "Ground", 0, 3000, 3000, [], [], [], []);
    final pad = materia.bim.core.PadFooting.PadSpec(1200, 1000, 400, height);
    final a = materia.bim.core.Column("p", "A", level, level, {x: 0, y: 0, width: 300, depth: 300}, pad);
    final b = materia.bim.core.Column("q", "B", level, level, {x: x, y: 0, width: 300, depth: 300}, pad);
    return Building.create("campus", "Campus", [level], {members: [a, b]}).unwrap();
  }
  final live = LiveModel(ground(1000, 0));
  defer live.close();
  function verify(volume:Float):Void {
    final shape = live.element("q:derived:pad").shape();
    Expect.that(shape.hasSolidBoundary() && Math.abs(shape.volume() - volume) < 0.1);
  }
  verify(400000000.0);
  live.apply(ground(2500, 500));
  verify(480000000.0 + 450 * 450 * 500);
  Expect.that(live.undo());
  verify(400000000.0);
}

@:test function liveRaftFoundation():Void {
  function ground(drop:Int):Building {
    final space = Space("room", "Room", "work", {x: 0, y: 0, width: 6000, depth: 4000});
    final level = Storey("g", "Ground", 0, 3000, 3000, [space], [], [], []);
    final mat = drop < 0 ? null : materia.bim.core.RaftFoundation.RaftSpec("g", 250, 200, 600, drop);
    return Building.create("campus", "Campus", [level], {mat: mat}).unwrap();
  }
  final live = LiveModel(ground(300));
  defer live.close();
  function verify(drop:Int):Void {
    final shape = live.element("g:derived:raft").shape();
    final expected = 6400.0 * 4400 * 250 + (6400.0 * 4400 - 5200.0 * 3200) * drop;
    Expect.that(shape.hasSolidBoundary() && Math.abs(shape.volume() - expected) < 0.1);
  }
  verify(300);
  live.apply(ground(0));
  verify(0);
  live.apply(ground(-1));
  Expect.that(live.undo());
  verify(0);
}

@:test function liveSteppedStrips():Void {
  function ground(z:Float):Building {
    final a = materia.bim.core.Assembly("a", "Wall", 200, [materia.bim.core.Layer("b", "Block", 200)]);
    final w = materia.bim.core.Wall("w", "Support", "", "", "", a, 0, 0, false, 3400, [], 0, 0, bearing: "yes");
    final level = Storey("g", "Ground", 0, 3000, 3000, [], [], [], [w]);
    final spec = materia.bim.core.StripFoundation.StripSpec("g", 600, 300, 0, "x", 2000, 200, 300);
    final frame = geokit.SurveyFrame(0, 0, 0, 0);
    final points = [for (x in [-300, 3700]) for (y in [-500, 500])
      materia.terrain.Terrain.SurveyPoint(x + "-" + y, "P", x, y, x < 0 ? z : 0)];
    final terrain = materia.terrain.Terrain.create("site", frame, points, 100).unwrap();
    return Building.create("campus", "Campus", [level], {strip: spec, terrain: terrain}).unwrap();
  }
  final live = LiveModel(ground(-400));
  defer live.close();
  function verify(depth:Float):Void {
    final solid = live.element("g:derived:strip").shape();
    Expect.that(solid.hasSolidBoundary());
    Expect.that(Math.abs(solid.volume() - 4000 * 600 * depth) < 0.1);
  }
  verify(600);
  live.apply(ground(0));
  verify(300);
  Expect.that(live.undo());
  verify(600);
}

@:test function polygonSolids():Void {
  function sample(x:Int):Building {
    final path = [for (p in [[0, 0], [6000, 0], [x, 4000], [0, 4000]])
      materia.bim.core.PolygonRoom.Corner("p" + p[0] + "y" + p[1], "Wall", p[0], p[1])];
    final room = materia.bim.core.PolygonRoom.create("floor", "Studio", path, {
      thickness: 200,
      z: 0,
      height: 3000,
      slab: 200
    }).unwrap();
    return Building.create("building", "Studio",
      [Storey("level", "Ground", 0, 3000, 3000, [], [], [], [], [room])]).unwrap();
  }
  final before = sample(4000);
  final live = LiveModel(before);
  final floor = live.element("floor").shape().volume();
  final wall = live.element("p6000y0").shape().volume();
  Expect.that(floor > 0 && wall > 0);
  live.apply(sample(5000));
  Expect.that(live.element("floor").shape().volume() > floor);
  Expect.that(live.element("p6000y0").shape().volume() < wall);
  Expect.that(live.undo() && live.building == before);
  Expect.that(Math.abs(live.element("floor").shape().volume() - floor) < 0.01);
  live.close();
}

@:test function polygonHost():Void {
  function sample(x:Int):Building {
    final path = [for (p in [[0, 0], [6000, 0], [x, 4000], [0, 4000]])
      materia.bim.core.PolygonRoom.Corner("p" + p[0] + "y" + p[1], "Wall", p[0], p[1])];
    final room = materia.bim.core.PolygonRoom.create("floor", "Studio", path, {
      thickness: 200,
      z: 0,
      height: 3000,
      slab: 200
    }).unwrap();
    room.parts[2].openings.push(materia.bim.core.Opening("door", "Door", "door", 500, 900, 2100, 0));
    room.parts[2].openings.push(materia.bim.core.Opening("window", "Window", "window", 2000, 1200, 1200, 900));
    return Building.create("building", "Studio",
      [Storey("level", "Ground", 0, 3000, 3000, [], [], [], [], [room])]).unwrap();
  }
  final before = sample(4000);
  final live = LiveModel(before);
  Expect.equal(live.openingsForWall(live.element("p6000y0").id).length, 2);
  final wall = live.element("p6000y0").shape().volume();
  final start = live.cad.worldPlacement(live.element("door")).location.plane.origin;
  live.apply(sample(5000));
  Expect.that(live.element("p6000y0").shape().volume() < wall);
  final moved = live.cad.worldPlacement(live.element("door")).location.plane.origin;
  Expect.that(moved.x > start.x);
  Expect.that(live.undo() && live.building == before);
  Expect.that(Math.abs(live.element("p6000y0").shape().volume() - wall) < 0.01);
  live.close();
}

@:test function polygonJunction():Void {
  function sample(y:Int):Building {
    function room(id:String, points:Array<Array<Int>>):materia.bim.core.PolygonRoom {
      final path = [for (i in 0...points.length)
        materia.bim.core.PolygonRoom.Corner(id + i, "Wall", points[i][0], points[i][1])];
      return materia.bim.core.PolygonRoom.create(id, id, path,
        {thickness: 200, z: 0, height: 3000, slab: 200}).unwrap();
    }
    final rooms = [
      room("a", [[0, 0], [5000, 0], [5000, 7000], [0, 7000]]),
      room("b", [[5000, 0], [11000, 0], [11000, y], [5000, 3500]]),
      room("c", [[5000, 3500], [11000, y], [11000, 7000], [5000, 7000]])
    ];
    rooms[0].parts[2].openings.push(materia.bim.core.Opening("door", "Door", "door", 500, 900, 2100, 0));
    materia.bim.core.PolygonNetwork.resolve(rooms).unwrap();
    return Building.create("building", "Studios",
      [Storey("level", "Ground", 0, 3000, 3000, [], [], [], [], rooms)]).unwrap();
  }
  final before = sample(2500);
  final live = LiveModel(before);
  function verify(b:Building):Void {
    for (room in b.storeys[0].polygons) {
      for (part in room.parts)
        Expect.that(Math.abs(live.element(part.id).shape().volume() - part.volume()) < 0.1);
    }
    Expect.equal(live.openingsForWall(live.element("a1").id).length, 1);
  }
  verify(before);
  final after = sample(3500);
  live.apply(after);
  verify(after);
  Expect.that(live.undo());
  verify(before);
  live.close();
}
