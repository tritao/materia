import archkit.Plan;
import framingkit.SteelFraming;
import std.test.Expect;

function example():Plan return Plan.load(Embed.text("../../examples/wall.hxd")).unwrap();

function memberKey(role:String, profile:String, length:Float, along:Float, elevation:Float, flipped:Bool):String
  return [role, profile, '${length}', '${along}', '${elevation}', '${flipped}'].join("|");

@:test function matchesFreeCadBeforeAndAfterWindowMove():Void {
  final before = example();
  final fixtures:Array<Dynamic> = haxe.Json.parse(Embed.text("../fixtures/freecad-wall.json"));
  for (fixture in fixtures) {
    final windowAlong:Float = fixture.windowAlong;
    final plan = before.setLength("b1", "along", windowAlong).unwrap();
    final storey = plan.building.storeys[0];
    final wall = storey.walls[0];
    final members = SteelFraming.members(wall, storey);
    final expected:Array<Dynamic> = fixture.members;
    final actualKeys = [for (member in members)
      memberKey(member.role, member.profile, member.length, member.component.along, member.elevation, member.flipped)];
    final expectedKeys = [for (member in expected)
      memberKey(member.role, member.profile, member.length, member.along, member.elevation, member.flipped)];
    actualKeys.sort((a,b) -> std.Comparison.compare(a,b));
    expectedKeys.sort((a,b) -> std.Comparison.compare(a,b));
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
  final fixtures:Array<Dynamic> = cast haxe.Json.parse(Embed.text("../fixtures/freecad-wall.json"));
  for (fixture in fixtures) {
    final windowAlong:Float = fixture.windowAlong;
    final plan = before.setLength("b1", "along", windowAlong).unwrap();
    final storey = plan.building.storeys[0];
    final wall = storey.walls[0];
    final schedule = SteelFraming.machining(wall, storey);
    final captured:Array<Dynamic> = cast fixture.members;
    final measures = fixture.machiningMeasures;
    final expected = new Map<String, Dynamic>();
    for (reference in captured) {
      final key = memberKey(cast reference.role, cast reference.profile, reference.length, reference.along,
        reference.elevation, reference.flipped);
      expected.set(key, reference.features);
    }
    Expect.equal(schedule.length, captured.length);
    var operations = 0;
    for (entry in schedule) {
      final member = entry.member;
      final key = memberKey(member.role, member.profile, member.length, member.component.along,
        member.elevation, member.flipped);
      final reference = expected.get(key);
      Expect.equal(reference != null, true);
      expected.remove(key);
      final actual = new Map<String, Array<Float>>();
      for (op in entry.operations) {
        operations++;
        final kind:String = op.kind;
        final stations = actual.get(kind);
        if (stations == null) actual.set(kind, [op.station]);
        else stations.push(op.station);
        switch op.kind {
          case WebNotch: Expect.equal(op.length ?? -1, cast(Reflect.field(measures, "WEB_NOTCH_SIZE"), Float));
          case LipNotch:
            Expect.equal(op.length ?? -1, cast(Reflect.field(measures, "LIP_NOTCH_SIZE"), Float));
            Expect.equal(op.step ?? -1, cast(Reflect.field(measures, "LIP_NOTCH_STEP_HEIGHT"), Float));
          case FlangeDimple: Expect.equal(op.diameter ?? -1,
            cast(Reflect.field(measures, "FLANGE_DIMPLE_DIAMETER"), Float));
          case Chamfer | ServiceHole | ConnectionHole: throw new Exception("Unexpected authored operation in the wall fixture");
          case Swage:
            Expect.equal(op.length ?? -1, cast(Reflect.field(measures, "SWAGE_NOTCH_LENGTH"), Float));
            Expect.equal(op.step ?? -1, cast(Reflect.field(measures, "SWAGE_STEP_SIZE"), Float));
            Expect.equal(op.lead ?? -1, cast(Reflect.field(measures, "SWAGE_STEP_OFFSET"), Float));
        }
      }
      final kinds = Reflect.fields(reference);
      Expect.equal([for (kind in actual.keys()) kind].length, kinds.length);
      for (kind in kinds) {
        final recorded:Array<Float> = cast Reflect.field(reference, kind);
        Expect.equal((actual.get(kind) ?? []).join(","), recorded.join(","));
      }
    }
    Expect.equal(expected.keys().hasNext(), false);
    final csv = SteelFraming.machiningSchedule(plan.building);
    final blanks = schedule.filter(entry -> entry.operations.length == 0).length;
    Expect.equal(csv.trim().split("\n").length, 1 + operations + blanks);
    Expect.equal(csv.contains('"10","a1","b1/header",C90S41,header,1282,${windowAlong - 41},2100,false,WEB_NOTCH,1241,'),
      true);
    Expect.equal(csv.contains(',SWAGE,-1.5,'), true);
  }
}

@:test function matchesAuthoredServiceRunsAndChamfersAcrossEdits():Void {
  checkAuthoredPreset(Embed.text("../../examples/authored-machining.hxd"),
    Embed.text("../fixtures/freecad-authored.json"), "C90S41");
  checkAuthoredPreset(Embed.text("../../examples/wide-machining.hxd"),
    Embed.text("../fixtures/freecad-authored-c150.json"), "C150S41");
}

// FreeCAD and Materia evaluate the same offsets in different arithmetic orders.
function micronKey(mm:Float):Int return Math.round(mm * 1000);

function checkAuthoredPreset(source:String, capture:String, profile:String):Void {
  final before = Plan.load(source).unwrap();
  final moved = before.setLength("b1", "along", 3800).unwrap();
  final resized = archkit.WallEdit.resize(moved, "a1", true, 6400).unwrap();
  final plans = [before, moved, resized];
  final captures:Array<Dynamic> = cast haxe.Json.parse(capture);
  function key(role:String, profile:String, length:Float, along:Float, elevation:Float, flipped:Bool):String
    return '$role|$profile|${micronKey(length)}|${micronKey(along)}|${micronKey(elevation)}|$flipped';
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
      operations.sort((a,b) -> std.Comparison.compare(a,b));
      actual.set(memberId, operations);
    }
    final captured:Array<Dynamic> = cast captures[i].members;
    for (member in captured) {
      final memberId = key(cast member.role, cast member.profile, member.length, member.along, member.elevation,
        member.flipped);
      final expected:Array<String> = [];
      for (kind in Reflect.fields(member.features)) {
        final stations:Array<Dynamic> = cast Reflect.field(member.features, kind);
        for (station in stations) {
          if (kind == "CHAMFER") {
            final pair:Array<Dynamic> = cast station;
            expected.push('$kind|${micronKey(pair[0])}|${pair[1]}');
          } else expected.push('$kind|${micronKey(station)}|false');
        }
      }
      expected.sort((a,b) -> std.Comparison.compare(a,b));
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
  final source = Embed.text("../../examples/wide-machining.hxd");
  for (test in [
    {source: source.replace('"C150S41"', '"unknown"'), message: "Unknown steel framing preset"},
    {source: source.replace("150mm", "90mm"), message: "too small for C150S41 framing"},
    {
      source: source.replace('wallContribution = "lgs-90"', 'wallContribution = "other"'),
      message: "need the lgs-90 contribution"
    }
  ]) {
    final level = Plan.load(test.source).unwrap().levels[0];
    var message = "";
    try {
      SteelFraming.machining(level.walls[0], level);
    } catch (error:Exception) message = error.message;
    Expect.equal(message.contains(test.message), true);
  }
}

@:test function canChamferOnlyOneEnd():Void {
  final source = Embed.text("../../examples/authored-machining.hxd");
  for (end in ["start", "end"]) {
    final plan = Plan.load(source.replace('end = "both"', 'end = "$end"')).unwrap();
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
  final source = Embed.text("../fixtures/junctions.hxd")
    .replace("140mm", "200mm")
    .replace('partition "Tee through wall" #b1 {', 'partition "Tee through wall" #b1 { steelPreset = "C150S41"');
  final level = Plan.load(source).unwrap().levels[0];
  final branch = level.walls.find(w -> w.id == "b2") ?? throw new Exception("Missing tee branch");
  final track = SteelFraming.members(branch, level).find(m -> m.role == "top-track")
    ?? throw new Exception("Missing tee track");
  Expect.equal(track.component.along, -25.0);
  Expect.equal(track.length, 1925.0);
}

@:test function matchesFreeCadCornerAndTee():Void {
  final before = Plan.load(Embed.text("../fixtures/junctions.hxd")).unwrap();
  final edited = archkit.WallEdit.move(before, "b2", 1900).unwrap();
  final fixtures:Array<Dynamic> = cast haxe.Json.parse(Embed.text("../fixtures/freecad-junctions.json"));
  for (i in 0...fixtures.length) {
    final plan = i == 0 ? before : edited;
    final storey = plan.building.storeys[0];
    final fixture = fixtures[i];
    Expect.equal(storey.walls.length, 4);
    for (wall in storey.walls) {
      final captured = Reflect.field(fixture.walls, wall.id);
      final origin:Array<Float> = cast captured.origin;
      Expect.equal(wall.vertical ? wall.x * 1.0 : wall.left(), origin[0]);
      Expect.equal(wall.vertical ? wall.bottom() : wall.y * 1.0, origin[1]);
      final expected:Array<Array<Dynamic>> = cast captured.members;
      final actual = [for (member in SteelFraming.members(wall, storey))
        memberKey(member.role, member.profile, member.length, member.component.along, member.elevation,
        member.flipped)];
      final reference = [for (row in expected)[for (value in row) '${value}'].join("|")];
      actual.sort((a,b) -> std.Comparison.compare(a,b));
      reference.sort((a,b) -> std.Comparison.compare(a,b));
      Expect.equal(actual.join("\n"), reference.join("\n"));
    }
  }
  Expect.equal(SteelFraming.cutList(edited.building), SteelFraming.cutList(before.building));
}
