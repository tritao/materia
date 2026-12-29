import materia.arch.MaterialLibrary;
import materia.arch.Plan;
import materia.material.MaterialProperties;
import std.test.Expect;

@:test function sharedMaterials():Void {
  final plan = Plan.load(Embed.text("../../examples/materials.hxon")).unwrap();
  final roof = plan.building.roofs[0].layers[0].layer;
  final deck = plan.levels[0].slabs[0].layers[0];
  final wood = deck.layer.definition;
  if (wood == null) throw Exception("Missing material");
  Expect.that(roof.definition == wood && plan.levels[0].walls[0].assembly.layers[2].definition == wood);
  Expect.equal(MaterialProperties.rgb(wood), 0xD2A977);
  Expect.equal(MaterialProperties.massKg(wood, deck.volume), 2850.0);
  Expect.equal(MaterialLibrary.users(plan, "f7"), 3);
  Expect.that(MaterialLibrary.remove(plan, "f7").isErr());
  final next = MaterialLibrary.save(plan, "f7", "Fir", "#af7D40", 500.5).unwrap();
  Expect.equal(next.building.roofs[0].layers[0].layer.material, "Fir");
  final fir = next.levels[0].walls[0].assembly.layers[2].definition;
  if (fir == null) throw Exception("Missing edited material");
  Expect.equal(MaterialProperties.rgb(fir), 0xaf7D40);
  Expect.equal(fir.physical.density, 500.5);
  Expect.equal(next.building.roofs[0].shapeKey(), plan.building.roofs[0].shapeKey());
  Expect.equal(wood.name, "Softwood");
}

@:test function materialLifecycle():Void {
  final original = Plan.load(Embed.text("../../examples/layered-roof.hxon")).unwrap();
  final created = MaterialLibrary.save(original, "", "Oak", "#AB8765", 650).unwrap();
  final id = created.binding.value.material[0].header.id ?? "";
  final linked = MaterialLibrary.assign(created, "e3", id).unwrap();
  Expect.equal(linked.building.roofs[0].layers[0].layer.material, "Oak");
  Expect.that(MaterialLibrary.assign(created, "e3", "no_such_material").isErr());
  Expect.that(MaterialLibrary.assign(created, "e2", id).isErr());
  final detached = MaterialLibrary.assign(linked, "e3", "").unwrap();
  final cleaned = MaterialLibrary.remove(detached, id).unwrap();
  Expect.equal(Plan.load(cleaned.binding.document.source).unwrap().building.roofs[0].layers[0].layer.material,
    "Timber deck");
  Expect.that(MaterialLibrary.save(original, "", "Oak", "#00FGaa", 600).isErr());
  Expect.that(MaterialLibrary.save(original, "", "Oak", "#000000", -1).isErr());
}

@:test function materialExpressions():Void {
  final source = Embed.text("../../examples/materials.hxon").replace("density = 475", "density = 400 + 75 /* keep */");
  final plan = Plan.load(source).unwrap();
  Expect.that(MaterialLibrary.save(plan, "f7", "Fir", "#123456", 700).isErr());
  final edited = MaterialLibrary.save(plan, "f7", "Fir", "#123456", 475).unwrap();
  Expect.that(edited.binding.document.source.contains("400 + 75 /* keep */"));
  Expect.that(Plan.load(source.replace("400 + 75", "0")).isErr());
  Expect.that(Plan.load(source.replace("#D2A977", "bad")).isErr());
}

@:test function sharedCatalog():Void {
  final plan = Plan.load(Embed.text("../../examples/materials.hxon")).unwrap();
  final linked = MaterialLibrary.assign(plan, "e3", "plywood-birch").unwrap();
  final next = MaterialLibrary.assign(linked, "e9", "plywood-birch").unwrap();
  final layer = next.building.roofs[0].layers[0].layer;
  final plywood = layer.definition;
  if (plywood == null) throw Exception("Missing catalog definition");
  Expect.that(plywood == next.levels[0].slabs[0].layers[0].layer.definition);
  Expect.that(plywood.routerCutting != null);
  Expect.equal(layer.material, "Birch plywood");
  Expect.equal(MaterialProperties.massKg(plywood, 1e9), 680.0);
  Expect.equal(MaterialLibrary.users(next, plywood.id), 2);
  Expect.equal(next.binding.value.material.length, 4);
  Expect.that(MaterialLibrary.remove(next, plywood.id).isErr());
  Expect.that(MaterialLibrary.save(next, plywood.id, "Override", "#123456", 100).isErr());
  final loaded = Plan.load(next.binding.document.source).unwrap();
  Expect.equal(loaded.levels[0].slabs[0].layers[0].layer.material, plywood.name);
  Expect.that(MaterialLibrary.assign(loaded, "e3", "unknown-catalog-entry").isErr());
}

@:test function scopedMaterialLinks():Void {
  final source = Embed.text("../../examples/materials.hxon");
  final plan = Plan.load(source).unwrap();
  final shared = MaterialLibrary.assign(plan, "e3", "catalog:plywood-birch").unwrap();
  final local = MaterialLibrary.assign(shared, "e9", "project:f7").unwrap();
  Expect.that(local.binding.document.source.contains('"catalog:plywood-birch"'));
  Expect.that(local.binding.document.source.contains('"project:f7"'));
  Expect.equal(MaterialLibrary.users(local, "project:f7"), 2);
  Expect.that(MaterialLibrary.remove(local, "f7").isErr());
  Expect.that(MaterialLibrary.assign(plan, "e3", "catalog:f7").isErr());
  Expect.that(MaterialLibrary.assign(plan, "e3", "project:plywood-birch").isErr());
  final legacy = Plan.load(local.binding.document.source.replace("catalog:plywood-birch", "plywood-birch")).unwrap();
  final schedule = materia.bim.core.QuantitySchedule(legacy.building);
  Expect.equal(schedule.summarize(materia.bim.core.QuantityQuery(material: "catalog:plywood-birch")).rows.length, 1);
  Expect.equal(schedule.summarize(materia.bim.core.QuantityQuery(material: "project:f7")).rows.length, 1);
}
