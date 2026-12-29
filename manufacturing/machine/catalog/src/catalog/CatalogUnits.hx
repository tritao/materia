package materia.machine.catalog;

/** Quantities of embedded HXON catalogs in the units of MachineKit records. */
class CatalogUnits {
  /**
   * A length in mm. HXON keeps lengths in metres, where `3.4mm` is not exactly 3.4 / 1000; rounding to a whole nanometre
   * gives back the very number the catalog states.
   */
  public static function mm(metres:Float):Float return Math.fround(metres * 1e9) / 1e6;
}
