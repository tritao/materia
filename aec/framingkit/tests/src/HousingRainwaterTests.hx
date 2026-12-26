import deliverykit.HousingCost;
import deliverykit.HousingCost.HousingPrices;
import deliverykit.HousingMeasures;
import archkit.RainwaterReview;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

function review(source:String):Array<Array<String>> {
  final rows = RainwaterReview.csv(FramingPipeline.load(source).unwrap(),
    codes.pt.Rainfall.regionA()).unwrap().trim().split("\n");
  _ = rows.shift();
  return [for (row in rows) row.split(",")];
}

function status(rows:Array<Array<String>>, id:String, type:String):String {
  final row = rows.find(r -> r[0] == type && r[1] == id) ?? throw new Exception('Missing $type $id');
  return row[row.length - 1];
}

@:test function roofWaterReachesTheChamberClearOfTheRaft():Void {
  final rows = review(Embed.text("../../examples/housing-t2-m3.hxon"));
  Expect.equal(rows.length, 9);
  for (row in rows) Expect.equal(row[row.length - 1], "OK");
  final gutters = rows.filter(r -> r[0] == "gutter");
  Expect.equal(gutters.length, 2);
  for (row in gutters) Expect.equal(row[2], "54.801");
  for (row in rows) if (row[11] != "") Expect.that(Float.parse(row[11]).unwrap() >= 100);
}

@:test function capacitiesFollowTheReferenceFormulas():Void {
  function near(actual:Float, expected:Float):Void Expect.that(Math.abs(actual - expected) < 0.001);
  // 146 x 68.6 mm of water, hydraulically long, then the same channel at up to 50 depths.
  near(RainwaterReview.gutterCapacity(146, 68.6, 11019), 2.2149);
  near(RainwaterReview.gutterCapacity(146, 68.6, 3000), 2.5981);
  near(RainwaterReview.downpipeCapacity(76), 5.1892);
  near(RainwaterReview.drainCapacity(103.6, 10, 80), 5.9034);
}

@:test function reviewFlagsUndersizedAndDisconnectedParts():Void {
  final source = Embed.text("../../examples/housing-t2-m3.hxon");
  final small = review(source.replace("gutterDepth = 100mm", "gutterDepth = 70mm"));
  Expect.equal(status(small, "f9/1", "gutter"), "REVIEW");
  final close = review(source.replace("downpipeGap = 100mm", "downpipeGap = 25mm"));
  Expect.equal(status(close, "f9/1", "downpipe"), "REVIEW");
  Expect.equal(status(close, "af206/2", "drain"), "REVIEW");
  // Shallow under a garden, then deep enough to undermine the raft edge.
  final shallow = review(source.replace("height = -505mm", "height = -480mm"));
  Expect.equal(status(shallow, "af207/2", "drain"), "REVIEW");
  final deep = review(source.replace("height = -569mm", "height = -600mm"));
  Expect.equal(status(deep, "af206/1", "gully"), "REVIEW");
  final flat = review(source.replace("height = -519mm", "height = -600mm"));
  Expect.equal(status(flat, "af207/3", "drain"), "REVIEW");
  final under = review(source.replace("dx = -1176mm\n    dy = 685mm", "dx = 824mm\n    dy = 685mm"));
  Expect.equal(status(under, "af207/3", "drain"), "REVIEW");
  final narrow = review(source.replace('system = "rain"\n    diameter = 110mm\n    path = ["af200"',
    'system = "rain"\n    diameter = 90mm\n    path = ["af200"'));
  Expect.equal(status(narrow, "af206/2", "drain"), "REVIEW");
}

@:test function rainDrainsDescendAndGapsStayOutside():Void {
  final source = Embed.text("../../examples/housing-t2-m3.hxon");
  Expect.that(FramingPipeline.load(source.replace("downpipeGap = 100mm", "downpipeGap = -1mm")).isErr());
  final uphill = FramingPipeline.load(source.replace("height = -519mm", "height = -500mm"));
  Expect.that(uphill.isErr() || HousingMeasures.read(uphill.unwrap()).isErr());
}

@:test function rainwaterIsPricedOutsideTheHouseSubtotal():Void {
  final m =
    HousingMeasures.read(FramingPipeline.load(Embed.text("../../examples/housing-t2-m3.hxon")).unwrap()).unwrap();
  Expect.that(Math.abs(m.get("rain_m") - 13.897575) < 0.00001);
  Expect.equal(m.get("rain_gullies"), 2.0);
  Expect.equal(m.get("rain_chambers"), 2.0);
  final rates = HousingPrices.parse(HousingPrices.defaults()).unwrap();
  Expect.equal(new HousingCost(m, rates).get("self_house"), 133012.16);
  final before =
    HousingMeasures.read(FramingPipeline.load(Embed.text("../../examples/housing-t2-m2.hxon")).unwrap()).unwrap();
  Expect.equal(before.get("rain_gullies") + before.get("rain_chambers"), 0.0);
}
