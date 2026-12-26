import archkit.Plan;
import framingkit.SteelFraming;
import framingkit.WallSheathing;
import std.json.Json;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

function assemblyExample():Plan return FramingPipeline.load(Embed.text("../../examples/wall-assemblies.hxon")).unwrap();

function rounded(value:Float):Float return Math.ffloor(value * 1000 + 0.5) / 1000;

function sheetKey(material:String, thickness:Float, bounds:Array<Float>, volume:Float):String
  return material.toUpperCase() + "|" + thickness + "|" + bounds.map(rounded).join(",")
    + "|" + Math.ffloor(volume + 0.5);

function frameKey(role:String, profile:String, length:Float, along:Float, elevation:Float, flipped:Bool):String
  return '$role|$profile|${rounded(length)}|${rounded(along)}|${rounded(elevation)}|$flipped';

@:test function matchesFreeCadAssembliesAcrossOpeningAndWallEdits():Void {
  final source = Embed.text("../../examples/wall-assemblies.hxon");
  final fixtures = Json.parse(Embed.text("../fixtures/freecad-assemblies.json")).unwrap().asList()
    ?? throw new Exception("Expected array");
  for (entry in fixtures) {
    final fixture = entry.asObject() ?? throw new Exception("Expected object");
    final name = fixture.string("assembly") ?? throw new Exception("Missing assembly");
    final exterior = name.startsWith("Exterior");
    final original = FramingPipeline.load(source.replace(exterior ? "ExteriorWithEPS60" : "InteriorGypsumBothSides",
      name)).unwrap();
    final index = exterior ? 1 : 0;
    final id = exterior ? "a2" : "a1";
    final window = exterior ? "b2" : "b1";
    final plan = archkit.WallEdit.resize(original.setLength(window, "along",
      fixture.number("windowAlong") ?? throw new Exception("Missing windowAlong")).unwrap(),
      id, true, fixture.int("length") ?? throw new Exception("Missing length")).unwrap();
    final level = plan.levels[0], wall = level.walls[index];
    final pieces = WallSheathing.pieces(wall, level);
    final actualSheets = [for (piece in pieces) if (piece.face != "cap" && piece.face != "cavity") {
      final item = piece.component;
      final bounds = [
        item.along,
        item.offset - item.depth / 2,
        item.base,
        item.along + item.width,
        item.offset + item.depth / 2,
        item.base + item.height
      ];
      sheetKey(piece.material, piece.thickness, bounds, piece.area() * piece.thickness);
    }];
    final capturedSheets = fixture.array("sheets") ?? throw new Exception("Missing sheets");
    // FreeCAD covers framing with wool. Materia fits each clear bay instead.
    final expectedSheets:Array<String> = [];
    for (item in capturedSheets) {
      final piece = item.asObject() ?? throw new Exception("Expected sheet object");
      if (piece.string("material") != "ROCK_WOOL") {
        final bounds = piece.array("bounds") ?? throw new Exception("Missing bounds");
        expectedSheets.push(sheetKey(piece.string("material") ?? throw new Exception("Missing material"),
          piece.number("thickness") ?? throw new Exception("Missing thickness"),
          [for (value in bounds) value.asNumber() ?? throw new Exception("Expected number")],
          piece.number("volume") ?? throw new Exception("Missing volume")));
      }
    }
    actualSheets.sort((a, b) -> std.Comparison.compare(a, b));
    expectedSheets.sort((a, b) -> std.Comparison.compare(a, b));
    Expect.equal(actualSheets.join("\n"), expectedSheets.join("\n"));

    final actualFrame = [for (member in SteelFraming.members(wall, level))
      frameKey(member.role, member.profile, member.length, member.component.along, member.elevation, member.flipped)];
    final capturedFrame = fixture.array("members") ?? throw new Exception("Missing members");
    final expectedFrame = [for (item in capturedFrame) {
      final member = item.asObject() ?? throw new Exception("Expected member object");
      frameKey(member.string("role") ?? throw new Exception("Missing role"),
        member.string("profile") ?? throw new Exception("Missing profile"),
        member.number("length") ?? throw new Exception("Missing length"),
        member.number("along") ?? throw new Exception("Missing along"),
        member.number("elevation") ?? throw new Exception("Missing elevation"),
        member.bool("flipped") ?? throw new Exception("Missing flipped"));
    }];
    actualFrame.sort((a, b) -> std.Comparison.compare(a, b));
    expectedFrame.sort((a, b) -> std.Comparison.compare(a, b));
    Expect.equal(actualFrame.join("\n"), expectedFrame.join("\n"));
  }
}

@:test function takeoffUsesNetAreaAndUpdatesAfterResize():Void {
  final plan = assemblyExample();
  final csv = WallSheathing.takeoff(plan.building);
  final level = plan.levels[0];
  final exterior = level.walls[1];
  Expect.equal(exterior.faceDepth(false), 129.0);
  Expect.equal(exterior.faceDepth(true), 57.5);
  Expect.equal(csv.split("\n").exists(row -> row.startsWith('"10","a2",EPS,60 mm,') && row.endsWith(",0,14.67,0.8802")),
    true);
  final wider = archkit.WallEdit.resize(plan, "a2", true, 6400).unwrap();
  Expect.equal(WallSheathing.takeoff(wider.building).split("\n").exists(row -> row.startsWith('"10","a2",EPS,60 mm,')
    && row.endsWith(",0,15.87,0.9522")), true);
}

