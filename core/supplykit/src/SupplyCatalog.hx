package supplykit;

import runtime.TypeInfo;
import runtime.TypeInfo.TypeInfoNode;
import std.document.ImportResolver;
import std.expression.Context;
import std.schema.BlockHeader;
import std.schema.Hxon;
import std.schema.Quantity as QuantityValue;
import std.schema.Schema;
import std.schema.meta.Block;
import std.schema.meta.Default;
import std.schema.meta.Doc;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;
import std.schema.meta.Reference;
import std.time.DateTime;
import std.wire.JsonSchema;

/** Units of a foreign currency that one euro buys. */
@:Labels(1)
struct CurrencyInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final perEuro:Float;
  public final date:String;
  public final source:String;
}

/** A full load that several offers share, such as a container. */
@:Labels(1)
struct ShipmentInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("One full load, in the shipment's currency.")
  public final freight:Float;
  public final currency:String = "EUR";
  @:Doc("Euros for each load: port, customs clearance and transport to the site.")
  public final charges:Float = 0;
  @:Doc("Cubic metres that really fit in one load.")
  public final volume:Float;
  @:Doc("Kilograms that one load can carry.")
  public final mass:Float;
  public final date:String;
  public final basis:String;

  public function name():String return header.labels[0];
}

@:Labels(1)
struct SupplierInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final country:String;
  public final site:String = "";
  public final sells:String = "";
  public final contact:String = "";
  public final note:String = "";

  public function name():String return header.labels[0];

  /** Portugal and Spain are one market here. Everything else is an import. */
  public function local():Bool return country == "PT" || country == "ES";

  /** Goods from outside the EU customs union pay duty. */
  public function customs():Bool return !SupplyCatalog.customsUnion.contains(country);
}

/** What a supplier quotes for one pack. Its label is the supplier's product name. Null fields are not known yet. */
@:Labels(1)
struct OfferInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Reference("supplier")
  public final supplier:String;
  @:Quantity("length")
  @:Doc("One sheet, for a product sold per m².")
  public final width:Null<QuantityValue>;
  @:Quantity("length")
  @:Doc("One sheet, for a product sold per m².")
  public final length:Null<QuantityValue>;
  @:Doc("Product units for the price. Without it, one sheet or one unit.")
  public final pack:Null<Float>;
  public final price:Null<Float>;
  public final currency:String = "EUR";
  public final vat:Null<Float>;
  public final date:String = "";
  public final link:String = "";
  public final delivery:String = "";
  public final freight:Null<Float>;
  public final duty:Null<Float>;
  @:Reference("shipment")
  @:Doc("The shared shipment that carries it. It replaces freight.")
  public final shipment:Null<String>;
  @:Doc("Packed cubic metres of one pack.")
  public final volume:Null<Float>;
  @:Doc("Packed kilograms of one pack.")
  public final mass:Null<Float>;
  public final minimum:Int = 1;
  public final suitable:Bool = true;
  public final origin:String = "";
  public final note:String = "";

  public function name():String return header.labels[0];

  /** Square metres of one sheet. Null for an offer without a size. */
  public function sheet():Null<Float> {
    final across = width, along = length;
    return across == null || along == null ? null : across.amount * along.amount / 1e6;
  }

  /** Product units that one price buys. */
  public function packed():Float return pack ?? sheet() ?? 1;

  /** Sheets that one price buys, or 0 for an offer without a size. */
  public function sheets():Int {
    final area = sheet();
    return area == null ? 0 : (packed() / area).round().toInt();
  }
}

@:Labels(1)
struct ProductInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final unit:String;
  public final note:String = "";
  public final offer:Array<OfferInput>;

  public function name():String return header.labels[0];
  public function id():String return header.id ?? "";
}

@:Labels(1)
struct CategoryInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final product:Array<ProductInput>;
}

/** A general need: `amount` product units, waste included, for each unit of the measure `per`. */
@:Labels(1)
struct SupplyItemInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Reference("product")
  public final product:String;
  @:Reference("product")
  @:Default("[]")
  public final alternatives:Array<String>;
  public final per:String = "fixed";
  public final amount:Float;
  @:Doc("The measure, in millimetres, that a sheet spans when it needs no joint.")
  public final cover:String = "";
  public final basis:String = "";

  public function name():String return header.labels[0];
}

/**
 * One part of the bill of materials. With a `cost` line it can be compared with that line of a budget, where labour and
 * sundries (small items without offers) are gross euros per unit and the rest is materials.
 */
