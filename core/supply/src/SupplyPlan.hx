package materia.supply;

import materia.supply.SupplyAccounting.AccountedItem;
import materia.supply.SupplyAccounting.MeasuredQuantity;
import materia.supply.SupplyAccounting.QuantityAccount;
import materia.supply.SupplyAccounting.QuantityBasis;
import materia.supply.SupplyAccounting.SupplyStatus;
import materia.supply.SupplyCatalog.OfferInput;
import materia.supply.SupplyCatalog.ProductInput;
import materia.supply.SupplyCatalog.SupplierInput;
import materia.supply.SupplyCatalog.SupplyItemInput;
import materia.supply.SupplyCatalog.SupplyPartInput;
import std.text.Numbers;
import std.time.DateTime;

/** Currency, tax, staleness, and shipment-share context for pricing a delivered offer. */
typedef OfferPricingContext = {
  perEuro:Float,
  vat:Float,
  old:Bool,
  ?shipping:Float,
  ?charges:Float
}

/** One offer delivered for the whole order, in euros. Every offer goes through `price`. */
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

  /**
   * A quote that does not say whether it includes VAT is taken without it, the dearer reading. `shipping`
   * and `charges` are shares of a shipment in euros. The charges arise after the border, so they pay VAT but no duty.
   */
  public static function price(offer:OfferInput, supplier:SupplierInput, quote:Float, need:Float,
      context:OfferPricingContext):DeliveredOffer {
    final shipping = context.shipping ?? 0.0;
    final charges = context.charges ?? 0.0;
    final packs = Math.ceil(need / offer.packed() - 1e-9).max(offer.minimum);
    final goods = packs * quote / (1 + (offer.vat ?? 0) / 100) / context.perEuro;
    final freight = (offer.freight ?? 0) / context.perEuro + shipping + charges;
    // Customs charges duty on the goods and their freight, then VAT on all three.
    final duty = (goods + freight - charges) * (offer.duty ?? 0) / 100;
    return DeliveredOffer(offer, supplier, need, packs, goods, freight, duty,
      (goods + freight + duty) * context.vat / 100, context.old);
  }

  public function total():Float return goods + freight + duty + vat;

  /** Cost of each unit the design needs, so leftover packs count. */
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
    if (offer.shipment != null) result.push("in a shipment");
    else if (offer.freight == null) result.push("delivery missing");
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
    for (entry in offers) {
      if (entry.usable() && entry.supplier.local() == local && entry.beats(found)) found = entry;
    }
    return found;
  }

  /** The best offer from any market. */
  public function chosen():Null<DeliveredOffer> {
    final local = best(true);
    final imported = best(false);
    return imported != null && imported.beats(local) ? imported : local;
  }

  /** The lowest price that still lacks delivery or duty, for a product without a complete one. */
  function partial():Null<DeliveredOffer> {
    var found:Null<DeliveredOffer> = null;
    for (entry in offers) {
      if (entry.offer.suitable && (found == null || entry.total() < found.total())) found = entry;
    }
    return found;
  }

  /** Why no offer was chosen. */
  public function gap():String {
    final lowest = partial();
    return lowest == null ? "no price" : 'from ${SupplyPlan.euros(lowest.total())} before delivery and duty';
  }
}

/** One item of the general bill of materials with the quantity this design needs. */
struct ItemSupply {
  public final item:SupplyItemInput;
  public final need:Float;
  public final supply:ProductSupply;
  public final alternatives:Array<ProductSupply>;
  /** Millimetres that a sheet spans without a joint, or 0. */
  public final cover:Float;
}

struct PartSupply {
  public final part:SupplyPartInput;
  public final items:Array<ItemSupply>;
}

/** What one design supplies to the bill of materials. */
interface SupplyMeasures {
  /** The value of a measure. Null means no design has it, so the name is wrong. */
  function find(key:String):Null<Float>;

  /** Measures that count things to buy. An item must use each one that is not zero. */
  function counted():Array<String>;
}

