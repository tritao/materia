package archkit;

import std.expression.Context;
import std.schema.BlockHeader;
import std.schema.Hxon;
import std.schema.Schema;
import std.time.DateTime;

/** Units of a foreign currency that one euro buys. */
struct CurrencyInput {
  public final header:BlockHeader;
  public final perEuro:Float;
  public final date:String;
  public final source:String;
}

/** One supplier price as quoted. Its label is the supplier's product name. */
struct OfferInput {
  public final header:BlockHeader;
  public final supplier:String;
  public final country:String;
  public final pack:Float;
  public final price:Float;
  public final currency:String;
  public final vat:Float;
  public final date:String;
  public final link:String;
  public final delivery:String;
  public final freight:Null<Float>;
  public final duty:Null<Float>;
  public final minimum:Int;
  public final suitable:Bool;
  public final note:String;

  public function name():String return header.labels[0];

  /** Portugal and Spain are one market here. Everything else is an import. */
  public function local():Bool return country == "PT" || country == "ES";
}

struct ProductInput {
  public final header:BlockHeader;
  public final unit:String;
  public final offer:Array<OfferInput>;
}

/** Product units for a cost line, including waste: `per` unit of the line, or a fixed `count` for the house. */
struct UseInput {
  public final header:BlockHeader;
  public final product:String;
  public final per:Null<Float>;
  public final count:Null<Float>;

  public function need(quantity:Float):Float return count ?? (per ?? 0) * quantity;
}

/** Splits a cost line. Labour and sundries (small items without offers) are gross euros per unit. The rest is materials. */
struct CostLineInput {
  public final header:BlockHeader;
  public final cost:String;
  public final labour:Float;
  public final sundries:Float;
  public final basis:String;
  public final contract:Bool;
  public final use:Array<UseInput>;
}

struct PriceListInput {
  public final header:BlockHeader;
  public final vat:Float;
  public final contractVat:Float;
  public final maxAgeDays:Int;
  public final currency:Array<CurrencyInput>;
  public final product:Array<ProductInput>;
  public final line:Array<CostLineInput>;
}

/** Supplier offers and the cost lines that need them. Real offers belong in a private file. */
class PriceList {
  static final contract = Schema.parse(Embed.text("../schemas/price-list.schema.hxon"));

  public static function load(source:String):Result<PriceListInput, String> {
    final bound = try Hxon.bind<PriceListInput>(source, try contract, new Context(),
      block -> block.kind + "_" + block.start);
    final list = bound.value;
    _ = try percent(list.vat, "vat");
    _ = try percent(list.contractVat, "contractVat");
    if (list.maxAgeDays < 1) return Err("maxAgeDays must be positive");
    final currencies = ["EUR"];
    for (money in list.currency) {
      final code = money.header.labels[0];
      if (currencies.contains(code)) return Err('Duplicate currency $code');
      _ = try positive(money.perEuro, code);
      _ = try day(money.date, code);
      if (money.source.trim() == "") return Err('$code needs the source of its rate');
      currencies.push(code);
    }
    for (product in list.product) {
      final name = product.header.labels[0];
      if (product.header.id == null) return Err('Product "$name" needs an ID');
      if (product.unit.trim() == "") return Err('Product "$name" needs a unit');
      for (offer in product.offer) _ = try check(offer, currencies);
    }
    final costs:Array<String> = [];
    for (line in list.line) {
      if (costs.contains(line.cost)) return Err('Cost line ${line.cost} appears twice');
      costs.push(line.cost);
      for (n in [line.labour, line.sundries]) if (!n.isFinite()
        || n < 0) return Err('${line.cost} has an invalid split');
      if (line.basis.trim() == "") return Err('${line.cost} needs a basis for its split');
      if (line.use.length == 0) return Err('${line.cost} uses no products');
      for (use in line.use) {
        if ((use.per == null) == (use.count == null))
          return Err('${line.cost} needs either per or count for ${use.product}');
        _ = try positive(use.per ?? use.count ?? 0, line.cost);
      }
    }
    return Ok(list);
  }

  static function check(offer:OfferInput, currencies:Array<String>):Result<Void, String> {
    final name = '"${offer.name()}"';
    if (offer.supplier.trim() == "") return Err('$name needs a supplier');
    if (offer.country.length != 2 || offer.country != offer.country.toUpperCase())
      return Err('$name needs a two-letter country code');
    if (!currencies.contains(offer.currency)) return Err('$name uses ${offer.currency} without an exchange rate');
    _ = try positive(offer.pack, name);
    _ = try positive(offer.price, name);
    _ = try percent(offer.vat, name);
    _ = try percent(offer.duty ?? 0, name);
    final freight = offer.freight ?? 0;
    if (!freight.isFinite() || freight < 0) return Err('$name has invalid freight');
    if (offer.minimum < 1) return Err('$name needs a minimum of at least one pack');
    if (offer.date != "") _ = try day(offer.date, name);
    return Ok();
  }

  static function positive(n:Float, name:String):Result<Void, String>
    return n.isFinite() && n > 0 ? Ok() : Err('$name needs a positive number');

  static function percent(n:Float, name:String):Result<Void, String>
    return n.isFinite() && n >= 0 && n <= 1000 ? Ok() : Err('$name has an invalid percentage');

  internal static function day(text:String, name:String):Result<DateTime, String>
    return DateTime.parseIso(text).mapErr(_ -> '$name needs a date such as 2026-12-24');
}
