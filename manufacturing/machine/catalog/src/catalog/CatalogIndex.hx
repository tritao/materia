package materia.machine.catalog;

import std.collections.ReadonlyArray;

/** Read-only designation and provenance index shared by editable catalog inputs. */
interface CatalogIndex {
  public function designations():ReadonlyArray<String>;
  public function metadata(designation:String):CatalogMetadata;
}
