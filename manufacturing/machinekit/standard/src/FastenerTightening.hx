package machinekit.standard;

import cadkit.threads.ThreadSpec;
import machinekit.catalog.Catalog;
import machinekit.catalog.CatalogMetadata.Conformance;
import machinekit.catalog.CatalogMetadata.DimensionKind;
import machinekit.standard.PropertyClass.PropertyClasses;

/** Published maximum assembly values, not a joint-specific process program. */
typedef TighteningTableRow = {
  var size:String;
  var propertyClass:PropertyClass;
  var friction:Float;
  var torqueNm:Float;
  var preloadN:Float;
}

private typedef SteelTighteningGrades = {
  var c88:Float;
  var c109:Float;
  var c129:Float;
}

/** Guidance tables with their stated friction; absent sizes and fine pitches are never interpolated. */
class FastenerTightening {
  public static inline final STEEL_SOURCE =
    "https://optimas.com/technical-resources/pre-load-and-tightening-torques-of-metric-thread-steel-fasteners/";
  public static inline final STAINLESS_SOURCE =
    "https://international.optimas.com/technical-resources/stainless-steel-fasteners-pre-load-and-tightening-torques/";
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final table = machinekit.cache.Once<Catalog<TighteningTableRow>>();

  public static function catalog():Catalog<TighteningTableRow> {
    return table.get(() -> {
      final rows:Array<TighteningTableRow> = [];
      // Optimas coarse table, mu=0.125. M3..M5 torque columns are Ncm; M6 and above are Nm.
      steel(rows, "M3", {c88: 2320, c109: 3270, c129: 3920}, {c88: 1.28, c109: 1.80, c129: 2.15});
      steel(rows, "M4", {c88: 4020, c109: 5660, c129: 6790}, {c88: 2.90, c109: 4.10, c129: 4.95});
      steel(rows, "M5", {c88: 6580, c109: 9260, c129: 11100}, {c88: 5.75, c109: 8.10, c129: 9.70});
      steel(rows, "M6", {c88: 9290, c109: 13050, c129: 15650}, {c88: 9.90, c109: 14.0, c129: 16.5});
      steel(rows, "M8", {c88: 17050, c109: 24000, c129: 28800}, {c88: 24, c109: 34, c129: 40});
      steel(rows, "M10", {c88: 27100, c109: 38200, c129: 45800}, {c88: 48, c109: 67, c129: 81});
      steel(rows, "M12", {c88: 39600, c109: 55600, c129: 66800}, {c88: 83, c109: 117, c129: 140});
      steel(rows, "M14", {c88: 54300, c109: 76400, c129: 91700}, {c88: 132, c109: 185, c129: 220});
      steel(rows, "M16", {c88: 74700, c109: 105000, c129: 126000}, {c88: 200, c109: 285, c129: 340});
      steel(rows, "M20", {c88: 117000, c109: 164000, c129: 197000}, {c88: 390, c109: 550, c129: 660});
      // Optimas stainless table, A2-70, mu=0.1; preload columns are kN.
      stainless(rows, "M3", 1000, 1);
      stainless(rows, "M4", 2970, 1.7);
      stainless(rows, "M5", 4850, 3.4);
      stainless(rows, "M6", 6850, 5.9);
      stainless(rows, "M8", 12600, 14.5);
      stainless(rows, "M10", 20000, 30);
      stainless(rows, "M12", 29100, 50);
      stainless(rows, "M14", 40000, 79);
      stainless(rows, "M16", 55000, 121);
      stainless(rows, "M20", 88600, 224);
      return Catalog("fastener tightening",
        key,
        rows,
        row -> ({
          source: row.propertyClass == A270 ? STAINLESS_SOURCE : STEEL_SOURCE,
          standard: row.propertyClass == A270 ? "ISO 3506" : "ISO 898-1",
          standardEdition: null,
          dimensionKind: Maximum,
          conformance: GenericApproximation,
          verifiedFields: ["torqueNm", "preloadN", "friction"]
        }));
    });
  }

  static function key(row:TighteningTableRow):String return row.size + "/" + PropertyClasses.token(row.propertyClass);

  public static function forThread(thread:ThreadSpec, propertyClass:PropertyClass):TighteningTableRow {
    // The size row is admissible only for the exact catalog coarse pitch.
    final sizes = SocketHeadCapScrew.catalog();
    if (thread.profile != Metric || thread.starts != 1 || thread.hand != RightHand
      || !sizes.exists(thread.designation)) {
      throw 'No published tightening row for ${thread.designation}';
    }
    final size = sizes.get(thread.designation);
    if (size.diameter != thread.majorDiameter || size.pitch
      != thread.pitch) {
      throw 'No published tightening row for ${thread.designation} at pitch ${thread.pitch}';
    }
    return catalog().get(thread.designation + "/" + PropertyClasses.token(propertyClass));
  }

  static function steel(rows:Array<TighteningTableRow>,
      size:String,
      preloadN:SteelTighteningGrades,
      torqueNm:SteelTighteningGrades):Void {
    rows.push({size: size, propertyClass: Steel88, friction: 0.125, torqueNm: torqueNm.c88, preloadN: preloadN.c88});
    rows.push({size: size, propertyClass: Steel109, friction: 0.125, torqueNm: torqueNm.c109, preloadN: preloadN.c109});
    rows.push({size: size, propertyClass: Steel129, friction: 0.125, torqueNm: torqueNm.c129, preloadN: preloadN.c129});
  }

  static function stainless(rows:Array<TighteningTableRow>, size:String, preload:Float, torque:Float):Void rows.push({
    size: size,
    propertyClass: A270,
    friction: 0.1,
    torqueNm: torque,
    preloadN: preload
  });
}
