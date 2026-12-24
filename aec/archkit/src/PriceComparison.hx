package archkit;

import archkit.PriceList.CostLineInput;
import archkit.PriceList.OfferInput;
import archkit.PriceList.PriceListInput;
import archkit.PriceList.ProductInput;
import std.text.Numbers;
import std.time.DateTime;

/** One offer delivered for the whole house, in euros. Every offer goes through `price`. */
struct DeliveredOffer {
  public final offer:OfferInput;
  public final need:Float;
  public final packs:Int;
  public final goods:Float;
  public final freight:Float;
  public final duty:Float;
  public final vat:Float;
  public final old:Bool;

  public static function price(offer:OfferInput, need:Float, perEuro:Float, vat:Float, old:Bool):DeliveredOffer {
    final packs = Math.ceil(need / offer.pack - 1e-9).max(offer.minimum);
    final goods = packs * offer.price / (1 + offer.vat / 100) / perEuro;
    final freight = (offer.freight ?? 0) / perEuro;
    // Customs charges duty on the goods and their freight, then VAT on all three.
    final duty = (goods + freight) * (offer.duty ?? 0) / 100;
    return new DeliveredOffer(offer, need, packs, goods, freight, duty, (goods + freight + duty) * vat / 100, old);
  }

  public function total():Float return goods + freight + duty + vat;

  /** Cost of each unit the house needs, so leftover packs count. */
  public function unit():Float return total() / need;

  /** An import without its freight and duty looks cheap but has no delivered price. */
  public function usable():Bool
    return offer.suitable && (offer.local() || (offer.freight != null && offer.duty != null));

  public function flags():Array<String> {
    final result:Array<String> = [];
    if (!offer.suitable) result.push("does not fit");
    if (old) result.push(offer.date == "" ? "no date" : "old price");
    if (offer.freight == null) result.push("delivery missing");
    if (!offer.local() && offer.duty == null) result.push("duty missing");
    return result;
  }

  internal function beats(other:Null<DeliveredOffer>):Bool {
    if (other == null) return true;
    return old == other.old ? total() < other.total() : !old;
  }
}

struct ProductComparison {
  public final product:ProductInput;
  public final need:Float;
  public final offers:Array<DeliveredOffer>;

  /** Current prices win over old ones, then the lowest delivered total wins. */
  public function best(local:Bool):Null<DeliveredOffer> {
    var found:Null<DeliveredOffer> = null;
    for (entry in offers) if (entry.usable() && entry.offer.local() == local && entry.beats(found)) found = entry;
    return found;
  }
}

/** Material cost of one line from one market. `total` leaves out the `missing` products. */
struct LineOffer {
  public final total:Float;
  public final missing:Array<String>;
  public final old:Bool;
}

struct LineComparison {
  public final line:CostLineInput;
  public final quantity:Float;
  public final unit:String;
  public final allowance:Float;
  public final labour:Float;
  public final sundries:Float;
  public final contracted:Float;
  public final local:LineOffer;
  public final imported:LineOffer;

  public function materials():Float return allowance - labour - sundries;
}

/** Compares cost allowances with the best offers for the quantities of one house. */
class PriceComparison {
  public final list:PriceListInput;
  public final date:DateTime;
  public final products:Array<ProductComparison> = [];
  public final lines:Array<LineComparison> = [];

  function new(list:PriceListInput, date:DateTime) {
    this.list = list;
    this.date = date;
  }

  public static function read(list:PriceListInput, cost:HousingCost, date:DateTime):Result<PriceComparison, String> {
    final result = new PriceComparison(list, date);
    final needs:Map<String, Float> = [];
    for (line in list.line) {
      final price = cost.prices.rows.find(row -> row.id == line.cost);
      if (price == null) return Err('Unknown cost line ${line.cost}');
      if (line.labour + line.sundries > price.rate)
        return Err('${line.cost} splits more than its ${price.rate} allowance');
      final quantity = price.quantity(cost.measures);
      if (quantity == 0) continue;
      for (use in line.use) needs.set(use.product, (needs.get(use.product) ?? 0) + use.need(quantity));
    }
    for (product in list.product) {
      final need = needs.get(product.header.id ?? "") ?? 0;
      if (need > 0) result.products.push(try result.compare(product, need));
    }
    for (line in list.line) {
      final price = cost.prices.rows.find(row -> row.id == line.cost);
      final quantity = price?.quantity(cost.measures) ?? 0;
      if (price == null || quantity == 0) continue;
      final allowance = price.amount(cost.measures);
      final labour = HousingCost.money(quantity * line.labour);
      final sundries = HousingCost.money(quantity * line.sundries);
      final materials = allowance - labour - sundries;
      final contracted = line.contract ? materials * (100 + list.contractVat) / (100 + list.vat) : materials;
      result.lines.push(new LineComparison(line, quantity, price.unit, allowance, labour, sundries, contracted,
        result.supply(line, quantity, true), result.supply(line, quantity, false)));
    }
    return Ok(result);
  }

