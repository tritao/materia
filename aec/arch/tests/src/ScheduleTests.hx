import materia.arch.Plan;
import materia.arch.Schedules;
import materia.bim.core.QuantityQuery;
import materia.bim.core.QuantitySchedule;
import std.test.Expect;

@:test function namedMaterialSchedule():Void {
  final plan = Plan.load(Embed.text("../../examples/layered-roof.hxon")).unwrap();
  final saved = Schedules.create(plan, "Roof layers",
    QuantityQuery(level: "10", category: Roofs, assembly: "e2")).unwrap();
  final restored = Plan.load(saved.binding.document.source).unwrap();
  final s = restored.binding.value.schedule[0];
  final id = s.header.id ?? "";
  Expect.equal(s.category, "roof");
  Expect.equal(QuantitySchedule(restored.building).summarize(Schedules.query(s)).rows.length, 3);
  final renamed = Schedules.update(restored, id, "Floors", QuantityQuery(category: Slabs)).unwrap();
  Expect.equal(renamed.binding.value.schedule[0].header.id ?? "", id);
  final copy = Schedules.duplicate(renamed, id).unwrap();
  Expect.equal(copy.binding.value.schedule.length, 2);
  Expect.that(copy.binding.value.schedule[1].header.id != id);
  Expect.that(Schedules.create(copy, " floors ", QuantityQuery()).isErr());
  Expect.equal(Schedules.remove(copy, id).unwrap().binding.value.schedule.length, 1);
}

@:test function scheduleColumnsAndValidation():Void {
  final source = Embed.text("../../examples/materials.hxon");
  final plan = Plan.load(source).unwrap();
  final roof = plan.binding.value.schedule[0];
  final summary = QuantitySchedule(plan.building).summarize(Schedules.query(roof));
  Expect.equal(summary.total.elements.length, 1);
  final csv = materia.arch.QuantityExport.csv(summary, roof.columns);
  Expect.that(csv.startsWith("Key,Material ID,Name,Roof projected (m2),Roof surface (m2),Volume (m3),Mass (kg),Status"));
  for (bad in ['category = "unknown"', 'groupBy = "name"', 'type = "doors"', 'material = "f7"'])
    Expect.that(Plan.load(source.replace('category = "roof"', bad)).isErr());
  Expect.that(Plan.load(source.replace('"projected", "surface"', '"mass"')).isErr());
  Expect.that(Plan.load(source.replace('"projected", "surface"', '"unknown"')).isErr());
  Expect.that(Schedules.update(plan, "f2a", "Missing", QuantityQuery(level: "a00")).isErr());
  final changed = Schedules.update(plan, "f2a", "Empty", QuantityQuery(category: Decks)).unwrap();
  final missing = changed.binding.value.schedule[0];
  Expect.equal(QuantitySchedule(changed.building).summarize(Schedules.query(missing)).rows.length, 0);
  Expect.equal(missing.columns.join(","), roof.columns.join(","));
}

@:test function scheduleFollowsModel():Void {
  final plan = Plan.load(Embed.text("../../examples/materials.hxon")).unwrap();
  final saved = Schedules.create(plan, 'Deck "A"',
    QuantityQuery(category: Slabs, material: "project:f7")).unwrap();
  final edited = saved.setLength("a1", "width", 9000).unwrap();
  final reopened = Plan.load(edited.binding.document.source).unwrap();
  final deck = reopened.binding.value.schedule.find(s -> s.header.labels[0] == 'Deck "A"');
  if (deck == null) throw Exception("Lost schedule after a room edit");
  final query = Schedules.query(deck);
  Expect.equal(QuantitySchedule(saved.building).summarize(query).total.netLayerM2, 40.0);
  Expect.equal(QuantitySchedule(reopened.building).summarize(query).total.netLayerM2, 45.0);
  Expect.that(Schedules.remove(reopened, "a1").isErr());
  Expect.that(Schedules.create(plan, " ", query).isErr());
}
