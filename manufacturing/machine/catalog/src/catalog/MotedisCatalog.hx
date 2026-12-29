package materia.machine.catalog;

import materia.project.JsonText;
import std.collections.ReadonlyArray;
import std.thread.Once;

typedef MotedisDownload = {
  final url:String;
  final format:String;
  final size:String;
}

typedef MotedisProperty = {
  final name:String;
  final value:String;
}

typedef MotedisProduct = {
  final id:String;
  final supplier:String;
  final sku:String;
  final articleNumber:String;
  final mpn:String;
  final name:String;
  final brand:String;
  final productUrl:String;
  final sourceSha256:String;
  final retrievedAt:String;
  final categories:ReadonlyArray<String>;
  final properties:ReadonlyArray<MotedisProperty>;
  final downloads:ReadonlyArray<MotedisDownload>;
}

/** Real supplier identities and official technical downloads; geometry availability is explicit.
 * The snapshot covers the public CAD/technical database, not all shop inventory.
 */
class MotedisCatalog {
  static final snapshot = Once<MotedisSnapshot>();

  static function read():MotedisSnapshot return snapshot.get(() -> {
    final parsed = JsonText.parse(MotedisCatalogData.json(), "Motedis catalog");
    final object = parsed.asObject();
    final checkedDate = object?.string("checkedDate");
    return MotedisSnapshot(MotedisProductCodec.products(parsed), checkedDate ?? "");
  });

  public static function all():ReadonlyArray<MotedisProduct> return read().products;

  public static function product(id:String):MotedisProduct {
    for (row in all()) {
      if (row.id == id || row.sku == id) return row;
    }
    throw "Unknown Motedis product: " + id;
  }

  public static function categories():Array<String> {
    final result:Array<String> = [];
    for (row in all()) {
      for (category in row.categories) {
        if (!result.contains(category)) result.push(category);
      }
    }
    std.Comparison.sort(result);
    return result;
  }

  public static function search(query:String = "", category:String = ""):Array<MotedisProduct> {
    final words = splitWords(query);
    return [for (row in all()) if (matches(row, words, category)) row];
  }

  static function splitWords(query:String):Array<String> {
    final trimmed = query.trim().toLowerCase();
    if (trimmed == "") return [];
    final result:Array<String> = [];
    final cursor = std.text.TextCursor(trimmed);
    while (!cursor.atEnd()) {
      cursor.skipWhile(code -> code == 32 || code == 9 || code == 10 || code == 13);
      if (cursor.atEnd()) break;
      final start = cursor.index();
      cursor.skipWhile(code -> code != 32 && code != 9 && code != 10 && code != 13);
      result.push(cursor.sliceFrom(start));
    }
    return result;
  }

  static function matches(row:MotedisProduct, words:Array<String>, category:String):Bool {
    if (category != "" && !row.categories.contains(category)) return false;
    final text = (row.name + " " + row.sku + " " + row.articleNumber + " " + row.mpn + " " + row.categories.join(" ")
      + " " + [for (property in row.properties) property.name + " " + property.value].join(" ")).toLowerCase();
    for (word in words) {
      if (!text.contains(word)) return false;
    }
    return true;
  }

  public static function checkedDate():String return read().checkedDate;
}

/** The products and the day they were checked, read together. */
private class MotedisSnapshot {

  public function new(public final products:ReadonlyArray<MotedisProduct>, public final checkedDate:String) {}
}