/** The general bill of materials applied to one design: what to buy and from whom. */
class SupplyPlan {
  public final parts:Array<PartSupply> = [];
  /** Things the design has that no item buys, such as a window of another size. */
  public final uncovered:Array<String> = [];
  /** Items this design does not need. */
  public final unused:Array<String> = [];
  final uncoveredItems:Array<{key:String, count:Float}> = [];
  final needs:Map<String, Float> = [];

  function new(public final catalog:SupplyCatalog, public final date:DateTime) {}

  /** Without `measures` every amount must be fixed, as in a list of equipment. */
  public static function read(catalog:SupplyCatalog, measures:Null<SupplyMeasures>,
      date:DateTime):Result<SupplyPlan, String> {
    final plan = SupplyPlan(catalog, date);
    final used:Array<String> = [];
    function quantity(item:SupplyItemInput):Result<Float, String> {
      if (item.per == "fixed") return Ok(item.amount);
      final value = measures?.find(item.per);
      return value == null ? Err('"${item.name()}" uses the unknown measure ${item.per}') : Ok(value * item.amount);
    }
    // A product used in several parts is bought once, so whole packs follow the sum.
    for (part in catalog.input.part) {
      for (item in part.item) {
        used.push(item.per);
        plan.needs.set(item.product, (plan.needs.get(item.product) ?? 0) + try quantity(item));
      }
    }
    for (part in catalog.input.part) {
      final items:Array<ItemSupply> = [];
      for (item in part.item) {
        final need = try quantity(item);
        if (need == 0) {
          plan.unused.push(item.name());
          continue;
        }
        final others = [for (id in item.alternatives) try plan.supply(id, need)];
        final cover:Null<Float> = item.cover == "" ? 0.0 : measures?.find(item.cover);
        if (cover == null) return Err('"${item.name()}" covers the unknown measure ${item.cover}');
        items.push(ItemSupply(item, need, try plan.supply(item.product, plan.needs.get(item.product) ?? need),
          others, cover));
      }
      if (items.length > 0) plan.parts.push(PartSupply(part, items));
    }
    if (measures != null) {
      for (key in measures.counted()) {
        final count = measures.find(key) ?? 0;
        if (count > 0 && !used.contains(key)) {
          plan.uncovered.push('${Numbers.fixed(count, 0)} × $key');
          plan.uncoveredItems.push({key: key, count: count});
        }
      }
    }
    return Ok(plan);
  }

  internal function supply(id:String, need:Float):Result<ProductSupply, String> {
    final product = catalog.product(id);
    if (product == null) return Err('Unknown product $id');
    final offers:Array<DeliveredOffer> = [];
    for (offer in product.offer) {
      final entry = try deliver(offer, need);
      if (entry != null) offers.push(entry);
    }
    return Ok(ProductSupply(product, need, offers));
  }

  /** Null for an offer without a price. */
  internal function deliver(offer:OfferInput, need:Float, shipping:Float = 0,
      charges:Float = 0):Result<Null<DeliveredOffer>, String> {
    final supplier = catalog.supplier(offer.supplier);
    final quote = offer.price;
    if (supplier == null || quote == null) return Ok(null);
    var old = true;
    if (offer.date != "") {
      final days = date.secondsSince(try SupplyCatalog.day(offer.date, offer.name())) / 86400;
      if (days < 0) return Err('"${offer.name()}" is dated after ${day()}');
      old = days > catalog.input.maxAgeDays;
    }
    return Ok(DeliveredOffer.price(offer, supplier, quote, need, {
      perEuro: catalog.perEuro(offer.currency),
      vat: catalog.input.vat,
      old: old,
      shipping: shipping,
      charges: charges
    }));
  }

  public function day():String {
    final iso = date.toIso();
    return iso.splitOnce("T")?.before ?? iso;
  }

