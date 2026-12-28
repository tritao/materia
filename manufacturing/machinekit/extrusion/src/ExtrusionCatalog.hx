package machinekit.extrusion;

import machinekit.catalog.Catalog;
import machinekit.catalog.CatalogMetadata;
import machinekit.extrusion.ExtrusionSeriesCatalog.ExtrusionSeriesBlock;

typedef ExtrusionSeries = {
  var id:String;
  var grid:Float;
  var opening:Float;
  var undercut:Float;
  var depth:Float;
  var lip:Float;
  var bore:Float;
  var threads:Array<String>;
  var bracketThread:String;
}

typedef ExtrusionProfileSpec = {
  var designation:String;
  var series:String;
  var columns:Int;
  var rows:Int;
  /** Bits +X, +Y, -X, -Y. Closed variants are available on single-cell sections. */
  var openFaces:Int;
}

/** Generic functional interfaces plus explicitly identified nominal supplier CAD sections.
 * Verification is per row; generic chambers, mass and stiffness are not vendor accurate.
 */
class ExtrusionCatalog {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final profiles = machinekit.cache.Once<Catalog<ExtrusionProfileSpec>>();
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final seriesTable = machinekit.cache.Once<Array<ExtrusionSeriesBlock>>();

  public static function seriesIds():Array<String> return [for (row in seriesRows()) row.header.labels[0]];

  public static function series(id:String):ExtrusionSeries {
    for (row in seriesRows()) {
      if (row.header.labels[0] == id) return row.definition();
    }
    throw 'Unknown extrusion series "$id"';
  }

  static function seriesRows():Array<ExtrusionSeriesBlock> return seriesTable.get(() -> ExtrusionSeriesCatalog.builtIn()
    .series);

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
