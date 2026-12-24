import archkit.Plan;
import archkit.RoomNumbering;
import archkit.RoomSchedule.RoomQuery;
import std.test.Expect;

@:test function previewRoomNumbers():Void {
  final source = Embed.text("../../examples/rooms.hxon")
    .replace('number = "G01" ', '').replace('"G02"', '"g01"').replace('"G03"', '" G01 "')
    .replace('number = "101"', 'number = ""').replace('use = "service"', 'use = "room"');
  final plan = Plan.load(source).unwrap();
  final preview = new RoomNumbering(plan, new RoomQuery());
  Expect.equal(preview.count, 5);
  Expect.equal(preview.proposed, 2);
  Expect.that(preview.check("a1")?.proposal == "G02");
  Expect.that(preview.check("b1")?.proposal == "101");
  Expect.that(preview.check("a2")?.problem == "Duplicate g01");
  Expect.that(preview.check("a3")?.problem == "Duplicate G01 · Unclassified use");
  final updated = preview.apply(plan).unwrap();
  Expect.equal(updated.roomNumber("a1"), "G02");
  Expect.equal(updated.roomNumber("a2"), "g01");
  Expect.equal(updated.roomNumber("b1"), "101");
  Expect.equal(plan.binding.document.source, source);
  Expect.that(preview.apply(updated).isErr());
  Expect.equal(new RoomNumbering(updated, new RoomQuery()).proposed, 0);
  final filtered = new RoomNumbering(plan, new RoomQuery(use: "public"));
  Expect.equal(filtered.proposed, 1);
  Expect.equal(filtered.apply(plan).unwrap().roomNumber("b1"), "");
}

@:test function numberExpressions():Void {
  final source = Embed.text("../../examples/rooms.hxon")
    .replace('number = "G01"', 'number = ""').replace('number = "G02"', 'number = space.id_a1.number');
  final plan = Plan.load(source).unwrap();
  final preview = new RoomNumbering(plan, new RoomQuery());
  Expect.equal(preview.proposed, 1);
  Expect.that(preview.check("a2")?.proposal == "");
  Expect.that(preview.apply(plan).isErr());
  Expect.equal(plan.binding.document.source, source);
}

@:test function numberBasementAndGround():Void {
  final source = Embed.text("../../examples/rooms.hxon")
    .replace("elevation = 0m", "elevation = -3.2m").replace("elevation = 3.2m", "elevation = 0m")
    .replace('number = "G02" ', '').replace('number = "101" ', '').replace('number = "102" ', '');
  final plan = Plan.load(source).unwrap();
  final preview = new RoomNumbering(plan, new RoomQuery(groupBy: "none"));
  final updated = preview.apply(plan).unwrap();
  Expect.equal(updated.roomNumber("a2"), "B1-01");
  Expect.equal(updated.roomNumber("b1"), "G02");
  Expect.equal(updated.roomNumber("b2"), "G04");
  Expect.equal(new RoomNumbering(updated, new RoomQuery()).count, 0);
}
