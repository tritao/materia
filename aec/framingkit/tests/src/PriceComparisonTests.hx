import archkit.HousingCost;
import archkit.HousingCost.HousingPrices;
import archkit.HousingMeasures;
import archkit.Plan;
import archkit.PriceComparison;
import archkit.PriceComparison.DeliveredOffer;
import archkit.PriceComparison.ProductComparison;
import archkit.PriceList;
import std.test.Expect;
import std.time.DateTime;

/** The chosen offer, or an empty name. */
function chosen(product:ProductComparison, local:Bool):String {
  final best = product.best(local);
  return best == null ? "" : best.offer.name();
}

function near(actual:Float, expected:Float):Void Expect.that((actual - expected).abs() < 0.0001,
  '$actual, not $expected');

@:test function deliveredCostChargesEveryStep():Void {
  final list = PriceList.load(Embed.text("../../examples/price-list.hxon")).unwrap();
  final window = list.product[2];

  // Shop price with VAT: 4 × 246 / 1.23 = 800, plus 80 delivery, plus 23%.
  final local = DeliveredOffer.price(window.offer[0], 4, 1, 23, false);
  near(local.goods, 800);
  near(local.vat, 202.4);
  near(local.total(), 1082.4);

  // Dollars are divided by the rate. Five is the minimum, although four are needed.
  final imported = DeliveredOffer.price(window.offer[1], 4, 1.25, 23, false);
  Expect.equal(imported.packs, 5);
  near(imported.goods, 400);
  near(imported.freight, 400);
  near(imported.duty, 80);
  near(imported.total(), 1082.4);
  near(imported.unit(), 270.6);

  // A part pack is a whole pack, and an exact number of packs stays exact.
  final board = list.product[0].offer[0];
  Expect.equal(DeliveredOffer.price(board, 3.1, 1, 23, false).packs, 2);
  Expect.equal(DeliveredOffer.price(board, 0.3 * 10, 1, 23, false).packs, 1);
}

@:test function priceListRejectsUnusableOffers():Void {
  final source = Embed.text("../../examples/price-list.hxon");
  function rejects(from:String, to:String):Void {
    Expect.that(source.contains(from), from);
    Expect.that(PriceList.load(source.replace(from, to)).isErr(), to);
  }
  rejects("perEuro = 1.25", "perEuro = 0");
  rejects('"USD" {', '"CNY" {');
  rejects("pack = 15", "pack = 0");
  rejects("price = 36.3", "price = -36.3");
  rejects('country = "ES"', 'country = "Spain"');
  rejects("2026-12-12", "12/12/2026");
  rejects('product = "paint"', 'product = "varnish"');
  rejects('cost = "PT22"', 'cost = "PT32"');
  rejects("count = 4", "");
  rejects("count = 4", "count = 4 per = 1");
  rejects('labour = 24 basis = "Invented split"', 'labour = 24 basis = ""');
}

@:test function comparisonUsesHouseQuantities():Void {
  final source = Embed.text("../../examples/price-list.hxon");
  final house = Plan.load(Embed.text("../../examples/housing-t2-m3.hxon")).unwrap();
  final cost = new HousingCost(HousingMeasures.read(house).unwrap(),
    HousingPrices.parse(HousingPrices.defaults()).unwrap());
  final today = DateTime.parseIso("2026-12-24").unwrap();
  function compare(text:String):Result<PriceComparison, String>
    return PriceComparison.read(PriceList.load(text).unwrap(), cost, today);
  final result = compare(source).unwrap();

  // The allowance still matches the catalogue and splits without a remainder.
  final lining = result.lines[0];
  near(lining.allowance, 7514.75);
  near(lining.labour + lining.materials(), lining.allowance);
  near(lining.contracted, lining.materials() * 1.06 / 1.23);

  // The cheaper 2021 price loses to a current one but is used when nothing else is left.
  final boards = result.products[0];
  near(boards.need, lining.quantity * 1.1);
  Expect.equal(chosen(boards, true), "Standard board, 3 m²");
  Expect.that(!lining.local.old && lining.local.missing.length == 0);
  final stale = compare(source.replace('date = "2026-12-10" freight', 'date = "2020-12-10" freight')).unwrap();
  Expect.equal(chosen(stale.products[0], true), "Standard board, old list");
  Expect.that(stale.lines[0].local.old);

  // An import without freight and duty is listed but never compared as a delivered price.
  Expect.equal(chosen(boards, false), "");
  Expect.equal(lining.imported.missing.length, 2);
  Expect.that(result.report().contains("delivery missing"));

  // The cheapest window does not fit, so the comparison skips it.
  final windows = result.products[2];
  Expect.equal(chosen(windows, true), "PVC window");
  Expect.equal(chosen(windows, false), "Aluminium window");
  near(windows.need, 4);
  near(result.lines[1].materials(), 6.12 * 400);
  near(result.lines[1].local.total, 1082.4);
  near(result.lines[1].imported.total, 1082.4);

  Expect.that(compare(source.replace('cost = "PT22"', 'cost = "PT99"')).isErr());
  Expect.that(compare(source.replace("labour = 100", "labour = 501")).isErr());
  Expect.that(compare(source.replace("2026-12-12", "2027-12-12")).isErr());
}
