import materia.cad.parametric.DocumentCodec;
import materia.sourcing.SupplierOffer;
import std.json.JsonField;
import std.json.JsonObject;

/** Fields a supplier document must carry, read out of its JSON: a missing one is named instead of passed on as null. */
class SupplierJson {
  /** The document in the file at `path`. */
  public static function read(path:String):JsonObject
    return DocumentCodec.parseJsonObject(std.fs.Files.readText(path).unwrap());

  public static function text(record:JsonObject, field:String):String {
    final value = record.string(field);
    if (value == null) throw missing(field);
    return value;
  }

  public static function int(record:JsonObject, field:String):Int {
    final value = record.int(field);
    if (value == null) throw missing(field);
    return value;
  }

  public static function object(record:JsonObject, field:String):JsonObject {
    final value = record.object(field);
    if (value == null) throw missing(field);
    return value;
  }

  public static function texts(record:JsonObject, field:String):Array<String> {
    final items = record.array(field);
    if (items == null) throw missing(field);
    return [for (item in items) {
      final value = item.asText();
      if (value == null) throw invalid(field);
      value;
    }];
  }

  public static function numbers(record:JsonObject, field:String):Array<Float> {
    final items = record.array(field);
    if (items == null) throw missing(field);
    return [for (item in items) {
      final value = item.asNumber();
      if (value == null) throw invalid(field);
      value;
    }];
  }

  public static function rows(record:JsonObject, field:String):Array<JsonObject> {
    final items = record.array(field);
    if (items == null) throw missing(field);
    return [for (item in items) {
      final value = item.asObject();
      if (value == null) throw invalid(field);
      value;
    }];
  }

  /** The unit price of a catalogue `entry` in minor units, or null when the supplier publishes none. */
  public static function priceMinor(entry:JsonObject):Null<Int> {
    final raw = object(object(entry, "price"), "raw");
    final text = switch raw.field("price") {
      case null, Null: return null;
      case Text(value): value;
      case _: throw "Invalid price minor units";
    };
    final minor:Null<Int> = switch Int.parse(text.trim()) {
      case Ok(value): value;
      case Err(_): null;
    };
    if (minor != null && '$minor' != text) throw "Invalid price minor units";
    return minor;
  }

  /** The supplier's offer in a catalogue `entry` for an engineering part, its compatibility still to be reviewed. */
  public static function offer(entry:JsonObject, id:String, partNumber:String, supplierId:String, supplierSku:String,
      unitPriceMinor:Null<Int>):SupplierOffer {
    final price = object(entry, "price");
    final raw = object(price, "raw");
    return {
      id: id,
      partNumber: partNumber,
      supplierId: supplierId,
      supplierSku: supplierSku,
      productUrl: text(entry, "url"),
      observedAt: text(object(entry, "source"), "fetched_at"),
      currency: text(raw, "currency_code"),
      currencyMinorUnit: int(raw, "currency_minor_unit"),
      unitPriceMinor: unitPriceMinor,
      taxBasis: text(price, "tax_basis"),
      inStock: object(entry, "availability").bool("is_in_stock") == true,
      compatibilityVerified: false
    };
  }

  /** `record` with each of `changes` in place of its field of that name, or added when it has none. */
  public static function changed(record:JsonObject, changes:Array<JsonField>):JsonObject {
    final kept = [for (entry in record) if (!changes.exists(change -> change.name == entry.name)) entry];
    return JsonObject.of(kept.concat(changes));
  }

  static function missing(field:String):String return 'Supplier data has no "$field"';

  static function invalid(field:String):String return 'Supplier data has an invalid "$field"';
}