  function compare(product:ProductInput, need:Float):Result<ProductComparison, String> {
    final offers:Array<DeliveredOffer> = [];
    for (offer in product.offer) {
      final money = list.currency.find(entry -> entry.header.labels[0] == offer.currency);
      var old = true;
      if (offer.date != "") {
        final days = date.secondsSince(try PriceList.day(offer.date, offer.name())) / 86400;
        if (days < 0) return Err('"${offer.name()}" is dated after ${day()}');
        old = days > list.maxAgeDays;
      }
      offers.push(DeliveredOffer.price(offer, need, money?.perEuro ?? 1, list.vat, old));
    }
    return Ok(new ProductComparison(product, need, offers));
  }

  function supply(line:CostLineInput, quantity:Float, local:Bool):LineOffer {
    var total = 0.0, old = false;
    final missing:Array<String> = [];
    for (use in line.use) {
      final best = products.find(p -> p.product.header.id == use.product)?.best(local);
      if (best == null) missing.push(use.product);
      else {
        total += best.unit() * use.need(quantity);
        if (best.old) old = true;
      }
    }
    return new LineOffer(HousingCost.money(total), missing, old);
  }

  function day():String return date.toIso().substr(0, 10);

  static function euros(n:Float):String return "€" + Numbers.fixed(n, 2);

  static function cell(text:String):String return text.replace("|", "/").replace("\n", " ");

  static function offered(offer:LineOffer, uses:Int):String {
    final priced = uses - offer.missing.length;
    if (priced == 0) return "–";
    final note = offer.old ? " · old price" : "";
    return priced == uses ? euros(offer.total) + note : '${euros(offer.total)} for $priced of $uses$note';
  }

  static function winner(offer:Null<DeliveredOffer>):String {
    if (offer == null) return "–";
    final flags = offer.flags();
    return '${euros(offer.unit())} · ${cell(offer.offer.supplier)}'
      + (flags.length == 0 ? "" : ' · ${flags.join(", ")}');
  }

  public function report():String {
    final out = [
      '# ${cell(list.header.labels[0])}',
      "",
      'Compared on ${day()}. Prices older than ${list.maxAgeDays} days or without a date are old. '
        + 'All amounts include ${list.vat}% VAT except the contracted column.',
      "",
      "## Materials in each cost line",
      "",
      '| Line | Quantity | Allowance | Labour | Sundries | Materials | Contracted at ${list.contractVat}% | Best PT/ES | Best import |',
      "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |"
    ];
    for (row in lines) {
      final uses = row.line.use.length;
      final contracted = row.line.contract ? euros(row.contracted) : "–";
      out.push('| ${row.line.cost} ${cell(row.line.header.labels[0])} | ${Numbers.fixed(row.quantity, 2)} ${row.unit} | '
        + '${euros(row.allowance)} | ${euros(row.labour)} | ${euros(row.sundries)} | ${euros(row.materials())} | $contracted | '
        + '${offered(row.local, uses)} | ${offered(row.imported, uses)} |');
    }
    out.push("");
    out.push("## Best offer for each product");
    out.push("");
    out.push("| Product | Needed | Best PT/ES per unit | Best import per unit |");
    out.push("| --- | ---: | --- | --- |");
    for (entry in products)
      out.push('| ${cell(entry.product.header.labels[0])} | ${Numbers.fixed(entry.need, 2)} ${entry.product.unit} | '
        + '${winner(entry.best(true))} | ${winner(entry.best(false))} |');
    out.push("");
    out.push("## Every offer");
    out.push("");
    out.push("| Product | Offer | From | Packs | Goods | Freight | Duty | VAT | Total | Price date | Notes |");
    out.push("| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |");
    for (entry in products) for (row in entry.offers) {
      final offer = row.offer;
      final name = cell(offer.name());
      final notes = row.flags();
      if (offer.delivery != "") notes.push(offer.delivery);
      if (offer.note != "") notes.push(offer.note);
      out.push('| ${cell(entry.product.header.labels[0])} | ${offer.link == "" ? name : '[$name](${offer.link})'} | '
        + '${cell(offer.supplier)}, ${offer.country} | ${row.packs} | ${euros(row.goods)} | '
        + '${offer.freight == null ? "–" : euros(row.freight)} | ${offer.duty == null ? "–" : euros(row.duty)} | '
        + '${euros(row.vat)} | ${euros(row.total())} | ${offer.date == "" ? "–" : offer.date} | ${cell(notes.join(". "))} |');
    }
    out.push("");
    out.push("## Where each split comes from");
    out.push("");
    for (row in lines) out.push('- **${row.line.cost}.** ${row.line.basis}');
    return out.join("\n") + "\n";
  }
}
