package archkit;

import archkit.SupplyCatalog.OfferInput;
import archkit.SupplyCatalog.ProductInput;
import archkit.SupplyCatalog.SupplierInput;
import archkit.SupplyCatalog.SupplyItemInput;
import archkit.SupplyCatalog.SupplyPartInput;
import std.text.Numbers;
import std.time.DateTime;

/** One offer delivered for the whole house, in euros. Every offer goes through `price`. */
struct DeliveredOffer {
  public final offer:OfferInput;
  public final supplier:SupplierInput;
  public final need:Float;
  public final packs:Int;
  public final goods:Float;
  public final freight:Float;
  public final duty:Float;
  public final vat:Float;
  public final old:Bool;

  /** A quote that does not say whether it includes VAT is taken without it, the dearer reading. */
  public static function price(offer:OfferInput, supplier:SupplierInput, quote:Float, need:Float, perEuro:Float,
      vat:Float, old:Bool):DeliveredOffer {
    final packs = Math.ceil(need / offer.pack - 1e-9).max(offer.minimum);
    final goods = packs * quote / (1 + (offer.vat ?? 0) / 100) / perEuro;
    final freight = (offer.freight ?? 0) / perEuro;
    // Customs charges duty on the goods and their freight, then VAT on all three.
    final duty = (goods + freight) * (offer.duty ?? 0) / 100;
    return new DeliveredOffer(offer, supplier, need, packs, goods, freight, duty,
      (goods + freight + duty) * vat / 100, old);
  }

  public function total():Float return goods + freight + duty + vat;

  /** Cost of each unit the house needs, so leftover packs count. */
  public function unit():Float return total() / need;

  /** An import without its freight, or duty from outside the EU, looks cheap but has no delivered price. */
  public function usable():Bool
    return offer.suitable
      && (supplier.local() || (offer.freight != null && (offer.duty != null || !supplier.customs())));

  public function flags():Array<String> {
    final result:Array<String> = [];
    if (!offer.suitable) result.push("does not fit");
    if (old) result.push(offer.date == "" ? "no date" : "old price");
    if (offer.vat == null) result.push("VAT unclear");
    if (offer.freight == null) result.push("delivery missing");
    if (supplier.customs() && offer.duty == null) result.push("duty missing");
    return result;
  }

  internal function beats(other:Null<DeliveredOffer>):Bool {
    if (other == null) return true;
    return old == other.old ? total() < other.total() : !old;
  }
}

struct ProductSupply {
  public final product:ProductInput;
  public final need:Float;
  public final offers:Array<DeliveredOffer>;

  /** Current prices win over old ones, then the lowest delivered total wins. */
  public function best(local:Bool):Null<DeliveredOffer> {
    var found:Null<DeliveredOffer> = null;
    for (entry in offers) if (entry.usable() && entry.supplier.local() == local && entry.beats(found)) found = entry;
    return found;
  }

  /** The best offer from any market. */
  public function chosen():Null<DeliveredOffer> {
    final local = best(true), imported = best(false);
    return imported != null && imported.beats(local) ? imported : local;
  }
}

/** One item of the general bill of materials with the quantity this house needs. */
struct ItemSupply {
  public final item:SupplyItemInput;
  public final need:Float;
  public final supply:ProductSupply;
  public final alternatives:Array<ProductSupply>;
}

struct PartSupply {
  public final part:SupplyPartInput;
  public final items:Array<ItemSupply>;
}

/** Material cost of one part from one market. `total` leaves out the `missing` items. */
struct MarketCost {
  public final total:Float;
  public final missing:Array<String>;
  public final old:Bool;
}

struct AllowanceComparison {
  public final supply:PartSupply;
  public final quantity:Float;
  public final unit:String;
  public final allowance:Float;
  public final labour:Float;
  public final sundries:Float;
  public final contracted:Float;
  public final local:MarketCost;
  public final imported:MarketCost;

  public function materials():Float return allowance - labour - sundries;
}