@:Labels(1)
struct SupplyPartInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final cost:String = "";
  public final labour:Float = 0;
  public final sundries:Float = 0;
  public final basis:String = "";
  public final contract:Bool = true;
  public final item:Array<SupplyItemInput>;

  public function name():String return header.labels[0];
}

@:Block("SupplyCatalog")
@:Labels(1)
struct SupplyCatalogInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final vat:Float = 23;
  public final contractVat:Float = 6;
  public final maxAgeDays:Int = 90;
  public final currency:Array<CurrencyInput>;
  public final shipment:Array<ShipmentInput>;
  public final supplier:Array<SupplierInput>;
  public final category:Array<CategoryInput>;
  public final part:Array<SupplyPartInput>;
}

/** Suppliers, what they offer and what a design needs. Real offers belong in private files. */
class SupplyCatalog {
  internal static final customsUnion =
    "AT BE BG CY CZ DE DK EE ES FI FR GR HR HU IE IT LT LU LV MT NL PL PT RO SE SI SK"
    .split(" ");
  static final contract = deriveSchema();

  static function deriveSchema():Result<Schema, String> {
    final info = typeInfo<SupplyCatalogInput>();
    final enriched:TypeInfo = {
      version: info.version,
      name: info.name,
      type: info.type,
      sourceKind: info.sourceKind,
      interfaces: info.interfaces,
      flat: info.flat,
      portable: info.portable,
      size: info.size,
      alignment: info.alignment,
      annotations: info.annotations,
      annotationValues: info.annotationValues,
      fields: [for (field in info.fields) propagateHeaderAnnotations(field)],
      arguments: info.arguments,
      hash: info.hash
    };
    return Schema.fromStruct(enriched, "SupplyCatalog", JsonSchema.of<SupplyCatalogInput>());
  }

  // `TypeInfo` attaches struct-level metadata only to the root descriptor; nested child structs carry `@:Labels(...)` on `header`.
  static function propagateHeaderAnnotations(node:TypeInfoNode):TypeInfoNode {
    final fields = [for (f in node.fields) propagateHeaderAnnotations(f)];
    final arguments = [for (a in node.arguments) propagateHeaderAnnotations(a)];
    var annotations = node.annotations;
    var annotationValues = node.annotationValues;
    if (annotationValues.length == 0) {
      for (f in fields) {
        if (f.name == "header"
          && (f.type == "class:std.schema.BlockHeader<>" || f.type == "class:BlockHeader<>")
          && f.annotationValues.length > 0) {
          annotations = f.annotations;
          annotationValues = f.annotationValues;
          break;
        }
      }
    }
    return {
      name: node.name,
      type: node.type,
      flat: node.flat,
      portable: node.portable,
      size: node.size,
      alignment: node.alignment,
      offset: node.offset,
      defaultValue: node.defaultValue,
      annotations: annotations,
      annotationValues: annotationValues,
      fields: fields,
      arguments: arguments,
      recursive: node.recursive,
      quantity: node.quantity
    };
  }

  public final input:SupplyCatalogInput;
  final suppliers:Map<String, SupplierInput> = [];
  final products:Map<String, ProductInput> = [];

  function new(input:SupplyCatalogInput) {
    this.input = input;
  }

  public static function schema():Result<Schema, String> return contract;

  public function supplier(id:String):Null<SupplierInput> return suppliers.get(id);
  public function shipment(id:String):Null<ShipmentInput>
    return input.shipment.find(entry -> entry.header.id == id);
  public function product(id:String):Null<ProductInput> return products.get(id);
  public function perEuro(currency:String):Float
    return input.currency.find(entry -> entry.header.labels[0] == currency)?.perEuro ?? 1;

  /** `resolve` reads the files that `source` imports. */
  public static function load(source:String, escaping resolve:ImportResolver,
      path:String = ""):Result<SupplyCatalog, String> {
    final bound = try Hxon.bindWithImports<SupplyCatalogInput>(source, try contract, units(),
      block -> block.kind + "_" + block.file + "_" + block.start, resolve, path);
    final catalog = new SupplyCatalog(bound.value);
    _ = try catalog.check();
    return Ok(catalog);
  }

  static function units():Context {
    final context = new Context();
    context.units.set("mm", {factor: 1, dimension: "length"});
    context.units.set("m", {factor: 1000, dimension: "length"});
    return context;
  }

