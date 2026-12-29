import materia.arch.OpeningSchedule;
import materia.arch.OpeningSchedule.OpeningQuery;
import materia.arch.OpeningTypes;
import materia.arch.Plan;
import std.test.Expect;

@:test function typedOpenings():Void {
  final source = Embed.text("../../examples/opening-types.hxon");
  final plan = Plan.load(source).unwrap();
  final resized = plan.setLength("e5", "width", 1600).unwrap();
  final windows = OpeningSchedule(resized, OpeningQuery("windows", groupBy: "type"));
  Expect.equal(windows.count, 4);
  Expect.equal(windows.lines[0].width, 1600);
  Expect.equal(windows.lines[1].width, 3000);
  Expect.equal(windows.lines[1].sill, 600);
  Expect.equal(windows.lines[4].name, "Studio #e5 (4)");
  Expect.that(windows.csv(["name", "type", "width"]).contains('"West","Studio #e5",1600'));
  Expect.that(resized.binding.model.dependencies("window.id_d5.width").contains("windowType.id_e5.width"));
  final sheet = materia.arch.Sheets.compose(resized, "f3").unwrap();
  Expect.that(materia.drawing.SheetSvg.render(sheet).unwrap().contains("Studio #e5"));
  Expect.that(plan.setLength("e5", "width", 3000).isErr());
  Expect.equal(plan.binding.document.source, source);
  final custom = OpeningTypes.overrideDimension(resized, "d2", "width", 1300).unwrap();
  final reset = OpeningTypes.overrideDimension(custom, "d2", "width", null).unwrap();
  Expect.equal(OpeningSchedule(reset, OpeningQuery("windows")).lines[0].width, 1600);
  final detached = OpeningTypes.assign(custom, "d2", "").unwrap().setLength("e5", "height", 1100).unwrap();
  Expect.equal(OpeningSchedule(detached, OpeningQuery("windows")).lines[0].height, 1200);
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
  final rows = OpeningSchedule(next, OpeningQuery("windows", groupBy: "none")).lines;
  Expect.equal(rows[2].width, 1600);
  Expect.equal(rows[3].width, 1600);
  final duplicate = materia.arch.Authoring.storey(next, "10", true).unwrap();
  final expanded = duplicate.setLength(id, "width", 1700).unwrap();
  final extra = OpeningSchedule(expanded, OpeningQuery("windows", expanded.levels[2].id, "none"));
  Expect.equal(extra.lines[0].width, 1700);
}
