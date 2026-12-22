package machinekit.catalog;

import machinekit.catalog.MotedisCatalog.MotedisDownload;
import machinekit.catalog.MotedisCatalog.MotedisProduct;
import machinekit.catalog.MotedisCatalog.MotedisProperty;
import materia.project.CanonicalJson;
import std.json.JsonObject;
import std.json.JsonValue;

/** Typed boundaries for the embedded catalog and saved supplier snapshots. */
class MotedisProductCodec {
  static function asObject(value:Dynamic):Null<JsonObject> {
    if (value == null) return null;
    if ((value is JsonObject)) return cast value;
    if ((value is JsonValue)) return (cast value:JsonValue).asObject();
    return CanonicalJson.toJsonValue(value).asObject();
  }

  static function text(value:Dynamic, key:String):String {
    var obj = asObject(value);
    var result = obj == null ? null : obj.string(key);
    if (result == null) throw "Invalid Motedis product field: " + key;
    return result;
  }

  static function array(value:Dynamic, key:String):Array<JsonValue> {
    var obj = asObject(value);
    var result = obj == null ? null : obj.array(key);
    if (result == null) throw "Invalid Motedis product array: " + key;
    return result;
  }

  public static function decode(value:Dynamic):MotedisProduct {
    var sku = text(value, "sku"), id = text(value, "id");
    if (id != "motedis:" + sku || sku == "") throw "Invalid Motedis supplier identity";
    var categories:Array<String> = [];
    for (category in array(value, "categories")) {
      var label = category.asText();
      if (label == null) throw "Invalid Motedis category";
      categories.push(label);
    }
    var properties:Array<MotedisProperty> = [];
    for (property in array(value, "properties")) properties.push({
      name: text(property, "name"),
      value: text(property, "value")
    });
    var downloads:Array<MotedisDownload> = [];
    for (download in array(value, "downloads")) downloads.push({
      url: text(download, "url"),
      format: text(download, "format"),
      size: text(download, "size")
    });
    return {
      id: id,
      supplier: text(value, "supplier"),
      sku: sku,
      articleNumber: text(value, "articleNumber"),
      mpn: text(value, "mpn"),
      name: text(value, "name"),
      brand: text(value, "brand"),
      productUrl: text(value, "productUrl"),
      sourceSha256: text(value, "sourceSha256"),
      retrievedAt: text(value, "retrievedAt"),
      categories: categories,
      properties: properties,
      downloads: downloads
    };
  }

  public static function products(value:Dynamic):Array<MotedisProduct> return [for (row in array(value, "products"))
    decode(row)];
}
