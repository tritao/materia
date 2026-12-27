import archkit.Plan;
import framingkit.SteelFraming;
import framingkit.authoring.FramingPipeline;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;
import std.test.Expect;

function example():Plan return FramingPipeline.load(Embed.text("../../examples/wall.hxon")).unwrap();

function jsonText(value:JsonValue):String return switch value {
  case Text(s): s;
  case Bool(b): '$b';
  case Integer(i): '$i';
  case Number(f): '$f';
  case Null: "null";
  case _: value.toString();
}

function memberKey(role:String, profile:String, length:Float, along:Float, elevation:Float, flipped:Bool):String
  return [role, profile, '${length}', '${along}', '${elevation}', '${flipped}'].join("|");

@:test function matchesFreeCadBeforeAndAfterWindowMove():Void {
  final before = example();
  final fixtures = Json.parse(Embed.text("../fixtures/freecad-wall.json")).unwrap().asList()
    ?? throw new Exception("Expected array");
  for (entry in fixtures) {
    final fixture = entry.asObject() ?? throw new Exception("Expected object");
    final windowAlong = fixture.number("windowAlong") ?? throw new Exception("Missing windowAlong");
    final plan = before.setLength("b1", "along", windowAlong).unwrap();
    final storey = plan.building.storeys[0];
    final wall = storey.walls[0];
    final members = SteelFraming.members(wall, storey);
    final expected = fixture.array("members") ?? throw new Exception("Missing members");
    final actualKeys = [for (member in members)
      memberKey(member.role, member.profile, member.length, member.component.along, member.elevation, member.flipped)];
    final expectedKeys = [for (item in expected) {
      final member = item.asObject() ?? throw new Exception("Expected member object");
      memberKey(member.string("role") ?? throw new Exception("Missing role"),
        member.string("profile") ?? throw new Exception("Missing profile"),
        member.number("length") ?? throw new Exception("Missing length"),
        member.number("along") ?? throw new Exception("Missing along"),
        member.number("elevation") ?? throw new Exception("Missing elevation"),
        member.bool("flipped") ?? throw new Exception("Missing flipped"));
    }];
    actualKeys.sort((a, b) -> std.Comparison.compare(a, b));
    expectedKeys.sort((a, b) -> std.Comparison.compare(a, b));
    Expect.equal(actualKeys.join("\n"), expectedKeys.join("\n"));
    final header = members.filter(member -> member.component.id == "b1/header")[0];
    Expect.equal(header.component.along, windowAlong - 41);
    Expect.equal(header.length, 1282.0);
    final csv = SteelFraming.cutList(plan.building);
    Expect.equal(csv.trim().split("\n").length, expected.length + 1);
    Expect.equal(csv.contains('"10","a1","d1/header",C90S41,982'), true);
  }
  Expect.equal(before.building.storeys[0].walls[0].openings.find(opening -> opening.id == "b1")?.along ?? -1, 3600);
}

