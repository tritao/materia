package materia.machine.motion;

import materia.machine.catalog.Catalog;
import std.thread.Once;

typedef SpindleBearingRow = {
  final model:String;
  final bore:Float;
  final outside:Float;
  final width:Float;
  final contactAngle:Float;
  final mass:Float;
  final dynamicLoad:Float;
  final staticLoad:Float;
  final preloadClass:String;
  final pairPreload:Float;
  final pairAxialStiffness:Float;
}

/** Maker facts only. The sheet states 20 N unmounted preload and 17 N/um
 * axial stiffness for a class-A DB/DF pair. Installed radial stiffness and
 * error allowances are separate project assumptions. */
class SpindleBearingData {
  public static inline final SKF_SOURCE = "https://docs.rs-online.com/4857/A700000013821392.pdf";
  public static inline final SKF_MODEL = "7002 CDGA/P4A";
  static final table = Once<Catalog<SpindleBearingRow>>();
  public static function catalog():Catalog<SpindleBearingRow> {
    return table.get(() -> Catalog("super-precision spindle bearing", r -> r.model, [{
      model: SKF_MODEL, bore: 15.0, outside: 32.0, width: 9.0,
      contactAngle: Math.PI / 12, mass: 0.03, dynamicLoad: 5200.0, staticLoad: 2450.0, preloadClass: "GA",
      pairPreload: 20.0, pairAxialStiffness: 17000000.0
    }], _ -> ({
      source: SKF_SOURCE, standard: null, standardEdition: null,
      dimensionKind: Nominal, conformance: NominalEnvelope,
      verifiedFields: [
        "bore",
        "outside",
        "width",
        "contactAngle",
        "mass",
        "dynamicLoad",
        "staticLoad",
        "preloadClass",
        "pairPreload",
        "pairAxialStiffness"
      ]
    })));
  }
}
