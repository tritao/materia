import materia.building.HousingCost;
import materia.building.HousingCost.HousingPrices;
import materia.building.delivery.HousingTakeoff;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

@:test function wallStudySeparatesSpacingReinforcementAndSection():Void {
  final prices = HousingPrices.parse(HousingPrices.defaults()).unwrap();
  final models = [for (source in [
    Embed.text("../../examples/housing-t2-r2.hxon"),
    Embed.text("../../examples/housing-t2-w1.hxon"),
    Embed.text("../../examples/housing-t2-w2.hxon"),
    Embed.text("../../examples/housing-t2-w3.hxon")
  ]) HousingTakeoff.read(FramingPipeline.load(source, extensions: MepAuthoring.extensions()).unwrap()).unwrap()];
  for (i in 0...models.length) {
    final m = models[i];
    Expect.equal(m.get("wall_members"), [251.0, 213.0, 227.0, 209.0][i]);
    Expect.equal(m.get("wall_profiles"), i == 3 ? 2.0 : 4.0);
    Expect.equal(m.get("wall_distinct_blanks"), [54.0, 43.0, 46.0, 42.0][i]);
    Expect.equal(m.get("wall_distinct_patterns"), [98.0, 87.0, 93.0, 83.0][i]);
    Expect.equal(m.get("reinforced_openings"), i == 2 ? 4.0 : 0.0);
    Expect.equal(m.get("wall_operations") + m.get("roof_operations"), m.get("operations"));
    Expect.equal(m.get("wall_rivets") + m.get("roof_rivets"), m.get("rivets"));
    Expect.that(Math.abs(m.get("exterior_kg") + m.get("partition_kg") - m.get("wall_kg")) < 1e-6);
    Expect.equal(m.get(i == 3 ? "eps_140_m2" : "eps_80_m2"), m.get("eps_m2"));
    Expect.that(Math.abs(m.get("standard_fill_m2") + m.get("exterior_fill_80_m2") - m.get("cavity_m2")) < 1e-6);
    final cost = HousingCost(m, prices);
    Expect.equal(cost.get("self_house"), [126710.31, 125544.59, 125802.22, 125926.43][i]);
    final offer = HousingPrices.parse(HousingPrices.defaults().replace("86.43", "96.43")).unwrap();
    final revised = HousingCost(m, offer);
    Expect.equal(cost.get("roof_package"), revised.get("roof_package"));
    Expect.equal(revised.get("wall_package") > cost.get("wall_package"), i == 3);
  }
  Expect.that(models[1].get("wall_kg") < models[2].get("wall_kg"));
  Expect.that(models[3].get("usable_m2") > models[1].get("usable_m2"));
}

@:test function wallStudyRejectsUnpricedEpsAndLowDoubledSill():Void {
  final source = Embed.text("../../examples/housing-t2-w1.hxon");
  final changed = source.replace('thickness = 80mm material = "cc4"', 'thickness = 100mm material = "cc4"');
  Expect.that(HousingTakeoff.read(FramingPipeline.load(changed,
    extensions: MepAuthoring.extensions()).unwrap()).isErr());
  Expect.that(FramingPipeline.load(source.replace('mark = "D02"', 'steelReinforced = true mark = "D02"'),
    extensions: MepAuthoring.extensions()).isErr());
}
