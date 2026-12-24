package machinekit.catalog;

import machinekit.extrusion.SupplierSectionData;
import materia.project.JsonText;
import std.collections.ReadonlyArray;

typedef MotedisDownload = {
  var url:String;
  var format:String;
  var size:String;
}

typedef MotedisProperty = {
  var name:String;
  var value:String;
}

typedef MotedisProduct = {
  var id:String;
  var supplier:String;
  var sku:String;
  var articleNumber:String;
  var mpn:String;
  var name:String;
  var brand:String;
  var productUrl:String;
  var sourceSha256:String;
  var retrievedAt:String;
  var categories:Array<String>;
  var properties:Array<MotedisProperty>;
  var downloads:Array<MotedisDownload>;
}

/** Real supplier identities and official technical downloads; geometry availability is explicit.
 * The snapshot covers the public CAD/technical database, not all shop inventory.
 */
class MotedisCatalog {
  static final snapshot = new machinekit.cache.Once<MotedisSnapshot>();

  static function read():MotedisSnapshot return snapshot.get(() -> {
    var parsed = JsonText.parse(MotedisCatalogData.json(), "Motedis catalog");
    var object = parsed.asObject();
    var checkedDate = object == null ? null : object.string("checkedDate");
    return new MotedisSnapshot(MotedisProductCodec.products(parsed), checkedDate == null ? "" : checkedDate);
  });

  public static function all():ReadonlyArray<MotedisProduct> return read().products;

  public static function product(id:String):MotedisProduct {
    for (row in all()) if (row.id == id || row.sku == id) return row;
    throw "Unknown Motedis product: " + id;
  }

  public static function categories():Array<String> {
    var result:Array<String> = [];
    for (row in all()) for (category in row.categories) if (result.indexOf(category) < 0) result.push(category);
    std.Comparison.sort(result);
    return result;
  }

  public static function search(query:String = "", category:String = ""):Array<MotedisProduct> {
    var words = splitWords(query);
    return [for (row in all()) if (matches(row, words, category)) row];
  }

  static function splitWords(query:String):Array<String> {
    var trimmed = query.trim().toLowerCase();
    if (trimmed.length == 0) return [];
    var result:Array<String> = [];
    var start = -1;
    for (i in 0...trimmed.length) {
      var code = trimmed.charCodeAt(i);
      var space = code == 32 || code == 9 || code == 10 || code == 13;
      if (space) {
        if (start >= 0) {
          result.push(trimmed.substring(start, i));
          start = -1;
        }
      } else if (start < 0) start = i;
    }
    if (start >= 0) result.push(trimmed.substring(start));
    return result;
  }

  static function matches(row:MotedisProduct, words:Array<String>, category:String):Bool {
    if (category != "" && row.categories.indexOf(category) < 0) return false;
    var text = (row.name + " " + row.sku + " " + row.articleNumber + " " + row.mpn + " " + row.categories.join(" ")
      + " " + [for (property in row.properties) property.name + " " + property.value].join(" ")).toLowerCase();
    for (word in words) if (text.indexOf(word) < 0) return false;
    return true;
  }

  /** Only exact product-to-recipe matches are offered as verified native geometry. */
  public static function geometryPartId(row:MotedisProduct):Null<String> {
    for (id in SupplierSectionData.ids()) if (SupplierSectionData.info(id).productUrl == row.productUrl)
      return "profile:"
      + id;
    return null;
  }

  public static function productForPartId(id:String):Null<MotedisProduct> {
    if (!id.startsWith("profile:MOTEDIS-")) return null;
    for (row in all()) if (geometryPartId(row) == id) return row;
    return null;
  }

  public static function checkedDate():String return read().checkedDate;
}

/** The products and the day they were checked, read together. */
private class MotedisSnapshot {
  public final products:ReadonlyArray<MotedisProduct>;
  public final checkedDate:String;

  public function new(products:ReadonlyArray<MotedisProduct>, checkedDate:String) {
    this.products = products;
    this.checkedDate = checkedDate;
  }
}
