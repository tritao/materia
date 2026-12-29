package materia.machine.motion.transmission;

import materia.machine.catalog.Catalog;
import materia.machine.catalog.CatalogMetadata.Conformance;
import materia.machine.catalog.CatalogMetadata.DimensionKind;
import std.thread.Once;

typedef GearRackSpec = {
  final designation:String;
  final normalModule:Float;
  final lengthMm:Float;
  final teeth:Int;
  final faceWidthMm:Float;
  final faceWidthPlusToleranceMm:Float;
  final overallHeightMm:Float;
  final pitchHeightMm:Float;
  final holeHeightMm:Float;
  final holePitchMm:Float;
  final holeEndMm:Float;
  final holeCount:Int;
  final boreMm:Float;
  final counterboreMm:Float;
  final counterboreDepthMm:Float;
  final pinEndMm:Float;
  final pinPilotMm:Float;
  final massKg:Float;
  final force15N:Float;
  final force20N:Float;
  final sectionForceFactor:Float;
}

/** ATLANTA HPR quality 6, heat-treatable steel; table rows, not interpolated sizes. */
class GearRackCatalog {
  public static inline final SOURCE =
    "https://www.motiontech.com.au/wp-content/uploads/2026/01/Atlanta-Servo-Drive-Systems.pdf";
  public static inline final PDF_SHA256 = "b0666c07fd2f0d0ec97c4541138a997e31de71a6871fbc53b117fc7b5cbcae4e";
  static final table = Once<Catalog<GearRackSpec>>();
  static function row(code:String,
      module:Float, length:Float, teeth:Int, width:Float, pitchHeight:Float, mass:Float):GearRackSpec return {
        designation: code,
        normalModule: module,
        lengthMm: length,
        teeth: teeth,
        faceWidthMm: width,
        faceWidthPlusToleranceMm: 0.4,
        overallHeightMm: width,
        pitchHeightMm: pitchHeight,
        holeHeightMm: 8,
        holePitchMm: 125,
        holeEndMm: 62.5,
        holeCount: (length / 125).toInt(),
        boreMm: 7,
        counterboreMm: 11,
        counterboreDepthMm: 7,
        pinEndMm: 31.7,
        pinPilotMm: 5.7,
        massKg: mass,
        force15N: module == 1.5 ? 4500 : 8000,
        force20N: module == 1.5 ? 6000 : 11500,
        sectionForceFactor: length == 500 ? 0.5 : 1
      };
  public static function catalog():Catalog<GearRackSpec> {
    return table.get(() -> Catalog("ATLANTA HPR helical rack",
      r -> r.designation,
      [
        row("29-15-055", 1.5, 500, 100, 19, 17.5, 1.30),
        row("29-15-105", 1.5, 1000, 200, 19, 17.5, 2.60),
        row("29-20-055", 2, 500, 75, 24, 22, 2.10),
        row("29-20-105", 2, 1000, 150, 24, 22, 4.10)
      ],
      r -> ({
        source: SOURCE + "#page=76",
        standard: "ATLANTA HPR quality 6",
        standardEdition: "manufacturer catalogue retrieved 2026-10-22; PDF SHA256 " + PDF_SHA256,
        dimensionKind: Mixed,
        conformance: NominalEnvelope,
        sources: [SOURCE + "#page=101", SOURCE + "#page=102", SOURCE + "#page=148", SOURCE + "#page=150"],
        verifiedFields: [
          "designation",
          "normalModule",
          "lengthMm",
          "teeth",
          "faceWidthMm",
          "faceWidthPlusToleranceMm",
          "overallHeightMm",
          "pitchHeightMm",
          "holeHeightMm",
          "holePitchMm",
          "holeEndMm",
          "holeCount",
          "boreMm",
          "counterboreMm",
          "counterboreDepthMm",
          "pinEndMm",
          "pinPilotMm",
          "massKg",
          "force15N",
          "force20N",
          "sectionForceFactor"
        ]
      })));
  }
}
