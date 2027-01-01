import materia.building.HousingCost;
import materia.building.HousingCost.HousingPrices;
import materia.building.delivery.HousingTakeoff;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

@:test function pataiasCatalogueRejectsBrokenOffers():Void {
  final template = HousingPrices.defaults();
  Expect.equal(HousingPrices.parse(template).unwrap().rows.length, 78);
  for (invalid in [
    template.replace("3.96", ""),
    template.replace("3.96", "3.96 EUR"),
    template.replace("3.96", "-1"),
    template.replace("wall_kg", "roof_kg"),
    template.replace("PT01", "PT02"),
    template.split("PT50")[0]
  ]) {
    Expect.that(HousingPrices.parse(invalid).isErr());
  }
}

@:test function pataiasComparisonMeasuresBothSnapshots():Void {
  final source = HouseFiles.source("housing-t2.hxon");
  final baseline = HousingTakeoff.read(FramingPipeline.load(source,
    extensions: MepAuthoring.extensions()).unwrap()).unwrap();
  final variantSource = source.replace("width = 1200mm\n    height = 1200mm\n    sill = 1050mm",
    "width = 1000mm\n    height = 1200mm\n    sill = 1050mm")
    .replace("depth = 2400mm\n      wallGap = 76mm", "depth = 1800mm\n      wallGap = 76mm");
  Expect.that(variantSource != source);
  final variant = HousingTakeoff.read(FramingPipeline.load(variantSource,
    extensions: MepAuthoring.extensions()).unwrap()).unwrap();
  final rates = HousingPrices.parse(HousingPrices.defaults()).unwrap();
  final original = HousingCost(baseline, rates);
  final current = HousingCost(variant, rates);
  Expect.that(Math.abs(baseline.get("steel_kg") - 2673.367) < 0.01);
  Expect.that(variant.get("steel_kg") > baseline.get("steel_kg"));
  Expect.that(current.hours < original.hours);
  Expect.that(current.get("self_house") < original.get("self_house"));
  Expect.that(current.csv(baseline).contains("11.34,9.18,-2.16"));
  final offer = HousingPrices.parse(HousingPrices.defaults().replace("3.96", "4.96")).unwrap();
  final revised = HousingCost(variant, offer);
  Expect.that(revised.get("kit") > current.get("kit"));
  Expect.that(original.get("kit") > 14000.0);
}
