package machinekit.catalog;

import machinekit.catalog.MotedisCatalog.MotedisDownload;
import machinekit.catalog.MotedisCatalog.MotedisProduct;
import machinekit.catalog.MotedisCatalog.MotedisProperty;

/** Typed boundaries for the embedded catalog and saved supplier snapshots. */
class MotedisProductCodec {
  static function text(value:Dynamic, key:String):String {
    var field:Dynamic = Reflect.field(value, key);
    if (!Std.isOfType(field, String)) throw "Invalid Motedis product field: " + key;
    return cast field;
  }

  static function array(value:Dynamic, key:String):Array<Dynamic> {
    var field:Dynamic = Reflect.field(value, key);
    if (!Std.isOfType(field, Array)) throw "Invalid Motedis product array: " + key;
    return cast field;
  }

  public static function decode(value:Dynamic):MotedisProduct {
    var sku = text(value, "sku"), id = text(value, "id");
    if (id != "motedis:" + sku || sku == "") throw "Invalid Motedis supplier identity";
    var categories:Array<String> = [];
    for (category in array(value, "categories")) {
      if (!Std.isOfType(category, String)) throw "Invalid Motedis category";
      categories.push(cast category);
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