  function check():Result<Void, String> {
    _ = try percent(input.vat, "vat");
    _ = try percent(input.contractVat, "contractVat");
    if (input.maxAgeDays < 1) return Err("maxAgeDays must be positive");
    final currencies = ["EUR"];
    for (money in input.currency) {
      final code = money.header.labels[0];
      if (currencies.contains(code)) return Err('Duplicate currency $code');
      _ = try positive(money.perEuro, code);
      _ = try day(money.date, code);
      if (money.source.trim() == "") return Err('$code needs the source of its rate');
      currencies.push(code);
    }
    for (shipment in input.shipment) {
      final name = '"${shipment.name()}"';
      if (!currencies.contains(shipment.currency))
        return Err('$name uses ${shipment.currency} without an exchange rate');
      for (n in [shipment.freight, shipment.volume, shipment.mass]) _ = try positive(n, name);
      if (!shipment.charges.isFinite() || shipment.charges < 0) return Err('$name has invalid charges');
      _ = try day(shipment.date, name);
      if (shipment.basis.trim() == "") return Err('$name needs a basis');
    }
    for (supplier in input.supplier) {
      final id = supplier.header.id, name = supplier.name();
      if (id == null) return Err('Supplier "$name" needs an ID');
      if (supplier.country.codePointCount() != 2 || supplier.country != supplier.country.toUpperCase())
        return Err('Supplier "$name" needs a two-letter country code');
      suppliers.set(id, supplier);
    }
    for (category in input.category) for (product in category.product) {
      final id = product.header.id, name = product.name();
      if (id == null) return Err('Product "$name" needs an ID');
      if (product.unit.trim() == "") return Err('Product "$name" needs a unit');
      products.set(id, product);
      for (offer in product.offer) _ = try checkOffer(offer, product.unit, currencies);
    }
    final costs:Array<String> = [];
    for (part in input.part) _ = try checkPart(part, costs);
    return Ok();
  }

  function checkPart(part:SupplyPartInput, costs:Array<String>):Result<Void, String> {
    final name = part.name();
    if (part.item.length == 0) return Err('Part "$name" has no items');
    for (n in [part.labour, part.sundries]) if (!n.isFinite() || n < 0) return Err('Part "$name" has an invalid split');
    if (part.cost == "") {
      if (part.labour + part.sundries > 0) return Err('Part "$name" splits a cost line it does not name');
    } else {
      if (costs.contains(part.cost)) return Err('Cost line ${part.cost} appears twice');
      if (part.basis.trim() == "") return Err('Part "$name" needs a basis for its split');
      costs.push(part.cost);
    }
    for (item in part.item) {
      _ = try positive(item.amount, '"${item.name()}"');
      final unit = products.get(item.product)?.unit;
      for (id in item.alternatives) if (id == item.product || products.get(id)?.unit != unit)
        return Err('Alternative $id for "${item.name()}" must be another product sold per $unit');
    }
    return Ok();
  }

  static function checkOffer(offer:OfferInput, unit:String, currencies:Array<String>):Result<Void, String> {
    final name = '"${offer.name()}"';
    if (!currencies.contains(offer.currency)) return Err('$name uses ${offer.currency} without an exchange rate');
    _ = try positive(offer.packed(), name);
    if ((offer.width == null) != (offer.length == null)) return Err('$name needs both its width and its length');
    final sheet = offer.sheet();
    if (sheet != null) {
      if (unit != "m²") return Err('$name has a size, but is sold per $unit');
      for (side in [offer.width, offer.length]) _ = try positive(side?.amount ?? 1, name);
      // Shops round the area of a pack, so allow for the last digit.
      if (offer.sheets() < 1 || (offer.packed() / sheet / offer.sheets() - 1).abs() > 0.01)
        return Err('$name has a pack that is not whole sheets of its size');
    }
    _ = try positive(offer.price ?? 1, name);
    _ = try percent(offer.vat ?? 0, name);
    _ = try percent(offer.duty ?? 0, name);
    final freight = offer.freight ?? 0;
    if (!freight.isFinite() || freight < 0) return Err('$name has invalid freight');
    if (offer.shipment != null) {
      if (offer.freight != null) return Err('$name has both a shipment and its own freight');
      if (offer.volume == null || offer.mass == null) return Err('$name needs its volume and mass to share a shipment');
    }
    for (n in [offer.volume, offer.mass]) _ = try positive(n ?? 1, name);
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