@:test function sidedFinishesMeetAtCornerAndTee():Void {
  final plan =
    FramingPipeline.load('Building "Joints" #1 {
    assembly "Exterior" #e1 { steelAssembly = "ExteriorWithEPS60" }
    assembly "Interior" #c1 { steelAssembly = "InteriorGypsumBothSides" }
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      partition "Host" #a1 {
        assembly = "e1" steelExterior = "negative"
        startX = 0mm startY = 0mm endX = 6000mm endY = 0mm
      }
      partition "Corner" #a2 { assembly = "c1" startX = 0mm startY = -3000mm endX = 0mm endY = 0mm }
      partition "Tee" #a3 { assembly = "c1" startX = 3000mm startY = -3000mm endX = 3000mm endY = 0mm }
    }
  }')
    .unwrap();
  final level = plan.levels[0];
  final host = level.walls[0], corner = level.walls[1], tee = level.walls[2];
  Expect.equal(host.left(), -57.5);
  Expect.equal(corner.top(), host.bottom());
  Expect.equal(tee.top(), host.bottom());
  final core = SteelFraming.members(tee, level).find(member -> member.role == "top-track")
    ?? throw new Exception("Missing tee track");
  Expect.equal(core.length, 2955.0);
}

@:test function layeredAssemblySelectsMatchingCorePreset():Void {
  final source = Embed.text("../../examples/wall-assemblies.hxon")
    .replace('steelAssembly = "InteriorGypsumBothSides"',
    'steelAssembly = "InteriorGypsumBothSides" steelCore = 150mm');
  final plan = FramingPipeline.load(source).unwrap();
  final level = plan.levels[0], wall = level.walls[0];
  Expect.equal(wall.assembly.thickness, 175.0);
  Expect.equal(SteelFraming.preset(wall).profile, "C150S41");
  Expect.equal(FramingPipeline.load(source.replace('assembly = "c1"',
    'assembly = "c1" steelPreset = "C90S41"')).isErr(), true);
}

@:test function matchesFreeCadCapsWrapsAndMovingTee():Void {
  final before = FramingPipeline.load(Embed.text("../../examples/wall-returns.hxon")).unwrap();
  final moved = archkit.WallEdit.move(before, "d2", 2400).unwrap();
  final fixtures = Json.parse(Embed.text("../fixtures/freecad-returns.json")).unwrap().asList()
    ?? throw new Exception("Expected array");
  final walls = [
    "gypsum" => "a1",
    "eps" => "a2",
    "corner" => "b1",
    "corner-return" => "b2",
    "mirrored-corner" => "c2",
    "tee" => "d1",
    "tee-moved" => "d1",
    "tee-branch" => "d2"
  ];
  for (entry in fixtures) {
    final fixture = entry.asObject() ?? throw new Exception("Expected object");
    final name = fixture.string("case") ?? throw new Exception("Missing case");
    final plan = name == "tee-moved" ? moved : before;
    final level = plan.levels[0];
    final wall = level.walls.find(w -> w.id == walls.get(name)) ?? throw new Exception('Missing wall for $name');
    final actual = [for (piece in WallSheathing.pieces(wall, level)) {
      final item = piece.component;
      final bounds = [
        item.along,
        item.offset - item.depth / 2,
        item.base,
        item.along + item.width,
        item.offset + item.depth / 2,
        item.base + item.height
      ];
      finishKey(piece.material, bounds, piece.area() * piece.thickness);
    }];
    final captured = fixture.array("pieces") ?? throw new Exception("Missing pieces");
    final expected = [for (item in captured) {
      final piece = item.asObject() ?? throw new Exception("Expected piece object");
      final bounds = piece.array("bounds") ?? throw new Exception("Missing bounds");
      finishKey(piece.string("material") ?? throw new Exception("Missing material"),
        [for (value in bounds) value.asNumber() ?? throw new Exception("Expected number")],
        piece.number("volume") ?? throw new Exception("Missing volume"));
    }];
    actual.sort((a, b) -> std.Comparison.compare(a, b));
    expected.sort((a, b) -> std.Comparison.compare(a, b));
    Expect.equal(actual.join("\n"), expected.join("\n"));
  }

  final earlier = WallSheathing.takeoff(before.building);
  final later = WallSheathing.takeoff(moved.building);
  Expect.equal(earlier.contains('"10","d1",EPS,60 mm,6,0,14.184,0.85104'), true);
  Expect.equal(later.contains('"10","d1",EPS,60 mm,5,0,14.184,0.85104'), true);
}

function finishKey(material:String, bounds:Array<Float>, volume:Float):String
  return material.toUpperCase() + "|" + bounds.map(rounded).join(",") + "|" + Math.ffloor(volume + 0.5);

@:test function interiorTeeLeavesExteriorLayersContinuous():Void {
  final source = Embed.text("../../examples/wall-returns.hxon")
    .replace("startX = 1500mm\n      startY = 7500mm\n      endX = 1500mm\n      endY = 9500mm",
    "startX = 1500mm\n      startY = 9500mm\n      endX = 1500mm\n      endY = 11500mm");
  final plan = FramingPipeline.load(source).unwrap();
  final takeoff = WallSheathing.takeoff(plan.building);
  Expect.equal(takeoff.contains('"10","d1",EPS,60 mm,5,0,14.4,0.864'), true);
}
