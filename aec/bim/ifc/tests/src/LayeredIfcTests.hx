import materia.arch.Plan;
import materia.arch.WallEdit;
import materia.bim.IfcExporter;
import materia.bim.geometry.LiveModel;
import materia.bim.ifc.BuildingIfc;
import materia.framing.SteelFraming;
import materia.framing.WallSheathing;
import std.test.Expect;

function countIfc(data:String, kind:String):Int return data.split("=" + kind + "(").length - 1;

function distinctMemberFaceSets(data:String):Int {
  final byId = Map<String, String>();
  for (line in data.split("\n")) {
    final pair = line.splitOnce("=");
    if (pair != null && pair.before != "" && pair.before.startsWith("#")) byId.set(pair.before, pair.after);
  }
  function refs(text:String):Array<String> {
    final out:Array<String> = [];
    var at = text.startIndex();
    while (true) {
      final hash = text.find("#", at);
      if (hash == null) break;
      var end = text.indexAfter(hash);
      final firstDigit = end;
      while (!end.equals(text.endIndex())) {
        final c = text.codePointAt(end);
        if (c < 48 || c > 57) break;
        end = text.indexAfter(end);
      }
      if (!end.equals(firstDigit)) out.push(text.slice(hash, end));
      at = end;
    }
    return out;
  }
  function field(args:String, index:Int):String {
    var col = 0;
    var start = args.startIndex();
    var quoted = false;
    var i = args.startIndex();
    while (!i.equals(args.endIndex())) {
      final c = args.codePointAt(i);
      final next = args.indexAfter(i);
      if (c == "'".code) quoted = !quoted;
      else if (c == ",".code && !quoted) {
        if (col == index) return args.slice(start, i);
        col++;
        start = next;
      }
      i = next;
    }
    return col == index ? args.slice(start) : "";
  }
  final seen = Map<String, Bool>();
  for (line in data.split("\n")) {
    final split = line.splitOnce("=IFCMEMBER(");
    if (split == null) continue;
    final prodDef = byId.get(field(split.after, 6));
    if (prodDef == null || !prodDef.startsWith("IFCPRODUCTDEFINITIONSHAPE(")) continue;
    for (repId in refs(prodDef)) {
      final rep = byId.get(repId);
      if (rep == null || !rep.startsWith("IFCSHAPEREPRESENTATION(")) continue;
      for (itemId in refs(rep)) {
        final item = byId.get(itemId);
        if (item != null && item.startsWith("IFCTRIANGULATEDFACESET(")) {
          Expect.equal(item.contains(",$,.T.,("), true);
          seen.set(itemId, true);
        }
      }
    }
  }
  return [for (_ in seen.keys()) true].length;
}

function rivetCount(plan:Plan):Int {
  var count = 0;
  for (wall in materia.framing.ResolvedFraming(plan.building).walls) count += wall.rivets.length;
  return count;
}

@:test function layeredWallsUsePartsAndKeepHostedOpenings():Void {
  final plan = materia.framing.authoring.FramingPipeline
    .load(Embed.text("../../../../framing/examples/wall-assemblies.hxon")).unwrap();
  final live = LiveModel(plan.building);
  defer live.close();
  final data = BuildingIfc.encode(live);
  final level = plan.levels[0];
  var members = 0;
  var boards = 0;
  for (wall in level.walls) {
    members += SteelFraming.members(wall, level).length;
    boards += WallSheathing.pieces(wall, level).length;
  }
  Expect.equal(countIfc(data, "IFCWALL"), 2);
  Expect.equal(countIfc(data, "IFCMEMBER"), members);
  Expect.equal(countIfc(data, "IFCBUILDINGELEMENTPART"), boards);
  final rivets = rivetCount(plan);
  Expect.equal(countIfc(data, "IFCMECHANICALFASTENER"), rivets);
  Expect.equal(countIfc(data, "IFCELEMENTQUANTITY"), members + boards + rivets);
  Expect.equal(countIfc(data, "IFCMATERIAL"), 4);
  Expect.equal(countIfc(data, "IFCRELVOIDSELEMENT"), 4);
  Expect.equal(countIfc(data, "IFCRELFILLSELEMENT"), 4);
  Expect.equal(data.split("\n").count(line -> line.contains("=IFCWALL(") && line.endsWith(",$,$,.STANDARD.);")),
    2);
  Expect.equal(data.contains("IFCLENGTHMEASURE(0.0125)"), true);

  final rotated =
    materia.framing.authoring.FramingPipeline.load(Embed.text("../../../../framing/examples/wall-returns.hxon"))
    .unwrap();
  live.apply(rotated.building);
  final before = BuildingIfc.encode(live);
  final moved = WallEdit.move(rotated, "d2", 2400).unwrap();
  live.apply(moved.building);
  final after = BuildingIfc.encode(live);
  final cap = IfcExporter.guidFor('archkit:${rotated.building.id}:wall-part:d2:sheathing/cap/start/c1/interior-gypsum');
  Expect.equal(before.contains("'" + cap + "'") && after.contains("'" + cap + "'"), true);
  Expect.equal(countIfc(after, "IFCBUILDINGELEMENTPART"), countIfc(before, "IFCBUILDINGELEMENTPART") - 3);
  Expect.equal(after.contains("wrap-return/end/e1/eps"), true);
  Expect.equal(before == after, false);
  final reopened = LiveModel(moved.building);
  defer reopened.close();
  Expect.equal(BuildingIfc.encode(reopened).contains("'" + cap + "'"), true);
}

