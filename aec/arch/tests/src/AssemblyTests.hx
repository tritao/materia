import materia.arch.AssemblyEdit;
import materia.arch.Plan;
import std.test.Expect;

@:test function assemblyAuthoring():Void {
  final plan = Plan.load(Embed.text("../../examples/roof.hxon")).unwrap();
  final added = AssemblyEdit.create(plan, "Warm roof", "Deck", 50).unwrap();
  final id = added.binding.value.assembly[1].header.id ?? "";
  final next = AssemblyEdit.add(added, id, "Insulation", 120).unwrap();
  final assigned = AssemblyEdit.assign(next, "c1", id).unwrap();
  final roof = assigned.building.roofs[0];
  Expect.equal(roof.spec.thickness, 170);
  final layer = roof.layers[1].layer.id;
  final edited = AssemblyEdit.edit(assigned, layer, "Wool", 150).unwrap();
  final named = AssemblyEdit.rename(edited, id, "Warm").unwrap();
  final moved = AssemblyEdit.move(named, id, layer, -1).unwrap();
  Expect.equal(moved.building.roofs[0].layers[0].layer.material, "Wool");
  Expect.equal(moved.building.roofs[0].layers[1].offset, 150.0);
  Expect.equal(moved.building.roofs[0].spec.assembly?.label ?? "", "Warm");
  final removed = AssemblyEdit.remove(moved, id, layer).unwrap();
  Expect.equal(removed.building.roofs[0].spec.thickness, 50);
  Expect.that(AssemblyEdit.remove(removed, id, roof.layers[0].layer.id).isErr());
  Expect.that(AssemblyEdit.add(added, id, "Bad", 0).isErr());
  Expect.equal(Plan.load(removed.binding.document.source).unwrap().building.roofs[0].spec.thickness, 50);
}

@:test function wallAssignments():Void {
  final plan = Plan.load(Embed.text("../../examples/layered-roof.hxon")).unwrap();
  final entry = AssemblyEdit.assign(plan, "b1", "e2").unwrap();
  Expect.equal(AssemblyEdit.current(entry, "b1"), "e2");
  Expect.that(entry.binding.document.byId("b2") != null);
  final wall = entry.levels[0].walls.find(w -> w.id != "b1");
  if (wall == null) throw Exception("Missing generated wall");
  final assigned = AssemblyEdit.assign(entry, wall.id, "e2").unwrap();
  Expect.equal(AssemblyEdit.users(assigned, "e2"), 3);
  final shared = AssemblyEdit.edit(assigned, "e4", "Wool", 160).unwrap();
  Expect.equal(shared.building.roofs[0].spec.thickness, 220);
  Expect.equal(AssemblyEdit.users(shared, "e0"), 2);
  final restored = AssemblyEdit.assign(shared, wall.id, "e0").unwrap();
  Expect.equal(AssemblyEdit.current(restored, wall.id), "e0");
  Expect.equal(AssemblyEdit.users(restored, "e0"), 3);
}

@:test function assemblyExpressions():Void {
  final p = Plan.load(Embed.text("../../examples/layered-roof.hxon").replace("140mm",
    "100mm + 40mm /* keep */")).unwrap();
  Expect.that(AssemblyEdit.edit(p, "e4", "Wool", 130).isErr());
  final renamed = AssemblyEdit.edit(p, "e4", "Wool", 140).unwrap();
  Expect.that(renamed.binding.document.source.contains("100mm + 40mm /* keep */"));
  final next = AssemblyEdit.move(p, "e2", "e4", 1).unwrap();
  Expect.that(next.binding.document.source.contains("100mm + 40mm /* keep */"));
  Expect.equal(next.building.roofs[0].layers[2].layer.id, "e4");
  final old = Plan.load(Embed.text("../../examples/roof.hxon").replace("thickness = 200mm",
    "thickness = 100mm + 100mm")).unwrap();
  Expect.that(AssemblyEdit.assign(old, "c1", "e0").isErr());
}
