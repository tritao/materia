import archkit.Plan;
import bimkit.IfcReader;
import bimkit.geometry.LiveModel;
import bimkit.ifc.BuildingIfc;
import framingkit.ResolvedFraming;
import framingkit.authoring.FramingAuthoring;
import std.test.Expect;

/** Each input crashed the JIT while the floor anchors were gathered. */
@:test function floorFoundationExportsConcreteAndEveryAnchor():Void {
  for (input in [
    Embed.text("../../../../framingkit/examples/lattice-foundation.hxon"),
    // The walls anchor to the framed floor. The roof cassettes take most of a minute and do not reach the foundation.
    Embed.text("../../../../framingkit/examples/roof-to-foundation.hxon").split('  roof "')[0] + "}"
  ]) {
    final plan = Plan.load(input, FramingAuthoring.extension()).unwrap();
    final framing = ResolvedFraming(plan.building);
    final floor = framing.floors[0];
    Expect.that(floor.foundations.length > 0);
    final live = LiveModel(plan.building);
    defer live.close();
    final document = IfcReader.parse(BuildingIfc.encode(live)).unwrap();
    Expect.equal(document.schema(), "IFC4");
    Expect.equal([for (issue in document.validate()) issue.message].join("\n"), "");

    final concrete = document.elements.filter(e -> e.name == "Drilled floor foundation");
    Expect.equal(concrete.length, 1);
    final anchors = document.elements.filter(e -> e.predefinedType == "ANCHORBOLT");
    Expect.equal(anchors.length, floor.foundations.length);
    for (a in floor.foundations) {
      final guid = bimkit.IfcExporter.guidFor('archkit:${plan.building.id}:anchor:${a.id}');
      final element = document.elementByGlobalId(guid) ?? throw Exception('Missing anchor ${a.id}');
      Expect.equal(element.name, a.description());
    }
    // Anchors with the same gauge and gap share one mesh.
    final keys:Array<String> = [];
    for (a in floor.foundations) {
      if (!keys.contains(a.key())) keys.push(a.key());
    }
    final meshes:Array<String> = [];
    for (entity in document.entitiesOfType("IFCMECHANICALFASTENER")) {
      final mesh = '${entity.args[6]}';
      if (anchors.exists(a -> a.entityId == entity.id) && !meshes.contains(mesh)) meshes.push(mesh);
    }
    Expect.equal(meshes.length, keys.length);
  }
}