@:test function ordinaryWallKeepsLegacyIfcRepresentation():Void {
  final plan = Plan.load(Embed.text("../../../../arch/examples/house.hxon")).unwrap();
  final live = LiveModel(plan.building);
  defer live.close();
  Expect.equal(BuildingIfc.encode(live), live.exportIfc());
}

@:test function authoredMachiningExportsClosedBodiesAndKeepsMemberIds():Void {
  final before = materia.framing.authoring.FramingPipeline
    .load(Embed.text("../../../../framing/examples/authored-machining.hxon")).unwrap();
  final live = LiveModel(before.building);
  defer live.close();
  final original = BuildingIfc.encode(live);
  final moved = before.setLength("b1", "along", 3800).unwrap();
  final resized = WallEdit.resize(moved, "a1", true, 6400).unwrap();
  live.apply(resized.building);
  final edited = BuildingIfc.encode(live);

  for (data in [original, edited]) {
    final level = (data == original ? before : resized).levels[0];
    final schedule = SteelFraming.machining(level.walls[0], level);
    Expect.equal(countIfc(data, "IFCMEMBER"), schedule.length);
    final meshes = distinctMemberFaceSets(data);
    final rivets = rivetCount(data == original ? before : resized);
    Expect.equal(meshes > 0 && meshes < schedule.count(e -> e.operations.length > 0), true);
    Expect.equal(countIfc(data, "IFCMECHANICALFASTENER"), rivets);
    Expect.equal(countIfc(data, "IFCQUANTITYVOLUME"), schedule.length + rivets);
    for (mark in ["B1-JL", "B1-H", "TT"])
      Expect.equal(data.contains("'Mark',$,IFCTEXT('" + mark + "')"), true);
    for (name in ["b1/jamb-start", "b1/header", "top-track"]) {
      final id = IfcExporter.guidFor('archkit:1:wall-part:a1:$name');
      Expect.equal(data.contains("'" + id + "'"), true);
    }
  }
  Expect.equal(original == edited, false);
}

@:test function exportTimeIsInHeaderAndOwnerHistoryOnly():Void {
  final plan = Plan.load(Embed.text("../../../../arch/examples/house.hxon")).unwrap();
  final live = LiveModel(plan.building);
  defer live.close();
  final undated = BuildingIfc.encode(live);
  final dated = BuildingIfc.encode(live, timestamp: "2026-12-24T10:20:30");
  Expect.equal(undated.contains("'1970-01-01T00:00:00'"), true);
  Expect.equal(dated.contains("'2026-12-24T10:20:30'") && dated.contains(",.ADDED.,$,$,$,1798107630);"), true);
  Expect.equal(dated.replace("2026-12-24T10:20:30", "1970-01-01T00:00:00").replace("$,1798107630);", "$,0);"), undated);
}

@:test function framingCanBeLeftOut():Void {
  final plan = materia.framing.authoring.FramingPipeline
    .load(Embed.text("../../../../framing/examples/wall-assemblies.hxon")).unwrap();
  final live = LiveModel(plan.building);
  defer live.close();
  final data = BuildingIfc.encode(live, withFraming: false);
  Expect.equal(BuildingIfc.hasFraming(plan.building), true);
  Expect.equal(countIfc(data, "IFCMEMBER"), 0);
  Expect.equal(countIfc(data, "IFCMECHANICALFASTENER"), 0);
  Expect.equal(countIfc(data, "IFCWALL"), 2);
  Expect.equal(countIfc(data, "IFCRELVOIDSELEMENT"), 4);
  // Each wall has its own body in place of its parts.
  Expect.equal(data.split("\n").exists(line -> line.contains("=IFCWALL(") && line.endsWith(",$,$,.STANDARD.);")),
    false);
}
