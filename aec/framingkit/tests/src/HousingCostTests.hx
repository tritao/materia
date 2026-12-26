import deliverykit.HousingCost;
import deliverykit.HousingCost.HousingPrices;
import deliverykit.HousingMeasures;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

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
  ])
    Expect.that(HousingPrices.parse(invalid).isErr());
}

@:test function pataiasComparisonMeasuresBothSnapshots():Void {
  final source = Embed.text("../../examples/housing-t2.hxon");
  final baseline = HousingMeasures.read(FramingPipeline.load(source).unwrap()).unwrap();
  final variant =
    HousingMeasures.read(FramingPipeline.load(source.replace("width = 1200mm\n    height = 1200mm\n    sill = 1050mm",
    "width = 1000mm\n    height = 1200mm\n    sill = 1050mm")
    .replace("depth = 2400mm\n      surface", "depth = 1800mm\n      surface")).unwrap()).unwrap();
  final rates = HousingPrices.parse(HousingPrices.defaults()).unwrap();
  final original = new HousingCost(baseline, rates);
  final current = new HousingCost(variant, rates);
  Expect.equal(baseline.get("members"), 1027.0);
  Expect.equal(baseline.get("operations"), 7260.0);
  Expect.equal(baseline.get("rivets") + baseline.get("anchors"), 2286.0);
  Expect.equal(variant.get("members"), 1022.0);
  Expect.that(variant.get("steel_kg") > baseline.get("steel_kg"));
  Expect.equal(original.get("self_house"), 129359.38);
  Expect.equal(original.get("self_funding"), 174129.53);
  Expect.equal(original.get("hired_funding"), 179212.53);
  Expect.equal(original.get("net_self_saving"), -380.0);
  Expect.that(current.hours < original.hours);
  Expect.that(current.get("self_house") < original.get("self_house"));
  Expect.that(current.csv(baseline).contains("8.64,6.48,-2.16"));
  final offer = HousingPrices.parse(HousingPrices.defaults().replace("3.96", "4.96")).unwrap();
  final revised = new HousingCost(variant, offer);
  Expect.that(revised.get("kit") > current.get("kit"));
  Expect.that(revised.csv(baseline).contains("4.96,9031.94"));
  Expect.equal(original.get("kit"), 17906.94);
}
