package materia.machine.catalog;

import std.collections.ReadonlyArray;
import std.collections.ReadonlyMap;

/** Designation-keyed table of standard sizes, kept separate from geometry code. */
class Catalog<T> implements CatalogIndex {
  final entries:ReadonlyMap<String, T>;
  final metadataEntries:ReadonlyMap<String, CatalogMetadata>;
  final order:ReadonlyArray<String>;

  public function new(public final kind:String, designation:(T) -> String, rows:ReadonlyArray<T>,
      metadata:(T) -> CatalogMetadata) {
    final byDesignation:Map<String, T> = [];
    final provenance:Map<String, CatalogMetadata> = [];
    final listed:Array<String> = [];
    for (row in rows) {
      final key = designation(row);
      if (byDesignation.exists(key)) throw 'Duplicate $kind "$key"';
      byDesignation.set(key, row);
      provenance.set(key, metadata(row));
      listed.push(key);
    }
    entries = byDesignation;
    metadataEntries = provenance;
    order = listed;
  }

  public function get(designation:String):T {
    final entry = entries.get(designation);
    if (entry == null) throw 'Unknown $kind "$designation"; known: ${order.join(", ")}';
    return entry;
  }

  public function metadata(designation:String):CatalogMetadata {
    get(designation);
    final entry = metadataEntries.get(designation);
    if (entry == null) throw 'Unknown $kind "$designation"; known: ${order.join(", ")}';
    return entry;
  }

  public function exists(designation:String):Bool return entries.exists(designation);

  public function designations():ReadonlyArray<String> return order;
}
