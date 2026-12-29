package materia.machine.catalog;

import materia.machine.catalog.MotedisCatalog.MotedisDownload;
import materia.machine.catalog.MotedisCatalog.MotedisProduct;
import materia.machine.catalog.MotedisCatalog.MotedisProperty;
import materia.project.CanonicalJson;
import std.json.JsonObject;
import std.json.JsonValue;

/** Typed boundaries for the embedded catalog and saved supplier snapshots. */
class MotedisProductCodec {
  static function asObject(value:JsonValue):Null<JsonObject> return value.asObject();

  static function text(obj:JsonObject, key:String):String {
    final result = obj.string(key);
    if (result == null) throw "Invalid Motedis product field: " + key;
    return result;
  }

  static function array(obj:JsonObject, key:String):Array<JsonValue> {
    final result = obj.array(key);
    if (result == null) throw "Invalid Motedis product array: " + key;
    return result;
  }

  /** Reads a product from a `JsonValue` or from the plain record `DocumentCodec.fromJson` makes of one. */
  public static function decode(value:Null<Any>):MotedisProduct {
    final obj = CanonicalJson.toJsonValue(value).asObject();
    if (obj == null) throw "Invalid Motedis product field: sku";
    return decodeObject(obj);
  }

  static function decodeObject(obj:JsonObject):MotedisProduct {
    final sku = text(obj, "sku");
    final id = text(obj, "id");
    if (id != "motedis:" + sku || sku == "") throw "Invalid Motedis supplier identity";
    final categories:Array<String> = [];
    for (category in array(obj, "categories")) {
      final label = category.asText();
      if (label == null) throw "Invalid Motedis category";
      categories.push(label);
    }
    final properties:Array<MotedisProperty> = [];
    for (property in array(obj, "properties")) {
      final propObj = asObject(property);
      if (propObj == null) throw "Invalid Motedis product field: name";
      properties.push({
        name: text(propObj, "name"),
        value: text(propObj, "value")
      });
    }
    final downloads:Array<MotedisDownload> = [];
    for (download in array(obj, "downloads")) {
      final dlObj = asObject(download);
      if (dlObj == null) throw "Invalid Motedis product field: url";
      downloads.push({
        url: text(dlObj, "url"),
        format: text(dlObj, "format"),
        size: text(dlObj, "size")
      });
    }
    return {
      id: id,
      supplier: text(obj, "supplier"),
      sku: sku,
      articleNumber: text(obj, "articleNumber"),
      mpn: text(obj, "mpn"),
      name: text(obj, "name"),
      brand: text(obj, "brand"),
      productUrl: text(obj, "productUrl"),
      sourceSha256: text(obj, "sourceSha256"),
      retrievedAt: text(obj, "retrievedAt"),
      categories: categories,
      properties: properties,
      downloads: downloads
    };
  }

  public static function products(value:JsonValue):Array<MotedisProduct> {
    final obj = asObject(value);
    if (obj == null) throw "Invalid Motedis product array: products";
    return [for (row in array(obj, "products")) {
      final rowObj = asObject(row);
      if (rowObj == null) throw "Invalid Motedis product field: sku";
      decodeObject(rowObj);
    }];
  }
}
