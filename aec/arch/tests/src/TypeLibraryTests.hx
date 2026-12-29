import materia.arch.OpeningSchedule;
import materia.arch.OpeningSchedule.OpeningQuery;
import materia.arch.OpeningTypes;
import materia.arch.Plan;
import std.test.Expect;

@:test function manageOpeningTypes():Void {
  final source = Embed.text("../../examples/opening-types.hxon");
  final plan = Plan.load(source).unwrap();
  final library = OpeningTypes.library(plan);
  Expect.equal(library.entries.length, 2);
  Expect.equal(library.entries[0].users.length, 2);
  Expect.equal(library.entries[1].users.length, 4);
  Expect.that(library.remove("e4").isErr() && library.remove("e5").isErr());
  Expect.that(library.remove("e0").isErr() && library.duplicate("d1").isErr());
  final changed = OpeningTypes.update(plan, "e5", "Tall", 1600, 1400, 800).unwrap();
  final windows = OpeningSchedule(changed, OpeningQuery("windows", groupBy: "none"));
  Expect.equal(windows.lines[0].specification, "Tall #e5");
  Expect.equal(windows.lines[0].width, 1600);
  Expect.equal(windows.lines[1].width, 3000);
  Expect.equal(windows.lines[1].height, 1400);
  Expect.equal(windows.lines[1].sill, 600);
  Expect.that(OpeningTypes.update(plan, "e5", "Invalid", 3000, 1200, 900).isErr());
  Expect.equal(plan.binding.document.source, source);
  final copied = library.duplicate("e5").unwrap();
  final next = OpeningTypes.library(copied);
  final copy = next.entries[2];
  Expect.equal(copy.name, "Studio copy");
  Expect.equal(copy.users.length, 0);
  Expect.equal(next.entries[1].users.length, 4);
  final assigned = OpeningTypes.assign(copied, "d4", copy.id).unwrap();
  Expect.that(OpeningTypes.library(assigned).remove(copy.id).isErr());
  final removed = next.remove(copy.id).unwrap();
  Expect.equal(OpeningTypes.library(removed).entries.length, 2);
}

@:test function typeExpressionsAndPartitions():Void {
  final source = Embed.text("../../examples/opening-types.hxon")
    .replace("width = 1500mm", "width = doorType.id_e4.width + 600mm");
  final plan = Plan.load(source).unwrap();
  final copy = OpeningTypes.library(plan).duplicate("e5").unwrap();
  final id = OpeningTypes.library(copy).entries[2].id;
  Expect.that(copy.binding.model.dependencies("windowType.id_" + id + ".width").contains("doorType.id_e4.width"));
  Expect.that(OpeningTypes.update(copy, id, "Adjusted", 1800, 1200, 900).isErr());
  Expect.that(OpeningTypes.update(copy, id, "Adjusted", 1500, 1250, 900).isOk());
  final individual = OpeningTypes.assign(OpeningTypes.assign(plan, "d1", "").unwrap(), "d3", "").unwrap();
  Expect.that(OpeningTypes.library(individual).remove("e4").isErr());
  final shell = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final typed = OpeningTypes.create(shell, "a7", "Entry").unwrap();
  Expect.equal(OpeningTypes.library(typed).entries[0].users.length, 1);
}

@:test function newOpeningType():Void {
  final plan = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final defined = OpeningTypes.define(plan, "window", "Shopfront", 1600, 2000, 0).unwrap();
  final spec = OpeningTypes.library(defined).entries[0];
  Expect.equal(spec.users.length, 0);
  Expect.that(OpeningTypes.define(plan, "roof", "Invalid", 900, 2000).isErr());
  Expect.that(OpeningTypes.define(plan, "window", "Invalid", 900, 2000, -1).isErr());
  final assigned = OpeningTypes.assign(defined, "a8", spec.id).unwrap();
  final rows = OpeningSchedule(assigned, OpeningQuery("windows"));
  Expect.equal(rows.lines[0].sill, 0);
  Expect.equal(rows.lines[0].width, 1600);
}
