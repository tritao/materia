import materia.arch.OpeningSchedule;
import materia.arch.OpeningSchedule.OpeningQuery;
import materia.arch.Plan;
import materia.arch.Schedules;
import std.test.Expect;

@:test function openingSchedules():Void {
  final plan = Plan.load(Embed.text("../../examples/opening-schedules.hxon")).unwrap();
  final doors = OpeningSchedule(plan, OpeningQuery("doors"));
  Expect.equal(doors.count, 2);
  Expect.equal(doors.lines.length, 3);
  Expect.equal(doors.lines[0].swing, "out");
  Expect.equal(doors.lines[1].hinge, "end");
  Expect.equal(doors.lines[1].wall, "c2");
  Expect.that(Math.abs(doors.total.area - 3.99) < 1e-8);
  final sizes = OpeningQuery("windows", groupBy: "size");
  final windows = OpeningSchedule(plan, sizes);
  Expect.equal(windows.count, 4);
  Expect.equal(windows.lines[3].name, "1500 x 1200 (3)");
  Expect.that(Math.abs(windows.total.area - 10.8) < 1e-8);
  final csv = windows.csv(["name", "sill", "area"]);
  Expect.that(csv.contains('"d5","West",900,1.8') && csv.contains('"Total (4)",,10.8'));
  final sheet = materia.arch.Sheets.compose(plan, "f3").unwrap();
  Expect.that(materia.drawing.SheetSvg.render(sheet).unwrap().contains("1500 x 1200 (3)"));
  final upper = OpeningSchedule(plan, OpeningQuery("windows", "20", "none"));
  Expect.equal(upper.lines[0].tag, "W03");
  Expect.equal(upper.lines[1].tag, "W04");
  Expect.that(upper.csv(["tag", "name"]).contains('"d5","W03","West"'));
  Expect.equal(OpeningSchedule.cell(doors.total, "tag"), "");
  final svg = materia.drawing.SheetSvg.render(sheet).unwrap();
  final preview = materia.arch.Preview.svg(plan);
  for (tag in ["D01", "D02", "W01", "W02", "W03", "W04"]) {
    Expect.equal(svg.split(">" + tag + "<").length, 3);
    Expect.that(preview.contains(">" + tag + "<"));
  }
  final tags = materia.arch.OpeningTag.layout(plan, plan.levels[0], 0, 500, 0.06);
  Expect.equal(tags.length, 4);
  for (t in tags) {
    Expect.that(t.contains(t.x, t.y) && !t.contains(t.x + t.width, t.y));
    Expect.equal(plan.openingTag(t.id), t.text);
  }
  Expect.equal(materia.arch.OpeningTag.layout(plan, plan.levels[0], 0, 500, 0.001).length, 0);
  final resized = plan.setLength("d2", "width", 1600).unwrap();
  final updated = OpeningSchedule(resized, sizes);
  Expect.equal(updated.lines[3].name, "1600 x 1200 (3)");
  Expect.that(Schedules.remove(plan, "f1").isErr());
}

@:test function savedOpeningSchedules():Void {
  final plan = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final windows = OpeningSchedule(plan, OpeningQuery("windows", "10", "none"));
  Expect.equal(windows.count, 2);
  Expect.equal(windows.lines.length, 2);
  final saved = Schedules.saveOpenings(plan, "", "Glazing", OpeningQuery("windows")).unwrap();
  final id = saved.binding.value.schedule[0].header.id ?? "";
  final next = Schedules.saveOpenings(saved, id, "Pane sizes", OpeningQuery("windows", "10", "size")).unwrap();
  final item = Plan.load(next.binding.document.source).unwrap().binding.value.schedule[0];
  Expect.equal(item.level ?? "", "10");
  Expect.equal(item.groupBy, "size");
  Expect.that(Schedules.saveOpenings(next, id, "Doors", OpeningQuery("doors")).isErr());
  Expect.that(Schedules.saveOpenings(plan, "", "Bad", OpeningQuery("doors", groupBy: "use")).isErr());
}

