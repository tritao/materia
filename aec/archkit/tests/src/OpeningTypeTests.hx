import archkit.OpeningSchedule;
import archkit.OpeningSchedule.OpeningQuery;
import archkit.OpeningTypes;
import archkit.Plan;
import std.test.Expect;

@:test function typedOpenings():Void {
  final source = Embed.text("../../examples/opening-types.hxon");
  final plan = Plan.load(source).unwrap();
  final resized = plan.setLength("e5", "width", 1600).unwrap();
  final windows = new OpeningSchedule(resized, new OpeningQuery("windows", groupBy: "type"));
  Expect.equal(windows.count, 4);
  Expect.equal(windows.lines[0].width, 1600);
  Expect.equal(windows.lines[1].width, 3000);
  Expect.equal(windows.lines[1].sill, 600);
  Expect.equal(windows.lines[4].name, "Studio #e5 (4)");
  Expect.that(windows.csv(["name", "type", "width"]).contains('"West","Studio #e5",1600'));
  Expect.that(resized.binding.model.dependencies("window.id_d5.width").contains("windowType.id_e5.width"));
  final sheet = archkit.Sheets.compose(resized, "f3").unwrap();
  Expect.that(drawingkit.SheetSvg.render(sheet).unwrap().contains("Studio #e5"));
  Expect.that(plan.setLength("e5", "width", 3000).isErr());
  Expect.equal(plan.binding.document.source, source);
  final custom = OpeningTypes.overrideDimension(resized, "d2", "width", 1300).unwrap();
  final reset = OpeningTypes.overrideDimension(custom, "d2", "width", null).unwrap();
  Expect.equal(new OpeningSchedule(reset, new OpeningQuery("windows")).lines[0].width, 1600);
  final detached = OpeningTypes.assign(custom, "d2", "").unwrap().setLength("e5", "height", 1100).unwrap();
  Expect.equal(new OpeningSchedule(detached, new OpeningQuery("windows")).lines[0].height, 1200);
  Expect.that(OpeningTypes.assign(plan, "d1", "e5").isErr());
  Expect.that(Plan.load(source.replace('type = "e4"\n      width = 1m',
    'type = "ff"\n      width = 1m\n      height = 2m')).isErr());
  Expect.that(Plan.load(source.replace('type = "e5"', 'type = "e4"')).isErr());
}

@:test function promoteOpeningType():Void {
  final plan = Plan.load(Embed.text("../../examples/opening-schedules.hxon")).unwrap();
  final typed = OpeningTypes.create(plan, "d2", "Standard").unwrap();
  final id = typed.binding.value.windowType[0].header.id ?? "";
  final linked = OpeningTypes.assign(typed, "d5", id).unwrap();
  Expect.that(OpeningTypes.overrideDimension(linked, "d5", "width", null).isErr());
  final next = linked.setLength(id, "width", 1600).unwrap();
  final rows = new OpeningSchedule(next, new OpeningQuery("windows", groupBy: "none")).lines;
  Expect.equal(rows[2].width, 1600);
  Expect.equal(rows[3].width, 1600);
  final duplicate = archkit.Authoring.storey(next, "10", true).unwrap();
  final expanded = duplicate.setLength(id, "width", 1700).unwrap();
  final extra = new OpeningSchedule(expanded, new OpeningQuery("windows", expanded.levels[2].id, "none"));
  Expect.equal(extra.lines[0].width, 1700);
}