  /** Builds a reconciled quantity account for this supply plan, flagging uncovered design items as `Unresolved`. */
  public function accounting(revision:String = "", option:String = "default"):Result<QuantityAccount, String> {
    final account = QuantityAccount(revision, option);
    for (row in parts) {
      for (entry in row.items) {
        final product = entry.supply.product;
        final basis = entry.item.per == "fixed" && product.unit == "lot" ? QuantityBasis.Lot : QuantityBasis.Ordered;
        try account.add(AccountedItem('${row.part.name()}/${entry.item.name()}', product.name(),
          MeasuredQuantity(entry.need, product.unit, basis), SupplyStatus.Supplied(product.id())));
      }
    }
    for (missing in uncoveredItems) {
      final unit = if (missing.key.endsWith("_m")) "m" else if (missing.key.endsWith("_m2")) "m²"
        else if (missing.key.endsWith("_m3")) "m³" else if (missing.key.endsWith("_kg")) "kg" else "unit";
      try account.add(AccountedItem('uncovered/${missing.key}', missing.key,
        MeasuredQuantity(missing.count, unit, QuantityBasis.Net), SupplyStatus.Unresolved));
    }
    try account.verify();
    return Ok(account);
  }

  public static function euros(n:Float):String return (n < 0 ? "-€" : "€") + Numbers.fixed(n.abs(), 2);

  /** Text that is safe in a Markdown table. */
  public static function cell(text:String):String return text.replace("|", "/").replace("\n", " ");

  static function linked(offer:OfferInput):String {
    final name = cell(offer.name());
    return offer.link == "" ? name : '[$name](${offer.link})';
  }

  static function alternative(entry:ProductSupply):String {
    final best = entry.chosen();
    return cell(entry.product.name()) + (best == null ? "" : ' (${euros(best.total())})');
  }

  /** One line for each product bought in sheets. A product in several parts is ordered once. */
  function sheetRows():Array<String> {
    final result:Array<String> = [];
    final seen:Array<String> = [];
    for (row in parts) {
      for (entry in row.items) {
        final best = entry.supply.chosen();
        final id = entry.item.product;
        if (best == null || seen.contains(id)) continue;
        final offer = best.offer;
        final width = offer.width;
        final length = offer.length;
        if (width == null || length == null) continue;
        seen.push(id);
        final tall = [for (other in parts) for (item in other.items) if (item.item.product == id
          && item.cover > length.amount) item];
        final check =
          tall.map(item -> '${cell(item.item.name())}: needs a joint to cover ${Numbers.fixed(item.cover, 0)} mm');
        result.push('| ${cell(entry.supply.product.name())} | ${Numbers.fixed(width.amount, 0)} × '
          + '${Numbers.fixed(length.amount, 0)} mm | ${best.packs * offer.sheets()} | ${check.join("; ")} |');
      }
    }
    return result;
  }

  /** What to buy for this design, part by part, with the best offer for each item. */
  public function shoppingList():String {
    final out = [
      '# Shopping list · ${cell(catalog.input.header.labels[0])}',
      "",
      'Prices on ${day()}, delivered where the freight is known, including ${catalog.input.vat}% VAT.'
    ];
    var sum = 0.0;
    var priced = 0;
    var count = 0;
    for (row in parts) {
      out.push("");
      out.push('## ${cell(row.part.name())}');
      out.push("");
      out.push("| Item | Need | Product | Best offer | From | Cost | Check | Alternatives |");
      out.push("| --- | ---: | --- | --- | --- | ---: | --- | --- |");
      for (entry in row.items) {
        final product = entry.supply.product;
        final best = entry.supply.chosen();
        count++;
        var offer = "–";
        var from = "–";
        var cost = "–";
        var check = entry.supply.gap();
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
    final sheets = sheetRows();
    if (sheets.length > 0) {
      out.push("");
      out.push("## Sheets to order");
      out.push("");
      out.push("Counted from the area with its waste, not from a cutting layout.");
      out.push("");
      out.push("| Product | Size | Sheets | Check |");
      out.push("| --- | --- | ---: | --- |");
      for (line in sheets) out.push(line);
    }
    if (uncovered.length > 0) {
      out.push("");
      out.push("## Missing from the bill of materials");
      out.push("");
      out.push("The design has these, but no item buys them.");
      out.push("");
      for (line in uncovered) out.push('- ${cell(line)}');
    }
    if (unused.length > 0) {
      out.push("");
      out.push('Not needed for this design: ${unused.map(cell).join(", ")}.');
    }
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
}
