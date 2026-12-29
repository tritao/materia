import materia.framing.ResolvedFraming;
import materia.framing.SteelFraming;
import materia.framing.WallSheathing;
import materia.framing.authoring.FramingPipeline;
import std.test.Expect;

@:test function baseSupportsAndMatchingOperations():Void {
  final floor = Embed.text("../../examples/wall-floor.hxon");
  final slab = Embed.text("../../examples/foundation.hxon");
  for (input in [
    floor,
    floor.replace("south", "west").replace("north", "east"),
    floor.replace("C90S41", "C150S41"),
    floor.replace('floorProfile =', 'latticePattern = "WARREN" floorProfile ='),
    slab
  ]) {
    final plan = FramingPipeline.load(input).unwrap();
    final frame = ResolvedFraming(plan.building);
    Expect.equal(frame.anchors.length, input == slab ? 4 : 8);
    final csv = SteelFraming.machiningSchedule(plan.building);
    Expect.equal(csv, SteelFraming.machiningSchedule(plan.building, frame));
    for (a in frame.anchors) {
      Expect.equal(csv.split('"' + a.id + '"').length, a.concrete() ? 2 : 3);
      Expect.equal(WallSheathing.takeoff(plan.building).contains(a.description()), true);
    }
  }
  for (bad in [
    slab.replace("180mm", "90mm"),
    slab.replace("500mm", "0mm"),
    slab.replace('= "foundation"', '= "floor"'),
    floor.replace('= "floor"', '= "foundation"')
  ]) {
    Expect.equal(FramingPipeline.load(bad).isErr(), true);
  }
  Expect.equal(ResolvedFraming(FramingPipeline.load(slab.replace('= "foundation"', '= "none"')).unwrap().building)
    .anchors
    .length, 0);
}
