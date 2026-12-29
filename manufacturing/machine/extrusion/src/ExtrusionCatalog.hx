package materia.machine.extrusion;

import materia.machine.catalog.Catalog;
import materia.machine.catalog.CatalogMetadata;
import std.collections.ReadonlyArray;
import std.thread.Once;

typedef ExtrusionSeries = {
  final id:String;
  final grid:Float;
  final opening:Float;
  final undercut:Float;
  final depth:Float;
  final lip:Float;
  final bore:Float;
  final threads:ReadonlyArray<String>;
  final bracketThread:String;
}

typedef ExtrusionProfileSpec = {
  final designation:String;
  final series:String;
  final columns:Int;
  final rows:Int;
  /** Bits +X, +Y, -X, -Y. Closed variants are available on single-cell sections. */
  final openFaces:Int;
}

/** Generic functional interfaces plus explicitly identified nominal supplier CAD sections.
 * Verification is per row; generic chambers, mass and stiffness are not vendor accurate.
 */
class ExtrusionCatalog {
  static final profiles = Once<Catalog<ExtrusionProfileSpec>>();
  static final seriesTable = Once<ReadonlyArray<ExtrusionSeries>>();

  public static function seriesIds():Array<String> return [for (row in seriesRows()) row.id];

  public static function series(id:String):ExtrusionSeries {
    for (row in seriesRows()) {
      if (row.id == id) return row;
    }
    throw 'Unknown extrusion series "$id"';
  }

  static function seriesRows():ReadonlyArray<ExtrusionSeries>
    return seriesTable.get(() -> [for (row in ExtrusionSeriesCatalog.builtIn().series) row.definition()]);

  public static function catalog():Catalog<ExtrusionProfileSpec> {
    return profiles.get(() -> {
      final entries:Array<ExtrusionProfileSpec> = [];
      for (id in seriesIds()) {
        for (size in [[1, 1], [1, 2], [1, 3], [1, 4], [2, 2], [2, 4]]) {
          entries.push({
            designation: '$id-${size[0]}x${size[1]}',
            series: id,
            columns: size[0],
            rows: size[1],
            openFaces: 15
          });
        }
        for (mask in [7, 3, 1, 0]) {
          entries.push({
            designation: '$id-1x1-open$mask',
            series: id,
            columns: 1,
            rows: 1,
            openFaces: mask
          });
        }
      }
      for (id in SupplierSectionData.ids()) {
        final row = SupplierSectionData.info(id);
        entries.push({designation: id, series: "I5", columns: row.columns, rows: row.rows, openFaces: 15});
      }
      return Catalog("extrusion profile", p -> p.designation, entries,
        p -> SupplierExtrusions.has(p.designation) ? SupplierExtrusions.metadata(p.designation) : metadata());
    });
  }

  public static function metadata():CatalogMetadata return {
    source: "https://gitlab.com/mwtr/freecad-extrusion-library/-/blob/main/README.md",
    standard: null,
    standardEdition: null,
    dimensionKind: Unverified,
    conformance: GenericApproximation,
    verifiedFields: []
  };
}
