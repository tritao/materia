import materia.arch.Plan;
import materia.bim.geometry.LiveModel;
import materia.bim.ifc.BuildingIfc;
import std.test.Expect;

@:test function installationBelongsToTheFillingAndRetainsItsBody():Void {
  final plan = Plan.load(Embed.text("../fixtures/installation.hxon")).unwrap();
  final live = LiveModel(plan.building);
  defer live.close();
  final lines = BuildingIfc.encode(live).split("\n");
  final window = lines.find(line -> line.contains("=IFCWINDOW(")) ?? throw Exception("Missing window");
  final ref = window.split("=")[0];
  Expect.that(window.split(",")[6].startsWith("#"));
  final group = lines.find(line -> line.contains("=IFCRELAGGREGATES(") && line.contains("," + ref + ",("))
    ?? throw Exception("Window lost its installation components");
  final items = lines.filter(line -> line.contains("=IFCBUILDINGELEMENTPART(") && line.contains("b1/installation/d3/"));
  Expect.equal(items.length, 19);
  for (part in items) {
    final id = part.split("=")[0];
    Expect.that(group.contains(id + ",") || group.contains(id + ")"));
  }
}
