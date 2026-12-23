package machinekit.catalog;

import machinekit.catalog.MotedisCatalog.MotedisDownload;
import machinekit.catalog.MotedisCatalog.MotedisProduct;
import machinekit.catalog.MotedisCatalog.MotedisProperty;
import materia.project.CanonicalJson;
import std.json.JsonObject;
import std.json.JsonValue;

/** Typed boundaries for the embedded catalog and saved supplier snapshots. */
class MotedisProductCodec {
  static function asObject(value:JsonValue):Null<JsonObject> return value.asObject();

  static function text(obj:JsonObject, key:String):String {
    var result = obj.string(key);
    if (result == null) throw "Invalid Motedis product field: " + key;
    return result;
  }

  static function array(obj:JsonObject, key:String):Array<JsonValue> {
    var result = obj.array(key);
    if (result == null) throw "Invalid Motedis product array: " + key;
    return result;
  }

  /** Polymorphic boundary retained for `app/src/CadImportedModel.hx` (`DocumentCodec.fromJson`). */
  public static function decode(value:Dynamic):MotedisProduct {
    var obj:Null<JsonObject> = value == null ? null : (value is JsonObject) ? (cast value:JsonObject)
      : (value is JsonValue) ? (cast value:JsonValue).asObject()
      : CanonicalJson.toJsonValue(value).asObject();
    if (obj == null) throw "Invalid Motedis product field: sku";
    return decodeObject(obj);
  }

  static function decodeObject(obj:JsonObject):MotedisProduct {
    var sku = text(obj, "sku"), id = text(obj, "id");
    if (id != "motedis:" + sku || sku == "") throw "Invalid Motedis supplier identity";
    var categories:Array<String> = [];
    for (category in array(obj, "categories")) {
      var label = category.asText();
      if (label == null) throw "Invalid Motedis category";
      categories.push(label);
    }
    var properties:Array<MotedisProperty> = [];
    for (property in array(obj, "properties")) {
      var propObj = asObject(property);
      if (propObj == null) throw "Invalid Motedis product field: name";
      properties.push({
        name: text(propObj, "name"),
        value: text(propObj, "value")
      });
    }
    var downloads:Array<MotedisDownload> = [];
    for (download in array(obj, "downloads")) {
      var dlObj = asObject(download);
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
    var obj = asObject(value);
    if (obj == null) throw "Invalid Motedis product array: products";
    return [for (row in array(obj, "products")) {
      var rowObj = asObject(row);
      if (rowObj == null) throw "Invalid Motedis product field: sku";
      decodeObject(rowObj);
    }];
  }
}
