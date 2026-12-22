import archkit.Plan;
import framingkit.FramingMachining.MachiningOperation;
import framingkit.SteelFraming;
import framingkit.geometry.MachinedProfile;
import std.test.Expect;

function compare(length:Float, operations:Array<MachiningOperation>, capture:Dynamic,
    web:Float = 90, flange:Float = 41, lip:Float = 8, thickness:Float = 1.5):Void {
  final part = MachinedProfile.build(web, flange, lip, thickness, length, operations);
  defer part.close();
  Expect.equal(part.solidCount(), 1);
  final volume:Float = capture.volume;
  if (Math.abs(part.volume() - volume) > 0.01)
    throw new Exception('Machined volume ${part.volume()} differs from FreeCAD $volume');
  final bounds = part.shape.bounds();
  final min = bounds.get_min(), max = bounds.get_max();
  final actual = [min.get_x(), min.get_y(), min.get_z(), max.get_x(), max.get_y(), max.get_z()];
  final expected:Array<Dynamic> = cast capture.bounds;
  for (i in 0...actual.length) {
    final value:Float = expected[i];
    Expect.equal(Math.abs(actual[i] - value) < 0.001, true);
  }
  final sections:Array<Array<Dynamic>> = cast capture.sections;
  for (section in sections) {
    final station:Float = section[0];
    final volume:Float = section[1];
    final blank = cadkit.modeling.Part.box(web + 2, 0.5, flange + 2, Min, Min, Min);
    defer blank.close();
    final slab = blank.translated(new cadkit.modeling.Vector(-1, station - 0.25, -1));
    defer slab.close();
    final slice = part.intersect(slab);
    defer slice.close();
    if (Math.abs(slice.volume() - volume) > 0.001)
      throw new Exception('Section at $station mm differs from FreeCAD: ${slice.volume()} vs $volume');
  }
}

@:test function matchesMachinedWindowMembers():Void {
  final fixture = haxe.Json.parse(Embed.text("../../../tests/fixtures/freecad-details.json"));
  final base = Plan.load(Embed.text("../../../examples/wall.hxd")).unwrap();
  final windows:Array<Dynamic> = cast fixture.windows;
  for (capture in windows) {
    final plan = base.setLength("b1", "along", capture.windowAlong).unwrap();
    final storey = plan.levels[0];
    final schedule = SteelFraming.machining(storey.walls[0], storey);
    for (name in ["jamb-start", "jamb-end", "header", "sill"]) {
      final match = schedule.find(e -> e.member.component.id == "b1/" + name);
      if (match == null) throw new Exception('Missing window $name');
      final reference = Reflect.field(capture.members, name);
      compare(match.member.length, match.operations, reference);
      final plane = MachinedProfile.placement(90, 41, match.member.length, match.member.role != "stud",
        match.member.flipped, false);
      final vectors = [plane.xDirection, plane.yDirection, plane.normal];
      final basis:Array<Array<Dynamic>> = cast reference.basis;
      for (i in 0...3) {
        final v = vectors[i];
        final expected = basis[i];
        final x:Float = expected[0], y:Float = expected[1], z:Float = expected[2];
        Expect.equal(Math.abs(v.x - x) + Math.abs(v.y - y) + Math.abs(v.z - z) < 0.000001, true);
      }
    }
  }
}

@:test function matchesAuthoredServiceHoleAndEndChamfers():Void {
  final fixture = haxe.Json.parse(Embed.text("../../../tests/fixtures/freecad-details.json"));
  compare(900, [
    new MachiningOperation(Chamfer, 0, length: 41 / 3),
    new MachiningOperation(Chamfer, 900 - 41 / 3, length: 41 / 3, reversed: true),
    new MachiningOperation(ServiceHole, 450, diameter: 120)
  ], fixture.chamferAndServiceHole);
}

@:test function matchesAuthoredWallGeometryAcrossEdits():Void {
  checkAuthoredGeometry(Embed.text("../../../examples/authored-machining.hxd"),
    Embed.text("../../../tests/fixtures/freecad-authored.json"));
  checkAuthoredGeometry(Embed.text("../../../examples/wide-machining.hxd"),
    Embed.text("../../../tests/fixtures/freecad-authored-c150.json"));
}

function checkAuthoredGeometry(source:String, capture:String):Void {
  final original = Plan.load(source).unwrap();
  final moved = original.setLength("b1", "along", 3800).unwrap();
  final resized = archkit.WallEdit.resize(moved, "a1", true, 6400).unwrap();
  final plans = [original, moved, resized];
  final captures:Array<Dynamic> = cast haxe.Json.parse(capture);
  for (i in 0...plans.length) {
    final level = plans[i].levels[0];
    final schedule = SteelFraming.machining(level.walls[0], level);
    final details = captures[i].details;
    for (id in Reflect.fields(details)) {
      final entry = schedule.find(e -> e.member.component.id == id);
      if (entry == null) throw new Exception('Missing member $id');
      final component = entry.member.component;
      final section = component.section ?? throw new Exception('Missing section $id');
      final flange = section.horizontal ? component.height : component.width;
      compare(entry.member.length, entry.operations, Reflect.field(details, id), component.depth, flange,
        section.lip, section.thickness);
    }
  }
}