@:test function persistentOpeningMarks():Void {
  final source = Embed.text("../../examples/opening-schedules.hxon");
  final base = Plan.load(source).unwrap();
  final removed = materia.arch.Authoring.remove(base, "d1").unwrap();
  final kept = Plan.load(removed.binding.document.source).unwrap();
  Expect.equal(kept.openingTag("d3"), "D02");
  Expect.equal(base.binding.document.source, source);
  final inserted = materia.arch.Authoring.opening(kept, "c1", "door", 500, 1000, 2100).unwrap();
  Expect.equal(inserted.openingTag("d3"), "D02");
  Expect.equal(OpeningSchedule(inserted, OpeningQuery("doors")).lines[0].tag, "D01");
  final marked = materia.arch.Authoring.openingOption(kept, "d5", "mark", Text("W-101")).unwrap();
  Expect.that(materia.arch.Authoring.openingOption(marked, "d3", "mark", Text("w-101")).isErr());
  Expect.that(Plan.load(source.replace("along = 2m", "mark = \"X\" along = 2m")).isErr());
  final numbered = materia.arch.OpeningMarks.renumber(marked, "10").unwrap();
  Expect.equal(numbered.openingTag("d3"), "D01");
  Expect.equal(numbered.openingTag("d5"), "W-101");
  Expect.equal(numbered.openingTag("d6"), "W04");
  final moved = materia.arch.OpeningMarks.move(numbered, "d3", -800, 400).unwrap();
  final saved = Plan.load(moved.binding.document.source).unwrap();
  final tags = materia.arch.OpeningTag.layout(saved, saved.levels[0], 0, 500, 0.06);
  final tag = tags.find(t -> t.id == "d3");
  Expect.that(tag != null && tag.leader && tag.x == tag.anchorX - 48 && tag.y == tag.anchorY - 24);
  Expect.that(materia.arch.Preview.svg(saved).contains(">W-101<"));
  Expect.that(materia.arch.Sheets.compose(saved, "f3").isOk());
  Expect.that(!materia.arch.OpeningMarks.move(saved, "d3", 0, 0).unwrap().marks.moved("d3"));
}

@:test function openingTotals():Void {
  final source = Embed.text("../../examples/opening-types.hxon");
  final plan = Plan.load(source).unwrap();
  final q = OpeningQuery("windows", groupBy: "summary");
  final totals = OpeningSchedule(plan, q);
  Expect.equal(totals.lines.length, 2);
  final common = totals.lines[0];
  Expect.equal(common.quantity, 3);
  Expect.equal(common.references, "d2, d5, d6");
  Expect.equal(common.tag, "W01, W03, W04");
  Expect.equal(common.specification, "Studio #e5");
  Expect.equal(OpeningSchedule.cell(common, "area"), "5.4");
  Expect.equal(totals.lines[1].quantity, 1);
  Expect.equal(totals.total.quantity, 4);
  final csv = totals.csv(OpeningSchedule.displayColumns(q));
  Expect.that(csv.contains('Opening IDs,Qty,Tag') && csv.contains('"d2, d5, d6",3,"W01, W03, W04"'));
  Expect.equal(OpeningSchedule.displayColumns(q, ["name", "tag"]).join(","), "quantity,name,tag");
  final hinged = source.replace('windowType "Studio" #e5 {', 'windowType "Studio" #e5 { operation = "casement"')
    .replace('along = 6m type = "e5"', 'along = 6m type = "e5" hinge = "end"');
  final casements = OpeningSchedule(Plan.load(hinged).unwrap(), q);
  Expect.equal(casements.lines.length, 3);
  Expect.equal(casements.lines[0].operation, "casement");
  final floor = OpeningSchedule(plan, OpeningQuery("windows", "20", "summary"));
  Expect.equal(floor.lines.length, 1);
  Expect.equal(floor.lines[0].quantity, 2);
  final saved = Schedules.saveOpenings(plan, "f2", "Window totals", q).unwrap();
  final reopened = Plan.load(saved.binding.document.source).unwrap();
  final svg = materia.drawing.SheetSvg.render(materia.arch.Sheets.compose(reopened, "f3").unwrap()).unwrap();
  Expect.that(svg.contains(">Qty<") && svg.contains(">W01, W03, W04<"));
  final resized = materia.arch.OpeningTypes.overrideDimension(reopened, "d2", "width", 1300).unwrap();
  Expect.equal(OpeningSchedule(resized, q).lines.length, 3);
  for (field in ['sill = 800mm', 'operation = "sliding"']) {
    final changed = Plan.load(source.replace('along = 6m type = "e5"', 'along = 6m type = "e5" ' + field)).unwrap();
    Expect.equal(OpeningSchedule(changed, q).lines.length, 3);
  }
  final doors = OpeningQuery("doors", groupBy: "summary");
  final same = source.replace('width = 1m\n      swing = "out"', 'hinge = "end"');
  Expect.equal(OpeningSchedule(Plan.load(same).unwrap(), doors).lines[0].quantity, 2);
  final handed = same.replace('along = 500mm\n      type = "e4"\n      hinge = "end"',
    'along = 500mm\n      type = "e4"\n      hinge = "start"');
  Expect.equal(OpeningSchedule(Plan.load(handed).unwrap(), doors).lines.length, 2);
}
