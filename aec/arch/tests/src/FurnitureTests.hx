import materia.arch.Authoring;
import materia.arch.Plan;
import std.test.Expect;

@:test function furnitureStaysRelativeAndOutOfRoomAreas():Void {
  final base = Embed.text("../../examples/rooms.hxon");
  final source = base.replace('x = 4m\n      width = 6m\n      depth = 4m\n    }',
    'x = 4m\n      width = 6m\n      depth = 4m\n      furniture "Desk" #f10 { x = 1m y = 500mm width = 2m depth = 800mm role = "storage" }\n    }');
  final plan = Plan.load(source).unwrap();
  final desk = plan.levels[0].spaces[1].furniture[0];
  Expect.equal(desk.bounds.x, 5000);
  Expect.equal(desk.bounds.y, 500);
  Expect.equal(plan.usableAreaM2(), Plan.load(base).unwrap().usableAreaM2());
  Expect.equal(Authoring.remove(plan, "f10").unwrap().levels[0].spaces[1].furniture.length, 0);
  final copy = Authoring.storey(plan, "10", true).unwrap();
  final duplicate = copy.levels[2].spaces[1].furniture[0];
  Expect.equal(duplicate.role, "storage");
  Expect.that(duplicate.bounds.id != desk.bounds.id);
  Expect.equal(duplicate.bounds.x, desk.bounds.x);
  Expect.that(Plan.load(source.replace("x = 1m", "x = 5m")).isErr());
  Expect.that(Plan.load(source.replace('furniture "Desk"',
    'furniture "Box" #f11 { x = 1500mm y = 700mm width = 1m depth = 1m } furniture "Desk"')).isErr());
}
