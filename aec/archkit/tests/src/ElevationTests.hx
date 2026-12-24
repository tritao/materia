import archkit.NamedElevation;
import archkit.Plan;
import bimkit.core.Orthographic;
import std.test.Expect;

@:test function exteriorOpenings():Void {
  final model = Plan.load(Embed.text("../../examples/house.hxon")).unwrap().building;
  final front = new Orthographic(model, Exterior(South));
  Expect.equal(front.pick(1200, 1000) ?? "", "d1");
  Expect.equal(front.pick(4000, 1000) ?? "", "d2");
  Expect.equal(front.pick(4000, 899) ?? "", "c1");
  Expect.equal(front.pick(4000, 2300) ?? "", "c1");
  final rear = new Orthographic(model, Exterior(North));
  Expect.that(rear.pick(-1200, 1000) != "d1" && rear.pick(-4000, 1000) != "d2");
  Expect.equal(rear.left, -front.right);
  Expect.equal(rear.right, -front.left);
  final east = new Orthographic(model, Exterior(East));
  Expect.equal(east.pick(1700, 1100) ?? "", "d3");
  final west = new Orthographic(model, Exterior(West));
  Expect.that(west.pick(-1700, 1100) != "d3");
  Expect.equal(east.right, -west.left);
}

@:test function exteriorFraming():Void {
  final model = Plan.load(Embed.text("../../examples/framing.hxon")).unwrap().building;
  final front = new Orthographic(model, Exterior(South));
  Expect.equal(front.pick(500, 1400) ?? "", "c1");
  Expect.equal(front.pick(2000, 3100) ?? "", "b1");
  Expect.equal(front.pick(2000, 3500) ?? "", "slab-a1");
  Expect.that(front.pick(2000, 1500) == null);
  Expect.equal(new Orthographic(model, Exterior(North)).pick(-500, 1400) ?? "", "c4");
  Expect.equal(new Orthographic(model, Exterior(East)).pick(500, 1400) ?? "", "c3");
  Expect.equal(new Orthographic(model, Exterior(West)).pick(-5500, 1400) ?? "", "c4");
}

@:test function elevationLifecycle():Void {
  final plan = Plan.load(Embed.text("../../examples/framing.hxon")).unwrap();
  final saved = NamedElevation.save(plan, null, "Entry", South).unwrap();
  final id = NamedElevation.list(saved)[0].id;
  final revised = NamedElevation.save(saved, id, 'Rear "A"', North).unwrap();
  final reopened = Plan.load(revised.binding.document.source).unwrap();
  final view = NamedElevation.find(reopened, id);
  Expect.that(view != null && view.side == North && view.name == 'Rear "A"');
  Expect.that(NamedElevation.save(saved, null, "Entry", West).isErr());
  Expect.that(NamedElevation.save(saved, null, " ", East).isErr());
  Expect.that(Plan.load(saved.binding.document.source.replace('from = "south"', 'from = "up"')).isErr());
  Expect.that(NamedElevation.remove(saved, "d1").isErr());
  Expect.equal(NamedElevation.list(NamedElevation.remove(reopened, id).unwrap()).length, 0);
  final moved = archkit.RoomResize.move(saved, "a0", East, 11000).unwrap();
  Expect.equal(NamedElevation.list(moved)[0].id, id);
}
