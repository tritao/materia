package materia.machine.catalog;

import std.collections.ReadonlyArray;

/** Designation subset of an existing catalog, retaining its provenance metadata. */
class FilteredCatalogIndex implements CatalogIndex {
  final allowed:Array<String>;

  public function new(final source:CatalogIndex, designations:Array<String>) {
    allowed = designations.copy();
  }

  public function designations():ReadonlyArray<String> return allowed;

  public function metadata(designation:String):CatalogMetadata {
    if (!allowed.contains(designation)) throw 'Unknown catalog designation "$designation"';
    return source.metadata(designation);
  }
}
