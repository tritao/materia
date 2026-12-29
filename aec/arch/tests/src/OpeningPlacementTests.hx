import materia.arch.OpeningSchedule;
import materia.arch.OpeningSchedule.OpeningQuery;
import materia.arch.OpeningSpec;
import materia.arch.OpeningTypes;
import materia.arch.Plan;
import std.test.Expect;

@:test function placeRepeatedTypedOpenings():Void {
  final plan = Plan.load(Embed.text("../../examples/opening-types.hxon")).unwrap();
  final window = OpeningSpec.resolve(plan, false, "e5").unwrap();
  Expect.equal(window.width, 1500);
  Expect.equal(window.sill, 900);
  Expect.that(OpeningSpec.resolve(plan, true, "e5").isErr());
  Expect.that(OpeningSpec.resolve(plan, false, "missing").isErr());
  Expect.that(window.place(plan, "c4", 2100).isErr());
  Expect.that(window.place(plan, "c4", 9000).isErr());
  final first = window.place(plan, "c4", 4000).unwrap();
  final next = window.place(first, "c4", 7800).unwrap();
  final users = OpeningTypes.library(next).entries[1].users;
  Expect.equal(users.length, 6);
  for (user in users) {
    if (user.labels[0] == "Window") {
      Expect.that(user.field("width") == null && user.field("height") == null && user.field("sill") == null);
      Expect.equal(OpeningTypes.typeId(user), "e5");
    }
  }
  final resized = next.setLength("e5", "width", 1400).unwrap();
  Expect.that(window.place(resized, "c4", 100).isErr());
  final loaded = Plan.load(resized.binding.document.source).unwrap();
  final schedule = OpeningSchedule(loaded, OpeningQuery("windows", "20", "none"));
  Expect.equal(schedule.count, 4);
  for (row in schedule.lines) Expect.equal(row.width, 1400);
}

@:test function placeOnGeneratedWall():Void {
  final plan = Plan.load(Embed.text("../../examples/opening-types.hxon")).unwrap();
  final door = OpeningSpec.resolve(plan, true, "e4").unwrap();
  final wall = plan.levels[0].walls.find(w -> w.owner == "a1" && w.face == "west");
  if (wall == null) throw Exception("Missing west wall");
  final next = door.place(plan, wall.id, 500).unwrap();
  Expect.equal(OpeningTypes.library(next).entries[0].users.length, 3);
  final tall = OpeningTypes.define(plan, "door", "Tall", 900, 5000).unwrap();
  final spec = OpeningSpec.choices(tall, true)[2];
  Expect.that(spec.place(tall, wall.id, 500).isErr());
  Expect.equal(OpeningSpec.individual(false).width, 1200);
}

@:test function exactOpeningReferences():Void {
  for (width in [900, 901]) {
    final position = materia.arch.OpeningPosition(6000, width, 1250);
    for (end in [false, true]) {
      for (centre in [false, true]) {
        final distance = position.distance(end, centre);
        Expect.equal(position.offset(distance, end, centre).unwrap(), 1250);
        Expect.that(position.offset(distance + 0.5, end, centre).isErr());
      }
    }
    Expect.that(position.offset(100, false, true).isErr());
    Expect.that(position.offset(6000, true, false).isErr());
  }
  final odd = materia.arch.OpeningPosition(6000, 901, 1250);
  Expect.equal(odd.distance(true, true), 4299.5);
  Expect.equal(odd.offset(1000.5, true, true).unwrap(), 4549);
}
