package machinekit.hmi;

import machinekit.catalog.CatalogMetadata;
import machinekit.component.ComponentValue;
import std.collections.ReadonlyMap;

/** One purchasable operator control: its designation, the recipe inputs that describe it, and where they came from. */
typedef ControlRow = {
  final designation:String;
  /** The recipe inputs this part sets; the rest keep the recipe's defaults. */
  final values:ReadonlyMap<String, ComponentValue>;
  final metadata:CatalogMetadata;
}