/** The general bill of materials applied to one house: what to buy, from whom, and how that compares with its allowances. */
class SupplyPlan {
  public final catalog:SupplyCatalog;
  public final date:DateTime;
  public final parts:Array<PartSupply> = [];
  public final allowances:Array<AllowanceComparison> = [];
  final needs:Map<String, Float> = [];

  function new(catalog:SupplyCatalog, date:DateTime) {
    this.catalog = catalog;
    this.date = date;
  }

  public static function read(catalog:SupplyCatalog, cost:HousingCost, date:DateTime):Result<SupplyPlan, String> {
    final plan = new SupplyPlan(catalog, date), measures = cost.measures;
    function quantity(item:SupplyItemInput):Float
      return (item.per == "fixed" ? 1.0 : measures.get(item.per)) * item.amount;
    // A product used in several parts is bought once, so whole packs follow the sum.
    for (part in catalog.input.part) for (item in part.item) {
      if (item.per != "fixed" && !measures.keys.contains(item.per)
        && !cost.prices.rows.exists(row -> row.measure == item.per))
        return Err('"${item.name()}" uses the unknown house measure ${item.per}');
      plan.needs.set(item.product, (plan.needs.get(item.product) ?? 0) + quantity(item));
    }
    for (part in catalog.input.part) {
      final items:Array<ItemSupply> = [];
      for (item in part.item) {
        final need = quantity(item);
        if (need == 0) continue;
        final others = [for (id in item.alternatives) try plan.supply(id, need)];
        items.push(new ItemSupply(item, need, try plan.supply(item.product, plan.needs.get(item.product) ?? need),
          others));
      }
      if (items.length > 0) plan.parts.push(new PartSupply(part, items));
    }
    for (row in plan.parts) if (row.part.cost != "") plan.allowances.push(try plan.compare(row, cost));
    return Ok(plan);
  }

  function supply(id:String, need:Float):Result<ProductSupply, String> {
    final product = catalog.product(id);
    if (product == null) return Err('Unknown product $id');
    final offers:Array<DeliveredOffer> = [];
    for (offer in product.offer) {
      final supplier = catalog.supplier(offer.supplier), quote = offer.price;
      if (supplier == null || quote == null) continue;
      var old = true;
      if (offer.date != "") {
        final days = date.secondsSince(try SupplyCatalog.day(offer.date, offer.name())) / 86400;
        if (days < 0) return Err('"${offer.name()}" is dated after ${day()}');
        old = days > catalog.input.maxAgeDays;
      }
      offers.push(DeliveredOffer.price(offer, supplier, quote, need, catalog.perEuro(offer.currency),
        catalog.input.vat, old));
    }
    return Ok(new ProductSupply(product, need, offers));
  }

  function compare(row:PartSupply, cost:HousingCost):Result<AllowanceComparison, String> {
    final part = row.part, price = cost.prices.rows.find(entry -> entry.id == part.cost);
    if (price == null) return Err('Unknown cost line ${part.cost}');
    if (part.labour + part.sundries > price.rate)
      return Err('${part.cost} splits more than its ${price.rate} allowance');
    final quantity = price.quantity(cost.measures);
    final allowance = price.amount(cost.measures);
    final labour = HousingCost.money(quantity * part.labour);
    final sundries = HousingCost.money(quantity * part.sundries);
    final materials = allowance - labour - sundries, settings = catalog.input;
    final contracted = part.contract ? materials * (100 + settings.contractVat) / (100 + settings.vat) : materials;
    return Ok(new AllowanceComparison(row, quantity, price.unit, allowance, labour, sundries, contracted,
      market(row, true), market(row, false)));
  }

  static function market(row:PartSupply, local:Bool):MarketCost {
    var total = 0.0, old = false;
    final missing:Array<String> = [];
    for (entry in row.items) {
      final best = entry.supply.best(local);
      if (best == null) missing.push(entry.item.name());
      else {
        total += best.unit() * entry.need;
        if (best.old) old = true;
      }
    }
    return new MarketCost(HousingCost.money(total), missing, old);
  }

  function day():String return date.toIso().substr(0, 10);

