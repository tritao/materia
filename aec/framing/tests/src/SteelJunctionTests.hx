import materia.arch.WallEdit;
import materia.bim.core.Wall;
import materia.framing.SteelFraming;
import materia.framing.authoring.FramingPipeline;
import std.json.Json;
import std.test.Expect;

function mm(value:Float):Int return Math.round(value * 1000);

function memberSignature(role:String, profile:String, length:Float, along:Float, elevation:Float, flipped:Bool):String
  return [role, profile, '${mm(length)}', '${mm(along)}', '${mm(elevation)}',
    '${flipped}'].join("|");

function startAlong(wall:Wall):Float return (wall.vertical ? wall.y : wall.x) + wall.startTrim;

@:test function matchesFreeCadSteelAtMixedExteriorCornerAndTee():Void {
  final original = FramingPipeline.load(Embed.text("../../examples/junction-framing.hxon")).unwrap();
  final captured = Json.parse(Embed.text("../fixtures/freecad-steel-junctions.json")).unwrap().asList()
    ?? throw Exception("Expected array");
  for (entry in captured) {
    final fixture = entry.asObject() ?? throw Exception("Expected object");
    final corner = fixture.int("corner") ?? throw Exception("Missing corner");
    final tee = fixture.int("tee") ?? throw Exception("Missing tee");
    final plan = WallEdit.move(WallEdit.move(original, "a2", corner).unwrap(), "b2", tee).unwrap();
    final storey = plan.levels[0];
    final csv = SteelFraming.cutList(plan.building);
    final walls = fixture.object("walls") ?? throw Exception("Missing walls");
    for (wall in storey.walls) {
      final run = walls.object(wall.id) ?? throw Exception('Missing wall ${wall.id}');
      final reference = run.array("members") ?? throw Exception("Missing members");
      final schedules = SteelFraming.machining(wall, storey);
      Expect.equal(schedules.length, reference.length);

      final expected = Map<String, Array<String>>();
      for (item in reference) {
        final member = item.asObject() ?? throw Exception("Expected member object");
        final key = memberSignature(member.string("role") ?? throw Exception("Missing role"),
          member.string("profile") ?? throw Exception("Missing profile"),
          member.number("length") ?? throw Exception("Missing length"),
          member.number("along") ?? throw Exception("Missing along"),
          member.number("elevation") ?? throw Exception("Missing elevation"),
          member.bool("flipped") ?? throw Exception("Missing flipped"));
        final operations:Array<String> = [];
        final features = member.object("features") ?? throw Exception("Missing features");
        for (field in features) {
          final stations = field.value.asList() ?? throw Exception("Expected stations");
          for (station in stations)
            operations.push('${field.name}|${mm(station.asNumber() ?? throw new Exception("Expected number"))}');
        }
        operations.sort((a, b) -> std.Comparison.compare(a, b));
        expected.set(key, operations);
      }
      for (sched in schedules) {
        final member = sched.member;
        final key = memberSignature(member.role, member.profile, member.length,
          startAlong(wall) + member.component.along, member.elevation, member.flipped);
        final operations = [for (op in sched.operations) '${op.kind}|${mm(op.station)}'];
        operations.sort((a, b) -> std.Comparison.compare(a, b));
        final recorded = expected.get(key);
        if (recorded == null) throw Exception('FreeCAD member missing for wall #${wall.id}: $key');
        Expect.equal(operations.join("\n"), recorded.join("\n"));
        expected.remove(key);
        Expect.equal(csv.contains(',"${wall.id}","${member.component.id}",${member.profile},${member.length},"${member.mark()}",""'),
          true);
      }
      Expect.equal(expected.keys().hasNext(), false);
    }
    checkTrack(storey, "a1", 0, corner + 45);
    checkTrack(storey, "a2", 45, 2000);
    checkTrack(storey, "b1", 0, 6000);
    checkTrack(storey, "b2", 2500, 3925);
    checkTrack(storey, "b3", 4075, 6000);
  }
}

function checkTrack(storey:materia.bim.core.Storey, id:String, start:Float, finish:Float):Void {
  final wall = storey.walls.find(w -> w.id == id) ?? throw Exception('Missing wall #$id');
  final track = SteelFraming.members(wall, storey).find(m -> m.role == "top-track")
    ?? throw Exception('Missing top track on #$id');
  Expect.equal(startAlong(wall) + track.component.along, start);
  Expect.equal(track.length, finish - start);
  Expect.equal(track.mark(), "TT");
}
