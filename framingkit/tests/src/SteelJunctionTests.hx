import archkit.Plan;
import archkit.WallEdit;
import bimkit.core.Wall;
import framingkit.SteelFraming;
import std.test.Expect;

function mm(value:Float):Int return Math.round(value * 1000);

function memberSignature(role:String, profile:String, length:Float, along:Float, elevation:Float, flipped:Bool):String
  return [role, profile, '${mm(length)}', '${mm(along)}', '${mm(elevation)}',
    '${flipped}'].join("|");

function startAlong(wall:Wall):Float return (wall.vertical ? wall.y : wall.x) + wall.startTrim;

@:test function matchesFreeCadSteelAtMixedExteriorCornerAndTee():Void {
  final original = Plan.load(Embed.text("../../examples/junction-framing.hxd")).unwrap();
  final captured:Array<Dynamic> = cast haxe.Json.parse(Embed.text("../fixtures/freecad-steel-junctions.json"));
  for (fixture in captured) {
    final corner:Int = fixture.corner;
    final tee:Int = fixture.tee;
    final plan = WallEdit.move(WallEdit.move(original, "a2", corner).unwrap(), "b2", tee).unwrap();
    final storey = plan.levels[0];
    final csv = SteelFraming.cutList(plan.building);
    for (wall in storey.walls) {
      final run:Dynamic = Reflect.field(fixture.walls, wall.id);
      final reference:Array<Dynamic> = cast run.members;
      final schedules = SteelFraming.machining(wall, storey);
      Expect.equal(schedules.length, reference.length);

      final expected = new Map<String, Array<String>>();
      for (member in reference) {
        final key = memberSignature(cast member.role, cast member.profile, member.length,
          member.along, member.elevation, member.flipped);
        final operations:Array<String> = [];
        for (kind in Reflect.fields(member.features)) {
          final stations:Array<Float> = cast Reflect.field(member.features, kind);
          for (station in stations) operations.push('$kind|${mm(station)}');
        }
        operations.sort((a,b) -> std.Comparison.compare(a,b));
        expected.set(key, operations);
      }
      for (entry in schedules) {
        final member = entry.member;
        final key = memberSignature(member.role, member.profile, member.length,
          startAlong(wall) + member.component.along, member.elevation, member.flipped);
        final operations = [for (op in entry.operations) '${op.kind}|${mm(op.station)}'];
        operations.sort((a,b) -> std.Comparison.compare(a,b));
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