@:test function matchesFreeCadMachiningBeforeAndAfterWindowMove():Void {
  final before = example();
  final fixtures = Json.parse(Embed.text("../fixtures/freecad-wall.json")).unwrap().asList()
    ?? throw new Exception("Expected array");
  for (entry in fixtures) {
    final fixture = entry.asObject() ?? throw new Exception("Expected object");
    final windowAlong = fixture.number("windowAlong") ?? throw new Exception("Missing windowAlong");
    final plan = before.setLength("b1", "along", windowAlong).unwrap();
    final storey = plan.building.storeys[0];
    final wall = storey.walls[0];
    final schedule = SteelFraming.machining(wall, storey);
    final captured = fixture.array("members") ?? throw new Exception("Missing members");
    final measures = fixture.object("machiningMeasures") ?? throw new Exception("Missing machiningMeasures");
    final expected = new Map<String, JsonObject>();
    for (item in captured) {
      final reference = item.asObject() ?? throw new Exception("Expected member object");
      final key = memberKey(reference.string("role") ?? throw new Exception("Missing role"),
        reference.string("profile") ?? throw new Exception("Missing profile"),
        reference.number("length") ?? throw new Exception("Missing length"),
        reference.number("along") ?? throw new Exception("Missing along"),
        reference.number("elevation") ?? throw new Exception("Missing elevation"),
        reference.bool("flipped") ?? throw new Exception("Missing flipped"));
      expected.set(key, reference.object("features") ?? throw new Exception("Missing features"));
    }
    Expect.equal(schedule.length, captured.length);
    var operations = 0;
    for (row in schedule) {
      final member = row.member;
      final key = memberKey(member.role, member.profile, member.length, member.component.along,
        member.elevation, member.flipped);
      final reference = expected.get(key);
      if (reference == null) throw new Exception('Missing reference for $key');
      expected.remove(key);
      final actual = new Map<String, Array<Float>>();
      for (op in row.operations) {
        operations++;
        final kind:String = op.kind;
        final stations = actual.get(kind);
        if (stations == null) actual.set(kind, [op.station]);
        else stations.push(op.station);
        switch op.kind {
          case WebNotch:
            Expect.equal(op.length ?? -1,
              measures.number("WEB_NOTCH_SIZE") ?? throw new Exception("Missing WEB_NOTCH_SIZE"));
          case LipNotch:
            Expect.equal(op.length ?? -1,
              measures.number("LIP_NOTCH_SIZE") ?? throw new Exception("Missing LIP_NOTCH_SIZE"));
            Expect.equal(op.step ?? -1,
              measures.number("LIP_NOTCH_STEP_HEIGHT") ?? throw new Exception("Missing LIP_NOTCH_STEP_HEIGHT"));
          case FlangeDimple:
            Expect.equal(op.diameter ?? -1,
              measures.number("FLANGE_DIMPLE_DIAMETER") ?? throw new Exception("Missing FLANGE_DIMPLE_DIAMETER"));
          case Chamfer | ServiceHole
            | ConnectionHole: throw new Exception("Unexpected authored operation in the wall fixture");
          case Swage:
            Expect.equal(op.length ?? -1,
              measures.number("SWAGE_NOTCH_LENGTH") ?? throw new Exception("Missing SWAGE_NOTCH_LENGTH"));
            Expect.equal(op.step ?? -1,
              measures.number("SWAGE_STEP_SIZE") ?? throw new Exception("Missing SWAGE_STEP_SIZE"));
            Expect.equal(op.lead ?? -1,
              measures.number("SWAGE_STEP_OFFSET") ?? throw new Exception("Missing SWAGE_STEP_OFFSET"));
        }
      }
      Expect.equal([for (kind in actual.keys()) kind].length, reference.length);
      for (field in reference) {
        final recorded = [for (v in field.value.asList() ?? throw new Exception("Expected stations"))
          v.asNumber() ?? throw new Exception("Expected number")];
        Expect.equal((actual.get(field.name) ?? []).join(","), recorded.join(","));
      }
    }
    Expect.equal(expected.keys().hasNext(), false);
    final csv = SteelFraming.machiningSchedule(plan.building);
    final blanks = schedule.count(row -> row.operations.length == 0);
    Expect.equal(csv.trim().split("\n").length, 1 + operations + blanks);
    Expect.equal(csv.contains('"10","a1","b1/header",C90S41,header,1282,${windowAlong - 41},2100,false,WEB_NOTCH,1241,'),
      true);
    Expect.equal(csv.contains(',SWAGE,-1.5,'), true);
  }
}

@:test function matchesAuthoredServiceRunsAndChamfersAcrossEdits():Void {
  checkAuthoredPreset(Embed.text("../../examples/authored-machining.hxon"),
    Embed.text("../fixtures/freecad-authored.json"), "C90S41");
  checkAuthoredPreset(Embed.text("../../examples/wide-machining.hxon"),
    Embed.text("../fixtures/freecad-authored-c150.json"), "C150S41");
}

