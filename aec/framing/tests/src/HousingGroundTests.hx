import materia.building.HousingCost;
import materia.building.HousingCost.HousingPrices;
import materia.building.delivery.HousingFloor;
import materia.building.delivery.HousingTakeoff;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

function closeGround(actual:Float, expected:Float):Void Expect.that(Math.abs(actual - expected) < 1e-6);

@:test function groundStudyChangesWorkingSpaceOnly():Void {
  final prices = HousingPrices.parse(HousingPrices.defaults()).unwrap();
  final models = [
    Embed.text("../../examples/housing-t2-w1.hxon"),
    Embed.text("../../examples/housing-t2-g0.hxon"),
    Embed.text("../../examples/housing-t2-g1.hxon")
  ];
  for (i in 0...models.length) {
    final m = HousingTakeoff.read(FramingPipeline.load(models[i],
      extensions: MepAuthoring.extensions()).unwrap()).unwrap();
    closeGround(m.get("raft_mat_m3"), 17.7408);
    closeGround(m.get("raft_edge_m3"), 6.768);
    closeGround(m.get("raft_m3"), m.get("raft_mat_m3") + m.get("raft_edge_m3"));
    closeGround(m.get("floor_insulation_m3"), m.get("floor_m2") * 0.08);
    closeGround(m.get("screed_m3"), m.get("floor_m2") * 0.055);
    closeGround(m.get("tile_adhesive_m3"), m.get("tile_m2") * 0.004);
    closeGround(m.get("skirting_m2"), 5.536);
    Expect.equal(m.keys.contains("excavation_m3"), i > 0);
    if (i > 0) {
      closeGround(m.get("outside_survey_m2"), 0);
      closeGround(m.get("excavation_m3"), i == 1 ? 38.0466 : 33.5016);
      closeGround(m.get("backfill_m3"), i == 1 ? 13.5378 : 8.9928);
      closeGround(m.get("soil_balance_m3"), m.get("raft_m3"));
    }
    final c = HousingCost(m, prices);
    Expect.equal(c.get("foundation_package"), 16396.49);
    Expect.equal(c.get("floor_package"), 8042.78);
    Expect.equal(c.get("ground_package"), 24439.27);
    Expect.equal(c.get("self_house"), 125544.59);
  }
}

@:test function floorStockConservesNetArea():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/housing-t2-g1.hxon"),
    extensions: MepAuthoring.extensions()).unwrap();
  final rows = HousingFloor.cuts(plan).unwrap().trim().split("\n");
  rows.shift();
  for (axis in ["X", "Y"]) {
    for (batch in ["separate", "pooled"]) {
      var area = 0.0;
      final sheets:Map<String, Bool> = [];
      for (row in rows) {
        final f = row.split(",");
        if (f[0] != axis || f[1] != batch) continue;
        sheets.set(f[2] + "/" + f[3], true);
        final w = Float.parse(f[9]).unwrapOr(Math.NaN);
        final h = Float.parse(f[10]).unwrapOr(Math.NaN);
        Expect.that(Float.parse(f[7]).unwrapOr(Math.NaN) + w <= 1200
          && Float.parse(f[8]).unwrapOr(Math.NaN) + h <= 600);
        area += w * h;
      }
      final count = [for (id in sheets.keys()) id].length;
      Expect.equal(count, if (batch == "pooled")(if (axis == "Y") 123 else 126) else if (axis == "Y") 128 else 129);
      closeGround(area / 1e6, 84.82328);
    }
  }
}