  static function euros(n:Float):String return "€" + Numbers.fixed(n, 2);

  static function cell(text:String):String return text.replace("|", "/").replace("\n", " ");

  static function linked(offer:OfferInput):String {
    final name = cell(offer.name());
    return offer.link == "" ? name : '[$name](${offer.link})';
  }

  static function marketCell(cost:MarketCost, items:Int):String {
    final priced = items - cost.missing.length;
    if (priced == 0) return "–";
    final note = cost.old ? " · old price" : "";
    return priced == items ? euros(cost.total) + note : '${euros(cost.total)} for $priced of $items$note';
  }

  static function alternative(entry:ProductSupply):String {
    final best = entry.chosen();
    return cell(entry.product.name()) + (best == null ? "" : ' (${euros(best.total())})');
  }

  /** What to buy for this house, part by part, with the best offer for each item. */
  public function shoppingList():String {
    final out = [
      '# Shopping list · ${cell(catalog.input.header.labels[0])}',
      "",
      'Prices on ${day()}, delivered where the freight is known, including ${catalog.input.vat}% VAT.'
    ];
    var sum = 0.0, priced = 0, count = 0;
    for (row in parts) {
      out.push("");
      out.push('## ${cell(row.part.name())}');
      out.push("");
      out.push("| Item | Need | Product | Best offer | From | Cost | Check | Alternatives |");
      out.push("| --- | ---: | --- | --- | --- | ---: | --- | --- |");
      for (entry in row.items) {
        final product = entry.supply.product, best = entry.supply.chosen();
        count++;
        var offer = "–", from = "–", cost = "–";
        var check = entry.supply.offers.length == 0 ? "no price" : "no complete price";
        if (best != null) {
          final share = best.unit() * entry.need;
          sum += share;
          priced++;
          offer = linked(best.offer);
          from = cell(best.supplier.name());
          cost = euros(share);
          check = best.flags().join(", ");
        }
        out.push('| ${cell(entry.item.name())} | ${Numbers.fixed(entry.need, 2)} ${product.unit} | '
          + '${cell(product.name())} | $offer | $from | $cost | $check | '
          + '${entry.alternatives.map(alternative).join("; ")} |');
      }
    }
    out.push("");
    out.push('**${euros(sum)}** for the $priced of $count items with a price.');
    final assumed = [for (row in parts) for (entry in row.items) if (entry.item.basis != "")
      '- **${entry.item.name()}.** ${entry.item.basis}'];
    if (assumed.length > 0) {
      out.push("");
      out.push("## Assumed amounts");
      out.push("");
      for (line in assumed) out.push(line);
    }
    return out.join("\n") + "\n";
  }

  /** The materials in each allowance against the best offers from both markets. */
  public function comparison():String {
    final settings = catalog.input;
    final out = [
      '# Allowances and offers · ${cell(settings.header.labels[0])}',
      "",
      'Compared on ${day()}. Prices older than ${settings.maxAgeDays} days or without a date are old. '
        + 'All amounts include ${settings.vat}% VAT except the contracted column.',
      "",
      '| Part | Quantity | Allowance | Labour | Sundries | Materials | Contracted at ${settings.contractVat}% | Best PT/ES | Best import |',
      "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |"
    ];
    for (row in allowances) {
      final part = row.supply.part, items = row.supply.items.length;
      final contracted = part.contract ? euros(row.contracted) : "–";
      out.push('| ${part.cost} ${cell(part.name())} | ${Numbers.fixed(row.quantity, 2)} ${row.unit} | '
        + '${euros(row.allowance)} | ${euros(row.labour)} | ${euros(row.sundries)} | ${euros(row.materials())} | $contracted | '
        + '${marketCell(row.local, items)} | ${marketCell(row.imported, items)} |');
    }
    out.push("");
    out.push("## Where each split comes from");
    out.push("");
    for (row in allowances) out.push('- **${row.supply.part.cost}.** ${row.supply.part.basis}');
    return out.join("\n") + "\n";
  }
}
