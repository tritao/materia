import archkit.Plan;
import archkit.WallEdit;
import bimkit.IfcExporter;
import bimkit.geometry.LiveModel;
import framingkit.SteelFraming;
import framingkit.WallSheathing;
import std.test.Expect;

function countIfc(data:String, kind:String):Int return data.split("=" + kind + "(").length - 1;

function rivetCount(plan:Plan):Int {
  var count = 0;
  for (wall in new framingkit.ResolvedFraming(plan.building).walls) count += wall.rivets.length;
  return count;
}

@:test function layeredWallsUsePartsAndKeepHostedOpenings():Void {
  final plan = Plan.load(Embed.text("../../../../framingkit/examples/wall-assemblies.hxd")).unwrap();
  final live = new LiveModel(plan.building);
  defer live.close();
  final data = BuildingIfc.encode(live);
  final level = plan.levels[0];
  var members = 0, boards = 0;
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
  Expect.equal(data.split("\n").filter(line -> line.contains("=IFCWALL(") && line.endsWith(",$,$,.STANDARD.);")).length,
    2);
  Expect.equal(data.contains("IFCLENGTHMEASURE(0.0125)"), true);

  final rotated = Plan.load(Embed.text("../../../../framingkit/examples/wall-returns.hxd")).unwrap();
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
  final reopened = new LiveModel(moved.building);
  defer reopened.close();
  Expect.equal(BuildingIfc.encode(reopened).contains("'" + cap + "'"), true);
}

@:test function ordinaryWallKeepsLegacyIfcRepresentation():Void {
  final plan = Plan.load(Embed.text("../../../examples/house.hxd")).unwrap();
  final live = new LiveModel(plan.building);
  defer live.close();
  Expect.equal(BuildingIfc.encode(live), live.model.exportIfc());
}

@:test function authoredMachiningExportsClosedBodiesAndKeepsMemberIds():Void {
  final before = Plan.load(Embed.text("../../../../framingkit/examples/authored-machining.hxd")).unwrap();
  final live = new LiveModel(before.building);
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
    final meshes = countIfc(data, "IFCTRIANGULATEDFACESET");
    Expect.equal(meshes > 0 && meshes < schedule.filter(e -> e.operations.length > 0).length, true);
    final rivets = rivetCount(data == original ? before : resized);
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