// FreeCAD and Materia evaluate the same offsets in different arithmetic orders.
function micronKey(mm:Float):Int return Math.round(mm * 1000);

function checkAuthoredPreset(source:String, capture:String, profile:String):Void {
  final before = FramingPipeline.load(source).unwrap();
  final moved = before.setLength("b1", "along", 3800).unwrap();
  final resized = archkit.WallEdit.resize(moved, "a1", true, 6400).unwrap();
  final plans = [before, moved, resized];
  final captures = Json.parse(capture).unwrap().asList() ?? throw new Exception("Expected array");
  function key(role:String, memberProfile:String, length:Float, along:Float, elevation:Float, flipped:Bool):String
    return '$role|$memberProfile|${micronKey(length)}|${micronKey(along)}|${micronKey(elevation)}|$flipped';
  for (i in 0...plans.length) {
    final plan = plans[i];
    final storey = plan.levels[0], wall = storey.walls[0];
    final actual = new Map<String, Array<String>>();
    for (entry in SteelFraming.machining(wall, storey)) {
      final piece = entry.member;
      final memberId = key(piece.role, piece.profile, piece.length, piece.component.along, piece.elevation,
        piece.flipped);
      final operations = [for (op in entry.operations) {
        final kind:String = op.kind;
        '$kind|${micronKey(op.station)}|${op.reversed}';
      }];
      operations.sort((a, b) -> std.Comparison.compare(a, b));
      actual.set(memberId, operations);
    }
    final capObj = captures[i].asObject() ?? throw new Exception("Expected object");
    final captured = capObj.array("members") ?? throw new Exception("Missing members");
    for (item in captured) {
      final member = item.asObject() ?? throw new Exception("Expected member object");
      final memberId = key(member.string("role") ?? throw new Exception("Missing role"),
        member.string("profile") ?? throw new Exception("Missing profile"),
        member.number("length") ?? throw new Exception("Missing length"),
        member.number("along") ?? throw new Exception("Missing along"),
        member.number("elevation") ?? throw new Exception("Missing elevation"),
        member.bool("flipped") ?? throw new Exception("Missing flipped"));
      final expected:Array<String> = [];
      final features = member.object("features") ?? throw new Exception("Missing features");
      for (field in features) {
        final stations = field.value.asList() ?? throw new Exception("Expected stations");
        for (station in stations) {
          if (field.name == "CHAMFER") {
            final pair = station.asList() ?? throw new Exception("Expected chamfer pair");
            expected.push('${field.name}|${micronKey(pair[0].asNumber() ?? throw new Exception("Expected number"))}|${pair[1].asBool() ?? throw new Exception("Expected bool")}');
          } else {
            expected.push('${field.name}|${micronKey(station.asNumber() ?? throw new Exception("Expected number"))}|false');
          }
        }
      }
      expected.sort((a, b) -> std.Comparison.compare(a, b));
      final operations = actual.get(memberId);
      Expect.equal(operations != null, true);
      Expect.equal((operations ?? []).join("\n"), expected.join("\n"));
      actual.remove(memberId);
    }
    Expect.equal(actual.keys().hasNext(), false);
    final csv = SteelFraming.machiningSchedule(plan.building);
    Expect.equal(csv.contains(',$profile,'), true);
    Expect.equal(SteelFraming.cutList(plan.building).contains(',$profile,'), true);
    Expect.equal(csv.contains(',WEB_SERVICE_HOLE,'), true);
    Expect.equal(csv.split("\n").exists(line -> line.contains(',CHAMFER,') && line.split(',')[15] == 'true'), true);
  }
  Expect.equal(archkit.WallEdit.resize(moved, "a1", true, 5050).isErr(), true);
}

