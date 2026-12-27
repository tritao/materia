package machinekit.catalog;

import std.collections.ReadonlyArray;

/** Designation-keyed table of standard sizes, kept separate from geometry code. */
class Catalog<T> implements CatalogIndex {
  public final kind:String;
  final entries:Map<String, T> = [];
  final metadataEntries:Map<String, CatalogMetadata> = [];
  final order:Array<String> = [];

  public function new(kind:String, designation:(T) -> String, rows:Array<T>, metadata:(T) -> CatalogMetadata) {
    this.kind = kind;
    for (row in rows) {
      var key = designation(row);
      if (entries.exists(key)) throw 'Duplicate $kind "$key"';
      entries.set(key, row);
      metadataEntries.set(key, metadata(row));
      order.push(key);
    }
  }

  public function get(designation:String):T {
    var entry = entries.get(designation);
    if (entry == null) throw 'Unknown $kind "$designation"; known: ${order.join(", ")}';
    return entry;
  }

  public function metadata(designation:String):CatalogMetadata {
    get(designation);
    var entry = metadataEntries.get(designation);
    if (entry == null) throw 'Unknown $kind "$designation"; known: ${order.join(", ")}';
    return entry;
  }

  public function exists(designation:String):Bool return entries.exists(designation);

  public function designations():ReadonlyArray<String> return order;
}
