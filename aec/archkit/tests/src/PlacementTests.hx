import archkit.Plan;
import archkit.Survey;
import std.test.Expect;

function near(a:Float, b:Float):Void {
  if (!a.isFinite() || Math.abs(a - b) > 0.00001) throw new Exception('Expected $b, got $a');
}

@:test function placeOnSurvey():Void {
  final plan = Plan.load(Embed.text("../../examples/ridge-plot.hxon")).unwrap();
  final site = plan.building.terrain ?? throw new Exception("Missing terrain");
  final moved = Survey.place(plan, 1200, -400, 32.5, 101200).unwrap();
  final saved = Plan.load(moved.binding.document.source).unwrap();
  final ground = saved.building.terrain ?? throw new Exception("Missing terrain");
  near(ground.frame.easting, site.frame.easting + 1200);
  near(ground.frame.northing, site.frame.northing - 400);
  near(ground.frame.degrees, 32.5);
  near(ground.frame.datum, 101200);
  near(ground.areaM2, site.areaM2);
  for (i in 0...ground.vertices.length) {
    final p = ground.vertices[i], q = site.points[i];
    near(ground.frame.east(p.x, p.y), q.easting);
    near(ground.frame.north(p.x, p.y), q.northing);
    near(ground.frame.datum + p.z, q.elevation);
  }
  for (i in 0...site.faces.length) {
    final a = site.faces[i], b = ground.faces[i];
    Expect.that(a.a == b.a && a.b == b.b && a.c == b.c);
  }
  final parcel = ground.parcel ?? throw new Exception("Missing parcel");
  near(parcel.buildable.areaM2, 76.65);
  final changed = Survey.setParcel(saved, parcel.boundary.rings[0], 1, 1500).unwrap();
  final reset = Survey.place(changed, 0, 0, 0, 100600).unwrap();
  final plot = reset.building.terrain?.parcel ?? throw new Exception("Lost parcel");
  near(plot.buildable.areaM2, 73);
  near(plot.boundary.edges[0].a.x, -2500);
  near(plot.boundary.edges[0].a.y, -3000);
  Expect.that(Survey.place(plan, angle: 361).isErr());
  Expect.that(Survey.place(plan, x: 0.1).isErr());
}

@:test function placementCut():Void {
  final source = Embed.text("../../examples/raft-foundation.hxon");
  final flat = Survey.flat(Plan.load(source).unwrap()).unwrap();
  final site = flat.building.terrain ?? throw new Exception("Missing terrain");
  final plan = archkit.Authoring.foundationOption(flat, site.id, "excavate", Boolean(true)).unwrap();
  final work = plan.building.earthworks ?? throw new Exception("Missing excavation");
  final lifted = Survey.place(plan, floor: 100).unwrap();
  final revised = lifted.building.earthworks ?? throw new Exception("Missing excavation");
  near(work.cutM3 - revised.cutM3, work.excavationAreaM2 * 0.1);
  final shifted = Survey.place(plan, x: 5000).unwrap();
  Expect.that((shifted.building.earthworks?.outsideM2 ?? 0) > 0);
  Expect.that((shifted.building.earthworks?.cutM3 ?? 0) < work.cutM3);
}

@:test function placeSteppedStrips():Void {
  final plan = Plan.load(Embed.text("../../examples/stepped-strips.hxon")).unwrap();
  final original = plan.building.foundation ?? throw new Exception("Missing original strips");
  final uphill = Survey.place(plan, x: 1500).unwrap();
  final revised = uphill.building.foundation ?? throw new Exception("Missing moved strips");
  Expect.that(revised.volume() < original.volume());
  Expect.that(Survey.place(plan, x: 5000).isErr());
  final restored = Survey.place(uphill, x: 0).unwrap();
  near(restored.building.foundation?.volume() ?? 0, original.volume());
}

@:test function placeSurveyControls():Void {
  final plan = Plan.load(Embed.text("../../examples/raft-foundation.hxon")).unwrap();
  final source = Embed.text("../../examples/control.csv");
  final data = archkit.SurveyImport.read(plan, source, "control.csv").unwrap();
  data.anchor = "Origin";
  data.axis = "Axis";
  data.refresh();
  final initial = data.candidate ?? throw new Exception(data.error);
  final shifted = Survey.place(initial, 1000, 2000, -90).unwrap();
  final imported = archkit.SurveyImport.read(shifted, source, "control.csv").unwrap();
  final again = Survey.prepare(imported).unwrap();
  final site = again.building.terrain ?? throw new Exception("Lost survey");
  near(site.frame.degrees, -53.130102354156);
  near(site.frame.easting, 49999600);
  near(site.frame.northing, 100002200);
  near(site.placement.easting, 1000);
  near(site.placement.northing, 2000);
  final added = Survey.add(again, 250, 500).unwrap().binding.value.terrain[0].surveyPoint[6];
  near(added.easting.amount, 50000150);
  near(added.northing.amount, 100002300);
}
