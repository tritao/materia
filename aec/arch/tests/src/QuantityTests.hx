import materia.arch.Plan;
import materia.arch.QuantityExport;
import materia.bim.core.QuantityQuery;
import materia.bim.core.QuantitySchedule;
import std.test.Expect;

@:test function quantitySchedule():Void {
  final plan = Plan.load(Embed.text("../../examples/materials.hxon")).unwrap();
  final schedule = QuantitySchedule(plan.building);
  final all = schedule.summarize();
  Expect.equal(all.rows.length, 4);
  Expect.equal(all.total.elements.length, 6);
  Expect.that(all.total.complete);
  final wood = schedule.summarize(QuantityQuery(level: "10", category: Slabs, assembly: "e8",
    material: "project:f7"));
  Expect.equal(wood.total.netLayerM2, 40.0);
  Expect.equal(wood.total.volumeM3, 6.0);
  Expect.equal(wood.total.knownKg, 2850.0);
  Expect.equal(schedule.summarize(QuantityQuery(category: Roofs, assembly: "e8")).rows.length, 0);
  Expect.equal(schedule.summarize(QuantityQuery(material: "project:f7")).rows[0].elements.length, 6);
  final next = materia.arch.MaterialLibrary.save(plan, "f7", '=Fir, "A"', "#af7D40", 500.5).unwrap();
  final updated = QuantitySchedule(next.building).summarize(QuantityQuery(category: Slabs,
    material: "project:f7"));
  Expect.equal(updated.total.knownKg, 3003.0);
  Expect.that(QuantityExport.csv(updated).contains('=Fir, ""A""'));
  Expect.equal(schedule.summarize(QuantityQuery(category: Slabs)).total.knownKg, 5010.0);
}

@:test function unlinkedQuantities():Void {
  final plan = Plan.load(Embed.text("../../examples/layered-roof.hxon")).unwrap();
  final summary = QuantitySchedule(plan.building).summarize();
  Expect.that(!summary.total.complete && summary.total.volumeM3 > 0);
  Expect.that(QuantityExport.csv(summary).contains(",,Unlinked"));
}

@:test function quantityGeometry():Void {
  final source = Embed.text("../../examples/materials.hxon");
  final plan = Plan.load(source).unwrap();
  final before = QuantitySchedule(plan.building);
  final narrower = Plan.load(source.replace("width = 3m\n      height", "width = 2m\n      height")).unwrap();
  final after = QuantitySchedule(narrower.building);
  final delta = after.summarize(QuantityQuery(category: Walls)).total.volumeM3
    - before.summarize(QuantityQuery(category: Walls)).total.volumeM3;
  Expect.that(Math.abs(delta - 1.4 * 0.21) < 1e-8);
  final roof = before.summarize(QuantityQuery(category: Roofs)).total;
  Expect.that(Math.abs(roof.volumeM3 * 1e9 - plan.building.roofs[0].volume()) < 0.01);
  final repeated = Plan.load(source.replace('material = "f9"', 'material = "f7"')).unwrap();
  final floor = QuantitySchedule(repeated.building).summarize(QuantityQuery(category: Slabs));
  Expect.equal(floor.rows.length, 1);
  Expect.equal(floor.rows[0].elements.length, 1);
  Expect.equal(floor.total.netLayerM2, 80.0);
  final second = materia.arch.Authoring.storey(plan, "10", true).unwrap();
  final both = QuantitySchedule(second.building);
  Expect.equal(both.summarize(QuantityQuery(category: Slabs)).total.elements.length, 2);
  Expect.equal(both.summarize(QuantityQuery(level: second.levels[1].id, category: Slabs)).total.elements.length, 1);
}

@:test function quantityFile():Void {
  final plan = Plan.load(Embed.text("../../examples/materials.hxon")).unwrap();
  final result = QuantitySchedule(plan.building).summarize(QuantityQuery(category: Slabs));
  Expect.that(QuantityExport.write(result, "drawing.hxon").isErr());
  final dir = std.fs.TempDir.create("quantity-test-").unwrap();
  defer dir.dispose();
  final path = dir.path.join("floor.csv");
  QuantityExport.write(result, path.toString()).unwrap();
  Expect.equal(std.fs.Files.readText(path).unwrap(), QuantityExport.csv(result));
}

@:test function quantityAreasAndFilters():Void {
  final source = Embed.text("../../examples/materials.hxon");
  final schedule = QuantitySchedule(Plan.load(source).unwrap().building);
  final query = QuantityQuery(category: Roofs, material: "project:f7");
  final wood = schedule.summarize(query).total;
  Expect.that(Math.abs(wood.netLayerM2 - wood.roofProjectedM2) < 1e-8);
  Expect.that(Math.abs(wood.roofSurfaceM2 - wood.roofProjectedM2 * Math.sqrt(1.16)) < 1e-8);
  Expect.equal(schedule.summarize(QuantityQuery(category: Walls)).total.roofSurfaceM2, 0.0);
  Expect.equal(schedule.summarize(QuantityQuery(level: "removed")).rows.length, 0);
  final flat = Plan.load(source.replace('form = "gable"', 'form = "flat"').replace("pitch = 40", "pitch = 0")).unwrap();
  final roof = QuantitySchedule(flat.building).summarize(query).total;
  Expect.that(Math.abs(roof.roofSurfaceM2 - roof.roofProjectedM2) < 1e-8);
  Expect.that(QuantityExport.csv(schedule.summarize(query)).contains("Roof projected (m2),Roof surface (m2)"));
}

@:test function quantityValleyRoof():Void {
  final building = Plan.load(Embed.text("../../examples/valley.hxon")).unwrap().building;
  final row = QuantitySchedule(building).summarize(QuantityQuery(category: Roofs)).total;
  Expect.that(row.roofProjectedM2 > 0 && !row.complete);
  Expect.that(Math.abs(row.roofSurfaceM2 - row.roofProjectedM2 * Math.sqrt(1.16)) < 1e-7);
}
