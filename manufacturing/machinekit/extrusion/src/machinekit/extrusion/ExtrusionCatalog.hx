package machinekit.extrusion;

import machinekit.catalog.Catalog;
import machinekit.catalog.CatalogMetadata;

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
  static final profiles = machinekit.cache.Once<Catalog<ExtrusionProfileSpec>>();

  public static function seriesIds():Array<String> return ["I5", "I6", "I8", "B6", "B8", "B10"];

  public static function series(id:String):ExtrusionSeries return switch id {
    case "I5": {
      id: id, grid: 20, opening: 5, undercut: 11.5, depth: 6.35, lip: 1.8, bore: 4.3, threads: [
        "M3",
        "M4",
        "M5"
      ],
      bracketThread: "M4"
    };
    case "I6": {
      id: id, grid: 30, opening: 6.2, undercut: 16.3, depth: 9.75, lip: 3, bore: 5, threads: [
        "M3",
        "M4",
        "M5",
        "M6"
      ],
      bracketThread: "M5"
    };
    case "I8": {
      id: id, grid: 40, opening: 8, undercut: 20, depth: 12.25, lip: 4.5, bore: 6.8, threads: [
        "M4",
        "M5",
        "M6",
        "M8"
      ],
      bracketThread: "M8"
    };
    case "B6": {
      id: id, grid: 20, opening: 6, undercut: 11, depth: 5.5, lip: 1.8, bore: 4.2, threads: ["M3", "M4", "M5"],
      bracketThread: "M5"
    };
    case "B8": {
      id: id, grid: 30, opening: 8, undercut: 16.5, depth: 9, lip: 2.2, bore: 6.8, threads: [
        "M4",
        "M5",
        "M6",
        "M8"
      ],
      bracketThread: "M6"
    };
    case "B10": {
      id: id, grid: 45, opening: 10, undercut: 20.5, depth: 14, lip: 4.5, bore: 10.2, threads: [
        "M5",
        "M6",
        "M8"
      ],
      bracketThread: "M8"
    };
    default: throw 'Unknown extrusion series "$id"';
  };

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
