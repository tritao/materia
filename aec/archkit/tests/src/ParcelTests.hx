import archkit.Plan;
import archkit.Survey;
import std.test.Expect;
import terrainkit.Terrain.Vertex;

function rectangle():Array<Vertex> return [
  new Vertex(0, 0, 0),
  new Vertex(10000, 0, 0),
  new Vertex(10000, 8000, 0),
  new Vertex(0, 8000, 0)
];

@:test function propertySetbacks():Void {
  final plan = Plan.load(Embed.text("../../examples/ridge-plot.hxon")).unwrap();
  final site = plan.building.terrain ?? throw new Exception("Missing terrain");
  final initial = site.parcel ?? throw new Exception("Missing example parcel");
  Expect.equal(initial.boundary.areaM2, 135.0);
  Expect.that(Math.abs(initial.buildable.areaM2 - 76.65) < 1e-8);
  final copied = Survey.setParcel(plan, Survey.propertyOutline(site)).unwrap();
  Expect.equal(copied.building.terrain?.parcel?.boundary?.areaM2 ?? -1, 157.0);
  Expect.that(Survey.propertyOutline(site).length < site.boundary.length);
  final p = Survey.setParcel(plan, rectangle()).unwrap();
  final q = Survey.setParcel(p, rectangle(), 0, 2000).unwrap();
  final r = Survey.setParcel(q, rectangle(), 1, 1000).unwrap();
  final saved = Plan.load(r.binding.document.source).unwrap();
  final ground = saved.building.terrain ?? throw new Exception("Missing survey");
  final plot = ground.parcel ?? throw new Exception("Missing parcel");
  Expect.equal(plot.boundary.areaM2, 80.0);
  Expect.equal(plot.buildable.areaM2, 54.0);
  Expect.equal(ground.areaM2, site.areaM2);
  Expect.equal(ground.faces.length, site.faces.length);
  Expect.equal(ground.boundary.length, site.boundary.length);
  final reversed = rectangle();
  reversed.reverse();
  final updated = Survey.setParcel(saved, reversed).unwrap();
  final other = updated.building.terrain?.parcel ?? throw new Exception("Missing reversed parcel");
  Expect.equal(other.buildable.areaM2, 54.0);
  Expect.equal(other.setbacks[2], 2000.0);
  Expect.that(Survey.setParcel(saved, rectangle(), 2, 6000).isErr());
  Expect.that(Survey.setParcel(saved, rectangle(), 1, -1).isErr());
  Expect.that(Survey.setParcel(saved, []).unwrap().building.terrain?.parcel == null);
}

@:test function propertyCorners():Void {
  final p = rectangle();
  Expect.that(terrainkit.Parcel.create([p[0], p[2], p[1], p[3]], [0.0, 0.0, 0.0, 0.0]).isErr());
  final l = [p[0], p[1], new Vertex(10000, 4000, 0), new Vertex(4000, 4000, 0), new Vertex(4000, 8000, 0), p[3]];
  final plot = terrainkit.Parcel.create(l, [for (_ in l) 1000.0]).unwrap();
  Expect.equal(plot.buildable.areaM2, 24.0);
  Expect.that(terrainkit.Parcel.create(l, [for (_ in l) 2100.0]).isErr());
}
