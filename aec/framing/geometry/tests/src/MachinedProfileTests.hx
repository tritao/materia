import materia.arch.Plan;
import materia.framing.FramingMachining.MachiningOperation;
import materia.framing.SteelFraming;
import materia.framing.geometry.MachinedProfile;
import std.json.Json;
import std.json.JsonObject;
import std.test.Expect;

function compare(length:Float, operations:Array<MachiningOperation>, capture:JsonObject,
    web:Float = 90, flange:Float = 41, lip:Float = 8, thickness:Float = 1.5):Void {
  final part = MachinedProfile.build(web, flange, lip, thickness, length, operations);
  defer part.close();
  Expect.equal(part.solidCount(), 1);
  final volume = capture.number("volume") ?? throw Exception("Missing volume");
  if (Math.abs(part.volume() - volume) > 0.01)
    throw Exception('Machined volume ${part.volume()} differs from FreeCAD $volume');
  final bounds = part.shape.bounds();
  final min = bounds.get_min();
  final max = bounds.get_max();
  final actual = [min.get_x(), min.get_y(), min.get_z(), max.get_x(), max.get_y(), max.get_z()];
  final expected = capture.array("bounds") ?? throw Exception("Missing bounds");
  for (i in 0...actual.length) {
    final value = expected[i].asNumber() ?? throw Exception("Expected number");
    Expect.equal(Math.abs(actual[i] - value) < 0.001, true);
  }
  final sections = capture.array("sections") ?? throw Exception("Missing sections");
  for (item in sections) {
    final section = item.asList() ?? throw Exception("Expected section pair");
    final station = section[0].asNumber() ?? throw Exception("Expected number");
    final sectionVolume = section[1].asNumber() ?? throw Exception("Expected number");
    final blank = materia.cad.modeling.Part.box(web + 2, 0.5, flange + 2, Min, Min, Min);
    defer blank.close();
    final slab = blank.translated(materia.cad.modeling.Vector(-1, station - 0.25, -1));
    defer slab.close();
    final slice = part.intersect(slab);
    defer slice.close();
    if (Math.abs(slice.volume() - sectionVolume) > 0.001)
      throw Exception('Section at $station mm differs from FreeCAD: ${slice.volume()} vs $sectionVolume');
  }
}

@:test function matchesMachinedWindowMembers():Void {
  final fixture = Json.parse(Embed.text("../../../tests/fixtures/freecad-details.json")).unwrap().asObject()
    ?? throw Exception("Expected object");
  final base = Plan.load(Embed.text("../../../examples/wall.hxon")).unwrap();
  final windows = fixture.array("windows") ?? throw Exception("Missing windows");
  for (item in windows) {
    final capture = item.asObject() ?? throw Exception("Expected object");
    final plan = base.setLength("b1", "along",
      capture.number("windowAlong") ?? throw Exception("Missing windowAlong")).unwrap();
    final storey = plan.levels[0];
    final schedule = SteelFraming.machining(storey.walls[0], storey);
    final members = capture.object("members") ?? throw Exception("Missing members");
    for (name in ["jamb-start", "jamb-end", "header", "sill"]) {
      final match = schedule.find(e -> e.member.component.id == "b1/" + name);
      if (match == null) throw Exception('Missing window $name');
      final reference = members.object(name) ?? throw Exception('Missing reference $name');
      compare(match.member.length, match.operations, reference);
      final plane = MachinedProfile.placement(90, 41, match.member.length, match.member.role != "stud",
        match.member.flipped, false);
      final vectors = [plane.xDirection, plane.yDirection, plane.normal];
      final basis = reference.array("basis") ?? throw Exception("Missing basis");
      for (i in 0...3) {
        final v = vectors[i];
        final expected = basis[i].asList() ?? throw Exception("Expected basis vector");
        final x = expected[0].asNumber() ?? throw Exception("Expected number");
        final y = expected[1].asNumber() ?? throw Exception("Expected number");
        final z = expected[2].asNumber() ?? throw Exception("Expected number");
        Expect.equal(Math.abs(v.x - x) + Math.abs(v.y - y) + Math.abs(v.z - z) < 0.000001, true);
      }
    }
  }
}

@:test function matchesAuthoredServiceHoleAndEndChamfers():Void {
  final fixture = Json.parse(Embed.text("../../../tests/fixtures/freecad-details.json")).unwrap().asObject()
    ?? throw Exception("Expected object");
  compare(900, [
    MachiningOperation(Chamfer, 0, length: 41 / 3),
    MachiningOperation(Chamfer, 900 - 41 / 3, length: 41 / 3, reversed: true),
    MachiningOperation(ServiceHole, 450, diameter: 120)
  ], fixture.object("chamferAndServiceHole") ?? throw Exception("Missing chamferAndServiceHole"));
}

@:test function matchesAuthoredWallGeometryAcrossEdits():Void {
  checkAuthoredGeometry(Embed.text("../../../examples/authored-machining.hxon"),
    Embed.text("../../../tests/fixtures/freecad-authored.json"));
  checkAuthoredGeometry(Embed.text("../../../examples/wide-machining.hxon"),
    Embed.text("../../../tests/fixtures/freecad-authored-c150.json"));
}

function checkAuthoredGeometry(source:String, capture:String):Void {
  final original = Plan.load(source).unwrap();
  final moved = original.setLength("b1", "along", 3800).unwrap();
  final resized = materia.arch.WallEdit.resize(moved, "a1", true, 6400).unwrap();
  final plans = [original, moved, resized];
  final captures = Json.parse(capture).unwrap().asList() ?? throw Exception("Expected array");
  for (i in 0...plans.length) {
    final level = plans[i].levels[0];
    final schedule = SteelFraming.machining(level.walls[0], level);
    final capObj = captures[i].asObject() ?? throw Exception("Expected object");
    final details = capObj.object("details") ?? throw Exception("Missing details");
    for (field in details) {
      final entry = schedule.find(e -> e.member.component.id == field.name);
      if (entry == null) throw Exception('Missing member ${field.name}');
      final component = entry.member.component;
      final section = component.section ?? throw Exception('Missing section ${field.name}');
      final flange = section.horizontal ? component.height : component.width;
      compare(entry.member.length, entry.operations, field.value.asObject() ?? throw Exception("Expected object"),
        component.depth, flange, section.lip, section.thickness);
    }
  }
}
