import materia.arch.RainwaterReview;
import materia.building.HousingCost;
import materia.building.HousingCost.HousingPrices;
import materia.building.delivery.HousingTakeoff;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

function review(source:String):Array<Array<String>> {
  final rows = RainwaterReview.csv(FramingPipeline.load(source, extensions: MepAuthoring.extensions()).unwrap(),
    materia.codes.pt.Rainfall.regionA()).unwrap().trim().split("\n");
  _ = rows.shift();
  return [for (row in rows) row.split(",")];
}

function status(rows:Array<Array<String>>, id:String, type:String):String {
  final row = rows.find(r -> r[0] == type && r[1] == id) ?? throw Exception('Missing $type $id');
  return row[row.length - 1];
}

@:test function roofWaterGuttersAndDownpipesClearTheRaft():Void {
  final rows = review(HouseFiles.source("housing-t2.hxon"));
  Expect.equal(rows.length, 4);
  final gutters = rows.filter(r -> r[0] == "gutter");
  Expect.equal(gutters.length, 2);
  for (row in gutters) {
    Expect.equal(row[2], "54.801");
    Expect.equal(row[row.length - 1], "OK");
  }
  final downpipes = rows.filter(r -> r[0] == "downpipe");
  Expect.equal(downpipes.length, 2);
}

@:test function capacitiesFollowTheReferenceFormulas():Void {
  function near(actual:Float, expected:Float):Void Expect.that(Math.abs(actual - expected) < 0.001);
  // 146 x 68.6 mm of water, hydraulically long, then the same channel at up to 50 depths.
  near(RainwaterReview.gutterCapacity(146, 68.6, 11019), 2.2149);
  near(RainwaterReview.gutterCapacity(146, 68.6, 3000), 2.5981);
  near(RainwaterReview.downpipeCapacity(76), 5.1892);
  near(RainwaterReview.drainCapacity(103.6, 10, 80), 5.9034);
}

@:test function reviewFlagsUndersizedGuttersAndCloseDownpipes():Void {
  final source = HouseFiles.source("housing-t2.hxon");
  final small = review(source.replace("gutterDepth = 100mm", "gutterDepth = 70mm"));
  Expect.equal(status(small, "f9/1", "gutter"), "REVIEW");
  final close = review(source.replace("downpipeGap = 100mm", "downpipeGap = 25mm"));
  Expect.equal(status(close, "f9/1", "downpipe"), "REVIEW");
}

@:test function downpipeGapsStayOutside():Void {
  final source = HouseFiles.source("housing-t2.hxon");
  Expect.that(FramingPipeline.load(source.replace("downpipeGap = 100mm", "downpipeGap = -1mm"),
    extensions: MepAuthoring.extensions()).isErr());
}

@:test function rainwaterGuttersAreMeasuredAndPriced():Void {
  final m = HousingTakeoff.read(HouseFiles.load("housing-t2.hxon")).unwrap();
  Expect.equal(m.get("downpipes"), 2.0);
  Expect.that(m.get("gutter_m") > 20.0);
  final rates = HousingPrices.parse(HousingPrices.defaults()).unwrap();
  Expect.that(HousingCost(m, rates).get("self_house") > 120000.0);
}