@:test function rejectsIncompatiblePresetSelections():Void {
  final source = Embed.text("../../examples/wide-machining.hxon");
  for (test in [
    {source: source.replace('"C150S41"', '"unknown"'), message: "Unknown steel framing preset"},
    {source: source.replace("150mm", "90mm"), message: "too small for C150S41 framing"},
    {
      source: source.replace('wallContribution = "lgs-90"', 'wallContribution = "other"'),
      message: "need the lgs-90 contribution"
    }
  ]) {
    final level = FramingPipeline.load(test.source).unwrap().levels[0];
    var message = "";
    try {
      SteelFraming.machining(level.walls[0], level);
    } catch (error:Exception) message = error.message;
    Expect.equal(message.contains(test.message), true);
  }
}

@:test function canChamferOnlyOneEnd():Void {
  final source = Embed.text("../../examples/authored-machining.hxon");
  for (end in ["start", "end"]) {
    final plan = FramingPipeline.load(source.replace('end = "both"', 'end = "$end"')).unwrap();
    final storey = plan.levels[0];
    final entry = SteelFraming.machining(storey.walls[0], storey)
      .find(row -> row.member.component.id == "top-track");
    if (entry == null) throw new Exception("Missing top track");
    final chamfers = entry.operations.filter(operation -> operation.kind == Chamfer);
    Expect.equal(chamfers.length, 1);
    Expect.equal(chamfers[0].reversed, end == "end");
    Expect.equal(chamfers[0].station, end == "end" ? entry.member.length - 41 / 3 : 0.0);
  }
}

@:test function teeBranchExtendsToHostPresetCore():Void {
  final source = Embed.text("../fixtures/junctions.hxon")
    .replace("140mm", "200mm")
    .replace('partition "Tee through wall" #b1 {', 'partition "Tee through wall" #b1 { steelPreset = "C150S41"');
  final level = FramingPipeline.load(source).unwrap().levels[0];
  final branch = level.walls.find(w -> w.id == "b2") ?? throw new Exception("Missing tee branch");
  final track = SteelFraming.members(branch, level).find(m -> m.role == "top-track")
    ?? throw new Exception("Missing tee track");
  Expect.equal(track.component.along, -25.0);
  Expect.equal(track.length, 1925.0);
}

@:test function matchesFreeCadCornerAndTee():Void {
  final before = FramingPipeline.load(Embed.text("../fixtures/junctions.hxon")).unwrap();
  final edited = archkit.WallEdit.move(before, "b2", 1900).unwrap();
  final fixtures = Json.parse(Embed.text("../fixtures/freecad-junctions.json")).unwrap().asList()
    ?? throw new Exception("Expected array");
  for (i in 0...fixtures.length) {
    final plan = i == 0 ? before : edited;
    final storey = plan.building.storeys[0];
    final fixture = fixtures[i].asObject() ?? throw new Exception("Expected object");
    final walls = fixture.object("walls") ?? throw new Exception("Missing walls");
    Expect.equal(storey.walls.length, 4);
    for (wall in storey.walls) {
      final captured = walls.object(wall.id) ?? throw new Exception('Missing wall ${wall.id}');
      final origin = captured.array("origin") ?? throw new Exception("Missing origin");
      Expect.equal(wall.vertical ? wall.x * 1.0 : wall.left(),
        origin[0].asNumber() ?? throw new Exception("Expected number"));
      Expect.equal(wall.vertical ? wall.bottom() : wall.y * 1.0,
        origin[1].asNumber() ?? throw new Exception("Expected number"));
      final expected = captured.array("members") ?? throw new Exception("Missing members");
      final actual = [for (member in SteelFraming.members(wall, storey))
        memberKey(member.role, member.profile, member.length, member.component.along, member.elevation,
        member.flipped)];
      final reference = [for (row in expected)
        [for (value in row.asList() ?? throw new Exception("Expected row")) jsonText(value)].join("|")];
      actual.sort((a, b) -> std.Comparison.compare(a, b));
      reference.sort((a, b) -> std.Comparison.compare(a, b));
      Expect.equal(actual.join("\n"), reference.join("\n"));
    }
  }
  Expect.equal(SteelFraming.cutList(edited.building), SteelFraming.cutList(before.building));
}
