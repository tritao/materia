import materia.arch.DimensionLock;
import materia.arch.OpeningAlignment;
import materia.arch.Plan;
import std.test.Expect;

@:test function releaseFromDriver():Void {
  final base = Plan.load(Embed.text("../../examples/opening-types.hxon")).unwrap();
  final linked = OpeningAlignment.link(base, "d6", "d4").unwrap();
  final rules = linked.constraints();
  final key = rules.entries("d4")[0].id;
  Expect.equal(rules.entries("d6")[0].id, key);
  Expect.that(rules.positionConflict("d4") == null);
  Expect.that(rules.positionConflict("d6") != null);
  Expect.that(rules.release("d4").isErr());
  final released = rules.release(key).unwrap();
  Expect.equal(released.constraints().entries("d6").length, 0);
  Expect.equal(released.constraints().entries("d4").length, 0);
  Expect.equal(rules.entries("d6").length, 1);
  final reopened = Plan.load(released.binding.document.source).unwrap();
  final moved = reopened.setLength("d4", "along", 1300).unwrap();
  final cuts = [for (wall in moved.levels[1].walls) for (cut in wall.openings) if (cut.id == "d6") cut.along];
  Expect.equal(cuts.join(","), "5750");
}

@:test function releaseOneLockOnly():Void {
  final base = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final locked = DimensionLock.pin(base, 0, "a7", "opening", true).unwrap();
  final both = DimensionLock.pin(locked, 0, "a7", "offset", true).unwrap();
  final rules = both.constraints();
  Expect.equal(rules.entries("a7").length, 2);
  final released = rules.release(rules.entries("a7")[1].id).unwrap();
  Expect.that(DimensionLock.pinned(released, "a7", "opening"));
  Expect.that(released.setLength("a7", "along", 1200).isOk());
  Expect.that(released.setLength("a7", "width", 800).isErr());
}

@:test function releaseRoomAlignmentAfterPropagation():Void {
  final base = Plan.load(Embed.text("../../examples/stack.hxon")).unwrap();
  final linked = materia.arch.Alignment.link(base, "a1", North, "a0", North).unwrap();
  final moved = linked.setLength("a0", "depth", 3500).unwrap();
  final rules = moved.constraints();
  final key = rules.entries("a1")[0].id;
  Expect.equal(rules.entries("a0")[0].id, key);
  final released = rules.release(key).unwrap();
  final independent = released.setLength("a0", "depth", 3200).unwrap();
  Expect.equal(independent.levels[1].spaces[0].depth, 3500);
  Expect.equal(independent.constraints().entries("a1").length, 0);
}

@:test function releaseFromMiddleOfArray():Void {
  final base = materia.arch.Authoring.wall(materia.arch.Authoring.template("Empty").unwrap(), "10",
    {x: 0, y: 0, ex: 0, ey: 6000}, "e0").unwrap();
  final plan = materia.arch.Authoring.openingArray(base, base.levels[0].walls[0].id,
    materia.arch.OpeningSpec.individual(true),
    3).unwrap();
  final cuts = plan.levels[0].walls[0].openings;
  final rules = plan.constraints();
  final key = rules.entries(cuts[1].id)[0].id;
  final released = rules.release(key).unwrap();
  for (i in 0...cuts.length) {
    Expect.equal(rules.entries(cuts[i].id)[0].id, key);
    Expect.equal(released.constraints().entries(cuts[i].id).length, 0);
    Expect.equal(released.levels[0].walls[0].openings[i].along, cuts[i].along);
  }
}
