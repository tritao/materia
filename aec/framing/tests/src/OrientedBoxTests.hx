import materia.framing.OrientedBox;
import materia.framing.ResolvedFraming;
import materia.framing.authoring.FramingPipeline;
import std.test.Expect;

@:test function joistsFillTheFloorDepth():Void {
  final building = FramingPipeline.load(Embed.text("../../examples/floor.hxon")).unwrap().building;
  final slab = building.storeys[0].slabs[0];
  final base = slab.base(building.storeys[0].elevation);
  final joists = OrientedBox.steel(ResolvedFraming(building)).filter(b -> b.id.contains("/joist/"));
  Expect.that(joists.length > 0);
  for (b in joists) {
    Expect.equal(b.centre.z - b.reach().z, base * 1.0);
    Expect.equal(b.centre.z + b.reach().z, base * 1.0 + slab.thickness);
  }
}
