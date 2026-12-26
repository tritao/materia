import archkit.WallEdit;
import bimkit.core.Wall;
import framingkit.SteelFraming;
import std.json.Json;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

function mm(value:Float):Int return Math.round(value * 1000);

function memberSignature(role:String, profile:String, length:Float, along:Float, elevation:Float, flipped:Bool):String
  return [role, profile, '${mm(length)}', '${mm(along)}', '${mm(elevation)}',
    '${flipped}'].join("|");

function startAlong(wall:Wall):Float return (wall.vertical ? wall.y : wall.x) + wall.startTrim;

@:test function matchesFreeCadSteelAtMixedExteriorCornerAndTee():Void {
  final original = FramingPipeline.load(Embed.text("../../examples/junction-framing.hxon")).unwrap();
  final captured = Json.parse(Embed.text("../fixtures/freecad-steel-junctions.json")).unwrap().asList()
    ?? throw new Exception("Expected array");
  for (entry in captured) {
    final fixture = entry.asObject() ?? throw new Exception("Expected object");
    final corner = fixture.int("corner") ?? throw new Exception("Missing corner");
    final tee = fixture.int("tee") ?? throw new Exception("Missing tee");
    final plan = WallEdit.move(WallEdit.move(original, "a2", corner).unwrap(), "b2", tee).unwrap();
    final storey = plan.levels[0];
    final csv = SteelFraming.cutList(plan.building);
    final walls = fixture.object("walls") ?? throw new Exception("Missing walls");
    for (wall in storey.walls) {
      final run = walls.object(wall.id) ?? throw new Exception('Missing wall ${wall.id}');
      final reference = run.array("members") ?? throw new Exception("Missing members");
      final schedules = SteelFraming.machining(wall, storey);
      Expect.equal(schedules.length, reference.length);

      final expected = new Map<String, Array<String>>();
      for (item in reference) {
        final member = item.asObject() ?? throw new Exception("Expected member object");
        final key = memberSignature(member.string("role") ?? throw new Exception("Missing role"),
          member.string("profile") ?? throw new Exception("Missing profile"),
          member.number("length") ?? throw new Exception("Missing length"),
          member.number("along") ?? throw new Exception("Missing along"),
          member.number("elevation") ?? throw new Exception("Missing elevation"),
          member.bool("flipped") ?? throw new Exception("Missing flipped"));
        final operations:Array<String> = [];
        final features = member.object("features") ?? throw new Exception("Missing features");
        for (field in features) {
          final stations = field.value.asList() ?? throw new Exception("Expected stations");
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
        if (recorded == null) throw new Exception('FreeCAD member missing for wall #${wall.id}: $key');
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

function checkTrack(storey:bimkit.core.Storey, id:String, start:Float, finish:Float):Void {
  final wall = storey.walls.find(w -> w.id == id) ?? throw new Exception('Missing wall #$id');
  final track = SteelFraming.members(wall, storey).find(m -> m.role == "top-track")
    ?? throw new Exception('Missing top track on #$id');
  Expect.equal(startAlong(wall) + track.component.along, start);
  Expect.equal(track.length, finish - start);
  Expect.equal(track.mark(), "TT");
}
