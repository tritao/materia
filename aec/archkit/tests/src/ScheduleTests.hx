import archkit.MaterialSchedules;
import archkit.Plan;
import bimkit.core.QuantityQuery;
import bimkit.core.QuantitySchedule;
import std.test.Expect;

@:test function namedMaterialSchedule():Void {
  final plan = Plan.load(Embed.text("../../examples/layered-roof.hxon")).unwrap();
  final saved = MaterialSchedules.create(plan, "Roof layers",
    new QuantityQuery(level: "10", category: Roofs, assembly: "e2")).unwrap();
  final restored = Plan.load(saved.binding.document.source).unwrap();
  final s = restored.binding.value.schedule[0];
  final id = s.header.id ?? "";
  Expect.equal(s.category, "roof");
  Expect.equal(new QuantitySchedule(restored.building).summarize(MaterialSchedules.query(s)).rows.length, 3);
  final renamed = MaterialSchedules.update(restored, id, "Floors", new QuantityQuery(category: Slabs)).unwrap();
  Expect.equal(renamed.binding.value.schedule[0].header.id ?? "", id);
  final copy = MaterialSchedules.duplicate(renamed, id).unwrap();
  Expect.equal(copy.binding.value.schedule.length, 2);
  Expect.that(copy.binding.value.schedule[1].header.id != id);
  Expect.that(MaterialSchedules.create(copy, " floors ", new QuantityQuery()).isErr());
  Expect.equal(MaterialSchedules.remove(copy, id).unwrap().binding.value.schedule.length, 1);
}

@:test function scheduleColumnsAndValidation():Void {
  final source = Embed.text("../../examples/materials.hxon");
  final plan = Plan.load(source).unwrap();
  final roof = plan.binding.value.schedule[0];
  final summary = new QuantitySchedule(plan.building).summarize(MaterialSchedules.query(roof));
  Expect.equal(summary.total.elements.length, 1);
  final csv = archkit.QuantityExport.csv(summary, roof.columns);
  Expect.that(csv.startsWith("Key,Material ID,Name,Roof projected (m2),Roof surface (m2),Volume (m3),Mass (kg),Status"));
  for (bad in ['category = "unknown"', 'groupBy = "name"', 'type = "doors"', 'material = "f7"'])
    Expect.that(Plan.load(source.replace('category = "roof"', bad)).isErr());
  Expect.that(Plan.load(source.replace('"projected", "surface"', '"mass"')).isErr());
  Expect.that(Plan.load(source.replace('"projected", "surface"', '"unknown"')).isErr());
  Expect.that(MaterialSchedules.update(plan, "f2a", "Missing", new QuantityQuery(level: "a00")).isErr());
  final changed = MaterialSchedules.update(plan, "f2a", "Empty", new QuantityQuery(category: Decks)).unwrap();
  final missing = changed.binding.value.schedule[0];
  Expect.equal(new QuantitySchedule(changed.building).summarize(MaterialSchedules.query(missing)).rows.length, 0);
  Expect.equal(missing.columns.join(","), roof.columns.join(","));
}

@:test function scheduleFollowsModel():Void {
  final plan = Plan.load(Embed.text("../../examples/materials.hxon")).unwrap();
  final saved = MaterialSchedules.create(plan, 'Deck "A"',
    new QuantityQuery(category: Slabs, material: "project:f7")).unwrap();
  final edited = saved.setLength("a1", "width", 9000).unwrap();
  final reopened = Plan.load(edited.binding.document.source).unwrap();
  final deck = reopened.binding.value.schedule.find(s -> s.header.labels[0] == 'Deck "A"');
  if (deck == null) throw new Exception("Lost schedule after a room edit");
  final query = MaterialSchedules.query(deck);
  Expect.equal(new QuantitySchedule(saved.building).summarize(query).total.netLayerM2, 40.0);
  Expect.equal(new QuantitySchedule(reopened.building).summarize(query).total.netLayerM2, 45.0);
  Expect.that(MaterialSchedules.remove(reopened, "a1").isErr());
  Expect.that(MaterialSchedules.create(plan, " ", query).isErr());
}
